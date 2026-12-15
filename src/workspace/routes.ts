import { createHash, randomUUID } from 'node:crypto';
import { getBotAvailabilityOverrides } from './bot-availability.ts';
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { closeBriefTokenPools } from '../ai/project-brief-token-pool.ts';
import type { Antivirus } from '../security/antivirus.ts';
import { lockTokenWallet, microsPerToken } from '../ai/tokens.ts';
import { z } from 'zod';
import type { Prisma, PrismaClient } from '../generated/prisma/client.ts';
import type { VerifiedRepository } from '../github/repository-access.ts';
import { ApiError, isUniqueConstraintError, parseRequest } from '../http/errors.ts';
import {
  botKnowledgeBaseVersion,
  getBotKnowledgePackageIds,
  getBotTemplateSkillIds,
  isUnavailableBotRole,
  isUnavailableBotSkill,
  isUnavailableBotTemplate,
  validateBotTemplate,
} from './bot-catalog.ts';
import {
  buildBotSkillKnowledgeContext,
  getBotCatalogWithKnowledge,
  withBotPracticeMaterial,
} from './skill-knowledge.ts';
import { validateHierarchy } from './hierarchy.ts';
import { createOpenAiTeamLeader, isMandatoryOpenAiLeader } from './team-leader.ts';
import { botProfileFingerprint, getBotProfileMetricsForTemplates, botMetricSearchSchema, matchesBotMetricSearch } from './bot-metrics.ts';
import { registerWorkspaceMaterialRoutes } from './materials.ts';
import { registerConstructionTemplate } from './construction-template.ts';
import { teamSchedulesSchema } from '../planning/work-calendar.ts';
import { refreshParentTaskStatus } from './task-hierarchy.ts';
import { assertRoadmapTaskDependencies, assertTaskMilestoneMutable, assertTeamNotCoordinated, ensureRequiredProjectRoadmap, ensureSourceTaskGraph, roadmapSchema, requiredProjectRoadmap, setProjectTaskDependencies, sourceGraphStages, sourceTaskGraphMilestoneId, taskFileScopesSchema } from './team-execution-state.ts';
import {
  assertCustomBotAccess, chargeBotCreation, chargeBotConfigurationChange, customBotCatalog, customBotLimits,
  customElementCreateSchema, documentUploadSchema, storedDocumentSchema,
  storedCustomElementSchema, testBotKnowledge, botAssessmentFingerprint, applyBotKnowledgeUpdate,
  summarizeBotTemplate, omitBotDocuments,
  loadCustomElementMetadata, listBotSummaries, botSearchSchema,
} from './custom-bots.ts';
import {
  BotDocumentExtractionError,
  customBotDocumentLimits,
  extractBotDocumentText,
} from './bot-document-extraction.ts';

async function removeTeamsFromSchedule(
  tx: Prisma.TransactionClient, userId: string, teamIds: string[],
): Promise<void> {
  if (!teamIds.length) return;
  const schedule = await tx.workSchedule.findUnique({
    where: { userId },
    select: { teamIds: true, teamSchedules: true },
  });
  if (!schedule) return;
  const removedIds = new Set(teamIds);
  const teamSchedules = { ...teamSchedulesSchema.parse(schedule.teamSchedules ?? {}) };
  for (const id of removedIds) delete teamSchedules[id];
  await tx.workSchedule.update({
    where: { userId },
    data: {
      teamIds: schedule.teamIds.filter(id => !removedIds.has(id)),
      teamSchedules,
    },
  });
}

async function removeUnusedImportedBots(
  tx: Prisma.TransactionClient,
  userId: string,
  definitionIds: readonly (string | null)[],
): Promise<void> {
  const ids = [...new Set(definitionIds.filter((id): id is string => id !== null))];
  if (!ids.length) return;
  const activeMemberships = await tx.teamBot.findMany({
    where: { bot: { definitionId: { in: ids } }, team: { deletedAt: null } },
    select: { bot: { select: { definitionId: true } } },
  });
  const activeTemplates = await tx.team.findMany({
    where: { userId, projectId: null, deletedAt: null, botDefinitionIds: { hasSome: ids } },
    select: { botDefinitionIds: true },
  });
  const activeIds = new Set([
    ...activeMemberships.map(item => item.bot.definitionId),
    ...activeTemplates.flatMap(team => team.botDefinitionIds),
  ]);
  const unusedIds = ids.filter(id => !activeIds.has(id));
  if (!unusedIds.length) return;
  const imports = await tx.botDefinition.findMany({
    where: {
      id: { in: unusedIds }, userId, sourceDefinitionId: { not: null }, deletedAt: null,
    },
    select: { id: true },
  });
  if (!imports.length) return;
  const now = new Date();
  await tx.botDefinition.updateMany({
    where: { id: { in: imports.map(item => item.id) }, userId, deletedAt: null },
    data: { deletedAt: now, isPublic: false },
  });
  await tx.auditEvent.createMany({
    data: imports.map(item => ({
      userId, action: 'COMMUNITY_BOT_IMPORT_CLEANED', targetType: 'BotDefinition',
      targetId: item.id, details: { reason: 'NO_ACTIVE_TEAM_MEMBERSHIPS' },
    })),
  });
}

async function extractBotDocuments(
  uploads: readonly { name: string; data: string }[],
): Promise<{ name: string; text: string; sizeBytes: number }[]> {
  const documents: { name: string; text: string; sizeBytes: number }[] = [];
  let totalBytes = 0;
  for (const upload of uploads) {
    try {
      const document = await extractBotDocumentText(upload.name, upload.data);
      totalBytes += document.sizeBytes;
      if (totalBytes > customBotDocumentLimits.totalBytes) {
        throw new BotDocumentExtractionError('too_large');
      }
      documents.push(document);
    } catch (error) {
      if (!(error instanceof BotDocumentExtractionError)) throw error;
      const message = {
        invalid: 'Załącznik jest nieprawidłowy lub uszkodzony.',
        unsupported: 'Dozwolone są pliki PDF, TXT, Markdown, CSV, JSON, HTML i XML.',
        unavailable: 'Serwer nie może teraz odczytać pliku PDF. Spróbuj ponownie później.',
        timeout: 'Odczyt pliku PDF przekroczył limit czasu.',
        too_large: 'Załączniki lub wyodrębniony tekst przekraczają dozwolony rozmiar.',
        no_text: 'Nie znaleziono tekstu w załączniku.',
      }[error.reason];
      throw new ApiError(400, 'CUSTOM_DOCUMENT_INVALID', message);
    }
  }
  return documents;
}

const definitionSchema = z.object({
  requestKey: z.uuid().optional(),
  name: z.string().trim().min(1).max(100),
  role: z.string().trim().min(1).max(200),
  description: z.string().trim().max(5000).default(''),
  systemPrompt: z.string().trim().min(1).max(20000),
  skills: z.array(z.string().trim().min(1).max(100)).max(30).default([]),
  template: z.object({
    version: z.number().int().min(0).max(2147483647),
    knowledgeVersion: z.string().trim().min(1).max(32).default(botKnowledgeBaseVersion),
    roleId: z.string().trim().min(1).max(100),
    headSkillIds: z.array(z.string().trim().min(1).max(100)).max(3).optional(),
    handSkillIds: z.array(z.string().trim().min(1).max(100)).max(3).optional(),
    headSkillId: z.string().trim().min(1).max(100).optional(),
    handSkillId: z.string().trim().min(1).max(100).optional(),
    documents: z.array(storedDocumentSchema).max(customBotDocumentLimits.count).default([]),
    documentUploads: z.array(documentUploadSchema).max(customBotDocumentLimits.count).default([]),
    language: z.string().trim().min(2).max(16),
    communicationStyle: z.string().trim().min(1).max(100),
    autonomy: z.enum(['ASSISTED', 'SUPERVISED', 'BOUNDED']),
    permissions: z.array(z.enum(['local-file-read', 'local-file-write', 'launch-approved-app', 'export-artifact'])).max(10),
    requiredTools: z.array(z.string().trim().min(1).max(100)).max(20),
    knowledgePackages: z.array(z.string().trim().min(1).max(100)).max(20),
    avatar: z.string().trim().min(1).max(80),
  }).strict().transform((template) => {
    const {
      headSkillIds,
      handSkillIds,
      headSkillId,
      handSkillId,
      documentUploads,
      ...fields
    } = template;
    return {
      ...fields,
      documentUploads,
      headSkillIds: headSkillIds ?? (headSkillId ? [headSkillId] : []),
      handSkillIds: handSkillIds ?? (handSkillId ? [handSkillId] : []),
    };
  }).superRefine((template, context) => {
    if (template.headSkillIds.length < 1 ||
        template.handSkillIds.length < 1 ||
        new Set(template.headSkillIds).size !== template.headSkillIds.length ||
        new Set(template.handSkillIds).size !== template.handSkillIds.length) {
      context.addIssue({ code: 'custom', message: 'Wybierz unikalne skille głowy i ręki.' });
    }
    if (template.documents.length + template.documentUploads.length > customBotDocumentLimits.count) {
      context.addIssue({ code: 'custom', message: 'Bot może mieć maksymalnie 5 załączników.' });
    }
    const storedBytes = template.documents.reduce((sum, document) => sum + document.sizeBytes, 0);
    const encodedBytes = template.documentUploads.reduce(
      (sum, document) => sum + Buffer.byteLength(document.data),
      0,
    );
    if (storedBytes + Math.ceil(encodedBytes * 3 / 4) > customBotDocumentLimits.totalBytes) {
      context.addIssue({ code: 'custom', message: 'Łączny rozmiar załączników bota nie może przekraczać 10 MB.' });
    }
    const filenames = [
      ...template.documents.map(document => document.name.toLowerCase()),
      ...template.documentUploads.map(document => document.name.toLowerCase()),
    ];
    if (new Set(filenames).size !== filenames.length) {
      context.addIssue({ code: 'custom', message: 'Nazwy załączników bota nie mogą się powtarzać.' });
    }
  }).optional(),
}).strict();
const duplicateDefinitionSchema = z.object({
  name: z.string().trim().min(1).max(100),
  requestKey: z.uuid(),
}).strict();
const projectSchema = z.object({
  name: z.string().trim().min(1).max(120),
  projectType: z.enum(['APPLICATION_CREATION', 'APPLICATION_MAINTENANCE']).default('APPLICATION_CREATION'),
  description: z.string().trim().max(5000).default(''),
  brief: z.string().trim().max(100000).default(''),
  githubAccountId: z.string().cuid(),
  repository: z.string().regex(/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/),
  teamId: z.string().cuid().optional(),
  draft: z.boolean().default(false),
}).strict();
const projectDetailsSchema = z.object({
  name: z.string().trim().min(1).max(120).optional(),
  projectType: z.enum(['APPLICATION_CREATION', 'APPLICATION_MAINTENANCE']).optional(),
  description: z.string().trim().max(5000).optional(),
  brief: z.string().trim().max(100000).optional(),
  repositoryContext: z.string().trim().max(100000).optional(),
  teamId: z.string().cuid().optional(),
}).strict().refine((value) => Object.keys(value).length > 0);
const teamDetailsSchema = z.object({
  name: z.string().trim().min(1).max(100),
  description: z.string().trim().max(2000).default(''),
}).strict();
const teamUpdateSchema = teamDetailsSchema.extend({
  botDefinitionIds: z.array(z.string().cuid()).min(1).max(19)
    .refine(ids => new Set(ids).size === ids.length).optional(),
}).strict();
const plannedTaskSchema = z.object({
  definitionId: z.string().cuid(),
  title: z.string().trim().min(1).max(200),
  description: z.string().trim().max(5000).default(''),
  priority: z.enum(['LOW', 'NORMAL', 'HIGH', 'URGENT']).default('NORMAL'),
  estimatedMinutes: z.number().int().min(1).max(10080).nullable().optional(),
  acceptanceCriteria: z.array(z.string().trim().min(1).max(700)).max(10).optional(),
  fileScopes: taskFileScopesSchema.optional(),
  inputs: z.array(z.string().trim().min(1).max(100)).min(1).max(20)
    .refine(ports => new Set(ports).size === ports.length).default(['Wejście']),
  outputs: z.array(z.string().trim().min(1).max(100)).min(1).max(20)
    .refine(ports => new Set(ports).size === ports.length).default(['Wyjście']),
}).strict();
const teamSchema = teamDetailsSchema.extend({
  projectId: z.string().cuid().optional(),
  members: z.array(z.object({
    definitionId: z.string().cuid(),
  }).strict()).min(1).max(19),
  tasks: z.array(plannedTaskSchema).max(100).default([]),
  roadmap: roadmapSchema.optional(),
}).strict().refine((value) =>
  new Set(value.members.map((member) => member.definitionId)).size === value.members.length &&
  value.tasks.every((task) => value.members.some((member) => member.definitionId === task.definitionId)) &&
  (value.projectId !== undefined || (
    value.tasks.length === 0 && (!value.roadmap || value.roadmap.length === 0)
  )));
const taskSchema = z.object({
  title: z.string().trim().min(1).max(200),
  description: z.string().trim().max(5000).default(''),
  botId: z.string().cuid().nullable(),
  priority: z.enum(['LOW', 'NORMAL', 'HIGH', 'URGENT']).default('NORMAL'),
  milestoneId: z.string().regex(/^[a-z][a-z0-9-]{0,49}$/).nullable().optional(),
  estimatedMinutes: z.number().int().min(1).max(10080).nullable().optional(),
  acceptanceCriteria: z.array(z.string().trim().min(1).max(700)).max(10).optional(),
  fileScopes: taskFileScopesSchema.optional(),
  executionPrompt: z.string().trim().min(1).max(30000).nullable().optional(),
  inputs: z.array(z.string().trim().min(1).max(100)).min(1).max(20)
    .refine(ports => new Set(ports).size === ports.length).default(['Wejście']),
  outputs: z.array(z.string().trim().min(1).max(100)).min(1).max(20)
    .refine(ports => new Set(ports).size === ports.length).default(['Wyjście']),
  dependencyIds: z.array(z.string().cuid()).max(50)
    .refine(ids => new Set(ids).size === ids.length).default([]),
}).strict();
const subtaskSchema = z.object({
  title: z.string().trim().min(1).max(200),
  description: z.string().trim().max(5000).default(''),
  botId: z.string().cuid().nullable().default(null),
  priority: z.enum(['LOW', 'NORMAL', 'HIGH', 'URGENT']).default('NORMAL'),
  estimatedMinutes: z.number().int().min(1).max(10080).nullable().optional(),
  acceptanceCriteria: z.array(z.string().trim().min(1).max(700)).max(10).optional(),
  fileScopes: taskFileScopesSchema.optional(),
  executionPrompt: z.string().trim().min(1).max(30000).nullable().optional(),
  inputs: z.array(z.string().trim().min(1).max(100)).min(1).max(20)
    .refine(ports => new Set(ports).size === ports.length).default(['Wejście']),
  outputs: z.array(z.string().trim().min(1).max(100)).min(1).max(20)
    .refine(ports => new Set(ports).size === ports.length).default(['Wyjście']),
  dependencyIds: z.array(z.string().cuid()).max(50)
    .refine(ids => new Set(ids).size === ids.length).default([]),
}).strict();
const taskEditSchema = taskSchema.partial().strict().refine((value) => Object.keys(value).length > 0);
const idSchema = z.object({ id: z.string().cuid() });
const hierarchySchema = z.object({
  updatedAt: z.iso.datetime(),
  members: z.array(z.object({
    id: z.string().cuid(),
    parentId: z.string().cuid().nullable(),
  }).strict()).max(20),
}).strict();
const memberSchema = z.object({
  definitionId: z.string().cuid(),
}).strict();

