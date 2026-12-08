import { ApiError } from '../http/errors.ts';

export type ScanVerdict = 'CLEAN' | 'MALICIOUS' | 'SUSPICIOUS' | 'UNVERIFIED';

export type ScanTarget =
  | { kind: 'url'; target: string; source: string }
  | { kind: 'file'; target: string; source: string; sha256: string; filename: string; content: Uint8Array; mimeType: string };

export type ScanResult = {
  kind: 'url' | 'file';
  target: string;
  source: string;
  verdict: ScanVerdict;
  malicious: number;
  suspicious: number;
  harmless: number;
  reason?: string;
};

type Fetcher = typeof fetch;

const VIRUSTOTAL_API = 'https://www.virustotal.com/api/v3';
const MAX_TARGETS = 40;
const REQUEST_TIMEOUT_MS = 8000;
const POLL_ATTEMPTS = 3;
const POLL_DELAY_MS = 2500;
const MAX_FILE_UPLOAD_BYTES = 32 * 1024 * 1024;
const SCAN_BUDGET_MS = 100000;
const CACHE_TTL_MS = 30 * 60 * 1000;
const MAX_CACHE_ENTRIES = 1000;

export class LinkScanLimitError extends Error {}

function urlIdentifier(url: string): string {
  return Buffer.from(url).toString('base64url');
}

function stats(value: unknown): { malicious: number; suspicious: number; harmless: number } | null {
  if (!value || typeof value !== 'object') return null;
  const record = value as Record<string, unknown>;
  const keys = ['malicious', 'suspicious', 'harmless', 'undetected'];
  if (!keys.some(key => typeof record[key] === 'number') ||
      keys.some(key => record[key] !== undefined &&
        (typeof record[key] !== 'number' || !Number.isSafeInteger(record[key]) || (record[key] as number) < 0))) {
    return null;
  }
  const read = (key: string) => (typeof record[key] === 'number' ? record[key] : 0);
  return {
    malicious: read('malicious'),
    suspicious: read('suspicious'),
    harmless: read('harmless') + read('undetected'),
  };
}

function verdictFrom(values: { malicious: number; suspicious: number; harmless: number }): ScanVerdict {
  if (values.malicious > 0) return 'MALICIOUS';
  if (values.suspicious > 0) return 'SUSPICIOUS';
  return values.harmless > 0 ? 'CLEAN' : 'UNVERIFIED';
}

export class VirusTotalScanner {
  private readonly apiKey: string | undefined;
  private readonly fetcher: Fetcher;
  private readonly delay: (ms: number) => Promise<void>;
  private readonly now: () => number;
  private readonly requestIntervalMs: number;
  private nextRequestAt = 0;
  private rateLimitedUntil = 0;
  private readonly reports = new Map<string, { result: ScanResult; expires: number }>();
  private readonly analyses = new Map<string, { id: string; expires: number }>();

  constructor(options: {
    apiKey?: string; fetcher?: Fetcher; delay?: (ms: number) => Promise<void>;
    requestsPerMinute?: number; now?: () => number;
  }) {
    this.apiKey = options.apiKey?.trim() || undefined;
    this.fetcher = options.fetcher ?? fetch;
    this.delay = options.delay ?? (ms => new Promise(resolve => setTimeout(resolve, ms)));
    this.now = options.now ?? Date.now;
    const requestsPerMinute = options.requestsPerMinute ?? 4;
    if (!Number.isInteger(requestsPerMinute) || requestsPerMinute < 1 || requestsPerMinute > 10000) {
      throw new RangeError('VirusTotal requestsPerMinute must be an integer between 1 and 10000.');
    }
    this.requestIntervalMs = Math.ceil(60000 / requestsPerMinute) + 10;
  }

  get configured(): boolean {
    return this.apiKey !== undefined;
  }

  async scanAll(targets: ScanTarget[]): Promise<ScanResult[]> {
    const unique = new Map<string, ScanTarget>();
    for (const target of targets) {
      const key = `${target.kind}:${target.kind === 'file' ? target.sha256 : target.target}`;
      if (!unique.has(key)) unique.set(key, target);
    }
    if (unique.size > MAX_TARGETS) {
      throw new LinkScanLimitError(`Publikacja może zawierać maksymalnie ${MAX_TARGETS} linków i plików do skanowania.`);
    }
    const deadline = this.now() + SCAN_BUDGET_MS;
    const results: ScanResult[] = [];
    for (const target of unique.values()) results.push(await this.scan(target, deadline));
    return results;
  }

