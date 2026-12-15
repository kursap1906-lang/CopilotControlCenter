import { randomUUID } from 'node:crypto';
import type { FastifyInstance, FastifyRequest } from 'fastify';
import type { Antivirus } from '../security/antivirus.ts';
import { z } from 'zod';
import { Prisma, type PrismaClient } from '../generated/prisma/client.ts';
import { microsPerToken, tokensFromMicros } from '../ai/tokens.ts';
import { ApiError, isUniqueConstraintError, parseRequest } from '../http/errors.ts';
import { getBotAvailabilityOverrides } from '../workspace/bot-availability.ts';
import {
  botRoles,
  botSkills,
  parseBotAvailabilityOverrides,
} from '../workspace/bot-catalog.ts';
import { verifyRepositoryAccess } from '../github/repository-access.ts';

const accountIdSchema = z.object({ id: z.string().cuid() });
const userLogQuerySchema = z.object({
  kind: z.enum(['private', 'global', 'assistant', 'planning', 'bot', 'activity', 'ai-usage']),
  page: z.coerce.number().int().min(1).max(10000).default(1),
}).strict();
const actAsSchema = z.object({ userId: z.string().cuid() }).strict();
const listQuerySchema = z.object({
  q: z.string().trim().max(120).optional(),
  email: z.string().trim().max(254).optional(),
  name: z.string().trim().max(120).optional(),
  login: z.string().trim().max(120).optional(),
  status: z.enum(['all', 'active', 'locked']).default('all'),
  role: z.enum(['all', 'USER', 'ADMIN']).default('all'),
  plan: z.enum(['all', 'none', 'starter', 'pro', 'business']).default('all'),
  page: z.coerce.number().int().min(1).default(1),
}).strict();
const accountUpdateSchema = z.object({
  displayName: z.string().trim().min(1).max(80).optional(),
  email: z.string().trim().toLowerCase().pipe(z.email().max(254)).nullable().optional(),
  bio: z.string().trim().max(320).optional(),
  avatarUrl: z.string().trim().max(500_000).refine((value) => {
    if (!value) return true;
    if (/^data:image\/(?:png|jpeg|webp);base64,[A-Za-z0-9+/]+={0,2}$/.test(value)) return true;
    try {
      return new URL(value).protocol === 'https:';
    } catch {
      return false;
    }
  }).transform((value) => value || null).optional(),
  role: z.enum(['USER', 'ADMIN']).optional(),
  plan: z.enum(['starter', 'pro', 'business']).nullable().optional(),
  tokenAdjustment: z.number().int().min(-10_000_000).max(10_000_000).refine((value) => value !== 0).optional(),
}).strict().refine((value) => Object.keys(value).length > 0);
const lockSchema = z.object({
  locked: z.boolean(),
  reason: z.string().trim().max(1000).optional(),
}).strict();
const resourceParamsSchema = z.object({
  id: z.string().cuid(),
  type: z.enum(['bot', 'bot-definition', 'project', 'team']),
  resourceId: z.string().cuid(),
}).strict();
const projectUpdateSchema = z.object({
  name: z.string().trim().min(1).max(120).optional(),
  description: z.string().trim().max(5000).optional(),
  brief: z.string().trim().max(100000).optional(),
  repositoryContext: z.string().trim().max(100000).optional(),
  repository: z.string().trim().regex(/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/).nullable().optional(),
}).strict().refine((value) => Object.keys(value).length > 0);
const teamUpdateSchema = z.object({
  name: z.string().trim().min(1).max(100).optional(),
  description: z.string().trim().max(2000).optional(),
}).strict().refine((value) => Object.keys(value).length > 0);
const botUpdateSchema = z.object({
  name: z.string().trim().min(1).max(100).optional(),
  systemPrompt: z.string().trim().min(1).max(20000).optional(),
  repository: z.string().trim().regex(/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/).optional(),
  defaultBranch: z.string().trim().min(1).max(255).optional(),
}).strict().refine((value) => Object.keys(value).length > 0);
const definitionUpdateSchema = z.object({
  name: z.string().trim().min(1).max(100).optional(),
  role: z.string().trim().min(1).max(200).optional(),
  description: z.string().trim().max(5000).optional(),
  systemPrompt: z.string().trim().min(1).max(20000).optional(),
  skills: z.array(z.string().trim().min(1).max(100)).max(30).optional(),
}).strict().refine((value) => Object.keys(value).length > 0);
const botAvailabilityUpdateSchema = z.object({
  kind: z.enum(['role', 'skill', 'definition']),
  id: z.string().trim().min(1).max(100),
  available: z.boolean(),
}).strict();
const sourceWorkspaceSchema = z.object({
  githubAccountId: z.string().cuid(),
  repository: z.string().trim().regex(/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/),
}).strict();

type AdminOptions = {
  prisma: PrismaClient;
  authenticate: (request: FastifyRequest, mutation: boolean) => Promise<string>;
  antivirus?: Antivirus;
  encryptionKey?: () => string;
  fetcher?: typeof fetch;
  openRouterManagementKey?: string;
  providerFetcher?: typeof fetch;
};

function assertTokenPrecision(value: bigint): number {
  return tokensFromMicros(value);
}

