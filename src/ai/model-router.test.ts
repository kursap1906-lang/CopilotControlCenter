import assert from 'node:assert/strict';
import test, { afterEach } from 'node:test';
import { z } from 'zod';
import {
  addModelUsage, analysisCostMicros, buildAnalysisRequest, generateAnalysis, isModelUnavailableError,
  OpenAiRequestError, parseAnalysisResult, parseAnalysisUsage, usageCostMicros, withModelFallback,
  type AnalysisUsage,
} from './openai.ts';
import {
  fallbackCandidates, isModelTemporarilyUnavailable, markModelUnavailable, reservedJobModel, resetUnavailableModels,
  routeModel, sizeComplexity,
} from './model-router.ts';
import {
  advancedAnalysisModel, analysisModel, ceilingAnalysisModel, complexAnalysisModel, economyAnalysisModel,
  modelCostMicros, premiumAnalysisModel, responseModelMatches,
} from './models.ts';

afterEach(() => resetUnavailableModels());

const none = () => false;

test('routing picks the cheapest tier that fits each task and complexity', () => {
  const pick = (kind: Parameters<typeof routeModel>[0]['kind'], complexity: number, escalate?: number) =>
    routeModel({ kind, complexity, ...(escalate === undefined ? {} : { escalate }) }, { unavailable: none }).model;
  for (const complexity of [1, 2, 3, 4, 5]) assert.equal(pick('triage', complexity), economyAnalysisModel);
  assert.equal(pick('chapter', 1), economyAnalysisModel);
  assert.equal(pick('chapter', 2), analysisModel);
  assert.equal(pick('chapter', 3), advancedAnalysisModel);
  assert.equal(pick('chapter', 5), premiumAnalysisModel);
  assert.equal(pick('review', 1), analysisModel);
  assert.equal(pick('review', 5), advancedAnalysisModel);
  assert.equal(pick('repair', 4), premiumAnalysisModel);
  assert.equal(pick('visuals', 5), advancedAnalysisModel);
  assert.equal(pick('leader', 2), analysisModel);
  assert.equal(pick('leader', 5), premiumAnalysisModel);
  // Work reserved before it runs never drops below the baseline model.
  assert.equal(pick('specification', 1), analysisModel);
  assert.equal(pick('diagnostic', 5), analysisModel);
  // The router never selects the legacy highest-priced model.
  for (const kind of ['chapter', 'repair', 'leader', 'specification'] as const) {
    for (const complexity of [1, 2, 3, 4, 5]) assert.notEqual(pick(kind, complexity, 3), complexAnalysisModel);
  }
});

test('out-of-range complexity is clamped and escalation raises the tier up to the top', () => {
  assert.equal(routeModel({ kind: 'chapter', complexity: 99 }, { unavailable: none }).complexity, 5);
  assert.equal(routeModel({ kind: 'chapter', complexity: -4 }, { unavailable: none }).complexity, 1);
  assert.equal(routeModel({ kind: 'chapter', complexity: Number.NaN }, { unavailable: none }).complexity, 3);
  const base = routeModel({ kind: 'repair', complexity: 2 }, { unavailable: none });
  const raised = routeModel({ kind: 'repair', complexity: 2, escalate: 1 }, { unavailable: none });
  assert.equal(base.model, analysisModel);
  assert.equal(raised.model, advancedAnalysisModel);
  assert.match(raised.reason, /podniesiony/);
  assert.equal(routeModel({ kind: 'repair', complexity: 5, escalate: 9 }, { unavailable: none }).model, premiumAnalysisModel);
});

test('unavailable models fall back to a cheaper tier without going below the baseline', () => {
  const unavailable = (...models: string[]) => (model: string) => models.includes(model);
  const premium = routeModel({ kind: 'chapter', complexity: 5 }, { unavailable: unavailable(premiumAnalysisModel) });
  assert.equal(premium.model, advancedAnalysisModel);
  assert.deepEqual(premium.candidates, [advancedAnalysisModel, analysisModel]);
  assert.match(premium.reason, /zastępczy/);
  const both = routeModel({ kind: 'chapter', complexity: 5 }, {
    unavailable: unavailable(premiumAnalysisModel, advancedAnalysisModel),
  });
  assert.equal(both.model, analysisModel);
  // The cheapest tier may only fall back upwards, and everything unavailable degrades to the baseline.
  assert.equal(routeModel({ kind: 'triage', complexity: 1 }, { unavailable: unavailable(economyAnalysisModel) }).model, analysisModel);
  assert.equal(routeModel({ kind: 'chapter', complexity: 5 }, { unavailable: () => true }).model, analysisModel);
});

