import type { PrismaClient, TaskRun } from '../generated/prisma/client.ts';
import { copilotCapabilities, type CopilotProvider, type CopilotTask, type CopilotTaskProposalRequest, type CopilotTaskRecoveryRequest, type CopilotTaskRequest } from '../github/copilot-provider.ts';
import { ApiError } from '../http/errors.ts';
import { botRepositoryAccount, botRepositoryInclude } from './bot-repository.ts';
import { taskRunnerReady } from './task-runner-health.ts';
import { isMandatoryOpenAiLeader } from './team-leader.ts';
import { setProjectTaskWorkStatus } from './task-hierarchy.ts';
import { runChangesSchema } from './run-shared.ts';
import { GitHubRepositoryProvider } from './repository-provider.ts';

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
  private readonly fetcher: typeof fetch;

  constructor(prisma: PrismaClient, enabled: boolean, fetcher: typeof fetch = fetch) {
    this.prisma = prisma;
    this.enabled = enabled;
    this.fetcher = fetcher;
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

  async publishTaskProposal(input: CopilotTaskProposalRequest): Promise<CopilotTask> {
    const run = await this.prisma.taskRun.findUnique({
      where: { id: input.taskId },
      include: { task: { select: { userId: true, teamId: true, botId: true, title: true } } },
    });
    if (
      !run || run.repository !== input.repository || run.userId !== input.userId ||
      run.botId !== input.botId || run.task.userId !== input.userId ||
      run.task.teamId !== input.teamId || run.task.botId !== input.botId ||
      run.requestedBranch !== input.branch || run.defaultBranch !== input.baseBranch
    ) {
      throw new ApiError(409, 'SDK_PROPOSAL_TASK_MISMATCH', 'Wynik SDK nie odpowiada zadaniu, zespołowi lub gałęzi.');
    }
    if (run.status === 'PR_OPENED') return taskResult(run);
    if (run.status !== 'AWAITING_REVIEW') {
      throw new ApiError(409, 'SDK_PROPOSAL_NOT_READY', 'Wynik SDK nie oczekuje na publikację.');
    }
    if (run.testsPassed !== true) {
      throw new ApiError(409, 'SDK_PROPOSAL_TESTS_REQUIRED', 'Wynik SDK nie zawiera potwierdzenia pomyślnych testów.');
    }
    if (!run.baseSha) throw new ApiError(409, 'SDK_PROPOSAL_BASE_MISSING', 'Wynik SDK nie zawiera commita bazowego.');
    const parsed = runChangesSchema.safeParse(run.changes);
    if (!parsed.success || !parsed.data.length) {
      throw new ApiError(409, 'SDK_PROPOSAL_CHANGES_INVALID', 'Wynik SDK nie zawiera prawidłowych zmian.');
    }
    const report = parsed.data.find(change => change.path === input.reportPath);
    if (!report || report.status === 'deleted') {
      throw new ApiError(409, 'SDK_PROPOSAL_REPORT_REQUIRED', 'Wynik SDK nie zawiera wymaganego raportu zadania.');
    }
    if (parsed.data.some(change =>
      change.path !== input.reportPath &&
      !input.fileScopes.some(scope => change.path === scope || change.path.startsWith(`${scope}/`)),
    )) {
      throw new ApiError(409, 'SDK_PROPOSAL_SCOPE_CONFLICT', 'Wynik SDK zmienia pliki poza zakresem przydzielonego zadania.');
    }
    const repository = new GitHubRepositoryProvider(input.repository, input.accessToken, this.fetcher);
    const { commitSha } = await repository.publishChanges({
      branch: input.branch, baseSha: run.baseSha, taskRunId: run.id,
      title: run.task.title, changes: parsed.data,
    });
    const pull = await repository.ensurePullRequest({
      branch: input.branch, baseBranch: input.baseBranch, expectedHeadSha: commitSha,
      title: run.task.title,
      body: `Automatyczna propozycja zadania zespołu Copilot Control Center (run ${run.id}).\n\nTesty wykonane przez izolowanego Workera: zaliczone. Wymagany jest przegląd lidera i akceptacja właściciela etapu.`,
    });
    const updated = await this.prisma.$transaction(async tx => {
      const claimed = await tx.taskRun.updateMany({
        where: { id: run.id, status: 'AWAITING_REVIEW', testsPassed: true },
        data: {
          status: 'PR_OPENED', branchName: input.branch,
          pushedCommitSha: commitSha, pullRequestUrl: pull.url,
        },
      });
      if (!claimed.count) {
        const current = await tx.taskRun.findUniqueOrThrow({ where: { id: run.id } });
        if (current.status === 'PR_OPENED' && current.pushedCommitSha === commitSha) return current;
        throw new ApiError(409, 'SDK_PROPOSAL_CHANGED', 'Wynik SDK został zmieniony podczas publikacji.');
      }
      await tx.auditEvent.create({
        data: {
          userId: input.userId, botId: input.botId, action: 'TASK_RUN_AUTO_PUBLISHED',
          targetType: 'TaskRun', targetId: run.id,
          details: { branch: input.branch, commitSha, pullRequestUrl: pull.url, files: parsed.data.length },
        },
      });
      return tx.taskRun.findUniqueOrThrow({ where: { id: run.id } });
    });
    return taskResult(updated);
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
