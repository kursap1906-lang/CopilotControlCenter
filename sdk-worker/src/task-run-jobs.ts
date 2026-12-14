import { randomUUID } from 'node:crypto';
import type { PrismaClient, Prisma, TaskRun, GitHubAccount } from '../../src/generated/prisma/client.ts';
import { z } from 'zod';
import {
  changesBetween, leaseDurationMs, maxRunEvents, runDurationMs,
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
import { verifyRepositoryAccess } from '../../src/github/repository-access.ts';
import { ApiError } from '../../src/http/errors.ts';
import { discoverAccountMetadata } from './metadata.ts';
import {
  classifyAccountQuota,
  freshAccountQuotaState,
  TaskRunFailure,
  type AccountQuotaState,
} from './task-run-account.ts';
import {
  externalProviderIds, localToolProviderIds,
  type ExecuteServiceAdapter, type ExternalProviderId, type LocalToolProviderId,
} from './task-run-tools.ts';

export async function claimTaskRun(prisma: PrismaClient, now = new Date()): Promise<TaskRun | null> {
  return prisma.$transaction(async (tx) => {
    await tx.$queryRaw`SELECT 1 AS locked FROM pg_advisory_xact_lock(10626002031::bigint)`;
    // One bounded local execution globally. Expired jobs must be cleaned, never retried.
    if (await tx.taskRun.findFirst({ where: { status: 'RUNNING' }, select: { id: true } })) return null;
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
  discoverAccountMetadata?: typeof discoverAccountMetadata;
  verifyRepository?: typeof verifyRepositoryAccess;
  signal?: AbortSignal;
  env?: NodeJS.ProcessEnv;
  executeServiceAdapter?: ExecuteServiceAdapter;
  repositoryReader?: typeof readTaskRepository;
  sessionRunner?: typeof executeTaskSession;
  sandboxFactory?: (leaseToken: string, signal: AbortSignal) => Pick<DockerTaskSandbox, 'start' | 'request' | 'snapshot' | 'stop'>;
}

async function refreshAccountQuota(
  prisma: PrismaClient,
  account: GitHubAccount,
  encryptionKey: string,
  signal?: AbortSignal,
  discover: typeof discoverAccountMetadata = discoverAccountMetadata,
): Promise<AccountQuotaState> {
  const token = decryptSecret(account.encryptedAccessToken, encryptionKey);
  const metadata = await discover(token, signal);
  const state = classifyAccountQuota(metadata.quota);
  const fetchedAt = new Date();
  await prisma.$transaction(async (tx) => {
    await tx.$queryRaw`SELECT pg_advisory_xact_lock(10626002030::bigint)`;
    const previous = await tx.sdkAccountMetadata.findUnique({
      where: { githubAccountId: account.id },
      select: { status: true },
    });
    if (previous?.status === 'RUNNING') return;
    await tx.sdkAccountMetadata.upsert({
      where: { githubAccountId: account.id },
      create: {
        githubAccountId: account.id,
        status: 'READY',
        catalog: metadata.catalog,
        quota: metadata.quota,
        fetchedAt,
        requestedAt: fetchedAt,
      },
      update: {
        status: 'READY',
        catalog: metadata.catalog,
        quota: metadata.quota,
        fetchedAt,
        requestedAt: fetchedAt,
        errorCode: null,
        errorMessage: null,
        leaseToken: null,
        leaseExpiresAt: null,
      },
    });
    await tx.auditEvent.create({
      data: {
        userId: account.userId,
        action: 'SDK_ACCOUNT_METADATA_REFRESHED',
        targetType: 'GitHubAccount',
        targetId: account.id,
        details: { readOnly: true, sessionsCreated: 0, automaticFailoverCheck: true },
      },
    });
  });
  return state;
}

async function selectSourceRepositoryAccount(options: {
  prisma: PrismaClient;
  userId: string;
  projectId: string;
  repository: string;
  account: GitHubAccount;
  encryptionKey: string;
  fetcher: typeof fetch;
  signal: AbortSignal;
  discover?: typeof discoverAccountMetadata;
  verifyRepository?: typeof verifyRepositoryAccess;
}): Promise<GitHubAccount> {
  const { prisma, userId, projectId, repository, encryptionKey, fetcher, signal } = options;
  const source = await prisma.sourceWorkspace.findUnique({
    where: { projectId },
    select: { adminUserId: true, githubAccountId: true },
  });
  if (!source) return options.account;
  if (source.adminUserId !== userId || source.githubAccountId !== options.account.id) {
    throw new TaskRunFailure(
      'SOURCE_ACCOUNT_CHANGED',
      'Konto GitHub projektu Source zmieniło się. Odśwież zadanie przed ponownym uruchomieniem.',
    );
  }
  const accounts = await prisma.gitHubAccount.findMany({
    where: { userId, status: 'ACTIVE' },
    orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
    include: { sdkMetadata: true },
  });
  const current = accounts.find((account) => account.id === options.account.id);
  if (!current) {
    throw new TaskRunFailure(
      'SOURCE_ACCOUNT_UNAVAILABLE',
      'Nie można odczytać aktywnego konta GitHub projektu Source.',
    );
  }
  const accountQuota = async (account: typeof current): Promise<AccountQuotaState> => {
    const cached = freshAccountQuotaState(account.sdkMetadata);
    if (cached !== null) return cached;
    return refreshAccountQuota(
      prisma,
      account,
      encryptionKey,
      signal,
      options.discover,
    );
  };
  let currentQuota: AccountQuotaState;
  try {
    currentQuota = await accountQuota(current);
  } catch {
    throw new TaskRunFailure(
      'SOURCE_ACCOUNT_QUOTA_UNAVAILABLE',
      'Nie udało się potwierdzić limitu Copilot wybranego konta GitHub.',
    );
  }
  if (currentQuota !== 'exhausted') return options.account;

  let quotaAvailable = 0;
  let quotaUnverified = 0;
  let repositoryDenied = 0;
  for (const candidate of accounts) {
    if (
      candidate.id === current.id ||
      candidate.tokenExpiresAt && candidate.tokenExpiresAt <= new Date()
    ) continue;
    let quota: AccountQuotaState;
    try {
      quota = await accountQuota(candidate);
    } catch {
      quotaUnverified++;
      continue;
    }
    if (quota !== 'available') continue;
    quotaAvailable++;
    try {
      await (options.verifyRepository ?? verifyRepositoryAccess)({
        prisma,
        userId,
        githubAccountId: candidate.id,
        repository,
        encryptionKey,
        fetcher,
      });
    } catch (error) {
      if (error instanceof ApiError && [401, 403, 404].includes(error.statusCode)) {
        repositoryDenied++;
        continue;
      }
      throw new TaskRunFailure(
        'SOURCE_ACCOUNT_VALIDATION_FAILED',
        'Nie udało się bezpiecznie zweryfikować alternatywnego konta GitHub. Spróbuj ponownie.',
      );
    }
    await prisma.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT "id" FROM "Project" WHERE "id" = ${projectId} AND "userId" = ${userId} FOR UPDATE`;
      const currentSource = await tx.sourceWorkspace.findUnique({
        where: { projectId },
        select: { adminUserId: true, githubAccountId: true },
      });
      if (
        currentSource?.adminUserId !== userId ||
        currentSource.githubAccountId !== current.id
      ) {
        throw new TaskRunFailure(
          'SOURCE_ACCOUNT_CHANGED',
          'Konto GitHub projektu Source zmieniło się równolegle. Odśwież widok.',
        );
      }
      const projectChanged = await tx.project.updateMany({
        where: { id: projectId, userId, mainGithubAccountId: current.id },
        data: { mainGithubAccountId: candidate.id },
      });
      const sourceChanged = await tx.sourceWorkspace.updateMany({
        where: { projectId, adminUserId: userId, githubAccountId: current.id },
        data: { githubAccountId: candidate.id },
      });
      if (projectChanged.count !== 1 || sourceChanged.count !== 1) {
        throw new TaskRunFailure(
          'SOURCE_ACCOUNT_CHANGED',
          'Nie udało się bezpiecznie przełączyć konta GitHub. Odśwież widok.',
        );
      }
      await tx.auditEvent.create({
        data: {
          userId,
          action: 'SOURCE_GITHUB_ACCOUNT_FAILOVER',
          targetType: 'Project',
          targetId: projectId,
          details: {
            fromAccountId: current.id,
            toAccountId: candidate.id,
            reason: 'COPILOT_QUOTA_EXHAUSTED',
          },
        },
      });
    });
    return candidate;
  }
  const code = quotaAvailable && repositoryDenied
    ? 'SOURCE_ACCOUNT_REPOSITORY_UNAVAILABLE'
    : quotaUnverified
      ? 'SOURCE_ACCOUNT_QUOTA_UNAVAILABLE'
      : 'SOURCE_QUOTA_EXHAUSTED';
  const message = code === 'SOURCE_ACCOUNT_REPOSITORY_UNAVAILABLE'
    ? 'Pozostałe konta GitHub nie mają zapisu do repozytorium projektu Source.'
    : code === 'SOURCE_ACCOUNT_QUOTA_UNAVAILABLE'
      ? 'Nie udało się potwierdzić dostępnego limitu na pozostałych kontach GitHub.'
      : 'Wyczerpano limity Copilot na wszystkich połączonych kontach GitHub.';
  throw new TaskRunFailure(code, message);
}

export async function processTaskRun(options: ProcessTaskRunOptions): Promise<boolean> {
  const { prisma } = options;
  if ((options.env ?? process.env).SDK_TASK_EXECUTION_ENABLED !== 'true') return false;
  options.signal?.throwIfAborted();
  const job = await claimTaskRun(prisma);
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
    let account = botRepositoryAccount(bot);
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
    account = await selectSourceRepositoryAccount({
    prisma,
    userId: job.userId,
    projectId: task.projectId,
    repository: job.repository,
    account,
    encryptionKey: options.encryptionKey,
    fetcher: options.fetcher ?? fetch,
    signal,
    discover: options.discoverAccountMetadata,
    verifyRepository: options.verifyRepository,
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
    const repositoryToken = decryptTaskCredential(account.encryptedAccessToken, options.encryptionKey);
    const token = repositoryToken;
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
    const credentials = [token, repositoryToken, ...adapterCredentials(assignments)];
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
      token, prompt, sandbox, signal, beforeTool: check, botMaterials,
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
              runId: job.id, accountId: account.id,
            }],
            skipDuplicates: true,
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
