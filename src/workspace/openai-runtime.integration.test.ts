import assert from 'node:assert/strict';
import test from 'node:test';
import { randomUUID } from 'node:crypto';
import Fastify from 'fastify';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import { encryptSecret } from '../security/secrets.ts';
import { ApiError } from '../http/errors.ts';
import { copilotCapabilities, type CopilotProvider } from '../github/copilot-provider.ts';
import { diagnosticFingerprint, processNextAiAnalysis } from '../ai/worker.ts';
import { analysisModel } from '../ai/openai.ts';
import {
  analysisCostMicros,
  analysisRequestReservationMicros,
  complexAnalysisModel,
  researchEmbeddingCostReserveMicros,
} from '../ai/openai.ts';
import { markAiGenerationStarted, claimAiAnalysis, reserveAiAnalysis, settleAiAnalysis } from '../ai/budget.ts';
import { roundTokenMicrosUp } from '../ai/tokens.ts';
import { registerWorkspaceCostRoutes } from './costs.ts';
import { registerTeamExecution } from './team-execution.ts';
import { executionDataSchema } from './team-execution-state.ts';
import { loadTeamAnalysisSource } from '../ai/team-analysis.ts';
import { registerAnalysisRoutes } from '../ai/routes.ts';
import { openAiLeaderAutomation } from './team-leader.ts';

