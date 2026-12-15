import { randomUUID } from 'node:crypto';
import type { PrismaClient, Prisma, TaskRun } from '../../src/generated/prisma/client.ts';
import { z } from 'zod';
import {
  changesBetween, leaseDurationMs, maxRunEvents, runDurationMs, taskRunConcurrency,
} from './task-run-bounds.ts';
import { decryptTaskCredential } from './task-run-credentials.ts';
import { readTaskRepository } from './task-run-repository.ts';
import { DockerTaskSandbox, removeTaskSandbox } from './task-run-sandbox.ts';
import { executeTaskSession } from './task-run-session.ts';
import { decryptSecret } from '../../src/security/secrets.ts';
import { parseServiceAdapterConfig } from '../../src/workspace/service-adapters.ts';
import { buildBotSkillKnowledgeContext } from '../../src/workspace/skill-knowledge.ts';
import { botRuntimeTemplate, readCustomElements } from '../../src/workspace/custom-bots.ts';
import { botRepositoryAccount, botRepositoryInclude } from '../../src/workspace/bot-repository.ts';
import { transitionSdkStage } from '../../src/workspace/sdk-stage.ts';
import { setProjectTaskWorkStatus } from '../../src/workspace/task-hierarchy.ts';
import { TaskRunFailure } from './task-run-account.ts';
import { openRouterGenerationCostMicros } from './task-run-openrouter.ts';
import { sizeComplexity } from '../../src/ai/model-router.ts';
import { selectTaskRunModel } from './task-run-models.ts';
import {
  externalProviderIds, localToolProviderIds,
  type ExecuteServiceAdapter, type ExternalProviderId, type LocalToolProviderId,
} from './task-run-tools.ts';

export async function claimTaskRun(
  prisma: PrismaClient,
  now = new Date(),
  maxConcurrentRuns = taskRunConcurrency(),
): Promise<TaskRun | null> {
  if (!Number.isSafeInteger(maxConcurrentRuns) || maxConcurrentRuns < 1 || maxConcurrentRuns > 8) {
    throw new Error('SDK_TASK_CONCURRENCY_INVALID');
  }
  return prisma.$transaction(async (tx) => {
    await tx.$queryRaw`SELECT 1 AS locked FROM pg_advisory_xact_lock(10626002031::bigint)`;
    // Serialize only the slot allocation; executions run concurrently after the transaction commits.
    if (await tx.taskRun.count({ where: { status: 'RUNNING' } }) >= maxConcurrentRuns) return null;
    const next = await tx.taskRun.findFirst({
      where: { status: 'QUEUED', cancelRequested: false },
      orderBy: [{ queuedAt: 'asc' }, { id: 'asc' }],
    });
    if (!next) return null;
    const leaseToken = randomUUID();
    const claimed = await tx.taskRun.updateMany({
      where: { id: next.id, status: 'QUEUED', cancelRequested: false },
      data: {
        status: 'RUNNING', leaseToken, leaseExpiresAt: new Date(now.getTime() + leaseDurationMs),
        startedAt: now,
      },
    });
    if (claimed.count !== 1) return null;
    return tx.taskRun.findUniqueOrThrow({ where: { id: next.id } });
  });
}

function fence(job: TaskRun) {
  return {
    id: job.id, status: 'RUNNING' as const, leaseToken: job.leaseToken,
    leaseExpiresAt: { gt: new Date() },
  };
}

function isExternalProvider(provider: string): provider is ExternalProviderId {
  return externalProviderIds.some(candidate => candidate === provider);
}

function isLocalToolProvider(provider: string): provider is LocalToolProviderId {
  return localToolProviderIds.some(candidate => candidate === provider);
}

function adapterCredentials(assignments: readonly { configuration?: Record<string, unknown> }[]): string[] {
  const credentials = new Set<string>();
  for (const assignment of assignments) {
    for (const [name, value] of Object.entries(assignment.configuration ?? {})) {
      if (/(?:password|secret|token|apikey|accesskey|username|credential|auth)/i.test(name) &&
          typeof value === 'string' && value.length > 0) credentials.add(value);
    }
  }
  return [...credentials];
}

