import assert from 'node:assert/strict';
import test from 'node:test';
import Fastify, {
  type FastifyInstance,
  type FastifyReply,
  type FastifyRequest,
} from 'fastify';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import type { ScanResult, ScanTarget, VirusTotalScanner } from './community-link-scanner.ts';
import { registerCommunitySocialRoutes } from './community-social.ts';

const owner = { id: 'user-1', displayName: 'Ala', identityLogin: 'ala', avatarUrl: null, role: 'MEMBER' };
const admin = { id: 'user-2', displayName: null, identityLogin: 'root', avatarUrl: null, role: 'ADMIN' };

function fakeScanner(verdict: ScanResult['verdict'] = 'CLEAN') {
  const scanned: ScanTarget[] = [];
  const scanner = {
    configured: true,
    scanAll: async (targets: ScanTarget[]) => {
      scanned.push(...targets);
      return targets.map(target => ({ target: target.target, source: target.source, kind: target.kind, verdict }));
    },
  } as unknown as VirusTotalScanner;
  return { scanner, scanned };
}

function fakePrisma() {
  const state = {
    media: [
      { id: 'm-1', ownerId: 'user-1', publicationId: null, listingId: null, commentId: null, filename: 'art.png', mimeType: 'image/png', sizeBytes: 3, sha256: 'a'.repeat(64), content: new Uint8Array([1, 2, 3]) },
      { id: 'm-2', ownerId: 'user-2', publicationId: null, listingId: null, commentId: null, filename: 'x.png', mimeType: 'image/png', sizeBytes: 3, sha256: 'b'.repeat(64), content: new Uint8Array([1, 2, 3]) },
    ] as Array<Record<string, unknown>>,
    listings: [] as Array<Record<string, unknown>>,
    comments: [] as Array<Record<string, unknown>>,
    ratings: [] as Array<{ publicationId: string; userId: string; value: number }>,
    saves: [] as Array<{ publicationId: string; userId: string }>,
    downloads: [] as Array<{ publicationId: string; userId: string }>,
    follows: [] as Array<{ followerId: string; followedId: string }>,
  };
  const users = [owner, admin];
  const member = (id: unknown) => users.find(user => user.id === id)!;
  const inIds = (where: { publicationId?: { in?: string[] } | string }, row: { publicationId: string | null }) => {
    const filter = where.publicationId;
    if (typeof filter === 'string') return row.publicationId === filter;
    return !filter?.in || filter.in.includes(row.publicationId ?? '');
  };
  const prisma = {
    communityProfile: { findUnique: async () => null },
    communityMedia: {
      findMany: async ({ where }: { where: { id: { in: string[] }; ownerId: string } }) => state.media.filter(file =>
        where.id.in.includes(file.id as string) && file.ownerId === where.ownerId
        && file.publicationId === null && file.listingId === null && file.commentId === null),
      updateMany: async ({ where, data }: { where: { id: { in: string[] } }; data: Record<string, unknown> }) => {
        for (const file of state.media) if (where.id.in.includes(file.id as string)) Object.assign(file, data);
        return { count: where.id.in.length };
      },
      deleteMany: async () => ({ count: 0 }),
    },
    communityProjectPublication: {
      findUnique: async ({ where }: { where: { id: string } }) => (where.id === 'pub-1' ? { id: 'pub-1' } : null),
      findMany: async ({ where }: { where?: { ownerId?: string } } = {}) => (where?.ownerId && where.ownerId !== 'user-1'
        ? []
        : [{ id: 'pub-1', title: 'Gra', kind: 'OPEN_SOURCE' }]),
    },
    communityListing: {
      count: async () => 0,
      create: async ({ data }: { data: Record<string, unknown> }) => {
        const listing = { id: `listing-${state.listings.length + 1}`, ...data, createdAt: new Date(0), updatedAt: new Date(0) };
        state.listings.push(listing);
        return { ...listing, owner: member(data.ownerId), _count: { comments: 0 } };
      },
      findMany: async ({ where }: { where?: { ownerId?: string } } = {}) => state.listings
        .filter(listing => !where?.ownerId || listing.ownerId === where.ownerId)
        .map(listing => ({ ...listing, owner: member(listing.ownerId), _count: { comments: 0 } })),
      findUnique: async ({ where }: { where: { id: string } }) => state.listings.find(listing => listing.id === where.id) ?? null,
      findFirst: async ({ where }: { where: { id: string; ownerId: string } }) =>
        state.listings.find(listing => listing.id === where.id && listing.ownerId === where.ownerId) ?? null,
      delete: async ({ where }: { where: { id: string } }) => {
        state.listings = state.listings.filter(listing => listing.id !== where.id);
      },
    },
    communityComment: {
      count: async ({ where }: { where: { authorId: string } }) => state.comments.filter(comment => comment.authorId === where.authorId).length,
      create: async ({ data }: { data: Record<string, unknown> }) => {
        const comment = { id: `c-${state.comments.length + 1}`, ...data, createdAt: new Date(1000) };
        state.comments.push(comment);
        return { ...comment, author: member(data.authorId) };
      },
      findMany: async ({ where }: { where: Record<string, string> }) => state.comments
        .filter(comment => Object.entries(where).every(([key, value]) => comment[key] === value))
        .map(comment => ({ ...comment, author: member(comment.authorId) })),
      groupBy: async ({ where }: { where: { publicationId: { in: string[] } } }) => {
        const count = state.comments.filter(comment => where.publicationId.in.includes(comment.publicationId as string)).length;
        return count ? [{ publicationId: 'pub-1', _count: { _all: count } }] : [];
      },
    },
    communityRating: {
      upsert: async ({ create, update }: { create: { publicationId: string; userId: string; value: number }; update: { value: number } }) => {
        const existing = state.ratings.find(row => row.publicationId === create.publicationId && row.userId === create.userId);
        if (existing) existing.value = update.value;
        else state.ratings.push({ ...create });
      },
      groupBy: async ({ where }: { where: { publicationId: { in: string[] } } }) => {
        const rows = state.ratings.filter(row => inIds(where, row));
        return rows.length
          ? [{ publicationId: 'pub-1', _avg: { value: rows.reduce((sum, row) => sum + row.value, 0) / rows.length }, _count: { _all: rows.length } }]
          : [];
      },
      findMany: async ({ where }: { where: { userId: string; publicationId: { in: string[] } } }) =>
        state.ratings.filter(row => row.userId === where.userId && inIds(where, row)),
      aggregate: async () => ({
        _avg: { value: state.ratings.length ? state.ratings.reduce((sum, row) => sum + row.value, 0) / state.ratings.length : null },
        _count: { _all: state.ratings.length },
      }),
    },
    communitySavedProject: {
      upsert: async ({ create }: { create: { publicationId: string; userId: string } }) => {
        if (!state.saves.some(row => row.userId === create.userId)) state.saves.push(create);
      },
      deleteMany: async ({ where }: { where: { userId: string } }) => {
        state.saves = state.saves.filter(row => row.userId !== where.userId);
      },
      findMany: async ({ where }: { where: { userId: string } }) => state.saves
        .filter(row => row.userId === where.userId)
        .map(row => ({ ...row, publication: { id: row.publicationId, title: 'Gra' } })),
    },
    communityDownload: {
      upsert: async ({ create }: { create: { publicationId: string; userId: string } }) => {
        if (!state.downloads.some(row => row.userId === create.userId)) state.downloads.push(create);
      },
      groupBy: async () => (state.downloads.length ? [{ publicationId: 'pub-1', _count: { _all: state.downloads.length } }] : []),
      count: async () => state.downloads.length,
    },
    communityFollow: {
      upsert: async ({ create }: { create: { followerId: string; followedId: string } }) => {
        if (!state.follows.some(row => row.followerId === create.followerId && row.followedId === create.followedId)) {
          state.follows.push(create);
        }
      },
      deleteMany: async ({ where }: { where: { followerId: string; followedId: string } }) => {
        state.follows = state.follows.filter(row => !(row.followerId === where.followerId && row.followedId === where.followedId));
      },
      count: async ({ where }: { where: { followerId?: string; followedId?: string } }) => state.follows.filter(row =>
        (where.followerId === undefined || row.followerId === where.followerId)
        && (where.followedId === undefined || row.followedId === where.followedId)).length,
    },
    user: {
      findFirst: async ({ where }: { where: { id: string } }) => {
        const user = users.find(item => item.id === where.id);
        return user ? { ...user, bio: user.id === 'user-1' ? 'Tworzę gry' : null, createdAt: new Date(0) } : null;
      },
    },
    project: { count: async () => 2 },
    $transaction: async (callback: (tx: unknown) => Promise<unknown>) => callback(prisma),
  };
  return { prisma: prisma as unknown as PrismaClient, state };
}

