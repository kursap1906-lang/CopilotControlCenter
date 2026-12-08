BEGIN;

ALTER TABLE "AiCostPolicy"
  ADD COLUMN "chatActionLimitMicros" INTEGER NOT NULL DEFAULT 1000000,
  ADD COLUMN "pdfActionLimitMicros" INTEGER NOT NULL DEFAULT 1000000,
  ADD COLUMN "analysisActionLimitMicros" INTEGER NOT NULL DEFAULT 1000000,
  DROP COLUMN "monthlyBudgetMicros",
  DROP COLUMN "monthlyCallLimit";

ALTER TABLE "AiCostPolicy" ADD CONSTRAINT "AiCostPolicy_action_limits_check" CHECK (
  "chatActionLimitMicros" BETWEEN 0 AND 10000000
  AND "pdfActionLimitMicros" BETWEEN 0 AND 10000000
  AND "analysisActionLimitMicros" BETWEEN 0 AND 10000000
);

ALTER TABLE "AiBudgetPeriod" DROP CONSTRAINT "AiBudgetPeriod_limits_check";
ALTER TABLE "AiBudgetPeriod"
  ALTER COLUMN "spentMicros" TYPE BIGINT,
  ALTER COLUMN "reservedMicros" TYPE BIGINT;
ALTER TABLE "AiBudgetPeriod" ADD CONSTRAINT "AiBudgetPeriod_limits_check" CHECK (
  "month" ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
  AND "spentMicros" >= 0 AND "reservedMicros" >= 0
);

ALTER TABLE "AiAnalysis" DROP CONSTRAINT "AiAnalysis_scope_check";
ALTER TABLE "AiAnalysis" ADD CONSTRAINT "AiAnalysis_scope_check" CHECK (
  ("kind"::text IN ('TEAM_TASKS', 'TEAM_COORDINATION') AND "projectId" IS NOT NULL AND "teamId" IS NOT NULL)
  OR ("kind"::text IN ('REPOSITORY_CONTEXT', 'PROJECT_BRIEF') AND "projectId" IS NOT NULL AND "teamId" IS NULL)
  OR ("kind"::text = 'DIAGNOSTIC' AND "projectId" IS NULL AND "teamId" IS NULL)
);

ALTER TABLE "AiAnalysis" DROP CONSTRAINT "AiAnalysis_limits_check";
ALTER TABLE "AiAnalysis" ADD CONSTRAINT "AiAnalysis_limits_check" CHECK (
  "reservedCostMicros" BETWEEN 0 AND 10000000
  AND ("estimatedCostMicros" IS NULL
    OR "estimatedCostMicros" BETWEEN 0 AND "reservedCostMicros")
  AND "inputFingerprint" ~ '^[a-f0-9]{64}$'
);

COMMIT;
