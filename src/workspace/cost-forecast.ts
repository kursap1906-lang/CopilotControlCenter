import { scheduleForTeam, teamScheduleSchema } from '../planning/work-calendar.ts';
import { minutesOf } from '../planning/planning.ts';

type Schedule = NonNullable<ReturnType<typeof scheduleForTeam>>;
type CostSample = {
  teamId: string | null;
  estimatedCostMicros: number | null;
  budgetMonth: string;
  createdAt: Date;
  providerStartedAt: Date | null;
  finishedAt: Date | null;
};
type ForecastTeam = { id: string; name: string };
const hour = 3_600_000;
const day = 24 * hour;

function mergedIntervals(intervals: [number, number][]): [number, number][] {
  const result: [number, number][] = [];
  for (const [start, end] of intervals.sort((a, b) => a[0] - b[0])) {
    const previous = result.at(-1);
    if (previous && start <= previous[1]) previous[1] = Math.max(previous[1], end);
    else result.push([start, end]);
  }
  return result;
}

function activeTelemetry(samples: CostSample[]) {
  const timed = samples.filter(sample =>
    sample.estimatedCostMicros !== null && sample.estimatedCostMicros >= 0 &&
    sample.providerStartedAt !== null && sample.finishedAt !== null &&
    sample.finishedAt > sample.providerStartedAt);
  const intervals = mergedIntervals(timed.map(sample => [
    sample.providerStartedAt!.getTime(), sample.finishedAt!.getTime(),
  ]));
  const sampleHours = intervals.reduce((sum, [start, end]) => sum + (end - start) / hour, 0);
  return { sampleHours, timedSampleCount: timed.length };
}

export function scheduledHours(schedule: Schedule | null, from: Date, until: Date): number {
  if (until <= from) return 0;
  if (!schedule?.enabled) return 0;
  const formatter = new Intl.DateTimeFormat('en-CA', {
    timeZone: schedule.timezone, year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23',
  });
  const localTime = (timestamp: number) => {
    const parts = formatter.formatToParts(new Date(timestamp));
    const value = (type: string) => Number(parts.find(part => part.type === type)!.value);
    return Date.UTC(value('year'), value('month') - 1, value('day'), value('hour'),
      value('minute'), value('second'), timestamp % 1000);
  };
  const parsed = teamScheduleSchema.parse({
    enabled: schedule.enabled, timezone: schedule.timezone,
    windows: schedule.windows, exceptions: schedule.exceptions,
  });
  const exceptions = new Map(parsed.exceptions.map(exception => [exception.date, exception.windows]));
  const windows = parsed.windows;
  const duration = (start: number, end: number): number => {
    const localStart = localTime(start);
    const localLast = localTime(end - 1);
    // Split only at offset transitions so repeated/missing DST hours are counted correctly.
    if (localLast - localStart !== end - start - 1) {
      const middle = Math.floor((start + end) / 2);
      return duration(start, middle) + duration(middle, end);
    }
    let total = 0;
    for (let cursor = localStart; cursor < localLast + 1;) {
      const date = new Date(cursor);
      const midnight = Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate());
      const segmentEnd = Math.min(localLast + 1, midnight + day);
      const key = date.toISOString().slice(0, 10);
      const weekday = (date.getUTCDay() + 6) % 7;
      const daily = exceptions.get(key) ?? windows.filter(window => window.day === weekday);
      const intervals = mergedIntervals(daily.map(window => [
        midnight + minutesOf(window.start) * 60_000,
        midnight + minutesOf(window.end) * 60_000,
      ]));
      for (const [windowStart, windowEnd] of intervals) {
        total += Math.max(0, Math.min(segmentEnd, windowEnd) - Math.max(cursor, windowStart));
      }
      cursor = segmentEnd;
    }
    return total;
  };
  let total = 0;
  for (let start = from.getTime(); start < until.getTime();) {
    const end = Math.min(until.getTime(), (Math.floor(start / hour) + 1) * hour);
    total += duration(start, end);
    start = end;
  }
  return total / hour;
}

