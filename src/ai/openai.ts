import { z } from 'zod';
import { setTimeout as delay } from 'node:timers/promises';
import { Agent, type Dispatcher } from 'undici';
import { ApiError } from '../http/errors.ts';
import { markModelUnavailable } from './model-router.ts';
import {
  analysisModel, analysisModels, complexAnalysisModel, isAnalysisModel, modelCostMicros, responseModelMatches,
  type AnalysisModel,
} from './models.ts';
import { maximumResearchExcerptCharacters } from './source-license.ts';
import { openRouterFetch, openRouterResearchOutputTokens } from './openrouter.ts';
import { currentAiRecovery } from './recovery.ts';

export { analysisModel, analysisModels, complexAnalysisModel };
export type { AnalysisModel };
export const maximumInputTokens = 272_000;
export const maximumOutputTokens = 16_384;
export const maximumPolicyOutputTokens = 32_768;
export const maximumAnalysisCostMicros = 1_000_000;
export const maximumActionLimitMicros = 10_000_000;
// Conservative image reservation; live OpenRouter calls settle against usage.cost.
export const projectBriefArtworkCostMicros = 100_000;
export const researchEmbeddingModel = 'text-embedding-3-small';
export const researchEmbeddingCostReserveMicros = 1_000;
export const defaultActionLimits = {
  chatActionLimitMicros: maximumAnalysisCostMicros,
  pdfActionLimitMicros: maximumAnalysisCostMicros,
  analysisActionLimitMicros: maximumAnalysisCostMicros,
};

export type AnalysisInput =
  | { type: 'input_text'; text: string }
  | { type: 'input_file'; filename: string; file_data: string }
  | { type: 'input_image'; image_url: string; detail: 'auto' | 'high' };

export type AnalysisRequest = {
  model: AnalysisModel;
  imageGenerationCalls?: number;
  researchEmbeddingReserveMicros?: number;
  researchContextInputReserveTokens?: number;
  estimatedOutputTokens?: number;
  estimatedRequestCount?: number;
  inputTokenLimit?: number;
  outputTokenLimit?: number;
  max_tool_calls?: number;
  instructions: string;
  input: { role: 'user'; content: AnalysisInput[] }[];
  reasoning: { effort: 'low' | 'medium' };
  tools?: { type: 'web_search'; search_context_size: 'low' | 'medium' | 'high' }[];
  include?: ('web_search_call.action.sources')[];
  text: { format: { type: 'json_schema'; name: string; strict: true; schema: Record<string, unknown> } };
};

const countSchema = z.object({
  object: z.literal('response.input_tokens'),
  input_tokens: z.number().int().nonnegative().max(Number.MAX_SAFE_INTEGER),
});
const usageSchema = z.object({
  input_tokens: z.number().int().nonnegative().safe(),
  output_tokens: z.number().int().nonnegative().safe(),
  input_tokens_details: z.object({ cached_tokens: z.number().int().nonnegative() }),
  provider_cost_micros: z.number().int().nonnegative().safe().optional(),
  server_tool_use_details: z.object({ web_search_requests: z.number().int().nonnegative().max(20).optional() }).optional(),
}).refine(usage => usage.provider_cost_micros !== undefined ||
  (usage.input_tokens <= maximumInputTokens && usage.output_tokens <= maximumPolicyOutputTokens));

export type ModelUsage = { model: AnalysisModel; inputTokens: number; cachedTokens: number; outputTokens: number };

export type AnalysisUsage = {
  inputTokens: number;
  cachedTokens: number;
  outputTokens: number;
  costMicros: number;
  additionalCostMicros?: number;
  embeddingTokens?: number;
  webSearchCalls?: number;
  imageGenerationCalls?: number;
  providerCostMicros?: number;
  imageCostMicros?: number;
  /** Per-model token split when several models served one workflow; the totals above equal its sum. */
  models?: ModelUsage[];
};

export type ResearchSourceEmbedding = {
  embeddings: number[][];
  inputTokens: number;
  costMicros: number;
};
export type ResearchSourceEmbedder = (texts: string[], signal?: AbortSignal) => Promise<ResearchSourceEmbedding>;

export class OpenAiRequestError extends ApiError {
  readonly chargeUncertain: boolean;
  readonly httpStatus?: number;
  readonly providerCode?: string;
  readonly providerParam?: string;
  readonly providerType?: string;

