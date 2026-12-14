ALTER TABLE "ProjectTask"
  ADD COLUMN "parentTaskId" TEXT,
  ADD COLUMN "subtaskNumber" INTEGER,
  ADD COLUMN "executionPrompt" TEXT;

ALTER TABLE "ProjectTask"
  ADD CONSTRAINT "ProjectTask_parentTaskId_fkey"
  FOREIGN KEY ("parentTaskId") REFERENCES "ProjectTask"("id")
  ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "ProjectTask"
  ADD CONSTRAINT "ProjectTask_subtask_identity_check"
  CHECK (
    ("parentTaskId" IS NULL AND "subtaskNumber" IS NULL) OR
    ("parentTaskId" IS NOT NULL AND "subtaskNumber" IS NOT NULL AND "subtaskNumber" > 0)
  );

CREATE UNIQUE INDEX "ProjectTask_parentTaskId_subtaskNumber_key"
  ON "ProjectTask"("parentTaskId", "subtaskNumber");
