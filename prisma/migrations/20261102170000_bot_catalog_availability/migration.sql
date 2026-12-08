CREATE TABLE "BotCatalogAvailability" (
  "id" TEXT NOT NULL,
  "overrides" JSONB NOT NULL DEFAULT '{}'::jsonb,
  "updatedAt" TIMESTAMPTZ(6) NOT NULL,
  CONSTRAINT "BotCatalogAvailability_pkey" PRIMARY KEY ("id")
);

INSERT INTO "BotCatalogAvailability" ("id", "overrides", "updatedAt")
VALUES ('global', '{}'::jsonb, NOW());
