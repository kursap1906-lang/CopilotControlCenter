import type { FastifyInstance, FastifyRequest } from 'fastify';
import type { Antivirus } from '../security/antivirus.ts';
import { z } from 'zod';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError, parseRequest } from '../http/errors.ts';
import { extractUrls, LinkScanLimitError, normalizeExternalUrl, requireCleanCommunityScan, type VirusTotalScanner } from './community-link-scanner.ts';

const idParams = z.object({ id: z.string().min(1).max(64) }).strict();
const messageSchema = z.object({ content: z.string().trim().min(1).max(2000) }).strict();
const banSchema = z.object({
  reason: z.string().trim().min(1).max(500),
  durationHours: z.number().int().min(1).max(8760).nullable(),
}).strict();
const profileSchema = z.object({
  skills: z.array(z.string().trim().min(1).max(40)).max(20),
  interests: z.array(z.string().trim().min(1).max(40)).max(20),
  portfolioUrl: z.url().max(2048).refine(value => normalizeExternalUrl(value)?.startsWith('https://') === true).nullable(),
  websiteUrl: z.url().max(2048).refine(value => normalizeExternalUrl(value)?.startsWith('https://') === true).nullable(),
  availability: z.enum(['NOT_SPECIFIED', 'AVAILABLE', 'OPEN_TO_OFFERS', 'UNAVAILABLE']),
  contactNote: z.string().trim().max(500),
}).strict();
const authorSelect = { id: true, displayName: true, identityLogin: true, avatarUrl: true, role: true } as const;

