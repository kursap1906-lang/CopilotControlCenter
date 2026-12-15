import { setTimeout as delay } from 'node:timers/promises';
import { randomUUID } from 'node:crypto';
import { processTaskRun, reapExpiredTaskRun, type ProcessTaskRunOptions } from './task-run-jobs.ts';
import {
  createTaskRunTools, externalProviderIds, localToolProviderIds,
  sandboxToolNames, taskRunToolCapabilities,
} from './task-run-tools.ts';
import { DockerTaskSandbox } from './task-run-sandbox.ts';
import {
  heartbeatIntervalMs, taskRunnerVersion,
} from '../../src/workspace/task-runner-health.ts';
import { taskRunConcurrency } from './task-run-bounds.ts';
export {
  heartbeatIntervalMs, heartbeatStaleAfterMs, taskRunnerReady, taskRunnerVersion,
} from '../../src/workspace/task-runner-health.ts';
export const readyCapabilities = ['task-run:ready', ...sandboxToolNames] as const;

export interface TaskRunnerHeartbeat {
  id: string;
  capabilities: string[];
  lastSeenAt: Date;
  workerVersion: string;
}

// Explicit injection protocol until the caller regenerates Prisma:
// heartbeat: prisma.sdkTaskRunnerHeartbeat
export interface HeartbeatStore {
  upsert(args: {
    where: { id: string };
    create: TaskRunnerHeartbeat;
    update: Omit<TaskRunnerHeartbeat, 'id'>;
  }): Promise<unknown>;
}

export async function probeTaskSandbox(): Promise<string[]> {
  const sandbox = new DockerTaskSandbox(randomUUID(), AbortSignal.timeout(180_000));
  try {
    const tools = createTaskRunTools({
      sandbox, assignments: [],
      beforeTool: async () => {}, onProgress: async () => {}, onTests: () => {},
    });
    const path = '.ccc-runner-probe.test.cjs';
    await sandbox.start([]);
    await sandbox.request({
      operation: 'write', path, contentBase64: Buffer.from("require('node:assert/strict').equal(1, 1);").toString('base64'),
      executable: false,
    });
    await sandbox.request({ operation: 'read', path });
    const tested = await sandbox.request({ operation: 'test', paths: [path] });
    if (!tested || typeof tested !== 'object' || !('passed' in tested) || tested.passed !== true) {
      throw new Error('SDK_TASK_SANDBOX_UNAVAILABLE');
    }
    await sandbox.request({ operation: 'delete', path });
    await sandbox.request({ operation: 'list' });
    const available = await sandbox.request({ operation: 'runtime_probe' });
    if (!available || typeof available !== 'object') throw new Error('SDK_TASK_RUNTIME_PROBE_INVALID');
    const runtimeAvailable = available as Record<string, unknown>;
    const assignments = [
      ...externalProviderIds,
      ...localToolProviderIds,
    ].map(provider => ({
      connectionId: 'capability-probe', provider, enabled: true, configuration: { enabled: true },
    }));
    const registered = taskRunToolCapabilities(createTaskRunTools({
      sandbox, assignments, beforeTool: async () => {}, onProgress: async () => {}, onTests: () => {},
    }));
    const capabilities = taskRunToolCapabilities(tools);
    for (const provider of localToolProviderIds) {
      if (runtimeAvailable[provider] === true) capabilities.push(`provider:${provider}`);
    }
    for (const provider of externalProviderIds) {
      if (registered.includes(`provider:${provider}`)) capabilities.push(`provider:${provider}`);
    }
    return capabilities;
  } finally { await sandbox.stop(); }
}

/**
 * The bootstrap injects Prisma and the heartbeat delegate; callers own signal
 * handling and disconnect. The SDK receives no host environment. Only fixed,
 * read-only service operations are registered for explicit bot assignments.
 * A consumer must require taskRunnerReady(), not merely the presence of a row:
 * readiness expires after 90 seconds without an upsert.
 * Sandbox capabilities require a successful probe; service capabilities require
 * a registered read-only executor. Neither is inferred from configuration alone.
 */
