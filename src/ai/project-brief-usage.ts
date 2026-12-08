import { isDeepStrictEqual } from 'node:util';
import { z } from 'zod';
import type { AiAnalysis, Prisma } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';

type UsageAttempt = Pick<AiAnalysis,
  'id' | 'userId' | 'projectId' | 'kind' | 'status' | 'inputContext' | 'result' |
  'estimatedCostMicros' | 'reservedCostMicros' | 'inputTokens' | 'outputTokens' | 'cachedTokens'>;

const progressSchema = z.object({
  projectBriefProgress: z.object({
    costMicros: z.number().int().nonnegative().optional(),
    uncertainReserveMicros: z.number().int().nonnegative().optional(),
    inputTokens: z.number().int().nonnegative().optional(),
    outputTokens: z.number().int().nonnegative().optional(),
    cachedTokens: z.number().int().nonnegative().optional(),
  }).optional(),
});

export function confirmedProjectBriefCost(
  job: Pick<UsageAttempt, 'estimatedCostMicros' | 'result'>, providerCosts: readonly number[],
): number {
  const progress = progressSchema.parse(job.result ?? {}).projectBriefProgress;
  return Math.max(job.estimatedCostMicros ?? 0, progress?.costMicros ?? 0, ...providerCosts);
}

const contextSchema = z.object({
  mode: z.string().optional(),
  resumeAnalysisId: z.string().optional(),
  approvedSpecificationId: z.string().optional(),
  survey: z.unknown().optional(),
  documentMode: z.string().default('basic'),
});

export function projectBriefTiming(result: unknown, status: string) {
  const parsed = z.object({
    projectBriefProgress: z.object({
      totalSections: z.number().optional(), completedSections: z.number().optional(),
      totalVisuals: z.number().optional(), completedVisuals: z.number().optional(),
      totalArtworks: z.number().optional(), completedArtworks: z.number().optional(),
    }).optional(),
    projectBriefEvents: z.array(z.object({
      phase: z.string(), stage: z.string().optional(), at: z.string().optional(),
    })).optional(),
  }).parse(result ?? {});
  const samples = new Map<string, number[]>();
  let started: { kind: string; at: number } | undefined;
  for (const event of parsed.projectBriefEvents ?? []) {
    if (!event.at) continue;
    const at = Date.parse(event.at);
    if (!Number.isFinite(at)) continue;
    if (event.phase === 'stage_request_started' || event.phase === 'concept_art_started' ||
        event.phase === 'concept_art_request_started') {
      started = { kind: event.stage?.split(':')[0] ?? 'artwork', at };
    } else if (started && (event.phase === 'stage_response_saved' || event.phase === 'concept_art_completed')) {
      const duration = at - started.at;
      if (duration > 0) samples.set(started.kind, [...(samples.get(started.kind) ?? []), duration]);
      started = undefined;
    }
  }
  const values = [...samples.values()].flat();
  const mean = (items: number[]) => items.reduce((sum, item) => sum + item, 0) / items.length;
  const averageStageSeconds = values.length ? Math.ceil(mean(values) / 1000) : null;
  const progress = parsed.projectBriefProgress;
  if (status !== 'RUNNING' || !progress?.totalSections || averageStageSeconds === null) {
    return { averageStageSeconds, estimatedRemainingSeconds: status === 'COMPLETED' ? 0 : null };
  }
  const remaining = (total: number, done = 0) => Math.max(0, total - done);
  const durationFor = (kind: string) => samples.has(kind) ? mean(samples.get(kind)!) : mean(values);
  const remainingMs = remaining(progress.totalSections, progress.completedSections) * durationFor('chapter') +
    remaining(progress.totalVisuals ?? progress.totalSections, progress.completedVisuals) * durationFor('visuals') +
    remaining(progress.totalArtworks ?? 0, progress.completedArtworks) * durationFor('artwork') +
    // Include quality review and assembly until the visual pass is underway.
    ((progress.completedVisuals ?? 0) === 0 ? 4 * durationFor('review') : 0);
  return { averageStageSeconds, estimatedRemainingSeconds: Math.max(60, Math.ceil(remainingMs / 1000)) };
}

