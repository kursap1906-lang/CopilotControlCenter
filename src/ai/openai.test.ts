import assert from 'node:assert/strict';
import test from 'node:test';
import { z } from 'zod';
import { ApiError } from '../http/errors.ts';
import {
  analysisCostMicros, analysisModel, complexAnalysisModel, buildAnalysisRequest, countAnalysisInput,
  generateAnalysis, generateResearchEmbeddings, maximumAnalysisCostMicros, maximumInputTokens,
  maximumOutputTokens, maximumPolicyOutputTokens, OpenAiRequestError, parseAnalysisResult, parseAnalysisUsage,
  researchEmbeddingModel, withOpenAiRateLimitRetry, type AnalysisRequest,
  providerResponseError, workflowCostMicros,
} from './openai.ts';

const resultSchema = z.object({ summary: z.string().min(1) }).strict();
const request = () => buildAnalysisRequest({
  instructions: 'Summarize the synthetic task. Do not execute tools.',
  input: [{ type: 'input_text', text: 'Create a page with a title.' }],
  name: 'synthetic_summary',
  schema: { type: 'object', properties: { summary: { type: 'string' } }, required: ['summary'], additionalProperties: false },
});
const result = () => ({
  id: 'resp_fixture', model: analysisModel, status: 'completed',
  usage: { input_tokens: 1000, output_tokens: 100, input_tokens_details: { cached_tokens: 100 } },
  output: [{
    type: 'message', role: 'assistant', status: 'completed',
    content: [{ type: 'output_text', text: '{"summary":"A page with a title."}' }],
  }],
});

test('brief rate limiting waits only for explicit 429 rejections and preserves the exact request', async () => {
  const waits: { attempt: number; waitSeconds: number }[] = [];
  let calls = 0;
  const options = { method: 'POST', body: 'identical request' };
  const wrapped = withOpenAiRateLimitRetry(async (_url, init) => {
    calls++;
    assert.equal(init, options);
    return calls < 3
      ? Response.json({ error: { code: 'rate_limit_exceeded' } }, { status: 429, headers: { 'retry-after': '0' } })
      : Response.json(result());
  }, details => { waits.push(details); });
  assert.equal((await wrapped('https://api.openai.com/v1/responses', options)).status, 200);
  assert.equal(calls, 3);
  assert.deepEqual(waits, [{ attempt: 1, waitSeconds: 1 }, { attempt: 2, waitSeconds: 1 }]);
});

for (const providerCode of ['insufficient_quota', 'billing_hard_limit_reached', 'billing_not_active']) {
  test(`provider ${providerCode} is not retried or confused with application tokens`, async () => {
    let calls = 0;
    const wrapped = withOpenAiRateLimitRetry(async () => {
      calls++;
      return Response.json({ error: { code: providerCode } }, { status: 429 });
    }, () => assert.fail('Quota errors must not enter a retry loop.'));
    await assert.rejects(wrapped('https://api.openai.com/v1/responses'),
      error => error instanceof OpenAiRequestError && error.code === 'OPENAI_QUOTA_EXHAUSTED' && !error.chargeUncertain);
    assert.equal(calls, 1);
  });
}

test('rate-limit retries continue beyond two rejections and honour long waits', async () => {
  let calls = 0;
  const wrapped = withOpenAiRateLimitRetry(async () => {
    calls++;
    return calls <= 3
      ? Response.json({ error: { code: 'rate_limit_exceeded' } }, { status: 429, headers: { 'retry-after': '0' } })
      : Response.json(result());
  }, () => {});
  assert.equal((await wrapped('https://api.openai.com/v1/responses')).status, 200);
  assert.equal(calls, 4);
  const controller = new AbortController();
  const longWait = withOpenAiRateLimitRetry(async () =>
    Response.json({ error: { code: 'rate_limit_exceeded' } }, { status: 429, headers: { 'retry-after': '120' } }),
  details => {
    assert.equal(details.waitSeconds, 120);
    controller.abort();
  });
  await assert.rejects(longWait('https://api.openai.com/v1/responses', { signal: controller.signal }),
    error => error instanceof OpenAiRequestError && error.code === 'OPENAI_RATE_LIMIT_WAIT_CANCELLED' && !error.chargeUncertain);
});

