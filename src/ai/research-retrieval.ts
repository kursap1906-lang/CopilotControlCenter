import { ApiError } from '../http/errors.ts';

export type LicensedResearchSource = {
  id: string;
  title: string;
  url: string;
  licenseId: string | null;
  licenseUrl: string | null;
  creator: string | null;
  excerpt: string | null;
  attribution: string | null;
  retentionAllowed: boolean;
  licenseStatus: string;
  embedding: unknown;
};

type RetainableLicensedResearchSource = LicensedResearchSource & {
  licenseId: 'CC0-1.0' | 'CC-BY-4.0';
  licenseUrl: string;
  excerpt: string;
  attribution: string;
  embedding: number[];
};

export type RetrievedResearchSource = Omit<RetainableLicensedResearchSource, 'embedding'> & {
  score: number;
};

export const maximumRetrievedResearchSources = 5;

const embeddingDimensions = 1536;
const allowedLicenses = new Set(['CC0-1.0', 'CC-BY-4.0']);

export type ResearchEvidenceQuery = { key: number; text: string };
export type ResearchEmbeddingUsage = { inputTokens: number; costMicros: number };

function isValidVector(value: unknown): value is number[] {
  return Array.isArray(value) &&
    value.length === embeddingDimensions &&
    value.every(item => typeof item === 'number' && Number.isFinite(item) && item >= -1 && item <= 1);
}

function isRetainableSource(source: LicensedResearchSource): source is RetainableLicensedResearchSource {
  if (!source.retentionAllowed || source.licenseStatus !== 'VERIFIED' ||
      !source.licenseId || !allowedLicenses.has(source.licenseId) ||
      !source.licenseUrl?.startsWith('https://') ||
      !source.excerpt?.trim() || source.excerpt.length > 1200 ||
      !source.attribution?.trim() || !isValidVector(source.embedding)) {
    return false;
  }
  if (source.licenseId !== 'CC0-1.0' && source.licenseId !== 'CC-BY-4.0') return false;
  if (source.licenseId === 'CC-BY-4.0' && !source.creator?.trim()) return false;
  try {
    return new URL(source.url).protocol === 'https:';
  } catch (error) {
    if (error instanceof TypeError) return false;
    throw error;
  }
}

export function rankLicensedResearchSources(
  queryEmbedding: readonly number[],
  sources: readonly LicensedResearchSource[],
  limit = maximumRetrievedResearchSources,
): RetrievedResearchSource[] {
  if (!isValidVector(queryEmbedding)) {
    throw new TypeError('Research query embedding must contain 1536 finite values in [-1, 1].');
  }
  if (!Number.isSafeInteger(limit) || limit < 0 || limit > maximumRetrievedResearchSources) {
    throw new RangeError(`Research retrieval limit must be between 0 and ${maximumRetrievedResearchSources}.`);
  }
  if (limit === 0) return [];

  const queryNorm = Math.sqrt(queryEmbedding.reduce((sum, value) => sum + value * value, 0));
  if (queryNorm === 0) return [];

  return sources.flatMap(source => {
    if (!isRetainableSource(source)) return [];
    const vector = source.embedding as number[];
    const sourceNorm = Math.sqrt(vector.reduce((sum, value) => sum + value * value, 0));
    if (sourceNorm === 0) return [];
    const dot = vector.reduce((sum, value, index) => sum + value * queryEmbedding[index]!, 0);
    const score = dot / (sourceNorm * queryNorm);
    if (!Number.isFinite(score) || score <= 0) return [];
    const { embedding: _embedding, ...result } = source;
    return [{ ...result, score }];
  }).sort((left, right) =>
    right.score - left.score || left.url.localeCompare(right.url) || left.id.localeCompare(right.id),
  ).slice(0, limit);
}

export async function retrieveLicensedResearchEvidence(options: {
  queries: readonly ResearchEvidenceQuery[];
  sources: readonly LicensedResearchSource[];
  embed: (texts: string[], signal: AbortSignal) => Promise<{
    embeddings: number[][];
    inputTokens: number;
    costMicros: number;
  }>;
  signal: AbortSignal;
  onRequestStarted: () => void;
  onUsage: (usage: ResearchEmbeddingUsage) => void;
  maximumCostMicros: number;
}): Promise<{ matches: Map<number, RetrievedResearchSource>; usage: ResearchEmbeddingUsage }> {
  if (!options.queries.length || options.queries.length > 24 ||
      options.queries.some(query => !Number.isSafeInteger(query.key) ||
        !query.text.trim() || query.text.length > 1200) ||
      new Set(options.queries.map(query => query.key)).size !== options.queries.length) {
    throw new ApiError(400, 'RESEARCH_EMBEDDING_INPUT_INVALID', 'Nieprawidłowy zakres zapytań do wyszukiwania semantycznego.');
  }
  if (!Number.isSafeInteger(options.maximumCostMicros) || options.maximumCostMicros <= 0) {
    throw new ApiError(409, 'RESEARCH_EMBEDDING_BUDGET_INVALID', 'Nieprawidłowa rezerwa kosztu wyszukiwania semantycznego.');
  }

  const matches = new Map<number, RetrievedResearchSource>();
  const usage = { inputTokens: 0, costMicros: 0 };
  for (let offset = 0; offset < options.queries.length; offset += 5) {
    options.signal.throwIfAborted();
    const batch = options.queries.slice(offset, offset + 5);
    options.onRequestStarted();
    const embedded = await options.embed(batch.map(query => query.text), options.signal);
    if (embedded.embeddings.length !== batch.length ||
        embedded.embeddings.some(vector => !isValidVector(vector)) ||
        !Number.isSafeInteger(embedded.inputTokens) || embedded.inputTokens < 0 ||
        !Number.isSafeInteger(embedded.costMicros) || embedded.costMicros < 0) {
      throw new ApiError(502, 'RESEARCH_EMBEDDING_RESULT_INVALID',
        'Nie otrzymano poprawnych embeddingów zapytań do wyszukiwania semantycznego.');
    }
    usage.inputTokens += embedded.inputTokens;
    usage.costMicros += embedded.costMicros;
    options.onUsage({ ...usage });
    if (usage.costMicros > options.maximumCostMicros) {
      throw new ApiError(409, 'PROJECT_BRIEF_EMBEDDING_BUDGET_EXCEEDED',
        'Wyszukiwanie semantyczne przekroczyłoby zatwierdzoną rezerwację kosztu.');
    }
    embedded.embeddings.forEach((queryEmbedding, index) => {
      const match = rankLicensedResearchSources(queryEmbedding, options.sources, 1)[0];
      if (match) matches.set(batch[index]!.key, match);
    });
  }
  return { matches, usage };
}
