ALTER TABLE "SdkCostPolicy"
  ADD COLUMN "monthlyLicenseMinor" INTEGER,
  ADD COLUMN "extraUsageMinor" INTEGER,
  ADD COLUMN "extraUsageMonth" TEXT;

ALTER TABLE "SdkCostPolicy"
  ADD CONSTRAINT "SdkCostPolicy_monthlyLicenseMinor_check"
    CHECK ("monthlyLicenseMinor" BETWEEN 0 AND 100000000),
  ADD CONSTRAINT "SdkCostPolicy_extraUsageMinor_check"
    CHECK ("extraUsageMinor" BETWEEN 0 AND 100000000);