  constructor(
    code: string,
    message: string,
    chargeUncertain: boolean,
    httpStatus?: number,
    providerDetails?: { code?: string | null; param?: string | null; type?: string | null },
  ) {
    super(502, code, message);
    this.chargeUncertain = chargeUncertain;
    if (httpStatus !== undefined) this.httpStatus = httpStatus;
    if (providerDetails?.code) this.providerCode = providerDetails.code;
    if (providerDetails?.param) this.providerParam = providerDetails.param;
    if (providerDetails?.type) this.providerType = providerDetails.type;
  }
}

async function openAiRateLimitError(response: Response): Promise<OpenAiRequestError> {
  const text = (await response.text()).slice(0, 8192);
  let body: unknown;
  try {
    body = JSON.parse(text);
  } catch {
    body = null;
  }
  const parsed = z.object({
    error: z.object({ code: z.string().nullish(), type: z.string().nullish(), message: z.string().optional() }),
  }).safeParse(body);
  const code = parsed.success ? parsed.data.error.code ?? parsed.data.error.type : null;
  if (['insufficient_quota', 'billing_hard_limit_reached', 'billing_not_active'].includes(code ?? '')) {
    return new OpenAiRequestError('OPENAI_QUOTA_EXHAUSTED',
      'OpenRouter odrzuciło żądanie z powodu wyczerpanej kwoty lub rozliczeń konta dostawcy (HTTP 429). Tokeny aplikacji nie usuwają tego ograniczenia. Administrator musi sprawdzić rozliczenia OpenRouter. Zapisany postęp pozostaje dostępny.', false, 429);
  }
  if (parsed.success && /request too large/i.test(parsed.data.error.message ?? '')) {
    return new OpenAiRequestError('OPENAI_REQUEST_TOO_LARGE',
      'Żądanie przekracza limit tokenów pojedynczego żądania dla konta OpenRouter (HTTP 429). Samo czekanie lub doładowanie tokenów aplikacji tego nie naprawi. Zapisany postęp zachowano; administrator musi sprawdzić limit dostawcy.', false, 429);
  }
  return new OpenAiRequestError('OPENAI_RATE_LIMITED',
    'OpenRouter ograniczyło tempo żądań (HTTP 429). Zachowano ukończone etapy; odrzucone żądanie nie rozpoczęło generowania. Spróbuj wznowić później. Jeżeli błąd powraca, administrator musi sprawdzić limity konta OpenRouter.', false, 429);
}

export function withOpenAiRateLimitRetry(
  fetcher: typeof fetch,
  onWait: (details: { attempt: number; waitSeconds: number }) => void | Promise<void>,
): typeof fetch {
  return async (resource, init) => {
    for (let attempt = 0; ; attempt++) {
      const response = await fetcher(resource, init);
      if (response.status !== 429) return response;
      const retryAfter = response.headers.get('retry-after');
      const retryAfterMs = response.headers.get('retry-after-ms');
      const error = await openAiRateLimitError(response);
      if (attempt >= 4) throw error;
      const numericSeconds = retryAfter !== null && retryAfter.trim() !== '' ? Number(retryAfter) : NaN;
      const headerMs = retryAfterMs !== null && retryAfterMs.trim() !== '' ? Number(retryAfterMs) : NaN;
      const dateMs = retryAfter === null ? NaN : Date.parse(retryAfter) - Date.now();
      const requestedWaitMs = Number.isFinite(headerMs) && headerMs >= 0 ? headerMs
        : Number.isFinite(numericSeconds) && numericSeconds >= 0 ? numericSeconds * 1000
          : Number.isFinite(dateMs) ? Math.max(0, dateMs) : Math.min(120_000, 2000 * 2 ** Math.min(attempt, 6));
      if (error.code !== 'OPENAI_RATE_LIMITED') throw error;
      if (requestedWaitMs > 120_000) throw error;
      const waitMs = Math.max(1000, requestedWaitMs);
      await onWait({ attempt: attempt + 1, waitSeconds: Math.ceil(waitMs / 1000) });
      if (init?.signal?.aborted) {
        throw new OpenAiRequestError('OPENAI_RATE_LIMIT_WAIT_CANCELLED',
          'Przerwano oczekiwanie po odrzuceniu żądania przez OpenRouter. Nie ponowiono wywołania; zapisany postęp pozostaje dostępny.', false, 429);
      }
      try {
        await delay(waitMs, undefined, { signal: init?.signal ?? undefined });
      } catch (error) {
        if (!(error instanceof Error) || error.name !== 'AbortError') throw error;
        throw new OpenAiRequestError('OPENAI_RATE_LIMIT_WAIT_CANCELLED',
          'Przerwano oczekiwanie po odrzuceniu żądania przez OpenRouter. Nie ponowiono wywołania; zapisany postęp pozostaje dostępny.', false, 429);
      }
    }
  };
}

