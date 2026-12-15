ALTER TABLE "TaskRunUsage"
    ADD COLUMN "providerCallId" VARCHAR(128),
    ADD COLUMN "providerCostMicros" BIGINT;
