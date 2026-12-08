import assert from 'node:assert/strict';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import test from 'node:test';
import { z } from 'zod';
import Fastify from 'fastify';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import {
  claimAiAnalysis, compactUncertainProjectBriefReservation, markAiGenerationStarted, reserveAiAnalysis, settleAiAnalysis,
} from './budget.ts';
import { splitRecoveryReservation } from './recovery-ledger.ts';
import { registerAnalysisRoutes } from './routes.ts';
import { createOpenRouterFetch } from './openrouter.ts';
import { buildAnalysisRequest, complexAnalysisModel, countAnalysisInput, researchEmbeddingCostReserveMicros } from './openai.ts';
import { attachTokenQuoteContext, TokenQuoteRequired, tokenQuoteResponse } from './token-quotes.ts';
import { ApiError } from '../http/errors.ts';
import { PDFDocument } from 'pdf-lib';
import { decryptSecret, encryptSecret } from '../security/secrets.ts';
import { registerWorkspaceMaterialRoutes } from '../workspace/materials.ts';

test('survey analysis reserves both research phases only and releases unused tokens before generation approval', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' ||
      new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const now = new Date('2043-01-01T10:00:00Z');
  const user = await prisma.user.create({ data: {
    tokenWallet: { create: { balanceMicros: 137_094_000 } },
  } });
  const project = await prisma.project.create({ data: { userId: user.id, name: 'Synthetic survey analysis' } });
  const reserved = await reserveAiAnalysis(prisma, {
    userId: user.id, projectId: project.id, teamId: null,
    kind: 'PROJECT_BRIEF_SPECIFICATION', model: complexAnalysisModel,
    requestKey: randomUUID(), inputFingerprint: 'd'.repeat(64),
    imageGenerationCalls: 2000,
    inputContext: { tokenConsent: 'survey_analysis', generationStage: 'specification', documentMode: 'complete' },
  }, now);
  const request = buildAnalysisRequest({
    name: 'synthetic_survey', instructions: 'Analyze synthetic requirements.',
    input: [{ type: 'input_text', text: 'A project specification, not document generation.' }],
    schema: { type: 'object', properties: {}, additionalProperties: false },
  });
  request.model = complexAnalysisModel;
  request.tools = [{ type: 'web_search', search_context_size: 'high' }];
  request.max_tool_calls = 20;
  request.inputTokenLimit = reserved.inputTokenLimit;
  request.outputTokenLimit = reserved.outputTokenLimit;
  const measured = await countAnalysisInput({
    key: 'synthetic-only', request,
    fetcher: createOpenRouterFetch(async () => { throw new Error('No paid provider calls allowed.'); }),
  });
  assert.ok(measured.maximumCostMicros + researchEmbeddingCostReserveMicros <= reserved.reservedCostMicros,
    'The enqueued analysis must cover exactly the same two-phase preflight as the worker.');
  assert.ok(reserved.reservedCostMicros < 137_094_000,
    'Future chapters and illustrations must not be reserved during questionnaire analysis.');
  assert.equal(await prisma.projectBriefTokenPool.count({ where: { userId: user.id } }), 0);
  assert.equal((await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } })).reservedMicros,
    BigInt(reserved.reservedCostMicros));
  const job = await claimAiAnalysis(prisma, now);
  assert.ok(job?.leaseToken);
  assert.equal(job.id, reserved.id);
  await markAiGenerationStarted(prisma, job.id, job.leaseToken, now);
  await settleAiAnalysis(prisma, job.id, job.leaseToken, {
    status: 'COMPLETED', providerResponseId: 'synthetic-survey-response',
    usage: { inputTokens: 100, outputTokens: 10, cachedTokens: 0, costMicros: 25_001, providerCostMicros: 25_001 },
    apply: async () => ({ projectBriefDraft: { estimatedGenerationTokens: 200_000, analysisTokens: 25.001 } }),
  }, now);
  const wallet = await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } });
  assert.equal(wallet.balanceMicros, 137_068_000n);
  assert.equal(wallet.reservedMicros, 0n);
  assert.equal(await prisma.projectBriefTokenPool.count({ where: { userId: user.id } }), 0);

  const poorUser = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 1000 } } } });
  const poorProject = await prisma.project.create({ data: { userId: poorUser.id, name: 'Insufficient analysis balance' } });
  await assert.rejects(reserveAiAnalysis(prisma, {
    userId: poorUser.id, projectId: poorProject.id, teamId: null, kind: 'PROJECT_BRIEF_SPECIFICATION',
    requestKey: randomUUID(), inputFingerprint: 'e'.repeat(64),
    inputContext: { tokenConsent: 'survey_analysis', generationStage: 'specification' },
  }, now), (error: unknown) => error instanceof ApiError && error.code === 'TOKENS_INSUFFICIENT');
  assert.equal(await prisma.aiAnalysis.count({ where: { userId: poorUser.id } }), 0);
  assert.equal((await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: poorUser.id } })).reservedMicros, 0n);
});

