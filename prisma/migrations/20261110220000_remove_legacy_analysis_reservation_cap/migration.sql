BEGIN;

ALTER TABLE "AiAnalysis" DROP CONSTRAINT "AiAnalysis_limits_check";
ALTER TABLE "AiAnalysis" ADD CONSTRAINT "AiAnalysis_limits_check" CHECK (
  "reservedCostMicros" >= 0
  AND ("estimatedCostMicros" IS NULL
    OR "estimatedCostMicros" BETWEEN 0 AND "reservedCostMicros")
  AND "inputFingerprint" ~ '^[a-f0-9]{64}$'
);

COMMIT;
