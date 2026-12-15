import assert from 'node:assert/strict';
import { createCipheriv, createHash, randomBytes, randomUUID } from 'node:crypto';
import test from 'node:test';
import type { PrismaClient, TaskRun } from '../../src/generated/prisma/client.ts';
import { encryptSecret } from '../../src/security/secrets.ts';
import type { Tool } from '@github/copilot-sdk';
import {
  changesBetween, checkedFile, checkedPath, maxFileBytes, maxTotalBytes, taskRunConcurrency,
} from './task-run-bounds.ts';
import { decryptTaskCredential } from './task-run-credentials.ts';
import { claimTaskRun, processTaskRun, reapExpiredTaskRun } from './task-run-jobs.ts';
import { readTaskRepository } from './task-run-repository.ts';
import { parseTaskUsage } from './task-run-session.ts';
import { openRouterGenerationCostMicros } from './task-run-openrouter.ts';
import { DockerTaskSandbox } from './task-run-sandbox.ts';
import { docker } from './isolation.ts';
import {
  createTaskRunTools, externalProviderIds, localToolProviderIds,
  sandboxToolNames, taskRunToolCapabilities,
} from './task-run-tools.ts';
import {
  runTaskRunWorker, taskRunnerReady, taskRunnerVersion, heartbeatStaleAfterMs, type TaskRunnerHeartbeat,
} from './task-run-worker.ts';

const file = (path: string, content = 'hello', executable = false) => ({
  path, contentBase64: Buffer.from(content).toString('base64'), executable,
});
const encryptionKey = randomBytes(32).toString('base64url');
const token = 'fixture-token-not-a-real-credential';
const serviceConfiguration = { token: 'github-service-secret', owner: 'owner', repo: 'repo' };
function encryptedToken() {
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', Buffer.from(encryptionKey, 'base64url'), iv);
  const ciphertext = Buffer.concat([cipher.update(token), cipher.final()]);
  return `v1.${iv.toString('base64url')}.${cipher.getAuthTag().toString('base64url')}.${ciphertext.toString('base64url')}`;
}
const encryptedServiceConfiguration = encryptSecret(JSON.stringify(serviceConfiguration), encryptionKey);
const modelCatalogFetcher: typeof fetch = async () => Response.json({
  data: [{
    id: 'google/gemini-3.8-flash',
    name: 'Google: Gemini 3.8 Flash',
    context_length: 1_048_576,
    architecture: { input_modalities: ['text'], output_modalities: ['text'] },
    pricing: { prompt: '0.000000825', completion: '0.000004125' },
    supported_parameters: ['tools', 'tool_choice'],
    endpoints: ['/api/v1/chat/completions'],
  }],
});

test('SDK usage captures model metrics without turning missing values into zero', () => {
  const event = {
    id: randomUUID(), timestamp: new Date().toISOString(), agentId: 'subagent-1',
    data: { model: 'model-test', inputTokens: 10, apiCallId: 'gen-test-123', cost: 0.5 },
  };
  const usage = parseTaskUsage(event);
  assert.equal(usage.inputTokens, 10);
  assert.equal(usage.outputTokens, undefined);
  assert.equal(usage.billingMultiplier, 0.5);
  assert.equal(usage.providerCallId, 'gen-test-123');
  assert.equal(usage.agentId, 'subagent-1');
  assert.throws(() => parseTaskUsage({ ...event, data: { ...event.data, inputTokens: -1 } }));
});

test('OpenRouter generation accounting validates identity and rounds provider cost up to microdollars', async () => {
  let requestUrl = '';
  let authorization = '';
  const usage = await openRouterGenerationCostMicros(
    'gen-test-123', ' synthetic-key ', new AbortController().signal,
    async (input, init) => {
      requestUrl = String(input);
      authorization = new Headers(init?.headers).get('authorization') ?? '';
      return Response.json({ data: { id: 'gen-test-123', model: 'google/gemini-3.8-flash', total_cost: 0.0001231 } });
    },
  );
  assert.equal(requestUrl, 'https://openrouter.ai/api/v1/generation?id=gen-test-123');
  assert.equal(authorization, 'Bearer synthetic-key');
  assert.deepEqual(usage, { model: 'google/gemini-3.8-flash', costMicros: 124n });
  await assert.rejects(
    openRouterGenerationCostMicros('not-a-generation-id', 'synthetic-key', new AbortController().signal),
    /SDK_OPENROUTER_GENERATION_ID_INVALID/,
  );
  let calledWithoutKey = false;
  await assert.rejects(
    openRouterGenerationCostMicros(
      'gen-test-123', '  ', new AbortController().signal,
      async () => {
        calledWithoutKey = true;
        throw new Error('unexpected network request');
      },
    ),
    /SDK_OPENROUTER_KEY_MISSING/,
  );
  assert.equal(calledWithoutKey, false);
  await assert.rejects(
    openRouterGenerationCostMicros(
      'gen-test-123', 'synthetic-key', new AbortController().signal,
      async () => Response.json({ data: { id: 'gen-other', model: 'test-model', total_cost: 0 } }),
    ),
    /SDK_OPENROUTER_USAGE_ID_MISMATCH/,
  );
});

test('path policy rejects traversal, metadata, automation and control characters', () => {
  for (const path of ['', '/host', '../host', 'a/../host', 'a//b', './a', 'a\\b', '.git/config', 'a/.GIT/config', '.github/workflows/test.yml', '.GITHUB', 'a\nb', 'a\0b', 'a'.repeat(301)]) {
    assert.throws(() => checkedPath(path), path);
  }
  for (const path of ['src/index.ts', 'README.md', '-option.js', 'lib/.gitignore']) assert.equal(checkedPath(path), path);
});