async function lockTeam(
  tx: Prisma.TransactionClient,
  id: string,
  userId: string,
  requireNotCoordinated = true,
): Promise<void> {
  const rows = await tx.$queryRaw<{ id: string }[]>`
    SELECT "id" FROM "Team" WHERE "id" = ${id} AND "userId" = ${userId} AND "deletedAt" IS NULL FOR UPDATE
  `;
  if (rows.length !== 1) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono zespołu.');
  if (requireNotCoordinated) await assertTeamNotCoordinated(tx, id);
}

async function assertTeamNotWorking(tx: Prisma.TransactionClient, teamId: string): Promise<void> {
  const [executionCount, activeBotCount, activeTaskCount, activeTaskRunCount, activeAnalysisCount] =
    await Promise.all([
      tx.teamExecution.count({
        where: { teamId, state: { notIn: ['STOPPED', 'RELEASED'] } },
      }),
      tx.teamBot.count({
        where: { teamId, bot: { status: { not: 'IDLE' } } },
      }),
      tx.projectTask.count({ where: { teamId, status: 'IN_PROGRESS' } }),
      tx.taskRun.count({
        where: {
          status: { in: ['QUEUED', 'RUNNING'] },
          task: { teamId },
        },
      }),
      tx.aiAnalysis.count({
        where: { teamId, status: { in: ['QUEUED', 'RUNNING'] } },
      }),
    ]);
  if (executionCount + activeBotCount + activeTaskCount + activeTaskRunCount + activeAnalysisCount > 0) {
    throw new ApiError(409, 'TEAM_WORKING', 'Zespół wykonuje pracę. Poczekaj na jej zakończenie przed zmianą botów.');
  }
}

async function assertProjectNotWorking(
  tx: Prisma.TransactionClient,
  projectId: string,
  teamIds: readonly string[],
): Promise<void> {
  await Promise.all(teamIds.map(teamId => assertTeamNotWorking(tx, teamId)));
  const [activeTaskCount, activeTaskRunCount, activeAnalysisCount, activeBotCount, activeStageCount] =
    await Promise.all([
      tx.projectTask.count({ where: { projectId, status: 'IN_PROGRESS' } }),
      tx.taskRun.count({
        where: { status: { in: ['QUEUED', 'RUNNING'] }, task: { projectId } },
      }),
      tx.aiAnalysis.count({
        where: { projectId, status: { in: ['QUEUED', 'RUNNING'] } },
      }),
      tx.bot.count({ where: { projectId, status: { not: 'IDLE' } } }),
      tx.stage.count({
        where: {
          bot: { projectId },
          status: { in: ['RUNNING', 'TESTING', 'WAITING_APPROVAL', 'PAUSED'] },
        },
      }),
    ]);
  if (activeTaskCount + activeTaskRunCount + activeAnalysisCount + activeBotCount + activeStageCount > 0) {
    throw new ApiError(409, 'PROJECT_WORKING', 'Projekt wykonuje pracę. Zatrzymaj wszystkie zadania przed jego usunięciem.');
  }
}

async function assertBotTeamsNotWorking(
  tx: Prisma.TransactionClient,
  definitionId: string,
): Promise<void> {
  const memberships = await tx.teamBot.findMany({
    where: { bot: { definitionId }, team: { deletedAt: null } },
    select: { teamId: true },
    distinct: ['teamId'],
  });
  await Promise.all(memberships.map(({ teamId }) => assertTeamNotWorking(tx, teamId)));
}

async function createInstance(
  tx: Prisma.TransactionClient,
  teamId: string,
  userId: string,
  projectId: string,
  definition: { id: string; name: string; systemPrompt: string; template: Prisma.JsonValue },
  repository: VerifiedRepository,
) {
  const bot = await tx.bot.create({
    data: {
      userId, definitionId: definition.id, name: definition.name,
      automation: { botTemplate: definition.template },
      systemPrompt: definition.systemPrompt, projectId,
      repository: repository.repository, repositoryId: repository.repositoryId,
      defaultBranch: repository.defaultBranch,
    },
  });
  const leader = await tx.teamBot.findFirst({ where: { teamId, parentId: null }, orderBy: { createdAt: 'asc' } });
  return tx.teamBot.create({ data: { teamId, botId: bot.id, parentId: leader?.id } });
}

function uniqueConflict(error: unknown, code: string, message: string): never {
  if (isUniqueConstraintError(error)) {
    throw new ApiError(409, code, message);
  }
  throw error;
}

function templateVersion(value: Prisma.JsonValue): number {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) return 0;
  const version = value.version;
  return typeof version === 'number' && Number.isSafeInteger(version) && version >= 0
    ? version
    : 0;
}