export async function runTaskRunWorker(options: ProcessTaskRunOptions & {
  heartbeat: HeartbeatStore;
  signal: AbortSignal;
  healthProbe?: () => Promise<readonly string[]>;
  processJob?: typeof processTaskRun;
  reap?: typeof reapExpiredTaskRun;
  sleep?: (milliseconds: number, signal: AbortSignal) => Promise<void>;
}): Promise<void> {
  const env = options.env ?? process.env;
  const concurrency = taskRunConcurrency(env);
  const controller = new AbortController();
  const signal = AbortSignal.any([options.signal, controller.signal]);
  let state: 'ready' | 'stale' | 'disabled' = 'stale';
  let timer: ReturnType<typeof setInterval> | undefined;
  let heartbeatPending: Promise<unknown> = Promise.resolve();
  let refreshing = false;
  let executableToolCapabilities: string[] = [];
  const jobs = new Set<Promise<void>>();
  let jobFailure: unknown;
  const heartbeat = () => {
    const data = {
      capabilities: state === 'ready' ? ['task-run:ready', ...executableToolCapabilities] : [`task-run:${state}`],
      lastSeenAt: new Date(), workerVersion: taskRunnerVersion,
    };
    heartbeatPending = heartbeatPending.catch(() => undefined).then(() => options.heartbeat.upsert({
      where: { id: 'local-sdk' }, create: { id: 'local-sdk', ...data }, update: data,
    }));
    return heartbeatPending;
  };
  const sleep = options.sleep ?? ((milliseconds, parentSignal) => delay(milliseconds, undefined, { signal: parentSignal }));
  try {
    await heartbeat();
    timer = setInterval(() => {
      if (refreshing) return;
      refreshing = true;
      void heartbeat().catch(() => { state = 'stale'; controller.abort(); }).finally(() => { refreshing = false; });
    }, heartbeatIntervalMs);
    while (!signal.aborted) {
      const enabled = env.SDK_TASK_EXECUTION_ENABLED === 'true';
      if (!enabled) {
        if (state !== 'disabled') { state = 'disabled'; await heartbeat(); }
      } else {
        if (!options.encryptionKey) throw new Error('SDK_TASK_KEY_MISSING');
        if (!env.OPENROUTER_API_KEY?.trim()) throw new Error('SDK_OPENROUTER_KEY_MISSING');
        if (state !== 'ready') {
          const probed = await (options.healthProbe ?? probeTaskSandbox)();
          const assignments = [...externalProviderIds, ...localToolProviderIds].map(provider => ({
            connectionId: 'capability-probe', provider, enabled: true, configuration: {},
          }));
          const registered = taskRunToolCapabilities(createTaskRunTools({
            sandbox: { request: async () => { throw new Error('Capability inspection only.'); } },
            assignments, executeServiceAdapter: options.executeServiceAdapter,
            beforeTool: async () => {}, onProgress: async () => {}, onTests: () => {},
          }));
          executableToolCapabilities = registered.filter(capability => probed.includes(capability));
          // Reap old sandboxes before advertising available capacity.
          while (await (options.reap ?? reapExpiredTaskRun)(options.prisma)) signal.throwIfAborted();
          state = 'ready';
          await heartbeat();
        }
        await (options.reap ?? reapExpiredTaskRun)(options.prisma);
        while (jobs.size < concurrency && !jobFailure) {
          let job: Promise<void>;
          job = Promise.resolve()
            .then(() => (options.processJob ?? processTaskRun)({ ...options, env, signal }))
            .then(() => {})
            .catch(error => {
              jobFailure ??= error;
              controller.abort();
            })
            .finally(() => jobs.delete(job));
          jobs.add(job);
        }
        if (jobFailure) throw jobFailure;
      }
      await sleep(2000, signal);
    }
  } catch (error) {
    if (jobFailure) {
      if (!options.signal.aborted) throw new Error('SDK_TASK_WORKER_STOPPED', { cause: jobFailure });
      return;
    }
    if (!options.signal.aborted) {
      if (error instanceof Error && /^SDK_[A-Z_]+$/.test(error.message)) throw error;
      if (error instanceof Error && error.name === 'TimeoutError') {
        throw new Error('SDK_TASK_SANDBOX_TIMEOUT', { cause: error });
      }
      throw new Error('SDK_TASK_WORKER_STOPPED', { cause: error });
    }
  } finally {
    state = 'stale';
    controller.abort();
    if (timer) clearInterval(timer);
    await Promise.allSettled([...jobs]);
    await heartbeat();
  }
}
