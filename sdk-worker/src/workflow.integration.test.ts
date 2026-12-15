import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import test from 'node:test';
import Fastify from 'fastify';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../../src/generated/prisma/client.ts';
import { ApiError } from '../../src/http/errors.ts';
import { encryptSecret } from '../../src/security/secrets.ts';
import { registerTaskRunRoutes } from '../../src/workspace/runs.ts';
import { SdkCopilotProvider } from '../../src/workspace/sdk-provider.ts';
import { taskRunnerVersion } from '../../src/workspace/task-runner-health.ts';
import { processTaskRun } from './task-run-jobs.ts';

test('SDK repository workflow persists real stage transitions, reviews, messages and PR without bot accounts', async context => {
  const url = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!url || new URL(url).hostname !== 'workspace-db' || new URL(url).pathname !== '/workspace_integration') {
    throw new Error('Disposable workspace integration database required.');
  }
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: url }) });
  const app = Fastify();
  context.after(async () => { await app.close(); await prisma.$disconnect(); });
  const key = randomBytes(32).toString('base64url');
  const repositoryToken = 'synthetic-project-token-for-sdk-tests';
  const openRouterApiKey = 'synthetic-openrouter-key-for-sdk-tests';
  const user = await prisma.user.create({ data: {} });
  const other = await prisma.user.create({ data: {} });
  const account = await prisma.gitHubAccount.create({ data: {
    userId: user.id, githubUserId: randomUUID(), login: 'synthetic',
    encryptedAccessToken: encryptSecret(repositoryToken, key),
  } });
  const project = await prisma.project.create({ data: {
    userId: user.id, name: 'SDK workflow', repository: 'fixture/sdk',
    repositoryId: '123', defaultBranch: 'main', mainGithubAccountId: account.id,
  } });
  const bot = await prisma.bot.create({ data: {
    userId: user.id, projectId: project.id, repositoryId: '123',
    repository: 'fixture/sdk', defaultBranch: 'main', name: 'SDK bot', systemPrompt: 'Write the requested file.',
    stages: { create: { number: 1, title: 'SDK proof', description: 'Write a greeting.', acceptanceCriteria: ['Exact greeting.'] } },
  }, include: { stages: true } });
  assert.equal('githubAccountId' in bot, false);
  const task = await prisma.projectTask.create({ data: {
    userId: user.id, projectId: project.id, botId: bot.id, githubStageId: bot.stages[0]!.id,
    title: 'SDK proof', description: 'Write dzialam.txt containing działam.',
  } });
  await prisma.sdkTaskRunnerHeartbeat.upsert({
    where: { id: 'local-sdk' },
    create: { id: 'local-sdk', capabilities: ['task-run:ready'], workerVersion: taskRunnerVersion, lastSeenAt: new Date() },
    update: { capabilities: ['task-run:ready'], workerVersion: taskRunnerVersion, lastSeenAt: new Date() },
  });
  const writes: string[] = [];
  let existingBranch = false;
  let branchHead = 'a'.repeat(40);
  const fetcher: typeof fetch = async (input, options) => {
    const path = String(input).replace('https://api.github.com/repos/fixture/sdk', '');
    assert.equal(new Headers(options?.headers).get('authorization'), `Bearer ${repositoryToken}`);
    assert.ok(!JSON.stringify(options).includes(openRouterApiKey));
    if (options?.method) writes.push(`${options.method} ${path}`);
    if (path === `/git/commits/${'a'.repeat(40)}`) return Response.json({ tree: { sha: 'b'.repeat(40) } });
    if (path.startsWith('/git/ref/heads/')) return existingBranch
      ? Response.json({ object: { sha: branchHead } }) : new Response('', { status: 404 });
    if (path === '/pulls') return Response.json({ html_url: 'https://github.com/fixture/sdk/pull/1' });
    return Response.json({ sha: 'c'.repeat(40) });
  };
  app.setErrorHandler((error, _request, reply) => {
    if (!(error instanceof ApiError)) throw error;
    return reply.status(error.statusCode).send({ error: { code: error.code } });
  });
  registerTaskRunRoutes(app, {
    prisma, encryptionKey: () => key, fetcher, executionEnabled: true,
    authenticate: async request => request.headers['x-test-user'] === 'other' ? other.id : user.id,
  });
  const started = await app.inject({ method: 'POST', url: `/api/workspace/tasks/${task.id}/runs`, payload: {} });
  assert.equal(started.statusCode, 202, started.body);
  const id: string = started.json().run.id;
  assert.equal((await app.inject({ method: 'POST', url: `/api/workspace/tasks/${task.id}/runs`, payload: {} })).statusCode, 409);
  assert.equal((await app.inject({ url: `/api/workspace/runs/${id}`, headers: { 'x-test-user': 'other' } })).statusCode, 404);
  const file = { path: 'dzialam.txt', contentBase64: Buffer.from('działam\n').toString('base64'), executable: false };
  const sessionId = randomUUID();
  assert.equal(await processTaskRun({
    prisma, encryptionKey: key, env: {
      SDK_TASK_EXECUTION_ENABLED: 'true', OPENROUTER_API_KEY: openRouterApiKey,
    },
    repositoryReader: async input => {
      assert.equal(input.token, repositoryToken);
      assert.equal(input.repository, 'fixture/sdk');
      return { baseSha: 'a'.repeat(40), files: [] };
    },
    sandboxFactory: () => ({ start: async () => {}, stop: async () => {}, snapshot: async () => [file], request: async () => ({}) }),
    sessionRunner: async input => {
      assert.equal('token' in input, false);
      assert.equal(input.openRouterApiKey, openRouterApiKey);
      assert.ok(!input.prompt.includes(repositoryToken));
      await input.onProgress();
      return { sessionId, testsPassed: true };
    },
  }), true);
  const detail = await app.inject({ url: `/api/workspace/runs/${id}` });
  assert.equal(detail.json().run.status, 'AWAITING_REVIEW');
  assert.equal(detail.json().run.files[0].preview, 'działam\n');
  assert.equal((await prisma.stage.findUniqueOrThrow({ where: { id: task.githubStageId! } })).status, 'WAITING_APPROVAL');
  assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: task.id } })).status, 'IN_PROGRESS');
  const approved = await app.inject({ method: 'POST', url: `/api/workspace/runs/${id}/approve`, payload: {} });
  assert.equal(approved.statusCode, 200, approved.body);
  assert.equal((await prisma.stage.findUniqueOrThrow({ where: { id: task.githubStageId! } })).status, 'APPROVED');
  assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: task.id } })).status, 'COMPLETED');
  assert.match((await prisma.botMessage.findUniqueOrThrow({ where: { eventKey: `sdk-run:${id}:approved` } })).content, /Etap został zatwierdzony, sprawdzony i opublikowany/);
  assert.equal(await prisma.notification.count({ where: { userId: user.id, type: 'SDK_TASK_COMPLETED' } }), 1);
  const pushedRun = await prisma.taskRun.findUniqueOrThrow({ where: { id } });
  assert.equal(pushedRun.status, 'PUSHED');
  assert.equal(pushedRun.branchName, `ccc/run-${id}`);
  assert.ok(pushedRun.pushedCommitSha);
  assert.equal((await app.inject({ method: 'POST', url: `/api/workspace/runs/${id}/pull-request`, payload: {} })).statusCode, 200);
  assert.equal((await prisma.taskRun.findUniqueOrThrow({ where: { id } })).status, 'PR_OPENED');
  assert.ok(writes.every(path => !path.includes('/merge') && !path.includes('/heads/main')));
  const provider = new SdkCopilotProvider(prisma, true);
  assert.equal((await provider.getTask({ repository: 'fixture/sdk', taskId: id, accessToken: repositoryToken })).state, 'completed');
  await assert.rejects(provider.launchTask({ botId: bot.id, repository: 'fixture/sdk', accessToken: repositoryToken, prompt: 'Test', baseBranch: 'main', headBranch: 'main' }), /osobnej gałęzi/);
  const run = await provider.launchTask({
    botId: bot.id, repository: 'fixture/sdk', accessToken: repositoryToken,
    prompt: 'A new bounded task.', baseBranch: 'main', headBranch: 'ccc/sdk-regression', sourceBranch: 'ccc/sdk-regression',
  });
  const persisted = await prisma.taskRun.findUniqueOrThrow({ where: { id: run.id } });
  assert.equal(persisted.executionPrompt, 'A new bounded task.');
  assert.equal(persisted.requestedBranch, 'ccc/sdk-regression');
  await prisma.taskRun.update({ where: { id: run.id }, data: {
    status: 'APPROVED', changes: [{ ...file, status: 'added', size: Buffer.from('działam\n').length }], baseSha: 'a'.repeat(40),
  } });
  existingBranch = true;
  branchHead = 'd'.repeat(40);
  const stale = await app.inject({ method: 'POST', url: `/api/workspace/runs/${run.id}/push`, payload: {} });
  assert.equal(stale.statusCode, 409, stale.body);
  assert.equal(stale.json().error.code, 'RUN_BRANCH_CHANGED');
  branchHead = 'a'.repeat(40);
  assert.equal((await app.inject({ method: 'POST', url: `/api/workspace/runs/${run.id}/push`, payload: {} })).statusCode, 200);
  assert.ok(writes.includes('PATCH /git/refs/heads/ccc/sdk-regression'));
});
