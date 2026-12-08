import { createHash } from 'node:crypto';
import { z } from 'zod';
import { Prisma, type PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { botKnowledgeBaseVersion, getBotKnowledgePackageIds } from './bot-catalog.ts';
import { readCustomElements, customBotLimits, botRuntimeTemplate } from './custom-bots.ts';
import { lockTokenWallet, microsPerToken, renewTokenWallet } from '../ai/tokens.ts';

type BotTemplate = {
  roleId: string;
  headSkillIds: string[];
  handSkillIds: string[];
  knowledgeVersion?: string;
  headSkillId?: string;
  handSkillId?: string;
};

function readTemplate(value: unknown): BotTemplate | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null;
  const template = value as Record<string, unknown>;
  if (typeof template.roleId !== 'string') return null;
  const headSkillIds = Array.isArray(template.headSkillIds)
    ? template.headSkillIds
    : typeof template.headSkillId === 'string'
      ? [template.headSkillId]
      : [];
  const handSkillIds = Array.isArray(template.handSkillIds)
    ? template.handSkillIds
    : typeof template.handSkillId === 'string'
      ? [template.handSkillId]
      : [];
  if (
    !headSkillIds.length ||
    !handSkillIds.length ||
    !headSkillIds.every((id): id is string => typeof id === 'string') ||
    !handSkillIds.every((id): id is string => typeof id === 'string')
  ) return null;
  return {
    roleId: template.roleId,
    headSkillIds,
    handSkillIds,
    ...(typeof template.knowledgeVersion === 'string'
      ? { knowledgeVersion: template.knowledgeVersion }
      : {}),
  };
}

export function botProfileFingerprint(value: unknown): string | null {
  const template = readTemplate(value);
  if (!template) return null;
  const saved = value && typeof value === 'object' && !Array.isArray(value)
    ? (value as Record<string, unknown>).profileFingerprint : null;
  if (typeof saved === 'string' && /^[a-f0-9]{64}$/.test(saved)) return saved;
  const knowledgePackages = getBotKnowledgePackageIds(template);
  return createHash('sha256').update(JSON.stringify({
    knowledgeVersion: template.knowledgeVersion ?? botKnowledgeBaseVersion,
    roleId: template.roleId,
    headSkillIds: [...template.headSkillIds].sort(),
    handSkillIds: [...template.handSkillIds].sort(),
    knowledgePackages: [...knowledgePackages].sort(),
    ...(value && typeof value === 'object' && !Array.isArray(value) &&
      typeof (value as Record<string, unknown>).instructionFingerprint === 'string'
        ? { instructionFingerprint: (value as Record<string, unknown>).instructionFingerprint } : {}),
    ...(readCustomElements(value).length ? { customElements: readCustomElements(value) } : {}),
  })).digest('hex');
}

export function botTaskUsageKey(taskId: string): string {
  return createHash('sha256').update(`bot-task-usage:${taskId}`).digest('hex');
}

export type BotProfileMetrics = {
  knowledgeCoverage: number;
  knowledgeTested: boolean;
  practiceCount: number;
  practiceLevel: 'NEW' | 'LEARNING' | 'EXPERIENCED';
  positiveFeedbackCount: number;
  negativeFeedbackCount: number;
  ratingCount: number;
  effectiveness: number | null;
  competencyIndex: number | null;
  testDue: boolean;
  testDueReason: 'BASELINE' | 'USAGE' | 'FEEDBACK' | 'CURRENT';
};

const metricBound = (maximum: number, integer = false) => z.preprocess(
  value => typeof value === 'string' && value.trim()
    ? Number(value.replace(',', '.')) : value,
  (integer ? z.number().int() : z.number()).min(0).max(maximum),
).optional();

