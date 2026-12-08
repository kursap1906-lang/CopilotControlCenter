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
  const task = await prisma.projectTask.create({ data: {
    userId: admin.id, projectId: project.id, botId: bot.id, title: 'Source task',
  } });
  const otherTask = await prisma.projectTask.create({ data: {
    userId: admin.id, projectId: unrelated.id, botId: unrelatedBot.id, title: 'Other task',
  } });
  const run = await prisma.taskRun.create({ data: {
    userId: admin.id, taskId: task.id, botId: bot.id, repository: 'fixture/repo', defaultBranch: 'main',
  } });
  const otherRun = await prisma.taskRun.create({ data: {
    userId: admin.id, taskId: otherTask.id, botId: unrelatedBot.id, repository: 'fixture/repo', defaultBranch: 'main',
  } });
  await prisma.taskRunUsage.createMany({ data: [
    { eventId: randomUUID(), runId: run.id, accountId: account.id, model: 'model-a',
      inputTokens: 100, outputTokens: 20, billingMultiplier: 0.5, occurredAt: new Date() },
    { eventId: randomUUID(), runId: run.id, accountId: account.id, model: 'model-a',
      inputTokens: null, outputTokens: 30, billingMultiplier: null, occurredAt: new Date() },
    { eventId: randomUUID(), runId: otherRun.id, accountId: account.id, model: 'outside',
      inputTokens: 9999, occurredAt: new Date() },
  ] });
  const team = await prisma.team.create({ data: { userId: admin.id, projectId: project.id, name: `fixture-${admin.id}` } });
  const execution = await prisma.teamExecution.create({ data: {
    teamId: team.id, state: 'WORK', data: { leaderBotId: bot.id, items: [{ key: 'review-key', taskId: task.id }] },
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
  assert.equal(data.totalTasks, 1);
  assert.equal(data.tasks[0].runs[0].bot.id, bot.id);
  assert.equal(data.sdkUsage.length, 1);
  assert.equal(data.sdkUsage[0].inputTokens, 100);
  assert.equal(data.sdkUsage[0].inputCalls, 1);
  assert.equal(data.sdkUsage[0].calls, 2);
  assert.equal(data.sdkUsage[0].outputTokens, 50);
  assert.equal(data.leaderUsage[0].costMicros, 25000);
  assert.equal(data.leaderTaskUsage[0].taskId, task.id);
  assert.equal(data.leaderTaskUsage[0].costMicros, 25000);
  assert.deepEqual(data.openRouterBalance, { status: 'NOT_CONFIGURED' });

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
