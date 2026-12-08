import { z } from 'zod';
import { isWithinWorkWindows, minutesOf, type WorkWindow } from './planning.ts';

const time = z.string().regex(/^(?:[01]\d|2[0-3]):[0-5]\d$/);
const window = z.object({ start: time, end: time }).strict().refine(value => value.start < value.end);
export const calendarExceptionsSchema = z.array(z.object({
  date: z.string().date(),
  windows: z.array(window).max(4),
}).strict()).max(366).refine(items => new Set(items.map(item => item.date)).size === items.length);

export const teamScheduleSchema = z.object({
  enabled: z.boolean(),
  timezone: z.string().min(1).max(64),
  windows: z.array(z.object({
    day: z.number().int().min(0).max(6),
    start: time,
    end: time,
  }).strict()).max(28).refine(windows => windows.every(item => item.start < item.end)),
  exceptions: calendarExceptionsSchema,
}).strict();
export const teamSchedulesSchema = z.record(z.string().cuid(), teamScheduleSchema)
  .refine(schedules => Object.keys(schedules).length <= 1000, 'too many team schedules');

export function scheduleAppliesToTeam(
  allTeams: boolean,
  teamIds: string[],
  teamId: string | null,
): boolean {
  return allTeams || (teamId !== null && teamIds.includes(teamId));
}

export function scheduleForTeam(
  schedule: {
    enabled: boolean;
    timezone: string;
    windows: unknown;
    exceptions: unknown;
    allTeams?: boolean;
    teamIds?: string[];
    teamSchedules?: unknown;
  } | null,
  teamId: string | null,
) {
  if (!schedule) return null;
  if (teamId !== null) {
    const overrides = teamSchedulesSchema.parse(schedule.teamSchedules ?? {});
    const teamSchedule = overrides[teamId];
    if (teamSchedule) return teamSchedule;
  }
  return scheduleAppliesToTeam(schedule.allTeams ?? true, schedule.teamIds ?? [], teamId)
    ? schedule
    : null;
}

export function isWithinCalendar(
  now: Date, timezone: string, windows: WorkWindow[], exceptions: unknown = [],
) {
  const parsed = calendarExceptionsSchema.parse(exceptions);
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: timezone, year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
  }).formatToParts(now);
  const get = (type: string) => parts.find(part => part.type === type)!.value;
  const localDate = `${get('year')}-${get('month')}-${get('day')}`;
  const exception = parsed.find(item => item.date === localDate);
  if (!exception) {
    // Calendar/UI weekdays start on Monday; the generic planning helper starts on Sunday.
    return isWithinWorkWindows(now, timezone, windows.map(window => ({ ...window, day: (window.day + 1) % 7 })));
  }
  const minute = Number(get('hour')) * 60 + Number(get('minute'));
  return exception.windows.some(window => minute >= minutesOf(window.start) && minute < minutesOf(window.end));
}
