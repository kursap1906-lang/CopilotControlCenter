import assert from 'node:assert/strict';
import test from 'node:test';
import Fastify from 'fastify';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import type { VirusTotalScanner } from './community-link-scanner.ts';
import { registerCommunityChatRoutes } from './community-chat.ts';

function setup(scanVerdict: 'CLEAN' | 'UNVERIFIED' | 'SUSPICIOUS' = 'CLEAN') {
  let actor = 'user';
  const users = new Map([
    ['user', { id: 'user', role: 'USER', lockedAt: null, displayName: 'Użytkownik', identityLogin: null, avatarUrl: null }],
    ['admin', { id: 'admin', role: 'ADMIN', lockedAt: null, displayName: 'Admin', identityLogin: null, avatarUrl: null }],
  ]);
  const bans = new Map<string, { userId: string; adminId: string; reason: string; expiresAt: Date | null; createdAt: Date }>();
  const messages: Array<{ id: string; authorId: string; content: string; createdAt: Date }> = [];
  const audit: string[] = [];
  let profile: Record<string, unknown> | null = null;
  const db = {
    user: {
      findUnique: async ({ where }: { where: { id: string } }) => users.get(where.id) ?? null,
      findFirst: async ({ where }: { where: { id: string } }) => users.get(where.id) ?? null,
    },
    communityChatBan: {
      findUnique: async ({ where }: { where: { userId: string } }) => bans.get(where.userId) ?? null,
      findMany: async () => [...bans.values()].filter(ban => !ban.expiresAt || ban.expiresAt > new Date()).map(ban => ({ ...ban, user: users.get(ban.userId) })),
      upsert: async ({ create }: { create: { userId: string; adminId: string; reason: string; expiresAt: Date | null } }) => bans.set(create.userId, { ...create, createdAt: new Date() }),
      deleteMany: async ({ where }: { where: { userId: string } }) => ({ count: bans.delete(where.userId) ? 1 : 0 }),
    },
    communityChatMessage: {
      findMany: async () => [...messages].reverse().map(message => ({ ...message, author: users.get(message.authorId) })),
      count: async ({ where }: { where: { authorId: string } }) => messages.filter(message => message.authorId === where.authorId).length,
      create: async ({ data }: { data: { authorId: string; content: string } }) => {
        const message = { id: `m${messages.length}`, ...data, createdAt: new Date() };
        messages.push(message);
        return message;
      },
      findUnique: async ({ where }: { where: { id: string } }) => messages.find(message => message.id === where.id) ?? null,
      delete: async ({ where }: { where: { id: string } }) => { messages.splice(messages.findIndex(message => message.id === where.id), 1); },
    },
    communityProfile: {
      findUnique: async () => profile,
      upsert: async ({ create }: { create: Record<string, unknown> }) => { profile = create; return profile; },
    },
    auditEvent: { create: async ({ data }: { data: { action: string } }) => { audit.push(data.action); } },
    $executeRaw: async () => 1,
    $transaction: async (fn: (tx: unknown) => Promise<unknown>) => fn(db),
  };
  const app = Fastify();
  app.setErrorHandler((error: Error, _request, reply) => {
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ code: error.code });
    return reply.status(500).send({ code: 'INTERNAL', message: error.message });
  });
  registerCommunityChatRoutes(app, {
    prisma: db as unknown as PrismaClient,
    authenticate: async () => actor,
    scanner: { scanAll: async (targets: Array<{ target: string; source: string }>) =>
      targets.map(target => ({ ...target, verdict: scanVerdict, reason: 'Analiza niedostępna' })) } as unknown as VirusTotalScanner,
  });
  return { app, bans, messages, audit, setActor: (value: string) => { actor = value; } };
}