async function finishFailure(
  prisma: PrismaClient,
  job: TaskRun,
  stale = false,
  failure?: TaskRunFailure,
): Promise<void> {
  await prisma.$transaction(async (tx) => {
    const current = await tx.taskRun.findFirst({
      where: { id: job.id, status: 'RUNNING', leaseToken: job.leaseToken },
      select: { cancelRequested: true },
    });
    if (!current) return;
    const failed = await tx.taskRun.updateMany({
      where: {
        id: job.id, status: 'RUNNING', leaseToken: job.leaseToken,
        ...(stale ? {} : { leaseExpiresAt: { gt: new Date() } }),
      },
      data: {
        status: current.cancelRequested ? 'CANCELLED' : 'FAILED', finishedAt: new Date(),
        leaseToken: null, leaseExpiresAt: null,
        errorCode: current.cancelRequested ? 'SDK_TASK_CANCELLED' : stale ? 'SDK_TASK_INTERRUPTED' : failure?.code ?? 'SDK_TASK_FAILED',
        errorMessage: current.cancelRequested || stale
          ? 'Execution stopped; no changes were pushed. Retry only after reviewing the task.'
          : failure?.message ?? 'Execution stopped; no changes were pushed. Retry only after reviewing the task.',
      },
    });
    if (failed.count === 1) {
      const task = await tx.projectTask.findUniqueOrThrow({ where: { id: job.taskId } });
      await transitionSdkStage(tx, task, current.cancelRequested ? 'CANCELLED' : 'FAILED', job.id);
      await setProjectTaskWorkStatus(tx, job.taskId, 'TODO');
    }
  });
}

export async function reapExpiredTaskRun(
  prisma: PrismaClient, removeSandbox = removeTaskSandbox,
): Promise<boolean> {
  const stale = await prisma.taskRun.findFirst({
    where: { status: 'RUNNING', OR: [{ leaseExpiresAt: { lte: new Date() } }, { leaseExpiresAt: null }] },
    orderBy: { queuedAt: 'asc' },
  });
  if (!stale) return false;
  if (stale.leaseToken) await removeSandbox(`ccc-sdk-task-${stale.leaseToken}`);
  await finishFailure(prisma, stale, true);
  return true;
}

export interface ProcessTaskRunOptions {
  prisma: PrismaClient;
  encryptionKey: string;
  fetcher?: typeof fetch;
  modelCatalogFetcher?: typeof fetch;
  signal?: AbortSignal;
  env?: NodeJS.ProcessEnv;
  executeServiceAdapter?: ExecuteServiceAdapter;
  repositoryReader?: typeof readTaskRepository;
  sessionRunner?: typeof executeTaskSession;
  sandboxFactory?: (leaseToken: string, signal: AbortSignal) => Pick<DockerTaskSandbox, 'start' | 'request' | 'snapshot' | 'stop'>;
}

async function assertSourceRepositoryAccount(options: {
  prisma: PrismaClient;
  userId: string;
  projectId: string;
  accountId: string;
}): Promise<void> {
  const { prisma, userId, projectId, accountId } = options;
  const source = await prisma.sourceWorkspace.findUnique({
    where: { projectId },
    select: { adminUserId: true, githubAccountId: true },
  });
  if (!source) return;
  if (source.adminUserId !== userId || source.githubAccountId !== accountId) {
    throw new TaskRunFailure(
      'SOURCE_ACCOUNT_CHANGED',
      'Konto GitHub projektu Source zmieniło się. Odśwież zadanie przed ponownym uruchomieniem.',
    );
  }
}

