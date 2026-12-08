import { randomUUID } from 'node:crypto';
import type { AiAnalysis, Prisma } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { lockTokenWallet, roundTokenMicrosUp } from './tokens.ts';

// Callers take the analysis-budget lock before the wallet lock, including reset/delete.
export async function lockBriefTokenBudget(tx: Prisma.TransactionClient): Promise<void> {
  await tx.$queryRaw`SELECT 1 AS locked FROM pg_advisory_xact_lock(10626001900::bigint)`;
}

async function changePoolWallet(
  tx: Prisma.TransactionClient, userId: string, poolId: string, delta: bigint,
): Promise<void> {
  if (delta === 0n) return;
  await lockTokenWallet(tx, userId);
  const updated = await tx.tokenWallet.updateMany({
    where: { userId, ...(delta < 0n ? { reservedMicros: { gte: -delta } } : {}) },
    data: { reservedMicros: { increment: delta } },
  });
  if (updated.count !== 1) throw new Error('Document token pool reservation is missing.');
  await tx.tokenEntry.create({ data: {
    userId, key: `brief-pool:${poolId}:${randomUUID()}`,
    kind: delta > 0n ? 'RESERVATION' : 'RELEASE', amountMicros: 0, reservedDelta: delta,
  } });
}

export async function allocateBriefTokenPool(
  tx: Prisma.TransactionClient,
  input: { userId: string; projectId: string; specificationId: string; approvedMicros: number },
): Promise<{ poolId: string; costLimit: number }> {
  const approvedMicros = BigInt(input.approvedMicros);
  const specification = await tx.aiAnalysis.findFirst({
    where: { id: input.specificationId, userId: input.userId, projectId: input.projectId,
      kind: 'PROJECT_BRIEF_SPECIFICATION', status: 'COMPLETED' },
  });
  if (!specification || specification.estimatedCostMicros === null) {
    throw new ApiError(409, 'PROJECT_BRIEF_SPECIFICATION_COST_UNKNOWN', 'Nie potwierdzono kosztu specyfikacji.');
  }
  let pool = await tx.projectBriefTokenPool.findUnique({ where: { id: input.specificationId } });
  if (pool && (pool.userId !== input.userId || pool.projectId !== input.projectId)) {
    throw new Error('Document token pool ownership mismatch.');
  }
  let funding: bigint;
  const attempts = await tx.aiAnalysis.findMany({ where: {
    userId: input.userId, projectId: input.projectId, kind: 'PROJECT_BRIEF',
    inputContext: { path: ['approvedSpecificationId'], equals: input.specificationId },
  } });
  const committed = attempts.reduce((sum, attempt) => {
    const result = attempt.result && typeof attempt.result === 'object' && !Array.isArray(attempt.result)
      ? attempt.result as Record<string, unknown> : {};
    const progress = result.projectBriefProgress && typeof result.projectBriefProgress === 'object' &&
        !Array.isArray(result.projectBriefProgress)
      ? result.projectBriefProgress as Record<string, unknown> : {};
    const savedCost = typeof progress.costMicros === 'number' ? progress.costMicros : 0;
    return sum + BigInt(roundTokenMicrosUp(Math.max(attempt.estimatedCostMicros ?? 0, savedCost)));
  }, BigInt(roundTokenMicrosUp(specification.estimatedCostMicros)));
  if (approvedMicros <= committed) {
    throw new ApiError(409, 'PROJECT_BRIEF_BUDGET_TOO_LOW',
      `Całkowita pula musi być większa niż dotychczasowe zużycie (${(committed + 999n) / 1000n} tokenów).`);
  }
  if (!pool || pool.closedAt) {
    funding = approvedMicros - committed;
  } else {
    if (approvedMicros < pool.approvedMicros) {
      throw new ApiError(409, 'PROJECT_BRIEF_BUDGET_DECREASE',
        'Nowa pula nie może być mniejsza od aktualnie przypisanej.');
    }
    funding = approvedMicros - pool.approvedMicros;
  }
  const wallet = await tx.tokenWallet.findUniqueOrThrow({ where: { userId: input.userId } });
  if (funding > wallet.balanceMicros - wallet.reservedMicros) {
    throw new ApiError(402, 'TOKENS_INSUFFICIENT',
      'Saldo nie wystarcza na przypisanie zatwierdzonej puli do dokumentu. Nie pobrano częściowej kwoty.');
  }
  await changePoolWallet(tx, input.userId, input.specificationId, funding);
  pool = await tx.projectBriefTokenPool.upsert({
    where: { id: input.specificationId },
    create: { id: input.specificationId, userId: input.userId, projectId: input.projectId,
      approvedMicros, availableMicros: funding },
    update: { approvedMicros, closedAt: null, availableMicros: { increment: funding } },
  });
  const costLimit = Number(pool.availableMicros);
  if (!Number.isSafeInteger(costLimit) || costLimit > 2_147_483_647) {
    throw new ApiError(409, 'AI_RESERVATION_OUT_OF_RANGE', 'Pula dokumentu przekracza zakres pojedynczej próby.');
  }
  if (costLimit <= 0) throw new ApiError(409, 'PROJECT_BRIEF_CONTINUATION_REQUIRED',
    'Brak niewykorzystanej puli dokumentu. Zatwierdź dodatkowe tokeny.');
  await tx.projectBriefTokenPool.update({
    where: { id: pool.id }, data: { availableMicros: { decrement: costLimit } },
  });
  return { poolId: pool.id, costLimit };
}

export async function returnBriefTokenPool(
  tx: Prisma.TransactionClient, job: Pick<AiAnalysis, 'userId' | 'briefTokenPoolId'>, unusedMicros: number,
): Promise<void> {
  if (!job.briefTokenPoolId || unusedMicros === 0) return;
  const pool = await tx.projectBriefTokenPool.findUniqueOrThrow({ where: { id: job.briefTokenPoolId } });
  if (pool.closedAt) return;
  await changePoolWallet(tx, job.userId, pool.id, BigInt(unusedMicros));
  await tx.projectBriefTokenPool.update({
    where: { id: pool.id }, data: { availableMicros: { increment: unusedMicros } },
  });
}

export async function closeBriefTokenPools(
  tx: Prisma.TransactionClient, userId: string, projectId: string, poolId?: string,
): Promise<void> {
  await lockBriefTokenBudget(tx);
  const pools = await tx.projectBriefTokenPool.findMany({
    where: { userId, projectId, closedAt: null, ...(poolId ? { id: poolId } : {}) },
  });
  for (const pool of pools) {
    await changePoolWallet(tx, userId, pool.id, -pool.availableMicros);
    await tx.projectBriefTokenPool.update({
      where: { id: pool.id }, data: { availableMicros: 0, closedAt: new Date() },
    });
  }
}
