import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import type { FastifyInstance, FastifyRequest } from 'fastify';
import type { Antivirus } from '../security/antivirus.ts';
import { z } from 'zod';
import { Prisma, type PrismaClient } from '../generated/prisma/client.ts';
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

export const COMMUNITY_MEDIA_MAX_BYTES = 7 * 1024 * 1024;
export const COMMUNITY_VIDEO_MAX_BYTES = 30 * 1024 * 1024;
const MEDIA_BODY_LIMIT = Math.ceil(COMMUNITY_VIDEO_MAX_BYTES / 3) * 4 + 64 * 1024;
const MEDIA_DAILY_LIMIT = 80;

const IMAGE_TYPES = ['image/png', 'image/jpeg', 'image/gif', 'image/webp'] as const;
const VIDEO_TYPES = ['video/mp4', 'video/webm'] as const;
const DOCUMENT_TYPES = [
  'application/pdf',
  'text/plain',
  'text/markdown',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation',
] as const;
const MEDIA_TYPES = [...IMAGE_TYPES, ...VIDEO_TYPES, ...DOCUMENT_TYPES] as const;

export const PUBLICATION_KINDS = ['ANNOUNCEMENT', 'OPEN_SOURCE'] as const;
export const LISTING_TYPES = [
  'ADVERTISEMENT',
  'INVESTOR_SEARCH',
  'TEAM_SEARCH',
  'BETA_TESTERS',
  'PUBLISHER_SEARCH',
  'SHOWCASE',
] as const;
export const SECTION_KEYS = [
  'repository',
  'roadmap',
  'history',
  'team',
  'stats',
  'changelog',
  'techStack',
  'documents',
  'demo',
  'contact',
] as const;
const publicationRules = z.object({
  kinds: z.record(z.enum(PUBLICATION_KINDS), z.array(z.enum(LISTING_TYPES)).min(1)),
  types: z.record(z.enum(LISTING_TYPES), z.object({
    sections: z.array(z.enum(SECTION_KEYS)),
    required: z.array(z.enum(SECTION_KEYS)),
  }).strict()),
}).strict().parse(JSON.parse(readFileSync(
  new URL('../../mobile/assets/community_publication_rules.json', import.meta.url), 'utf8',
)));

export function communityPublicationPolicy(kind: typeof PUBLICATION_KINDS[number], listingType: typeof LISTING_TYPES[number]) {
  const rule = publicationRules.types[listingType];
  return {
    listingTypes: publicationRules.kinds[kind],
    sections: new Set<string>([...rule.sections, ...(kind === 'OPEN_SOURCE' ? ['repository'] : [])]),
    required: new Set<string>([...rule.required, ...(kind === 'OPEN_SOURCE' ? ['repository'] : [])]),
  };
}
const DOCUMENT_CATEGORIES = [
  'BUSINESS_PLAN',
  'PITCH_DECK',
  'MONETIZATION',
  'MARKET_ANALYSIS',
  'FINANCIAL_PLAN',
  'DEVELOPMENT_PLAN',
  'GAME_DESIGN',
  'MARKETING_PLAN',
  'LEGAL',
  'OTHER',
] as const;

