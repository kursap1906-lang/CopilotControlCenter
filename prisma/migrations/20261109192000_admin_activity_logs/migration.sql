CREATE TABLE "UserActivityLog" (
  "id" TEXT NOT NULL,
  "userId" TEXT NOT NULL,
  "actorId" TEXT NOT NULL,
  "method" TEXT NOT NULL,
  "route" TEXT NOT NULL,
  "status" INTEGER NOT NULL,
  "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "UserActivityLog_pkey" PRIMARY KEY ("id")
);
CREATE INDEX "UserActivityLog_userId_createdAt_id_idx" ON "UserActivityLog"("userId", "createdAt", "id");
CREATE INDEX "UserActivityLog_createdAt_idx" ON "UserActivityLog"("createdAt");

CREATE TABLE "WorkspaceAssistantLog" (
  "id" TEXT NOT NULL,
  "userId" TEXT NOT NULL,
  "requestId" TEXT NOT NULL,
  "question" TEXT NOT NULL,
  "answer" TEXT NOT NULL,
  "source" TEXT NOT NULL,
  "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "WorkspaceAssistantLog_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "WorkspaceAssistantLog_requestId_key" ON "WorkspaceAssistantLog"("requestId");
CREATE INDEX "WorkspaceAssistantLog_userId_createdAt_id_idx" ON "WorkspaceAssistantLog"("userId", "createdAt", "id");
