import assert from 'node:assert/strict';
import test from 'node:test';
import Fastify, {
  type FastifyInstance,
  type FastifyReply,
  type FastifyRequest,
} from 'fastify';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { VirusTotalScanner, extractUrls, requireCleanCommunityScan } from './community-link-scanner.ts';
import type { Antivirus } from '../security/antivirus.ts';
import {
  contentMatchesType, registerCommunityProjectRoutes,
  communityPublicationPolicy, PUBLICATION_KINDS, LISTING_TYPES, SECTION_KEYS,
} from './community-projects.ts';

function registerErrorHandler(app: FastifyInstance): void {
  app.setErrorHandler((error: Error & { validation?: unknown }, _request: FastifyRequest, reply: FastifyReply) => {
    if (error instanceof ApiError) {
      return reply.status(error.statusCode).send({ error: { code: error.code, message: error.message } });
    }
    return reply.status(500).send({ error: { code: 'INTERNAL', message: error.message } });
  });
}

const owner = { id: 'user-1', displayName: 'Ola', identityLogin: 'ola', avatarUrl: null, role: 'ADMIN' };

test('community media is scanned before persistence and again before download', async () => {
  const app = Fastify();
  registerErrorHandler(app);
  let blocked = true;
  let saved = 0;
  const bytes = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3]);
  const antivirus = {
    scanFile: async (content: Uint8Array) => {
      assert.deepEqual(Buffer.from(content), bytes);
      if (blocked) throw new ApiError(422, 'ANTIVIRUS_MALICIOUS', 'Zagrożenie');
    },
  } as unknown as Antivirus;
  const prisma = {
    communityMedia: {
      count: async () => 0,
      create: async () => { saved += 1; return { id: 'file-1' }; },
      findUnique: async () => ({ filename: 'file.png', mimeType: 'image/png', content: bytes, sha256: 'a'.repeat(64) }),
    },
  } as unknown as PrismaClient;
  registerCommunityProjectRoutes(app, { prisma, authenticate: async () => 'user-1', scanner: new VirusTotalScanner({}), antivirus });
  const upload = () => app.inject({ method: 'POST', url: '/api/community/media', payload: {
    filename: 'file.png', mimeType: 'image/png', contentBase64: bytes.toString('base64'),
  } });
  assert.equal((await upload()).statusCode, 422);
  assert.equal(saved, 0);
  blocked = false;
  assert.equal((await upload()).statusCode, 200);
  assert.equal(saved, 1);
  blocked = true;
  assert.equal((await app.inject({ method: 'GET', url: '/api/community/media/file-1' })).statusCode, 422);
  blocked = false;
  assert.equal((await app.inject({ method: 'GET', url: '/api/community/media/file-1' })).statusCode, 200);
  await app.close();
});