test('only admins can moderate; temporary and permanent bans block sending and can be lifted', async () => {
  const { app, bans, messages, audit, setActor } = setup();
  assert.equal((await app.inject({ method: 'POST', url: '/api/community/chat', payload: { content: 'Cześć' } })).statusCode, 200);
  assert.equal((await app.inject({ method: 'DELETE', url: '/api/community/chat/m0' })).statusCode, 403);
  assert.equal((await app.inject({ method: 'GET', url: '/api/community/chat/bans' })).statusCode, 403);
  setActor('admin');
  assert.equal((await app.inject({ method: 'PUT', url: '/api/community/chat/bans/admin', payload: { reason: 'test', durationHours: null } })).statusCode, 403);
  assert.equal((await app.inject({ method: 'PUT', url: '/api/community/chat/bans/user', payload: { reason: 'Spam', durationHours: 24 } })).statusCode, 200);
  assert.ok(bans.get('user')!.expiresAt! > new Date());
  assert.equal((await app.inject({ method: 'GET', url: '/api/community/chat/bans' })).json().bans.length, 1);
  setActor('user');
  assert.equal((await app.inject({ method: 'POST', url: '/api/community/chat', payload: { content: 'Zablokowany' } })).statusCode, 403);
  assert.equal(messages.length, 1);
  setActor('admin');
  assert.equal((await app.inject({ method: 'PUT', url: '/api/community/chat/bans/user', payload: { reason: 'Spam', durationHours: null } })).statusCode, 200);
  assert.equal(bans.get('user')!.expiresAt, null);
  assert.equal((await app.inject({ method: 'DELETE', url: '/api/community/chat/bans/user' })).statusCode, 200);
  assert.equal((await app.inject({ method: 'DELETE', url: '/api/community/chat/m0' })).statusCode, 200);
  assert.deepEqual(audit, ['COMMUNITY_CHAT_BANNED', 'COMMUNITY_CHAT_BANNED', 'COMMUNITY_CHAT_UNBANNED', 'COMMUNITY_CHAT_MESSAGE_DELETED']);
  setActor('user');
  assert.equal((await app.inject({ method: 'POST', url: '/api/community/chat', payload: { content: 'Wracam' } })).statusCode, 200);
  await app.close();
});

test('expired ban permits messages and profile data is validated and persisted', async () => {
  const { app, bans } = setup();
  bans.set('user', { userId: 'user', adminId: 'admin', reason: 'stara', expiresAt: new Date(0), createdAt: new Date(0) });
  assert.equal((await app.inject({ method: 'POST', url: '/api/community/chat', payload: { content: 'Cześć' } })).statusCode, 200);
  const payload = { skills: ['Flutter'], interests: ['Gry'], portfolioUrl: 'https://example.com/', websiteUrl: null, availability: 'AVAILABLE', contactNote: 'Wiadomość prywatna' };
  assert.equal((await app.inject({ method: 'PUT', url: '/api/community/profile', payload })).statusCode, 200);
  assert.deepEqual((await app.inject({ method: 'GET', url: '/api/community/profile' })).json().profile.skills, ['Flutter']);
  assert.equal((await app.inject({ method: 'PUT', url: '/api/community/profile', payload: { ...payload, websiteUrl: 'http://example.com' } })).statusCode, 400);
  await app.close();
});

test('unavailable or suspicious link scans block chat and profile writes', async () => {
  for (const [verdict, expected] of [['UNVERIFIED', 503], ['SUSPICIOUS', 422]] as const) {
    const { app, messages } = setup(verdict);
    const message = await app.inject({ method: 'POST', url: '/api/community/chat', payload: { content: 'https://example.com' } });
    assert.equal(message.statusCode, expected);
    assert.equal(messages.length, 0);
    const profile = await app.inject({ method: 'PUT', url: '/api/community/profile', payload: {
      skills: [], interests: [], portfolioUrl: 'https://example.com/', websiteUrl: null, availability: 'AVAILABLE', contactNote: '',
    } });
    assert.equal(profile.statusCode, expected);
    assert.equal((await app.inject({ method: 'GET', url: '/api/community/profile' })).json().profile, null);
    await app.close();
  }
});