export const botMetricSearchSchema = z.object({
  knowledgeCoverageMin: metricBound(100), knowledgeCoverageMax: metricBound(100),
  effectivenessMin: metricBound(100), effectivenessMax: metricBound(100),
  competencyIndexMin: metricBound(100), competencyIndexMax: metricBound(100),
  practiceCountMin: metricBound(2147483647, true), practiceCountMax: metricBound(2147483647, true),
  ratingCountMin: metricBound(2147483647, true), ratingCountMax: metricBound(2147483647, true),
}).superRefine((query, context) => {
  for (const key of ['knowledgeCoverage', 'effectiveness', 'competencyIndex', 'practiceCount', 'ratingCount'] as const) {
    const min = query[`${key}Min`];
    const max = query[`${key}Max`];
    if (min !== undefined && max !== undefined && min > max) {
      context.addIssue({ code: 'custom', path: [`${key}Max`], message: 'Wartość „do” nie może być mniejsza niż „od”.' });
    }
  }
});

export function matchesBotMetricSearch(
  metrics: BotProfileMetrics,
  query: z.infer<typeof botMetricSearchSchema>,
): boolean {
  return (['knowledgeCoverage', 'effectiveness', 'competencyIndex', 'practiceCount', 'ratingCount'] as const)
    .every(key => {
      const min = query[`${key}Min`];
      const max = query[`${key}Max`];
      if (min === undefined && max === undefined) return true;
      if (key === 'knowledgeCoverage' && !metrics.knowledgeTested) return false;
      const actual = metrics[key];
      return actual !== null &&
        (min === undefined || actual >= min) && (max === undefined || actual <= max);
    });
}

export function calculateCompetencyIndex(
  knowledgeCoverage: number,
  positiveFeedbackCount: number,
  negativeFeedbackCount: number,
): { effectiveness: number | null; competencyIndex: number | null } {
  const ratingCount = positiveFeedbackCount + negativeFeedbackCount;
  if (!ratingCount) return { effectiveness: null, competencyIndex: null };
  const effectiveness = Math.round(((positiveFeedbackCount + 2) / (ratingCount + 4)) * 100);
  return {
    effectiveness,
    competencyIndex: Math.round(knowledgeCoverage * 0.3 + effectiveness * 0.7),
  };
}

export async function getBotProfileMetrics(
  prisma: PrismaClient,
  value: unknown,
): Promise<BotProfileMetrics> {
  return (await getBotProfileMetricsForTemplates(prisma, [value]))[0]!;
}

export async function getBotProfileMetricsForTemplates(
  prisma: PrismaClient,
  templates: readonly unknown[],
): Promise<BotProfileMetrics[]> {
  const parsed = templates.map(readTemplate);
  const fingerprints = templates.map(botProfileFingerprint);
  const profiles = await prisma.botProfileMetric.findMany({
    where: { fingerprint: { in: [...new Set(fingerprints.filter((item): item is string => !!item))] } },
  });
  const profileByFingerprint = new Map(profiles.map(profile => [profile.fingerprint, profile]));
  return templates.map((_value, index) => {
    const template = parsed[index];
    const profile = fingerprints[index] ? profileByFingerprint.get(fingerprints[index]!) : null;
    const value = templates[index];
    const assessment = value && typeof value === 'object' && !Array.isArray(value)
      ? (value as Record<string, unknown>).knowledgeAssessment : null;
    const knowledgeCoverage = assessment && typeof assessment === 'object' && !Array.isArray(assessment) &&
      typeof (assessment as Record<string, unknown>).score === 'number'
      ? Math.max(0, Math.min(100, (assessment as { score: number }).score)) : 0;
    const practiceCount = profile?.usageCount ?? 0;
    const positiveFeedbackCount = profile?.positiveFeedbackCount ?? 0;
    const negativeFeedbackCount = profile?.negativeFeedbackCount ?? 0;
    const ratingCount = positiveFeedbackCount + negativeFeedbackCount;
    const { effectiveness, competencyIndex } = calculateCompetencyIndex(
      knowledgeCoverage,
      positiveFeedbackCount,
      negativeFeedbackCount,
    );

    return {
      knowledgeCoverage,
      knowledgeTested: !!assessment,
      practiceCount,
      practiceLevel: practiceCount === 0
        ? 'NEW'
        : practiceCount < 5
          ? 'LEARNING'
          : 'EXPERIENCED',
      positiveFeedbackCount,
      negativeFeedbackCount,
      ratingCount,
      effectiveness,
      competencyIndex,
      testDue: !template || !profile || profile.testDueSince !== null,
      testDueReason: !template || !profile
        ? 'BASELINE'
        : profile.testDueSince === null
          ? 'CURRENT'
          : profile.usageCount - profile.lastAssessmentUsageCount >= 20
            ? 'USAGE'
            : profile.recentRatings.filter(rating => rating === 'DOWN').length >= 2
              ? 'FEEDBACK'
              : 'BASELINE',
    };
  });
}