test('brief generation waits for the caller signal instead of imposing a short response deadline', async () => {
  const controller = new AbortController();
  await generateAnalysis({
    key: 'fixture-key', request: request(), signal: controller.signal, waitForResponse: true,
    fetcher: async (_url, init) => {
      assert.equal(init?.signal, controller.signal);
      assert.ok(init && 'dispatcher' in init, 'Long responses must not use the default HTTP client deadline.');
      return Response.json(result());
    },
  });
});

test('request too large is not retried and raw provider messages are not exposed', async () => {
  const wrapped = withOpenAiRateLimitRetry(async () => Response.json({
    error: { code: 'rate_limit_exceeded', message: 'Request too large for organization private-provider-id' },
  }, { status: 429 }), () => assert.fail('An oversized request cannot be fixed by waiting.'));
  await assert.rejects(wrapped('https://api.openai.com/v1/responses'),
    error => error instanceof OpenAiRequestError && error.code === 'OPENAI_REQUEST_TOO_LARGE' &&
      !error.message.includes('private-provider-id'));
});

test('model rejections retain safe provider diagnostics without exposing raw messages', async () => {
  const error = await providerResponseError(Response.json({
    error: {
      code: 'model_not_supported',
      param: 'model',
      type: 'invalid_request_error',
      message: 'Sensitive provider detail',
    },
  }, { status: 400 }), true);
  assert.equal(error.code, 'OPENAI_MODEL_UNAVAILABLE');
  assert.equal(error.httpStatus, 400);
  assert.equal(error.providerCode, 'model_not_supported');
  assert.equal(error.providerParam, 'model');
  assert.equal(error.providerType, 'invalid_request_error');
  assert.equal(error.chargeUncertain, false);
  assert.equal(error.message.includes('Sensitive provider detail'), false);
});

test('aborting a rate-limit wait never retries or claims that a rejected request was charged', async () => {
  const controller = new AbortController();
  let calls = 0;
  const wrapped = withOpenAiRateLimitRetry(async () => {
    calls++;
    return Response.json({ error: { code: 'rate_limit_exceeded' } }, { status: 429, headers: { 'retry-after': '60' } });
  }, () => controller.abort());
  await assert.rejects(wrapped('https://api.openai.com/v1/responses', { signal: controller.signal }),
    error => error instanceof OpenAiRequestError && error.code === 'OPENAI_RATE_LIMIT_WAIT_CANCELLED' && !error.chargeUncertain);
  assert.equal(calls, 1);
});

test('network failures and 5xx are never automatically retried by rate-limit handling', async () => {
  let calls = 0;
  const failure = new TypeError('Synthetic interrupted connection');
  const wrapped = withOpenAiRateLimitRetry(async () => { calls++; throw failure; },
    () => assert.fail('Unknown outcomes must not retry.'));
  await assert.rejects(wrapped('https://api.openai.com/v1/responses'), error => error === failure);
  assert.equal(calls, 1);
  const serverError = withOpenAiRateLimitRetry(async () => new Response(null, { status: 503 }),
    () => assert.fail('Server errors have uncertain outcomes.'));
  assert.equal((await serverError('https://api.openai.com/v1/responses')).status, 503);
});

test('unwrapped OpenAI calls still distinguish provider quota from transient rate limits', async () => {
  await assert.rejects(generateAnalysis({
    key: 'synthetic', request: request(),
    fetcher: async () => Response.json({ error: { type: 'insufficient_quota' } }, { status: 429 }),
  }), { code: 'OPENAI_QUOTA_EXHAUSTED' });
});

test('analysis uses a pinned economical model and identical structured context for counting', async () => {
  const calls: { url: string; body: unknown }[] = [];
  const fetcher: typeof fetch = async (url, init) => {
    assert.equal(new Headers(init?.headers).get('authorization'), 'Bearer fixture-key');
    assert.equal(init?.redirect, 'error');
    assert.ok(!init || !('dispatcher' in init), 'Ordinary requests retain their existing HTTP timeout.');
    calls.push({ url: String(url), body: JSON.parse(String(init?.body)) });
    return Response.json(String(url).endsWith('/input_tokens')
      ? { object: 'response.input_tokens', input_tokens: 1000 } : result());
  };
  const payload = request();
  const counted = await countAnalysisInput({ key: 'fixture-key', request: payload, fetcher });
  const raw = await generateAnalysis({ key: 'fixture-key', request: payload, fetcher });
  assert.deepEqual(calls[0], { url: 'https://api.openai.com/v1/responses/input_tokens', body: payload });
  assert.deepEqual(calls[1], {
    url: 'https://api.openai.com/v1/responses',
    body: { ...payload, store: false, max_output_tokens: maximumOutputTokens, truncation: 'disabled' },
  });
  assert.equal(counted.tokens, 1000);
  assert.equal(counted.maximumCostMicros, analysisCostMicros(1000, maximumOutputTokens));
  assert.deepEqual(parseAnalysisResult(raw, resultSchema), { summary: 'A page with a title.' });
  assert.deepEqual(parseAnalysisUsage(raw), { inputTokens: 1000, outputTokens: 100, cachedTokens: 100, costMicros: 1164 });
});