export async function processTaskRun(options: ProcessTaskRunOptions): Promise<boolean> {
  const { prisma } = options;
  const env = options.env ?? process.env;
  if (env.SDK_TASK_EXECUTION_ENABLED !== 'true') return false;
  options.signal?.throwIfAborted();
  const job = await claimTaskRun(prisma, new Date(), taskRunConcurrency(env));
  if (!job) return false;
  const controller = new AbortController();
  const signal = AbortSignal.any([
    controller.signal, AbortSignal.timeout(runDurationMs),
    ...(options.signal ? [options.signal] : []),
  ]);
  let sandbox: ReturnType<NonNullable<ProcessTaskRunOptions['sandboxFactory']>> | undefined;
  let cleanup: Promise<void> | undefined;
  let monitor: ReturnType<typeof setInterval> | undefined;
  let checking = false;
  let seq = 0;
  let aborted = false;
  const stopSandbox = () => cleanup ??= (sandbox?.stop() ?? Promise.resolve()).catch(() => {
    throw new Error('SDK_TASK_SANDBOX_CLEANUP_FAILED');
  });
  const abort = () => {
    aborted = true;
    void stopSandbox().catch(() => undefined);
  };
  signal.addEventListener('abort', abort, { once: true });
  const check = async () => {
    signal.throwIfAborted();
    if ((options.env ?? process.env).SDK_TASK_EXECUTION_ENABLED !== 'true') {
      controller.abort();
      throw new Error('Task execution disabled.');
    }
    const owned = await prisma.taskRun.findFirst({
      where: { ...fence(job), cancelRequested: false }, select: { id: true },
    });
    if (!owned) {
      controller.abort();
      throw new Error('Task cancelled or lease lost.');
    }
  };
  const event = async (text: string) => {
    await check();
    if (seq >= maxRunEvents) throw new Error('Event limit exceeded.');
    const nextSeq = ++seq;
    await prisma.$transaction(async (tx) => {
      // The update holds a row lock until the bounded event is written.
      const owned = await tx.taskRun.updateMany({
        where: { ...fence(job), cancelRequested: false }, data: { sessionId: job.sessionId },
      });
      if (owned.count !== 1) throw new Error('Lease lost.');
      await tx.taskRunEvent.create({ data: { runId: job.id, seq: nextSeq, kind: 'SDK_PROGRESS', text } });
    });
  };
  try {
    seq = (await prisma.taskRunEvent.findFirst({
      where: { runId: job.id }, orderBy: { seq: 'desc' }, select: { seq: true },
    }))?.seq ?? 0;
    if (seq >= maxRunEvents) throw new Error('Event limit exceeded.');
    monitor = setInterval(() => {
      if (checking) return;
      checking = true;
      void check().catch(() => controller.abort()).finally(() => { checking = false; });
    }, 1000);
    const context = await prisma.taskRun.findUniqueOrThrow({
      where: { id: job.id },
      include: {
        task: {
          include: {
            project: { select: { id: true, userId: true, repository: true, deletedAt: true } },
            prerequisites: { include: { dependsOn: { select: { status: true } } } },
          },
        },
        bot: {
          include: {
            definition: { select: { template: true } },
            ...botRepositoryInclude,
            integrations: {
              select: {
                connectionId: true,
                connection: { select: { userId: true, enabled: true, provider: true, encryptedConfig: true } },
              },
            },
          },
        },
      },
    });
    const { task, bot } = context;
    const source = await prisma.sourceWorkspace.findUnique({
      where: { projectId: task.projectId },
      select: { id: true },
    });
    const account = botRepositoryAccount(bot);
    const automation = bot.automation;
    if (
      task.userId !== job.userId || bot.userId !== job.userId || account.userId !== job.userId ||
      task.project.userId !== job.userId || task.botId !== job.botId || task.status === 'COMPLETED' ||
      bot.repository !== job.repository || bot.projectId !== task.projectId || task.project.deletedAt ||
      (task.project.repository !== null && task.project.repository !== job.repository) ||
      account.status !== 'ACTIVE' || (account.tokenExpiresAt && account.tokenExpiresAt <= new Date()) ||
      task.prerequisites.some((item) => item.dependsOn.status !== 'COMPLETED') ||
      (automation !== null && typeof automation === 'object' && !Array.isArray(automation) && automation.kind === 'OPENAI_TEAM_LEADER')
    ) throw new Error('Task context is no longer authorized.');
    const template = botRuntimeTemplate(bot);
    await assertSourceRepositoryAccount({
      prisma, userId: job.userId, projectId: task.projectId, accountId: account.id,
    });
    const skillKnowledge = await buildBotSkillKnowledgeContext(template, 36 * 1024);
    const botMaterials = readCustomElements(template);
    const prompt = JSON.stringify({
      ...(job.executionPrompt ? { executionInstructions: job.executionPrompt } : {}),
      task: { title: task.title, description: task.description, acceptanceCriteria: task.acceptanceCriteria, fileScopes: task.fileScopes },
      botInstructions: [bot.systemPrompt, skillKnowledge].filter(Boolean).join('\n\n'),
      ...(botMaterials.length ? { referenceMaterials: botMaterials.map(item => ({
        id: item.id, name: item.name, images: item.images.map(image => image.name),
        readTool: 'bot_material_read',
      })) } : {}),
    });
    if (Buffer.byteLength(prompt) > 64 * 1024) throw new Error('Task context exceeded its safety limit.');
    const modelRoute = await selectTaskRunModel('repair', sizeComplexity('repair', {
      characters: Buffer.byteLength(prompt),
      items: task.acceptanceCriteria.length + task.fileScopes.length + task.prerequisites.length,
    }), { fetcher: options.modelCatalogFetcher });
    await event(
      `OpenRouter model route: ${modelRoute.model.id} (${modelRoute.model.tier}), ` +
      `complexity ${modelRoute.complexity}/5; ${modelRoute.reason}; ` +
      `current price input=${modelRoute.model.inputPricePerToken}/token, ` +
      `output=${modelRoute.model.outputPricePerToken}/token; context=${modelRoute.model.contextLength}.`,
    );
    const repositoryToken = decryptTaskCredential(account.encryptedAccessToken, options.encryptionKey);
    const openRouterApiKey = (options.env ?? process.env).OPENROUTER_API_KEY?.trim() ?? '';
    const assignments = bot.integrations.flatMap(assignment => {
      if (!assignment.connection.enabled || assignment.connection.userId !== job.userId ||
          (!isExternalProvider(assignment.connection.provider) &&
            !isLocalToolProvider(assignment.connection.provider))) return [];
      const provider = assignment.connection.provider;
      const rawConfiguration = JSON.parse(
        decryptSecret(assignment.connection.encryptedConfig, options.encryptionKey),
      );
      const configuration = isExternalProvider(provider)
        ? parseServiceAdapterConfig(provider, rawConfiguration)
        : z.object({ enabled: z.literal(true) }).strict().parse(rawConfiguration);
      return [{
        connectionId: assignment.connectionId,
        provider,
        enabled: true,
        configuration,
      }];
    });
    const credentials = [repositoryToken, openRouterApiKey, ...adapterCredentials(assignments)].filter(Boolean);
    await event('Claimed bounded SDK execution; push disabled.');
    const repository = await (options.repositoryReader ?? readTaskRepository)({
      repository: job.repository, branch: job.sourceBranch ?? job.defaultBranch, token: repositoryToken, signal,
    });
    await check();
    if (!job.leaseToken) throw new Error('Missing execution lease.');
    sandbox = (options.sandboxFactory ?? ((leaseToken, parentSignal) => new DockerTaskSandbox(leaseToken, parentSignal)))(job.leaseToken, signal);
    await sandbox.start(repository.files);
    await event('Repository loaded in isolated, offline sandbox.');
    const result = await (options.sessionRunner ?? executeTaskSession)({
      openRouterApiKey, model: modelRoute.model.id, prompt, sandbox, signal, beforeTool: check, botMaterials,
      onProgress: () => event('Isolated tool operation completed.'),
      ...(source ? { onUsage: async usage => {
        await prisma.$transaction(async tx => {
          const owned = await tx.taskRun.updateMany({
            where: fence(job),
            data: { sessionId: job.sessionId },
          });
          if (owned.count !== 1) throw new Error('Lease lost while recording SDK usage.');
          await tx.taskRunUsage.createMany({
            data: [{
              ...usage, occurredAt: new Date(usage.occurredAt),
              providerCostMicros: null, runId: job.id, accountId: account.id,
            }],
            skipDuplicates: true,
          });
        });
        if (!usage.providerCallId) throw new Error('SDK_OPENROUTER_GENERATION_ID_MISSING');
        const providerUsage = await openRouterGenerationCostMicros(
          usage.providerCallId, openRouterApiKey, signal, options.fetcher,
        );
        await prisma.$transaction(async tx => {
          const owned = await tx.taskRun.updateMany({
            where: fence(job),
            data: { sessionId: job.sessionId },
          });
          if (owned.count !== 1) throw new Error('Lease lost while finalizing provider usage.');
          await tx.taskRunUsage.updateMany({
            where: { eventId: usage.eventId, runId: job.id },
            data: { model: providerUsage.model, providerCostMicros: providerUsage.costMicros },
          });
        });
      } } : {}),
      assignments,
      executeServiceAdapter: options.executeServiceAdapter,
    });
    await check();
    const changes = changesBetween(repository.files, await sandbox.snapshot());
    // Exported content must never contain the credential, even if a future runtime
    // unexpectedly echoes it. No model text or raw process output is persisted.
    if (changes.some((change) => credentials.some(credential =>
      change.path.includes(credential) || (change.contentBase64 &&
        Buffer.from(change.contentBase64, 'base64').includes(Buffer.from(credential))),
    ))) {
      throw new Error('Credential detected in proposed output.');
    }
    await stopSandbox();
    await check();
    await prisma.$transaction(async (tx) => {
      const saved = await tx.taskRun.updateMany({
        where: { ...fence(job), cancelRequested: false },
        data: {
          status: 'AWAITING_REVIEW', baseSha: repository.baseSha,
          summary: `${changes.length} proposed file changes. Manual review required; nothing pushed.`,
          changes: changes as unknown as Prisma.InputJsonValue,
          sessionId: result.sessionId, testsPassed: result.testsPassed,
          testCommand: result.testsPassed === null ? null : 'node --test (explicit sandbox test files)',
          testOutput: result.testsPassed === null ? null : result.testsPassed ? 'Isolated tests passed; raw logs withheld.' : 'Isolated tests failed; raw logs withheld.',
          finishedAt: new Date(), leaseToken: null, leaseExpiresAt: null,
          errorCode: null, errorMessage: null,
        },
      });
      if (saved.count !== 1) throw new Error('Task cancelled or lease lost.');
      await transitionSdkStage(tx, task, 'TESTING', job.id);
      await transitionSdkStage(tx, task, 'WAITING_APPROVAL', job.id);
      await tx.botMessage.create({
        data: {
          botId: job.botId, taskId: job.taskId, teamId: task.teamId,
          eventKey: `sdk-run:${job.id}:review`, role: 'ASSISTANT', status: 'SENT',
          content: `Copilot SDK zakończył wykonanie zadania. Zmienione pliki: ${changes.map(change => change.path).join(', ') || 'brak'}. Wynik oczekuje na zatwierdzenie; etap nie jest jeszcze ukończony.`,
          payload: { runId: job.id, sessionId: result.sessionId, testsPassed: result.testsPassed },
        },
      });
      await tx.notification.create({
        data: {
          userId: job.userId, botId: job.botId, type: 'SDK_RUN_REVIEW_REQUIRED',
          title: 'Copilot SDK: wynik gotowy do przeglądu',
          body: `Zadanie „${task.title}”: ${changes.length} zmian. Przejrzyj wynik i zatwierdź go przed publikacją.`,
        },
      });
    });
  } catch (error) {
    controller.abort();
    // Leave RUNNING if cleanup fails. Recovery must remove the sandbox before
    // terminalizing/releasing capacity; do not make an orphan look successful.
    await stopSandbox();
    await finishFailure(
      prisma,
      job,
      false,
      error instanceof TaskRunFailure ? error : undefined,
    );
  } finally {
    if (monitor) clearInterval(monitor);
    signal.removeEventListener('abort', abort);
    if (!aborted) controller.abort();
    await stopSandbox();
  }
  return true;
}