function fakePrisma(state: {
  saved?: unknown; mediaUpdate?: unknown; projectOwner?: string;
  publishedIds?: string[]; publicationQuery?: unknown;
} = {}) {
  const publicationApi = {
    findUnique: async () => null,
    findMany: async (query: unknown) => {
      state.publicationQuery = query;
      return (state.publishedIds ?? []).map(projectId => ({ projectId }));
    },
    upsert: async (input: { create: Record<string, unknown> }) => {
      state.saved = input;
      return {
        id: 'publication-1',
        ...input.create,
        createdAt: new Date('2026-11-05T10:00:00Z'),
        updatedAt: new Date('2026-11-05T10:00:00Z'),
        owner,
        project: { name: 'Space Miner' },
      };
    },
  };
  const mediaApi = {
    findMany: async (query: { where: { id: { in: string[] }; ownerId: string } }) =>
      query.where.id.in.filter(id => id === 'media-1').map(id => ({
        id,
        filename: 'cover.png',
        mimeType: 'image/png',
        sha256: 'a'.repeat(64),
        content: new Uint8Array([1, 2, 3]),
      })),
    updateMany: async (input: unknown) => {
      state.mediaUpdate = input;
    },
  };
  return {
    project: {
      findFirst: async (query: { where: { id: string; userId: string } }) =>
        query.where.userId === (state.projectOwner ?? 'user-1') && query.where.id === 'project-1'
          ? { id: 'project-1', name: 'Space Miner', description: 'Gra', repository: 'ola/space-miner', projectType: 'GAME' }
          : null,
    },
    team: {
      findMany: async () => [{
        name: 'Core',
        roadmap: [{ id: 'mvp', title: 'MVP', description: 'Pierwsza wersja', dueDate: null, status: 'APPROVED' }],
        bots: [{ bot: { name: 'Coder' } }],
      }],
    },
    projectTask: { findMany: async () => [{ status: 'COMPLETED' }, { status: 'TODO' }] },
    taskRun: {
      findMany: async () => [{
        status: 'PR_OPENED',
        summary: 'Dodano sterowanie',
        pullRequestUrl: 'https://github.com/ola/space-miner/pull/1',
        testsPassed: true,
        stack: 'Flutter',
        finishedAt: new Date('2026-11-01T10:00:00Z'),
        createdAt: new Date('2026-11-01T09:00:00Z'),
        bot: { name: 'Coder' },
        task: { title: 'Sterowanie' },
      }],
    },
    communityProjectPublication: publicationApi,
    communityMedia: mediaApi,
    $transaction: async (callback: (tx: unknown) => Promise<unknown>) =>
      callback({ communityProjectPublication: publicationApi, communityMedia: mediaApi }),
  } as unknown as PrismaClient;
}

function publicationBody(overrides: Record<string, unknown> = {}) {
  return {
    projectId: 'project-1',
    title: 'Space Miner',
    summary: 'Kosmiczna gra',
    kind: 'OPEN_SOURCE',
    listingType: 'SHOWCASE',
    document: {
      version: 1,
      canvasWidth: 1000,
      canvasHeight: 600,
      blocks: [
        {
          id: 'text-1', type: 'text', x: 0, y: 0, width: 1000, height: 200,
          spans: [
            { text: 'Zagraj teraz ', bold: true, color: '#ff0000' },
            { text: 'tutaj', link: 'https://example.com/play' },
            { text: ' albo zobacz https://example.org/info.' },
          ],
        },
        { id: 'image-1', type: 'image', x: 100, y: 220, width: 400, height: 300, mediaId: 'media-1' },
      ],
    },
    sections: { repository: true, roadmap: true, history: true, demo: true },
    demo: { url: 'https://files.example.net/demo.zip', platform: 'Windows' },
    ...overrides,
  };
}

function scannerReturning(maliciousUrl?: string) {
  const calls: string[] = [];
  const fetcher = (async (input: string | URL) => {
    const url = String(input);
    calls.push(url);
    const encoded = url.split('/urls/')[1];
    const target = encoded ? Buffer.from(encoded, 'base64url').toString() : '';
    const malicious = maliciousUrl && target === maliciousUrl ? 3 : 0;
    return new Response(JSON.stringify({
      data: { attributes: { last_analysis_stats: { malicious, suspicious: 0, harmless: 60, undetected: 10 } } },
    }), { status: 200 });
  }) as typeof fetch;
  return { scanner: new VirusTotalScanner({ apiKey: 'key', fetcher, delay: async () => {} }), calls };
}

test('published project IDs include all own publications, independently of the 100-item feed', async () => {
  const app = Fastify();
  const state: { publishedIds: string[]; publicationQuery?: unknown } = {
    publishedIds: Array.from({ length: 130 }, (_, index) => `project-${index}`),
  };
  registerCommunityProjectRoutes(app, {
    prisma: fakePrisma(state),
    authenticate: async () => 'user-1',
    scanner: new VirusTotalScanner({}),
  });
  const response = await app.inject({ method: 'GET', url: '/api/community/projects/published-ids' });
  assert.equal(response.statusCode, 200);
  assert.deepEqual(response.json().projectIds, state.publishedIds);
  assert.deepEqual(state.publicationQuery, { where: { ownerId: 'user-1' }, select: { projectId: true } });
  await app.close();
});

