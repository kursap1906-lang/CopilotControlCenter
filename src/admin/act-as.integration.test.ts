import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createApp } from '../app.ts';
import { parseConfig } from '../config.ts';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { hashToken } from '../security/secrets.ts';

const adminId = `c${'b'.repeat(24)}`;
const targetId = `c${'a'.repeat(24)}`;
const sessionToken = 'admin-session-token';

function createTestApp(role: 'ADMIN' | 'USER') {
  const reads: string[] = [];
  const writes: string[] = [];
  const audit: Record<string, unknown>[] = [];
  const prisma = {
    user: {
      findUnique: async () => ({ role, lockedAt: null }),
      findFirst: async () => ({ id: targetId }),
    },
    authSession: {
      findFirst: async () => ({
        id: 'session-id',
        userId: adminId,
        csrfTokenHash: hashToken('csrf-token'),
      }),
    },
    workSchedule: {
      findUnique: async ({ where }: { where: { userId: string } }) => {
        reads.push(where.userId);
        return null;
      },
      upsert: async ({ where, create }: {
        where: { userId: string };
        create: Record<string, unknown>;
      }) => {
        writes.push(where.userId);
        return {
          ...create,
          enabled: false,
          timezone: 'UTC',
          windows: [],
          exceptions: [],
          allTeams: true,
          teamIds: [],
        };
      },
    },
    auditEvent: {
      create: async ({ data }: { data: Record<string, unknown> }) => {
        audit.push(data);
        return data;
      },
    },
    $disconnect: async () => undefined,
  } as unknown as PrismaClient;
  const config = parseConfig({
    NODE_ENV: 'test',
    DATABASE_URL: 'postgresql://127.0.0.1:5432/control_center_test',
    APP_ORIGIN: 'http://127.0.0.1:4173',
    PUBLIC_API_URL: 'http://127.0.0.1:3000',
    APP_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString('base64url'),
  });
  return {
    app: createApp({ prisma, config }),
    reads,
    writes,
    audit,
  };
}

test('admin act-as scopes existing workspace routes to the selected account', async (context) => {
  const { app, reads } = createTestApp('ADMIN');
  context.after(() => app.close());

  const response = await app.inject({
    method: 'GET',
    url: '/api/schedule',
    headers: {
      authorization: `Bearer ${sessionToken}`,
      'x-admin-act-as': targetId,
    },
  });

  assert.equal(response.statusCode, 200, response.body);
  assert.deepEqual(reads, [targetId]);
});

test('admin schedule changes apply to the selected account and are audited', async (context) => {
  const { app, writes, audit } = createTestApp('ADMIN');
  context.after(() => app.close());

  const response = await app.inject({
    method: 'POST',
    url: '/api/schedule',
    headers: {
      authorization: `Bearer ${sessionToken}`,
      'x-csrf-token': 'csrf-token',
      'x-admin-act-as': targetId,
    },
    payload: {
      enabled: false,
      timezone: 'UTC',
      windows: [],
      allTeams: true,
      teamIds: [],
    },
  });

  assert.equal(response.statusCode, 200, response.body);
  assert.deepEqual(writes, [targetId]);
  assert.equal(audit[0]?.userId, adminId);
  assert.equal(audit[0]?.targetId, targetId);
  assert.equal(audit[0]?.action, 'ADMIN_ACT_AS_MUTATION_REQUESTED');
});

test('non-admin users cannot act as another account', async (context) => {
  const { app, reads } = createTestApp('USER');
  context.after(() => app.close());

  const response = await app.inject({
    method: 'GET',
    url: '/api/schedule',
    headers: {
      authorization: `Bearer ${sessionToken}`,
      'x-admin-act-as': targetId,
    },
  });

  assert.equal(response.statusCode, 403, response.body);
  assert.deepEqual(reads, []);
});
