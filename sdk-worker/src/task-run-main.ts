import { fileURLToPath } from 'node:url';
import { config } from 'dotenv';

// Load app/.env before Prisma reads DATABASE_URL; existing process env wins.
config({ path: fileURLToPath(new URL('../../.env', import.meta.url)), quiet: true });

const { prisma } = await import('../../src/db/prisma.ts');
const { runTaskRunWorker } = await import('./task-run-worker.ts');

const controller = new AbortController();
const stop = () => controller.abort();
process.once('SIGTERM', stop);
process.once('SIGINT', stop);

try {
  // The worker requires the key only once SDK_TASK_EXECUTION_ENABLED=true.
  await runTaskRunWorker({
    prisma,
    heartbeat: prisma.sdkTaskRunnerHeartbeat,
    encryptionKey: process.env.APP_ENCRYPTION_KEY ?? '',
    signal: controller.signal,
  });
} catch (error) {
  const code = error instanceof Error && /^SDK_[A-Z_]+$/.test(error.message) ? error.message : 'SDK_TASK_WORKER_STOPPED';
  console.error(JSON.stringify({ code }));
  process.exitCode = 1;
} finally {
  process.off('SIGTERM', stop);
  process.off('SIGINT', stop);
  await prisma.$disconnect();
}
