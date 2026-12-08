import assert from 'node:assert/strict';
import test from 'node:test';
import { z } from 'zod';
import { createOpenRouterFetch } from './openrouter.ts';
import { analysisModel, buildAnalysisRequest, generateAnalysis, parseAnalysisResult, parseAnalysisUsage } from './openai.ts';
import { economyAnalysisModel } from './models.ts';
import { runWithAiRecovery, type RecoveryContext, type RecoveryProgress } from './recovery.ts';
import { withOpenRouterRecovery } from './recovery-transport.ts';

function fixture(balance = 2_000_000) {
  const holds: { model: string; micros: number; reason: string }[] = [];
  const charges: typeof holds = [];
  const progress: RecoveryProgress[] = [];
  const context: RecoveryContext = {
    availableMicros: () => balance,
    holdUncertain: async details => { assert.ok(details.micros <= balance); holds.push(details); balance -= details.micros; },
    recordCharge: async details => { assert.ok(details.micros <= balance); charges.push(details); balance -= details.micros; },
    progress: async details => { progress.push(details); },
  };
  const request = buildAnalysisRequest({
    name: 'recovery_fixture', instructions: 'Return the project name.',
    input: [{ type: 'input_text', text: 'Complete synthetic project context, decision 42.' }],
    schema: { type: 'object', additionalProperties: false, required: ['name'], properties: { name: { type: 'string' } } },
  });
  request.outputTokenLimit = 100;
  return { context, request, holds, charges, progress, balance: () => balance };
}

function answer(model: string, text = '{"name":"Orchard"}') {
  return Response.json({
    id: 'synthetic-response', model, status: 'completed',
    usage: { input_tokens: 100, output_tokens: 10, cost: 0.000123 },
    output: [{ type: 'message', role: 'assistant', status: 'completed',
      content: [{ type: 'output_text', text }] }],
  });
}

test('network failure retains a bounded hold and switches model without losing context or real model attribution', async () => {
  const f = fixture();
  const bodies: Record<string, unknown>[] = [];
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    const body = JSON.parse(String(init?.body));
    bodies.push(body);
    if (bodies.length === 1) throw new TypeError('Synthetic network loss');
    return answer(body.model);
  });
  const raw = await runWithAiRecovery(f.context, () => generateAnalysis({ key: 'synthetic', request: f.request, fetcher }));
  assert.equal(bodies.length, 2);
  assert.equal(bodies[0]!.model, analysisModel);
  assert.equal(bodies[1]!.model, economyAnalysisModel);
  assert.deepEqual(bodies[0]!.input, bodies[1]!.input);
  assert.deepEqual(bodies[0]!.text, bodies[1]!.text);
  assert.equal(f.holds.length, 1);
  assert.ok(f.holds[0]!.micros > 0);
  assert.equal(f.charges.length, 0);
  assert.equal(parseAnalysisUsage(raw).costMicros, 123);
  assert.equal(parseAnalysisUsage(raw).models?.[0]?.model, economyAnalysisModel);
  assert.deepEqual(parseAnalysisResult(raw, z.object({ name: z.string() })), { name: 'Orchard' });
  assert.deepEqual(f.progress.map(event => event.state), ['switching', 'working']);
});

test('429 switches for free; billing, authorization and permission failures never switch', async () => {
  for (const status of [429, 402, 401, 403]) {
    const f = fixture();
    let calls = 0;
    const fetcher = createOpenRouterFetch(async (_url, init) => {
      if (++calls === 1) return Response.json({ error: { code: 'synthetic' } }, { status });
      return answer(JSON.parse(String(init?.body)).model);
    });
    const run = () => runWithAiRecovery(f.context, () => generateAnalysis({ key: 'synthetic', request: f.request, fetcher }));
    if (status === 429) { await run(); assert.equal(calls, 2); }
    else { await assert.rejects(run()); assert.equal(calls, 1); }
    assert.equal(f.holds.length, 0);
    assert.equal(f.charges.length, 0);
  }
});

