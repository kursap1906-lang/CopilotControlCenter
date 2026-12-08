import assert from 'node:assert/strict';
import test from 'node:test';
import {
  executeConfiguredServiceAdapter,
  executeServiceAdapter,
  parseServiceAdapterConfig,
  serviceAdapterConfigSchemas,
  serviceAdapterProviders,
  ServiceAdapterError,
  testServiceAdapter,
  type ServiceAdapterFetcher,
} from './service-adapters.ts';

const configs = {
  redis: { host: 'redis.example.com', port: 6380, password: 'redis-secret', tls: true as const },
  storage: {
    endpoint: 'https://s3.example.com',
    bucket: 'artifacts-bucket',
    region: 'us-east-1',
    accessKeyId: 'access-secret',
    secretAccessKey: 'secret-secret',
    prefix: 'bot/',
  },
  figma: { accessToken: 'figma-secret', fileKey: 'file-key-123' },
  context7: { apiKey: 'context-secret', libraryId: '/vercel/next.js' },
  githubmcp: { token: 'github-secret', owner: 'octocat', repo: 'hello-world' },
  sentry: { authToken: 'sentry-secret', organization: 'example-org', project: 'web-app' },
  cloudflare: { apiToken: 'cloudflare-secret', accountId: '1234567890abcdef1234567890abcdef' },
};

function jsonResponse(body: unknown, status = 200): Response {
  return Response.json(body, { status });
}

function mockFetcher(): ServiceAdapterFetcher {
  const fetcher = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = new URL(input instanceof Request ? input.url : input.toString());
    const method = init?.method ?? 'GET';
    if (url.hostname === 's3.example.com') {
      return method === 'HEAD'
        ? new Response(null, { status: 200 })
        : new Response('<ListBucketResult><IsTruncated>false</IsTruncated><Contents><Key>bot/design.glb</Key><Size>42</Size></Contents></ListBucketResult>');
    }
    if (url.pathname.endsWith('/meta')) return jsonResponse({ name: 'Design' });
    if (url.hostname === 'api.figma.com') {
      return jsonResponse({
        name: 'Design', lastModified: '2026-10-29T00:00:00Z', version: 'v1',
        document: { children: [{ name: 'Page 1' }] },
      });
    }
    if (url.hostname === 'context7.com') return new Response('Read-only library docs');
    if (url.pathname === '/repos/octocat/hello-world') return jsonResponse({ full_name: 'octocat/hello-world' });
    if (url.pathname === '/search/code') {
      return jsonResponse({ total_count: 1, items: [{ path: 'src/index.ts', html_url: 'https://github.com/octocat/hello-world/blob/main/src/index.ts' }] });
    }
    if (url.pathname.endsWith('/contents/src/index.ts')) {
      return jsonResponse({
        path: 'src/index.ts', encoding: 'base64',
        content: Buffer.from('export const ok = true;').toString('base64'), size: 23,
      });
    }
    if (url.pathname === '/api/0/projects/example-org/web-app/') return jsonResponse({ slug: 'web-app' });
    if (url.pathname.includes('/organizations/example-org/issues/')) return jsonResponse([{
      id: '12', title: 'TypeError', culprit: 'src/app.ts', level: 'error',
      permalink: 'https://sentry.io/issues/12', firstSeen: '2026-10-28T00:00:00Z',
      lastSeen: '2026-10-29T00:00:00Z',
    }]);
    if (url.pathname === '/client/v4/accounts/1234567890abcdef1234567890abcdef') {
      return jsonResponse({ success: true, result: { id: '1234567890abcdef1234567890abcdef' } });
    }
    if (url.pathname === '/client/v4/zones') {
      return jsonResponse({ success: true, result: [{ id: 'zone-1', name: 'example.com', status: 'active' }] });
    }
    return jsonResponse({ error: 'unexpected request' }, 404);
  }) as ServiceAdapterFetcher;
  fetcher.redisPing = async () => {};
  return fetcher;
}

test('exports exactly the seven strict provider schemas and rejects unsafe configuration', () => {
  assert.deepEqual(serviceAdapterProviders, [
    'redis', 'storage', 'figma', 'context7', 'githubmcp', 'sentry', 'cloudflare',
  ]);
  for (const provider of serviceAdapterProviders) {
    assert.equal(serviceAdapterConfigSchemas[provider].safeParse(configs[provider]).success, true, provider);
    assert.throws(() => parseServiceAdapterConfig(provider, { ...configs[provider], extra: 'unexpected' }));
  }
  assert.equal(serviceAdapterConfigSchemas.redis.safeParse({
    ...configs.redis, host: '127.0.0.1',
  }).success, false);
  assert.equal(serviceAdapterConfigSchemas.storage.safeParse({
    ...configs.storage, endpoint: 'http://s3.example.com',
  }).success, false);
  assert.equal(serviceAdapterConfigSchemas.storage.safeParse({
    ...configs.storage, endpoint: 'https://user:pass@s3.example.com',
  }).success, false);
  assert.equal(serviceAdapterConfigSchemas.storage.safeParse({
    ...configs.storage, endpoint: 'https://[::1]',
  }).success, false);
});

