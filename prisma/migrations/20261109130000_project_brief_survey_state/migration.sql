BEGIN;

ALTER TABLE "Project" ADD COLUMN "briefSurveyDraft" JSONB;

ALTER TABLE "AiAnalysis" DROP CONSTRAINT "AiAnalysis_scope_check";
ALTER TABLE "AiAnalysis" ADD CONSTRAINT "AiAnalysis_scope_check" CHECK (
  ("kind"::text IN ('TEAM_TASKS', 'TEAM_COORDINATION') AND "projectId" IS NOT NULL AND "teamId" IS NOT NULL)
  OR ("kind"::text IN ('REPOSITORY_CONTEXT', 'PROJECT_BRIEF', 'PROJECT_BRIEF_SPECIFICATION') AND "projectId" IS NOT NULL AND "teamId" IS NULL)
  OR ("kind"::text = 'DIAGNOSTIC' AND "projectId" IS NULL AND "teamId" IS NULL)
);

COMMIT;
