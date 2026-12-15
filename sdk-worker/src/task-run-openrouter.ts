import { z } from 'zod';

const generationSchema = z.object({
  data: z.object({
    id: z.string().min(1).max(128),
    model: z.string().min(1).max(200),
    total_cost: z.number().finite().nonnegative(),
  }),
});

function usdToMicrosCeiling(value: number): bigint {
  const [mantissa, exponentText = '0'] = value.toString().toLowerCase().split('e');
  const [whole, fraction = ''] = mantissa!.split('.');
  const coefficient = BigInt(`${whole}${fraction}`);
  const shift = 6 - fraction.length + Number(exponentText);
  const micros = shift >= 0
    ? coefficient * (10n ** BigInt(shift))
    : (coefficient + (10n ** BigInt(-shift)) - 1n) / (10n ** BigInt(-shift));
  if (micros > 9_223_372_036_854_775_807n) throw new Error('SDK_OPENROUTER_USAGE_COST_INVALID');
  return micros;
}

export async function openRouterGenerationCostMicros(
  generationId: string,
  apiKey: string,
  signal: AbortSignal,
  fetcher: typeof fetch = fetch,
): Promise<{ model: string; costMicros: bigint }> {
  const normalizedApiKey = apiKey.trim();
  if (!normalizedApiKey) throw new Error('SDK_OPENROUTER_KEY_MISSING');
  if (!/^gen-[0-9A-Za-z-]{1,124}$/.test(generationId)) {
    throw new Error('SDK_OPENROUTER_GENERATION_ID_INVALID');
  }
  const response = await fetcher(
    `https://openrouter.ai/api/v1/generation?id=${encodeURIComponent(generationId)}`,
    {
      method: 'GET',
      headers: { authorization: `Bearer ${normalizedApiKey}`, accept: 'application/json' },
      cache: 'no-store',
      redirect: 'error',
      signal,
    },
  );
  if (!response.ok) throw new Error('SDK_OPENROUTER_USAGE_LOOKUP_FAILED');
  const { data } = generationSchema.parse(await response.json());
  if (data.id !== generationId) throw new Error('SDK_OPENROUTER_USAGE_ID_MISMATCH');
  return { model: data.model, costMicros: usdToMicrosCeiling(data.total_cost) };
}
