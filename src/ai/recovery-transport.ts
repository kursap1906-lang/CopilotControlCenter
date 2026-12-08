import { Ajv } from 'ajv';
import { Ajv2020 } from 'ajv/dist/2020.js';
import { z } from 'zod';
import { ApiError } from '../http/errors.ts';
import { analysisCostMicros, OpenAiRequestError, providerResponseError } from './openai.ts';
import { estimateOpenRouterInput } from './openrouter.ts';
import { currentAiRecovery, recoverableProviderFailure, recoveryModels, type RecoveryProgress } from './recovery.ts';
import { roundTokenMicrosUp } from './tokens.ts';

const imageModels = ['google/gemini-3.1-flash-lite-image', 'google/gemini-nano-banana-2.1'] as const;
const highResolutionImageModels = ['google/gemini-nano-banana-2.1'] as const;
export function imageModelsForSize(size: unknown): readonly string[] {
  return size === '2048x2048' ? highResolutionImageModels : imageModels;
}
const imageRetryInstructions = [
  'simplify the composition and prioritize a clear, coherent concept-art image while preserving the original subject, required views, project style, and reference-image identity. Avoid optional details.',
  'use one clear focal subject and remove secondary elements that are not essential to the original request. Preserve required views and reference-image identity.',
  'reduce background detail and visual complexity while keeping the requested subject, style, and required views unchanged.',
] as const;
export const recoveryImageModels = z.enum(imageModels);

class ChargedResultError extends Error {
  readonly code = 'OPENROUTER_RESULT_INVALID';
  readonly micros: number;
  readonly diagnostic: ResultDiagnostic;
  constructor(micros: number, diagnostic: ResultDiagnostic) {
    super('Model zwrocil odpowiedz niezgodna ze schematem. Zachowano potwierdzony koszt.');
    this.micros = micros;
    this.diagnostic = diagnostic;
  }
}

type ResultDiagnostic = Pick<RecoveryProgress, 'resultDiagnosticKind' | 'resultDiagnosticKeyword' | 'resultDiagnosticSchemaPath'>;