function buildApp(options: { userId?: string; verdict?: ScanResult['verdict'] } = {}) {
  const app = Fastify();
  app.setErrorHandler((error: Error, _request: FastifyRequest, reply: FastifyReply) => {
    if (error instanceof ApiError) {
      return reply.status(error.statusCode).send({ error: { code: error.code, message: error.message } });
    }
    return reply.status(500).send({ error: { code: 'INTERNAL', message: error.message } });
  });
  const { prisma, state } = fakePrisma();
  const { scanner, scanned } = fakeScanner(options.verdict);
  registerCommunitySocialRoutes(app as FastifyInstance, {
    prisma,
    scanner,
    authenticate: async () => options.userId ?? 'user-1',
  });
  return { app, state, scanned };
}

const listingBody = {
  title: 'Szukam grafika 2D',
  category: 'Szukam grafika',
  specialty: 'Grafika i multimedia',
  description: 'Portfolio: https://example.com/art',
  spans: [
    { text: 'Portfolio: ', bold: true, fontSize: 18 },
    { text: 'https://example.com/art', italic: true },
  ],
  price: '2000 zł',
  workMode: 'Zdalnie',
  skills: ['Pixel art', 'Pixel art', 'Aseprite'],
  details: {
    projectContext: 'Gra przygodowa 2D.',
    deliverable: 'Zestaw 10 sprite’ów PNG.',
    visualStyle: 'Pixel art w ograniczonej palecie.',
    visualDeliverable: 'PNG w rozdzielczości 1024x1024.',
    deadline: 'Do końca miesiąca.',
  },
  attachmentIds: ['m-1'],
};