test('licensed research excerpts use the pinned embedding model and report measured cost', async () => {
  const vector = Array.from({ length: 1536 }, () => 0);
  const result = await generateResearchEmbeddings({
    key: 'fixture-key',
    texts: ['A short, attributed research excerpt.'],
    fetcher: async (url, init) => {
      assert.equal(url, 'https://api.openai.com/v1/embeddings');
      assert.equal(new Headers(init?.headers).get('authorization'), 'Bearer fixture-key');
      assert.equal(init?.redirect, 'error');
      assert.deepEqual(JSON.parse(String(init?.body)), {
        model: researchEmbeddingModel,
        input: ['A short, attributed research excerpt.'],
        encoding_format: 'float',
      });
      return Response.json({
        model: researchEmbeddingModel,
        data: [{ index: 0, embedding: vector }],
        usage: { prompt_tokens: 100, total_tokens: 100 },
      });
    },
  });
  assert.deepEqual(result, { embeddings: [vector], inputTokens: 100, costMicros: 2 });
});

test('invalid embedding responses are treated as charge-uncertain and invalid inputs are rejected', async () => {
  await assert.rejects(generateResearchEmbeddings({
    key: 'fixture-key', texts: ['excerpt'],
    fetcher: async () => Response.json({
      model: researchEmbeddingModel,
      data: [{ index: 0, embedding: [0] }],
      usage: { prompt_tokens: 1, total_tokens: 1 },
    }),
  }), error => error instanceof OpenAiRequestError && error.chargeUncertain);
  await assert.rejects(generateResearchEmbeddings({
    key: 'fixture-key', texts: [''],
    fetcher: async () => { throw new Error('must not fetch'); },
  }), { code: 'RESEARCH_EMBEDDING_INPUT_INVALID' });
});

test('microdollar accounting rounds up and includes uncached, cached and output token prices', () => {
  assert.equal(analysisCostMicros(1, 0), 1);
  assert.equal(analysisCostMicros(0, 1), 5);
  assert.equal(analysisCostMicros(1000, 1000), 4950);
  assert.equal(analysisCostMicros(1000, 1000, 1000), 4208);
  assert.ok(analysisCostMicros(maximumInputTokens, maximumOutputTokens) <= maximumAnalysisCostMicros);
  for (const args of [[-1, 0, 0], [0, -1, 0], [0, 0, 1], [1.5, 0, 0], [maximumInputTokens + 1, 0, 0], [0, maximumPolicyOutputTokens + 1, 0], [NaN, 0, 0]]) {
    assert.throws(() => analysisCostMicros(args[0], args[1], args[2]), { code: 'OPENAI_USAGE_INVALID' });
  }
});

test('explicit 32768-token policy supports detailed plans without changing the default or dollar cap', async () => {
  assert.equal(maximumOutputTokens, 16384);
  const payload = { ...request(), outputTokenLimit: maximumPolicyOutputTokens };
  const counted = await countAnalysisInput({ key: 'fixture-key', request: payload,
    fetcher: async () => Response.json({ object: 'response.input_tokens', input_tokens: 1000 }),
  });
  assert.equal(counted.maximumCostMicros, analysisCostMicros(1000, 32768));
  assert.ok(counted.maximumCostMicros < maximumAnalysisCostMicros);
  const raw = result();
  raw.usage.output_tokens = 20000;
  assert.equal(parseAnalysisUsage(raw).outputTokens, 20000);
  assert.equal(parseAnalysisUsage(raw).costMicros, analysisCostMicros(1000, 20000, 100));
});