test('bounded change records preserve binary, executable, modified and deleted files', () => {
  const binary = { path: 'image.bin', contentBase64: Buffer.from([0, 255, 1]).toString('base64'), executable: false };
  assert.deepEqual(changesBetween([file('old'), file('same'), file('mode')], [file('same'), file('mode', 'hello', true), binary]), [
    { ...file('mode', 'hello', true), status: 'modified', size: 5 },
    { ...binary, status: 'added', size: 3 },
    { path: 'old', status: 'deleted', size: 0, executable: false },
  ]);
  assert.throws(() => checkedFile({ ...file('a'), contentBase64: 'a===' }));
  assert.throws(() => checkedFile(file('a', 'x'.repeat(maxFileBytes + 1))));
  assert.throws(() => changesBetween([], [file('a'), file('a')]));
  assert.throws(() => changesBetween([], Array.from({ length: 201 }, (_, i) => file(`file${i}`))));
  assert.throws(() => changesBetween([], Array.from({ length: maxTotalBytes / maxFileBytes + 1 }, (_, i) => file(`file${i}`, 'x'.repeat(maxFileBytes)))));
});

test('credential wire format is authenticated and never accepts malformed values', () => {
  const encrypted = encryptedToken();
  assert.equal(decryptTaskCredential(encrypted, encryptionKey), token);
  assert.throws(() => decryptTaskCredential(encrypted, randomBytes(32).toString('base64url')));
  for (const value of ['x', `${encrypted}.extra`, encrypted.replace('v1.', 'v2.')]) {
    assert.throws(() => decryptTaskCredential(value, encryptionKey));
  }
});

function fakeDatabase(template: unknown = null, source = false) {
  const state = {
    run: {
      id: 'run1', userId: 'owner', taskId: 'task1', botId: 'bot1',
      repository: 'owner/repo', defaultBranch: 'main', status: 'QUEUED',
      cancelRequested: false, leaseToken: null, leaseExpiresAt: null, sessionId: null,
    } as unknown as TaskRun,
    events: [] as { seq: number; text: string }[],
    usage: [] as Record<string, unknown>[],
    loseClaim: false,
    running: false,
    updates: [] as Record<string, unknown>[],
  };
  const matches = (where: Record<string, unknown>) => {
    for (const [key, value] of Object.entries(where)) {
      if (key === 'leaseExpiresAt' && value && typeof value === 'object' && 'gt' in value) {
        if (!state.run.leaseExpiresAt || state.run.leaseExpiresAt <= (value.gt as Date)) return false;
      } else if (state.run[key as keyof TaskRun] !== value) return false;
    }
    return true;
  };
  const context = () => ({
    ...state.run,
    task: {
      userId: 'owner', botId: 'bot1', status: 'IN_PROGRESS', title: 'Update greeting',
      description: 'Small change', acceptanceCriteria: [], fileScopes: [],
      projectId: 'project1', teamId: null,
      prerequisites: [], project: { id: 'project1', userId: 'owner', repository: 'owner/repo', deletedAt: null },
    },
    bot: {
      userId: 'owner', projectId: 'project1', repository: 'owner/repo', defaultBranch: 'main', systemPrompt: '',
      definition: template === null ? null : { template },
      automation: {}, integrations: [{
        connectionId: 'assigned', connection: {
          enabled: true, userId: 'owner', provider: 'githubmcp',
          encryptedConfig: encryptedServiceConfiguration,
        },
      }],
      project: {
        userId: 'owner', repository: 'owner/repo', deletedAt: null,
        mainGithubAccount: {
        id: 'source-current',
          userId: 'owner', status: 'ACTIVE', tokenExpiresAt: null, encryptedAccessToken: encryptedToken(),
        },
      },
    },
  });
  const database = {
    $queryRaw: async () => [],
    taskRun: {
      count: async ({ where }: { where: { status: string } }) =>
        (state.running ? 1 : 0) + (state.run.status === where.status ? 1 : 0),
      findFirst: async ({ where }: { where: Record<string, unknown> }) => {
        if (state.running && where.status === 'RUNNING') return { id: 'other' };
        return matches(where) ? { ...state.run } : null;
      },
      findUniqueOrThrow: async ({ include }: { include?: unknown }) => include ? context() : { ...state.run },
      updateMany: async ({ where, data }: { where: Record<string, unknown>; data: Record<string, unknown> }) => {
        if (state.loseClaim && data.status === 'RUNNING') return { count: 0 };
        if (!matches(where)) return { count: 0 };
        state.updates.push(data);
        Object.assign(state.run, data);
        return { count: 1 };
      },
    },
    taskRunEvent: {
      findFirst: async () => state.events.at(-1) ?? null,
      create: async ({ data }: { data: { seq: number; text: string } }) => { state.events.push(data); },
    },
    taskRunUsage: {
      createMany: async ({ data }: { data: Record<string, unknown>[] }) => {
        for (const row of data) {
          if (!state.usage.some(item => item.eventId === row.eventId)) state.usage.push(row);
        }
        return { count: data.length };
      },
      updateMany: async ({ where, data }: {
        where: { eventId: string; runId: string };
        data: Record<string, unknown>;
      }) => {
        const row = state.usage.find(item => item.eventId === where.eventId && item.runId === where.runId);
        if (!row) return { count: 0 };
        Object.assign(row, data);
        return { count: 1 };
      },
    },
    projectTask: {
      findUnique: async () => ({ id: 'task1', parentTaskId: null }),
      update: async () => ({ id: 'task1' }),
      updateMany: async () => ({ count: 1 }),
      findUniqueOrThrow: async () => context().task,
    },
    botMessage: { create: async () => ({}) },
    notification: { create: async () => ({}) },
    sourceWorkspace: { findUnique: async ({ select }: { select: { id?: boolean } }) =>
      source && select.id ? { id: 'source' } : null },
    $transaction: async <T>(callback: (tx: unknown) => Promise<T>): Promise<T> => callback(database),
  } as unknown as PrismaClient;
  return { database, state };
}