export function registerWorkspaceRoutes(app: FastifyInstance, options: {
  prisma: PrismaClient;
  encryptionKey: () => string;
  authenticate: (request: FastifyRequest, mutation: boolean) => Promise<string>;
  antivirus?: Antivirus;
  openAiKey?: () => string;
  fetcher?: typeof fetch;
  verifyRepository: (input: {
    userId: string; githubAccountId: string; repository: string;
  }) => Promise<VerifiedRepository>;
}): void {
  type KnowledgeTestResult = Awaited<ReturnType<typeof testBotKnowledge>>;
  type KnowledgeTestRun = {
    id: string;
    definitionId: string;
    status: 'queued' | 'running' | 'completed' | 'failed';
    progress: number;
    logs: { at: string; message: string }[];
    result?: KnowledgeTestResult;
    error?: string;
    updatedAt: number;
  };
  type KnowledgeAssessmentProgress = {
    id: string;
    status: 'running' | 'completed' | 'failed';
    progress: number;
    logs: { at: string; message: string }[];
    result?: KnowledgeTestResult;
    error?: string;
    updatedAt: number;
  };
  const { prisma, authenticate, verifyRepository } = options;
  const knowledgeTestRuns = new Map<string, KnowledgeTestRun>();
  const knowledgeAssessmentProgress = new Map<string, KnowledgeAssessmentProgress>();
  const updateKnowledgeTestRun = (
    run: KnowledgeTestRun,
    progress: number,
    message: string,
  ) => {
    run.progress = Math.max(run.progress, Math.min(100, progress));
    run.logs.push({ at: new Date().toISOString(), message });
    run.updatedAt = Date.now();
    if (run.logs.length > 50) run.logs.shift();
  };
  const getAvailabilityOverrides = () => getBotAvailabilityOverrides(prisma);
  const isDefinitionUnavailable = async (
    definition: { id?: string; template: unknown; skills: readonly string[]; role: string },
  ) => isUnavailableBotTemplate(
    definition.template,
    definition.skills,
    definition.role,
    await getAvailabilityOverrides(),
    definition.id,
  );
  const ownedElements = async (userId: string, ids: string[]) => (await prisma.customBotElement.findMany({
    where: { userId, id: { in: ids } }, orderBy: { createdAt: 'asc' },
  })).map(item => storedCustomElementSchema.parse({ id: item.id, ...(item.content as Prisma.JsonObject) }));
  const prepareTemplate = async (
    userId: string,
    input: z.infer<typeof definitionSchema>,
    admin = false,
  ) => {
    const wallet = await prisma.tokenWallet.findUnique({ where: { userId } });
    if (!admin && wallet?.plan !== 'pro' && wallet?.plan !== 'business') {
      throw new ApiError(403, 'BOT_PRO_REQUIRED', 'Własne boty wymagają subskrypcji Pro lub Business.');
    }
    if (!input.template) throw new ApiError(422, 'BOT_TEMPLATE_REQUIRED', 'Bot wymaga roli i skilli głowy oraz ręki.');
    const ids = [input.template.roleId, ...input.template.headSkillIds, ...input.template.handSkillIds];
    const customElements = await ownedElements(userId, ids);
    const { documentUploads, ...templateFields } = input.template;
    for (const upload of documentUploads) {
      if (options.antivirus) await options.antivirus.scanFile(Buffer.from(upload.data, 'base64'));
    }
    const uploadedDocuments = await extractBotDocuments(documentUploads);
    const documents = [...templateFields.documents, ...uploadedDocuments];
    if (documents.reduce((sum, document) => sum + document.sizeBytes, 0) > customBotDocumentLimits.totalBytes) {
      throw new ApiError(400, 'CUSTOM_DOCUMENT_INVALID', 'Łączny rozmiar załączników bota nie może przekraczać 10 MB.');
    }
    const template = {
      ...templateFields, documents, knowledgeVersion: botKnowledgeBaseVersion,
      knowledgePackages: getBotKnowledgePackageIds(input.template), customElements,
    };
    const catalog = customBotCatalog(customElements);
    const errors = validateBotTemplate(template, catalog);
    if (errors.length) throw new ApiError(422, 'BOT_TEMPLATE_INVALID', errors.join(' '));
    const role = catalog.roles.find(item => item.id === template.roleId)!;
    const skills = catalog.skills.filter(item => [...template.headSkillIds, ...template.handSkillIds].includes(item.id));
    const overrides = await getAvailabilityOverrides();
    if (isUnavailableBotRole(role, overrides) ||
        skills.some(skill => isUnavailableBotSkill(skill, overrides))) {
      throw new ApiError(422, 'BOT_FEATURE_UNAVAILABLE', 'Skille i boty związane z 3D, Unreal i Unity są obecnie niedostępne.');
    }
    const snapshot = {
      ...(admin ? withBotPracticeMaterial(template) : template),
      roleManifest: role, skillManifests: skills,
      instructionFingerprint: createHash('sha256').update(input.systemPrompt).digest('hex'),
    };
    return {
      ...input, role: role.name, skills: skills.map(item => item.name),
      template: { ...snapshot, profileFingerprint: botProfileFingerprint(snapshot) },
    };
  };
  const assessTemplate = async (
    userId: string,
    prompt: string,
    template: unknown,
    onProgress?: (progress: { progress: number; message: string }) => void,
  ) => {
    const progress: KnowledgeAssessmentProgress = {
      id: randomUUID(),
      status: 'running',
      progress: 5,
      logs: [],
      updatedAt: Date.now(),
    };
    const addProgress = (value: number, message: string) => {
      progress.progress = Math.max(progress.progress, Math.min(100, value));
      progress.logs.push({ at: new Date().toISOString(), message });
      if (progress.logs.length > 50) progress.logs.shift();
      progress.updatedAt = Date.now();
      onProgress?.({ progress: value, message });
    };
    knowledgeAssessmentProgress.set(userId, progress);
    addProgress(10, 'Przygotowuję dokumentację roli i wybranych skilli.');
    try {
      const context = await buildBotSkillKnowledgeContext(template);
      addProgress(20, 'Dokumentacja testowa jest gotowa.');
      const result = await testBotKnowledge({
        key: options.openAiKey?.() ?? '',
        fetcher: options.fetcher,
        prompt,
        template,
        context,
        onProgress: update => addProgress(update.progress, update.message),
      });
      progress.result = result;
      progress.status = 'completed';
      addProgress(100, 'Ocena gotowa.');
      return result;
    } catch (error) {
      progress.status = 'failed';
      progress.error = error instanceof ApiError
        ? error.message
        : 'Test nie powiódł się z powodu błędu serwera.';
      addProgress(progress.progress, progress.error);
      throw error;
    }
  };
  const withKnowledgeAssessment = <T extends Record<string, unknown>>(
    template: T,
    assessment: Awaited<ReturnType<typeof testBotKnowledge>>,
  ) => {
    const { knowledgeUpdate: _knowledgeUpdate, ...storedAssessment } = assessment;
    return {
      ...applyBotKnowledgeUpdate(template, assessment.knowledgeUpdate),
      knowledgeAssessment: storedAssessment,
    };
  };
  const requireAdmin = async (userId: string) => {
    const user = await prisma.user.findUnique({ where: { id: userId }, select: { role: true } });
    if (user?.role !== 'ADMIN') throw new ApiError(403, 'ADMIN_REQUIRED', 'Ta operacja wymaga roli administratora.');
  };
  const summarizeDefinitions = async (
    definitions: Awaited<ReturnType<typeof listBotSummaries>>,
    viewerId?: string,
  ) => {
    const [metrics, overrides] = await Promise.all([
      getBotProfileMetricsForTemplates(prisma, definitions.map(definition => definition.template)),
      getAvailabilityOverrides(),
    ]);
    return definitions.map((definition, index) => ({
      ...definition,
      unavailable: isUnavailableBotTemplate(
        definition.template, definition.skills, definition.role, overrides, definition.id,
      ),
      template: definition.userId === viewerId
        ? summarizeBotTemplate(definition.template)
        : omitBotDocuments(summarizeBotTemplate(definition.template)),
      metrics: metrics[index],
    }));
  };
  app.get('/api/bot-knowledge-test/progress', async request => {
    const userId = await authenticate(request, false);
    const progress = knowledgeAssessmentProgress.get(userId);
    if (!progress) return { run: null };
    if (Date.now() - progress.updatedAt > 60 * 60 * 1000) {
      knowledgeAssessmentProgress.delete(userId);
      return { run: null };
    }
    return { run: progress };
  });
  app.get('/api/bot-definitions', async (request, reply) => {
    const userId = await authenticate(request, false);
    reply.header('Cache-Control', 'no-store');
    return { definitions: await summarizeDefinitions(await listBotSummaries(prisma, userId), userId) };
  });
  app.post('/api/admin/official-bots', { bodyLimit: 15 * 1024 * 1024 }, async (request, reply) => {
    const userId = await authenticate(request, true);
    await requireAdmin(userId);
    const parsed = parseRequest(definitionSchema, request.body);
    const { requestKey: _requestKey, ...input } = await prepareTemplate(userId, parsed, true);
    if (input.template.version !== 0) {
      throw new ApiError(409, 'BOT_TEMPLATE_VERSION_CONFLICT', 'Nowy szablon musi rozpoczynać się od wersji 0.');
    }
    const configuration = { ...input.template, version: 1 };
    const assessment = await assessTemplate(userId, input.systemPrompt, configuration);
    const template = withKnowledgeAssessment(configuration, assessment);
    const definition = await prisma.$transaction(async tx => {
      const created = await tx.botDefinition.create({
        data: { userId, ...input, template, isOfficial: true, isPublic: false },
      });
      await tx.botDefinitionVersion.create({
        data: { definitionId: created.id, version: 1, snapshot: template },
      });
      await tx.auditEvent.create({
        data: { userId, action: 'OFFICIAL_BOT_CREATED', targetType: 'BotDefinition', targetId: created.id },
      });
      return created;
    });
    return reply.status(201).send({ definition });
  });
  app.patch('/api/admin/official-bots/:id', { bodyLimit: 15 * 1024 * 1024 }, async request => {
    const userId = await authenticate(request, true);
    await requireAdmin(userId);
    const { id } = parseRequest(idSchema, request.params);
    const parsed = parseRequest(definitionSchema, request.body);
    const { requestKey: _requestKey, ...input } = await prepareTemplate(userId, parsed, true);
    const template = input.template;
    if (template) {
      const current = await prisma.botDefinition.findFirst({
        where: { id, isOfficial: true, deletedAt: null },
        select: { template: true },
      });
      if (!current) throw new ApiError(404, 'OFFICIAL_BOT_NOT_FOUND', 'Nie znaleziono oficjalnego bota.');
      const version = templateVersion(current.template);
      if (template.version !== version) {
        throw new ApiError(409, 'BOT_TEMPLATE_VERSION_CONFLICT', 'Szablon zmienił się. Odśwież go przed zapisem.');
      }
      const nextTemplate = { ...template, version: version + 1 };
      const assessment = await assessTemplate(userId, input.systemPrompt, nextTemplate);
      const assessedTemplate = withKnowledgeAssessment(nextTemplate, assessment);
      await prisma.$transaction(async tx => {
        const updated = await tx.botDefinition.updateMany({
          where: { id, isOfficial: true, deletedAt: null },
          data: { ...input, template: assessedTemplate, isPublic: false },
        });
        if (updated.count !== 1) throw new ApiError(404, 'OFFICIAL_BOT_NOT_FOUND', 'Nie znaleziono oficjalnego bota.');
        await tx.botDefinitionVersion.create({
          data: { definitionId: id, version: nextTemplate.version, snapshot: assessedTemplate },
        });
        await tx.auditEvent.create({
          data: { userId, action: 'OFFICIAL_BOT_UPDATED', targetType: 'BotDefinition', targetId: id },
        });
      }, { timeout: 240_000, maxWait: 10_000 });
    }
    return { ok: true };
  });
  app.delete('/api/admin/official-bots/:id', async (request, reply) => {
    const userId = await authenticate(request, true);
    await requireAdmin(userId);
    const { id } = parseRequest(idSchema, request.params);
    await prisma.$transaction(async tx => {
      const removed = await tx.botDefinition.updateMany({
        where: { id, isOfficial: true, deletedAt: null },
        data: { deletedAt: new Date(), isPublic: false },
      });
      if (removed.count !== 1) throw new ApiError(404, 'OFFICIAL_BOT_NOT_FOUND', 'Nie znaleziono oficjalnego bota.');
      await tx.auditEvent.create({
        data: {
          userId, action: 'OFFICIAL_BOT_DELETED', targetType: 'BotDefinition', targetId: id,
          details: { softDeleted: true },
        },
      });
    });
    return reply.status(204).send();
  });
  app.delete('/api/admin/community-bots/:id', async (request, reply) => {
    const userId = await authenticate(request, true);
    await requireAdmin(userId);
    const { id } = parseRequest(idSchema, request.params);
    await prisma.$transaction(async tx => {
      const removed = await tx.botDefinition.updateMany({
        where: {
          id, isOfficial: false, isPublic: true, sourceDefinitionId: null, deletedAt: null,
        },
        data: { deletedAt: new Date(), isPublic: false },
      });
      if (removed.count !== 1) throw new ApiError(404, 'COMMUNITY_BOT_NOT_FOUND', 'Nie znaleziono publicznego bota społeczności.');
      await tx.auditEvent.create({
        data: {
          userId, action: 'COMMUNITY_BOT_ADMIN_DELETED', targetType: 'BotDefinition', targetId: id,
          details: { softDeleted: true },
        },
      });
    });
    return reply.status(204).send();
  });
  registerWorkspaceMaterialRoutes(app, options);
  registerConstructionTemplate(app, options);
  const ownedProject = async (id: string, userId: string) => {
    const project = await prisma.project.findFirst({ where: { id, userId, deletedAt: null } });
    if (!project) throw new ApiError(404, 'PROJECT_NOT_FOUND', 'Nie znaleziono projektu.');
    return project;
  };
  const createRequiredProjectTasks = async (
    tx: Prisma.TransactionClient,
    project: { id: string; userId: string },
    teamId: string,
    bots: { id: string; name: string; role: string }[],
  ) => {
    if (!bots.length) {
      throw new ApiError(
        409,
        'TEAM_MEMBER_REQUIRED',
        'Zespół projektu musi mieć co najmniej jednego bota wykonawczego.',
      );
    }
    const tasks = [
      {
        milestoneId: 'repository-analysis',
        title: 'Audyt repozytorium i plan stabilizacji',
        description:
          'Sprawdź strukturę repozytorium, technologie i wersje, komendy uruchamiania, testy, stan CI oraz istniejące ryzyka. Zapisz potwierdzone ustalenia i brakujące informacje przed rozpoczęciem zmian.',
        acceptanceCriteria: [
          'Audyt opiera się na faktycznie sprawdzonych plikach i komendach.',
          'Wyniki, ryzyka i niepewności są zapisane w dokumentacji projektu.',
          'Wskazano minimalny zestaw testów regresji przed zmianami.',
        ],
        estimatedMinutes: 120,
        matches: /architect|analyst|audyt|analiz|developer|programist|backend|tech lead/i,
      },
      {
        milestoneId: 'application-control',
        title: 'Integracja systemu kontroli aplikacji',
        description:
          'Zweryfikuj wymagania systemu kontroli aplikacji, zintegruj go z projektem oraz dodaj konfigurację, walidację, testy i instrukcję wdrożenia. Nie zastępuj rzeczywistej integracji atrapą.',
        acceptanceCriteria: [
          'Integracja działa w docelowym przepływie aplikacji.',
          'Testy obejmują poprawne działanie, błędy i brak konfiguracji.',
          'Dokumentacja opisuje konfigurację bez ujawniania sekretów.',
        ],
        estimatedMinutes: 180,
        matches: /security|bezpiec|control|kontrol|backend|devops|developer|programist/i,
      },
    ];
    const sourceWorkspace = await tx.sourceWorkspace.findUnique({
      where: { projectId: project.id },
      select: { id: true },
    });
    let previousTaskId: string | null = null;
    let startTaskId: string | null = null;
    const sourceStage = sourceWorkspace
      ? sourceGraphStages(roadmapSchema.parse((await tx.team.findUniqueOrThrow({
          where: { id: teamId }, select: { roadmap: true },
        })).roadmap))[0]!
      : null;
    if (sourceWorkspace) {
      const start = await tx.projectTask.create({
        data: {
          userId: project.userId,
          projectId: project.id,
          teamId,
          title: `Start ${sourceStage!.title}`,
          description: 'Stały węzeł początkowy grafu zadań projektu Source.',
          status: 'COMPLETED',
          milestoneId: sourceStage!.id,
          isStart: true,
          inputs: [],
          outputs: ['Start'],
        },
      });
      previousTaskId = start.id;
      startTaskId = start.id;
    }
    for (const spec of tasks) {
      const assignee =
        bots.find((bot) => spec.matches.test(`${bot.name} ${bot.role}`)) ??
        bots.find((bot) => bot.id !== bots[0]!.id) ??
        bots[0]!;
      const task = await tx.projectTask.create({
        data: {
          userId: project.userId,
          projectId: project.id,
          teamId,
          botId: assignee.id,
          title: spec.title,
          description: spec.description,
          priority: 'URGENT',
          milestoneId: sourceStage ? sourceStage.id : spec.milestoneId,
          estimatedMinutes: spec.estimatedMinutes,
          acceptanceCriteria: spec.acceptanceCriteria,
        },
      });
      if (previousTaskId) {
        await tx.taskDependency.create({
          data: {
            taskId: task.id,
            dependsOnTaskId: previousTaskId,
            outputPort: previousTaskId === startTaskId ? 'Start' : 'Wyjście',
            inputPort: 'Wejście',
          },
        });
      }
      previousTaskId = task.id;
    }
    if (sourceWorkspace) {
      const start = await tx.projectTask.findFirst({
        where: { teamId, isStart: true },
        select: { id: true },
      });
      if (start) {
        const roots = await tx.projectTask.findMany({
          where: {
            teamId,
            isStart: false,
            prerequisites: { none: {} },
          },
          select: { id: true, inputs: true },
        });
        for (const root of roots) {
          await tx.taskDependency.create({
            data: {
              taskId: root.id,
              dependsOnTaskId: start.id,
              outputPort: 'Start',
              inputPort: root.inputs[0] ?? 'Wejście',
            },
          });
        }
      }
    }
  };
  const assignTeamToProject = async (
    tx: Prisma.TransactionClient,
    userId: string,
    project: {
      id: string;
      name: string;
      repository: string | null;
      repositoryId: string | null;
      defaultBranch: string | null;
      mainGithubAccountId: string | null;
    },
    teamId: string,
    repository: VerifiedRepository,
  ): Promise<string> => {
    const locked = await tx.$queryRaw<{ id: string }[]>`
      SELECT "id" FROM "Team"
      WHERE "id" = ${teamId} AND "userId" = ${userId} AND "deletedAt" IS NULL
      FOR UPDATE
    `;
    if (locked.length !== 1) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono szablonu zespołu.');
    const team = await tx.team.findFirst({
      where: { id: teamId, userId, deletedAt: null },
    });
    if (!team) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono szablonu zespołu.');
    if (team.projectId === project.id) return team.id;
    if (!project.repository || !project.mainGithubAccountId) {
      throw new ApiError(409, 'PROJECT_REPOSITORY_REQUIRED', 'Najpierw przypisz repozytorium do projektu.');
    }
    const definitionIds = team.botDefinitionIds;
    if (!definitionIds.length) {
      throw new ApiError(409, 'TEAM_MEMBER_REQUIRED', 'Zespół musi mieć co najmniej jednego bota wykonawczego poza liderem.');
    }
    const definitions = await tx.botDefinition.findMany({
      where: {
        id: { in: definitionIds },
        deletedAt: null,
        OR: [{ userId }, { isOfficial: true }],
      },
    });
    if (definitions.length !== definitionIds.length) {
      throw new ApiError(409, 'TEAM_TEMPLATE_CHANGED', 'Jeden z botów w szablonie nie jest już dostępny. Edytuj zespół i spróbuj ponownie.');
    }
    const availabilityOverrides = await getAvailabilityOverrides();
    if (definitions.some(definition => isUnavailableBotTemplate(
      definition.template,
      definition.skills,
      definition.role,
      availabilityOverrides,
      definition.id,
    ))) {
      throw new ApiError(422, 'BOT_FEATURE_UNAVAILABLE', 'Boty związane z 3D, Unreal lub Unity są obecnie niedostępne.');
    }
    const nameBase = `${team.name} · ${project.name}`;
    let instanceName = nameBase.slice(0, 100);
    let suffix = 2;
    while (await tx.team.findFirst({
      where: { userId, name: instanceName },
      select: { id: true },
    })) {
      const ending = ` (${suffix})`;
      instanceName = `${nameBase.slice(0, 100 - ending.length)}${ending}`;
      suffix++;
    }
    const instance = await tx.team.create({
      data: {
        userId,
        projectId: project.id,
        name: instanceName,
        description: team.description,
        botDefinitionIds: definitionIds,
        roadmap: (await tx.sourceWorkspace.findUnique({ where: { projectId: project.id } }))
          ? ensureSourceTaskGraph(requiredProjectRoadmap)
          : requiredProjectRoadmap,
        leaderProvider: 'OPENAI',
      },
    });
    await createOpenAiTeamLeader(tx, instance.id, {
      userId,
      projectId: project.id,
      name: 'Lider Zespołu',
      repository: repository.repository,
      repositoryId: repository.repositoryId,
      defaultBranch: repository.defaultBranch,
      systemPrompt: 'Koordynujesz zespół przez OpenRouter API. Analizuj projekt, planuj zadania, deleguj pracę i weryfikuj wyniki. Konto GitHub służy wyłącznie do operacji na repozytorium, nie do uruchamiania lidera w GitHub Copilot. Wymagaj testów i dowodów dla tego samego SHA. Publikacja wymaga zgody właściciela.',
    });
    const botInstances: { definition: typeof definitions[number]; botId: string }[] = [];
    for (const definition of definitions) {
      const bot = await createInstance(
        tx,
        instance.id,
        userId,
        project.id,
        definition,
        repository,
      );
      botInstances.push({ definition, botId: bot.botId });
    }
    await createRequiredProjectTasks(
      tx,
      { id: project.id, userId },
      instance.id,
      botInstances.map(({ definition, botId }) => ({
        id: botId,
        name: definition.name,
        role: definition.role,
      })),
    );
    await tx.auditEvent.create({
      data: {
        userId,
        action: 'TEAM_ASSIGNED_TO_PROJECT',
        targetType: 'Team',
        targetId: instance.id,
        details: {
          projectId: project.id,
          sourceTemplateId: team.id,
          memberCount: definitions.length + 1,
        },
      },
    });
    return instance.id;
  };
  app.get('/api/workspace', async (request) => {
    const userId = await authenticate(request, false);
    const {
      definitions,
      projects,
      draftProjects,
      draftTeamTemplateIds,
      teams,
      workingTeamIds,
      workingProjectIds,
    } = await prisma.$transaction(async tx => {
      const definitions = await listBotSummaries(tx, userId);
      const projects = await tx.project.findMany({
        where: { userId, deletedAt: null, isDraft: false },
        orderBy: { updatedAt: 'desc' },
        include: {
          tasks: { orderBy: { createdAt: 'asc' } },
          documents: {
            where: { deletedAt: null },
            select: { id: true, filename: true, currentVersion: true, teamId: true },
          },
          files: {
            where: { isProjectBriefReferenceImage: false },
            select: { id: true, filename: true, sizeBytes: true, contentHash: true, createdAt: true },
            orderBy: { createdAt: 'asc' },
          },
        },
      });
      const draftProjects = await tx.project.findMany({
        where: { userId, deletedAt: null, isDraft: true },
        orderBy: { updatedAt: 'desc' },
        include: {
          tasks: {
            orderBy: { createdAt: 'asc' },
            take: 3,
            select: {
              id: true,
              title: true,
              description: true,
              botId: true,
              teamId: true,
              status: true,
              priority: true,
              estimatedMinutes: true,
              acceptanceCriteria: true,
              fileScopes: true,
              inputs: true,
              outputs: true,
            },
          },
          _count: { select: { tasks: true } },
          teams: {
            where: { deletedAt: null },
            select: { id: true },
            take: 1,
          },
          files: {
            where: { isProjectBriefReferenceImage: false },
            select: { id: true, filename: true, sizeBytes: true },
            orderBy: { createdAt: 'asc' },
          },
        },
      });
      const draftIds = draftProjects.map(project => project.id);
      const draftEvents = draftIds.length
        ? await tx.auditEvent.findMany({
            where: {
              userId,
              targetType: 'Project',
              targetId: { in: draftIds },
              action: 'PROJECT_DRAFT_CREATED',
            },
            orderBy: { createdAt: 'desc' },
            select: { targetId: true, details: true },
          })
        : [];
      const draftTeamTemplateIds = new Map<string, string | null>();
      for (const event of draftEvents) {
        if (draftTeamTemplateIds.has(event.targetId)) continue;
        const details = event.details;
        const teamTemplateId =
          details !== null &&
          typeof details === 'object' &&
          !Array.isArray(details) &&
          'sourceTemplateId' in details &&
          typeof details.sourceTemplateId === 'string'
            ? details.sourceTemplateId
            : null;
        draftTeamTemplateIds.set(event.targetId, teamTemplateId);
      }
      const teams = await tx.team.findMany({
        where: {
          userId,
          deletedAt: null,
          OR: [{ projectId: null }, { project: { isDraft: false } }],
        },
        orderBy: { updatedAt: 'desc' },
        include: {
          bots: {
            select: {
              id: true, parentId: true, botId: true,
              bot: {
                select: {
                  id: true, definitionId: true, name: true, status: true,
                  projectId: true, repository: true, systemPrompt: true, automation: true,
                  stages: {
                    orderBy: { number: 'asc' },
                    select: { id: true, number: true, title: true, status: true },
                  },
                  workSchedule: true,
                },
              },
            },
          },
          tasks: { orderBy: { createdAt: 'asc' } },
        },
      });
      const teamIds = teams.map(team => team.id);
      const [activeExecutions, activeTasks, activeTaskRuns, activeAnalyses] = teamIds.length
        ? await Promise.all([
            tx.teamExecution.findMany({
              where: { teamId: { in: teamIds }, state: { notIn: ['STOPPED', 'RELEASED'] } },
              select: { teamId: true },
            }),
            tx.projectTask.findMany({
              where: { teamId: { in: teamIds }, status: 'IN_PROGRESS' },
              select: { teamId: true },
            }),
            tx.taskRun.findMany({
              where: {
                status: { in: ['QUEUED', 'RUNNING'] },
                task: { teamId: { in: teamIds } },
              },
              select: { task: { select: { teamId: true } } },
            }),
            tx.aiAnalysis.findMany({
              where: { teamId: { in: teamIds }, status: { in: ['QUEUED', 'RUNNING'] } },
              select: { teamId: true },
            }),
          ])
        : [[], [], [], []];
      const workingTeamIds = new Set([
        ...activeExecutions.map(execution => execution.teamId),
        ...activeTasks.map(task => task.teamId).filter((teamId): teamId is string => teamId !== null),
        ...activeTaskRuns.map(run => run.task.teamId)
          .filter((teamId): teamId is string => teamId !== null),
        ...activeAnalyses.map(analysis => analysis.teamId)
          .filter((teamId): teamId is string => teamId !== null),
        ...teams.filter(team => team.bots.some(member => member.bot.status !== 'IDLE'))
          .map(team => team.id),
      ]);
      const projectIds = projects.map(project => project.id);
      const [projectTaskRuns, projectAnalyses, projectBots, projectStages] = projectIds.length
        ? await Promise.all([
            tx.taskRun.findMany({
              where: { status: { in: ['QUEUED', 'RUNNING'] }, task: { projectId: { in: projectIds } } },
              select: { task: { select: { projectId: true } } },
            }),
            tx.aiAnalysis.findMany({
              where: { projectId: { in: projectIds }, status: { in: ['QUEUED', 'RUNNING'] } },
              select: { projectId: true },
            }),
            tx.bot.findMany({
              where: { projectId: { in: projectIds }, status: { not: 'IDLE' } },
              select: { projectId: true },
            }),
            tx.stage.findMany({
              where: {
                bot: { projectId: { in: projectIds } },
                status: { in: ['RUNNING', 'TESTING', 'WAITING_APPROVAL', 'PAUSED'] },
              },
              select: { bot: { select: { projectId: true } } },
            }),
          ])
        : [[], [], [], []];
      const workingProjectIds = new Set([
        ...projects.filter(project => project.tasks.some(task => task.status === 'IN_PROGRESS'))
          .map(project => project.id),
        ...teams.filter(team => workingTeamIds.has(team.id))
          .map(team => team.projectId).filter((projectId): projectId is string => projectId !== null),
        ...projectTaskRuns.map(run => run.task.projectId),
        ...projectAnalyses.map(analysis => analysis.projectId)
          .filter((projectId): projectId is string => projectId !== null),
        ...projectBots.map(bot => bot.projectId),
        ...projectStages.map(stage => stage.bot.projectId),
      ]);
      return {
        definitions,
        projects,
        draftProjects,
        draftTeamTemplateIds,
        teams,
        workingTeamIds,
        workingProjectIds,
      };
    }, { maxWait: 5_000, timeout: 20_000 });
    return {
      definitions: await summarizeDefinitions(definitions, userId),
      projects: projects.map(project => ({
        ...project, isWorking: workingProjectIds.has(project.id),
      })),
      drafts: draftProjects.map(project => ({
        id: project.id,
        name: project.name,
        projectType: project.projectType,
        description: project.description,
        repository: project.repository,
        mainGithubAccountId: project.mainGithubAccountId,
        brief: project.brief,
        repositoryContext: project.repositoryContext,
        teamId: project.teams[0]?.id ?? null,
        teamTemplateId: draftTeamTemplateIds.get(project.id) ?? null,
        files: project.files,
        taskCount: project._count.tasks,
        tasks: project.tasks,
      })),
      teams: teams.map(team => ({
      ...team,
      isWorking: workingTeamIds.has(team.id),
      bots: team.bots.map(member => {
        const { automation, ...bot } = member.bot;
        return { ...member, bot: { ...bot, mandatoryOpenAiLeader: isMandatoryOpenAiLeader({ automation }) } };
      }),
    })) };
  });

  app.get('/api/bot-catalog', async (request, reply) => {
    const userId = await authenticate(request, false);
    reply.header('Cache-Control', 'no-store');
    const [official, elements, wallet, availabilityOverrides] = await Promise.all([
      getBotCatalogWithKnowledge(), loadCustomElementMetadata(prisma, userId),
      prisma.tokenWallet.findUnique({ where: { userId } }), getAvailabilityOverrides(),
    ]);
    const catalog = customBotCatalog(elements);
    const officialSkillIds = new Set(official.skills.map(skill => skill.id));
    const skills = [
      ...official.skills,
      ...catalog.skills.filter(skill => !officialSkillIds.has(skill.id)),
    ];
    return {
      ...official, roles: catalog.roles, skills,
      availabilityOverrides,
      customElements: elements.map(({ id, kind, name, category, documentCount }) => ({
        id, kind, name, category, documentCount,
      })),
      canCreate: wallet?.plan === 'pro' || wallet?.plan === 'business',
      limits: customBotLimits,
      knowledgeBase: {
        ...official.knowledgeBase, roleGuideCount: catalog.roles.length, skillGuideCount: skills.length,
      },
    };
  });

  app.post('/api/custom-bot-elements', { bodyLimit: 15 * 1024 * 1024 }, async (request, reply) => {
    const userId = await authenticate(request, true);
    const parsedInput = parseRequest(customElementCreateSchema, request.body);
    await prisma.$transaction(tx => assertCustomBotAccess(tx, userId));
    if (options.antivirus) {
      for (const upload of parsedInput.documentUploads) await options.antivirus.scanFile(Buffer.from(upload.data, 'base64'));
      for (const image of parsedInput.images) await options.antivirus.scanFile(Buffer.from(image.data.split(',')[1]!, 'base64'));
    }
    const { documentUploads, ...elementFields } = parsedInput;
    const documents = await extractBotDocuments(documentUploads);
    const input = { ...elementFields, documents };
    const element = await prisma.$transaction(async tx => {
      await assertCustomBotAccess(tx, userId);
      if (await tx.customBotElement.count({ where: { userId, kind: input.kind } }) >= customBotLimits[input.kind]) {
        throw new ApiError(409, 'CUSTOM_ELEMENT_LIMIT', 'Limit konta: 10 elementów każdego rodzaju.');
      }
      const existing = await loadCustomElementMetadata(tx, userId);
      const catalog = customBotCatalog(existing);
      if (input.kind !== 'ROLE' && !catalog.roles.some(role => role.id === input.roleId)) {
        throw new ApiError(422, 'CUSTOM_ROLE_INVALID', 'Wybierz własną lub oficjalną rolę.');
      }
      const role = catalog.roles.find(item => item.id === input.roleId);
      const availabilityOverrides = await getAvailabilityOverrides();
      if (role && isUnavailableBotRole(role, availabilityOverrides)) {
        throw new ApiError(422, 'BOT_FEATURE_UNAVAILABLE', 'Role związane z 3D, Unreal i Unity są obecnie niedostępne.');
      }
      if (input.requiredHeadSkillIds.some(id => {
        const skill = catalog.skills.find(item => item.id === id);
        return skill ? isUnavailableBotSkill(skill, availabilityOverrides) : false;
      })) {
        throw new ApiError(422, 'BOT_FEATURE_UNAVAILABLE', 'Skille związane z 3D, Unreal i Unity są obecnie niedostępne.');
      }
      if (input.requiredHeadSkillIds.some(id => !catalog.skills.some(skill => skill.id === id && skill.kind === 'HEAD') ||
          !role?.compatibleHeadSkills.includes(id))) {
        throw new ApiError(422, 'CUSTOM_HEAD_INVALID', 'Wymagany skill głowy musi być zgodny z wybraną rolą.');
      }
      const created = await tx.customBotElement.create({ data: {
        userId, kind: input.kind, name: input.name, category: input.category, content: input,
      } });
      await tx.auditEvent.create({ data: {
        userId, action: 'CUSTOM_BOT_ELEMENT_CREATED', targetType: 'CustomBotElement', targetId: created.id,
      } });
      return { id: created.id, ...input };
    });
    return reply.status(201).send({ element });
  });

  app.get('/api/community-bots', async (request, reply) => {
    await authenticate(request, false);
    reply.header('Cache-Control', 'no-store');
    const input = parseRequest(botSearchSchema.extend({
      ...botMetricSearchSchema.shape,
      page: z.coerce.number().int().min(1).max(10000).default(1),
    }).strict(), request.query);
    const search = botSearchSchema.parse(input);
    const metrics = parseRequest(botMetricSearchSchema, input);
    let summaries: Awaited<ReturnType<typeof summarizeDefinitions>> = [];
    let hasMore = false;
    if (Object.values(metrics).some(value => value !== undefined)) {
      let matched = 0;
      const offset = (input.page - 1) * 20;
      for (let sourcePage = 1; ; sourcePage++) {
        const rows = await listBotSummaries(prisma, null, true, sourcePage, search);
        const batch = await summarizeDefinitions(rows.slice(0, 20));
        for (const summary of batch) {
          if (!matchesBotMetricSearch(summary.metrics, metrics)) continue;
          if (matched++ < offset) continue;
          summaries.push(summary);
          if (summaries.length === 21) break;
        }
        if (summaries.length === 21 || rows.length <= 20) break;
      }
      hasMore = summaries.length > 20;
      summaries = summaries.slice(0, 20);
    } else {
      const rows = await listBotSummaries(prisma, null, true, input.page, search);
      summaries = await summarizeDefinitions(rows.slice(0, 20));
      hasMore = rows.length > 20;
    }
    return { definitions: summaries.map((item) => {
      const { userId: _userId, ...definition } = item;
      return definition;
    }), hasMore };
  });

  app.get('/api/bot-definitions/:id', async request => {
    const userId = await authenticate(request, false);
    const { id } = parseRequest(idSchema, request.params);
    const definition = await prisma.botDefinition.findFirst({
      where: { id, deletedAt: null, OR: [{ userId }, { isPublic: true }, { isOfficial: true }] },
    });
    if (!definition) throw new ApiError(404, 'BOT_DEFINITION_NOT_FOUND', 'Nie znaleziono bota.');
    return { definition: {
      ...definition,
      template: definition.userId === userId ? definition.template : omitBotDocuments(definition.template),
      unavailable: await isDefinitionUnavailable(definition),
    } };
  });

  app.post('/api/bot-definitions/:id/knowledge-test', { config: { rateLimit: { max: 2, timeWindow: '1 minute' } } }, async request => {
    const userId = await authenticate(request, true);
    await requireAdmin(userId);
    const { id } = parseRequest(idSchema, request.params);
    const definition = await prisma.botDefinition.findFirst({
      where: { id, deletedAt: null, sourceDefinitionId: null },
    });
    if (!definition) throw new ApiError(404, 'BOT_DEFINITION_NOT_FOUND', 'Nie znaleziono źródłowego bota.');
    if (await isDefinitionUnavailable(definition)) {
      throw new ApiError(422, 'BOT_FEATURE_UNAVAILABLE', 'Boty związane z 3D, Unreal i Unity są obecnie niedostępne.');
    }
    const originalTemplate = definition.template as Prisma.JsonObject;
    if (typeof originalTemplate.roleId !== 'string') {
      throw new ApiError(422, 'BOT_TEMPLATE_REQUIRED', 'Test wiedzy wymaga skonfigurowanej roli i skilli.');
    }
    const template = definition.isOfficial ? withBotPracticeMaterial(originalTemplate) : originalTemplate;
    const idNow = Date.now();
    for (const [runId, run] of knowledgeTestRuns) {
      if (run.status === 'completed' || run.status === 'failed') {
        if (idNow - run.updatedAt > 60 * 60 * 1000) knowledgeTestRuns.delete(runId);
      }
    }
    const run: KnowledgeTestRun = {
      id: randomUUID(),
      definitionId: id,
      status: 'queued',
      progress: 0,
      logs: [],
      updatedAt: idNow,
    };
    updateKnowledgeTestRun(run, 5, 'Test został przyjęty do wykonania.');
    knowledgeTestRuns.set(run.id, run);

    setImmediate(() => {
      void (async () => {
        try {
          run.status = 'running';
          updateKnowledgeTestRun(run, 10, 'Przygotowuję dokumentację roli i wybranych skilli.');
          const assessment = await assessTemplate(
            userId,
            definition.systemPrompt,
            template,
            progress => updateKnowledgeTestRun(run, progress.progress, progress.message),
          );
          updateKnowledgeTestRun(
            run,
            98,
            assessment.knowledgeUpdate.trim()
              ? 'Zapisuję raport i automatyczne uzupełnienie wiedzy.'
              : 'Brak potwierdzonych uzupełnień; zapisuję raport testu.',
          );
          await prisma.$transaction(async tx => {
            const latest = await tx.botDefinition.findFirst({
              where: { id, deletedAt: null, sourceDefinitionId: null },
            });
            if (!latest) {
              throw new ApiError(404, 'BOT_DEFINITION_NOT_FOUND', 'Bot został usunięty podczas testu.');
            }
            const latestTemplate = latest.template as Prisma.JsonObject;
            if (botAssessmentFingerprint(latest.systemPrompt, latestTemplate) !==
                botAssessmentFingerprint(definition.systemPrompt, originalTemplate)) {
              throw new ApiError(409, 'BOT_CHANGED_DURING_TEST', 'Konfiguracja bota zmieniła się podczas testu. Uruchom test ponownie.');
            }
            const assessedTemplate = withKnowledgeAssessment(template, assessment);
            const knowledgeUpdated = JSON.stringify(latestTemplate.documents ?? []) !==
              JSON.stringify(assessedTemplate.documents);
            const version = templateVersion(latestTemplate);
            const persistedTemplate = knowledgeUpdated
              ? { ...assessedTemplate, version: version + 1 }
              : assessedTemplate;
            await tx.botDefinition.update({
              where: { id },
              data: { template: persistedTemplate },
            });
            if (knowledgeUpdated) {
              await tx.botDefinitionVersion.create({
                data: { definitionId: id, version: version + 1, snapshot: persistedTemplate },
              });
            }
            await tx.auditEvent.create({ data: {
              userId, action: 'BOT_KNOWLEDGE_TESTED', targetType: 'BotDefinition', targetId: id,
            } });
          }, { timeout: 10_000, maxWait: 10_000 });
          run.result = assessment;
          run.status = 'completed';
          updateKnowledgeTestRun(run, 100, 'Test zakończony, raport zapisano.');
        } catch (error) {
          request.log.error({ err: error, definitionId: id }, 'Bot knowledge test failed');
          run.status = 'failed';
          run.error = error instanceof ApiError
            ? error.message
            : 'Test nie powiódł się z powodu błędu serwera. Sprawdź logi backendu.';
          updateKnowledgeTestRun(run, run.progress, run.error);
        }
      })();
    });
    return { jobId: run.id };
  });

  app.get('/api/bot-definitions/:id/knowledge-test/:jobId', async request => {
    const userId = await authenticate(request, false);
    await requireAdmin(userId);
    const { id, jobId } = parseRequest(
      z.object({ id: z.string().cuid(), jobId: z.string().uuid() }).strict(),
      request.params,
    );
    const run = knowledgeTestRuns.get(jobId);
    if (!run || run.definitionId !== id) {
      throw new ApiError(404, 'BOT_KNOWLEDGE_TEST_NOT_FOUND', 'Nie znaleziono uruchomienia testu wiedzy.');
    }
    return {
      run: {
        status: run.status,
        progress: run.progress,
        logs: run.logs,
        ...(run.result ? { result: run.result } : {}),
        ...(run.error ? { error: run.error } : {}),
      },
    };
  });

  app.post('/api/bot-definitions/:id/publication', async request => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    const { isPublic } = parseRequest(z.object({ isPublic: z.boolean() }).strict(), request.body);
    await prisma.$transaction(async tx => {
      if (isPublic) await assertCustomBotAccess(tx, userId);
      else await lockTokenWallet(tx, userId);
      const definition = await tx.botDefinition.findFirst({
        where: { id, userId, isOfficial: false, sourceDefinitionId: null, deletedAt: null },
      });
      if (!definition) throw new ApiError(404, 'CUSTOM_BOT_NOT_FOUND', 'Można publikować tylko własne boty.');
      if (isPublic && await isDefinitionUnavailable(definition)) {
        throw new ApiError(422, 'BOT_FEATURE_UNAVAILABLE', 'Boty związane z 3D, Unreal i Unity są obecnie niedostępne.');
      }
      if (isPublic && !(definition.template as Prisma.JsonObject).knowledgeAssessment) {
        throw new ApiError(409, 'BOT_TEST_REQUIRED', 'Przed publikacją wymagany jest test wiedzy.');
      }
      await tx.botDefinition.update({ where: { id }, data: { isPublic } });
      await tx.auditEvent.create({ data: {
        userId, action: isPublic ? 'BOT_PUBLISHED' : 'BOT_UNPUBLISHED', targetType: 'BotDefinition', targetId: id,
      } });
    });
    return { ok: true, isPublic };
  });

  app.post('/api/community-bots/:id/import', async (request, reply) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    const definition = await prisma.$transaction(async tx => {
      await tx.$queryRaw`SELECT "id" FROM "User" WHERE "id" = ${userId} FOR UPDATE`;
      const source = await tx.botDefinition.findFirst({
        where: { id, isPublic: true, isOfficial: false, sourceDefinitionId: null, deletedAt: null },
      });
      if (!source) throw new ApiError(404, 'PUBLIC_BOT_NOT_FOUND', 'Bot nie jest już publiczny.');
      if (await isDefinitionUnavailable(source)) {
        throw new ApiError(422, 'BOT_FEATURE_UNAVAILABLE', 'Boty związane z 3D, Unreal i Unity są obecnie niedostępne.');
      }
      if (source.userId === userId) return source;
      const existing = await tx.botDefinition.findUnique({ where: { userId_sourceDefinitionId: { userId, sourceDefinitionId: id } } });
      if (existing) {
        return existing.deletedAt
          ? tx.botDefinition.update({ where: { id: existing.id }, data: { deletedAt: null } })
          : existing;
      }
      let name = source.name;
      for (let suffix = 2; await tx.botDefinition.findUnique({ where: { userId_name: { userId, name } } }); suffix++) {
        const ending = ` (${suffix})`;
        name = `${source.name.slice(0, 100 - ending.length)}${ending}`;
      }
      const created = await tx.botDefinition.create({ data: {
        userId, name, role: source.role, description: source.description, systemPrompt: source.systemPrompt,
        skills: source.skills, template: source.template as Prisma.InputJsonObject,
        sourceDefinitionId: source.id, sourceAuthorId: source.userId,
      } });
      await tx.auditEvent.create({ data: { userId, action: 'COMMUNITY_BOT_IMPORTED', targetType: 'BotDefinition', targetId: created.id } });
      return created;
    });
    return reply.status(201).send({ definition });
  });

  app.post('/api/bot-definitions/skill-coverage', async (request) => {
    const userId = await authenticate(request, true);
    parseRequest(z.object({}).strict(), request.body ?? {});
    throw new ApiError(410, 'BOT_CATALOG_GENERATION_DISABLED', 'Katalog oficjalny jest przygotowywany administracyjnie. Własne boty twórz w kreatorze.');
  });

  app.post('/api/bot-definitions', {
    bodyLimit: 15 * 1024 * 1024, config: { rateLimit: { max: 3, timeWindow: '1 minute' } },
  }, async (request, reply) => {
    const userId = await authenticate(request, true);
    const parsedInput = parseRequest(definitionSchema, request.body);
    const { requestKey, ...input } = await prepareTemplate(userId, parsedInput);
    const fingerprint = createHash('sha256').update(JSON.stringify(input)).digest('hex');
    if (!requestKey) throw new ApiError(400, 'BOT_REQUEST_KEY_REQUIRED', 'Utworzenie bota wymaga klucza idempotencji.');
    if (input.template.version !== 0) throw new ApiError(409, 'BOT_TEMPLATE_VERSION_CONFLICT', 'Nowy szablon musi rozpoczynać się od wersji 0.');
    try {
      const definition = await prisma.$transaction(async (tx) => {
        const wallet = await assertCustomBotAccess(tx, userId);
        const previous = await tx.auditEvent.findFirst({ where: { userId, action: 'BOT_DEFINITION_CREATED', details: { path: ['requestKey'], equals: requestKey } } });
        if (previous?.targetId) {
          if ((previous.details as Prisma.JsonObject).fingerprint !== fingerprint) {
            throw new ApiError(409, 'BOT_REQUEST_KEY_CONFLICT', 'Ten klucz zapisu dotyczy innej konfiguracji bota.');
          }
          const saved = await tx.botDefinition.findFirst({ where: { id: previous.targetId, userId } });
          if (!saved) throw new ApiError(409, 'BOT_REQUEST_ALREADY_USED', 'Ten zapis został już rozliczony.');
          return saved;
        }
        await assertCustomBotAccess(tx, userId, true);
        if (wallet.balanceMicros - wallet.reservedMicros < BigInt(customBotLimits.creationTokens * microsPerToken)) {
          throw new ApiError(402, 'TOKENS_INSUFFICIENT', 'Utworzenie bota wymaga 1250 dostępnych tokenów.');
        }
        if (await tx.botDefinition.findUnique({ where: { userId_name: { userId, name: input.name } } })) {
          throw new ApiError(409, 'BOT_DEFINITION_NAME_EXISTS', 'Bot o tej nazwie już istnieje.');
        }
        const configuration = { ...input.template, version: 1 };
        const knowledgeAssessment = await assessTemplate(userId, input.systemPrompt, configuration);
        const template = withKnowledgeAssessment(configuration, knowledgeAssessment);
        const created = await tx.botDefinition.create({
          data: { userId, ...input, template },
        });
        await chargeBotCreation(tx, userId, created.id);
        await tx.botDefinitionVersion.create({
          data: { definitionId: created.id, version: 1, snapshot: template },
        });
        await tx.auditEvent.create({
          data: { userId, action: 'BOT_DEFINITION_CREATED', targetType: 'BotDefinition', targetId: created.id, details: { requestKey, fingerprint } },
        });
        return created;
      }, { timeout: 240_000, maxWait: 10_000 });
      return reply.status(201).send({ definition });
    } catch (error) {
      uniqueConflict(error, 'BOT_DEFINITION_NAME_EXISTS', 'Bot o tej nazwie już istnieje.');
    }
  });

  app.patch('/api/bot-definitions/:id', {
    bodyLimit: 15 * 1024 * 1024, config: { rateLimit: { max: 3, timeWindow: '1 minute' } },
  }, async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    const parsedInput = parseRequest(definitionSchema, request.body);
    const { requestKey: _requestKey, ...input } = await prepareTemplate(userId, parsedInput);
    try {
      await prisma.$transaction(async (tx) => {
        await assertCustomBotAccess(tx, userId);
        const locked = await tx.$queryRaw<{ id: string }[]>`
          SELECT "id" FROM "BotDefinition" WHERE "id" = ${id} AND "userId" = ${userId} FOR UPDATE
        `;
        if (locked.length !== 1) throw new ApiError(404, 'BOT_DEFINITION_NOT_FOUND', 'Nie znaleziono definicji bota.');
        await assertBotTeamsNotWorking(tx, id);
        let data: typeof input = input;
        if (input.template) {
          const current = await tx.botDefinition.findUniqueOrThrow({
            where: { id },
            select: {
              role: true, systemPrompt: true, skills: true, template: true,
              isOfficial: true, sourceDefinitionId: true,
            },
          });
          if (current.isOfficial || current.sourceDefinitionId) {
            throw new ApiError(403, 'BOT_READ_ONLY', 'Bot oficjalny lub importowany jest tylko do odczytu. Utwórz własny szablon.');
          }
          const currentVersion = templateVersion(current.template);
          if (input.template.version !== currentVersion) {
            throw new ApiError(409, 'BOT_TEMPLATE_VERSION_CONFLICT', 'Szablon zmienił się od czasu otwarcia. Odśwież go przed zapisem.');
          }
          const currentTemplate = current.template && typeof current.template === 'object' &&
              !Array.isArray(current.template)
            ? current.template
            : {};
          const storedSkillIds = (value: Prisma.JsonValue | undefined, legacyValue: Prisma.JsonValue | undefined) =>
            Array.isArray(value)
              ? value.filter((skillId): skillId is string => typeof skillId === 'string')
              : typeof legacyValue === 'string' ? [legacyValue] : [];
          const currentHeadSkillIds = storedSkillIds(
            currentTemplate.headSkillIds, currentTemplate.headSkillId,
          );
          const currentHandSkillIds = storedSkillIds(
            currentTemplate.handSkillIds, currentTemplate.handSkillId,
          );
          const sameStrings = (left: readonly string[], right: readonly string[]) =>
            JSON.stringify([...left].sort()) === JSON.stringify([...right].sort());
          const knowledgeChanged = current.role !== input.role ||
            current.systemPrompt !== input.systemPrompt ||
            !sameStrings(current.skills, input.skills) ||
            currentTemplate.roleId !== input.template.roleId ||
            !sameStrings(currentHeadSkillIds, input.template.headSkillIds) ||
            !sameStrings(currentHandSkillIds, input.template.handSkillIds) ||
            JSON.stringify(currentTemplate.documents ?? []) !== JSON.stringify(input.template.documents);
          const configuration = { ...input.template, version: currentVersion + 1 };
          const knowledgeAssessment = await assessTemplate(userId, input.systemPrompt, configuration);
          const nextTemplate = withKnowledgeAssessment(configuration, knowledgeAssessment);
          data = { ...input, template: nextTemplate };
          if (knowledgeChanged) {
            await chargeBotConfigurationChange(tx, userId, id, nextTemplate.version);
          }
          await tx.botDefinitionVersion.create({
            data: { definitionId: id, version: nextTemplate.version, snapshot: nextTemplate },
          });
        }
        await tx.botDefinition.update({ where: { id }, data: { ...data, isPublic: false } });
        await tx.auditEvent.create({
          data: { userId, action: 'BOT_DEFINITION_UPDATED', targetType: 'BotDefinition', targetId: id },
        });
      }, { timeout: 240_000, maxWait: 10_000 });
      // Existing instances keep their prompt snapshot; editing a role never rewrites a running agent.
      return { ok: true };
    } catch (error) {
      uniqueConflict(error, 'BOT_DEFINITION_NAME_EXISTS', 'Bot o tej nazwie już istnieje.');
    }
  });

  app.post('/api/bot-definitions/:id/duplicate', { config: { rateLimit: { max: 3, timeWindow: '1 minute' } } }, async (request, reply) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    const { name, requestKey } = parseRequest(duplicateDefinitionSchema, request.body);
    const source = await prisma.botDefinition.findFirst({ where: { id, userId, deletedAt: null } });
    if (!source) throw new ApiError(404, 'BOT_DEFINITION_NOT_FOUND', 'Nie znaleziono definicji bota.');
    if (await isDefinitionUnavailable(source)) {
      throw new ApiError(422, 'BOT_FEATURE_UNAVAILABLE', 'Boty związane z 3D, Unreal i Unity są obecnie niedostępne.');
    }
    if (!source.template || typeof source.template !== 'object' || Array.isArray(source.template) ||
        typeof source.template.roleId !== 'string') {
      throw new ApiError(422, 'BOT_TEMPLATE_REQUIRED', 'Przed duplikowaniem wymagane są skonfigurowane role i skille.');
    }
    try {
      const definition = await prisma.$transaction(async tx => {
        const wallet = await assertCustomBotAccess(tx, userId);
        const previous = await tx.auditEvent.findFirst({ where: {
          userId, action: 'BOT_DEFINITION_DUPLICATED', details: { path: ['requestKey'], equals: requestKey },
        } });
        if (previous?.targetId) {
          const details = previous.details as Prisma.JsonObject;
          if (details.sourceId !== id || details.name !== name) {
            throw new ApiError(409, 'BOT_REQUEST_KEY_CONFLICT', 'Ten klucz dotyczy innego duplikatu.');
          }
          const saved = await tx.botDefinition.findFirst({ where: { id: previous.targetId, userId } });
          if (!saved) throw new ApiError(409, 'BOT_REQUEST_ALREADY_USED', 'Ten duplikat został już rozliczony i usunięty.');
          return saved;
        }
        await assertCustomBotAccess(tx, userId, true);
        if (source.sourceDefinitionId) throw new ApiError(403, 'BOT_READ_ONLY', 'Nie można duplikować importowanego bota jako własnego.');
        if (wallet.balanceMicros - wallet.reservedMicros < BigInt(customBotLimits.creationTokens * microsPerToken)) {
          throw new ApiError(402, 'TOKENS_INSUFFICIENT', 'Duplikowanie bota kosztuje 1250 tokenów.');
        }
        const currentVersion = templateVersion(source.template);
        const sourceTemplateBase: Prisma.InputJsonObject =
          source.template !== null &&
              typeof source.template === 'object' &&
              !Array.isArray(source.template)
          ? {
              ...source.template,
              ...(currentVersion > 0 ? { version: 1 } : {}),
            }
          : {};
        const sourceHeadSkillIds = Array.isArray(sourceTemplateBase.headSkillIds) &&
            sourceTemplateBase.headSkillIds.every((id): id is string => typeof id === 'string')
          ? sourceTemplateBase.headSkillIds
          : typeof sourceTemplateBase.headSkillId === 'string'
            ? [sourceTemplateBase.headSkillId]
            : undefined;
        const sourceHandSkillIds = Array.isArray(sourceTemplateBase.handSkillIds) &&
            sourceTemplateBase.handSkillIds.every((id): id is string => typeof id === 'string')
          ? sourceTemplateBase.handSkillIds
          : typeof sourceTemplateBase.handSkillId === 'string'
            ? [sourceTemplateBase.handSkillId]
            : undefined;
        const sourceTemplate: Prisma.InputJsonObject =
          typeof sourceTemplateBase.roleId === 'string' &&
              sourceHeadSkillIds &&
              sourceHandSkillIds
            ? {
                ...sourceTemplateBase,
                headSkillIds: sourceHeadSkillIds,
                handSkillIds: sourceHandSkillIds,
                knowledgeVersion: botKnowledgeBaseVersion,
                knowledgePackages: getBotKnowledgePackageIds({
                  roleId: sourceTemplateBase.roleId,
                  headSkillIds: sourceHeadSkillIds,
                  handSkillIds: sourceHandSkillIds,
                }),
              }
            : sourceTemplateBase;
        const knowledgeAssessment = await assessTemplate(userId, source.systemPrompt, sourceTemplate);
        const testedTemplate = withKnowledgeAssessment(sourceTemplate, knowledgeAssessment);
        const created = await tx.botDefinition.create({
          data: {
            userId,
            name,
            role: source.role,
            description: source.description,
            systemPrompt: source.systemPrompt,
            skills: source.skills,
            template: testedTemplate,
          },
        });
        await chargeBotCreation(tx, userId, created.id);
        if (currentVersion > 0) {
          await tx.botDefinitionVersion.create({
            data: { definitionId: created.id, version: 1, snapshot: testedTemplate },
          });
        }
        await tx.auditEvent.create({
          data: { userId, action: 'BOT_DEFINITION_DUPLICATED', targetType: 'BotDefinition', targetId: created.id, details: { requestKey, sourceId: id, name } },
        });
        return created;
      }, { timeout: 240_000, maxWait: 10_000 });
      return reply.status(201).send({ definition });
    } catch (error) {
      uniqueConflict(error, 'BOT_DEFINITION_NAME_EXISTS', 'Bot o tej nazwie już istnieje.');
    }
  });

  app.get('/api/bot-definitions/:id/versions', async (request) => {
    const userId = await authenticate(request, false);
    const { id } = parseRequest(idSchema, request.params);
    const definition = await prisma.botDefinition.findFirst({
      where: { id, deletedAt: null, OR: [{ userId }, { isOfficial: true }] },
      select: { id: true },
    });
    if (!definition) throw new ApiError(404, 'BOT_DEFINITION_NOT_FOUND', 'Nie znaleziono definicji bota.');
    const versions = await prisma.botDefinitionVersion.findMany({
      where: { definitionId: id },
      orderBy: { version: 'desc' },
      select: { version: true, snapshot: true, createdAt: true },
    });
    return { versions };
  });

  app.delete('/api/bot-definitions/:id', async (request, reply) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    await prisma.$transaction(async tx => {
      const definition = await tx.botDefinition.findFirst({
        where: { id, userId, isOfficial: false, deletedAt: null },
        select: { id: true },
      });
      if (!definition) throw new ApiError(404, 'BOT_DEFINITION_NOT_FOUND', 'Nie znaleziono definicji bota.');
      await tx.botDefinition.update({ where: { id }, data: { deletedAt: new Date(), isPublic: false } });
      await tx.auditEvent.create({
        data: {
          userId, action: 'BOT_DEFINITION_DELETED', targetType: 'BotDefinition', targetId: id,
          details: { softDeleted: true },
        },
      });
    });
    return reply.status(204).send();
  });

  app.post('/api/workspace/projects', async (request, reply) => {
    const userId = await authenticate(request, true);
    const input = parseRequest(projectSchema, request.body);
    const repository = await verifyRepository({
      userId, githubAccountId: input.githubAccountId, repository: input.repository,
    });
    const result = await prisma.$transaction(async (tx) => {
      const created = await tx.project.create({
        data: {
          userId, name: input.name, projectType: input.projectType,
          description: input.description, brief: input.brief,
          repository: repository.repository, repositoryId: repository.repositoryId,
          defaultBranch: repository.defaultBranch, mainGithubAccountId: repository.githubAccountId,
          isDraft: input.draft,
        },
      });
      let teamInstanceId: string | null = null;
      if (input.teamId) {
        teamInstanceId = await assignTeamToProject(tx, userId, created, input.teamId, repository);
      }
      await tx.auditEvent.create({
        data: {
          userId,
          action: input.draft ? 'PROJECT_DRAFT_CREATED' : 'PROJECT_CREATED',
          targetType: 'Project',
          targetId: created.id,
          details: {
            projectType: input.projectType,
            teamId: teamInstanceId,
            sourceTemplateId: input.teamId ?? null,
          },
        },
      });
      return { project: created, teamId: teamInstanceId };
    });
    return reply.status(201).send(result);
  });

  app.post('/api/workspace/projects/:id/publish', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    await prisma.$transaction(async tx => {
      const project = await tx.project.findFirst({
        where: { id, userId, deletedAt: null },
        select: { id: true, isDraft: true },
      });
      if (!project) throw new ApiError(404, 'PROJECT_NOT_FOUND', 'Nie znaleziono projektu.');
      if (!project.isDraft) {
        throw new ApiError(409, 'PROJECT_NOT_DRAFT', 'Projekt został już utworzony.');
      }
      const published = await tx.project.updateMany({
        where: { id, userId, deletedAt: null, isDraft: true },
        data: { isDraft: false },
      });
      if (published.count !== 1) {
        throw new ApiError(409, 'PROJECT_NOT_DRAFT', 'Projekt został już utworzony.');
      }
      await tx.auditEvent.create({
        data: {
          userId,
          action: 'PROJECT_CREATED',
          targetType: 'Project',
          targetId: id,
          details: { publishedFromDraft: true },
        },
      });
    });
    return { ok: true };
  });

  app.patch('/api/workspace/projects/:id', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    const input = parseRequest(projectDetailsSchema, request.body);
    const { teamId, ...details } = input;
    const project = teamId ? await ownedProject(id, userId) : null;
    const repository = project && project.repository && project.mainGithubAccountId
      ? await verifyRepository({
        userId,
        githubAccountId: project.mainGithubAccountId,
        repository: project.repository,
      })
      : null;
    const assignedTeamId = await prisma.$transaction(async (tx) => {
      const result = await tx.project.updateMany({ where: { id, userId, deletedAt: null }, data: details });
      if (result.count !== 1) throw new ApiError(404, 'PROJECT_NOT_FOUND', 'Nie znaleziono projektu.');
      let projectTeamId: string | null = null;
      if (teamId && project && repository) {
        projectTeamId = await assignTeamToProject(tx, userId, project, teamId, repository);
      } else if (teamId) {
        throw new ApiError(409, 'PROJECT_REPOSITORY_REQUIRED', 'Najpierw przypisz repozytorium do projektu.');
      }
      await tx.auditEvent.create({
        data: {
          userId, action: 'PROJECT_BRIEF_UPDATED', targetType: 'Project', targetId: id,
          details: { fields: Object.keys(details), teamId: teamId ?? null },
        },
      });
      return projectTeamId;
    });
    return { ok: true, ...(assignedTeamId ? { teamId: assignedTeamId } : {}) };
  });

  app.post('/api/workspace/projects/:id/restore', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    return prisma.$transaction(async tx => {
      const project = await tx.project.findFirst({
        where: { id, userId },
        select: { id: true, name: true, deletedAt: true },
      });
      if (!project) throw new ApiError(404, 'PROJECT_NOT_FOUND', 'Nie znaleziono projektu.');
      if (project.deletedAt === null) return { project: { id: project.id, name: project.name } };
      const restored = await tx.project.updateMany({
        where: { id, userId, deletedAt: { not: null } },
        data: { deletedAt: null },
      });
      if (restored.count !== 1) throw new ApiError(409, 'PROJECT_RESTORE_CONFLICT', 'Nie udało się przywrócić projektu.');
      await tx.auditEvent.create({
        data: {
          userId, action: 'PROJECT_RESTORED', targetType: 'Project', targetId: id,
          details: { softDeleted: false },
        },
      });
      return { project: { id: project.id, name: project.name } };
    });
  });

  app.delete('/api/workspace/projects/:id', async (request, reply) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    await prisma.$transaction(async tx => {
      const projectRows = await tx.$queryRaw<{ id: string }[]>`
        SELECT "id" FROM "Project"
        WHERE "id" = ${id} AND "userId" = ${userId} AND "deletedAt" IS NULL
        FOR UPDATE
      `;
      if (projectRows.length !== 1) throw new ApiError(404, 'PROJECT_NOT_FOUND', 'Nie znaleziono projektu.');
      const teams = await tx.$queryRaw<{ id: string }[]>`
        SELECT "id" FROM "Team"
        WHERE "projectId" = ${id} AND "userId" = ${userId} AND "deletedAt" IS NULL
        ORDER BY "id"
        FOR UPDATE
      `;
      const teamIds = teams.map(team => team.id);
      await assertProjectNotWorking(tx, id, teamIds);
      await closeBriefTokenPools(tx, userId, id);
      const importedDefinitions = teamIds.length
        ? await tx.teamBot.findMany({
            where: { teamId: { in: teamIds } },
            select: { bot: { select: { definitionId: true } } },
          })
        : [];
      const teamDefinitions = teamIds.length
        ? await tx.team.findMany({
            where: { id: { in: teamIds } },
            select: { botDefinitionIds: true },
          })
        : [];
      const now = new Date();
      const removed = await tx.project.updateMany({
        where: { id, userId, deletedAt: null },
        data: { deletedAt: now },
      });
      if (removed.count !== 1) throw new ApiError(404, 'PROJECT_NOT_FOUND', 'Nie znaleziono projektu.');
      await tx.team.updateMany({
        where: { projectId: id, userId, deletedAt: null },
        data: { deletedAt: now },
      });
      await removeTeamsFromSchedule(tx, userId, teamIds);
      await removeUnusedImportedBots(
        tx, userId, [
          ...importedDefinitions.map(item => item.bot.definitionId),
          ...teamDefinitions.flatMap(team => team.botDefinitionIds),
        ],
      );
      await tx.auditEvent.create({
        data: {
          userId, action: 'PROJECT_DELETED', targetType: 'Project', targetId: id,
          details: { softDeleted: true, teamsHidden: true },
        },
      });
    });
    return reply.status(204).send();
  });

  app.get('/api/workspace/projects/:id/research-sources', async (request) => {
    const userId = await authenticate(request, false);
    const { id } = parseRequest(idSchema, request.params);
    const project = await prisma.project.findFirst({
      where: { id, userId, deletedAt: null },
      select: { id: true },
    });
    if (!project) throw new ApiError(404, 'PROJECT_NOT_FOUND', 'Nie znaleziono projektu.');
    const sources = await prisma.projectResearchSource.findMany({
      where: { projectId: project.id },
      orderBy: [{ updatedAt: 'desc' }, { id: 'asc' }],
      select: {
        id: true, title: true, url: true, licenseId: true, licenseUrl: true,
        creator: true, excerpt: true, attribution: true, licenseStatus: true,
        retentionAllowed: true, retentionErrorCode: true, licenseCheckedAt: true,
        licenseErrorCode: true, createdAt: true, updatedAt: true,
      },
    });
    return { sources };
  });

  app.post('/api/workspace/teams', async (request, reply) => {
    const userId = await authenticate(request, true);
    const input = parseRequest(teamSchema, request.body);
    const project = input.projectId ? await ownedProject(input.projectId, userId) : null;
    if (project && !project.repository) throw new ApiError(409, 'PROJECT_REPOSITORY_REQUIRED', 'Projekt musi mieć repozytorium.');
    const definitions = await prisma.botDefinition.findMany({
      where: {
        id: { in: input.members.map((member) => member.definitionId) },
        deletedAt: null,
        OR: [{ userId }, { isOfficial: true }],
      },
    });
    if (definitions.length !== input.members.length) {
      throw new ApiError(404, 'BOT_DEFINITION_NOT_FOUND', 'Wybierz własne definicje botów.');
    }
    const availabilityOverrides = await getAvailabilityOverrides();
    if (definitions.some(definition => isUnavailableBotTemplate(
      definition.template,
      definition.skills,
      definition.role,
      availabilityOverrides,
      definition.id,
    ))) {
      throw new ApiError(422, 'BOT_FEATURE_UNAVAILABLE', 'Boty związane z 3D, Unreal i Unity są obecnie niedostępne.');
    }
    const instances = new Map<string, string>();
    let leaderRepository: VerifiedRepository | null = null;
    if (project) {
      const leaderAccountId = project.mainGithubAccountId;
      if (!leaderAccountId) throw new ApiError(400, 'PROJECT_REPOSITORY_REQUIRED', 'Skonfiguruj integrację repozytorium projektu.');
      leaderRepository = await verifyRepository({
        userId, githubAccountId: leaderAccountId, repository: project.repository!,
      });
      if (project.repositoryId && leaderRepository.repositoryId !== project.repositoryId) {
        throw new ApiError(409, 'PROJECT_REPOSITORY_CHANGED', 'GitHub zwrócił inne repozytorium niż zapisane w projekcie.');
      }
    }
    try {
      const team = await prisma.$transaction(async (tx) => {
        if (project) {
          const locked = await tx.$queryRaw<{ id: string }[]>`
            SELECT "id" FROM "Project"
            WHERE "id" = ${project.id} AND "userId" = ${userId} AND "repository" = ${project.repository}
            FOR UPDATE
          `;
          if (locked.length !== 1) throw new ApiError(409, 'PROJECT_CHANGED', 'Projekt się zmienił. Odśwież formularz.');
        }
        const isSourceProject = project
          ? Boolean(await tx.sourceWorkspace.findUnique({ where: { projectId: project.id } }))
          : false;
        const teamRoadmap = project
          ? isSourceProject
            ? ensureSourceTaskGraph(input.roadmap ?? [])
            : ensureRequiredProjectRoadmap(input.roadmap ?? [])
          : input.roadmap?.length
            ? input.roadmap
            : input.tasks.length
              ? roadmapSchema.parse([{ id: 'initial-plan', title: 'Plan początkowy' }])
              : [];
        const created = await tx.team.create({
          data: {
            userId, projectId: project?.id ?? null,
            botDefinitionIds: input.members.map(member => member.definitionId),
            name: input.name, description: input.description,
            leaderProvider: 'OPENAI',
            roadmap: teamRoadmap,
          },
        });
        if (project && leaderRepository) {
          await createOpenAiTeamLeader(tx, created.id, {
            userId, projectId: project.id, name: 'Lider Zespołu',
            repository: leaderRepository.repository, repositoryId: leaderRepository.repositoryId,
            defaultBranch: leaderRepository.defaultBranch,
            systemPrompt: 'Koordynujesz zespół przez OpenRouter API. Analizuj projekt, planuj zadania, deleguj pracę i weryfikuj wyniki. Konto GitHub służy wyłącznie do operacji na repozytorium, nie do uruchamiania lidera w GitHub Copilot. Wymagaj testów i dowodów dla tego samego SHA. Publikacja wymaga zgody właściciela.',
          });
          for (const member of input.members) {
            const definition = definitions.find((item) => item.id === member.definitionId);
            if (!definition) throw new Error('Validated team member is missing.');
            const instance = await createInstance(tx, created.id, userId, project.id, definition, leaderRepository);
            instances.set(definition.id, instance.botId);
          }
          for (const task of input.tasks) {
            const botId = instances.get(task.definitionId);
            if (!botId) throw new Error('Validated task assignee is missing.');
            await tx.projectTask.create({
              data: {
                userId, projectId: project.id, teamId: created.id, botId,
                title: task.title, description: task.description, priority: task.priority,
                milestoneId: isSourceProject
                  ? sourceTaskGraphMilestoneId
                  : input.roadmap?.find(step =>
                  !requiredProjectRoadmap.some(required => required.id === step.id),
                )?.id ?? teamRoadmap[0]?.id ?? 'initial-plan',
                estimatedMinutes: task.estimatedMinutes, acceptanceCriteria: task.acceptanceCriteria,
                fileScopes: task.fileScopes, inputs: task.inputs, outputs: task.outputs,
              },
            });
          }
          await createRequiredProjectTasks(
            tx,
            project,
            created.id,
            input.members.map(member => {
              const definition = definitions.find(
                item => item.id === member.definitionId,
              );
              const botId = instances.get(member.definitionId);
              if (!definition || !botId) {
                throw new Error('Validated project team member is missing.');
              }
              return { id: botId, name: definition.name, role: definition.role };
            }),
          );
        }
        await tx.auditEvent.create({
          data: {
            userId, action: 'TEAM_CREATED', targetType: 'Team', targetId: created.id,
            details: { projectId: project?.id ?? null, memberCount: input.members.length + 1 },
          },
        });
        return created;
      });
      return reply.status(201).send({ team });
    } catch (error) {
      uniqueConflict(error, 'TEAM_NAME_EXISTS', 'Zespół o tej nazwie już istnieje.');
    }
  });

  app.patch('/api/workspace/teams/:id', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    const input = parseRequest(teamUpdateSchema, request.body);
    const { botDefinitionIds, ...details } = input;
    try {
      await prisma.$transaction(async (tx) => {
        let removedDefinitionIds: string[] = [];
        if (botDefinitionIds) {
          await lockTeam(tx, id, userId, false);
          await assertTeamNotWorking(tx, id);
          const team = await tx.team.findFirst({
            where: { id, userId, deletedAt: null },
            select: { projectId: true, botDefinitionIds: true, bots: { select: { id: true } } },
          });
          if (!team) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono zespołu.');
          removedDefinitionIds = team.botDefinitionIds.filter(
            definitionId => !botDefinitionIds.includes(definitionId),
          );
          if (team.projectId || team.bots.length) {
            throw new ApiError(409, 'TEAM_INSTANCES_REQUIRED', 'Boty tego zespołu są zarządzane jako osobne instancje.');
          }
          const definitions = await tx.botDefinition.findMany({
            where: {
              id: { in: botDefinitionIds },
              deletedAt: null,
              OR: [{ userId }, { isOfficial: true }],
            },
          });
          if (definitions.length !== botDefinitionIds.length) {
            throw new ApiError(404, 'BOT_DEFINITION_NOT_FOUND', 'Wybierz dostępne definicje botów.');
          }
          if ((await Promise.all(definitions.map(isDefinitionUnavailable))).some(Boolean)) {
            throw new ApiError(422, 'BOT_FEATURE_UNAVAILABLE', 'Boty związane z 3D, Unreal i Unity są obecnie niedostępne.');
          }
        }
        const result = await tx.team.updateMany({
          where: { id, userId, deletedAt: null },
          data: {
            ...details,
            ...(botDefinitionIds ? { botDefinitionIds } : {}),
          },
        });
        if (result.count !== 1) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono zespołu.');
        await removeUnusedImportedBots(tx, userId, removedDefinitionIds);
        await tx.auditEvent.create({
          data: { userId, action: 'TEAM_UPDATED', targetType: 'Team', targetId: id },
        });
      });
      return { ok: true };
    } catch (error) {
      uniqueConflict(error, 'TEAM_NAME_EXISTS', 'Zespół o tej nazwie już istnieje.');
    }
  });

  app.delete('/api/workspace/teams/:id', async (request, reply) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    await prisma.$transaction(async tx => {
      await lockTeam(tx, id, userId, false);
      await assertTeamNotWorking(tx, id);
      const team = await tx.team.findFirstOrThrow({
        where: { id, userId, deletedAt: null }, select: { botDefinitionIds: true },
      });
      const memberships = await tx.teamBot.findMany({
        where: { teamId: id },
        select: { bot: { select: { definitionId: true } } },
      });
      const removed = await tx.team.updateMany({
        where: { id, userId, deletedAt: null },
        data: { deletedAt: new Date() },
      });
      if (removed.count !== 1) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono zespołu.');
      await removeTeamsFromSchedule(tx, userId, [id]);
      await removeUnusedImportedBots(
        tx, userId, [
          ...memberships.map(item => item.bot.definitionId),
          ...team.botDefinitionIds,
        ],
      );
      await tx.auditEvent.create({
        data: {
          userId, action: 'TEAM_DELETED', targetType: 'Team', targetId: id,
          details: { softDeleted: true },
        },
      });
    });
    return reply.status(204).send();
  });

  app.post('/api/workspace/teams/:id/members', async (request, reply) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    const input = parseRequest(memberSchema, request.body);
    const team = await prisma.team.findFirst({
      where: { id, userId, deletedAt: null }, include: { project: true },
    });
    if (!team) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono zespołu.');
    const project = team.project;
    if (!project?.repository || !project.mainGithubAccountId) throw new ApiError(409, 'PROJECT_REPOSITORY_REQUIRED', 'Projekt musi mieć repozytorium i integrację GitHub.');
    const definition = await prisma.botDefinition.findFirst({
      where: { id: input.definitionId, deletedAt: null, OR: [{ userId }, { isOfficial: true }] },
    });
    if (!definition) throw new ApiError(404, 'BOT_DEFINITION_NOT_FOUND', 'Wybierz własną definicję bota.');
    if (await isDefinitionUnavailable(definition)) {
      throw new ApiError(422, 'BOT_FEATURE_UNAVAILABLE', 'Boty związane z 3D, Unreal i Unity są obecnie niedostępne.');
    }
    const repository = await verifyRepository({
      userId, githubAccountId: project.mainGithubAccountId, repository: project.repository,
    });
    if (project.repositoryId && repository.repositoryId !== project.repositoryId) {
      throw new ApiError(409, 'PROJECT_REPOSITORY_CHANGED', 'Repozytorium GitHub zmieniło się od utworzenia projektu.');
    }
    const member = await prisma.$transaction(async (tx) => {
      await lockTeam(tx, id, userId, false);
      await assertTeamNotWorking(tx, id);
      const members = await tx.teamBot.findMany({
        where: { teamId: id }, select: { bot: { select: { definitionId: true } } },
      });
      if (members.length >= 20) throw new ApiError(409, 'TEAM_MEMBER_LIMIT', 'Zespół może mieć maksymalnie 20 botów.');
      if (members.some((member) => member.bot.definitionId === definition.id)) {
        throw new ApiError(409, 'BOT_ALREADY_IN_TEAM', 'Ta rola jest już w zespole.');
      }
      const created = await createInstance(tx, id, userId, project.id, definition, repository);
      await tx.team.update({ where: { id }, data: { updatedAt: new Date() } });
      await tx.auditEvent.create({
        data: { userId, action: 'TEAM_INSTANCE_CREATED', targetType: 'TeamBot', targetId: created.id },
      });
      return created;
    });
    return reply.status(201).send({ member });
  });

  app.delete('/api/workspace/teams/:id/members/:memberId', async (request, reply) => {
    const userId = await authenticate(request, true);
    const { id, memberId } = parseRequest(idSchema.extend({ memberId: z.string().cuid() }), request.params);
    await prisma.$transaction(async (tx) => {
      await lockTeam(tx, id, userId, false);
      await assertTeamNotWorking(tx, id);
      const member = await tx.teamBot.findFirst({
        where: { id: memberId, teamId: id },
        include: { bot: { select: { status: true, automation: true, definitionId: true } } },
      });
      if (!member) throw new ApiError(404, 'TEAM_BOT_NOT_FOUND', 'Nie znaleziono członka zespołu.');
      if (isMandatoryOpenAiLeader(member.bot)) throw new ApiError(409, 'TEAM_LEADER_REQUIRED', 'Lider OpenRouter jest obowiązkowym członkiem zespołu i nie można go odłączyć.');
      if (member.bot.status !== 'IDLE') throw new ApiError(409, 'BOT_NOT_IDLE', 'Najpierw zakończ sesję bota.');
      const taskCount = await tx.projectTask.count({ where: { teamId: id, botId: member.botId } });
      if (taskCount) throw new ApiError(409, 'BOT_HAS_TASKS', 'Najpierw przypisz zadania innemu botowi lub je usuń.');
      if (member.parentId === null && await tx.teamBot.count({ where: { teamId: id } }) > 1) {
        throw new ApiError(409, 'TEAM_LEADER_REQUIRED', 'Przed usunięciem lidera wybierz innego lidera w hierarchii współpracy.');
      }
      await tx.teamBot.updateMany({ where: { teamId: id, parentId: memberId }, data: { parentId: null } });
      await tx.teamBot.delete({ where: { id: memberId } });
      await removeUnusedImportedBots(tx, userId, [member.bot.definitionId]);
      await tx.team.update({ where: { id }, data: { updatedAt: new Date() } });
      await tx.auditEvent.create({
        data: { userId, action: 'TEAM_INSTANCE_REMOVED', targetType: 'TeamBot', targetId: memberId },
      });
    });
    return reply.status(204).send();
  });

  app.patch('/api/workspace/teams/:id/hierarchy', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    const input = parseRequest(hierarchySchema, request.body);
    validateHierarchy(input.members);
    if (input.members.length && input.members.filter(member => member.parentId === null).length !== 1) {
      throw new ApiError(400, 'TEAM_LEADER_REQUIRED', 'Zespół musi mieć dokładnie jednego lidera na szczycie hierarchii.');
    }
    await prisma.$transaction(async (tx) => {
      await lockTeam(tx, id, userId);
      const team = await tx.team.findFirst({
        where: { id, userId, deletedAt: null },
        include: { bots: { select: { id: true, bot: { select: { automation: true } } } } },
      });
      if (!team) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono zespołu.');
      const ids = new Set(input.members.map((member) => member.id));
      if (team.bots.length !== ids.size || team.bots.some((member) => !ids.has(member.id))) {
        throw new ApiError(409, 'TEAM_MEMBERS_CHANGED', 'Lista musi zawierać wszystkich aktualnych członków zespołu.');
      }
      const leader = team.bots.find(member => isMandatoryOpenAiLeader(member.bot));
      if (leader && input.members.find(member => member.id === leader.id)?.parentId !== null) {
        throw new ApiError(409, 'TEAM_LEADER_REQUIRED', 'Lider OpenRouter musi pozostać na szczycie hierarchii zespołu.');
      }
      const updated = await tx.team.updateMany({
        where: { id, userId, updatedAt: new Date(input.updatedAt) },
        data: { updatedAt: new Date() },
      });
      if (updated.count !== 1) throw new ApiError(409, 'TEAM_CHANGED', 'Zespół się zmienił. Odśwież widok.');
      for (const member of input.members) {
        await tx.teamBot.update({ where: { id: member.id }, data: { parentId: member.parentId } });
      }
      await tx.auditEvent.create({
        data: { userId, action: 'TEAM_HIERARCHY_UPDATED', targetType: 'Team', targetId: id },
      });
    });
    return { ok: true };
  });

  app.post('/api/workspace/teams/:id/tasks', async (request, reply) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    const input = parseRequest(taskSchema, request.body);
    const { dependencyIds, ...taskInput } = input;
    const task = await prisma.$transaction(async (tx) => {
      await lockTeam(tx, id, userId);
      const team = await tx.team.findFirst({
        where: { id, userId, deletedAt: null },
        include: { bots: { select: { botId: true } } },
      });
      if (!team) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono zespołu.');
      const projectId = team.projectId;
      if (!projectId) throw new ApiError(409, 'TEAM_PROJECT_REQUIRED', 'Najpierw przypisz zespół do projektu.');
      if (input.botId !== null && !team.bots.some((member) => member.botId === input.botId)) {
        throw new ApiError(400, 'BOT_NOT_IN_TEAM', 'Przypisz zadanie botowi z tego zespołu.');
      }
      const sourceProject = await tx.sourceWorkspace.findUnique({
        where: { projectId },
        select: { id: true },
      });
      if (sourceProject) await assertTeamNotCoordinated(tx, id);
      let roadmap = roadmapSchema.parse(team.roadmap);
      if (sourceProject && !sourceGraphStages(roadmap).length) {
        roadmap = ensureSourceTaskGraph(roadmap);
        await tx.team.update({ where: { id }, data: { roadmap } });
      }
      if (!sourceProject && ((!input.milestoneId && roadmap.length) || input.milestoneId && !roadmap.some(step => step.id === input.milestoneId && step.status !== 'APPROVED'))) {
        throw new ApiError(409, 'TASK_MILESTONE_INVALID', 'Wybierz niezatwierdzony etap Road Map tego zespołu.');
      }
      const milestoneId = sourceProject
        ? input.milestoneId ?? sourceGraphStages(roadmap)[0]!.id
        : input.milestoneId ?? 'initial-plan';
      if (sourceProject && !sourceGraphStages(roadmap).some(stage => stage.id === milestoneId && stage.status !== 'APPROVED')) {
        throw new ApiError(409, 'TASK_MILESTONE_INVALID', 'Wybierz niezatwierdzony etap Source.');
      }
      if (!roadmap.length) {
        await tx.team.update({ where: { id }, data: { roadmap: roadmapSchema.parse([{ id: milestoneId, title: 'Plan początkowy' }]) } });
      }
      const created = await tx.projectTask.create({
        data: { userId, projectId, teamId: id, ...taskInput, milestoneId },
      });
      const start = sourceProject
        ? await tx.projectTask.findFirst({
            where: { teamId: id, milestoneId, isStart: true },
            select: { id: true },
          })
        : null;
      if (sourceProject && !start) {
        throw new ApiError(409, 'TASK_GRAPH_START_REQUIRED', 'Najpierw utwórz wymagany węzeł Start.');
      }
      const resolvedDependencyIds = start
        ? [...new Set([start.id, ...dependencyIds])]
        : dependencyIds;
      if (resolvedDependencyIds.length) {
        await setProjectTaskDependencies(tx, {
          userId, projectId, taskId: created.id, dependencyIds: resolvedDependencyIds,
        });
      }
      if (sourceProject) await tx.team.update({ where: { id }, data: {
        updatedAt: new Date(Math.max(Date.now(), team.updatedAt.getTime() + 1)),
      } });
      await tx.auditEvent.create({
        data: { userId, action: 'TASK_CREATED', targetType: 'ProjectTask', targetId: created.id },
      });
      return created;
    });
    return reply.status(201).send({ task });
  });

  app.get('/api/workspace/tasks/:id/subtasks', async (request) => {
    const userId = await authenticate(request, false);
    const { id } = parseRequest(idSchema, request.params);
    const parent = await prisma.projectTask.findFirst({
      where: { id, userId, parentTaskId: null },
      select: {
        id: true,
        projectId: true,
        teamId: true,
        milestoneId: true,
        title: true,
        subtasks: {
          orderBy: [{ subtaskNumber: 'asc' }, { id: 'asc' }],
          select: {
            id: true, subtaskNumber: true, title: true, description: true,
            status: true, priority: true, botId: true, milestoneId: true,
            estimatedMinutes: true, acceptanceCriteria: true, fileScopes: true,
            executionPrompt: true, inputs: true, outputs: true,
            prerequisites: {
              orderBy: { dependsOnTaskId: 'asc' },
              select: { dependsOnTaskId: true, inputPort: true, outputPort: true },
            },
            runs: {
              orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
              take: 20,
              select: {
                id: true, status: true, executionPrompt: true, summary: true,
                branchName: true, baseSha: true, pushedCommitSha: true,
                testsPassed: true, testCommand: true, testOutput: true,
                errorCode: true, errorMessage: true, queuedAt: true,
                startedAt: true, finishedAt: true, reviewedAt: true,
                usageEvents: {
                  orderBy: { occurredAt: 'asc' },
                  select: {
                    model: true, inputTokens: true, outputTokens: true,
                    cacheReadTokens: true, cacheWriteTokens: true, occurredAt: true,
                  },
                },
              },
            },
          },
        },
      },
    });
    if (!parent) throw new ApiError(404, 'TASK_NOT_FOUND', 'Nie znaleziono zadania.');
    return parent;
  });

  app.post('/api/workspace/tasks/:id/subtasks', async (request, reply) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    const input = parseRequest(subtaskSchema, request.body);
    const { dependencyIds, ...subtaskInput } = input;
    const subtask = await prisma.$transaction(async tx => {
      const initial = await tx.projectTask.findFirst({
        where: { id, userId, parentTaskId: null },
        select: { id: true, teamId: true },
      });
      if (!initial) throw new ApiError(404, 'TASK_NOT_FOUND', 'Nie znaleziono zadania nadrzędnego.');
      if (initial.teamId) await lockTeam(tx, initial.teamId, userId);
      await tx.$queryRaw`SELECT "id" FROM "ProjectTask" WHERE "id" = ${id} AND "userId" = ${userId} FOR UPDATE`;
      const parent = await tx.projectTask.findFirst({
        where: { id, userId, parentTaskId: null },
      });
      if (!parent) throw new ApiError(404, 'TASK_NOT_FOUND', 'Nie znaleziono zadania nadrzędnego.');
      if (parent.isStart) {
        throw new ApiError(409, 'TASK_START_PROTECTED', 'Węzeł Start nie może zawierać subtasków.');
      }
      if (!['TODO', 'BLOCKED'].includes(parent.status)) {
        throw new ApiError(409, 'SUBTASK_PARENT_LOCKED', 'Subtaski można zmieniać tylko przed rozpoczęciem zadania nadrzędnego.');
      }
      await assertTeamNotCoordinated(tx, parent.teamId);
      await assertTaskMilestoneMutable(tx, parent);
      if (await tx.projectTask.count({ where: { parentTaskId: parent.id } }) >= 100) {
        throw new ApiError(409, 'SUBTASK_LIMIT_REACHED', 'Zadanie może zawierać najwyżej 100 subtasków.');
      }
      if (input.botId && parent.teamId) {
        const membership = await tx.teamBot.findFirst({
          where: { teamId: parent.teamId, botId: input.botId, bot: { userId } },
          select: { botId: true },
        });
        if (!membership) throw new ApiError(400, 'BOT_NOT_IN_TEAM', 'Przypisz subtask do bota z tego zespołu.');
      }
      if (dependencyIds.length) {
        const siblings = await tx.projectTask.count({
          where: { id: { in: dependencyIds }, userId, projectId: parent.projectId, parentTaskId: parent.id },
        });
        if (siblings !== dependencyIds.length) {
          throw new ApiError(400, 'SUBTASK_DEPENDENCY_INVALID', 'Zależności subtasku muszą wskazywać inne subtaski tego samego zadania.');
        }
      }
      const last = await tx.projectTask.findFirst({
        where: { parentTaskId: parent.id },
        orderBy: { subtaskNumber: 'desc' },
        select: { subtaskNumber: true },
      });
      const created = await tx.projectTask.create({
        data: {
          ...subtaskInput,
          userId,
          projectId: parent.projectId,
          teamId: parent.teamId,
          milestoneId: parent.milestoneId,
          parentTaskId: parent.id,
          subtaskNumber: (last?.subtaskNumber ?? 0) + 1,
        },
      });
      if (dependencyIds.length) {
        await setProjectTaskDependencies(tx, {
          userId, projectId: parent.projectId, taskId: created.id, dependencyIds,
        });
      }
      await tx.projectTask.update({
        where: { id: parent.id },
        data: { updatedAt: new Date(Math.max(Date.now(), parent.updatedAt.getTime() + 1)) },
      });
      if (parent.teamId) {
        const team = await tx.team.findUniqueOrThrow({ where: { id: parent.teamId } });
        await tx.team.update({
          where: { id: parent.teamId },
          data: { updatedAt: new Date(Math.max(Date.now(), team.updatedAt.getTime() + 1)) },
        });
      }
      await tx.auditEvent.create({
        data: {
          userId, action: 'SUBTASK_CREATED', targetType: 'ProjectTask',
          targetId: created.id, details: { parentTaskId: parent.id, subtaskNumber: created.subtaskNumber },
        },
      });
      return created;
    });
    return reply.status(201).send({ subtask });
  });

  app.delete('/api/workspace/tasks/:id/subtasks/:subtaskId', async (request, reply) => {
    const userId = await authenticate(request, true);
    const { id, subtaskId } = parseRequest(z.object({
      id: z.string().cuid(),
      subtaskId: z.string().cuid(),
    }).strict(), request.params);
    await prisma.$transaction(async tx => {
      const initial = await tx.projectTask.findFirst({
        where: { id: subtaskId, parentTaskId: id, userId },
        select: { id: true, parentTaskId: true, teamId: true },
      });
      if (!initial?.parentTaskId) throw new ApiError(404, 'SUBTASK_NOT_FOUND', 'Nie znaleziono subtasku.');
      if (initial.teamId) await lockTeam(tx, initial.teamId, userId);
      await tx.$queryRaw`SELECT "id" FROM "ProjectTask" WHERE "id" = ${id} AND "userId" = ${userId} FOR UPDATE`;
      await tx.$queryRaw`SELECT "id" FROM "ProjectTask" WHERE "id" = ${subtaskId} AND "parentTaskId" = ${id} AND "userId" = ${userId} FOR UPDATE`;
      const subtask = await tx.projectTask.findFirst({
        where: { id: subtaskId, parentTaskId: id, userId },
      });
      if (!subtask) throw new ApiError(404, 'SUBTASK_NOT_FOUND', 'Nie znaleziono subtasku.');
      await assertTeamNotCoordinated(tx, subtask.teamId);
      await assertTaskMilestoneMutable(tx, subtask);
      if (subtask.status !== 'TODO' || subtask.githubStageId ||
          await tx.taskRun.count({ where: { taskId: subtask.id } })) {
        throw new ApiError(409, 'SUBTASK_HISTORY_PROTECTED', 'Nie można usunąć subtasku, który rozpoczął wykonanie lub ma historię.');
      }
      if (await tx.taskDependency.count({ where: { dependsOnTaskId: subtask.id } })) {
        throw new ApiError(409, 'SUBTASK_HAS_DEPENDENTS', 'Najpierw zmień zależności innych subtasków.');
      }
      await tx.taskDependency.deleteMany({ where: { taskId: subtask.id } });
      await tx.projectTask.delete({ where: { id: subtask.id } });
      await refreshParentTaskStatus(tx, id);
      const parent = await tx.projectTask.findUniqueOrThrow({ where: { id } });
      await tx.projectTask.update({
        where: { id },
        data: { updatedAt: new Date(Math.max(Date.now(), parent.updatedAt.getTime() + 1)) },
      });
      if (subtask.teamId) {
        const team = await tx.team.findUniqueOrThrow({ where: { id: subtask.teamId } });
        await tx.team.update({
          where: { id: subtask.teamId },
          data: { updatedAt: new Date(Math.max(Date.now(), team.updatedAt.getTime() + 1)) },
        });
      }
      await tx.auditEvent.create({
        data: { userId, action: 'SUBTASK_DELETED', targetType: 'ProjectTask', targetId: subtask.id },
      });
    });
    return reply.status(204).send();
  });

  app.patch('/api/workspace/tasks/:id', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    const input = parseRequest(taskEditSchema, request.body);
    const { dependencyIds, ...taskUpdates } = input;
    await prisma.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT "id" FROM "ProjectTask" WHERE "id" = ${id} AND "userId" = ${userId} FOR UPDATE`;
      const task = await tx.projectTask.findFirst({ where: { id, userId } });
      if (!task) throw new ApiError(404, 'TASK_NOT_FOUND', 'Nie znaleziono zadania.');
      if (task.isStart) throw new ApiError(409, 'TASK_START_PROTECTED', 'Węzeł Start jest wymaganym początkiem grafu i nie można go edytować.');
      if (task.parentTaskId && input.milestoneId !== undefined) {
        throw new ApiError(409, 'SUBTASK_MILESTONE_INHERITED', 'Subtask dziedziczy etap po zadaniu nadrzędnym.');
      }
      await assertTeamNotCoordinated(tx, task.teamId);
      await assertTaskMilestoneMutable(tx, task);
      if (input.milestoneId === null && task.milestoneId) {
        throw new ApiError(409, 'TASK_MILESTONE_INVALID', 'Przenieś zadanie do istniejącego etapu zamiast odłączać je od Road Map.');
      }
      if (task.githubStageId) {
        throw new ApiError(409, 'TASK_HAS_AGENT_STAGE', 'Zadanie ma zapisany etap GitHub. Zachowaj jego treść i przypisanie; kolejne zmiany dodaj jako nowe zadanie.');
      }
      if (input.botId !== undefined && task.status !== 'TODO' && input.botId !== task.botId) {
        throw new ApiError(409, 'TASK_ASSIGNMENT_LOCKED', 'Nie zmieniaj wykonawcy rozpoczętego zadania.');
      }
      if (task.teamId) await lockTeam(tx, task.teamId, userId);
      if (input.milestoneId) {
        const team = task.teamId ? await tx.team.findUnique({ where: { id: task.teamId } }) : null;
        if (!team || !roadmapSchema.parse(team.roadmap).some(step => step.id === input.milestoneId && step.status !== 'APPROVED')) {
          throw new ApiError(409, 'TASK_MILESTONE_INVALID', 'Wybierz niezatwierdzony etap Road Map tego zespołu.');
        }
      }
      if (input.botId) {
        const membership = task.teamId && await tx.teamBot.findFirst({
          where: { teamId: task.teamId, botId: input.botId, bot: { userId } },
        });
        if (!membership) throw new ApiError(400, 'BOT_NOT_IN_TEAM', 'Przypisz zadanie botowi z tego zespołu.');
      }
      if (input.inputs !== undefined || input.outputs !== undefined) {
        const [incoming, outgoing] = await Promise.all([
          tx.taskDependency.findMany({
            where: { taskId: id },
            select: { inputPort: true },
          }),
          tx.taskDependency.findMany({
            where: { dependsOnTaskId: id },
            select: { outputPort: true },
          }),
        ]);
        if (
          incoming.some((edge) => !(input.inputs ?? task.inputs).includes(edge.inputPort)) ||
          outgoing.some((edge) => !(input.outputs ?? task.outputs).includes(edge.outputPort))
        ) {
          throw new ApiError(409, 'TASK_PORT_IN_USE', 'Nie można usunąć portu używanego przez połączenie. Zmień połączenie przed edycją portu.');
        }
      }
      await tx.projectTask.update({ where: { id }, data: taskUpdates });
      if (input.milestoneId !== undefined && task.parentTaskId === null) {
        await tx.projectTask.updateMany({
          where: { parentTaskId: task.id },
          data: { milestoneId: input.milestoneId },
        });
      }
      if (dependencyIds !== undefined) {
        if (task.parentTaskId) {
          const siblings = await tx.projectTask.count({
            where: {
              id: { in: dependencyIds },
              userId,
              projectId: task.projectId,
              parentTaskId: task.parentTaskId,
            },
          });
          if (siblings !== dependencyIds.length) {
            throw new ApiError(400, 'SUBTASK_DEPENDENCY_INVALID', 'Zależności subtasku muszą wskazywać inne subtaski tego samego zadania.');
          }
        }
        await setProjectTaskDependencies(tx, {
          userId, projectId: task.projectId, taskId: id, dependencyIds,
        });
      }
      if (task.teamId && input.milestoneId !== undefined) await assertRoadmapTaskDependencies(tx, task.teamId);
      await tx.auditEvent.create({
        data: { userId, action: 'TASK_UPDATED', targetType: 'ProjectTask', targetId: id },
      });
    });
    return { ok: true };
  });

  app.delete('/api/workspace/tasks/:id', async (request, reply) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    await prisma.$transaction(async (tx) => {
      const rows = await tx.$queryRaw<{ id: string }[]>`
        SELECT "id" FROM "ProjectTask" WHERE "id" = ${id} AND "userId" = ${userId} FOR UPDATE
      `;
      if (rows.length !== 1) throw new ApiError(404, 'TASK_NOT_FOUND', 'Nie znaleziono zadania.');
      const task = await tx.projectTask.findUniqueOrThrow({ where: { id } });
      if (task.isStart) throw new ApiError(409, 'TASK_START_PROTECTED', 'Węzeł Start jest wymaganym początkiem grafu i nie można go usunąć.');
      if (task.parentTaskId) throw new ApiError(409, 'SUBTASK_ROUTE_REQUIRED', 'Usuń subtask przez trasę jego zadania nadrzędnego.');
      if (await tx.projectTask.count({ where: { parentTaskId: task.id } })) {
        throw new ApiError(409, 'TASK_HAS_SUBTASKS', 'Najpierw usuń subtaski bez historii wykonania.');
      }
      await assertTeamNotCoordinated(tx, task.teamId);
      await assertTaskMilestoneMutable(tx, task);
      if (task.githubStageId) throw new ApiError(409, 'TASK_HAS_AGENT_STAGE', 'Zachowaj historię zadania powiązanego z etapem SDK.');
      const dependents = await tx.taskDependency.count({ where: { dependsOnTaskId: id } });
      if (dependents) throw new ApiError(409, 'TASK_HAS_DEPENDENTS', 'Inne zadania zależą od tego zadania. Najpierw zmień ich zależności.');
      await tx.taskDependency.deleteMany({ where: { taskId: id } });
      await tx.projectTask.delete({ where: { id } });
      await tx.auditEvent.create({
        data: { userId, action: 'TASK_DELETED', targetType: 'ProjectTask', targetId: id },
      });
    });
    return reply.status(204).send();
  });

  app.get('/api/workspace/tasks/:id/agent-stage', async (request) => {
    const userId = await authenticate(request, false);
    const { id } = parseRequest(idSchema, request.params);
    const task = await prisma.projectTask.findFirst({ where: { id, userId }, include: { githubStage: true } });
    if (!task) throw new ApiError(404, 'TASK_NOT_FOUND', 'Nie znaleziono zadania.');
    return { stage: task.githubStage ? { id: task.githubStage.id, status: task.githubStage.status } : null, execution: 'COPILOT_SDK' };
  });

  app.post('/api/workspace/tasks/:id/agent-stage', async (request) => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(idSchema, request.params);
    const stage = await prisma.$transaction(async tx => {
      await tx.$queryRaw`SELECT "id" FROM "ProjectTask" WHERE "id" = ${id} AND "userId" = ${userId} FOR UPDATE`;
      const task = await tx.projectTask.findFirst({
        where: { id, userId },
        include: { githubStage: true, project: true },
      });
      if (!task) throw new ApiError(404, 'TASK_NOT_FOUND', 'Nie znaleziono zadania.');
      if (task.githubStage) return task.githubStage;
      await assertTeamNotCoordinated(tx, task.teamId);
      await assertTaskMilestoneMutable(tx, task);
      if (!task.botId) throw new ApiError(409, 'TASK_BOT_REQUIRED', 'Przypisz zadanie botowi.');
      if (task.status === 'COMPLETED') throw new ApiError(409, 'TASK_ALREADY_COMPLETED', 'To zadanie jest już ukończone.');
      await tx.$queryRaw`SELECT "id" FROM "Bot" WHERE "id" = ${task.botId} AND "userId" = ${userId} FOR UPDATE`;
      const bot = await tx.bot.findFirst({ where: { id: task.botId, userId } });
      if (!bot || bot.repository !== task.project.repository) {
        throw new ApiError(409, 'TASK_REPOSITORY_MISMATCH', 'Bot musi należeć do repozytorium projektu.');
      }
      const latest = await tx.stage.findFirst({ where: { botId: bot.id }, orderBy: { number: 'desc' } });
      const created = await tx.stage.create({ data: {
        botId: bot.id, number: (latest?.number ?? 0) + 1, title: task.title,
        description: [
          task.description, `Projekt: ${task.project.name}`, task.project.brief, task.project.repositoryContext,
          'Pracuj zdalnie w repozytorium GitHub. Przygotuj zmiany i PR; nie scalaj ani nie wdrażaj bez zgody właściciela.',
        ].filter(Boolean).join('\n\n'),
        acceptanceCriteria: ['Zaimplementuj opis zadania.', 'Uruchom odpowiednie testy i zapisz rzeczywiste wyniki w PR.', 'Pozostaw PR do ręcznego przeglądu właściciela.'],
      } });
      await tx.projectTask.update({ where: { id }, data: { githubStageId: created.id } });
      await tx.auditEvent.create({ data: {
        userId, botId: bot.id, stageId: created.id, action: 'GITHUB_AGENT_STAGE_PREPARED',
        targetType: 'ProjectTask', targetId: id,
      } });
      return created;
    });
    return { stage: { id: stage.id, status: stage.status }, execution: 'COPILOT_SDK' };
  });
}
