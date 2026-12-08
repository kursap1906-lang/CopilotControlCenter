BEGIN;

CREATE TYPE "UserRole" AS ENUM ('USER', 'ADMIN');
ALTER TABLE "User" ADD COLUMN "role" "UserRole" NOT NULL DEFAULT 'USER';
ALTER TABLE "BotDefinition" ADD COLUMN "deletedAt" TIMESTAMPTZ(6);
ALTER TABLE "Project" ADD COLUMN "deletedAt" TIMESTAMPTZ(6);
ALTER TABLE "Team" ADD COLUMN "deletedAt" TIMESTAMPTZ(6);

CREATE INDEX "BotDefinition_deletedAt_idx" ON "BotDefinition"("deletedAt");
CREATE INDEX "Project_userId_deletedAt_updatedAt_idx" ON "Project"("userId", "deletedAt", "updatedAt");
CREATE INDEX "Team_userId_deletedAt_updatedAt_idx" ON "Team"("userId", "deletedAt", "updatedAt");

COMMIT;