test('a malformed paid result is charged exactly once before switching and never added to the successful response twice', async () => {
  const f = fixture();
  let calls = 0;
  const fetcher = createOpenRouterFetch(async (_url, init) =>
    answer(JSON.parse(String(init?.body)).model, ++calls === 1 ? '{"wrong":"schema"}' : '{"name":"Orchard"}'));
  const raw = await runWithAiRecovery(f.context, () => generateAnalysis({ key: 'synthetic', request: f.request, fetcher }));
  assert.equal(calls, 2);
  assert.equal(f.holds.length, 0);
  assert.equal(f.charges.length, 1);
  assert.equal(f.charges[0]!.micros, 123);
  assert.equal(parseAnalysisUsage(raw).costMicros, 123);
  assert.equal(f.progress[0]?.resultDiagnosticKind, 'schema');
  assert.equal(f.progress[0]?.resultDiagnosticKeyword, 'required');
  assert.equal(f.progress[0]?.resultDiagnosticSchemaPath, '#/required');
});

test('invalid JSON diagnostics never contain model output', async () => {
  const f = fixture();
  let calls = 0;
  const fetcher = createOpenRouterFetch(async (_url, init) =>
    answer(JSON.parse(String(init?.body)).model, ++calls === 1 ? 'sensitive non-JSON content' : '{"name":"Orchard"}'));
  await runWithAiRecovery(f.context, () => generateAnalysis({ key: 'synthetic', request: f.request, fetcher }));
  assert.equal(f.progress[0]?.resultDiagnosticKind, 'json');
  assert.ok(!JSON.stringify(f.progress).includes('sensitive'));
});

test('output-limited responses reach the workflow without switching or double charging', async () => {
  const f = fixture();
  let calls = 0;
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    calls++;
    return Response.json({
      id: 'synthetic-incomplete',
      model: JSON.parse(String(init?.body)).model,
      status: 'incomplete',
      incomplete_details: { reason: 'max_output_tokens' },
      usage: { input_tokens: 100, output_tokens: 100, cost: 0.000123 },
      output: [],
    });
  });
  const raw = await runWithAiRecovery(f.context, () =>
    generateAnalysis({ key: 'synthetic', request: f.request, fetcher }));
  assert.equal(calls, 1);
  assert.equal(f.charges.length, 0);
  assert.equal(f.holds.length, 0);
  assert.equal(parseAnalysisUsage(raw).costMicros, 123);
  assert.throws(() => parseAnalysisResult(raw, z.object({ name: z.string() })), {
    code: 'OPENAI_OUTPUT_LIMIT',
  });
});

test('zero-token schema rejection still switches models', async () => {
  const f = fixture();
  let calls = 0;
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    const model = JSON.parse(String(init?.body)).model;
    if (++calls > 1) return answer(model);
    return Response.json({
      id: 'synthetic-rejected', model, status: 'incomplete',
      incomplete_details: { reason: 'max_output_tokens' },
      usage: { input_tokens: 0, output_tokens: 0, cost: 0 },
      output: [],
    });
  });
  const raw = await runWithAiRecovery(f.context, () =>
    generateAnalysis({ key: 'synthetic', request: f.request, fetcher }));
  assert.equal(calls, 2);
  assert.equal(f.charges.length, 1);
  assert.equal(f.charges[0]!.micros, 0);
  assert.equal(parseAnalysisUsage(raw).costMicros, 123);
});

test('one full model pass stops with resumable state and never repeats a model', async () => {
  const f = fixture();
  const models: string[] = [];
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    models.push(JSON.parse(String(init?.body)).model);
    return Response.json({ error: { code: 'rate_limit' } }, { status: 429 });
  });
  await assert.rejects(runWithAiRecovery(f.context, () =>
    generateAnalysis({ key: 'synthetic', request: f.request, fetcher })), { code: 'AI_RECOVERY_EXHAUSTED' });
  assert.equal(models.length, 4);
  assert.equal(new Set(models).size, models.length);
  assert.equal(f.progress.at(-1)?.state, 'awaiting_resume');
  assert.equal(f.holds.length, 0);
});

