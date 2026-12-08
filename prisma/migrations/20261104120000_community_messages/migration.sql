CREATE TABLE "CommunityConversation" (
    "id" TEXT NOT NULL,
    "participantOneId" TEXT NOT NULL,
    "participantTwoId" TEXT NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "CommunityConversation_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "CommunityMessage" (
    "id" TEXT NOT NULL,
    "conversationId" TEXT NOT NULL,
    "senderId" TEXT NOT NULL,
    "content" TEXT NOT NULL,
    "readAt" TIMESTAMPTZ(6),
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CommunityMessage_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "CommunityConversation_participantOneId_participantTwoId_key"
    ON "CommunityConversation"("participantOneId", "participantTwoId");
CREATE INDEX "CommunityConversation_participantOneId_updatedAt_idx"
    ON "CommunityConversation"("participantOneId", "updatedAt");
CREATE INDEX "CommunityConversation_participantTwoId_updatedAt_idx"
    ON "CommunityConversation"("participantTwoId", "updatedAt");
CREATE INDEX "CommunityMessage_conversationId_createdAt_idx"
    ON "CommunityMessage"("conversationId", "createdAt");
CREATE INDEX "CommunityMessage_conversationId_senderId_readAt_idx"
    ON "CommunityMessage"("conversationId", "senderId", "readAt");

ALTER TABLE "CommunityConversation"
    ADD CONSTRAINT "CommunityConversation_participantOneId_fkey"
    FOREIGN KEY ("participantOneId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "CommunityConversation"
    ADD CONSTRAINT "CommunityConversation_participantTwoId_fkey"
    FOREIGN KEY ("participantTwoId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "CommunityMessage"
    ADD CONSTRAINT "CommunityMessage_conversationId_fkey"
    FOREIGN KEY ("conversationId") REFERENCES "CommunityConversation"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "CommunityMessage"
    ADD CONSTRAINT "CommunityMessage_senderId_fkey"
    FOREIGN KEY ("senderId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
