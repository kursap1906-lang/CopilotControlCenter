import type { FastifyInstance, FastifyRequest } from 'fastify';
import { z } from 'zod';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError, parseRequest } from '../http/errors.ts';

const memberQuerySchema = z.object({
  query: z.string().trim().min(2).max(80),
}).strict();
const openConversationSchema = z.object({
  recipientId: z.string().min(1).max(64),
}).strict();
const sendMessageSchema = z.object({
  content: z.string().trim().min(1).max(4000),
}).strict();
const conversationParamsSchema = z.object({
  conversationId: z.string().min(1).max(64),
}).strict();

const memberSelect = {
  id: true,
  displayName: true,
  identityLogin: true,
  avatarUrl: true,
  role: true,
} as const;

function publicMember(member: {
  id: string;
  displayName: string | null;
  identityLogin: string | null;
  avatarUrl: string | null;
  role: string;
}) {
  return {
    id: member.id,
    displayName: member.displayName ?? member.identityLogin ?? 'Twórca CCC',
    identityLogin: member.identityLogin,
    avatarUrl: member.avatarUrl,
    isAdmin: member.role === 'ADMIN',
  };
}

function conversationWhere(userId: string, conversationId: string) {
  return {
    id: conversationId,
    OR: [{ participantOneId: userId }, { participantTwoId: userId }],
  };
}

export function registerCommunityMessageRoutes(app: FastifyInstance, options: {
  prisma: PrismaClient;
  authenticate: (request: FastifyRequest, mutation: boolean) => Promise<string>;
}): void {
  const { prisma, authenticate } = options;

  app.get('/api/community/members', async (request) => {
    const userId = await authenticate(request, false);
    const { query } = parseRequest(memberQuerySchema, request.query);
    const members = await prisma.user.findMany({
      where: {
        id: { not: userId },
        lockedAt: null,
        OR: [
          { displayName: { contains: query, mode: 'insensitive' } },
          { identityLogin: { contains: query, mode: 'insensitive' } },
        ],
      },
      orderBy: [{ displayName: 'asc' }, { id: 'asc' }],
      take: 20,
      select: memberSelect,
    });
    return { members: members.map(publicMember) };
  });

  app.get('/api/community/conversations', async (request) => {
    const userId = await authenticate(request, false);
    const conversations = await prisma.communityConversation.findMany({
      where: {
        OR: [{ participantOneId: userId }, { participantTwoId: userId }],
      },
      orderBy: [{ updatedAt: 'desc' }, { id: 'desc' }],
      take: 100,
      include: {
        participantOne: { select: memberSelect },
        participantTwo: { select: memberSelect },
        messages: {
          orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
          take: 1,
          select: { content: true, senderId: true, createdAt: true },
        },
        _count: {
          select: {
            messages: {
              where: { senderId: { not: userId }, readAt: null },
            },
          },
        },
      },
    });

    return {
      conversations: conversations.map((conversation) => ({
        id: conversation.id,
        participant: publicMember(
          conversation.participantOneId === userId
            ? conversation.participantTwo
            : conversation.participantOne,
        ),
        latestMessage: conversation.messages[0] ?? null,
        unreadCount: conversation._count.messages,
      })),
    };
  });

  app.post('/api/community/conversations', async (request) => {
    const userId = await authenticate(request, true);
    const { recipientId } = parseRequest(openConversationSchema, request.body);
    if (recipientId === userId) {
      throw new ApiError(400, 'INVALID_REQUEST', 'A conversation requires another member.');
    }

    const recipient = await prisma.user.findFirst({
      where: { id: recipientId, lockedAt: null },
      select: memberSelect,
    });
    if (!recipient) {
      throw new ApiError(404, 'COMMUNITY_MEMBER_NOT_FOUND', 'Community member was not found.');
    }

    const [participantOneId, participantTwoId] = [userId, recipientId].sort();
    const conversation = await prisma.communityConversation.upsert({
      where: { participantOneId_participantTwoId: { participantOneId, participantTwoId } },
      create: { participantOneId, participantTwoId },
      update: {},
    });
    return { conversation: { id: conversation.id, participant: publicMember(recipient) } };
  });

  app.get('/api/community/conversations/:conversationId/messages', async (request) => {
    const userId = await authenticate(request, false);
    const { conversationId } = parseRequest(conversationParamsSchema, request.params);
    const conversation = await prisma.communityConversation.findFirst({
      where: conversationWhere(userId, conversationId),
      select: { id: true },
    });
    if (!conversation) {
      throw new ApiError(404, 'COMMUNITY_CONVERSATION_NOT_FOUND', 'Conversation was not found.');
    }

    const messages = await prisma.communityMessage.findMany({
      where: { conversationId },
      orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
      take: 100,
      select: {
        id: true,
        senderId: true,
        content: true,
        readAt: true,
        createdAt: true,
      },
    });
    return { messages: messages.reverse() };
  });

  app.post('/api/community/conversations/:conversationId/messages', async (request) => {
    const userId = await authenticate(request, true);
    const { conversationId } = parseRequest(conversationParamsSchema, request.params);
    const { content } = parseRequest(sendMessageSchema, request.body);

    const message = await prisma.$transaction(async (transaction) => {
      const conversation = await transaction.communityConversation.findFirst({
        where: conversationWhere(userId, conversationId),
        select: { id: true },
      });
      if (!conversation) {
        throw new ApiError(404, 'COMMUNITY_CONVERSATION_NOT_FOUND', 'Conversation was not found.');
      }

      const created = await transaction.communityMessage.create({
        data: { conversationId, senderId: userId, content },
        select: { id: true, senderId: true, content: true, readAt: true, createdAt: true },
      });
      await transaction.communityConversation.update({
        where: { id: conversationId },
        data: { updatedAt: created.createdAt },
      });
      return created;
    });
    return { message };
  });

  app.post('/api/community/conversations/:conversationId/read', async (request) => {
    const userId = await authenticate(request, true);
    const { conversationId } = parseRequest(conversationParamsSchema, request.params);
    const conversation = await prisma.communityConversation.findFirst({
      where: conversationWhere(userId, conversationId),
      select: { id: true },
    });
    if (!conversation) {
      throw new ApiError(404, 'COMMUNITY_CONVERSATION_NOT_FOUND', 'Conversation was not found.');
    }

    await prisma.communityMessage.updateMany({
      where: { conversationId, senderId: { not: userId }, readAt: null },
      data: { readAt: new Date() },
    });
    return { ok: true };
  });
}
