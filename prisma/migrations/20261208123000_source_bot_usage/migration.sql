CREATE TABLE "TaskRunUsage" (
    "eventId" UUID NOT NULL,
    "runId" TEXT NOT NULL,
    "accountId" TEXT NOT NULL,
    "model" VARCHAR(200) NOT NULL,
    "agentId" VARCHAR(200),
    "inputTokens" INTEGER,
    "outputTokens" INTEGER,
    "cacheReadTokens" INTEGER,
    "cacheWriteTokens" INTEGER,
    "billingMultiplier" DOUBLE PRECISION,
    "occurredAt" TIMESTAMPTZ(6) NOT NULL,
    CONSTRAINT "TaskRunUsage_pkey" PRIMARY KEY ("eventId"),
    CONSTRAINT "TaskRunUsage_runId_fkey" FOREIGN KEY ("runId") REFERENCES "TaskRun"("id") ON DELETE CASCADE ON UPDATE CASCADE
);
CREATE INDEX "TaskRunUsage_runId_occurredAt_idx" ON "TaskRunUsage"("runId", "occurredAt");