test('publishing scans every link and file, snapshots enabled sections and attaches media', async () => {
  const app = Fastify();
  registerErrorHandler(app);
  const state: { saved?: { create: Record<string, unknown> }; mediaUpdate?: unknown } = {};
  const { scanner, calls } = scannerReturning();
  registerCommunityProjectRoutes(app, {
    prisma: fakePrisma(state),
    authenticate: async () => 'user-1',
    scanner,
  });
  const response = await app.inject({
    method: 'POST', url: '/api/community/projects',
    payload: publicationBody({ sections: { repository: true, roadmap: true, history: true, changelog: true, demo: true } }),
  });
  assert.equal(response.statusCode, 200, response.body);
  const body = response.json();
  assert.equal(body.publication.scanStatus, 'CLEAN');
  assert.equal(body.publication.owner.isAdmin, true);
  const scanned = body.scan.results.map((result: { target: string }) => result.target);
  assert.deepEqual(scanned.sort(), [
    'cover.png',
    'https://example.com/play',
    'https://example.org/info',
    'https://files.example.net/demo.zip',
    'https://github.com/ola/space-miner',
    'https://github.com/ola/space-miner/pull/1',
  ]);
  assert.ok(calls.some(call => call.endsWith(`/files/${'a'.repeat(64)}`)));
  const snapshot = state.saved!.create.snapshot as Record<string, unknown>;
  assert.deepEqual(Object.keys(snapshot).sort(), ['changelog', 'history', 'repository', 'roadmap']);
  assert.deepEqual(state.mediaUpdate, { where: { id: { in: ['media-1'] }, ownerId: 'user-1' }, data: { publicationId: 'publication-1' } });
  await app.close();
});

test('publication with enforcement disabled is unverified and performs no scans', async () => {
  const app = Fastify();
  registerErrorHandler(app);
  const state: { saved?: { create: Record<string, unknown> } } = {};
  const { scanner, calls } = scannerReturning();
  const antivirus = {
    scanTargets: async () => ({ status: 'UNVERIFIED', results: [] }),
  } as unknown as Antivirus;
  registerCommunityProjectRoutes(app, {
    prisma: fakePrisma(state), authenticate: async () => 'user-1', scanner, antivirus,
  });
  const response = await app.inject({ method: 'POST', url: '/api/community/projects', payload: publicationBody() });
  assert.equal(response.statusCode, 200, response.body);
  assert.equal(response.json().publication.scanStatus, 'UNVERIFIED');
  assert.deepEqual(response.json().scan, { status: 'UNVERIFIED', results: [] });
  assert.equal(calls.length, 0);
  await app.close();
});

test('publishing is blocked when VirusTotal reports a malicious link', async () => {
  const app = Fastify();
  registerErrorHandler(app);
  const state: { saved?: unknown } = {};
  registerCommunityProjectRoutes(app, {
    prisma: fakePrisma(state),
    authenticate: async () => 'user-1',
    scanner: scannerReturning('https://files.example.net/demo.zip').scanner,
  });
  const response = await app.inject({ method: 'POST', url: '/api/community/projects', payload: publicationBody() });
  assert.equal(response.statusCode, 422);
  assert.equal(response.json().error.code, 'COMMUNITY_LINK_MALICIOUS');
  assert.match(response.json().error.message, /demo\.zip/);
  assert.equal(state.saved, undefined);
  await app.close();
});

