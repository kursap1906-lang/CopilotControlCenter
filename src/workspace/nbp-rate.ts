import { z } from 'zod';

const responseSchema = z.object({
  code: z.literal('USD'),
  rates: z.array(z.object({
    effectiveDate: z.iso.date(),
    mid: z.number().positive(),
  })).min(1),
});

export type NbpUsdPlnResult =
  | { rate: { source: 'NBP'; usdPln: number; effectiveDate: string }; error: null }
  | { rate: null; error: string };

const endpoint = 'https://api.nbp.pl/api/exchangerates/rates/a/usd/?format=json';
const cacheDurationMs = 60 * 60 * 1000;
let cached: {
  rate: { source: 'NBP'; usdPln: number; effectiveDate: string };
  expiresAt: number;
} | null = null;

export async function readNbpUsdPlnRate(
  fetcher: typeof fetch = fetch,
): Promise<NbpUsdPlnResult> {
  if (fetcher === fetch && cached && cached.expiresAt > Date.now()) {
    return { rate: cached.rate, error: null };
  }
  try {
    const response = await fetcher(endpoint, {
      headers: { Accept: 'application/json' },
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) {
      return {
        rate: null,
        error: `Serwer NBP zwrócił HTTP ${response.status}.`,
      };
    }
    const parsed = responseSchema.safeParse(await response.json());
    if (!parsed.success) {
      return {
        rate: null,
        error: 'Serwer NBP zwrócił nieprawidłowy kurs przeliczenia wpisów na kredyty AI.',
      };
    }
    const latest = parsed.data.rates[0];
    if (!latest) {
      return { rate: null, error: 'Serwer NBP nie zwrócił kursu przeliczenia wpisów na kredyty AI.' };
    }
    const rate = {
      source: 'NBP' as const,
      usdPln: latest.mid,
      effectiveDate: latest.effectiveDate,
    };
    if (fetcher === fetch) {
      cached = { rate, expiresAt: Date.now() + cacheDurationMs };
    }
    return { rate, error: null };
  } catch {
    return {
      rate: null,
      error: 'Nie udało się pobrać kursu przeliczenia wpisów na kredyty AI z NBP.',
    };
  }
}
