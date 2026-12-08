import assert from 'node:assert/strict';
import test from 'node:test';
import Fastify from 'fastify';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { registerAnalysisRoutes } from './routes.ts';

test('FAQ exchange is persisted before returning the answer', async t => {
  const saved: { data: { userId: string; question: string; answer: string; source: string } }[] = [];
  const prisma = {
    workspaceAssistantLog: { create: async (data: typeof saved[number]) => { saved.push(data); } },
  } as unknown as PrismaClient;
  const app = Fastify();
  t.after(() => app.close());
  registerAnalysisRoutes(app, { prisma, enabled: () => false, authenticate: async () => 'user' });
  const response = await app.inject({
    method: 'POST', url: '/api/workspace/assistant/chat',
    payload: { message: 'Jak działa ta aplikacja?' },
  });
  assert.equal(response.statusCode, 200, response.body);
  assert.equal(saved.length, 1);
  assert.equal(saved[0]!.data.userId, 'user');
  assert.equal(saved[0]!.data.question, 'Jak działa ta aplikacja?');
  assert.equal(saved[0]!.data.answer, response.json().answer);
  assert.equal(saved[0]!.data.source, 'FAQ');
});
