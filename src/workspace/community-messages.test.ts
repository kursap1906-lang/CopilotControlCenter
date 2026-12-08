import assert from 'node:assert/strict';
import test from 'node:test';
import Fastify, {
  type FastifyInstance,
  type FastifyReply,
  type FastifyRequest,
} from 'fastify';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { registerCommunityMessageRoutes } from './community-messages.ts';

function registerErrorHandler(app: FastifyInstance): void {
  app.setErrorHandler((error: Error, _request: FastifyRequest, reply: FastifyReply) => {
    if (error instanceof ApiError) {
      return reply.status(error.statusCode).send({
        error: { code: error.code, message: error.message },
      });
    }
    return reply.status(500).send({ error: { code: 'INTERNAL', message: 'Unexpected error.' } });
  });
}

test('community member search returns public profiles only and excludes the current user', async () => {
  const app = Fastify();
  let userQuery: unknown;
  const prisma = {
    user: {
      findMany: async (query: unknown) => {
        userQuery = query;
        return [{
          id: 'member-2',
          displayName: 'Maja',
          identityLogin: 'maja',
          avatarUrl: null,
          role: 'ADMIN',
        }];
      },
    },
  } as unknown as PrismaClient;
  registerCommunityMessageRoutes(app, {
    prisma,
    authenticate: async (_request, mutation) => {
      assert.equal(mutation, false);
      return 'member-1';
    },
  });

  const response = await app.inject({
    method: 'GET',
    url: '/api/community/members?query=ma',
  });
  assert.equal(response.statusCode, 200);
  assert.deepEqual(response.json(), {
    members: [{
      id: 'member-2',
      displayName: 'Maja',
      identityLogin: 'maja',
      avatarUrl: null,
      isAdmin: true,
    }],
  });
  assert.match(JSON.stringify(userQuery), /"not":"member-1"/);
  assert.doesNotMatch(JSON.stringify(userQuery), /email/);
  await app.close();
});

test('sending a community message requires membership and persists the message', async () => {
  const app = Fastify();
  registerErrorHandler(app);
  let messageCreate: unknown;
  let updatedConversation: unknown;
  const transaction = {
    communityConversation: {
      findFirst: async (query: { where: { id: string } }) =>
        query.where.id === 'conversation-1' ? { id: 'conversation-1' } : null,
      update: async (input: unknown) => {
        updatedConversation = input;
      },
    },
    communityMessage: {
      create: async (input: unknown) => {
        messageCreate = input;
        return {
          id: 'message-1',
          senderId: 'member-1',
          content: 'Cześć',
          readAt: null,
          createdAt: new Date('2026-11-04T12:00:00.000Z'),
        };
      },
    },
  };
  const prisma = {
    communityConversation: {
      findFirst: async () => null,
    },
    $transaction: async <T>(run: (tx: typeof transaction) => Promise<T>) =>
      run(transaction),
  } as unknown as PrismaClient;
  const authCalls: boolean[] = [];
  registerCommunityMessageRoutes(app, {
    prisma,
    authenticate: async (_request, mutation) => {
      authCalls.push(mutation);
      return 'member-1';
    },
  });

  const response = await app.inject({
    method: 'POST',
    url: '/api/community/conversations/conversation-1/messages',
    payload: { content: '  Cześć  ' },
  });
  assert.equal(response.statusCode, 200);
  assert.equal(response.json().message.content, 'Cześć');
  assert.deepEqual(authCalls, [true]);
  assert.match(JSON.stringify(messageCreate), /"senderId":"member-1"/);
  assert.match(JSON.stringify(updatedConversation), /"id":"conversation-1"/);

  const denied = await app.inject({
    method: 'GET',
    url: '/api/community/conversations/not-a-member/messages',
  });
  assert.equal(denied.statusCode, 404);
  assert.equal(denied.json().error.code, 'COMMUNITY_CONVERSATION_NOT_FOUND');
  await app.close();
});
