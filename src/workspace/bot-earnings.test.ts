import assert from 'node:assert/strict';
import test from 'node:test';
import { summarizeBotEarnings } from './bot-earnings.ts';

test('earnings include zero days, daily counters and six chronological monthly totals', () => {
  const result = summarizeBotEarnings(new Date('2026-11-03T12:00:00Z'), [
    { date: '2026-10-31', amountMicros: 50_000n, rewardCount: 1 },
    { date: '2026-11-01', amountMicros: 100_000n, rewardCount: 2 },
    { date: '2026-11-03', amountMicros: 150_000n, rewardCount: 3 },
  ]);
  assert.equal(result.todayMicros, 150_000);
  assert.equal(result.monthMicros, 250_000);
  assert.equal(result.todayRewardCount, 3);
  assert.equal(result.monthRewardCount, 5);
  assert.deepEqual(result.dailyHistory, [
    { date: '2026-11-01', earnedMicros: 100_000, rewardCount: 2 },
    { date: '2026-11-02', earnedMicros: 0, rewardCount: 0 },
    { date: '2026-11-03', earnedMicros: 150_000, rewardCount: 3 },
  ]);
  assert.deepEqual(result.monthlyHistory.map(row => row.month),
    ['2026-06', '2026-07', '2026-08', '2026-09', '2026-10', '2026-11']);
  assert.equal(result.monthlyHistory[4].earnedMicros, 50_000);
});

test('empty earnings and year/leap-day boundaries produce complete zero-filled histories', () => {
  const january = summarizeBotEarnings(new Date('2027-01-01T00:00:00Z'), []);
  assert.equal(january.todayMicros, 0);
  assert.equal(january.monthMicros, 0);
  assert.equal(january.dailyHistory.length, 1);
  assert.equal(january.monthlyHistory[0].month, '2026-08');
  assert.equal(january.monthlyHistory[5].month, '2027-01');
  const leap = summarizeBotEarnings(new Date('2028-02-29T23:59:59Z'), []);
  assert.equal(leap.dailyHistory.length, 29);
  assert.equal(leap.dailyHistory[28].date, '2028-02-29');
});

test('earnings are not rounded per reward and unsupported precision fails explicitly', () => {
  const now = new Date('2026-11-03');
  assert.equal(summarizeBotEarnings(now, [
    { date: '2026-11-03', amountMicros: 1001n, rewardCount: 2 },
  ]).todayMicros, 1001);
  for (const amountMicros of [-1n, BigInt(Number.MAX_SAFE_INTEGER) + 1n]) {
    assert.throws(() => summarizeBotEarnings(now, [
      { date: '2026-11-03', amountMicros, rewardCount: 1 },
    ]), /precision/);
  }
});
