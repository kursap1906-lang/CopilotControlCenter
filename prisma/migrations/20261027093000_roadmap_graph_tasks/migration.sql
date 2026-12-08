ALTER TABLE "ProjectTask"
  ADD COLUMN "milestoneId" VARCHAR(50),
  ADD COLUMN "estimatedMinutes" INTEGER,
  ADD COLUMN "acceptanceCriteria" TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[];
ALTER TABLE "ProjectTask" ADD CONSTRAINT "ProjectTask_estimatedMinutes_check"
  CHECK ("estimatedMinutes" IS NULL OR "estimatedMinutes" BETWEEN 1 AND 10080);
CREATE INDEX "ProjectTask_teamId_milestoneId_status_idx"
  ON "ProjectTask"("teamId", "milestoneId", "status");

UPDATE "Team" t SET "roadmap" = (
  SELECT jsonb_agg(step || jsonb_build_object(
    'dependsOn', CASE WHEN ordinal = 1 THEN '[]'::jsonb
      ELSE jsonb_build_array(t."roadmap"->((ordinal - 2)::integer)->>'id') END,
    'position', jsonb_build_object('x', ((ordinal - 1) % 5) * 280 + 20, 'y', ((ordinal - 1) / 5) * 220 + 20)
  ) ORDER BY ordinal)
  FROM jsonb_array_elements(t."roadmap") WITH ORDINALITY AS steps(step, ordinal)
) WHERE jsonb_array_length(t."roadmap") > 0;

UPDATE "ProjectTask" task SET "milestoneId" = (
  SELECT run."data"->>'milestoneId' FROM "TeamExecution" run
  JOIN "Team" team ON team."id" = run."teamId"
  WHERE run."teamId" = task."teamId"
    AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(team."roadmap") step
      WHERE step->>'id' = run."data"->>'milestoneId'
    )
    AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(run."data"->'items') item
      WHERE item->>'taskId' = task."id"
    )
  ORDER BY run."createdAt" DESC, run."id" DESC LIMIT 1
) WHERE task."teamId" IS NOT NULL;

UPDATE "Team" team SET "roadmap" = team."roadmap" || jsonb_build_array(
  jsonb_build_object(
    'id', 'imported-tasks', 'title', 'Istniejące zadania',
    'description', 'Zadania zachowane podczas migracji. Doprecyzuj zakres i zależności przed startem.',
    'dueDate', NULL, 'fields', '{}'::jsonb, 'status', 'PLANNED',
    'dependsOn', '[]'::jsonb, 'position', jsonb_build_object('x', 20, 'y', 5000)
  )
) WHERE EXISTS (
  SELECT 1 FROM "ProjectTask" task WHERE task."teamId" = team."id" AND task."milestoneId" IS NULL
) AND NOT EXISTS (
  SELECT 1 FROM jsonb_array_elements(team."roadmap") step WHERE step->>'id' = 'imported-tasks'
);
UPDATE "ProjectTask" SET "milestoneId" = 'imported-tasks'
WHERE "teamId" IS NOT NULL AND "milestoneId" IS NULL;
