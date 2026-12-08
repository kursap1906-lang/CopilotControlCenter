CREATE TABLE "NotificationSettings" (
    "userId" TEXT NOT NULL,
    "enabled" BOOLEAN NOT NULL DEFAULT true,
    "emailEnabled" BOOLEAN NOT NULL DEFAULT false,
    "emailAddress" TEXT,
    "emailVerifiedAt" TIMESTAMPTZ(6),
    "emailChallengeHash" TEXT,
    "emailChallengeExpiresAt" TIMESTAMPTZ(6),
    "discordUserId" TEXT,
    "discordUsername" TEXT,
    "discordGuildId" TEXT,
    "discordChannelId" TEXT,
    "encryptedDiscordAccessToken" TEXT,
    "encryptedDiscordRefreshToken" TEXT,
    "discordTokenExpiresAt" TIMESTAMPTZ(6),
    "telegramChatId" TEXT,
    "telegramChatType" TEXT,
    "telegramUsername" TEXT,
    "channels" JSONB NOT NULL DEFAULT '{}',
    "categories" JSONB NOT NULL DEFAULT '{"critical":true,"warnings":true,"information":true,"reports":true}',
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,
    CONSTRAINT "NotificationSettings_pkey" PRIMARY KEY ("userId")
);

CREATE TABLE "WebPushSubscription" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "endpointHash" TEXT NOT NULL,
    "encryptedSubscription" TEXT NOT NULL,
    "installedPwa" BOOLEAN NOT NULL DEFAULT false,
    "enabled" BOOLEAN NOT NULL DEFAULT true,
    "lastError" TEXT,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,
    CONSTRAINT "WebPushSubscription_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "NotificationLinkToken" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "provider" TEXT NOT NULL,
    "tokenHash" TEXT NOT NULL,
    "expiresAt" TIMESTAMPTZ(6) NOT NULL,
    "consumedAt" TIMESTAMPTZ(6),
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "NotificationLinkToken_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "NotificationDeliveryLog" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "notificationId" TEXT NOT NULL,
    "channel" TEXT NOT NULL,
    "targetHash" TEXT NOT NULL,
    "status" TEXT NOT NULL,
    "attempts" INTEGER NOT NULL DEFAULT 0,
    "errorMessage" TEXT,
    "acceptedAt" TIMESTAMPTZ(6),
    "nextAttemptAt" TIMESTAMPTZ(6),
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,
    CONSTRAINT "NotificationDeliveryLog_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "NotificationSettings_discordUserId_key"
ON "NotificationSettings"("discordUserId");
CREATE INDEX "NotificationSettings_emailAddress_idx"
ON "NotificationSettings"("emailAddress");
CREATE INDEX "NotificationSettings_telegramChatId_idx"
ON "NotificationSettings"("telegramChatId");
CREATE UNIQUE INDEX "WebPushSubscription_endpointHash_key"
ON "WebPushSubscription"("endpointHash");
CREATE INDEX "WebPushSubscription_userId_enabled_idx"
ON "WebPushSubscription"("userId", "enabled");
CREATE UNIQUE INDEX "NotificationLinkToken_tokenHash_key"
ON "NotificationLinkToken"("tokenHash");
CREATE INDEX "NotificationLinkToken_userId_provider_expiresAt_idx"
ON "NotificationLinkToken"("userId", "provider", "expiresAt");
CREATE UNIQUE INDEX "NotificationDeliveryLog_notificationId_channel_targetHash_key"
ON "NotificationDeliveryLog"("notificationId", "channel", "targetHash");
CREATE INDEX "NotificationDeliveryLog_userId_createdAt_idx"
ON "NotificationDeliveryLog"("userId", "createdAt");
CREATE INDEX "NotificationDeliveryLog_status_nextAttemptAt_idx"
ON "NotificationDeliveryLog"("status", "nextAttemptAt");

ALTER TABLE "NotificationSettings"
ADD CONSTRAINT "NotificationSettings_userId_fkey"
FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "WebPushSubscription"
ADD CONSTRAINT "WebPushSubscription_userId_fkey"
FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "NotificationLinkToken"
ADD CONSTRAINT "NotificationLinkToken_userId_fkey"
FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "NotificationDeliveryLog"
ADD CONSTRAINT "NotificationDeliveryLog_userId_fkey"
FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "NotificationDeliveryLog"
ADD CONSTRAINT "NotificationDeliveryLog_notificationId_fkey"
FOREIGN KEY ("notificationId") REFERENCES "Notification"("id") ON DELETE CASCADE ON UPDATE CASCADE;
