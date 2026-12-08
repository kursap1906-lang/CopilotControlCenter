import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import test from 'node:test';
import Fastify from 'fastify';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { encryptSecret } from '../security/secrets.ts';
import { registerAdminRoutes } from './routes.ts';

const adminId = `c${'a'.repeat(24)}`;
const accountId = `c${'b'.repeat(24)}`;
const projectId = `c${'d'.repeat(24)}`;

function sourceApp(options: {
  role?: string;
  accountAvailable?: boolean;
  source?: Record<string, unknown> | null;
  activeTasks?: number;
} = {}) {
  const key = randomBytes(32).toString('base64url');
  const token = 'synthetic-source-token-for-route-tests';
  const calls = { sourceReads: 0, projectCreates: 0, repositoryRequests: 0 };
  let savedSource = options.source ?? null;
  const project = {
    id: projectId, name: 'Copilot Control Center', repository: 'owner/repo',
    defaultBranch: 'main',
  };
  const tx = {
    projectTask: { count: async () => options.activeTasks ?? 0 },
    teamExecution: { count: async () => 0 },
    project: {
      create: async () => { calls.projectCreates++; return project; },
      update: async () => project,
    },
    sourceWorkspace: {
      upsert: async ({ create }: { create: { githubAccountId: string } }) => {
        savedSource = {
          githubAccountId: create.githubAccountId,
          projectId,
          project,
        };
        return { githubAccountId: create.githubAccountId };
      },
    },
    auditEvent: { create: async () => ({}) },
  };
  const prisma = {
    user: {
      findUnique: async () => ({ role: options.role ?? 'ADMIN', lockedAt: null }),
    },
    sourceWorkspace: {
      findUnique: async () => {
        calls.sourceReads++;
        return savedSource;
      },
    },
    gitHubAccount: {
      findFirst: async () => options.accountAvailable === false ? null : ({
        id: accountId, userId: adminId, status: 'ACTIVE', tokenExpiresAt: null,
        encryptedAccessToken: encryptSecret(token, key),
      }),
      update: async () => ({}),
    },
    $transaction: async (callback: (tx: unknown) => Promise<unknown>) =>
      callback(tx),
  } as unknown as PrismaClient;
  const app = Fastify();
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) {
      return reply.status(error.statusCode).send({ error: { code: error.code } });
    }
    return reply.send(error);
  });
  registerAdminRoutes(app, {
    prisma,
    authenticate: async () => adminId,
    encryptionKey: () => key,
    fetcher: async (_input, init) => {
      calls.repositoryRequests++;
      assert.equal(new Headers(init?.headers).get('authorization'), `Bearer ${token}`);
      return Response.json({
        id: 123, full_name: 'owner/repo', default_branch: 'main',
        permissions: { push: true },
      });
    },
  });
  return { app, calls };
}

test('Source configuration is admin-only and GET reads only the current admin workspace', async context => {
  const denied = sourceApp({ role: 'USER' });
  const allowed = sourceApp();
  context.after(() => Promise.all([denied.app.close(), allowed.app.close()]));

  const forbidden = await denied.app.inject({ url: '/api/admin/source' });
  assert.equal(forbidden.statusCode, 403);
  assert.equal(denied.calls.sourceReads, 0);

  const response = await allowed.app.inject({ url: '/api/admin/source' });
  assert.equal(response.statusCode, 200);
  assert.deepEqual(response.json(), { source: null });
  assert.equal(allowed.calls.sourceReads, 1);
});

test('Source repository setup verifies account ownership and persists the project', async context => {
  const deniedAccount = sourceApp({ accountAvailable: false });
  const allowed = sourceApp();
  context.after(() => Promise.all([deniedAccount.app.close(), allowed.app.close()]));
  const payload = { githubAccountId: accountId, repository: 'owner/repo' };

  const denied = await deniedAccount.app.inject({
    method: 'PUT', url: '/api/admin/source', payload,
  });
  assert.equal(denied.statusCode, 404);
  assert.equal(deniedAccount.calls.repositoryRequests, 0);

  const saved = await allowed.app.inject({
    method: 'PUT', url: '/api/admin/source', payload,
  });
  assert.equal(saved.statusCode, 200, saved.body);
  assert.deepEqual(saved.json(), {
    source: {
      githubAccountId: accountId,
      project: {
        id: projectId, name: 'Copilot Control Center',
        repository: 'owner/repo', defaultBranch: 'main',
      },
    },
  });
  assert.equal(allowed.calls.repositoryRequests, 1);
  assert.equal(allowed.calls.projectCreates, 1);
});

test('Source repository cannot change while project tasks are active', async context => {
  const existing = {
    githubAccountId: `c${'e'.repeat(24)}`, projectId,
    project: { repository: 'owner/repo' },
  };
  const { app, calls } = sourceApp({ source: existing, activeTasks: 1 });
  context.after(() => app.close());

  const response = await app.inject({
    method: 'PUT',
    url: '/api/admin/source',
    payload: { githubAccountId: accountId, repository: 'owner/repo' },
  });
  assert.equal(response.statusCode, 409);
  assert.equal(response.json().error.code, 'SOURCE_PROJECT_BUSY');
  assert.equal(calls.projectCreates, 0);
});
