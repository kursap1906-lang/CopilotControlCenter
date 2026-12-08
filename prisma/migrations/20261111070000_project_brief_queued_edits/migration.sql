CREATE TABLE "ProjectBriefQueuedEdit" (
  "id" TEXT NOT NULL,
  "userId" TEXT NOT NULL,
  "projectId" TEXT NOT NULL,
  "analysisId" TEXT NOT NULL,
  "requestKey" UUID NOT NULL,
  "targetKind" VARCHAR(16) NOT NULL,
  "targetId" VARCHAR(100) NOT NULL,
  "message" TEXT NOT NULL,
  "status" VARCHAR(16) NOT NULL DEFAULT 'QUEUED',
  "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(6) NOT NULL,
  "finishedAt" TIMESTAMPTZ(6),
  CONSTRAINT "ProjectBriefQueuedEdit_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "ProjectBriefQueuedEdit_targetKind_check"
    CHECK ("targetKind" IN ('chapter', 'visuals', 'artwork')),
  CONSTRAINT "ProjectBriefQueuedEdit_status_check"
    CHECK ("status" IN ('QUEUED', 'RUNNING', 'COMPLETED', 'FAILED'))
);

CREATE UNIQUE INDEX "ProjectBriefQueuedEdit_userId_requestKey_key"
  ON "ProjectBriefQueuedEdit"("userId", "requestKey");
CREATE INDEX "ProjectBriefQueuedEdit_analysisId_status_createdAt_idx"
  ON "ProjectBriefQueuedEdit"("analysisId", "status", "createdAt");
CREATE INDEX "ProjectBriefQueuedEdit_projectId_createdAt_idx"
  ON "ProjectBriefQueuedEdit"("projectId", "createdAt");
ALTER TABLE "ProjectBriefQueuedEdit"
  ADD CONSTRAINT "ProjectBriefQueuedEdit_projectId_fkey"
  FOREIGN KEY ("projectId") REFERENCES "Project"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "ProjectBriefQueuedEdit"
  ADD CONSTRAINT "ProjectBriefQueuedEdit_analysisId_fkey"
  FOREIGN KEY ("analysisId") REFERENCES "AiAnalysis"("id") ON DELETE CASCADE ON UPDATE CASCADE;