test('every provider performs a real read-only connection test and returns no configuration', async () => {
  const fetcher = mockFetcher();
  for (const provider of serviceAdapterProviders) {
    const result = await testServiceAdapter(provider, configs[provider], fetcher);
    assert.deepEqual(result, { ok: true, provider, message: 'Connection verified.' });
    assert.equal(JSON.stringify(result).includes('secret'), false);
  }
});

test('least-privilege bot operations return bounded shapes and do not expose credentials', async () => {
  const fetcher = mockFetcher();
  const results = await Promise.all([
    executeServiceAdapter('redis', configs.redis, 'ping', {}, fetcher),
    executeServiceAdapter('storage', configs.storage, 'list_prefix', { maxKeys: 5 }, fetcher),
    executeServiceAdapter('figma', configs.figma, 'get_file', {}, fetcher),
    executeServiceAdapter('context7', configs.context7, 'query_docs', { query: 'routing' }, fetcher),
    executeServiceAdapter('githubmcp', configs.githubmcp, 'search_repository', { query: 'router' }, fetcher),
    executeServiceAdapter('githubmcp', configs.githubmcp, 'read_file', { path: 'src/index.ts' }, fetcher),
    executeServiceAdapter('sentry', configs.sentry, 'list_issues', { limit: 5 }, fetcher),
    executeServiceAdapter('cloudflare', configs.cloudflare, 'list_zones', { limit: 5 }, fetcher),
  ]);
  const configuredResult = await executeConfiguredServiceAdapter(
    'githubmcp', configs.githubmcp, 'read_file', { path: 'src/index.ts' }, fetcher,
  );
  assert.deepEqual(results[0], { status: 'PONG' });
  assert.deepEqual(results[1], { objects: [{ key: 'bot/design.glb', size: 42 }], truncated: false });
  assert.deepEqual(results[2], {
    file: { key: 'file-key-123', name: 'Design', lastModified: '2026-10-29T00:00:00Z', version: 'v1', pages: ['Page 1'] },
  });
  assert.deepEqual(results[3], { libraryId: '/vercel/next.js', query: 'routing', content: 'Read-only library docs' });
  assert.deepEqual(results[4], {
    totalCount: 1, items: [{ path: 'src/index.ts', url: 'https://github.com/octocat/hello-world/blob/main/src/index.ts' }],
  });
  assert.deepEqual(results[5], { path: 'src/index.ts', content: 'export const ok = true;', truncated: false });
  assert.deepEqual(configuredResult, results[5]);
  assert.equal((results[6] as { issues: unknown[] }).issues.length, 1);
  assert.deepEqual(results[7], { zones: [{ id: 'zone-1', name: 'example.com', status: 'active' }] });
  const serialized = JSON.stringify(results);
  for (const secret of ['redis-secret', 'access-secret', 'secret-secret', 'figma-secret', 'context-secret', 'github-secret', 'sentry-secret', 'cloudflare-secret']) {
    assert.equal(serialized.includes(secret), false);
  }
});

test('S3 uses SigV4, fixed APIs use no redirects and failures stay credential-free', async () => {
  const requests: Array<{ url: string; init?: RequestInit }> = [];
  const fetcher = (async (input: string | URL | Request, init?: RequestInit) => {
    requests.push({ url: String(input), init });
    if (new URL(String(input)).hostname === 's3.example.com') return new Response(null, { status: 200 });
    return jsonResponse({ full_name: 'octocat/hello-world' });
  }) as ServiceAdapterFetcher;
  await testServiceAdapter('storage', configs.storage, fetcher);
  const signed = requests[0]!;
  assert.match(signed.init?.headers instanceof Headers
    ? signed.init.headers.get('authorization') ?? ''
    : (signed.init?.headers as Record<string, string>).authorization ?? '', /^AWS4-HMAC-SHA256 Credential=access-secret\//);
  assert.equal(signed.init?.redirect, 'error');
  assert.ok(signed.init?.signal);

  const failingFetcher = (async () => new Response('cloudflare-secret details', { status: 403 })) as ServiceAdapterFetcher;
  await assert.rejects(
    executeServiceAdapter('githubmcp', configs.githubmcp, 'search_repository', { query: 'x' }, failingFetcher),
    (error: unknown) => error instanceof ServiceAdapterError &&
      !error.message.includes('github-secret') && !error.message.includes('cloudflare-secret'),
  );
  await assert.rejects(
    executeServiceAdapter('redis', configs.redis, 'write', {}, fetcher),
    ServiceAdapterError,
  );
  await assert.rejects(
    executeServiceAdapter('storage', configs.storage, 'list_prefix', { prefix: 'other/' }, fetcher),
    ServiceAdapterError,
  );
});
