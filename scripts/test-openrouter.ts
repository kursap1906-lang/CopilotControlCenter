import { readFile, writeFile } from 'node:fs/promises';
import { parseArgs } from 'node:util';
import dotenv from 'dotenv';
import { z } from 'zod';
import { createOpenRouterFetch, openRouterCostMicros } from '../src/ai/openrouter.ts';
import {
  buildAnalysisRequest, countAnalysisInput, generateAnalysis, generateResearchEmbeddings,
  parseAnalysisResult, parseAnalysisUsage,
} from '../src/ai/openai.ts';
import { analysisModel, modelForTier, type ModelTier } from '../src/ai/models.ts';
import { generateProjectArtwork } from '../src/ai/project-brief.ts';

const { values } = parseArgs({ options: {
  'env-file': { type: 'string' },
  images: { type: 'boolean', default: false },
  search: { type: 'boolean', default: false },
  embeddings: { type: 'boolean', default: false },
  tier: { type: 'string', default: 'standard' },
  report: { type: 'string' },
  'confirm-paid-synthetic-only': { type: 'boolean', default: false },
} });
if (!values['confirm-paid-synthetic-only']) throw new Error('Explicit paid synthetic-only confirmation is required.');
const tier: ModelTier = z.enum(['economy', 'standard', 'advanced', 'premium']).parse(values.tier);
const environment = values['env-file'] ? dotenv.parse(await readFile(values['env-file'])) : process.env;
const key = environment.OPENROUTER_API_KEY?.trim();
if (!key) throw new Error('OPENROUTER_API_KEY is missing. Never pass it as a command argument.');
const fetcher = createOpenRouterFetch(fetch, environment.APP_ORIGIN);
const schema = z.object({ answer: z.literal(42), projectName: z.literal('Synthetic Orchard') }).strict();
const request = buildAnalysisRequest({
  name: 'openrouter_synthetic_smoke',
  instructions: 'Use only the supplied synthetic context. Return the required JSON. Never call other tools.',
  input: [{ type: 'input_text', text: JSON.stringify({
    project: { name: 'Synthetic Orchard', decisions: ['The verification number is 42.'] },
    question: 'Return the project name and the verification number.',
  }) }],
  schema: z.toJSONSchema(schema),
});
request.model = modelForTier(tier);
request.outputTokenLimit = 1024;
request.reasoning = { effort: 'low' };
const counted = await countAnalysisInput({ key, request, fetcher, costLimitMicros: 50_000 });
const raw = await generateAnalysis({ key, request, fetcher });
const usage = parseAnalysisUsage(raw, request.model);
parseAnalysisResult(raw, schema, request.model);
let total = usage.costMicros;
console.log(JSON.stringify({ operation: 'structured-text', model: request.model, ...usage, estimatedInputTokens: counted.tokens }));
if (values.search) {
  const searchRequest = buildAnalysisRequest({
    name: 'openrouter_synthetic_search',
    instructions: 'Search for the official OpenRouter documentation. Return its URL in the required JSON and cite the source.',
    input: [{ type: 'input_text', text: 'Find the official OpenRouter Responses API documentation.' }],
    schema: { type: 'object', additionalProperties: false, required: ['url'], properties: { url: { type: 'string' } } },
  });
  searchRequest.model = analysisModel;
  searchRequest.tools = [{ type: 'web_search', search_context_size: 'low' }];
  searchRequest.max_tool_calls = 1;
  searchRequest.outputTokenLimit = 1024;
  const searched = await generateAnalysis({ key, request: searchRequest, fetcher });
  if (values.report) await writeFile(values.report, JSON.stringify(searched, null, 2), { flag: 'wx', mode: 0o600 });
  const searchUsage = parseAnalysisUsage(searched, searchRequest.model);
  console.log(JSON.stringify({ operation: 'web-search-usage', ...searchUsage }));
  const result = parseAnalysisResult(searched, z.object({ url: z.url() }).strict(), searchRequest.model);
  total += searchUsage.costMicros;
  console.log(JSON.stringify({ operation: 'web-search', ...searchUsage, result,
    outputTypes: z.object({ output: z.array(z.object({ type: z.string() })) }).parse(searched).output.map(item => item.type) }));
}
if (values.embeddings) {
  const embedded = await generateResearchEmbeddings({ key, fetcher, texts: ['Synthetic Orchard has forty-two trees.'] });
  total += embedded.costMicros;
  console.log(JSON.stringify({ operation: 'embeddings', inputTokens: embedded.inputTokens,
    costMicros: embedded.costMicros, dimensions: embedded.embeddings[0]!.length }));
}
if (values.images) {
  let imageCost = 0;
  const imageFetcher = createOpenRouterFetch(async (url, init) => {
    const response = await fetch(url, init);
    if (response.ok) {
      const raw: unknown = await response.clone().json();
      if (values.report) await writeFile(`${values.report}.image.json`, JSON.stringify(raw), { flag: 'wx', mode: 0o600 });
      const envelope = z.object({
        data: z.array(z.object({ b64_json: z.string(), media_type: z.string().optional() })),
        usage: z.object({ cost: z.number().nonnegative() }),
      }).parse(raw);
      imageCost = openRouterCostMicros(envelope.usage.cost);
      console.log(JSON.stringify({ operation: 'image-provider-usage', costMicros: imageCost,
        mediaType: envelope.data[0]?.media_type, prefix: envelope.data[0]?.b64_json.slice(0, 30) }));
    }
    return response;
  }, environment.APP_ORIGIN);
  const images = await generateProjectArtwork({
    key, fetcher: imageFetcher, count: 1,
    prompt: 'A simple original concept illustration of a small imaginary orchard with three round trees. No text, no people. Flat colors.',
  });
  total += imageCost;
  console.log(JSON.stringify({ operation: 'image', imageCount: images.length, bytes: images[0]!.length, costMicros: imageCost }));
}
console.log(JSON.stringify({ operation: 'total', costMicros: total, usd: total / 1_000_000 }));
if (total > 1_000_000) throw new Error('The synthetic smoke test exceeded the approved 1 USD budget. Do not retry.');
