import assert from 'node:assert/strict';
import { test } from 'node:test';
import Fastify from 'fastify';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { registerAdminRoutes } from './routes.ts';
import type { Antivirus } from '../security/antivirus.ts';

const userId = `c${'a'.repeat(24)}`;
const adminId = `c${'b'.repeat(24)}`;

function createTestApp({
  role = 'ADMIN',
  lockedAt = null,
  txOverrides = {},
}: {
  role?: string;
  lockedAt?: Date | null;
  txOverrides?: Record<string, unknown>;
} = {}) {
  const calls: {
    locked?: unknown;
    revoked?: unknown;
    audit?: unknown;
    availability?: unknown;
    accountList?: unknown;
    activityQuery?: unknown;
    antivirus?: unknown;
    usageQuery?: unknown;
  } = {};
  const transaction = {
    user: {
      findUnique: async () => ({ id: userId, role: 'USER', lockedAt: null }),
      count: async () => 1,
      update: async (input: unknown) => { calls.locked = input; },
    },
    authSession: {
      updateMany: async (input: unknown) => { calls.revoked = input; return { count: 2 }; },
    },
    auditEvent: {
      findMany: async () => [],
      count: async () => 0,
      create: async (input: unknown) => { calls.audit = input; },
    },
    botCatalogAvailability: {
      findUnique: async () => null,
      update: async (input: unknown) => { calls.availability = input; },
    },
    antivirusSettings: {
      update: async (input: unknown) => { calls.antivirus = input; },
    },
    $queryRaw: async () => [{ overrides: { roles: {}, skills: {}, definitions: {} } }],
    ...txOverrides,
  };
  const prisma = {
    user: {
      findUnique: async (input: { select?: Record<string, unknown> }) => {
        if (input.select && 'githubAccounts' in input.select) {
          return {
            id: userId,
            role: 'USER',
            email: 'target@example.test',
            displayName: 'Target account',
            identityLogin: 'target-login',
            bio: null,
            avatarUrl: null,
            createdAt: new Date('2026-10-01T00:00:00.000Z'),
            updatedAt: new Date('2026-10-02T00:00:00.000Z'),
            lockedAt: null,
            lockedReason: null,
            githubAccounts: [],
            bots: [],
            botDefinitions: [],
            projects: [],
            teams: [],
            tokenWallet: null,
            tokenEntries: [],
            costEntries: [],
            _count: {
              githubAccounts: 0,
              bots: 0,
              botDefinitions: 0,
              projects: 0,
              teams: 0,
              aiAnalyses: 0,
              tokenEntries: 0,
              costEntries: 0,
              taskRuns: 0,
            },
          };
        }
        return { role, lockedAt };
      },
      findFirst: async () => ({
        id: userId,
        displayName: 'Target account',
        email: 'target@example.test',
        identityLogin: null,
      }),
      count: async () => 0,
      findMany: async (input: unknown) => {
        calls.accountList = input;
        return [];
      },
    },
    auditEvent: {
      findMany: async (input: unknown) => {
        calls.activityQuery = input;
        return [{
          id: 'event-1',
          action: 'TASK_RUN_QUEUED',
          targetType: 'TaskRun',
          createdAt: new Date('2026-10-02T12:00:00.000Z'),
        }];
      },
      count: async () => 0,
      create: async (input: unknown) => { calls.audit = input; },
    },
    aiAnalysis: {
      findMany: async (input: unknown) => {
        calls.usageQuery = input;
        return Array.from({ length: 51 }, (_, index) => ({
          id: `analysis-${index}`, kind: 'PROJECT_BRIEF', status: index === 1 ? 'RUNNING' : 'COMPLETED',
          model: 'gpt-6.1-terra', createdAt: new Date('2026-11-10T10:00:00Z'),
          estimatedCostMicros: index === 1 ? null : 123456,
          reservedCostMicros: 500000, inputTokens: 100, cachedTokens: 10, outputTokens: 20,
          project: { name: 'Fixture project' },
        }));
      },
    },
    $transaction: async (callback: (tx: typeof transaction) => Promise<unknown>) =>
      callback(transaction),
  };
  const app = Fastify();
  registerAdminRoutes(app, {
    prisma: prisma as unknown as PrismaClient,
    authenticate: async () => adminId,
    antivirus: { enabled: async () => true, urlsConfigured: false } as unknown as Antivirus,
  });
  return { app, calls };
}