test('publishing with links and no scanner key is blocked without saving', async () => {
  const app = Fastify();
  registerErrorHandler(app);
  registerCommunityProjectRoutes(app, {
    prisma: fakePrisma(),
    authenticate: async () => 'user-1',
    scanner: new VirusTotalScanner({ fetcher: (async () => { throw new Error('no network'); }) as typeof fetch }),
  });
  const response = await app.inject({ method: 'POST', url: '/api/community/projects', payload: publicationBody() });
  assert.equal(response.statusCode, 503, response.body);
  assert.equal(response.json().error.code, 'COMMUNITY_SCAN_UNAVAILABLE');
  await app.close();
});

test('publishing rejects foreign projects, foreign media and invalid combinations', async () => {
  const app = Fastify();
  registerErrorHandler(app);
  registerCommunityProjectRoutes(app, {
    prisma: fakePrisma({ projectOwner: 'someone-else' }),
    authenticate: async () => 'user-1',
    scanner: scannerReturning().scanner,
  });
  const foreign = await app.inject({ method: 'POST', url: '/api/community/projects', payload: publicationBody() });
  assert.equal(foreign.statusCode, 404);
  await app.close();

  const second = Fastify();
  registerErrorHandler(second);
  registerCommunityProjectRoutes(second, {
    prisma: fakePrisma(),
    authenticate: async () => 'user-1',
    scanner: scannerReturning().scanner,
  });
  const body = publicationBody();
  (body.document.blocks[1] as { mediaId: string }).mediaId = 'media-of-other-user';
  const foreignMedia = await second.inject({ method: 'POST', url: '/api/community/projects', payload: body });
  assert.equal(foreignMedia.statusCode, 400);
  assert.equal(foreignMedia.json().error.code, 'COMMUNITY_MEDIA_NOT_FOUND');

  const repositoryForAd = await second.inject({
    method: 'POST', url: '/api/community/projects', payload: publicationBody({ kind: 'ANNOUNCEMENT' }),
  });
  assert.equal(repositoryForAd.statusCode, 400);

  const investorWithoutDocs = await second.inject({
    method: 'POST', url: '/api/community/projects', payload: publicationBody({ listingType: 'INVESTOR_SEARCH' }),
  });
  assert.equal(investorWithoutDocs.statusCode, 400);

  const scriptLink = publicationBody();
  (scriptLink.document.blocks[0] as { spans: Array<Record<string, unknown>> }).spans[1].link = 'javascript:alert(1)';
  const unsafe = await second.inject({ method: 'POST', url: '/api/community/projects', payload: scriptLink });
  assert.equal(unsafe.statusCode, 400);
  await second.close();
});

test('media uploads validate signatures and are served with safe headers', async () => {
  const app = Fastify();
  registerErrorHandler(app);
  let created: { content: Buffer; mimeType: string } | undefined;
  const prisma = {
    communityMedia: {
      count: async () => 0,
      create: async (input: { data: { content: Buffer; mimeType: string; filename: string } }) => {
        created = input.data;
        return { id: 'media-9', filename: input.data.filename, mimeType: input.data.mimeType, sizeBytes: input.data.content.byteLength };
      },
      findUnique: async () => ({ filename: 'a"b.pdf', mimeType: 'application/pdf', content: created!.content, sha256: 'f'.repeat(64) }),
    },
  } as unknown as PrismaClient;
  registerCommunityProjectRoutes(app, { prisma, authenticate: async () => 'user-1', scanner: scannerReturning().scanner });

  const mismatch = await app.inject({
    method: 'POST',
    url: '/api/community/media',
    payload: { filename: 'x.png', mimeType: 'image/png', contentBase64: Buffer.from('<svg onload=alert(1)>').toString('base64') },
  });
  assert.equal(mismatch.statusCode, 415);

  const pdf = Buffer.from('%PDF-1.7 test');
  const upload = await app.inject({
    method: 'POST',
    url: '/api/community/media',
    payload: { filename: 'plan.pdf', mimeType: 'application/pdf', contentBase64: pdf.toString('base64') },
  });
  assert.equal(upload.statusCode, 200, upload.body);
  assert.equal(upload.json().media.id, 'media-9');

  const served = await app.inject({ method: 'GET', url: '/api/community/media/media-9' });
  assert.equal(served.statusCode, 200);
  assert.equal(served.headers['content-type'], 'application/pdf');
  assert.equal(served.headers['x-content-type-options'], 'nosniff');
  assert.match(String(served.headers['content-disposition']), /^attachment; filename="a_b\.pdf"$/);
  assert.match(String(served.headers['content-security-policy']), /sandbox/);
  await app.close();
});

