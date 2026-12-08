import assert from 'node:assert/strict';
import test from 'node:test';
import { forecastAiCosts, scheduledHours } from './cost-forecast.ts';

const alpha = 'cm00000000000000000000001';
const beta = 'cm00000000000000000000002';
const schedule = (hours = 10) => ({
  enabled: true, timezone: 'Europe/Warsaw', allTeams: true, teamIds: [],
  windows: Array.from({ length: 4 }, (_, day) => ({
    day, start: '08:00', end: `${String(8 + hours).padStart(2, '0')}:00`,
  })),
  exceptions: [],
});
const sample = (teamId: string | null = alpha) => ({
  teamId, estimatedCostMicros: 100_000, budgetMonth: '2026-10',
  createdAt: new Date('2026-10-29T08:00:00Z'),
  providerStartedAt: new Date('2026-10-29T08:00:00Z'),
  finishedAt: new Date('2026-10-29T08:10:00Z'),
});
const input = () => ({
  now: new Date('2026-10-30T08:00:00Z'), spentMicros: 100_000,
  teams: [{ id: alpha, name: 'Alpha' }], samples: [sample()], schedule: schedule(),
});

test('ten minutes of AI does not become 170 hours of continuous work', () => {
  const result = forecastAiCosts(input());
  assert.equal(result.method, 'OBSERVED_USAGE');
  assert.equal(result.teams[0].scheduledNextMonthHours, 170);
  assert.equal(result.nextMonthHours, 17 / 6);
  assert.equal(result.remainingHours, 0);
  assert.equal(result.endOfMonthMicros, 103_334);
  assert.equal(result.nextMonthMicros, 100_000);
  assert.equal(result.teams[0].microsPerHour, 10_000);
  assert.equal(result.sampleCount, 1);
  const withoutSchedule = forecastAiCosts({ ...input(), schedule: null });
  assert.equal(withoutSchedule.endOfMonthMicros, result.endOfMonthMicros);
  assert.equal(withoutSchedule.nextMonthMicros, result.nextMonthMicros);
});

test('absent, disabled, and unassigned schedules use observed daily usage, not 24-hour work', () => {
  for (const effective of [null, { ...schedule(), enabled: false },
    { ...schedule(), allTeams: false, teamIds: [] }]) {
    const result = forecastAiCosts({ ...input(), schedule: effective });
    assert.equal(result.nextMonthMicros, 100_000);
    assert.equal(result.nextMonthHours, 5);
    assert.equal(result.remainingHours, 1 / 3);
    assert.equal(result.endOfMonthMicros, 103_334);
    assert.equal(result.teams[0].scheduledNextMonthHours, null);
    assert.deepEqual(result.unscheduledTeamNames, ['Alpha']);
  }
  const from = new Date('2026-11-01'), to = new Date('2026-12-01');
  assert.equal(scheduledHours(null, from, to), 0);
  assert.equal(scheduledHours({ ...schedule(), enabled: false }, from, to), 0);
});

test('repeated refreshes over the entire day preserve amounts and hours exactly', () => {
  for (const effective of [null, schedule()]) {
    const baseline = forecastAiCosts({ ...input(), schedule: effective });
    for (const time of ['00:00:00.000', '08:00:01.001', '12:34:56.789', '23:59:59.999']) {
      const result = forecastAiCosts({
        ...input(), schedule: effective, now: new Date(`2026-10-30T${time}Z`),
      });
      assert.equal(result.endOfMonthMicros, baseline.endOfMonthMicros);
      assert.equal(result.nextMonthMicros, baseline.nextMonthMicros);
      assert.equal(result.remainingHours, baseline.remainingHours);
      assert.equal(result.nextMonthHours, baseline.nextMonthHours);
      assert.equal(result.sampleCount, baseline.sampleCount);
    }
  }
});

test('idle days reduce observed usage rather than extrapolating API latency', () => {
  const result = forecastAiCosts({
    ...input(), schedule: null, now: new Date('2026-11-08T09:00:00Z'), spentMicros: 0,
  });
  assert.equal(result.teams[0].observationDays, 10);
  assert.equal(result.nextMonthMicros, 310_000);
  assert.equal(result.endOfMonthMicros, 230_000);
  assert.ok(Math.abs(result.nextMonthHours! - 31 / 60) < 1e-12);
});

test('new teams do not borrow rates; current-month spend still provides an aggregate forecast', () => {
  const result = forecastAiCosts({
    ...input(), teams: [{ id: alpha, name: 'Alpha' }, { id: beta, name: 'Beta' }],
  });
  assert.equal(result.borrowedRateTeams, 0);
  assert.equal(result.teams[1].rateSource, 'MISSING');
  assert.equal(result.nextMonthMicros, 100_000);
  assert.equal(result.endOfMonthMicros, 103_334);
  assert.deepEqual(result.missingTeamNames, ['Beta']);
});