test('listings are stored with formatting, scanned and claim their attachments', async () => {
  const { app, state, scanned } = buildApp();
  const response = await app.inject({ method: 'POST', url: '/api/community/listings', payload: listingBody });
  assert.equal(response.statusCode, 200, response.body);
  const { listing, scan } = response.json();
  assert.equal(scan.status, 'CLEAN');
  assert.equal(listing.owner.displayName, 'Ala');
  assert.equal(listing.specialty, 'Grafika i multimedia');
  assert.equal(listing.workMode, 'Zdalnie');
  assert.deepEqual(listing.skills, ['Pixel art', 'Aseprite']);
  assert.deepEqual(listing.details, listingBody.details);
  assert.deepEqual(listing.spans, listingBody.spans);
  assert.deepEqual(listing.attachments, [{ mediaId: 'm-1', filename: 'art.png', mimeType: 'image/png', sizeBytes: 3 }]);
  assert.deepEqual(scanned.map(target => [target.kind, target.target]), [
    ['url', 'https://example.com/art'],
    ['file', 'art.png'],
  ]);
  assert.equal(state.media[0].listingId, 'listing-1');

  const list = await app.inject({ method: 'GET', url: '/api/community/listings' });
  assert.equal(list.json().listings.length, 1);

  const reused = await app.inject({ method: 'POST', url: '/api/community/listings', payload: listingBody });
  assert.equal(reused.statusCode, 400);
  assert.equal(reused.json().error.code, 'COMMUNITY_MEDIA_NOT_FOUND');
});

test('one-off listing categories accept a priced gig with scanned attachments', async () => {
  const { app, state, scanned } = buildApp();
  const response = await app.inject({
    method: 'POST',
    url: '/api/community/listings',
    payload: {
      ...listingBody,
      title: 'Stworzenie modelu 3D',
      category: 'Oferuję zlecenie',
      description: 'Model postaci na podstawie referencji.',
      spans: [{ text: 'Model postaci na podstawie referencji.' }],
      price: '8500 PLN jednorazowo',
      specialty: 'Grafika i multimedia',
      details: {
        deliverable: 'Model postaci 3D w formacie FBX.',
        projectContext: 'Postać do gry fantasy; referencje w załączniku.',
        deadline: 'Do 30 czerwca.',
        acceptanceCriteria: 'Model zoptymalizowany, tekstury 2K, jedna runda poprawek.',
        visualStyle: 'Stylizowane fantasy, referencje w załącznikach.',
        visualDeliverable: 'FBX, tekstury 2K i plik źródłowy Blender.',
      },
    },
  });
  assert.equal(response.statusCode, 200, response.body);
  const { listing } = response.json();
  assert.equal(listing.category, 'Oferuję zlecenie');
  assert.equal(listing.specialty, 'Grafika i multimedia');
  assert.equal(listing.price, '8500 PLN jednorazowo');
  assert.deepEqual(scanned.map(target => target.kind), ['file']);
  assert.equal(state.media[0].listingId, listing.id);

  const lookingForContractor = await app.inject({
    method: 'POST',
    url: '/api/community/listings',
    payload: {
      ...listingBody,
      category: 'Szukam wykonawcy',
      specialty: 'Programowanie i IT',
      details: {
        deliverable: 'Model 3D.',
        projectContext: 'Do gry.',
        deadline: 'Do 30 czerwca.',
        acceptanceCriteria: 'Plik FBX.',
        techStack: 'Blender 4.x.',
        targetPlatforms: 'Unity.',
        repositoryAccess: 'Przekazanie przez repozytorium projektu.',
      },
      attachmentIds: [],
    },
  });
  assert.equal(lookingForContractor.statusCode, 200, lookingForContractor.body);
});

