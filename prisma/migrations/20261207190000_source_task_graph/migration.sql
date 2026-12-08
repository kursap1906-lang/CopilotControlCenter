ALTER TABLE "ProjectTask"
  ADD COLUMN "canvasPosition" JSONB;

ALTER TABLE "TaskDependency"
  ADD COLUMN "outputPort" VARCHAR(100) NOT NULL DEFAULT 'Wyjście',
  ADD COLUMN "inputPort" VARCHAR(100) NOT NULL DEFAULT 'Wejście';

UPDATE "ProjectTask"
SET "inputs" = ARRAY['Wejście']::TEXT[]
WHERE "isStart" = FALSE AND cardinality("inputs") = 0;

UPDATE "ProjectTask"
SET "outputs" = ARRAY['Start']::TEXT[]
WHERE "isStart" = TRUE AND cardinality("outputs") = 0;

UPDATE "ProjectTask"
SET "outputs" = ARRAY['Wyjście']::TEXT[]
WHERE "isStart" = FALSE AND cardinality("outputs") = 0;

UPDATE "TaskDependency" dependency
SET
  "outputPort" = COALESCE(
    (SELECT task."outputs"[1] FROM "ProjectTask" task WHERE task."id" = dependency."dependsOnTaskId"),
    'Wyjście'
  ),
  "inputPort" = COALESCE(
    (SELECT task."inputs"[1] FROM "ProjectTask" task WHERE task."id" = dependency."taskId"),
    'Wejście'
  );
