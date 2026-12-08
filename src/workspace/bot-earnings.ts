export type BotEarningsDay = { date: string; amountMicros: bigint; rewardCount: number };

export function summarizeBotEarnings(now: Date, rows: BotEarningsDay[]) {
  const date = now.toISOString().slice(0, 10);
  const month = date.slice(0, 7);
  const daily = new Map(rows.map(row => [row.date, row]));
  const amount = (value: bigint) => {
    const result = Number(value);
    if (value < 0n || !Number.isSafeInteger(result)) {
      throw new RangeError('Bot earnings exceed supported nonnegative precision.');
    }
    return result;
  };
  const dailyHistory = Array.from({ length: now.getUTCDate() }, (_, index) => {
    const key = `${month}-${String(index + 1).padStart(2, '0')}`;
    const row = daily.get(key);
    return { date: key, earnedMicros: amount(row?.amountMicros ?? 0n), rewardCount: row?.rewardCount ?? 0 };
  });
  const monthlyHistory = Array.from({ length: 6 }, (_, index) => {
    const key = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - 5 + index, 1))
      .toISOString().slice(0, 7);
    const group = rows.filter(row => row.date.startsWith(`${key}-`));
    return {
      month: key,
      earnedMicros: amount(group.reduce((sum, row) => sum + row.amountMicros, 0n)),
      rewardCount: group.reduce((sum, row) => sum + row.rewardCount, 0),
    };
  });
  const current = monthlyHistory.at(-1)!;
  const today = dailyHistory.at(-1)!;
  return {
    date, month, timezone: 'UTC',
    todayMicros: today.earnedMicros, monthMicros: current.earnedMicros,
    todayRewardCount: today.rewardCount, monthRewardCount: current.rewardCount,
    dailyHistory, monthlyHistory,
  };
}