export function registerCommunityChatRoutes(app: FastifyInstance, options: {
  prisma: PrismaClient;
  authenticate: (request: FastifyRequest, mutation: boolean) => Promise<string>;
  scanner: VirusTotalScanner;
  antivirus?: Antivirus;
}): void {
  const { prisma, authenticate, scanner } = options;
  async function admin(userId: string) {
    const user = await prisma.user.findUnique({ where: { id: userId }, select: { role: true, lockedAt: true } });
    if (!user || user.lockedAt || user.role !== 'ADMIN') throw new ApiError(403, 'ADMIN_REQUIRED', 'Ta operacja wymaga roli administratora.');
  }
  async function scan(texts: string[]) {
    const urls = [...new Set(texts.flatMap(extractUrls).map(normalizeExternalUrl).filter((value): value is string => value !== null))];
    try {
      if (options.antivirus) {
        await options.antivirus.scanTargets(urls.map(url => ({ kind: 'url' as const, target: url, source: 'Czat lub profil Community' })));
        return;
      }
      requireCleanCommunityScan(await scanner.scanAll(urls.map(url => ({ kind: 'url' as const, target: url, source: 'Czat lub profil Community' }))), 'Community');
    } catch (error) {
      if (error instanceof LinkScanLimitError) throw new ApiError(400, 'COMMUNITY_SCAN_LIMIT', error.message);
      throw error;
    }
  }
  app.get('/api/community/chat', async request => {
    const userId = await authenticate(request, false);
    const [messages, ban] = await Promise.all([
      prisma.communityChatMessage.findMany({ orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: 100, include: { author: { select: authorSelect } } }),
      prisma.communityChatBan.findUnique({ where: { userId } }),
    ]);
    return {
      messages: messages.reverse().map(message => ({
        id: message.id, content: message.content, createdAt: message.createdAt,
        author: { id: message.author.id, displayName: message.author.displayName ?? message.author.identityLogin ?? 'Twórca CCC', avatarUrl: message.author.avatarUrl, isAdmin: message.author.role === 'ADMIN' },
      })),
      ban: ban && (!ban.expiresAt || ban.expiresAt > new Date()) ? { reason: ban.reason, expiresAt: ban.expiresAt } : null,
    };
  });
  app.post('/api/community/chat', async request => {
    const userId = await authenticate(request, true);
    const { content } = parseRequest(messageSchema, request.body);
    const currentBan = await prisma.communityChatBan.findUnique({ where: { userId } });
    if (currentBan && (!currentBan.expiresAt || currentBan.expiresAt > new Date())) {
      throw new ApiError(403, 'COMMUNITY_CHAT_BANNED', `Masz blokadę czatu: ${currentBan.reason}`);
    }
    await scan([content]);
    const message = await prisma.$transaction(async tx => {
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${userId}))`;
      const ban = await tx.communityChatBan.findUnique({ where: { userId } });
      if (ban && (!ban.expiresAt || ban.expiresAt > new Date())) throw new ApiError(403, 'COMMUNITY_CHAT_BANNED', `Masz blokadę czatu: ${ban.reason}`);
      const count = await tx.communityChatMessage.count({ where: { authorId: userId, createdAt: { gte: new Date(Date.now() - 60000) } } });
      if (count >= 20) throw new ApiError(429, 'COMMUNITY_CHAT_RATE_LIMIT', 'Zbyt wiele wiadomości. Spróbuj ponownie za minutę.');
      return tx.communityChatMessage.create({ data: { authorId: userId, content }, select: { id: true } });
    });
    return { id: message.id };
  });
  app.delete('/api/community/chat/:id', async request => {
    const userId = await authenticate(request, true);
    await admin(userId);
    const { id } = parseRequest(idParams, request.params);
    await prisma.$transaction(async tx => {
      const message = await tx.communityChatMessage.findUnique({ where: { id }, select: { id: true, authorId: true } });
      if (!message) throw new ApiError(404, 'COMMUNITY_CHAT_MESSAGE_NOT_FOUND', 'Wiadomość nie istnieje.');
      await tx.communityChatMessage.delete({ where: { id } });
      await tx.auditEvent.create({ data: { userId, action: 'COMMUNITY_CHAT_MESSAGE_DELETED', targetType: 'CommunityChatMessage', targetId: id, details: { authorId: message.authorId } } });
    });
    return { ok: true };
  });
  app.get('/api/community/chat/bans', async request => {
    const userId = await authenticate(request, false);
    await admin(userId);
    const bans = await prisma.communityChatBan.findMany({
      where: { OR: [{ expiresAt: null }, { expiresAt: { gt: new Date() } }] },
      orderBy: { createdAt: 'desc' }, take: 200,
      include: { user: { select: authorSelect } },
    });
    return { bans: bans.map(ban => ({
      userId: ban.userId, displayName: ban.user.displayName ?? ban.user.identityLogin ?? 'Twórca CCC',
      reason: ban.reason, expiresAt: ban.expiresAt,
    })) };
  });
  app.put('/api/community/chat/bans/:id', async request => {
    const adminId = await authenticate(request, true);
    await admin(adminId);
    const { id } = parseRequest(idParams, request.params);
    const { reason, durationHours } = parseRequest(banSchema, request.body);
    const target = await prisma.user.findFirst({ where: { id, lockedAt: null }, select: { role: true } });
    if (!target) throw new ApiError(404, 'COMMUNITY_MEMBER_NOT_FOUND', 'Użytkownik nie istnieje.');
    if (target.role === 'ADMIN') throw new ApiError(403, 'COMMUNITY_CHAT_ADMIN_BAN', 'Nie można zablokować administratora.');
    const expiresAt = durationHours === null ? null : new Date(Date.now() + durationHours * 3600000);
    await prisma.$transaction(async tx => {
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${id}))`;
      await tx.communityChatBan.upsert({ where: { userId: id }, create: { userId: id, adminId, reason, expiresAt }, update: { adminId, reason, expiresAt, createdAt: new Date() } });
      await tx.auditEvent.create({ data: { userId: adminId, action: 'COMMUNITY_CHAT_BANNED', targetType: 'User', targetId: id, details: { reason, expiresAt: expiresAt?.toISOString() ?? null } } });
    });
    return { ok: true };
  });
  app.delete('/api/community/chat/bans/:id', async request => {
    const adminId = await authenticate(request, true);
    await admin(adminId);
    const { id } = parseRequest(idParams, request.params);
    await prisma.$transaction(async tx => {
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${id}))`;
      const deleted = await tx.communityChatBan.deleteMany({ where: { userId: id } });
      if (deleted.count === 0) throw new ApiError(404, 'COMMUNITY_CHAT_BAN_NOT_FOUND', 'Brak blokady tego użytkownika.');
      await tx.auditEvent.create({ data: { userId: adminId, action: 'COMMUNITY_CHAT_UNBANNED', targetType: 'User', targetId: id } });
    });
    return { ok: true };
  });
  app.get('/api/community/profile', async request => {
    const userId = await authenticate(request, false);
    return { profile: await prisma.communityProfile.findUnique({ where: { userId } }) };
  });
  app.put('/api/community/profile', async request => {
    const userId = await authenticate(request, true);
    const data = parseRequest(profileSchema, request.body);
    await scan([data.portfolioUrl ?? '', data.websiteUrl ?? '', data.contactNote, ...data.skills, ...data.interests]);
    const profile = await prisma.communityProfile.upsert({ where: { userId }, create: { userId, ...data }, update: data });
    return { profile };
  });
}