  private unverified(target: ScanTarget, reason: string): ScanResult {
    return {
      kind: target.kind,
      target: target.target,
      source: target.source,
      verdict: 'UNVERIFIED',
      malicious: 0,
      suspicious: 0,
      harmless: 0,
      reason,
    };
  }

  private async scan(target: ScanTarget, deadline: number): Promise<ScanResult> {
    if (!this.apiKey) return this.unverified(target, 'Skaner VirusTotal nie jest skonfigurowany.');
    const key = `${target.kind}:${target.kind === 'file' ? target.sha256 : target.target}`;
    const cached = this.reports.get(key);
    if (cached && cached.expires > this.now()) return { ...cached.result, target: target.target, source: target.source };
    if (cached) this.reports.delete(key);
    const pending = this.analyses.get(key);
    if (pending && pending.expires <= this.now()) this.analyses.delete(key);
    try {
      const values = this.analyses.has(key)
        ? await this.pollAnalysis(this.analyses.get(key)!.id, deadline)
        : target.kind === 'url' ? await this.scanUrl(target.target, key, deadline) : await this.scanFile(target, key, deadline);
      if (!values) return this.unverified(target, 'Analiza VirusTotal jeszcze trwa. Ponów publikację za minutę; rozpoczęta analiza zostanie wznowiona.');
      const result: ScanResult = {
        kind: target.kind,
        target: target.target,
        source: target.source,
        verdict: verdictFrom(values),
        ...values,
        ...(verdictFrom(values) === 'UNVERIFIED' ? { reason: 'Brak wyników silników antywirusowych.' } : {}),
      };
      if (result.verdict !== 'UNVERIFIED') {
        this.analyses.delete(key);
        this.reports.delete(key);
        if (this.reports.size >= MAX_CACHE_ENTRIES) this.reports.delete(this.reports.keys().next().value!);
        this.reports.set(key, { result, expires: this.now() + CACHE_TTL_MS });
      }
      return result;
    } catch (error) {
      if (error instanceof ScanBudgetError) {
        return this.unverified(target, 'Skanowanie oczekuje na limit API VirusTotal. Ponów publikację za minutę; gotowe wyniki zostaną wykorzystane ponownie.');
      }
      if (error instanceof VirusTotalHttpError) {
        const reason = error.status === 429
          ? 'Przekroczono limit zapytań VirusTotal. Spróbuj ponownie po odnowieniu limitu.'
          : error.status === 401 || error.status === 403
            ? 'Klucz VirusTotal jest nieprawidłowy lub nie ma wymaganych uprawnień. Skontaktuj się z administratorem.'
            : 'Skaner VirusTotal zwrócił błąd serwera. Spróbuj ponownie później.';
        return this.unverified(target, reason);
      }
      if (error instanceof TypeError || error instanceof SyntaxError ||
          (error instanceof Error && ['AbortError', 'TimeoutError'].includes(error.name))) {
        return this.unverified(target, 'Nie udało się uzyskać prawidłowej odpowiedzi VirusTotal. Spróbuj ponownie później.');
      }
      throw error;
    }
  }

  private async call(path: string, deadline: number, init: RequestInit = {}): Promise<{ status: number; body: unknown }> {
    if (this.rateLimitedUntil > this.now()) throw new VirusTotalHttpError(429);
    const scheduledAt = Math.max(this.now(), this.nextRequestAt);
    if (scheduledAt >= deadline) throw new ScanBudgetError();
    this.nextRequestAt = scheduledAt + this.requestIntervalMs;
    if (scheduledAt > this.now()) await this.delay(scheduledAt - this.now());
    if (this.rateLimitedUntil > this.now()) throw new VirusTotalHttpError(429);
    if (this.now() >= deadline) throw new ScanBudgetError();
    const response = await this.fetcher(`${VIRUSTOTAL_API}${path}`, {
      ...init,
      headers: { ...(init.headers as Record<string, string> | undefined), 'x-apikey': this.apiKey!, accept: 'application/json' },
      signal: AbortSignal.timeout(Math.max(1, Math.min(
        init.body instanceof FormData ? 60000 : REQUEST_TIMEOUT_MS, deadline - this.now(),
      ))),
    });
    if (response.status === 429) {
      const retryAfter = Number(response.headers.get('retry-after'));
      this.rateLimitedUntil = this.now() + Math.max(60000, Number.isFinite(retryAfter) ? retryAfter * 1000 : 0);
    }
    if (response.status !== 404 && !response.ok) throw new VirusTotalHttpError(response.status);
    const body: unknown = await response.json();
    return { status: response.status, body };
  }