/** The provider rejected the model itself (unknown or not enabled for this key) before generating anything. */
export function isModelUnavailableError(error: unknown): error is OpenAiRequestError {
  return error instanceof OpenAiRequestError && error.code === 'OPENAI_MODEL_UNAVAILABLE';
}

/**
 * Runs `run` with the first candidate model; a model the provider rejects up front costs nothing, so the next
 * candidate is tried and the rejected one is avoided by later routing. Any other failure is thrown unchanged.
 */
export async function withModelFallback<T>(
  candidates: readonly AnalysisModel[],
  run: (model: AnalysisModel) => Promise<T>,
  onFallback?: (from: AnalysisModel, to: AnalysisModel) => void | Promise<void>,
): Promise<{ model: AnalysisModel; value: T }> {
  if (!candidates.length) throw new Error('At least one candidate model is required.');
  for (const [index, model] of candidates.entries()) {
    try {
      return { model, value: await run(model) };
    } catch (error) {
      const next = candidates[index + 1];
      if (!isModelUnavailableError(error) || next === undefined) throw error;
      markModelUnavailable(model);
      await onFallback?.(model, next);
    }
  }
  throw new Error('Unreachable model fallback state.');
}

export function analysisCostMicros(
  input: number, output: number, cached = 0, model: string = analysisModel,
  webSearchCalls = 0, imageGenerationCalls = 0,
): number {
  if (
    !Number.isSafeInteger(input) || input < 0 || input > maximumInputTokens ||
    !Number.isSafeInteger(output) || output < 0 || output > maximumPolicyOutputTokens ||
    !Number.isSafeInteger(cached) || cached < 0 || cached > input ||
    !Number.isSafeInteger(webSearchCalls) || webSearchCalls < 0 || webSearchCalls > 20 ||
    !Number.isSafeInteger(imageGenerationCalls) || imageGenerationCalls < 0
  ) {
    throw new OpenAiRequestError('OPENAI_USAGE_INVALID', 'OpenRouter zwróciło nieprawidłowe zużycie tokenów.', true);
  }
  return workflowCostMicros(input, output, cached, model, webSearchCalls, imageGenerationCalls);
}

export function analysisRequestReservationMicros(
  input: number, output: number, model: string = analysisModel,
  webSearchCalls = 0, imageGenerationCalls = 0,
): number {
  const singleRequest = analysisCostMicros(input, output, 0, model, webSearchCalls, imageGenerationCalls);
  // Research and structured output are separate requests, each with its own context window.
  return webSearchCalls ? workflowCostMicros(
    maximumInputTokens * 2, output + openRouterResearchOutputTokens, 0, model,
    webSearchCalls, imageGenerationCalls,
  ) : singleRequest;
}

// Workflow totals span multiple provider requests; context limits apply to each request, not their sum.
export function workflowCostMicros(
  input: number, output: number, cached = 0, model: string = analysisModel,
  webSearchCalls = 0, imageGenerationCalls = 0,
): number {
  if (![input, output, cached, webSearchCalls, imageGenerationCalls].every(
    value => Number.isSafeInteger(value) && value >= 0,
  ) || cached > input || webSearchCalls > 20) {
    throw new Error('Invalid workflow usage totals.');
  }
  if (!isAnalysisModel(model)) throw new Error('Unpriced OpenRouter model.');
  const cost = modelCostMicros(model, input - cached, cached, output);
  const total = cost + webSearchCalls * 10_000 + imageGenerationCalls * projectBriefArtworkCostMicros;
  if (!Number.isSafeInteger(total)) throw new Error('Workflow usage exceeds safe accounting range.');
  return total;
}

type UsageForCost = Pick<AnalysisUsage, 'inputTokens' | 'cachedTokens' | 'outputTokens' | 'models' | 'webSearchCalls' | 'imageGenerationCalls' | 'providerCostMicros' | 'imageCostMicros'>;

