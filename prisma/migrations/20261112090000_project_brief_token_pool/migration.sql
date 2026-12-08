CREATE TABLE "ProjectBriefTokenPool" (
  "id" TEXT PRIMARY KEY,
  "userId" TEXT NOT NULL REFERENCES "User"("id") ON DELETE RESTRICT,
  "projectId" TEXT NOT NULL REFERENCES "Project"("id") ON DELETE RESTRICT,
  "approvedMicros" BIGINT NOT NULL,
  "availableMicros" BIGINT NOT NULL DEFAULT 0,
  "closedAt" TIMESTAMPTZ(6),
  "updatedAt" TIMESTAMPTZ(6) NOT NULL,
  CONSTRAINT "ProjectBriefTokenPool_amount_check" CHECK (
    "approvedMicros" >= 0 AND "availableMicros" >= 0 AND "availableMicros" <= "approvedMicros"
  )
);
CREATE INDEX "ProjectBriefTokenPool_userId_projectId_idx" ON "ProjectBriefTokenPool"("userId", "projectId");
ALTER TABLE "AiAnalysis" ADD COLUMN "briefTokenPoolId" TEXT REFERENCES "ProjectBriefTokenPool"("id") ON DELETE RESTRICT;
