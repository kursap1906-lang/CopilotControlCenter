import assert from 'node:assert/strict';
import test from 'node:test';
import { randomBytes } from 'node:crypto';
import Fastify from 'fastify';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { registerWorkspaceRoutes } from './routes.ts';

test('community search combines details before pagination, including snapshot and legacy skills', async context => {
  const url = process.env.BOT_TEST_DATABASE_URL;
  if (!url || !['127.0.0.1', 'localhost'].includes(new URL(url).hostname) ||
      new URL(url).pathname !== '/bot_feature_test') {
    throw new Error('Disposable localhost bot_feature_test database required.');
  }
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: url }) });
  context.after(() => prisma.$disconnect());
  const author = await prisma.user.create({ data: { displayName: 'Żółty Twórca' } });
  const reader = await prisma.user.create({ data: {} });
  context.after(() => prisma.botDefinition.deleteMany({ where: { userId: author.id } }));
  const target = await prisma.botDefinition.create({ data: {
    userId: author.id, name: 'Żółty specjalista', role: 'Własna rola',
    description: 'Interfejs i testy', systemPrompt: 'Not searchable private instructions',
    skills: ['Wiedza React', 'Testowanie UI'], isPublic: true,
    updatedAt: new Date('2020-01-01'),
    template: {
      roleId: 'custom-role',
      roleManifest: { id: 'custom-role', name: 'Własna rola', category: 'Programowanie' },
      headSkillId: 'custom-head', handSkillIds: ['custom-hand'],
      skillManifests: [
        { id: 'custom-head', name: 'Wiedza React', kind: 'HEAD', technologyIds: ['typescript'] },
        { id: 'custom-hand', name: 'Testowanie UI', kind: 'HAND', requiredTechnologyIds: ['react'] },
      ],
      documents: [{ name: 'Secret document', text: 'Not searchable document' }],
    },
  } });
  await prisma.botDefinition.createMany({ data: Array.from({ length: 22 }, (_, i) => ({
    userId: author.id, name: `Noise ${i}`, role: 'Other', systemPrompt: 'Prompt',
    skills: [], isPublic: true,
  })) });
  await prisma.botDefinition.create({ data: {
    userId: author.id, name: 'Private matching bot', role: target.role,
    systemPrompt: 'Prompt', skills: target.skills, template: target.template ?? {}, isPublic: false,
  } });
  const app = Fastify();
  context.after(() => app.close());
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ error: { code: error.code } });
    throw error;
  });
  registerWorkspaceRoutes(app, {
    prisma, encryptionKey: () => Buffer.alloc(32).toString('base64url'),
    authenticate: async () => reader.id,
    verifyRepository: async () => { throw new Error('No external access in search tests.'); },
  });
  const search = async (filters: Record<string, string>) => {
    const response = await app.inject({ url: `/api/community-bots?${new URLSearchParams(filters)}` });
    assert.equal(response.statusCode, 200, response.body);
    assert.equal(response.headers['cache-control'], 'no-store');
    return response.json();
  };
  const unfiltered = await search({});
  assert.equal(unfiltered.definitions.length, 20);
  assert.equal(unfiltered.hasMore, true);
  assert.ok(!unfiltered.definitions.some((bot: { id: string }) => bot.id === target.id));
  const filtered = await search({
    name: 'ZOLTY specjalista', role: 'custom-role', head: 'React', hand: 'Testowanie',
    skill: 'React Testowanie', technology: 'typescript', category: 'Programowanie',
    author: 'zolty tworca', description: 'interfejs testy',
  });
  assert.deepEqual(filtered.definitions.map((bot: { id: string }) => bot.id), [target.id]);
  assert.equal(filtered.hasMore, false);
  assert.equal(filtered.definitions[0].template.documents, undefined);
  assert.equal((await search({ hand: 'Wiedza React' })).definitions.length, 0);
  assert.equal((await search({ q: 'Not searchable' })).definitions.length, 0);
  assert.equal((await search({ q: 'null' })).definitions.length, 0);
  assert.equal((await search({ skill: '{' })).definitions.length, 0);
  assert.equal((await search({ name: "%' OR 1=1 --" })).definitions.length, 0);
  assert.equal((await search({ page: '2', name: 'Zolty' })).definitions.length, 0);
  const invalid = await app.inject({ url: `/api/community-bots?name=${'a'.repeat(201)}` });
  assert.equal(invalid.statusCode, 400);

  const fingerprint = randomBytes(32).toString('hex');
  await prisma.botProfileMetric.create({ data: {
    fingerprint, usageCount: 12, positiveFeedbackCount: 8, negativeFeedbackCount: 2,
  } });
  context.after(() => prisma.botProfileMetric.delete({ where: { fingerprint } }));
  const metricTemplate = {
    roleId: 'web-developer', headSkillIds: ['react'], handSkillIds: ['frontend-implementation'],
    profileFingerprint: fingerprint, knowledgeAssessment: { score: 80.5 },
  };
  await prisma.botDefinition.createMany({ data: Array.from({ length: 24 }, (_, i) => ({
    userId: author.id, name: `Metric eligible ${i}`, role: 'Web Developer', systemPrompt: 'Prompt',
    skills: ['React'], isPublic: true, template: metricTemplate, updatedAt: new Date('2019-01-01'),
  })) });
  await prisma.botDefinition.create({ data: {
    userId: author.id, name: 'Private metric eligible', role: 'Web Developer', systemPrompt: 'Prompt',
    skills: ['React'], template: metricTemplate, isPublic: false,
  } });
  const metricFilters = {
    knowledgeCoverageMin: '80,5', knowledgeCoverageMax: '80.5',
    effectivenessMin: '71', effectivenessMax: '71', competencyIndexMin: '74',
    practiceCountMin: '12', practiceCountMax: '12', ratingCountMin: '10',
  };
  const firstMetricPage = await search(metricFilters);
  assert.equal(firstMetricPage.definitions.length, 20);
  assert.equal(firstMetricPage.hasMore, true);
  assert.ok(firstMetricPage.definitions.every((bot: { name: string }) => bot.name.startsWith('Metric eligible ')));
  const secondMetricPage = await search({ ...metricFilters, page: '2' });
  assert.equal(secondMetricPage.definitions.length, 4);
  assert.equal(secondMetricPage.hasMore, false);
  assert.equal(new Set([...firstMetricPage.definitions, ...secondMetricPage.definitions]
    .map((bot: { id: string }) => bot.id)).size, 24);
  assert.equal((await search({ ...metricFilters, page: '3' })).definitions.length, 0);
  assert.equal((await search({ ...metricFilters, name: 'eligible 23' })).definitions.length, 1);
  assert.equal((await search({ name: 'Noise', knowledgeCoverageMin: '0' })).definitions.length, 0);
  assert.equal((await search({ name: 'Noise', effectivenessMin: '0' })).definitions.length, 0);
  for (const query of [
    'knowledgeCoverageMin=80&knowledgeCoverageMax=70',
    'knowledgeCoverageMin=-1', 'knowledgeCoverageMax=101',
    'practiceCountMin=1.5', 'effectivenessMin=abc',
  ]) {
    const response = await app.inject({ url: `/api/community-bots?${query}` });
    assert.equal(response.statusCode, 400, response.body);
  }
});
