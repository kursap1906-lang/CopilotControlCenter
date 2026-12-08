import assert from 'node:assert/strict';
import test from 'node:test';
import type { Prisma } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import {
  setProjectTaskDependencies,
  assertSourceStageExecution,
  roadmapSchema,
  sourceGraphStages,
  sourceStageFields,
  updateSourceStage,
  validateSourceTaskGraph,
} from './team-execution-state.ts';

test('task dependency updates persist graph edges and reject missing, self, and cyclic links', async () => {
  const taskIds = new Set(['task-a', 'task-b', 'task-c']);
  const edges = [{ taskId: 'task-a', dependsOnTaskId: 'task-b' }];
  const tx = {
    projectTask: {
      findMany: async ({ where }: { where: { id: { in: string[] } } }) =>
        where.id.in.filter(id => taskIds.has(id)).map(id => ({
          id, outputs: ['out'], isStart: false,
        })),
      findFirst: async () => ({ inputs: ['in'] }),
    },
    taskDependency: {
      findMany: async () => edges.map(edge => ({ ...edge })),
      deleteMany: async ({ where }: { where: { taskId: string } }) => {
        const remaining = edges.filter(edge => edge.taskId !== where.taskId);
        edges.splice(0, edges.length, ...remaining);
        return { count: 1 };
      },
      createMany: async ({ data }: { data: typeof edges }) => {
        edges.push(...data);
        return { count: data.length };
      },
    },
  } as unknown as Prisma.TransactionClient;

  await setProjectTaskDependencies(tx, {
    userId: 'user', projectId: 'project', taskId: 'task-c', dependencyIds: ['task-a'],
  });

  assert.deepEqual(edges.at(-1), {
    taskId: 'task-c',
    dependsOnTaskId: 'task-a',
    outputPort: 'out',
    inputPort: 'in',
  });

  await assert.rejects(
    setProjectTaskDependencies(tx, {
      userId: 'user', projectId: 'project', taskId: 'task-b', dependencyIds: ['task-a'],
    }),
    error => error instanceof ApiError && error.code === 'TASK_DEPENDENCY_CYCLE',
  );
  await assert.rejects(
    setProjectTaskDependencies(tx, {
      userId: 'user', projectId: 'project', taskId: 'task-a', dependencyIds: ['missing'],
    }),
    error => error instanceof ApiError && error.code === 'TASK_DEPENDENCY_INVALID',
  );
  await assert.rejects(
    setProjectTaskDependencies(tx, {
      userId: 'user', projectId: 'project', taskId: 'task-a', dependencyIds: ['task-a'],
    }),
    error => error instanceof ApiError && error.code === 'TASK_DEPENDENCY_INVALID',
  );
});

test('Source stage numbers swap without changing the order of approved stages', () => {
  const roadmap = roadmapSchema.parse([
    { id: 'task-graph', title: 'Graf zadań' },
    { id: 'second', title: 'Drugi', fields: sourceStageFields(2, '#123456') },
    { id: 'third', title: 'Trzeci', fields: sourceStageFields(3, '#ABCDEF') },
  ]);
  assert.deepEqual(sourceGraphStages(roadmap).map(s => [s.number, s.title]), [
    [1, 'Etap 1'], [2, 'Drugi'], [3, 'Trzeci'],
  ]);
  const edited = updateSourceStage(roadmap, 'second', {
    number: 3, title: 'Nowy', description: 'Opis', color: '#112233',
  });
  assert.deepEqual(sourceGraphStages(edited).map(s => [s.number, s.title]), [
    [1, 'Etap 1'], [2, 'Trzeci'], [3, 'Nowy'],
  ]);
  const approved = roadmapSchema.parse(roadmap.map(step =>
    step.id === 'second' ? { ...step, status: 'APPROVED' } : step,
  ));
  assert.throws(
    () => updateSourceStage(approved, 'task-graph', {
      number: 4, title: 'Pierwszy', description: '', color: '#112233',
    }),
    error => error instanceof ApiError && error.code === 'SOURCE_STAGE_ORDER_PROTECTED',
  );
});