export function forecastAiCosts(input: {
  now: Date;
  spentMicros: number;
  teams: ForecastTeam[];
  samples: CostSample[];
  schedule: Parameters<typeof scheduleForTeam>[0];
}) {
  const { now, schedule } = input;
  if (!Number.isSafeInteger(input.spentMicros) || input.spentMicros < 0) {
    throw new RangeError('Invalid settled cost total for AI forecast');
  }
  for (const sample of input.samples) {
    if (sample.estimatedCostMicros !== null &&
      (!Number.isSafeInteger(sample.estimatedCostMicros) || sample.estimatedCostMicros < 0)) {
      throw new RangeError('Invalid settled sample cost for AI forecast');
    }
  }
  // Keep observation and projection boundaries fixed throughout a UTC day.
  const today = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  const observationFrom = new Date(today.getTime() - 30 * day);
  const samples = input.samples.filter(sample =>
    sample.createdAt >= observationFrom && sample.createdAt <= now &&
    sample.estimatedCostMicros !== null);
  const nextMonth = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1));
  const nextMonthEnd = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 2, 1));
  const historical = samples.filter(sample =>
    sample.createdAt < today && (sample.finishedAt === null || sample.finishedAt <= today));
  const currentCost = (group: CostSample[]) => group
    .filter(sample => sample.budgetMonth === now.toISOString().slice(0, 7))
    .filter(sample => sample.createdAt >= today || (sample.finishedAt !== null && sample.finishedAt > today))
    .reduce((sum, sample) => sum + sample.estimatedCostMicros!, 0);
  const observed = (group: CostSample[], effective: Schedule | null) => {
    const first = group.reduce((start, sample) => Math.min(start,
      Math.floor(sample.createdAt.getTime() / day) * day), today.getTime());
    const from = new Date(first);
    const observationDays = (today.getTime() - first) / day;
    const hasSchedule = effective?.enabled === true;
    const observedHours = hasSchedule
      ? scheduledHours(effective, from, today)
      : observationDays * 24;
    const cost = group.reduce((sum, sample) => sum + sample.estimatedCostMicros!, 0);
    const telemetry = activeTelemetry(group.filter(sample =>
      sample.providerStartedAt !== null && sample.providerStartedAt >= from));
    return {
      observationDays, ...telemetry,
      // Divide by the entire observation period, including idle time, not just API latency.
      microsPerHour: group.length > 0 && observedHours > 0 ? cost / observedHours : null,
      utilization: observedHours > 0 ? Math.min(1, telemetry.sampleHours / observedHours) : 0,
      sampleCount: group.length,
    };
  };
  const byTeam = new Map<string, CostSample[]>();
  for (const sample of historical) {
    if (sample.teamId === null) continue;
    const group = byTeam.get(sample.teamId) ?? [];
    group.push(sample);
    byTeam.set(sample.teamId, group);
  }
  const hoursBySchedule = new Map<string, { remainingHours: number; nextMonthHours: number }>();
  const teams = input.teams.map(team => {
    const effective = scheduleForTeam(schedule, team.id);
    const hasSchedule = effective?.enabled === true;
    const key = JSON.stringify(effective);
    let hours = hoursBySchedule.get(key);
    if (!hours) {
      hours = {
        remainingHours: hasSchedule ? scheduledHours(effective, today, nextMonth)
          : (nextMonth.getTime() - today.getTime()) / hour,
        nextMonthHours: hasSchedule ? scheduledHours(effective, nextMonth, nextMonthEnd)
          : (nextMonthEnd.getTime() - nextMonth.getTime()) / hour,
      };
      hoursBySchedule.set(key, hours);
    }
    const { remainingHours, nextMonthHours } = hours;
    const rate = observed(byTeam.get(team.id) ?? [], effective);
    const spentToday = currentCost(samples.filter(sample => sample.teamId === team.id));
    return {
      ...team,
      remainingHours: rate.timedSampleCount < rate.sampleCount ? null : remainingHours * rate.utilization,
      nextMonthHours: rate.timedSampleCount < rate.sampleCount ? null : nextMonthHours * rate.utilization,
      scheduledRemainingHours: hasSchedule ? remainingHours : null,
      scheduledNextMonthHours: hasSchedule ? nextMonthHours : null,
      microsPerHour: rate.microsPerHour,
      observationDays: rate.observationDays,
      sampleHours: rate.sampleHours, sampleCount: rate.sampleCount,
      timedSampleCount: rate.timedSampleCount,
      remainingMicros: rate.microsPerHour !== null
        ? Math.max(0, rate.microsPerHour * remainingHours - spentToday)
        : remainingHours === 0 ? 0 : null,
      nextMonthMicros: rate.microsPerHour !== null ? rate.microsPerHour * nextMonthHours
        : nextMonthHours === 0 ? 0 : null,
      rateSource: rate.microsPerHour !== null ? 'TEAM' : 'MISSING',
    };
  });
  const missingTeams = teams.filter(team => team.remainingMicros === null || team.nextMonthMicros === null);
  const manual = samples.filter(sample => sample.teamId === null);
  const manualRate = observed(historical.filter(sample => sample.teamId === null), null);
  const manualAvailable = manual.length === 0 || manualRate.microsPerHour !== null;
  let remainingMicros = Math.max(0,
    (manualRate.microsPerHour ?? 0) * (nextMonth.getTime() - today.getTime()) / hour - currentCost(manual));
  let nextMonthMicros = (manualRate.microsPerHour ?? 0) * (nextMonthEnd.getTime() - nextMonth.getTime()) / hour;
  for (const team of teams) {
    remainingMicros += team.remainingMicros ?? 0;
    nextMonthMicros += team.nextMonthMicros ?? 0;
  }
  const remainingAvailable = manualAvailable && teams.every(team => team.remainingMicros !== null);
  const nextAvailable = manualAvailable && teams.every(team => team.nextMonthMicros !== null);
  const hasData = teams.length > 0 || manual.length > 0;
  const monthStart = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1));
  const elapsedDays = (today.getTime() - monthStart.getTime()) / day + 1;
  const remainingCalendarDays = Math.max(0, (nextMonth.getTime() - today.getTime()) / day - 1);
  const currentMonthDailyRate = input.spentMicros > 0
    ? input.spentMicros / elapsedDays
    : null;
  const useCurrentMonthSpendRate = currentMonthDailyRate !== null;
  const endOfMonthMicros = useCurrentMonthSpendRate
    ? Math.ceil(input.spentMicros + currentMonthDailyRate * remainingCalendarDays)
    : remainingAvailable ? Math.ceil(input.spentMicros + remainingMicros) : null;
  const projectedNextMonthMicros = useCurrentMonthSpendRate
    ? Math.ceil(currentMonthDailyRate *
      (nextMonthEnd.getTime() - nextMonth.getTime()) / day)
    : nextAvailable ? Math.ceil(nextMonthMicros) : null;
  return {
    method: 'OBSERVED_USAGE',
    generatedAt: now.toISOString(),
    asOf: today.toISOString(),
    endOfMonthMicros: hasData || useCurrentMonthSpendRate ? endOfMonthMicros : null,
    nextMonthMicros: hasData || useCurrentMonthSpendRate ? projectedNextMonthMicros : null,
    remainingHours: teams.some(team => team.timedSampleCount < team.sampleCount) ? null
      : teams.reduce((sum, team) => sum + (team.remainingHours ?? 0), 0),
    nextMonthHours: teams.some(team => team.timedSampleCount < team.sampleCount) ? null
      : teams.reduce((sum, team) => sum + (team.nextMonthHours ?? 0), 0),
    sampleHours: teams.reduce((sum, team) => sum + team.sampleHours, 0),
    sampleCount: teams.reduce((sum, team) => sum + team.sampleCount, 0) + manualRate.sampleCount,
    missingTeamNames: missingTeams.map(team => team.name),
    unscheduledTeamNames: teams.filter(team => team.scheduledNextMonthHours === null).map(team => team.name),
    borrowedRateTeams: 0,
    teams,
  };
}
