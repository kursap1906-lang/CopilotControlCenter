import type { Prisma } from '../generated/prisma/client.ts';

export type ProjectTaskWorkStatus = 'TODO' | 'IN_PROGRESS' | 'BLOCKED' | 'COMPLETED';

export function deriveParentTaskStatus(
  subtaskStatuses: readonly ProjectTaskWorkStatus[],
): ProjectTaskWorkStatus {
  if (subtaskStatuses.some(status => status === 'IN_PROGRESS')) return 'IN_PROGRESS';
  if (subtaskStatuses.length > 0 && subtaskStatuses.every(status => status === 'COMPLETED')) {
    return 'COMPLETED';
  }
  if (subtaskStatuses.some(status => status === 'BLOCKED')) return 'BLOCKED';
  return 'TODO';
}

export async function refreshParentTaskStatus(
  tx: Prisma.TransactionClient,
  parentTaskId: string,
): Promise<void> {
  await tx.$queryRaw`SELECT "id" FROM "ProjectTask" WHERE "id" = ${parentTaskId} FOR UPDATE`;
  const subtasks = await tx.projectTask.findMany({
    where: { parentTaskId },
    select: { status: true },
  });
  const parentStatus = deriveParentTaskStatus(subtasks.map(subtask => subtask.status));
  await tx.projectTask.update({
    where: { id: parentTaskId },
    data: { status: parentStatus },
  });
}

export async function setProjectTaskWorkStatus(
  tx: Prisma.TransactionClient,
  taskId: string,
  status: ProjectTaskWorkStatus,
): Promise<void> {
  const task = await tx.projectTask.findUnique({
    where: { id: taskId },
    select: { id: true, parentTaskId: true },
  });
  if (!task) throw new Error('Project task disappeared during status transition.');
  if (!task.parentTaskId) {
    await tx.projectTask.update({ where: { id: taskId }, data: { status } });
    return;
  }

  await tx.$queryRaw`SELECT "id" FROM "ProjectTask" WHERE "id" = ${task.parentTaskId} FOR UPDATE`;
  await tx.projectTask.update({ where: { id: taskId }, data: { status } });
  await refreshParentTaskStatus(tx, task.parentTaskId);
}
