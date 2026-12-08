// Reservation ceilings for routed models and original prices for historical jobs.
// A rate is dollars per million tokens multiplied by 1000; live billing uses provider usage.cost.
export const modelTiers = ['economy', 'standard', 'advanced', 'premium'] as const;
export type ModelTier = typeof modelTiers[number];

export const economyAnalysisModel = 'google/gemini-3.5-flash-lite';
export const analysisModel = 'google/gemini-3.8-flash';
export const advancedAnalysisModel = 'google/gemini-4-argon';
export const premiumAnalysisModel = 'anthropic/claude-sonnet-5.5';
// Kept for historical jobs; the router never selects it.
export const complexAnalysisModel = 'gpt-5.4-2026-03-05';
export const analysisModels = [
  analysisModel, complexAnalysisModel, economyAnalysisModel, advancedAnalysisModel, premiumAnalysisModel,
  'gpt-5.4-mini-2026-03-17', 'gpt-6-luna', 'gpt-6.1-terra', 'gpt-6.1-sol',
] as const;
export type AnalysisModel = typeof analysisModels[number];

export type ModelSpec = {
  id: AnalysisModel;
  tier?: ModelTier;
  label: string;
  inputRate: number;
  cachedRate: number;
  outputRate: number;
};

const catalogue: Record<AnalysisModel, ModelSpec> = {
  [economyAnalysisModel]: {
    id: economyAnalysisModel, tier: 'economy', label: 'Gemini 3.5 Flash-Lite', inputRate: 300, cachedRate: 30, outputRate: 2500,
  },
  [analysisModel]: {
    id: analysisModel, tier: 'standard', label: 'Gemini 3.8 Flash', inputRate: 1500, cachedRate: 150, outputRate: 7500,
  },
  [advancedAnalysisModel]: {
    id: advancedAnalysisModel, tier: 'advanced', label: 'Gemini 4 Argon', inputRate: 4000, cachedRate: 200, outputRate: 20000,
  },
  [premiumAnalysisModel]: {
    id: premiumAnalysisModel, tier: 'premium', label: 'Claude Sonnet 5.5', inputRate: 4000, cachedRate: 400, outputRate: 20000,
  },
  [complexAnalysisModel]: {
    id: complexAnalysisModel, label: 'GPT-5.4', inputRate: 2500, cachedRate: 250, outputRate: 15000,
  },
  'gpt-5.4-mini-2026-03-17': {
    id: 'gpt-5.4-mini-2026-03-17', label: 'GPT-5.4 mini (history)', inputRate: 750, cachedRate: 75, outputRate: 4500,
  },
  'gpt-6-luna': {
    id: 'gpt-6-luna', label: 'GPT-6 Luna (history)', inputRate: 100, cachedRate: 10, outputRate: 500,
  },
  'gpt-6.1-terra': {
    id: 'gpt-6.1-terra', label: 'GPT-6.1 Terra (history)', inputRate: 1000, cachedRate: 50, outputRate: 5000,
  },
  'gpt-6.1-sol': {
    id: 'gpt-6.1-sol', label: 'GPT-6.1 Sol (history)', inputRate: 2000, cachedRate: 100, outputRate: 10000,
  },
};

export function isAnalysisModel(value: unknown): value is AnalysisModel {
  return typeof value === 'string' && Object.hasOwn(catalogue, value);
}

export function modelSpec(model: string): ModelSpec {
  if (!isAnalysisModel(model)) throw new Error('Unpriced OpenRouter model.');
  return catalogue[model];
}

export function modelLabel(model: string): string {
  return isAnalysisModel(model) ? catalogue[model].label : model;
}

export function modelTier(model: string): ModelTier | undefined {
  return isAnalysisModel(model) ? catalogue[model].tier : undefined;
}

export function modelForTier(tier: ModelTier): AnalysisModel {
  const found = analysisModels.find(model => catalogue[model].tier === tier);
  if (!found) throw new Error('No model is configured for this tier.');
  return found;
}

export function tierRank(tier: ModelTier): number {
  return modelTiers.indexOf(tier);
}

export function modelCostMicros(model: string, uncachedInput: number, cachedInput: number, output: number): number {
  const spec = modelSpec(model);
  return Math.ceil((uncachedInput * spec.inputRate + cachedInput * spec.cachedRate + output * spec.outputRate) / 1000);
}

// The provider reports either the requested identifier or the same identifier with a snapshot date.
export function responseModelMatches(requested: string, reported: unknown): boolean {
  if (typeof reported !== 'string') return false;
  if (reported === requested) return true;
  return reported.startsWith(`${requested}-`) &&
    /^(?:\d{4}-\d{2}-\d{2}|\d{8})$/.test(reported.slice(requested.length + 1));
}

// Highest-priced model; used to bound displayed maximums and worst-case reservations.
export const ceilingAnalysisModel: AnalysisModel = analysisModels.reduce(
  (highest, model) => catalogue[model].outputRate > catalogue[highest].outputRate ? model : highest,
);
