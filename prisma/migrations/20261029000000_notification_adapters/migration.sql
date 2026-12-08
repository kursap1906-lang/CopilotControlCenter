CREATE TABLE "IntegrationConnection" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "provider" TEXT NOT NULL,
    "label" TEXT NOT NULL,
    "encryptedConfig" TEXT NOT NULL,
    "enabled" BOOLEAN NOT NULL DEFAULT true,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,
    CONSTRAINT "IntegrationConnection_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "IntegrationConnection_userId_provider_key"
ON "IntegrationConnection"("userId", "provider");
CREATE INDEX "IntegrationConnection_userId_enabled_idx"
ON "IntegrationConnection"("userId", "enabled");

CREATE TABLE "BotIntegration" (
    "botId" TEXT NOT NULL,
    "connectionId" TEXT NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "BotIntegration_pkey" PRIMARY KEY ("botId", "connectionId")
);

CREATE INDEX "BotIntegration_connectionId_idx" ON "BotIntegration"("connectionId");

CREATE TABLE "IntegrationDelivery" (
    "id" TEXT NOT NULL,
    "connectionId" TEXT NOT NULL,
    "notificationId" TEXT NOT NULL,
    "status" TEXT NOT NULL,
    "attempts" INTEGER NOT NULL DEFAULT 0,
    "errorMessage" TEXT,
    "deliveredAt" TIMESTAMPTZ(6),
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,
    CONSTRAINT "IntegrationDelivery_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "IntegrationDelivery_connectionId_notificationId_key"
ON "IntegrationDelivery"("connectionId", "notificationId");
CREATE INDEX "IntegrationDelivery_connectionId_status_createdAt_idx"
ON "IntegrationDelivery"("connectionId", "status", "createdAt");

ALTER TABLE "IntegrationConnection"
ADD CONSTRAINT "IntegrationConnection_userId_fkey"
FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "BotIntegration"
ADD CONSTRAINT "BotIntegration_botId_fkey"
FOREIGN KEY ("botId") REFERENCES "Bot"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "BotIntegration"
ADD CONSTRAINT "BotIntegration_connectionId_fkey"
FOREIGN KEY ("connectionId") REFERENCES "IntegrationConnection"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "IntegrationDelivery"
ADD CONSTRAINT "IntegrationDelivery_connectionId_fkey"
FOREIGN KEY ("connectionId") REFERENCES "IntegrationConnection"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "IntegrationDelivery"
ADD CONSTRAINT "IntegrationDelivery_notificationId_fkey"
FOREIGN KEY ("notificationId") REFERENCES "Notification"("id") ON DELETE CASCADE ON UPDATE CASCADE;
