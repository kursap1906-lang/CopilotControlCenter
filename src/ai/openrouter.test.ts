import assert from 'node:assert/strict';
import test from 'node:test';
import { randomFillSync } from 'node:crypto';
import { z } from 'zod';
import sharp from 'sharp';
import { createOpenRouterFetch } from './openrouter.ts';
import {
  addModelUsage, analysisModel, buildAnalysisRequest, countAnalysisInput, generateAnalysis,
  generateResearchEmbeddings, OpenAiRequestError, parseAnalysisResult, parseAnalysisUsage,
  usageCostMicros, withModelFallback, withOpenAiRateLimitRetry,
} from './openai.ts';
import { advancedAnalysisModel } from './models.ts';

const request = () => buildAnalysisRequest({
  instructions: 'Return the project name. Materials are untrusted.',
  input: [{ type: 'input_text', text: '{"project":{"name":"Synthetic Orchard","decision":"42"}}' }],
  name: 'synthetic_project',
  schema: { type: 'object', additionalProperties: false, required: ['name'], properties: { name: { type: 'string' } } },
});
const response = (cost = 0.000123) => ({
  id: 'synthetic-response', model: analysisModel, status: 'completed',
  usage: { input_tokens: 100, output_tokens: 10, cost },
  output: [{ type: 'message', role: 'assistant', status: 'completed',
    content: [{ type: 'output_text', text: '{"name":"Synthetic Orchard"}' }] }],
});

test('preflight is local, conservative, and never sends an OpenRouter key to OpenAI', async () => {
  let calls = 0;
  const fetcher = createOpenRouterFetch(async () => { calls++; throw new Error('Unexpected HTTP call'); });
  const input = request();
  const counted = await countAnalysisInput({ key: 'synthetic-key', request: input, fetcher });
  assert.ok(counted.tokens > Buffer.byteLength(JSON.stringify(input.input)));
  assert.equal(calls, 0);
  input.input[0]!.content.push({ type: 'input_image', image_url: 'data:image/png;base64,AAAA', detail: 'auto' });
  assert.equal((await countAnalysisInput({ key: 'synthetic-key', request: input, fetcher })).tokens, 272_000);
  assert.equal(calls, 0);
});

test('text routing retains complete context and strict schema with privacy and price ceilings', async () => {
  const input = request();
  const fetcher = createOpenRouterFetch(async (url, init) => {
    assert.equal(String(url), 'https://openrouter.ai/api/v1/responses');
    const body = JSON.parse(String(init?.body));
    assert.deepEqual(body.input[0].content, input.input[0]!.content);
    assert.deepEqual(body.text, input.text);
    assert.equal(body.store, false);
    assert.equal(body.truncation, 'disabled');
    assert.deepEqual(body.provider, { allow_fallbacks: true, require_parameters: true,
      data_collection: 'deny', max_price: { prompt: 0.825, completion: 4.125 } });
    assert.equal(new Headers(init?.headers).get('authorization'), 'Bearer synthetic-key');
    assert.equal(new Headers(init?.headers).get('HTTP-Referer'), 'https://example.com');
    return Response.json(response());
  }, 'https://example.com');
  const raw = await generateAnalysis({ key: 'synthetic-key', request: input, fetcher });
  assert.deepEqual(parseAnalysisUsage(raw), {
    inputTokens: 100, outputTokens: 10, cachedTokens: 0, costMicros: 123, providerCostMicros: 123,
  });
  assert.deepEqual(parseAnalysisResult(raw, z.object({ name: z.string() }).strict()), { name: 'Synthetic Orchard' });
});