test('team override windows and date exceptions replace the global schedule', () => {
  const { allTeams: _all, teamIds: _ids, ...override } = schedule(5);
  const result = forecastAiCosts({
    ...input(), schedule: {
      ...schedule(),
      teamSchedules: { [alpha]: {
        ...override, exceptions: [{ date: '2026-11-02', windows: [] }],
      } },
    },
  });
  assert.equal(result.teams[0].scheduledNextMonthHours, 80);
  assert.equal(result.nextMonthMicros, 100_000);
  assert.ok(Math.abs(result.nextMonthHours! - 8 / 3) < 1e-12);
});

test('current-day credits forecast from monthly spend without a schedule or completed day', () => {
  const withSchedule = forecastAiCosts({
    ...input(), now: new Date('2026-10-29T12:00:00Z'),
  });
  const withoutSchedule = forecastAiCosts({
    ...input(), schedule: null, now: new Date('2026-10-29T12:00:00Z'),
  });
  assert.equal(withoutSchedule.nextMonthMicros, 103_449);
  assert.equal(withoutSchedule.endOfMonthMicros, 106_897);
  assert.equal(withoutSchedule.sampleCount, 0);
  assert.deepEqual(withoutSchedule.missingTeamNames, ['Alpha']);
  assert.equal(withSchedule.nextMonthMicros, withoutSchedule.nextMonthMicros);
  assert.equal(withSchedule.endOfMonthMicros, withoutSchedule.endOfMonthMicros);
});

test('monthly forecasts follow settled spend without counting current-day samples twice', () => {
  const current = {
    ...sample(),
    createdAt: new Date('2026-10-30T07:00:00Z'),
    providerStartedAt: new Date('2026-10-30T07:00:00Z'),
    finishedAt: new Date('2026-10-30T07:10:00Z'),
  };
  for (const teamId of [alpha, null]) {
    const base = { ...input(), schedule: null, teams: teamId ? input().teams : [] };
    const result = forecastAiCosts({
      ...base, spentMicros: 200_000, samples: [sample(teamId), { ...current, teamId }],
    });
    assert.equal(result.endOfMonthMicros, 206_667);
    assert.equal(result.nextMonthMicros, 200_000);
    assert.equal(result.sampleCount, 1);
    const exceeded = forecastAiCosts({
      ...base, spentMicros: 600_000,
      samples: [sample(teamId), { ...current, teamId, estimatedCostMicros: 500_000 }],
    });
    assert.equal(exceeded.endOfMonthMicros, 620_000);
  }
});

test('manual costs remain separate and do not substitute for team data', () => {
  const result = forecastAiCosts({ ...input(), teams: [], samples: [sample(null)] });
  assert.equal(result.endOfMonthMicros, 103_334);
  assert.equal(result.nextMonthMicros, 100_000);
  assert.equal(result.nextMonthHours, 0);
  const missing = forecastAiCosts({ ...input(), schedule: null, samples: [sample(null)] });
  assert.equal(missing.nextMonthMicros, 100_000);
  assert.deepEqual(missing.missingTeamNames, ['Alpha']);
});

test('parallel calls use union of measured time but retain every settled cost', () => {
  const result = forecastAiCosts({ ...input(), samples: [sample(), sample()] });
  assert.equal(result.sampleHours, 1 / 6);
  assert.equal(result.nextMonthHours, 17 / 6);
  assert.equal(result.nextMonthMicros, 100_000);
  const independent = forecastAiCosts({
    ...input(), samples: [sample(), sample(beta)],
    teams: [{ id: alpha, name: 'Alpha' }, { id: beta, name: 'Beta' }],
  });
  assert.equal(independent.sampleHours, 1 / 3);
  assert.equal(independent.nextMonthMicros, 100_000);
});

test('settled costs can forecast without latency telemetry; missing time is not invented', () => {
  for (const providerStartedAt of [null, sample().finishedAt]) {
    const result = forecastAiCosts({
      ...input(), samples: [{ ...sample(), providerStartedAt }],
    });
    assert.equal(result.nextMonthMicros, 100_000);
    assert.equal(result.sampleHours, 0);
    assert.equal(result.nextMonthHours, null);
  }
  const noFinish = forecastAiCosts({
    ...input(), samples: [{ ...sample(), finishedAt: null }],
  });
  assert.equal(noFinish.nextMonthMicros, 100_000);
  assert.equal(noFinish.sampleHours, 0);
  assert.equal(noFinish.nextMonthHours, null);
});

test('empty data is unknown; measured zero-cost work is a genuine zero', () => {
  assert.equal(forecastAiCosts({
    ...input(), spentMicros: 0, teams: [], samples: [],
  }).nextMonthMicros, null);
  const zero = forecastAiCosts({
    ...input(), spentMicros: 0, samples: [{ ...sample(), estimatedCostMicros: 0 }],
  });
  assert.equal(zero.sampleCount, 1);
  assert.equal(zero.nextMonthMicros, 0);
  assert.deepEqual(zero.missingTeamNames, []);
});

