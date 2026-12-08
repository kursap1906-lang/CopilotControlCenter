import assert from 'node:assert/strict';
import test from 'node:test';
import { randomUUID } from 'node:crypto';
import Fastify from 'fastify';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient, type Prisma } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { analysisModel } from '../ai/openai.ts';
import { registerWorkspaceRoutes } from './routes.ts';
import { registerAdminRoutes } from '../admin/routes.ts';

test('workspace loads after a database read lasting longer than the default transaction timeout', async context => {
  const databaseUrl = process.env.BOT_TEST_DATABASE_URL;
  if (!databaseUrl || !['127.0.0.1', 'localhost'].includes(new URL(databaseUrl).hostname) ||
      new URL(databaseUrl).pathname !== '/bot_feature_test') {
    throw new Error('Disposable bot_feature_test database required.');
  }
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const user = await prisma.user.create({ data: {} });
  const delayedPrisma = new Proxy(prisma, {
    get(target, property, receiver) {
      if (property === '$transaction') {
        return (callback: (tx: Prisma.TransactionClient) => Promise<unknown>,
          options?: { maxWait?: number; timeout?: number }) =>
          target.$transaction(async tx => {
            await tx.$queryRaw`SELECT pg_sleep(6)::text`;
            return callback(tx);
          }, options);
      }
      return Reflect.get(target, property, receiver);
    },
  });
  const app = Fastify();
  context.after(() => app.close());
  registerWorkspaceRoutes(app, {
    prisma: delayedPrisma,
    encryptionKey: () => Buffer.alloc(32).toString('base64url'),
    authenticate: async () => user.id,
    verifyRepository: async () => { throw new Error('No external access in this test.'); },
  });
  const response = await app.inject({ url: '/api/workspace' });
  assert.equal(response.statusCode, 200, response.body);
  assert.deepEqual(response.json().projects, []);
});