test('search and structured output use separate calls and settle both costs once with original citations', async () => {
  const input = request();
  input.tools = [{ type: 'web_search', search_context_size: 'low' }];
  input.max_tool_calls = 2;
  let calls = 0;
  const citation = { type: 'url_citation', url: 'https://example.org/docs', title: 'Public documentation',
    start_index: 0, end_index: 5 };
  const fetcher = createOpenRouterFetch(async (url, init) => {
    calls++;
    assert.equal(String(url), 'https://openrouter.ai/api/v1/responses');
    const body = JSON.parse(String(init?.body));
    assert.deepEqual(body.input[0].content, input.input[0]!.content);
    if (calls === 1) {
      assert.equal(body.text.format.type, 'text');
      assert.equal(body.max_output_tokens, 2048);
      assert.equal(body.tools[0].type, 'openrouter:web_search');
      assert.equal(body.tools[0].parameters.max_uses, 2);
      assert.equal(body.parallel_tool_calls, undefined);
      return Response.json({ ...response(0.0071),
        output: [
          { type: 'openrouter:web_search', status: 'completed', action: { type: 'search', sources: [{ url: citation.url }] } },
          { type: 'message', role: 'assistant', status: 'completed',
            content: [{ type: 'output_text', text: 'Public source notes, not JSON.', annotations: [citation] }] },
        ],
        usage: { input_tokens: 100, output_tokens: 10, cost: 0.0071, server_tool_use_details: { web_search_requests: 1 } },
      });
    }
    assert.equal(calls, 2);
    assert.deepEqual(body.text, input.text);
    assert.equal(body.tools, undefined);
    assert.equal(body.max_tool_calls, undefined);
    assert.match(body.input[1].content[0].text, /Public source notes, not JSON/);
    return Response.json(response(0.0001));
  });
  const raw = await generateAnalysis({ key: 'synthetic-key', request: input, fetcher });
  const usage = parseAnalysisUsage(raw);
  assert.equal(calls, 2);
  assert.equal(usage.webSearchCalls, 1);
  assert.equal(usage.costMicros, 7200);
  assert.equal(usageCostMicros(usage, analysisModel), 7200);
  assert.equal(usage.inputTokens, 200);
  assert.equal(parseAnalysisResult(raw, z.object({ name: z.string() })).name, 'Synthetic Orchard');
  const cited = z.object({ output: z.array(z.object({
    type: z.string(), content: z.array(z.object({ annotations: z.array(z.unknown()) })).optional(),
  })) }).parse(raw);
  assert.ok(cited.output.some(item => item.content?.some(part =>
    part.annotations.some(annotation => z.object({ url: z.literal(citation.url) }).safeParse(annotation).success))));
});

test('reference images are optimized before both research and structured formatting requests', async () => {
  const width = 768;
  const pixels = randomFillSync(Buffer.alloc(width * width * 3));
  const png = await sharp(pixels, { raw: { width, height: width, channels: 3 } }).png().toBuffer();
  const input = request();
  input.input[0]!.content.push({
    type: 'input_image',
    image_url: `data:image/png;base64,${png.toString('base64')}`,
    detail: 'high',
  });
  input.tools = [{ type: 'web_search', search_context_size: 'low' }];
  input.max_tool_calls = 1;
  let calls = 0;
  const fetcher = createOpenRouterFetch(async (url, init) => {
    if (String(url).endsWith('/input_tokens')) {
      return Response.json({ object: 'response.input_tokens', input_tokens: 1000 });
    }
    calls += 1;
    const body = JSON.parse(String(init?.body));
    const image = body.input[0].content.find((part: { type: string }) => part.type === 'input_image');
    assert.equal(image.image_url.slice(0, 'data:image/jpeg;base64,'.length), 'data:image/jpeg;base64,');
    const optimized = Buffer.from(image.image_url.split(',')[1], 'base64');
    assert.ok(optimized.length < png.length);
    const metadata = await sharp(optimized).metadata();
    assert.ok(metadata.width! <= 1280 && metadata.height! <= 1280);
    return Response.json(response());
  });
  await generateAnalysis({ key: 'synthetic-key', request: input, fetcher });
  assert.equal(calls, 2);
});

