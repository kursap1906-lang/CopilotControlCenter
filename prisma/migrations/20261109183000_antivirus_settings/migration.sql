CREATE TABLE "AntivirusSettings" (
  "id" TEXT NOT NULL,
  "enabled" BOOLEAN NOT NULL DEFAULT true,
  "updatedAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "AntivirusSettings_pkey" PRIMARY KEY ("id")
);

INSERT INTO "AntivirusSettings" ("id", "enabled") VALUES ('global', true);
