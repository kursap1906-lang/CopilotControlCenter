import assert from 'node:assert/strict';
import test from 'node:test';
import Fastify from 'fastify';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { registerWorkspaceCalendarRoutes } from './calendar.ts';

test('calendar returns user activities in the saved timezone with charged AI credits', async () => {
  const app = Fastify();
  const teamRun = {
    repository: 'owner/repo',
    accountId: 'account',
    baseBranch: 'main',
    baseSha: 'a'.repeat(40),
    testBranch: 'test',
    leaderBotId: 'leader',
    leaderBranch: 'leader',
    phase: 'WORK',
    items: [],
    events: [{ at: '2026-03-03T10:00:00.000Z', message: 'Wysłano zadanie do bota.' }],
  };
  const prisma = {
    workSchedule: {
      findUnique: async () => ({ timezone: 'Europe/Warsaw' }),
    },
    aiAnalysis: {
      findMany: async () => [
        {
          id: 'analysis-1',
          kind: 'PROJECT_BRIEF',
          status: 'COMPLETED',
          createdAt: new Date('2026-03-01T23:30:00.000Z'),
          estimatedCostMicros: 460002,
          walletReservation: true,
          team: null,
          project: { name: 'Portal' },
        },
        {
          id: 'analysis-2',
          kind: 'TEAM_TASKS',
          status: 'COMPLETED',
          createdAt: new Date('2026-03-31T23:30:00.000Z'),
          estimatedCostMicros: 1000,
          walletReservation: true,
          team: { name: 'Alpha' },
          project: null,
        },
      ],
    },
    teamExecution: {
      findMany: async () => [{
        id: 'run-1',
        data: teamRun,
        team: { name: 'Alpha' },
      }],
    },
  } as unknown as PrismaClient;
  registerWorkspaceCalendarRoutes(app, {
    prisma,
    authenticate: async () => 'user-1',
  });

  const response = await app.inject({
    method: 'GET',
    url: '/api/workspace/calendar?from=2026-03-01&to=2026-03-31',
  });
  const body = response.json();
  await app.close();

  assert.equal(response.statusCode, 200);
  assert.equal(body.timezone, 'Europe/Warsaw');
  assert.equal(body.truncated, false);
  assert.deepEqual(
    body.activities.map((activity: { kind: string; date: string; credits: number | null }) => ({
      kind: activity.kind,
      date: activity.date,
      credits: activity.credits,
    })),
    [
      { kind: 'PROJECT_BRIEF', date: '2026-03-02', credits: 461 },
      { kind: 'TEAM_ACTIVITY', date: '2026-03-03', credits: null },
    ],
  );
  assert.match(body.activities[0].title, /PDF/);
  assert.match(body.activities[1].detail, /Wysłano zadanie/);
});

test('calendar rejects invalid and excessively broad date ranges', async () => {
  const app = Fastify();
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ error: { code: error.code } });
    throw error;
  });
  const prisma = {
    workSchedule: { findUnique: async () => null },
    aiAnalysis: { findMany: async () => [] },
    teamExecution: { findMany: async () => [] },
  } as unknown as PrismaClient;
  registerWorkspaceCalendarRoutes(app, {
    prisma,
    authenticate: async () => 'user-1',
  });

  const invalidDate = await app.inject({
    method: 'GET',
    url: '/api/workspace/calendar?from=2026-02-30&to=2026-03-01',
  });
  const broadRange = await app.inject({
    method: 'GET',
    url: '/api/workspace/calendar?from=2026-01-01&to=2026-03-31',
  });
  await app.close();

  assert.equal(invalidDate.statusCode, 400);
  assert.equal(broadRange.statusCode, 400);
});