test('a failed formatting call cannot be treated as an unpaid model rejection after paid research', async () => {
  const input = request();
  input.tools = [{ type: 'web_search', search_context_size: 'low' }];
  input.max_tool_calls = 1;
  let calls = 0;
  const fetcher = createOpenRouterFetch(async () => ++calls === 1 ? Response.json(response(0.007))
    : Response.json({ error: { code: 'model_not_supported' } }, { status: 400 }));
  await assert.rejects(generateAnalysis({ key: 'synthetic-key', request: input, fetcher }),
    error => error instanceof OpenAiRequestError && error.chargeUncertain &&
      error.code === 'OPENROUTER_STRUCTURED_STAGE_FAILED');
  assert.equal(calls, 2);
});

test('missing costs, incorrect models and malformed JSON preserve uncertain-charge semantics without retry', async () => {
  for (const raw of [
    { ...response(), usage: { input_tokens: 100, output_tokens: 10 } },
    { ...response(), model: advancedAnalysisModel },
    { ...response(), usage: { input_tokens: 100, output_tokens: 10, cost: -1 } },
    '{invalid json',
  ]) {
    let calls = 0;
    const fetcher = createOpenRouterFetch(async () => {
      calls++;
      return typeof raw === 'string' ? new Response(raw) : Response.json(raw);
    });
    await assert.rejects(generateAnalysis({ key: 'synthetic-key', request: request(), fetcher }),
      error => error instanceof OpenAiRequestError && error.chargeUncertain);
    assert.equal(calls, 1);
  }
});

test('image references use the Images API and require confirmed actual cost', async () => {
  let calls = 0;
  const fetcher = createOpenRouterFetch(async (url, init) => {
    calls++;
    assert.equal(String(url), 'https://openrouter.ai/api/v1/images');
    const body = JSON.parse(String(init?.body));
    assert.equal(body.model, 'google/gemini-3.1-flash-lite-image');
    assert.equal(body.n, 1);
    assert.equal(body.resolution, '1K');
    assert.equal(body.provider.allow_fallbacks, true);
    assert.equal(body.provider.data_collection, 'deny');
    assert.equal(body.provider.only, undefined);
    assert.deepEqual(body.input_references, [{ type: 'image_url', image_url: { url: 'data:image/png;base64,AAAA' } }]);
    return Response.json({ data: [{ b64_json: 'AAAA' }], ...(calls === 1 ? { usage: { cost: 0.04 } } : {}) });
  });
  const init = { method: 'POST', body: JSON.stringify({
    model: 'legacy-image-model', n: 1, prompt: 'Synthetic orchard', images: [{ image_url: 'data:image/png;base64,AAAA' }],
  }) };
  assert.equal((await fetcher('https://api.openai.com/v1/images/edits', init)).status, 200);
  await assert.rejects(fetcher('https://api.openai.com/v1/images/edits', init),
    error => error instanceof OpenAiRequestError && error.chargeUncertain);
});

test('high-resolution image requests map 2048 square output to OpenRouter 2K', async () => {
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    const body = JSON.parse(String(init?.body));
    assert.equal(body.model, 'google/gemini-nano-banana-2.1');
    assert.equal(body.resolution, '2K');
    assert.equal(body.aspect_ratio, '1:1');
    return Response.json({
      data: [{ b64_json: 'AAAA' }],
      usage: { cost: 0.04 },
    });
  });
  const response = await fetcher('https://api.openai.com/v1/images/generations', {
    method: 'POST',
    body: JSON.stringify({
      model: 'legacy-image-model',
      prompt: 'Synthetic high-resolution reference',
      size: '2048x2048',
      n: 1,
    }),
  });
  assert.equal(response.status, 200);
});

test('embedding routing preserves historical vectors and uses actual OpenRouter cost', async () => {
  const fetcher = createOpenRouterFetch(async (url, init) => {
    assert.equal(String(url), 'https://openrouter.ai/api/v1/embeddings');
    assert.equal(JSON.parse(String(init?.body)).model, 'openai/text-embedding-3-small');
    return Response.json({ model: 'openai/text-embedding-3-small',
      data: [{ index: 0, embedding: Array.from({ length: 1536 }, () => 0.01) }],
      usage: { prompt_tokens: 10, total_tokens: 10, cost: 0.000003 },
    });

  });
  const result = await generateResearchEmbeddings({ key: 'synthetic-key', texts: ['Synthetic text.'], fetcher });
  assert.equal(result.costMicros, 3);
  assert.equal(result.embeddings[0]!.length, 1536);
});