test('provider-rejected models are avoided for a limited time', () => {
  const now = 1_000_000;
  markModelUnavailable(premiumAnalysisModel, now);
  assert.equal(isModelTemporarilyUnavailable(premiumAnalysisModel, now + 60_000), true);
  assert.equal(routeModel({ kind: 'chapter', complexity: 5 }, { now: now + 60_000 }).model, advancedAnalysisModel);
  assert.equal(isModelTemporarilyUnavailable(premiumAnalysisModel, now + 16 * 60_000), false);
  assert.equal(routeModel({ kind: 'chapter', complexity: 5 }, { now: now + 16 * 60_000 }).model, premiumAnalysisModel);
});

test('fallback chains start at the requested model and end at the baseline', () => {
  assert.deepEqual(fallbackCandidates(premiumAnalysisModel), [premiumAnalysisModel, advancedAnalysisModel, analysisModel]);
  assert.deepEqual(fallbackCandidates(analysisModel), [analysisModel]);
  assert.deepEqual(fallbackCandidates(complexAnalysisModel), [complexAnalysisModel, analysisModel]);
  assert.deepEqual(fallbackCandidates('unknown-model'), [analysisModel]);
  assert.equal(fallbackCandidates(economyAnalysisModel)[0], economyAnalysisModel);
  assert.ok(fallbackCandidates(economyAnalysisModel).includes(analysisModel));
});

test('local complexity grows with the amount of material and is trivial for diagnostics', () => {
  assert.equal(sizeComplexity('team_tasks', { characters: 500 }), 1);
  assert.equal(sizeComplexity('team_tasks', { characters: 40_000 }), 3);
  assert.equal(sizeComplexity('team_tasks', { characters: 400_000 }), 5);
  assert.equal(sizeComplexity('leader', { items: 30 }), 5);
  assert.equal(sizeComplexity('leader', { characters: 10_000, items: 9 }), 3);
  assert.equal(sizeComplexity('diagnostic', { characters: 400_000 }), 1);
  assert.equal(sizeComplexity('assistant', {}), 1);
});

test('work reserved before it runs gets the cheapest model that fits its size and never less than its minimum', () => {
  assert.equal(reservedJobModel('team_tasks'), analysisModel);
  assert.equal(reservedJobModel('team_tasks', { characters: 2_000, items: 3 }), analysisModel);
  assert.equal(reservedJobModel('team_tasks', { characters: 40_000 }), advancedAnalysisModel);
  assert.equal(reservedJobModel('team_tasks', { characters: 400_000 }), premiumAnalysisModel);
  assert.equal(reservedJobModel('leader', { items: 9 }), advancedAnalysisModel);
  assert.equal(reservedJobModel('leader', { minimum: 3 }), advancedAnalysisModel);
  assert.equal(reservedJobModel('leader', { minimum: 2, characters: 500 }), analysisModel);
  assert.equal(reservedJobModel('leader', { minimum: 2, characters: 400_000 }), premiumAnalysisModel);
  assert.equal(reservedJobModel('diagnostic', { minimum: 1, characters: 400_000 }), analysisModel);
  markModelUnavailable(advancedAnalysisModel);
  assert.equal(reservedJobModel('leader', { minimum: 3 }), analysisModel);
});

test('OpenRouter models use bounded reservation rates and historical jobs retain their rates', () => {
  assert.equal(analysisCostMicros(1000, 100, 100, analysisModel), 2115);
  assert.equal(analysisCostMicros(1000, 100, 100, complexAnalysisModel), 3_775);
  assert.equal(modelCostMicros('gpt-5.4-mini-2026-03-17', 900, 100, 100), 1133);
  assert.equal(modelCostMicros(ceilingAnalysisModel, 0, 0, 1_000_000), 20_000_000);
  assert.equal(modelCostMicros(economyAnalysisModel, 1_000_000, 0, 0), 300_000);
  assert.equal(modelCostMicros(premiumAnalysisModel, 0, 0, 1_000_000), 20_000_000);
  assert.ok(modelCostMicros(economyAnalysisModel, 5000, 0, 1000) < modelCostMicros(analysisModel, 5000, 0, 1000));
  assert.ok(modelCostMicros(analysisModel, 5000, 0, 1000) < modelCostMicros(premiumAnalysisModel, 5000, 0, 1000));
  assert.throws(() => modelCostMicros('gpt-unknown', 1, 0, 1), /Unpriced/);
});

test('responses may report the requested model or the same model with a snapshot date, nothing else', () => {
  assert.equal(responseModelMatches(economyAnalysisModel, economyAnalysisModel), true);
  assert.equal(responseModelMatches(economyAnalysisModel, `${economyAnalysisModel}-2026-05-01`), true);
  assert.equal(responseModelMatches(economyAnalysisModel, `${economyAnalysisModel}-mini`), false);
  assert.equal(responseModelMatches(economyAnalysisModel, analysisModel), false);
  assert.equal(responseModelMatches(economyAnalysisModel, undefined), false);
});