test('exhausted invalid responses explain the confirmed costs and retain safe diagnostics', async () => {
  const f = fixture();
  const fetcher = createOpenRouterFetch(async (_url, init) =>
    answer(JSON.parse(String(init?.body)).model, '{"wrong":"private content"}'));
  await assert.rejects(
    runWithAiRecovery(f.context, () => generateAnalysis({ key: 'synthetic', request: f.request, fetcher })),
    error => error instanceof Error && 'code' in error &&
      error.code === 'AI_RECOVERY_EXHAUSTED' &&
      error.message.includes('Potwierdzone koszty rozliczono') &&
      error.message.includes('Ponowienie może naliczyć kolejne koszty') &&
      !error.message.includes('private content'),
  );
  assert.equal(f.charges.length, 4);
  assert.equal(f.holds.length, 0);
  assert.equal(f.progress.at(-1)?.resultDiagnosticKind, 'schema');
  assert.equal(f.progress.at(-1)?.resultDiagnosticSchemaPath, '#/required');
});

test('model access rejections exhaust recovery with safe provider diagnostics, not a token error', async () => {
  const f = fixture();
  const fetcher = createOpenRouterFetch(async () => Response.json({
    error: {
      code: 'model_not_found',
      param: 'model',
      type: 'invalid_request_error',
      message: 'Sensitive provider response',
    },
  }, { status: 400 }));
  await assert.rejects(
    runWithAiRecovery(f.context, () => generateAnalysis({ key: 'synthetic', request: f.request, fetcher })),
    error => error instanceof Error && 'code' in error &&
      error.code === 'AI_RECOVERY_EXHAUSTED' &&
      error.message.includes('To nie jest brak tokenów aplikacji') &&
      error.message.includes('HTTP 400') &&
      error.message.includes('model_not_found') &&
      error.message.includes('parametr model') &&
      !error.message.includes('Sensitive provider response'),
  );
  assert.equal(f.progress.at(-1)?.state, 'awaiting_resume');
  assert.equal(f.progress.at(-1)?.httpStatus, 400);
  assert.equal(f.progress.at(-1)?.providerCode, 'model_not_found');
  assert.equal(f.progress.at(-1)?.providerParam, 'model');
  assert.equal(f.holds.length, 0);
  assert.equal(f.charges.length, 0);
});

test('insufficient approved tokens never call a paid endpoint', async () => {
  const f = fixture(0);
  const fetcher = createOpenRouterFetch(async () => { assert.fail('No paid request is authorized'); });
  await assert.rejects(runWithAiRecovery(f.context, () =>
    generateAnalysis({ key: 'synthetic', request: f.request, fetcher })), { code: 'AI_RECOVERY_TOKENS_REQUIRED' });
  assert.deepEqual(f.progress, [], 'Lack of tokens is not a provider failure or a reason to show model switching.');
});