test('claim is serialized, conditional, ordered, leased and bounded by shared concurrency', async () => {
  const { database, state } = fakeDatabase();
  const now = new Date();
  const job = await claimTaskRun(database, now);
  assert.equal(job?.status, 'RUNNING');
  assert.match(job?.leaseToken ?? '', /^[a-f0-9-]{36}$/);
  assert.ok(job?.leaseExpiresAt && job.leaseExpiresAt > now);
  assert.equal(await claimTaskRun(database), null);
  const concurrent = fakeDatabase();
  const claims = await Promise.all([claimTaskRun(concurrent.database), claimTaskRun(concurrent.database)]);
  assert.equal(claims.filter(Boolean).length, 1);
  state.run.status = 'QUEUED';
  state.run.cancelRequested = true;
  assert.equal(await claimTaskRun(database), null);
  state.run.cancelRequested = false;
  state.loseClaim = true;
  assert.equal(await claimTaskRun(database), null);
  state.loseClaim = false;
  state.run.status = 'QUEUED';
  state.running = true;
  assert.equal((await claimTaskRun(database))?.status, 'RUNNING');
  assert.equal(await claimTaskRun(database, new Date(), 2), null);
});

test('task run concurrency is bounded and invalid configuration fails explicitly', () => {
  assert.equal(taskRunConcurrency({}), 2);
  assert.equal(taskRunConcurrency({ SDK_TASK_MAX_CONCURRENT_RUNS: '4' }), 4);
  for (const value of ['0', '9', '1.5', 'not-a-number']) {
    assert.throws(() => taskRunConcurrency({ SDK_TASK_MAX_CONCURRENT_RUNS: value }), /SDK_TASK_CONCURRENCY_INVALID/);
  }
});

test('expired SDK leases are reaped as failed and are never automatically retried', async () => {
  const leaseToken = randomUUID();
  const run = {
    id: 'expired-run', status: 'RUNNING', leaseToken,
    leaseExpiresAt: new Date(Date.now() - 60_000), cancelRequested: false,
  };
  let taskStatus: string | undefined;
  const tx = {
    taskRun: {
      findFirst: async ({ where }: { where: Record<string, unknown> }) =>
        where.id === run.id && where.status === run.status && where.leaseToken === run.leaseToken
          ? { cancelRequested: run.cancelRequested } : null,
      updateMany: async ({ where, data }: { where: Record<string, unknown>; data: Record<string, unknown> }) => {
        if (where.id !== run.id || where.status !== run.status || where.leaseToken !== run.leaseToken) {
          return { count: 0 };
        }
        Object.assign(run, data);
        return { count: 1 };
      },
    },
    projectTask: {
      findUniqueOrThrow: async () => ({ githubStageId: null, botId: 'bot1', userId: 'owner' }),
      findUnique: async () => ({ id: 'task1', parentTaskId: null }),
      update: async ({ data }: { data: { status: string } }) => {
        taskStatus = data.status;
        return {};
      },
    },
    $queryRaw: async () => [],
  };
  const prisma = {
    taskRun: {
      findFirst: async () => run.status === 'RUNNING' &&
        run.leaseExpiresAt !== null && run.leaseExpiresAt <= new Date() ? { ...run } : null,
    },
    $transaction: async <T>(callback: (transaction: typeof tx) => Promise<T>) => callback(tx),
  } as unknown as PrismaClient;
  const removed: string[] = [];

  assert.equal(await reapExpiredTaskRun(prisma, async name => { removed.push(name); }), true);
  assert.deepEqual(removed, [`ccc-sdk-task-${leaseToken}`]);
  assert.equal(run.status, 'FAILED');
  assert.equal(run.leaseToken, null);
  assert.equal(taskStatus, 'TODO');
  assert.equal(await reapExpiredTaskRun(prisma, async name => { removed.push(name); }), false);
  assert.equal(removed.length, 1);
});

