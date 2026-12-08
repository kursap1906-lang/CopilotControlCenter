BEGIN;

CREATE TYPE "BotTaskFeedbackRating" AS ENUM ('UP', 'DOWN');

CREATE TABLE "BotProfileMetric" (
    "fingerprint" VARCHAR(64) NOT NULL,
    "usageCount" INTEGER NOT NULL DEFAULT 0,
    "positiveFeedbackCount" INTEGER NOT NULL DEFAULT 0,
    "negativeFeedbackCount" INTEGER NOT NULL DEFAULT 0,
    "recentRatings" TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
    "testDueSince" TIMESTAMPTZ(6),
    "lastAssessmentUsageCount" INTEGER NOT NULL DEFAULT 0,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,
    CONSTRAINT "BotProfileMetric_pkey" PRIMARY KEY ("fingerprint")
);

CREATE TABLE "BotTaskUsage" (
    "taskKey" VARCHAR(64) NOT NULL,
    "profileFingerprint" VARCHAR(64) NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "BotTaskUsage_pkey" PRIMARY KEY ("taskKey")
);

CREATE TABLE "BotTaskFeedback" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "taskId" TEXT NOT NULL,
    "botId" TEXT NOT NULL,
    "profileFingerprint" VARCHAR(64) NOT NULL,
    "rating" "BotTaskFeedbackRating" NOT NULL,
    "reason" TEXT,
    "logs" JSONB,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "expiresAt" TIMESTAMPTZ(6) NOT NULL,
    CONSTRAINT "BotTaskFeedback_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "BotTaskFeedback_taskId_botId_key"
ON "BotTaskFeedback"("taskId", "botId");
CREATE INDEX "BotTaskFeedback_profileFingerprint_createdAt_idx"
ON "BotTaskFeedback"("profileFingerprint", "createdAt");
CREATE INDEX "BotTaskFeedback_expiresAt_idx"
ON "BotTaskFeedback"("expiresAt");
CREATE INDEX "BotTaskUsage_profileFingerprint_createdAt_idx"
ON "BotTaskUsage"("profileFingerprint", "createdAt");

ALTER TABLE "BotTaskFeedback"
ADD CONSTRAINT "BotTaskFeedback_userId_fkey"
FOREIGN KEY ("userId") REFERENCES "User"("id")
ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "BotTaskFeedback"
ADD CONSTRAINT "BotTaskFeedback_taskId_fkey"
FOREIGN KEY ("taskId") REFERENCES "ProjectTask"("id")
ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "BotTaskFeedback"
ADD CONSTRAINT "BotTaskFeedback_botId_fkey"
FOREIGN KEY ("botId") REFERENCES "Bot"("id")
ON DELETE RESTRICT ON UPDATE CASCADE;

COMMIT;