test('listing categories require their own details and reject unrelated fields', async () => {
  const { app } = buildApp();
  const missing = await app.inject({
    method: 'POST',
    url: '/api/community/listings',
    payload: { ...listingBody, details: { projectContext: 'Gra.' } },
  });
  assert.equal(missing.statusCode, 400);
  const missingSpecialty = await app.inject({
    method: 'POST',
    url: '/api/community/listings',
    payload: {
      ...listingBody,
      specialty: 'Marketing',
    },
  });
  assert.equal(missingSpecialty.statusCode, 400);

  const unrelated = await app.inject({
    method: 'POST',
    url: '/api/community/listings',
    payload: {
      ...listingBody,
      category: 'Szukam pracy',
      specialty: 'Grafika i multimedia',
      details: {
        desiredRole: 'Grafik 2D',
        experience: 'Pięć lat.',
        availability: 'Od zaraz.',
        portfolio: 'https://example.com/portfolio',
        visualStyle: 'Pixel art i UI.',
        visualDeliverable: 'Materiały w PNG i SVG.',
        deliverable: 'To pole jest z innej kategorii.',
      },
    },
  });
  assert.equal(unrelated.statusCode, 400);
});

test('listings reject foreign media, mismatched spans and malicious links', async () => {
  const { app } = buildApp();
  const foreign = await app.inject({
    method: 'POST', url: '/api/community/listings', payload: { ...listingBody, attachmentIds: ['m-2'] },
  });
  assert.equal(foreign.json().error.code, 'COMMUNITY_MEDIA_NOT_FOUND');
  const mismatch = await app.inject({
    method: 'POST', url: '/api/community/listings', payload: { ...listingBody, spans: [{ text: 'inne' }] },
  });
  assert.equal(mismatch.statusCode, 400);

  const blocked = buildApp({ verdict: 'MALICIOUS' });
  const response = await blocked.app.inject({ method: 'POST', url: '/api/community/listings', payload: listingBody });
  assert.equal(response.statusCode, 422);
  assert.equal(response.json().error.code, 'COMMUNITY_LINK_MALICIOUS');
  assert.equal(blocked.state.listings.length, 0);
});

test('social writes fail closed for suspicious and incomplete scans', async () => {
  for (const verdict of ['SUSPICIOUS', 'UNVERIFIED'] as const) {
    const { app, state } = buildApp({ verdict });
    const listing = await app.inject({ method: 'POST', url: '/api/community/listings', payload: listingBody });
    assert.equal(listing.statusCode, verdict === 'SUSPICIOUS' ? 422 : 503);
    assert.equal(state.listings.length, 0);
    const comment = await app.inject({
      method: 'POST', url: '/api/community/projects/pub-1/comments',
      payload: { body: 'https://example.com/', attachmentIds: [] },
    });
    assert.equal(comment.statusCode, verdict === 'SUSPICIOUS' ? 422 : 503);
    assert.equal(state.comments.length, 0);
    assert.equal(state.media[0].listingId, null);
    await app.close();
  }
});

