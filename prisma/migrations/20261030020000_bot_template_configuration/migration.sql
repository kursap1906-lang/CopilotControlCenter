BEGIN;

ALTER TABLE "BotDefinition"
ADD COLUMN "template" JSONB NOT NULL DEFAULT '{}'::jsonb;

CREATE TABLE "BotDefinitionVersion" (
    "id" TEXT NOT NULL,
    "definitionId" TEXT NOT NULL,
    "version" INTEGER NOT NULL,
    "snapshot" JSONB NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "BotDefinitionVersion_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "BotDefinitionVersion_definitionId_version_key"
ON "BotDefinitionVersion"("definitionId", "version");

CREATE INDEX "BotDefinitionVersion_definitionId_createdAt_idx"
ON "BotDefinitionVersion"("definitionId", "createdAt");

ALTER TABLE "BotDefinitionVersion"
ADD CONSTRAINT "BotDefinitionVersion_definitionId_fkey"
FOREIGN KEY ("definitionId") REFERENCES "BotDefinition"("id")
ON DELETE CASCADE ON UPDATE CASCADE;

COMMIT;
