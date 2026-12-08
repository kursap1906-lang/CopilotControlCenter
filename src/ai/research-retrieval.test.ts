import assert from 'node:assert/strict';
import test from 'node:test';
import {
  rankLicensedResearchSources, retrieveLicensedResearchEvidence, type LicensedResearchSource,
} from './research-retrieval.ts';

const vector = (index: number) => Array.from({ length: 1536 }, (_, current) => current === index ? 1 : 0);

function source(overrides: Partial<LicensedResearchSource> = {}): LicensedResearchSource {
  return {
    id: 'source-fixture',
    title: 'Dokumentacja testowa',
    url: 'https://example.com/docs',
    licenseId: 'CC-BY-4.0',
    licenseUrl: 'https://creativecommons.org/licenses/by/4.0/',
    creator: 'Autor testowy',
    excerpt: 'Dozwolony fragment źródła.',
    attribution: 'Tytuł, autor, źródło i licencja.',
    retentionAllowed: true,
    licenseStatus: 'VERIFIED',
    embedding: vector(0),
    ...overrides,
  };
}

test('research retrieval ranks eligible sources by cosine similarity and omits vectors', () => {
  const partialMatch = Array.from({ length: 1536 }, (_, index) =>
    index === 1 || index === 2 ? 0.5 : 0,
  );
  const results = rankLicensedResearchSources(vector(1), [
    source({ id: 'less-relevant', url: 'https://example.com/a', embedding: partialMatch }),
    source({ id: 'best-match', url: 'https://example.com/b', embedding: vector(1) }),
  ]);
  assert.deepEqual(results.map(result => result.id), ['best-match', 'less-relevant']);
  assert.equal(results[0]?.score, 1);
  assert.equal('embedding' in results[0]!, false);
});

test('research retrieval fails closed for ineligible, unverifiable, or malformed sources', () => {
  const results = rankLicensedResearchSources(vector(0), [
    source(),
    source({ id: 'unlicensed', licenseId: 'UNKNOWN' }),
    source({ id: 'not-verified', licenseStatus: 'FETCH_FAILED' }),
    source({ id: 'retention-disabled', retentionAllowed: false }),
    source({ id: 'no-attribution', attribution: null }),
    source({ id: 'unattributed-by', creator: null }),
    source({ id: 'invalid-vector', embedding: [1, 0] }),
    source({ id: 'zero-vector', embedding: Array.from({ length: 1536 }, () => 0) }),
    source({ id: 'unsafe-url', url: 'http://example.com/docs' }),
  ]);
  assert.deepEqual(results.map(result => result.id), ['source-fixture']);
});

test('research retrieval bounds result count and validates query vectors', () => {
  const sources = Array.from({ length: 7 }, (_, index) =>
    source({ id: `source-${index}`, url: `https://example.com/${index}`, embedding: vector(0) }),
  );
  assert.equal(rankLicensedResearchSources(vector(0), sources).length, 5);
  assert.deepEqual(rankLicensedResearchSources(vector(0), sources, 0), []);
  assert.throws(() => rankLicensedResearchSources([1], sources), TypeError);
  assert.throws(() => rankLicensedResearchSources(vector(0), sources, 6), RangeError);
});

test('research retrieval batches query embeddings and reports measured costs', async () => {
  const batches: number[] = [];
  const started: number[] = [];
  const usages: Array<{ inputTokens: number; costMicros: number }> = [];
  const retrieval = await retrieveLicensedResearchEvidence({
    queries: Array.from({ length: 6 }, (_, key) => ({ key, text: `query-${key}` })),
    sources: [source()],
    embed: async texts => {
      batches.push(texts.length);
      return {
        embeddings: texts.map(() => vector(0)),
        inputTokens: texts.length,
        costMicros: texts.length,
      };
    },
    signal: new AbortController().signal,
    onRequestStarted: () => started.push(1),
    onUsage: usage => usages.push(usage),
    maximumCostMicros: 10,
  });
  assert.deepEqual(batches, [5, 1]);
  assert.equal(started.length, 2);
  assert.deepEqual(usages, [
    { inputTokens: 5, costMicros: 5 },
    { inputTokens: 6, costMicros: 6 },
  ]);
  assert.deepEqual([...retrieval.matches.keys()], [0, 1, 2, 3, 4, 5]);
  assert.deepEqual(retrieval.usage, { inputTokens: 6, costMicros: 6 });
});

test('research retrieval reports measured usage before enforcing its cost reserve', async () => {
  const usages: Array<{ inputTokens: number; costMicros: number }> = [];
  await assert.rejects(retrieveLicensedResearchEvidence({
    queries: [{ key: 0, text: 'query' }],
    sources: [source()],
    embed: async () => ({ embeddings: [vector(0)], inputTokens: 12, costMicros: 2 }),
    signal: new AbortController().signal,
    onRequestStarted: () => {},
    onUsage: usage => usages.push(usage),
    maximumCostMicros: 1,
  }), { code: 'PROJECT_BRIEF_EMBEDDING_BUDGET_EXCEEDED' });
  assert.deepEqual(usages, [{ inputTokens: 12, costMicros: 2 }]);
});
