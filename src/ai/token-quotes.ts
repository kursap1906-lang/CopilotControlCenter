import { AsyncLocalStorage } from 'node:async_hooks';
import { createHash, createHmac, timingSafeEqual } from 'node:crypto';
import type { FastifyInstance } from 'fastify';
import { z } from 'zod';
import type { AiAnalysis, Prisma } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import {
  analysisCostMicros, analysisModels, maximumInputTokens, maximumPolicyOutputTokens,
  researchEmbeddingCostReserveMicros, type AnalysisRequest,
} from './openai.ts';
import { roundTokenMicrosUp, tokensFromMicros } from './tokens.ts';
import { recoveryModels } from './recovery.ts';

const claimsSchema = z.object({
  userId: z.string(), action: z.string(), model: z.enum(analysisModels),
  maximumCostMicros: z.number().int().positive(),
  inputTokens: z.number().int().nonnegative().max(maximumInputTokens),
  outputTokens: z.number().int().positive().max(maximumPolicyOutputTokens),
  expiresAt: z.number().int(),
}).strict();
export type TokenQuoteClaims = z.infer<typeof claimsSchema>;
type QuoteContext = {
  action: string; acceptance?: string; secret: () => string;
  prepare: (tx: Prisma.TransactionClient, job: AiAnalysis) => Promise<AnalysisRequest>;
};
const contexts = new AsyncLocalStorage<QuoteContext>();

export function isTokenQuotePreview(): boolean {
  const context = contexts.getStore();
  return context !== undefined && !context.acceptance;
}

export class TokenQuoteRequired extends ApiError {
  readonly analysisRequest: AnalysisRequest;
  readonly context: QuoteContext;
  readonly userId: string;
  readonly availableMicros: bigint;
  readonly kind: string;
  readonly automaticContinuation: boolean;
  readonly maximumCostMicros: number;

  constructor(
    analysisRequest: AnalysisRequest, context: QuoteContext, userId: string,
    availableMicros: bigint, kind: string, automaticContinuation: boolean,
    maximumCostMicros: number,
  ) {
    super(409, 'AI_TOKEN_QUOTE_REQUIRED', 'Potwierdź koszt tokenów przed uruchomieniem AI.');
    this.analysisRequest = analysisRequest;
    this.context = context;
    this.userId = userId;
    this.availableMicros = availableMicros;
    this.kind = kind;
    this.automaticContinuation = automaticContinuation;
    this.maximumCostMicros = maximumCostMicros;
  }
}

export function signTokenQuote(claims: TokenQuoteClaims, secret: string): string {
  const body = Buffer.from(JSON.stringify(claimsSchema.parse(claims))).toString('base64url');
  return `${body}.${createHmac('sha256', secret).update(`ai-token-quote:${body}`).digest('base64url')}`;
}

export function readTokenQuote(ticket: string, secret: string, now = Date.now()): TokenQuoteClaims {
  const [body, signature, extra] = ticket.split('.');
  if (!body || !signature || extra || ticket.length > 4000) throw new ApiError(409, 'AI_TOKEN_QUOTE_INVALID', 'Nieprawidłowa wycena. Uruchom akcję ponownie.');
  const expected = createHmac('sha256', secret).update(`ai-token-quote:${body}`).digest();
  const received = Buffer.from(signature, 'base64url');
  if (received.length !== expected.length || !timingSafeEqual(expected, received)) {
    throw new ApiError(409, 'AI_TOKEN_QUOTE_INVALID', 'Podpis wyceny jest nieprawidłowy.');
  }
  let value: unknown;
  try { value = JSON.parse(Buffer.from(body, 'base64url').toString('utf8')); }
  catch (error) {
    if (!(error instanceof SyntaxError)) throw error;
    throw new ApiError(409, 'AI_TOKEN_QUOTE_INVALID', 'Nieprawidłowy format wyceny.');
  }
  const parsed = claimsSchema.safeParse(value);
  if (!parsed.success) throw new ApiError(409, 'AI_TOKEN_QUOTE_INVALID', 'Nieprawidłowe dane wyceny.');
  if (parsed.data.expiresAt <= now) throw new ApiError(409, 'AI_TOKEN_QUOTE_EXPIRED', 'Wycena wygasła. Uruchom akcję ponownie.');
  return parsed.data;
}

export function acceptedTokenQuote(userId: string, model: string): TokenQuoteClaims | undefined {
  const context = contexts.getStore();
  if (!context?.acceptance) return undefined;
  const claims = readTokenQuote(context.acceptance, context.secret());
  if (claims.userId !== userId || claims.action !== context.action || claims.model !== model) {
    throw new ApiError(409, 'AI_TOKEN_QUOTE_CHANGED', 'Wycena dotyczy innego konta, modelu lub danych akcji.');
  }
  return claims;
}