const call = (inputTokens: number, cachedTokens: number, outputTokens: number): AnalysisUsage => ({
  inputTokens, cachedTokens, outputTokens, costMicros: 0,
});

test('per-model usage accumulates, prices every model separately and keeps totals consistent', () => {
  let usage = addModelUsage(undefined, economyAnalysisModel, call(2000, 0, 500));
  usage = addModelUsage(usage, advancedAnalysisModel, call(10_000, 2000, 3000));
  usage = addModelUsage(usage, advancedAnalysisModel, call(4000, 0, 1000));
  usage = addModelUsage(usage, premiumAnalysisModel, call(1000, 0, 200));
  assert.deepEqual(usage.models, [
    { model: economyAnalysisModel, inputTokens: 2000, cachedTokens: 0, outputTokens: 500 },
    { model: advancedAnalysisModel, inputTokens: 14_000, cachedTokens: 2000, outputTokens: 4000 },
    { model: premiumAnalysisModel, inputTokens: 1000, cachedTokens: 0, outputTokens: 200 },
  ]);
  assert.equal(usage.inputTokens, 17_000);
  assert.equal(usage.cachedTokens, 2000);
  assert.equal(usage.outputTokens, 4700);
  const expected = modelCostMicros(economyAnalysisModel, 2000, 0, 500) +
    modelCostMicros(advancedAnalysisModel, 12_000, 2000, 4000) +
    modelCostMicros(premiumAnalysisModel, 1000, 0, 200);
  assert.equal(usage.costMicros, expected);
  assert.equal(usageCostMicros(usage, analysisModel), expected);
});

test('a workflow total without a per-model split is seeded to the model that produced it', () => {
  const seeded = addModelUsage({ inputTokens: 5000, cachedTokens: 0, outputTokens: 800, costMicros: 0 },
    advancedAnalysisModel, call(1000, 0, 100), analysisModel);
  assert.deepEqual(seeded.models, [
    { model: analysisModel, inputTokens: 5000, cachedTokens: 0, outputTokens: 800 },
    { model: advancedAnalysisModel, inputTokens: 1000, cachedTokens: 0, outputTokens: 100 },
  ]);
  assert.equal(seeded.costMicros,
    modelCostMicros(analysisModel, 5000, 0, 800) + modelCostMicros(advancedAnalysisModel, 1000, 0, 100));
});

test('search, image and embedding costs are added once on top of the per-model token costs', () => {
  const searched = addModelUsage({
    inputTokens: 0, cachedTokens: 0, outputTokens: 0, costMicros: 70, additionalCostMicros: 70, embeddingTokens: 3500,
  }, analysisModel, { ...call(1000, 0, 100), webSearchCalls: 2 });
  assert.equal(searched.webSearchCalls, 2);
  assert.equal(searched.additionalCostMicros, 70);
  assert.equal(searched.costMicros, modelCostMicros(analysisModel, 1000, 0, 100) + 2 * 10_000 + 70);
  const withImages = { ...searched, imageGenerationCalls: 2 };
  assert.equal(
    usageCostMicros(withImages, analysisModel),
    modelCostMicros(analysisModel, 1000, 0, 100) + 2 * 10_000 + 2 * 100_000,
  );
});

test('inconsistent per-model usage is refused instead of being charged', () => {
  assert.throws(() => usageCostMicros({
    inputTokens: 1000, cachedTokens: 0, outputTokens: 10,
    models: [{ model: analysisModel, inputTokens: 900, cachedTokens: 0, outputTokens: 10 }],
  }, analysisModel), /does not add up/);
  assert.throws(() => usageCostMicros({
    inputTokens: 1000, cachedTokens: 2000, outputTokens: 10,
    models: [{ model: analysisModel, inputTokens: 1000, cachedTokens: 2000, outputTokens: 10 }],
  }, analysisModel), /Invalid/);
});

const resultSchema = z.object({ summary: z.string().min(1) }).strict();
const request = (model: string) => {
  const built = buildAnalysisRequest({
    instructions: 'Summarize the synthetic task. Do not execute tools.',
    input: [{ type: 'input_text', text: 'Create a page with a title.' }],
    name: 'synthetic_summary',
    schema: { type: 'object', properties: { summary: { type: 'string' } }, required: ['summary'], additionalProperties: false },
  });
  built.model = model as typeof built.model;
  return built;
};
const response = (model: string) => ({
  id: 'resp_fixture', model, status: 'completed',
  usage: { input_tokens: 1000, output_tokens: 100, input_tokens_details: { cached_tokens: 100 } },
  output: [{
    type: 'message', role: 'assistant', status: 'completed',
    content: [{ type: 'output_text', text: '{"summary":"A page with a title."}' }],
  }],
});

