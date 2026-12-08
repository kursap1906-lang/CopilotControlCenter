BEGIN;

CREATE TABLE "ProjectResearchSource" (
    "id" TEXT NOT NULL,
    "projectId" TEXT NOT NULL,
    "title" VARCHAR(300) NOT NULL,
    "url" TEXT NOT NULL,
    "licenseId" VARCHAR(32),
    "licenseUrl" TEXT,
    "creator" VARCHAR(200),
    "excerpt" TEXT,
    "attribution" TEXT,
    "embedding" JSONB,
    "licenseStatus" VARCHAR(32) NOT NULL DEFAULT 'NOT_CHECKED',
    "retentionAllowed" BOOLEAN NOT NULL DEFAULT false,
    "retentionErrorCode" VARCHAR(80),
    "licenseCheckedAt" TIMESTAMPTZ(6),
    "licenseErrorCode" VARCHAR(80),
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,
    CONSTRAINT "ProjectResearchSource_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "ProjectResearchSource_projectId_url_key"
ON "ProjectResearchSource"("projectId", "url");

CREATE INDEX "ProjectResearchSource_projectId_licenseStatus_updatedAt_idx"
ON "ProjectResearchSource"("projectId", "licenseStatus", "updatedAt");

ALTER TABLE "ProjectResearchSource"
ADD CONSTRAINT "ProjectResearchSource_projectId_fkey"
FOREIGN KEY ("projectId") REFERENCES "Project"("id")
ON DELETE RESTRICT ON UPDATE CASCADE;

COMMIT;