test('long structured research gets more time and reports timeout separately from connection loss', async () => {
  const originalTimeout = AbortSignal.timeout;
  const delays: number[] = [];
  AbortSignal.timeout = milliseconds => {
    delays.push(milliseconds);
    return new AbortController().signal;
  };
  try {
    const context: RecoveryContext = {
      availableMicros: () => Number.MAX_SAFE_INTEGER,
      holdUncertain: async () => {},
      recordCharge: async () => {},
      progress: async () => {},
    };
    const fetcher = withOpenRouterRecovery(async () =>
      Response.json({ error: { code: 'synthetic' } }, { status: 401 }));
    const request = {
      model: analysisModel,
      input: [{ role: 'user', content: [{ type: 'input_text', text: 'Synthetic research request.' }] }],
      max_output_tokens: 32_768,
      tools: [{ type: 'web_search' }],
      max_tool_calls: 5,
    };
    const run = (body: Record<string, unknown>) => runWithAiRecovery(context, () =>
      fetcher('https://api.openai.com/v1/responses', { method: 'POST', body: JSON.stringify(body) }));
    await assert.rejects(run(request), { code: 'OPENAI_AUTHENTICATION_FAILED' });
    await assert.rejects(run({ ...request, tools: undefined, max_output_tokens: 100 }), {
      code: 'OPENAI_AUTHENTICATION_FAILED',
    });
    assert.deepEqual(delays, [900_000, 180_000]);

    const timeoutContext: RecoveryContext = {
      ...context,
      progress: async details => { timeoutProgress.push(details); },
    };
    const timeoutProgress: RecoveryProgress[] = [];
    const timeoutFetcher = withOpenRouterRecovery(async () => {
      throw new DOMException('Synthetic timeout', 'TimeoutError');
    });
    await assert.rejects(runWithAiRecovery(timeoutContext, () => timeoutFetcher(
      'https://api.openai.com/v1/responses', { method: 'POST', body: JSON.stringify(request) },
    )), error => error instanceof Error &&
      error.message.includes('Analiza przekroczyła limit czasu odpowiedzi'));
    assert.equal(timeoutProgress.at(-1)?.reason, 'OPENROUTER_TIMEOUT');
  } finally {
    AbortSignal.timeout = originalTimeout;
  }
});

test('choosing an affordable model before the first attempt stays in the background', async () => {
  const f = fixture(2000);
  f.request.outputTokenLimit = 500;
  const models: string[] = [];
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    const model = JSON.parse(String(init?.body)).model;
    models.push(model);
    return answer(model);
  });
  await runWithAiRecovery(f.context, () => generateAnalysis({ key: 'synthetic', request: f.request, fetcher }));
  assert.deepEqual(models, [economyAnalysisModel]);
  assert.deepEqual(f.progress, [], 'Normal routing must not open the error-recovery window.');
});

test('an uncertain attempt cannot spend beyond the remaining pool or refund its hold to fund another attempt', async () => {
  const f = fixture(3000);
  let calls = 0;
  const fetcher = createOpenRouterFetch(async () => { calls++; throw new TypeError('Synthetic network loss'); });
  await assert.rejects(runWithAiRecovery(f.context, () =>
    generateAnalysis({ key: 'synthetic', request: f.request, fetcher })), { code: 'AI_RECOVERY_EXHAUSTED' });
  assert.ok(calls > 0 && calls <= 2);
  assert.equal(f.holds.length, calls);
  assert.ok(f.balance() >= 0);
});

test('a durable-reservation failure stops recovery before another paid request', async () => {
  const f = fixture();
  f.context.holdUncertain = async () => { throw new Error('Synthetic database failure'); };
  let calls = 0;
  const fetcher = createOpenRouterFetch(async () => { calls++; throw new TypeError('Synthetic network loss'); });
  await assert.rejects(runWithAiRecovery(f.context, () =>
    generateAnalysis({ key: 'synthetic', request: f.request, fetcher })), /Synthetic database failure/);
  assert.equal(calls, 1);
});

test('embeddings never change vector family after a failure', async () => {
  const f = fixture();
  const models: string[] = [];
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    models.push(JSON.parse(String(init?.body)).model);
    throw new TypeError('Synthetic embedding failure');
  });
  await assert.rejects(runWithAiRecovery(f.context, () => fetcher('https://api.openai.com/v1/embeddings', {
    method: 'POST', body: JSON.stringify({ model: 'text-embedding-3-small', input: ['Synthetic text'] }),
  })), { code: 'AI_RECOVERY_EXHAUSTED' });
  assert.deepEqual(models, ['openai/text-embedding-3-small']);
});

