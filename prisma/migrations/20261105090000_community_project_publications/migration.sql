CREATE TABLE "CommunityProjectPublication" (
    "id" TEXT NOT NULL,
    "ownerId" TEXT NOT NULL,
    "projectId" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "summary" TEXT NOT NULL DEFAULT '',
    "kind" VARCHAR(32) NOT NULL,
    "listingType" VARCHAR(32) NOT NULL,
    "document" JSONB NOT NULL,
    "sections" JSONB NOT NULL DEFAULT '{}',
    "snapshot" JSONB NOT NULL DEFAULT '{}',
    "documents" JSONB NOT NULL DEFAULT '[]',
    "demo" JSONB,
    "tags" TEXT[] DEFAULT ARRAY[]::TEXT[],
    "scanStatus" VARCHAR(32) NOT NULL,
    "scanResults" JSONB NOT NULL DEFAULT '[]',
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "CommunityProjectPublication_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "CommunityMedia" (
    "id" TEXT NOT NULL,
    "ownerId" TEXT NOT NULL,
    "publicationId" TEXT,
    "filename" TEXT NOT NULL,
    "mimeType" VARCHAR(100) NOT NULL,
    "sizeBytes" INTEGER NOT NULL,
    "sha256" VARCHAR(64) NOT NULL,
    "content" BYTEA NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CommunityMedia_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "CommunityProjectPublication_ownerId_projectId_key" ON "CommunityProjectPublication"("ownerId", "projectId");
CREATE INDEX "CommunityProjectPublication_updatedAt_idx" ON "CommunityProjectPublication"("updatedAt");
CREATE INDEX "CommunityMedia_ownerId_createdAt_idx" ON "CommunityMedia"("ownerId", "createdAt");
CREATE INDEX "CommunityMedia_publicationId_idx" ON "CommunityMedia"("publicationId");

ALTER TABLE "CommunityProjectPublication" ADD CONSTRAINT "CommunityProjectPublication_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "CommunityProjectPublication" ADD CONSTRAINT "CommunityProjectPublication_projectId_fkey" FOREIGN KEY ("projectId") REFERENCES "Project"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "CommunityMedia" ADD CONSTRAINT "CommunityMedia_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "CommunityMedia" ADD CONSTRAINT "CommunityMedia_publicationId_fkey" FOREIGN KEY ("publicationId") REFERENCES "CommunityProjectPublication"("id") ON DELETE SET NULL ON UPDATE CASCADE;
