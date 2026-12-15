import assert from 'node:assert/strict';
import test from 'node:test';
import { ApiError } from '../http/errors.ts';
import { GitHubRepositoryProvider } from './repository-provider.ts';

const baseSha = 'a'.repeat(40);
const baseTreeSha = 'b'.repeat(40);
const commitSha = 'e'.repeat(40);

test('publishes a bounded commit once and recovers the same commit and PR on retry', async () => {
  let headSha = baseSha;
  let commitMessage = '';
  let parentSha = baseSha;
  let commitPosts = 0;
  let pullPosts = 0;
  let deletedEntry: unknown;
  let pull: Record<string, unknown> | null = null;
  const fetcher: typeof fetch = async (input, init) => {
    const url = new URL(String(input));
    const path = url.pathname.replace('/repos/owner/repo', '');
    const method = init?.method ?? 'GET';
    const body = init?.body ? JSON.parse(String(init.body)) as Record<string, unknown> : {};
    if (path === '/git/ref/heads/ccc/feature') {
      return Response.json({ object: { sha: headSha } });
    }
    if (path === `/git/commits/${baseSha}`) {
      return Response.json({ tree: { sha: baseTreeSha } });
    }
    if (path === `/git/commits/${commitSha}`) {
      return Response.json({
        sha: commitSha, message: commitMessage, parents: [{ sha: parentSha }],
      });
    }
    if (path === '/git/blobs' && method === 'POST') {
      return Response.json({ sha: 'c'.repeat(40) });
    }
    if (path === '/git/trees' && method === 'POST') {
      deletedEntry = (body.tree as Array<Record<string, unknown>>).find(entry => entry.path === 'src/old.ts');
      return Response.json({ sha: 'd'.repeat(40) });
    }
    if (path === '/git/commits' && method === 'POST') {
      commitPosts++;
      commitMessage = String(body.message);
      parentSha = (body.parents as string[])[0]!;
      return Response.json({ sha: commitSha, message: commitMessage, parents: [{ sha: parentSha }] });
    }
    if (path === '/git/refs/heads/ccc/feature' && method === 'PATCH') {
      headSha = String(body.sha);
      return Response.json({ ref: 'refs/heads/ccc/feature', object: { sha: headSha } });
    }
    if (path === '/pulls' && method === 'GET') return Response.json(pull ? [pull] : []);
    if (path === '/pulls' && method === 'POST') {
      pullPosts++;
      pull = {
        number: 7, html_url: 'https://github.com/owner/repo/pull/7',
        head: { ref: 'ccc/feature', sha: headSha }, base: { ref: 'staging' },
      };
      return Response.json(pull, { status: 201 });
    }
    throw new Error(`Unexpected GitHub request: ${method} ${url}`);
  };
  const provider = new GitHubRepositoryProvider('owner/repo', 'fixture-token', fetcher);
  const input = {
    branch: 'ccc/feature',
    baseSha,
    taskRunId: 'run_123',
    title: 'Implement feature',
    changes: [
      { path: 'src/new.ts', status: 'added' as const, executable: false, size: 5, contentBase64: 'aGVsbG8=' },
      { path: 'src/old.ts', status: 'deleted' as const, executable: false, size: 0 },
    ],
  };

  assert.deepEqual(await provider.publishChanges(input), { commitSha });
  assert.deepEqual(await provider.publishChanges(input), { commitSha });
  const pullRequest = {
    branch: 'ccc/feature', baseBranch: 'staging', expectedHeadSha: commitSha,
    title: 'Implement feature', body: 'Reviewed proposal.',
  };
  assert.deepEqual(await provider.ensurePullRequest(pullRequest), {
    number: 7, url: 'https://github.com/owner/repo/pull/7',
  });
  assert.deepEqual(await provider.ensurePullRequest(pullRequest), {
    number: 7, url: 'https://github.com/owner/repo/pull/7',
  });
  assert.equal(commitPosts, 1);
  assert.equal(pullPosts, 1);
  assert.deepEqual(deletedEntry, { path: 'src/old.ts', mode: '100644', type: 'blob', sha: null });
  assert.match(commitMessage, /CCC-TaskRun:run_123/);
});

test('refuses to publish over a branch that changed for another reason', async () => {
  const fetcher: typeof fetch = async input => {
    const url = new URL(String(input));
    if (url.pathname.endsWith('/git/ref/heads/ccc/feature')) {
      return Response.json({ object: { sha: 'f'.repeat(40) } });
    }
    return Response.json({
      sha: 'f'.repeat(40), message: 'unrelated commit', parents: [{ sha: '9'.repeat(40) }],
    });
  };
  const provider = new GitHubRepositoryProvider('owner/repo', 'fixture-token', fetcher);

  await assert.rejects(
    provider.publishChanges({
      branch: 'ccc/feature', baseSha, taskRunId: 'run_123', title: 'Implement feature',
      changes: [{ path: 'src/new.ts', status: 'added', executable: false, size: 5, contentBase64: 'aGVsbG8=' }],
    }),
    (error: unknown) => error instanceof ApiError && error.code === 'RUN_BRANCH_CHANGED',
  );
});