test('exhausted provider credits after paid research preserve a hold without starting research on another model', async () => {
  const f = fixture();
  f.request.tools = [{ type: 'web_search', search_context_size: 'low' }];
  f.request.max_tool_calls = 1;
  let calls = 0;
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    if (++calls === 1) return answer(JSON.parse(String(init?.body)).model);
    return Response.json({ error: { code: 'insufficient_quota' } }, { status: 402 });
  });
  await assert.rejects(runWithAiRecovery(f.context, () =>
    generateAnalysis({ key: 'synthetic', request: f.request, fetcher })), {
    code: 'OPENAI_QUOTA_EXHAUSTED', chargeUncertain: false,
  });
  assert.equal(calls, 2);
  assert.equal(f.holds.length, 1);
});

test('image recovery selects only compatible image models and keeps every source reference', async () => {
  const f = fixture();
  const bodies: Record<string, unknown>[] = [];
  const fetcher = createOpenRouterFetch(async (url, init) => {
    assert.equal(String(url), 'https://openrouter.ai/api/v1/images');
    const body = JSON.parse(String(init?.body));
    bodies.push(body);
    if (bodies.length === 1) throw new TypeError('Synthetic image connection loss');
    return Response.json({ data: [{ b64_json: 'c3ludGhldGljLWltYWdl' }], usage: { cost: 0.01 } });
  });
  const response = await runWithAiRecovery(f.context, () => fetcher('https://api.openai.com/v1/images/edits', {
    method: 'POST', body: JSON.stringify({ model: 'legacy-image', n: 1, prompt: 'Synthetic image.',
      images: [{ image_url: 'data:image/png;base64,c3ludGhldGlj' }] }),
  }));
  assert.equal(response.status, 200);
  assert.deepEqual(bodies.map(body => body.model), ['google/gemini-3.1-flash-lite-image', 'google/gemini-nano-banana-2.1']);
  assert.deepEqual(bodies[0]!.input_references, bodies[1]!.input_references);
  assert.equal(f.holds.length, 1);
  assert.equal(f.holds[0]!.micros, 100000);
});

test('image recovery retries a 402 up to four times with compatible models and adjusted prompts', async () => {
  const f = fixture();
  const bodies: Record<string, unknown>[] = [];
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    const body = JSON.parse(String(init?.body));
    bodies.push(body);
    if (bodies.length < 4) return Response.json({ error: { code: 'insufficient_quota' } }, { status: 402 });
    return Response.json({ data: [{ b64_json: 'c3ludGhldGljLWltYWdl' }], usage: { cost: 0.01 } });
  });
  const response = await runWithAiRecovery(f.context, () => fetcher('https://api.openai.com/v1/images/generations', {
    method: 'POST', body: JSON.stringify({ model: 'legacy-image', n: 1, prompt: 'Synthetic concept art.' }),
  }));
  assert.equal(response.status, 200);
  assert.deepEqual(bodies.map(body => body.model), [
    'google/gemini-3.1-flash-lite-image',
    'google/gemini-nano-banana-2.1',
    'google/gemini-3.1-flash-lite-image',
    'google/gemini-nano-banana-2.1',
  ]);
  assert.equal(bodies[0]!.prompt, 'Synthetic concept art.');
  assert.match(String(bodies[1]!.prompt), /^Synthetic concept art\.\nFallback attempt 1:/u);
  assert.match(String(bodies[2]!.prompt), /^Synthetic concept art\.\nFallback attempt 2:/u);
  assert.match(String(bodies[3]!.prompt), /^Synthetic concept art\.\nFallback attempt 3:/u);
  assert.equal(f.holds.length, 0);
  assert.equal(f.charges.length, 0);
  assert.deepEqual(f.progress.map(event => event.state), [
    'switching',
    'switching',
    'switching',
    'working',
  ]);
});

