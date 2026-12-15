import assert from 'node:assert/strict';
import test, { afterEach } from 'node:test';
import { resetUnavailableModels } from '../../src/ai/model-router.ts';
import {
  resetOpenRouterTaskCatalogCache, selectTaskRunModel,
} from './task-run-models.ts';

afterEach(() => {
  resetOpenRouterTaskCatalogCache();
  resetUnavailableModels();
});

function model(id: string, options: { tools?: boolean } = {}) {
  return {
    id,
    name: id,
    context_length: 1_048_576,
    architecture: { input_modalities: ['text'], output_modalities: ['text'] },
    pricing: { prompt: '0.000000825', completion: '0.000004125' },
    supported_parameters: options.tools === false ? [] : ['tools', 'tool_choice'],
    endpoints: ['/api/v1/chat/completions'],
  };
}

test('SDK routing validates the selected model, tool support, context and live prices', async () => {
  let requests = 0;
  const fetcher: typeof fetch = async (input, init) => {
    requests += 1;
    assert.equal(String(input), 'https://openrouter.ai/api/v1/models');
    assert.equal(init?.redirect, 'error');
    assert.equal(new Headers(init?.headers).get('authorization'), null);
    return Response.json({ data: [model('google/gemini-3.8-flash')] });
  };
  const first = await selectTaskRunModel('repair', 1, { fetcher });
  const second = await selectTaskRunModel('repair', 2, { fetcher });
  assert.equal(first.model.id, 'google/gemini-3.8-flash');
  assert.equal(first.model.tier, 'standard');
  assert.equal(first.model.inputPricePerToken, '0.000000825');
  assert.equal(first.model.outputPricePerToken, '0.000004125');
  assert.equal(first.model.contextLength, 1_048_576);
  assert.equal(second.model.id, first.model.id);
  assert.equal(requests, 1);
});

test('SDK model fallback occurs before execution when a catalog candidate lacks tool support', async () => {
  const route = await selectTaskRunModel('repair', 5, {
    fetcher: async () => Response.json({
      data: [
        model('anthropic/claude-sonnet-5.5', { tools: false }),
        model('google/gemini-4-argon'),
      ],
    }),
  });
  assert.equal(route.model.id, 'google/gemini-4-argon');
  assert.match(route.reason, /katalogu|narzędzi/);
});

test('SDK routing fails explicitly when the current catalog is unavailable or no candidate is compatible', async () => {
  await assert.rejects(selectTaskRunModel('repair', 1, {
    fetcher: async () => new Response('', { status: 503 }),
  }), /SDK_OPENROUTER_CATALOG_UNAVAILABLE/);
  resetOpenRouterTaskCatalogCache();
  await assert.rejects(selectTaskRunModel('repair', 1, {
    fetcher: async () => Response.json({ data: [model('google/gemini-3.8-flash', { tools: false })] }),
  }), /SDK_OPENROUTER_MODELS_UNAVAILABLE/);
});
