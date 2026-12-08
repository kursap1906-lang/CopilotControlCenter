export const taskRunnerVersion = 'local-runtime-v2';
export const heartbeatIntervalMs = 30_000;
export const heartbeatStaleAfterMs = 90_000;

export interface TaskRunnerHeartbeatSnapshot {
  id: string;
  capabilities: readonly string[];
  lastSeenAt: Date;
  workerVersion: string | null;
}

export function taskRunnerReady(
  heartbeat: TaskRunnerHeartbeatSnapshot | null,
  now = new Date(),
): boolean {
  const age = heartbeat ? now.getTime() - heartbeat.lastSeenAt.getTime() : Infinity;
  return heartbeat?.id === 'local-sdk' && heartbeat.workerVersion === taskRunnerVersion &&
    heartbeat.capabilities.includes('task-run:ready') && age >= 0 && age <= heartbeatStaleAfterMs;
}
