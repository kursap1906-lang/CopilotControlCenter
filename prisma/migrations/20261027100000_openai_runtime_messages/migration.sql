ALTER TYPE "AiAnalysisKind" ADD VALUE 'TEAM_COORDINATION';
ALTER TABLE "AiAnalysis" ADD COLUMN "inputContext" JSONB;
ALTER TABLE "Team" ADD COLUMN "leaderProvider" TEXT NOT NULL DEFAULT 'GITHUB'
  CHECK ("leaderProvider" IN ('GITHUB', 'OPENAI'));
ALTER TABLE "AiAnalysis"
  ADD COLUMN "inputTokenLimit" INTEGER NOT NULL DEFAULT 272000,
  ADD COLUMN "outputTokenLimit" INTEGER NOT NULL DEFAULT 16384;
CREATE TABLE "AiCostPolicy" (
  "userId" TEXT PRIMARY KEY REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
  "monthlyBudgetMicros" INTEGER NOT NULL DEFAULT 10000000 CHECK ("monthlyBudgetMicros" BETWEEN 0 AND 10000000),
  "monthlyCallLimit" INTEGER NOT NULL DEFAULT 100 CHECK ("monthlyCallLimit" BETWEEN 1 AND 1000),
  "inputTokenLimit" INTEGER NOT NULL DEFAULT 272000 CHECK ("inputTokenLimit" BETWEEN 1000 AND 272000),
  "outputTokenLimit" INTEGER NOT NULL DEFAULT 16384 CHECK ("outputTokenLimit" BETWEEN 256 AND 16384),
  "complexModelEnabled" BOOLEAN NOT NULL DEFAULT FALSE,
  "updatedAt" TIMESTAMPTZ(6) NOT NULL
);
ALTER TABLE "ProjectTask" ADD COLUMN "fileScopes" TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[];
ALTER TABLE "WorkSchedule" ADD COLUMN "exceptions" JSONB NOT NULL DEFAULT '[]';
ALTER TABLE "BotWorkSchedule" ADD COLUMN "exceptions" JSONB NOT NULL DEFAULT '[]';
ALTER TABLE "AiAnalysis" DROP CONSTRAINT "AiAnalysis_scope_check";
ALTER TABLE "AiAnalysis" ADD CONSTRAINT "AiAnalysis_scope_check" CHECK (
  ("kind"::text IN ('TEAM_TASKS', 'TEAM_COORDINATION') AND "projectId" IS NOT NULL AND "teamId" IS NOT NULL)
  OR ("kind"::text = 'REPOSITORY_CONTEXT' AND "projectId" IS NOT NULL AND "teamId" IS NULL)
  OR ("kind"::text = 'DIAGNOSTIC' AND "projectId" IS NULL AND "teamId" IS NULL)
);
ALTER TABLE "BotMessage"
  ADD COLUMN "teamId" TEXT,
  ADD COLUMN "executionId" TEXT,
  ADD COLUMN "recipientBotId" TEXT,
  ADD COLUMN "taskId" TEXT,
  ADD COLUMN "eventKey" TEXT,
  ADD COLUMN "payload" JSONB;
CREATE UNIQUE INDEX "BotMessage_eventKey_key" ON "BotMessage"("eventKey");
CREATE INDEX "BotMessage_teamId_createdAt_idx" ON "BotMessage"("teamId", "createdAt");