  private lastAnalysisStats(body: unknown) {
    const data = (body as { data?: { attributes?: { last_analysis_stats?: unknown } } } | null)?.data;
    return stats(data?.attributes?.last_analysis_stats);
  }

  private async pollAnalysis(analysisId: string, deadline: number) {
    for (let attempt = 0; attempt < POLL_ATTEMPTS; attempt += 1) {
      await this.delay(POLL_DELAY_MS);
      const { body } = await this.call(`/analyses/${encodeURIComponent(analysisId)}`, deadline);
      const attributes = (body as { data?: { attributes?: { status?: string; stats?: unknown } } } | null)?.data?.attributes;
      if (attributes?.status === 'completed') return stats(attributes.stats);
    }
    return null;
  }

  private analysisId(body: unknown): string | null {
    const id = (body as { data?: { id?: unknown } } | null)?.data?.id;
    return typeof id === 'string' ? id : null;
  }

  private rememberAnalysis(key: string, id: string) {
    if (this.analyses.size >= MAX_CACHE_ENTRIES) this.analyses.delete(this.analyses.keys().next().value!);
    this.analyses.set(key, { id, expires: this.now() + 24 * 60 * 60 * 1000 });
  }

  private async scanUrl(url: string, key: string, deadline: number) {
    const existing = await this.call(`/urls/${urlIdentifier(url)}`, deadline);
    const known = existing.status === 200 ? this.lastAnalysisStats(existing.body) : null;
    if (known && known.malicious + known.suspicious + known.harmless > 0) return known;
    const submitted = await this.call('/urls', deadline, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ url }).toString(),
    });
    const id = this.analysisId(submitted.body);
    if (id) this.rememberAnalysis(key, id);
    return id ? this.pollAnalysis(id, deadline) : null;
  }

  private async scanFile(target: Extract<ScanTarget, { kind: 'file' }>, key: string, deadline: number) {
    const existing = await this.call(`/files/${target.sha256}`, deadline);
    const known = existing.status === 200 ? this.lastAnalysisStats(existing.body) : null;
    if (known && known.malicious + known.suspicious + known.harmless > 0) return known;
    if (target.content.byteLength > MAX_FILE_UPLOAD_BYTES) return null;
    const form = new FormData();
    form.append('file', new Blob([Buffer.from(target.content)], { type: target.mimeType }), target.filename);
    const submitted = await this.call('/files', deadline, { method: 'POST', body: form });
    const id = this.analysisId(submitted.body);
    if (id) this.rememberAnalysis(key, id);
    return id ? this.pollAnalysis(id, deadline) : null;
  }
}

class ScanBudgetError extends Error {}

export function requireCleanCommunityScan(results: ScanResult[], label = 'Publikacja'): void {
  const threats = results.filter(result => result.verdict === 'MALICIOUS' || result.verdict === 'SUSPICIOUS');
  if (threats.length > 0) {
    throw new ApiError(422, 'COMMUNITY_LINK_MALICIOUS',
      `${label}: wykryto zagrożenie lub podejrzany plik/link — publikacja zablokowana: ${threats.map(result => `${result.target} (${result.source})`).join(', ')}`);
  }
  const incomplete = results.filter(result => result.verdict !== 'CLEAN');
  if (incomplete.length > 0) {
    throw new ApiError(503, 'COMMUNITY_SCAN_UNAVAILABLE',
      `Nie opublikowano treści — skanowanie nie zostało zakończone. ${[...new Set(incomplete.map(result => result.reason))].filter(Boolean).join(' ')}`);
  }
}

class VirusTotalHttpError extends Error {
  readonly status: number;

  constructor(status: number) {
    super(`VirusTotal HTTP ${status}`);
    this.status = status;
  }
}

const URL_PATTERN = /\bhttps?:\/\/[^\s<>"'`]+/gi;

export function extractUrls(text: string): string[] {
  return [...text.matchAll(URL_PATTERN)].map(match => match[0].replace(/[),.;:!?\]]+$/, ''));
}

export function normalizeExternalUrl(value: string): string | null {
  try {
    const url = new URL(value.trim());
    if (url.protocol !== 'https:' && url.protocol !== 'http:') return null;
    if (url.username || url.password) return null;
    return url.toString();
  } catch {
    return null;
  }
}
