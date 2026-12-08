CREATE TABLE "TokenWallet" (
  "userId" TEXT PRIMARY KEY REFERENCES "User"("id") ON DELETE RESTRICT,
  "balanceMicros" BIGINT NOT NULL DEFAULT 0,
  "reservedMicros" BIGINT NOT NULL DEFAULT 0,
  "plan" TEXT,
  "grantMonth" VARCHAR(7),
  "grantedMicros" BIGINT NOT NULL DEFAULT 0,
  "updatedAt" TIMESTAMPTZ(6) NOT NULL,
  CONSTRAINT "TokenWallet_balance_check" CHECK ("balanceMicros" >= 0 AND "reservedMicros" >= 0 AND "reservedMicros" <= "balanceMicros"),
  CONSTRAINT "TokenWallet_plan_check" CHECK ("plan" IS NULL OR "plan" IN ('starter', 'pro', 'business'))
);
CREATE TABLE "TokenEntry" (
  "id" TEXT PRIMARY KEY,
  "userId" TEXT NOT NULL REFERENCES "User"("id") ON DELETE RESTRICT,
  "key" TEXT NOT NULL,
  "kind" TEXT NOT NULL,
  "amountMicros" BIGINT NOT NULL,
  "reservedDelta" BIGINT NOT NULL DEFAULT 0,
  "analysisId" TEXT,
  "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE UNIQUE INDEX "TokenEntry_userId_key_key" ON "TokenEntry"("userId", "key");
CREATE INDEX "TokenEntry_userId_createdAt_idx" ON "TokenEntry"("userId", "createdAt");
ALTER TABLE "AiAnalysis" ADD COLUMN "walletReservation" BOOLEAN NOT NULL DEFAULT false;