/**
 * Cost of a workflow's model usage (tokens, searches and images; extra costs such as embeddings are separate).
 * With a per-model split every model is priced at its own rate, otherwise everything uses `fallbackModel`.
 */
export function usageCostMicros(usage: UsageForCost, fallbackModel: string): number {
  const images = usage.imageCostMicros ?? (usage.imageGenerationCalls ?? 0) * projectBriefArtworkCostMicros;
  if (!Number.isSafeInteger(images) || images < 0) throw new Error('Invalid image cost.');
  if (usage.providerCostMicros !== undefined) {
    if (![usage.providerCostMicros, images].every(value => Number.isSafeInteger(value) && value >= 0)) {
      throw new Error('Invalid provider cost.');
    }
    return usage.providerCostMicros + images;
  }
  if (!usage.models?.length) {
    return workflowCostMicros(usage.inputTokens, usage.outputTokens, usage.cachedTokens, fallbackModel,
      usage.webSearchCalls ?? 0, 0) + images;
  }
  const extras = workflowCostMicros(0, 0, 0, fallbackModel, usage.webSearchCalls ?? 0, 0) + images;
  const sum = (field: 'inputTokens' | 'cachedTokens' | 'outputTokens') =>
    usage.models!.reduce((total, entry) => total + entry[field], 0);
  if (sum('inputTokens') !== usage.inputTokens || sum('cachedTokens') !== usage.cachedTokens ||
      sum('outputTokens') !== usage.outputTokens) {
    throw new Error('Per-model usage does not add up to the workflow totals.');
  }
  const tokens = usage.models.reduce((total, entry) => {
    if (![entry.inputTokens, entry.cachedTokens, entry.outputTokens].every(value => Number.isSafeInteger(value) && value >= 0) ||
        entry.cachedTokens > entry.inputTokens) {
      throw new Error('Invalid per-model usage.');
    }
    return total + modelCostMicros(entry.model, entry.inputTokens - entry.cachedTokens, entry.cachedTokens, entry.outputTokens);
  }, 0);
  const total = tokens + extras;
  if (!Number.isSafeInteger(total)) throw new Error('Workflow usage exceeds safe accounting range.');
  return total;
}

/** Adds one provider response to a workflow total and to the matching per-model entry. */
export function addModelUsage(
  total: AnalysisUsage | undefined, model: AnalysisModel, call: AnalysisUsage, totalModel: AnalysisModel = model,
): AnalysisUsage {
  const models = (total?.models ?? (total && total.inputTokens + total.outputTokens > 0
    ? [{ model: totalModel, inputTokens: total.inputTokens, cachedTokens: total.cachedTokens, outputTokens: total.outputTokens }]
    : [])).map(entry => ({ ...entry }));
  for (const part of call.models ?? [{ model, inputTokens: call.inputTokens, cachedTokens: call.cachedTokens, outputTokens: call.outputTokens }]) {
    const entry = models.find(item => item.model === part.model);
    if (entry) {
      entry.inputTokens += part.inputTokens;
      entry.cachedTokens += part.cachedTokens;
      entry.outputTokens += part.outputTokens;
    } else {
      models.push({ ...part });
    }
  }
  const webSearchCalls = (total?.webSearchCalls ?? 0) + (call.webSearchCalls ?? 0);
  const imageGenerationCalls = (total?.imageGenerationCalls ?? 0) + (call.imageGenerationCalls ?? 0);
  const merged: AnalysisUsage = {
    ...total,
    inputTokens: (total?.inputTokens ?? 0) + call.inputTokens,
    cachedTokens: (total?.cachedTokens ?? 0) + call.cachedTokens,
    outputTokens: (total?.outputTokens ?? 0) + call.outputTokens,
    costMicros: 0,
    models,
    ...(webSearchCalls ? { webSearchCalls } : {}),
    ...(imageGenerationCalls ? { imageGenerationCalls } : {}),
    ...(total?.providerCostMicros !== undefined || call.providerCostMicros !== undefined ? {
      providerCostMicros: (total?.providerCostMicros ?? (total
        ? usageCostMicros({ ...total, imageGenerationCalls: 0, imageCostMicros: 0 }, totalModel) : 0)) +
        (call.providerCostMicros ?? usageCostMicros({ ...call, imageGenerationCalls: 0, imageCostMicros: 0 }, model)),
    } : {}),
  };
  merged.costMicros = usageCostMicros(merged, model) + (merged.additionalCostMicros ?? 0);
  return merged;
}

