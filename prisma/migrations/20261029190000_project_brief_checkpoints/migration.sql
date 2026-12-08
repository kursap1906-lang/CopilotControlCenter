CREATE TABLE "ProjectBriefCheckpoint" (
    "id" TEXT NOT NULL,
    "analysisId" TEXT NOT NULL,
    "checkpointKey" VARCHAR(100) NOT NULL,
    "phase" VARCHAR(32) NOT NULL,
    "inputHash" VARCHAR(64) NOT NULL,
    "result" JSONB NOT NULL,
    "costMicros" INTEGER NOT NULL DEFAULT 0,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "ProjectBriefCheckpoint_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "ProjectBriefCheckpoint_analysisId_checkpointKey_key"
ON "ProjectBriefCheckpoint"("analysisId", "checkpointKey");

CREATE INDEX "ProjectBriefCheckpoint_analysisId_phase_idx"
ON "ProjectBriefCheckpoint"("analysisId", "phase");

ALTER TABLE "ProjectBriefCheckpoint"
ADD CONSTRAINT "ProjectBriefCheckpoint_analysisId_fkey"
FOREIGN KEY ("analysisId") REFERENCES "AiAnalysis"("id")
ON DELETE CASCADE ON UPDATE CASCADE;
