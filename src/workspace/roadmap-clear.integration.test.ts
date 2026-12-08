import assert from 'node:assert/strict';
import test from 'node:test';
import { randomUUID } from 'node:crypto';
import Fastify from 'fastify';
import { z } from 'zod';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { copilotCapabilities } from '../github/copilot-provider.ts';
import { registerAnalysisRoutes } from '../ai/routes.ts';
import { loadTeamAnalysisSource } from '../ai/team-analysis.ts';
import { registerTeamExecution } from './team-execution.ts';
import { executionDataSchema } from './team-execution-state.ts';

test('clearing a roadmap deletes only unstarted tasks and rebuild reservations clear atomically exactly once', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' ||
      new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable workspace integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 1_000_000_000 } } } });
  const outsider = await prisma.user.create({ data: {} });
  const account = await prisma.gitHubAccount.create({ data: {
    userId: user.id, githubUserId: randomUUID(), login: 'synthetic', encryptedAccessToken: 'unused',
  } });
  const project = await prisma.project.create({ data: { userId: user.id, name: 'Clear fixture' } });
  const team = await prisma.team.create({ data: {
    userId: user.id, projectId: project.id, name: 'Clear fixture',
    roadmap: [{ id: 'old', title: 'Old stage', status: 'APPROVED' }],
  } });
  const otherTeam = await prisma.team.create({ data: { userId: user.id, projectId: project.id, name: 'Keep other team' } });
  const bot = await prisma.bot.create({ data: {
    userId: user.id, projectId: project.id, name: 'Synthetic worker',
    repositoryId: '1', repository: 'fixture/repo', defaultBranch: 'main', systemPrompt: 'Synthetic testing only.',
  } });
  await prisma.teamBot.create({ data: { teamId: team.id, botId: bot.id } });
  const createTask = (title: string, extra = {}) => prisma.projectTask.create({ data: {
    userId: user.id, projectId: project.id, teamId: team.id, milestoneId: 'old', botId: bot.id, title, ...extra,
  } });
  const pending = await createTask('Unstarted task');
  const dependent = await createTask('Unstarted dependent');
  await prisma.taskDependency.create({ data: { taskId: dependent.id, dependsOnTaskId: pending.id } });
  const completed = await createTask('Completed history', { status: 'COMPLETED' });
  const started = await createTask('Started history', { status: 'IN_PROGRESS' });
  const prerequisite = await createTask('Prerequisite needed by history');
  const transitive = await createTask('Transitive prerequisite');
  await prisma.taskDependency.createMany({ data: [
    { taskId: completed.id, dependsOnTaskId: prerequisite.id },
    { taskId: prerequisite.id, dependsOnTaskId: transitive.id },
  ] });
  const externalPrerequisite = await createTask('Prerequisite for another team');
  const otherTask = await createTask('Other team task', { teamId: otherTeam.id, milestoneId: null });
  await prisma.taskDependency.create({ data: { taskId: otherTask.id, dependsOnTaskId: externalPrerequisite.id } });
  const priorRunTask = await createTask('Task with run history');
  const historicalTask = await createTask('Task referenced by execution history');
  const stage = await prisma.stage.create({ data: {
    botId: bot.id, number: 1, title: 'Linked GitHub stage', description: 'History fixture', acceptanceCriteria: [],
  } });
  const githubTask = await createTask('Task linked to GitHub', { githubStageId: stage.id });
  const run = await prisma.taskRun.create({ data: {
    userId: user.id, taskId: priorRunTask.id, botId: bot.id,
    repository: 'fixture/repo', defaultBranch: 'main', status: 'FAILED',
  } });
  const execution = await prisma.teamExecution.create({ data: {
    teamId: team.id, state: 'ERROR', data: executionDataSchema.parse({
      repository: 'fixture/repo', accountId: account.id, baseBranch: 'main', baseSha: 'a'.repeat(40),
      testBranch: 'test', leaderBotId: bot.id, leaderBranch: 'leader',
      phase: 'STOPPED', events: [], items: [{
        key: 'history', taskId: historicalTask.id, botId: bot.id, title: historicalTask.title,
        description: 'Synthetic historical task description retained for execution history.',
        dependsOn: [], approval: 'owner', state: 'PENDING', branch: 'historical-branch',
      }],
    }),
  } });
  const app = Fastify();
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ error: { code: error.code } });
    throw error;
  });
  const authenticate = async (request: { headers: Record<string, unknown> }) =>
    request.headers['x-fixture-user'] === 'outsider' ? outsider.id : user.id;
  const controller = registerTeamExecution(app, {
    prisma, authenticate, encryptionKey: () => '', assertStart: async () => {},
    fetcher: async () => { throw new Error('No external requests in roadmap-clear tests.'); },
    copilotProvider: {
      capabilities: copilotCapabilities,
      launchTask: async () => { throw new Error('Clearing never starts an agent.'); },
      getTask: async () => { throw new Error('Clearing never contacts an agent.'); },
    },
  }, false);
  registerAnalysisRoutes(app, { prisma, enabled: () => true, authenticate });
  context.after(async () => {
    await controller.stop();
    await app.close();
    await prisma.aiAnalysis.updateMany({ where: { userId: user.id, status: 'QUEUED' }, data: {
      status: 'FAILED', errorCode: 'SYNTHETIC_TEST_END', errorMessage: 'Synthetic queued job was never dispatched.',
    } });
    await prisma.$disconnect();
  });
  const path = `/api/workspace/teams/${team.id}/roadmap`;
  const version = async () => (await app.inject({ url: path })).json().version;
  const clear = (value: string) => app.inject({ method: 'POST', url: `${path}/clear`, payload: { version: value, confirmed: true } });
  const initialVersion = await version();
  assert.equal((await app.inject({ method: 'POST', url: `${path}/clear`, payload: { version: initialVersion } })).statusCode, 400);
  assert.equal((await app.inject({ method: 'POST', url: `${path}/clear`,
    headers: { 'x-fixture-user': 'outsider' }, payload: { version: initialVersion, confirmed: true } })).statusCode, 404);
  assert.equal((await clear('2000-01-01T00:00:00.000Z')).json().error.code, 'ROADMAP_CHANGED');
  assert.equal((await clear(initialVersion)).json().error.code, 'TASK_CONTROLLED_BY_TEAM');
  const stopped = await prisma.teamExecution.update({ where: { id: execution.id }, data: { state: 'STOPPED' } });
  await prisma.taskRun.update({ where: { id: run.id }, data: { status: 'RUNNING' } });
  assert.equal((await clear(initialVersion)).json().error.code, 'ROADMAP_ACTIVE');
  const restoredRun = await prisma.taskRun.update({ where: { id: run.id }, data: { status: 'FAILED' } });
  const budgetMonth = '2034-01';
  await prisma.aiBudgetPeriod.upsert({ where: { month: budgetMonth }, create: { month: budgetMonth }, update: {} });
  const active = await prisma.aiAnalysis.create({ data: {
    userId: user.id, teamId: team.id, projectId: project.id, kind: 'TEAM_TASKS',
    model: 'synthetic', requestKey: randomUUID(), inputFingerprint: 'a'.repeat(64), budgetMonth,
  } });
  assert.equal((await clear(initialVersion)).json().error.code, 'AI_ANALYSIS_ACTIVE');
  await prisma.aiAnalysis.delete({ where: { id: active.id } });
  const oldChat = await prisma.aiAnalysis.create({ data: {
    userId: user.id, teamId: team.id, projectId: project.id, kind: 'TEAM_TASKS', status: 'COMPLETED',
    model: 'synthetic', requestKey: randomUUID(), inputFingerprint: 'a'.repeat(64), budgetMonth,
    inputContext: { chatMode: true, instructions: 'Obsolete chat instructions' }, result: { summary: 'Obsolete plan' },
    reservedCostMicros: 0, estimatedCostMicros: 0,
  } });
  const cleared = await clear(initialVersion);
  assert.equal(cleared.statusCode, 200, cleared.body);
  assert.equal(cleared.json().deletedTasks, 2);
  assert.equal(cleared.json().preservedTasks, 8);
  assert.deepEqual((await app.inject({ url: path })).json().roadmap, []);
  assert.equal(await prisma.projectTask.count({ where: { id: { in: [pending.id, dependent.id] } } }), 0);
  for (const task of [completed, started, prerequisite, transitive, externalPrerequisite, priorRunTask, historicalTask, githubTask]) {
    const saved = await prisma.projectTask.findUniqueOrThrow({ where: { id: task.id } });
    assert.equal(saved.milestoneId, null);
    assert.equal(saved.status, task.status);
    assert.equal(saved.description, task.description);
  }
  assert.deepEqual(await prisma.projectTask.findUniqueOrThrow({ where: { id: otherTask.id } }), otherTask);
  assert.deepEqual(await prisma.taskRun.findUniqueOrThrow({ where: { id: run.id } }), restoredRun);
  assert.equal(await prisma.taskDependency.count({ where: { taskId: { in: [completed.id, prerequisite.id, otherTask.id] } } }), 3);
  assert.deepEqual(await prisma.teamExecution.findUniqueOrThrow({ where: { id: execution.id } }), stopped);
  const audit = await prisma.auditEvent.findFirstOrThrow({ where: { action: 'ROADMAP_CLEARED', targetId: team.id } });
  const details = z.object({
    previousRoadmap: z.array(z.object({ id: z.string() })),
    deletedTasks: z.array(z.object({ id: z.string(), title: z.string() })),
    preservedTaskIds: z.array(z.string()),
  }).parse(audit.details);
  assert.equal(details.previousRoadmap[0]!.id, 'old');
  assert.deepEqual(new Set(details.deletedTasks.map(task => task.id)), new Set([pending.id, dependent.id]));
  assert.ok(details.preservedTaskIds.includes(historicalTask.id));
  assert.equal((await clear(initialVersion)).statusCode, 409);

  await prisma.team.update({ where: { id: team.id }, data: { roadmap: [{ id: 'new-old', title: 'Replace me' }] } });
  const removable = await createTask('Remove before new analysis', { milestoneId: 'new-old' });
  const body = { requestKey: randomUUID(), autoApply: true, resetRoadmap: true, roadmapVersion: await version() };
  const analysisPath = `/api/workspace/teams/${team.id}/analyses`;
  assert.equal((await app.inject({ method: 'POST', url: analysisPath, payload: { ...body, chatMode: true } })).statusCode, 400);
  assert.equal((await app.inject({ method: 'POST', url: analysisPath, payload: { ...body, resetRoadmap: false } })).statusCode, 400);
  await prisma.aiCostPolicy.create({ data: { userId: user.id, analysisActionLimitMicros: 0 } });
  await prisma.tokenWallet.update({ where: { userId: user.id }, data: { balanceMicros: 0 } });
  const disabled = await app.inject({ method: 'POST', url: analysisPath, payload: body });
  assert.equal(disabled.json().error.code, 'TOKENS_INSUFFICIENT');
  assert.ok(await prisma.projectTask.findUnique({ where: { id: removable.id } }), 'Failed reservation rolls back clearing.');
  assert.equal((await app.inject({ url: path })).json().roadmap.length, 1);
  await prisma.tokenWallet.update({ where: { userId: user.id }, data: { balanceMicros: 1_000_000_000 } });
  const [reserved, concurrent] = await Promise.all([
    app.inject({ method: 'POST', url: analysisPath, payload: body }),
    app.inject({ method: 'POST', url: analysisPath, payload: body }),
  ]);
  assert.ok([reserved, concurrent].every(response => [200, 202].includes(response.statusCode)),
    `${reserved.body}\n${concurrent.body}`);
  assert.ok([reserved, concurrent].some(response => response.statusCode === 202));
  assert.equal(concurrent.json().analysis.id, reserved.json().analysis.id);
  assert.equal(await prisma.projectTask.findUnique({ where: { id: removable.id } }), null);
  assert.deepEqual((await app.inject({ url: path })).json().roadmap, []);
  const job = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: reserved.json().analysis.id } });
  assert.equal(z.object({ conversation: z.unknown().optional() }).parse(job.inputContext).conversation, undefined,
    'A fresh document analysis does not inherit obsolete chat instructions.');
  assert.ok(await prisma.aiAnalysis.findUnique({ where: { id: oldChat.id } }), 'Previous analysis history remains intact.');
  const source = await loadTeamAnalysisSource(prisma, user.id, team.id);
  assert.equal(job.inputFingerprint, source.fingerprint, 'The worker receives the post-clear source fingerprint.');
  assert.equal(job.status, 'QUEUED');
  const afterClear = await createTask('Created after accepted request', { milestoneId: null });
  const replay = await app.inject({ method: 'POST', url: analysisPath, payload: body });
  assert.equal(replay.statusCode, 200);
  assert.equal(replay.json().analysis.id, job.id);
  assert.ok(await prisma.projectTask.findUnique({ where: { id: afterClear.id } }), 'Replaying a lost response must not clear again.');
  assert.equal(await prisma.auditEvent.count({ where: { action: 'ROADMAP_CLEARED', targetId: team.id } }), 2);
});