export function buildAnalysisRequest(options: {
  instructions: string;
  input: AnalysisInput[];
  schema: Record<string, unknown>;
  name: string;
}): AnalysisRequest {
  if (!options.instructions.trim() || !options.input.length || !/^[a-z][a-z0-9_]{0,63}$/.test(options.name)) {
    throw new ApiError(400, 'AI_INPUT_REQUIRED', 'Analiza wymaga opisu, materiałów i poprawnego formatu wyniku.');
  }
  return {
    model: analysisModel,
    instructions: options.instructions,
    input: [{ role: 'user', content: options.input }],
    reasoning: { effort: 'medium' },
    text: { format: { type: 'json_schema', name: options.name, strict: true, schema: options.schema } },
  };
}

const providerErrorSchema = z.object({
  error: z.object({
    code: z.string().max(128).nullish(), param: z.string().max(128).nullish(),
    type: z.string().max(128).nullish(),
  }).partial(),
});
const longResponseDispatcher = new Agent({ headersTimeout: 0, bodyTimeout: 0 });

// Access, privacy and spending denials must not trigger a different paid model.
async function providerErrorDetails(response: Response): Promise<{ code?: string | null; param?: string | null; type?: string | null }> {
  if (![400, 403, 404].includes(response.status)) return {};
  let body: unknown;
  try {
    body = JSON.parse((await response.text()).slice(0, 8192));
  } catch {
    body = undefined;
  }
  const error = providerErrorSchema.safeParse(body);
  return error.success ? error.data.error : {};
}

function rejectedModel(status: number, details: { code?: string | null; param?: string | null }): boolean {
  if (![400, 403, 404].includes(status)) return false;
  const code = details.code ?? '';
  const param = details.param ?? '';
  if (status === 400 || status === 403) {
    return param === 'model' || /^reasoning(\.|$)/.test(param) || /model_(not_found|not_supported)|unsupported_model/.test(code);
  }
  return true;
}

export async function providerResponseError(response: Response, chargeMayBeUncertain: boolean): Promise<OpenAiRequestError> {
  if (response.status === 429) return openAiRateLimitError(response);
  const providerDetails = await providerErrorDetails(response);
  const modelRejected = rejectedModel(response.status, providerDetails);
  const code = modelRejected ? 'OPENAI_MODEL_UNAVAILABLE'
    : response.status === 401 ? 'OPENAI_AUTHENTICATION_FAILED' : 'OPENAI_REQUEST_REJECTED';
  const rejectedBeforeGeneration = [400, 401, 402, 403, 404, 413, 415, 422, 429].includes(response.status);
  return new OpenAiRequestError(
    response.status === 402 ? 'OPENAI_QUOTA_EXHAUSTED' : code,
    modelRejected ? `Model nie jest dostępny dla tego klucza OpenRouter lub nie obsługuje zażądanych ustawień (HTTP ${response.status}).`
      : `OpenRouter odrzuciło żądanie (HTTP ${response.status}).`,
    chargeMayBeUncertain && !rejectedBeforeGeneration, response.status, providerDetails,
  );
}

