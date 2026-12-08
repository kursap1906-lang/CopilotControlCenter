import { z } from 'zod';
import { quotaSchema } from './metadata.ts';

export type AccountQuotaState = 'available' | 'exhausted' | 'unknown';

const quotaTypes = new Set(['ai_credits', 'premium_requests']);
const accountMetadataSchema = z.object({
  status: z.string(),
  fetchedAt: z.date().nullable(),
  quota: z.unknown(),
});

export function classifyAccountQuota(value: unknown): AccountQuotaState {
  const parsed = quotaSchema.safeParse(value);
  if (!parsed.success) return 'unknown';
  const snapshots = Object.entries(parsed.data.quotaSnapshots)
    .filter(([name]) => quotaTypes.has(name))
    .map(([, snapshot]) => snapshot);
  if (!snapshots.length) return 'unknown';
  return snapshots.some((snapshot) =>
    snapshot.isUnlimitedEntitlement ||
    snapshot.entitlementRequests === -1 ||
    (snapshot.remainingPercentage > 0 &&
      (snapshot.entitlementRequests < 0 ||
        snapshot.usedRequests < snapshot.entitlementRequests)),
  ) ? 'available' : 'exhausted';
}

export function freshAccountQuotaState(
  value: unknown,
  now = new Date(),
  maxAgeMs = 5 * 60_000,
): AccountQuotaState | null {
  const metadata = accountMetadataSchema.safeParse(value);
  if (!metadata.success || metadata.data.status !== 'READY' || !metadata.data.fetchedAt) {
    return null;
  }
  const age = now.getTime() - metadata.data.fetchedAt.getTime();
  if (age < 0 || age > maxAgeMs) return null;
  return classifyAccountQuota(metadata.data.quota);
}

export class TaskRunFailure extends Error {
  readonly code: string;

  constructor(
    code: string,
    message: string,
  ) {
    super(message);
    this.name = 'TaskRunFailure';
    this.code = code;
  }
}