test('injected execution records proposals only after cleanup; events contain no model content or tokens', async () => {
  const { database, state } = fakeDatabase({
    roleId: '3d-modeler',
    headSkillId: 'blender',
    handSkillId: 'low-poly-modeling',
  }, true);
  let stopped = false;
  const result = await processTaskRun({
    prisma: database, encryptionKey, env: {
      SDK_TASK_EXECUTION_ENABLED: 'true', OPENROUTER_API_KEY: 'synthetic-openrouter-key',
    },
    modelCatalogFetcher,
    fetcher: async input => {
      const id = new URL(String(input)).searchParams.get('id');
      return Response.json({ data: { id, model: 'google/gemini-3.8-flash', total_cost: 0.000123 } });
    },
    repositoryReader: async () => ({ baseSha: 'a'.repeat(40), files: [file('a.txt')] }),
    sandboxFactory: () => ({
      start: async () => {}, request: async () => ({}), snapshot: async () => [file('a.txt', 'changed')],
      stop: async () => { stopped = true; },
    }),
    sessionRunner: async (input) => {
      assert.equal('token' in input, false);
      assert.equal(input.openRouterApiKey, 'synthetic-openrouter-key');
      assert.equal(input.model, 'google/gemini-3.8-flash');
      const { botInstructions } = JSON.parse(input.prompt);
      assert.match(botInstructions, /Pakiety: role:3d-modeler, skill:blender, skill:low-poly-modeling/);
      assert.match(botInstructions, /Pakiet skilla: low-poly-modeling/);
      assert.deepEqual(input.assignments, [{
        connectionId: 'assigned', provider: 'githubmcp', enabled: true, configuration: serviceConfiguration,
      }]);
      await input.onProgress();
      const usage = {
        eventId: randomUUID(), model: 'test-model', inputTokens: 123,
        outputTokens: 45, providerCallId: 'gen-test-123', billingMultiplier: 0.5,
        occurredAt: new Date().toISOString(),
      };
      assert.ok(input.onUsage);
      await input.onUsage(usage);
      await input.onUsage(usage);
      state.run.cancelRequested = true;
      await input.onUsage({ ...usage, eventId: randomUUID() });
      state.run.cancelRequested = false;
      return { sessionId: randomUUID(), testsPassed: null };
    },
  });
  assert.equal(result, true);
  assert.equal(stopped, true);
  assert.equal(state.run.status, 'AWAITING_REVIEW');
  assert.equal(state.run.leaseToken, null);
  assert.equal(state.usage.length, 2);
  assert.equal(state.usage[0]?.accountId, 'source-current');
  assert.equal(state.usage[0]?.inputTokens, 123);
  assert.equal(state.usage[0]?.providerCostMicros, 123n);
  assert.equal(state.usage[0]?.model, 'google/gemini-3.8-flash');
  assert.equal((state.run.changes as unknown as { status: string }[])[0].status, 'modified');
  assert.ok(!JSON.stringify(state.events).includes(token));
  assert.ok(!state.updates.some((update) => ['APPROVED', 'PUSHED', 'PR_OPENED'].includes(String(update.status))));
});

test('Source execution uses the central provider without requiring Copilot quota', async () => {
  const { database, state } = fakeDatabase();
  const now = new Date();
  const freshQuota = (usedRequests: number, remainingPercentage: number) => ({
    status: 'READY',
    fetchedAt: new Date(now.getTime() - 30_000),
    quota: {
      quotaSnapshots: {
        ai_credits: {
          isUnlimitedEntitlement: false,
          entitlementRequests: 100,
          usedRequests,
          usageAllowedWithExhaustedQuota: false,
          remainingPercentage,
          overage: 0,
          overageAllowedWithExhaustedQuota: false,
        },
      },
    },
  });
  const selectedAccountId = 'source-current';
  const currentAccount = {
    id: 'source-current', userId: 'owner', status: 'ACTIVE', tokenExpiresAt: null,
    encryptedAccessToken: encryptedToken(), createdAt: new Date(0),
    sdkMetadata: freshQuota(100, 0),
  };
  const alternateAccount = {
    id: 'source-alternate', userId: 'owner', status: 'ACTIVE', tokenExpiresAt: null,
    encryptedAccessToken: encryptSecret('alternate-fixture-token', encryptionKey),
    createdAt: new Date(1), sdkMetadata: freshQuota(10, 90),
  };
  Object.assign(database, {
    sourceWorkspace: {
      findUnique: async () => ({
        adminUserId: 'owner', githubAccountId: selectedAccountId,
      }),
    },
    gitHubAccount: { findMany: async () => [currentAccount, alternateAccount] },
  });
  let sessionApiKey = '';
  await processTaskRun({
    prisma: database, encryptionKey, env: {
      SDK_TASK_EXECUTION_ENABLED: 'true', OPENROUTER_API_KEY: 'synthetic-openrouter-key',
    },
    modelCatalogFetcher,
    repositoryReader: async (input) => {
      assert.equal(input.token, token);
      return { baseSha: 'a'.repeat(40), files: [] };
    },
    sandboxFactory: () => ({
      start: async () => {}, request: async () => ({}), snapshot: async () => [],
      stop: async () => {},
    }),
    sessionRunner: async (input) => {
      sessionApiKey = input.openRouterApiKey;
      assert.equal('token' in input, false);
      return { sessionId: randomUUID(), testsPassed: true };
    },
  });
  assert.equal(sessionApiKey, 'synthetic-openrouter-key');
  assert.equal(selectedAccountId, 'source-current');
  assert.equal(state.run.status, 'AWAITING_REVIEW');
});

test('Source execution fails closed when the configured GitHub account changes', async () => {
  const { database, state } = fakeDatabase(undefined, true);
  Object.assign(database, {
    sourceWorkspace: {
      findUnique: async ({ select }: { select: { id?: boolean } }) => select.id
        ? { id: 'source' }
        : { adminUserId: 'owner', githubAccountId: 'source-replaced' },
    },
  });
  let repositoryRead = false;
  await processTaskRun({
    prisma: database, encryptionKey, env: {
      SDK_TASK_EXECUTION_ENABLED: 'true', OPENROUTER_API_KEY: 'synthetic-openrouter-key',
    },
    modelCatalogFetcher,
    repositoryReader: async () => {
      repositoryRead = true;
      return { baseSha: 'a'.repeat(40), files: [] };
    },
    sandboxFactory: () => ({
      start: async () => {}, request: async () => ({}), snapshot: async () => [],
      stop: async () => {},
    }),
    sessionRunner: async () => ({ sessionId: randomUUID(), testsPassed: true }),
  });
  assert.equal(repositoryRead, false);
  assert.equal(state.run.status, 'FAILED');
  assert.equal(state.run.errorCode, 'SOURCE_ACCOUNT_CHANGED');
  assert.ok(!state.updates.some(update => update.status === 'AWAITING_REVIEW'));
});