export function registerAdminRoutes(app: FastifyInstance, {
  prisma,
  authenticate,
  antivirus,
  encryptionKey,
  fetcher = fetch,
  openRouterManagementKey,
  providerFetcher = fetch,
}: AdminOptions): void {
  const requireAdmin = async (request: FastifyRequest, mutation: boolean): Promise<string> => {
    const userId = await authenticate(request, mutation);
    const user = await prisma.user.findUnique({
      where: { id: userId },
      select: { role: true, lockedAt: true },
    });
    if (user?.lockedAt) throw new ApiError(401, 'ACCOUNT_LOCKED', 'To konto jest zablokowane.');
    if (user?.role !== 'ADMIN') {
      throw new ApiError(403, 'ADMIN_REQUIRED', 'Ta operacja wymaga roli administratora.');
    }
    return userId;
  };

  app.get('/api/admin/antivirus', async request => {
    await requireAdmin(request, false);
    if (!antivirus) throw new ApiError(503, 'ANTIVIRUS_UNAVAILABLE', 'Ustawienia antywirusa są niedostępne.');
    return { enabled: await antivirus.enabled(), urlScannerConfigured: antivirus.urlsConfigured };
  });

  app.patch('/api/admin/antivirus', async request => {
    const userId = await requireAdmin(request, true);
    if (!antivirus) throw new ApiError(503, 'ANTIVIRUS_UNAVAILABLE', 'Ustawienia antywirusa są niedostępne.');
    const input = parseRequest(z.object({ enabled: z.boolean() }).strict(), request.body);
    await prisma.$transaction(async tx => {
      await tx.antivirusSettings.update({ where: { id: 'global' }, data: { enabled: input.enabled } });
      await tx.auditEvent.create({ data: {
        userId, action: 'ADMIN_ANTIVIRUS_UPDATED', targetType: 'AntivirusSettings',
        targetId: 'global', details: { enabled: input.enabled },
      } });
    });
    return { enabled: input.enabled, urlScannerConfigured: antivirus.urlsConfigured };
  });

  app.get('/api/admin/source', async request => {
    const userId = await requireAdmin(request, false);
    const source = await prisma.sourceWorkspace.findUnique({
      where: { adminUserId: userId },
      select: {
        githubAccountId: true,
        project: {
          select: {
            id: true,
            name: true,
            repository: true,
            defaultBranch: true,
          },
        },
        githubAccount: {
          select: { login: true, status: true },
        },
      },
    });
    return { source };
  });

  app.get('/api/admin/source/statistics', async (request, reply) => {
    const userId = await requireAdmin(request, false);
    reply.header('Cache-Control', 'no-store');
    const { page, runsPage, leaderPage, days } = parseRequest(z.object({
      page: z.coerce.number().int().min(1).max(10000).default(1),
      runsPage: z.coerce.number().int().min(1).max(10000).default(1),
      leaderPage: z.coerce.number().int().min(1).max(10000).default(1),
      days: z.coerce.number().pipe(z.union([z.literal(0), z.literal(7), z.literal(30), z.literal(90)])).default(30),
    }).strict(), request.query);
    const source = await prisma.sourceWorkspace.findUnique({
      where: { adminUserId: userId },
      select: {
        projectId: true, githubAccountId: true,
        githubAccount: {
          select: { login: true, sdkMetadata: { select: { status: true, fetchedAt: true, quota: true } } },
        },
      },
    });
    if (!source) return { configured: false };
    const projectId = source.projectId;
    const taskWhere = { userId, projectId, isStart: false };
    const since = days === 0 ? null : new Date(Date.now() - days * 86400000);
    const runWhere = {
      userId, task: taskWhere,
      ...(since ? { OR: [{ createdAt: { gte: since } }, { usageEvents: { some: { occurredAt: { gte: since } } } }] } : {}),
    };
    const leaderWhere = {
      userId, projectId, kind: 'TEAM_COORDINATION' as const,
      ...(since ? { createdAt: { gte: since } } : {}),
    };
    const balance = async () => {
      if (!openRouterManagementKey) return { status: 'NOT_CONFIGURED' as const };
      let response: Response;
      try {
        response = await providerFetcher('https://openrouter.ai/api/v1/credits', {
          headers: { authorization: `Bearer ${openRouterManagementKey}` },
          signal: AbortSignal.timeout(10000), redirect: 'error',
        });
      } catch {
        request.log.warn('OpenRouter credit balance request failed');
        return { status: 'ERROR' as const, message: 'Nie udało się połączyć z OpenRouter.' };
      }
      if (!response.ok) {
        request.log.warn({ statusCode: response.status }, 'OpenRouter credit balance rejected');
        return { status: 'ERROR' as const, message: `OpenRouter odrzucił odczyt salda (HTTP ${response.status}).` };
      }
      let json: unknown;
      try {
        json = await response.json();
      } catch (error) {
        if (!(error instanceof SyntaxError)) throw error;
        return { status: 'ERROR' as const, message: 'OpenRouter zwrócił nieprawidłową odpowiedź salda.' };
      }
      const parsed = z.object({
        data: z.object({ total_credits: z.number().finite(), total_usage: z.number().finite() }),
      }).safeParse(json);
      if (!parsed.success) return { status: 'ERROR' as const, message: 'OpenRouter nie zwrócił danych salda.' };
      return {
        status: 'AVAILABLE' as const, totalCreditsUsd: parsed.data.data.total_credits,
        totalUsageUsd: parsed.data.data.total_usage,
        remainingUsd: parsed.data.data.total_credits - parsed.data.data.total_usage,
        fetchedAt: new Date().toISOString(),
      };
    };
    const [bots, tasks, totalTasks, taskCounts, sdkUsage, leaderUsage, leaderTaskUsage, openRouterBalance,
      runs, totalRuns, leaderCalls, totalLeaderCalls, sdkDaily, leaderDaily, runMetrics, retryCounts] = await Promise.all([
      prisma.bot.findMany({
        where: { userId, projectId },
        select: { id: true, name: true, status: true },
        orderBy: [{ name: 'asc' }, { id: 'asc' }],
      }),
      prisma.projectTask.findMany({
        where: taskWhere,
        orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
        skip: (page - 1) * 25, take: 25,
        select: {
          id: true, title: true, status: true, botId: true, milestoneId: true,
          parentTaskId: true,
          runs: {
            where: runWhere, take: 5,
            select: {
              id: true, status: true, startedAt: true, finishedAt: true,
              testsPassed: true, testCommand: true,
              bot: { select: { id: true, name: true } },
            },
            orderBy: { createdAt: 'desc' },
          },
          executionAttempts: {
            take: 5, orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
            select: {
              id: true, executionId: true, itemKey: true, attemptNumber: true, status: true,
              branch: true, baseSha: true, resultSha: true, externalRunId: true,
              reviewDecision: true, reviewReason: true, evidence: true, startedAt: true, finishedAt: true,
            },
          },
        },
      }),
      prisma.projectTask.count({ where: taskWhere }),
      prisma.projectTask.groupBy({
        by: ['botId', 'status'], where: taskWhere, _count: true,
      }),
      prisma.$queryRaw<{
        botId: string; taskId: string; accountId: string; model: string; agentId: string | null;
        inputTokens: bigint | null; outputTokens: bigint | null;
        cacheReadTokens: bigint | null; cacheWriteTokens: bigint | null;
        providerCostMicros: bigint | null; billingMultiplier: number | null; calls: number;
        inputCalls: number; outputCalls: number; cacheReadCalls: number; cacheWriteCalls: number;
        providerCostCalls: number; multiplierCalls: number;
      }[]>`
        SELECT r."botId", r."taskId", u."accountId", u."model", u."agentId",
          SUM(u."inputTokens") AS "inputTokens", SUM(u."outputTokens") AS "outputTokens",
          SUM(u."cacheReadTokens") AS "cacheReadTokens", SUM(u."cacheWriteTokens") AS "cacheWriteTokens",
          SUM(u."providerCostMicros") AS "providerCostMicros",
          SUM(u."billingMultiplier") AS "billingMultiplier", COUNT(*)::integer AS "calls",
          COUNT(u."inputTokens")::integer AS "inputCalls",
          COUNT(u."outputTokens")::integer AS "outputCalls",
          COUNT(u."cacheReadTokens")::integer AS "cacheReadCalls",
          COUNT(u."cacheWriteTokens")::integer AS "cacheWriteCalls",
          COUNT(u."providerCostMicros")::integer AS "providerCostCalls",
          COUNT(u."billingMultiplier")::integer AS "multiplierCalls"
        FROM "TaskRunUsage" u
        JOIN "TaskRun" r ON r."id" = u."runId"
        JOIN "ProjectTask" t ON t."id" = r."taskId"
        WHERE r."userId" = ${userId} AND t."userId" = ${userId}
          AND t."projectId" = ${projectId} AND NOT t."isStart"
          AND (${since}::timestamptz IS NULL OR u."occurredAt" >= ${since}::timestamptz)
        GROUP BY r."botId", r."taskId", u."accountId", u."model", u."agentId"
      `,
      prisma.$queryRaw<{
        botId: string; model: string; inputTokens: bigint | null;
        outputTokens: bigint | null; cachedTokens: bigint | null;
        costMicros: bigint | null; calls: number;
        inputCalls: number; outputCalls: number; costCalls: number;
      }[]>`
        SELECT e."data"->>'leaderBotId' AS "botId", a."model",
          SUM(a."inputTokens") AS "inputTokens", SUM(a."outputTokens") AS "outputTokens",
          SUM(a."cachedTokens") AS "cachedTokens", SUM(a."estimatedCostMicros") AS "costMicros",
          COUNT(*)::integer AS "calls",
          COUNT(a."inputTokens")::integer AS "inputCalls",
          COUNT(a."outputTokens")::integer AS "outputCalls",
          COUNT(a."estimatedCostMicros")::integer AS "costCalls"
        FROM "AiAnalysis" a
        JOIN "TeamExecution" e ON e."id" = a."inputContext"->>'executionId'
          AND e."teamId" = a."teamId"
        WHERE a."userId" = ${userId} AND a."projectId" = ${projectId}
          AND a."kind" = 'TEAM_COORDINATION'
          AND (${since}::timestamptz IS NULL OR a."createdAt" >= ${since}::timestamptz)
        GROUP BY e."data"->>'leaderBotId', a."model"
      `,
      prisma.$queryRaw<{
        botId: string; taskId: string; model: string; inputTokens: bigint | null;
        outputTokens: bigint | null; costMicros: bigint | null; calls: number;
        inputCalls: number; outputCalls: number; costCalls: number;
      }[]>`
        SELECT e."data"->>'leaderBotId' AS "botId", t."id" AS "taskId", a."model",
          SUM(a."inputTokens") AS "inputTokens", SUM(a."outputTokens") AS "outputTokens",
          SUM(a."estimatedCostMicros") AS "costMicros", COUNT(*)::integer AS "calls",
          COUNT(a."inputTokens")::integer AS "inputCalls", COUNT(a."outputTokens")::integer AS "outputCalls",
          COUNT(a."estimatedCostMicros")::integer AS "costCalls"
        FROM "AiAnalysis" a
        JOIN "TeamExecution" e ON e."id" = a."inputContext"->>'executionId' AND e."teamId" = a."teamId"
        JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(e."data"->'items') = 'array'
          THEN e."data"->'items' ELSE '[]'::jsonb END) item
          ON item->>'key' = a."inputContext"->>'taskKey'
        JOIN "ProjectTask" t ON t."id" = item->>'taskId'
        WHERE a."userId" = ${userId} AND a."projectId" = ${projectId} AND a."kind" = 'TEAM_COORDINATION'
          AND t."userId" = ${userId} AND t."projectId" = ${projectId}
          AND (${since}::timestamptz IS NULL OR a."createdAt" >= ${since}::timestamptz)
        GROUP BY e."data"->>'leaderBotId', t."id", a."model"
      `,
      balance(),
      prisma.taskRun.findMany({
        where: runWhere, skip: (runsPage - 1) * 25, take: 25,
        orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
        select: {
          id: true, status: true, createdAt: true, queuedAt: true, startedAt: true, finishedAt: true,
          reviewedAt: true, testsPassed: true, testCommand: true, summary: true, errorCode: true,
          branchName: true, pushedCommitSha: true, pullRequestUrl: true,
          task: { select: { id: true, title: true } }, bot: { select: { id: true, name: true } },
        },
      }),
      prisma.taskRun.count({ where: runWhere }),
      prisma.aiAnalysis.findMany({
        where: leaderWhere, skip: (leaderPage - 1) * 25, take: 25,
        orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
        select: {
          id: true, status: true, model: true, createdAt: true, providerStartedAt: true,
          finishedAt: true, inputTokens: true, outputTokens: true, cachedTokens: true,
          estimatedCostMicros: true, errorCode: true, inputContext: true,
        },
      }),
      prisma.aiAnalysis.count({ where: leaderWhere }),
      prisma.$queryRaw<{
        date: string; calls: number; inputTokens: bigint | null; outputTokens: bigint | null;
        cacheReadTokens: bigint | null; cacheWriteTokens: bigint | null;
        providerCostMicros: bigint | null; inputCalls: number; outputCalls: number;
        cacheReadCalls: number; cacheWriteCalls: number; providerCostCalls: number;
      }[]>`
        SELECT to_char(u."occurredAt" AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS date,
          COUNT(*)::integer AS calls, SUM(u."inputTokens") AS "inputTokens",
          SUM(u."outputTokens") AS "outputTokens", SUM(u."cacheReadTokens") AS "cacheReadTokens",
          SUM(u."cacheWriteTokens") AS "cacheWriteTokens", SUM(u."providerCostMicros") AS "providerCostMicros",
          COUNT(u."inputTokens")::integer AS "inputCalls", COUNT(u."outputTokens")::integer AS "outputCalls",
          COUNT(u."cacheReadTokens")::integer AS "cacheReadCalls", COUNT(u."cacheWriteTokens")::integer AS "cacheWriteCalls",
          COUNT(u."providerCostMicros")::integer AS "providerCostCalls"
        FROM "TaskRunUsage" u JOIN "TaskRun" r ON r.id = u."runId"
        JOIN "ProjectTask" t ON t.id = r."taskId"
        WHERE r."userId" = ${userId} AND t."userId" = ${userId} AND t."projectId" = ${projectId} AND NOT t."isStart"
          AND (${since}::timestamptz IS NULL OR u."occurredAt" >= ${since}::timestamptz)
        GROUP BY 1 ORDER BY 1
      `,
      prisma.$queryRaw<{
        date: string; calls: number; inputTokens: bigint | null; outputTokens: bigint | null;
        cachedTokens: bigint | null; costMicros: bigint | null; inputCalls: number; outputCalls: number; costCalls: number;
      }[]>`
        SELECT to_char(a."createdAt" AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS date,
          COUNT(*)::integer AS calls, SUM(a."inputTokens") AS "inputTokens", SUM(a."outputTokens") AS "outputTokens",
          SUM(a."cachedTokens") AS "cachedTokens", SUM(a."estimatedCostMicros") AS "costMicros",
          COUNT(a."inputTokens")::integer AS "inputCalls", COUNT(a."outputTokens")::integer AS "outputCalls",
          COUNT(a."estimatedCostMicros")::integer AS "costCalls"
        FROM "AiAnalysis" a WHERE a."userId" = ${userId} AND a."projectId" = ${projectId}
          AND a.kind = 'TEAM_COORDINATION'
          AND (${since}::timestamptz IS NULL OR a."createdAt" >= ${since}::timestamptz)
        GROUP BY 1 ORDER BY 1
      `,
      prisma.$queryRaw<{
        date: string; botId: string; status: string; count: number;
        durationSamples: number; durationSeconds: number | null;
      }[]>`
        SELECT to_char(r."createdAt" AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS date,
          r."botId", r.status::text, COUNT(*)::integer AS count,
          COUNT(*) FILTER (WHERE r."finishedAt" >= r."startedAt")::integer AS "durationSamples",
          SUM(CASE WHEN r."finishedAt" >= r."startedAt"
            THEN EXTRACT(EPOCH FROM (r."finishedAt" - r."startedAt")) END)::float8 AS "durationSeconds"
        FROM "TaskRun" r JOIN "ProjectTask" t ON t.id = r."taskId"
        WHERE r."userId" = ${userId} AND t."userId" = ${userId} AND t."projectId" = ${projectId} AND NOT t."isStart"
          AND (${since}::timestamptz IS NULL OR r."createdAt" >= ${since}::timestamptz
            OR EXISTS (SELECT 1 FROM "TaskRunUsage" u WHERE u."runId" = r.id AND u."occurredAt" >= ${since}::timestamptz))
        GROUP BY 1, r."botId", r.status ORDER BY 1, r."botId", r.status
      `,
      prisma.$queryRaw<{ tasksRetried: number; additionalRuns: bigint }[]>`
        SELECT COUNT(*) FILTER (WHERE attempts > 1)::integer AS "tasksRetried",
          COALESCE(SUM(GREATEST(attempts - 1, 0)), 0)::bigint AS "additionalRuns"
        FROM (SELECT COUNT(*)::integer AS attempts FROM "TaskRun" r
          JOIN "ProjectTask" t ON t.id = r."taskId"
          WHERE r."userId" = ${userId} AND t."userId" = ${userId} AND t."projectId" = ${projectId} AND NOT t."isStart"
            AND (${since}::timestamptz IS NULL OR r."createdAt" >= ${since}::timestamptz
              OR EXISTS (SELECT 1 FROM "TaskRunUsage" u WHERE u."runId" = r.id AND u."occurredAt" >= ${since}::timestamptz))
          GROUP BY r."taskId") attempts
      `,
    ]);
    const runUsage = await prisma.taskRunUsage.groupBy({
      by: ['runId', 'model', 'agentId', 'accountId'],
      where: { runId: { in: runs.map(run => run.id) }, ...(since ? { occurredAt: { gte: since } } : {}) },
      _sum: {
        inputTokens: true, outputTokens: true, cacheReadTokens: true, cacheWriteTokens: true,
        providerCostMicros: true, billingMultiplier: true,
      },
      _count: {
        _all: true, inputTokens: true, outputTokens: true, cacheReadTokens: true,
        cacheWriteTokens: true, providerCostMicros: true, billingMultiplier: true,
      },
    });
    const attemptIds = tasks.flatMap(task => task.executionAttempts.map(attempt => attempt.id));
    const attemptUsage = attemptIds.length ? await prisma.$queryRaw<{
      attemptId: string; executionId: string; taskId: string; itemKey: string;
      attemptNumber: number; runId: string | null; botId: string | null;
      accountId: string | null; model: string | null; agentId: string | null;
      inputTokens: bigint | null; outputTokens: bigint | null;
      cacheReadTokens: bigint | null; cacheWriteTokens: bigint | null;
      providerCostMicros: bigint | null; calls: number; providerCostCalls: number;
    }[]>`
      SELECT a."id" AS "attemptId", a."executionId", a."taskId", a."itemKey",
        a."attemptNumber", r."id" AS "runId", COALESCE(r."botId", p."botId") AS "botId",
        u."accountId", u."model", u."agentId",
        SUM(u."inputTokens") AS "inputTokens", SUM(u."outputTokens") AS "outputTokens",
        SUM(u."cacheReadTokens") AS "cacheReadTokens", SUM(u."cacheWriteTokens") AS "cacheWriteTokens",
        SUM(u."providerCostMicros") AS "providerCostMicros",
        COUNT(u."eventId")::integer AS "calls",
        COUNT(u."providerCostMicros")::integer AS "providerCostCalls"
      FROM "TeamExecutionAttempt" a
      JOIN "TeamExecution" e ON e."id" = a."executionId"
      JOIN "Team" team ON team."id" = e."teamId"
      JOIN "ProjectTask" p ON p."id" = a."taskId"
      LEFT JOIN "TaskRun" r ON r."id" = a."externalRunId"
        AND r."taskId" = a."taskId" AND r."userId" = ${userId}
      LEFT JOIN "TaskRunUsage" u ON u."runId" = r."id"
        AND (${since}::timestamptz IS NULL OR u."occurredAt" >= ${since}::timestamptz)
      WHERE team."userId" = ${userId} AND team."projectId" = ${projectId}
        AND p."userId" = ${userId} AND p."projectId" = ${projectId} AND NOT p."isStart"
        AND a."id" IN (${Prisma.join(attemptIds)}) AND r."id" IS NOT NULL
      GROUP BY a."id", a."executionId", a."taskId", a."itemKey", a."attemptNumber",
        r."id", r."botId", p."botId", u."accountId", u."model", u."agentId"
      ORDER BY a."createdAt", a."attemptNumber"
    ` : [];
    const callContext = z.object({ executionId: z.string().optional(), taskKey: z.string().optional() });
    const contexts = leaderCalls.map(call => callContext.safeParse(call.inputContext));
    const executions = await prisma.teamExecution.findMany({
      where: {
        id: { in: contexts.flatMap(context => context.success && context.data.executionId ? [context.data.executionId] : []) },
        team: { userId, projectId },
      },
      select: { id: true, data: true },
    });
    const executionContext = z.object({
      leaderBotId: z.string().optional(),
      items: z.array(z.object({ key: z.string(), taskId: z.string().optional() })).optional(),
    });
    const accounts = await prisma.gitHubAccount.findMany({
      where: {
        userId,
        id: { in: [...new Set([source.githubAccountId, ...sdkUsage.map(row => row.accountId)])] },
      },
      select: { id: true, login: true, sdkMetadata: { select: { status: true, fetchedAt: true, quota: true } } },
      orderBy: { login: 'asc' },
    });
    const numberOrNull = (value: bigint | null) => {
      if (value === null) return null;
      const number = Number(value);
      if (!Number.isSafeInteger(number)) throw new Error('Source statistics exceed safe numeric precision.');
      return number;
    };
    return {
      configured: true,
      days, since: since?.toISOString() ?? null, generatedAt: new Date().toISOString(),
      taskCounts: taskCounts.map(row => ({ botId: row.botId, status: row.status, count: row._count })),
      runsPage, totalRuns, runs, runUsage: runUsage.map(row => ({
        runId: row.runId, model: row.model, agentId: row.agentId, accountId: row.accountId,
        ...row._sum, providerCostMicros: numberOrNull(row._sum.providerCostMicros),
        calls: row._count._all, inputCalls: row._count.inputTokens,
        outputCalls: row._count.outputTokens, cacheReadCalls: row._count.cacheReadTokens,
        cacheWriteCalls: row._count.cacheWriteTokens, providerCostCalls: row._count.providerCostMicros,
        multiplierCalls: row._count.billingMultiplier,
      })),
      leaderPage, leaderCalls: leaderCalls.map((call, index) => {
        const { inputContext, ...entry } = call;
        const context = contexts[index]!;
        const execution = context.success
          ? executions.find(row => row.id === context.data.executionId) : undefined;
        const metadata = executionContext.safeParse(execution?.data);
        return {
          ...entry, botId: metadata.success ? metadata.data.leaderBotId ?? null : null,
          taskId: metadata.success && context.success
            ? metadata.data.items?.find(item => item.key === context.data.taskKey)?.taskId ?? null : null,
          executionId: context.success ? context.data.executionId ?? null : null,
        };
      }), totalLeaderCalls, runMetrics,
      retries: {
        tasksRetried: retryCounts[0]!.tasksRetried,
        additionalRuns: numberOrNull(retryCounts[0]!.additionalRuns),
      },
      sdkDaily: sdkDaily.map(row => ({ ...row,
        inputTokens: numberOrNull(row.inputTokens), outputTokens: numberOrNull(row.outputTokens),
        cacheReadTokens: numberOrNull(row.cacheReadTokens), cacheWriteTokens: numberOrNull(row.cacheWriteTokens),
        providerCostMicros: numberOrNull(row.providerCostMicros),
      })),
      leaderDaily: leaderDaily.map(row => ({ ...row,
        inputTokens: numberOrNull(row.inputTokens), outputTokens: numberOrNull(row.outputTokens),
        cachedTokens: numberOrNull(row.cachedTokens), costMicros: numberOrNull(row.costMicros),
      })),
      page, pageSize: 25, totalTasks,
      bots: bots.map(bot => ({
        ...bot,
        tasks: taskCounts.filter(item => item.botId === bot.id)
          .map(item => ({ status: item.status, count: item._count })),
      })),
      attemptUsage: attemptUsage.map(row => ({
        ...row,
        inputTokens: numberOrNull(row.inputTokens), outputTokens: numberOrNull(row.outputTokens),
        cacheReadTokens: numberOrNull(row.cacheReadTokens), cacheWriteTokens: numberOrNull(row.cacheWriteTokens),
        providerCostMicros: numberOrNull(row.providerCostMicros),
      })),
      tasks,
      github: source.githubAccount,
      githubAccounts: accounts.map(account => ({ ...account, selected: account.id === source.githubAccountId })),
      sdkUsage: sdkUsage.map(row => ({
        ...row,
        inputTokens: numberOrNull(row.inputTokens), outputTokens: numberOrNull(row.outputTokens),
        cacheReadTokens: numberOrNull(row.cacheReadTokens), cacheWriteTokens: numberOrNull(row.cacheWriteTokens),
        providerCostMicros: numberOrNull(row.providerCostMicros),
      })),
      leaderUsage: leaderUsage.map(row => ({
        ...row,
        inputTokens: numberOrNull(row.inputTokens), outputTokens: numberOrNull(row.outputTokens),
        cachedTokens: numberOrNull(row.cachedTokens), costMicros: numberOrNull(row.costMicros),
      })),
      leaderTaskUsage: leaderTaskUsage.map(row => ({
        ...row, inputTokens: numberOrNull(row.inputTokens), outputTokens: numberOrNull(row.outputTokens),
        costMicros: numberOrNull(row.costMicros),
      })),
      openRouterBalance,
    };
  });

  app.put('/api/admin/source', async request => {
    const userId = await requireAdmin(request, true);
    const input = parseRequest(sourceWorkspaceSchema, request.body);
    if (!encryptionKey) {
      throw new ApiError(503, 'SOURCE_CONFIGURATION_UNAVAILABLE', 'Nie skonfigurowano bezpiecznej obsługi repozytorium Source.');
    }

    const verified = await verifyRepositoryAccess({
      prisma,
      userId,
      githubAccountId: input.githubAccountId,
      repository: input.repository,
      encryptionKey: encryptionKey(),
      fetcher,
    });
    const current = await prisma.sourceWorkspace.findUnique({
      where: { adminUserId: userId },
      select: {
        githubAccountId: true,
        projectId: true,
        project: { select: { repository: true } },
      },
    });
    if (current?.githubAccountId === verified.githubAccountId &&
        current.project.repository === verified.repository) {
      return {
        source: {
          githubAccountId: current.githubAccountId,
          project: { id: current.projectId, repository: verified.repository },
        },
      };
    }

    const source = await prisma.$transaction(async tx => {
      let projectId = current?.projectId;
      if (current) {
        const [activeTasks, activeExecutions] = await Promise.all([
          tx.projectTask.count({
            where: { projectId: current.projectId, status: 'IN_PROGRESS' },
          }),
          tx.teamExecution.count({
            where: {
              team: { projectId: current.projectId },
              state: { notIn: ['STOPPED', 'RELEASED'] },
            },
          }),
        ]);
        if (activeTasks > 0 || activeExecutions > 0) {
          throw new ApiError(409, 'SOURCE_PROJECT_BUSY', 'Nie można zmienić konta ani repozytorium Source podczas aktywnej pracy botów.');
        }
        if (current.project.repository !== verified.repository) {
          projectId = undefined;
        }
      }

      const project = projectId
        ? await tx.project.update({
            where: { id: projectId },
            data: {
              mainGithubAccountId: verified.githubAccountId,
              repositoryId: verified.repositoryId,
              defaultBranch: verified.defaultBranch,
            },
            select: { id: true, name: true, repository: true, defaultBranch: true },
          })
        : await tx.project.create({
            data: {
              userId,
              name: 'Copilot Control Center',
              projectType: 'APPLICATION_MAINTENANCE',
              description: 'Projekt źródłowy aplikacji Copilot Control Center.',
              brief: 'Rozwój i utrzymanie aplikacji Copilot Control Center.',
              repository: verified.repository,
              repositoryId: verified.repositoryId,
              defaultBranch: verified.defaultBranch,
              mainGithubAccountId: verified.githubAccountId,
            },
            select: { id: true, name: true, repository: true, defaultBranch: true },
          });
      const saved = await tx.sourceWorkspace.upsert({
        where: { adminUserId: userId },
        create: {
          adminUserId: userId,
          projectId: project.id,
          githubAccountId: verified.githubAccountId,
        },
        update: {
          projectId: project.id,
          githubAccountId: verified.githubAccountId,
        },
        select: { githubAccountId: true },
      });
      await tx.auditEvent.create({
        data: {
          userId,
          action: 'ADMIN_SOURCE_REPOSITORY_UPDATED',
          targetType: 'SourceWorkspace',
          targetId: project.id,
          details: {
            githubAccountId: saved.githubAccountId,
            repository: verified.repository,
          },
        },
      });
      return { githubAccountId: saved.githubAccountId, project };
    });
    return { source };
  });

  app.post('/api/admin/act-as', async (request) => {
    const adminId = await requireAdmin(request, true);
    const { userId } = parseRequest(actAsSchema, request.body);
    const target = await prisma.user.findFirst({
      where: { id: userId, lockedAt: null },
      select: { id: true, displayName: true, email: true, identityLogin: true },
    });
    if (!target) {
      throw new ApiError(404, 'ADMIN_ACT_AS_ACCOUNT_NOT_FOUND', 'Nie znaleziono aktywnego konta do obsługi.');
    }
    await prisma.auditEvent.create({
      data: {
        userId: adminId,
        action: 'ADMIN_ACT_AS_STARTED',
        targetType: 'User',
        targetId: target.id,
      },
    });
    return {
      user: {
        id: target.id,
        label: target.displayName || target.email || target.identityLogin || target.id,
      },
    };
  });

  app.get('/api/admin/bot-availability', async (request) => {
    await requireAdmin(request, false);
    return { overrides: await getBotAvailabilityOverrides(prisma) };
  });

  app.patch('/api/admin/bot-availability', async (request) => {
    const userId = await requireAdmin(request, true);
    const input = parseRequest(botAvailabilityUpdateSchema, request.body);
    if (input.kind === 'role' && !botRoles.some((item) => item.id === input.id)) {
      throw new ApiError(404, 'BOT_ROLE_NOT_FOUND', 'Nie znaleziono roli w katalogu botów.');
    }
    if (input.kind === 'skill' && !botSkills.some((item) => item.id === input.id)) {
      throw new ApiError(404, 'BOT_SKILL_NOT_FOUND', 'Nie znaleziono skilla w katalogu botów.');
    }
    if (input.kind === 'skill' && input.id === 'qa-testing' && !input.available) {
      throw new ApiError(409, 'BOT_SKILL_REQUIRED', 'Skill Testowanie QA musi pozostać dostępny.');
    }
    const definition = input.kind === 'definition' ? await prisma.botDefinition.findUnique({
      where: { id: input.id },
      select: { id: true, sourceDefinitionId: true },
    }) : null;
    if (input.kind === 'definition' && !definition) {
      throw new ApiError(404, 'BOT_DEFINITION_NOT_FOUND', 'Nie znaleziono definicji bota.');
    }
    const targetId = definition?.sourceDefinitionId ?? input.id;

    await prisma.$transaction(async (tx) => {
      const [current] = await tx.$queryRaw<{ overrides: unknown }[]>`
        SELECT "overrides" FROM "BotCatalogAvailability"
        WHERE "id" = 'global' FOR UPDATE
      `;
      if (!current) {
        throw new ApiError(500, 'BOT_AVAILABILITY_NOT_INITIALIZED', 'Nie zainicjalizowano ustawień katalogu botów.');
      }
      const currentOverrides = parseBotAvailabilityOverrides(current.overrides);
      const overrides = structuredClone(currentOverrides);
      const group = input.kind === 'role'
        ? 'roles'
        : input.kind === 'skill'
          ? 'skills'
          : 'definitions';
      overrides[group] ??= {};
      overrides[group][targetId] = input.available;
      await tx.botCatalogAvailability.update({
        where: { id: 'global' },
        data: { overrides },
      });
      await tx.auditEvent.create({
        data: {
          userId,
          action: 'ADMIN_BOT_AVAILABILITY_UPDATED',
          targetType: input.kind,
          targetId: input.id,
          details: { available: input.available },
        },
      });
    });
    return { kind: input.kind, id: input.id, available: input.available };
  });

  app.get('/api/admin/accounts', async (request) => {
    await requireAdmin(request, false);
    const query = parseRequest(listQuerySchema, request.query);
    const where = {
      AND: [
        ...(query.q
          ? [{
          OR: [
            { email: { contains: query.q, mode: 'insensitive' as const } },
            { displayName: { contains: query.q, mode: 'insensitive' as const } },
            { identityLogin: { contains: query.q, mode: 'insensitive' as const } },
            { githubAccounts: { some: { login: { contains: query.q, mode: 'insensitive' as const } } } },
          ],
          }]
          : []),
        ...(query.email ? [{ email: { contains: query.email, mode: 'insensitive' as const } }] : []),
        ...(query.name ? [{ displayName: { contains: query.name, mode: 'insensitive' as const } }] : []),
        ...(query.login ? [{
          OR: [
            { identityLogin: { contains: query.login, mode: 'insensitive' as const } },
            { githubAccounts: { some: { login: { contains: query.login, mode: 'insensitive' as const } } } },
          ],
        }] : []),
        ...(query.status === 'locked'
          ? [{ lockedAt: { not: null } }]
          : query.status === 'active'
            ? [{ lockedAt: null }]
            : []),
        ...(query.role === 'all' ? [] : [{ role: query.role }]),
        ...(query.plan === 'all'
          ? []
          : query.plan === 'none'
            ? [{ tokenWallet: { is: null } }]
            : [{ tokenWallet: { is: { plan: query.plan } } }]),
      ],
    };
    const pageSize = 50;
    const [total, users] = await Promise.all([
      prisma.user.count({ where }),
      prisma.user.findMany({
        where,
        skip: (query.page - 1) * pageSize,
        take: pageSize,
        orderBy: { createdAt: 'desc' },
        select: {
          id: true,
          role: true,
          email: true,
          displayName: true,
          identityLogin: true,
          avatarUrl: true,
          createdAt: true,
          lockedAt: true,
          lockedReason: true,
          tokenWallet: {
            select: { plan: true, balanceMicros: true, reservedMicros: true },
          },
          _count: {
            select: { githubAccounts: true, bots: true, botDefinitions: true, projects: true, teams: true },
          },
        },
      }),
    ]);

    return {
      users: users.map(({ tokenWallet, ...user }) => ({
        ...user,
        wallet: tokenWallet ? {
          plan: tokenWallet.plan,
          balance: assertTokenPrecision(tokenWallet.balanceMicros),
          reserved: assertTokenPrecision(tokenWallet.reservedMicros),
        } : null,
      })),
      page: query.page,
      pageSize,
      total,
    };
  });

  app.get('/api/admin/accounts/:id', async (request) => {
    await requireAdmin(request, false);
    const { id } = parseRequest(accountIdSchema, request.params);
    const user = await prisma.user.findUnique({
      where: { id },
      select: {
        id: true,
        role: true,
        email: true,
        displayName: true,
        identityLogin: true,
        bio: true,
        avatarUrl: true,
        createdAt: true,
        updatedAt: true,
        lockedAt: true,
        lockedReason: true,
        githubAccounts: {
          select: { id: true, login: true, status: true, createdAt: true },
          orderBy: { createdAt: 'desc' },
        },
        bots: {
          select: {
            id: true,
            name: true,
            systemPrompt: true,
            repository: true,
            defaultBranch: true,
            status: true,
            createdAt: true,
            project: { select: { id: true, name: true } },
          },
          orderBy: { updatedAt: 'desc' },
        },
        botDefinitions: {
          select: {
            id: true,
            name: true,
            role: true,
            description: true,
            systemPrompt: true,
            skills: true,
            isPublic: true,
            deletedAt: true,
            createdAt: true,
          },
          orderBy: { updatedAt: 'desc' },
        },
        projects: {
          select: {
            id: true,
            name: true,
            description: true,
            brief: true,
            repositoryContext: true,
            repository: true,
            deletedAt: true,
            createdAt: true,
            updatedAt: true,
          },
          orderBy: { updatedAt: 'desc' },
        },
        teams: {
          select: {
            id: true,
            name: true,
            description: true,
            deletedAt: true,
            createdAt: true,
            project: { select: { id: true, name: true } },
            bots: { select: { bot: { select: { id: true, name: true, status: true } } } },
          },
          orderBy: { createdAt: 'desc' },
        },
        tokenWallet: {
          select: {
            plan: true,
            balanceMicros: true,
            reservedMicros: true,
            grantedMicros: true,
            grantMonth: true,
            updatedAt: true,
          },
        },
        tokenEntries: {
          select: { id: true, kind: true, amountMicros: true, reservedDelta: true, createdAt: true },
          orderBy: { createdAt: 'desc' },
          take: 30,
        },
        costEntries: {
          select: { id: true, category: true, amountMinor: true, currency: true, description: true, source: true, occurredOn: true },
          orderBy: { occurredOn: 'desc' },
          take: 30,
        },
        _count: {
          select: { githubAccounts: true, bots: true, botDefinitions: true, projects: true, teams: true, aiAnalyses: true, tokenEntries: true, costEntries: true, taskRuns: true },
        },
      },
    });

    if (!user) throw new ApiError(404, 'ACCOUNT_NOT_FOUND', 'Nie znaleziono konta.');
    const [activity, recentActivityCount] = await Promise.all([
      prisma.auditEvent.findMany({
        where: {
          OR: [
            { userId: id },
            { targetType: 'User', targetId: id },
          ],
        },
        select: {
          id: true,
          action: true,
          targetType: true,
          createdAt: true,
        },
        orderBy: { createdAt: 'desc' },
        take: 100,
      }),
      prisma.auditEvent.count({
        where: {
          OR: [
            { userId: id, createdAt: { gte: new Date(Date.now() - 30 * 24 * 60 * 60 * 1000) } },
            { targetType: 'User', targetId: id, createdAt: { gte: new Date(Date.now() - 30 * 24 * 60 * 60 * 1000) } },
          ],
        },
      }),
    ]);
    const { tokenWallet, tokenEntries, ...account } = user;
    return {
      account,
      wallet: tokenWallet ? {
        plan: tokenWallet.plan,
        balance: assertTokenPrecision(tokenWallet.balanceMicros),
        reserved: assertTokenPrecision(tokenWallet.reservedMicros),
        granted: assertTokenPrecision(tokenWallet.grantedMicros),
        grantMonth: tokenWallet.grantMonth,
        updatedAt: tokenWallet.updatedAt,
      } : null,
      tokenEntries: tokenEntries.map(({ amountMicros, reservedDelta, ...entry }) => ({
        ...entry,
        amount: assertTokenPrecision(amountMicros),
        reservedDelta: assertTokenPrecision(reservedDelta),
      })),
      activity: {
        events: activity,
        last30Days: recentActivityCount,
      },
      billing: {
        providerConfigured: false,
        paymentStatus: 'NOT_INTEGRATED',
        message: 'Aplikacja nie ma obecnie operatora płatności ani potwierdzonych statusów transakcji.',
      },
    };
  });

  app.get('/api/admin/accounts/:id/logs', async (request, reply) => {
    const adminId = await requireAdmin(request, false);
    const { id } = parseRequest(accountIdSchema, request.params);
    const { kind, page } = parseRequest(userLogQuerySchema, request.query);
    const account = await prisma.user.findUnique({ where: { id }, select: { id: true } });
    if (!account) throw new ApiError(404, 'ACCOUNT_NOT_FOUND', 'Nie znaleziono konta.');
    await prisma.auditEvent.create({ data: {
      userId: adminId, action: 'ADMIN_USER_LOGS_VIEWED', targetType: 'User', targetId: id,
      requestId: request.id, details: { kind, page },
    } });
    reply.header('Cache-Control', 'no-store');
    const skip = (page - 1) * 50;
    const orderBy = [{ createdAt: 'desc' as const }, { id: 'desc' as const }];
    if (kind === 'private') {
      const entries = await prisma.communityMessage.findMany({
        where: { conversation: { OR: [{ participantOneId: id }, { participantTwoId: id }] } },
        skip, take: 51, orderBy,
        select: { id: true, conversationId: true, content: true, createdAt: true,
          sender: { select: { id: true, displayName: true } },
          conversation: { select: {
            participantOne: { select: { id: true, displayName: true } },
            participantTwo: { select: { id: true, displayName: true } },
          } } },
      });
      return { kind, page, entries: entries.slice(0, 50), hasMore: entries.length > 50 };
    }
    if (kind === 'global') {
      const entries = await prisma.communityChatMessage.findMany({
        where: { authorId: id }, skip, take: 51, orderBy,
        select: { id: true, content: true, createdAt: true },
      });
      return { kind, page, entries: entries.slice(0, 50), hasMore: entries.length > 50 };
    }
    if (kind === 'assistant') {
      const entries = await prisma.workspaceAssistantLog.findMany({
        where: { userId: id }, skip, take: 51, orderBy,
        select: { id: true, question: true, answer: true, source: true, createdAt: true },
      });
      return { kind, page, entries: entries.slice(0, 50), hasMore: entries.length > 50 };
    }
    if (kind === 'ai-usage') {
      const entries = await prisma.aiAnalysis.findMany({
        where: { userId: id }, skip, take: 51, orderBy,
        select: {
          id: true, kind: true, status: true, model: true, createdAt: true,
          estimatedCostMicros: true, reservedCostMicros: true,
          inputTokens: true, cachedTokens: true, outputTokens: true,
          project: { select: { name: true } },
        },
      });
      return {
        kind, page, hasMore: entries.length > 50,
        entries: entries.slice(0, 50).map(({ estimatedCostMicros, reservedCostMicros, ...entry }) => ({
          ...entry,
          tokens: estimatedCostMicros === null ? null : tokensFromMicros(estimatedCostMicros),
          costUsd: estimatedCostMicros === null ? null : estimatedCostMicros / 1_000_000,
          reservedTokens: tokensFromMicros(reservedCostMicros),
          reservedUsd: reservedCostMicros / 1_000_000,
        })),
      };
    }
    if (kind === 'planning') {
      const entries = await prisma.aiAnalysis.findMany({
        where: { userId: id, kind: 'TEAM_TASKS', inputContext: { path: ['chatMode'], equals: true } },
        skip, take: 51, orderBy,
        select: { id: true, inputContext: true, result: true, status: true, createdAt: true },
      });
      return { kind, page, hasMore: entries.length > 50, entries: entries.slice(0, 50).map(entry => {
        const context = z.object({ instructions: z.string().optional() }).safeParse(entry.inputContext);
        const result = z.object({ summary: z.string().optional() }).safeParse(entry.result);
        return { id: entry.id, createdAt: entry.createdAt, status: entry.status,
          question: context.success ? context.data.instructions ?? '' : '',
          answer: result.success ? result.data.summary ?? '' : '' };
      }) };
    }
    if (kind === 'bot') {
      const entries = await prisma.botMessage.findMany({
        where: { bot: { userId: id } }, skip, take: 51, orderBy,
        select: { id: true, role: true, content: true, createdAt: true, bot: { select: { name: true } } },
      });
      return { kind, page, entries: entries.slice(0, 50), hasMore: entries.length > 50 };
    }
    const entries = await prisma.userActivityLog.findMany({
      where: { userId: id, createdAt: { gte: new Date(Date.now() - 30 * 24 * 60 * 60 * 1000) } },
      skip, take: 51, orderBy,
      select: { id: true, actorId: true, method: true, route: true, status: true, createdAt: true },
    });
    return { kind, page, entries: entries.slice(0, 50), hasMore: entries.length > 50 };
  });

  app.patch('/api/admin/accounts/:id/resources/:type/:resourceId', async (request) => {
    const adminId = await requireAdmin(request, true);
    const { id, type, resourceId } = parseRequest(resourceParamsSchema, request.params);
    try {
      await prisma.$transaction(async (tx) => {
        let targetType: string;
        let changedFields: string[];
        switch (type) {
          case 'project': {
            const input = parseRequest(projectUpdateSchema, request.body);
            const target = await tx.project.findFirst({
              where: { id: resourceId, userId: id, deletedAt: null },
              select: { id: true },
            });
            if (!target) throw new ApiError(404, 'ADMIN_RESOURCE_NOT_FOUND', 'Nie znaleziono aktywnego projektu tego konta.');
            await tx.project.update({ where: { id: resourceId }, data: input });
            targetType = 'Project';
            changedFields = Object.keys(input);
            break;
          }
          case 'team': {
            const input = parseRequest(teamUpdateSchema, request.body);
            const target = await tx.team.findFirst({
              where: { id: resourceId, userId: id, deletedAt: null },
              select: { id: true },
            });
            if (!target) throw new ApiError(404, 'ADMIN_RESOURCE_NOT_FOUND', 'Nie znaleziono aktywnego zespołu tego konta.');
            await tx.team.update({ where: { id: resourceId }, data: input });
            targetType = 'Team';
            changedFields = Object.keys(input);
            break;
          }
          case 'bot': {
            const input = parseRequest(botUpdateSchema, request.body);
            const target = await tx.bot.findFirst({
              where: { id: resourceId, userId: id },
              select: { id: true },
            });
            if (!target) throw new ApiError(404, 'ADMIN_RESOURCE_NOT_FOUND', 'Nie znaleziono bota tego konta.');
            await tx.bot.update({ where: { id: resourceId }, data: input });
            targetType = 'Bot';
            changedFields = Object.keys(input);
            break;
          }
          case 'bot-definition': {
            const input = parseRequest(definitionUpdateSchema, request.body);
            const target = await tx.botDefinition.findFirst({
              where: { id: resourceId, userId: id, deletedAt: null },
              select: { id: true },
            });
            if (!target) throw new ApiError(404, 'ADMIN_RESOURCE_NOT_FOUND', 'Nie znaleziono aktywnej definicji bota tego konta.');
            await tx.botDefinition.update({ where: { id: resourceId }, data: input });
            targetType = 'BotDefinition';
            changedFields = Object.keys(input);
            break;
          }
        }
        await tx.auditEvent.create({
          data: {
            userId: adminId,
            action: 'ADMIN_ACCOUNT_RESOURCE_UPDATED',
            targetType,
            targetId: resourceId,
            details: { accountId: id, fields: changedFields },
          },
        });
      });
    } catch (error) {
      if (isUniqueConstraintError(error)) {
        throw new ApiError(409, 'ADMIN_RESOURCE_CONFLICT', 'Nazwa elementu jest już używana na tym koncie.');
      }
      throw error;
    }
    return { updated: true };
  });

  app.patch('/api/admin/accounts/:id', async (request) => {
    const adminId = await requireAdmin(request, true);
    const { id } = parseRequest(accountIdSchema, request.params);
    const input = parseRequest(accountUpdateSchema, request.body);
    if (antivirus && input.avatarUrl?.startsWith('data:image/')) {
      await antivirus.scanFile(Buffer.from(input.avatarUrl.split(',')[1]!, 'base64'));
    }
    const { plan, tokenAdjustment, role, ...profile } = input;

    try {
      await prisma.$transaction(async (tx) => {
        const current = await tx.user.findUnique({
          where: { id },
          select: { id: true, role: true },
        });
        if (!current) throw new ApiError(404, 'ACCOUNT_NOT_FOUND', 'Nie znaleziono konta.');

        if (role === 'USER' && current.role === 'ADMIN') {
          await tx.$queryRaw`SELECT "id" FROM "User" WHERE "role" = 'ADMIN' AND "lockedAt" IS NULL FOR UPDATE`;
          const otherAdmins = await tx.user.count({
            where: { id: { not: id }, role: 'ADMIN', lockedAt: null },
          });
          if (otherAdmins === 0) {
            throw new ApiError(409, 'LAST_ADMIN_REQUIRED', 'Nie można odebrać roli ostatniemu aktywnemu administratorowi.');
          }
        }

        if (Object.keys(profile).length || role) {
          await tx.user.update({ where: { id }, data: { ...profile, ...(role ? { role } : {}) } });
        }

        if (plan !== undefined || tokenAdjustment !== undefined) {
          await tx.$queryRaw`SELECT "id" FROM "User" WHERE "id" = ${id} FOR UPDATE`;
          const wallet = await tx.tokenWallet.upsert({
            where: { userId: id },
            create: {
              userId: id,
              ...(plan !== undefined ? { plan } : {}),
              updatedAt: new Date(),
            },
            update: plan !== undefined ? { plan } : {},
          });
          if (tokenAdjustment !== undefined) {
            const delta = BigInt(tokenAdjustment * microsPerToken);
            if (wallet.balanceMicros + delta < wallet.reservedMicros) {
              throw new ApiError(409, 'TOKEN_BALANCE_RESERVED', 'Saldo po korekcie nie może być niższe od zarezerwowanych tokenów.');
            }
            await tx.tokenWallet.update({
              where: { userId: id },
              data: { balanceMicros: { increment: delta } },
            });
            await tx.tokenEntry.create({
              data: {
                userId: id,
                key: `admin-adjustment:${randomUUID()}`,
                kind: 'ADMIN_ADJUSTMENT',
                amountMicros: delta,
              },
            });
          }
        }

        await tx.auditEvent.create({
          data: {
            userId: adminId,
            action: 'ADMIN_ACCOUNT_UPDATED',
            targetType: 'User',
            targetId: id,
            details: {
              fields: Object.keys(input).filter((key) => key !== 'tokenAdjustment'),
              tokenAdjustment: tokenAdjustment ?? null,
            },
          },
        });
      });
    } catch (error) {
      if (isUniqueConstraintError(error)) {
        throw new ApiError(409, 'EMAIL_ALREADY_IN_USE', 'Ten adres e-mail jest już używany.');
      }
      throw error;
    }
    return { updated: true };
  });

  app.patch('/api/admin/accounts/:id/lock', async (request) => {
    const adminId = await requireAdmin(request, true);
    const { id } = parseRequest(accountIdSchema, request.params);
    const input = parseRequest(lockSchema, request.body);
    if (input.locked && id === adminId) {
      throw new ApiError(409, 'SELF_LOCK_FORBIDDEN', 'Nie można zablokować własnego konta administratora.');
    }

    await prisma.$transaction(async (tx) => {
      const target = await tx.user.findUnique({
        where: { id },
        select: { id: true, role: true, lockedAt: true },
      });
      if (!target) throw new ApiError(404, 'ACCOUNT_NOT_FOUND', 'Nie znaleziono konta.');
      if (input.locked && target.role === 'ADMIN' && !target.lockedAt) {
        await tx.$queryRaw`SELECT "id" FROM "User" WHERE "role" = 'ADMIN' AND "lockedAt" IS NULL FOR UPDATE`;
        const otherAdmins = await tx.user.count({
          where: { id: { not: id }, role: 'ADMIN', lockedAt: null },
        });
        if (otherAdmins === 0) {
          throw new ApiError(409, 'LAST_ADMIN_REQUIRED', 'Nie można zablokować ostatniego aktywnego administratora.');
        }
      }
      await tx.user.update({
        where: { id },
        data: {
          lockedAt: input.locked ? new Date() : null,
          lockedReason: input.locked ? input.reason || null : null,
        },
      });
      if (input.locked) {
        await tx.authSession.updateMany({
          where: { userId: id, revokedAt: null },
          data: { revokedAt: new Date() },
        });
      }
      await tx.auditEvent.create({
        data: {
          userId: adminId,
          action: input.locked ? 'ADMIN_ACCOUNT_LOCKED' : 'ADMIN_ACCOUNT_UNLOCKED',
          targetType: 'User',
          targetId: id,
          details: input.locked ? { reason: input.reason || null } : undefined,
        },
      });
    });
    return { locked: input.locked };
  });
}