test('Source stage execution requires ordered stages, a nonempty graph and all tasks completed for approval', () => {
  const roadmap = roadmapSchema.parse([
    { id: 'task-graph', title: 'Pierwszy', fields: sourceStageFields(1, '#123456') },
    { id: 'second', title: 'Drugi', fields: sourceStageFields(2, '#123456') },
  ]);
  const tasks = [
    { id: 's1', isStart: true, milestoneId: 'task-graph', status: 'COMPLETED', inputs: [], outputs: ['Start'], prerequisites: [] },
    { id: 'a', isStart: false, milestoneId: 'task-graph', status: 'TODO', inputs: ['in'], outputs: ['out'], prerequisites: [
      { dependsOnTaskId: 's1', outputPort: 'Start', inputPort: 'in' },
    ] },
    { id: 's2', isStart: true, milestoneId: 'second', status: 'COMPLETED', inputs: [], outputs: ['Start'], prerequisites: [] },
  ];
  assert.doesNotThrow(() => assertSourceStageExecution(roadmap, tasks, 'task-graph', false));
  assert.throws(() => assertSourceStageExecution(roadmap, tasks, 'task-graph', true),
    error => error instanceof ApiError && error.code === 'SOURCE_STAGE_NOT_READY');
  assert.throws(() => assertSourceStageExecution(roadmap, tasks, 'second', false),
    error => error instanceof ApiError && error.code === 'SOURCE_STAGE_ORDER_REQUIRED');
  const firstApproved = roadmapSchema.parse(roadmap.map(step =>
    step.id === 'task-graph' ? { ...step, status: 'APPROVED' } : step,
  ));
  assert.throws(() => assertSourceStageExecution(firstApproved, tasks, 'second', true),
    error => error instanceof ApiError && error.code === 'SOURCE_STAGE_NOT_READY');
  const completedTasks = tasks.map(task => task.id === 'a' ? { ...task, status: 'COMPLETED' } : task);
  assert.doesNotThrow(() => assertSourceStageExecution(roadmap, completedTasks, 'task-graph', true));
});

test('Source task graphs require valid ports, a Start, reachability, and no cycles', () => {
  const tasks = [
    { id: 'start', isStart: true, inputs: [], outputs: ['begin'] },
    { id: 'task-a', isStart: false, inputs: ['in'], outputs: ['out'] },
    { id: 'task-b', isStart: false, inputs: ['in'], outputs: ['out'] },
  ];
  const valid = [
    { sourceTaskId: 'start', sourcePort: 'begin', targetTaskId: 'task-a', targetPort: 'in' },
    { sourceTaskId: 'task-a', sourcePort: 'out', targetTaskId: 'task-b', targetPort: 'in' },
  ];
  assert.doesNotThrow(() => validateSourceTaskGraph(tasks, valid));
  assert.throws(
    () => validateSourceTaskGraph(tasks.filter((task) => !task.isStart), valid),
    error => error instanceof ApiError && error.code === 'TASK_GRAPH_START_REQUIRED',
  );
  assert.throws(
    () => validateSourceTaskGraph(tasks, [
      ...valid,
      { sourceTaskId: 'task-b', sourcePort: 'out', targetTaskId: 'task-a', targetPort: 'in' },
    ]),
    error => error instanceof ApiError && error.code === 'TASK_GRAPH_CYCLE',
  );
  assert.throws(
    () => validateSourceTaskGraph(tasks, [
      { ...valid[0]!, targetPort: 'missing' },
    ]),
    error => error instanceof ApiError && error.code === 'TASK_GRAPH_CONNECTION_INVALID',
  );
  assert.throws(
    () => validateSourceTaskGraph(tasks, []),
    error => error instanceof ApiError && error.code === 'TASK_GRAPH_DISCONNECTED',
  );
});

test('Source stages have independent task graphs without shared descendants', () => {
  const tasks = [
    { id: 'start-1', isStart: true, inputs: [], outputs: ['begin'] },
    { id: 'start-2', isStart: true, inputs: [], outputs: ['begin'] },
    { id: 'a', isStart: false, inputs: ['in'], outputs: ['out'] },
    { id: 'b', isStart: false, inputs: ['in'], outputs: ['out'] },
    { id: 'c', isStart: false, inputs: ['in'], outputs: ['out'] },
  ];
  const edges = [
    { sourceTaskId: 'start-1', sourcePort: 'begin', targetTaskId: 'a', targetPort: 'in' },
    { sourceTaskId: 'a', sourcePort: 'out', targetTaskId: 'b', targetPort: 'in' },
    { sourceTaskId: 'start-2', sourcePort: 'begin', targetTaskId: 'c', targetPort: 'in' },
  ];
  const stages = validateSourceTaskGraph(tasks, edges);
  assert.equal(stages.get('b'), 'start-1');
  assert.equal(stages.get('c'), 'start-2');
  assert.throws(
    () => validateSourceTaskGraph(tasks, [
      ...edges,
      { sourceTaskId: 'c', sourcePort: 'out', targetTaskId: 'b', targetPort: 'in' },
    ]),
    error => error instanceof ApiError && error.code === 'TASK_GRAPH_SHARED_STAGE',
  );
  assert.doesNotThrow(() => validateSourceTaskGraph(tasks, edges.slice(0, 2).concat([
    { sourceTaskId: 'a', sourcePort: 'out', targetTaskId: 'c', targetPort: 'in' },
  ])));
});