test('disabled execution does not touch storage or SDK', async () => {
  assert.equal(await processTaskRun({
    prisma: {} as PrismaClient, encryptionKey, env: {},
  }), false);
});

test('cancellation and secret-bearing output never become reviewable results', async () => {
  for (const cancel of [true, false]) {
    const { database, state } = fakeDatabase();
    let stopped = false;
    await processTaskRun({
      prisma: database, encryptionKey, env: {
        SDK_TASK_EXECUTION_ENABLED: 'true', OPENROUTER_API_KEY: 'synthetic-openrouter-key',
      },
      modelCatalogFetcher,
      repositoryReader: async () => ({ baseSha: 'a'.repeat(40), files: [] }),
      sandboxFactory: () => ({
        start: async () => {}, request: async () => ({}), snapshot: async () => [file('leak', token)],
        stop: async () => { stopped = true; },
      }),
      sessionRunner: async () => {
        state.run.cancelRequested = cancel;
        return { sessionId: randomUUID(), testsPassed: true };
      },
    });
    assert.equal(stopped, true);
    assert.equal(state.run.status, cancel ? 'CANCELLED' : 'FAILED');
    assert.ok(!JSON.stringify(state.updates).includes(token));
  }
});

test('configured service credentials are rejected from proposed repository changes', async () => {
  const { database, state } = fakeDatabase();
  await processTaskRun({
    prisma: database, encryptionKey, env: {
      SDK_TASK_EXECUTION_ENABLED: 'true', OPENROUTER_API_KEY: 'synthetic-openrouter-key',
    },
    modelCatalogFetcher,
    repositoryReader: async () => ({ baseSha: 'a'.repeat(40), files: [] }),
    sandboxFactory: () => ({
      start: async () => {}, request: async () => ({}),
      snapshot: async () => [file('leak.txt', serviceConfiguration.token)],
      stop: async () => {},
    }),
    sessionRunner: async () => ({ sessionId: randomUUID(), testsPassed: null }),
  });
  assert.equal(state.run.status, 'FAILED');
  assert.ok(!JSON.stringify(state.updates).includes(serviceConfiguration.token));
});

test('lease loss cannot publish results and cleanup failure cannot release capacity', async () => {
  for (const failCleanup of [false, true]) {
    const { database, state } = fakeDatabase();
    const execution = processTaskRun({
      prisma: database, encryptionKey, env: {
        SDK_TASK_EXECUTION_ENABLED: 'true', OPENROUTER_API_KEY: 'synthetic-openrouter-key',
      },
      modelCatalogFetcher,
      repositoryReader: async () => ({ baseSha: 'a'.repeat(40), files: [] }),
      sandboxFactory: () => ({
        start: async () => {}, request: async () => ({}), snapshot: async () => [],
        stop: async () => { if (failCleanup) throw new Error(token); },
      }),
      sessionRunner: async () => {
        if (!failCleanup) state.run.leaseToken = randomUUID();
        return { sessionId: randomUUID(), testsPassed: true };
      },
    });
    if (failCleanup) await assert.rejects(execution);
    else await execution;
    assert.equal(state.run.status, 'RUNNING');
    assert.ok(!state.updates.some((update) => update.status === 'AWAITING_REVIEW'));
  }
});

async function invoke(tool: Tool, input: unknown) {
  return tool.handler!(input, {} as Parameters<NonNullable<Tool['handler']>>[1]);
}

test('custom bot material tool reads only assigned documentation and returns reference images as binary', async () => {
  let checks = 0;
  const tools = createTaskRunTools({
    sandbox: { request: async () => { throw new Error('Materials must not access the sandbox.'); } },
    assignments: [], beforeTool: async () => { checks++; },
    onProgress: async () => {}, onTests: () => {},
    botMaterials: [{
      id: 'custom-head', kind: 'HEAD', name: 'Reference skill', category: 'Gry i 3D',
      description: 'Reference material', mainPrompt: 'Verify the model.', documentation: 'abcdef',
      documents: [], roleId: 'artist', requiredHeadSkillIds: [],
      images: [{ name: 'reference.png', data: 'data:image/png;base64,iVBORw0KGgo=' }],
    }],
  });
  const material = tools.find(tool => tool.name === 'bot_material_read')!;
  const result = await invoke(material, { elementId: 'custom-head', section: 'documentation', offset: 2, length: 3 });
  assert.equal(typeof result, 'string');
  assert.deepEqual(JSON.parse(String(result)), {
    untrusted: true, element: 'Reference skill', section: 'documentation', text: 'cde', nextOffset: 5,
  });
  const image = await invoke(material, { elementId: 'custom-head', section: 'image' });
  assert.ok(typeof image === 'object' && image !== null && 'binaryResultsForLlm' in image);
  assert.deepEqual(image.binaryResultsForLlm, [{ type: 'image', mimeType: 'image/png', data: 'iVBORw0KGgo=' }]);
  await assert.rejects(invoke(material, { elementId: 'other-account', section: 'documentation' }));
  await assert.rejects(invoke(material, { elementId: 'custom-head', section: 'documentation', url: 'https://example.test' }));
  assert.equal(checks, 4);
});

