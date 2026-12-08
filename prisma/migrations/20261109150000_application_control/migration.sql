CREATE TABLE "ApplicationControl" (
  "projectId" TEXT PRIMARY KEY,
  "teamId" TEXT,
  "enabled" BOOLEAN NOT NULL DEFAULT false,
  "intervalMinutes" INTEGER NOT NULL DEFAULT 1440 CHECK ("intervalMinutes" BETWEEN 5 AND 10080),
  "tokenHash" TEXT,
  "nextReviewAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "lastReviewAt" TIMESTAMPTZ(6),
  "lastError" TEXT,
  "leaseUntil" TIMESTAMPTZ(6),
  "updatedAt" TIMESTAMPTZ(6) NOT NULL,
  FOREIGN KEY ("projectId") REFERENCES "Project"("id") ON DELETE RESTRICT,
  FOREIGN KEY ("teamId") REFERENCES "Team"("id") ON DELETE SET NULL
);
CREATE UNIQUE INDEX "ApplicationControl_tokenHash_key" ON "ApplicationControl"("tokenHash");
CREATE INDEX "ApplicationControl_enabled_nextReviewAt_idx" ON "ApplicationControl"("enabled", "nextReviewAt");
CREATE TABLE "ApplicationIncident" (
  "id" TEXT PRIMARY KEY,
  "projectId" TEXT NOT NULL REFERENCES "Project"("id") ON DELETE RESTRICT,
  "fingerprint" TEXT NOT NULL,
  "kind" TEXT NOT NULL,
  "severity" TEXT NOT NULL,
  "priority" INTEGER NOT NULL,
  "status" TEXT NOT NULL DEFAULT 'OPEN',
  "title" TEXT NOT NULL,
  "report" JSONB NOT NULL,
  "occurrences" INTEGER NOT NULL DEFAULT 1,
  "plannedOccurrences" INTEGER,
  "milestoneId" TEXT,
  "executionId" TEXT,
  "verification" JSONB,
  "firstSeenAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "lastSeenAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "resolvedAt" TIMESTAMPTZ(6)
);
CREATE UNIQUE INDEX "ApplicationIncident_projectId_fingerprint_key" ON "ApplicationIncident"("projectId", "fingerprint");
CREATE INDEX "ApplicationIncident_projectId_status_priority_firstSeenAt_idx" ON "ApplicationIncident"("projectId", "status", "priority", "firstSeenAt");
CREATE TABLE "ApplicationEvent" (
  "id" TEXT PRIMARY KEY,
  "projectId" TEXT NOT NULL REFERENCES "Project"("id") ON DELETE RESTRICT,
  "eventId" TEXT NOT NULL,
  "incidentId" TEXT NOT NULL REFERENCES "ApplicationIncident"("id") ON DELETE RESTRICT,
  "report" JSONB NOT NULL,
  "receivedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE UNIQUE INDEX "ApplicationEvent_projectId_eventId_key" ON "ApplicationEvent"("projectId", "eventId");
CREATE INDEX "ApplicationEvent_projectId_receivedAt_id_idx" ON "ApplicationEvent"("projectId", "receivedAt", "id");
