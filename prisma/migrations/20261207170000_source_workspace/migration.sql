CREATE TABLE "SourceWorkspace" (
  "id" TEXT NOT NULL,
  "adminUserId" TEXT NOT NULL,
  "projectId" TEXT NOT NULL,
  "githubAccountId" TEXT NOT NULL,
  "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMPTZ(6) NOT NULL,
  CONSTRAINT "SourceWorkspace_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "SourceWorkspace_adminUserId_fkey" FOREIGN KEY ("adminUserId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT "SourceWorkspace_projectId_fkey" FOREIGN KEY ("projectId") REFERENCES "Project"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT "SourceWorkspace_githubAccountId_fkey" FOREIGN KEY ("githubAccountId") REFERENCES "GitHubAccount"("id") ON DELETE RESTRICT ON UPDATE CASCADE
);

CREATE UNIQUE INDEX "SourceWorkspace_adminUserId_key" ON "SourceWorkspace"("adminUserId");
CREATE UNIQUE INDEX "SourceWorkspace_projectId_key" ON "SourceWorkspace"("projectId");
CREATE INDEX "SourceWorkspace_githubAccountId_idx" ON "SourceWorkspace"("githubAccountId");