const urlSchema = z.string().trim().max(2048).transform((value, context) => {
  const normalized = normalizeExternalUrl(value);
  if (!normalized) {
    context.addIssue({ code: 'custom', message: 'Link musi zaczynać się od http:// lub https://.' });
    return z.NEVER;
  }
  return normalized;
});
const httpsUrlSchema = urlSchema.refine(value => value.startsWith('https://'), 'Wymagany jest link HTTPS.');
const colorSchema = z.string().regex(/^#[0-9a-fA-F]{6}$/);
const idSchema = z.string().min(1).max(64);
const coordinate = z.number().finite().min(0).max(20000);
const sizeSchema = z.number().finite().min(24).max(20000);

const spanSchema = z.object({
  text: z.string().max(20000),
  bold: z.boolean().optional(),
  italic: z.boolean().optional(),
  underline: z.boolean().optional(),
  strike: z.boolean().optional(),
  font: z.string().max(40).optional(),
  size: z.number().min(8).max(96).optional(),
  color: colorSchema.optional(),
  highlight: colorSchema.optional(),
  link: urlSchema.optional(),
}).strict();

const blockBase = {
  id: z.string().regex(/^[A-Za-z0-9_-]{1,40}$/),
  x: coordinate,
  y: coordinate,
  width: sizeSchema,
  height: sizeSchema,
  z: z.number().int().min(0).max(1000).default(0),
};

const textBlockSchema = z.object({
  ...blockBase,
  type: z.literal('text'),
  align: z.enum(['left', 'center', 'right', 'justify']).default('left'),
  background: colorSchema.optional(),
  spans: z.array(spanSchema).max(2000),
}).strict();

const mediaBlockSchema = z.object({
  ...blockBase,
  type: z.enum(['image', 'gif', 'video']),
  mediaId: idSchema.optional(),
  url: httpsUrlSchema.optional(),
  caption: z.string().trim().max(300).optional(),
  link: urlSchema.optional(),
  fit: z.enum(['cover', 'contain']).default('cover'),
}).strict().refine(block => Boolean(block.mediaId) !== Boolean(block.url), 'Media wymagają pliku albo linku.');

const documentSchema = z.object({
  version: z.literal(1),
  canvasWidth: z.literal(1000),
  canvasHeight: z.number().finite().min(200).max(20000),
  background: colorSchema.optional(),
  blocks: z.array(z.union([textBlockSchema, mediaBlockSchema])).min(1).max(80),
}).strict().superRefine((document, context) => {
  const blocks = document.blocks as Array<z.infer<typeof textBlockSchema> | z.infer<typeof mediaBlockSchema>>;
  const textLength = blocks
    .filter((block): block is z.infer<typeof textBlockSchema> => block.type === 'text')
    .reduce((sum, block) => sum + block.spans.reduce((total, span) => total + span.text.length, 0), 0);
  if (textLength > 60000) context.addIssue({ code: 'custom', message: 'Opis jest zbyt długi.' });
  if (textLength === 0 && !blocks.some(block => block.type !== 'text')) {
    context.addIssue({ code: 'custom', message: 'Opis projektu nie może być pusty.' });
  }
  const ids = new Set(blocks.map(block => block.id));
  if (ids.size !== blocks.length) context.addIssue({ code: 'custom', message: 'Elementy opisu muszą mieć unikalne identyfikatory.' });
  for (const block of blocks) {
    if (block.x + block.width > 1000.5) context.addIssue({ code: 'custom', message: 'Element wychodzi poza szerokość płótna.' });
    if (block.y + block.height > document.canvasHeight + 0.5) {
      context.addIssue({ code: 'custom', message: 'Element wychodzi poza wysokość płótna.' });
    }
  }
});

const publicationSchema = z.object({
  projectId: idSchema,
  title: z.string().trim().min(3).max(120),
  summary: z.string().trim().max(400).default(''),
  kind: z.enum(PUBLICATION_KINDS),
  listingType: z.enum(LISTING_TYPES),
  document: documentSchema,
  sections: z.partialRecord(z.enum(SECTION_KEYS), z.boolean()).default({}),
  documents: z.array(z.object({
    title: z.string().trim().min(2).max(160),
    category: z.enum(DOCUMENT_CATEGORIES),
    description: z.string().trim().max(1000).default(''),
    mediaId: idSchema.optional(),
    url: httpsUrlSchema.optional(),
  }).strict().refine(document => Boolean(document.mediaId) !== Boolean(document.url), 'Dokument wymaga pliku albo linku.'))
    .max(20)
    .default([]),
  demo: z.object({
    url: httpsUrlSchema,
    platform: z.string().trim().max(60).default(''),
    version: z.string().trim().max(40).default(''),
    sizeLabel: z.string().trim().max(40).default(''),
    notes: z.string().trim().max(1000).default(''),
  }).strict().nullable().default(null),
  contact: z.object({
    email: z.email().max(200).optional(),
    website: urlSchema.optional(),
    note: z.string().trim().max(500).default(''),
  }).strict().nullable().default(null),
  tags: z.array(z.string().trim().min(1).max(32)).max(12).default([]),
}).strict().superRefine((value, context) => {
  const policy = communityPublicationPolicy(value.kind, value.listingType);
  if (!policy.listingTypes.includes(value.listingType)) {
    context.addIssue({ code: 'custom', path: ['listingType'], message: 'Typ ogłoszenia nie pasuje do rodzaju publikacji.' });
  }
  for (const key of SECTION_KEYS) {
    if (value.sections[key] && !policy.sections.has(key)) {
      context.addIssue({ code: 'custom', path: ['sections', key], message: 'Sekcja nie jest dostępna dla wybranego typu ogłoszenia.' });
    }
    if (policy.required.has(key) && !value.sections[key]) {
      context.addIssue({ code: 'custom', path: ['sections', key], message: 'Ta sekcja jest wymagana dla wybranego typu publikacji.' });
    }
  }
  if (value.sections.documents && value.documents.length === 0) {
    context.addIssue({ code: 'custom', path: ['documents'], message: 'Włączona sekcja dokumentów wymaga co najmniej jednego dokumentu.' });
  }
  if (!value.sections.documents && value.documents.length > 0) {
    context.addIssue({ code: 'custom', path: ['documents'], message: 'Dokumenty wymagają włączonej sekcji dokumentów.' });
  }
  if (value.sections.demo && !value.demo) {
    context.addIssue({ code: 'custom', path: ['demo'], message: 'Włączona sekcja demo wymaga linku do pobrania.' });
  }
  if (!value.sections.demo && value.demo) {
    context.addIssue({ code: 'custom', path: ['demo'], message: 'Demo wymaga włączonej sekcji demo.' });
  }
  if (value.sections.contact && !value.contact?.email && !value.contact?.website) {
    context.addIssue({ code: 'custom', path: ['contact'], message: 'Włączona sekcja kontaktu wymaga e-maila lub strony.' });
  }
  if (!value.sections.contact && value.contact) {
    context.addIssue({ code: 'custom', path: ['contact'], message: 'Dane kontaktowe wymagają włączonej sekcji kontaktu.' });
  }
});

const mediaUploadSchema = z.object({
  filename: z.string().trim().min(1).max(160).regex(/^[^\\/\0]+$/),
  mimeType: z.enum(MEDIA_TYPES),
  contentBase64: z.string().min(4).max(Math.ceil(COMMUNITY_VIDEO_MAX_BYTES / 3) * 4 + 4),
}).strict();
const idParamsSchema = z.object({ id: idSchema }).strict();
const projectParamsSchema = z.object({ projectId: idSchema }).strict();

function startsWith(bytes: Uint8Array, signature: number[], offset = 0) {
  return signature.every((value, index) => bytes[offset + index] === value);
}

export function contentMatchesType(bytes: Uint8Array, mimeType: string): boolean {
  switch (mimeType) {
    case 'image/png': return startsWith(bytes, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    case 'image/jpeg': return startsWith(bytes, [0xff, 0xd8, 0xff]);
    case 'image/gif': return startsWith(bytes, [0x47, 0x49, 0x46, 0x38]);
    case 'image/webp': return startsWith(bytes, [0x52, 0x49, 0x46, 0x46]) && startsWith(bytes, [0x57, 0x45, 0x42, 0x50], 8);
    case 'video/mp4': return startsWith(bytes, [0x66, 0x74, 0x79, 0x70], 4);
    case 'video/webm': return startsWith(bytes, [0x1a, 0x45, 0xdf, 0xa3]);
    case 'application/pdf': return startsWith(bytes, [0x25, 0x50, 0x44, 0x46, 0x2d]);
    case 'text/plain':
    case 'text/markdown': {
      try {
        new TextDecoder('utf-8', { fatal: true }).decode(bytes);
        return !bytes.includes(0);
      } catch {
        return false;
      }
    }
    default: return startsWith(bytes, [0x50, 0x4b, 0x03, 0x04]);
  }
}

const ownerSelect = { id: true, displayName: true, identityLogin: true, avatarUrl: true, role: true } as const;

function publicOwner(owner: { id: string; displayName: string | null; identityLogin: string | null; avatarUrl: string | null; role: string }) {
  return {
    id: owner.id,
    displayName: owner.displayName ?? owner.identityLogin ?? 'Twórca CCC',
    identityLogin: owner.identityLogin,
    avatarUrl: owner.avatarUrl,
    isAdmin: owner.role === 'ADMIN',
  };
}

type Publication = z.infer<typeof publicationSchema>;
type DocumentBlock = { type: string; mediaId?: string; url?: string; link?: string; spans?: Array<{ text: string; link?: string }> };

function collectLinks(publication: Publication, snapshot: Record<string, unknown>): Array<{ url: string; source: string }> {
  const links: Array<{ url: string; source: string }> = [];
  const add = (value: string | undefined | null, source: string) => {
    const url = value ? normalizeExternalUrl(value) : null;
    if (url) links.push({ url, source });
  };
  const blocks = publication.document.blocks as DocumentBlock[];
  for (const block of blocks) {
    if (block.type === 'text') {
      for (const span of block.spans ?? []) {
        add(span.link, 'Link w opisie');
        for (const url of extractUrls(span.text)) add(url, 'Adres w treści opisu');
      }
    } else {
      add(block.url, 'Media w opisie');
      add(block.link, 'Link mediów');
    }
  }
  for (const document of publication.documents) add(document.url, `Dokument: ${document.title}`);
  if (publication.demo) add(publication.demo.url, 'Demo do pobrania');
  add(publication.contact?.website, 'Strona kontaktowa');
  for (const url of extractUrls(publication.summary)) add(url, 'Adres w podsumowaniu');
  const repository = snapshot.repository as { url?: string } | undefined;
  add(repository?.url, 'Repozytorium');
  const addNestedLinks = (value: unknown, source: string): void => {
    if (typeof value === 'string') {
      for (const url of extractUrls(value)) add(url, source);
    } else if (Array.isArray(value)) {
      for (const item of value) addNestedLinks(item, source);
    } else if (value && typeof value === 'object') {
      for (const item of Object.values(value)) addNestedLinks(item, source);
    }
  };
  addNestedLinks(snapshot, 'Udostępniane dane projektu');
  addNestedLinks(publication.documents, 'Dokumenty');
  addNestedLinks(publication.contact, 'Kontakt');
  addNestedLinks(publication.demo, 'Demo');
  addNestedLinks(publication.title, 'Tytuł');
  addNestedLinks(publication.tags, 'Tagi');
  return links;
}

function mediaIds(publication: Publication): string[] {
  const ids = (publication.document.blocks as DocumentBlock[]).flatMap(block => (block.mediaId ? [block.mediaId] : []));
  for (const document of publication.documents) if (document.mediaId) ids.push(document.mediaId);
  return [...new Set(ids)];
}

function serializePublication(publication: {
  id: string; projectId: string; title: string; summary: string; kind: string; listingType: string;
  document: unknown; sections: unknown; snapshot: unknown; documents: unknown; demo: unknown; tags: string[];
  scanStatus: string; scanResults: unknown; createdAt: Date; updatedAt: Date;
  owner: Parameters<typeof publicOwner>[0];
  project: { name: string };
}) {
  return {
    id: publication.id,
    projectId: publication.projectId,
    projectName: publication.project.name,
    title: publication.title,
    summary: publication.summary,
    kind: publication.kind,
    listingType: publication.listingType,
    document: publication.document,
    sections: publication.sections,
    snapshot: publication.snapshot,
    documents: publication.documents,
    demo: publication.demo,
    tags: publication.tags,
    scanStatus: publication.scanStatus,
    scanResults: publication.scanResults,
    owner: publicOwner(publication.owner),
    createdAt: publication.createdAt.toISOString(),
    updatedAt: publication.updatedAt.toISOString(),
  };
}

const publicationInclude = { owner: { select: ownerSelect }, project: { select: { name: true } } } as const;

export async function buildProjectSnapshot(prisma: PrismaClient, userId: string, projectId: string) {
  const project = await prisma.project.findFirst({
    where: { id: projectId, userId, deletedAt: null },
    select: { id: true, name: true, description: true, repository: true, projectType: true },
  });
  if (!project) throw new ApiError(404, 'PROJECT_NOT_FOUND', 'Projekt nie istnieje lub nie należy do Ciebie.');
  const [teams, tasks, runs] = await Promise.all([
    prisma.team.findMany({
      where: { projectId, userId, deletedAt: null },
      select: { name: true, roadmap: true, bots: { select: { bot: { select: { name: true } } } } },
      take: 20,
    }),
    prisma.projectTask.findMany({
      where: { projectId, userId },
      select: { status: true },
    }),
    prisma.taskRun.findMany({
      where: { userId, task: { projectId } },
      orderBy: { createdAt: 'desc' },
      take: 40,
      select: {
        status: true, summary: true, pullRequestUrl: true, testsPassed: true, stack: true, finishedAt: true, createdAt: true,
        bot: { select: { name: true } },
        task: { select: { title: true } },
      },
    }),
  ]);
  const roadmap = teams.flatMap(team => (Array.isArray(team.roadmap) ? team.roadmap : []).map(item => {
    const record = item as Record<string, unknown>;
    return {
      team: team.name,
      title: String(record.title ?? ''),
      description: String(record.description ?? '').slice(0, 500),
      dueDate: typeof record.dueDate === 'string' ? record.dueDate : null,
      status: String(record.status ?? 'PLANNED'),
    };
  })).slice(0, 60);
  const counts = tasks.reduce<Record<string, number>>((result, task) => {
    result[task.status] = (result[task.status] ?? 0) + 1;
    return result;
  }, {});
  const repositoryUrl = project.repository
    ? (normalizeExternalUrl(project.repository) ?? normalizeExternalUrl(`https://github.com/${project.repository}`))
    : null;
  return {
    project,
    sections: {
      repository: repositoryUrl ? { name: project.repository, url: repositoryUrl } : null,
      roadmap,
      history: runs.map(run => ({
        bot: run.bot.name,
        task: run.task.title,
        status: run.status,
        summary: (run.summary ?? '').slice(0, 600),
        at: (run.finishedAt ?? run.createdAt).toISOString(),
      })),
      team: [...new Map(teams.map(team => [team.name, {
        name: team.name,
        bots: team.bots.map(member => member.bot.name),
      }])).values()],
      stats: {
        tasksTotal: tasks.length,
        tasksCompleted: counts.COMPLETED ?? 0,
        tasksInProgress: counts.IN_PROGRESS ?? 0,
        runs: runs.length,
        testsPassed: runs.filter(run => run.testsPassed === true).length,
      },
      changelog: runs
        .filter(run => run.pullRequestUrl)
        .map(run => ({ title: run.task.title, url: run.pullRequestUrl!, status: run.status }))
        .slice(0, 30),
      techStack: [...new Set(runs.map(run => run.stack).filter((stack): stack is string => Boolean(stack)))],
    },
  };
}

export function registerCommunityProjectRoutes(app: FastifyInstance, options: {
  prisma: PrismaClient;
  authenticate: (request: FastifyRequest, mutation: boolean) => Promise<string>;
  scanner: VirusTotalScanner;
  antivirus?: Antivirus;
}): void {
  const { prisma, authenticate, scanner } = options;

  app.post('/api/community/media', { bodyLimit: MEDIA_BODY_LIMIT }, async (request) => {
    const userId = await authenticate(request, true);
    const input = parseRequest(mediaUploadSchema, request.body);
    const content = Buffer.from(input.contentBase64, 'base64');
    const video = input.mimeType.startsWith('video/');
    if (content.byteLength === 0 || content.byteLength > (video ? COMMUNITY_VIDEO_MAX_BYTES : COMMUNITY_MEDIA_MAX_BYTES)) {
      throw new ApiError(
        413,
        'COMMUNITY_MEDIA_TOO_LARGE',
        video ? 'Wideo może mieć maksymalnie 30 MB.' : 'Plik może mieć maksymalnie 7 MB.',
      );
    }
    if (!contentMatchesType(content, input.mimeType)) {
      throw new ApiError(415, 'COMMUNITY_MEDIA_TYPE_MISMATCH', 'Zawartość pliku nie zgadza się z jego typem.');
    }
    const recent = await prisma.communityMedia.count({
      where: { ownerId: userId, createdAt: { gte: new Date(Date.now() - 24 * 60 * 60 * 1000) } },
    });
    if (recent >= MEDIA_DAILY_LIMIT) {
      throw new ApiError(429, 'COMMUNITY_MEDIA_LIMIT', 'Osiągnięto dzienny limit przesyłanych plików.');
    }
    if (options.antivirus) await options.antivirus.scanFile(content);
    const media = await prisma.communityMedia.create({
      data: {
        ownerId: userId,
        filename: input.filename,
        mimeType: input.mimeType,
        sizeBytes: content.byteLength,
        sha256: createHash('sha256').update(content).digest('hex'),
        content,
      },
      select: { id: true, filename: true, mimeType: true, sizeBytes: true },
    });
    return { media };
  });

  app.get('/api/community/media/:id', async (request, reply) => {
    const { id } = parseRequest(idParamsSchema, request.params);
    const media = await prisma.communityMedia.findUnique({
      where: { id },
      select: { filename: true, mimeType: true, content: true, sha256: true },
    });
    if (!media) throw new ApiError(404, 'COMMUNITY_MEDIA_NOT_FOUND', 'Plik nie istnieje.');
    const inline = media.mimeType.startsWith('image/') || media.mimeType.startsWith('video/');
    const safeName = media.filename.replace(/[^\w.\- ]+/g, '_');
    const body = Buffer.from(media.content);
    if (options.antivirus) await options.antivirus.scanFile(body);
    reply.header('accept-ranges', 'bytes');
    // Browsers seek in <video> through byte ranges.
    const range = /^bytes=(\d*)-(\d*)$/.exec(String(request.headers.range ?? '').trim());
    if (range && (range[1] || range[2])) {
      const size = body.byteLength;
      let start = range[1] ? Number(range[1]) : size - Number(range[2]);
      let end = range[1] && range[2] ? Number(range[2]) : size - 1;
      start = Math.max(0, start);
      end = Math.min(end, size - 1);
      if (start > end || start >= size) {
        return reply.status(416).header('content-range', `bytes */${size}`).send();
      }
      return reply
        .status(206)
        .header('content-type', media.mimeType)
        .header('content-range', `bytes ${start}-${end}/${size}`)
        .header('x-content-type-options', 'nosniff')
        .header('content-security-policy', "default-src 'none'; sandbox")
        .header('cross-origin-resource-policy', 'cross-origin')
        .header('cache-control', 'no-store')
        .header('etag', `"${media.sha256}"`)
        .send(body.subarray(start, end + 1));
    }
    return reply
      .header('content-type', media.mimeType)
      .header('x-content-type-options', 'nosniff')
      .header('content-security-policy', "default-src 'none'; sandbox")
      .header('cross-origin-resource-policy', 'cross-origin')
      .header('cache-control', 'no-store')
      .header('etag', `"${media.sha256}"`)
      .header('content-disposition', `${inline ? 'inline' : 'attachment'}; filename="${safeName}"`)
      .send(body);
  });

  app.get('/api/community/projects/preview/:projectId', async (request) => {
    const userId = await authenticate(request, false);
    const { projectId } = parseRequest(projectParamsSchema, request.params);
    const snapshot = await buildProjectSnapshot(prisma, userId, projectId);
    const existing = await prisma.communityProjectPublication.findUnique({
      where: { ownerId_projectId: { ownerId: userId, projectId } },
      include: publicationInclude,
    });
    return {
      project: snapshot.project,
      sections: snapshot.sections,
      scannerConfigured: scanner.configured,
      scanEnforced: options.antivirus ? await options.antivirus.enabled() : true,
      publication: existing ? serializePublication(existing) : null,
    };
  });

  app.get('/api/community/projects', async (request) => {
    await authenticate(request, false);
    const publications = await prisma.communityProjectPublication.findMany({
      orderBy: [{ updatedAt: 'desc' }, { id: 'desc' }],
      take: 100,
      include: publicationInclude,
    });
    return { publications: publications.map(serializePublication) };
  });

  app.get('/api/community/projects/published-ids', async (request) => {
    const userId = await authenticate(request, false);
    const publications = await prisma.communityProjectPublication.findMany({
      where: { ownerId: userId },
      select: { projectId: true },
    });
    return { projectIds: publications.map(publication => publication.projectId) };
  });

  app.get('/api/community/projects/:id', async (request) => {
    await authenticate(request, false);
    const { id } = parseRequest(idParamsSchema, request.params);
    const publication = await prisma.communityProjectPublication.findUnique({ where: { id }, include: publicationInclude });
    if (!publication) throw new ApiError(404, 'COMMUNITY_PUBLICATION_NOT_FOUND', 'Publikacja nie istnieje.');
    return { publication: serializePublication(publication) };
  });

  app.delete('/api/community/projects/:id', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idParamsSchema, request.params);
    const deleted = await prisma.$transaction(async (tx) => {
      const publication = await tx.communityProjectPublication.findFirst({ where: { id, ownerId: userId }, select: { id: true } });
      if (!publication) return false;
      await tx.communityMedia.deleteMany({ where: { publicationId: id, ownerId: userId } });
      await tx.communityProjectPublication.delete({ where: { id } });
      return true;
    });
    if (!deleted) throw new ApiError(404, 'COMMUNITY_PUBLICATION_NOT_FOUND', 'Publikacja nie istnieje.');
    return { deleted: true };
  });

  app.post('/api/community/projects', async (request) => {
    const userId = await authenticate(request, true);
    const input = parseRequest(publicationSchema, request.body);
    const snapshot = await buildProjectSnapshot(prisma, userId, input.projectId);
    const enabled = new Set(SECTION_KEYS.filter(key => input.sections[key]));
    const sharedSnapshot: Record<string, unknown> = {};
    for (const key of ['repository', 'roadmap', 'history', 'team', 'stats', 'changelog', 'techStack'] as const) {
      if (enabled.has(key)) sharedSnapshot[key] = snapshot.sections[key];
    }
    if (enabled.has('repository') && !snapshot.sections.repository) {
      throw new ApiError(400, 'COMMUNITY_REPOSITORY_MISSING', 'Projekt nie ma podłączonego repozytorium.');
    }

    const existing = await prisma.communityProjectPublication.findUnique({
      where: { ownerId_projectId: { ownerId: userId, projectId: input.projectId } },
      select: { id: true },
    });
    const ids = mediaIds(input);
    const media = ids.length === 0 ? [] : await prisma.communityMedia.findMany({
      where: {
        id: { in: ids },
        ownerId: userId,
        OR: [{ publicationId: null }, ...(existing ? [{ publicationId: existing.id }] : [])],
      },
      select: { id: true, filename: true, mimeType: true, sha256: true, content: true },
    });
    if (media.length !== ids.length) {
      throw new ApiError(400, 'COMMUNITY_MEDIA_NOT_FOUND', 'Niektóre pliki nie istnieją lub nie należą do Ciebie.');
    }

    const targets: ScanTarget[] = [
      ...collectLinks(input, sharedSnapshot).map(link => ({ kind: 'url' as const, target: link.url, source: link.source })),
      ...media.map(file => ({
        kind: 'file' as const,
        target: file.filename,
        source: 'Załączony plik',
        sha256: file.sha256,
        filename: file.filename,
        mimeType: file.mimeType,
        content: new Uint8Array(file.content),
      })),
    ];
    let results: ScanResult[];
    let scanStatus: 'CLEAN' | 'UNVERIFIED' = 'CLEAN';
    try {
      if (options.antivirus) {
        const scan = await options.antivirus.scanTargets(targets);
        results = scan.results;
        scanStatus = scan.status;
      } else {
        results = await scanner.scanAll(targets);
        requireCleanCommunityScan(results);
      }
    } catch (error) {
      if (error instanceof LinkScanLimitError) throw new ApiError(400, 'COMMUNITY_SCAN_LIMIT', error.message);
      throw error;
    }
    const data = {
      title: input.title,
      summary: input.summary,
      kind: input.kind,
      listingType: input.listingType,
      document: input.document as Prisma.InputJsonValue,
      sections: Object.fromEntries(SECTION_KEYS.map(key => [key, enabled.has(key)])),
      snapshot: {
        ...sharedSnapshot,
        ...(enabled.has('contact') && input.contact ? { contact: input.contact } : {}),
      },
      documents: enabled.has('documents') || input.listingType === 'INVESTOR_SEARCH' ? input.documents : [],
      demo: enabled.has('demo') && input.demo ? input.demo : undefined,
      tags: [...new Set(input.tags)],
      scanStatus,
      scanResults: results as unknown as Prisma.InputJsonValue,
    };
    const publication = await prisma.$transaction(async (tx) => {
      const saved = await tx.communityProjectPublication.upsert({
        where: { ownerId_projectId: { ownerId: userId, projectId: input.projectId } },
        create: { ownerId: userId, projectId: input.projectId, ...data, demo: data.demo ?? Prisma.DbNull },
        update: { ...data, demo: data.demo ?? Prisma.DbNull },
        include: publicationInclude,
      });
      if (ids.length > 0) {
        await tx.communityMedia.updateMany({
          where: { id: { in: ids }, ownerId: userId },
          data: { publicationId: saved.id },
        });
      }
      return saved;
    });
    return { publication: serializePublication(publication), scan: { status: scanStatus, results } };
  });
}
