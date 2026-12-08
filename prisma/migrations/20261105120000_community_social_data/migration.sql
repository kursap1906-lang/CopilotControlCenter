-- AlterTable
ALTER TABLE "CommunityMedia" ADD COLUMN     "commentId" TEXT,
ADD COLUMN     "listingId" TEXT;

-- CreateTable
CREATE TABLE "CommunityListing" (
    "id" TEXT NOT NULL,
    "ownerId" TEXT NOT NULL,
    "title" VARCHAR(100) NOT NULL,
    "category" VARCHAR(40) NOT NULL,
    "description" TEXT NOT NULL,
    "spans" JSONB NOT NULL DEFAULT '[]',
    "price" VARCHAR(70) NOT NULL DEFAULT '',
    "workMode" VARCHAR(20) NOT NULL,
    "skills" TEXT[] DEFAULT ARRAY[]::TEXT[],
    "attachments" JSONB NOT NULL DEFAULT '[]',
    "scanStatus" VARCHAR(32) NOT NULL,
    "scanResults" JSONB NOT NULL DEFAULT '[]',
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "CommunityListing_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CommunityComment" (
    "id" TEXT NOT NULL,
    "authorId" TEXT NOT NULL,
    "publicationId" TEXT,
    "listingId" TEXT,
    "body" TEXT NOT NULL,
    "attachments" JSONB NOT NULL DEFAULT '[]',
    "scanStatus" VARCHAR(32) NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CommunityComment_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CommunityRating" (
    "publicationId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "value" INTEGER NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMPTZ(6) NOT NULL,

    CONSTRAINT "CommunityRating_pkey" PRIMARY KEY ("publicationId","userId")
);

-- CreateTable
CREATE TABLE "CommunitySavedProject" (
    "publicationId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CommunitySavedProject_pkey" PRIMARY KEY ("publicationId","userId")
);

-- CreateTable
CREATE TABLE "CommunityDownload" (
    "publicationId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CommunityDownload_pkey" PRIMARY KEY ("publicationId","userId")
);

-- CreateTable
CREATE TABLE "CommunityFollow" (
    "followerId" TEXT NOT NULL,
    "followedId" TEXT NOT NULL,
    "createdAt" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CommunityFollow_pkey" PRIMARY KEY ("followerId","followedId")
);

-- CreateIndex
CREATE INDEX "CommunityListing_updatedAt_idx" ON "CommunityListing"("updatedAt");

-- CreateIndex
CREATE INDEX "CommunityListing_ownerId_createdAt_idx" ON "CommunityListing"("ownerId", "createdAt");

-- CreateIndex
CREATE INDEX "CommunityComment_publicationId_createdAt_idx" ON "CommunityComment"("publicationId", "createdAt");

-- CreateIndex
CREATE INDEX "CommunityComment_listingId_createdAt_idx" ON "CommunityComment"("listingId", "createdAt");

-- CreateIndex
CREATE INDEX "CommunityComment_authorId_createdAt_idx" ON "CommunityComment"("authorId", "createdAt");

-- CreateIndex
CREATE INDEX "CommunityRating_userId_idx" ON "CommunityRating"("userId");

-- CreateIndex
CREATE INDEX "CommunitySavedProject_userId_createdAt_idx" ON "CommunitySavedProject"("userId", "createdAt");

-- CreateIndex
CREATE INDEX "CommunityFollow_followedId_idx" ON "CommunityFollow"("followedId");

-- CreateIndex
CREATE INDEX "CommunityMedia_listingId_idx" ON "CommunityMedia"("listingId");

-- CreateIndex
CREATE INDEX "CommunityMedia_commentId_idx" ON "CommunityMedia"("commentId");

-- AddForeignKey
ALTER TABLE "CommunityMedia" ADD CONSTRAINT "CommunityMedia_listingId_fkey" FOREIGN KEY ("listingId") REFERENCES "CommunityListing"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunityMedia" ADD CONSTRAINT "CommunityMedia_commentId_fkey" FOREIGN KEY ("commentId") REFERENCES "CommunityComment"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunityListing" ADD CONSTRAINT "CommunityListing_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunityComment" ADD CONSTRAINT "CommunityComment_authorId_fkey" FOREIGN KEY ("authorId") REFERENCES "User"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunityComment" ADD CONSTRAINT "CommunityComment_publicationId_fkey" FOREIGN KEY ("publicationId") REFERENCES "CommunityProjectPublication"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunityComment" ADD CONSTRAINT "CommunityComment_listingId_fkey" FOREIGN KEY ("listingId") REFERENCES "CommunityListing"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunityRating" ADD CONSTRAINT "CommunityRating_publicationId_fkey" FOREIGN KEY ("publicationId") REFERENCES "CommunityProjectPublication"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunityRating" ADD CONSTRAINT "CommunityRating_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunitySavedProject" ADD CONSTRAINT "CommunitySavedProject_publicationId_fkey" FOREIGN KEY ("publicationId") REFERENCES "CommunityProjectPublication"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunitySavedProject" ADD CONSTRAINT "CommunitySavedProject_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunityDownload" ADD CONSTRAINT "CommunityDownload_publicationId_fkey" FOREIGN KEY ("publicationId") REFERENCES "CommunityProjectPublication"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunityDownload" ADD CONSTRAINT "CommunityDownload_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunityFollow" ADD CONSTRAINT "CommunityFollow_followerId_fkey" FOREIGN KEY ("followerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CommunityFollow" ADD CONSTRAINT "CommunityFollow_followedId_fkey" FOREIGN KEY ("followedId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- Integrity checks
ALTER TABLE "CommunityComment" ADD CONSTRAINT "CommunityComment_single_target_check" CHECK (("publicationId" IS NULL) <> ("listingId" IS NULL));
ALTER TABLE "CommunityRating" ADD CONSTRAINT "CommunityRating_value_check" CHECK ("value" BETWEEN 1 AND 5);
