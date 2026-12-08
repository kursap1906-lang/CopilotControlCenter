import type { FastifyInstance, FastifyRequest } from 'fastify';
import type { Antivirus } from '../security/antivirus.ts';
import { z } from 'zod';
import type { Prisma, PrismaClient } from '../generated/prisma/client.ts';
import { ApiError, parseRequest } from '../http/errors.ts';
import {
  extractUrls,
  LinkScanLimitError,
  normalizeExternalUrl,
  requireCleanCommunityScan,
  type ScanResult,
  type ScanTarget,
  type VirusTotalScanner,
} from './community-link-scanner.ts';

export const LISTING_CATEGORIES = [
  'Szukam grafika',
  'Szukam pracownika',
  'Szukam pracy',
  'Usługi',
  'Szukam wykonawcy',
  'Oferuję zlecenie',
] as const;
export const WORK_MODES = ['Zdalnie', 'Hybrydowo', 'Na miejscu'] as const;
export const LISTING_SPECIALTIES = [
  'Grafika i multimedia',
  'Programowanie i IT',
  'Audio i muzyka',
  'Game design',
  'QA i testowanie',
  'Marketing',
  'Inne',
] as const;
export const LISTING_DETAIL_FIELDS = {
  'Szukam grafika': ['projectContext', 'deliverable', 'visualStyle', 'deadline'],
  'Szukam pracownika': ['role', 'projectContext', 'responsibilities', 'requirements', 'experience', 'contractType'],
  'Szukam pracy': ['desiredRole', 'experience', 'availability', 'portfolio'],
  Usługi: ['serviceScope', 'experience', 'availability', 'portfolio'],
  'Szukam wykonawcy': ['deliverable', 'projectContext', 'deadline', 'acceptanceCriteria'],
  'Oferuję zlecenie': ['deliverable', 'projectContext', 'deadline', 'acceptanceCriteria'],
} as const;
export const SPECIALTY_DETAIL_FIELDS = {
  'Grafika i multimedia': ['visualStyle', 'visualDeliverable'],
  'Programowanie i IT': ['techStack', 'targetPlatforms', 'repositoryAccess'],
  'Audio i muzyka': ['audioDeliverables', 'technicalFormat'],
  'Game design': ['designDeliverables', 'referenceGames'],
  'QA i testowanie': ['targetPlatforms', 'testScope', 'reportFormat'],
  Marketing: ['targetAudience', 'promotionChannels', 'successMetrics'],
  Inne: ['specialtyDescription'],
} as const;
const MAX_ATTACHMENTS = 10;
const LISTING_DAILY_LIMIT = 20;
const COMMENT_HOURLY_LIMIT = 60;

const idSchema = z.string().min(1).max(64);
const idParamsSchema = z.object({ id: idSchema }).strict();
const attachmentIdsSchema = z.array(idSchema).max(MAX_ATTACHMENTS).default([]);
const listingDetailsSchema = z.record(z.string().trim().min(1).max(40), z.string().trim().min(1).max(500))
  .default({})
  .refine(value => Object.keys(value).length <= 12, 'Można dodać maksymalnie 12 szczegółów.');

const spanSchema = z.object({
  text: z.string().min(1).max(1000),
  fontFamily: z.string().trim().min(1).max(40).optional(),
  fontSize: z.number().finite().min(8).max(72).optional(),
  bold: z.boolean().optional(),
  italic: z.boolean().optional(),
  underline: z.boolean().optional(),
}).strict();

