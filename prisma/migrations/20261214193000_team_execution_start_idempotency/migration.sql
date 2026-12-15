ALTER TABLE "TeamExecution"
    ADD COLUMN "requestKey" UUID,
    ADD COLUMN "requestFingerprint" VARCHAR(64);

CREATE UNIQUE INDEX "TeamExecution_teamId_requestKey_key"
    ON "TeamExecution"("teamId", "requestKey");
