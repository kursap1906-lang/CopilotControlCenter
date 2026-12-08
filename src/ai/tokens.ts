import type { FastifyInstance, FastifyRequest } from 'fastify';
import { z } from 'zod';
import type { Prisma, PrismaClient, TokenWallet } from '../generated/prisma/client.ts';
import { ApiError, parseRequest } from '../http/errors.ts';
import { analysisCostMicros, maximumPolicyOutputTokens } from './openai.ts';
import { ceilingAnalysisModel } from './models.ts';

export const microsPerToken = 1000;
export const tokenPlans = { starter: 1000, pro: 10000, business: 50000 } as const;
export const tokenTopups = [1000, 5000, 20000] as const;
const planSchema = z.enum(['starter', 'pro', 'business']);

export function tokensFromMicros(micros: number | bigint): number {
  const value = Number(micros);
  if (!Number.isSafeInteger(value)) throw new Error('Token balance exceeds the supported precision.');
  const exact = BigInt(value);
  const magnitude = exact < 0n ? -exact : exact;
  const rounded = (magnitude + BigInt(microsPerToken - 1)) / BigInt(microsPerToken);
  return Number(exact < 0n ? -rounded : rounded);
}

export function roundTokenMicrosUp(micros: number): number {
  if (!Number.isSafeInteger(micros) || micros < 0) throw new Error('Token cost must be a nonnegative safe integer.');
  const exact = BigInt(micros);
  const rounded = ((exact + BigInt(microsPerToken - 1)) / BigInt(microsPerToken)) * BigInt(microsPerToken);
  const value = Number(rounded);
  if (!Number.isSafeInteger(value)) throw new Error('Rounded token cost exceeds the supported precision.');
  return value;
}

export function monthlyGrant(alreadyGranted: bigint, targetTokens: number): bigint {
  const target = BigInt(targetTokens * microsPerToken);
  return target > alreadyGranted ? target - alreadyGranted : 0n;
}

export async function lockTokenWallet(tx: Prisma.TransactionClient, userId: string): Promise<void> {
  await tx.$queryRaw`SELECT "id" FROM "User" WHERE "id" = ${userId} FOR UPDATE`;
}

export async function renewTokenWallet(
  tx: Prisma.TransactionClient, userId: string, now = new Date(),
): Promise<TokenWallet> {
  let wallet = await tx.tokenWallet.upsert({ where: { userId }, create: { userId }, update: {} });
  const month = now.toISOString().slice(0, 7);
  if (wallet.grantMonth && month < wallet.grantMonth) throw new Error('Token subscription clock moved backwards.');
  const granted = wallet.grantMonth === month ? wallet.grantedMicros : 0n;
  const plan = wallet.plan === null ? null : planSchema.parse(wallet.plan);
  const grant = monthlyGrant(granted, plan ? tokenPlans[plan] : 0);
  if (wallet.grantMonth !== month || grant > 0n) {
    wallet = await tx.tokenWallet.update({ where: { userId }, data: {
      grantMonth: month, grantedMicros: granted + grant, balanceMicros: { increment: grant },
    } });
    if (grant > 0n) await tx.tokenEntry.create({ data: {
      userId, key: `subscription:${month}:${granted + grant}`, kind: 'TEST_SUBSCRIPTION', amountMicros: grant,
    } });
  }
  return wallet;
}

export async function reserveWalletTokens(
  tx: Prisma.TransactionClient, userId: string, analysisId: string, micros: number, now: Date,
): Promise<void> {
  await lockTokenWallet(tx, userId);
  const wallet = await renewTokenWallet(tx, userId, now);
  if (wallet.balanceMicros - wallet.reservedMicros < BigInt(micros)) {
    throw new ApiError(402, 'TOKENS_INSUFFICIENT', 'Za mało tokenów. Doładuj konto lub zmień subskrypcję w panelu konta po lewej stronie.');
  }
  await tx.tokenWallet.update({ where: { userId }, data: { reservedMicros: { increment: micros } } });
  await tx.tokenEntry.create({ data: {
    userId, key: `reserve:${analysisId}`, kind: 'RESERVATION', analysisId,
    amountMicros: 0, reservedDelta: micros,
  } });
}