test('a request is sent with the routed model and its usage is priced at that model', async () => {
  let sentModel: unknown;
  const raw = await generateAnalysis({
    key: 'fixture-key', request: request(economyAnalysisModel),
    fetcher: async (_url, init) => {
      sentModel = (JSON.parse(String(init?.body)) as { model: unknown }).model;
      return Response.json(response(`${economyAnalysisModel}-2026-05-01`));
    },
  });
  assert.equal(sentModel, economyAnalysisModel);
  assert.deepEqual(parseAnalysisResult(raw, resultSchema, economyAnalysisModel), { summary: 'A page with a title.' });
  assert.deepEqual(parseAnalysisUsage(raw, economyAnalysisModel), {
    inputTokens: 1000, outputTokens: 100, cachedTokens: 100,
    costMicros: modelCostMicros(economyAnalysisModel, 900, 100, 100),
  });
  assert.throws(() => parseAnalysisUsage(raw, analysisModel), (error: unknown) =>
    error instanceof OpenAiRequestError && error.code === 'OPENAI_USAGE_INVALID');
});

test('a model the provider does not know is reported separately from ordinary rejections', async () => {
  const reject = (status: number, body: unknown) => generateAnalysis({
    key: 'fixture-key', request: request(premiumAnalysisModel),
    fetcher: async () => new Response(JSON.stringify(body), { status }),
  });
  for (const [status, body] of [
    [404, { error: { code: 'model_not_found', message: 'private provider detail' } }],
    [403, { error: { code: 'model_not_supported', message: 'private provider detail' } }],
    [400, { error: { param: 'model', message: 'private provider detail' } }],
    [400, { error: { code: 'model_not_supported', message: 'private provider detail' } }],
    [400, { error: { param: 'reasoning.effort', code: 'unsupported_value', message: 'private provider detail' } }],
  ] as const) {
    await assert.rejects(reject(status, body), (error: unknown) =>
      isModelUnavailableError(error) && !error.chargeUncertain && error.httpStatus === status &&
      !error.message.includes('private'));
  }
  await assert.rejects(reject(400, { error: { param: 'input', message: 'bad input' } }), (error: unknown) =>
    error instanceof OpenAiRequestError && error.code === 'OPENAI_REQUEST_REJECTED' && !isModelUnavailableError(error));
  await assert.rejects(reject(500, { error: {} }), (error: unknown) =>
    error instanceof OpenAiRequestError && error.chargeUncertain && !isModelUnavailableError(error));
});

const unavailable = (model: string) => new OpenAiRequestError(
  'OPENAI_MODEL_UNAVAILABLE', `Model ${model} jest niedostępny.`, false, 404,
);

test('fallback tries the next model only after a free model rejection and remembers the rejected one', async () => {
  const tried: string[] = [];
  const fallbacks: string[] = [];
  const result = await withModelFallback(
    [premiumAnalysisModel, advancedAnalysisModel, analysisModel],
    async (model) => {
      tried.push(model);
      if (model !== analysisModel) throw unavailable(model);
      return 'done';
    },
    (from, to) => { fallbacks.push(`${from}>${to}`); },
  );
  assert.deepEqual(result, { model: analysisModel, value: 'done' });
  assert.deepEqual(tried, [premiumAnalysisModel, advancedAnalysisModel, analysisModel]);
  assert.deepEqual(fallbacks, [`${premiumAnalysisModel}>${advancedAnalysisModel}`, `${advancedAnalysisModel}>${analysisModel}`]);
  assert.equal(isModelTemporarilyUnavailable(premiumAnalysisModel), true);
  assert.equal(isModelTemporarilyUnavailable(advancedAnalysisModel), true);
  assert.equal(isModelTemporarilyUnavailable(analysisModel), false);
});

test('fallback never retries after an uncertain or non-model failure and surfaces the last rejection', async () => {
  let calls = 0;
  const uncertain = new OpenAiRequestError('OPENAI_UNAVAILABLE', 'Brak odpowiedzi.', true);
  await assert.rejects(withModelFallback([advancedAnalysisModel, analysisModel], async () => {
    calls++;
    throw uncertain;
  }), (error: unknown) => error === uncertain);
  assert.equal(calls, 1);
  assert.equal(isModelTemporarilyUnavailable(advancedAnalysisModel), false);
  calls = 0;
  await assert.rejects(withModelFallback([advancedAnalysisModel, analysisModel], async (model) => {
    calls++;
    throw unavailable(model);
  }), (error: unknown) => isModelUnavailableError(error) && error.message.includes(analysisModel));
  assert.equal(calls, 2);
  await assert.rejects(withModelFallback([], async () => 'never'), /At least one/);
});
