ALTER TABLE "User"
  ADD COLUMN "lockedAt" TIMESTAMPTZ(6),
  ADD COLUMN "lockedReason" TEXT;

CREATE INDEX "User_role_lockedAt_idx" ON "User"("role", "lockedAt");