test('scanner helpers detect file types and extract urls', () => {
  assert.ok(contentMatchesType(new Uint8Array([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]), 'image/gif'));
  assert.ok(!contentMatchesType(new Uint8Array([0x00, 0x01]), 'image/png'));
  assert.deepEqual(extractUrls('Zobacz https://a.example/x), oraz http://b.example.'), ['https://a.example/x', 'http://b.example']);
});

test('scanner backs off all targets after a rate limit', async () => {
  const requests: Array<{ url: string; method: string }> = [];
  const scanner = new VirusTotalScanner({
    apiKey: 'key',
    delay: async () => {},
    fetcher: (async (input: string | URL, init?: RequestInit) => {
      const url = String(input);
      requests.push({ url, method: init?.method ?? 'GET' });
      if (url.includes('/urls/') && url.endsWith(Buffer.from('https://limited.example/').toString('base64url'))) {
        return new Response('{}', { status: 429 });
      }
      if (url.includes('/urls/')) return new Response('{}', { status: 404 });
      if (url.endsWith('/urls')) return new Response(JSON.stringify({ data: { id: 'analysis-1' } }), { status: 200 });
      return new Response(JSON.stringify({
        data: { attributes: { status: 'completed', stats: { malicious: 0, suspicious: 1, harmless: 50 } } },
      }), { status: 200 });
    }) as typeof fetch,
  });
  const results = await scanner.scanAll([
    { kind: 'url', target: 'https://limited.example/', source: 'test' },
    { kind: 'url', target: 'https://new.example/', source: 'test' },
  ]);
  assert.equal(results[0].verdict, 'UNVERIFIED');
  assert.match(results[0].reason ?? '', /limit/);
  assert.equal(results[1].verdict, 'UNVERIFIED');
  assert.equal(requests.length, 1);
});

test('publication kind/type matrix and every required/forbidden section are enforced by the API', async () => {
  const app = Fastify();
  registerErrorHandler(app);
  const scanner = scannerReturning().scanner;
  registerCommunityProjectRoutes(app, { prisma: fakePrisma(), authenticate: async () => 'user-1', scanner });
  for (const kind of PUBLICATION_KINDS) {
    for (const listingType of LISTING_TYPES) {
      const policy = communityPublicationPolicy(kind, listingType);
      const sections = Object.fromEntries([...policy.required].map(key => [key, true]));
      const input = publicationBody({
        kind, listingType, sections,
        documents: sections.documents ? [{ title: 'Pitch deck', category: 'PITCH_DECK', url: 'https://example.com/pitch.pdf' }] : [],
        demo: sections.demo ? { url: 'https://files.example.net/demo.zip' } : null,
        contact: sections.contact ? { email: 'hello@example.com' } : null,
      });
      const valid = await app.inject({ method: 'POST', url: '/api/community/projects', payload: input });
      if (!policy.listingTypes.includes(listingType)) {
        assert.equal(valid.statusCode, 400, `${kind}/${listingType} must be rejected`);
        continue;
      }
      assert.equal(valid.statusCode, 200, `${kind}/${listingType}: ${valid.body}`);
      for (const key of policy.required) {
        const missing = await app.inject({
          method: 'POST', url: '/api/community/projects', payload: { ...input, sections: { ...sections, [key]: false } },
        });
        assert.equal(missing.statusCode, 400, `required: ${kind}/${listingType}/${key}`);
      }
      for (const key of SECTION_KEYS.filter(key => !policy.sections.has(key))) {
        const forbidden = await app.inject({
          method: 'POST', url: '/api/community/projects', payload: { ...input, sections: { ...sections, [key]: true } },
        });
        assert.equal(forbidden.statusCode, 400, `forbidden: ${kind}/${listingType}/${key}`);
      }
    }
  }
  await app.close();
});

