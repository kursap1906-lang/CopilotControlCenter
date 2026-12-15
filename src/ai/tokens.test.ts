import assert from 'node:assert/strict';
import test from 'node:test';
import { analysisCostMicros, analysisModel, buildAnalysisRequest } from './openai.ts';
import { ApiError } from '../http/errors.ts';
import { monthlyGrant, roundTokenMicrosUp, tokenPlans, tokensFromMicros } from './tokens.ts';
import { readTokenQuote, signTokenQuote, TokenQuoteRequired, tokenQuoteResponse, type TokenQuoteClaims } from './token-quotes.ts';

test('application token costs and balances always round upward to whole tokens', () => {
  assert.equal(tokensFromMicros(1000), 1);
  assert.equal(tokensFromMicros(1n), 1);
  assert.equal(tokensFromMicros(-15n), -1);
  assert.equal(tokensFromMicros(analysisCostMicros(2000, 100, 500)), 2);
  assert.equal(tokensFromMicros(460002n), 461);
  assert.equal(roundTokenMicrosUp(460002), 461000);
  assert.equal(roundTokenMicrosUp(461000), 461000);
  assert.throws(() => tokensFromMicros(9007199254740993n));
});

test('monthly plan grants use a high water mark: repeat, upgrade and downgrade cannot farm tokens', () => {
  assert.equal(monthlyGrant(0n, tokenPlans.starter), 1_000_000n);
  assert.equal(monthlyGrant(1_000_000n, tokenPlans.starter), 0n);
  assert.equal(monthlyGrant(1_000_000n, tokenPlans.pro), 9_000_000n);
  assert.equal(monthlyGrant(10_000_000n, tokenPlans.starter), 0n);
  assert.equal(monthlyGrant(10_000_000n, tokenPlans.pro), 0n);
  assert.equal(monthlyGrant(0n, tokenPlans.business), 50_000_000n);
});

test('quote signature protects account, action, model, reservation and expiration', () => {
  const claims: TokenQuoteClaims = {
    userId: 'owner', action: 'action-body-hash', model: analysisModel,
    maximumCostMicros: 123000, inputTokens: 2000, outputTokens: 16384, expiresAt: 200000,
  };
  const ticket = signTokenQuote(claims, 'test-secret');
  assert.deepEqual(readTokenQuote(ticket, 'test-secret', 199999), claims);
  assert.throws(() => readTokenQuote(ticket, 'other-secret', 199999),
    (error: unknown) => error instanceof ApiError && error.code === 'AI_TOKEN_QUOTE_INVALID');
  assert.throws(() => readTokenQuote(ticket, 'test-secret', 200000),
    (error: unknown) => error instanceof ApiError && error.code === 'AI_TOKEN_QUOTE_EXPIRED');
  const changed = Buffer.from(JSON.stringify({ ...claims, maximumCostMicros: 1 })).toString('base64url');
  assert.throws(() => readTokenQuote(`${changed}.${ticket.split('.')[1]}`, 'test-secret', 199999));
  assert.throws(() => readTokenQuote(`${ticket}.extra`, 'test-secret', 199999));
  assert.throws(() => readTokenQuote('invalid', 'test-secret', 199999));
});

test('forecast scales with requested output and quotes only the next paid batch', () => {
  const request = buildAnalysisRequest({
    name: 'token_forecast', instructions: 'Fixture.',
    input: [{ type: 'input_text', text: 'Plan tasks.' }],
    schema: { type: 'object', additionalProperties: false, properties: {}, required: [] },
  });
  const quote = (outputTokens: number) => {
    request.outputTokenLimit = outputTokens;
    return tokenQuoteResponse(new TokenQuoteRequired(request, {
      action: 'forecast-fixture', secret: () => 'fixture', prepare: async () => request,
    }, 'owner', 1_000_000n, 'TEAM_TASKS', true,
    analysisCostMicros(272000, outputTokens)), 10000, analysisCostMicros(10000, outputTokens));
  };
  const small = quote(4096);
  const large = quote(32768);
  assert.ok(large.estimatedTokens > small.estimatedTokens);
  assert.ok(large.maximumTokens >= large.estimatedTokens);
  assert.equal(large.requiresContinuationApproval, true);
  assert.equal(readTokenQuote(large.ticket, 'fixture').outputTokens, 32768);
});

test('workspace chat token quotes include the reserved cost of generated images', () => {
  const request = buildAnalysisRequest({
    name: 'project_reference_images',
    instructions: 'Reserve three high-resolution project references.',
    input: [{ type: 'input_text', text: 'Generate project references.' }],
    schema: { type: 'object', additionalProperties: false, properties: {}, required: [] },
  });
  request.model = analysisModel;
  request.inputTokenLimit = 100;
  request.outputTokenLimit = 1;
  request.estimatedOutputTokens = 1;
  request.imageGenerationCalls = 12;
  const maximumCostMicros = analysisCostMicros(100, 1, 0, analysisModel, 0, 12);
  const error = new TokenQuoteRequired(request, {
    action: 'project-reference-images',
    secret: () => 'fixture',
    prepare: async () => request,
  }, 'owner', 2_000_000n, 'WORKSPACE_CHAT', false, maximumCostMicros);
  const quote = tokenQuoteResponse(error, 20, maximumCostMicros);
  assert.ok(quote.estimatedTokens >= tokensFromMicros(1_200_000));
  assert.ok(quote.maximumTokens >= quote.estimatedTokens);
});
