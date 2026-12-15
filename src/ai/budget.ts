import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import type { AiAnalysis, AiCostPolicy, Prisma, PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { coordinationWindowOpen } from './coordination.ts';
import {
  analysisRequestReservationMicros, analysisModel, analysisModels, defaultActionLimits, researchEmbeddingCostReserveMicros,
  maximumPolicyOutputTokens, usageCostMicros, type AnalysisUsage,
} from './openai.ts';
import { ceilingAnalysisModel } from './models.ts';
import { acceptedTokenQuote, isTokenQuotePreview, requireTokenQuote } from './token-quotes.ts';
import {
  lockTokenWallet, releaseWalletReservation, renewTokenWallet, reserveWalletTokens, roundTokenMicrosUp,
  settleWalletTokens,
} from './tokens.ts';
import { confirmedProjectBriefCost } from './project-brief-usage.ts';
import { allocateBriefTokenPool, closeBriefTokenPools, returnBriefTokenPool } from './project-brief-token-pool.ts';
import { loadProjectBriefBackgroundSettings, projectBriefBackgroundSettingsSchema } from './project-brief-background-settings.ts';

const leaseMilliseconds = 300_000;
const reservationSchema = z.object({
  userId: z.string().min(1),
  projectId: z.string().min(1).nullable(),
  teamId: z.string().min(1).nullable(),
  kind: z.enum(['TEAM_TASKS', 'TEAM_COORDINATION', 'REPOSITORY_CONTEXT', 'PROJECT_BRIEF_SPECIFICATION', 'PROJECT_BRIEF', 'DIAGNOSTIC']),
  requestKey: z.uuid(),
  inputFingerprint: z.string().regex(/^[a-f0-9]{64}$/),
  inputContext: z.record(z.string(), z.json()).optional(),
  imageGenerationCalls: z.number().int().nonnegative().safe().optional(),
  /** Model chosen by the task router for this job; the baseline model when the work is routine. */
  model: z.enum(analysisModels).optional(),
}).strict();

export type AnalysisReservation = z.infer<typeof reservationSchema>;
const isProjectBriefKind = (kind: AnalysisReservation['kind']) =>
  kind === 'PROJECT_BRIEF' || kind === 'PROJECT_BRIEF_SPECIFICATION';
export type AnalysisOutcome =
  | { status: 'UNKNOWN'; errorCode: string; errorMessage: string }
  | {
    status: 'FAILED' | 'PAUSED' | 'CANCELLED';
    billing: { kind: 'not_charged' } | { kind: 'usage'; usage: AnalysisUsage };
    errorCode: string; errorMessage: string; providerResponseId?: string;
  }
  | {
    status: 'COMPLETED'; usage: AnalysisUsage; providerResponseId: string;
    apply: (tx: Prisma.TransactionClient) => Promise<Prisma.InputJsonValue>;
    /** Runs after the job is marked completed, so it may queue the next analysis in the same transaction. */
    followUp?: (tx: Prisma.TransactionClient, result: Prisma.InputJsonValue) => Promise<Prisma.InputJsonValue | undefined>;
  };

function monthAt(now: Date): string {
  if (!Number.isFinite(now.getTime())) throw new Error('An explicit valid budget timestamp is required.');
  return now.toISOString().slice(0, 7);
}

async function lockBudget(tx: Prisma.TransactionClient): Promise<void> {
  await tx.$queryRaw`SELECT 1 AS locked FROM pg_advisory_xact_lock(10626001900::bigint)`;
}

async function period(tx: Prisma.TransactionClient, month: string) {
  return tx.aiBudgetPeriod.upsert({ where: { month }, create: { month }, update: {} });
}

async function reservePeriod(tx: Prisma.TransactionClient, month: string, amount: number): Promise<void> {
  await period(tx, month);
  await tx.aiBudgetPeriod.update({ where: { month }, data: { reservedMicros: { increment: amount } } });
}

export function actionCostLimitMicros(
  policy: Pick<AiCostPolicy, keyof typeof defaultActionLimits> | null,
  input: Pick<AnalysisReservation, 'kind' | 'inputContext' | 'imageGenerationCalls'>,
): number {
  // Provider context/output constraints remain; account balance replaces configurable USD caps. The router may pick
  // any model, so the worst case is bounded by the most expensive one.
  return analysisRequestReservationMicros(272000, maximumPolicyOutputTokens, ceilingAnalysisModel,
    isProjectBriefKind(input.kind) ? 20 : 0,
    input.kind === 'PROJECT_BRIEF' ? input.imageGenerationCalls ?? 0 : 0);
}

async function transferReservation(tx: Prisma.TransactionClient, job: AiAnalysis, now: Date): Promise<AiAnalysis> {
  const month = monthAt(now);
  if (job.budgetMonth === month) return job;
  if (job.providerStartedAt) throw new Error('A submitted analysis cannot change its billing period.');
  await reservePeriod(tx, month, job.reservedCostMicros);
  await tx.aiBudgetPeriod.update({
    where: { month: job.budgetMonth }, data: { reservedMicros: { decrement: job.reservedCostMicros } },
  });
  return tx.aiAnalysis.update({ where: { id: job.id }, data: { budgetMonth: month } });
}

export async function reserveAiAnalysis(
  prisma: PrismaClient, value: AnalysisReservation, now = new Date(),
): Promise<AiAnalysis> {
  const parsed = reservationSchema.safeParse(value);
  if (!parsed.success) throw new ApiError(400, 'INVALID_REQUEST', 'Nieprawidłowe dane rezerwacji analizy.');
  const input = parsed.data;
  const validScope = input.kind === 'DIAGNOSTIC' ? input.projectId === null && input.teamId === null
    : input.kind === 'REPOSITORY_CONTEXT' || isProjectBriefKind(input.kind)
      ? input.projectId !== null && input.teamId === null
      : input.projectId !== null && input.teamId !== null;
  if (!validScope) throw new ApiError(400, 'INVALID_REQUEST', 'Nieprawidłowy zakres analizy.');
  return prisma.$transaction(
    tx => reserveAiAnalysisInTransaction(tx, input, now),
    { maxWait: 30_000, timeout: 30_000 },
  );
}

export async function reserveAiAnalysisInTransaction(
  tx: Prisma.TransactionClient, input: AnalysisReservation, now = new Date(),
): Promise<AiAnalysis> {
    const month = monthAt(now);
    await lockBudget(tx);
    const previous = await tx.aiAnalysis.findUnique({
      where: { userId_requestKey: { userId: input.userId, requestKey: input.requestKey } },
    });
    if (previous) {
      if (previous.kind !== input.kind || previous.projectId !== input.projectId ||
          previous.teamId !== input.teamId || previous.inputFingerprint !== input.inputFingerprint) {
        throw new ApiError(409, 'AI_REQUEST_KEY_CONFLICT', 'Ten identyfikator żądania został już użyty dla innej analizy.');
      }
      return previous;
    }
    if (input.projectId && !await tx.project.findFirst({
      where: { id: input.projectId, userId: input.userId, deletedAt: null },
      select: { id: true },
    })) {
      throw new ApiError(404, 'PROJECT_NOT_FOUND', 'Nie znaleziono własnego projektu.');
    }
    if (input.teamId && !await tx.team.findFirst({
      where: { id: input.teamId, userId: input.userId, projectId: input.projectId, deletedAt: null },
      select: { id: true },
    })) {
      throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono własnego zespołu tego projektu.');
    }
    if (await tx.aiAnalysis.findFirst({
      where: { userId: input.userId, status: { in: ['QUEUED', 'RUNNING'] } }, select: { id: true },
    })) {
      throw new ApiError(409, 'AI_ANALYSIS_ACTIVE', 'Masz już analizę w kolejce lub w trakcie wykonywania.');
    }
    const model = input.model ?? analysisModel;
    const directBriefConsent = isProjectBriefKind(input.kind) &&
      (input.inputContext?.tokenConsent === 'survey_analysis' && input.kind === 'PROJECT_BRIEF_SPECIFICATION' ||
       input.inputContext?.tokenConsent === 'workflow' && input.kind === 'PROJECT_BRIEF');
    const quote = directBriefConsent ? undefined : acceptedTokenQuote(input.userId, model);
    const inputTokenLimit = quote?.inputTokens ?? (input.kind === 'TEAM_COORDINATION' ? 64000 : 272000);
    const briefMode = input.inputContext?.documentMode;
    const briefOutputTokens = briefMode === 'complete' ? 32768
      : briefMode === 'extended' ? 24000
      : 12000;
    const outputTokenLimit = quote?.outputTokens ?? (input.kind === 'TEAM_COORDINATION' ? 4096
      : input.kind === 'TEAM_TASKS' ? maximumPolicyOutputTokens
      : isProjectBriefKind(input.kind) ? (directBriefConsent ? maximumPolicyOutputTokens : briefOutputTokens) : 16384);
    const briefContext = input.inputContext ?? {};
    const needsBriefResearch = input.kind === 'PROJECT_BRIEF_SPECIFICATION' ||
      (isProjectBriefKind(input.kind) &&
        briefContext.generationStage !== 'generate' &&
        !briefContext.approvedSpecificationId &&
        !briefContext.resumeAnalysisId);
    const automaticCostLimit = analysisRequestReservationMicros(
      inputTokenLimit,
      outputTokenLimit,
      model,
      needsBriefResearch ? 20 : 0,
      input.kind === 'PROJECT_BRIEF' ? input.imageGenerationCalls ?? 0 : 0,
    );
    const maximumCostMicros = z.object({
      maximumCostMicros: z.number().int().positive().safe(),
    }).safeParse(input.inputContext ?? {}).data?.maximumCostMicros;
    const embeddingReserve = isProjectBriefKind(input.kind) ? researchEmbeddingCostReserveMicros : 0;
    let costLimit = roundTokenMicrosUp(quote?.maximumCostMicros ??
      Math.min(automaticCostLimit + embeddingReserve, maximumCostMicros ?? Number.MAX_SAFE_INTEGER));
    await lockTokenWallet(tx, input.userId);
    const wallet = await renewTokenWallet(tx, input.userId, now);
    let briefTokenPoolId: string | undefined;
    if (directBriefConsent && input.kind === 'PROJECT_BRIEF' &&
        typeof input.inputContext?.approvedSpecificationId === 'string' &&
        typeof input.inputContext.workflowBudgetTokens === 'number' && input.projectId) {
      const allocation = await allocateBriefTokenPool(tx, {
        userId: input.userId, projectId: input.projectId,
        specificationId: input.inputContext.approvedSpecificationId,
        approvedMicros: input.inputContext.workflowBudgetTokens * 1000,
      });
      briefTokenPoolId = allocation.poolId;
      costLimit = allocation.costLimit;
    } else if (directBriefConsent && input.kind === 'PROJECT_BRIEF') {
      const available = wallet.balanceMicros - wallet.reservedMicros;
      const approved = input.inputContext?.workflowBudgetTokens;
      const workflowReservation = input.kind === 'PROJECT_BRIEF' && typeof approved === 'number'
        ? approved * 1000 : costLimit;
      costLimit = Math.min(workflowReservation,
        Number(available > BigInt(Number.MAX_SAFE_INTEGER) ? BigInt(Number.MAX_SAFE_INTEGER) : available));
      costLimit = Math.floor(costLimit / 1000) * 1000;
    }
    if (costLimit <= 0 || (!briefTokenPoolId && (!isTokenQuotePreview() || directBriefConsent) &&
        wallet.balanceMicros - wallet.reservedMicros < BigInt(costLimit))) {
      throw new ApiError(402, 'TOKENS_INSUFFICIENT', 'Za mało tokenów. Doładuj konto lub zmień subskrypcję w panelu konta po lewej stronie.');
    }
    if (costLimit > 2_147_483_647) {
      throw new ApiError(409, 'AI_RESERVATION_OUT_OF_RANGE',
        'Rezerwacja przekracza techniczny zakres zapisu pojedynczej próby. Nie rozpoczęto generowania ani nie zablokowano tokenów. Zmniejsz dodatkową pulę dla tej próby.');
    }
    await reservePeriod(tx, month, costLimit);
    const { model: _routedModel, imageGenerationCalls: _imageGenerationCalls, ...persisted } = input;
    const job = await tx.aiAnalysis.create({
      data: {
        ...persisted, model, budgetMonth: month,
        inputTokenLimit, outputTokenLimit,
        reservedCostMicros: costLimit, walletReservation: true, briefTokenPoolId, createdAt: now,
      },
    });
    if (!directBriefConsent) await requireTokenQuote(tx, job, wallet.balanceMicros - wallet.reservedMicros);
    if (briefTokenPoolId) {
      await tx.tokenEntry.create({ data: {
        userId: input.userId, key: `reserve:${job.id}`, kind: 'RESERVATION', analysisId: job.id,
        amountMicros: 0, reservedDelta: 0,
      } });
    } else {
      await reserveWalletTokens(tx, input.userId, job.id, costLimit, now);
    }
    await tx.auditEvent.create({
      data: {
        userId: input.userId, action: 'AI_ANALYSIS_QUEUED', targetType: 'AiAnalysis', targetId: job.id,
        details: { kind: input.kind, budgetMonth: month, maximumCostMicros: costLimit },
      },
    });
    return job;
}

async function releaseAndCharge(
  tx: Prisma.TransactionClient, job: AiAnalysis, usage?: AnalysisUsage, confirmedCostMicros?: number,
): Promise<number> {
  const analysisCost = confirmedCostMicros ?? (usage ? usageCostMicros(usage, job.model) : 0);
  const additionalCost = confirmedCostMicros === undefined ? usage?.additionalCostMicros ?? 0 : 0;
  if (!Number.isSafeInteger(additionalCost) || additionalCost < 0) {
    throw new Error('Additional analysis cost must be a non-negative integer.');
  }
  const cost = analysisCost + additionalCost;
  if (usage && cost !== usage.costMicros) throw new Error('Analysis cost must match validated token accounting.');
  if (cost > job.reservedCostMicros) throw new Error('Analysis exceeded its reserved budget.');
  const changed = await tx.aiBudgetPeriod.updateMany({
    where: { month: job.budgetMonth, reservedMicros: { gte: job.reservedCostMicros } },
    data: {
      reservedMicros: { decrement: job.reservedCostMicros }, spentMicros: { increment: cost },
    },
  });
  if (changed.count !== 1) throw new Error('Analysis reservation is missing; refusing an inconsistent settlement.');
  if (job.walletReservation) {
    const charged = roundTokenMicrosUp(cost);
    await settleWalletTokens(tx, job, charged);
    await returnBriefTokenPool(tx, job, job.reservedCostMicros - charged);
  }
  return cost;
}

async function shrinkUncertainProjectBriefReservation(
  tx: Prisma.TransactionClient, job: AiAnalysis,
): Promise<number> {
  // A crash may precede the durable per-attempt transfer. Do not refund a potentially billed request.
  return job.reservedCostMicros;
}

export async function compactUncertainProjectBriefReservation(
  tx: Prisma.TransactionClient, analysisId: string,
): Promise<void> {
  await lockBudget(tx);
  const job = await tx.aiAnalysis.findUnique({ where: { id: analysisId } });
  if (!job || job.status !== 'UNKNOWN' || !isProjectBriefKind(job.kind)) {
    throw new Error('Only an uncertain project brief can have its reservation compacted.');
  }
  const settledEntry = job.walletReservation ? await tx.tokenEntry.findUnique({
    where: { userId_key: { userId: job.userId, key: `settle:${job.id}` } },
    select: { id: true },
  }) : null;
  if (!settledEntry) {
    await shrinkUncertainProjectBriefReservation(tx, job);
    await tx.aiAnalysis.update({
      where: { id: job.id },
      data: {
        ...(job.estimatedCostMicros === null
          ? { estimatedCostMicros: Math.min(
            confirmedProjectBriefCost(job, (await tx.projectBriefCheckpoint.findMany({
              where: { analysisId: job.id, checkpointKey: { startsWith: 'provider:' } },
              select: { costMicros: true },
            })).map(checkpoint => checkpoint.costMicros)),
            job.reservedCostMicros,
          ) }
          : {}),
      },
    });
  }
  if (job.projectId && job.briefTokenPoolId) {
    await closeBriefTokenPools(tx, job.userId, job.projectId, job.briefTokenPoolId);
  }
}

function assertLease(job: AiAnalysis | null, token: string, now: Date): asserts job is AiAnalysis {
  if (!job || job.status !== 'RUNNING' || job.leaseToken !== token ||
      !job.leaseExpiresAt || job.leaseExpiresAt <= now) {
    throw new ApiError(409, 'AI_LEASE_LOST', 'Analiza nie ma już aktywnej dzierżawy wykonawcy.');
  }
}

export async function claimAiAnalysis(prisma: PrismaClient, now = new Date(), diagnosticId?: string): Promise<AiAnalysis | null> {
  return prisma.$transaction(async (tx) => {
    await lockBudget(tx);
    const running = await tx.aiAnalysis.findFirst({ where: { status: 'RUNNING' } });
    if (running) {
      if (running.leaseExpiresAt && running.leaseExpiresAt > now) return null;
      const uncertain = running.providerStartedAt !== null;
      const background = z.object({ background: projectBriefBackgroundSettingsSchema.optional() })
        .safeParse(running.inputContext);
      const projectExists = running.projectId && isProjectBriefKind(running.kind) &&
        await tx.project.findFirst({ where: { id: running.projectId, userId: running.userId, deletedAt: null }, select: { id: true } });
      const resumeSafely = !uncertain && projectExists && background.success &&
        background.data.background?.resumeInterrupted === true &&
        (await loadProjectBriefBackgroundSettings(tx, running.userId, running.projectId!)).resumeInterrupted;
      if (resumeSafely) {
        await tx.aiAnalysis.update({
          where: { id: running.id },
          data: { status: 'QUEUED', leaseToken: null, leaseExpiresAt: null },
        });
        await tx.auditEvent.create({
          data: { userId: running.userId, action: 'AI_WORKER_RESUMED', targetType: 'AiAnalysis',
            targetId: running.id, details: { reason: 'interrupted_before_provider' } },
        });
      } else {
      if (!uncertain) await releaseAndCharge(tx, running);
      const reservationHeldMicros = uncertain && isProjectBriefKind(running.kind)
        ? await shrinkUncertainProjectBriefReservation(tx, { ...running, status: 'UNKNOWN' })
        : running.reservedCostMicros;
      await tx.aiAnalysis.update({
        where: { id: running.id },
        data: {
          status: uncertain ? 'UNKNOWN' : 'FAILED',
          estimatedCostMicros: uncertain ? null : 0,
          errorCode: 'AI_WORKER_INTERRUPTED',
          errorMessage: uncertain && isProjectBriefKind(running.kind)
            ? 'Przerwano wykonawcę po rozpoczęciu wywołania. Zachowano rezerwację do wyjaśnienia kosztu; nie ponawiamy wywołania automatycznie.'
            : uncertain
            ? 'Przerwano wykonawcę po rozpoczęciu wywołania. Rezerwacja pozostaje zajęta; nie ponawiamy płatnej analizy automatycznie.'
            : 'Przerwano wykonawcę przed płatnym wywołaniem. Zwolniono rezerwację.',
          leaseToken: null, leaseExpiresAt: null, finishedAt: now,
        },
      });
      if (uncertain && isProjectBriefKind(running.kind) && running.projectId && running.briefTokenPoolId) {
        await closeBriefTokenPools(tx, running.userId, running.projectId, running.briefTokenPoolId);
      }
      await tx.auditEvent.create({
        data: {
          userId: running.userId, action: 'AI_WORKER_INTERRUPTED', targetType: 'AiAnalysis', targetId: running.id,
          details: { budgetMonth: running.budgetMonth, reservationHeldMicros: uncertain ? reservationHeldMicros : 0 },
        },
      });
      }
    }
    let cursor: string | undefined;
    let next: AiAnalysis | undefined;
    do {
      const queued: AiAnalysis[] = await tx.aiAnalysis.findMany({
      where: { status: 'QUEUED', ...(diagnosticId ? { id: diagnosticId, kind: 'DIAGNOSTIC' } : {}) },
      orderBy: [{ createdAt: 'asc' }, { id: 'asc' }], take: 100,
      ...(cursor ? { cursor: { id: cursor }, skip: 1 } : {}),
      });
      for (const candidate of queued) {
        if (candidate.kind !== 'TEAM_COORDINATION' || await coordinationWindowOpen(tx, candidate, now)) {
          next = candidate; break;
        }
      }
      if (next || queued.length < 100) break;
      cursor = queued.at(-1)!.id;
    } while (cursor);
    if (!next) return null;
    next = await transferReservation(tx, next, now);
    return tx.aiAnalysis.update({
      where: { id: next.id },
      data: { status: 'RUNNING', leaseToken: randomUUID(), leaseExpiresAt: new Date(now.getTime() + leaseMilliseconds) },
    });
  });
}

export async function heartbeatAiAnalysis(prisma: PrismaClient, id: string, token: string, now = new Date()): Promise<void> {
  const updated = await prisma.aiAnalysis.updateMany({
    where: { id, status: 'RUNNING', leaseToken: token, leaseExpiresAt: { gt: now } },
    data: { leaseExpiresAt: new Date(now.getTime() + leaseMilliseconds) },
  });
  if (updated.count !== 1) throw new ApiError(409, 'AI_LEASE_LOST', 'Nie potwierdzono dzierżawy analizy.');
}

export async function markAiGenerationStarted(prisma: PrismaClient, id: string, token: string, now = new Date()): Promise<AiAnalysis> {
  return prisma.$transaction(async (tx) => {
    await lockBudget(tx);
    let job = await tx.aiAnalysis.findUnique({ where: { id } });
    assertLease(job, token, now);
    if (job.providerStartedAt) throw new ApiError(409, 'AI_ALREADY_SUBMITTED', 'Płatne wywołanie już rozpoczęto. Nie ponawiamy go automatycznie.');
    if (job.kind === 'TEAM_COORDINATION' && !await coordinationWindowOpen(tx, job, now)) throw new ApiError(409, 'OUTSIDE_WORK_WINDOW', 'Lider poczeka na kolejne okno kalendarza; nie rozpoczęto płatnego wywołania.');
    job = await transferReservation(tx, job, now);
    return tx.aiAnalysis.update({ where: { id }, data: { providerStartedAt: now } });
  });
}

export async function pauseAiAnalysis(prisma: PrismaClient, id: string, token: string, now = new Date()): Promise<void> {
  await prisma.$transaction(async tx => {
    await lockBudget(tx);
    const job = await tx.aiAnalysis.findUnique({ where: { id } });
    assertLease(job, token, now);
    if (job.providerStartedAt) throw new Error('A submitted generation cannot be requeued.');
    await tx.aiAnalysis.update({ where: { id }, data: { status: 'QUEUED', leaseToken: null, leaseExpiresAt: null } });
  });
}

export class AiAnalysisControlError extends Error {
  readonly action: 'PAUSED' | 'CANCELLED';

  constructor(action: 'PAUSED' | 'CANCELLED') {
    super(action === 'PAUSED' ? 'AI_ANALYSIS_PAUSED' : 'AI_ANALYSIS_CANCELLED');
    this.action = action;
  }
}

export async function controlAiAnalysis(
  prisma: PrismaClient,
  userId: string,
  id: string,
  action: 'pause' | 'cancel',
  now = new Date(),
): Promise<AiAnalysis> {
  return prisma.$transaction(async tx => {
    await lockBudget(tx);
    const job = await tx.aiAnalysis.findFirst({
      where: { id, userId, kind: { in: ['PROJECT_BRIEF', 'PROJECT_BRIEF_SPECIFICATION'] } },
    });
    if (!job) throw new ApiError(404, 'AI_ANALYSIS_NOT_FOUND', 'Nie znaleziono zadania generatora PDF.');
    if (job.status === 'PAUSED' || job.status === 'CANCELLED') return job;
    if (job.status !== 'QUEUED' && job.status !== 'RUNNING') {
      throw new ApiError(409, 'AI_ANALYSIS_NOT_ACTIVE', 'To zadanie nie jest już aktywne.');
    }
    if (job.status === 'QUEUED') {
      await releaseAndCharge(tx, job);
      const status = action === 'cancel' ? 'CANCELLED' : 'PAUSED';
      const updated = await tx.aiAnalysis.update({
        where: { id },
        data: {
          status,
          estimatedCostMicros: 0,
          errorCode: action === 'cancel' ? 'AI_ANALYSIS_CANCELLED' : 'AI_ANALYSIS_PAUSED',
          errorMessage: action === 'cancel' ? 'Generowanie anulowano przed jego uruchomieniem.' : 'Generowanie wstrzymano przed jego uruchomieniem.',
          finishedAt: now,
        },
      });
      await tx.auditEvent.create({
        data: {
          userId, action: `AI_ANALYSIS_${status}`, targetType: 'AiAnalysis', targetId: id,
          details: { budgetMonth: job.budgetMonth, estimatedCostMicros: 0 },
        },
      });
      return updated;
    }
    const updated = await tx.aiAnalysis.update({
      where: { id },
      data: action === 'cancel'
        ? { cancelRequestedAt: now, pauseRequestedAt: null }
        : job.cancelRequestedAt
        ? { cancelRequestedAt: now }
        : { pauseRequestedAt: now },
    });
    await tx.auditEvent.create({
      data: {
        userId, action: action === 'cancel' ? 'AI_ANALYSIS_CANCEL_REQUESTED' : 'AI_ANALYSIS_PAUSE_REQUESTED',
        targetType: 'AiAnalysis', targetId: id,
        details: { budgetMonth: job.budgetMonth },
      },
    });
    return updated;
  });
}

export async function settleAiAnalysis(
  prisma: PrismaClient, id: string, token: string, outcome: AnalysisOutcome, now = new Date(),
): Promise<AiAnalysis> {
  return prisma.$transaction(async (tx) => {
    await lockBudget(tx);
    const job = await tx.aiAnalysis.findUnique({ where: { id } });
    assertLease(job, token, now);
    let usage: AnalysisUsage | undefined;
    let estimatedCostMicros: number | null = null;
    let result: Prisma.InputJsonValue | undefined;
    let reservationHeldMicros = job.reservedCostMicros;
    if (outcome.status !== 'UNKNOWN') {
      usage = outcome.status === 'COMPLETED' ? outcome.usage
        : outcome.billing.kind === 'usage' ? outcome.billing.usage : undefined;
      if (usage && !job.providerStartedAt) throw new Error('Cannot charge usage before a provider submission.');
      if ((job.kind === 'PROJECT_BRIEF' || job.kind === 'PROJECT_BRIEF_SPECIFICATION') &&
          outcome.status !== 'COMPLETED') {
        const providerCosts = await tx.projectBriefCheckpoint.findMany({
          where: { analysisId: job.id, checkpointKey: { startsWith: 'provider:' } },
          select: { costMicros: true },
        });
        const confirmedCostMicros = Math.min(
          Math.max(
            confirmedProjectBriefCost(job, providerCosts.map(checkpoint => checkpoint.costMicros)),
            usage?.costMicros ?? 0,
          ),
          job.reservedCostMicros,
        );
        estimatedCostMicros = await releaseAndCharge(tx, job, undefined, confirmedCostMicros);
      } else {
        estimatedCostMicros = await releaseAndCharge(tx, job, usage);
      }
      if (outcome.status === 'COMPLETED') {
        result = await outcome.apply(tx);
        if ((job.kind === 'PROJECT_BRIEF' || job.kind === 'PROJECT_BRIEF_SPECIFICATION') &&
            result !== null && typeof result === 'object' && !Array.isArray(result)) {
          const progress = z.record(z.string(), z.json()).parse(job.result ?? {});
          result = {
            ...result,
            ...(progress.projectBriefEvents ? { projectBriefEvents: progress.projectBriefEvents } : {}),
            projectBriefProgress: { phase: 'completed', at: now.toISOString() },
          };
        }
      }
    } else if (job.kind === 'PROJECT_BRIEF' || job.kind === 'PROJECT_BRIEF_SPECIFICATION') {
      await shrinkUncertainProjectBriefReservation(tx, job);
      estimatedCostMicros = Math.min(
        confirmedProjectBriefCost(job, (await tx.projectBriefCheckpoint.findMany({
          where: { analysisId: job.id, checkpointKey: { startsWith: 'provider:' } },
          select: { costMicros: true },
        })).map(checkpoint => checkpoint.costMicros)),
        job.reservedCostMicros,
      );
    }
    let updated = await tx.aiAnalysis.update({
      where: { id },
      data: {
        status: outcome.status, estimatedCostMicros,
        reservedCostMicros: reservationHeldMicros,
        inputTokens: usage?.inputTokens, cachedTokens: usage?.cachedTokens, outputTokens: usage?.outputTokens,
        providerResponseId: outcome.status === 'UNKNOWN' ? undefined : outcome.providerResponseId,
        result, finishedAt: now, leaseToken: null, leaseExpiresAt: null,
          errorCode: outcome.status === 'COMPLETED' ? null : outcome.errorCode,
        errorMessage: outcome.status === 'COMPLETED' ? null : outcome.errorMessage,
      },
    });
    if (outcome.status === 'COMPLETED' && outcome.followUp && result !== undefined) {
      const next = await outcome.followUp(tx, result);
      if (next !== undefined) updated = await tx.aiAnalysis.update({ where: { id }, data: { result: next } });
    }
    if (job.briefTokenPoolId && job.projectId) {
      await closeBriefTokenPools(tx, job.userId, job.projectId, job.briefTokenPoolId);
    }
    await tx.auditEvent.create({
      data: {
        userId: job.userId, action: `AI_ANALYSIS_${outcome.status}`, targetType: 'AiAnalysis', targetId: id,
        details: {
          budgetMonth: job.budgetMonth, estimatedCostMicros,
          reservationHeldMicros: outcome.status === 'UNKNOWN' ? reservationHeldMicros : 0,
        },
      },
    });
    return updated;
  });
}
