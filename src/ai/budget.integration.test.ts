import assert from 'node:assert/strict';
import test from 'node:test';
import { randomUUID } from 'node:crypto';
import { createHash } from 'node:crypto';
import { setTimeout as delay } from 'node:timers/promises';
import { z } from 'zod';
import { Ajv2020 } from 'ajv/dist/2020.js';
import type { InjectOptions } from 'fastify';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { createApp } from '../app.ts';
import { parseConfig } from '../config.ts';
import { analysisCostMicros } from './openai.ts';
import { isAnalysisModel } from './models.ts';
import { encryptSecret } from '../security/secrets.ts';
import { roadmapSchema } from '../workspace/team-execution-state.ts';
import { loadTeamAnalysisSource, prepareTeamAnalysis, teamPlanSchema } from './team-analysis.ts';
import {
  claimAiAnalysis, heartbeatAiAnalysis, markAiGenerationStarted, reserveAiAnalysis, settleAiAnalysis,
  type AnalysisReservation,
} from './budget.ts';

test('real database tracks costs without a cumulative cap and enforces leases, idempotency and uncertain charges', async (context) => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl) throw new Error('Set WORKSPACE_TEST_DATABASE_URL to the disposable integration database.');
  const url = new URL(databaseUrl);
  if (url.hostname !== 'workspace-db' || url.pathname !== '/workspace_integration') {
    throw new Error('Refusing to run AI integration tests outside workspace-db/workspace_integration.');
  }
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const year = 2031 + Math.floor(Math.random() * 5000);
  const now = new Date(Date.UTC(year, 0, 31, 23));
  const januaryMonth = now.toISOString().slice(0, 7);
  const users = await Promise.all(Array.from({ length: 13 }, () => prisma.user.create({
    data: { tokenWallet: { create: { balanceMicros: 1_000_000_000 } } },
  })));
  const input = (index: number): AnalysisReservation => ({
    userId: users[index]!.id, projectId: null, teamId: null, kind: 'DIAGNOSTIC',
    requestKey: randomUUID(), inputFingerprint: 'a'.repeat(64),
  });
  const requests = users.slice(0, 11).map((_, index) => input(index));
  const reservations = await Promise.allSettled(requests.map((request) => reserveAiAnalysis(prisma, request, now)));
  assert.equal(
    reservations.filter((entry) => entry.status === 'fulfilled').length,
    11,
    reservations.map(entry => entry.status === 'rejected' ? String(entry.reason) : 'fulfilled').join('\n'),
  );
  const successfulReservations = reservations.flatMap(entry => entry.status === 'fulfilled' ? [entry.value] : []);
  const reservation = BigInt(successfulReservations[0]!.reservedCostMicros);
  assert.ok(successfulReservations.every(entry => BigInt(entry.reservedCostMicros) === reservation));
  assert.equal((await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month: januaryMonth } })).reservedMicros, 11n * reservation);
  const extra = reservations[10]!;
  assert.ok(extra.status === 'fulfilled');
  const extraClaim = await claimAiAnalysis(prisma, now, extra.value.id);
  assert.ok(extraClaim?.leaseToken);
  await settleAiAnalysis(prisma, extraClaim.id, extraClaim.leaseToken, {
    status: 'FAILED', billing: { kind: 'not_charged' }, errorCode: 'SYNTHETIC_EXTRA',
    errorMessage: 'Reservation above the former global cap succeeds without a provider call.',
  }, now);
  let budget = await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month: januaryMonth } });
  assert.equal(budget.reservedMicros, 10n * reservation);
  assert.equal(budget.spentMicros, 0n);

  const firstIndex = reservations.findIndex((entry) => entry.status === 'fulfilled');
  const firstRequest = requests[firstIndex]!;
  const repeated = await reserveAiAnalysis(prisma, firstRequest, now);
  const original = reservations[firstIndex]!;
  assert.ok(original.status === 'fulfilled');
  assert.equal(repeated.id, original.value.id);
  assert.equal((await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month: januaryMonth } })).reservedMicros, 10n * reservation);
  await assert.rejects(
    reserveAiAnalysis(prisma, { ...firstRequest, inputFingerprint: 'b'.repeat(64) }, now),
    (error: unknown) => error instanceof ApiError && error.code === 'AI_REQUEST_KEY_CONFLICT',
  );
  await assert.rejects(
    reserveAiAnalysis(prisma, { ...firstRequest, requestKey: randomUUID() }, now),
    (error: unknown) => error instanceof ApiError && error.code === 'AI_ANALYSIS_ACTIVE',
  );

  const owner = users[11]!;
  const outsider = users[12]!;
  const project = await prisma.project.create({ data: { userId: owner.id, name: 'Owned synthetic project' } });
  const team = await prisma.team.create({ data: { userId: owner.id, projectId: project.id, name: `AI fixture ${randomUUID()}` } });
  await assert.rejects(reserveAiAnalysis(prisma, {
    ...input(12), kind: 'TEAM_TASKS', projectId: project.id, teamId: team.id,
  }, now), (error: unknown) => error instanceof ApiError && error.code === 'PROJECT_NOT_FOUND');
  const unrelated = await prisma.project.create({ data: { userId: outsider.id, name: 'Another synthetic project' } });
  await assert.rejects(reserveAiAnalysis(prisma, {
    ...input(12), kind: 'TEAM_TASKS', projectId: unrelated.id, teamId: team.id,
  }, now), (error: unknown) => error instanceof ApiError && error.code === 'TEAM_NOT_FOUND');

  const claimed = await claimAiAnalysis(prisma, now);
  assert.ok(claimed?.leaseToken);
  assert.equal(await claimAiAnalysis(prisma, now), null);
  await assert.rejects(
    markAiGenerationStarted(prisma, claimed.id, randomUUID(), now),
    (error: unknown) => error instanceof ApiError && error.code === 'AI_LEASE_LOST',
  );
  await markAiGenerationStarted(prisma, claimed.id, claimed.leaseToken, now);
  await assert.rejects(
    markAiGenerationStarted(prisma, claimed.id, claimed.leaseToken, now),
    (error: unknown) => error instanceof ApiError && error.code === 'AI_ALREADY_SUBMITTED',
  );
  await settleAiAnalysis(prisma, claimed.id, claimed.leaseToken, {
    status: 'UNKNOWN', errorCode: 'SYNTHETIC_TIMEOUT', errorMessage: 'Synthetic uncertain response; no network request was made.',
  }, now);
  budget = await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month: januaryMonth } });
  assert.equal(budget.reservedMicros, 10n * reservation);
  assert.equal(budget.spentMicros, 0n);

  const unpaid = await claimAiAnalysis(prisma, now);
  assert.ok(unpaid?.leaseToken);
  await settleAiAnalysis(prisma, unpaid.id, unpaid.leaseToken, {
    status: 'FAILED', billing: { kind: 'not_charged' }, errorCode: 'SYNTHETIC_PREFLIGHT', errorMessage: 'Synthetic preflight rejection.',
  }, now);
  assert.equal((await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month: januaryMonth } })).reservedMicros, 9n * reservation);

  const paid = await claimAiAnalysis(prisma, now);
  assert.ok(paid?.leaseToken);
  await markAiGenerationStarted(prisma, paid.id, paid.leaseToken, now);
  const usageCost = analysisCostMicros(1000, 200, 100) + 5;
  const usage = {
    inputTokens: 1000, cachedTokens: 100, outputTokens: 200,
    additionalCostMicros: 5, costMicros: usageCost,
  };
  await assert.rejects(settleAiAnalysis(prisma, paid.id, paid.leaseToken, {
    status: 'COMPLETED', usage, providerResponseId: 'synthetic-response',
    apply: async (tx) => {
      await tx.project.update({ where: { id: project.id }, data: { repositoryContext: 'Must roll back' } });
      throw new Error('Synthetic application conflict');
    },
  }, now), /Synthetic application conflict/);
  const afterConflict = await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month: januaryMonth } });
  assert.equal(afterConflict.reservedMicros, 9n * reservation);
  assert.equal(afterConflict.spentMicros, 0n);
  assert.equal((await prisma.project.findUniqueOrThrow({ where: { id: project.id } })).repositoryContext, '');
  await settleAiAnalysis(prisma, paid.id, paid.leaseToken, {
    status: 'FAILED', billing: { kind: 'usage', usage }, providerResponseId: 'synthetic-response',
    errorCode: 'SYNTHETIC_CONFLICT', errorMessage: 'Output was rejected but its known usage must be charged.',
  }, now);
  budget = await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month: januaryMonth } });
  assert.equal(budget.reservedMicros, 8n * reservation);
  assert.equal(budget.spentMicros, BigInt(usageCost));
  await assert.rejects(settleAiAnalysis(prisma, paid.id, paid.leaseToken, {
    status: 'FAILED', billing: { kind: 'usage', usage }, errorCode: 'DUPLICATE', errorMessage: 'Duplicate settlement.',
  }, now), (error: unknown) => error instanceof ApiError && error.code === 'AI_LEASE_LOST');

  const expiredUnpaid = await claimAiAnalysis(prisma, now);
  assert.ok(expiredUnpaid?.leaseToken);
  const afterExpiry = new Date(now.getTime() + 301_000);
  const resumed = await claimAiAnalysis(prisma, afterExpiry);
  assert.ok(resumed?.leaseToken);
  assert.notEqual(resumed.id, expiredUnpaid.id);
  assert.equal((await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: expiredUnpaid.id } })).status, 'FAILED');
  assert.equal((await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month: januaryMonth } })).reservedMicros, 7n * reservation);
  await assert.rejects(heartbeatAiAnalysis(prisma, expiredUnpaid.id, expiredUnpaid.leaseToken, afterExpiry),
    (error: unknown) => error instanceof ApiError && error.code === 'AI_LEASE_LOST');
  await markAiGenerationStarted(prisma, resumed.id, resumed.leaseToken, afterExpiry);
  await heartbeatAiAnalysis(prisma, resumed.id, resumed.leaseToken, afterExpiry);
  const later = new Date(afterExpiry.getTime() + 301_000);
  const next = await claimAiAnalysis(prisma, later);
  assert.ok(next?.leaseToken);
  assert.equal((await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: resumed.id } })).status, 'UNKNOWN');
  assert.equal((await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month: januaryMonth } })).reservedMicros, 7n * reservation);
  await settleAiAnalysis(prisma, next.id, next.leaseToken, {
    status: 'FAILED', billing: { kind: 'not_charged' }, errorCode: 'SYNTHETIC_STOP', errorMessage: 'Synthetic stop.',
  }, later);

  const february = new Date(Date.UTC(year, 1, 1, 0, 0, 1));
  const februaryMonth = february.toISOString().slice(0, 7);
  const transferred = await claimAiAnalysis(prisma, february);
  assert.ok(transferred?.leaseToken);
  assert.equal(transferred.budgetMonth, februaryMonth);
  assert.equal((await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month: februaryMonth } })).reservedMicros, reservation);
  await markAiGenerationStarted(prisma, transferred.id, transferred.leaseToken, february);
  const completed = await settleAiAnalysis(prisma, transferred.id, transferred.leaseToken, {
    status: 'COMPLETED', usage, providerResponseId: 'synthetic-success',
    apply: async (tx) => {
      await tx.project.update({ where: { id: project.id }, data: { repositoryContext: 'Synthetic persisted result' } });
      return { summary: 'Synthetic persisted result' };
    },
  }, february);
  assert.equal(completed.status, 'COMPLETED');
  assert.equal(completed.estimatedCostMicros, usageCost);
  assert.equal((await prisma.project.findUniqueOrThrow({ where: { id: project.id } })).repositoryContext, 'Synthetic persisted result');
  budget = await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month: februaryMonth } });
  assert.equal(budget.reservedMicros, 0n);
  assert.equal(budget.spentMicros, BigInt(usageCost));

  const march = new Date(Date.UTC(year, 2, 1, 0, 0, 1));
  const marchMonth = march.toISOString().slice(0, 7);
  const boundary = await claimAiAnalysis(prisma, new Date(march.getTime() - 2_000));
  assert.ok(boundary?.leaseToken);
  assert.equal(boundary.budgetMonth, februaryMonth);
  const movedBeforePayment = await markAiGenerationStarted(prisma, boundary.id, boundary.leaseToken, march);
  assert.equal(movedBeforePayment.budgetMonth, marchMonth);
  assert.equal((await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month: februaryMonth } })).reservedMicros, 0n);

  await prisma.aiBudgetPeriod.update({
    where: { month: marchMonth }, data: { reservedMicros: 3_000_000_000n },
  });
  await prisma.aiBudgetPeriod.update({ where: { month: marchMonth }, data: { reservedMicros: 1_000_000 } });
  await assert.rejects(prisma.aiBudgetPeriod.update({
    where: { month: marchMonth }, data: { reservedMicros: -1 },
  }), /AiBudgetPeriod_limits_check/);
  await settleAiAnalysis(prisma, boundary.id, boundary.leaseToken, {
    status: 'UNKNOWN', errorCode: 'SYNTHETIC_FINAL', errorMessage: 'Synthetic uncertain final result.',
  }, march);
  while (true) {
    const remaining = await claimAiAnalysis(prisma, march);
    if (!remaining) break;
    assert.ok(remaining.leaseToken);
    await settleAiAnalysis(prisma, remaining.id, remaining.leaseToken, {
      status: 'FAILED', billing: { kind: 'not_charged' }, errorCode: 'SYNTHETIC_FINAL', errorMessage: 'Synthetic queue cleanup.',
    }, march);
  }
  const privateJob = await reserveAiAnalysis(prisma, {
    ...input(11), kind: 'TEAM_TASKS', projectId: project.id, teamId: team.id,
  }, march);
  const diagnostic = await reserveAiAnalysis(prisma, input(12), march);
  assert.equal(await claimAiAnalysis(prisma, march, privateJob.id), null);
  const onlyDiagnostic = await claimAiAnalysis(prisma, march, diagnostic.id);
  assert.ok(onlyDiagnostic?.leaseToken);
  assert.equal(onlyDiagnostic.id, diagnostic.id);
  assert.equal((await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: privateJob.id } })).status, 'QUEUED');
  await settleAiAnalysis(prisma, onlyDiagnostic.id, onlyDiagnostic.leaseToken, {
    status: 'FAILED', billing: { kind: 'not_charged' }, errorCode: 'SYNTHETIC_DIAGNOSTIC_ONLY', errorMessage: 'Synthetic restricted diagnostic.',
  }, march);
  const finalPrivate = await claimAiAnalysis(prisma, march);
  assert.ok(finalPrivate?.leaseToken);
  assert.equal(finalPrivate.id, privateJob.id);
  await settleAiAnalysis(prisma, finalPrivate.id, finalPrivate.leaseToken, {
    status: 'FAILED', billing: { kind: 'not_charged' }, errorCode: 'SYNTHETIC_FINAL', errorMessage: 'Synthetic queue cleanup.',
  }, march);
});

