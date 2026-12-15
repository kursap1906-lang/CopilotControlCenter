import { z } from 'zod';
import {
  markModelUnavailable, routeModel, type AiTaskKind, type Complexity, type ModelRoute,
} from '../../src/ai/model-router.ts';
import { modelTier, type AnalysisModel, type ModelTier } from '../../src/ai/models.ts';

const catalogUrl = 'https://openrouter.ai/api/v1/models';
const catalogTtlMs = 15 * 60_000;
const catalogMaximumBytes = 20 * 1024 * 1024;
const catalogShape = z.object({ data: z.array(z.unknown()).max(10_000) });
const modelShape = z.object({
  id: z.string().min(1).max(200),
  name: z.string().min(1).max(300),
  context_length: z.number().int().positive(),
  architecture: z.object({
    input_modalities: z.array(z.string()),
    output_modalities: z.array(z.string()),
  }).passthrough(),
  pricing: z.object({ prompt: z.string(), completion: z.string() }).passthrough(),
  supported_parameters: z.array(z.string()),
  endpoints: z.array(z.string()),
}).passthrough();

export interface OpenRouterTaskModel {
  id: AnalysisModel;
  name: string;
  tier: ModelTier;
  contextLength: number;
  inputPricePerToken: string;
  outputPricePerToken: string;
}

export interface TaskRunModelRoute {
  model: OpenRouterTaskModel;
  complexity: Complexity;
  reason: string;
  candidates: AnalysisModel[];
}

let cachedCatalog: { expiresAt: number; models: Map<string, unknown> } | undefined;
let loadingCatalog: Promise<Map<string, unknown>> | undefined;

async function responseText(response: Response): Promise<string> {
  const reader = response.body?.getReader();
  if (!reader) throw new Error('SDK_OPENROUTER_CATALOG_INVALID');
  const chunks: Uint8Array[] = [];
  let bytes = 0;
  for (;;) {
    const chunk = await reader.read();
    if (chunk.done) return Buffer.concat(chunks).toString('utf8');
    bytes += chunk.value.length;
    if (bytes > catalogMaximumBytes) {
      await reader.cancel();
      throw new Error('SDK_OPENROUTER_CATALOG_INVALID');
    }
    chunks.push(chunk.value);
  }
}

async function loadCatalog(fetcher: typeof fetch): Promise<Map<string, unknown>> {
  if (cachedCatalog && cachedCatalog.expiresAt > Date.now()) return cachedCatalog.models;
  if (loadingCatalog) return loadingCatalog;
  loadingCatalog = (async () => {
    let response: Response;
    try {
      response = await fetcher(catalogUrl, {
        headers: { accept: 'application/json' },
        redirect: 'error',
        signal: AbortSignal.timeout(15_000),
      });
    } catch (error) {
      throw new Error('SDK_OPENROUTER_CATALOG_UNAVAILABLE', { cause: error });
    }
    if (!response.ok) throw new Error('SDK_OPENROUTER_CATALOG_UNAVAILABLE');
    let body: unknown;
    try {
      body = JSON.parse(await responseText(response));
    } catch (error) {
      if (error instanceof SyntaxError) throw new Error('SDK_OPENROUTER_CATALOG_INVALID', { cause: error });
      throw error;
    }
    const parsed = catalogShape.safeParse(body);
    if (!parsed.success) throw new Error('SDK_OPENROUTER_CATALOG_INVALID');
    const models = new Map<string, unknown>();
    for (const model of parsed.data.data) {
      if (typeof model !== 'object' || model === null || !('id' in model) || typeof model.id !== 'string') continue;
      models.set(model.id, model);
    }
    cachedCatalog = { expiresAt: Date.now() + catalogTtlMs, models };
    return models;
  })();
  try {
    return await loadingCatalog;
  } finally {
    loadingCatalog = undefined;
  }
}

export async function openRouterTaskModel(
  model: AnalysisModel,
  options: { fetcher?: typeof fetch } = {},
): Promise<OpenRouterTaskModel> {
  const catalog = await loadCatalog(options.fetcher ?? fetch);
  const raw = catalog.get(model);
  if (raw === undefined) throw new Error('SDK_OPENROUTER_MODEL_UNAVAILABLE');
  const parsed = modelShape.safeParse(raw);
  if (!parsed.success) throw new Error('SDK_OPENROUTER_CATALOG_INVALID');
  const entry = parsed.data;
  const inputPrice = Number(entry.pricing.prompt);
  const outputPrice = Number(entry.pricing.completion);
  if (
    !entry.endpoints.includes('/api/v1/chat/completions') ||
    !entry.supported_parameters.includes('tools') ||
    !entry.supported_parameters.includes('tool_choice') ||
    !entry.architecture.input_modalities.includes('text') ||
    !entry.architecture.output_modalities.includes('text') ||
    entry.context_length < 32_000 ||
    !Number.isFinite(inputPrice) || inputPrice < 0 ||
    !Number.isFinite(outputPrice) || outputPrice < 0
  ) {
    throw new Error('SDK_OPENROUTER_MODEL_INCOMPATIBLE');
  }
  const tier = modelTier(entry.id);
  if (!tier) throw new Error('SDK_OPENROUTER_MODEL_UNPRICED');
  return {
    id: model,
    name: entry.name,
    tier,
    contextLength: entry.context_length,
    inputPricePerToken: entry.pricing.prompt,
    outputPricePerToken: entry.pricing.completion,
  };
}

export async function selectTaskRunModel(
  kind: AiTaskKind,
  complexity: number,
  options: { fetcher?: typeof fetch } = {},
): Promise<TaskRunModelRoute> {
  const route: ModelRoute = routeModel({ kind, complexity });
  let selected: OpenRouterTaskModel | undefined;
  let fallbackReason = '';
  for (const candidate of route.candidates) {
    try {
      selected = await openRouterTaskModel(candidate, options);
      break;
    } catch (error) {
      if (
        error instanceof Error &&
        ['SDK_OPENROUTER_MODEL_UNAVAILABLE', 'SDK_OPENROUTER_MODEL_INCOMPATIBLE'].includes(error.message)
      ) {
        markModelUnavailable(candidate);
        fallbackReason = 'Kandydat nie jest obecny w aktualnym katalogu lub nie obsługuje wymaganych narzędzi.';
        continue;
      }
      throw error;
    }
  }
  if (!selected) throw new Error('SDK_OPENROUTER_MODELS_UNAVAILABLE');
  return {
    model: selected,
    complexity: route.complexity,
    reason: [
      route.reason,
      ...(selected.id !== route.model ? [fallbackReason] : []),
    ].join('; '),
    candidates: route.candidates,
  };
}

export function resetOpenRouterTaskCatalogCache(): void {
  cachedCatalog = undefined;
  loadingCatalog = undefined;
}