export async function requireTokenQuote(
  tx: Prisma.TransactionClient, job: AiAnalysis, availableMicros: bigint,
): Promise<void> {
  const context = contexts.getStore();
  if (!context || context.acceptance) return;
  const request = await context.prepare(tx, job);
  request.model = z.enum(analysisModels).parse(job.model);
  request.inputTokenLimit = job.inputTokenLimit;
  request.outputTokenLimit = job.outputTokenLimit;
  throw new TokenQuoteRequired(request, context, job.userId, availableMicros, job.kind,
    job.kind === 'TEAM_COORDINATION' || (
      job.inputContext !== null && typeof job.inputContext === 'object' && !Array.isArray(job.inputContext) &&
      job.inputContext.staged === true
    ), job.reservedCostMicros);
}

export function requireRequestTokenQuote(
  request: AnalysisRequest, userId: string, availableMicros: bigint, kind: string,
): TokenQuoteClaims {
  const context = contexts.getStore();
  if (!context) throw new Error('A token quote context is required for a paid request.');
  const accepted = acceptedTokenQuote(userId, request.model);
  if (accepted) return accepted;
  throw new TokenQuoteRequired(request, context, userId, availableMicros, kind, false,
    analysisCostMicros(request.inputTokenLimit ?? maximumInputTokens,
      request.outputTokenLimit ?? maximumPolicyOutputTokens, 0, request.model, 0,
      request.imageGenerationCalls ?? 0));
}