async function post(
  path: '/responses/input_tokens' | '/responses' | '/embeddings',
  options: {
    key: string;
    body: Record<string, unknown>;
    fetcher: typeof fetch;
    signal?: AbortSignal;
    waitForResponse?: boolean;
  },
): Promise<unknown> {
  if (!options.key.trim()) throw new ApiError(503, 'OPENAI_NOT_CONFIGURED', 'Nie skonfigurowano OpenRouter.');
  const timeout = currentAiRecovery() || options.waitForResponse && options.signal && path === '/responses'
    ? undefined : AbortSignal.timeout(path === '/responses' ? 180_000 : path === '/embeddings' ? 30_000 : 60_000);
  const chargeMayBeUncertain = path === '/responses' || path === '/embeddings';
  let response: Response;
  try {
    const requestOptions: RequestInit & { dispatcher?: Dispatcher } = {
      method: 'POST',
      headers: { authorization: `Bearer ${options.key}`, 'content-type': 'application/json' },
      body: JSON.stringify(options.body),
      signal: timeout && options.signal ? AbortSignal.any([options.signal, timeout]) : timeout ?? options.signal,
      redirect: 'error',
      ...(!timeout ? { dispatcher: longResponseDispatcher } : {}),
    };
    response = await options.fetcher(`https://api.openai.com/v1${path}`, requestOptions);
  } catch (error) {
    if (error instanceof TypeError || (error instanceof DOMException && ['TimeoutError', 'AbortError'].includes(error.name))) {
      throw new OpenAiRequestError('OPENAI_UNAVAILABLE', 'Nie potwierdzono odpowiedzi OpenRouter. Nie ponawiamy płatnego wywołania automatycznie.', chargeMayBeUncertain);
    }
    throw error;
  }
  if (!response.ok) throw await providerResponseError(response, chargeMayBeUncertain);
  const reader = response.body?.getReader();
  if (!reader) throw new OpenAiRequestError('OPENAI_RESPONSE_INVALID', 'OpenRouter nie zwróciło danych odpowiedzi.', chargeMayBeUncertain);
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (true) {
      const next = await reader.read();
      if (next.done) break;
      size += next.value.length;
      if (size > 2 * 1024 * 1024) {
        await reader.cancel();
        throw new OpenAiRequestError('OPENAI_RESPONSE_INVALID', 'Odpowiedź OpenRouter przekroczyła limit rozmiaru.', chargeMayBeUncertain);
      }
      chunks.push(next.value);
    }
  } catch (error) {
    if (error instanceof OpenAiRequestError) throw error;
    if (error instanceof TypeError || (error instanceof DOMException && ['TimeoutError', 'AbortError'].includes(error.name))) {
      throw new OpenAiRequestError('OPENAI_UNAVAILABLE', 'Nie odebrano kompletnej odpowiedzi OpenRouter.', chargeMayBeUncertain);
    }
    throw error;
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString('utf8'));
  } catch (error) {
    if (error instanceof SyntaxError) throw new OpenAiRequestError('OPENAI_RESPONSE_INVALID', 'OpenRouter zwróciło nieprawidłowy JSON.', chargeMayBeUncertain);
    throw error;
  }
}

export async function countAnalysisInput(options: {
  key: string; request: AnalysisRequest; fetcher?: typeof fetch; signal?: AbortSignal;
  costLimitMicros?: number;
}): Promise<{ tokens: number; maximumCostMicros: number }> {
  const costLimit = options.costLimitMicros ?? Number.MAX_SAFE_INTEGER;
  if (!Number.isSafeInteger(costLimit) || costLimit <= 0) {
    throw new ApiError(409, 'AI_ACTION_DISABLED', 'Ta akcja OpenRouter jest wyłączona lub ma nieprawidłowy limit kosztu.');
  }
  const raw = await post('/responses/input_tokens', {
    key: options.key, body: providerRequest(options.request, true), fetcher: options.fetcher ?? openRouterFetch, signal: options.signal,
  });
  const count = countSchema.safeParse(raw);
  if (!count.success) throw new OpenAiRequestError('OPENAI_RESPONSE_INVALID', 'OpenRouter nie potwierdziło liczby tokenów.', false);
  if (count.data.input_tokens > (options.request.inputTokenLimit ?? maximumInputTokens)) {
    throw new ApiError(413, 'AI_INPUT_TOO_LARGE', 'Materiały przekraczają okno kontekstu modelu. Zmniejsz zakres analizy.');
  }
  const searchCalls = options.request.tools?.length ? options.request.max_tool_calls : 0;
  if (searchCalls === undefined || !Number.isSafeInteger(searchCalls) || searchCalls < 0 || searchCalls > 20 ||
      (options.request.tools?.length && searchCalls === 0)) {
    throw new ApiError(409, 'AI_TOOL_LIMIT_REQUIRED', 'Wyszukiwanie wymaga jawnego limitu wywołań narzędzia.');
  }
  const maximumCostMicros = analysisRequestReservationMicros(count.data.input_tokens,
    options.request.outputTokenLimit ?? maximumOutputTokens, options.request.model, searchCalls,
    options.request.imageGenerationCalls ?? 0);
  if (maximumCostMicros > costLimit) {
    throw new ApiError(409, 'AI_ANALYSIS_BUDGET_EXCEEDED',
      'Dane akcji przekraczają potwierdzoną rezerwację tokenów. Wyceń akcję ponownie. Nie rozpoczęto płatnego wywołania.');
  }
  return { tokens: count.data.input_tokens, maximumCostMicros };
}