test('complex model pricing and policy token limits are explicit and not sent as provider parameters', async () => {
  assert.equal(analysisCostMicros(1000, 1000, 0, complexAnalysisModel), 17500);
  assert.equal(analysisCostMicros(1000, 1000, 1000, complexAnalysisModel), 15250);
  assert.ok(analysisCostMicros(maximumInputTokens, maximumOutputTokens, 0, complexAnalysisModel) <= maximumAnalysisCostMicros);
  const payload: AnalysisRequest = { ...request(), model: complexAnalysisModel, inputTokenLimit: 2000, outputTokenLimit: 512 };
  await assert.rejects(countAnalysisInput({ key: 'fixture-key', request: payload,
    fetcher: async () => Response.json({ object: 'response.input_tokens', input_tokens: 2001 }),
  }), { code: 'AI_INPUT_TOO_LARGE' });
  await generateAnalysis({ key: 'fixture-key', request: payload, fetcher: async (_url, init) => {
    const body = JSON.parse(String(init?.body));
    assert.equal(body.model, complexAnalysisModel);
    assert.equal(body.max_output_tokens, 512);
    assert.equal(body.inputTokenLimit, undefined);
    assert.equal(body.outputTokenLimit, undefined);
    return Response.json({ ...result(), model: complexAnalysisModel });
  } });
  assert.throws(() => parseAnalysisUsage({ ...result(), model: complexAnalysisModel }), { code: 'OPENAI_USAGE_INVALID' });
  assert.equal(parseAnalysisUsage({ ...result(), model: complexAnalysisModel }, complexAnalysisModel).costMicros, 3775);
});

test('counting rejects malformed or excessive input without generating a response', async () => {
  for (const data of [
    {}, { object: 'other', input_tokens: 1 }, { object: 'response.input_tokens', input_tokens: -1 },
    { object: 'response.input_tokens', input_tokens: '100' },
    { object: 'response.input_tokens', input_tokens: maximumInputTokens + 1 },
  ]) {
    let calls = 0;
    await assert.rejects(countAnalysisInput({
      key: 'fixture-key', request: request(),
      fetcher: async (url) => {
        calls++;
        assert.ok(String(url).endsWith('/input_tokens'));
        return Response.json(data);
      },
    }));
    assert.equal(calls, 1);
  }
});

test('each action enforces its own exact dollar cap before generation, including search costs', async () => {
  for (const model of [analysisModel, complexAnalysisModel] as const) {
    const payload = { ...request(), model, outputTokenLimit: 512 };
    const maximum = analysisCostMicros(1000, 512, 0, model);
    const fetcher: typeof fetch = async url => {
      assert.ok(String(url).endsWith('/input_tokens'), 'No paid generation on preflight failure.');
      return Response.json({ object: 'response.input_tokens', input_tokens: 1000 });
    };
    await assert.rejects(countAnalysisInput({ key: 'fixture-key', request: payload, fetcher, costLimitMicros: maximum - 1 }),
      { code: 'AI_ANALYSIS_BUDGET_EXCEEDED' });
    for (let index = 0; index < 31; index++) {
      assert.equal((await countAnalysisInput({ key: 'fixture-key', request: payload, fetcher, costLimitMicros: maximum })).maximumCostMicros, maximum);
    }
    await assert.rejects(countAnalysisInput({ key: 'fixture-key', request: payload, fetcher, costLimitMicros: 0 }),
      { code: 'AI_ACTION_DISABLED' });
    const search: AnalysisRequest = { ...payload, tools: [{ type: 'web_search', search_context_size: 'medium' }], max_tool_calls: 5 };
    const searchMaximum = workflowCostMicros(maximumInputTokens * 2, 512 + 2048, 0, model, 5);
    await assert.rejects(countAnalysisInput({ key: 'fixture-key', request: search, fetcher, costLimitMicros: searchMaximum - 1 }),
      { code: 'AI_ANALYSIS_BUDGET_EXCEEDED' });
    assert.equal((await countAnalysisInput({ key: 'fixture-key', request: search, fetcher, costLimitMicros: searchMaximum })).maximumCostMicros, searchMaximum);
    await assert.rejects(countAnalysisInput({ key: 'fixture-key', request: { ...search, max_tool_calls: undefined }, fetcher }),
      { code: 'AI_TOOL_LIMIT_REQUIRED' });
  }
});

test('network ambiguity is explicit and never automatically retried', async () => {
  for (const generate of [false, true]) {
    let calls = 0;
    const options = {
      key: 'fixture-key', request: request(),
      fetcher: async () => { calls++; throw new TypeError('connection interrupted'); },
    };
    await assert.rejects(generate ? generateAnalysis(options) : countAnalysisInput(options), (error: unknown) =>
      error instanceof OpenAiRequestError && error.chargeUncertain === generate && error.code === 'OPENAI_UNAVAILABLE');
    assert.equal(calls, 1);
  }
});