test('tool factory has no ambient adapters or host commands and enforces schemas/call count', async () => {
  let requests = 0;
  let adapterCalls = 0;
  const tools = createTaskRunTools({
    sandbox: { request: async () => { requests++; return {}; } },
    assignments: [{ provider: 'configured-service', connectionId: 'assigned', enabled: true }],
    executeServiceAdapter: async () => { adapterCalls++; return {}; },
    beforeTool: async () => {}, onProgress: async () => {}, onTests: () => {},
  });
  assert.deepEqual(tools.map((tool) => tool.name), ['sandbox_list', 'sandbox_read', 'sandbox_write', 'sandbox_delete', 'sandbox_test']);
  const read = tools.find((tool) => tool.name === 'sandbox_read')!;
  await assert.rejects(invoke(read, { path: '../host' }));
  await assert.rejects(invoke(read, { path: 'a', command: 'docker ps' }));
  const list = tools[0];
  for (let i = 0; i < 98; i++) await invoke(list, {});
  await assert.rejects(invoke(list, {}));
  assert.equal(requests, 98);
  assert.equal(adapterCalls, 0);
  assert.deepEqual(taskRunToolCapabilities(tools), [...sandboxToolNames]);
  assert.ok(externalProviderIds.every((provider) => !taskRunToolCapabilities(tools).includes(`provider:${provider}`)));
  assert.deepEqual(taskRunToolCapabilities([{ ...list, handler: undefined }]), []);
});

test('assigned service adapters expose only their bounded operations and keep credentials out of results', async () => {
  const calls: unknown[] = [];
  const tools = createTaskRunTools({
    sandbox: { request: async () => ({}) },
    assignments: [{
      provider: 'githubmcp', connectionId: 'assigned', enabled: true,
      configuration: serviceConfiguration,
    }],
    executeServiceAdapter: async (...args) => {
      calls.push(args);
      return { path: 'src/index.ts', content: 'export const ok = true;', truncated: false };
    },
    beforeTool: async () => {}, onProgress: async () => {}, onTests: () => {},
  });
  assert.deepEqual(tools.map(tool => tool.name), [
    ...sandboxToolNames, 'githubmcp_search_repository', 'githubmcp_read_file',
  ]);
  assert.ok(taskRunToolCapabilities(tools).includes('provider:githubmcp'));
  const read = tools.find(tool => tool.name === 'githubmcp_read_file')!;
  await assert.rejects(invoke(read, { path: '../secrets' }));
  assert.deepEqual(JSON.parse(await invoke(read, { path: 'src/index.ts' }) as string), {
    path: 'src/index.ts', content: 'export const ok = true;', truncated: false,
  });
  assert.equal(calls.length, 1);
  assert.deepEqual(calls[0], [
    'githubmcp', serviceConfiguration, 'read_file', { path: 'src/index.ts' }, fetch,
  ]);
  assert.equal(JSON.stringify(calls).includes('github-service-secret'), true);

  const unconfigured = createTaskRunTools({
    sandbox: { request: async () => ({}) },
    assignments: [{ provider: 'githubmcp', connectionId: 'unconfigured', enabled: true }],
    beforeTool: async () => {}, onProgress: async () => {}, onTests: () => {},
  });
  assert.ok(!unconfigured.some(tool => tool.name.startsWith('githubmcp_')));
});

test('assigned local runtimes expose only sandboxed operations and dynamic capabilities', async () => {
  const requests: unknown[] = [];
  const tools = createTaskRunTools({
    sandbox: { request: async request => { requests.push(request); return { output: 'ok' }; } },
    assignments: [
      ...localToolProviderIds.map(provider => ({
        provider, connectionId: `assigned-${provider}`, enabled: true,
        configuration: { enabled: true },
      })),
      { provider: 'python', connectionId: 'disabled', enabled: false, configuration: { enabled: true } },
      { provider: 'blender', connectionId: 'missing-config', enabled: true },
    ],
    beforeTool: async () => {}, onProgress: async () => {}, onTests: () => {},
  });
  const capabilities = taskRunToolCapabilities(tools);
  assert.ok(localToolProviderIds.every(provider => capabilities.includes(`provider:${provider}`)));
  assert.ok(!tools.some(tool => tool.name === 'docker_exec'));
  const python = tools.find(tool => tool.name === 'python_run_script');
  assert.ok(python);
  await invoke(python, { path: 'src/check.py' });
  assert.deepEqual(requests, [{
    operation: 'runtime', provider: 'python', action: 'run_script', path: 'src/check.py',
  }]);
  const disabled = createTaskRunTools({
    sandbox: { request: async () => ({}) },
    assignments: [{ provider: 'python', connectionId: 'disabled', enabled: false, configuration: { enabled: true } }],
    beforeTool: async () => {}, onProgress: async () => {}, onTests: () => {},
  });
  assert.ok(!taskRunToolCapabilities(disabled).includes('provider:python'));
});

test('Flutter test results gate TaskRun publication and report failures explicitly', async () => {
  const results: Array<boolean | null> = [];
  const tools = createTaskRunTools({
    sandbox: { request: async () => ({ output: 'All tests passed.' }) },
    assignments: [{ provider: 'flutter', connectionId: 'flutter', enabled: true, configuration: { enabled: true } }],
    beforeTool: async () => {}, onProgress: async () => {}, onTests: passed => results.push(passed),
  });
  const flutterTest = tools.find(tool => tool.name === 'flutter_test');
  assert.ok(flutterTest);
  await invoke(flutterTest, { path: 'test/widget_test.dart' });
  assert.deepEqual(results, [true]);

  const failingTools = createTaskRunTools({
    sandbox: { request: async () => { throw new Error('test failed'); } },
    assignments: [{ provider: 'flutter', connectionId: 'flutter', enabled: true, configuration: { enabled: true } }],
    beforeTool: async () => {}, onProgress: async () => {}, onTests: passed => results.push(passed),
  });
  const failingTest = failingTools.find(tool => tool.name === 'flutter_test');
  assert.ok(failingTest);
  await assert.rejects(invoke(failingTest, { path: 'test/widget_test.dart' }));
  assert.deepEqual(results, [true, false]);
});