test('comments are persisted for projects and listings with attachments', async () => {
  const { app, state } = buildApp();
  const created = await app.inject({
    method: 'POST', url: '/api/community/projects/pub-1/comments', payload: { body: 'Super gra!', attachmentIds: ['m-1'] },
  });
  assert.equal(created.statusCode, 200, created.body);
  assert.equal(created.json().comment.author.displayName, 'Ala');
  assert.equal(created.json().comment.attachments[0].mediaId, 'm-1');
  assert.equal(state.media[0].commentId, 'c-1');

  const list = await app.inject({ method: 'GET', url: '/api/community/projects/pub-1/comments' });
  assert.deepEqual(list.json().comments.map((comment: { body: string }) => comment.body), ['Super gra!']);

  const empty = await app.inject({ method: 'POST', url: '/api/community/projects/pub-1/comments', payload: { body: '  ' } });
  assert.equal(empty.statusCode, 400);
  const missing = await app.inject({ method: 'POST', url: '/api/community/listings/nope/comments', payload: { body: 'Hej' } });
  assert.equal(missing.statusCode, 404);

  await app.inject({ method: 'POST', url: '/api/community/listings', payload: { ...listingBody, attachmentIds: [] } });
  const listingComment = await app.inject({ method: 'POST', url: '/api/community/listings/listing-1/comments', payload: { body: 'Piszę na priv' } });
  assert.equal(listingComment.statusCode, 200);
  assert.equal(state.comments[1].listingId, 'listing-1');
  assert.equal(state.comments[1].publicationId, undefined);
});

test('ratings, saves and downloads aggregate per publication', async () => {
  const { app } = buildApp();
  const invalid = await app.inject({ method: 'PUT', url: '/api/community/projects/pub-1/rating', payload: { value: 6 } });
  assert.equal(invalid.statusCode, 400);
  await app.inject({ method: 'PUT', url: '/api/community/projects/pub-1/rating', payload: { value: 3 } });
  const rated = await app.inject({ method: 'PUT', url: '/api/community/projects/pub-1/rating', payload: { value: 5 } });
  assert.equal(rated.json().stats.ratingAverage, 5);
  assert.equal(rated.json().stats.ratingCount, 1);
  assert.equal(rated.json().stats.myRating, 5);

  await app.inject({ method: 'PUT', url: '/api/community/projects/pub-1/save' });
  await app.inject({ method: 'POST', url: '/api/community/projects/pub-1/download' });
  const downloaded = await app.inject({ method: 'POST', url: '/api/community/projects/pub-1/download' });
  assert.equal(downloaded.json().stats.downloadCount, 1);
  assert.equal(downloaded.json().stats.saved, true);

  const stats = await app.inject({ method: 'GET', url: '/api/community/project-stats' });
  assert.deepEqual(stats.json().stats['pub-1'], {
    ratingAverage: 5, ratingCount: 1, downloadCount: 1, commentCount: 0, myRating: 5, saved: true,
  });
  await app.inject({ method: 'DELETE', url: '/api/community/projects/pub-1/save' });
  const unsaved = await app.inject({ method: 'GET', url: '/api/community/project-stats' });
  assert.equal(unsaved.json().stats['pub-1'].saved, false);

  const missing = await app.inject({ method: 'PUT', url: '/api/community/projects/nope/rating', payload: { value: 4 } });
  assert.equal(missing.statusCode, 404);
});

test('member profiles expose stats, badges and persisted follows', async () => {
  const { app } = buildApp({ userId: 'user-2' });
  const self = await app.inject({ method: 'PUT', url: '/api/community/members/user-2/follow' });
  assert.equal(self.json().error.code, 'COMMUNITY_FOLLOW_SELF');
  const follow = await app.inject({ method: 'PUT', url: '/api/community/members/user-1/follow' });
  assert.deepEqual(follow.json(), { following: true, followers: 1 });

  const profile = (await app.inject({ method: 'GET', url: '/api/community/members/user-1' })).json().profile;
  assert.equal(profile.displayName, 'Ala');
  assert.equal(profile.bio, 'Tworzę gry');
  assert.equal(profile.isFollowing, true);
  assert.equal(profile.isCurrentUser, false);
  assert.deepEqual(profile.savedProjects, []);
  assert.equal(profile.stats.followers, 1);
  assert.deepEqual(profile.cccBadges, ['Członek CCC', 'GitHub połączony', 'Profil uzupełniony', 'Projekt w CCC']);
  assert.ok(profile.communityBadges.includes('Pierwszy projekt'));
  assert.ok(profile.communityBadges.includes('Open source'));

  const unfollow = await app.inject({ method: 'DELETE', url: '/api/community/members/user-1/follow' });
  assert.deepEqual(unfollow.json(), { following: false, followers: 0 });
  const adminProfile = (await app.inject({ method: 'GET', url: '/api/community/members/user-2' })).json().profile;
  assert.equal(adminProfile.isAdmin, true);
  assert.equal(adminProfile.isCurrentUser, true);
  assert.ok(adminProfile.cccBadges.includes('Opiekun CCC'));
  const missing = await app.inject({ method: 'GET', url: '/api/community/members/nope' });
  assert.equal(missing.statusCode, 404);
});
