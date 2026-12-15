import assert from 'node:assert/strict';
import test from 'node:test';
import { z } from 'zod';
import {
  leaderPlanSchema, validateLeaderAssignments, nextExecutionItem,
  assertReleaseReady, publicPreviewUrl, executionDataSchema,
  roadmapSchema, readyParallelItems, taskFileScopesSchema,
  ownerRevisionPlanSchema, usesSourceStaging, executionItemDependencyKeys,
  taskExecutionBranch, leaderPlanExecutionTasks,
} from './team-execution-state.ts';
import { coordinationFingerprint } from '../ai/coordination.ts';
import { branchNameForRun } from './run-shared.ts';

const task = {
  key: 'build', botId: 'developer', title: 'Build ccc-preview',
  description: 'Configure reproducible build, real tests, deployment and documented startup.',
  dependsOn: [], approval: 'leader' as const,
};
const requestId = 'c8d90715-2588-44c8-96f6-c59f04591072';
test('Source staging routing remains compatible with active legacy executions', () => {
  assert.equal(usesSourceStaging({ isSource: true, testBranch: 'staging' }), true);
  assert.equal(usesSourceStaging({ isSource: undefined, testBranch: 'staging' }), true);
  assert.equal(usesSourceStaging({ isSource: false, testBranch: 'staging' }), false);
  assert.equal(usesSourceStaging({ isSource: true, testBranch: 'ccc/test-project' }), false);
});
test('execution dependencies expand parent edges into every executable child task', () => {
  const executions = [
    { id: 'sub-a', parentTaskId: 'parent' },
    { id: 'sub-b', parentTaskId: 'parent' },
    { id: 'next', parentTaskId: null },
  ];
  assert.deepEqual(executionItemDependencyKeys({
    id: 'next',
    parentTaskId: null,
    prerequisites: [{ dependsOnTaskId: 'parent' }],
  }, executions), ['t-sub-a', 't-sub-b']);
  assert.deepEqual(executionItemDependencyKeys({
    id: 'sub-b',
    parentTaskId: 'parent',
    prerequisites: [{ dependsOnTaskId: 'sub-a' }],
  }, executions), ['t-sub-a']);
});
test('execution branches are isolated by run, task, attempt and Source stage', () => {
  const first = taskExecutionBranch(requestId, 'task-a', 1, 'task-graph', true);
  assert.equal(first, `ccc/source/stage-task-graph/run-${requestId}/task-task-a/attempt-1`);
  assert.notEqual(taskExecutionBranch(requestId, 'task-b', 1, 'task-graph', true), first);
  assert.notEqual(taskExecutionBranch(requestId, 'task-a', 2, 'task-graph', true), first);
  assert.notEqual(taskExecutionBranch('other-run', 'task-a', 1, 'task-graph', true), first);
  assert.throws(() => taskExecutionBranch(requestId, 'task-a', 1, undefined, true));
  assert.throws(() => taskExecutionBranch(requestId, 'task-a', 0));
  assert.throws(() => taskExecutionBranch(requestId, 'task/a', 1));
});
test('fallback SDK branches use the complete validated run ID', () => {
  const first = branchNameForRun('clrunabcdefghijk1234567890');
  const second = branchNameForRun('clrunzyxwvutsrq1234567890');
  assert.equal(first, 'ccc/run-clrunabcdefghijk1234567890');
  assert.notEqual(first, second);
  assert.throws(() => branchNameForRun('run/id'), /SDK_RUN_ID_INVALID/);
});
test('roadmap stores positions and a dependency graph without cycles or dangling edges', () => {
  const first = { id: 'api', title: 'API', dependsOn: [], position: { x: 10, y: 20 } };
  const second = { id: 'ui', title: 'UI', dependsOn: ['api'], position: { x: 300, y: 120 } };
  assert.equal(roadmapSchema.parse([second, first])[0]?.dependsOn[0], 'api');
  for (const invalid of [
    [first, first], [{ ...first, dependsOn: ['api'] }],
    [{ ...first, dependsOn: ['missing'] }],
    [{ ...first, dependsOn: ['ui'] }, second],
    [first, { ...second, dependsOn: ['api', 'api'] }],
    [{ ...first, position: { x: -1, y: 0 } }],
  ]) assert.equal(roadmapSchema.safeParse(invalid).success, false);
});
test('leader plans require bounded, acyclic assignments and an application build task', () => {
  const plan = leaderPlanSchema.parse({ requestId, summary: 'Complete application workflow', tasks: [task] });
  validateLeaderAssignments(plan, ['developer']);
  assert.throws(() => validateLeaderAssignments(plan, ['other']), /poza zespołem/);
  assert.throws(() => validateLeaderAssignments({ ...plan, tasks: [{ ...task, title: 'Form', description: 'Implement form validation with actual unit tests and API integration.' }] }, ['developer']), /kompilacji/);
  const groupedPlan = leaderPlanSchema.parse({
    requestId,
    summary: 'Complete application workflow',
    tasks: [
      task,
      { ...task, key: 'build-group', title: 'Application increment', dependsOn: ['build'], approval: 'owner' },
      { ...task, key: 'build-implementation', parentKey: 'build-group' },
      { ...task, key: 'verification', dependsOn: ['build-implementation'] },
    ],
  });
  assert.equal(groupedPlan.tasks[2]?.parentKey, 'build-group');
  assert.deepEqual(
    leaderPlanExecutionTasks({
      ...groupedPlan,
      tasks: [
        groupedPlan.tasks[0]!,
        groupedPlan.tasks[1]!,
        { ...groupedPlan.tasks[2]!, approval: 'leader' },
        groupedPlan.tasks[3]!,
      ],
    }).map(({ key, dependsOn, approval }) => ({ key, dependsOn, approval })),
    [
      { key: 'build', dependsOn: [], approval: 'leader' },
      { key: 'build-implementation', dependsOn: ['build'], approval: 'owner' },
      { key: 'verification', dependsOn: ['build-implementation'], approval: 'leader' },
    ],
  );
  for (const tasks of [
    [task, task], [{ ...task, dependsOn: ['future'] }], [{ ...task, description: 'too short' }],
    [task, { ...task, key: 'next', dependsOn: ['build', 'build'] }],
    [{ ...task, key: 'child', parentKey: 'missing' }],
    [{ ...task, key: 'group' }, { ...task, key: 'child', parentKey: 'group' }, { ...task, key: 'nested', parentKey: 'child' }],
    [{ ...task, key: 'group' }, { ...task, key: 'child', parentKey: 'group' }, { ...task, key: 'next', dependsOn: ['group'] }],
  ]) assert.equal(leaderPlanSchema.safeParse({ requestId, summary: 'Plan', tasks }).success, false);
});
test('coordinator selects only dependency-ready work and preserves owner gates', () => {
  const pending = { ...task, revision: 0, fileScopes: [], taskId: 't1', branch: 'ccc/bot-developer', state: 'PENDING' as const };
  const dependent = { ...pending, key: 'ui', taskId: 't2', dependsOn: ['build'] };
  assert.equal(nextExecutionItem([dependent, pending])?.key, 'build');
  assert.equal(nextExecutionItem([{ ...pending, state: 'COMPLETED' }, dependent])?.key, 'ui');
  assert.equal(nextExecutionItem([{ ...pending, state: 'OWNER_REVIEW' }, dependent])?.state, 'OWNER_REVIEW');
});
test('parallel work requires distinct workers, disjoint explicit file scopes and completed dependencies', () => {
  const first = { ...task, revision: 0, fileScopes: ['src/api'], taskId: 't1', branch: 'ccc/worker-a', state: 'PENDING' as const };
  const second = { ...first, key: 'ui', botId: 'frontend', fileScopes: ['src/ui'] };
  const third = { ...first, key: 'tests', botId: 'tester', fileScopes: ['tests'] };
  assert.deepEqual(readyParallelItems([first, second, third], 2).map(item => item.key), ['build', 'ui']);
  assert.deepEqual(readyParallelItems([first, { ...second, fileScopes: ['src/api/users.ts'] }], 4).map(item => item.key), ['build']);
  assert.equal(readyParallelItems([first, { ...second, fileScopes: [] }], 4).length, 1);
  assert.equal(readyParallelItems([first, { ...second, botId: first.botId }], 4).length, 1);
  assert.equal(readyParallelItems([{ ...first, state: 'RUNNING' }, second], 1).length, 0);
  assert.equal(readyParallelItems([{ ...first, state: 'RUNNING' }, second], 2).length, 1);
  assert.equal(readyParallelItems([{ ...second, dependsOn: ['build'] }, first], 4)[0]?.key, 'build');
  for (const scope of ['../other', '/root', 'src/*', 'src//api', 'src/../api', 'src\\api']) {
    assert.equal(taskFileScopesSchema.safeParse([scope]).success, false);
  }
});
test('leader event fingerprints survive PostgreSQL JSONB property ordering', () => {
  assert.equal(coordinationFingerprint({ z: { b: 2, a: 1 }, a: [3, 2] }), coordinationFingerprint({ a: [3, 2], z: { a: 1, b: 2 } }));
  assert.notEqual(coordinationFingerprint({ a: [3, 2] }), coordinationFingerprint({ a: [2, 3] }));
});
test('owner revision plans require specialized bounded tasks and ordered dependencies, never leader assignments', () => {
  const schema = ownerRevisionPlanSchema(['java', 'frontend', 'tester'], 3);
  const first = {
    ...task, key: 'api', botId: 'java', approval: undefined,
    priority: 'HIGH', estimatedMinutes: 45, fileScopes: ['src/api'],
    acceptanceCriteria: ['Invalid inputs are rejected.', 'Regression tests pass for the new contract.'],
  };
  const { approval: _approval, ...api } = first;
  const frontend = { ...api, key: 'form', botId: 'frontend', fileScopes: ['src/ui'] };
  const tester = { ...api, key: 'verify', botId: 'tester', dependsOn: ['api', 'form'], fileScopes: ['tests'] };
  const plan = { summary: 'Address API and user interface feedback, then verify the integrated changes.', action: 'plan', tasks: [api, frontend, tester] };
  assert.ok(schema.safeParse(plan).success);
  const jsonSchema = z.toJSONSchema(schema, { io: 'output' });
  assert.deepEqual(jsonSchema.required, ['summary', 'action', 'tasks']);
  const arraySchema = jsonSchema.properties?.tasks;
  assert.ok(arraySchema && typeof arraySchema === 'object');
  const taskSchema = arraySchema.items;
  assert.ok(taskSchema && typeof taskSchema === 'object' && !Array.isArray(taskSchema) && taskSchema.required?.includes('fileScopes'));
  for (const invalid of [
    { ...plan, tasks: [] }, { ...plan, action: 'owner' }, { ...plan, tasks: [api, api] },
    { ...plan, tasks: [{ ...api, botId: 'leader' }] },
    { ...plan, tasks: [{ ...api, dependsOn: ['future'] }] },
    { ...plan, tasks: [{ ...api, fileScopes: ['../secrets'] }] },
    { ...plan, tasks: [{ ...api, description: 'x'.repeat(4500) }] },
    { ...plan, tasks: [api, frontend, tester, { ...api, key: 'extra' }] },
  ]) assert.equal(schema.safeParse(invalid).success, false);
  assert.ok(schema.safeParse({ ...plan, action: 'owner', tasks: [] }).success);
});
test('main requires current successful deployed preview and unchanged base, not merely a successful build', () => {
  const data = executionDataSchema.parse({
    repository: 'owner/repo', accountId: 'account', baseBranch: 'main', baseSha: 'a'.repeat(40),
    testBranch: 'ccc/test-project', leaderBotId: 'leader', leaderBranch: 'ccc/leader-team',
    phase: 'READY', items: [{ ...task, taskId: 't1', branch: 'ccc/bot-developer', state: 'COMPLETED' }], events: [],
    preview: { sha: 'b'.repeat(40), baseSha: 'a'.repeat(40), success: true, url: 'https://owner.github.io/repo/', requestedAt: new Date().toISOString() },
  });
  assertReleaseReady(data, 'b'.repeat(40), 'a'.repeat(40));
  assert.throws(() => assertReleaseReady(data, 'c'.repeat(40), 'a'.repeat(40)), /aktualnego SHA/);
  assert.throws(() => assertReleaseReady(data, 'b'.repeat(40), 'c'.repeat(40)), /aktualnego SHA/);
  assert.throws(() => assertReleaseReady({ ...data, preview: { ...data.preview!, success: false } }, 'b'.repeat(40), 'a'.repeat(40)));
  assert.throws(() => assertReleaseReady({ ...data, items: [{ ...data.items[0]!, state: 'OWNER_REVIEW' }] }, 'b'.repeat(40), 'a'.repeat(40)));
  for (const value of ['http://example.com', 'https://user:password@example.com', 'https://127.0.0.1', 'https://localhost', 'https://10.1.2.3']) {
    assert.throws(() => publicPreviewUrl(value));
  }
});