export async function generateAnalysis(options: {
  key: string; request: AnalysisRequest; fetcher?: typeof fetch; signal?: AbortSignal;
  waitForResponse?: boolean;
}): Promise<unknown> {
  return post('/responses', {
    key: options.key,
    body: { ...providerRequest(options.request), store: false, max_output_tokens: options.request.outputTokenLimit ?? maximumOutputTokens, truncation: 'disabled' },
    fetcher: options.fetcher ?? openRouterFetch,
    signal: options.signal,
    waitForResponse: options.waitForResponse,
  });
}

const researchEmbeddingResponseSchema = z.object({
  model: z.literal(researchEmbeddingModel),
  data: z.array(z.object({
    index: z.number().int().nonnegative(),
    embedding: z.array(z.number().finite().min(-1).max(1)).length(1536),
  })).max(5),
  usage: z.object({
    prompt_tokens: z.number().int().nonnegative().max(30_000),
    total_tokens: z.number().int().nonnegative().max(30_000),
    provider_cost_micros: z.number().int().nonnegative().safe().optional(),
  }),
});

export async function generateResearchEmbeddings(options: {
  key: string;
  texts: string[];
  fetcher?: typeof fetch;
  signal?: AbortSignal;
}): Promise<{ embeddings: number[][]; inputTokens: number; costMicros: number }> {
  if (!options.texts.length || options.texts.length > 5 ||
      options.texts.some(text => !text.trim() || text.length > maximumResearchExcerptCharacters)) {
    throw new ApiError(400, 'RESEARCH_EMBEDDING_INPUT_INVALID', 'Nieprawidłowy zakres fragmentów do indeksowania.');
  }
  const raw = await post('/embeddings', {
    key: options.key,
    body: { model: researchEmbeddingModel, input: options.texts, encoding_format: 'float' },
    fetcher: options.fetcher ?? openRouterFetch,
    signal: options.signal,
  });
  const response = researchEmbeddingResponseSchema.safeParse(raw);
  if (!response.success || response.data.data.length !== options.texts.length ||
      response.data.usage.prompt_tokens !== response.data.usage.total_tokens ||
      response.data.data.some((item, index) => item.index !== index)) {
    throw new OpenAiRequestError('OPENAI_EMBEDDING_RESPONSE_INVALID',
      'OpenRouter nie zwróciło poprawnych embeddingów do zapisania.', true);
  }
  const inputTokens = response.data.usage.prompt_tokens;
  return {
    embeddings: response.data.data.map(item => item.embedding),
    inputTokens,
    costMicros: response.data.usage.provider_cost_micros ?? Math.ceil(inputTokens * 20_000 / 1_000_000),
  };
}

function providerRequest(request: AnalysisRequest, forTokenCounting = false) {
  const {
    imageGenerationCalls: _imageGenerationCalls,
    researchEmbeddingReserveMicros: _researchEmbeddingReserveMicros,
    researchContextInputReserveTokens: _researchContextInputReserveTokens,
    estimatedOutputTokens: _estimatedOutputTokens,
    estimatedRequestCount: _estimatedRequestCount,
    inputTokenLimit: _input,
    outputTokenLimit: _output,
    include: _include,
    max_tool_calls: _maxToolCalls,
    ...body
  } = request;
  return {
    ...body,
    ...(!forTokenCounting && _include ? { include: _include } : {}),
    ...(!forTokenCounting && _maxToolCalls ? { max_tool_calls: _maxToolCalls } : {}),
  };
}

const responseModel = (model: string) => z.string().refine(reported => responseModelMatches(model, reported));