export async function projectBriefUsageSummary(prisma: Prisma.TransactionClient, job: UsageAttempt) {
  if (!['PROJECT_BRIEF', 'PROJECT_BRIEF_SPECIFICATION'].includes(job.kind)) return undefined;
  const context = contextSchema.parse(job.inputContext ?? {});
  if (context.mode === 'edit') return undefined;
  const providerCosts = async (attempt: UsageAttempt) => attempt.estimatedCostMicros !== null ? [] :
    (await prisma.projectBriefCheckpoint.findMany({
      where: { analysisId: attempt.id, checkpointKey: { startsWith: 'provider:' } },
      select: { costMicros: true },
    })).map(checkpoint => checkpoint.costMicros);
  const currentCostMicros = confirmedProjectBriefCost(job, await providerCosts(job));
  let previousAttemptsCostMicros = 0;
  let specificationCostMicros = 0;
  const unresolvedReservationMicros = 0;
  const progress = progressSchema.parse(job.result ?? {}).projectBriefProgress;
  let inputTokens = Math.max(job.inputTokens ?? 0, progress?.inputTokens ?? 0);
  let outputTokens = Math.max(job.outputTokens ?? 0, progress?.outputTokens ?? 0);
  let cachedTokens = Math.max(job.cachedTokens ?? 0, progress?.cachedTokens ?? 0);
  const include = (attempt: UsageAttempt) => {
    const saved = progressSchema.parse(attempt.result ?? {}).projectBriefProgress;
    inputTokens += Math.max(attempt.inputTokens ?? 0, saved?.inputTokens ?? 0);
    outputTokens += Math.max(attempt.outputTokens ?? 0, saved?.outputTokens ?? 0);
    cachedTokens += Math.max(attempt.cachedTokens ?? 0, saved?.cachedTokens ?? 0);
  };
  const invalidChain = () => new ApiError(409, 'PROJECT_BRIEF_RESUME_CHAIN_INVALID',
    'Nie można zweryfikować historii zużycia tokenów dokumentacji. Zachowano zapisane etapy; licznik nie został wyzerowany.');
  const visited = new Set([job.id]);
  let parentId = context.resumeAnalysisId;
  while (parentId) {
    if (visited.has(parentId) || visited.size > 50) throw invalidChain();
    visited.add(parentId);
    const parent = await prisma.aiAnalysis.findFirst({
      where: {
        id: parentId, userId: job.userId, projectId: job.projectId, teamId: null,
        kind: 'PROJECT_BRIEF', status: { in: ['FAILED', 'PAUSED', 'CANCELLED', 'UNKNOWN', 'COMPLETED'] },
      },
    });
    if (!parent) throw invalidChain();
    if (parent.estimatedCostMicros === null && parent.status !== 'UNKNOWN') {
      throw new ApiError(409, 'PROJECT_BRIEF_RESUME_COST_UNKNOWN',
        'Nie potwierdzono kosztu poprzedniej próby. Zachowano postęp; zużycie nie zostało wyzerowane.');
    }
    const parentContext = contextSchema.parse(parent.inputContext ?? {});
    if (parentContext.mode === 'edit' ||
        parentContext.approvedSpecificationId !== context.approvedSpecificationId ||
        parentContext.documentMode !== context.documentMode ||
        !isDeepStrictEqual(parentContext.survey, context.survey)) throw invalidChain();
    const cost = confirmedProjectBriefCost(parent, await providerCosts(parent));
    previousAttemptsCostMicros += cost;
    include(parent);
    parentId = parentContext.resumeAnalysisId;
  }
  if (context.approvedSpecificationId) {
    if (visited.has(context.approvedSpecificationId)) throw invalidChain();
    const specification = await prisma.aiAnalysis.findFirst({
      where: {
        id: context.approvedSpecificationId, userId: job.userId, projectId: job.projectId,
        teamId: null, kind: 'PROJECT_BRIEF_SPECIFICATION', status: 'COMPLETED',
      },
    });
    if (!specification || specification.estimatedCostMicros === null) throw invalidChain();
    const specificationContext = contextSchema.parse(specification.inputContext ?? {});
    if (specificationContext.documentMode !== context.documentMode ||
        !isDeepStrictEqual(specificationContext.survey, context.survey)) throw invalidChain();
    specificationCostMicros = specification.estimatedCostMicros;
    include(specification);
  }
  return {
    currentCostMicros, previousAttemptsCostMicros, specificationCostMicros,
    totalCostMicros: currentCostMicros + previousAttemptsCostMicros + specificationCostMicros,
    unresolvedReservationMicros, inputTokens, outputTokens, cachedTokens,
  };
}
