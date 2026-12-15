CREATE TABLE "TeamExecutionAttempt" (
    "id" TEXT NOT NULL,
    "executionId" TEXT NOT NULL,
    "taskId" TEXT NOT NULL,
    "itemKey" VARCHAR(50) NOT NULL,
    "attemptNumber" INTEGER NOT NULL,
    "status" VARCHAR(32) NOT NULL,
    "prompt" TEXT NOT NULL,
    "reviewPrompt" TEXT,
    "branch" TEXT NOT NULL,
    "baseSha" VARCHAR(40) NOT NULL,
    "resultSha" VARCHAR(40),
    "externalRunId" TEXT,
    "pullNumber" INTEGER,
    "reviewDecision" VARCHAR(16),
    "reviewReason" TEXT,
    "evidence" JSONB NOT NULL DEFAULT '{}',
    "startedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "finishedAt" TIMESTAMPTZ(6),
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "TeamExecutionAttempt_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "TeamExecutionAttempt_attemptNumber_check" CHECK ("attemptNumber" > 0)
);

CREATE UNIQUE INDEX "TeamExecutionAttempt_executionId_itemKey_attemptNumber_key"
    ON "TeamExecutionAttempt"("executionId", "itemKey", "attemptNumber");
CREATE INDEX "TeamExecutionAttempt_taskId_createdAt_idx"
    ON "TeamExecutionAttempt"("taskId", "createdAt");
CREATE INDEX "TeamExecutionAttempt_executionId_startedAt_idx"
    ON "TeamExecutionAttempt"("executionId", "startedAt");

ALTER TABLE "TeamExecutionAttempt"
    ADD CONSTRAINT "TeamExecutionAttempt_executionId_fkey"
    FOREIGN KEY ("executionId") REFERENCES "TeamExecution"("id")
    ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "TeamExecutionAttempt"
    ADD CONSTRAINT "TeamExecutionAttempt_taskId_fkey"
    FOREIGN KEY ("taskId") REFERENCES "ProjectTask"("id")
    ON DELETE RESTRICT ON UPDATE CASCADE;