test('HTTP failures distinguish rejected requests from uncertain server failures without exposing error bodies', async () => {
  for (const status of [400, 401, 403, 404, 408, 429, 499, 500, 502]) {
    let calls = 0;
    await assert.rejects(generateAnalysis({
      key: 'fixture-key', request: request(),
      fetcher: async () => { calls++; return new Response('private provider error detail', { status }); },
    }), (error: unknown) => error instanceof OpenAiRequestError &&
      error.chargeUncertain === [408, 499, 500, 502].includes(status) && !error.message.includes('private'));
    assert.equal(calls, 1);
  }
});

test('malformed or oversized provider responses cannot look like success', async () => {
  for (const data of ['not JSON', ' '.repeat(2 * 1024 * 1024 + 1)]) {
    await assert.rejects(generateAnalysis({
      key: 'fixture-key', request: request(), fetcher: async () => new Response(data),
    }), (error: unknown) => error instanceof OpenAiRequestError &&
      error.chargeUncertain && error.code === 'OPENAI_RESPONSE_INVALID');
  }
});

test('incomplete, refused, tool, ambiguous and schema-invalid outputs never become saved results', () => {
  for (const response of [
    { ...result(), status: 'incomplete' },
    { ...result(), model: 'unapproved-expensive-model' },
    { ...result(), output: [] },
    { ...result(), output: [...result().output, ...result().output] },
    { ...result(), output: [{ type: 'function_call' }] },
    { ...result(), output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{ type: 'refusal', refusal: 'No.' }] }] },
    { ...result(), output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{ type: 'output_text', text: '{}' }] }] },
    { ...result(), output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{ type: 'output_text', text: 'not JSON' }] }] },
  ]) {
    assert.throws(() => parseAnalysisResult(response, resultSchema), { code: 'OPENAI_RESULT_INVALID' });
  }
});

test('usage is accounted separately even when a paid generation produces an invalid result', () => {
  const raw = { ...result(), status: 'incomplete' };
  assert.equal(parseAnalysisUsage(raw).costMicros, 1164);
  assert.throws(() => parseAnalysisResult(raw, resultSchema));
  for (const value of [
    {}, { ...result(), model: 'other' }, { ...result(), usage: null },
    { ...result(), usage: { input_tokens: 1, output_tokens: 1 } },
    { ...result(), usage: { input_tokens: 1, output_tokens: 1, input_tokens_details: { cached_tokens: 2 } } },
  ]) {
    assert.throws(() => parseAnalysisUsage(value), { code: 'OPENAI_USAGE_INVALID' });
  }
});

test('invalid plans report the rejected field instead of a generic format error', () => {
  const raw = {
    ...result(),
    output: [{
      type: 'message', role: 'assistant', status: 'completed',
      content: [{ type: 'output_text', text: '{}' }],
    }],
  };
  assert.throws(() => parseAnalysisResult(raw, resultSchema), (error: unknown) =>
    error instanceof ApiError && error.code === 'OPENAI_RESULT_INVALID' && error.message.includes('summary:'));
});

test('exhausted output budget is explicit and still charged from reported usage', () => {
  const raw = { ...result(), status: 'incomplete', incomplete_details: { reason: 'max_output_tokens' } };
  assert.throws(() => parseAnalysisResult(raw, resultSchema), { code: 'OPENAI_OUTPUT_LIMIT' });
  assert.equal(parseAnalysisUsage(raw).costMicros, 1164);
});

test('zero-token structured output rejection is not reported as an exhausted token or dollar budget', () => {
  const raw = {
    ...result(), status: 'incomplete', incomplete_details: { reason: 'max_output_tokens' },
    usage: { input_tokens: 0, output_tokens: 0, input_tokens_details: { cached_tokens: 0 } },
    output: [],
  };
  assert.throws(() => parseAnalysisResult(raw, resultSchema), (error: unknown) =>
    error instanceof ApiError && error.code === 'OPENAI_SCHEMA_REJECTED' &&
    error.message.includes('nie naliczono tokenów') && !error.message.includes('USD'));
  assert.equal(parseAnalysisUsage(raw).costMicros, 0);
});
