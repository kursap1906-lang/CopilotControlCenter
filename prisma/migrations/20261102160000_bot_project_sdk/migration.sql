ALTER TABLE "Bot" ADD COLUMN "projectId" TEXT;

-- Prefer the actual team project; never transfer access between tenants.
UPDATE "Bot" b SET "projectId" = (
  SELECT p.id FROM "TeamBot" m JOIN "Team" t ON t.id = m."teamId"
  JOIN "Project" p ON p.id = t."projectId"
  WHERE m."botId" = b.id AND p."userId" = b."userId"
    AND p.repository = b.repository
  ORDER BY t."createdAt", t.id LIMIT 1
);
UPDATE "Bot" b SET "projectId" = (
  SELECT p.id FROM "Project" p
  WHERE p."userId" = b."userId" AND p.repository = b.repository
    AND p."deletedAt" IS NULL
  ORDER BY p."createdAt", p.id LIMIT 1
) WHERE b."projectId" IS NULL;

-- Preserve standalone bots and their stages in a repository-scoped project.
INSERT INTO "Project" (id, "userId", name, repository, "repositoryId", "defaultBranch",
  "mainGithubAccountId", "createdAt", "updatedAt")
SELECT 'c' || substr(md5('sdk-project-' || b.id), 1, 24), b."userId", b.name || ' (SDK)', b.repository,
  b."repositoryId", b."defaultBranch", b."githubAccountId", NOW(), NOW()
FROM "Bot" b WHERE b."projectId" IS NULL;
UPDATE "Bot" SET "projectId" = 'c' || substr(md5('sdk-project-' || id), 1, 24) WHERE "projectId" IS NULL;

ALTER TABLE "Bot" ALTER COLUMN "projectId" SET NOT NULL;
ALTER TABLE "Bot" ADD CONSTRAINT "Bot_projectId_fkey"
  FOREIGN KEY ("projectId") REFERENCES "Project"(id) ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Bot" DROP CONSTRAINT "Bot_githubAccountId_fkey";
DROP INDEX "Bot_githubAccountId_repositoryId_idx";
ALTER TABLE "Bot" DROP COLUMN "githubAccountId";
CREATE INDEX "Bot_projectId_repositoryId_idx" ON "Bot"("projectId", "repositoryId");

ALTER TABLE "TaskRun" ADD COLUMN "executionPrompt" TEXT;
ALTER TABLE "TaskRun" ADD COLUMN "requestedBranch" TEXT;
ALTER TABLE "TaskRun" ADD COLUMN "sourceBranch" TEXT;

-- Expose preserved legacy stages through the same reviewable SDK task workflow.
INSERT INTO "ProjectTask" (id, "projectId", "userId", "botId", "githubStageId",
  title, description, status, "acceptanceCriteria", "createdAt", "updatedAt")
SELECT 'c' || substr(md5('sdk-stage-' || s.id), 1, 24), b."projectId", b."userId", b.id, s.id,
  s.title, s.description,
  (CASE WHEN s.status = 'APPROVED' THEN 'COMPLETED'
        WHEN s.status IN ('RUNNING', 'TESTING', 'WAITING_APPROVAL') THEN 'IN_PROGRESS'
        ELSE 'TODO' END)::"ProjectTaskStatus",
  s."acceptanceCriteria", NOW(), NOW()
FROM "Stage" s JOIN "Bot" b ON b.id = s."botId"
WHERE NOT EXISTS (SELECT 1 FROM "ProjectTask" t WHERE t."githubStageId" = s.id);