const listingSchema = z.object({
  title: z.string().trim().min(1).max(100),
  category: z.enum(LISTING_CATEGORIES),
  specialty: z.enum(LISTING_SPECIALTIES).default('Inne'),
  description: z.string().trim().min(1).max(1000),
  spans: z.array(spanSchema).max(1000).default([]),
  price: z.string().trim().max(70).default(''),
  workMode: z.enum(WORK_MODES),
  skills: z.array(z.string().trim().min(1).max(40)).max(12).default([]),
  details: listingDetailsSchema,
  attachmentIds: attachmentIdsSchema,
}).strict().superRefine((value, context) => {
  if (value.spans.length > 0 && value.spans.map(span => span.text).join('') !== value.description) {
    context.addIssue({ code: 'custom', path: ['spans'], message: 'Formatowanie nie zgadza się z opisem.' });
  }
  const requiredFields = new Set([
    ...LISTING_DETAIL_FIELDS[value.category],
    ...SPECIALTY_DETAIL_FIELDS[value.specialty],
  ]);
  for (const field of requiredFields) {
    if (!value.details[field]) {
      context.addIssue({
        code: 'custom',
        path: ['details', field],
        message: 'Uzupełnij wymagane szczegóły dla wybranej kategorii.',
      });
    }
  }
  const allowedFields = new Set<string>(requiredFields);
  for (const field of Object.keys(value.details)) {
    if (!allowedFields.has(field)) {
      context.addIssue({
        code: 'custom',
        path: ['details', field],
        message: 'To pole nie pasuje do wybranej kategorii.',
      });
    }
  }
});

const commentSchema = z.object({
  body: z.string().trim().max(1200).default(''),
  attachmentIds: attachmentIdsSchema,
}).strict().refine(value => value.body.length > 0 || value.attachmentIds.length > 0, {
  message: 'Komentarz nie może być pusty.',
});

const ratingSchema = z.object({ value: z.number().int().min(1).max(5) }).strict();

const memberSelect = {
  id: true, displayName: true, identityLogin: true, avatarUrl: true, role: true,
} as const;
type MemberRecord = { id: string; displayName: string | null; identityLogin: string | null; avatarUrl: string | null; role: string };

function publicMember(member: MemberRecord) {
  return {
    id: member.id,
    displayName: member.displayName ?? member.identityLogin ?? 'Twórca CCC',
    identityLogin: member.identityLogin,
    avatarUrl: member.avatarUrl,
    isAdmin: member.role === 'ADMIN',
  };
}

type Attachment = { mediaId: string; filename: string; mimeType: string; sizeBytes: number };

function serializeListing(listing: {
  id: string; title: string; category: string; specialty: string; description: string; spans: unknown; price: string;
  workMode: string; skills: string[]; details: unknown; attachments: unknown; scanStatus: string; createdAt: Date; updatedAt: Date;
  owner: MemberRecord; _count?: { comments: number };
}) {
  return {
    id: listing.id,
    title: listing.title,
    category: listing.category,
    specialty: listing.specialty,
    description: listing.description,
    spans: listing.spans,
    price: listing.price,
    workMode: listing.workMode,
    skills: listing.skills,
    details: listing.details,
    attachments: listing.attachments,
    scanStatus: listing.scanStatus,
    commentCount: listing._count?.comments ?? 0,
    owner: publicMember(listing.owner),
    createdAt: listing.createdAt.toISOString(),
    updatedAt: listing.updatedAt.toISOString(),
  };
}

function serializeComment(comment: {
  id: string; body: string; attachments: unknown; scanStatus: string; createdAt: Date; author: MemberRecord;
}) {
  return {
    id: comment.id,
    body: comment.body,
    attachments: comment.attachments,
    scanStatus: comment.scanStatus,
    author: publicMember(comment.author),
    createdAt: comment.createdAt.toISOString(),
  };
}

const listingInclude = {
  owner: { select: memberSelect },
  _count: { select: { comments: true } },
} as const;

function linkTargets(texts: string[], source: string): ScanTarget[] {
  const urls = new Set<string>();
  for (const text of texts) {
    for (const raw of extractUrls(text)) {
      const url = normalizeExternalUrl(raw);
      if (url) urls.add(url);
    }
  }
  return [...urls].map(url => ({ kind: 'url' as const, target: url, source }));
}

