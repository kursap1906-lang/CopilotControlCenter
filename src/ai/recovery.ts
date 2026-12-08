import { AsyncLocalStorage } from 'node:async_hooks';
import { ApiError } from '../http/errors.ts';
import { analysisModel, modelForTier, modelTiers, type AnalysisModel } from './models.ts';

export type RecoveryProgress = {
  state: 'switching' | 'working' | 'awaiting_resume';
  from: string;
  to: string;
  attempt: number;
  reason: string;
  httpStatus?: number;
  providerCode?: string;
  providerParam?: string;
  providerType?: string;
  resultDiagnosticKind?: 'response' | 'json' | 'schema';
  resultDiagnosticKeyword?: string;
  resultDiagnosticSchemaPath?: string;
};

export type RecoveryContext = {
  availableMicros: () => number;
  holdUncertain: (details: { model: string; micros: number; reason: string }) => Promise<void>;
  recordCharge: (details: { model: string; micros: number; reason: string }) => Promise<void>;
  progress: (details: RecoveryProgress) => Promise<void>;
  imageRetryAttempts?: number;
};

const contexts = new AsyncLocalStorage<RecoveryContext>();
export const runWithAiRecovery = <T>(context: RecoveryContext, run: () => Promise<T>): Promise<T> =>
  contexts.run(context, run);
export const currentAiRecovery = () => contexts.getStore();

export function recoveryModels(requested: string): AnalysisModel[] {
  const routed = modelTiers.map(modelForTier);
  const first = routed.find(model => model === requested) ?? analysisModel;
  return [first, ...routed.filter(model => model !== first)];
}

export function recoverableProviderFailure(error: unknown): boolean {
  if (!(error instanceof ApiError)) return error instanceof TypeError ||
    (error instanceof DOMException && ['TimeoutError', 'AbortError'].includes(error.name));
  if (/AUTHENTICATION|QUOTA|TOKENS_|SAFETY|REFUSAL|CONTENT_POLICY|INPUT_TOO_LARGE|CANCELLED/.test(error.code)) return false;
  if ('httpStatus' in error && [400, 401, 402, 403, 413, 415, 422].includes(Number(error.httpStatus)) &&
      error.code !== 'OPENAI_MODEL_UNAVAILABLE') return false;
  return /MODEL_UNAVAILABLE|UNAVAILABLE|USAGE_INVALID|RESPONSE_INVALID|RESULT_INVALID|OUTPUT_LIMIT|RATE_LIMIT|STRUCTURED_STAGE_FAILED/.test(error.code) ||
    ('httpStatus' in error && typeof error.httpStatus === 'number' &&
      [408, 429, 500, 502, 503, 504, 524, 529].includes(error.httpStatus));
}
