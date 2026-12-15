import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import test from 'node:test';
import Fastify from 'fastify';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import { registerAdminRoutes } from './routes.ts';

test('Source statistics isolate the admin project and retain missing usage values', async context => {
  const databaseUrl = process.env.SOURCE_STAT_TEST_DATABASE_URL;
  if (!databaseUrl) throw new Error('Disposable Source statistics test database required.');
  const url = new URL(databaseUrl);
  if (url.hostname !== '127.0.0.1' || url.pathname !== '/source_stat_integration' || url.username !== 'source_test') {
    throw new Error('Refusing to run outside the isolated Source statistics database.');
  }
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  const admin = await prisma.user.create({ data: { displayName: 'Fixture admin', role: 'ADMIN' } });
  const other = await prisma.user.create({ data: { displayName: 'Fixture user', role: 'USER' } });
  const account = await prisma.gitHubAccount.create({ data: {
    userId: admin.id, githubUserId: `fixture-${admin.id}`, login: 'fixture', encryptedAccessToken: 'not-a-token',
  } });
  const project = await prisma.project.create({ data: { userId: admin.id, name: 'Source fixture' } });
  const unrelated = await prisma.project.create({ data: { userId: admin.id, name: 'Unrelated fixture' } });
  await prisma.sourceWorkspace.create({ data: { adminUserId: admin.id, projectId: project.id, githubAccountId: account.id } });
  const botData = { userId: admin.id, repositoryId: '1', repository: 'fixture/repo', defaultBranch: 'main', systemPrompt: 'test' };
  const bot = await prisma.bot.create({ data: { ...botData, projectId: project.id, name: 'Source bot' } });
  const unrelatedBot = await prisma.bot.create({ data: { ...botData, projectId: unrelated.id, name: 'Other bot' } });
  const parentTask = await prisma.projectTask.create({ data: {
    userId: admin.id, projectId: project.id, botId: bot.id, title: 'Source parent',
    createdAt: new Date(Date.now() - 1000),
  } });
  const task = await prisma.projectTask.create({ data: {
    userId: admin.id, projectId: project.id, botId: bot.id, title: 'Source task',
    parentTaskId: parentTask.id, subtaskNumber: 1,
  } });
  const otherTask = await prisma.projectTask.create({ data: {
    userId: admin.id, projectId: unrelated.id, botId: unrelatedBot.id, title: 'Other task',
  } });
  const run = await prisma.taskRun.create({ data: {
    userId: admin.id, taskId: task.id, botId: bot.id, repository: 'fixture/repo', defaultBranch: 'main',
    status: 'FAILED', startedAt: new Date(Date.now() - 10000), finishedAt: new Date(),
    errorCode: 'FIXTURE_FAILURE', testsPassed: false, testCommand: 'npm test', testOutput: 'fixture failure',
  } });
  const otherRun = await prisma.taskRun.create({ data: {
    userId: admin.id, taskId: otherTask.id, botId: unrelatedBot.id, repository: 'fixture/repo', defaultBranch: 'main',
  } });
  await prisma.taskRunUsage.createMany({ data: [
    { eventId: randomUUID(), runId: run.id, accountId: account.id, model: 'model-a',
      inputTokens: 100, outputTokens: 20, providerCallId: 'gen-stat-1',
      providerCostMicros: 1234n, billingMultiplier: 0.5, occurredAt: new Date() },
    { eventId: randomUUID(), runId: run.id, accountId: account.id, model: 'model-a',
      inputTokens: null, outputTokens: 30, providerCallId: 'gen-stat-2',
      providerCostMicros: null, billingMultiplier: null, occurredAt: new Date() },
    { eventId: randomUUID(), runId: otherRun.id, accountId: account.id, model: 'outside',
      inputTokens: 9999, occurredAt: new Date() },
  ] });
  const team = await prisma.team.create({ data: { userId: admin.id, projectId: project.id, name: `fixture-${admin.id}` } });
  const execution = await prisma.teamExecution.create({ data: {
    teamId: team.id, state: 'WORK', data: { leaderBotId: bot.id, items: [{ key: 'review-key', taskId: task.id }] },
  } });
  const attempt = await prisma.teamExecutionAttempt.create({ data: {
    executionId: execution.id, taskId: task.id, itemKey: 'review-key', attemptNumber: 1,
    status: 'COMPLETED', prompt: 'fixture prompt', branch: 'ccc/source-attempt',
    baseSha: 'a'.repeat(40), externalRunId: run.id,
    createdAt: new Date(Date.now() - 1000),
    evidence: { report: { tests: [{ command: 'npm test', result: 'passed' }] } },
  } });
  const legacyAttempt = await prisma.teamExecutionAttempt.create({ data: {
    executionId: execution.id, taskId: task.id, itemKey: 'review-key', attemptNumber: 2,
    status: 'COMPLETED', prompt: 'legacy provider fixture', branch: 'ccc/legacy-attempt',
    baseSha: 'b'.repeat(40), externalRunId: 'legacy-provider-run',
    createdAt: new Date(),
  } });
  await prisma.aiBudgetPeriod.upsert({ where: { month: '2026-12' }, create: { month: '2026-12' }, update: {} });
  await prisma.aiAnalysis.create({ data: {
    userId: admin.id, projectId: project.id, teamId: team.id, kind: 'TEAM_COORDINATION',
    requestKey: randomUUID(), inputFingerprint: 'a'.repeat(64), model: 'leader-model',
    budgetMonth: '2026-12', inputTokens: 50, outputTokens: 10, estimatedCostMicros: 25000,
    inputContext: { executionId: execution.id, taskKey: 'review-key' },
  } });
  let actor = admin.id;
  const app = Fastify();
  registerAdminRoutes(app, { prisma, authenticate: async () => actor });
  context.after(async () => { await app.close(); await prisma.$disconnect(); });
  actor = other.id;
  assert.equal((await app.inject({ url: '/api/admin/source/statistics' })).statusCode, 403);
  actor = admin.id;
  const response = await app.inject({ url: '/api/admin/source/statistics?page=1' });
  assert.equal(response.statusCode, 200, response.body);
  const data = response.json();
  assert.deepEqual(data.bots.map((item: { id: string }) => item.id), [bot.id]);
  assert.equal(data.totalTasks, 2);
  assert.equal(data.taskCounts.reduce((sum: number, row: { count: number }) => sum + row.count, 0), 2);
  assert.equal(data.tasks[0].runs[0].bot.id, bot.id);
  assert.equal(data.tasks[0].parentTaskId, parentTask.id);
  const returnedAttempt = data.tasks[0].executionAttempts.find(
    (item: { id: string }) => item.id === attempt.id,
  );
  assert.ok(returnedAttempt);
  assert.equal(returnedAttempt.resultSha, null);
  assert.equal(returnedAttempt.evidence.report.tests[0].command, 'npm test');
  assert.equal(data.tasks[0].runs[0].testsPassed, false);
  assert.equal(data.tasks[0].runs[0].testCommand, 'npm test');
  assert.equal(data.sdkUsage.length, 1);
  assert.equal(data.sdkUsage[0].inputTokens, 100);
  assert.equal(data.sdkUsage[0].inputCalls, 1);
  assert.equal(data.sdkUsage[0].calls, 2);
  assert.equal(data.sdkUsage[0].outputTokens, 50);
  assert.equal(data.sdkUsage[0].providerCostMicros, 1234);
  assert.equal(data.sdkUsage[0].providerCostCalls, 1);
  assert.equal(data.sdkUsage.reduce((sum: number, row: { providerCostMicros: number }) =>
    sum + row.providerCostMicros, 0), 1234);
  assert.equal(data.leaderUsage[0].costMicros, 25000);
  assert.equal(data.leaderTaskUsage[0].taskId, task.id);
  assert.equal(data.leaderTaskUsage[0].costMicros, 25000);
  assert.equal(data.sdkDaily[0].inputTokens, 100);
  assert.equal(data.sdkDaily[0].inputCalls, 1);
  assert.equal(data.sdkDaily[0].calls, 2);
  assert.equal(data.sdkDaily[0].cacheReadTokens, null);
  assert.equal(data.sdkDaily[0].providerCostMicros, 1234);
  assert.equal(data.sdkDaily[0].providerCostCalls, 1);
  assert.equal(data.leaderDaily[0].costMicros, 25000);
  assert.equal(data.runUsage[0].runId, run.id);
  assert.equal(data.runUsage[0].inputCalls, 1);
  assert.equal(data.runUsage[0].calls, 2);
  assert.equal(data.runUsage[0].providerCostMicros, 1234);
  assert.equal(data.runUsage[0].providerCostCalls, 1);
  assert.equal(data.attemptUsage.length, 1);
  assert.equal(data.attemptUsage[0].attemptId, attempt.id);
  assert.equal(data.attemptUsage[0].taskId, task.id);
  assert.equal(data.attemptUsage[0].botId, bot.id);
  assert.equal(data.attemptUsage[0].runId, run.id);
  assert.equal(data.attemptUsage[0].attemptNumber, 1);
  assert.equal(data.attemptUsage[0].calls, 2);
  assert.equal(data.attemptUsage[0].providerCostMicros, 1234);
  assert.equal(data.attemptUsage[0].providerCostCalls, 1);
  assert.ok(!data.attemptUsage.some((row: { attemptId: string }) => row.attemptId === legacyAttempt.id));
  assert.equal(data.runs[0].errorCode, 'FIXTURE_FAILURE');
  assert.equal(data.runMetrics[0].count, 1);
  assert.equal(data.runMetrics[0].durationSamples, 1);
  assert.ok(data.runMetrics[0].durationSeconds >= 10);
  assert.equal(data.leaderCalls[0].botId, bot.id);
  assert.equal(data.leaderCalls[0].taskId, task.id);
  assert.equal(data.totalLeaderCalls, 1);
  assert.ok(!response.body.includes('inputContext'));
  assert.deepEqual(data.openRouterBalance, { status: 'NOT_CONFIGURED' });

  const oldRun = await prisma.taskRun.create({ data: {
    userId: admin.id, taskId: task.id, botId: bot.id, repository: 'fixture/repo', defaultBranch: 'main',
    status: 'CANCELLED',
    createdAt: new Date('2000-01-01'), queuedAt: new Date('2000-01-01'),
  } });
  await prisma.taskRunUsage.create({ data: {
    eventId: randomUUID(), runId: oldRun.id, accountId: account.id, model: 'old-model',
    inputTokens: 700, occurredAt: new Date('2000-01-01'),
  } });
  await prisma.taskRun.createMany({ data: Array.from({ length: 26 }, () => ({
    userId: admin.id, taskId: task.id, botId: bot.id, repository: 'fixture/repo', defaultBranch: 'main',
    status: 'FAILED' as const,
  })) });
  const recent = (await app.inject({ url: '/api/admin/source/statistics?days=7' })).json();
  assert.equal(recent.totalRuns, 27);
  assert.equal(recent.runs.length, 25);
  assert.equal(recent.tasks[0].runs.length, 5);
  assert.equal(recent.retries.additionalRuns, 26);
  assert.equal(recent.retries.tasksRetried, 1);
  assert.ok(!recent.sdkUsage.some((row: { model: string }) => row.model === 'old-model'));
  const history = (await app.inject({ url: '/api/admin/source/statistics?days=0&runsPage=2' })).json();
  assert.equal(history.totalRuns, 28);
  assert.equal(history.runs.length, 3);
  assert.ok(history.runs.some((row: { id: string }) => row.id === oldRun.id));
  assert.ok(history.runUsage.some((row: { runId: string; inputTokens: number }) => row.runId === oldRun.id && row.inputTokens === 700));
  assert.equal((await app.inject({ url: '/api/admin/source/statistics?days=366' })).statusCode, 400);

  let providerCalls = 0;
  let rejectBalance = false;
  const withBalance = Fastify();
  registerAdminRoutes(withBalance, {
    prisma, authenticate: async () => actor, openRouterManagementKey: 'fixture-management-key',
    providerFetcher: async (target, options) => {
      providerCalls++;
      assert.equal(String(target), 'https://openrouter.ai/api/v1/credits');
      assert.equal(new Headers(options?.headers).get('authorization'), 'Bearer fixture-management-key');
      assert.equal(options?.redirect, 'error');
      return rejectBalance
        ? Response.json({ error: 'secret must not be forwarded' }, { status: 403 })
        : Response.json({ data: { total_credits: 25, total_usage: 4.5 } });
    },
  });
  context.after(() => withBalance.close());
  actor = other.id;
  assert.equal((await withBalance.inject({ url: '/api/admin/source/statistics' })).statusCode, 403);
  assert.equal(providerCalls, 0);
  actor = admin.id;
  const available = await withBalance.inject({ url: '/api/admin/source/statistics' });
  assert.equal(available.statusCode, 200);
  assert.equal(available.headers['cache-control'], 'no-store');
  assert.equal(available.json().openRouterBalance.remainingUsd, 20.5);
  rejectBalance = true;
  const rejected = await withBalance.inject({ url: '/api/admin/source/statistics' });
  assert.equal(rejected.json().openRouterBalance.status, 'ERROR');
  assert.ok(!rejected.body.includes('secret must not be forwarded'));
  assert.ok(!rejected.body.includes('fixture-management-key'));
});
