export interface ReportInput {
  kind?: 'ERROR' | 'WARNING' | 'ANOMALY';
  severity?: 'CRITICAL' | 'HIGH' | 'MEDIUM' | 'LOW';
  title?: string;
  message?: string;
  source?: string;
  error?: Error;
  stack?: string;
  reproduction: {
    steps: string[];
    expected: string;
    actual: string;
    context?: Record<string, string>;
  };
}
export interface ApplicationReport extends Omit<ReportInput, 'error'> {
  schemaVersion: 1;
  eventId: string;
  occurredAt: string;
  environment: string;
  release: string;
  breadcrumbs: { at: string; action: string }[];
}
export function redact(value: unknown): string;
export function createReport(input: ReportInput, options: {
  environment: string; release: string; eventId: string;
  breadcrumbs?: { at: string; action: string }[];
}): ApplicationReport;