export function withOpenRouterRecovery(once: typeof fetch): typeof fetch {
  return async (resource, init) => {
    const context = currentAiRecovery();
    const url = new URL(resource instanceof Request ? resource.url : String(resource));
    if (!context || url.origin !== 'https://api.openai.com' ||
        !['/v1/responses', '/v1/embeddings', '/v1/images/generations', '/v1/images/edits'].includes(url.pathname)) {
      return once(resource, init);
    }
    if (!init || typeof init.body !== 'string') throw new ApiError(500, 'AI_TRANSPORT_INVALID', 'Brakuje danych wywolania AI.');
    const body = z.record(z.string(), z.unknown()).parse(JSON.parse(init.body));
    const requested = z.string().parse(body.model);
    const text = url.pathname === '/v1/responses';
    const image = url.pathname.startsWith('/v1/images/');
    const imageAttemptCount = image
      ? z.number().int().min(1).max(4).parse(
          context.imageRetryAttempts ?? 4)
      : 0;
    const compatibleImageModels = imageModelsForSize(body.size);
    // Embeddings must keep their vector family; provider-level fallback is handled by OpenRouter.
    const candidates = text
      ? recoveryModels(requested)
      : image
        ? Array.from({ length: imageAttemptCount }, (_, index) => compatibleImageModels[index % compatibleImageModels.length]!)
        : [requested];
    const format = z.object({ format: z.object({ schema: z.record(z.string(), z.unknown()) }) }).safeParse(body.text);
    const schema = format.success ? format.data.format.schema : undefined;
    const validator = schema
      ? (String(schema.$schema).includes('2020') ? new Ajv2020({ strict: false, validateFormats: false })
        : new Ajv({ strict: false, validateFormats: false })).compile(schema) : undefined;
    let lastModel = requested;
    let lastReason = 'OPENROUTER_UNAVAILABLE';
    let lastProviderFailure: Pick<OpenAiRequestError, 'httpStatus' | 'providerCode' | 'providerParam' | 'providerType'> = {};
    let lastDiagnostic: ResultDiagnostic | undefined;
    let attempted = 0;
    let recovering = false;
    for (const candidate of candidates) {
      init.signal?.throwIfAborted();
      const request = { ...body, model: text ? candidate : requested,
        ...(image ? {
          _openrouter_image_model: candidate,
          ...(attempted > 0 ? {
            prompt: `${z.string().parse(body.prompt)}\nFallback attempt ${attempted}: ${imageRetryInstructions[Math.min(attempted - 1, imageRetryInstructions.length - 1)]}`,
          } : {}),
        } : {}) };
      const maximum = roundTokenMicrosUp(text
        ? analysisCostMicros(body.tools ? 272_000 : Math.min(272_000, estimateOpenRouterInput(request)),
          z.number().int().positive().parse(body.max_output_tokens), 0, candidate,
          body.tools ? z.number().int().nonnegative().parse(body.max_tool_calls) : 0) +
          (body.tools ? analysisCostMicros(272_000, 2048, 0, candidate) : 0)
        : image ? 100_000 : Math.ceil((Buffer.byteLength(JSON.stringify(body.input)) + 1024) * 0.02));
      if (maximum > context.availableMicros()) continue;
      attempted++;
      if (recovering) {
        await context.progress({ state: 'switching', from: lastModel, to: candidate, attempt: attempted,
          reason: lastReason, ...lastProviderFailure, ...lastDiagnostic });
      }
      let data: Record<string, unknown> | undefined;
      let providerPending = true;
      try {
        const outputLimit = z.number().int().positive().safeParse(body.max_output_tokens).data ?? 0;
        const longResearch = text && Array.isArray(body.tools) && outputLimit >= 16_384;
        const signal = AbortSignal.timeout(longResearch ? 900_000 : text || image ? 180_000 : 30_000);
        const response = await once(resource, { ...init,
          signal: init.signal ? AbortSignal.any([init.signal, signal]) : signal,
          body: JSON.stringify(request) });
        if (!response.ok) throw await providerResponseError(response, true);
        data = z.record(z.string(), z.unknown()).parse(await response.json());
        providerPending = false;
        if (text) {
          const output = z.array(z.object({ type: z.string() }).passthrough()).parse(data.output);
          const messages = output.flatMap(item => {
            const message = z.object({ type: z.literal('message'), content: z.array(z.object({
              type: z.string(), text: z.string().optional(),
            })) }).safeParse(item);
            return message.success ? message.data.content : [];
          });
          const cost = z.object({ provider_cost_micros: z.number().int().nonnegative().safe() }).parse(data.usage);
          if (messages.some(part => part.type === 'refusal')) {
            await context.recordCharge({ model: candidate, micros: cost.provider_cost_micros, reason: 'OPENAI_REFUSAL' });
            throw new OpenAiRequestError('OPENAI_REFUSAL', 'Model odmowil wykonania tej operacji.', false);
          }
          const outputLimited = z.object({
            status: z.literal('incomplete'),
            incomplete_details: z.object({ reason: z.literal('max_output_tokens') }),
            usage: z.object({
              input_tokens: z.number().int().nonnegative(),
              output_tokens: z.number().int().nonnegative(),
            }).refine(usage => usage.input_tokens > 0 || usage.output_tokens > 0),
          }).safeParse(data).success;
          let valid = (data.status === 'completed' || outputLimited) &&
            typeof data.id === 'string' && data.id.length > 0;
          let diagnostic: ResultDiagnostic = { resultDiagnosticKind: 'response' };
          if (validator && valid && !outputLimited) {
            const content = messages.filter(part => part.type === 'output_text').map(part => part.text ?? '').join('');
            try {
              valid = validator(JSON.parse(content)) === true;
              if (!valid) {
                const issue = validator.errors?.[0];
                diagnostic = {
                  resultDiagnosticKind: 'schema',
                  ...(issue && /^[a-zA-Z0-9_]+$/.test(issue.keyword) ? { resultDiagnosticKeyword: issue.keyword } : {}),
                  ...(issue && /^#[/a-zA-Z0-9_~.-]{0,200}$/.test(issue.schemaPath) ? { resultDiagnosticSchemaPath: issue.schemaPath } : {}),
                };
              }
            }
            catch (error) {
              if (!(error instanceof SyntaxError)) throw error;
              valid = false;
              diagnostic = { resultDiagnosticKind: 'json' };
            }
          }
          if (!valid) throw new ChargedResultError(cost.provider_cost_micros, diagnostic);
          // Legacy consumers validate against the requested model. Keep the actual model separately.
          data.openrouter_model = data.model;
          data.model = requested;
        }
      } catch (error) {
        // A local validation/storage bug is not a network failure and must not trigger another paid call.
        if (!providerPending && error instanceof TypeError) throw error;
        let held = false;
        if (error instanceof ChargedResultError) {
          await context.recordCharge({ model: candidate, micros: error.micros, reason: error.code });
        } else if (error instanceof OpenAiRequestError && error.chargeUncertain ||
                   error instanceof TypeError ||
                   error instanceof DOMException && ['TimeoutError', 'AbortError'].includes(error.name)) {
          await context.holdUncertain({ model: candidate, micros: maximum,
            reason: error instanceof ApiError ? error.code : 'OPENROUTER_CONNECTION_LOST' });
          held = true;
        }
        const recoverableImageQuotaRejection = image && error instanceof OpenAiRequestError &&
          error.code === 'OPENAI_QUOTA_EXHAUSTED' && error.httpStatus === 402;
        if (init.signal?.aborted || !(error instanceof ChargedResultError) &&
            !recoverableProviderFailure(error) && !recoverableImageQuotaRejection) {
          if (held) throw new OpenAiRequestError(error instanceof ApiError ? error.code : 'AI_REQUEST_CANCELLED',
            error instanceof Error ? error.message : 'Przerwano wywolanie AI.', false);
          throw error;
        }
        lastModel = candidate;
        lastDiagnostic = error instanceof ChargedResultError ? error.diagnostic : undefined;
        lastReason = error instanceof ApiError || error instanceof ChargedResultError
          ? error.code
          : error instanceof DOMException && error.name === 'TimeoutError'
            ? 'OPENROUTER_TIMEOUT' : 'OPENROUTER_CONNECTION_LOST';
        lastProviderFailure = error instanceof OpenAiRequestError && error.code === 'OPENAI_MODEL_UNAVAILABLE'
          ? {
              ...(error.httpStatus === undefined ? {} : { httpStatus: error.httpStatus }),
              ...(error.providerCode === undefined ? {} : { providerCode: error.providerCode }),
              ...(error.providerParam === undefined ? {} : { providerParam: error.providerParam }),
              ...(error.providerType === undefined ? {} : { providerType: error.providerType }),
            }
          : {};
        recovering = true;
        continue;
      }
      if (recovering) {
        await context.progress({ state: 'working', from: lastModel, to: candidate, attempt: attempted, reason: lastReason });
      }
      return Response.json(data);
    }
    if (recovering) {
      await context.progress({ state: 'awaiting_resume', from: lastModel, to: '', attempt: attempted,
        reason: lastReason, ...lastProviderFailure, ...lastDiagnostic });
    }
    const providerDiagnostic = [
      lastProviderFailure.httpStatus === undefined ? '' : `HTTP ${lastProviderFailure.httpStatus}`,
      lastProviderFailure.providerCode ? `kod ${lastProviderFailure.providerCode}` : '',
      lastProviderFailure.providerParam ? `parametr ${lastProviderFailure.providerParam}` : '',
    ].filter(Boolean).join(', ');
    let message = 'Dostępne modele lub zatwierdzona pula nie pozwalają teraz kontynuować. Zachowano postęp. Wybierz Wznów.';
    if (!attempted) {
      message = 'Zatwierdzona pula tokenow nie wystarcza na kolejne wywolanie. Zachowano postep i rezerwacje.';
    } else if (lastReason === 'OPENAI_MODEL_UNAVAILABLE') {
      message = `OpenRouter odrzuciło dostępne modele${providerDiagnostic ? ` (${providerDiagnostic})` : ''}. To nie jest brak tokenów aplikacji. Zachowano postęp; sprawdź dostęp do tych modeli i ustawienia routingu klucza OpenRouter, a następnie wybierz Wznów.`;
    } else if (lastReason === 'OPENROUTER_TIMEOUT') {
      message = 'Analiza przekroczyła limit czasu odpowiedzi. Zachowano postęp i rezerwację niepewnego kosztu; wznów brakujący etap, gdy zadanie będzie gotowe do ponowienia.';
    } else if (lastReason === 'OPENROUTER_CONNECTION_LOST') {
      message = 'Utracono połączenie z OpenRouter. Zachowano postęp i rezerwację niepewnego kosztu; wznów brakujący etap po sprawdzeniu połączenia.';
    } else if (lastReason === 'OPENROUTER_RESULT_INVALID') {
      message = 'Modele zwróciły odpowiedzi niezgodne z wymaganym formatem. Potwierdzone koszty rozliczono, a postęp zachowano. Ponowienie może naliczyć kolejne koszty; przed wznowieniem zgłoś błąd administratorowi.';
    } else if (image && lastReason === 'OPENAI_QUOTA_EXHAUSTED') {
      const attempts = attempted === candidates.length
        ? `Wykonano wszystkie skonfigurowane próby (${candidates.length})`
        : `Wykonano ${attempted} z ${candidates.length} prób`;
      message = `OpenRouter odrzuciło generowanie obrazu z powodu rozliczeń lub salda (HTTP 402). ${attempts} na zgodnych modelach z dostosowanym promptem, ale odrzucenie się powtórzyło. Zachowano postęp; sprawdź saldo OpenRouter, a następnie wznów brakujący concept art.`;
    }
    throw new OpenAiRequestError(attempted ? 'AI_RECOVERY_EXHAUSTED' : 'AI_RECOVERY_TOKENS_REQUIRED', message, false);
  };
}
