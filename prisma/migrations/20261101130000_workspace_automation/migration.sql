ALTER TABLE "User"
ADD COLUMN "workspaceAutomation" JSONB NOT NULL DEFAULT '{}'::jsonb;
