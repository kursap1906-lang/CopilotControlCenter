import { z } from 'zod';
import { ApiError } from '../http/errors.ts';
import type { Prisma } from '../generated/prisma/client.ts';

export async function assertTeamNotCoordinated(tx: Prisma.TransactionClient, teamId: string | null | undefined) {
  if (teamId && await tx.teamExecution.count({ where: { teamId, state: { notIn: ['STOPPED', 'RELEASED'] } } })) {
    throw new ApiError(409, 'TASK_CONTROLLED_BY_TEAM', 'Plan i status zadania prowadzi lider. Zatrzymaj koordynację przed ręczną zmianą zadań.');
  }
}

export const shaSchema = z.string().regex(/^[a-f0-9]{40}$/);
export const previewWorkflow = '.github/workflows/ccc-preview.yml';
export const previewEnvironment = 'ccc-preview';
export const taskFileScopePattern = /^(?:[^./\\*?\u0000][^/\\*?\u0000]*|\.[^./\\*?\u0000][^/\\*?\u0000]*|\.\.[^/\\*?\u0000]+)(?:\/(?:[^./\\*?\u0000][^/\\*?\u0000]*|\.[^./\\*?\u0000][^/\\*?\u0000]*|\.\.[^/\\*?\u0000]+))*$/;
export const taskFileScopesSchema = z.array(z.string().trim().min(1).max(500).regex(taskFileScopePattern,
  'Podaj względną ścieżkę pliku lub katalogu bez globów i ..')).max(30).default([]);
export const roadmapSchema = z.array(z.object({
  id: z.string().regex(/^[a-z][a-z0-9-]{0,49}$/),
  title: z.string().trim().min(1).max(200),
  description: z.string().max(10000).default(''),
  dueDate: z.string().date().nullable().default(null),
  fields: z.record(z.string().min(1).max(80), z.string().max(2000)).refine(value => Object.keys(value).length <= 20).default({}),
  dependsOn: z.array(z.string().regex(/^[a-z][a-z0-9-]{0,49}$/)).max(100).default([]),
  position: z.object({ x: z.number().finite().min(0).max(10000), y: z.number().finite().min(0).max(10000) }).nullable().default(null),
  status: z.enum(['PLANNED', 'APPROVED']).default('PLANNED'),
})).max(200).superRefine((items, context) => {
  const byId = new Map(items.map(item => [item.id, item]));
  const visiting = new Set<string>();
  const visited = new Set<string>();
  const visit = (id: string): boolean => {
    if (visiting.has(id)) return false;
    if (visited.has(id)) return true;
    visiting.add(id);
    for (const dependency of byId.get(id)!.dependsOn) {
      if (!byId.has(dependency) || !visit(dependency)) return false;
    }
    visiting.delete(id); visited.add(id);
    return true;
  };
  if (byId.size !== items.length || items.some(item =>
    new Set(item.dependsOn).size !== item.dependsOn.length || !visit(item.id))) {
    context.addIssue({ code: 'custom', message: 'Etapy wymagają unikalnych ID i istniejących zależności bez cykli.' });
  }
});

