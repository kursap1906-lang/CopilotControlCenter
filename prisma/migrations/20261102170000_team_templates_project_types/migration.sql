ALTER TABLE "Project"
  ADD COLUMN "projectType" TEXT NOT NULL DEFAULT 'APPLICATION_CREATION';

ALTER TABLE "Project"
  ADD CONSTRAINT "Project_projectType_check"
  CHECK ("projectType" IN ('APPLICATION_CREATION', 'APPLICATION_MAINTENANCE'));

ALTER TABLE "Team"
  ADD COLUMN "botDefinitionIds" TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[];

UPDATE "Team" t
SET "botDefinitionIds" = (
  SELECT COALESCE(array_agg(DISTINCT b."definitionId" ORDER BY b."definitionId"), ARRAY[]::TEXT[])
  FROM "TeamBot" m
  JOIN "Bot" b ON b.id = m."botId"
  WHERE m."teamId" = t.id AND b."definitionId" IS NOT NULL
);
