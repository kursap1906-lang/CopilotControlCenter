CREATE TABLE "SdkTaskRunnerHeartbeat" (
    "id" TEXT NOT NULL,
    "capabilities" TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
    "lastSeenAt" TIMESTAMPTZ(6) NOT NULL,
    "workerVersion" TEXT,
    CONSTRAINT "SdkTaskRunnerHeartbeat_pkey" PRIMARY KEY ("id")
);
