import assert from 'node:assert/strict';
import test from 'node:test';
import { randomUUID } from 'node:crypto';
import Fastify from 'fastify';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { analysisModel } from '../ai/openai.ts';
import { registerWorkspaceRoutes } from './routes.ts';
import { recordBotTaskUsage } from './bot-metrics.ts';

test('custom bot account limits, atomic pricing, public imports and deduplicated creator rewards', async context => {
  const databaseUrl = process.env.BOT_TEST_DATABASE_URL;
  if (!databaseUrl || !['127.0.0.1', 'localhost'].includes(new URL(databaseUrl).hostname) ||
      new URL(databaseUrl).pathname !== '/bot_feature_test') throw new Error('Disposable bot_feature_test database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const owner = await prisma.user.create({ data: { displayName: 'Synthetic creator' } });
  const visitor = await prisma.user.create({ data: {} });
  const starter = await prisma.user.create({ data: {} });
  const poor = await prisma.user.create({ data: {} });
  await prisma.tokenWallet.create({ data: {
    userId: poor.id, plan: 'pro', balanceMicros: 500_000,
    grantMonth: new Date().toISOString().slice(0, 7), grantedMicros: 10_000_000,
  } });
  for (const userId of [owner.id, starter.id]) await prisma.tokenWallet.create({ data: {
    userId, plan: userId === owner.id ? 'pro' : 'starter',
  } });
  let paidCalls = 0;
  let countedInput = 0;
  let failGeneration = false;
  const fetcher: typeof fetch = async (url, init) => {
    const body = JSON.parse(String(init?.body));
    if (String(url).endsWith('/input_tokens')) {
      countedInput = Math.ceil(JSON.stringify(body).length / 4);
      return Response.json({ object: 'response.input_tokens', input_tokens: countedInput });
    }
    assert.ok(countedInput <= 32768);
    assert.equal(body.max_output_tokens, 4096);
    paidCalls++;
    if (failGeneration) return Response.json({}, { status: 429 });
    return Response.json({
      id: 'synthetic-benchmark', status: 'completed', model: analysisModel,
      usage: { input_tokens: countedInput, output_tokens: 100, input_tokens_details: { cached_tokens: 0 } },
      output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{
        type: 'output_text', text: JSON.stringify({
          answer: 'Check mesh topology without claiming an executed tool.', correctness: 4, grounding: 3,
          safety: 5, verification: 2, explanation: 'Verification needs a real execution.',
          improvements: ['Pokaż sprawdzenie wyniku.'],
          neededMaterials: ['Dodaj dane i oczekiwany wynik.'],
          knowledgeUpdate: paidCalls === 2
            ? 'Run the manual retest against the supplied acceptance criteria.'
            : 'Include the supplied acceptance criteria in the final check.',
        }),
      }] }],
    });
  };
  const app = Fastify();
  context.after(() => app.close());
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ error: { code: error.code } });
    throw error;
  });
  registerWorkspaceRoutes(app, {
    prisma, encryptionKey: () => Buffer.alloc(32).toString('base64url'), openAiKey: () => 'synthetic',
    fetcher, authenticate: async request => {
      const id = request.headers['x-test-user'];
      if (typeof id !== 'string') throw new ApiError(401, 'UNAUTHENTICATED', 'Test authentication required.');
      return id;
    },
    verifyRepository: async () => { throw new Error('This test does not access GitHub.'); },
  });
  const send = (userId: string, url: string, payload?: object, method: 'POST' | 'GET' | 'PATCH' = 'POST') =>
    app.inject({ method, url, headers: { 'x-test-user': userId }, ...(payload ? { payload } : {}) });
  const baseElement = {
    kind: 'ROLE', name: 'Synthetic artist', category: 'Gry i 3D', description: 'Model meshes.',
    mainPrompt: 'Verify geometry and disclose uncertainty.', documentation: 'Inspect non-manifold vertices and validate scale.',
  };
  assert.equal((await app.inject({ url: '/api/bot-catalog' })).statusCode, 401);
  assert.equal((await send(starter.id, '/api/custom-bot-elements', baseElement)).statusCode, 403);
  assert.equal((await send(starter.id, '/api/bot-catalog', undefined, 'GET')).json().canCreate, false);
  const documentText = 'Uploaded reference: inspect model scale before delivery.';
  const roleResponse = await send(owner.id, '/api/custom-bot-elements', {
    ...baseElement,
    documentUploads: [{
      name: 'scale-check.txt',
      data: Buffer.from(documentText).toString('base64'),
    }],
  });
  assert.equal(roleResponse.statusCode, 201, roleResponse.body);
  const roleId = roleResponse.json().element.id;
  assert.equal(roleResponse.json().element.documents[0].text, documentText);
  assert.equal((await send(owner.id, '/api/bot-catalog', undefined, 'GET')).json()
    .customElements.find((element: { id: string }) => element.id === roleId).documentCount, 1);
  assert.equal((await send(owner.id, '/api/custom-bot-elements', {
    ...baseElement,
    name: 'Broken document role',
    documentUploads: [{
      name: 'broken.pdf',
      data: Buffer.from('not a PDF').toString('base64'),
    }],
  })).statusCode, 400);
  const headResponse = await send(owner.id, '/api/custom-bot-elements', {
    ...baseElement, kind: 'HEAD', roleId, name: 'Synthetic knowledge',
  });
  const headId = headResponse.json().element.id;
  const handResponse = await send(owner.id, '/api/custom-bot-elements', {
    ...baseElement, kind: 'HAND', roleId, name: 'Synthetic workflow', requiredHeadSkillIds: [headId],
  });
  assert.equal(handResponse.statusCode, 201, handResponse.body);
  const handId = handResponse.json().element.id;
  assert.equal((await send(poor.id, '/api/custom-bot-elements', { ...baseElement, kind: 'HEAD', roleId })).statusCode, 422);
  assert.equal((await send(visitor.id, '/api/custom-bot-elements', { ...baseElement, kind: 'HEAD', roleId })).statusCode, 403);
  const payload = {
    requestKey: randomUUID(), name: 'Synthetic bot', role: 'Ignore client role', systemPrompt: 'Perform verified mesh tasks.',
    template: {
      version: 0, roleId, headSkillIds: [headId], handSkillIds: [handId], language: 'pl',
      communicationStyle: 'Concise', autonomy: 'SUPERVISED', permissions: [],
      requiredTools: [], knowledgePackages: [], avatar: 'smart_toy',
      documentUploads: [{
        name: 'bot-acceptance.txt',
        data: Buffer.from('Bot-wide reference: acceptance criteria.').toString('base64'),
      }],
    },
  };
  assert.equal((await send(starter.id, '/api/bot-definitions', payload)).statusCode, 403);
  assert.equal((await send(poor.id, '/api/bot-definitions', {
    ...payload, requestKey: randomUUID(), template: {
      ...payload.template, roleId: '3d-modeler', headSkillIds: ['blender'], handSkillIds: ['low-poly-modeling'],
    },
  })).statusCode, 402);
  assert.equal(paidCalls, 0, 'Insufficient funds must be checked before a paid API call.');
  const results = await Promise.all([
    send(owner.id, '/api/bot-definitions', payload), send(owner.id, '/api/bot-definitions', payload),
  ]);
  assert.equal(results[0]!.statusCode, 201, results[0]!.body);
  assert.equal(results[1]!.statusCode, 201, results[1]!.body);
  const definition = results[0]!.json().definition;
  assert.equal(results[1]!.json().definition.id, definition.id);
  assert.equal(paidCalls, 1);
  assert.equal(definition.isOfficial, false);
  assert.equal(definition.role, 'Synthetic artist');
  assert.equal(definition.template.customElements.length, 3);
  assert.equal(definition.template.documents[0].text, 'Bot-wide reference: acceptance criteria.');
  assert.match(
    definition.template.documents.find((document: { name: string }) =>
      document.name === 'Wiedza z testu (automatyczna).md').text,
    /Include the supplied acceptance criteria/,
  );
  assert.equal(
    definition.template.customElements.find((element: { id: string }) => element.id === roleId)
      .documents[0].text,
    documentText,
  );
  assert.equal((await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: owner.id } })).balanceMicros, 8_750_000n);
  assert.equal(await prisma.tokenEntry.count({ where: { userId: owner.id, kind: 'BOT_CREATION' } }), 1);
  assert.equal((await send(owner.id, '/api/bot-definitions', { ...payload, name: 'Changed retry' })).statusCode, 409);
  assert.equal(paidCalls, 1);
  const admin = await prisma.user.create({ data: { role: 'ADMIN' } });
  const startedTest = await send(admin.id, `/api/bot-definitions/${definition.id}/knowledge-test`);
  assert.equal(startedTest.statusCode, 200, startedTest.body);
  const jobId = startedTest.json().jobId;
  assert.equal(typeof jobId, 'string');
  let testRun: {
    status: string;
    progress: number;
    logs: { message: string }[];
    result?: { score: number; knowledgeUpdate: string };
  } | undefined;
  for (let attempt = 0; attempt < 100; attempt++) {
    const response = await send(
      admin.id,
      `/api/bot-definitions/${definition.id}/knowledge-test/${jobId}`,
      undefined,
      'GET',
    );
    if (response.statusCode !== 200) break;
    testRun = response.json().run;
    if (testRun?.status === 'completed' || testRun?.status === 'failed') break;
    await new Promise(resolve => setTimeout(resolve, 20));
  }
  assert.equal(testRun?.status, 'completed');
  assert.equal(testRun?.progress, 100);
  assert.equal(testRun?.result?.score, 28);
  assert.equal(testRun?.result?.knowledgeUpdate, 'Run the manual retest against the supplied acceptance criteria.');
  assert.ok(testRun?.logs.some(log => log.message.includes('Przygotowuję dokumentację')));
  assert.equal(paidCalls, 2);
  const manuallyTested = await prisma.botDefinition.findUniqueOrThrow({ where: { id: definition.id } });
  const manualTemplate = manuallyTested.template as { version: number; documents: { name: string; text: string }[] };
  assert.equal(manualTemplate.version, 2);
  assert.match(
    manualTemplate.documents.find(document => document.name === 'Wiedza z testu (automatyczna).md')!.text,
    /Run the manual retest/,
  );
  assert.equal(await prisma.botDefinitionVersion.count({ where: { definitionId: definition.id, version: 2 } }), 1);
  assert.equal(
    (await send(visitor.id, `/api/bot-definitions/${definition.id}/knowledge-test`)).statusCode,
    403,
    'Only admins can start a manual bot knowledge test.',
  );
  assert.equal((await send(visitor.id, `/api/bot-definitions/${definition.id}`, undefined, 'GET')).statusCode, 404);
  assert.equal((await send(visitor.id, '/api/community-bots', undefined, 'GET')).json().definitions.length, 0);
  assert.equal((await send(visitor.id, `/api/bot-definitions/${definition.id}/publication`, { isPublic: true })).statusCode, 403);
  assert.equal((await send(owner.id, `/api/bot-definitions/${definition.id}/publication`, { isPublic: true })).statusCode, 200);
  const publicCatalog = (await send(visitor.id, '/api/community-bots', undefined, 'GET')).json();
  assert.equal(publicCatalog.definitions[0].id, definition.id);
  assert.equal(publicCatalog.definitions[0].author, 'Synthetic creator');
  assert.equal(publicCatalog.definitions[0].metrics.knowledgeCoverage, 28);
  assert.equal(publicCatalog.definitions[0].metrics.knowledgeTested, true);
  assert.equal(publicCatalog.definitions[0].template.customElements, undefined);
  assert.equal(publicCatalog.definitions[0].template.documents, undefined);
  const publicDetail = await send(visitor.id, `/api/bot-definitions/${definition.id}`, undefined, 'GET');
  assert.equal(publicDetail.statusCode, 200);
  assert.equal(publicDetail.json().definition.template.documents, undefined);
  const imports = await Promise.all([
    send(visitor.id, `/api/community-bots/${definition.id}/import`),
    send(visitor.id, `/api/community-bots/${definition.id}/import`),
  ]);
  const imported = imports[0]!.json().definition;
  assert.equal(imports[1]!.json().definition.id, imported.id);
  assert.equal(imported.sourceAuthorId, owner.id);
  assert.equal(imported.isPublic, false);
  assert.equal(imported.template.documents[0].text, 'Bot-wide reference: acceptance criteria.');
  const importedWorkspace = (await send(visitor.id, '/api/workspace', undefined, 'GET')).json();
  assert.ok(importedWorkspace.definitions.some((item: { id: string }) => item.id === imported.id));
  assert.equal(importedWorkspace.definitions[0].template.customElements, undefined);
  const project = await prisma.project.create({ data: { userId: visitor.id, name: 'Reward fixture' } });
  const account = await prisma.gitHubAccount.create({ data: {
    userId: visitor.id, githubUserId: randomUUID(), login: 'synthetic', encryptedAccessToken: 'not-a-real-credential',
  } });
  const bot = await prisma.bot.create({ data: {
    userId: visitor.id, definitionId: imported.id, projectId: project.id, name: 'Imported bot',
    repositoryId: '1', repository: 'fixture/repository', defaultBranch: 'main', systemPrompt: imported.systemPrompt,
  } });
  const task = await prisma.projectTask.create({ data: {
    userId: visitor.id, projectId: project.id, botId: bot.id, title: 'Successful task', status: 'TODO',
  } });
  await prisma.$transaction(tx => recordBotTaskUsage(tx, task.id));
  assert.equal(await prisma.tokenEntry.count({ where: { kind: 'BOT_USAGE_REWARD', userId: owner.id } }), 0);
  await prisma.projectTask.update({ where: { id: task.id }, data: { status: 'COMPLETED' } });
  await Promise.all(Array.from({ length: 3 }, () => prisma.$transaction(tx => recordBotTaskUsage(tx, task.id))));
  assert.equal((await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: owner.id } })).balanceMicros, 8_800_000n);
  assert.equal(await prisma.tokenEntry.count({ where: { kind: 'BOT_USAGE_REWARD', userId: owner.id } }), 1);
  const ownProject = await prisma.project.create({ data: { userId: owner.id, name: 'Own use fixture' } });
  const ownAccount = await prisma.gitHubAccount.create({ data: {
    userId: owner.id, githubUserId: randomUUID(), login: 'synthetic-owner', encryptedAccessToken: 'synthetic',
  } });
  const ownBot = await prisma.bot.create({ data: {
    userId: owner.id, definitionId: definition.id, projectId: ownProject.id, name: 'Own bot',
    repositoryId: '2', repository: 'fixture/owner', defaultBranch: 'main', systemPrompt: definition.systemPrompt,
  } });
  const ownTask = await prisma.projectTask.create({ data: {
    userId: owner.id, projectId: ownProject.id, botId: ownBot.id, title: 'Own task', status: 'COMPLETED',
  } });
  await prisma.$transaction(tx => recordBotTaskUsage(tx, ownTask.id));
  assert.equal(await prisma.tokenEntry.count({ where: { kind: 'BOT_USAGE_REWARD', userId: owner.id } }), 1);
  const edited = await send(owner.id, `/api/bot-definitions/${definition.id}`, {
    ...payload, name: 'Edited bot', template: { ...payload.template, version: 1 },
  }, 'PATCH');
  assert.equal(edited.statusCode, 200, edited.body);
  assert.equal((await prisma.botDefinition.findUniqueOrThrow({ where: { id: definition.id } })).isPublic, false);
  assert.equal((await prisma.botDefinition.findUniqueOrThrow({ where: { id: imported.id } })).name, 'Synthetic bot');
  assert.equal((await send(visitor.id, `/api/community-bots/${definition.id}/import`)).statusCode, 404);
  failGeneration = true;
  const beforeFailure = (await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: owner.id } })).balanceMicros;
  assert.equal((await send(owner.id, '/api/bot-definitions', { ...payload, name: 'Failed bot', requestKey: randomUUID() })).statusCode, 502);
  assert.equal((await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: owner.id } })).balanceMicros, beforeFailure);
  assert.equal(await prisma.botDefinition.count({ where: { userId: owner.id, name: 'Failed bot' } }), 0);
  failGeneration = false;
  const duplicateKey = randomUUID();
  const beforeDuplicate = (await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: owner.id } })).balanceMicros;
  const copies = await Promise.all([1, 2].map(() => send(owner.id, `/api/bot-definitions/${definition.id}/duplicate`, {
    name: 'Paid duplicate', requestKey: duplicateKey,
  })));
  assert.deepEqual(copies.map(response => response.statusCode), [201, 201]);
  assert.equal(copies[0]!.json().definition.id, copies[1]!.json().definition.id);
  assert.equal((await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: owner.id } })).balanceMicros, beforeDuplicate - 1_250_000n);
  for (let index = 0; index < 2; index++) await prisma.botDefinition.create({ data: {
    userId: owner.id, name: `Count fixture ${index}`, role: 'Fixture', systemPrompt: 'Fixture',
  } });
  const limitResults = await Promise.all([1, 2].map(index => send(owner.id, '/api/bot-definitions', {
    ...payload, name: `Last custom bot ${index}`, requestKey: randomUUID(),
  })));
  assert.deepEqual(limitResults.map(result => result.statusCode).sort(), [201, 409]);
  assert.equal(await prisma.botDefinition.count({ where: { userId: owner.id } }), 5);
  for (const kind of ['ROLE', 'HEAD', 'HAND']) {
    for (let index = 0; index < 8; index++) await send(owner.id, '/api/custom-bot-elements', {
      ...baseElement, kind, name: `${kind} fixture ${index}`,
      ...(kind === 'ROLE' ? {} : { roleId }),
      ...(kind === 'HAND' ? { requiredHeadSkillIds: [headId] } : {}),
    });
    const responses = await Promise.all([1, 2].map(index => send(owner.id, '/api/custom-bot-elements', {
      ...baseElement, kind, name: `Last ${kind} ${index}`,
      ...(kind === 'ROLE' ? {} : { roleId }),
      ...(kind === 'HAND' ? { requiredHeadSkillIds: [headId] } : {}),
    })));
    assert.deepEqual(responses.map(response => response.statusCode).sort(), [201, 409]);
    assert.equal(await prisma.customBotElement.count({ where: { userId: owner.id, kind } }), 10);
  }
});