export async function recordBotTaskUsage(
  tx: Prisma.TransactionClient,
  taskId: string,
): Promise<void> {
  const task = await tx.projectTask.findUnique({
    where: { id: taskId },
    include: { bot: { include: { definition: { select: {
      template: true, sourceAuthorId: true, sourceDefinitionId: true,
    } } } } },
  });
  const fingerprint = botProfileFingerprint(task?.bot ? botRuntimeTemplate(task.bot) : null);
  if (!task || task.status !== 'COMPLETED' || task.bot?.userId !== task.userId || !fingerprint) return;

  const inserted = await tx.botTaskUsage.createMany({
    data: { taskKey: botTaskUsageKey(taskId), profileFingerprint: fingerprint },
    skipDuplicates: true,
  });
  if (!inserted.count) return;

  const definition = task.bot?.definition;
  if (definition?.sourceAuthorId && definition.sourceDefinitionId && definition.sourceAuthorId !== task.userId) {
    // Imports retain author attribution even if the author later withdraws publication.
    const author = await tx.user.findUnique({ where: { id: definition.sourceAuthorId }, select: { id: true } });
    if (author) {
      await lockTokenWallet(tx, author.id);
      await renewTokenWallet(tx, author.id);
      const reward = customBotLimits.rewardTokens * microsPerToken;
      await tx.tokenEntry.create({ data: {
        userId: author.id, key: `bot-reward:${botTaskUsageKey(taskId)}`, kind: 'BOT_USAGE_REWARD', amountMicros: reward,
      } });
      await tx.tokenWallet.update({ where: { userId: author.id }, data: { balanceMicros: { increment: reward } } });
    }
  }

  const now = new Date();
  await tx.botProfileMetric.upsert({
    where: { fingerprint },
    create: { fingerprint, usageCount: 1, testDueSince: now },
    update: { usageCount: { increment: 1 } },
  });
  const profile = await tx.botProfileMetric.findUniqueOrThrow({ where: { fingerprint } });
  if (
    profile.testDueSince === null &&
    profile.usageCount - profile.lastAssessmentUsageCount >= 20
  ) {
    await tx.botProfileMetric.update({
      where: { fingerprint },
      data: { testDueSince: now },
    });
  }
}