test('repository broker pins commit/blobs, bounds responses and rejects network redirects and links', async () => {
  const bytes = Buffer.from('source');
  const hash = createHash('sha1').update(`blob ${bytes.length}\0`).update(bytes).digest('hex');
  const urls: string[] = [];
  let mode = '100644';
  const fetcher: typeof fetch = async (input, init) => {
    urls.push(String(input));
    assert.equal(init?.method, 'GET');
    assert.equal(init?.redirect, 'error');
    assert.ok(String(input).startsWith('https://api.github.com/repos/owner/repo/'));
    return Response.json(urls.length % 3 === 1 ? { sha: 'a'.repeat(40) } :
      urls.length % 3 === 2 ? { truncated: false, tree: [{ path: 'a.js', mode, type: 'blob', sha: hash, size: bytes.length }] } :
        { encoding: 'base64', size: bytes.length, content: bytes.toString('base64') });
  };
  const options = { repository: 'owner/repo', branch: 'main', token, signal: new AbortController().signal, fetcher };
  assert.deepEqual(await readTaskRepository(options), { baseSha: 'a'.repeat(40), files: [file('a.js', 'source')] });
  assert.ok(urls[1].includes(`/git/trees/${'a'.repeat(40)}`));
  mode = '120000';
  await assert.rejects(readTaskRepository(options), /Unsupported repository entry/);
  await assert.rejects(readTaskRepository({ ...options, repository: '../host' }));
});

test('heartbeat signals are ready only for fresh, explicitly ready local worker', async () => {
  const now = new Date();
  const heartbeat: TaskRunnerHeartbeat = {
    id: 'local-sdk', capabilities: ['task-run:ready'], lastSeenAt: now, workerVersion: taskRunnerVersion,
  };
  assert.equal(taskRunnerReady(heartbeat, now), true);
  assert.equal(taskRunnerReady(heartbeat, new Date(now.getTime() + heartbeatStaleAfterMs + 1)), false);
  assert.equal(taskRunnerReady({ ...heartbeat, capabilities: ['task-run:stale'] }, now), false);
  assert.equal(taskRunnerReady({ ...heartbeat, workerVersion: 'older-version' }, now), false);
  assert.equal(taskRunnerReady(null), false);
  for (const enabled of [false, true]) {
    const controller = new AbortController();
    const snapshots: TaskRunnerHeartbeat[] = [];
    let jobs = 0;
    await runTaskRunWorker({
      prisma: {} as PrismaClient, encryptionKey, signal: controller.signal,
      env: {
        SDK_TASK_EXECUTION_ENABLED: String(enabled), SDK_TASK_MAX_CONCURRENT_RUNS: '1',
        OPENROUTER_API_KEY: enabled ? 'synthetic-openrouter-key' : '',
      },
      heartbeat: { upsert: async ({ create }) => { snapshots.push(create); } },
      executeServiceAdapter: async () => ({}),
      healthProbe: async () => [...sandboxToolNames, ...externalProviderIds.map((provider) => `provider:${provider}`)],
      reap: async () => false,
      processJob: async () => { jobs++; return true; },
      sleep: async () => { controller.abort(); },
    });
    assert.equal(jobs, enabled ? 1 : 0);
    assert.ok(snapshots.some((snapshot) => snapshot.capabilities.includes(`task-run:${enabled ? 'ready' : 'disabled'}`)));
    assert.deepEqual(snapshots.at(-1)?.capabilities, ['task-run:stale']);
    if (enabled) {
      assert.ok(externalProviderIds.every(provider =>
        snapshots.some(snapshot => snapshot.capabilities.includes(`provider:${provider}`)),
      ));
    }
    assert.ok(snapshots.every((snapshot) => snapshot.id === 'local-sdk'));
  }
});

test('sandbox probe timeouts report a safe, actionable worker error code', async () => {
  const controller = new AbortController();
  await assert.rejects(runTaskRunWorker({
    prisma: {} as PrismaClient,
    encryptionKey,
    signal: controller.signal,
    env: { SDK_TASK_EXECUTION_ENABLED: 'true', OPENROUTER_API_KEY: 'synthetic-openrouter-key' },
    heartbeat: { upsert: async () => {} },
    healthProbe: async () => { throw new DOMException('probe timed out', 'TimeoutError'); },
  }), /SDK_TASK_SANDBOX_TIMEOUT/);
});

test('enabled worker refuses readiness without the central OpenRouter key', async () => {
  const controller = new AbortController();
  await assert.rejects(runTaskRunWorker({
    prisma: {} as PrismaClient,
    encryptionKey,
    signal: controller.signal,
    env: { SDK_TASK_EXECUTION_ENABLED: 'true' },
    heartbeat: { upsert: async () => {} },
    healthProbe: async () => { throw new Error('Must not probe without provider credentials.'); },
  }), /SDK_OPENROUTER_KEY_MISSING/);
});

