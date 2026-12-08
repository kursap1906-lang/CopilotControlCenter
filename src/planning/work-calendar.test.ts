import assert from 'node:assert/strict';
import test from 'node:test';
import { calendarExceptionsSchema, isWithinCalendar, scheduleAppliesToTeam, scheduleForTeam } from './work-calendar.ts';

test('calendar uses local date overrides, holidays and exclusive end times', () => {
  const windows = [{ day: 0, start: '08:00', end: '17:00' }];
  const monday = new Date('2026-10-26T10:00:00Z');
  assert.equal(isWithinCalendar(monday, 'Europe/Warsaw', windows), true);
  assert.equal(isWithinCalendar(monday, 'Europe/Warsaw', windows, [{ date: '2026-10-26', windows: [] }]), false);
  const exception = [{ date: '2026-10-26', windows: [{ start: '12:00', end: '13:00' }] }];
  assert.equal(isWithinCalendar(new Date('2026-10-26T11:00:00Z'), 'Europe/Warsaw', [], exception), true);
  assert.equal(isWithinCalendar(new Date('2026-10-26T12:00:00Z'), 'Europe/Warsaw', windows, exception), false);
  assert.equal(isWithinCalendar(new Date('2026-10-25T23:30:00Z'), 'Europe/Warsaw', [], [
    { date: '2026-10-26', windows: [{ start: '00:00', end: '01:00' }] },
  ]), true);
});

test('calendar uses Monday=0 through Sunday=6, matching saved UI schedules', () => {
  for (let day = 0; day < 7; day++) {
    const now = new Date(Date.UTC(2026, 9, 26 + day, 10));
    for (let scheduledDay = 0; scheduledDay < 7; scheduledDay++) {
      assert.equal(isWithinCalendar(now, 'UTC', [
        { day: scheduledDay, start: '08:00', end: '18:00' },
      ]), day === scheduledDay);
    }
  }
});

test('calendar resolves DST fallback using local wall time', () => {
  const exceptions = [{ date: '2026-10-25', windows: [{ start: '02:00', end: '03:00' }] }];
  assert.equal(isWithinCalendar(new Date('2026-10-25T00:30:00Z'), 'Europe/Warsaw', [], exceptions), true);
  assert.equal(isWithinCalendar(new Date('2026-10-25T01:30:00Z'), 'Europe/Warsaw', [], exceptions), true);
  assert.equal(isWithinCalendar(new Date('2026-10-25T02:00:00Z'), 'Europe/Warsaw', [], exceptions), false);
});

test('calendar rejects duplicate dates, invalid dates and reverse windows', () => {
  for (const value of [
    [{ date: '2026-02-30', windows: [] }],
    [{ date: '2026-10-26', windows: [] }, { date: '2026-10-26', windows: [] }],
    [{ date: '2026-10-26', windows: [{ start: '17:00', end: '08:00' }] }],
  ]) assert.equal(calendarExceptionsSchema.safeParse(value).success, false);
});

test('schedule scopes apply to all teams or only selected teams', () => {
  assert.equal(scheduleAppliesToTeam(false, ['team-a'], 'team-a'), true);
  assert.equal(scheduleAppliesToTeam(false, ['team-a'], 'team-b'), false);
  assert.equal(scheduleAppliesToTeam(false, ['team-a'], null), false);
  assert.equal(scheduleAppliesToTeam(false, [], 'team-b'), false);
  assert.equal(scheduleAppliesToTeam(true, [], 'team-b'), true);
  assert.equal(scheduleAppliesToTeam(true, [], null), true);
});

test('team-specific schedules override the default schedule and fall back when absent', () => {
  const teamA = `c${'a'.repeat(24)}`;
  const teamB = `c${'b'.repeat(24)}`;
  const defaultSchedule = {
    enabled: true,
    timezone: 'UTC',
    windows: [{ day: 0, start: '09:00', end: '17:00' }],
    exceptions: [],
    allTeams: true,
    teamIds: [],
    teamSchedules: {
      [teamA]: {
        enabled: false,
        timezone: 'Europe/Warsaw',
        windows: [],
        exceptions: [],
      },
    },
  };
  assert.equal(scheduleForTeam(defaultSchedule, teamA)?.enabled, false);
  assert.equal(scheduleForTeam(defaultSchedule, teamB)?.timezone, 'UTC');
  assert.equal(scheduleForTeam({ ...defaultSchedule, allTeams: false, teamIds: [] }, teamB), null);
});
