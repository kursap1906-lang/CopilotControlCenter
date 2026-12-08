import type { Prisma, StageStatus } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { StageTransitionError, transitionStage } from '../stages/stage-machine.ts';

export async function transitionSdkStage(
  tx: Prisma.TransactionClient,
  task: { githubStageId: string | null; botId: string | null; userId: string },
  next: StageStatus,
  runId: string,
): Promise<void> {
  if (!task.githubStageId) return;
  const stage = await tx.stage.findFirst({
    where: { id: task.githubStageId, botId: task.botId ?? undefined, bot: { userId: task.userId } },
  });
  if (!stage || stage.botId !== task.botId) throw new ApiError(409, 'SDK_STAGE_CHANGED', 'Etap nie należy do wykonawcy zadania.');
  if (stage.status === next) return;
  const stages = await tx.stage.findMany({ where: { botId: stage.botId }, select: { number: true, status: true } });
  try { transitionStage(stage, next, stages); } catch (error) {
    if (!(error instanceof StageTransitionError)) throw error;
    throw new ApiError(409, 'SDK_STAGE_TRANSITION_INVALID', error.message);
  }
  const result = await tx.stage.updateMany({
    where: { id: stage.id, status: stage.status },
    data: { status: next, ...(next === 'APPROVED' ? { approvedAt: new Date() } : {}) },
  });
  if (result.count !== 1) throw new ApiError(409, 'SDK_STAGE_CHANGED', 'Etap zmienił się podczas pracy SDK.');
  await tx.stageTransitionEvent.create({
    data: { stageId: stage.id, fromStatus: stage.status, toStatus: next, details: { source: 'COPILOT_SDK', runId } },
  });
}
