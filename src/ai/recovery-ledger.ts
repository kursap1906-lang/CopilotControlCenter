import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { lockTokenWallet, roundTokenMicrosUp, settleWalletTokens } from './tokens.ts';
import type { RecoveryProgress } from './recovery.ts';

type RecoveryParent = {
  id: string;
  userId: string;
  reservedCostMicros: number;
  leaseToken?: string | null;
};

// Transfer part of an approved reservation without reserving any additional wallet funds.
export async function splitRecoveryReservation(
  prisma: PrismaClient, parent: RecoveryParent,
  details: { model: string; micros: number; reason: string }, uncertain: boolean,
): Promise<void> {
  const amount = roundTokenMicrosUp(details.micros);
  if (amount > parent.reservedCostMicros) {
    throw new ApiError(402, 'AI_RECOVERY_TOKENS_REQUIRED', 'Zatwierdzona pula nie wystarcza na kolejną próbę. Zachowano postęp i rezerwacje.');
  }
  await prisma.$transaction(async tx => {
    if (parent.leaseToken) await tx.$queryRaw`SELECT 1 AS locked FROM pg_advisory_xact_lock(10626001900::bigint)`;
    await lockTokenWallet(tx, parent.userId);
    if (parent.leaseToken) {
      const changed = await tx.aiAnalysis.updateMany({
        where: { id: parent.id, userId: parent.userId, status: 'RUNNING', leaseToken: parent.leaseToken,
          reservedCostMicros: parent.reservedCostMicros },
        data: { reservedCostMicros: { decrement: amount } },
      });
      if (changed.count !== 1) throw new ApiError(409, 'AI_LEASE_LOST', 'Zadanie utraciło dzierżawę wykonawcy.');
      const job = await tx.aiAnalysis.findUniqueOrThrow({ where: { id: parent.id }, select: { budgetMonth: true } });
      await tx.aiBudgetPeriod.update({ where: { month: job.budgetMonth }, data: {
        reservedMicros: { decrement: amount },
        ...(uncertain ? {} : { spentMicros: { increment: details.micros } }),
      } });
    } else {
      const event = await tx.auditEvent.findUniqueOrThrow({ where: { id: parent.id } });
      const stored = z.record(z.string(), z.json()).parse(event.details);
      if (stored.status !== 'RUNNING' || stored.reservedCostMicros !== parent.reservedCostMicros) {
        throw new ApiError(409, 'AI_RECOVERY_STATE_CHANGED', 'Stan rezerwacji zmienił się. Nie ponowiono wywołania.');
      }
      await tx.auditEvent.update({ where: { id: parent.id }, data: {
        details: { ...stored, reservedCostMicros: parent.reservedCostMicros - amount },
      } });
    }
    const id = randomUUID();
    await tx.auditEvent.create({ data: {
      id, userId: parent.userId, action: 'AI_RECOVERY_ATTEMPT', targetType: 'AiRecovery', targetId: parent.id,
      details: { status: uncertain ? 'UNKNOWN' : 'COMPLETED', model: details.model,
        reservedCostMicros: uncertain ? amount : 0, costMicros: uncertain ? null : details.micros,
        reason: details.reason, parentId: parent.id },
    } });
    await tx.tokenEntry.create({ data: {
      userId: parent.userId, key: `recovery-transfer:${id}`, kind: 'RELEASE', analysisId: parent.id,
      amountMicros: 0, reservedDelta: -amount,
    } });
    await tx.tokenEntry.create({ data: {
      userId: parent.userId, key: `reserve:${id}`, kind: 'RESERVATION', analysisId: id,
      amountMicros: 0, reservedDelta: amount,
    } });
    if (!uncertain) await settleWalletTokens(tx, { id, userId: parent.userId, reservedCostMicros: amount }, amount);
  });
  parent.reservedCostMicros -= amount;
}

export async function saveRecoveryProgress(
  prisma: Pick<PrismaClient, 'auditEvent'>, userId: string, operationId: string, scope: 'analysis' | 'chat',
  details: RecoveryProgress | { state: 'completed' },
): Promise<void> {
  const data = { ...details, scope, operationId };
  await prisma.auditEvent.upsert({
    where: { id: `ai-recovery:${operationId}` },
    create: { id: `ai-recovery:${operationId}`, userId, action: 'AI_RECOVERY_PROGRESS',
      targetType: 'AiRecovery', targetId: operationId, details: data },
    update: { details: data, createdAt: new Date() },
  });
}
