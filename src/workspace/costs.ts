import type { FastifyInstance, FastifyRequest } from 'fastify';
import { z } from 'zod';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError, parseRequest } from '../http/errors.ts';
import { analysisModel, complexAnalysisModel, defaultActionLimits, maximumActionLimitMicros } from '../ai/openai.ts';
import { teamSchedulesSchema } from '../planning/work-calendar.ts';
import { forecastAiCosts } from './cost-forecast.ts';
import { summarizeBotEarnings, type BotEarningsDay } from './bot-earnings.ts';
import { taskRunnerReady } from './task-runner-health.ts';

const estimateSchema = z.object({
  monthlyLicenseMinor: z.number().int().min(0).max(100_000_000),
  extraUsageMinor: z.number().int().min(0).max(100_000_000),
  month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/),
  updatedAt: z.iso.datetime().nullable(),
}).strict();

export function registerWorkspaceCostRoutes(app: FastifyInstance, options: {
  prisma: PrismaClient;
  authenticate: (request: FastifyRequest, mutation: boolean) => Promise<string>;
  metadataEnabled: boolean;
  executionEnabled?: boolean;
}): void {
  const { prisma, authenticate } = options;
  app.get('/api/workspace/costs', async (request) => {
    const userId = await authenticate(request, false);
    const now = new Date();
    const today = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
    const month = now.toISOString().slice(0, 7);
    const historyFromMonth = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - 5, 1))
      .toISOString().slice(0, 7);
    const totalsQuery = prisma.aiAnalysis.groupBy({
      where: { userId, budgetMonth: month }, by: ['status'], orderBy: { status: 'asc' },
      _sum: { estimatedCostMicros: true, reservedCostMicros: true }, _count: true,
    });
    const monthlyHistoryQuery = prisma.aiAnalysis.groupBy({
      where: { userId, budgetMonth: { gte: historyFromMonth, lte: month } },
      by: ['budgetMonth'], orderBy: { budgetMonth: 'asc' },
      _sum: { estimatedCostMicros: true }, _count: true,
    });
    const completedWorkQuery = prisma.aiAnalysis.groupBy({
      where: { userId, budgetMonth: month, status: 'COMPLETED' },
      by: ['kind'], orderBy: { kind: 'asc' },
      _sum: { estimatedCostMicros: true }, _count: true,
    });
    const teamUsageQuery = prisma.aiAnalysis.groupBy({
      where: { userId, budgetMonth: month },
      by: ['teamId'], orderBy: { teamId: 'asc' },
      _sum: { estimatedCostMicros: true }, _count: true,
    });
    const scheduleQuery = prisma.workSchedule.findUnique({
      where: { userId },
      select: {
        enabled: true, timezone: true, windows: true, exceptions: true,
        allTeams: true, teamIds: true, teamSchedules: true,
      },
    });
    const [policy, accounts, totals, recent, aiPolicy, monthlyHistory, completedWork, teamUsage, schedule, teams, samples, earnings, assistantUsage] = await prisma.$transaction([
      prisma.sdkCostPolicy.findUnique({ where: { userId } }),
      prisma.gitHubAccount.findMany({
        where: { userId }, orderBy: { createdAt: 'asc' },
        select: { id: true, login: true, status: true, sdkMetadata: true },
      }),
      totalsQuery,
      prisma.aiAnalysis.findMany({
        where: { userId }, orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: 20,
        select: {
          id: true, kind: true, status: true, model: true, createdAt: true,
          estimatedCostMicros: true, reservedCostMicros: true, budgetMonth: true,
        },
      }),
      prisma.aiCostPolicy.findUnique({ where: { userId } }),
      monthlyHistoryQuery,
      completedWorkQuery,
      teamUsageQuery,
      scheduleQuery,
      prisma.team.findMany({ where: { userId }, select: { id: true, name: true } }),
      prisma.aiAnalysis.findMany({
        where: {
          userId, status: { in: ['COMPLETED', 'FAILED', 'PAUSED', 'CANCELLED'] },
          estimatedCostMicros: { not: null },
          createdAt: { gte: new Date(today.getTime() - 30 * 24 * 60 * 60 * 1000), lte: now },
        },
        orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
        select: {
          teamId: true, estimatedCostMicros: true, budgetMonth: true, createdAt: true,
          providerStartedAt: true, finishedAt: true,
        },
      }),
      prisma.$queryRaw<BotEarningsDay[]>`
        SELECT to_char("createdAt" AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS "date",
          SUM("amountMicros")::bigint AS "amountMicros", COUNT(*)::integer AS "rewardCount"
        FROM "TokenEntry"
        WHERE "userId" = ${userId} AND "kind" = 'BOT_USAGE_REWARD'
          AND "createdAt" >= ${new Date(`${historyFromMonth}-01T00:00:00Z`)}
          AND "createdAt" <= ${now}
        GROUP BY 1 ORDER BY 1
      `,
      prisma.$queryRaw<{
        month: string; status: string; spentMicros: bigint; reservedMicros: bigint; calls: number;
      }[]>`
        SELECT to_char("createdAt" AT TIME ZONE 'UTC', 'YYYY-MM') AS "month",
          "details"->>'status' AS "status",
          SUM(COALESCE(("details"->>'costMicros')::bigint, 0))::bigint AS "spentMicros",
          SUM(CASE WHEN "details"->>'status' IN ('RESERVED', 'RUNNING', 'UNKNOWN')
            THEN ("details"->>'reservedCostMicros')::bigint ELSE 0 END)::bigint AS "reservedMicros",
          COUNT(*)::integer AS "calls"
        FROM "AuditEvent"
        WHERE "userId" = ${userId} AND "action" = 'AI_WORKSPACE_CHAT'
          AND "targetType" = 'WorkspaceAssistant' AND "details" ? 'inputTokenLimit'
          AND "createdAt" >= ${new Date(`${historyFromMonth}-01T00:00:00Z`)}
          AND "createdAt" <= ${now}
        GROUP BY 1, 2
      `,
    ]);
    const teamSchedules = teamSchedulesSchema.parse(schedule?.teamSchedules ?? {});
    const currentAssistantUsage = assistantUsage.filter(row => row.month === month);
    const assistantSpentMicros = currentAssistantUsage.reduce((sum, row) => sum + Number(row.spentMicros), 0);
    const assistantCalls = currentAssistantUsage.reduce((sum, row) => sum + row.calls, 0);
    const spentMicros = totals.reduce((sum, row) => sum + (row._sum.estimatedCostMicros ?? 0), 0) + assistantSpentMicros;
    const history = new Map(monthlyHistory.map(row => [row.budgetMonth, {
      month: row.budgetMonth, spentMicros: row._sum.estimatedCostMicros ?? 0, actionCount: row._count,
    }]));
    for (const row of assistantUsage) {
      const previous = history.get(row.month) ?? { month: row.month, spentMicros: 0, actionCount: 0 };
      previous.spentMicros += Number(row.spentMicros);
      previous.actionCount += row.calls;
      history.set(row.month, previous);
    }
    const executionAvailable = options.executionEnabled === true && taskRunnerReady(
      await prisma.sdkTaskRunnerHeartbeat.findUnique({ where: { id: 'local-sdk' } }),
    );
    return {
      botEarnings: summarizeBotEarnings(now, earnings),
      estimate: {
        monthlyLicenseMinor: policy?.monthlyLicenseMinor ?? null,
        extraUsageMinor: policy?.extraUsageMonth === month ? policy.extraUsageMinor : null,
        month,
        updatedAt: policy?.updatedAt ?? null,
      },
      sdk: {
        model: 'auto', currency: 'USD', executionAvailable,
        providerBudgetManagedByApplication: false, metadataEnabled: options.metadataEnabled,
        policy: policy ? { monthlyExtraLimitMinor: policy.monthlyExtraLimitMinor, updatedAt: policy.updatedAt } : null,
        accounts: accounts.map((account) => ({
          id: account.id, login: account.login, status: account.status,
          metadata: account.sdkMetadata ? {
            status: account.sdkMetadata.status, fetchedAt: account.sdkMetadata.fetchedAt,
            requestedAt: account.sdkMetadata.requestedAt, quota: account.sdkMetadata.quota,
            errorCode: account.sdkMetadata.errorCode, errorMessage: account.sdkMetadata.errorMessage,
            autoAvailable: account.sdkMetadata.catalog === null ? null
              : catalogHasAuto(account.sdkMetadata.catalog),
          } : null,
        })),
      },
      openai: {
        model: analysisModel, currency: 'USD', month,
        complexModel: complexAnalysisModel,
        policy: aiPolicy ?? {
          ...defaultActionLimits,
          inputTokenLimit: 272000, outputTokenLimit: 16384, complexModelEnabled: false, updatedAt: null,
        },
        calls: totals.reduce((sum, row) => sum + row._count, 0) + assistantCalls,
        limitScope: 'WALLET', maximumActionLimitMicros,
        spentMicros,
        forecast: forecastAiCosts({ now, spentMicros, teams, samples, schedule }),
        reservedMicros: totals.filter((row) => ['QUEUED', 'RUNNING', 'UNKNOWN'].includes(row.status))
          .reduce((sum, row) => sum + (row._sum.reservedCostMicros ?? 0), 0) +
          currentAssistantUsage.reduce((sum, row) => sum + Number(row.reservedMicros), 0),
        unknownCount: (totals.find((row) => row.status === 'UNKNOWN')?._count ?? 0) +
          currentAssistantUsage.filter(row => row.status === 'UNKNOWN').reduce((sum, row) => sum + row.calls, 0),
        monthlyHistory: [...history.values()].sort((a, b) => a.month.localeCompare(b.month)),
        completedWorkByKind: [...completedWork.map((row) => ({
          kind: row.kind,
          spentMicros: row._sum.estimatedCostMicros ?? 0,
          actionCount: row._count,
        })), ...currentAssistantUsage.filter(row => row.status === 'COMPLETED').map(row => ({
          kind: 'WORKSPACE_CHAT', spentMicros: Number(row.spentMicros), actionCount: row.calls,
        }))],
        teamUsage: [...teamUsage.map((row) => ({
          teamId: row.teamId,
          spentMicros: (row._sum.estimatedCostMicros ?? 0) + (row.teamId === null ? assistantSpentMicros : 0),
          actionCount: row._count + (row.teamId === null ? assistantCalls : 0),
        })), ...(!teamUsage.some(row => row.teamId === null) && assistantCalls > 0 ? [{
          teamId: null, spentMicros: assistantSpentMicros, actionCount: assistantCalls,
        }] : [])],
        forecastSchedules: {
          global: schedule ? {
            enabled: schedule.enabled,
            timezone: schedule.timezone,
            windows: schedule.windows,
            exceptions: schedule.exceptions,
            allTeams: schedule.allTeams,
            teamIds: schedule.teamIds,
          } : null,
          teams: teamSchedules,
        },
        recent: recent.map(({ reservedCostMicros, ...job }) => ({
          ...job, reservationHeldMicros: ['QUEUED', 'RUNNING', 'UNKNOWN'].includes(job.status) ? reservedCostMicros : 0,
        })),
      },
    };
  });
  app.post('/api/workspace/costs/estimate', async (request) => {
    const userId = await authenticate(request, true);
    const input = parseRequest(estimateSchema, request.body);
    const month = new Date().toISOString().slice(0, 7);
    if (input.month !== month) {
      throw new ApiError(409, 'COST_ESTIMATE_MONTH_CHANGED', 'Rozpoczął się nowy miesiąc. Odśwież koszty przed zapisaniem dopłat.');
    }
    const saved = await prisma.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT "id" FROM "User" WHERE "id" = ${userId} FOR UPDATE`;
      const previous = await tx.sdkCostPolicy.findUnique({ where: { userId } });
      if ((previous?.updatedAt.toISOString() ?? null) !== input.updatedAt) {
        throw new ApiError(409, 'COST_ESTIMATE_CHANGED', 'Koszty zmieniły się w innym oknie. Odśwież dane przed ponownym zapisem.');
      }
      const data = {
        monthlyLicenseMinor: input.monthlyLicenseMinor,
        extraUsageMinor: input.extraUsageMinor,
        extraUsageMonth: month,
      };
      const policy = await tx.sdkCostPolicy.upsert({
        where: { userId },
        create: { userId, monthlyExtraLimitMinor: 0, ...data },
        update: {
          ...data,
          updatedAt: new Date(Math.max(Date.now(), (previous?.updatedAt.getTime() ?? 0) + 1)),
        },
      });
      await tx.auditEvent.create({
        data: {
          userId, action: 'COST_ESTIMATE_UPDATED', targetType: 'SdkCostPolicy', targetId: userId,
          details: { ...data, currency: 'USD' },
        },
      });
      return policy;
    });
    return {
      estimate: {
        monthlyLicenseMinor: saved.monthlyLicenseMinor, extraUsageMinor: saved.extraUsageMinor,
        month, updatedAt: saved.updatedAt,
      },
    };
  });
  app.post('/api/workspace/costs/openai-policy', async request => {
    await authenticate(request, true);
    throw new ApiError(410, 'AI_LIMITS_REPLACED_BY_TOKENS', 'Akcje rozliczamy z portfela tokenów. Koszt akcji potwierdź przed jej uruchomieniem.');
  });
  app.post('/api/workspace/costs/sdk-policy', async (request) => {
    await authenticate(request, true);
    throw new ApiError(410, 'AI_LIMITS_REPLACED_BY_TOKENS', 'Akcje rozliczamy z portfela tokenów. Koszt akcji potwierdź przed jej uruchomieniem.');
  });
  app.post('/api/workspace/github-accounts/:id/sdk-metadata', async (request, reply) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(z.object({ id: z.string().cuid() }), request.params);
    const account = await prisma.gitHubAccount.findFirst({ where: { id, userId, status: 'ACTIVE' }, select: { id: true } });
    if (!account) throw new ApiError(404, 'GITHUB_ACCOUNT_NOT_AVAILABLE', 'Wybierz własne aktywne konto GitHub.');
    if (!options.metadataEnabled) throw new ApiError(503, 'SDK_METADATA_UNAVAILABLE', 'Odczyt kredytów SDK nie jest jeszcze włączony.');
    const state = await prisma.$transaction(async (tx) => {
      const owned = await tx.$queryRaw<{ id: string }[]>`
        SELECT "id" FROM "GitHubAccount" WHERE "id" = ${id} AND "userId" = ${userId} AND "status" = 'ACTIVE' FOR UPDATE
      `;
      if (owned.length !== 1) throw new ApiError(404, 'GITHUB_ACCOUNT_NOT_AVAILABLE', 'Konto GitHub nie jest już aktywne.');
      const previous = await tx.sdkAccountMetadata.findUnique({ where: { githubAccountId: id } });
      if (previous && ['QUEUED', 'RUNNING'].includes(previous.status)) return previous;
      return tx.sdkAccountMetadata.upsert({
        where: { githubAccountId: id }, create: { githubAccountId: id },
        update: {
          status: 'QUEUED', requestedAt: new Date(), errorCode: null, errorMessage: null,
          leaseToken: null, leaseExpiresAt: null,
        },
      });
    });
    return reply.status(202).send({ status: state.status, requestedAt: state.requestedAt });
  });
}

function catalogHasAuto(value: unknown): boolean {
  const parsed = z.object({ models: z.array(z.object({ id: z.string() })) }).safeParse(value);
  if (!parsed.success) throw new Error('Stored SDK model catalog is invalid.');
  return parsed.data.models.some((model) => model.id === 'auto');
}
