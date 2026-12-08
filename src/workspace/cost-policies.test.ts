import assert from 'node:assert/strict';
import test from 'node:test';
import Fastify from 'fastify';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { registerWorkspaceCostRoutes } from './costs.ts';

for (const policy of ['sdk-policy', 'openai-policy']) {
  test(`${policy} retires currency caps without reading or updating accounting`, async (context) => {
    const app = Fastify();
    context.after(() => app.close());
    let authenticated = false;
    registerWorkspaceCostRoutes(app, {
      prisma: new Proxy({}, {
        get() { throw new Error('Retired policy must not access accounting'); },
      }) as PrismaClient,
      authenticate: async (_request, mutation) => {
        assert.equal(mutation, true);
        authenticated = true;
        return 'fixture-user';
      },
      metadataEnabled: false,
    });
    app.setErrorHandler((error, _request, reply) => {
      if (!(error instanceof ApiError)) throw error;
      return reply.code(error.statusCode).send({ code: error.code, message: error.message });
    });
    const response = await app.inject({
      method: 'POST', url: `/api/workspace/costs/${policy}`,
      payload: { monthlyExtraLimitMinor: 99999, updatedAt: null },
    });
    assert.equal(authenticated, true);
    assert.equal(response.statusCode, 410);
    assert.equal(response.json().code, 'AI_LIMITS_REPLACED_BY_TOKENS');
    assert.match(response.json().message, /tokenów/);
    assert.doesNotMatch(response.json().message, /USD|\$/);
  });
}