export const sourceCanvasCommentsSchema = z.array(z.object({
  id: z.string().regex(/^comment-[a-z0-9-]{1,70}$/),
  text: z.string().trim().min(1).max(500),
  color: z.string().regex(/^#[0-9A-Fa-f]{6}$/),
  x: z.number().finite().min(0).max(10000),
  y: z.number().finite().min(0).max(10000),
  width: z.number().finite().min(100).max(10000),
  height: z.number().finite().min(100).max(10000),
}).strict()).max(200).superRefine((comments, context) => {
  if (new Set(comments.map(comment => comment.id)).size !== comments.length) {
    context.addIssue({ code: 'custom', message: 'Komentarze muszą mieć unikalne identyfikatory.' });
  }
});

export const sourceTaskGraphSchema = z.object({
  version: z.iso.datetime(),
  positions: z.array(z.object({
    taskId: z.string().cuid(),
    x: z.number().finite().min(0).max(10000),
    y: z.number().finite().min(0).max(10000),
  }).strict()).max(1000),
  connections: z.array(z.object({
    sourceTaskId: z.string().cuid(),
    sourcePort: z.string().trim().min(1).max(100),
    targetTaskId: z.string().cuid(),
    targetPort: z.string().trim().min(1).max(100),
  }).strict()).max(5000),
  comments: sourceCanvasCommentsSchema.optional(),
}).strict();

export function validateSourceTaskGraph(
  tasks: {
    id: string;
    isStart: boolean;
    inputs: string[];
    outputs: string[];
  }[],
  connections: z.infer<typeof sourceTaskGraphSchema>['connections'],
) {
  const byId = new Map(tasks.map((task) => [task.id, task]));
  const starts = tasks.filter((task) => task.isStart);
  if (!starts.length) {
    throw new ApiError(409, 'TASK_GRAPH_START_REQUIRED', 'Graf musi zawierać co najmniej jeden węzeł Start.');
  }
  const adjacency = new Map<string, string[]>();
  const pairs = new Set<string>();
  for (const connection of connections) {
    const source = byId.get(connection.sourceTaskId);
    const target = byId.get(connection.targetTaskId);
    const pair = `${connection.sourceTaskId}:${connection.targetTaskId}`;
    if (
      !source ||
      !target ||
      source.id === target.id ||
      target.isStart ||
      !source.outputs.includes(connection.sourcePort) ||
      !target.inputs.includes(connection.targetPort) ||
      pairs.has(pair)
    ) {
      throw new ApiError(400, 'TASK_GRAPH_CONNECTION_INVALID', 'Połączenie wskazuje nieprawidłowy task lub port.');
    }
    pairs.add(pair);
    adjacency.set(source.id, [...(adjacency.get(source.id) ?? []), target.id]);
  }
  const visiting = new Set<string>();
  const visited = new Set<string>();
  const visit = (id: string): void => {
    if (visiting.has(id)) {
      throw new ApiError(409, 'TASK_GRAPH_CYCLE', 'Graf zadań nie może zawierać cykli.');
    }
    if (visited.has(id)) return;
    visiting.add(id);
    for (const next of adjacency.get(id) ?? []) visit(next);
    visiting.delete(id);
    visited.add(id);
  };
  for (const task of tasks) visit(task.id);

  const stageByTask = new Map<string, string>();
  for (const start of starts) {
    const pending = [start.id];
    while (pending.length) {
      const id = pending.pop()!;
      const existing = stageByTask.get(id);
      if (existing && existing !== start.id) {
        throw new ApiError(409, 'TASK_GRAPH_SHARED_STAGE', 'Task nie może należeć do kilku etapów.');
      }
      if (existing) continue;
      stageByTask.set(id, start.id);
      pending.push(...(adjacency.get(id) ?? []));
    }
  }
  if (stageByTask.size !== tasks.length) {
    throw new ApiError(409, 'TASK_GRAPH_DISCONNECTED', 'Każdy task musi być połączony z węzłem Start.');
  }
  return stageByTask;
}

export const sourceTaskGraphMilestoneId = 'task-graph';
const sourceStageNumberField = 'sourceStageNumber';
const sourceStageColorField = 'sourceStageColor';
const sourceStageDefaultColor = '#49B879';

export function sourceGraphStages(roadmap: z.infer<typeof roadmapSchema>) {
  const stages = roadmap
    .filter(step => step.id === sourceTaskGraphMilestoneId || sourceStageNumberField in step.fields)
    .map(step => {
      const rawNumber = step.fields[sourceStageNumberField];
      const number = rawNumber === undefined && step.id === sourceTaskGraphMilestoneId ? 1 : Number(rawNumber);
      const color = step.fields[sourceStageColorField] ?? sourceStageDefaultColor;
      if (!Number.isSafeInteger(number) || number < 1 || !/^#[0-9A-Fa-f]{6}$/.test(color)) {
        throw new ApiError(409, 'SOURCE_STAGE_INVALID', 'Dane etapu Source są nieprawidłowe.');
      }
      return {
        id: step.id,
        number,
        title: step.id === sourceTaskGraphMilestoneId && rawNumber === undefined ? 'Etap 1' : step.title,
        description: step.id === sourceTaskGraphMilestoneId && rawNumber === undefined ? '' : step.description,
        color,
        status: step.status,
      };
    })
    .sort((a, b) => a.number - b.number);
  if (new Set(stages.map(stage => stage.number)).size !== stages.length) {
    throw new ApiError(409, 'SOURCE_STAGE_NUMBER_DUPLICATE', 'Numery etapów Source muszą być unikalne.');
  }
  return stages;
}

export function sourceStageFields(number: number, color: string) {
  return { [sourceStageNumberField]: String(number), [sourceStageColorField]: color };
}

export function updateSourceStage(
  roadmap: z.infer<typeof roadmapSchema>,
  id: string,
  input: { title: string; description: string; number: number; color: string },
) {
  const stages = sourceGraphStages(roadmap);
  const stage = stages.find(item => item.id === id);
  if (!stage) throw new ApiError(404, 'SOURCE_STAGE_NOT_FOUND', 'Nie znaleziono etapu Source.');
  if (stage.status === 'APPROVED' && input.number !== stage.number) {
    throw new ApiError(409, 'SOURCE_STAGE_APPROVED', 'Nie można zmienić numeru zatwierdzonego etapu.');
  }
  const swapped = stages.find(item => item.number === input.number && item.id !== id);
  if (swapped?.status === 'APPROVED' || stages.some(item =>
    item.status === 'APPROVED' && ((item.number < stage.number) !== (item.number < input.number)),
  )) {
    throw new ApiError(409, 'SOURCE_STAGE_ORDER_PROTECTED', 'Nie można zmienić kolejności względem zatwierdzonego etapu.');
  }
  const updated = roadmap.map(step => {
    if (step.id === id) return {
      ...step,
      title: input.title,
      description: input.description,
      fields: { ...step.fields, ...sourceStageFields(input.number, input.color) },
    };
    if (step.id === swapped?.id) return {
      ...step,
      title: swapped.title,
      description: swapped.description,
      fields: { ...step.fields, ...sourceStageFields(stage.number, swapped.color) },
    };
    return step;
  });
  return roadmapSchema.parse(updated);
}

export function assertSourceStageExecution(
  roadmap: z.infer<typeof roadmapSchema>,
  tasks: {
    id: string;
    isStart: boolean;
    milestoneId: string | null;
    status: string;
    inputs: string[];
    outputs: string[];
    prerequisites: { dependsOnTaskId: string; outputPort: string; inputPort: string }[];
  }[],
  stageId: string,
  completed: boolean,
) {
  const stages = sourceGraphStages(roadmap);
  const stage = stages.find(item => item.id === stageId);
  if (!stage || stage.status === 'APPROVED' || stages.some(item =>
    item.number < stage.number && item.status !== 'APPROVED',
  )) {
    throw new ApiError(409, 'SOURCE_STAGE_ORDER_REQUIRED', 'Najpierw zatwierdź wszystkie wcześniejsze etapy Source.');
  }
  const starts = tasks.filter(task => task.isStart);
  if (new Set(starts.map(start => start.milestoneId)).size !== starts.length ||
      starts.some(start => !stages.some(item => item.id === start.milestoneId))) {
    throw new ApiError(409, 'SOURCE_STAGE_START_INVALID', 'Każdy węzeł Start musi należeć do innego etapu Source.');
  }
  const mapping = validateSourceTaskGraph(tasks, tasks.flatMap(task => task.prerequisites.map(edge => ({
    sourceTaskId: edge.dependsOnTaskId,
    sourcePort: edge.outputPort,
    targetTaskId: task.id,
    targetPort: edge.inputPort,
  }))));
  const startsById = new Map(starts.map(start => [start.id, start]));
  if (tasks.some(task => task.milestoneId !== startsById.get(mapping.get(task.id)!)?.milestoneId)) {
    throw new ApiError(409, 'SOURCE_STAGE_GRAPH_CHANGED', 'Przynależność tasków do etapów nie odpowiada grafowi. Zapisz poprawny graf.');
  }
  const start = starts.find(item => item.milestoneId === stageId);
  const stageTasks = tasks.filter(task => !task.isStart && task.milestoneId === stageId);
  if (!start || !stageTasks.length ||
      stageTasks.some(task => completed ? task.status !== 'COMPLETED' : !['TODO', 'COMPLETED'].includes(task.status)) ||
      (!completed && !stageTasks.some(task => task.status === 'TODO'))) {
    throw new ApiError(409, 'SOURCE_STAGE_NOT_READY', completed
      ? 'Etap wymaga co najmniej jednego ukończonego taska i nie może zawierać niedokończonych tasków.'
      : 'Etap wymaga węzła Start i co najmniej jednego oczekującego taska; rozpoczęte taski wymagają wznowienia.');
  }
}

export const sourceTaskGraphMilestone = roadmapSchema.element.parse({
  id: sourceTaskGraphMilestoneId,
  title: 'Graf zadań',
  description: 'Wewnętrzny kontener zgodności dla grafu węzłów Source.',
  dependsOn: ['application-control'],
  status: 'PLANNED',
});

export function ensureSourceTaskGraph(
  roadmap: z.infer<typeof roadmapSchema>,
) {
  const required = ensureRequiredProjectRoadmap(roadmap);
  return sourceGraphStages(required).length
    ? required
    : roadmapSchema.parse([...required, sourceTaskGraphMilestone]);
}

export const requiredProjectRoadmap = roadmapSchema.parse([
  {
    id: 'repository-analysis',
    title: 'Audyt repozytorium',
    description:
      'Przeanalizuj strukturę, technologie, istniejące funkcje, testy, ryzyka i sposób uruchamiania repozytorium. Zapisz ustalenia przed zmianami.',
    fields: {
      Kategoria: 'Planowanie',
      Priorytet: 'Pilny',
      Odbiorca: 'Cały zespół',
      'Kryteria akceptacji': 'Audyt zapisany przed rozpoczęciem zmian',
    },
  },
  {
    id: 'application-control',
    title: 'Dodanie systemu kontroli aplikacji',
    description:
      'Zintegruj autorski system kontroli aplikacji z projektem. Najpierw sprawdź istniejącą implementację, a następnie zaplanuj konfigurację, integrację, testy i bezpieczne wdrożenie.',
    fields: {
      Kategoria: 'Programowanie',
      Priorytet: 'Pilny',
      Odbiorca: 'Cały zespół',
      'Kryteria akceptacji':
        'Integracja, testy i instrukcja działania zweryfikowane',
    },
    dependsOn: ['repository-analysis'],
  },
]);

export function ensureRequiredProjectRoadmap(
  roadmap: z.infer<typeof roadmapSchema>,
) {
  const requiredIds = new Set(requiredProjectRoadmap.map((step) => step.id));
  return roadmapSchema.parse([
    ...requiredProjectRoadmap.map((required) => {
      const current = roadmap.find((step) => step.id === required.id);
      return {
        ...required,
        ...(current
          ? {
              status: current.status,
              position: current.position,
            }
          : {}),
      };
    }),
    ...roadmap.filter((step) => !requiredIds.has(step.id)),
  ]);
}

export async function lockActiveTeam(tx: Prisma.TransactionClient, teamId: string): Promise<void> {
  const rows = await tx.$queryRaw<{ id: string }[]>`
    SELECT "id" FROM "Team" WHERE "id" = ${teamId} AND "deletedAt" IS NULL FOR UPDATE
  `;
  if (rows.length !== 1) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono zespołu.');
}

export async function clearTeamRoadmap(
  tx: Prisma.TransactionClient, userId: string, teamId: string, version: string,
) {
  await tx.$queryRaw`SELECT "id" FROM "Team" WHERE "id" = ${teamId} AND "userId" = ${userId} AND "deletedAt" IS NULL FOR UPDATE`;
  const team = await tx.team.findFirst({ where: { id: teamId, userId, deletedAt: null } });
  if (!team) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono zespołu.');
  if (team.updatedAt.toISOString() !== version) {
    throw new ApiError(409, 'ROADMAP_CHANGED', 'Road Map zmieniła się. Wczytaj aktualny plan przed czyszczeniem.');
  }
  const roadmap = roadmapSchema.parse(team.roadmap);
  if (
    team.projectId &&
    roadmap.some(step => requiredProjectRoadmap.some(required => required.id === step.id))
  ) {
    throw new ApiError(
      409,
      'ROADMAP_REQUIRED_STAGES',
      'Road Map projektu zawiera obowiązkowe etapy audytu repozytorium i systemu kontroli aplikacji.',
    );
  }
  await assertTeamNotCoordinated(tx, teamId);
  if (await tx.aiAnalysis.count({ where: { teamId, status: { in: ['QUEUED', 'RUNNING'] } } })) {
    throw new ApiError(409, 'AI_ANALYSIS_ACTIVE', 'Poczekaj na zakończenie aktualnej analizy przed wyczyszczeniem Road Map.');
  }
  await tx.$queryRaw`SELECT "id" FROM "ProjectTask" WHERE "teamId" = ${teamId} AND "userId" = ${userId} ORDER BY "id" FOR UPDATE`;
  if (await tx.taskRun.count({ where: { task: { teamId }, status: { in: ['QUEUED', 'RUNNING'] } } })) {
    throw new ApiError(409, 'ROADMAP_ACTIVE', 'Zatrzymaj wykonywanie tasków przed wyczyszczeniem Road Map.');
  }
  const tasks = await tx.projectTask.findMany({
    where: { teamId, userId },
    include: { runs: { select: { id: true }, take: 1 }, prerequisites: { select: { dependsOnTaskId: true } } },
  });
  const executions = await tx.teamExecution.findMany({ where: { teamId }, select: { data: true } });
  const historicalTaskIds = new Set(executions.flatMap(run => executionDataSchema.parse(run.data).items.map(item => item.taskId)));
  const deletable = new Set(tasks.filter(task =>
    task.status === 'TODO' && !task.githubStageId && !task.runs.length && !historicalTaskIds.has(task.id),
  ).map(task => task.id));
  const edges = await tx.taskDependency.findMany({
    where: { dependsOnTaskId: { in: [...deletable] } }, select: { taskId: true, dependsOnTaskId: true },
  });
  // Retain prerequisites needed by history or another team's tasks, including transitive dependencies.
  let changed: boolean;
  do {
    changed = false;
    for (const edge of edges) {
      if (!deletable.has(edge.taskId) && deletable.delete(edge.dependsOnTaskId)) changed = true;
    }
  } while (changed);
  const deletedIds = [...deletable];
  await tx.taskDependency.deleteMany({ where: { taskId: { in: deletedIds } } });
  await tx.projectTask.deleteMany({ where: { id: { in: deletedIds }, teamId, userId } });
  await tx.projectTask.updateMany({
    where: { teamId, userId, milestoneId: { not: null } }, data: { milestoneId: null },
  });
  const saved = await tx.team.update({ where: { id: teamId }, data: {
    roadmap: [], updatedAt: new Date(Math.max(Date.now(), team.updatedAt.getTime() + 1)),
  } });
  await tx.auditEvent.create({ data: {
    userId, action: 'ROADMAP_CLEARED', targetType: 'Team', targetId: teamId,
    details: {
      previousRoadmap: team.roadmap,
      deletedTasks: tasks.filter(task => deletable.has(task.id)).map(({ runs: _runs, createdAt, updatedAt, ...task }) => ({
        ...task, createdAt: createdAt.toISOString(), updatedAt: updatedAt.toISOString(),
      })),
      preservedTaskIds: tasks.filter(task => !deletable.has(task.id)).map(task => task.id),
    },
  } });
  return { deletedTasks: deletedIds.length, preservedTasks: tasks.length - deletedIds.length, version: saved.updatedAt.toISOString() };
}

export function orderRoadmapTasks<T extends {
  id: string; milestoneId: string | null; prerequisites: { dependsOnTaskId: string }[];
}>(tasks: T[], roadmap: z.infer<typeof roadmapSchema>): T[] {
  const rank = new Map(roadmap.map((step, index) => [step.id, index]));
  const byId = new Map(tasks.map(task => [task.id, task]));
  const ordered: T[] = [];
  const visiting = new Set<string>();
  const visited = new Set<string>();
  const visit = (task: T) => {
    if (visited.has(task.id)) return;
    if (visiting.has(task.id)) throw new ApiError(409, 'TASK_DEPENDENCY_CYCLE', 'Zadania zawierają cykl zależności. Popraw zależności przed wyświetleniem kolejności.');
    visiting.add(task.id);
    for (const edge of task.prerequisites) {
      const dependency = byId.get(edge.dependsOnTaskId);
      if (dependency) visit(dependency);
    }
    visiting.delete(task.id);
    visited.add(task.id);
    ordered.push(task);
  };
  for (const task of [...tasks].sort((a, b) =>
    (rank.get(a.milestoneId ?? '') ?? roadmap.length) - (rank.get(b.milestoneId ?? '') ?? roadmap.length))) visit(task);
  return ordered;
}

export async function assertTaskMilestoneMutable(
  tx: Prisma.TransactionClient, task: { teamId: string | null; milestoneId: string | null },
) {
  if (!task.teamId || !task.milestoneId) return;
  await tx.$queryRaw`SELECT "id" FROM "Team" WHERE "id" = ${task.teamId} AND "deletedAt" IS NULL FOR UPDATE`;
  const team = await tx.team.findFirst({ where: { id: task.teamId, deletedAt: null } });
  if (!team) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono zespołu.');
  const milestone = roadmapSchema.parse(team.roadmap).find(step => step.id === task.milestoneId);
  if (!milestone || milestone.status === 'APPROVED') {
    throw new ApiError(409, 'TASK_MILESTONE_PROTECTED', 'Nie można zmieniać zadań zatwierdzonego lub usuniętego etapu. Dodaj poprawki w nowym etapie.');
  }
}

export async function setProjectTaskDependencies(
  tx: Prisma.TransactionClient,
  input: { userId: string; projectId: string; taskId: string; dependencyIds: string[] },
) {
  const dependencies = input.dependencyIds.length
    ? await tx.projectTask.findMany({
        where: {
          id: { in: input.dependencyIds },
          projectId: input.projectId,
          userId: input.userId,
        },
        select: { id: true, outputs: true, isStart: true },
      })
    : [];
  if (dependencies.length !== input.dependencyIds.length ||
      input.dependencyIds.includes(input.taskId)) {
    throw new ApiError(400, 'TASK_DEPENDENCY_INVALID', 'Zależności muszą wskazywać inne zadania z tego samego projektu.');
  }

  const edges = await tx.taskDependency.findMany({
    where: { task: { projectId: input.projectId, userId: input.userId } },
    select: { taskId: true, dependsOnTaskId: true },
  });
  const adjacency = new Map<string, string[]>();
  for (const edge of edges) {
    if (edge.taskId === input.taskId) continue;
    adjacency.set(edge.taskId, [...(adjacency.get(edge.taskId) ?? []), edge.dependsOnTaskId]);
  }
  const reachesTask = (startId: string): boolean => {
    const visited = new Set<string>();
    const pending = [startId];
    while (pending.length) {
      const current = pending.pop()!;
      if (current === input.taskId) return true;
      if (visited.has(current)) continue;
      visited.add(current);
      pending.push(...(adjacency.get(current) ?? []));
    }
    return false;
  };
  if (input.dependencyIds.some(reachesTask)) {
    throw new ApiError(409, 'TASK_DEPENDENCY_CYCLE', 'Ta zależność utworzyłaby cykl w grafie zadań.');
  }

  const task = await tx.projectTask.findFirst({
    where: { id: input.taskId, projectId: input.projectId, userId: input.userId },
    select: { inputs: true },
  });
  if (!task) {
    throw new ApiError(404, 'TASK_NOT_FOUND', 'Nie znaleziono zadania.');
  }
  const outputPort = (outputs: string[], isStart: boolean) =>
    outputs[0] ?? (isStart ? 'Start' : 'Wyjście');
  const inputPort = task.inputs[0] ?? 'Wejście';
  await tx.taskDependency.deleteMany({ where: { taskId: input.taskId } });
  if (input.dependencyIds.length) {
    await tx.taskDependency.createMany({
      data: dependencies.map((dependency) => ({
        taskId: input.taskId,
        dependsOnTaskId: dependency.id,
        outputPort: outputPort(dependency.outputs, dependency.isStart),
        inputPort,
      })),
    });
  }
}

export async function assertRoadmapTaskDependencies(
  tx: Prisma.TransactionClient, teamId: string,
  roadmap?: z.infer<typeof roadmapSchema>,
) {
  const team = await tx.team.findFirst({ where: { id: teamId, deletedAt: null } });
  if (!team) throw new ApiError(404, 'TEAM_NOT_FOUND', 'Nie znaleziono zespołu.');
  const steps = roadmap ?? roadmapSchema.parse(team.roadmap);
  const byId = new Map(steps.map(step => [step.id, step]));
  const ancestors = (id: string, visited = new Set<string>()): Set<string> => {
    for (const dependency of byId.get(id)?.dependsOn ?? []) {
      if (!visited.has(dependency)) {
        visited.add(dependency);
        ancestors(dependency, visited);
      }
    }
    return visited;
  };
  const edges = await tx.taskDependency.findMany({
    where: { task: { teamId }, dependsOn: { teamId } },
    select: { task: { select: { milestoneId: true } }, dependsOn: { select: { milestoneId: true } } },
  });
  if (edges.some(edge => edge.task.milestoneId && edge.dependsOn.milestoneId &&
    edge.task.milestoneId !== edge.dependsOn.milestoneId &&
    !ancestors(edge.task.milestoneId).has(edge.dependsOn.milestoneId))) {
    throw new ApiError(409, 'ROADMAP_TASK_DEPENDENCY_INVALID', 'Zadania zależą od innego etapu. Zachowaj tę zależność etapów na Road Map lub najpierw zmień zależności zadań.');
  }
}
export const planTaskSchema = z.object({
  key: z.string().regex(/^[a-z][a-z0-9-]{0,49}$/),
  botId: z.string().min(1), title: z.string().trim().min(1).max(200),
  description: z.string().trim().min(50).max(5000),
  dependsOn: z.array(z.string()).max(100),
  approval: z.enum(['leader', 'owner']),
}).strict();
const leaderPlanTaskSchema = planTaskSchema.extend({
  parentKey: z.string().regex(/^[a-z][a-z0-9-]{0,49}$/).optional(),
}).strict();
export const leaderPlanSchema = z.object({
  requestId: z.uuid(),
  summary: z.string().min(1).max(5000),
  tasks: z.array(leaderPlanTaskSchema).min(1).max(100),
}).strict().superRefine((plan, context) => {
  const seen = new Set<string>();
  for (const [index, task] of plan.tasks.entries()) {
    if (seen.has(task.key) || new Set(task.dependsOn).size !== task.dependsOn.length ||
      task.dependsOn.some(key => !seen.has(key)) ||
      (task.parentKey !== undefined && !seen.has(task.parentKey))) {
      context.addIssue({ code: 'custom', path: ['tasks', index], message: 'Unique keys, earlier dependencies and an earlier parent are required.' });
    }
    seen.add(task.key);
  }
  const groupedKeys = new Set(plan.tasks.flatMap(task => task.parentKey ? [task.parentKey] : []));
  for (const [index, task] of plan.tasks.entries()) {
    if ((task.parentKey !== undefined && groupedKeys.has(task.key)) ||
      task.dependsOn.some(key => groupedKeys.has(key))) {
      context.addIssue({ code: 'custom', path: ['tasks', index], message: 'Plans support one parent level; only executable tasks can be dependencies.' });
    }
  }
});
export function leaderPlanExecutionTasks(
  plan: z.infer<typeof leaderPlanSchema>,
) {
  const groupedKeys = new Set(
    plan.tasks.flatMap(task => task.parentKey ? [task.parentKey] : []),
  );
  const tasksByKey = new Map(plan.tasks.map(task => [task.key, task]));
  return plan.tasks.flatMap(task => {
    if (groupedKeys.has(task.key)) return [];
    const { parentKey, ...executionTask } = task;
    const parent = parentKey ? tasksByKey.get(parentKey) : undefined;
    return [{
      ...executionTask,
      dependsOn: [...new Set([...(parent?.dependsOn ?? []), ...task.dependsOn])],
      approval: parent?.approval === 'owner' ? 'owner' as const : task.approval,
    }];
  });
}
export function ownerRevisionPlanSchema(botIds: string[], maximumTasks = 20) {
  return z.object({
    summary: z.string().trim().min(20).max(4000),
    action: z.enum(['plan', 'owner']),
    tasks: z.array(planTaskSchema.omit({ approval: true }).extend({
      key: z.string().regex(/^[a-z][a-z0-9-]{0,29}$/),
      botId: z.enum(botIds),
      priority: z.enum(['LOW', 'NORMAL', 'HIGH', 'URGENT']),
      estimatedMinutes: z.number().int().min(1).max(10080),
      fileScopes: taskFileScopesSchema,
      acceptanceCriteria: z.array(z.string().trim().min(10).max(500)).min(2).max(10),
    }).strict()).max(maximumTasks),
  }).strict().superRefine((plan, context) => {
    const seen = new Set<string>();
    for (const [index, task] of plan.tasks.entries()) {
      if (seen.has(task.key) || new Set(task.dependsOn).size !== task.dependsOn.length ||
        task.dependsOn.some(key => !seen.has(key)) ||
        task.description.length + task.acceptanceCriteria.join('\n').length > 4500) {
        context.addIssue({ code: 'custom', path: ['tasks', index], message: 'Małe zadania wymagają unikalnych kluczy i zależności wyłącznie od wcześniejszych zadań.' });
      }
      seen.add(task.key);
    }
    if (plan.action === 'plan' ? !plan.tasks.length : plan.tasks.length !== 0) {
      context.addIssue({ code: 'custom', message: 'Plan wymaga zadań; blokada właściciela nie może uruchamiać wykonawców.' });
    }
  });
}
const itemSchema = planTaskSchema.extend({
  description: z.string().trim().max(12100),
  taskId: z.string(), state: z.enum(['PENDING', 'SUBMITTING', 'RUNNING', 'REVIEWING', 'OWNER_REVIEW', 'MERGING', 'COMPLETED']),
  branch: z.string(), taskIdExternal: z.string().optional(), reviewTaskId: z.string().optional(),
  pullNumber: z.number().int().positive().optional(), headSha: shaSchema.optional(),
  integratedSha: shaSchema.optional(),
  ownerAcceptance: z.object({
    sha: shaSchema,
    taskUpdatedAt: z.iso.datetime(),
    acceptedAt: z.iso.datetime(),
  }).strict().optional(),
  reviewDecision: z.enum(['approve', 'owner']).optional(), reviewReason: z.string().optional(),
  baseExecutionPrompt: z.string().max(30000).optional(),
  revisionInstructions: z.string().max(1500).optional(),
  reviewRequestKey: z.uuid().optional(),
  submissionMarker: z.uuid().optional(),
  submissionStartedAt: z.iso.datetime().optional(),
  reviewSubmissionMarker: z.uuid().optional(),
  reviewSubmissionStartedAt: z.iso.datetime().optional(),
  reviewAnalysisId: z.string().optional(),
  reviewBaseSha: shaSchema.optional(),
  taskUpdatedAt: z.iso.datetime().optional(),
  attemptRecordId: z.string().cuid().optional(),
  revision: z.number().int().nonnegative().default(0),
  automatedRevisions: z.number().int().min(0).max(3).optional(),
  fileScopes: taskFileScopesSchema,
  report: z.object({
    summary: z.string().min(1).max(5000),
    files: z.array(z.string().min(1).max(500)).max(300),
    tests: z.array(z.object({ command: z.string().min(1).max(500), result: z.enum(['passed', 'failed', 'not_run']), details: z.string().max(2000) })).max(30),
    handoff: z.string().max(5000),
    nextActions: z.array(z.string().max(1000)).max(20),
  }).optional(),
});
export const executionDataSchema = z.object({
  repository: z.string(), accountId: z.string(), baseBranch: z.string(), baseSha: shaSchema,
  isSource: z.boolean().optional(),
  testBranch: z.string(), leaderBotId: z.string(), leaderBranch: z.string(),
  leaderProvider: z.enum(['GITHUB', 'OPENAI']).default('GITHUB'),
  maintenance: z.object({
    incidentId: z.string().cuid(), occurrences: z.number().int().positive(), critical: z.boolean(),
    repairCount: z.number().int().min(0).max(3).default(0),
  }).optional(),
  decisionRequestKey: z.uuid().optional(),
  decisionAnalysisId: z.string().optional(),
  ownerRevision: z.object({
    requestKey: z.uuid(), reason: z.string().min(10).max(4000),
    analysisId: z.string().optional(),
  }).optional(),
  autoAdvance: z.object({
    milestoneId: z.string().min(1).max(50),
    requestKey: z.uuid(),
    status: z.enum(['PENDING', 'STARTED', 'BLOCKED']),
    executionId: z.string().optional(),
    error: z.string().max(1000).optional(),
  }).strict().optional(),
  waitingReason: z.string().optional(),
  calendarClosed: z.boolean().default(false),
  calendarTransitionCount: z.number().int().nonnegative().default(0),
  dispatchKeys: z.array(z.string()).max(20).default([]),
  parallelism: z.number().int().min(1).max(4).default(1),
  activeCursor: z.number().int().nonnegative().default(0),
  buildRepairCount: z.number().int().min(0).max(3).default(0),
  buildRepairSha: shaSchema.optional(),
  phase: z.enum(['START', 'PLANNING_SUBMITTING', 'PLANNING', 'WORK', 'PREVIEW_SUBMITTING', 'PREVIEW', 'READY', 'RELEASING', 'ERROR', 'STOPPED', 'RELEASED']),
  leaderTaskId: z.string().optional(), planSummary: z.string().optional(),
  leaderSubmissionMarker: z.uuid().optional(),
  leaderSubmissionStartedAt: z.iso.datetime().optional(),
  planRequestId: z.uuid().optional(),
  milestoneId: z.string().optional(), milestoneTitle: z.string().optional(),
  milestoneApproved: z.boolean().default(false),
  sourceStagingSha: shaSchema.optional(),
  milestonePull: z.number().int().positive().optional(),
  milestoneSha: shaSchema.optional(),
  items: z.array(itemSchema).max(100),
  preview: z.object({
    branch: z.string().optional(),
    sha: shaSchema, baseSha: shaSchema, requestedAt: z.string(), runId: z.number().optional(),
    url: z.string().optional(), buildUrl: z.string().optional(), success: z.boolean().default(false),
    verification: z.record(z.string(), z.enum(['not_reported', 'running', 'passed', 'failed'])).optional(),
  }).optional(),
  releasePull: z.number().optional(), error: z.string().optional(),
  uncertain: z.boolean().default(false),
  resumePhase: z.enum(['START', 'PLANNING', 'WORK', 'PREVIEW', 'READY']).optional(),
  events: z.array(z.object({ at: z.string(), message: z.string() })).max(200),
});
export type ExecutionData = z.infer<typeof executionDataSchema>;
export type ExecutionItem = ExecutionData['items'][number];

export function usesSourceStaging(data: Pick<ExecutionData, 'isSource' | 'testBranch'>): boolean {
  return data.testBranch === 'staging' && data.isSource !== false;
}

export function taskExecutionBranch(
  runId: string,
  taskId: string,
  attempt: number,
  milestoneId?: string,
  source = false,
): string {
  if (source && !milestoneId) throw new Error('Source task branch requires a milestone.');
  if (!/^[a-z0-9-]{1,64}$/i.test(runId) ||
    !/^[a-z0-9-]{1,64}$/i.test(taskId) ||
    (milestoneId !== undefined && !/^[a-z][a-z0-9-]{0,49}$/i.test(milestoneId)) ||
    !Number.isSafeInteger(attempt) || attempt < 1) {
    throw new Error('Task branch identifiers are invalid.');
  }
  const scope = source ? `source/stage-${milestoneId}` : 'team';
  return `ccc/${scope}/run-${runId}/task-${taskId}/attempt-${attempt}`;
}

export function executionItemDependencyKeys(
  task: {
    id: string;
    parentTaskId: string | null;
    prerequisites: { dependsOnTaskId: string }[];
    inheritedPrerequisites?: { dependsOnTaskId: string }[];
  },
  executionTasks: { id: string; parentTaskId: string | null }[],
): string[] {
  const keys = new Set<string>();
  for (const { dependsOnTaskId } of [
    ...task.prerequisites,
    ...(task.inheritedPrerequisites ?? []),
  ]) {
    const childTasks = executionTasks.filter(candidate => candidate.parentTaskId === dependsOnTaskId);
    if (childTasks.length) {
      for (const child of childTasks) keys.add(`t-${child.id}`);
    } else if (executionTasks.some(candidate => candidate.id === dependsOnTaskId)) {
      keys.add(`t-${dependsOnTaskId}`);
    }
  }
  return [...keys];
}

export function nextExecutionItem(items: ExecutionData['items']) {
  const completed = new Set(items.filter(item => item.state === 'COMPLETED').map(item => item.key));
  return items.find(item => item.state !== 'COMPLETED' &&
    item.dependsOn.every(key => completed.has(key)));
}
export function readyParallelItems(items: ExecutionData['items'], limit: number, eligibleBots?: ReadonlySet<string>) {
  const completed = new Set(items.filter(item => item.state === 'COMPLETED').map(item => item.key));
  const active = items.filter(item => ['RUNNING', 'SUBMITTING', 'REVIEWING', 'MERGING', 'OWNER_REVIEW'].includes(item.state));
  const selected: ExecutionData['items'] = [];
  const overlap = (left: string, right: string) => left === right || left.startsWith(`${right}/`) || right.startsWith(`${left}/`);
  for (const item of items) {
    if (active.length + selected.length >= limit) break;
    if (item.state !== 'PENDING' || !item.dependsOn.every(key => completed.has(key)) || eligibleBots && !eligibleBots.has(item.botId)) continue;
    const peers = [...active, ...selected];
    if (peers.some(peer => peer.botId === item.botId || !peer.fileScopes.length || !item.fileScopes.length ||
      peer.fileScopes.some(left => item.fileScopes.some(right => overlap(left, right))))) continue;
    selected.push(item);
  }
  return selected;
}

export function validateLeaderAssignments(plan: z.infer<typeof leaderPlanSchema>, botIds: string[]) {
  if (plan.tasks.some(task => !botIds.includes(task.botId))) {
    throw new ApiError(409, 'LEADER_INVALID_ASSIGNEE', 'Lider przypisał zadanie poza zespołem.');
  }
  if (!plan.tasks.some(task => /ccc-preview|kompil|build|preview/i.test(`${task.title} ${task.description}`))) {
    throw new ApiError(409, 'LEADER_BUILD_TASK_REQUIRED', 'Plan lidera musi zawierać konfigurację kompilacji, testów i działającego podglądu.');
  }
}

export function assertReleaseReady(data: ExecutionData, headSha: string, baseSha: string) {
  if (data.phase !== 'READY' || !data.preview?.success || !data.preview.url ||
    data.preview.sha !== headSha || data.preview.baseSha !== baseSha ||
    data.items.some(item => item.state !== 'COMPLETED')) {
    throw new ApiError(409, 'RELEASE_REQUIRES_CURRENT_PREVIEW', 'Najpierw ukończ zadania i zbuduj działający podgląd aktualnego SHA. Zmiana gałęzi testowej lub main wymaga ponownego zintegrowania i testu.');
  }
}

export function publicPreviewUrl(value: string) {
  const url = new URL(value);
  if (url.protocol !== 'https:' || url.username || url.password || !url.hostname.includes('.') ||
    /^(localhost|127\.|10\.|192\.168\.|169\.254\.|0\.|172\.(1[6-9]|2\d|3[01])\.)/.test(url.hostname)) {
    throw new ApiError(409, 'PREVIEW_URL_INVALID', 'Workflow nie opublikował publicznego adresu HTTPS.');
  }
  return url.toString();
}
