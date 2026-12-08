ALTER TABLE "Document" ADD COLUMN "teamId" TEXT;

ALTER TABLE "Document"
  ADD CONSTRAINT "Document_teamId_fkey"
  FOREIGN KEY ("teamId") REFERENCES "Team"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

CREATE INDEX "Document_teamId_idx" ON "Document"("teamId");