test('AI usage costs are admin-only, account-scoped, paginated and distinguish usage from reservation', async context => {
  const { app, calls } = createTestApp();
  const denied = createTestApp({ role: 'USER' });
  context.after(() => app.close());
  context.after(() => denied.app.close());
  const url = `/api/admin/accounts/${userId}/logs?kind=ai-usage&page=2`;
  const rejected = await denied.app.inject({ method: 'GET', url });
  assert.equal(rejected.statusCode, 403);
  assert.equal(denied.calls.usageQuery, undefined);
  const response = await app.inject({ method: 'GET', url });
  assert.equal(response.statusCode, 200, response.body);
  const result = response.json();
  assert.equal(result.entries.length, 50);
  assert.equal(result.hasMore, true);
  assert.equal(result.entries[0].costUsd, 0.123456);
  assert.equal(result.entries[0].tokens, 124);
  assert.equal(result.entries[0].reservedUsd, 0.5);
  assert.equal(result.entries[0].reservedTokens, 500);
  assert.equal(result.entries[1].costUsd, null);
  assert.equal(result.entries[1].tokens, null);
  assert.ok(!('estimatedCostMicros' in result.entries[0]));
  assert.deepEqual(calls.usageQuery, {
    where: { userId }, skip: 50, take: 51, orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
    select: {
      id: true, kind: true, status: true, model: true, createdAt: true,
      estimatedCostMicros: true, reservedCostMicros: true,
      inputTokens: true, cachedTokens: true, outputTokens: true, project: { select: { name: true } },
    },
  });
});

test('only admins may change antivirus and the change is audited', async context => {
  const denied = createTestApp({ role: 'USER' });
  context.after(() => denied.app.close());
  const unauthorized = await denied.app.inject({ method: 'PATCH', url: '/api/admin/antivirus', payload: { enabled: false } });
  assert.equal(unauthorized.statusCode, 403);
  assert.equal(denied.calls.antivirus, undefined);
  const { app, calls } = createTestApp();
  context.after(() => app.close());
  const response = await app.inject({ method: 'PATCH', url: '/api/admin/antivirus', payload: { enabled: false } });
  assert.equal(response.statusCode, 200);
  assert.deepEqual(calls.antivirus, { where: { id: 'global' }, data: { enabled: false } });
  assert.deepEqual(calls.audit, { data: {
    userId: adminId, action: 'ADMIN_ANTIVIRUS_UPDATED', targetType: 'AntivirusSettings',
    targetId: 'global', details: { enabled: false },
  } });
});

test('admin account routes reject users without the ADMIN role', async (context) => {
  const { app } = createTestApp({ role: 'USER' });
  context.after(() => app.close());

  const response = await app.inject({ method: 'GET', url: '/api/admin/accounts' });

  assert.equal(response.statusCode, 403);
});

test('admin account search filters nick, email, linked GitHub login, status, role and plan', async (context) => {
  const { app, calls } = createTestApp();
  context.after(() => app.close());

  const response = await app.inject({
    method: 'GET',
    url: '/api/admin/accounts?q=patryk&status=locked&role=USER&plan=none',
  });

  assert.equal(response.statusCode, 200, response.body);
  const query = calls.accountList as { where: { AND: Array<Record<string, unknown>> } };
  assert.deepEqual(query.where.AND, [
    {
      OR: [
        { email: { contains: 'patryk', mode: 'insensitive' } },
        { displayName: { contains: 'patryk', mode: 'insensitive' } },
        { identityLogin: { contains: 'patryk', mode: 'insensitive' } },
        { githubAccounts: { some: { login: { contains: 'patryk', mode: 'insensitive' } } } },
      ],
    },
    { lockedAt: { not: null } },
    { role: 'USER' },
    { tokenWallet: { is: null } },
  ]);
});

test('admin account detail filters are combined before pagination', async context => {
  const { app, calls } = createTestApp();
  context.after(() => app.close());
  const response = await app.inject({
    url: '/api/admin/accounts?email=example.test&name=Target&login=github&page=2',
  });
  assert.equal(response.statusCode, 200, response.body);
  const query = calls.accountList as { skip: number; where: { AND: unknown[] } };
  assert.equal(query.skip, 50);
  assert.deepEqual(query.where.AND, [
    { email: { contains: 'example.test', mode: 'insensitive' } },
    { displayName: { contains: 'Target', mode: 'insensitive' } },
    { OR: [
      { identityLogin: { contains: 'github', mode: 'insensitive' } },
      { githubAccounts: { some: { login: { contains: 'github', mode: 'insensitive' } } } },
    ] },
  ]);
});

