CREATE TABLE "CommunityChatMessage" (
  "id" TEXT NOT NULL,
  "authorId" TEXT NOT NULL,
  "content" TEXT NOT NULL,
  "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "CommunityChatMessage_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "CommunityChatMessage_authorId_fkey" FOREIGN KEY ("authorId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX "CommunityChatMessage_createdAt_id_idx" ON "CommunityChatMessage"("createdAt", "id");
CREATE INDEX "CommunityChatMessage_authorId_createdAt_idx" ON "CommunityChatMessage"("authorId", "createdAt");

CREATE TABLE "CommunityChatBan" (
  "userId" TEXT NOT NULL,
  "adminId" TEXT NOT NULL,
  "reason" TEXT NOT NULL,
  "expiresAt" TIMESTAMPTZ(6),
  "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "CommunityChatBan_pkey" PRIMARY KEY ("userId"),
  CONSTRAINT "CommunityChatBan_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "CommunityChatBan_adminId_fkey" FOREIGN KEY ("adminId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE
);

CREATE TABLE "CommunityProfile" (
  "userId" TEXT NOT NULL,
  "skills" TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
  "interests" TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
  "portfolioUrl" TEXT,
  "websiteUrl" TEXT,
  "availability" TEXT NOT NULL DEFAULT 'NOT_SPECIFIED',
  "contactNote" TEXT NOT NULL DEFAULT '',
  "updatedAt" TIMESTAMPTZ(6) NOT NULL,
  CONSTRAINT "CommunityProfile_pkey" PRIMARY KEY ("userId"),
  CONSTRAINT "CommunityProfile_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE
);