export function tokenQuoteResponse(error: TokenQuoteRequired, inputTokens: number, maximumCostMicros: number) {
  const request = error.analysisRequest;
  const searches = request.tools?.some(tool => tool.type === 'web_search') ? request.max_tool_calls ?? 20 : 0;
  // Timestamps and generated identifiers can tokenize differently when the rolled-back action is confirmed.
  let inputAllowance = Math.min(request.inputTokenLimit ?? maximumInputTokens, Math.ceil(inputTokens * 1.02) + 128);
  let outputAllowance = request.outputTokenLimit ?? 16384;
  const isProjectBrief = error.kind === 'PROJECT_BRIEF' || error.kind === 'PROJECT_BRIEF_SPECIFICATION';
  const embeddingReserve = request.researchEmbeddingReserveMicros ??
    (error.kind === 'PROJECT_BRIEF_SPECIFICATION' ? researchEmbeddingCostReserveMicros : 0);
  const researchInputReserve = request.researchContextInputReserveTokens ?? 0;
  if (!Number.isSafeInteger(embeddingReserve) || embeddingReserve < 0 ||
      !Number.isSafeInteger(researchInputReserve) || researchInputReserve < 0) {
    throw new ApiError(409, 'AI_TOKEN_QUOTE_INVALID', 'Rezerwa wyceny analizy jest nieprawidłowa.');
  }
  inputAllowance = Math.min(
    request.inputTokenLimit ?? maximumInputTokens,
    inputAllowance + researchInputReserve,
  );
  const analysisCostLimit = error.maximumCostMicros - embeddingReserve;
  const estimatedOutput = Math.min(outputAllowance, request.estimatedOutputTokens ??
    Math.ceil(outputAllowance * (error.kind === 'TEAM_COORDINATION' ? 0.4 : 0.7)));
  if (isProjectBrief) {
    if (analysisCostLimit <= 0) {
      throw new ApiError(409, 'AI_JOB_BUDGET_TOO_LOW', 'Limit kosztu nie zawiera rezerwy na indeksowanie licencjonowanych źródeł.');
    }
    const requestedInput = Math.min(request.inputTokenLimit ?? maximumInputTokens, maximumInputTokens);
    const requestedOutput = Math.min(outputAllowance, maximumPolicyOutputTokens);
    const minimumOutput = requestedOutput;
    const fixedCost = analysisCostMicros(
      0, 0, 0, request.model, searches, request.imageGenerationCalls ?? 0,
    );
    if (analysisCostMicros(inputAllowance, minimumOutput, 0, request.model) + fixedCost > analysisCostLimit) {
      throw new ApiError(409, 'AI_JOB_BUDGET_TOO_LOW', 'Limit kosztu zadania nie wystarczy na bezpieczne minimum tej dokumentacji. Zwiększ limit przed zatwierdzeniem.');
    }
    let low = inputAllowance;
    let high = requestedInput;
    while (low < high) {
      const candidate = Math.ceil((low + high + 1) / 2);
      if (analysisCostMicros(candidate, minimumOutput, 0, request.model) + fixedCost <= analysisCostLimit) low = candidate;
      else high = candidate - 1;
    }
    inputAllowance = low;
    low = minimumOutput;
    high = requestedOutput;
    while (low < high) {
      const candidate = Math.ceil((low + high + 1) / 2);
      if (analysisCostMicros(inputAllowance, candidate, 0, request.model) + fixedCost <= analysisCostLimit) low = candidate;
      else high = candidate - 1;
    }
    outputAllowance = low;
  }
  const estimatedInput = Math.min(inputAllowance,
    inputTokens * (request.estimatedRequestCount ?? 1) + researchInputReserve);
  const estimatedCost = analysisCostMicros(
    estimatedInput,
    estimatedOutput,
    0,
    request.model,
    searches,
    request.imageGenerationCalls ?? 0,
  );
  if (estimatedCost + embeddingReserve > error.maximumCostMicros) {
    throw new ApiError(409, 'AI_JOB_BUDGET_TOO_LOW', 'Limit kosztu zadania jest niższy od konserwatywnej wyceny. Zwiększ limit przed zatwierdzeniem.');
  }
  const quotedAnalysisCost = Math.min(maximumCostMicros, analysisCostLimit);
  const maximumGenerationCost = Math.max(quotedAnalysisCost, analysisCostMicros(
    isProjectBrief ? inputAllowance : searches ? maximumInputTokens : inputAllowance, isProjectBrief ? outputAllowance : request.outputTokenLimit ?? 16384, 0,
    request.model, searches, request.imageGenerationCalls ?? 0,
  ));
  let reservedCost = Math.min(
    error.maximumCostMicros,
    roundTokenMicrosUp(maximumGenerationCost + embeddingReserve),
  );
  if (!isProjectBrief) {
    const recoveryReserve = recoveryModels(request.model).reduce((sum, model) => sum + roundTokenMicrosUp(
      analysisCostMicros(searches ? maximumInputTokens : inputAllowance, outputAllowance, 0, model, searches) +
      (searches ? analysisCostMicros(maximumInputTokens, 2048, 0, model) : 0),
    ), embeddingReserve);
    const available = Number(error.availableMicros > BigInt(Number.MAX_SAFE_INTEGER)
      ? BigInt(Number.MAX_SAFE_INTEGER) : error.availableMicros);
    reservedCost = Math.max(reservedCost, Math.min(error.maximumCostMicros, recoveryReserve,
      Math.max(0, Math.floor(available / 1000) * 1000)));
  }
  const claims: TokenQuoteClaims = {
    userId: error.userId, action: error.context.action, model: request.model,
    inputTokens: inputAllowance, outputTokens: outputAllowance, maximumCostMicros: reservedCost,
    expiresAt: Date.now() + 10 * 60_000,
  };
  return {
    ticket: signTokenQuote(claims, error.context.secret()), automaticRecovery: true,
    model: request.model, inputTokens, maximumOutputTokens: claims.outputTokens,
    estimatedTokens: tokensFromMicros(analysisCostMicros(
      estimatedInput, estimatedOutput, 0, request.model, searches, request.imageGenerationCalls ?? 0,
    ) + embeddingReserve),
    maximumTokens: tokensFromMicros(reservedCost), availableTokens: tokensFromMicros(error.availableMicros),
    estimatedInputTokens: estimatedInput, estimatedOutputTokens: estimatedOutput,
    expiresAt: new Date(claims.expiresAt).toISOString(),
    automaticContinuation: error.automaticContinuation,
    requiresContinuationApproval: error.automaticContinuation,
    continuationMaximumTokens: tokensFromMicros(analysisCostMicros(
      maximumInputTokens, maximumPolicyOutputTokens, 0, request.model,
    )),
  };
}

export function attachTokenQuoteContext(app: FastifyInstance, options: Pick<QuoteContext, 'secret' | 'prepare'>): void {
  app.addHook('onRoute', route => {
    const methods = Array.isArray(route.method) ? route.method : [route.method];
    if (!methods.includes('POST') ||
        !/^\/api\/workspace\/(?:assistant\/chat|teams\/:id\/analyses|projects\/:id\/brief-(?:generations|specifications|edits)|projects\/:id\/brief-survey\/suggest|projects\/:id\/brief-ui\/screens\/generate|analyses\/:id\/(?:tasks|approve|control))$/.test(route.url)) return;
    const handler = route.handler;
    route.handler = function (request, reply) {
      const action = createHash('sha256').update(JSON.stringify({
        method: request.method, url: request.url, body: request.body,
      })).digest('hex');
      const acceptance = request.headers['x-ai-token-quote'];
      if (acceptance !== undefined && typeof acceptance !== 'string') {
        throw new ApiError(400, 'AI_TOKEN_QUOTE_INVALID', 'Prześlij jedną wycenę tokenów.');
      }
      return contexts.run({ ...options, action, acceptance }, () => handler.call(this, request, reply));
    };
  });
}