test('enabled sections require content and disabled sections reject hidden content', async () => {
  const app = Fastify();
  registerErrorHandler(app);
  registerCommunityProjectRoutes(app, {
    prisma: fakePrisma(), authenticate: async () => 'user-1', scanner: scannerReturning().scanner,
  });
  for (const overrides of [
    { sections: { repository: true, documents: true }, documents: [], demo: null },
    { sections: { repository: true, contact: true }, contact: {}, demo: null },
    { sections: { repository: true }, demo: { url: 'https://example.com/demo.zip' } },
    { sections: { repository: true }, demo: null, documents: [{ title: 'Hidden', category: 'OTHER', url: 'https://example.com/hidden.pdf' }] },
    { sections: { repository: true }, demo: null, contact: { website: 'https://example.com/' } },
  ]) {
    const response = await app.inject({ method: 'POST', url: '/api/community/projects', payload: publicationBody(overrides) });
    assert.equal(response.statusCode, 400, JSON.stringify(overrides));
  }
  await app.close();
});

test('scanner paces the free quota, caches reports, and preserves each attachment identity', async () => {
  let now = 1000000;
  const times: number[] = [];
  const scanner = new VirusTotalScanner({
    apiKey: 'key', now: () => now, delay: async ms => { now += ms; },
    fetcher: (async () => {
      times.push(now);
      return Response.json({ data: { attributes: { last_analysis_stats: { malicious: 0, suspicious: 0, harmless: 70 } } } });
    }) as typeof fetch,
  });
  const targets = [
    { kind: 'url' as const, target: 'https://example.com/one', source: 'opis' },
    { kind: 'url' as const, target: 'https://example.com/two', source: 'demo' },
  ];
  assert.ok((await scanner.scanAll(targets)).every(result => result.verdict === 'CLEAN'));
  assert.ok(times[1] - times[0] >= 15000);
  const again = await scanner.scanAll([{ ...targets[0], source: 'nowe źródło' }]);
  assert.equal(again[0].source, 'nowe źródło');
  assert.equal(times.length, 2);
  now += 31 * 60 * 1000;
  await scanner.scanAll(targets.slice(0, 1));
  assert.equal(times.length, 3);
});

test('unknown files are uploaded, pending analyses resume without reuploading, and quota waits are bounded', async () => {
  let now = 1000000;
  let completed = false;
  const paths: string[] = [];
  const scanner = new VirusTotalScanner({
    apiKey: 'key', now: () => now, delay: async ms => { now += ms; },
    fetcher: (async (input, init) => {
      const path = new URL(String(input)).pathname;
      paths.push(`${init?.method ?? 'GET'} ${path}`);
      if (path.includes('/files/')) return Response.json({}, { status: 404 });
      if (path.endsWith('/files')) {
        assert.ok(init?.body instanceof FormData);
        assert.equal((init.body.get('file') as File).name, 'empty.txt');
        return Response.json({ data: { id: 'analysis-1' } });
      }
      return Response.json({ data: { attributes: { status: completed ? 'completed' : 'queued', stats: { malicious: 0, suspicious: 0, undetected: 70 } } } });
    }) as typeof fetch,
  });
  const target = {
    kind: 'file' as const, target: 'empty.txt', source: 'plik', sha256: 'a'.repeat(64),
    content: new Uint8Array(), mimeType: 'text/plain', filename: 'empty.txt',
  };
  assert.equal((await scanner.scanAll([target]))[0].verdict, 'UNVERIFIED');
  completed = true;
  now += 60000;
  assert.equal((await scanner.scanAll([target]))[0].verdict, 'CLEAN');
  assert.equal(paths.filter(path => path === 'POST /api/v3/files').length, 1);
  assert.equal(paths.filter(path => path.includes('/files/')).length, 1);
});

