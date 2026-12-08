import { createHash } from 'node:crypto';
import { z } from 'zod';
import type { AiAnalysis, Prisma, PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { reserveAiAnalysisInTransaction } from './budget.ts';
import { projectBriefFingerprint, projectBriefSurveySchema } from './project-brief.ts';
import { lockBriefTokenBudget } from './project-brief-token-pool.ts';
import { lockTokenWallet, renewTokenWallet, roundTokenMicrosUp } from './tokens.ts';
import {
  loadProjectBriefBackgroundSettings, projectBriefBackgroundSettingsSchema,
} from './project-brief-background-settings.ts';

const checkpointKey = 'background-handoff';
const contextSchema = z.object({
  survey: projectBriefSurveySchema,
  sourceUpdatedAt: z.iso.datetime(),
  checkpointSourceUpdatedAt: z.iso.datetime().optional(),
  documentMode: z.enum(['basic', 'extended', 'complete']),
  generationStage: z.enum(['specification', 'generate']),
  approvedSpecificationId: z.string().optional(),
  workflowBudgetTokens: z.number().int().positive().optional(),
  documentTeamId: z.string().optional(),
  regenerateCategory: z.enum(['illustrations', 'references', 'descriptions']).optional(),
  background: projectBriefBackgroundSettingsSchema,
});

type Handoff = {
  status: 'queued' | 'blocked' | 'completed' | 'waiting';
  nextAnalysisId?: string;
  message?: string;
  notificationId?: string;
  deliveryPending?: boolean;
};

function requestKey(id: string): string {
  const bytes = createHash('sha256').update(`brief-background:${id}`).digest().subarray(0, 16);
  bytes[6] = (bytes[6]! & 15) | 64;
  bytes[8] = (bytes[8]! & 63) | 128;
  const hex = bytes.toString('hex');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

async function saveHandoff(
  tx: Prisma.TransactionClient, job: AiAnalysis, handoff: Handoff, notify: boolean,
): Promise<void> {
  if (notify && handoff.status !== 'queued') {
    const finished = handoff.status === 'completed';
    const notification = await tx.notification.create({
      data: {
        userId: job.userId,
        type: finished ? 'PROJECT_BRIEF_COMPLETED' : 'PROJECT_BRIEF_WAITING',
        title: finished ? 'Dokumentacja jest gotowa' : 'Generator dokumentacji wymaga uwagi',
        body: handoff.message ?? 'Otwórz generator, aby sprawdzić zapisany postęp.',
      },
    });
    handoff.notificationId = notification.id;
    handoff.deliveryPending = true;
  }
  await tx.projectBriefCheckpoint.create({
    data: {
      analysisId: job.id, checkpointKey, phase: 'background_handoff',
      inputHash: createHash('sha256').update(job.id).digest('hex'),
      result: handoff,
    },
  });
}

/** Processes one durable handoff. No paid request is retried after an uncertain outcome. */
export async function processProjectBriefBackground(prisma: PrismaClient): Promise<boolean> {
  const candidate = await prisma.aiAnalysis.findFirst({
    where: {
      teamId: null,
      project: { is: { deletedAt: null } },
      user: { aiAnalyses: { none: { status: { in: ['QUEUED', 'RUNNING'] } } } },
      OR: [
        { kind: 'PROJECT_BRIEF_SPECIFICATION', status: { in: ['COMPLETED', 'PAUSED', 'FAILED', 'UNKNOWN'] } },
        { kind: 'PROJECT_BRIEF', status: { in: ['COMPLETED', 'PAUSED', 'FAILED', 'UNKNOWN'] } },
      ],
      AND: [
        { OR: [
          { inputContext: { path: ['background', 'automaticApproval'], equals: true } },
          { inputContext: { path: ['background', 'notifications'], equals: true } },
        ] },
      ],
      projectBriefCheckpoints: { none: { checkpointKey } },
    },
    orderBy: [{ finishedAt: 'asc' }, { id: 'asc' }],
  });
  if (!candidate || !candidate.projectId) return false;
  try {
    return await prisma.$transaction(async tx => {
    const locked = await tx.$queryRaw<{ id: string }[]>`
      SELECT "id" FROM "Project" WHERE "id" = ${candidate.projectId}
        AND "userId" = ${candidate.userId} AND "deletedAt" IS NULL FOR UPDATE
    `;
    if (locked.length !== 1) return false;
    await lockBriefTokenBudget(tx);
    const job = await tx.aiAnalysis.findUniqueOrThrow({ where: { id: candidate.id } });
    if (await tx.projectBriefCheckpoint.findUnique({
      where: { analysisId_checkpointKey: { analysisId: job.id, checkpointKey } },
    })) return true;
    const reset = await tx.$queryRaw<{ id: string }[]>`
      SELECT r."id" FROM "AuditEvent" r
      JOIN "AiAnalysis" a ON a."id" = ${job.id}
      WHERE r."userId" = ${job.userId} AND r."action" = 'PROJECT_BRIEF_RESTARTED'
        AND r."targetType" = 'Project' AND r."targetId" = ${candidate.projectId}
        AND r."createdAt" >= a."createdAt"
      LIMIT 1
    `;
    if (reset.length > 0) {
      await saveHandoff(tx, job, { status: 'blocked', message: 'Dokumentacja została zresetowana.' }, false);
      return true;
    }
    const parsed = contextSchema.safeParse(job.inputContext);
    if (!parsed.success) {
      throw new ApiError(409, 'PROJECT_BRIEF_BACKGROUND_INVALID', 'Nieprawidłowy zapis pracy w tle.');
    }
    const context = parsed.data;
    const settings = await loadProjectBriefBackgroundSettings(tx, job.userId, candidate.projectId!);
    const notify = context.background.notifications && settings.notifications;
    const complete = job.kind === 'PROJECT_BRIEF' && job.status === 'COMPLETED';
    if (complete) {
      await saveHandoff(tx, job, { status: 'completed', message: 'PDF zapisano w projekcie.' }, notify);
      return true;
    }
    const wantsContinuation = job.kind === 'PROJECT_BRIEF_SPECIFICATION' && job.status === 'COMPLETED' ||
      job.kind === 'PROJECT_BRIEF' && job.status === 'PAUSED' &&
      ['PROJECT_BRIEF_CONTINUATION_REQUIRED', 'PROJECT_BRIEF_WALLET_REQUIRED'].includes(job.errorCode ?? '');
    if (!wantsContinuation || !context.background.automaticApproval || !settings.automaticApproval) {
      const message = job.errorMessage ??
        (wantsContinuation ? 'Zatwierdź pulę tokenów, aby kontynuować.' : 'Sprawdź status generowania.');
      await saveHandoff(tx, job, { status: 'waiting', message }, notify);
      return true;
    }
    const latest = await tx.aiAnalysis.findFirst({
      where: { userId: job.userId, projectId: job.projectId, teamId: null,
        kind: { in: ['PROJECT_BRIEF', 'PROJECT_BRIEF_SPECIFICATION'] } },
      orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
    });
    if (latest?.id !== job.id) {
      await saveHandoff(tx, job, { status: 'blocked', message: 'Istnieje nowsze zadanie dokumentacji.' }, false);
      return true;
    }
    const project = await tx.project.findFirstOrThrow({
      where: { id: candidate.projectId!, userId: job.userId, deletedAt: null },
      select: { id: true, userId: true, name: true, description: true, brief: true, repository: true, updatedAt: true },
    });
    if (project.updatedAt.toISOString() !== context.sourceUpdatedAt) {
      await saveHandoff(tx, job, { status: 'blocked', message: 'Projekt zmienił się. Sprawdź dokumentację przed wznowieniem.' }, notify);
      return true;
    }
    const specificationId = job.kind === 'PROJECT_BRIEF_SPECIFICATION' ? job.id : context.approvedSpecificationId;
    if (!specificationId) {
      await saveHandoff(tx, job, { status: 'blocked', message: 'Brakuje zatwierdzonej specyfikacji.' }, notify);
      return true;
    }
    const specification = await tx.aiAnalysis.findFirst({
      where: { id: specificationId, userId: job.userId, projectId: job.projectId,
        kind: 'PROJECT_BRIEF_SPECIFICATION', status: 'COMPLETED' },
    });
    if (!specification || specification.estimatedCostMicros === null) {
      await saveHandoff(tx, job, { status: 'blocked', message: 'Nie potwierdzono kosztu specyfikacji.' }, notify);
      return true;
    }
    const attempts = await tx.aiAnalysis.findMany({
      where: { userId: job.userId, projectId: job.projectId, kind: 'PROJECT_BRIEF',
        inputContext: { path: ['approvedSpecificationId'], equals: specificationId } },
    });
    if (attempts.some(attempt => attempt.status === 'UNKNOWN' || attempt.estimatedCostMicros === null)) {
      await saveHandoff(tx, job, { status: 'blocked', message: 'Koszt poprzedniego wywołania nie jest znany. Wymagane jest potwierdzenie.' }, notify);
      return true;
    }
    if (attempts.length >= 48) {
      await saveHandoff(tx, job, { status: 'blocked', message: 'Osiągnięto techniczny limit wznowień. Skontaktuj się z administratorem.' }, notify);
      return true;
    }
    if (await tx.aiAnalysis.findFirst({
      where: { userId: job.userId, status: { in: ['QUEUED', 'RUNNING'] } }, select: { id: true },
    })) return false;
    await lockTokenWallet(tx, job.userId);
    const wallet = await renewTokenWallet(tx, job.userId);
    const available = Number((wallet.balanceMicros - wallet.reservedMicros) / 1000n);
    const committed = Math.ceil((
      roundTokenMicrosUp(specification.estimatedCostMicros) +
      attempts.reduce((sum, attempt) => sum + roundTokenMicrosUp(attempt.estimatedCostMicros!), 0)
    ) / 1000);
    const previous = context.workflowBudgetTokens ?? committed;
    const increment = Math.min(context.background.incrementTokens, settings.incrementTokens);
    const allocation = Math.min(available, 2_000_000, Math.max(increment, previous - committed + increment));
    const budget = committed + allocation;
    if (!Number.isSafeInteger(budget) || allocation <= 0 ||
        (job.kind === 'PROJECT_BRIEF' && budget <= previous)) {
      await saveHandoff(tx, job, { status: 'blocked', message: 'Brak dostępnych tokenów na zwiększenie puli. Doładuj konto i wznów dokumentację.' }, notify);
      return true;
    }
    const next = await reserveAiAnalysisInTransaction(tx, {
      userId: job.userId, projectId: project.id, teamId: null, kind: 'PROJECT_BRIEF',
      requestKey: requestKey(job.id),
      inputFingerprint: projectBriefFingerprint(project, context.survey, context.documentMode),
      inputContext: {
        survey: context.survey, sourceUpdatedAt: project.updatedAt.toISOString(),
        documentMode: context.documentMode, generationStage: 'generate',
        tokenConsent: 'workflow', workflowBudgetTokens: budget,
        approvedSpecificationId: specificationId, background: context.background,
        ...(context.checkpointSourceUpdatedAt ? { checkpointSourceUpdatedAt: context.checkpointSourceUpdatedAt } : {}),
        ...(context.documentTeamId ? { documentTeamId: context.documentTeamId } : {}),
        ...(context.regenerateCategory ? { regenerateCategory: context.regenerateCategory } : {}),
        ...(job.kind === 'PROJECT_BRIEF' ? { resumeAnalysisId: job.id } : {}),
      },
    });
    await saveHandoff(tx, job, { status: 'queued', nextAnalysisId: next.id }, false);
    return true;
    }, { maxWait: 10_000, timeout: 30_000 });
  } catch (error) {
    if (!(error instanceof ApiError)) throw error;
    if (error.code === 'AI_ANALYSIS_ACTIVE') return false;
    return prisma.$transaction(async tx => {
      const locked = await tx.$queryRaw<{ id: string }[]>`
        SELECT "id" FROM "Project" WHERE "id" = ${candidate.projectId}
          AND "userId" = ${candidate.userId} AND "deletedAt" IS NULL FOR UPDATE
      `;
      if (locked.length !== 1) return false;
      if (await tx.projectBriefCheckpoint.findUnique({
        where: { analysisId_checkpointKey: { analysisId: candidate.id, checkpointKey } },
      })) return true;
      const job = await tx.aiAnalysis.findUniqueOrThrow({ where: { id: candidate.id } });
      const context = contextSchema.safeParse(job.inputContext);
      const settings = await loadProjectBriefBackgroundSettings(tx, job.userId, candidate.projectId!);
      await saveHandoff(tx, job, { status: 'blocked', message: error.message },
        context.success && context.data.background.notifications && settings.notifications);
      return true;
    }, { maxWait: 10_000, timeout: 30_000 });
  }
}

export async function deliverProjectBriefBackgroundNotification(
  prisma: PrismaClient,
  dispatch: (message: { userId: string; id: string; type: string; title: string; body: string; createdAt: Date }) => Promise<void>,
): Promise<void> {
  const checkpoint = await prisma.projectBriefCheckpoint.findFirst({
    where: { checkpointKey, result: { path: ['deliveryPending'], equals: true } },
    orderBy: { createdAt: 'asc' },
  });
  if (!checkpoint) return;
  const handoff = z.object({ notificationId: z.string(), deliveryPending: z.literal(true) }).passthrough().parse(checkpoint.result);
  const notification = await prisma.notification.findUniqueOrThrow({ where: { id: handoff.notificationId } });
  await dispatch(notification);
  await prisma.projectBriefCheckpoint.update({
    where: { id: checkpoint.id }, data: { result: { ...handoff, deliveryPending: false } },
  });
}