export function parseAnalysisUsage(value: unknown, model: AnalysisModel = analysisModel): AnalysisUsage {
  const envelope = z.object({
    model: responseModel(model), usage: usageSchema, openrouter_model: z.string().optional(),
  }).safeParse(value);
  if (!envelope.success) throw new OpenAiRequestError('OPENAI_USAGE_INVALID', 'Nie potwierdzono modelu i rozliczenia analizy.', true);
  const usage = envelope.data.usage;
  const cached = usage.input_tokens_details.cached_tokens;
  const responseItems = z.object({
    output: z.array(z.object({ type: z.string() })).max(1000),
  }).safeParse(value);
  if (!responseItems.success) {
    throw new OpenAiRequestError('OPENAI_USAGE_INVALID', 'OpenRouter nie zwróciło listy elementów odpowiedzi do rozliczenia.', true);
  }
  const searchCalls = usage.server_tool_use_details?.web_search_requests ??
    responseItems.data.output.filter((item) => item.type === 'web_search_call' || item.type === 'openrouter:web_search').length;
  if (cached > usage.input_tokens) {
    throw new OpenAiRequestError('OPENAI_USAGE_INVALID', 'Nieprawidlowa liczba tokenow z cache.', true);
  }
  if (searchCalls > 20) {
    throw new OpenAiRequestError('OPENAI_USAGE_INVALID', 'OpenRouter zwróciło zbyt wiele wywołań wyszukiwania.', true);
  }
  const served = envelope.data.openrouter_model;
  const actualModel = served ? analysisModels.find(candidate => responseModelMatches(candidate, served)) : undefined;
  if (served && !actualModel) throw new OpenAiRequestError('OPENAI_USAGE_INVALID', 'Nieznany model po przelaczeniu OpenRouter.', true);
  return {
    inputTokens: usage.input_tokens, outputTokens: usage.output_tokens, cachedTokens: cached,
    costMicros: usage.provider_cost_micros ?? analysisCostMicros(usage.input_tokens, usage.output_tokens, cached, model, searchCalls),
    ...(usage.provider_cost_micros === undefined ? {} : { providerCostMicros: usage.provider_cost_micros }),
    ...(searchCalls ? { webSearchCalls: searchCalls } : {}),
    ...(actualModel && actualModel !== model ? { models: [{
      model: actualModel, inputTokens: usage.input_tokens, outputTokens: usage.output_tokens, cachedTokens: cached,
    }] } : {}),
  };
}

export function parseAnalysisResult<T>(value: unknown, schema: z.ZodType<T>, model: AnalysisModel = analysisModel): T {
  if (z.object({
    status: z.literal('incomplete'),
    incomplete_details: z.object({ reason: z.literal('max_output_tokens') }),
  }).safeParse(value).success) {
    const usage = parseAnalysisUsage(value, model);
    if (usage.inputTokens === 0 && usage.outputTokens === 0) {
      throw new ApiError(502, 'OPENAI_SCHEMA_REJECTED',
        'Model nie rozpoczął generowania (0 tokenów). Nie zmieniono projektu i nie naliczono tokenów.');
    }
    throw new ApiError(502, 'OPENAI_OUTPUT_LIMIT',
      'Model zakończył odpowiedź przed ukończeniem etapu. Zużyte tokeny rozliczono. Zapisane etapy pozostają dostępne; nie ponawiamy płatnego wywołania bez zgody.');
  }
  const messageItem = z.object({
    type: z.literal('message'), role: z.literal('assistant'), status: z.literal('completed'),
    content: z.array(z.object({ type: z.literal('output_text'), text: z.string() })).min(1),
    phase: z.string().nullish(),
  });
  const envelope = z.object({
    id: z.string().min(1), model: responseModel(model), status: z.literal('completed'),
    output: z.array(z.discriminatedUnion('type', [
      z.object({ type: z.literal('reasoning') }),
      z.object({ type: z.literal('web_search_call') }),
      messageItem,
    ])),
  }).safeParse(value);
  if (!envelope.success) throw new ApiError(502, 'OPENAI_RESULT_INVALID', 'Analiza nie została ukończona lub model odmówił odpowiedzi. Nie zmieniono zadań.');
  const messages = envelope.data.output.filter((item) => item.type === 'message');
  // Newer models may add commentary messages before the final answer; the final answer must stay unambiguous.
  const answers = messages.length > 1 ? messages.filter((item) => item.phase === 'final_answer') : messages;
  if (answers.length !== 1) throw new ApiError(502, 'OPENAI_RESULT_INVALID', 'Nie potwierdzono jednoznacznego wyniku analizy.');
  let result: unknown;
  try {
    result = JSON.parse(answers[0].content.map((part) => part.text).join(''));
  } catch (error) {
    if (error instanceof SyntaxError) throw new ApiError(502, 'OPENAI_RESULT_INVALID', 'Wynik analizy nie jest poprawnym JSON-em.');
    throw error;
  }
  const parsed = schema.safeParse(result);
  if (!parsed.success) {
    const issues = parsed.error.issues.slice(0, 5).map(issue => `${issue.path.join('.') || 'result'}: ${issue.message}`).join('; ');
    throw new ApiError(502, 'OPENAI_RESULT_INVALID', `Wynik analizy nie spełnia wymaganego formatu. ${issues}`);
  }
  return parsed.data;
}
