BEGIN;

ALTER TABLE "BotDefinition"
  ADD COLUMN "isOfficial" BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN "isPublic" BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN "sourceDefinitionId" TEXT,
  ADD COLUMN "sourceAuthorId" TEXT;

-- Preserve the existing prepared catalog; new user creations are custom.
UPDATE "BotDefinition" SET "isOfficial" = true;
CREATE INDEX "BotDefinition_isPublic_updatedAt_idx" ON "BotDefinition"("isPublic", "updatedAt");
CREATE UNIQUE INDEX "BotDefinition_userId_sourceDefinitionId_key" ON "BotDefinition"("userId", "sourceDefinitionId");

CREATE TABLE "CustomBotElement" (
  "id" TEXT NOT NULL,
  "userId" TEXT NOT NULL,
  "kind" TEXT NOT NULL,
  "name" TEXT NOT NULL,
  "category" TEXT NOT NULL,
  "content" JSONB NOT NULL,
  "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "CustomBotElement_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "CustomBotElement_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX "CustomBotElement_userId_kind_idx" ON "CustomBotElement"("userId", "kind");

COMMIT;
