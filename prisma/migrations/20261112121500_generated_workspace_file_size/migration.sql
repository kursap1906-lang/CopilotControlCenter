BEGIN;
SET LOCAL lock_timeout = '5s';

ALTER TABLE "WorkspaceFile"
  DROP CONSTRAINT "WorkspaceFile_size_check",
  ADD CONSTRAINT "WorkspaceFile_size_check" CHECK ("sizeBytes" > 0);

COMMIT;
