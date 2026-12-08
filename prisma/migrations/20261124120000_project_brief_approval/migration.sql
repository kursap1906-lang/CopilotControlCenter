ALTER TABLE "WorkspaceFile"
ADD COLUMN "projectBriefApprovalPending" BOOLEAN NOT NULL DEFAULT false;

ALTER TABLE "Document"
ADD COLUMN "projectBriefApprovalPending" BOOLEAN NOT NULL DEFAULT false;
