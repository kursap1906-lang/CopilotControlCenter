import type { PrismaClient, TaskRun } from '../generated/prisma/client.ts';
import { copilotCapabilities, type CopilotProvider, type CopilotTask, type CopilotTaskRecoveryRequest, type CopilotTaskRequest } from '../github/copilot-provider.ts';
import { ApiError } from '../http/errors.ts';
import { botRepositoryAccount, botRepositoryInclude } from './bot-repository.ts';
import { taskRunnerReady } from './task-runner-health.ts';
import { isMandatoryOpenAiLeader } from './team-leader.ts';
import { setProjectTaskWorkStatus } from './task-hierarchy.ts';

function taskResult(run: TaskRun): CopilotTask {
  const state = run.status === 'PR_OPENED' ? 'completed'
    : run.status === 'FAILED' || run.status === 'REJECTED' ? 'failed'
    : run.status === 'CANCELLED' ? 'cancelled'
    : ['AWAITING_REVIEW', 'APPROVED', 'PUSHED'].includes(run.status) ? 'waiting_for_user'
    : run.status === 'QUEUED' ? 'queued' : 'in_progress';
  return {
    id: run.id, state,
    created_at: run.createdAt.toISOString(),
    sessions: [{
      id: run.id,
      state,
      created_at: run.createdAt.toISOString(),
      ...(run.requestedBranch ? { head_ref: run.requestedBranch } : {}),
      ...(run.executionPrompt ? { prompt: run.executionPrompt } : {}),
    }],
    ...(run.pullRequestUrl ? { html_url: run.pullRequestUrl } : {}),
  };
}

export class SdkCopilotProvider implements CopilotProvider {
  readonly capabilities = copilotCapabilities;
  private readonly prisma: PrismaClient;
  private readonly enabled: boolean;

  constructor(prisma: PrismaClient, enabled: boolean) {
    this.prisma = prisma;
    this.enabled = enabled;
  }

  async launchTask(input: CopilotTaskRequest): Promise<CopilotTask> {
    if (input.headBranch && (!/^ccc\/[A-Za-z0-9._/-]+$/.test(input.headBranch) || input.headBranch === input.baseBranch)) {
      throw new ApiError(400, 'SDK_BRANCH_INVALID', 'Wykonawca wymaga osobnej gałęzi ccc/, innej niż baza PR.');
    }
    const heartbeat = await this.prisma.sdkTaskRunnerHeartbeat.findUnique({ where: { id: 'local-sdk' } });
    if (!this.enabled || !taskRunnerReady(heartbeat)) {
      throw new ApiError(503, 'SDK_EXECUTION_UNAVAILABLE', 'Wykonawca Copilot SDK nie jest gotowy.');
    }
    if (!input.botId) throw new ApiError(400, 'TASK_BOT_REQUIRED', 'Wybierz bota SDK.');
    const bot = await this.prisma.bot.findUnique({ where: { id: input.botId }, include: botRepositoryInclude });
    if (!bot || bot.repository !== input.repository || isMandatoryOpenAiLeader(bot)) {
      throw new ApiError(409, 'SDK_BOT_INVALID', 'Bot nie jest wykonawcą SDK tego repozytorium.');
    }
    botRepositoryAccount(bot);
    const run = await this.prisma.$transaction(async tx => {
      await tx.$queryRaw`SELECT "id" FROM "Bot" WHERE "id" = ${bot.id} FOR UPDATE`;
      const task = input.taskId ? await tx.projectTask.findFirst({
        where: { id: input.taskId, botId: bot.id, userId: bot.userId, projectId: bot.projectId },
      }) : await tx.projectTask.create({
        data: {
          userId: bot.userId, projectId: bot.projectId, botId: bot.id,
          title: `Copilot SDK: ${input.headBranch ?? bot.name}`.slice(0, 200),
          description: 'Zadanie wykonawcy SDK. Wynik wymaga przeglądu przed publikacją.',
        },
      });
      if (!task) throw new ApiError(404, 'TASK_NOT_FOUND', 'Nie znaleziono zadania bota.');
      const active = await tx.taskRun.findFirst({
        where: { taskId: task.id, status: { in: ['QUEUED', 'RUNNING', 'AWAITING_REVIEW', 'APPROVED', 'PUSHED'] } },
      });
      if (active) throw new ApiError(409, 'RUN_ALREADY_ACTIVE', 'To zadanie ma już aktywne uruchomienie SDK.');
      await setProjectTaskWorkStatus(tx, task.id, 'IN_PROGRESS');
      return tx.taskRun.create({
        data: {
          userId: bot.userId, botId: bot.id, taskId: task.id, repository: bot.repository,
          defaultBranch: input.baseBranch, requestedBranch: input.headBranch,
          sourceBranch: input.sourceBranch,
          executionPrompt: input.prompt,
        },
      });
    });
    return taskResult(run);
  }

  async getTask(input: Pick<CopilotTaskRequest, 'accessToken' | 'repository'> & { taskId: string }): Promise<CopilotTask> {
    const run = await this.prisma.taskRun.findUnique({ where: { id: input.taskId } });
    if (!run || run.repository !== input.repository) {
      throw new ApiError(404, 'SDK_RUN_NOT_FOUND', 'Nie znaleziono wykonania SDK. Historyczne zadania GitHub Agents nie są ponawiane automatycznie.');
    }
    return taskResult(run);
  }

  async findTasksForRecovery(input: CopilotTaskRecoveryRequest): Promise<CopilotTask[]> {
    const runs = await this.prisma.taskRun.findMany({
      where: {
        repository: input.repository,
        requestedBranch: input.headBranch,
        createdAt: { gte: new Date(input.createdAfter) },
        ...(input.marker
          ? { executionPrompt: { contains: input.marker } }
          : {}),
      },
      orderBy: { createdAt: 'desc' },
      take: 101,
    });
    if (runs.length > 100)
      throw new ApiError(
        409,
        'GITHUB_AGENT_TASK_SEARCH_INCOMPLETE',
        'Wyszukiwanie odzyskiwania zwróciło zbyt wiele zadań.',
      );
    return runs.map(taskResult);
  }
}