test('OpenAI leader dispatches parallel accepted tasks, persists reports, reviews exact SHA and never uses a remote leader', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' || new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  const key = Buffer.alloc(32, 7).toString('base64url');
  const user = await prisma.user.create({ data: {
    displayName: `OpenAI runtime ${randomUUID()}`, tokenWallet: { create: { balanceMicros: 1_000_000_000 } },
  } });
  const account = await prisma.gitHubAccount.create({ data: { userId: user.id, githubUserId: randomUUID(), login: 'runtime', encryptedAccessToken: encryptSecret('synthetic-runtime-token', key) } });
  const project = await prisma.project.create({ data: { userId: user.id, name: 'Runtime fixture', repository: 'fixture/runtime', defaultBranch: 'main', mainGithubAccountId: account.id } });
  const team = await prisma.team.create({ data: { userId: user.id, name: `Runtime ${randomUUID()}`, projectId: project.id, roadmap: [{ id: 'login', title: 'Login' }] } });
  const botData = { userId: user.id, projectId: project.id, repositoryId: '1', repository: 'fixture/runtime', defaultBranch: 'main', systemPrompt: 'Use actual tests.' };
  const leader = await prisma.bot.create({ data: {
    ...botData, name: 'OpenAI leader identity',
    automation: openAiLeaderAutomation,
  } });
  const worker = await prisma.bot.create({ data: { ...botData, name: 'Developer' } });
  const secondWorker = await prisma.bot.create({ data: { ...botData, name: 'Frontend' } });
  const root = await prisma.teamBot.create({ data: { teamId: team.id, botId: leader.id } });
  await prisma.teamBot.create({ data: { teamId: team.id, botId: worker.id, parentId: root.id } });
  await prisma.teamBot.create({ data: { teamId: team.id, botId: secondWorker.id, parentId: root.id } });
  const task = await prisma.projectTask.create({ data: {
    userId: user.id, projectId: project.id, teamId: team.id, botId: worker.id, milestoneId: 'login',
    title: 'Implement login validation', description: 'Implement bounded input validation, regression tests and build configuration.',
    acceptanceCriteria: ['Invalid inputs are rejected.'], fileScopes: ['src/login.ts'],
  } });
  const secondTask = await prisma.projectTask.create({ data: {
    userId: user.id, projectId: project.id, teamId: team.id, botId: secondWorker.id, milestoneId: 'login',
    title: 'Implement profile component', description: 'Implement profile input validation and regression tests.',
    acceptanceCriteria: ['Profile inputs are validated.'], fileScopes: ['src/profile.ts'],
  } });
  const taskKey = `t-${task.id}`;
  const stageBranch = `ccc/roadmap-${team.id}-login`;
  let workerBranch = '';
  let secondBranch = '';
  const sha = 'a'.repeat(40);
  const refs = new Map([['main', sha]]);
  const openPulls = new Set([1, 2]);
  let launches = 0, generations = 0, outsideHours = false, closeCalendarAfterCount = false, closeCalendarAfterGeneration = false;
  await prisma.botWorkSchedule.create({ data: {
    botId: leader.id, timezone: 'UTC', enabled: false, days: [1, 2, 3, 4, 5, 6, 7], startTime: '00:00', endTime: '23:59',
    exceptions: [{ date: new Date().toISOString().slice(0, 10), windows: [] }],
  } });
  const merged: string[] = [];
  const report = { summary: 'Implemented login validation and verified regression tests.', files: ['src/login.ts'], tests: [{ command: 'npm test', result: 'passed', details: '1/1 tests passed.' }], handoff: 'Validation rejects empty login.', nextActions: [] };
  const fetcher: typeof fetch = async (value, init) => {
    const url = new URL(String(value));
    const body = init?.body ? JSON.parse(String(init.body)) : null;
    if (url.hostname === 'api.openai.com') {
      if (url.pathname.endsWith('/input_tokens')) {
        if (closeCalendarAfterCount) {
          closeCalendarAfterCount = false;
          await prisma.botWorkSchedule.update({ where: { botId: leader.id }, data: { enabled: true } });
        }
        return Response.json({ object: 'response.input_tokens', input_tokens: 1000 });
      }
      generations++;
      const event = JSON.parse(body.input[0].content[0].text);
      if (closeCalendarAfterGeneration) {
        closeCalendarAfterGeneration = false;
        await prisma.botWorkSchedule.update({ where: { botId: leader.id }, data: { enabled: true } });
      }
      return Response.json({
        id: `synthetic-runtime-${generations}`, model: analysisModel, status: 'completed',
        usage: { input_tokens: 1000, input_tokens_details: { cached_tokens: 0 }, output_tokens: 100 },
        output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{
          type: 'output_text', text: JSON.stringify({
            summary: 'Validated the accepted scope and actual available integration evidence.',
            action: event.operation === 'dispatch' ? 'dispatch' : 'approve',
            taskKeys: event.operation === 'dispatch' ? event.evidence.ready.map((task: { key: string }) => task.key) : [event.taskKey],
            instructions: 'Preserve the accepted scope and run regression tests.',
          }),
        }] }],
      });
    }
    assert.equal(new Headers(init?.headers).get('authorization'), 'Bearer synthetic-runtime-token');
    const path = url.pathname.replace('/repos/fixture/runtime', '');
    if (path === '') {
      return Response.json({
        id: 1, full_name: 'fixture/runtime', default_branch: 'main',
        permissions: { push: true },
      });
    }
    if (path.startsWith('/git/ref/heads/')) {
      const branch = decodeURIComponent(path.slice('/git/ref/heads/'.length));
      return refs.has(branch) ? Response.json({ object: { sha: refs.get(branch) } }) : Response.json({}, { status: 404 });
    }
    if (path === '/git/refs') {
      refs.set(body.ref.replace('refs/heads/', ''), body.sha);
      return Response.json({ ref: body.ref }, { status: 201 });
    }
    if (path.startsWith('/git/trees/')) return Response.json({ truncated: false, tree: [
      { type: 'blob', path: 'package.json' }, { type: 'blob', path: '.github/workflows/ccc-preview.yml' },
    ] });
    if (path === '/actions/runs/42/jobs') return Response.json({ jobs: [
      { id: 1, name: 'ccc-build', status: 'completed', conclusion: 'success', html_url: 'https://github.com/fixture/runtime/actions/runs/42' },
      { id: 2, name: 'ccc-tests', status: 'completed', conclusion: 'failure', html_url: 'https://github.com/fixture/runtime/actions/runs/42' },
    ] });
    if (path === '/actions/runs/42/artifacts') return Response.json({ artifacts: [{ id: 17, name: 'test-report', size_in_bytes: 4096, expired: false }] });
    if (path === '/contents/.github/workflows/ccc-preview.yml') return Response.json({
      encoding: 'base64', sha, content: Buffer.from('permissions: {}\njobs:\n  ccc-build:\n    runs-on: self-hosted\n').toString('base64'),
    });
    const pullNumber = path.startsWith('/pulls/') ? Number(path.split('/')[2]) : url.searchParams.get('head')?.endsWith(secondBranch) ? 2 : 1;
    const pull = { number: pullNumber, html_url: `https://github.com/fixture/runtime/pull/${pullNumber}`, state: 'open', draft: false, head: { ref: pullNumber === 2 ? secondBranch : workerBranch, sha }, base: { ref: stageBranch } };
    if (path === '/pulls' && init?.method === 'POST') return Response.json({ ...pull, number: 3, head: { ref: stageBranch, sha }, base: { ref: `ccc/test-${project.id}` } }, { status: 201 });
    if (path === '/pulls') return Response.json(url.searchParams.get('head')?.endsWith(pull.head.ref) && launches >= pullNumber && openPulls.has(pullNumber) ? [pull] : []);
    if (/^\/pulls\/[12]$/.test(path)) return Response.json(pull);
    if (/^\/pulls\/[12]\/files$/.test(path)) return Response.json([{ filename: pullNumber === 1 ? 'src/login.ts' : 'src/profile.ts', status: 'modified', patch: '+if (!input) throw new Error("required");' }]);
    if (path.startsWith('/contents/.ccc/reports/')) return Response.json({
      encoding: 'base64', content: Buffer.from(JSON.stringify(path.includes(secondTask.id) ? { ...report, files: ['src/profile.ts'] } : report)).toString('base64'), sha,
    });
    if (path.endsWith('/check-runs')) return Response.json({ check_runs: [{ status: 'completed', conclusion: 'success' }] });
    if (path.endsWith('/status')) return Response.json({ statuses: [] });
    if (path.startsWith('/compare/')) return Response.json({ status: 'ahead' });
    if (/^\/pulls\/[12]\/merge$/.test(path)) {
      assert.equal(body.sha, sha); merged.push(stageBranch); openPulls.delete(pullNumber);
      return Response.json({ merged: true, sha });
    }
    throw new Error(`Unexpected request ${path}`);
  };
  const provider: CopilotProvider = {
    capabilities: copilotCapabilities,
    launchTask: async input => {
      launches++;
      const headBranch = input.headBranch;
      assert.ok(headBranch);
      assert.match(headBranch, /^ccc\/team\/run-[0-9a-f-]{36}\/task-[^/]+\/attempt-1$/);
      if (launches === 1) workerBranch = headBranch;
      else secondBranch = headBranch;
      assert.equal(input.baseBranch, stageBranch);
      assert.ok(input.prompt.includes(`.ccc/reports/t-${launches === 1 ? task.id : secondTask.id}.json`));
      assert.ok(!input.prompt.includes('Jesteś liderem zespołu.'));
      return { id: `remote-worker-${launches}`, state: 'queued' };
    },
    getTask: async input => ({ id: input.taskId, state: launches < 2 ? 'in_progress' : 'completed' }),
  };
  const app = Fastify({ logger: true });
  app.setErrorHandler((error, _request, reply) => reply.status(error instanceof ApiError ? error.statusCode : 500).send({ message: error instanceof Error ? error.message : 'Unexpected fixture failure.' }));
  const coordinator = registerTeamExecution(app, {
    prisma, fetcher, copilotProvider: provider, openAiEnabled: () => true, encryptionKey: () => key,
    authenticate: async () => user.id,
    assertStart: async () => { if (outsideHours) throw new ApiError(409, 'OUTSIDE_WORK_WINDOW', 'Wait for next work window.'); },
  }, false);
  for (const [method, url] of [['GET', '/api/workspace/teams/:id/execution/build'], ['POST', '/api/workspace/teams/:id/execution/build-repair']] as const) {
    assert.ok(app.hasRoute({ method, url }), 'Build routes must be registered before any request, never inside another handler.');
  }
  context.after(async () => { await coordinator.stop(); await app.close(); await prisma.$disconnect(); });
  const started = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${team.id}/execution/start`,
    payload: { milestoneId: 'login', leaderProvider: 'OPENAI' },
  });
  assert.equal(started.statusCode, 202, started.body);
  const id = started.json().executionId as string;
  const state = async () => executionDataSchema.parse((await prisma.teamExecution.findUniqueOrThrow({ where: { id } })).data);
  await coordinator.tick(id);
  assert.equal((await state()).phase, 'WORK');
  outsideHours = true;
  await coordinator.tick(id);
  assert.equal((await state()).phase, 'WORK', 'Off-hours must wait rather than permanently fail.');
  assert.equal(launches, 0);
  outsideHours = false;
  await coordinator.tick(id);
  await coordinator.tick(id);
  assert.equal((await state()).phase, 'WORK', JSON.stringify(await state()));
  assert.equal(await prisma.aiAnalysis.count({ where: { userId: user.id, kind: 'TEAM_COORDINATION' } }), 1);
  const processAnalysis = () => processNextAiAnalysis({ prisma, key: 'synthetic-openai-key', encryptionKey: () => key, fetcher, logError: code => { app.log.error({ code }, 'Synthetic leader failed'); } });
  closeCalendarAfterCount = true;
  await processAnalysis();
  assert.equal(generations, 0, 'Closing a calendar during token counting must not start a paid generation.');
  assert.equal(await prisma.aiAnalysis.count({ where: { userId: user.id, status: 'QUEUED' } }), 1, 'The same event must remain queued, not fail permanently.');
  await processNextAiAnalysis({ prisma, key: 'synthetic-openai-key', encryptionKey: () => key, fetcher,
    logError: code => assert.fail(`Unexpected blocked-calendar error: ${code}`) });
  assert.equal(generations, 0);
  await prisma.botWorkSchedule.update({ where: { botId: leader.id }, data: { enabled: false } });
  closeCalendarAfterGeneration = true;
  await processAnalysis();
  assert.equal(await prisma.aiAnalysis.count({ where: { userId: user.id, kind: 'TEAM_COORDINATION', status: 'COMPLETED' } }), 1,
    'A known paid response must be saved even if the calendar closes while generation is in flight.');
  assert.equal(generations, 1);
  await prisma.botWorkSchedule.update({ where: { botId: leader.id }, data: { enabled: false } });
  await coordinator.tick(id);
  await coordinator.tick(id);
  assert.equal(launches, 1);
  assert.equal((await state()).items[0]!.state, 'RUNNING');
  await coordinator.tick(id);
  assert.equal(launches, 2, 'Independent bot branches must both launch before either remote task completes.');
  assert.ok((await state()).items.every(item => item.state === 'RUNNING'));
  for (let attempt = 0; attempt < 30 && (await state()).phase === 'WORK'; attempt++) {
    await coordinator.tick(id);
    if (await prisma.aiAnalysis.count({ where: { userId: user.id, status: 'QUEUED' } })) await processAnalysis();
  }
  assert.equal((await state()).phase, 'READY');
  assert.deepEqual(merged, [stageBranch, stageBranch], 'Only intermediate integration is automatic, never test/main approval.');
  assert.equal(launches, 2);
  assert.equal(generations, 3, 'Polling must not repeatedly invoke the model.');
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 2, 'Accepted plan must be consumed without duplication.');
  const messages = await prisma.botMessage.findMany({ where: { executionId: id } });
  assert.equal(messages.length, 11);
  assert.equal(await prisma.notification.count({ where: { userId: user.id, type: 'TEAM_MILESTONE_READY' } }), 1);
  const snapshot = await app.inject({ method: 'GET', url: `/api/workspace/teams/${team.id}/execution` });
  assert.equal(snapshot.statusCode, 200, snapshot.body);
  assert.equal(snapshot.json().execution.messages.length, 11);
  const page = await app.inject({ url: `/api/workspace/teams/${team.id}/messages?limit=3` });
  assert.equal(page.json().messages.length, 3);
  const next = await app.inject({ url: `/api/workspace/teams/${team.id}/messages?limit=3&before=${page.json().nextCursor}` });
  assert.equal(next.json().messages.length, 3);
  assert.ok(next.json().messages.every((message: { id: string }) => !page.json().messages.some((first: { id: string }) => message.id === first.id)));
  const unsafe = await app.inject({ method: 'POST', url: `/api/workspace/teams/${team.id}/execution/preview`, payload: {} });
  assert.equal(unsafe.statusCode, 409);
  assert.match(unsafe.body, /GitHub-hosted/);
  const failure = await state();
  failure.phase = 'ERROR'; failure.error = 'PREVIEW_BUILD_FAILED: Synthetic test failure.';
  failure.preview = { sha, baseSha: sha, requestedAt: new Date().toISOString(), runId: 42, success: false };
  await prisma.teamExecution.update({ where: { id }, data: { state: 'ERROR', data: failure } });
  const build = await app.inject({ url: `/api/workspace/teams/${team.id}/execution/build` });
  assert.equal(build.statusCode, 200, build.body);
  assert.deepEqual(build.json().technologies, ['Node.js']);
  assert.equal(build.json().verification['ccc-tests'], 'failed');
  assert.equal(build.json().verification['ccc-runtime'], 'not_reported');
  assert.equal(build.json().artifacts[0].name, 'test-report');
  for (let retry = 0; retry < 2; retry++) {
    const repair = await app.inject({ method: 'POST', url: `/api/workspace/teams/${team.id}/execution/build-repair`, payload: { confirmed: true } });
    assert.equal(repair.statusCode, 200, repair.body);
  }
  assert.equal((await state()).phase, 'WORK');
  assert.equal((await state()).items.length, 3);
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 3, 'Repeated repair submission must not duplicate tasks.');
});

test('account tokens replace legacy action limits without cumulative API spend or call caps', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' || new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 1_000_000_000 } } } });
  const app = Fastify();
  context.after(async () => { await app.close(); await prisma.$disconnect(); });
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ code: error.code });
    throw error;
  });
  registerWorkspaceCostRoutes(app, { prisma, authenticate: async () => user.id, metadataEnabled: false });
  const payload = { chatActionLimitMicros: 50000, pdfActionLimitMicros: 500000,
    analysisActionLimitMicros: 1000000, inputTokenLimit: 272000,
    outputTokenLimit: 16384, complexModelEnabled: true, updatedAt: null };
  const saved = await app.inject({ method: 'POST', url: '/api/workspace/costs/openai-policy', payload });
  assert.equal(saved.statusCode, 410, saved.body);
  const { updatedAt: _updatedAt, ...legacyPolicy } = payload;
  await prisma.aiCostPolicy.create({ data: { userId: user.id, ...legacyPolicy } });
  const stale = await app.inject({ method: 'POST', url: '/api/workspace/costs/openai-policy', payload });
  assert.equal(stale.statusCode, 410);
  const get = await app.inject({ method: 'GET', url: '/api/workspace/costs' });
  assert.equal(get.json().openai.limitScope, 'WALLET');
  assert.equal(get.json().openai.globalMonthlyBudgetMicros, undefined);
  for (const field of ['chatActionLimitMicros', 'pdfActionLimitMicros', 'analysisActionLimitMicros']) {
    for (const value of [-1, 10000001, 0.1]) {
      assert.equal((await app.inject({ method: 'POST', url: '/api/workspace/costs/openai-policy',
        payload: { ...payload, [field]: value } })).statusCode, 410);
    }
  }
  const now = new Date('2032-01-02T10:00:00Z');
  const input = { userId: user.id, projectId: null, teamId: null, kind: 'DIAGNOSTIC' as const,
    requestKey: randomUUID(), inputFingerprint: diagnosticFingerprint() };
  const ceilingInput = { ...input, model: complexAnalysisModel } as const;
  const job = await reserveAiAnalysis(prisma, ceilingInput, now);
  assert.equal(job.model, complexAnalysisModel);
  assert.equal(job.reservedCostMicros, roundTokenMicrosUp(
    analysisCostMicros(272000, 16384, 0, complexAnalysisModel),
  ));
  const claimed = await claimAiAnalysis(prisma, now, job.id);
  assert.ok(claimed?.leaseToken);
  await markAiGenerationStarted(prisma, job.id, claimed.leaseToken, now);
  const costMicros = analysisCostMicros(272000, 16384, 0, complexAnalysisModel);
  await settleAiAnalysis(prisma, job.id, claimed.leaseToken, {
    status: 'COMPLETED', usage: { inputTokens: 272000, outputTokens: 16384, cachedTokens: 0, costMicros },
    providerResponseId: 'synthetic-policy', apply: async () => ({ summary: 'Synthetic policy accounting; no paid call made.' }),
  }, now);
  for (let index = 0; index < 31; index++) {
    const repeated = await reserveAiAnalysis(prisma, { ...ceilingInput, requestKey: randomUUID() }, now);
    assert.equal(repeated.reservedCostMicros, roundTokenMicrosUp(costMicros));
    const lease = await claimAiAnalysis(prisma, now, repeated.id);
    assert.ok(lease?.leaseToken);
    await markAiGenerationStarted(prisma, repeated.id, lease.leaseToken, now);
    await settleAiAnalysis(prisma, repeated.id, lease.leaseToken, {
      status: 'COMPLETED', usage: { inputTokens: 272000, outputTokens: 16384, cachedTokens: 0, costMicros },
      providerResponseId: `synthetic-policy-${index}`, apply: async () => ({ summary: 'Synthetic action.' }),
    }, now);
  }
  assert.equal(await prisma.notification.count({ where: { userId: user.id, type: 'OPENAI_BUDGET_WARNING' } }), 0);
  const economical = await reserveAiAnalysis(prisma, { ...input, requestKey: randomUUID() }, now);
  assert.equal(economical.model, analysisModel);
  const unpaid = await claimAiAnalysis(prisma, now, economical.id);
  assert.ok(unpaid?.leaseToken);
  await settleAiAnalysis(prisma, economical.id, unpaid.leaseToken, {
    status: 'FAILED', billing: { kind: 'not_charged' },
    errorCode: 'SYNTHETIC_POLICY_COMPLETE', errorMessage: 'Policy verified without any paid call.',
  }, now);
  const project = await prisma.project.create({ data: { userId: user.id, name: 'Action limits fixture' } });
  const team = await prisma.team.create({ data: { userId: user.id, projectId: project.id, name: 'Action limits' } });
  const cases = [
    { kind: 'TEAM_TASKS' as const, teamId: team.id, inputContext: { chatMode: true }, expected: analysisCostMicros(272000, 32768, 0, analysisModel) },
    { kind: 'PROJECT_BRIEF' as const, teamId: null, inputContext: { chatMode: false },
      expected: analysisRequestReservationMicros(272000, 12000, analysisModel, 20) + researchEmbeddingCostReserveMicros },
    { kind: 'TEAM_TASKS' as const, teamId: team.id, inputContext: { chatMode: false }, expected: analysisCostMicros(272000, 32768, 0, analysisModel) },
  ];
  for (const { expected, ...action } of cases) {
    const reserved = await reserveAiAnalysis(prisma, {
      ...input, ...action, projectId: project.id, requestKey: randomUUID(),
    }, now);
    assert.equal(reserved.reservedCostMicros, roundTokenMicrosUp(expected));
    const lease = await claimAiAnalysis(prisma, now);
    assert.ok(lease?.leaseToken);
    assert.equal(lease.id, reserved.id);
    await settleAiAnalysis(prisma, lease.id, lease.leaseToken, {
      status: 'FAILED', billing: { kind: 'not_charged' },
      errorCode: 'SYNTHETIC_LIMIT', errorMessage: 'No paid request.',
    }, now);
  }
  await prisma.aiCostPolicy.update({ where: { userId: user.id }, data: { chatActionLimitMicros: 0 } });
  const { expected: _expected, ...chat } = cases[0]!;
  const noLegacyDisable = await reserveAiAnalysis(prisma, {
    ...input, ...chat, projectId: project.id, requestKey: randomUUID(),
  }, now);
  const chatLease = await claimAiAnalysis(prisma, now);
  assert.ok(chatLease?.leaseToken);
  assert.equal(chatLease.id, noLegacyDisable.id);
  await settleAiAnalysis(prisma, chatLease.id, chatLease.leaseToken, {
    status: 'FAILED', billing: { kind: 'not_charged' }, errorCode: 'SYNTHETIC_END', errorMessage: 'Legacy zero limit is ignored.',
  }, now);
  const queued = await reserveAiAnalysis(prisma, { ...input, requestKey: randomUUID() }, now);
  const lease = await claimAiAnalysis(prisma, now, queued.id);
  assert.ok(lease?.leaseToken);
  await prisma.aiCostPolicy.update({ where: { userId: user.id }, data: { analysisActionLimitMicros: 1000 } });
  await markAiGenerationStarted(prisma, queued.id, lease.leaseToken, now);
  assert.ok((await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: queued.id } })).providerStartedAt);
  await settleAiAnalysis(prisma, queued.id, lease.leaseToken, {
    status: 'FAILED', billing: { kind: 'not_charged' }, errorCode: 'AI_ACTION_LIMIT_CHANGED', errorMessage: 'No paid request.',
  }, now);
  let generationCalls = 0;
  const fetcher: typeof fetch = async (url, init) => {
    if (String(url).endsWith('/input_tokens')) return Response.json({ object: 'response.input_tokens', input_tokens: 1000 });
    generationCalls++;
    assert.equal(JSON.parse(String(init?.body)).max_output_tokens, 16384);
    return Response.json({
      id: 'synthetic-exact-action-limit', model: analysisModel, status: 'completed',
      usage: { input_tokens: 1000, output_tokens: 100, input_tokens_details: { cached_tokens: 0 } },
      output: [{ type: 'message', role: 'assistant', status: 'completed',
        content: [{ type: 'output_text', text: JSON.stringify({ summary: 'Synthetic result', steps: ['First step', 'Second step'] }) }] }],
    });
  };
  const run = (id: string) => processNextAiAnalysis({
    prisma, key: 'synthetic-key', encryptionKey: () => '', diagnosticId: id,
    fetcher, now: () => now, logError: () => {},
  });
  const tooSmall = await reserveAiAnalysis(prisma, { ...input, requestKey: randomUUID() }, now);
  await run(tooSmall.id);
  const rejected = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: tooSmall.id } });
  assert.equal(rejected.status, 'COMPLETED', rejected.errorMessage ?? '');
  assert.equal(rejected.errorCode, null);
  assert.ok(rejected.providerStartedAt);
  assert.equal(rejected.estimatedCostMicros, analysisCostMicros(1000, 100));
  assert.equal(generationCalls, 1);
  const exactMaximum = analysisCostMicros(1000, 512);
  await prisma.aiCostPolicy.update({ where: { userId: user.id },
    data: { analysisActionLimitMicros: exactMaximum, outputTokenLimit: 512 } });
  const exact = await reserveAiAnalysis(prisma, { ...input, requestKey: randomUUID() }, now);
  await run(exact.id);
  const accepted = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: exact.id } });
  assert.equal(accepted.status, 'COMPLETED', accepted.errorMessage ?? '');
  assert.equal(accepted.reservedCostMicros, roundTokenMicrosUp(analysisCostMicros(272000, 16384)));
  assert.equal(accepted.estimatedCostMicros, analysisCostMicros(1000, 100));
  assert.equal(generationCalls, 2);
});

test('OpenAI document planning uses immutable repository code and rejects stale generation and approval without losing billing', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' || new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  const app = Fastify();
  context.after(async () => { await app.close(); await prisma.$disconnect(); });
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ code: error.code });
    throw error;
  });
  const key = Buffer.alloc(32, 8).toString('base64url');
  const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 1_000_000_000 } } } });
  const account = await prisma.gitHubAccount.create({ data: {
    userId: user.id, githubUserId: randomUUID(), login: 'planning',
    encryptedAccessToken: encryptSecret('synthetic-planning-token', key),
  } });
  const project = await prisma.project.create({ data: {
    userId: user.id, name: 'Document planning fixture', repository: 'fixture/planning',
    defaultBranch: 'main', mainGithubAccountId: account.id,
  } });
  const team = await prisma.team.create({ data: {
    userId: user.id, projectId: project.id, leaderProvider: 'OPENAI', name: `Planning ${randomUUID()}`, roadmap: [],
  } });
  const botData = { userId: user.id, projectId: project.id, repositoryId: '1',
    repository: 'fixture/planning', defaultBranch: 'main', systemPrompt: 'Use existing repository contracts.' };
  const leader = await prisma.bot.create({ data: { ...botData, name: 'Leader' } });
  const worker = await prisma.bot.create({ data: { ...botData, name: 'Java developer' } });
  const root = await prisma.teamBot.create({ data: { teamId: team.id, botId: leader.id } });
  await prisma.teamBot.create({ data: { teamId: team.id, botId: worker.id, parentId: root.id } });
  const planningTask = (taskKey: string, title: string) => ({
    key: taskKey, botId: worker.id, title,
    description: 'Use the current login contract and reject invalid inputs.', priority: 'NORMAL',
    estimatedMinutes: 45, fileScopes: ['src/login.ts'], dependsOn: [],
    existingTaskId: null, existingTaskIds: [], requiredRole: 'Java developer', assignmentWarning: null,
    steps: ['Inspect existing input contracts.', 'Implement input validation tests.'],
    acceptanceCriteria: ['Invalid inputs are rejected.', 'Valid inputs preserve their behavior.'],
    verification: ['Run automated validation regression tests.'],
  });
  const plan = {
    summary: 'Implement validation using the verified current repository contract.',
    milestones: [
      { key: 'analysis-research', kind: 'research', title: 'Research', description: 'Verify current contracts.',
        dueDate: null, existingMilestoneId: null, dependsOn: [],
        tasks: [planningTask('inspect', 'Inspect login contracts'), planningTask('document', 'Document validation rules')] },
      { key: 'validation', kind: 'feature', title: 'Validation', description: 'Input validation',
        dueDate: null, existingMilestoneId: null, dependsOn: ['analysis-research'],
        tasks: [planningTask('validate', 'Validate login'), planningTask('errors', 'Handle invalid input'),
          planningTask('regression', 'Cover valid input regressions')] },
      { key: 'final-tests', kind: 'tests', title: 'Final tests', description: 'Verify integrated validation.',
        dueDate: null, existingMilestoneId: null, dependsOn: ['validation'],
        tasks: [planningTask('integration', 'Verify the integrated login flow')] },
    ],
  };
  const originalSha = 'c'.repeat(40);
  let head = originalSha, mutateDuringGeneration = false, generations = 0;
  const paths: string[] = [];
  const fetcher: typeof fetch = async (value, init) => {
    const url = new URL(String(value));
    if (url.hostname === 'api.openai.com') {
      if (url.pathname.endsWith('/input_tokens')) return Response.json({ object: 'response.input_tokens', input_tokens: 1000 });
      generations++;
      const request = JSON.parse(String(init?.body));
      const excerpt = request.input[0].content.find((part: { text?: string }) => part.text?.includes('Aktualny kontekst repozytorium'));
      assert.ok(excerpt?.text.includes(originalSha));
      assert.ok(excerpt?.text.includes('export const login = true;'));
      if (mutateDuringGeneration) head = 'd'.repeat(40);
      return Response.json({
        id: `synthetic-planning-${generations}`, model: analysisModel, status: 'completed',
        usage: { input_tokens: 1000, input_tokens_details: { cached_tokens: 0 }, output_tokens: 100 },
        output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{
          type: 'output_text', text: JSON.stringify(plan),
        }] }],
      });
    }
    assert.equal(url.hostname, 'api.github.com');
    const path = `${url.pathname.replace('/repos/fixture/planning', '')}${url.search}`;
    paths.push(path);
    if (path === '/git/ref/heads/main') return Response.json({ object: { sha: head } });
    const text = 'export const login = true;';
    if (path === `/git/trees/${originalSha}?recursive=1`) return Response.json({
      truncated: false, tree: [{ path: 'src/login.ts', type: 'blob', size: Buffer.byteLength(text) }],
    });
    if (path === `/contents/src/login.ts?ref=${originalSha}`) return Response.json({
      encoding: 'base64', content: Buffer.from(text).toString('base64'), size: Buffer.byteLength(text),
    });
    throw new Error(`Unexpected synthetic planning request: ${path}`);
  };
  registerAnalysisRoutes(app, { prisma, enabled: () => true, authenticate: async () => user.id, encryptionKey: () => key, fetcher });
  const reserve = async () => {
    const source = await prisma.$transaction(tx => loadTeamAnalysisSource(tx, user.id, team.id));
    return reserveAiAnalysis(prisma, {
      userId: user.id, projectId: project.id, teamId: team.id, kind: 'TEAM_TASKS',
      inputFingerprint: source.fingerprint, requestKey: randomUUID(),
    });
  };
  const logs: string[] = [];
  const run = () => processNextAiAnalysis({ prisma, key: 'synthetic-openai-key', encryptionKey: () => key,
    fetcher, logError: code => { logs.push(code); } });
  const first = await reserve();
  assert.equal(await run(), true);
  const completed = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: first.id } });
  assert.equal(completed.status, 'COMPLETED', JSON.stringify(logs));
  assert.ok(paths.includes(`/contents/src/login.ts?ref=${originalSha}`));
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 0);
  const approve = () => app.inject({ method: 'POST', url: `/api/workspace/analyses/${first.id}/approve`,
    payload: { mode: 'append', confirmed: true, version: team.updatedAt.toISOString() } });
  head = 'd'.repeat(40);
  const stale = await approve();
  assert.equal(stale.statusCode, 409, stale.body);
  assert.equal(stale.json().code, 'AI_REPOSITORY_CHANGED');
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 0);
  head = originalSha;
  const approved = await approve();
  assert.equal(approved.statusCode, 200, approved.body);
  assert.equal(approved.json().analysis.result.repositoryContext.commit, originalSha);
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 6);
  head = 'd'.repeat(40);
  assert.equal((await approve()).statusCode, 200, 'Already-applied approval remains idempotent after code changes.');
  head = originalSha;
  mutateDuringGeneration = true;
  const second = await reserve();
  assert.equal(await run(), true);
  const failed = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: second.id } });
  assert.equal(failed.status, 'FAILED');
  assert.equal(failed.errorCode, 'AI_REPOSITORY_CHANGED');
  assert.ok(failed.estimatedCostMicros && failed.estimatedCostMicros > 0, 'Known paid usage must be accounted even when code changed.');
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 6);
});

test('owner feedback survives restart, becomes specialized dependent tasks exactly once and preserves owner gates', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' || new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 1_000_000_000 } } } });
  const key = Buffer.alloc(32, 9).toString('base64url');
  const account = await prisma.gitHubAccount.create({ data: {
    userId: user.id, githubUserId: randomUUID(), login: 'revisions',
    encryptedAccessToken: encryptSecret('synthetic-revisions-token', key),
  } });
  const project = await prisma.project.create({ data: {
    userId: user.id, name: 'Owner revision fixture', repository: 'fixture/revisions',
    defaultBranch: 'main', mainGithubAccountId: account.id,
  } });
  const team = await prisma.team.create({ data: {
    userId: user.id, projectId: project.id, name: `Revisions ${randomUUID()}`, leaderProvider: 'OPENAI',
    roadmap: [{ id: 'login', title: 'Login' }],
  } });
  const botData = { userId: user.id, projectId: project.id, repositoryId: '1',
    repository: 'fixture/revisions', defaultBranch: 'main', systemPrompt: 'Use the accepted login contracts and tests.' };
  const leader = await prisma.bot.create({ data: { ...botData, name: 'Leader' } });
  const workers = await Promise.all(['Java', 'Frontend', 'Tester'].map(name => prisma.bot.create({ data: { ...botData, name } })));
  const root = await prisma.teamBot.create({ data: { teamId: team.id, botId: leader.id } });
  await prisma.teamBot.createMany({ data: workers.map(bot => ({ teamId: team.id, botId: bot.id, parentId: root.id })) });
  const done = await prisma.projectTask.create({ data: {
    userId: user.id, projectId: project.id, teamId: team.id, botId: workers[0]!.id,
    milestoneId: 'login', title: 'Existing login', description: 'Existing verified login implementation.', status: 'COMPLETED',
  } });
  const sha = 'e'.repeat(40);
  const data = executionDataSchema.parse({
    repository: project.repository, accountId: account.id, baseBranch: 'main', baseSha: sha,
    testBranch: `ccc/test-${project.id}`, leaderBotId: leader.id, leaderBranch: `ccc/roadmap-${team.id}-login`,
    leaderProvider: 'OPENAI', parallelism: 4, phase: 'READY', milestoneId: 'login', milestoneTitle: 'Login',
    preview: { sha, baseSha: sha, requestedAt: new Date().toISOString(), success: true, url: 'https://fixture.example.com' },
    items: [{ key: 'existing', botId: workers[0]!.id, taskId: done.id, title: done.title,
      description: 'Existing verified login implementation with actual CI evidence and integration.',
      approval: 'leader', dependsOn: [], branch: `ccc/worker-${team.id}-${workers[0]!.id}`,
      state: 'COMPLETED', headSha: sha, fileScopes: ['src/api'] }],
    events: [],
  });
  const run = await prisma.teamExecution.create({ data: { teamId: team.id, state: 'READY', data } });
  await prisma.notification.create({ data: {
    id: `team-ready-${run.id}-1`, userId: user.id, botId: leader.id,
    type: 'TEAM_MILESTONE_READY', title: 'Initial stage ready', body: 'Initial stage completed before owner feedback.',
  } });
  let generations = 0, closed = false, blocked = false;
  const fetcher: typeof fetch = async (value, init) => {
    const url = new URL(String(value));
    if (url.hostname === 'api.github.com' && url.pathname.includes('/git/ref/heads/')) return Response.json({ object: { sha } });
    if (url.hostname === 'api.github.com' && url.pathname.endsWith('/pulls')) return Response.json([{
      number: 1, html_url: 'https://github.com/fixture/revisions/pull/1', state: 'open',
      head: { ref: data.leaderBranch, sha }, base: { ref: data.testBranch },
    }]);
    assert.equal(url.hostname, 'api.openai.com', 'No repository code execution or unexpected provider requests.');
    const request = JSON.parse(String(init?.body));
    assert.equal(request.text.format.name, 'team_owner_revision_plan');
    assert.equal(request.text.format.strict, true);
    if (url.pathname.endsWith('/input_tokens')) return Response.json({ object: 'response.input_tokens', input_tokens: 1200 });
    generations++;
    const event = JSON.parse(request.input[0].content[0].text);
    assert.equal(event.operation, 'revision');
    assert.match(event.evidence.reason, /API/);
    assert.deepEqual(event.evidence.workers.map((worker: { botId: string }) => worker.botId).sort(), workers.map(bot => bot.id).sort());
    const task = { description: 'Implement the requested correction using the existing login contract and real regression tests.',
      priority: 'HIGH', estimatedMinutes: 45, acceptanceCriteria: ['Invalid inputs are rejected.', 'Regression tests pass for the corrected login.'] };
    const result = blocked ? { summary: 'Changing authentication safeguards requires explicit owner review before work.', action: 'owner', tasks: [] } : {
      summary: 'Correct API and form validation independently; verify their integration after both tasks.',
      action: 'plan', tasks: [
        { ...task, key: 'api', title: 'Correct API validation', botId: workers[0]!.id, fileScopes: ['src/api'], dependsOn: [] },
        { ...task, key: 'form', title: 'Correct login form', botId: workers[1]!.id, fileScopes: ['src/ui'], dependsOn: [] },
        { ...task, key: 'verify', title: 'Verify corrected login', botId: workers[2]!.id, fileScopes: ['tests'], dependsOn: ['api', 'form'] },
      ],
    };
    return Response.json({ id: `synthetic-revision-${generations}`, model: request.model, status: 'completed',
      usage: { input_tokens: 1200, input_tokens_details: { cached_tokens: 0 }, output_tokens: 200 },
      output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{ type: 'output_text', text: JSON.stringify(result) }] }],
    });
  };
  const provider: CopilotProvider = {
    capabilities: copilotCapabilities,
    launchTask: async () => { throw new Error('Revision planning must not directly launch a remote worker.'); },
    getTask: async () => { throw new Error('No worker is active during revision planning.'); },
  };
  const options = { prisma, fetcher, copilotProvider: provider, openAiEnabled: () => true, encryptionKey: () => key,
    authenticate: async () => user.id, assertStart: async () => {
      if (closed) throw new ApiError(409, 'OUTSIDE_WORK_WINDOW', 'Wait for next work window.');
    } };
  const app = Fastify();
  const coordinator = registerTeamExecution(app, options, false);
  const restartedApp = Fastify();
  const restarted = registerTeamExecution(restartedApp, options, false);
  context.after(async () => { await coordinator.stop(); await restarted.stop(); await app.close(); await restartedApp.close(); await prisma.$disconnect(); });
  const revision = () => app.inject({ method: 'POST', url: `/api/workspace/teams/${team.id}/execution/revise-milestone`,
    payload: { reason: 'Correct API validation and the login form, then verify both with integration tests.' } });
  assert.equal((await revision()).statusCode, 200);
  assert.equal((await revision()).statusCode, 200, 'A repeated pending revision must not create another request.');
  assert.equal(await prisma.botMessage.count({ where: { executionId: run.id, role: 'USER' } }), 1);
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 1);
  closed = true;
  await coordinator.tick(run.id);
  assert.equal(await prisma.aiAnalysis.count({ where: { teamId: team.id } }), 0, 'Off-hours do not reserve or invoke a revision model.');
  closed = false;
  await coordinator.tick(run.id);
  const beforeRestart = executionDataSchema.parse((await prisma.teamExecution.findUniqueOrThrow({ where: { id: run.id } })).data);
  assert.ok(beforeRestart.ownerRevision?.analysisId);
  assert.equal(beforeRestart.preview, undefined);
  await coordinator.stop();
  const logs: string[] = [];
  assert.equal(await processNextAiAnalysis({ prisma, key: 'synthetic-openai-key', encryptionKey: () => key,
    fetcher, logError: code => { logs.push(code); } }), true);
  assert.equal(logs.length, 0);
  await restarted.tick(run.id);
  const saved = executionDataSchema.parse((await prisma.teamExecution.findUniqueOrThrow({ where: { id: run.id } })).data);
  assert.equal(saved.ownerRevision, undefined);
  assert.equal(saved.items.length, 4);
  assert.equal(saved.milestoneApproved, false);
  assert.equal(saved.phase, 'WORK');
  const tasks = await prisma.projectTask.findMany({ where: { teamId: team.id }, include: { prerequisites: true } });
  assert.equal(tasks.length, 4);
  assert.equal(tasks.find(task => task.botId === workers[2]!.id)?.prerequisites.length, 2);
  assert.deepEqual(saved.items.slice(1).map(item => item.botId), workers.map(bot => bot.id));
  assert.equal(saved.items[3]!.dependsOn.length, 2);
  const revisionBranches = saved.items.slice(1).map(item => item.branch);
  assert.equal(new Set(revisionBranches).size, revisionBranches.length);
  assert.ok(revisionBranches.every(branch => /^ccc\/team\/run-[0-9a-f-]{36}\/task-[^/]+\/attempt-1$/.test(branch)));
  assert.equal(generations, 1);
  assert.equal(await prisma.botMessage.count({ where: { executionId: run.id, eventKey: { contains: ':owner-revision-plan:' } } }), 1);
  await restarted.tick(run.id);
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 4, 'Later coordinator ticks do not apply the revision plan twice.');
  // Finish the synthetic revision event without launching any real provider work.
  const pending = await prisma.aiAnalysis.findFirst({ where: { teamId: team.id, status: 'QUEUED' } });
  if (pending) {
    const claim = await claimAiAnalysis(prisma);
    assert.equal(claim?.id, pending.id);
    assert.ok(claim?.leaseToken);
    await settleAiAnalysis(prisma, pending.id, claim.leaseToken, {
      status: 'FAILED', billing: { kind: 'not_charged' }, errorCode: 'SYNTHETIC_END',
      errorMessage: 'Dispatch is covered separately; no provider call was made.',
    });
  }
  const ready = executionDataSchema.parse(saved);
  ready.phase = 'WORK';
  for (const item of ready.items) item.state = 'COMPLETED';
  await prisma.teamExecution.update({ where: { id: run.id }, data: { state: 'WORK', data: ready } });
  await restarted.tick(run.id);
  assert.equal((await prisma.teamExecution.findUniqueOrThrow({ where: { id: run.id } })).state, 'READY');
  assert.equal(await prisma.notification.count({ where: { userId: user.id, type: 'TEAM_MILESTONE_READY' } }), 2,
    'Completing a revision cycle must notify the owner again, not deduplicate against the original stage.');
  blocked = true;
  assert.equal((await revision()).statusCode, 200);
  await restarted.tick(run.id);
  assert.equal(await processNextAiAnalysis({ prisma, key: 'synthetic-openai-key', encryptionKey: () => key,
    fetcher, logError: code => { logs.push(code); } }), true);
  await restarted.tick(run.id);
  const ownerBlocked = executionDataSchema.parse((await prisma.teamExecution.findUniqueOrThrow({ where: { id: run.id } })).data);
  assert.equal(ownerBlocked.phase, 'ERROR');
  assert.match(ownerBlocked.error ?? '', /OWNER_REVISION_REQUIRES_APPROVAL/);
  assert.equal(ownerBlocked.milestoneApproved, false);
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 4);
  const sameBlocked = await revision();
  assert.equal(sameBlocked.statusCode, 409, 'Retrying rejected feedback must not spend again.');
  const revisedScope = await app.inject({ method: 'POST', url: `/api/workspace/teams/${team.id}/execution/revise-milestone`,
    payload: { reason: 'Correct only API validation tests. Preserve every authentication safeguard and existing permission.' } });
  assert.equal(revisedScope.statusCode, 200, revisedScope.body);
  const pendingScope = executionDataSchema.parse((await prisma.teamExecution.findUniqueOrThrow({ where: { id: run.id } })).data);
  assert.equal(pendingScope.phase, 'WORK');
  assert.ok(pendingScope.ownerRevision?.reason.startsWith('Correct only API'));
  assert.equal(generations, 2, 'Changing the scope stores intent; it does not immediately invoke a model.');
});