test('image recovery pauses after four billing rejections, preserving resumable progress', async () => {
  const f = fixture();
  const models: string[] = [];
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    models.push(JSON.parse(String(init?.body)).model);
    return Response.json({ error: { code: 'insufficient_quota' } }, { status: 402 });
  });
  await assert.rejects(runWithAiRecovery(f.context, () => fetcher('https://api.openai.com/v1/images/generations', {
    method: 'POST', body: JSON.stringify({ model: 'legacy-image', n: 1, prompt: 'Synthetic concept art.' }),
  })), error => error instanceof Error && error.message.includes('HTTP 402') &&
    error.message.includes('wznów brakujący concept art'));
  assert.deepEqual(models, [
    'google/gemini-3.1-flash-lite-image',
    'google/gemini-nano-banana-2.1',
    'google/gemini-3.1-flash-lite-image',
    'google/gemini-nano-banana-2.1',
  ]);
  assert.equal(f.holds.length, 0);
  assert.equal(f.charges.length, 0);
  assert.equal(f.progress.at(-1)?.state, 'awaiting_resume');
});

test('image recovery uses the attempt count saved in the project settings', async () => {
  const f = fixture();
  f.context.imageRetryAttempts = 2;
  const bodies: Record<string, unknown>[] = [];
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    const body = JSON.parse(String(init?.body));
    bodies.push(body);
    if (bodies.length === 1) return Response.json({ error: { code: 'insufficient_quota' } }, { status: 402 });
    return Response.json({ data: [{ b64_json: 'c3ludGhldGljLWltYWdl' }], usage: { cost: 0.01 } });
  });
  const response = await runWithAiRecovery(f.context, () => fetcher('https://api.openai.com/v1/images/generations', {
    method: 'POST', body: JSON.stringify({ model: 'legacy-image', n: 1, prompt: 'Synthetic concept art.' }),
  }));
  assert.equal(response.status, 200);
  assert.equal(bodies.length, 2);
  assert.deepEqual(bodies.map(body => body.model), [
    'google/gemini-3.1-flash-lite-image',
    'google/gemini-nano-banana-2.1',
  ]);
});

test('high-resolution image recovery never selects the 1K-only model', async () => {
  const f = fixture();
  const bodies: Record<string, unknown>[] = [];
  const fetcher = createOpenRouterFetch(async (_url, init) => {
    const body = JSON.parse(String(init?.body));
    bodies.push(body);
    if (bodies.length === 1) return Response.json({ error: { code: 'insufficient_quota' } }, { status: 402 });
    return Response.json({ data: [{ b64_json: 'c3ludGhldGljLWltYWdl' }], usage: { cost: 0.01 } });
  });
  const response = await runWithAiRecovery(f.context, () => fetcher('https://api.openai.com/v1/images/generations', {
    method: 'POST', body: JSON.stringify({ model: 'legacy-image', n: 1, prompt: 'Synthetic image.', size: '2048x2048' }),
  }));
  assert.equal(response.status, 200);
  assert.deepEqual(bodies.map(body => [body.model, body.resolution]), [
    ['google/gemini-nano-banana-2.1', '2K'],
    ['google/gemini-nano-banana-2.1', '2K'],
  ]);
});

test('caller cancellation preserves the in-flight reservation and never starts another model', async () => {
  const f = fixture();
  const controller = new AbortController();
  let calls = 0;
  const fetcher = createOpenRouterFetch(async () => {
    calls++;
    controller.abort();
    throw new DOMException('Synthetic cancellation', 'AbortError');
  });
  await assert.rejects(runWithAiRecovery(f.context, () =>
    generateAnalysis({ key: 'synthetic', request: f.request, fetcher, signal: controller.signal })), {
    code: 'AI_REQUEST_CANCELLED', chargeUncertain: false,
  });
  assert.equal(calls, 1);
  assert.equal(f.holds.length, 1);
});
