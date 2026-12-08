BEGIN;
ALTER TABLE "AiCostPolicy" DROP CONSTRAINT "AiCostPolicy_outputTokenLimit_check";
ALTER TABLE "AiCostPolicy" ADD CONSTRAINT "AiCostPolicy_outputTokenLimit_check"
  CHECK ("outputTokenLimit" BETWEEN 256 AND 32768);
COMMIT;