test('generated PDF above the upload limit is stored intact while positive-size and owner constraints remain', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' ||
      new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const user = await prisma.user.create({ data: {} });
  const project = await prisma.project.create({ data: { userId: user.id, name: 'Large generated PDF regression' } });
  context.after(async () => {
    await prisma.workspaceFile.deleteMany({ where: { userId: user.id } });
    await prisma.project.delete({ where: { id: project.id } });
    await prisma.user.delete({ where: { id: user.id } });
  });
  const document = await PDFDocument.create();
  document.addPage();
  await document.attach(randomBytes(10 * 1024 * 1024), 'synthetic-visual-assets.bin');
  const pdf = Buffer.from(await document.save());
  assert.ok(pdf.length > 10 * 1024 * 1024, 'The regression must exceed the former database limit.');
  const key = Buffer.alloc(32, 7).toString('base64url');
  const file = await prisma.workspaceFile.create({ data: {
    userId: user.id, projectId: project.id, filename: 'generated-visual-document.pdf',
    sizeBytes: pdf.length, contentHash: createHash('sha256').update(pdf).digest('hex'),
    encryptedContent: encryptSecret(pdf.toString('base64'), key),
  } });
  const restored = Buffer.from(decryptSecret(file.encryptedContent, key), 'base64');
  assert.deepEqual(restored, pdf);
  assert.equal((await PDFDocument.load(restored)).getPageCount(), 1);
  let authenticatedUser = user.id;
  const app = Fastify();
  context.after(() => app.close());
  registerWorkspaceMaterialRoutes(app, {
    prisma, authenticate: async () => authenticatedUser, encryptionKey: () => key,
  });
  const list = await app.inject({ method: 'GET', url: `/api/workspace/projects/${project.id}/files` });
  assert.equal(list.statusCode, 200);
  assert.deepEqual(list.json().files, [{
    id: file.id, filename: file.filename, sizeBytes: pdf.length,
    contentHash: file.contentHash, createdAt: file.createdAt.toISOString(),
  }]);
  authenticatedUser = 'not-the-project-owner';
  const foreign = await app.inject({ method: 'GET', url: `/api/workspace/projects/${project.id}/files` });
  assert.equal(foreign.statusCode, 404);
  for (const sizeBytes of [0, -1]) {
    await assert.rejects(prisma.workspaceFile.update({ where: { id: file.id }, data: { sizeBytes } }),
      /WorkspaceFile_size_check/);
  }
  await assert.rejects(prisma.workspaceFile.update({ where: { id: file.id }, data: { projectId: null } }),
    /WorkspaceFile_one_owner_check/);
});

test('durable recovery reservations survive success, failed settlement and worker interruption', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' ||
      new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const now = new Date('2042-01-01T10:00:00Z');

  await context.test('actual failed-call charges and successful usage do not release an unresolved hold', async () => {
    const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 10_000_000 } } } });
    const reserved = await reserveAiAnalysis(prisma, {
      userId: user.id, kind: 'DIAGNOSTIC', projectId: null, teamId: null,
      requestKey: randomUUID(), inputFingerprint: 'a'.repeat(64),
    }, now);
    const job = await claimAiAnalysis(prisma, now, reserved.id);
    assert.ok(job?.leaseToken);
    await markAiGenerationStarted(prisma, job.id, job.leaseToken, now);
    const uncertain = { model: job.model, micros: 1234, reason: 'SYNTHETIC_NETWORK_FAILURE' };
    await splitRecoveryReservation(prisma, job, uncertain, true);
    assert.equal(job.reservedCostMicros, reserved.reservedCostMicros - 2000);
    await splitRecoveryReservation(prisma, job, { ...uncertain, micros: 123, reason: 'SYNTHETIC_SCHEMA_FAILURE' }, false);
    const usage = { inputTokens: 100, cachedTokens: 0, outputTokens: 10, costMicros: 123, providerCostMicros: 123 };
    const outcome = {
      status: 'COMPLETED' as const, usage, providerResponseId: 'synthetic-success',
      apply: async () => ({ summary: 'Synthetic result; no provider was called.' }),
    };
    await settleAiAnalysis(prisma, job.id, job.leaseToken, outcome, now);
    const wallet = await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } });
    assert.equal(wallet.balanceMicros, 9_998_000n);
    assert.equal(wallet.reservedMicros, 2000n);
    const entries = await prisma.tokenEntry.findMany({ where: { userId: user.id } });
    assert.equal(entries.reduce((sum, entry) => sum + entry.reservedDelta, 0n), wallet.reservedMicros);
    assert.equal(entries.reduce((sum, entry) => sum + entry.amountMicros, 0n), -2000n);
    const held = await prisma.auditEvent.findFirstOrThrow({
      where: { userId: user.id, action: 'AI_RECOVERY_ATTEMPT', details: { path: ['status'], equals: 'UNKNOWN' } },
    });

    assert.equal(z.object({ reservedCostMicros: z.number() }).parse(held.details).reservedCostMicros, 2000);
    await assert.rejects(settleAiAnalysis(prisma, job.id, job.leaseToken, outcome, now));
    assert.deepEqual(await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } }), wallet);
  });

  await context.test('unapproved transfers are refused without changing the wallet', async () => {
    const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 10000 } } } });
    const event = await prisma.auditEvent.create({ data: {
      userId: user.id, action: 'AI_WORKSPACE_CHAT', targetType: 'WorkspaceAssistant', targetId: 'synthetic',
      details: { status: 'RUNNING', reservedCostMicros: 1000 },
    } });
    const parent = { id: event.id, userId: user.id, reservedCostMicros: 1000 };
    const wallet = await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } });
    await assert.rejects(splitRecoveryReservation(prisma, parent, {
      model: 'synthetic', micros: 1001, reason: 'SYNTHETIC_OVERFLOW',
    }, true), { code: 'AI_RECOVERY_TOKENS_REQUIRED' });
    assert.deepEqual(await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } }), wallet);
  });

  await context.test('a crashed document keeps both previous attempt holds and its remaining uncertain reservation', async () => {
    const user = await prisma.user.create({ data: {
      tokenWallet: { create: { balanceMicros: 10_000_000 } },
      projects: { create: { name: 'Synthetic recovery project', description: '' } },
    }, include: { projects: true } });
    const reserved = await reserveAiAnalysis(prisma, {
      userId: user.id, projectId: user.projects[0]!.id, teamId: null, kind: 'PROJECT_BRIEF_SPECIFICATION',
      requestKey: randomUUID(), inputFingerprint: 'b'.repeat(64),
    }, now);
    const job = await claimAiAnalysis(prisma, now);
    assert.ok(job?.leaseToken);
    assert.equal(job.id, reserved.id);
    await markAiGenerationStarted(prisma, job.id, job.leaseToken, now);
    await splitRecoveryReservation(prisma, job, { model: job.model, micros: 2000, reason: 'SYNTHETIC_LOST_RESPONSE' }, true);
    await claimAiAnalysis(prisma, new Date(now.getTime() + 360_000));
    assert.equal((await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: job.id } })).status, 'UNKNOWN');
    await prisma.$transaction(tx => compactUncertainProjectBriefReservation(tx, job.id));
    const wallet = await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } });
    assert.equal(wallet.balanceMicros, 10_000_000n);
    assert.equal(wallet.reservedMicros, BigInt(reserved.reservedCostMicros));
  });
});

