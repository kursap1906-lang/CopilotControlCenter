import type { ReportInput } from './common.mjs';
export function installApplicationControl(options: {
  directory: string;
  endpoint?: string;
  token?: string;
  environment: string;
  release: string;
  fetcher?: typeof globalThis.fetch;
  intervalMs?: number;
  captureConsole?: boolean;
}): {
  report(input: ReportInput): string;
  flush(): Promise<void>;
  breadcrumb(action: string): void;
  runWithContext<T>(action: string, callback: () => T): T;
  close(): Promise<void>;
};
