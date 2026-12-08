import assert from 'node:assert/strict';
import test from 'node:test';
import Fastify from 'fastify';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import type { Antivirus } from '../security/antivirus.ts';
import { registerWorkspaceMaterialRoutes } from './materials.ts';

test('workspace project, message, revision and reference-image uploads scan before storage', async () => {
  const app = Fastify();
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ code: error.code });
    return reply.status(500).send({ message: error instanceof Error ? error.message : String(error) });
  });
  let transactions = 0;
  let scans = 0;
  const prisma = {
    $transaction: async () => { transactions += 1; throw new Error('must not store blocked file'); },
  } as unknown as PrismaClient;
  const antivirus = {
    scanFile: async () => { scans += 1; throw new ApiError(422, 'ANTIVIRUS_MALICIOUS', 'blocked'); },
  } as unknown as Antivirus;
  registerWorkspaceMaterialRoutes(app, {
    prisma, antivirus, authenticate: async () => 'user', encryptionKey: () => 'unused',
  });
  const id = `c${'a'.repeat(24)}`;
  for (const kind of ['projects', 'messages', 'revisions']) {
    const response = await app.inject({
      method: 'POST', url: `/api/workspace/${kind}/${id}/files?filename=test.txt`,
      headers: { 'content-type': 'application/octet-stream' }, payload: Buffer.from('file'),
    });
    assert.equal(response.statusCode, 422, response.body);
  }
  const response = await app.inject({
    method: 'POST', url: `/api/workspace/projects/${id}/brief-reference-images?filename=image.png`,
    headers: { 'content-type': 'application/octet-stream' },
    payload: Buffer.from([137, 80, 78, 71, 13, 10, 26, 10, 1]),
  });
  assert.equal(response.statusCode, 422, response.body);
  assert.equal(scans, 4);
  assert.equal(transactions, 0);
  await app.close();
});
