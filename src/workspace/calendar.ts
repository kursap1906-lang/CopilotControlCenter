import type { FastifyInstance, FastifyRequest } from 'fastify';
import { z } from 'zod';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { tokensFromMicros } from '../ai/tokens.ts';
import { parseRequest } from '../http/errors.ts';
import { executionDataSchema } from './team-execution-state.ts';

const querySchema = z.object({
  from: z.iso.date(),
  to: z.iso.date(),
}).strict().refine(({ from, to }) => {
  const start = Date.parse(`${from}T00:00:00.000Z`);
  const end = Date.parse(`${to}T00:00:00.000Z`);
  return end >= start && end - start <= 35 * 24 * 60 * 60 * 1000;
}, 'Calendar range must be ordered and no longer than 36 days.');

const activityLabels = {
  TEAM_TASKS: 'Planowanie pracy zespołu',
  TEAM_COORDINATION: 'Koordynacja zespołu przez AI',
  REPOSITORY_CONTEXT: 'Analiza repozytorium',
  PROJECT_BRIEF_SPECIFICATION: 'Przygotowanie treści PDF',
  PROJECT_BRIEF: 'Generowanie PDF',
  DIAGNOSTIC: 'Diagnostyka AI',
} as const;
type CalendarActivity = {
  id: string;
  date: string;
  createdAt: string;
  kind: string;
  title: string;
  status: string;
  detail: string;
  teamName: string | null;
  projectName: string | null;
  credits: number | null;
};

function localDate(value: Date, timezone: string): string {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: timezone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(value);
  const part = (type: string) => parts.find((item) => item.type === type)?.value;
  const year = part('year');
  const month = part('month');
  const day = part('day');
  if (!year || !month || !day) throw new Error('Unable to format calendar activity date.');
  return `${year}-${month}-${day}`;
}

export function registerWorkspaceCalendarRoutes(app: FastifyInstance, options: {
  prisma: PrismaClient;
  authenticate: (request: FastifyRequest, mutation: boolean) => Promise<string>;
}): void {
  app.get('/api/workspace/calendar', async (request) => {
    const userId = await options.authenticate(request, false);
    const { from, to } = parseRequest(querySchema, request.query);
    const fromDate = new Date(`${from}T00:00:00.000Z`);
    const untilDate = new Date(`${to}T00:00:00.000Z`);
    fromDate.setUTCDate(fromDate.getUTCDate() - 2);
    untilDate.setUTCDate(untilDate.getUTCDate() + 3);
    const [schedule, analyses, runs] = await Promise.all([
      options.prisma.workSchedule.findUnique({ where: { userId }, select: { timezone: true } }),
      options.prisma.aiAnalysis.findMany({
        where: { userId, createdAt: { gte: fromDate, lt: untilDate } },
        orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
        take: 501,
        select: {
          id: true,
          kind: true,
          status: true,
          createdAt: true,
          estimatedCostMicros: true,
          walletReservation: true,
          team: { select: { name: true } },
          project: { select: { name: true } },
        },
      }),
      options.prisma.teamExecution.findMany({
        where: {
          team: { userId },
          createdAt: { lt: untilDate },
          updatedAt: { gte: fromDate },
        },
        orderBy: [{ updatedAt: 'desc' }, { id: 'desc' }],
        take: 101,
        select: {
          id: true,
          data: true,
          team: { select: { name: true } },
        },
      }),
    ]);
    const timezone = schedule?.timezone ?? 'UTC';
    const inRange = (date: string) => date >= from && date <= to;
    const activities: CalendarActivity[] = analyses.slice(0, 500).map((analysis) => {
      const date = localDate(analysis.createdAt, timezone);
      return {
        id: `analysis:${analysis.id}`,
        date,
        createdAt: analysis.createdAt.toISOString(),
        kind: analysis.kind,
        title: activityLabels[analysis.kind],
        status: analysis.status,
        detail: `${activityLabels[analysis.kind]}${analysis.team?.name ? ` · ${analysis.team.name}` : analysis.project?.name ? ` · ${analysis.project.name}` : ''}`,
        teamName: analysis.team?.name ?? null,
        projectName: analysis.project?.name ?? null,
        credits: analysis.walletReservation && analysis.estimatedCostMicros !== null
          ? tokensFromMicros(analysis.estimatedCostMicros)
          : null,
      };
    }).filter((activity) => inRange(activity.date));

    for (const run of runs.slice(0, 100)) {
      const data = executionDataSchema.parse(run.data);
      for (const event of data.events) {
        const timestamp = new Date(event.at);
        if (!Number.isFinite(timestamp.getTime())) {
          throw new Error(`Team execution ${run.id} contains an invalid activity timestamp.`);
        }
        const date = localDate(timestamp, timezone);
        if (!inRange(date)) continue;
        activities.push({
          id: `team:${run.id}:${event.at}:${activities.length}`,
          date,
          createdAt: timestamp.toISOString(),
          kind: 'TEAM_ACTIVITY',
          title: `Praca zespołu · ${run.team.name}`,
          status: data.phase,
          detail: event.message.slice(0, 500),
          teamName: run.team.name,
          projectName: null,
          credits: null,
        });
      }
    }

    activities.sort((left, right) => left.createdAt.localeCompare(right.createdAt));
    const truncated = analyses.length > 500 || runs.length > 100 || activities.length > 500;
    return {
      timezone,
      truncated,
      activities: activities.slice(-500),
    };
  });
}
