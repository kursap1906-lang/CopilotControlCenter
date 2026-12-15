import { z } from 'zod';
import type { RunChange } from '../../src/workspace/run-shared.ts';

// Wire contract with workspace/run-shared.ts; no app runtime imports.
export const maxFileBytes = 256 * 1024;
export const maxTotalBytes = 2 * 1024 * 1024;
export const maxChangedFiles = 200;
export const maxRunEvents = 500;

export const runDurationMs = 5 * 60_000;
export const leaseDurationMs = runDurationMs + 60_000;
export const maxRepositoryFiles = 500;
export const maxRepositoryBytes = 16 * 1024 * 1024;
export const maxToolCalls = 100;
export const defaultTaskRunConcurrency = 2;
export const maximumTaskRunConcurrency = 8;

export function taskRunConcurrency(env: NodeJS.ProcessEnv = process.env): number {
  const configured = env.SDK_TASK_MAX_CONCURRENT_RUNS;
  if (configured === undefined) return defaultTaskRunConcurrency;
  const value = Number(configured);
  if (!Number.isSafeInteger(value) || value < 1 || value > maximumTaskRunConcurrency) {
    throw new Error('SDK_TASK_CONCURRENCY_INVALID');
  }
  return value;
}

export function checkedPath(path: string): string {
  const segments = path.split('/');
  if (!path || path.length > 300 || path.includes('\\') || /[\u0000-\u001f\u007f]/.test(path) ||
      segments.some((part) => !part || part === '.' || part === '..' || part.toLowerCase() === '.git') ||
      segments[0]?.toLowerCase() === '.github') {
    throw new Error('Unsafe repository path.');
  }
  return path;
}

export const fileSchema = z.object({
  path: z.string().refine((path) => {
    try { checkedPath(path); return true; } catch { return false; }
  }),
  contentBase64: z.string().max(Math.ceil(maxFileBytes / 3) * 4),
  executable: z.boolean(),
}).strict();
export type RepositoryFile = z.infer<typeof fileSchema>;

export function checkedFile(input: unknown): RepositoryFile {
  const file = fileSchema.parse(input);
  const bytes = Buffer.from(file.contentBase64, 'base64');
  if (bytes.length > maxFileBytes || bytes.toString('base64') !== file.contentBase64) {
    throw new Error('Invalid or oversized file encoding.');
  }
  return file;
}

export function changesBetween(before: RepositoryFile[], after: RepositoryFile[]): RunChange[] {
  const original = new Map(before.map((file) => [file.path, checkedFile(file)]));
  const current = new Map<string, RepositoryFile>();
  const changes: RunChange[] = [];
  let total = 0;
  for (const value of after) {
    const file = checkedFile(value);
    if (current.has(file.path)) throw new Error('Duplicate repository path.');
    current.set(file.path, file);
    const previous = original.get(file.path);
    if (!previous || previous.contentBase64 !== file.contentBase64 || previous.executable !== file.executable) {
      const size = Buffer.from(file.contentBase64, 'base64').length;
      total += size;
      if (total > maxTotalBytes) throw new Error('Run output exceeded its safety limit.');
      changes.push({ ...file, size, status: previous ? 'modified' : 'added' });
    }
  }
  for (const file of original.values()) {
    if (!current.has(file.path)) changes.push({ path: file.path, status: 'deleted', size: 0, executable: false });
  }
  if (changes.length > maxChangedFiles) throw new Error('Too many changed files.');
  return changes;
}