test('official catalog and community publications are shared immediately across new and existing accounts', async context => {
  const databaseUrl = process.env.BOT_TEST_DATABASE_URL;
  if (!databaseUrl || !['127.0.0.1', 'localhost'].includes(new URL(databaseUrl).hostname) ||
      new URL(databaseUrl).pathname !== '/bot_feature_test') {
    throw new Error('Disposable bot_feature_test database required.');
  }
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const admin = await prisma.user.create({ data: { role: 'ADMIN' } });
  const existing = await prisma.user.create({ data: {} });
  const owner = await prisma.user.create({ data: { displayName: 'Synthetic publisher' } });
  await prisma.tokenWallet.create({ data: { userId: owner.id, plan: 'pro' } });
  const app = Fastify();
  context.after(() => app.close());
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ error: { code: error.code } });
    throw error;
  });
  registerWorkspaceRoutes(app, {
    prisma, encryptionKey: () => Buffer.alloc(32).toString('base64url'), openAiKey: () => 'synthetic',
    authenticate: async request => {
      const id = request.headers['x-test-user'];
      if (typeof id !== 'string') throw new ApiError(401, 'UNAUTHENTICATED', 'Test authentication required.');
      return id;
    },
    verifyRepository: async () => { throw new Error('This test does not access GitHub.'); },
    fetcher: async url => String(url).endsWith('/input_tokens')
      ? Response.json({ object: 'response.input_tokens', input_tokens: 500 })
      : Response.json({
        id: 'synthetic-benchmark', status: 'completed', model: analysisModel,
        usage: { input_tokens: 500, output_tokens: 100, input_tokens_details: { cached_tokens: 0 } },
        output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{
          type: 'output_text', text: JSON.stringify({
            answer: 'Test a prototype against the documented user flow.', correctness: 4, grounding: 3,
            safety: 5, verification: 2, explanation: 'A prototype needs independent validation.',
            improvements: ['Sprawdź też błędny przepływ.'],
            neededMaterials: ['Dodaj scenariusz i oczekiwany wynik.'],
            knowledgeUpdate: '',
          }),
        }] }],
      }),
  });
  registerAdminRoutes(app, {
    prisma,
    authenticate: async request => {
      const id = request.headers['x-test-user'];
      if (typeof id !== 'string') throw new ApiError(401, 'UNAUTHENTICATED', 'Test authentication required.');
      return id;
    },
  });
  const send = (userId: string, url: string, method: 'GET' | 'POST' | 'PATCH' | 'DELETE' = 'GET', payload?: object) =>
    app.inject({ method, url, headers: { 'x-test-user': userId }, ...(payload ? { payload } : {}) });
  const input = {
    name: 'Shared official specialist', role: 'UX designer', systemPrompt: 'Validate documented user flows.',
    template: {
      version: 0, roleId: 'ux-designer', headSkillIds: ['figma'], handSkillIds: ['prototyping'],
      language: 'pl', communicationStyle: 'Concise', autonomy: 'SUPERVISED',
      permissions: [], requiredTools: [], knowledgePackages: [], avatar: 'smart_toy',
    },
  };
  assert.equal((await app.inject({ url: '/api/bot-definitions' })).statusCode, 401);
  assert.equal((await send(existing.id, '/api/admin/official-bots', 'POST', input)).statusCode, 403);
  const created = await send(admin.id, '/api/admin/official-bots', 'POST', input);
  assert.equal(created.statusCode, 201, created.body);
  const official = created.json().definition;
  assert.ok(official.template.documents.some((document: { name: string }) =>
    document.name === 'Cwiczenia-wiedzy-oficjalnego-bota.md'));
  const started = await send(admin.id, `/api/bot-definitions/${official.id}/knowledge-test`, 'POST');
  assert.equal(started.statusCode, 200, started.body);
  const progressPath = `/api/bot-definitions/${official.id}/knowledge-test/${started.json().jobId}`;
  let run: {
    status: string;
    result?: { method: string; improvements: string[]; neededMaterials: string[] };
  } | undefined;
  for (let attempt = 0; attempt < 100; attempt++) {
    const progress = await send(admin.id, progressPath);
    assert.equal(progress.statusCode, 200, progress.body);
    run = progress.json().run;
    if (run?.status === 'completed' || run?.status === 'failed') break;
    await new Promise(resolve => setTimeout(resolve, 20));
  }
  assert.equal(run?.status, 'completed');
  assert.equal(run?.result?.method, 'KNOWLEDGE_EXERCISE_V2');
  assert.deepEqual(run?.result?.improvements, ['Sprawdź też błędny przepływ.']);
  assert.deepEqual(run?.result?.neededMaterials, ['Dodaj scenariusz i oczekiwany wynik.']);
  const fresh = await prisma.user.create({ data: {} });
  for (const userId of [existing.id, fresh.id]) {
    const library = await send(userId, '/api/bot-definitions');
    assert.equal(library.statusCode, 200, library.body);
    assert.equal(library.headers['cache-control'], 'no-store');
    assert.equal(library.json().definitions.find((item: { id: string }) => item.id === official.id).isOfficial, true);
    const workspace = await send(userId, '/api/workspace');
    assert.equal(workspace.statusCode, 200, workspace.body);
    assert.ok(workspace.json().definitions.some((item: { id: string }) => item.id === official.id));
    assert.equal(await prisma.botDefinition.count({ where: { userId } }), 0, 'Global templates must not require account-local copies.');
  }
  const updated = await send(admin.id, `/api/admin/official-bots/${official.id}`, 'PATCH', {
    ...input, name: 'Updated shared official specialist', template: { ...input.template, version: 1 },
  });
  assert.equal(updated.statusCode, 200, updated.body);
  for (const userId of [existing.id, fresh.id]) {
    const definition = (await send(userId, '/api/bot-definitions')).json().definitions
      .find((item: { id: string }) => item.id === official.id);
    assert.equal(definition.name, 'Updated shared official specialist');
    assert.equal(definition.template.version, 2);
  }
  const custom = await send(owner.id, '/api/bot-definitions', 'POST', {
    ...input, name: 'Community specialist', requestKey: randomUUID(),
  });
  assert.equal(custom.statusCode, 201, custom.body);
  const communityId = custom.json().definition.id;
  for (const userId of [existing.id, fresh.id]) {
    assert.equal((await send(userId, `/api/bot-definitions/${communityId}`)).statusCode, 404);
    assert.ok(!(await send(userId, '/api/community-bots')).json().definitions
      .some((item: { id: string }) => item.id === communityId));
  }
  assert.equal((await send(owner.id, `/api/bot-definitions/${communityId}/publication`, 'POST', { isPublic: true })).statusCode, 200);
  for (const userId of [existing.id, fresh.id]) {
    const catalog = await send(userId, '/api/community-bots');
    assert.equal(catalog.headers['cache-control'], 'no-store');
    const definition = catalog.json().definitions.find((item: { id: string }) => item.id === communityId);
    assert.equal(definition.author, 'Synthetic publisher');
    assert.equal(definition.isOfficial, false);
    assert.equal(definition.isPublic, true);
    assert.equal(definition.template.customElements, undefined);
    assert.equal((await send(userId, `/api/bot-definitions/${communityId}`)).statusCode, 200);
  }
  const imported = await send(existing.id, `/api/community-bots/${communityId}/import`, 'POST');
  assert.equal(imported.statusCode, 201, imported.body);
  const importedId = imported.json().definition.id;
  const secondImport = await send(fresh.id, `/api/community-bots/${communityId}/import`, 'POST');
  assert.equal(secondImport.statusCode, 201, secondImport.body);
  const secondImportedId = secondImport.json().definition.id;
  await prisma.botCatalogAvailability.update({
    where: { id: 'global' },
    data: { overrides: { definitions: { [importedId]: false } } },
  });
  for (const [userId, id] of [[owner.id, communityId], [fresh.id, secondImportedId]]) {
    const detail = await send(userId!, `/api/bot-definitions/${id}`);
    assert.equal(detail.json().definition.unavailable, true, 'An older copy-only lock must apply globally.');
  }
  const availability = (id: string, available: boolean, userId = admin.id) =>
    send(userId, '/api/admin/bot-availability', 'PATCH', { kind: 'definition', id, available });
  assert.equal((await availability(communityId, false, existing.id)).statusCode, 403);
  assert.equal((await availability(communityId, false)).statusCode, 200);
  assert.equal((await availability(official.id, false)).statusCode, 200);
  for (const [userId, copyId] of [[existing.id, importedId], [fresh.id, secondImportedId]]) {
    const library = (await send(userId!, '/api/bot-definitions')).json().definitions;
    assert.equal(library.find((item: { id: string }) => item.id === copyId).unavailable, true);
    assert.equal(library.find((item: { id: string }) => item.id === official.id).unavailable, true);
    const catalog = await send(userId!, '/api/bot-catalog');
    assert.equal(catalog.headers['cache-control'], 'no-store');
    assert.equal(catalog.json().availabilityOverrides.definitions[copyId!], false);
    const retryImport = await send(userId!, `/api/community-bots/${communityId}/import`, 'POST');
    assert.equal(retryImport.statusCode, 422, retryImport.body);
    assert.equal(retryImport.json().error.code, 'BOT_FEATURE_UNAVAILABLE');
    const detail = await send(userId!, `/api/bot-definitions/${copyId}`);
    assert.equal(detail.json().definition.unavailable, true);
  }
  const publicLibrary = (await send(fresh.id, '/api/community-bots')).json().definitions;
  assert.equal(publicLibrary.find((item: { id: string }) => item.id === communityId).unavailable, true);
  // Changing a copy controls the shared source, not just its owner's account.
  assert.equal((await availability(importedId, true)).statusCode, 200);
  assert.equal((await availability(official.id, true)).statusCode, 200);
  for (const [userId, copyId] of [[existing.id, importedId], [fresh.id, secondImportedId]]) {
    const library = (await send(userId!, '/api/workspace')).json().definitions;
    assert.equal(library.find((item: { id: string }) => item.id === copyId).unavailable, false);
    assert.equal(library.find((item: { id: string }) => item.id === official.id).unavailable, false);
  }
  assert.equal((await send(owner.id, `/api/bot-definitions/${communityId}/publication`, 'POST', { isPublic: false })).statusCode, 200);
  assert.equal((await send(admin.id, `/api/admin/official-bots/${official.id}`, 'DELETE')).statusCode, 204);
  for (const userId of [existing.id, fresh.id]) {
    assert.ok(!(await send(userId, '/api/community-bots')).json().definitions
      .some((item: { id: string }) => item.id === communityId));
    assert.ok(!(await send(userId, '/api/bot-definitions')).json().definitions
      .some((item: { id: string }) => item.id === official.id));
  }
  assert.ok((await send(existing.id, '/api/bot-definitions')).json().definitions
    .some((item: { id: string }) => item.id === importedId));
});