test('forty scan targets stay within the request budget and retries make cached progress', async () => {
  let now = 1000000;
  let requests = 0;
  const scanner = new VirusTotalScanner({
    apiKey: 'key', now: () => now, delay: async ms => { now += ms; },
    fetcher: (async () => {
      requests++;
      return Response.json({ data: { attributes: { last_analysis_stats: { harmless: 70, malicious: 0, suspicious: 0 } } } });
    }) as typeof fetch,
  });
  const targets = Array.from({ length: 40 }, (_, index) => ({
    kind: 'url' as const, target: `https://example.com/${index}`, source: 'opis',
  }));
  const start = now;
  const first = await scanner.scanAll(targets);
  assert.ok(now - start <= 100000);
  assert.equal(first.filter(result => result.verdict === 'CLEAN').length, 7);
  assert.equal(requests, 7);
  assert.throws(() => requireCleanCommunityScan(first), (error: unknown) =>
    error instanceof ApiError && error.statusCode === 503 && error.code === 'COMMUNITY_SCAN_UNAVAILABLE');
  now += 60000;
  const second = await scanner.scanAll(targets);
  assert.equal(second.filter(result => result.verdict === 'CLEAN').length, 14);
  assert.equal(requests, 14);
  assert.throws(() => requireCleanCommunityScan([{ ...second[0], verdict: 'SUSPICIOUS' }]), (error: unknown) =>
    error instanceof ApiError && error.statusCode === 422 && error.code === 'COMMUNITY_LINK_MALICIOUS');
});

test('new URLs are submitted and suspicious/unfinished scans block publication', async () => {
  let now = 1000000;
  const requests: string[] = [];
  const scanner = new VirusTotalScanner({
    apiKey: 'key', now: () => now, delay: async ms => { now += ms; },
    fetcher: (async (input, init) => {
      const path = new URL(String(input)).pathname;
      requests.push(`${init?.method ?? 'GET'} ${path}`);
      if (path.includes('/urls/')) return Response.json({}, { status: 404 });
      if (path.endsWith('/urls')) return Response.json({ data: { id: 'url-analysis' } });
      return Response.json({ data: { attributes: { status: 'completed', stats: { malicious: 0, suspicious: 1, harmless: 70 } } } });
    }) as typeof fetch,
  });
  const results = await scanner.scanAll([{ kind: 'url', target: 'https://new.example/', source: 'opis' }]);
  assert.equal(results[0].verdict, 'SUSPICIOUS');
  assert.ok(requests.includes('POST /api/v3/urls'));
  const app = Fastify();
  registerErrorHandler(app);
  const state: { saved?: unknown } = {};
  registerCommunityProjectRoutes(app, { prisma: fakePrisma(state), authenticate: async () => 'user-1', scanner });
  const response = await app.inject({ method: 'POST', url: '/api/community/projects', payload: publicationBody() });
  assert.notEqual(response.statusCode, 200);
  assert.equal(state.saved, undefined);
  await app.close();
});

test('scanner rejects malformed counts and reports credentials and outages explicitly', async () => {
  for (const [status, payload, reason] of [
    [401, {}, /Klucz/],
    [403, {}, /Klucz/],
    [503, {}, /błąd serwera/],
    [200, { data: { attributes: { last_analysis_stats: { harmless: -1 } } } }, /Analiza|odpowiedzi/],
  ] as const) {
    const scanner = new VirusTotalScanner({
      apiKey: 'key', delay: async () => {},
      fetcher: (async () => Response.json(payload, { status })) as typeof fetch,
    });
    const [result] = await scanner.scanAll([{ kind: 'url', target: 'https://example.com/', source: 'test' }]);
    assert.equal(result.verdict, 'UNVERIFIED');
    assert.match(result.reason ?? '', reason);
  }
});