export async function settleWalletTokens(
  tx: Prisma.TransactionClient, job: { id: string; userId: string; reservedCostMicros: number }, cost: number,
): Promise<void> {
  if (!Number.isSafeInteger(cost) || cost < 0 || cost > job.reservedCostMicros) {
    throw new Error('Token settlement must stay within the accepted reservation.');
  }
  await lockTokenWallet(tx, job.userId);
  const updated = await tx.tokenWallet.updateMany({
    where: { userId: job.userId, reservedMicros: { gte: job.reservedCostMicros }, balanceMicros: { gte: cost } },
    data: { reservedMicros: { decrement: job.reservedCostMicros }, balanceMicros: { decrement: cost } },
  });
  if (updated.count !== 1) throw new Error('Missing token reservation; settlement refused.');
  await tx.tokenEntry.create({ data: {
    userId: job.userId, key: `settle:${job.id}`, kind: cost ? 'AI_USAGE' : 'RELEASE', analysisId: job.id,
    amountMicros: -cost, reservedDelta: -job.reservedCostMicros,
  } });
}

export async function releaseWalletReservation(
  tx: Prisma.TransactionClient, job: { id: string; userId: string; reservedCostMicros: number }, releaseMicros: number,
): Promise<void> {
  if (!Number.isSafeInteger(releaseMicros) || releaseMicros < 0 || releaseMicros > job.reservedCostMicros) {
    throw new Error('Token reservation release must stay within the accepted reservation.');
  }
  if (releaseMicros === 0) return;
  await lockTokenWallet(tx, job.userId);
  const updated = await tx.tokenWallet.updateMany({
    where: { userId: job.userId, reservedMicros: { gte: job.reservedCostMicros } },
    data: { reservedMicros: { decrement: releaseMicros } },
  });
  if (updated.count !== 1) throw new Error('Missing token reservation; release refused.');
  await tx.tokenEntry.create({ data: {
    userId: job.userId, key: `uncertain-release:${job.id}`, kind: 'RELEASE', analysisId: job.id,
    amountMicros: 0, reservedDelta: -releaseMicros,
  } });
}

