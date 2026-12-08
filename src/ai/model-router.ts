import {
  analysisModel, isAnalysisModel, modelForTier, modelLabel, modelTier, modelTiers, tierRank,
  type AnalysisModel, type ModelTier,
} from './models.ts';

export const aiTaskKinds = [
  'triage', 'specification', 'chapter', 'review', 'repair', 'visuals',
  'leader', 'team_tasks', 'repository_context', 'assistant', 'diagnostic',
] as const;
export type AiTaskKind = typeof aiTaskKinds[number];
export type Complexity = 1 | 2 | 3 | 4 | 5;

type TierRow = readonly [ModelTier, ModelTier, ModelTier, ModelTier, ModelTier];

// Cheapest tier that reliably does the job at each complexity (1 = trivial ... 5 = hardest).
const tiersByComplexity: Record<AiTaskKind, TierRow> = {
  triage: ['economy', 'economy', 'economy', 'economy', 'economy'],
  specification: ['standard', 'standard', 'advanced', 'advanced', 'premium'],
  chapter: ['economy', 'standard', 'advanced', 'advanced', 'premium'],
  review: ['standard', 'standard', 'standard', 'advanced', 'advanced'],
  repair: ['standard', 'standard', 'advanced', 'premium', 'premium'],
  visuals: ['standard', 'standard', 'advanced', 'advanced', 'advanced'],
  leader: ['standard', 'standard', 'advanced', 'advanced', 'premium'],
  team_tasks: ['standard', 'standard', 'advanced', 'advanced', 'premium'],
  repository_context: ['standard', 'standard', 'standard', 'advanced', 'advanced'],
  assistant: ['standard', 'standard', 'standard', 'advanced', 'advanced'],
  diagnostic: ['standard', 'standard', 'standard', 'standard', 'standard'],
};

// Jobs reserved before they run (team tasks, leader, repository context) must never be routed to a model that can
// cost more than the baseline's fallback chain, so they keep the baseline as their floor.
const floorTier: Partial<Record<AiTaskKind, ModelTier>> = {
  specification: 'standard', review: 'standard', repair: 'standard', visuals: 'standard',
  leader: 'standard', team_tasks: 'standard', repository_context: 'standard', assistant: 'standard',
  diagnostic: 'standard',
};

export type ModelRoute = {
  model: AnalysisModel;
  tier: ModelTier;
  complexity: Complexity;
  /** Models to try, in order, when the chosen one is not available to the account. */
  candidates: AnalysisModel[];
  reason: string;
};

const unavailableUntil = new Map<string, number>();
const unavailableForMilliseconds = 15 * 60_000;

/** Remembers a model the provider rejected (not enabled for this key, unusable response) so routing avoids it. */
export function markModelUnavailable(model: string, now = Date.now()): void {
  unavailableUntil.set(model, now + unavailableForMilliseconds);
}

export function isModelTemporarilyUnavailable(model: string, now = Date.now()): boolean {
  const until = unavailableUntil.get(model);
  if (until === undefined) return false;
  if (until <= now) {
    unavailableUntil.delete(model);
    return false;
  }
  return true;
}

export function resetUnavailableModels(): void {
  unavailableUntil.clear();
}

export function clampComplexity(value: number): Complexity {
  return Math.min(5, Math.max(1, Math.round(Number.isFinite(value) ? value : 3))) as Complexity;
}

/** Maps a size (characters, items, ...) to a complexity using four ascending thresholds. */
export function complexityFromSize(size: number, thresholds: readonly [number, number, number, number]): Complexity {
  return clampComplexity(1 + thresholds.filter(threshold => size >= threshold).length);
}

function tierChain(rank: number): ModelTier[] {
  const baselineRank = tierRank('standard');
  // Fall back to cheaper tiers but never below the baseline; the cheapest tier may only fall back upwards.
  return rank >= baselineRank ? modelTiers.slice(baselineRank, rank + 1).reverse() : modelTiers.slice(rank);
}

/** Models to try, in order, when `model` is rejected by the provider before generating anything. */
export function fallbackCandidates(model: string): AnalysisModel[] {
  const tier = modelTier(model);
  if (!isAnalysisModel(model)) return [analysisModel];
  if (!tier) return [model, analysisModel];
  return tierChain(tierRank(tier)).map(modelForTier);
}

export function routeModel(
  task: { kind: AiTaskKind; complexity: number; escalate?: number },
  options: { now?: number; unavailable?: (model: string) => boolean } = {},
): ModelRoute {
  const complexity = clampComplexity(task.complexity);
  const wanted = tiersByComplexity[task.kind][complexity - 1];
  const floor = floorTier[task.kind];
  const rank = Math.min(
    modelTiers.length - 1,
    Math.max(floor ? tierRank(floor) : 0, tierRank(wanted) + Math.max(0, Math.floor(task.escalate ?? 0))),
  );
  const isUnavailable = options.unavailable ?? ((model: string) => isModelTemporarilyUnavailable(model, options.now));
  const order = tierChain(rank);
  const usable = order.map(modelForTier).filter(model => !isUnavailable(model));
  const candidates: AnalysisModel[] = usable.length ? usable : [analysisModel];
  const model = candidates[0];
  const tier = order.find(item => modelForTier(item) === model) ?? 'standard';
  const note = tier !== modelTiers[rank] ? ', model zastępczy'
    : tierRank(tier) > tierRank(wanted) ? ', podniesiony poziom modelu' : '';
  return { model, tier, complexity, candidates, reason: `złożoność ${complexity}/5${note}` };
}

export function routeLabel(route: Pick<ModelRoute, 'model' | 'reason'>): string {
  return `${modelLabel(route.model)} (${route.reason})`;
}

/** Free, local complexity estimate for work that is reserved before it runs (no paid triage call is possible). */
export function sizeComplexity(
  kind: AiTaskKind, signals: { characters?: number; items?: number },
): Complexity {
  const bySize = signals.characters === undefined ? 1
    : complexityFromSize(signals.characters, [6_000, 30_000, 80_000, 160_000]);
  const byItems = signals.items === undefined ? 1 : complexityFromSize(signals.items, [4, 8, 14, 24]);
  const value = clampComplexity(Math.max(bySize, byItems));
  return kind === 'diagnostic' ? 1 : value;
}

/**
 * Model for a job that is reserved before it runs. The complexity comes from free local signals (size of the input,
 * number of items) and never below `minimum`, which carries what the kind of work alone makes demanding.
 */
export function reservedJobModel(
  kind: AiTaskKind, signals: { characters?: number; items?: number; minimum?: number } = {},
): AnalysisModel {
  return routeModel({
    kind, complexity: Math.max(clampComplexity(signals.minimum ?? 1), sizeComplexity(kind, signals)),
  }).model;
}
