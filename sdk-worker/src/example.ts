import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { setTimeout as delay } from 'node:timers/promises';
import { config } from 'dotenv';
import { fileURLToPath } from 'node:url';
import { approvedRepository, redactError } from './isolation.ts';

config({ path: fileURLToPath(new URL('../../.env.sdk-worker', import.meta.url)), quiet: true });
const { prisma } = await import('../../src/db/prisma.ts');
const { createApp } = await import('../../src/app.ts');
const { parseConfig } = await import('../../src/config.ts');
const { createRandomToken, hashToken, decryptSecret } = await import('../../src/security/secrets.ts');
const { runChangesSchema } = await import('../../src/workspace/run-shared.ts');
const { taskRunnerReady } = await import('../../src/workspace/task-runner-health.ts');

let app: ReturnType<typeof createApp> | undefined;
let sessionId: string | undefined;
let runId: string | undefined;
let repositoryToken = '';
let phase = 'authorization';
try {
  if (process.env.CCC_APPROVED_SDK_EXAMPLE !== approvedRepository ||
      process.env.CCC_APPROVED_SDK_EXAMPLE_PUBLISH !== 'true' || !process.env.CCC_SDK_EXAMPLE_ACCOUNT_ID) {
    throw new Error('Explicit repository, publication and owner account authorization required.');
  }
  const account = await prisma.gitHubAccount.findUniqueOrThrow({ where: { id: process.env.CCC_SDK_EXAMPLE_ACCOUNT_ID } });
  assert.equal(account.login, 'kursap1906-lang');
  assert.equal(account.status, 'ACTIVE');
  const owner = await prisma.user.findUniqueOrThrow({ where: { id: account.userId } });
  assert.equal(owner.lockedAt, null);
  assert.ok(taskRunnerReady(await prisma.sdkTaskRunnerHeartbeat.findUnique({ where: { id: 'local-sdk' } })));
  const appConfig = parseConfig({
    ...process.env, NODE_ENV: 'test', SDK_TASK_EXECUTION_ENABLED: 'true',
    OPENAI_ANALYSIS_ENABLED: 'false', SDK_METADATA_ENABLED: 'false',
  });
  assert.ok(appConfig.APP_ENCRYPTION_KEY);
  repositoryToken = decryptSecret(account.encryptedAccessToken, appConfig.APP_ENCRYPTION_KEY);
  const github = async (path: string) => {
    const response = await fetch(`https://api.github.com/repos/${approvedRepository}${path}`, {
      headers: { authorization: `Bearer ${repositoryToken}`, accept: 'application/vnd.github+json' },
      signal: AbortSignal.timeout(30_000),
    });
    if (!response.ok) throw new Error(`Example GitHub verification HTTP ${response.status}.`);
    return response.json();
  };
  const repository = await github('');
  const initialMain = await github(`/git/ref/heads/${repository.default_branch}`);
  const authToken = createRandomToken();
  const csrfToken = createRandomToken();
  const session = await prisma.authSession.create({ data: {
    userId: account.userId, tokenHash: hashToken(authToken), csrfTokenHash: hashToken(csrfToken),
    expiresAt: new Date(Date.now() + 15 * 60_000),
  } });
  sessionId = session.id;
  app = createApp({ prisma, config: appConfig });
  const headers = { authorization: `Bearer ${authToken}`, 'x-csrf-token': csrfToken };
  const post = async (path: string, payload: Record<string, unknown> = {}) => {
    const response = await app!.inject({ method: 'POST', url: `/api${path}`, headers, payload });
    if (response.statusCode >= 300) {
      throw new Error(`Example API ${path}: HTTP ${response.statusCode}, code ${response.json().error?.code ?? 'UNKNOWN'}.`);
    }
    return response.json();
  };
  const suffix = randomUUID().slice(0, 8);
  const directory = `sdk-example-${suffix}`;
  const filename = `${directory}/dzialam.txt`;
  const testPath = `${directory}/dzialam.test.cjs`;
  phase = 'creating-project';
  const { project } = await post('/workspace/projects', {
    name: `Copilot SDK — przykład ${suffix}`, repository: approvedRepository, githubAccountId: account.id,
    description: 'Jeden bot SDK: utworzenie pliku, rzeczywisty test, wiadomość zwrotna i zatwierdzenie etapu.',
  });
  const { bot } = await post('/bots', {
    name: `Bot SDK ${suffix}`, projectId: project.id,
    systemPrompt: 'Realizuj wyłącznie opisany przykład. Zapisz pliki przez narzędzia SDK, uruchom test Node i nie deklaruj nieuruchomionych testów. Nie zmieniaj innych plików.',
    stages: [{
      number: 1, title: 'Potwierdzenie działania Copilot SDK',
      description: `Create exactly two new files. Write ${filename} with exact UTF-8 bytes "działam\\n" (one newline). Write ${testPath} as a Node CommonJS test using node:test and node:assert/strict; read dzialam.txt relative to __dirname with node:fs and assert its exact UTF-8 content equals "działam\\n". Run the provided Node test tool with the explicit path ${testPath}. Do not change any other files, install anything, push, create PRs or merge. Only report completion after the actual test passes.`,
      acceptanceCriteria: ['Plik zawiera dokładnie działam i znak nowej linii.', 'Rzeczywisty test Node przechodzi.', 'Zmiany ograniczone do dwóch nowych plików.'],
    }],
  });
  const stageId: string = bot.stages[0].id;
  const task = await prisma.projectTask.findUniqueOrThrow({ where: { githubStageId: stageId } });
  phase = 'running-sdk';
  const started = await post(`/workspace/tasks/${task.id}/runs`);
  runId = started.run.id;
  const deadline = Date.now() + 7 * 60_000;
  let run = await prisma.taskRun.findUniqueOrThrow({ where: { id: runId! } });
  while (['QUEUED', 'RUNNING'].includes(run.status) && Date.now() < deadline) {
    await delay(2000);
    run = await prisma.taskRun.findUniqueOrThrow({ where: { id: runId! } });
  }
  assert.equal(run.status, 'AWAITING_REVIEW', `SDK execution did not produce a reviewable result (${run.status}, ${run.errorCode}).`);
  assert.equal(run.testsPassed, true);
  assert.match(run.sessionId ?? '', /^[a-f0-9-]{36}$/);
  const changes = runChangesSchema.parse(run.changes);
  assert.deepEqual(changes.map(change => change.path).sort(), [filename, testPath].sort());
  assert.ok(changes.every(change => change.status === 'added'));
  const greeting = changes.find(change => change.path === filename)!;
  assert.equal(Buffer.from(greeting.contentBase64!, 'base64').toString('utf8'), 'działam\n');
  phase = 'review-and-publication';
  await post(`/workspace/runs/${runId}/approve`);
  const pushed = await post(`/workspace/runs/${runId}/push`);
  const published = await post(`/workspace/runs/${runId}/pull-request`);
  const commitSha: string = pushed.commitSha;
  const file = await github(`/contents/${filename}?ref=${commitSha}`);
  assert.equal(Buffer.from(file.content, 'base64').toString('utf8'), 'działam\n');
  const mainAfter = await github(`/git/ref/heads/${repository.default_branch}`);
  assert.equal(mainAfter.object.sha, initialMain.object.sha, 'Main changed during verification; no merge was authorized.');
  assert.equal((await prisma.stage.findUniqueOrThrow({ where: { id: stageId } })).status, 'APPROVED');
  assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: task.id } })).status, 'COMPLETED');
  const message = await prisma.botMessage.findUniqueOrThrow({ where: { eventKey: `sdk-run:${runId}:approved` } });
  assert.match(message.content, /Etap został ukończony/);
  const notification = await prisma.notification.findFirstOrThrow({
    where: { userId: account.userId, botId: bot.id, type: 'SDK_TASK_COMPLETED' },
  });
  const result = {
    verified: true, repository: approvedRepository, projectId: project.id, botId: bot.id, botCount: 1,
    taskId: task.id, stageId, stageStatus: 'APPROVED', taskStatus: 'COMPLETED',
    runId, sdkSessionId: run.sessionId, testsPassed: run.testsPassed,
    file: filename, content: 'działam\n', commitSha, pullRequestUrl: published.run.pullRequestUrl,
    messageId: message.id, message: message.content, notificationId: notification.id,
    mainUnchanged: true, merged: false, verifiedAt: new Date().toISOString(),
  };
  await prisma.auditEvent.create({ data: {
    userId: account.userId, botId: bot.id, action: 'SDK_EXAMPLE_VERIFIED', targetType: 'TaskRun', targetId: runId!,
    details: result,
  } });
  console.log(JSON.stringify(result));
} catch (error) {
  if (runId) {
    await prisma.taskRun.updateMany({
      where: { id: runId, status: { in: ['QUEUED', 'RUNNING'] } }, data: { cancelRequested: true },
    });
  }
  const message = redactError(error, repositoryToken);
  const providerKey = process.env.OPENROUTER_API_KEY;
  console.error(JSON.stringify({
    verified: false, phase, runId,
    error: providerKey ? message.replaceAll(providerKey, '[REDACTED]') : message,
  }));
  process.exitCode = 1;
} finally {
  if (sessionId) await prisma.authSession.update({ where: { id: sessionId }, data: { revokedAt: new Date() } });
  await app?.close();
  await prisma.$disconnect();
}