export function registerCommunitySocialRoutes(app: FastifyInstance, options: {
  prisma: PrismaClient;
  authenticate: (request: FastifyRequest, mutation: boolean) => Promise<string>;
  scanner: VirusTotalScanner;
  antivirus?: Antivirus;
}): void {
  const { prisma, authenticate, scanner } = options;

  async function claimMedia(userId: string, ids: string[]) {
    const unique = [...new Set(ids)];
    if (unique.length === 0) return [];
    const media = await prisma.communityMedia.findMany({
      where: { id: { in: unique }, ownerId: userId, publicationId: null, listingId: null, commentId: null },
      select: { id: true, filename: true, mimeType: true, sizeBytes: true, sha256: true, content: true },
    });
    if (media.length !== unique.length) {
      throw new ApiError(400, 'COMMUNITY_MEDIA_NOT_FOUND', 'Niektóre załączniki nie istnieją lub nie należą do Ciebie.');
    }
    const byId = new Map(media.map(file => [file.id, file]));
    return unique.map(id => byId.get(id)!);
  }

  async function scan(targets: ScanTarget[], label: string): Promise<{ status: string; results: ScanResult[] }> {
    let results: ScanResult[];
    try {
      if (options.antivirus) return await options.antivirus.scanTargets(targets);
      results = await scanner.scanAll(targets);
    } catch (error) {
      if (error instanceof LinkScanLimitError) throw new ApiError(400, 'COMMUNITY_SCAN_LIMIT', error.message);
      throw error;
    }
    requireCleanCommunityScan(results, label);
    return { status: 'CLEAN', results };
  }

  function fileTargets(media: Array<{ filename: string; mimeType: string; sha256: string; content: Uint8Array }>): ScanTarget[] {
    return media.map(file => ({
      kind: 'file' as const,
      target: file.filename,
      source: 'Załącznik',
      sha256: file.sha256,
      filename: file.filename,
      mimeType: file.mimeType,
      content: file.content,
    }));
  }

  async function publicationStats(userId: string, ids: string[]) {
    if (ids.length === 0) return {};
    const where = { publicationId: { in: ids } };
    const [ratings, downloads, comments, mine, saved] = await Promise.all([
      prisma.communityRating.groupBy({ by: ['publicationId'], where, _avg: { value: true }, _count: { _all: true } }),
      prisma.communityDownload.groupBy({ by: ['publicationId'], where, _count: { _all: true } }),
      prisma.communityComment.groupBy({ by: ['publicationId'], where, _count: { _all: true } }),
      prisma.communityRating.findMany({ where: { ...where, userId }, select: { publicationId: true, value: true } }),
      prisma.communitySavedProject.findMany({ where: { ...where, userId }, select: { publicationId: true } }),
    ]);
    const stats: Record<string, {
      ratingAverage: number; ratingCount: number; downloadCount: number; commentCount: number;
      myRating: number | null; saved: boolean;
    }> = {};
    for (const id of ids) {
      stats[id] = { ratingAverage: 0, ratingCount: 0, downloadCount: 0, commentCount: 0, myRating: null, saved: false };
    }
    for (const row of ratings) {
      const entry = stats[row.publicationId];
      if (!entry) continue;
      entry.ratingAverage = Math.round((row._avg.value ?? 0) * 10) / 10;
      entry.ratingCount = row._count._all;
    }
    for (const row of downloads) if (stats[row.publicationId]) stats[row.publicationId].downloadCount = row._count._all;
    for (const row of comments) {
      if (row.publicationId && stats[row.publicationId]) stats[row.publicationId].commentCount = row._count._all;
    }
    for (const row of mine) if (stats[row.publicationId]) stats[row.publicationId].myRating = row.value;
    for (const row of saved) if (stats[row.publicationId]) stats[row.publicationId].saved = true;
    return stats;
  }

  async function requirePublication(id: string) {
    const publication = await prisma.communityProjectPublication.findUnique({ where: { id }, select: { id: true } });
    if (!publication) throw new ApiError(404, 'COMMUNITY_PUBLICATION_NOT_FOUND', 'Publikacja nie istnieje.');
  }

  app.get('/api/community/project-stats', async (request) => {
    const userId = await authenticate(request, false);
    const publications = await prisma.communityProjectPublication.findMany({
      orderBy: [{ updatedAt: 'desc' }, { id: 'desc' }],
      take: 100,
      select: { id: true },
    });
    return { stats: await publicationStats(userId, publications.map(item => item.id)) };
  });

  app.put('/api/community/projects/:id/rating', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idParamsSchema, request.params);
    const { value } = parseRequest(ratingSchema, request.body);
    await requirePublication(id);
    await prisma.communityRating.upsert({
      where: { publicationId_userId: { publicationId: id, userId } },
      create: { publicationId: id, userId, value },
      update: { value },
    });
    return { stats: (await publicationStats(userId, [id]))[id] };
  });

  app.put('/api/community/projects/:id/save', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idParamsSchema, request.params);
    await requirePublication(id);
    await prisma.communitySavedProject.upsert({
      where: { publicationId_userId: { publicationId: id, userId } },
      create: { publicationId: id, userId },
      update: {},
    });
    return { saved: true };
  });

  app.delete('/api/community/projects/:id/save', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idParamsSchema, request.params);
    await prisma.communitySavedProject.deleteMany({ where: { publicationId: id, userId } });
    return { saved: false };
  });

  app.post('/api/community/projects/:id/download', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idParamsSchema, request.params);
    await requirePublication(id);
    await prisma.communityDownload.upsert({
      where: { publicationId_userId: { publicationId: id, userId } },
      create: { publicationId: id, userId },
      update: {},
    });
    return { stats: (await publicationStats(userId, [id]))[id] };
  });

  app.get('/api/community/listings', async (request) => {
    await authenticate(request, false);
    const listings = await prisma.communityListing.findMany({
      orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
      take: 100,
      include: listingInclude,
    });
    return { listings: listings.map(serializeListing) };
  });

  app.post('/api/community/listings', async (request) => {
    const userId = await authenticate(request, true);
    const input = parseRequest(listingSchema, request.body);
    const recent = await prisma.communityListing.count({
      where: { ownerId: userId, createdAt: { gte: new Date(Date.now() - 24 * 60 * 60 * 1000) } },
    });
    if (recent >= LISTING_DAILY_LIMIT) {
      throw new ApiError(429, 'COMMUNITY_LISTING_LIMIT', 'Osiągnięto dzienny limit ogłoszeń.');
    }
    const media = await claimMedia(userId, input.attachmentIds);
    const { status, results } = await scan([
      ...linkTargets([input.title, input.description, input.price], 'Adres w ogłoszeniu'),
      ...fileTargets(media),
    ], 'Ogłoszenie');
    const attachments: Attachment[] = media.map(file => ({
      mediaId: file.id, filename: file.filename, mimeType: file.mimeType, sizeBytes: file.sizeBytes,
    }));
    const listing = await prisma.$transaction(async (tx) => {
      const created = await tx.communityListing.create({
        data: {
          ownerId: userId,
          title: input.title,
          category: input.category,
          specialty: input.specialty,
          description: input.description,
          spans: input.spans as Prisma.InputJsonValue,
          price: input.price,
          workMode: input.workMode,
          skills: [...new Set(input.skills)],
          details: input.details as Prisma.InputJsonValue,
          attachments: attachments as unknown as Prisma.InputJsonValue,
          scanStatus: status,
          scanResults: results as unknown as Prisma.InputJsonValue,
        },
        include: listingInclude,
      });
      if (media.length > 0) {
        await tx.communityMedia.updateMany({
          where: { id: { in: media.map(file => file.id) }, ownerId: userId },
          data: { listingId: created.id },
        });
      }
      return created;
    });
    return { listing: serializeListing(listing), scan: { status, results } };
  });

  app.delete('/api/community/listings/:id', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idParamsSchema, request.params);
    const deleted = await prisma.$transaction(async (tx) => {
      const listing = await tx.communityListing.findFirst({ where: { id, ownerId: userId }, select: { id: true } });
      if (!listing) return false;
      await tx.communityMedia.deleteMany({ where: { listingId: id, ownerId: userId } });
      await tx.communityListing.delete({ where: { id } });
      return true;
    });
    if (!deleted) throw new ApiError(404, 'COMMUNITY_LISTING_NOT_FOUND', 'Ogłoszenie nie istnieje.');
    return { deleted: true };
  });

  async function requireCommentTarget(target: 'projects' | 'listings', id: string) {
    if (target === 'projects') {
      await requirePublication(id);
      return { publicationId: id };
    }
    const listing = await prisma.communityListing.findUnique({ where: { id }, select: { id: true } });
    if (!listing) throw new ApiError(404, 'COMMUNITY_LISTING_NOT_FOUND', 'Ogłoszenie nie istnieje.');
    return { listingId: id };
  }

  for (const target of ['projects', 'listings'] as const) {
    app.get(`/api/community/${target}/:id/comments`, async (request) => {
      await authenticate(request, false);
      const { id } = parseRequest(idParamsSchema, request.params);
      const where = await requireCommentTarget(target, id);
      const comments = await prisma.communityComment.findMany({
        where,
        orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
        take: 500,
        include: { author: { select: memberSelect } },
      });
      return { comments: comments.map(serializeComment) };
    });

    app.post(`/api/community/${target}/:id/comments`, async (request) => {
      const userId = await authenticate(request, true);
      const { id } = parseRequest(idParamsSchema, request.params);
      const input = parseRequest(commentSchema, request.body);
      const where = await requireCommentTarget(target, id);
      const recent = await prisma.communityComment.count({
        where: { authorId: userId, createdAt: { gte: new Date(Date.now() - 60 * 60 * 1000) } },
      });
      if (recent >= COMMENT_HOURLY_LIMIT) {
        throw new ApiError(429, 'COMMUNITY_COMMENT_LIMIT', 'Dodajesz komentarze zbyt szybko. Spróbuj za chwilę.');
      }
      const media = await claimMedia(userId, input.attachmentIds);
      const { status } = await scan([
        ...linkTargets([input.body], 'Adres w komentarzu'),
        ...fileTargets(media),
      ], 'Komentarz');
      const attachments: Attachment[] = media.map(file => ({
        mediaId: file.id, filename: file.filename, mimeType: file.mimeType, sizeBytes: file.sizeBytes,
      }));
      const comment = await prisma.$transaction(async (tx) => {
        const created = await tx.communityComment.create({
          data: {
            authorId: userId,
            ...where,
            body: input.body,
            attachments: attachments as unknown as Prisma.InputJsonValue,
            scanStatus: status,
          },
          include: { author: { select: memberSelect } },
        });
        if (media.length > 0) {
          await tx.communityMedia.updateMany({
            where: { id: { in: media.map(file => file.id) }, ownerId: userId },
            data: { commentId: created.id },
          });
        }
        return created;
      });
      return { comment: serializeComment(comment) };
    });
  }

  app.get('/api/community/members/:id', async (request) => {
    const userId = await authenticate(request, false);
    const { id } = parseRequest(idParamsSchema, request.params);
    const member = await prisma.user.findFirst({
      where: { id, lockedAt: null },
      select: { ...memberSelect, bio: true, createdAt: true },
    });
    if (!member) throw new ApiError(404, 'COMMUNITY_MEMBER_NOT_FOUND', 'Profil nie istnieje.');
    const self = id === userId;
    const [publications, listings, commentCount, followers, following, isFollowing, ratings, downloads, saved, projectCount, communityProfile] = await Promise.all([
      prisma.communityProjectPublication.findMany({
        where: { ownerId: id },
        orderBy: { updatedAt: 'desc' },
        take: 50,
        select: { id: true, title: true, summary: true, kind: true, listingType: true, tags: true, createdAt: true },
      }),
      prisma.communityListing.findMany({
        where: { ownerId: id },
        orderBy: { createdAt: 'desc' },
        take: 50,
        select: { id: true, title: true, category: true, description: true, skills: true, price: true, workMode: true, createdAt: true },
      }),
      prisma.communityComment.count({ where: { authorId: id } }),
      prisma.communityFollow.count({ where: { followedId: id } }),
      prisma.communityFollow.count({ where: { followerId: id } }),
      self ? Promise.resolve(0) : prisma.communityFollow.count({ where: { followerId: userId, followedId: id } }),
      prisma.communityRating.aggregate({ where: { publication: { ownerId: id } }, _avg: { value: true }, _count: { _all: true } }),
      prisma.communityDownload.count({ where: { publication: { ownerId: id } } }),
      self
        ? prisma.communitySavedProject.findMany({
          where: { userId: id },
          orderBy: { createdAt: 'desc' },
          take: 50,
          select: { publication: { select: { id: true, title: true, summary: true, kind: true, tags: true } } },
        })
        : Promise.resolve([]),
      prisma.project.count({ where: { userId: id } }),
      prisma.communityProfile.findUnique({ where: { userId: id } }),
    ]);
    const ratingAverage = Math.round((ratings._avg.value ?? 0) * 10) / 10;
    const ratingCount = ratings._count._all;
    const cccBadges = [
      'Członek CCC',
      ...(member.identityLogin ? ['GitHub połączony'] : []),
      ...(member.bio?.trim() ? ['Profil uzupełniony'] : []),
      ...(projectCount >= 1 ? ['Projekt w CCC'] : []),
      ...(projectCount >= 5 ? ['Architekt CCC'] : []),
      ...(member.role === 'ADMIN' ? ['Opiekun CCC'] : []),
    ];
    const communityBadges = [
      ...(publications.length >= 1 ? ['Pierwszy projekt'] : []),
      ...(publications.length >= 3 ? ['Aktywny twórca'] : []),
      ...(publications.some(item => item.kind === 'OPEN_SOURCE') ? ['Open source'] : []),
      ...(listings.length >= 1 ? ['Pomocna dłoń'] : []),
      ...(commentCount >= 10 ? ['Aktywny komentator'] : []),
      ...(followers >= 10 ? ['Popularny twórca'] : []),
      ...(ratingCount >= 3 && ratingAverage >= 4.5 ? ['Wysoko oceniany'] : []),
      ...(downloads >= 100 ? ['100 pobrań'] : []),
      ...(saved.length >= 1 ? ['Kolekcjoner'] : []),
    ];
    return {
      profile: {
        ...publicMember(member),
        bio: member.bio,
        communityProfile,
        joinedAt: member.createdAt.toISOString(),
        isCurrentUser: self,
        isFollowing: isFollowing > 0,
        publications,
        listings,
        savedProjects: saved.map(item => item.publication),
        stats: {
          projectCount,
          publicationCount: publications.length,
          listingCount: listings.length,
          commentCount,
          followers,
          following,
          ratingAverage,
          ratingCount,
          downloads,
        },
        cccBadges,
        communityBadges,
      },
    };
  });

  app.put('/api/community/members/:id/follow', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idParamsSchema, request.params);
    if (id === userId) throw new ApiError(400, 'COMMUNITY_FOLLOW_SELF', 'Nie możesz obserwować samego siebie.');
    const member = await prisma.user.findFirst({ where: { id, lockedAt: null }, select: { id: true } });
    if (!member) throw new ApiError(404, 'COMMUNITY_MEMBER_NOT_FOUND', 'Profil nie istnieje.');
    await prisma.communityFollow.upsert({
      where: { followerId_followedId: { followerId: userId, followedId: id } },
      create: { followerId: userId, followedId: id },
      update: {},
    });
    return { following: true, followers: await prisma.communityFollow.count({ where: { followedId: id } }) };
  });

  app.delete('/api/community/members/:id/follow', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idParamsSchema, request.params);
    await prisma.communityFollow.deleteMany({ where: { followerId: userId, followedId: id } });
    return { following: false, followers: await prisma.communityFollow.count({ where: { followedId: id } }) };
  });
}