test('authenticated async AI tasks persist results and account for rejected output', async (context) => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl) throw new Error('Disposable integration database required.');
  const url = new URL(databaseUrl);
  if (url.hostname !== 'workspace-db' || url.pathname !== '/workspace_integration') throw new Error('Unsafe integration database.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  const encryptionKey = Buffer.alloc(32, 9).toString('base64url');
  let mode: 'success' | 'invalid-assignee' | 'changed' | 'duplicate' | 'uncertain' | 'rejected' | 'incremental' | 'covered' | 'invalid-move' | 'invalid-refinement' | 'changed-roadmap' | 'complete' | 'incomplete-complete' | 'stage-edit' | 'stage-scope-invalid' | 'stage-unassigned' | 'stage-assign' | 'chat-reply' | 'chat-small-edit' | 'schema-rejected' = 'success';
  let existingTaskId = '';
  let loginTaskId = '';
  let expectRevision = false;
  let botId = '';
  let projectId = '';
  let generationCalls = 0;
  let fetcherFailure: string | undefined;
  const fetcherImpl: typeof fetch = async (value, options) => {
    const address = String(value);
    assert.ok(address.startsWith('https://openrouter.ai/api/v1/'));
    assert.equal(new Headers(options?.headers).get('authorization'), 'Bearer synthetic-openrouter-key');
    const body = JSON.parse(String(options?.body));
    assert.ok(isAnalysisModel(body.model), 'Every request names a catalogued model chosen by the router.');
    assert.equal(JSON.stringify(body).includes('fixture-token-never-send'), false);
    if (address.endsWith('/input_tokens')) {
      return Response.json({ object: 'response.input_tokens', input_tokens: 2048 });
    }
    generationCalls++;
    assert.equal(body.store, false);
    assert.equal(body.truncation, 'disabled');
    assert.equal(body.max_output_tokens, 32768);
    assert.ok(body.input[0].content.some((part: { text?: string }) => part.text === 'Synthetic UTF-8 attachment: zażółć'));
    if (expectRevision) {
      assert.ok(body.input[0].content.some((part: { text?: string }) => part.text?.includes('Rozdziel logowanie i panel klienta')));
      assert.ok(body.input[0].content.some((part: { text?: string }) => part.text?.includes('previousResult')));
    }
    if (mode === 'uncertain') throw new TypeError('Synthetic lost connection');
    if (mode === 'rejected') return Response.json({ error: { message: 'Do not expose this provider body' } }, { status: 429 });
    if (mode === 'schema-rejected') return Response.json({
      id: `synthetic-${generationCalls}`, model: body.model, status: 'incomplete',
      incomplete_details: { reason: 'max_output_tokens' },
      usage: { input_tokens: 0, output_tokens: 0, input_tokens_details: { cached_tokens: 0 }, cost: 0.001583 },
      output: [],
    });
    if (mode === 'changed') await prisma.project.update({ where: { id: projectId }, data: { brief: 'Changed while the provider was generating' } });
    const planningContext = JSON.parse(body.input[0].content[0].text);
    const chat = body.text.format.name === 'team_planning_chat';
    if (chat) {
      assert.deepEqual(body.text.format.schema.required, ['reply', 'plan']);
      assert.ok(body.instructions.includes('plan=null'));
      body.text.format.schema = body.text.format.schema.properties.plan.anyOf[0];
    }
    if (mode === 'chat-reply') {
      assert.ok(chat);
      return Response.json({
        id: `synthetic-${generationCalls}`, model: body.model, status: 'completed',
        usage: { input_tokens: 1000, input_tokens_details: { cached_tokens: 100 }, output_tokens: 100, cost: 0.001583 },
        output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{
          type: 'output_text', text: JSON.stringify({ reply: 'Mogę pomóc w planowaniu. Co chcesz zmienić?', plan: null }),
        }] }],
      });
    }
    if (mode.startsWith('stage-')) {
      assert.equal(body.text.format.schema.properties.milestones.maxItems, 0);
      assert.ok(body.instructions.includes('EDYCJA WYBRANEGO PUNKTU'));
      const selected = planningContext.approvedMilestones[0].existingMilestoneId;
      const candidates = planningContext.existingTeamTasks;
      const original = candidates.find((task: { milestoneId: string; status: string; botId: string | null }) =>
        task.milestoneId === selected && task.status === 'TODO' && (mode !== 'stage-assign' || task.botId === null));
      const make = (key: string, assignee: string | null, existingTaskId: string | null = null) => ({
        key, existingTaskId, botId: assignee, milestoneKey: 'selected-stage', requiredRole: assignee ? 'Frontend' : 'Flutter',
        assignmentWarning: assignee ? null : 'Zespół nie ma specjalisty Flutter; potrzebna decyzja lidera.',
        title: `Scoped ${key}`, description: 'Implement only the requested selected-stage increment with documented contracts.',
        priority: 'NORMAL', estimatedMinutes: 45, fileScopes: [], dependsOn: [], existingTaskIds: [],
        steps: ['Inspect selected-stage contracts.', 'Implement and verify the requested increment.'],
        acceptanceCriteria: ['The selected-stage contract is implemented.', 'Failure states have passing tests.'],
        verification: ['Run targeted tests for the exact SHA.'],
      });
      const outside = candidates.find((task: { milestoneId: string; status: string }) =>
        task.milestoneId !== selected && task.status === 'TODO');
      const tasks = mode === 'stage-edit' ? [
        make('refined-existing', original.botId, original.id), make('new-increment', botId),
      ] : mode === 'stage-scope-invalid' ? [
        make('outside', outside.botId, outside.id),
      ] : mode === 'stage-unassigned' ? [make('flutter-missing-specialist', null)] : [
        { ...make('leader-assigned', botId, original.id),
          assignmentWarning: 'Brak dedykowanego Flutter; lider wybrał zastępczego wykonawcę po analizie researchu.' },
      ];
      return Response.json({
        id: `synthetic-${generationCalls}`, model: body.model, status: 'completed',
        usage: { input_tokens: 1000, input_tokens_details: { cached_tokens: 100 }, output_tokens: 300, cost: 0.001583 },
        output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{
          type: 'output_text', text: JSON.stringify({ summary: `Scoped result ${mode}`, milestones: [], tasks }),
        }] }],
      });
    }
    if (mode === 'chat-small-edit') {
      assert.ok(chat);
      assert.ok(body.instructions.includes('EDYCJA ROZMOWĄ ISTNIEJĄCEGO PLANU'));
      assert.ok(!body.instructions.includes('JEDNO WYWOŁANIE: zwróć kompletną'));
      const login = planningContext.team.roadmap.find((stage: { title: string }) => stage.title === 'Logowanie');
      const next = planningContext.team.roadmap[planningContext.team.roadmap.indexOf(login) + 1];
      return Response.json({
        id: `synthetic-${generationCalls}`, model: body.model, status: 'completed',
        usage: { input_tokens: 1000, input_tokens_details: { cached_tokens: 100 }, output_tokens: 300, cost: 0.001583 },
        output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{
          type: 'output_text', text: JSON.stringify({
            reply: 'Dodano po Logowaniu punkt test z dokładnie dwoma taskami.',
            plan: { summary: 'Small requested edit.', milestones: [
              { key: 'chat-test', kind: 'feature', existingMilestoneId: null, title: 'test',
                description: '', dueDate: null, dependsOn: [`existing:${login.id}`],
                tasks: [1, 2].map(index => ({
                  key: `chat-test-${index}`, title: `Chat requested task ${index}`, existingTaskId: null,
                  botId, requiredRole: 'Backend', assignmentWarning: null, priority: 'NORMAL',
                  description: 'Implement the requested isolated synthetic task with tests.',
                  dependsOn: [], existingTaskIds: [], estimatedMinutes: 30, fileScopes: [],
                  steps: ['Inspect requirements for this task.', 'Implement and verify this task.'],
                  acceptanceCriteria: ['The requested scope is implemented.', 'Relevant automated tests pass.'],
                  verification: ['Run automated tests for this task.'],
                })) },
              { key: 'next', kind: 'feature', existingMilestoneId: next.id, title: next.title,
                description: '', dueDate: null, dependsOn: ['chat-test'], tasks: [] },
            ] },
          }),
        }] }],
      });
    }
    if (mode === 'success' && !body.text.format.schema.properties.tasks) {
      const task = (key: string, title: string) => ({
        key, existingTaskId: null, botId, requiredRole: 'Synthetic developer', assignmentWarning: null,
        title, description: 'Implement the isolated synthetic scope with documented behavior and tested failures.',
        priority: 'NORMAL', estimatedMinutes: 30, fileScopes: [], dependsOn: [], existingTaskIds: [],
        steps: ['Inspect the documented project context.', 'Implement and verify the scoped behavior.'],
        acceptanceCriteria: ['The scoped behavior is implemented correctly.', 'Relevant regression tests pass.'],
        verification: ['Run targeted automated tests and report the result.'],
      });
      const milestones = [
        {
          key: 'analysis-research', kind: 'research', title: 'Project research',
          description: 'Inspect the existing project context.', dueDate: null, dependsOn: [], existingMilestoneId: null,
          tasks: [task('research-context', 'Inspect project context'), task('research-contracts', 'Document existing contracts')],
        },
        {
          key: 'implementation', kind: 'feature', title: 'Synthetic implementation',
          description: 'Implement the synthetic feature in isolated increments.', dueDate: null,
          dependsOn: ['analysis-research'], existingMilestoneId: null,
          tasks: [
            task('implementation-api', 'Implement API behavior'),
            task('implementation-ui', 'Implement interface behavior'),
            task('implementation-integration', 'Integrate application behavior'),
          ],
        },
        {
          key: 'final-tests', kind: 'tests', title: 'Final verification',
          description: 'Verify the implemented feature.', dueDate: null,
          dependsOn: ['implementation'], existingMilestoneId: null,
          tasks: [task('final-verification', 'Verify the feature')],
        },
      ];
      return Response.json({
        id: `synthetic-${generationCalls}`, model: body.model, status: 'completed',
        usage: { input_tokens: 1000, input_tokens_details: { cached_tokens: 100 }, output_tokens: 100, cost: 0.001583 },
        output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{
          type: 'output_text', text: JSON.stringify({ summary: 'Synthetic complete plan.', milestones }),
        }] }],
      });
    }
    if (mode === 'complete' || mode === 'incomplete-complete') {
      assert.equal(body.text.format.schema.properties.tasks, undefined);
      const stageSchema = body.text.format.schema.properties.milestones.items;
      assert.equal(stageSchema.anyOf, undefined);
      assert.deepEqual(stageSchema.properties.kind.enum, ['research', 'feature', 'tests', 'history']);
      assert.equal(stageSchema.properties.tasks.minItems, undefined);
      assert.notEqual(body.text.format.schema.properties.milestones.maxItems, 0);
      if (chat && planningContext.team.roadmap.length) {
        assert.ok(body.instructions.includes('EDYCJA ROZMOWĄ ISTNIEJĄCEGO PLANU'));
        assert.equal(body.text.format.schema.properties.milestones.minItems, 1);
      } else {
        assert.ok(body.instructions.includes('docs/project/repository-map.md'));
        assert.ok(body.instructions.includes('Nie twórz automatycznie nowego kompletu backend/web/mobile'));
      }
      for (const step of planningContext.team.roadmap) {
        assert.deepEqual(step.existingTasks, planningContext.existingTeamTasks
          .filter((task: { milestoneId: string }) => task.milestoneId === step.id)
          .map(({ id, title, botId, status, acceptanceCriteria, fileScopes }: {
            id: string; title: string; botId: string; status: string; acceptanceCriteria: string[]; fileScopes: string[];
          }) => ({ id, title, botId, status, acceptanceCriteria, fileScopes })));
      }
      const milestones = [
        { key: 'historical', title: 'Istniejące zadania', dependsOn: [] },
        { key: 'analysis-research', title: 'Analiza projektu i research', dependsOn: [] },
        { key: 'login', title: 'Logowanie', dependsOn: [] },
        { key: 'final-tests', title: 'Testy końcowe i weryfikacja', dependsOn: [] },
      ].map(step => ({ ...step, description: 'Detailed synthetic stage', dueDate: null,
        existingMilestoneId: step.key === 'historical' ? 'historical' : null }));
      const task = (key: string, milestoneKey: string, dependsOn: string[], assignee: string) => ({
        key, milestoneKey, dependsOn, botId: assignee, existingTaskId: null, requiredRole: 'Synthetic specialist',
        assignmentWarning: null, title: `Complete plan ${key}`,
        description: 'Implement the isolated scope, document contracts and pass the acceptance tests.',
        priority: 'NORMAL', estimatedMinutes: 45, fileScopes: [], existingTaskIds: [],
        steps: ['Inspect the documented project context.', 'Implement and document the specific increment.'],
        acceptanceCriteria: ['The documented contract is implemented.', 'Failure states have passing regression tests.'],
        verification: ['Run targeted tests and attach results for this SHA.'],
      });
      const secondBot = planningContext.team.bots.find((member: { botId: string }) => member.botId !== botId).botId;
      const tasks = [
        task('research', 'analysis-research', [], botId),
        task('repo-map', 'analysis-research', ['research'], secondBot),
        task('design', 'login', ['repo-map'], secondBot),
        ...(mode === 'complete' ? [
          task('backend', 'login', ['design'], botId),
          task('frontend', 'login', ['backend'], secondBot),
        ] : []),
        task('e2e', 'final-tests', [mode === 'complete' ? 'frontend' : 'design'], secondBot),
      ];
      const original = planningContext.existingTeamTasks.find((item: { milestoneId: string; status: string }) =>
        item.milestoneId === 'ai-abcdefgh1234-old-login' && item.status === 'TODO');
      const responseStages = [...milestones].reverse().map(step =>
        step.key === 'login' ? {
          ...step, title: 'Server-owned metadata is not copied', description: '',
          existingMilestoneId: 'ai-abcdefgh1234-old-login',
        } : step);
      const payload = mode === 'complete' ? {
        summary: 'Complete automatic plan',
        milestones: responseStages.map(step => ({
          ...step, kind: step.key === 'analysis-research' ? 'research' : step.key === 'final-tests' ? 'tests' : step.key === 'historical' ? 'history' : 'feature',
          tasks: [
            ...(step.key === 'login' && original ? [{
              ...task('reused-login', 'login', ['design'], original.botId), existingTaskId: original.id,
            }] : []),
            ...tasks.filter(task => task.milestoneKey === step.key),
          ].map(({ milestoneKey: _milestoneKey, ...task }) => task),
        })),
      } : {
        summary: 'Complete automatic plan', milestones: responseStages, tasks,
        taskAssignments: Object.fromEntries(planningContext.existingTeamTasks.filter(
          (item: { status: string; githubStageId: string | null }) => item.status === 'TODO' && !item.githubStageId,
        ).map((item: { id: string; milestoneId: string }) => [item.id, {
          milestoneKey: item.milestoneId === 'ai-abcdefgh1234-old-login' ? 'old-login' : null, refinement: null,
        }])),
      };
      return Response.json({
        id: `synthetic-${generationCalls}`, model: body.model, status: 'completed',
        usage: { input_tokens: 1000, input_tokens_details: { cached_tokens: 100 }, output_tokens: 20000, cost: 0.001583 },
        output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{
          type: 'output_text', text: JSON.stringify(chat ? { reply: 'Zapisuję etapy i zadania dla botów.', plan: payload } : payload),
        }] }],
      });
    }
    const planningTasks = body.text.format.schema.properties.tasks.maxItems !== 0;
    const approvedMilestones = planningContext.approvedMilestones;
    if (planningTasks) {
      assert.ok(approvedMilestones.length);
      assert.equal(body.text.format.schema.properties.milestones.maxItems, 0);
    } else {
      assert.equal(body.reasoning.effort, 'low');
    }
    const incrementalMilestones = [
      { key: 'api-gap', existingMilestoneId: 'api-foundation', title: 'API foundation', description: 'Existing API contract', dueDate: null, dependsOn: [] },
      {
        key: 'login', existingMilestoneId: null, title: 'Logowanie', description: 'Login screen and authentication',
        dueDate: null, dependsOn: [], taskIds: [loginTaskId],
        taskRefinements: [{
          taskId: loginTaskId, title: 'Create login screen',
          description: 'Implement only login UI and its tests; dashboard integration belongs to a separate stage.',
          acceptanceCriteria: ['Login accepts valid credentials.', 'Invalid credentials show an error.'],
          estimatedMinutes: 45, fileScopes: ['mobile/lib/login.dart'],
        }],
      },
      { key: 'ui-integration', existingMilestoneId: null, title: 'UI integration', description: 'Integrate validated API', dueDate: null, dependsOn: ['api-gap', 'login'] },
    ];
    if (mode === 'incremental') {
      assert.ok(planningContext.team.roadmap.some((stage: { id: string }) => stage.id === 'api-foundation'));
      const existing = planningContext.existingTeamTasks.find((task: { id: string }) => task.id === existingTaskId);
      assert.equal(existing.status, 'COMPLETED');
      assert.deepEqual(existing.prerequisites, []);
      assert.ok(body.instructions.includes('existingTaskIds'));
    }
    const proposedMilestones = teamPlanSchema([botId], 'roadmap').shape.milestones.parse(
      approvedMilestones ?? (mode === 'covered' ? [] : mode === 'invalid-move'
        ? [{ ...incrementalMilestones[0], taskIds: [existingTaskId] }]
        : ['incremental', 'invalid-refinement'].includes(mode) ? incrementalMilestones
        : [{
          key: 'implementation', existingMilestoneId: null,
          title: `Synthetic milestone ${generationCalls}`, description: 'Synthetic application increment',
          dueDate: null, dependsOn: [],
        }]),
    );
    const taskMilestoneKey = approvedMilestones?.[0]?.key ?? 'implementation';
    const taskAssignments = Object.fromEntries(
      Object.keys(body.text.format.schema.properties.taskAssignments?.properties ?? {}).map(taskId => {
        const step = proposedMilestones.find(step => step.taskIds.includes(taskId));
        const edit = step?.taskRefinements.find(edit => edit.taskId === taskId);
        return [taskId, {
          milestoneKey: mode === 'invalid-refinement' && taskId === loginTaskId ? 'unknown-stage' : step?.key ?? null,
          refinement: edit ? {
            title: edit.title, description: edit.description, acceptanceCriteria: edit.acceptanceCriteria,
            estimatedMinutes: edit.estimatedMinutes, fileScopes: edit.fileScopes,
          } : null,
        }];
      }),
    );
    if (mode === 'invalid-move') taskAssignments[existingTaskId] = { milestoneKey: 'api-gap', refinement: null };
    const result = {
      summary: 'Synthetic analysis result',
      milestones: planningTasks ? mode === 'changed-roadmap'
        ? [{ ...approvedMilestones[0], title: 'Unauthorized stage edit' }] : []
        : proposedMilestones.map(({ taskIds: _ids, taskRefinements: _edits, ...step }) => step),
      ...(!planningTasks ? { taskAssignments } : {}),
      tasks: !planningTasks && !['invalid-assignee', 'duplicate'].includes(mode) ? [] : mode === 'incremental' ? [
        {
          botId, existingTaskId: null, requiredRole: 'Backend developer', assignmentWarning: null,
          title: 'Add missing API validation', description: 'Validate the existing contract without rewriting it.', priority: 'HIGH',
          key: 'validation', milestoneKey: 'api-gap', estimatedMinutes: 30, fileScopes: [],
          dependsOn: ['api-gap'], existingTaskIds: [],
          steps: ['Inspect existing API contract.', 'Implement missing input validation.'],
          acceptanceCriteria: ['Invalid inputs are rejected.', 'Existing clients keep working.'],
          verification: ['Run API contract regression tests.'],
        },
        {
          botId, existingTaskId: null, requiredRole: 'Frontend developer', assignmentWarning: null,
          title: 'Integrate UI with validated API', description: 'Connect the UI after the API validation is ready.', priority: 'NORMAL',
          key: 'integration', milestoneKey: 'ui-integration', estimatedMinutes: 30, fileScopes: [],
          dependsOn: ['api-gap', existingTaskId], existingTaskIds: [],
          steps: ['Read the API contract tests.', 'Integrate the validated endpoint.'],
          acceptanceCriteria: ['UI uses the documented API.', 'Integration tests pass.'],
          verification: ['Run the end-to-end integration tests.'],
        },
      ].reverse() : [{
        botId: mode === 'invalid-assignee' ? 'another-team-bot' : botId,
        existingTaskId: null, requiredRole: 'Synthetic specialist', assignmentWarning: null,
        title: mode === 'duplicate' ? 'Manual completed task' : `Generated task ${generationCalls}`,
        description: 'Implement the synthetic feature and verify acceptance tests.', priority: 'HIGH',
        key: 'fixture-task', dependsOn: [],
        milestoneKey: taskMilestoneKey, estimatedMinutes: 60, fileScopes: [], existingTaskIds: [],
        steps: ['Inspect synthetic repository.', 'Implement the tested feature.'],
        acceptanceCriteria: ['Synthetic feature works.', 'Synthetic tests pass.'],
        verification: ['Run the synthetic test suite.'],
      }, ...[2, 3].map(index => ({
        botId, existingTaskId: null, requiredRole: 'Synthetic specialist', assignmentWarning: null,
        title: `Generated task ${generationCalls} step ${index}`,
        description: 'Deliver the next synthetic increment.', priority: 'NORMAL',
        key: `fixture-step-${index}`, dependsOn: index === 2 ? ['fixture-task'] : ['fixture-task', 'fixture-step-2'],
        milestoneKey: taskMilestoneKey, estimatedMinutes: 30, fileScopes: [], existingTaskIds: [],
        steps: ['Read the prior implementation.', 'Implement the next increment.'],
        acceptanceCriteria: ['Increment is integrated.', 'Regression tests pass.'],
        verification: ['Run the synthetic test suite.'],
      }))],
    };
    if (mode === 'success') {
      const validate = new Ajv2020({ strict: false, allErrors: true }).compile(body.text.format.schema);
      const responseValue = JSON.parse(JSON.stringify(result));
      assert.ok(validate(responseValue), JSON.stringify(validate.errors));
    }
    return Response.json({
      id: `synthetic-${generationCalls}`, model: body.model, status: 'completed',
      usage: { input_tokens: 1000, input_tokens_details: { cached_tokens: 100 }, output_tokens: 200, cost: 0.001583 },
      output: [{
        type: 'message', role: 'assistant', status: 'completed',
        content: [{
          type: 'output_text', text: JSON.stringify(result),
        }],
      }],
    });
  };
  const fetcher: typeof fetch = async (value, options) => {
    try {
      return await fetcherImpl(value, options);
    } catch (error) {
      fetcherFailure = error instanceof Error ? error.stack ?? error.message : String(error);
      throw error;
    }
  };
  const server = createApp({
    prisma, fetcher,
    config: parseConfig({
      NODE_ENV: 'test', DATABASE_URL: databaseUrl, APP_ORIGIN: 'http://workspace.example.test',
      APP_ENCRYPTION_KEY: encryptionKey,
      OPENROUTER_API_KEY: 'synthetic-openrouter-key', OPENAI_ANALYSIS_ENABLED: 'true',
    }),
  });
  const app = {
    close: () => server.close(),
    inject: async (options: InjectOptions) => {
      const response = await server.inject(options);
      if (response.statusCode !== 409 || response.json().error?.code !== 'AI_TOKEN_QUOTE_REQUIRED') return response;
      return server.inject({
        ...options, headers: { ...options.headers, 'x-ai-token-quote': response.json().quote.ticket },
      });
    },
  };
  context.after(() => app.close());
  const register = async () => {
    const response = await app.inject({
      method: 'POST', url: '/api/auth/register',
      payload: { email: `ai+${randomUUID()}@workspace.example.test`, password: 'Synthetic-password-12345' },
    });
    assert.equal(response.statusCode, 201, response.body);
    const result = response.json();
    await prisma.tokenWallet.create({ data: { userId: result.user.id, balanceMicros: 1_000_000_000 } });
    return { userId: result.user.id as string, headers: { authorization: `Bearer ${result.sessionToken}`, 'x-csrf-token': result.csrfToken as string } };
  };
  const alice = await register();
  const bob = await register();
  const account = await prisma.gitHubAccount.create({
    data: {
      userId: alice.userId, githubUserId: 'synthetic-ai', login: 'synthetic-ai',
      encryptedAccessToken: encryptSecret('fixture-token-never-send', encryptionKey), scopes: ['repo'],
    },
  });
  const project = await prisma.project.create({ data: { userId: alice.userId, name: 'Synthetic analysis project', brief: 'Synthetic feature brief' } });
  projectId = project.id;
  const bot = await prisma.bot.create({
    data: {
      userId: alice.userId, projectId: project.id, name: 'Synthetic bot', repositoryId: '123',
      repository: 'synthetic/repository', defaultBranch: 'main', systemPrompt: 'Implement synthetic features with tests.',
    },
  });
  botId = bot.id;
  const team = await prisma.team.create({
    data: { userId: alice.userId, projectId: project.id, name: `Synthetic AI team ${randomUUID()}`, bots: { create: { botId } } },
  });
  const manual = await prisma.projectTask.create({
    data: {
      userId: alice.userId, projectId: project.id, teamId: team.id, botId,
      title: 'Manual completed task', status: 'COMPLETED', priority: 'LOW',
    },
  });
  const bytes = Buffer.from('Synthetic UTF-8 attachment: zażółć');
  await prisma.workspaceFile.create({
    data: {
      userId: alice.userId, projectId: project.id, filename: 'synthetic.md', sizeBytes: bytes.length,
      contentHash: createHash('sha256').update(bytes).digest('hex'), encryptedContent: encryptSecret(bytes.toString('base64'), encryptionKey),
    },
  });
  const path = `/api/workspace/teams/${team.id}/analyses`;
  assert.equal((await app.inject({ method: 'GET', url: path })).statusCode, 401);
  assert.equal((await app.inject({ method: 'GET', url: path, headers: bob.headers })).statusCode, 404);
  assert.equal((await app.inject({ method: 'POST', url: path, headers: bob.headers, payload: { requestKey: randomUUID() } })).statusCode, 404);
  assert.equal((await app.inject({
    method: 'POST', url: path, headers: { authorization: alice.headers.authorization }, payload: { requestKey: randomUUID() },
  })).statusCode, 403);
  const history = await app.inject({ method: 'GET', url: path, headers: alice.headers });
  assert.equal(history.statusCode, 200, history.body);
  assert.equal(history.json().enabled, true);
  assert.deepEqual(history.json().analyses, []);
  const wait = async (id: string) => {
    for (let attempt = 0; attempt < 100; attempt++) {
      const job = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id } });
      if (!['QUEUED', 'RUNNING'].includes(job.status)) return job;
      await delay(100);
    }
    throw new Error('Synthetic worker did not finish in time.');
  };
  const enqueue = async () => {
    const requestKey = randomUUID();
    const response = await app.inject({ method: 'POST', url: path, headers: alice.headers, payload: { requestKey, autoApply: false } });
    assert.equal(response.statusCode, 202, response.body);
    const result = response.json().analysis;
    assert.ok(result.reservationHeldMicros > 0);
    const stored = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: result.id } });
    assert.equal(result.reservationHeldMicros, stored.reservedCostMicros);
    assert.equal(result.reservedTokens, stored.reservedCostMicros / 1000);
    assert.equal('leaseToken' in result, false);
    assert.equal('inputFingerprint' in result, false);
    return { id: result.id as string, requestKey };
  };
  const first = await enqueue();
  const duplicate = await app.inject({ method: 'POST', url: path, headers: alice.headers, payload: { requestKey: first.requestKey, autoApply: false } });
  assert.equal(duplicate.statusCode, 200);
  assert.equal(duplicate.json().analysis.id, first.id);
  const completed = await wait(first.id);
  assert.equal(
    completed.status,
    'COMPLETED',
    `${completed.errorCode ?? ''}: ${completed.errorMessage ?? ''}; generationCalls=${generationCalls}; fetcherFailure=${fetcherFailure ?? 'none'}`,
  );
  assert.equal(completed.estimatedCostMicros, 1583);
  assert.equal(generationCalls, 1);
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 1, 'Analysis must not apply tasks without owner approval.');
  assert.deepEqual((await prisma.team.findUniqueOrThrow({ where: { id: team.id } })).roadmap, []);
  const approvalPath = `/api/workspace/analyses/${first.id}/approve`;
  const version = (await prisma.team.findUniqueOrThrow({ where: { id: team.id } })).updatedAt.toISOString();
  const approval = { mode: 'append', version, confirmed: true };
  assert.equal((await app.inject({ method: 'POST', url: approvalPath, headers: bob.headers, payload: approval })).statusCode, 404);
  assert.equal((await app.inject({ method: 'POST', url: approvalPath, headers: { authorization: alice.headers.authorization }, payload: approval })).statusCode, 403);
  const applied = await app.inject({ method: 'POST', url: approvalPath, headers: alice.headers, payload: approval });
  assert.equal(applied.statusCode, 200, applied.body);
  assert.equal(applied.json().analysis.result.addedTaskCount, 0);
  const taskJobId = applied.json().analysis.result.taskAnalysisId;
  assert.ok(taskJobId, 'Approving the roadmap must automatically enqueue bot-task planning.');
  assert.equal((await app.inject({ method: 'POST', url: approvalPath, headers: alice.headers, payload: approval })).statusCode, 200);
  const taskJob = await wait(taskJobId);
  assert.equal(taskJob.status, 'COMPLETED', taskJob.errorMessage ?? undefined);
  assert.equal(generationCalls, 2);
  assert.equal((await prisma.team.findUniqueOrThrow({ where: { id: team.id } })).roadmap instanceof Array, true);
  const tasks = await prisma.projectTask.findMany({ where: { teamId: team.id } });
  assert.equal(tasks.length, 4);
  const generated = tasks.filter(task => task.id !== manual.id);
  assert.ok(generated.every(task => task.milestoneId && task.estimatedMinutes && task.acceptanceCriteria.length === 2));
  assert.ok(generated.every(task => task.description.includes('KROKI WYKONANIA:') && task.description.includes('WERYFIKACJA I DOWODY:') && task.description.length <= 5000));
  const last = generated.find(task => task.title.endsWith('step 3'))!;
  const edges = await prisma.taskDependency.findMany({ where: { taskId: { in: generated.map(task => task.id) } } });
  assert.equal(edges.length, 3);
  assert.equal(edges.filter(edge => edge.taskId === last.id).length, 2);
  assert.equal(tasks.find((task) => task.id === manual.id)?.status, 'COMPLETED');
  assert.equal(tasks.find((task) => task.id !== manual.id)?.botId, botId);
  assert.equal((await prisma.bot.findUniqueOrThrow({ where: { id: botId } })).status, 'IDLE');
  const replay = await app.inject({ method: 'POST', url: path, headers: alice.headers, payload: { requestKey: first.requestKey, autoApply: false } });
  assert.equal(replay.statusCode, 200);
  assert.equal(replay.json().analysis.status, 'COMPLETED');
  assert.equal(generationCalls, 2);
  assert.equal((await app.inject({ method: 'GET', url: `/api/workspace/analyses/${first.id}`, headers: bob.headers })).statusCode, 404);
  const differentReplay = await app.inject({
    method: 'POST', url: approvalPath, headers: alice.headers, payload: { ...approval, mode: 'replace' },
  });
  assert.equal(differentReplay.statusCode, 409, differentReplay.body);
  assert.equal(differentReplay.json().error.code, 'AI_PLAN_ALREADY_APPLIED');

  const replacement = await wait((await enqueue()).id);
  assert.equal(replacement.status, 'COMPLETED');
  const replacementVersion = (await prisma.team.findUniqueOrThrow({ where: { id: team.id } })).updatedAt.toISOString();
  const replacementPath = `/api/workspace/analyses/${replacement.id}/approve`;
  const existingTasks = await app.inject({
    method: 'POST', url: replacementPath, headers: alice.headers,
    payload: { mode: 'replace', confirmed: true, version: replacementVersion },
  });
  assert.equal(existingTasks.statusCode, 409, existingTasks.body);
  assert.equal(existingTasks.json().error.code, 'AI_PLAN_HAS_TASKS');
  await prisma.team.update({ where: { id: team.id }, data: { description: 'Owner edited scope after proposal generation.' } });
  const staleProposal = await app.inject({
    method: 'POST', url: replacementPath, headers: alice.headers,
    payload: { mode: 'append', confirmed: true, version: replacementVersion },
  });
  assert.equal(staleProposal.statusCode, 409, staleProposal.body);
  assert.equal(staleProposal.json().error.code, 'AI_SOURCE_CHANGED');
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 4);

  const existingRoadmap = roadmapSchema.parse((await prisma.team.findUniqueOrThrow({ where: { id: team.id } })).roadmap);
  await prisma.team.update({ where: { id: team.id }, data: { roadmap: roadmapSchema.parse([
    ...existingRoadmap,
    ...Array.from({ length: 200 - existingRoadmap.length }, (_, index) => ({ id: `planned-${index}`, title: `Planned ${index}` })),
  ]) } });
  const fullRoadmapProposal = await wait((await enqueue()).id);
  assert.equal(fullRoadmapProposal.status, 'FAILED');
  assert.equal(fullRoadmapProposal.errorCode, 'ROADMAP_LIMIT');
  const superseded = await app.inject({
    method: 'POST', url: replacementPath, headers: alice.headers,
    payload: { mode: 'append', confirmed: true, version: replacementVersion },
  });
  assert.equal(superseded.statusCode, 409, superseded.body);
  assert.equal(superseded.json().error.code, 'AI_PROPOSAL_SUPERSEDED');
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 4);
  await prisma.team.update({ where: { id: team.id }, data: { roadmap: existingRoadmap } });

  mode = 'invalid-assignee';
  const invalidAssignee = await wait((await enqueue()).id);
  assert.equal(invalidAssignee.status, 'PAUSED');
  assert.equal(invalidAssignee.errorCode, 'AI_RECOVERY_EXHAUSTED');
  const invalidAssigneeAttempts = await prisma.auditEvent.findMany({
    where: { targetId: invalidAssignee.id, action: 'AI_RECOVERY_ATTEMPT' },
    select: { details: true },
  });
  assert.ok(invalidAssigneeAttempts.length > 0);
  assert.ok(invalidAssigneeAttempts.every(({ details }) => {
    const attempt = z.object({
      reason: z.literal('OPENROUTER_RESULT_INVALID'),
      status: z.literal('COMPLETED'),
      costMicros: z.literal(1583),
    }).safeParse(details);
    return attempt.success;
  }));
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 4);

  mode = 'changed';
  const changed = await wait((await enqueue()).id);
  assert.equal(changed.status, 'FAILED');
  assert.equal(changed.errorCode, 'AI_SOURCE_CHANGED');
  assert.equal(changed.estimatedCostMicros, 1583,
    'The charge follows the provider-confirmed cost returned by OpenRouter.');
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id } }), 4);
  mode = 'rejected';
  const rejectedJob = await wait((await enqueue()).id);
  assert.equal(rejectedJob.status, 'PAUSED');
  assert.equal(rejectedJob.estimatedCostMicros, 0);
  assert.equal(rejectedJob.errorCode, 'AI_RECOVERY_EXHAUSTED');
  mode = 'uncertain';
  const uncertain = await wait((await enqueue()).id);
  assert.equal(uncertain.status, 'PAUSED');
  assert.equal(uncertain.errorCode, 'AI_RECOVERY_EXHAUSTED');
  assert.equal(uncertain.estimatedCostMicros, 0);
  const callCount = generationCalls;
  await delay(1200);
  assert.equal(generationCalls, callCount);
  const month = uncertain.budgetMonth;
  const budget = await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month } });
  const monthAnalyses = await prisma.aiAnalysis.findMany({
    where: { budgetMonth: month }, select: { id: true, estimatedCostMicros: true },
  });
  const recoveryAttempts = await prisma.auditEvent.findMany({
    where: { targetId: { in: monthAnalyses.map(analysis => analysis.id) }, action: 'AI_RECOVERY_ATTEMPT' },
    select: { details: true },
  });
  const recoveryCharges = recoveryAttempts.reduce((total, { details }) => {
    const attempt = z.object({
      status: z.literal('COMPLETED'), costMicros: z.number().int().nonnegative(),
    }).passthrough().safeParse(details);
    return total + (attempt.success ? attempt.data.costMicros : 0);
  }, 0);
  const analysisCharges = monthAnalyses.reduce((total, analysis) => total + (analysis.estimatedCostMicros ?? 0), 0);
  assert.equal(budget.spentMicros, BigInt(analysisCharges + recoveryCharges),
    'Spend includes settled analysis results and provider-confirmed recovery attempts.');
  const uncertainAttempts = recoveryAttempts.flatMap(({ details }) => {
    const attempt = z.object({
      status: z.literal('UNKNOWN'), reservedCostMicros: z.number().int().positive(), parentId: z.string(),
    }).passthrough().safeParse(details);
    return attempt.success && attempt.data.parentId === uncertain.id
      ? [attempt.data.reservedCostMicros] : [];
  });
  assert.ok(uncertainAttempts.length > 0);
  const queued = await prisma.auditEvent.findFirstOrThrow({
    where: { targetId: uncertain.id, action: 'AI_ANALYSIS_QUEUED' }, select: { details: true },
  });
  const maximumCostMicros = z.object({ maximumCostMicros: z.number().int().positive() })
    .parse(queued.details).maximumCostMicros;
  assert.equal(uncertain.reservedCostMicros + uncertainAttempts.reduce((total, amount) => total + amount, 0),
    maximumCostMicros);
  const status = await app.inject({ method: 'GET', url: `/api/workspace/analyses/${uncertain.id}`, headers: alice.headers });
  assert.equal(status.statusCode, 200);
  assert.equal(status.json().analysis.reservationHeldMicros, 0,
    'Paused analysis releases its remaining parent reservation; uncertain attempts keep their own holds.');
  assert.equal(status.json().analysis.estimatedCostMicros, uncertain.estimatedCostMicros);

  mode = 'success';
  const retryTeam = await prisma.team.create({
    data: { userId: alice.userId, projectId, name: 'Explicit task-planning retry', bots: { create: { botId } } },
  });
  const retryParentResponse = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${retryTeam.id}/analyses`,
    headers: alice.headers, payload: { requestKey: randomUUID(), autoApply: false },
  });
  assert.equal(retryParentResponse.statusCode, 202, retryParentResponse.body);
  const retryParent = await wait(retryParentResponse.json().analysis.id);
  assert.equal(retryParent.status, 'COMPLETED', retryParent.errorMessage ?? undefined);
  const retryPath = `/api/workspace/analyses/${retryParent.id}/tasks`;
  const retryRequest = { requestKey: randomUUID() };
  const notApproved = await app.inject({ method: 'POST', url: retryPath, headers: alice.headers, payload: retryRequest });
  assert.equal(notApproved.statusCode, 409, notApproved.body);
  assert.equal(notApproved.json().error.code, 'AI_PLAN_UNAVAILABLE');
  mode = 'changed-roadmap';
  const retryApproval = await app.inject({
    method: 'POST', url: `/api/workspace/analyses/${retryParent.id}/approve`,
    headers: alice.headers, payload: {
      mode: 'append', confirmed: true,
      version: (await prisma.team.findUniqueOrThrow({ where: { id: retryTeam.id } })).updatedAt.toISOString(),
    },
  });
  assert.equal(retryApproval.statusCode, 200, retryApproval.body);
  const failedChild = await wait(retryApproval.json().analysis.result.taskAnalysisId);
  assert.equal(failedChild.status, 'PAUSED');
  assert.equal(failedChild.errorCode, 'AI_RECOVERY_EXHAUSTED');
  assert.equal(await prisma.projectTask.count({ where: { teamId: retryTeam.id } }), 0);
  assert.equal((await prisma.team.findUniqueOrThrow({ where: { id: retryTeam.id } })).roadmap instanceof Array, true);
  mode = 'success';
  const pausedReplay = await app.inject({ method: 'POST', url: retryPath, headers: alice.headers, payload: retryRequest });
  assert.equal(pausedReplay.statusCode, 200, pausedReplay.body);
  assert.equal(pausedReplay.json().analysis.id, failedChild.id);
  const resumePath = `/api/workspace/analyses/${failedChild.id}/resume`;
  const unauthorizedResume = await app.inject({
    method: 'POST', url: resumePath, headers: bob.headers, payload: retryRequest,
  });
  assert.equal(unauthorizedResume.statusCode, 409);
  assert.equal(unauthorizedResume.json().error.code, 'AI_RESUME_UNAVAILABLE');
  const retried = await app.inject({ method: 'POST', url: resumePath, headers: alice.headers, payload: retryRequest });
  assert.equal(retried.statusCode, 200, retried.body);
  const retriedId = retried.json().analysis.id;
  assert.notEqual(retriedId, failedChild.id);
  assert.equal((await wait(retriedId)).status, 'COMPLETED');
  const completedCalls = generationCalls;
  const retryReplay = await app.inject({ method: 'POST', url: resumePath, headers: alice.headers, payload: retryRequest });
  assert.equal(retryReplay.statusCode, 200, retryReplay.body);
  assert.equal(retryReplay.json().analysis.id, retriedId);
  assert.equal(generationCalls, completedCalls);
  assert.equal(await prisma.projectTask.count({ where: { teamId: retryTeam.id } }), 3);

  mode = 'incremental';
  const existingTeam = await prisma.team.create({ data: {
    userId: alice.userId, projectId, name: 'Existing team with roadmap and work',
    roadmap: [
      { id: 'api-foundation', title: 'API foundation', description: 'Existing API contract', dueDate: null, dependsOn: [], status: 'PLANNED', fields: { Owner: 'Backend' } },
      { id: 'initial-plan', title: 'Istniejące zadania', description: '', dueDate: null, dependsOn: [], status: 'PLANNED', fields: {} },
    ],
    bots: { create: { botId } },
  } });
  const existingTask = await prisma.projectTask.create({ data: {
    userId: alice.userId, projectId, teamId: existingTeam.id, botId,
    milestoneId: 'api-foundation', title: 'Existing API contract task', description: 'Completed API contract and tests', status: 'COMPLETED',
  } });
  existingTaskId = existingTask.id;
  const loginTask = await prisma.projectTask.create({ data: {
    userId: alice.userId, projectId, teamId: existingTeam.id, botId,
    milestoneId: 'initial-plan', title: 'Create login and dashboard UI', description: 'Existing broad task for login and dashboard UI', status: 'TODO',
    prerequisites: { create: { dependsOnTaskId: existingTask.id } },
  } });
  loginTaskId = loginTask.id;
  mode = 'invalid-refinement';
  const invalidRefinementRequest = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${existingTeam.id}/analyses`,
    headers: alice.headers, payload: { requestKey: randomUUID(), autoApply: false },
  });
  assert.equal(invalidRefinementRequest.statusCode, 202, invalidRefinementRequest.body);
  const invalidRefinement = await wait(invalidRefinementRequest.json().analysis.id);
  assert.equal(invalidRefinement.status, 'FAILED');
  assert.equal(invalidRefinement.errorCode, 'OPENAI_RESULT_INVALID');
  assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: loginTask.id } })).title, loginTask.title);
  assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: existingTask.id } })).status, 'COMPLETED');
  mode = 'covered';
  const incompleteRequest = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${existingTeam.id}/analyses`,
    headers: alice.headers, payload: { requestKey: randomUUID(), autoApply: false },
  });
  assert.equal(incompleteRequest.statusCode, 202, incompleteRequest.body);
  const incomplete = await wait(incompleteRequest.json().analysis.id);
  assert.equal(incomplete.status, 'FAILED');
  assert.equal(incomplete.errorCode, 'AI_ROADMAP_INCOMPLETE', 'Existing tasks in a placeholder still require functional decomposition.');
  mode = 'incremental';
  const incrementalRequest = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${existingTeam.id}/analyses`,
    headers: alice.headers, payload: { requestKey: randomUUID(), autoApply: false },
  });
  assert.equal(incrementalRequest.statusCode, 202, incrementalRequest.body);
  const incrementalParent = await wait(incrementalRequest.json().analysis.id);
  assert.equal(incrementalParent.status, 'COMPLETED', incrementalParent.errorMessage ?? undefined);
  const savedProposal = incrementalParent.result as { proposal: { milestones: { key: string; dependsOn: string[] }[] } };
  assert.deepEqual(savedProposal.proposal.milestones.find(step => step.key === 'login')?.dependsOn, ['api-gap']);
  const incrementalApproval = await app.inject({
    method: 'POST', url: `/api/workspace/analyses/${incrementalParent.id}/approve`,
    headers: alice.headers, payload: { mode: 'append', confirmed: true, version: existingTeam.updatedAt.toISOString() },
  });
  assert.equal(incrementalApproval.statusCode, 200, incrementalApproval.body);
  assert.equal((await wait(incrementalApproval.json().analysis.result.taskAnalysisId)).status, 'COMPLETED');
  const supplemented = await prisma.team.findUniqueOrThrow({ where: { id: existingTeam.id } });
  const supplementedRoadmap = supplemented.roadmap as { id: string; fields: Record<string, string>; dependsOn: string[] }[];
  assert.equal(supplementedRoadmap.length, 5, 'Preserve required project stages, reuse the API stage, and split the placeholder into functional stages.');
  assert.deepEqual(supplementedRoadmap.slice(0, 2).map(step => step.id), ['repository-analysis', 'application-control']);
  assert.equal(supplementedRoadmap[2].id, 'api-foundation');
  assert.deepEqual(supplementedRoadmap[2].fields, { Owner: 'Backend' });
  const loginStage = supplementedRoadmap[3];
  assert.deepEqual(loginStage.dependsOn, ['api-foundation']);
  assert.deepEqual(supplementedRoadmap[4].dependsOn, ['api-foundation', loginStage.id]);
  assert.ok(!supplementedRoadmap.some(step => step.id === 'initial-plan'));
  const supplementedTasks = await prisma.projectTask.findMany({ where: { teamId: existingTeam.id }, include: { prerequisites: true } });
  assert.equal(supplementedTasks.length, 4);
  assert.equal(supplementedTasks.find(task => task.id === loginTaskId)?.milestoneId, loginStage.id);
  const refinedLogin = supplementedTasks.find(task => task.id === loginTaskId)!;
  assert.equal(refinedLogin.title, 'Create login screen');
  assert.equal(refinedLogin.botId, loginTask.botId);
  assert.equal(refinedLogin.estimatedMinutes, 45);
  assert.deepEqual(refinedLogin.fileScopes, ['mobile/lib/login.dart']);
  const refinementAudit = await prisma.auditEvent.findFirstOrThrow({ where: { action: 'AI_TASK_REFINED', targetId: loginTaskId } });
  assert.equal((refinementAudit.details as { previous: { title: string } }).previous.title, loginTask.title);
  assert.equal(supplementedTasks.find(task => task.id === existingTaskId)?.status, 'COMPLETED');
  const validation = supplementedTasks.find(task => task.title === 'Add missing API validation')!;
  const integration = supplementedTasks.find(task => task.title === 'Integrate UI with validated API')!;
  assert.equal(validation.milestoneId, 'api-foundation');
  assert.deepEqual(validation.prerequisites.map(edge => edge.dependsOnTaskId), [existingTaskId]);
  assert.deepEqual(new Set(integration.prerequisites.map(edge => edge.dependsOnTaskId)), new Set([existingTaskId, validation.id]));
  mode = 'covered';
  const coveredRequest = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${existingTeam.id}/analyses`,
    headers: alice.headers, payload: { requestKey: randomUUID(), autoApply: false },
  });
  assert.equal(coveredRequest.statusCode, 202, coveredRequest.body);
  const covered = await wait(coveredRequest.json().analysis.id);
  assert.equal(covered.status, 'COMPLETED', covered.errorMessage ?? undefined);
  const noChanges = await app.inject({
    method: 'POST', url: `/api/workspace/analyses/${covered.id}/approve`,
    headers: alice.headers, payload: { mode: 'append', confirmed: true, version: supplemented.updatedAt.toISOString() },
  });
  assert.equal(noChanges.statusCode, 409, noChanges.body);
  assert.equal(noChanges.json().error.code, 'AI_PLAN_NO_CHANGES');
  assert.equal(await prisma.projectTask.count({ where: { teamId: existingTeam.id } }), 4);
  expectRevision = true;
  const revisionBody = { requestKey: randomUUID(), revisionOf: covered.id, instructions: 'Rozdziel logowanie i panel klienta', autoApply: false };
  const revision = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${existingTeam.id}/analyses`, headers: alice.headers, payload: revisionBody,
  });
  assert.equal(revision.statusCode, 202, revision.body);
  assert.equal((await wait(revision.json().analysis.id)).status, 'COMPLETED');
  const revisionReplay = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${existingTeam.id}/analyses`, headers: alice.headers, payload: revisionBody,
  });
  assert.equal(revisionReplay.json().analysis.id, revision.json().analysis.id);
  const changedRevision = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${existingTeam.id}/analyses`, headers: alice.headers,
    payload: { ...revisionBody, instructions: 'Zupełnie inny zakres poprawki' },
  });
  assert.equal(changedRevision.statusCode, 409, changedRevision.body);
  assert.equal(changedRevision.json().error.code, 'AI_REQUEST_KEY_CONFLICT');
  expectRevision = false;
  const oldRevision = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${existingTeam.id}/analyses`, headers: alice.headers,
    payload: { ...revisionBody, requestKey: randomUUID() },
  });
  assert.equal(oldRevision.statusCode, 409, oldRevision.body);
  assert.equal(oldRevision.json().error.code, 'AI_PROPOSAL_SUPERSEDED');
  const taskOrder = await app.inject({
    method: 'GET', url: `/api/workspace/teams/${existingTeam.id}/roadmap`, headers: alice.headers,
  });
  assert.equal(taskOrder.statusCode, 200, taskOrder.body);
  const displayedIds = taskOrder.json().tasks.map((task: { id: string }) => task.id);
  assert.ok(displayedIds.indexOf(existingTaskId) < displayedIds.indexOf(validation.id));
  assert.ok(displayedIds.indexOf(validation.id) < displayedIds.indexOf(integration.id));
  mode = 'invalid-move';
  const invalidMoveRequest = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${existingTeam.id}/analyses`,
    headers: alice.headers, payload: { requestKey: randomUUID(), autoApply: false },
  });
  assert.equal(invalidMoveRequest.statusCode, 202, invalidMoveRequest.body);
  const invalidMove = await wait(invalidMoveRequest.json().analysis.id);
  assert.equal(invalidMove.status, 'PAUSED');
  assert.equal(invalidMove.errorCode, 'AI_RECOVERY_EXHAUSTED');
  assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: existingTaskId } })).status, 'COMPLETED');
  assert.equal(await prisma.projectTask.count({ where: { teamId: existingTeam.id } }), 4);

  const secondBot = await prisma.bot.create({ data: {
    userId: alice.userId, projectId: project.id, name: 'Synthetic frontend specialist',
    repositoryId: '123', repository: 'synthetic/repository', defaultBranch: 'main',
    systemPrompt: 'Design and implement accessible frontend with tests.',
  } });
  const automaticTeam = await prisma.team.create({ data: {
    userId: alice.userId, projectId, name: 'Automatic complete plan',
    roadmap: [
      { id: 'historical', title: 'Istniejące zadania', status: 'PLANNED', description: '', dueDate: null, dependsOn: [], fields: {} },
      { id: 'ai-abcdefgh1234-old-login', title: 'Logowanie', status: 'PLANNED', description: 'Detailed synthetic stage', dueDate: null, dependsOn: ['historical'], fields: {} },
    ],
    bots: { create: [{ botId }, { botId: secondBot.id }] },
  } });
  const started = await prisma.projectTask.create({ data: {
    userId: alice.userId, projectId, teamId: automaticTeam.id, botId,
    title: 'Keep started history', status: 'IN_PROGRESS', milestoneId: 'historical',
  } });
  const automaticPath = `/api/workspace/teams/${automaticTeam.id}/analyses`;
  const userPolicy = (await app.inject({ method: 'GET', url: '/api/workspace/costs', headers: alice.headers })).json().openai.policy;
  const increasedPolicy = {
    chatActionLimitMicros: userPolicy.chatActionLimitMicros,
    pdfActionLimitMicros: userPolicy.pdfActionLimitMicros,
    analysisActionLimitMicros: userPolicy.analysisActionLimitMicros,
    inputTokenLimit: userPolicy.inputTokenLimit, outputTokenLimit: 32768,
    complexModelEnabled: userPolicy.complexModelEnabled, updatedAt: userPolicy.updatedAt,
  };
  assert.equal((await app.inject({
    method: 'POST', url: '/api/workspace/costs/openai-policy', headers: alice.headers,
    payload: { ...increasedPolicy, outputTokenLimit: 32769 },
  })).statusCode, 410);
  const increased = await app.inject({
    method: 'POST', url: '/api/workspace/costs/openai-policy', headers: alice.headers, payload: increasedPolicy,
  });
  assert.equal(increased.statusCode, 410, increased.body);
  await prisma.projectTask.create({ data: {
    userId: alice.userId, projectId, teamId: automaticTeam.id, botId,
    title: 'Legacy backend contract', status: 'TODO', milestoneId: 'ai-abcdefgh1234-old-login',
  } });
  const syntheticPdf = Buffer.from('%PDF-1.7\nSynthetic project requirements');
  const projectDocument = await prisma.document.create({ data: {
    projectId, filename: 'authentication-requirements.pdf',
    versions: { create: {
      uploadedById: alice.userId, version: 1,
      contentHash: createHash('sha256').update(syntheticPdf).digest('hex'),
      sizeBytes: syntheticPdf.length, pageCount: 2,
      encryptedContent: encryptSecret(syntheticPdf.toString('base64'), encryptionKey),
      extractedText: 'Ogólne wymagania projektu.\fLogowanie wymaga weryfikacji MFA i rotacji tokenów.',
    } },
  } });
  {
    const source = await loadTeamAnalysisSource(prisma, alice.userId, automaticTeam.id);
    assert.equal(source.documents.length, 1);
    assert.equal(source.documents[0]?.documentId, projectDocument.id);
    assert.match(JSON.stringify(source.team.roadmap), /Logowanie/);
    assert.ok(source.team.project);
    const project = source.team.project;
    const loginId = 'ai-abcdefgh1234-old-login';
    const existing = project.tasks.find(task => task.teamId === automaticTeam.id && task.status === 'TODO')!;
    const protectedSource = {
      ...source, team: { ...source.team, project: {
        ...project, tasks: project.tasks.map(task => task.id === started.id ? { ...task, milestoneId: loginId } : task),
      } },
    };
    const prepared = await prepareTeamAnalysis(
      prisma, protectedSource, encryptionKey, 'combined', undefined, undefined, false, false, 'Logowanie MFA',
    );
    const userMessage = prepared.request.input.find(message => message.role === 'user');
    assert.ok(userMessage);
    const evidenceInput = userMessage.content.find(item =>
      item.type === 'input_text' && item.text.includes('retrievedProjectEvidence'));
    assert.ok(evidenceInput?.type === 'input_text');
    const evidencePayload = JSON.parse(evidenceInput.text) as {
      retrievedProjectEvidence: {
        documentId: string; filename: string; version: number; page: number | null; excerpt: string;
      }[];
    };
    assert.ok(evidencePayload.retrievedProjectEvidence.some(evidence =>
      evidence.documentId === projectDocument.id &&
      evidence.filename === 'authentication-requirements.pdf' &&
      evidence.version === 1 && evidence.page === 2 &&
      evidence.excerpt.includes('weryfikacji MFA i rotacji tokenów')));
    const stageSchema = z.object({
      properties: z.object({ milestones: z.object({
        items: z.object({ properties: z.object({
          kind: z.object({ enum: z.array(z.string()) }),
          tasks: z.object({ items: z.object({ $ref: z.string() }) }),
        }) }).passthrough(),
      }) }),
    }).parse(prepared.request.text.format.schema).properties.milestones.items;
    assert.equal(stageSchema.anyOf, undefined);
    assert.deepEqual(stageSchema.properties.kind.enum, ['research', 'feature', 'tests', 'history']);
    assert.equal(stageSchema.properties.tasks.items.$ref, '#/$defs/task');
    assert.ok(!JSON.stringify(prepared.request.text.format.schema).includes('(?!'));
    const task = (key: string) => ({
      key, title: `Detailed ${key}`, botId, existingTaskId: null, requiredRole: 'Backend', assignmentWarning: null,
      description: 'Implement the precisely scoped feature with explicit handoff and validation.',
      priority: 'NORMAL', dependsOn: [], estimatedMinutes: 30, fileScopes: [],
      steps: ['Inspect existing requirements.', 'Implement and verify this scope.'],
      acceptanceCriteria: ['The scope is fully implemented.', 'Relevant automated tests pass.'],
      verification: ['Run relevant automated tests.'],
    });
    const login = {
      key: 'login', kind: 'feature', title: 'Logowanie', description: '', dueDate: null,
      existingMilestoneId: loginId, dependsOn: ['analysis-research'],
      tasks: [
        { ...task('backend-existing'), title: existing.title, existingTaskId: existing.id },
        { ...task('login-design'), botId: secondBot.id },
      ],
    };
    const proposal = {
      summary: 'Count protected work without duplicating implementation.',
      milestones: [
        { key: 'analysis-research', kind: 'research', title: 'Analiza projektu i research', description: '',
          dueDate: null, existingMilestoneId: null, dependsOn: [], tasks: [task('repo-analysis'), task('topic-research')] },
        login,
        { key: 'final-tests', kind: 'tests', title: 'Testy końcowe', description: '',
          dueDate: null, existingMilestoneId: null, dependsOn: ['login'], tasks: [task('final-regression')] },
      ],
    };
    assert.equal(prepared.schema.safeParse(proposal).success, true,
      'One protected task plus one reused TODO and one new task meet the three-task minimum.');
    assert.equal(prepared.schema.safeParse({
      ...proposal, milestones: proposal.milestones.map(step => step === login ? { ...login, tasks: login.tasks.slice(0, 1) } : step),
    }).success, false, 'Protected work must not disable the actual three-task minimum.');
    assert.ok(!prepared.request.instructions.includes('taskAssignments.refinement'));
    assert.ok(!prepared.request.instructions.includes('W etapie 1 tasks pozostaw puste'));
    assert.deepEqual(await prisma.projectTask.findUniqueOrThrow({ where: { id: started.id } }), started);
  }
  mode = 'incomplete-complete';
  const incompleteAutomatic = await app.inject({
    method: 'POST', url: automaticPath, headers: alice.headers, payload: { requestKey: randomUUID() },
  });
  assert.equal(incompleteAutomatic.statusCode, 202, incompleteAutomatic.body);
  const failedAutomatic = await wait(incompleteAutomatic.json().analysis.id);
  assert.equal(failedAutomatic.status, 'PAUSED', failedAutomatic.errorMessage ?? undefined);
  assert.equal(failedAutomatic.errorCode, 'AI_RECOVERY_EXHAUSTED');
  assert.equal(await prisma.projectTask.count({ where: { teamId: automaticTeam.id } }), 2, 'Incomplete plan must roll back every task and stage.');
  assert.equal((await prisma.team.findUniqueOrThrow({ where: { id: automaticTeam.id } })).roadmap instanceof Array, true);
  mode = 'complete';
  const beforeAutomatic = generationCalls;
  const automaticRequestKey = randomUUID();
  const automaticBody = { requestKey: automaticRequestKey, instructions: 'Utwórz kompletną Road Map z zadaniami dla botów.' };
  const automaticResponse = await app.inject({
    method: 'POST', url: automaticPath, headers: alice.headers, payload: automaticBody,
  });
  assert.equal(automaticResponse.statusCode, 202, automaticResponse.body);
  const automatic = await wait(automaticResponse.json().analysis.id);
  assert.equal(automatic.status, 'COMPLETED', automatic.errorMessage ?? undefined);
  assert.equal(automatic.outputTokenLimit, 32768);
  assert.equal(automatic.outputTokens, 20000);
  assert.equal(generationCalls, beforeAutomatic + 1, 'Etapy and tasks require exactly one provider call.');
  const automaticResult = automatic.result as { phase: string; appliedAt: string; sourceVersion: string; sourceFingerprint: string; addedTaskCount: number; taskAnalysisId?: string };
  assert.equal(automaticResult.phase, 'combined');
  assert.ok(automaticResult.appliedAt);
  assert.ok(automaticResult.sourceVersion);
  assert.ok(automaticResult.sourceFingerprint);
  assert.equal(automaticResult.addedTaskCount, 6);
  assert.equal(automaticResult.taskAnalysisId, undefined);
  const automaticRoadmap = (await prisma.team.findUniqueOrThrow({ where: { id: automaticTeam.id } })).roadmap as { id: string; title: string; dependsOn: string[]; position: { x: number; y: number } | null }[];
  assert.equal(automaticRoadmap.find(step => step.id === 'historical')?.title, 'Istniejące zadania');
  assert.equal(automaticRoadmap[0].title, 'Analiza projektu i research');
  assert.equal(automaticRoadmap.at(-1)?.title, 'Testy końcowe i weryfikacja');
  assert.deepEqual(new Set(automaticRoadmap.at(-1)?.dependsOn), new Set(automaticRoadmap.slice(0, -1).map(step => step.id)));
  assert.ok(automaticRoadmap.every(step => step.position === null));
  assert.deepEqual(await prisma.projectTask.findUniqueOrThrow({ where: { id: started.id } }), started);
  assert.equal(await prisma.projectTask.count({ where: { teamId: automaticTeam.id } }), 8);
  const autoReplay = await app.inject({
    method: 'POST', url: automaticPath, headers: alice.headers, payload: automaticBody,
  });
  assert.equal(autoReplay.statusCode, 200);
  assert.equal(autoReplay.json().analysis.id, automatic.id);
  assert.equal(generationCalls, beforeAutomatic + 1);
  const omittedStageResponse = await app.inject({
    method: 'POST', url: automaticPath, headers: alice.headers, payload: { requestKey: randomUUID() },
  });
  assert.equal(omittedStageResponse.statusCode, 202, omittedStageResponse.body);
  const omittedStage = await wait(omittedStageResponse.json().analysis.id);
  assert.equal(omittedStage.status, 'FAILED');
  assert.equal(omittedStage.errorCode, 'AI_ROADMAP_INCOMPLETE');
  assert.equal(await prisma.projectTask.count({ where: { teamId: automaticTeam.id } }), 8);
  assert.deepEqual((await prisma.team.findUniqueOrThrow({ where: { id: automaticTeam.id } })).roadmap, automaticRoadmap);

  const selectedStage = 'ai-abcdefgh1234-old-login';
  const originalRefinements = (automatic.result as { updatedTaskIds: string[] }).updatedTaskIds;
  assert.equal(originalRefinements.length, 1, 'Structured reuse updates the original task instead of creating a copy.');
  const outsideSnapshot = await prisma.projectTask.findMany({
    where: { teamId: automaticTeam.id, milestoneId: { not: selectedStage } }, orderBy: { id: 'asc' },
  });
  const attachment = await prisma.workspaceFile.findFirstOrThrow({ where: { projectId, userId: alice.userId } });
  const beforeScopedCalls = generationCalls;
  const invalidFiles = await app.inject({
    method: 'POST', url: automaticPath, headers: alice.headers,
    payload: { requestKey: randomUUID(), scopeMilestoneId: selectedStage, instructions: 'Edit selected tasks.', fileIds: [started.id] },
  });
  assert.equal(invalidFiles.statusCode, 400, invalidFiles.body);
  assert.equal(generationCalls, beforeScopedCalls);
  mode = 'stage-edit';
  const scopedBody = {
    requestKey: randomUUID(), scopeMilestoneId: selectedStage, instructions: 'Add a specific task and refine its existing prerequisite.',
    fileIds: [attachment.id],
  };
  const scopedResponse = await app.inject({ method: 'POST', url: automaticPath, headers: alice.headers, payload: scopedBody });
  assert.equal(scopedResponse.statusCode, 202, scopedResponse.body);
  const scoped = await wait(scopedResponse.json().analysis.id);
  assert.equal(scoped.status, 'COMPLETED', scoped.errorMessage ?? undefined);
  assert.equal(generationCalls, beforeScopedCalls + 1, 'Stage edit makes exactly one paid generation.');
  const scopedResult = scoped.result as { addedTaskCount: number; updatedTaskIds: string[]; appliedAt: string };
  assert.equal(scopedResult.addedTaskCount, 1);
  assert.equal(scopedResult.updatedTaskIds.length, 1);
  assert.ok(scopedResult.appliedAt);
  assert.equal(await prisma.projectTask.count({ where: { teamId: automaticTeam.id } }), 9);
  assert.deepEqual(await prisma.projectTask.findMany({
    where: { teamId: automaticTeam.id, milestoneId: { not: selectedStage } }, orderBy: { id: 'asc' },
  }), outsideSnapshot, 'Editing a stage cannot change another stage or started history.');
  assert.deepEqual((await prisma.team.findUniqueOrThrow({ where: { id: automaticTeam.id } })).roadmap, automaticRoadmap);
  const scopedReplay = await app.inject({ method: 'POST', url: automaticPath, headers: alice.headers, payload: scopedBody });
  assert.equal(scopedReplay.statusCode, 200);
  assert.equal(generationCalls, beforeScopedCalls + 1);
  const scopeList = (await app.inject({
    method: 'GET', url: `${automaticPath}?milestoneId=${selectedStage}`, headers: alice.headers,
  })).json().analyses;
  assert.equal(scopeList[0].scopeMilestoneId, selectedStage);
  assert.equal(scopeList[0].instructions, scopedBody.instructions);
  assert.deepEqual(scopeList[0].attachmentNames, [attachment.filename]);
  const rootList = (await app.inject({ method: 'GET', url: automaticPath, headers: alice.headers })).json().analyses;
  assert.ok(rootList.every((job: { scopeMilestoneId: string | null }) => job.scopeMilestoneId === null));

  mode = 'stage-scope-invalid';
  const crossScope = await app.inject({
    method: 'POST', url: automaticPath, headers: alice.headers,
    payload: { requestKey: randomUUID(), scopeMilestoneId: selectedStage, instructions: 'Synthetic attempt to edit another stage.' },
  });
  const blockedScope = await wait(crossScope.json().analysis.id);
  assert.equal(blockedScope.status, 'FAILED');
  assert.equal(blockedScope.errorCode, 'AI_TASK_SCOPE_INVALID');
  assert.equal(await prisma.projectTask.count({ where: { teamId: automaticTeam.id } }), 9);

  mode = 'stage-unassigned';
  const missingResponse = await app.inject({
    method: 'POST', url: automaticPath, headers: alice.headers,
    payload: { requestKey: randomUUID(), scopeMilestoneId: selectedStage, instructions: 'Add Flutter work even though the specialist is missing.' },
  });
  const missing = await wait(missingResponse.json().analysis.id);
  assert.equal(missing.status, 'COMPLETED', missing.errorMessage ?? undefined);
  const missingTask = await prisma.projectTask.findFirstOrThrow({
    where: { teamId: automaticTeam.id, title: 'Scoped flutter-missing-specialist' },
  });
  assert.equal(missingTask.botId, null);
  assert.ok(missingTask.description.includes('WYMAGANA SPECJALIZACJA: Flutter'));
  assert.ok(missingTask.description.includes('ZESPÓŁ NIEKOMPLETNY'));
  mode = 'stage-assign';
  const assignmentResponse = await app.inject({
    method: 'POST', url: automaticPath, headers: alice.headers,
    payload: { requestKey: randomUUID(), scopeMilestoneId: selectedStage, assignmentOnly: true, instructions: 'Decide as the leader who can handle unassigned work.' },
  });
  const assigned = await wait(assignmentResponse.json().analysis.id);
  assert.equal(assigned.status, 'COMPLETED', assigned.errorMessage ?? undefined);
  const afterAssignment = await prisma.projectTask.findUniqueOrThrow({ where: { id: missingTask.id } });
  assert.equal(afterAssignment.botId, botId);
  assert.equal(afterAssignment.title, missingTask.title, 'Leader assignment must not rewrite the task scope.');
  assert.deepEqual(afterAssignment.acceptanceCriteria, missingTask.acceptanceCriteria);
  assert.ok(afterAssignment.description.includes('WYMAGANA SPECJALIZACJA: Flutter'));
  assert.ok(afterAssignment.description.includes('lider wybrał zastępczego'));
  assert.equal(await prisma.projectTask.count({ where: { teamId: automaticTeam.id } }), 10);
  assert.equal(await prisma.auditEvent.count({
    where: { action: 'AI_LEADER_TASK_ASSIGNED', targetId: missingTask.id },
  }), 1);
  assert.deepEqual(await prisma.projectTask.findUniqueOrThrow({ where: { id: started.id } }), started);

  mode = 'chat-reply';
  const beforeChatCalls = generationCalls;
  const tasksBeforeChat = await prisma.projectTask.findMany({ where: { teamId: automaticTeam.id }, orderBy: { id: 'asc' } });
  const teamBeforeChat = await prisma.team.findUniqueOrThrow({ where: { id: automaticTeam.id } });
  const chatBody = { requestKey: randomUUID(), chatMode: true, instructions: 'Cześć, w czym możesz mi pomóc?' };
  const chatResponse = await app.inject({ method: 'POST', url: automaticPath, headers: alice.headers, payload: chatBody });
  assert.equal(chatResponse.statusCode, 202, chatResponse.body);
  const chatJob = await wait(chatResponse.json().analysis.id);
  assert.equal(chatJob.status, 'COMPLETED', chatJob.errorMessage ?? undefined);
  const chatResult = z.record(z.string(), z.json()).parse(chatJob.result);
  assert.deepEqual({
    summary: chatResult.summary,
    chatReply: chatResult.chatReply,
    taskIds: chatResult.taskIds,
    addedTaskCount: chatResult.addedTaskCount,
  }, {
    summary: 'Mogę pomóc w planowaniu. Co chcesz zmienić?', chatReply: true, taskIds: [], addedTaskCount: 0,
  });
  assert.ok(Array.isArray(chatResult.analysisEvents));
  assert.equal(generationCalls, beforeChatCalls + 1);
  assert.deepEqual(await prisma.team.findUniqueOrThrow({ where: { id: automaticTeam.id } }), teamBeforeChat);
  assert.deepEqual(await prisma.projectTask.findMany({ where: { teamId: automaticTeam.id }, orderBy: { id: 'asc' } }), tasksBeforeChat);
  const chatReplay = await app.inject({ method: 'POST', url: automaticPath, headers: alice.headers, payload: chatBody });
  assert.equal(chatReplay.statusCode, 200);
  assert.equal(generationCalls, beforeChatCalls + 1);
  const chatConflict = await app.inject({
    method: 'POST', url: automaticPath, headers: alice.headers, payload: { ...chatBody, chatMode: false },
  });
  assert.equal(chatConflict.statusCode, 409);
  assert.equal(chatConflict.json().error.code, 'AI_REQUEST_KEY_CONFLICT');

  mode = 'schema-rejected';
  const failedResponse = await app.inject({
    method: 'POST', url: automaticPath, headers: alice.headers,
    payload: { requestKey: randomUUID(), chatMode: true, instructions: 'Synthetic rejection test' },
  });
  assert.equal(failedResponse.statusCode, 202, failedResponse.body);
  const zeroUsage = await wait(failedResponse.json().analysis.id);
  assert.equal(zeroUsage.status, 'PAUSED');
  assert.equal(zeroUsage.errorCode, 'AI_RECOVERY_EXHAUSTED');
  assert.equal(zeroUsage.estimatedCostMicros, 0);
  assert.deepEqual(await prisma.projectTask.findMany({ where: { teamId: automaticTeam.id }, orderBy: { id: 'asc' } }), tasksBeforeChat);
  await prisma.aiAnalysis.update({ where: { id: zeroUsage.id }, data: {
    errorCode: 'OPENAI_OUTPUT_LIMIT', errorMessage: 'Legacy incorrect token-limit message',
    inputTokens: 0, outputTokens: 0,
  } });
  const legacy = await app.inject({
    method: 'GET', url: `/api/workspace/analyses/${zeroUsage.id}`, headers: alice.headers,
  });
  assert.equal(legacy.json().analysis.errorCode, 'OPENAI_SCHEMA_REJECTED');
  assert.ok(legacy.json().analysis.errorMessage.includes('nie saldo konta'));
  assert.equal((await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: zeroUsage.id } })).errorCode, 'OPENAI_OUTPUT_LIMIT',
    'Historical records are preserved; only their incorrect presentation is corrected.');
  mode = 'chat-small-edit';
  const tasksBeforeSmallEdit = await prisma.projectTask.findMany({ where: { teamId: automaticTeam.id }, orderBy: { id: 'asc' } });
  const smallResponse = await app.inject({
    method: 'POST', url: automaticPath, headers: alice.headers,
    payload: { requestKey: randomUUID(), chatMode: true, instructions: 'dodaj mi po Logowaniu punkt test i niech ma dwa taski' },
  });
  assert.equal(smallResponse.statusCode, 202, smallResponse.body);
  const smallJob = await wait(smallResponse.json().analysis.id);
  assert.equal(smallJob.status, 'COMPLETED', smallJob.errorMessage ?? undefined);
  assert.equal(z.object({ addedTaskCount: z.number() }).parse(smallJob.result).addedTaskCount, 2);
  assert.deepEqual(await prisma.projectTask.findMany({
    where: { id: { in: tasksBeforeSmallEdit.map(task => task.id) } }, orderBy: { id: 'asc' },
  }), tasksBeforeSmallEdit, 'The ordinary-language chat request must leave every existing task unchanged.');
  const smallRoadmap = roadmapSchema.parse((await prisma.team.findUniqueOrThrow({ where: { id: automaticTeam.id } })).roadmap);
  assert.equal(smallRoadmap.findIndex(stage => stage.title === 'test'),
    smallRoadmap.findIndex(stage => stage.title === 'Logowanie') + 1);
  mode = 'schema-rejected';
  const beforeReset = await prisma.team.findUniqueOrThrow({ where: { id: automaticTeam.id } });
  const reset = await app.inject({
    method: 'POST', url: automaticPath, headers: alice.headers,
    payload: { requestKey: randomUUID(), resetRoadmap: true, roadmapVersion: beforeReset.updatedAt.toISOString(), autoApply: true },
  });
  assert.equal(reset.statusCode, 409, reset.body);
  assert.equal(reset.json().error.code, 'ROADMAP_REQUIRED_STAGES');
  assert.deepEqual((await prisma.team.findUniqueOrThrow({ where: { id: automaticTeam.id } })).roadmap, beforeReset.roadmap,
    'Required project stages cannot be removed by a roadmap reset.');
});