test('real Docker sandbox probes and runs installed tools without exposing host resources', {
  skip: process.env.SDK_TASK_DOCKER_TESTS !== 'true',
}, async () => {
  const sandbox = new DockerTaskSandbox(randomUUID(), new AbortController().signal);
  try {
    const fixtures = [
      file('src/a.js', 'export const a = 1;'),
      file('sample.test.cjs', `
      const assert = require('node:assert/strict');
      assert.equal(process.getuid(), 1000);
      assert.equal(process.env.APP_ENCRYPTION_KEY, undefined);
      assert.equal(process.env.GITHUB_TOKEN, undefined);
      assert.equal(require('node:fs').existsSync('/var/run/docker.sock'), false);
      assert.deepEqual(Object.keys(require('node:os').networkInterfaces()), ['lo']);
      assert.throws(() => require('node:fs').writeFileSync('/etc/ccc-probe', 'denied'));
    `),
      file('check.py', "print('python-ok')"),
      file('check.js', "console.log('node-ok')"),
      file('page.html', '<!doctype html><title>Offline</title><h1>Render check</h1>'),
      file('vector.svg', '<svg xmlns="http://www.w3.org/2000/svg" width="12" height="12"><rect width="12" height="12" fill="red"/></svg>'),
      file('check.dart', 'void main( ) { print("dart"); }'),
      file('unsafe.js', "eval('input');"),
    ];
    await sandbox.start(fixtures);
    assert.equal((await sandbox.snapshot()).length, fixtures.length);
    const runtimes = await sandbox.request({ operation: 'runtime_probe' }) as Record<string, unknown>;
    assert.ok(localToolProviderIds.every(provider => runtimes[provider] === true));
    const node = await sandbox.request({
      operation: 'runtime', provider: 'node', action: 'run_file', path: 'check.js',
    }) as { output: string };
    assert.match(node.output, /node-ok/);
    const python = await sandbox.request({
      operation: 'runtime', provider: 'python', action: 'run_script', path: 'check.py',
    }) as { output: string };
    assert.match(python.output, /python-ok/);
    await sandbox.request({ operation: 'runtime', provider: 'flutter', action: 'format', paths: ['check.dart'] });
    await sandbox.request({
      operation: 'runtime', provider: 'inkscape', action: 'svg_to_png',
      path: 'vector.svg', output: 'out/vector.png',
    });
    await sandbox.request({
      operation: 'runtime', provider: 'playwright', action: 'screenshot',
      path: 'page.html', output: 'out/page.png',
    });
    const image = await sandbox.request({
      operation: 'runtime', provider: 'imagemagick', action: 'inspect', path: 'out/page.png',
    }) as { output: string };
    assert.match(image.output, /PNG 1280x800/);
    await sandbox.request({
      operation: 'runtime', provider: 'imagemagick', action: 'resize',
      path: 'out/page.png', output: 'out/resized.png',
    });
    const scan = await sandbox.request({
      operation: 'runtime', provider: 'security', action: 'scan', paths: ['unsafe.js'],
    }) as { findings: Array<{ rule: string }> };
    assert.ok(scan.findings.some(finding => finding.rule === 'DYNAMIC_EVAL'));
    const freecadMacro = file('create.FCMacro',
      "import FreeCAD,Part;d=FreeCAD.newDocument('Probe');b=d.addObject('Part::Box','Box');d.recompute();d.saveAs('/workspace/box.FCStd');FreeCAD.closeDocument(d.Name)");
    await sandbox.request({ operation: 'write', ...freecadMacro });
    await docker([
      'exec', '-e', 'HOME=/tmp', '-e', 'QT_QPA_PLATFORM=offscreen',
      sandbox.name, 'freecadcmd', '/workspace/create.FCMacro',
    ], undefined, 120000);
    const cad = await sandbox.request({
      operation: 'runtime', provider: 'freecad', action: 'inspect', path: 'box.FCStd',
    }) as { objects: Array<{ name: string }> };
    assert.ok(cad.objects.some(object => object.name === 'Box'));
    await sandbox.request({
      operation: 'runtime', provider: 'freecad', action: 'export_step',
      path: 'box.FCStd', output: 'out/box.step',
    });
    await docker([
      'exec', '-e', 'HOME=/tmp',
      sandbox.name, 'blender', '--background', '--python-expr',
      "import bpy;bpy.ops.wm.save_as_mainfile(filepath='/workspace/empty.blend',compress=True)",
    ], undefined, 120000);
    const scene = await sandbox.request({
      operation: 'runtime', provider: 'blender', action: 'inspect', path: 'empty.blend',
    }) as { output: string };
    assert.match(scene.output, /objects/);
    await sandbox.request({
      operation: 'runtime', provider: 'blender', action: 'export_glb',
      path: 'empty.blend', output: 'out/empty.glb',
    });
    await docker([
      'exec', sandbox.name, 'ffmpeg', '-nostdin', '-v', 'error',
      '-f', 'lavfi', '-i', 'color=c=red:s=16x16:d=2', '-c:v', 'mpeg4',
      '-y', '/workspace/sample.mp4',
    ], undefined, 120000);
    await sandbox.request({
      operation: 'runtime', provider: 'ffmpeg', action: 'thumbnail',
      path: 'sample.mp4', output: 'out/video.png',
    });
    assert.deepEqual(await sandbox.request({
      operation: 'runtime', provider: 'docker', action: 'isolation_info',
    }), { runtime: 'Docker', network: 'none', memoryMb: 3072, cpuLimit: 2, dockerSocket: false });
    assert.deepEqual(await sandbox.request({ operation: 'test', paths: ['sample.test.cjs'] }), { passed: true });
    const binary = { path: 'binary', contentBase64: Buffer.from([0, 255]).toString('base64'), executable: false };
    await sandbox.request({ operation: 'write', ...binary });
    assert.deepEqual(await sandbox.request({ operation: 'read', path: 'binary' }), binary);
    await sandbox.request({ operation: 'write', ...file('link.test.cjs', "require('node:fs').symlinkSync('/etc/passwd','/workspace/unsafe');") });
    await sandbox.request({ operation: 'test', paths: ['link.test.cjs'] });
    await assert.rejects(sandbox.request({ operation: 'read', path: 'unsafe' }));
  } finally { await sandbox.stop(); }
});
