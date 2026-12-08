import type { ReportInput } from './common.mjs';
export function installBrowserControl(options: {
  endpoint?: string;
  environment: string;
  release: string;
}): {
  report(input: ReportInput): string;
  flush(): Promise<void>;
  breadcrumb(action: string): void;
  close(): void;
};
