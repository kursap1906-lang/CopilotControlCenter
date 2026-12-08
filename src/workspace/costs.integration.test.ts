import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import test from 'node:test';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import { createApp } from '../app.ts';
import { parseConfig } from '../config.ts';

test('cost estimate persists manual amounts, isolates users and resets only monthly extras', async (context) => {
  const databaseUrl = process.env.COSTS_TEST_DATABASE_URL;
  if (!databaseUrl) throw new Error('Set COSTS_TEST_DATABASE_URL to the disposable cost_estimate_test database.');
  const url = new URL(databaseUrl);
  if (url.hostname !== '127.0.0.1' || url.pathname !== '/cost_estimate_test') {
    throw new Error('Refusing to run outside the disposable localhost cost_estimate_test database.');
  }
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  const app = createApp({
    prisma,
    config: parseConfig({
      NODE_ENV: 'test',
      DATABASE_URL: databaseUrl,
      APP_ORIGIN: 'http://workspace.example.test',
      APP_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString('base64url'),
    }),
  });
  context.after(async () => {
    await app.close();
    await prisma.$disconnect();
  });
  const register = async () => {
    const response = await app.inject({
      method: 'POST', url: '/api/auth/register',
      payload: { email: `${randomUUID()}@cost.example.test`, password: 'Fixture-password-12345' },
    });
    assert.equal(response.statusCode, 201, response.body);
    const body = response.json<{ user: { id: string }; sessionToken: string; csrfToken: string }>();
    return {
      userId: body.user.id,
      headers: { authorization: `Bearer ${body.sessionToken}`, 'x-csrf-token': body.csrfToken },
    };
  };
  const alice = await register(), bob = await register();
  const month = new Date().toISOString().slice(0, 7);
  const read = async (headers = alice.headers) => {
    const response = await app.inject({ method: 'GET', url: '/api/workspace/costs', headers });
    assert.equal(response.statusCode, 200, response.body);
    return response.json();
  };
  assert.deepEqual((await read()).estimate, {
    monthlyLicenseMinor: null, extraUsageMinor: null, month, updatedAt: null,
  });
  const payload = { monthlyLicenseMinor: 10000, extraUsageMinor: 1234, month, updatedAt: null };
  const save = async (input: Record<string, unknown>, headers = alice.headers) => app.inject({
    method: 'POST', url: '/api/workspace/costs/estimate', headers, payload: input,
  });
  const unauthenticated = await app.inject({
    method: 'POST', url: '/api/workspace/costs/estimate', payload,
  });
  assert.equal(unauthenticated.statusCode, 401);
  for (const invalid of [
    { monthlyLicenseMinor: -1 }, { extraUsageMinor: 1.5 },
    { monthlyLicenseMinor: 100000001 }, { extraUsageMinor: '12.34' },
    { month: '2026-13' },
  ]) {
    const response = await save({ ...payload, ...invalid });
    assert.equal(response.statusCode, 400, response.body);
  }
  const staleMonth = await save({ ...payload, month: '2000-01' });
  assert.equal(staleMonth.statusCode, 409);
  assert.equal(staleMonth.json().error.code, 'COST_ESTIMATE_MONTH_CHANGED');

  const saved = await save(payload);
  assert.equal(saved.statusCode, 200, saved.body);
  const version = saved.json().estimate.updatedAt;
  assert.equal(typeof version, 'string');
  assert.deepEqual((await read()).estimate, { ...payload, updatedAt: version });
  const stored = await prisma.sdkCostPolicy.findUniqueOrThrow({ where: { userId: alice.userId } });
  assert.equal(stored.monthlyLicenseMinor, 10000);
  assert.equal(stored.extraUsageMinor, 1234);
  assert.equal(stored.extraUsageMonth, month);
  assert.equal(stored.monthlyExtraLimitMinor, 0);
  assert.equal((await read(bob.headers)).estimate.monthlyLicenseMinor, null);
  assert.equal((await read(bob.headers)).estimate.extraUsageMinor, null);
  const stale = await save(payload);
  assert.equal(stale.statusCode, 409);
  assert.equal(stale.json().error.code, 'COST_ESTIMATE_CHANGED');

  const limit = await app.inject({
    method: 'POST', url: '/api/workspace/costs/sdk-policy', headers: alice.headers,
    payload: { monthlyExtraLimitMinor: 99999, updatedAt: version },
  });
  assert.equal(limit.statusCode, 410, limit.body);
  assert.equal(limit.json().error.code, 'AI_LIMITS_REPLACED_BY_TOKENS');
  assert.equal((await read()).estimate.updatedAt, version);
  const estimate = (await read()).estimate;
  assert.equal(estimate.monthlyLicenseMinor, 10000);
  assert.equal(estimate.extraUsageMinor, 1234);
  const zero = await save({
    ...payload, monthlyLicenseMinor: 0, extraUsageMinor: 0, updatedAt: estimate.updatedAt,
  });
  assert.equal(zero.statusCode, 200, zero.body);
  assert.equal((await read()).estimate.extraUsageMinor, 0);
  assert.equal((await read()).sdk.policy.monthlyExtraLimitMinor, 0);

  await prisma.sdkCostPolicy.update({
    where: { userId: alice.userId },
    data: { monthlyLicenseMinor: 10000, extraUsageMinor: 5000, extraUsageMonth: '2000-01' },
  });
  const nextMonth = (await read()).estimate;
  assert.equal(nextMonth.monthlyLicenseMinor, 10000);
  assert.equal(nextMonth.extraUsageMinor, null);
  assert.equal(nextMonth.month, month);

  await prisma.aiBudgetPeriod.upsert({ where: { month }, create: { month }, update: {} });
  const previousMonth = new Date(
    Date.UTC(new Date().getUTCFullYear(), new Date().getUTCMonth() - 1, 1),
  ).toISOString().slice(0, 7);
  await prisma.aiBudgetPeriod.upsert({
    where: { month: previousMonth },
    create: { month: previousMonth },
    update: {},
  });
  await prisma.aiAnalysis.create({
    data: {
      userId: alice.userId, kind: 'DIAGNOSTIC', status: 'COMPLETED', requestKey: randomUUID(),
      inputFingerprint: 'c'.repeat(64), model: 'fixture', budgetMonth: previousMonth,
      estimatedCostMicros: 1500000, reservedCostMicros: 1500000,
    },
  });
  await prisma.aiAnalysis.create({
    data: {
      userId: alice.userId, kind: 'DIAGNOSTIC', status: 'COMPLETED', requestKey: randomUUID(),
      inputFingerprint: 'a'.repeat(64), model: 'fixture', budgetMonth: month,
      estimatedCostMicros: 2750000, reservedCostMicros: 2750000,
      createdAt: new Date(Date.now() - 24 * 60 * 60 * 1000),
      finishedAt: new Date(Date.now() - 24 * 60 * 60 * 1000),
    },
  });
  await prisma.aiAnalysis.create({
    data: {
      userId: alice.userId, kind: 'DIAGNOSTIC', status: 'UNKNOWN', requestKey: randomUUID(),
      inputFingerprint: 'b'.repeat(64), model: 'fixture', budgetMonth: month,
      reservedCostMicros: 1000000,
    },
  });
  const usage = await read();
  assert.equal(usage.openai.spentMicros, 2750000);
  assert.equal(usage.openai.reservedMicros, 1000000);
  assert.equal(usage.openai.unknownCount, 1);
  assert.deepEqual(usage.openai.monthlyHistory, [
    { month: previousMonth, spentMicros: 1500000, actionCount: 1 },
    { month, spentMicros: 2750000, actionCount: 2 },
  ]);
  assert.deepEqual(usage.openai.completedWorkByKind, [
    { kind: 'DIAGNOSTIC', spentMicros: 2750000, actionCount: 1 },
  ]);
  assert.equal((await read(bob.headers)).openai.spentMicros, 0);
  assert.deepEqual((await read(bob.headers)).openai.monthlyHistory, []);
  assert.equal((await read(bob.headers)).openai.forecast.nextMonthMicros, null);

  const project = await prisma.project.create({ data: { userId: alice.userId, name: 'Forecast project' } });
  const team = await prisma.team.create({
    data: { userId: alice.userId, projectId: project.id, name: 'Forecast Alpha' },
  });
  const baseline = await read();
  assert.equal(baseline.openai.forecast.nextMonthMicros, null);
  assert.deepEqual(baseline.openai.forecast.missingTeamNames, ['Forecast Alpha']);
  const now = new Date();
  const providerStartedAt = new Date(Date.UTC(
    now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() - 7, 8,
  ));
  await prisma.aiAnalysis.create({
    data: {
      userId: alice.userId, teamId: team.id, projectId: project.id,
      kind: 'TEAM_COORDINATION', status: 'COMPLETED', requestKey: randomUUID(),
      inputFingerprint: 'd'.repeat(64), model: 'fixture', budgetMonth: month,
      estimatedCostMicros: 100000, reservedCostMicros: 100000,
      createdAt: providerStartedAt, providerStartedAt,
      finishedAt: new Date(providerStartedAt.getTime() + 10 * 60 * 1000),
    },
  });
  await prisma.workSchedule.upsert({
    where: { userId: alice.userId },
    create: {
      userId: alice.userId, enabled: true, timezone: 'Europe/Warsaw',
      windows: [0, 1, 2, 3].map(day => ({ day, start: '08:00', end: '18:00' })),
      exceptions: [], allTeams: true,
    },
    update: {
      enabled: true, timezone: 'Europe/Warsaw',
      windows: [0, 1, 2, 3].map(day => ({ day, start: '08:00', end: '18:00' })),
      exceptions: [], allTeams: true, teamSchedules: {},
    },
  });
  const calibrated = await read();
  assert.equal(calibrated.openai.forecast.method, 'OBSERVED_USAGE');
  assert.equal(calibrated.openai.forecast.teams[0].sampleCount, 1);
  assert.equal(calibrated.openai.forecast.teams[0].microsPerHour, 2500);
  assert.ok(calibrated.openai.forecast.nextMonthHours > 0);
  assert.ok(calibrated.openai.forecast.nextMonthMicros > 0);
  assert.ok(calibrated.openai.forecast.endOfMonthMicros >= calibrated.openai.spentMicros);
  const refreshed = await read();
  assert.equal(refreshed.openai.forecast.endOfMonthMicros, calibrated.openai.forecast.endOfMonthMicros);
  assert.equal(refreshed.openai.forecast.nextMonthMicros, calibrated.openai.forecast.nextMonthMicros);
  await prisma.workSchedule.delete({ where: { userId: alice.userId } });
  const unscheduled = await read();
  assert.deepEqual(unscheduled.openai.forecast.unscheduledTeamNames, ['Forecast Alpha']);
  assert.equal(unscheduled.openai.forecast.teams[0].scheduledNextMonthHours, null);
  assert.ok(unscheduled.openai.forecast.nextMonthHours < 1);
  assert.equal((await read()).openai.forecast.endOfMonthMicros, unscheduled.openai.forecast.endOfMonthMicros);
  assert.deepEqual((await read(bob.headers)).openai.forecast.teams, []);

  const rewardDate = new Date(Date.now() - 1000);
  await prisma.tokenEntry.createMany({ data: [
    { userId: alice.userId, key: `reward-fixture:${randomUUID()}`, kind: 'BOT_USAGE_REWARD',
      amountMicros: 100000n, createdAt: rewardDate },
    { userId: alice.userId, key: `reward-fixture:${randomUUID()}`, kind: 'BOT_USAGE_REWARD',
      amountMicros: 50000n, createdAt: rewardDate },
    { userId: alice.userId, key: `reward-fixture:${randomUUID()}`, kind: 'BOT_USAGE_REWARD',
      amountMicros: 50000n, createdAt: new Date(`${previousMonth}-01T12:00:00Z`) },
    { userId: alice.userId, key: `topup-fixture:${randomUUID()}`, kind: 'TEST_TOPUP',
      amountMicros: 10000000n, createdAt: rewardDate },
    { userId: alice.userId, key: `subscription-fixture:${randomUUID()}`, kind: 'TEST_SUBSCRIPTION',
      amountMicros: 10000000n, createdAt: rewardDate },
    { userId: alice.userId, key: `future-reward-fixture:${randomUUID()}`, kind: 'BOT_USAGE_REWARD',
      amountMicros: 100000n, createdAt: new Date(Date.now() + 24 * 60 * 60 * 1000) },
    { userId: bob.userId, key: `reward-fixture:${randomUUID()}`, kind: 'BOT_USAGE_REWARD',
      amountMicros: 250000n, createdAt: rewardDate },
    ...Array.from({ length: 35 }, () => ({
      userId: alice.userId, key: `reward-fixture:${randomUUID()}`, kind: 'BOT_USAGE_REWARD',
      amountMicros: 50000n, createdAt: new Date(`${previousMonth}-01T12:00:00Z`),
    })),
  ] });
  const earned = (await read()).botEarnings;
  assert.equal(earned.timezone, 'UTC');
  assert.equal(earned.todayMicros, 150000);
  assert.equal(earned.monthMicros, 150000);
  assert.equal(earned.todayRewardCount, 2);
  assert.equal(earned.monthRewardCount, 2);
  assert.equal(earned.monthlyHistory.at(-2).earnedMicros, 1800000);
  assert.equal(earned.monthlyHistory.at(-2).rewardCount, 36);
  assert.equal(earned.dailyHistory.at(-1).earnedMicros, 150000);
  assert.equal(earned.dailyHistory.reduce((sum: number, row: { earnedMicros: number }) => sum + row.earnedMicros, 0), 150000);
  assert.deepEqual((await read()).botEarnings, earned);
  assert.equal((await read(bob.headers)).botEarnings.monthMicros, 250000);
});