test('real chat transport preserves unknown holds after fallback success and replay never calls a model twice', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' ||
      new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 10_000_000 } } } });
  const app = Fastify();
  context.after(() => app.close());
  let calls = 0;
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    if (++calls === 1) throw new TypeError('Synthetic lost connection');
    return Response.json({
      id: 'synthetic-chat', model: JSON.parse(String(init?.body)).model, status: 'completed',
      usage: { input_tokens: 100, output_tokens: 10, cost: 0.000123 },
      output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{ type: 'output_text',
        text: JSON.stringify({ answer: 'Syntetyczna odpowiedz.', relatedToApp: true, actionRequired: false, actionKind: 'none' }) }] }],
    });
  });
  attachTokenQuoteContext(app, { secret: () => 'synthetic-recovery-quote',
    prepare: async () => { throw new Error('Chat quotes prepare their own request.'); } });
  app.setErrorHandler(async (error, _request, reply) => {
    if (error instanceof TokenQuoteRequired) {
      const measured = await countAnalysisInput({ key: 'synthetic', request: error.analysisRequest, fetcher });
      return reply.status(409).send({ error: { code: error.code }, quote: tokenQuoteResponse(error, measured.tokens, measured.maximumCostMicros) });
    }
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ error: { code: error.code, message: error.message } });
    throw error;
  });
  registerAnalysisRoutes(app, { prisma, enabled: () => true, assistantKey: () => 'synthetic',
    fetcher, authenticate: async () => user.id });
  const payload = { message: 'Porownaj w aplikacji dokumentacje tego projektu z planem zadan.',
    requestKey: randomUUID(), history: [] };
  const preview = await app.inject({ method: 'POST', url: '/api/workspace/assistant/chat', payload });
  assert.equal(preview.statusCode, 409, preview.body);
  assert.equal(calls, 0);
  const submit = () => app.inject({ method: 'POST', url: '/api/workspace/assistant/chat', payload,
    headers: { 'x-ai-token-quote': preview.json().quote.ticket } });
  const response = await submit();
  assert.equal(response.statusCode, 200, response.body);
  assert.equal(response.json().answer, 'Syntetyczna odpowiedz.');
  assert.equal(calls, 2);
  const wallet = await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } });
  assert.equal(wallet.balanceMicros, 9_999_000n);
  assert.ok(wallet.reservedMicros > 0n, 'The failed call must remain reserved after a successful fallback.');
  assert.ok(wallet.reservedMicros < BigInt(preview.json().quote.maximumTokens * 1000));
  assert.deepEqual((await submit()).json(), response.json());
  assert.equal(calls, 2);
  assert.deepEqual(await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } }), wallet);
  assert.deepEqual((await app.inject({ url: '/api/workspace/ai-recovery' })).json(), { recovery: null });
});