export function registerTokenRoutes(app: FastifyInstance, options: {
  prisma: PrismaClient;
  authenticate: (request: FastifyRequest, mutation: boolean) => Promise<string>;
}): void {
  const { prisma, authenticate } = options;
  app.get('/api/workspace/tokens/usage', async request => {
    const userId = await authenticate(request, false);
    const { before, beforeId } = parseRequest(z.object({
      before: z.iso.datetime().optional(), beforeId: z.string().max(100).default(''),
    }).strict(), request.query);
    const operations = await prisma.$queryRaw<{
      id: string; createdAt: Date; kind: string; status: string; title: string | null;
      model: string | null; inputTokens: number | null; outputTokens: number | null;
      cachedTokens: number | null; costMicros: bigint | null; chargedMicros: bigint | null;
      reservedMicros: bigint; errorCode: string | null;
    }[]>`
      SELECT * FROM (
        SELECT a."id", a."createdAt", a."kind"::text AS "kind", a."status"::text AS "status",
          p."name" AS "title", a."model", a."inputTokens", a."outputTokens", a."cachedTokens",
          a."estimatedCostMicros"::bigint AS "costMicros",
          CASE WHEN a."walletReservation" THEN a."estimatedCostMicros"::bigint ELSE NULL END AS "chargedMicros",
          CASE WHEN a."status" IN ('QUEUED', 'RUNNING', 'UNKNOWN')
            THEN a."reservedCostMicros"::bigint ELSE 0::bigint END AS "reservedMicros",
          a."errorCode"
        FROM "AiAnalysis" a LEFT JOIN "Project" p ON p."id" = a."projectId" AND p."userId" = a."userId"
        WHERE a."userId" = ${userId}
        UNION ALL
        SELECT e."id", e."createdAt",
          CASE WHEN v."targetType" = 'WorkspaceAssistant' THEN 'WORKSPACE_CHAT' ELSE e."kind" END,
          COALESCE(v."details"->>'status', 'COMPLETED'),
          b."name", v."details"->>'model',
          (v."details"->>'inputTokens')::int, (v."details"->>'outputTokens')::int,
          (v."details"->>'cachedTokens')::int, (v."details"->>'costMicros')::bigint,
          CASE WHEN e."kind" = 'RESERVATION' THEN NULL ELSE -e."amountMicros" END,
          CASE WHEN e."kind" = 'RESERVATION' THEN e."reservedDelta" ELSE 0::bigint END,
          NULL::text
        FROM "TokenEntry" e
        LEFT JOIN "AuditEvent" v ON v."id" = e."analysisId" AND v."userId" = e."userId"
        LEFT JOIN "BotDefinition" b ON b."id" = split_part(e."key", ':', 2) AND b."userId" = e."userId"
        WHERE e."userId" = ${userId} AND (
          e."amountMicros" < 0 OR (e."kind" = 'RELEASE' AND v."targetType" = 'WorkspaceAssistant')
          OR (e."kind" = 'RESERVATION' AND v."details"->>'status' IN ('RESERVED', 'RUNNING', 'UNKNOWN'))
        ) AND NOT EXISTS (SELECT 1 FROM "AiAnalysis" a WHERE a."id" = e."analysisId" AND a."userId" = e."userId")
      ) AS operations
      WHERE (${before ?? null}::timestamptz IS NULL
        OR ("createdAt", "id") < (${before ?? null}::timestamptz, ${beforeId}))
      ORDER BY "createdAt" DESC, "id" DESC LIMIT 31
    `;
    const page = operations.slice(0, 30);
    return {
      operations: page.map(operation => ({
        ...operation,
        costMicros: operation.costMicros === null ? null : Number(operation.costMicros),
        chargedMicros: undefined, reservedMicros: undefined,
        chargedTokens: operation.chargedMicros === null ? null : tokensFromMicros(operation.chargedMicros),
        providerCostTokens: operation.costMicros === null ? null : tokensFromMicros(operation.costMicros),
        reservedTokens: tokensFromMicros(operation.reservedMicros),
      })),
      next: operations.length > 30 ? {
        before: page.at(-1)!.createdAt.toISOString(), beforeId: page.at(-1)!.id,
      } : null,
    };
  });
  app.get('/api/workspace/tokens', async request => {
    const userId = await authenticate(request, false);
    return prisma.$transaction(async tx => {
      await lockTokenWallet(tx, userId);
      const wallet = await renewTokenWallet(tx, userId);
      const entries = await tx.tokenEntry.findMany({
        where: { userId }, orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: 30,
      });
      return {
        mode: 'TEST',
        balance: tokensFromMicros(wallet.balanceMicros),
        reserved: tokensFromMicros(wallet.reservedMicros),
        available: tokensFromMicros(wallet.balanceMicros - wallet.reservedMicros),
        plan: wallet.plan, grantMonth: wallet.grantMonth, granted: tokensFromMicros(wallet.grantedMicros),
        usdPerToken: 0.001, plans: tokenPlans, topups: tokenTopups,
        automationMaximumTokens: tokensFromMicros(analysisCostMicros(64000, 4096, 0, ceilingAnalysisModel)),
        batchMaximumTokens: tokensFromMicros(analysisCostMicros(272000, maximumPolicyOutputTokens, 0, ceilingAnalysisModel)),
        entries: entries.map(entry => ({
          id: entry.id, kind: entry.kind, amount: tokensFromMicros(entry.amountMicros),
          reservedDelta: tokensFromMicros(entry.reservedDelta), analysisId: entry.analysisId, createdAt: entry.createdAt,
        })),
      };
    });
  });
  app.post('/api/workspace/tokens/subscription', async request => {
    const userId = await authenticate(request, true);
    const { plan } = parseRequest(z.object({ plan: planSchema.nullable() }).strict(), request.body);
    await prisma.$transaction(async tx => {
      await lockTokenWallet(tx, userId);
      await tx.tokenWallet.upsert({ where: { userId }, create: { userId, plan }, update: { plan } });
      await renewTokenWallet(tx, userId);
      await tx.auditEvent.create({ data: {
        userId, action: 'TEST_TOKEN_SUBSCRIPTION_CHANGED', targetType: 'TokenWallet', targetId: userId,
        details: { plan, mode: 'TEST' },
      } });
    });
    return { plan, mode: 'TEST' };
  });
  app.post('/api/workspace/tokens/topups', async request => {
    const userId = await authenticate(request, true);
    const { tokens, requestKey } = parseRequest(z.object({
      tokens: z.union([z.literal(1000), z.literal(5000), z.literal(20000)]), requestKey: z.uuid(),
    }).strict(), request.body);
    await prisma.$transaction(async tx => {
      await lockTokenWallet(tx, userId);
      await renewTokenWallet(tx, userId);
      const key = `topup:${requestKey}`;
      const previous = await tx.tokenEntry.findUnique({ where: { userId_key: { userId, key } } });
      const amountMicros = BigInt(tokens * microsPerToken);
      if (previous) {
        if (previous.amountMicros !== amountMicros) throw new ApiError(409, 'TOKEN_REQUEST_KEY_CONFLICT', 'To doładowanie dotyczyło innego pakietu.');
        return;
      }
      await tx.tokenWallet.update({ where: { userId }, data: { balanceMicros: { increment: amountMicros } } });
      await tx.tokenEntry.create({ data: { userId, key, kind: 'TEST_TOPUP', amountMicros } });
      await tx.auditEvent.create({ data: {
        userId, action: 'TEST_TOKEN_TOPUP', targetType: 'TokenWallet', targetId: userId,
        details: { tokens, requestKey, mode: 'TEST' },
      } });
    });
    return { tokens, mode: 'TEST' };
  });
}