export function redactFeedbackLog(
  value: unknown,
): Prisma.InputJsonValue | typeof Prisma.JsonNull {
  const sensitiveKey = /(?:password|passwd|secret|token|api[_-]?key|authorization|cookie)/i;
  const sensitiveValue = /(?:\bBearer\s+[\w.-]+|\b(?:gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{20,})\b)/g;
  const redactText = (text: string) => text
    .replace(sensitiveValue, '[REDACTED]')
    .replace(
      /((?:password|passwd|secret|token|api[_-]?key|authorization|cookie)\s*[:=]\s*["']?)[^\s"',;]+/gi,
      '$1[REDACTED]',
    );
  const visit = (item: unknown, depth: number): Prisma.InputJsonValue | null => {
    if (depth > 12) return '[TRUNCATED]';
    if (typeof item === 'string') return redactText(item).slice(0, 20_000);
    if (typeof item === 'number' || typeof item === 'boolean' || item === null) return item;
    if (Array.isArray(item)) return item.slice(0, 500).map(entry => visit(entry, depth + 1));
    if (typeof item === 'object') {
      return Object.fromEntries(Object.entries(item).slice(0, 500).map(([key, entry]) => [
        key,
        sensitiveKey.test(key) ? '[REDACTED]' : visit(entry, depth + 1),
      ]));
    }
    return String(item);
  };
  return visit(value, 0) ?? Prisma.JsonNull;
}

export async function saveBotTaskFeedback(
  tx: Prisma.TransactionClient,
  input: {
    userId: string;
    teamId: string;
    taskId: string;
    botId: string;
    rating: 'UP' | 'DOWN';
    reason?: string;
    logs?: unknown;
  },
): Promise<void> {
  const task = await tx.projectTask.findFirst({
    where: {
      id: input.taskId,
      userId: input.userId,
      teamId: input.teamId,
      status: 'COMPLETED',
      botId: input.botId,
    },
    include: { bot: { include: { definition: { select: { template: true } } } } },
  });
  if (!task?.bot) {
    throw new ApiError(404, 'BOT_FEEDBACK_TASK_NOT_FOUND', 'Nie znaleziono ukończonego zadania bota.');
  }
  if (input.rating === 'DOWN' && (!input.reason || input.reason.trim().length < 10)) {
    throw new ApiError(400, 'BOT_FEEDBACK_REASON_REQUIRED', 'Opisz powód negatywnej oceny (co najmniej 10 znaków).');
  }

  const usage = await tx.botTaskUsage.findUnique({
    where: { taskKey: botTaskUsageKey(task.id) },
  });
  const fingerprint = usage?.profileFingerprint ??
    botProfileFingerprint(botRuntimeTemplate(task.bot));
  if (!fingerprint) {
    throw new ApiError(409, 'BOT_FEEDBACK_PROFILE_MISSING', 'Nie można przypisać oceny do profilu umiejętności tego bota.');
  }
  if (!usage) await recordBotTaskUsage(tx, task.id);

  await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${fingerprint}))`;
  const profile = await tx.botProfileMetric.findUniqueOrThrow({ where: { fingerprint } });
  const existing = await tx.botTaskFeedback.findUnique({
    where: { taskId_botId: { taskId: task.id, botId: task.botId! } },
  });
  if (existing && existing.userId !== input.userId) {
    throw new ApiError(409, 'BOT_FEEDBACK_ALREADY_SUBMITTED', 'To zadanie zostało już ocenione.');
  }

  const now = new Date();
  const expiresAt = new Date(now);
  expiresAt.setUTCFullYear(expiresAt.getUTCFullYear() + 1);
  await tx.botTaskFeedback.upsert({
    where: { taskId_botId: { taskId: task.id, botId: task.botId! } },
    create: {
      userId: input.userId,
      taskId: task.id,
      botId: task.botId!,
      profileFingerprint: fingerprint,
      rating: input.rating,
      reason: input.rating === 'DOWN' ? input.reason!.trim() : null,
      logs: input.rating === 'DOWN' && input.logs !== undefined
        ? redactFeedbackLog(input.logs)
        : undefined,
      expiresAt,
    },
    update: {
      rating: input.rating,
      reason: input.rating === 'DOWN' ? input.reason!.trim() : null,
      logs: input.rating === 'DOWN' && input.logs !== undefined
        ? redactFeedbackLog(input.logs)
        : Prisma.DbNull,
      expiresAt,
    },
  });

  const positiveFeedbackCount = profile.positiveFeedbackCount +
    Number(input.rating === 'UP') - Number(existing?.rating === 'UP');
  const negativeFeedbackCount = profile.negativeFeedbackCount +
    Number(input.rating === 'DOWN') - Number(existing?.rating === 'DOWN');
  const recent = [...profile.recentRatings];
  recent.push(input.rating);
  const recentRatings = recent.slice(-5);
  const wasDue = profile.testDueSince !== null;
  const testDueSince = wasDue
    ? null
    : recentRatings.filter(rating => rating === 'DOWN').length >= 2
      ? now
      : null;
  await tx.botProfileMetric.update({
    where: { fingerprint },
    data: {
      positiveFeedbackCount,
      negativeFeedbackCount,
      recentRatings,
      testDueSince,
      ...(wasDue ? { lastAssessmentUsageCount: profile.usageCount } : {}),
    },
  });
}
