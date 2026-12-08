import assert from 'node:assert/strict';
import test from 'node:test';
import { createHash, randomUUID } from 'node:crypto';
import Fastify from 'fastify';
import { PrismaPg } from '@prisma/adapter-pg';
import { PDFDocument } from 'pdf-lib';
import { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { encryptSecret } from '../security/secrets.ts';
import { analysisCostMicros, analysisModel, countAnalysisInput, maximumActionLimitMicros } from './openai.ts';
import { claimAiAnalysis, markAiGenerationStarted, reserveAiAnalysis, settleAiAnalysis } from './budget.ts';
import { registerAnalysisRoutes } from './routes.ts';
import { attachTokenQuoteContext, TokenQuoteRequired, tokenQuoteResponse } from './token-quotes.ts';
import { lockTokenWallet, registerTokenRoutes, renewTokenWallet, tokensFromMicros } from './tokens.ts';
import { prepareOperation } from './worker.ts';
import { createApp } from '../app.ts';
import { parseConfig } from '../config.ts';
import { hashToken } from '../security/secrets.ts';
import { registerWorkspaceCostRoutes } from '../workspace/costs.ts';

test('account token wallet: grants, topups, quote rollback, concurrent spending and exact settlements', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' ||
      new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const owner = await prisma.user.create({ data: {} });
  const other = await prisma.user.create({ data: {} });
  const key = Buffer.alloc(32, 3).toString('base64url');
  let countCalls = 0;
  let sawPdf = false;
  const fetcher: typeof fetch = async (value, init) => {
    assert.equal(String(value), 'https://api.openai.com/v1/responses/input_tokens', 'Quoting must never call paid generation.');
    countCalls++;
    const body = JSON.parse(String(init?.body));
    sawPdf ||= body.input[0].content.some((entry: { type: string }) => entry.type === 'input_file');
    return Response.json({ object: 'response.input_tokens', input_tokens: Math.ceil(JSON.stringify(body).length / 4) });
  };
  const app = Fastify();
  context.after(() => app.close());
  attachTokenQuoteContext(app, {
    secret: () => key,
    prepare: async (tx, job) => (await prepareOperation(tx, job, () => key, 'synthetic', fetcher)).request,
  });

  await context.test('assistant uses accepted wallet quotes, measured costs, duplicate protection and paginated usage history', async context => {
    const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
    if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' ||
        new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable integration database required.');
    const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
    const user = await prisma.user.create({ data: {
      tokenWallet: { create: { balanceMicros: 1_000_000 } },
    } });
    const outsider = await prisma.user.create({ data: {} });
    const app = Fastify();
    context.after(async () => { await app.close(); await prisma.$disconnect(); });
    const secret = 'fixture-assistant-quote';
    let generationCalls = 0;
    let responseMode: 'ok' | 'rejected' | 'uncertain' | 'invalid' = 'ok';
    const fetcher: typeof fetch = async url => {
      if (String(url).endsWith('/input_tokens')) {
        return Response.json({ object: 'response.input_tokens', input_tokens: 2000 });
      }
      generationCalls++;
      if (responseMode === 'rejected') return new Response('rejected', { status: 429 });
      if (responseMode === 'uncertain') throw new TypeError('Synthetic lost connection');
      return Response.json({
        id: 'assistant-fixture', model: analysisModel, status: 'completed',
        usage: { input_tokens: 2000, output_tokens: 1000, input_tokens_details: { cached_tokens: 500 } },
        output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{
          type: 'output_text',
          text: JSON.stringify(responseMode === 'invalid' ? {} :
            { answer: 'Otwórz ustawienia zespołu.', relatedToApp: true, actionRequired: false, actionKind: 'none' }),
        }] }],
      });
    };
    attachTokenQuoteContext(app, { secret: () => secret,
      prepare: async () => { throw new Error('Assistant quote uses the exact message request directly.'); } });
    app.setErrorHandler(async (error, _request, reply) => {
      if (error instanceof TokenQuoteRequired) {
        const count = await countAnalysisInput({ key: 'fixture', request: error.analysisRequest, fetcher });
        return reply.status(409).send({ error: { code: error.code },
          quote: tokenQuoteResponse(error, count.tokens, count.maximumCostMicros) });
      }
      if (error instanceof ApiError) return reply.status(error.statusCode).send({ error: { code: error.code } });
      throw error;
    });
    const authenticate = async (request: { headers: Record<string, unknown> }) =>
      request.headers['x-test-user'] === outsider.id ? outsider.id : user.id;
    registerTokenRoutes(app, { prisma, authenticate });
    registerAnalysisRoutes(app, { prisma, authenticate, enabled: () => true,
      assistantKey: () => 'fixture', fetcher });
    registerWorkspaceCostRoutes(app, { prisma, authenticate, metadataEnabled: false });
    // Former request/day and dollar/day limits must not block a funded account.
    await prisma.auditEvent.createMany({ data: Array.from({ length: 60 }, () => ({
      userId: user.id, action: 'AI_WORKSPACE_CHAT', targetType: 'WorkspaceAssistant', targetId: randomUUID(),
      details: { reservedCostMicros: 5_000_000 },
    })) });
    const payload = { message: 'Wyjaśnij działanie ustawień', requestKey: randomUUID() };
    const url = '/api/workspace/assistant/chat';
    const quote = await app.inject({ method: 'POST', url, payload });
    assert.equal(quote.json().error.code, 'AI_TOKEN_QUOTE_REQUIRED', quote.body);
    assert.equal(generationCalls, 0);
    assert.equal((await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } })).reservedMicros, 0n);
    const accepted = { method: 'POST' as const, url, payload,
      headers: { 'x-ai-token-quote': quote.json().quote.ticket } };
    const results = await Promise.all([app.inject(accepted), app.inject(accepted)]);
    assert.ok(results.some(result => result.statusCode === 200), results.map(result => result.body).join('\n'));
    assert.equal(generationCalls, 1);
    const costMicros = analysisCostMicros(2000, 1000, 500);
    const wallet = await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } });
    assert.equal(wallet.balanceMicros, BigInt(1_000_000 - Math.ceil(costMicros / 1000) * 1000));
    assert.equal(wallet.reservedMicros, 0n);
    assert.equal((await app.inject(accepted)).json().chargedTokens, tokensFromMicros(costMicros));
    assert.equal(generationCalls, 1, 'Replaying a confirmation must return the original result, not call OpenAI again.');
    const usage = await app.inject({ url: '/api/workspace/tokens/usage' });
    assert.equal(usage.statusCode, 200, usage.body);
    assert.equal(usage.json().operations[0].kind, 'WORKSPACE_CHAT');
    assert.equal(usage.json().operations[0].inputTokens, 2000);
    assert.equal(usage.json().operations[0].outputTokens, 1000);
    assert.equal(usage.json().operations[0].cachedTokens, 500);
    assert.equal(usage.json().operations[0].chargedTokens, tokensFromMicros(costMicros));
    const costs = (await app.inject({ url: '/api/workspace/costs' })).json();
    assert.equal(costs.openai.spentMicros, costMicros);
    assert.deepEqual(costs.openai.completedWorkByKind, [
      { kind: 'WORKSPACE_CHAT', spentMicros: costMicros, actionCount: 1 },
    ]);
    assert.deepEqual((await app.inject({ url: '/api/workspace/tokens/usage',
      headers: { 'x-test-user': outsider.id } })).json().operations, []);
    const poorPayload = { ...payload, requestKey: randomUUID() };
    const poorQuote = await app.inject({ method: 'POST', url, payload: poorPayload,
      headers: { 'x-test-user': outsider.id } });
    assert.equal(poorQuote.json().quote.availableTokens, 0);
    assert.equal((await app.inject({ method: 'POST', url, payload: poorPayload,
      headers: { 'x-test-user': outsider.id, 'x-ai-token-quote': poorQuote.json().quote.ticket } })).statusCode, 402);
    assert.equal(generationCalls, 1);
    responseMode = 'rejected';
    const failedPayload = { ...payload, requestKey: randomUUID() };
    const failedQuote = await app.inject({ method: 'POST', url, payload: failedPayload });
    const failed = await app.inject({ method: 'POST', url, payload: failedPayload,
      headers: { 'x-ai-token-quote': failedQuote.json().quote.ticket } });
    assert.equal(failed.statusCode, 502);
    assert.equal((await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } })).balanceMicros, wallet.balanceMicros);
    assert.equal((await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } })).reservedMicros, 0n);
    await prisma.tokenEntry.createMany({ data: Array.from({ length: 32 }, (_, index) => ({
      userId: user.id, key: `history:${index}`, kind: 'BOT_CREATION', amountMicros: -1000,
    })) });
    const firstPage = (await app.inject({ url: '/api/workspace/tokens/usage' })).json();
    assert.equal(firstPage.operations.length, 30);
    assert.ok(firstPage.next);
    const next = new URLSearchParams(firstPage.next);
    const secondPage = (await app.inject({ url: `/api/workspace/tokens/usage?${next}` })).json();
    assert.equal(secondPage.operations.length, 4);
    assert.equal(new Set([...firstPage.operations, ...secondPage.operations].map(operation => operation.id)).size, 34);
    const runMode = async (mode: typeof responseMode) => {
      responseMode = mode;
      const body = { ...payload, requestKey: randomUUID() };
      const price = await app.inject({ method: 'POST', url, payload: body });
      return app.inject({ method: 'POST', url, payload: body,
        headers: { 'x-ai-token-quote': price.json().quote.ticket } });
    };
    assert.equal((await runMode('invalid')).statusCode, 502);
    const paidFailure = (await app.inject({ url: '/api/workspace/tokens/usage' })).json().operations
      .find((operation: { status: string; inputTokens: number | null }) =>
        operation.status === 'FAILED' && operation.inputTokens === 2000);
    assert.equal(paidFailure.chargedTokens, tokensFromMicros(costMicros), 'Invalid paid output is still charged once.');
    assert.equal((await runMode('uncertain')).statusCode, 502);
    const heldWallet = await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } });
    assert.ok(heldWallet.reservedMicros > 0n, 'Uncertain usage retains its reservation.');
    const uncertainCosts = (await app.inject({ url: '/api/workspace/costs' })).json();
    assert.equal(uncertainCosts.openai.unknownCount, 1);
    assert.equal(uncertainCosts.openai.reservedMicros, Number(heldWallet.reservedMicros));
    assert.equal(uncertainCosts.openai.spentMicros, 2 * costMicros);
  });
  app.setErrorHandler(async (error, _request, reply) => {
    if (error instanceof TokenQuoteRequired) {
      const count = await countAnalysisInput({
        key: 'synthetic', request: error.analysisRequest, fetcher, costLimitMicros: maximumActionLimitMicros,
      });
      return reply.status(409).send({
        error: { code: error.code }, quote: tokenQuoteResponse(error, count.tokens, count.maximumCostMicros),
      });
    }
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ error: { code: error.code } });
    throw error;
  });
  const authenticate = async (request: { headers: Record<string, unknown> }) =>
    request.headers['x-test-user'] === other.id ? other.id : owner.id;
  registerTokenRoutes(app, { prisma, authenticate });
  registerAnalysisRoutes(app, { prisma, authenticate, enabled: () => true, encryptionKey: () => key, fetcher });
  const getWallet = async () => (await app.inject({ url: '/api/workspace/tokens' })).json();
  const subscription = (plan: string | null) => app.inject({
    method: 'POST', url: '/api/workspace/tokens/subscription', payload: { plan },
  });
  assert.equal((await getWallet()).available, 0);
  assert.equal((await subscription('starter')).statusCode, 200);
  assert.equal((await getWallet()).available, 1000);
  await Promise.all([subscription('starter'), subscription('starter'), subscription('pro')]);
  assert.equal((await getWallet()).available, 10000);
  await subscription('starter');
  await subscription(null);
  await subscription('pro');
  assert.equal((await getWallet()).available, 10000);
  const topupKey = randomUUID();
  const topup = () => app.inject({
    method: 'POST', url: '/api/workspace/tokens/topups', payload: { tokens: 1000, requestKey: topupKey },
  });
  assert.deepEqual((await Promise.all([topup(), topup(), topup()])).map(response => response.statusCode), [200, 200, 200]);
  assert.equal((await getWallet()).available, 11000);
  assert.equal((await app.inject({
    method: 'POST', url: '/api/workspace/tokens/topups', payload: { tokens: 5000, requestKey: topupKey },
  })).statusCode, 409);
  assert.equal((await app.inject({ url: '/api/workspace/tokens', headers: { 'x-test-user': other.id } })).json().available, 0);

  const project = await prisma.project.create({ data: { userId: owner.id, name: 'Token quote project' } });
  const account = await prisma.gitHubAccount.create({ data: {
    userId: owner.id, githubUserId: randomUUID(), login: 'synthetic',
    encryptedAccessToken: encryptSecret('synthetic', key),
  } });
  const bot = await prisma.bot.create({ data: {
    userId: owner.id, projectId: project.id, name: 'Planner', repositoryId: '1',
    repository: 'fixture/test', defaultBranch: 'main', systemPrompt: 'Plan and test.',
  } });
  const team = await prisma.team.create({ data: {
    userId: owner.id, projectId: project.id, name: `Wallet ${randomUUID()}`,
    roadmap: [{ id: 'existing', title: 'Existing milestone' }],
  } });
  await prisma.teamBot.create({ data: { teamId: team.id, botId: bot.id } });
  const task = await prisma.projectTask.create({ data: {
    userId: owner.id, projectId: project.id, teamId: team.id, milestoneId: 'existing',
    title: 'Existing task', description: 'Preserve until the quote is confirmed.',
  } });
  const pdf = await PDFDocument.create();
  pdf.addPage();
  const bytes = Buffer.from(await pdf.save());
  await prisma.workspaceFile.create({ data: {
    userId: owner.id, projectId: project.id, filename: 'spec.pdf', sizeBytes: bytes.length,
    contentHash: createHash('sha256').update(bytes).digest('hex'),
    encryptedContent: encryptSecret(bytes.toString('base64'), key),
  } });
  const url = `/api/workspace/teams/${team.id}/analyses`;
  const payload = { requestKey: randomUUID(), resetRoadmap: true, roadmapVersion: team.updatedAt.toISOString() };
  const before = await getWallet();
  const quote = await app.inject({ method: 'POST', url, payload });
  assert.equal(quote.statusCode, 409, quote.body);
  assert.equal(quote.json().error.code, 'AI_TOKEN_QUOTE_REQUIRED');
  assert.ok(quote.json().quote.maximumTokens > quote.json().quote.estimatedTokens);
  assert.equal(quote.json().quote.availableTokens, before.available);
  assert.ok(sawPdf, 'The same exact PDF must be included in the provider token count.');
  assert.equal(await prisma.aiAnalysis.count({ where: { userId: owner.id } }), 0);
  assert.ok(await prisma.projectTask.findUnique({ where: { id: task.id } }), 'Quote must roll back deleted tasks.');
  assert.deepEqual((await prisma.team.findUniqueOrThrow({ where: { id: team.id } })).roadmap, team.roadmap);
  assert.equal((await getWallet()).available, before.available);
  assert.equal((await getWallet()).reserved, 0);
  const longer = await app.inject({ method: 'POST', url, payload: { requestKey: randomUUID(), instructions: 'x'.repeat(3500) } });
  assert.equal(longer.statusCode, 409, longer.body);
  assert.ok(longer.json().quote.inputTokens > quote.json().quote.inputTokens, 'Quote must depend on supplied input length.');
  assert.equal((await app.inject({
    method: 'POST', url, payload: { ...payload, instructions: 'Changed action' },
    headers: { 'x-ai-token-quote': quote.json().quote.ticket },
  })).statusCode, 409, 'Quote may not authorize a different action body.');
  const accepted = await app.inject({
    method: 'POST', url, payload, headers: { 'x-ai-token-quote': quote.json().quote.ticket },
  });
  assert.equal(accepted.statusCode, 202, accepted.body);
  assert.equal(await prisma.projectTask.findUnique({ where: { id: task.id } }), null);
  const analysisId = accepted.json().analysis.id;
  const held = await getWallet();
  assert.equal(held.reserved, quote.json().quote.maximumTokens);
  assert.equal(held.available, before.available - held.reserved);
  const repeated = await app.inject({
    method: 'POST', url, payload, headers: { 'x-ai-token-quote': quote.json().quote.ticket },
  });
  assert.equal(repeated.statusCode, 200, repeated.body);
  assert.equal(repeated.json().analysis.id, analysisId);
  assert.equal((await getWallet()).reserved, held.reserved);
  const job = await claimAiAnalysis(prisma);
  assert.equal(job?.id, analysisId);
  assert.ok(job?.leaseToken);
  await markAiGenerationStarted(prisma, job.id, job.leaseToken);
  const usage = { inputTokens: 1000, outputTokens: 200, cachedTokens: 100, costMicros: analysisCostMicros(1000, 200, 100) };
  await settleAiAnalysis(prisma, job.id, job.leaseToken, {
    status: 'COMPLETED', usage, providerResponseId: 'synthetic-wallet-result', apply: async () => ({ summary: 'Synthetic' }),
  });
  assert.equal((await getWallet()).reserved, 0);
  assert.equal((await getWallet()).balance, before.balance - tokensFromMicros(usage.costMicros));
  await assert.rejects(settleAiAnalysis(prisma, job.id, job.leaseToken, {
    status: 'FAILED', billing: { kind: 'not_charged' }, errorCode: 'DUPLICATE', errorMessage: 'Must not settle twice.',
  }), (error: unknown) => error instanceof ApiError && error.code === 'AI_LEASE_LOST');
  assert.equal(countCalls, 2, 'Confirmation and duplicate submission do not requote or generate.');

  const request = (userId: string) => ({
    userId, projectId: null, teamId: null, kind: 'DIAGNOSTIC' as const,
    requestKey: randomUUID(), inputFingerprint: 'a'.repeat(64),
  });
  await assert.rejects(reserveAiAnalysis(prisma, request(other.id)),
    (error: unknown) => error instanceof ApiError && error.code === 'TOKENS_INSUFFICIENT');
  assert.equal(await prisma.aiAnalysis.count({ where: { userId: other.id } }), 0);
  const concurrent = await Promise.allSettled([
    reserveAiAnalysis(prisma, request(owner.id)), reserveAiAnalysis(prisma, request(owner.id)),
  ]);
  assert.equal(concurrent.filter(result => result.status === 'fulfilled').length, 1);
  const claimed = await claimAiAnalysis(prisma);
  assert.ok(claimed?.leaseToken);
  const reserved = (await getWallet()).reserved;
  assert.ok(reserved > 0);
  await markAiGenerationStarted(prisma, claimed.id, claimed.leaseToken);
  await settleAiAnalysis(prisma, claimed.id, claimed.leaseToken, {
    status: 'UNKNOWN', errorCode: 'SYNTHETIC_TIMEOUT', errorMessage: 'Unknown provider outcome.',
  });
  assert.equal((await getWallet()).reserved, reserved, 'Uncertain costs retain the reservation.');
  assert.equal((await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: claimed.id } })).model, analysisModel);
  const unchangedBalance = (await getWallet()).balance;
  const unpaid = await reserveAiAnalysis(prisma, request(owner.id));
  const unpaidLease = await claimAiAnalysis(prisma);
  assert.equal(unpaidLease?.id, unpaid.id);
  assert.ok(unpaidLease?.leaseToken);
  await settleAiAnalysis(prisma, unpaid.id, unpaidLease.leaseToken, {
    status: 'FAILED', billing: { kind: 'not_charged' }, errorCode: 'SYNTHETIC_PREFLIGHT', errorMessage: 'No paid generation.',
  });
  assert.equal((await getWallet()).balance, unchangedBalance);
  assert.equal((await getWallet()).reserved, reserved, 'Only the older unknown reservation remains.');
  const paidFailure = await reserveAiAnalysis(prisma, request(owner.id));
  const paidLease = await claimAiAnalysis(prisma);
  assert.equal(paidLease?.id, paidFailure.id);
  assert.ok(paidLease?.leaseToken);
  await markAiGenerationStarted(prisma, paidFailure.id, paidLease.leaseToken);
  await settleAiAnalysis(prisma, paidFailure.id, paidLease.leaseToken, {
    status: 'FAILED', billing: { kind: 'usage', usage },
    errorCode: 'SYNTHETIC_INVALID_RESULT', errorMessage: 'Paid response failed validation.',
  });
  assert.equal((await getWallet()).balance, unchangedBalance - tokensFromMicros(usage.costMicros));
  assert.equal((await getWallet()).reserved, reserved);
  const sessionToken = randomUUID();
  const csrfToken = randomUUID();
  await prisma.authSession.create({ data: {
    userId: owner.id, tokenHash: hashToken(sessionToken), csrfTokenHash: hashToken(csrfToken),
    expiresAt: new Date(Date.now() + 60_000),
  } });
  const productionWiring = createApp({
    config: parseConfig({
      NODE_ENV: 'test', DATABASE_URL: databaseUrl, APP_ENCRYPTION_KEY: key,
      AI_ENABLED: 'true', OPENROUTER_API_KEY: 'synthetic',
    }),
    prisma, fetcher,
  });
  try {
    const wiredQuote = await productionWiring.inject({
      method: 'POST', url, payload: { requestKey: randomUUID(), instructions: 'Quote only, no project mutation.' },
      headers: { authorization: `Bearer ${sessionToken}`, 'x-csrf-token': csrfToken },
    });
    assert.equal(wiredQuote.statusCode, 409, wiredQuote.body);
    assert.equal(wiredQuote.json().error.code, 'AI_TOKEN_QUOTE_REQUIRED');
    assert.ok(wiredQuote.json().quote.ticket);
    assert.equal((await getWallet()).reserved, reserved);
    assert.equal((await productionWiring.inject({
      method: 'POST', url: '/api/workspace/costs/openai-policy', payload: {},
      headers: { authorization: `Bearer ${sessionToken}`, 'x-csrf-token': csrfToken },
    })).statusCode, 410, 'The old API action-limit editor is retired.');
  } finally {
    await productionWiring.close();
  }
  const enabledWithoutPaymentFlag = Fastify();
  registerTokenRoutes(enabledWithoutPaymentFlag, { prisma, authenticate });
  enabledWithoutPaymentFlag.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ code: error.code });
    throw error;
  });
  try {
    assert.equal((await enabledWithoutPaymentFlag.inject({
      method: 'POST', url: '/api/workspace/tokens/topups', payload: { tokens: 1000, requestKey: randomUUID() },
    })).statusCode, 200);
    assert.equal((await enabledWithoutPaymentFlag.inject({
      method: 'POST', url: '/api/workspace/tokens/subscription', payload: { plan: 'business' },
    })).statusCode, 200);
    assert.equal((await enabledWithoutPaymentFlag.inject({ url: '/api/workspace/tokens' })).json().mode, 'TEST');
  } finally {
    await enabledWithoutPaymentFlag.close();
  }

  const renewalUser = await prisma.user.create({ data: {} });
  await prisma.tokenWallet.create({ data: {
    userId: renewalUser.id, plan: 'starter', grantMonth: '2031-01', grantedMicros: 1_000_000, balanceMicros: 100,
  } });
  const renew = (date: string) => prisma.$transaction(async tx => {
    await lockTokenWallet(tx, renewalUser.id);
    return renewTokenWallet(tx, renewalUser.id, new Date(date));
  });
  await Promise.all([renew('2031-02-01T00:00:00Z'), renew('2031-02-01T00:00:00Z')]);
  assert.equal((await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: renewalUser.id } })).balanceMicros, 1_000_100n);
  await renew('2031-04-01T00:00:00Z');
  assert.equal((await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: renewalUser.id } })).balanceMicros, 2_000_100n,
    'Skipped months do not mint retroactive credits.');
});