test('account details include a minimal audit timeline for account history', async (context) => {
  const { app, calls } = createTestApp();
  context.after(() => app.close());

  const response = await app.inject({
    method: 'GET',
    url: `/api/admin/accounts/${userId}`,
  });

  assert.equal(response.statusCode, 200, response.body);
  assert.deepEqual(response.json().activity, {
    events: [{
      id: 'event-1',
      action: 'TASK_RUN_QUEUED',
      targetType: 'TaskRun',
      createdAt: '2026-10-02T12:00:00.000Z',
    }],
    last30Days: 0,
  });
  assert.deepEqual(
    (calls.activityQuery as { select: unknown }).select,
    { id: true, action: true, targetType: true, createdAt: true },
  );
});

test('admin account lock revokes sessions and records the action', async (context) => {
  const { app, calls } = createTestApp();
  context.after(() => app.close());

  const response = await app.inject({
    method: 'PATCH',
    url: `/api/admin/accounts/${userId}/lock`,
    payload: { locked: true, reason: 'Abuse report' },
  });

  assert.equal(response.statusCode, 200, response.body);
  assert.deepEqual(response.json(), { locked: true });
  const revoked = calls.revoked as { where: { userId: string }; data: { revokedAt: Date } };
  assert.equal(revoked.where.userId, userId);
  assert.ok(revoked.data.revokedAt instanceof Date);
  assert.equal((calls.audit as { data: { action: string } }).data.action, 'ADMIN_ACCOUNT_LOCKED');
});

test('admin edits are scoped to the selected account and audited', async (context) => {
  const projectId = `c${'d'.repeat(24)}`;
  const calls: { where?: unknown; update?: unknown; audit?: unknown } = {};
  const { app } = createTestApp({
    txOverrides: {
      project: {
        findFirst: async (input: unknown) => {
          calls.where = input;
          return { id: projectId };
        },
        update: async (input: unknown) => { calls.update = input; },
      },
      auditEvent: {
        create: async (input: unknown) => { calls.audit = input; },
      },
    },
  });
  context.after(() => app.close());

  const response = await app.inject({
    method: 'PATCH',
    url: `/api/admin/accounts/${userId}/resources/project/${projectId}`,
    payload: { name: 'Updated project' },
  });

  assert.equal(response.statusCode, 200);
  assert.deepEqual((calls.where as { where: unknown }).where, {
    id: projectId,
    userId,
    deletedAt: null,
  });
  assert.deepEqual((calls.update as { data: unknown }).data, { name: 'Updated project' });
  assert.equal(
    (calls.audit as { data: { action: string } }).data.action,
    'ADMIN_ACCOUNT_RESOURCE_UPDATED',
  );
});

test('admin can override catalog availability and the change is audited', async (context) => {
  const { app, calls } = createTestApp();
  context.after(() => app.close());

  const response = await app.inject({
    method: 'PATCH',
    url: '/api/admin/bot-availability',
    payload: { kind: 'skill', id: 'unity', available: true },
  });

  assert.equal(response.statusCode, 200);
  assert.deepEqual(response.json(), {
    kind: 'skill',
    id: 'unity',
    available: true,
  });
  const update = calls.availability as { data: { overrides: unknown } };
  assert.deepEqual(update.data.overrides, {
    roles: {},
    skills: { unity: true },
    definitions: {},
  });
  assert.equal(
    (calls.audit as { data: { action: string } }).data.action,
    'ADMIN_BOT_AVAILABILITY_UPDATED',
  );
});

test('admin cannot disable the required QA testing skill', async (context) => {
  const { app } = createTestApp();
  context.after(() => app.close());

  const response = await app.inject({
    method: 'PATCH',
    url: '/api/admin/bot-availability',
    payload: { kind: 'skill', id: 'qa-testing', available: false },
  });

  assert.equal(response.statusCode, 409);
  assert.equal(response.json().message, 'Skill Testowanie QA musi pozostać dostępny.');
});

test('admin can enter the selected account workspace with an audit record', async (context) => {
  const { app, calls } = createTestApp();
  context.after(() => app.close());

  const response = await app.inject({
    method: 'POST',
    url: '/api/admin/act-as',
    payload: { userId },
  });

  assert.equal(response.statusCode, 200, response.body);
  assert.deepEqual(response.json(), {
    user: { id: userId, label: 'Target account' },
  });
  assert.equal((calls.audit as { data: { action: string } }).data.action, 'ADMIN_ACT_AS_STARTED');
});
