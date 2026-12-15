import assert from 'node:assert/strict';
import test from 'node:test';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { SdkCopilotProvider } from './sdk-provider.ts';

const baseSha = 'a'.repeat(40);
const branch = 'ccc/source/task-1/attempt-1';

function fixture(options: { testsPassed?: boolean; outsideScope?: boolean } = {}) {
  const run: Record<string, unknown> = {
    id: 'run_123',
    userId: 'user_1',
    botId: 'bot_1',
    repository: 'owner/repo',
    status: 'AWAITING_REVIEW',
    testsPassed: options.testsPassed ?? true,
    baseSha,
    requestedBranch: branch,
    defaultBranch: 'staging',
    sourceBranch: branch,
    executionPrompt: 'Implement the assigned source task.',
    changes: [
      {
        path: options.outsideScope ? 'src/other.ts' : 'src/feature.ts',
        status: 'added',
        executable: false,
        size: 5,
        contentBase64: 'aGVsbG8=',
      },
      {
        path: '.ccc/reports/task-1.json',
        status: 'added',
        executable: false,
        size: 2,
        contentBase64: 'e30=',
      },
    ],
    createdAt: new Date('2026-01-01T00:00:00.000Z'),
    task: { userId: 'user_1', teamId: 'team_1', botId: 'bot_1', title: 'Implement feature' },
  };
  let fetchCalls = 0;
  const fetcher: typeof fetch = async (input, init) => {
    fetchCalls++;
    const url = new URL(String(input));
    const path = url.pathname.replace('/repos/owner/repo', '');
    const method = init?.method ?? 'GET';
    const body = init?.body ? JSON.parse(String(init.body)) as Record<string, unknown> : {};
    if (path === `/git/ref/heads/${branch}`) return Response.json({ object: { sha: baseSha } });
    if (path === `/git/commits/${baseSha}`) return Response.json({ tree: { sha: 'b'.repeat(40) } });
    if (path === '/git/blobs' && method === 'POST') return Response.json({ sha: 'c'.repeat(40) });
    if (path === '/git/trees' && method === 'POST') return Response.json({ sha: 'd'.repeat(40) });
    if (path === '/git/commits' && method === 'POST') {
      return Response.json({
        sha: 'e'.repeat(40), message: body.message, parents: [{ sha: baseSha }],
      });
    }
    if (path === `/git/refs/heads/${branch}` && method === 'PATCH') {
      return Response.json({ ref: `refs/heads/${branch}`, object: { sha: String(body.sha) } });
    }
    if (path === '/pulls' && method === 'GET') return Response.json([]);
    if (path === '/pulls' && method === 'POST') {
      return Response.json({
        number: 7,
        html_url: 'https://github.com/owner/repo/pull/7',
        head: { ref: branch, sha: 'e'.repeat(40) },
        base: { ref: 'staging' },
      }, { status: 201 });
    }
    throw new Error(`Unexpected GitHub request: ${method} ${url}`);
  };
  const transaction = {
    taskRun: {
      updateMany: async ({ data }: { data: Record<string, unknown> }) => {
        Object.assign(run, data);
        return { count: 1 };
      },
      findUniqueOrThrow: async () => run,
    },
    auditEvent: { create: async () => ({ id: 'audit_1' }) },
  };
  const prisma = {
    taskRun: { findUnique: async () => run },
    $transaction: async <T>(callback: (tx: typeof transaction) => Promise<T>) => callback(transaction),
  } as unknown as PrismaClient;
  return { provider: new SdkCopilotProvider(prisma, true, fetcher), run, getFetchCalls: () => fetchCalls };
}

const request = {
  taskId: 'run_123',
  userId: 'user_1',
  teamId: 'team_1',
  botId: 'bot_1',
  accessToken: 'fixture-token',
  repository: 'owner/repo',
  branch,
  baseBranch: 'staging',
  fileScopes: ['src/feature.ts'],
  reportPath: '.ccc/reports/task-1.json',
};

test('publishes a tested, in-scope SDK proposal as a PR without completing the owner-gated task', async () => {
  const { provider, run } = fixture();

  const task = await provider.publishTaskProposal(request);

  assert.equal(task.state, 'completed');
  assert.equal(task.html_url, 'https://github.com/owner/repo/pull/7');
  assert.equal(run.status, 'PR_OPENED');
  assert.equal(run.pushedCommitSha, 'e'.repeat(40));
  assert.equal(run.pullRequestUrl, task.html_url);
});

test('does not publish untested or out-of-scope proposal files', async t => {
  await t.test('rejects tests that are not confirmed successful', async () => {
    const { provider, getFetchCalls, run } = fixture({ testsPassed: false });
    await assert.rejects(
      provider.publishTaskProposal(request),
      (error: unknown) => error instanceof ApiError && error.code === 'SDK_PROPOSAL_TESTS_REQUIRED',
    );
    assert.equal(getFetchCalls(), 0);
    assert.equal(run.status, 'AWAITING_REVIEW');
  });
  await t.test('rejects files outside the assigned scope', async () => {
    const { provider, getFetchCalls, run } = fixture({ outsideScope: true });
    await assert.rejects(
      provider.publishTaskProposal(request),
      (error: unknown) => error instanceof ApiError && error.code === 'SDK_PROPOSAL_SCOPE_CONFLICT',
    );
    assert.equal(getFetchCalls(), 0);
    assert.equal(run.status, 'AWAITING_REVIEW');
  });
});