test('invalid monetary telemetry fails explicitly, rather than silently yielding a cheap forecast', () => {
  for (const estimatedCostMicros of [-1, Number.NaN, Number.POSITIVE_INFINITY, 1.5]) {
    assert.throws(() => forecastAiCosts({
      ...input(), samples: [{ ...sample(), estimatedCostMicros }],
    }), /Invalid settled sample cost/);
  }
  assert.throws(() => forecastAiCosts({ ...input(), spentMicros: -1 }), /Invalid settled cost total/);
});

test('current-day costs charged to the previous budget month are not subtracted from this month', () => {
  const result = forecastAiCosts({
    ...input(), schedule: null,
    samples: [sample(), {
      ...sample(), budgetMonth: '2026-09',
      createdAt: new Date('2026-10-30T07:00:00Z'),
      finishedAt: new Date('2026-10-30T07:10:00Z'),
    }],
  });
  assert.equal(result.endOfMonthMicros, 103_334);
});

test('samples outside the fixed 30 full-day window do not affect forecasts', () => {
  const old = { ...sample(), createdAt: new Date('2026-09-29T23:59:59.999Z') };
  const result = forecastAiCosts({ ...input(), samples: [old, sample()] });
  assert.equal(result.sampleCount, 1);
  assert.equal(result.nextMonthMicros, 100_000);
});

test('work finishing today is not extrapolated as completed historical activity', () => {
  const result = forecastAiCosts({
    ...input(), schedule: null,
    samples: [{ ...sample(), finishedAt: new Date('2026-10-30T07:00:00Z') }],
  });
  assert.equal(result.nextMonthMicros, 100_000);
  assert.equal(result.endOfMonthMicros, 103_334);
  assert.equal(result.sampleCount, 0);
});

test('an action finishing exactly at midnight belongs to the completed observation day', () => {
  const result = forecastAiCosts({
    ...input(), schedule: null,
    samples: [{ ...sample(), finishedAt: new Date('2026-10-30T00:00:00Z') }],
  });
  assert.equal(result.sampleCount, 1);
  assert.equal(result.endOfMonthMicros, 103_334);
  assert.equal(result.nextMonthMicros, 100_000);
});

test('work schedule affects activity hours but not cost forecasts', () => {
  const closed = forecastAiCosts({ ...input(), schedule: { ...schedule(), windows: [] } });
  assert.equal(closed.nextMonthMicros, 100_000);
  assert.equal(closed.endOfMonthMicros, 103_334);
  assert.equal(closed.nextMonthHours, 0);
  const unobserved = forecastAiCosts({
    ...input(), schedule: { ...schedule(), exceptions: [{ date: '2026-10-29', windows: [] }] },
  });
  assert.equal(unobserved.nextMonthMicros, 100_000);
  assert.equal(unobserved.endOfMonthMicros, 103_334);
});

test('overlapping windows and minute-level exceptions count each minute once', () => {
  assert.equal(scheduledHours({
    ...schedule(), timezone: 'UTC',
    windows: [
      { day: 0, start: '08:00', end: '12:00' },
      { day: 0, start: '10:00', end: '18:00' },
    ],
  }, new Date('2026-11-02'), new Date('2026-11-03')), 10);
  assert.equal(scheduledHours({
    ...schedule(), timezone: 'UTC',
    exceptions: [{ date: '2026-11-02', windows: [{ start: '08:15', end: '09:45' }] }],
  }, new Date('2026-11-02T08:45:00Z'), new Date('2026-11-03')), 1);
});

test('timezone, DST transitions, and fractional UTC offsets use actual elapsed hours', () => {
  const sunday = { ...schedule(), windows: [{ day: 6, start: '01:00', end: '04:00' }] };
  assert.equal(scheduledHours(sunday, new Date('2026-10-24T22:00Z'), new Date('2026-10-25T23:00Z')), 4);
  assert.equal(scheduledHours(sunday, new Date('2026-03-28T23:00Z'), new Date('2026-03-29T22:00Z')), 2);
  assert.equal(scheduledHours({
    ...schedule(), timezone: 'Asia/Kathmandu',
    windows: [{ day: 0, start: '00:00', end: '01:00' }],
  }, new Date('2026-11-01T18:15Z'), new Date('2026-11-01T19:15Z')), 1);
});

test('December rolls over into January and current-month spend remains a lower bound', () => {
  const result = forecastAiCosts({
    ...input(), schedule: null, now: new Date('2026-12-31T23:59:59Z'),
    samples: [{
      ...sample(), createdAt: new Date('2026-12-30T08:00:00Z'),
      budgetMonth: '2026-12',
      providerStartedAt: new Date('2026-12-30T08:00:00Z'),
      finishedAt: new Date('2026-12-30T08:10:00Z'),
    }],
  });
  assert.equal(result.nextMonthMicros, 100_000);
  assert.equal(result.endOfMonthMicros, 100_000);
});