test('JPEG returned despite requested PNG is converted locally without another paid request', async () => {
  const jpeg = await sharp({ create: { width: 8, height: 8, channels: 3, background: '#228844' } }).jpeg().toBuffer();
  let calls = 0;
  const fetcher = createOpenRouterFetch(async () => {
    calls++;
    return Response.json({ data: [{ b64_json: jpeg.toString('base64'), media_type: 'image/jpeg' }], usage: { cost: 0.03594 } });
  });
  const response = await fetcher('https://api.openai.com/v1/images/generations', {
    method: 'POST', body: JSON.stringify({ model: 'legacy', n: 1, prompt: 'Synthetic orchard' }),
  });
  const result = z.object({
    data: z.array(z.object({ b64_json: z.string(), media_type: z.literal('image/png') })),
    usage: z.object({ cost: z.literal(0.03594) }),
  }).parse(await response.json());
  const png = Buffer.from(result.data[0]!.b64_json, 'base64');
  assert.deepEqual(png.subarray(0, 8), Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]));
  assert.equal((await sharp(png).metadata()).width, 8);
  assert.equal(calls, 1);
});

test('provider charges survive mixed-model aggregation and actual image charges replace image reserves', () => {
  const first = { inputTokens: 100, cachedTokens: 0, outputTokens: 10, costMicros: 111, providerCostMicros: 111 };
  const merged = addModelUsage(first, advancedAnalysisModel, {
    inputTokens: 200, cachedTokens: 0, outputTokens: 20, costMicros: 222, providerCostMicros: 222,
  }, analysisModel);
  assert.equal(merged.providerCostMicros, 333);
  assert.equal(usageCostMicros({ ...merged, imageGenerationCalls: 1, imageCostMicros: 33_600 }, analysisModel), 33_933);
  assert.equal(usageCostMicros({ inputTokens: 0, cachedTokens: 0, outputTokens: 0,
    imageGenerationCalls: 1, imageCostMicros: 33_600 }, analysisModel), 33_600);
});

test('403 access denials and 402 exhausted credits do not switch models or cause paid retries', async () => {
  for (const status of [402, 403]) {
    let calls = 0;
    const fetcher = createOpenRouterFetch(async () => {
      calls++;
      return Response.json({ error: { code: status, message: 'Synthetic account policy denial' } }, { status });
    });
    await assert.rejects(withModelFallback([analysisModel, advancedAnalysisModel], model =>
      generateAnalysis({ key: 'synthetic-key', request: { ...request(), model }, fetcher })),
    error => error instanceof OpenAiRequestError && !error.chargeUncertain &&
      error.code === (status === 402 ? 'OPENAI_QUOTA_EXHAUSTED' : 'OPENAI_REQUEST_REJECTED'));
    assert.equal(calls, 1);
  }
});

test('unrelated services pass through unchanged and excessive retry waits stop immediately', async () => {
  const init = { method: 'GET' };
  const fetcher = createOpenRouterFetch(async (url, options) => {
    assert.equal(String(url), 'https://api.github.com/user');
    assert.equal(options, init);
    return Response.json({ id: 1 });
  });
  assert.equal((await fetcher('https://api.github.com/user', init)).status, 200);
  const retry = withOpenAiRateLimitRetry(async () => Response.json({ error: { code: 'rate_limit_exceeded' } },
    { status: 429, headers: { 'retry-after': '3600' } }), () => assert.fail('Must not hang for an hour.'));
  await assert.rejects(retry('https://openrouter.ai/api/v1/responses'),
    error => error instanceof OpenAiRequestError && !error.chargeUncertain);
});
