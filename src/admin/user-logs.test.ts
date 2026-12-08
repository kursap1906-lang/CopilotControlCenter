import assert from 'node:assert/strict';
import test from 'node:test';
import Fastify from 'fastify';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { registerAdminRoutes } from './routes.ts';

const admin = `c${'a'.repeat(24)}`;
const target = `c${'b'.repeat(24)}`;

function setup(role: 'USER' | 'ADMIN', failAudit = false) {
  const queries: Record<string, unknown> = {};
  const audits: unknown[] = [];
  const model = (name: string) => ({
    findMany: async (input: unknown) => { queries[name] = input; return Array.from({ length: 51 }, (_, i) => ({ id: `${i}` })); },
  });
  const prisma = {
    user: { findUnique: async (input: { select: { role?: boolean } }) =>
      input.select.role ? { role, lockedAt: null } : { id: target } },
    auditEvent: { create: async (input: unknown) => {
      if (failAudit) throw new Error('audit unavailable');
      audits.push(input);
    } },
    communityMessage: model('private'),
    communityChatMessage: model('global'),
    workspaceAssistantLog: model('assistant'),
    aiAnalysis: model('planning'),
    botMessage: model('bot'),
    userActivityLog: model('activity'),
  };
  const app = Fastify();
  registerAdminRoutes(app, { prisma: prisma as unknown as PrismaClient, authenticate: async () => admin });
  return { app, queries, audits };
}

test('only administrators can read paginated scoped logs and each read is audited', async t => {
  const denied = setup('USER');
  t.after(() => denied.app.close());
  assert.equal((await denied.app.inject(`/api/admin/accounts/${target}/logs?kind=private`)).statusCode, 403);
  assert.equal(denied.audits.length, 0);

  const { app, queries, audits } = setup('ADMIN');
  t.after(() => app.close());
  for (const kind of ['private', 'global', 'assistant', 'planning', 'bot', 'activity']) {
    const response = await app.inject(`/api/admin/accounts/${target}/logs?kind=${kind}&page=2`);
    assert.equal(response.statusCode, 200, response.body);
    assert.equal(response.headers['cache-control'], 'no-store');
    assert.equal(response.json().entries.length, 50);
    assert.equal(response.json().hasMore, true);
    const query = queries[kind] as { where: unknown; skip: number };
    assert.equal(query.skip, 50);
    if (kind === 'private') {
      assert.deepEqual(query.where, { conversation: { OR: [{ participantOneId: target }, { participantTwoId: target }] } });
    } else if (kind === 'global') {
      assert.deepEqual(query.where, { authorId: target });
    } else if (kind === 'bot') {
      assert.deepEqual(query.where, { bot: { userId: target } });
    } else {
      assert.equal((query.where as { userId: string }).userId, target);
    }
  }
  assert.equal(audits.length, 6);
  assert.equal((audits[0] as { data: { action: string; userId: string; targetId: string } }).data.action, 'ADMIN_USER_LOGS_VIEWED');
  assert.equal((audits[0] as { data: { userId: string } }).data.userId, admin);
  assert.equal((audits[0] as { data: { targetId: string } }).data.targetId, target);
});

test('sensitive logs are not read if audit cannot be recorded', async t => {
  const { app, queries } = setup('ADMIN', true);
  t.after(() => app.close());
  assert.equal((await app.inject(`/api/admin/accounts/${target}/logs?kind=private`)).statusCode, 500);
  assert.equal(queries.private, undefined);
});
