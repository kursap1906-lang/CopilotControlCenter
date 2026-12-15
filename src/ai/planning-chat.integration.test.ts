import assert from 'node:assert/strict';
import test from 'node:test';
import { randomUUID } from 'node:crypto';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient, type ProjectTask } from '../generated/prisma/client.ts';
import { applyCompleteTeamPlan, loadTeamAnalysisSource, prepareTeamAnalysis } from './team-analysis.ts';
import { planningChatSchema } from './planning-chat.ts';
import { assertRoadmapTaskDependencies, roadmapSchema } from '../workspace/team-execution-state.ts';

test('chat inserts an exact five-task stage between existing stages without self-dependencies or duplicated work', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' ||
      new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable workspace integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 1_000_000_000 } } } });
  const account = await prisma.gitHubAccount.create({ data: {
    userId: user.id, githubUserId: randomUUID(), login: 'synthetic', encryptedAccessToken: 'unused',
  } });
  const project = await prisma.project.create({ data: { userId: user.id, name: 'Chat insertion fixture' } });
  const bot = await prisma.bot.create({ data: {
    userId: user.id, projectId: project.id, name: 'Fixture developer', repositoryId: '1',
    repository: 'fixture/repo', defaultBranch: 'main', systemPrompt: 'Implement synthetic test tasks.',
  } });
  const roadmap = roadmapSchema.parse([
    { id: 'research', title: 'Research', dependsOn: [] },
    { id: 'first', title: 'First function', dependsOn: ['research'] },
    { id: 'second', title: 'Second function', dependsOn: ['first'] },
    { id: 'tests', title: 'Final tests', dependsOn: ['second'] },
  ]);
  const team = await prisma.team.create({ data: {
    userId: user.id, projectId: project.id, name: 'Chat insertion fixture', roadmap,
    bots: { create: { botId: bot.id } },
  } });
  const originalTasks: ProjectTask[] = [];
  for (const stage of roadmap) {
    for (let index = 0; index < (stage.id === 'research' ? 2 : stage.id === 'tests' ? 1 : 3); index++) {
      originalTasks.push(await prisma.projectTask.create({ data: {
        userId: user.id, projectId: project.id, teamId: team.id, botId: bot.id,
        milestoneId: stage.id, title: `${stage.title} ${index + 1}`,
      } }));
    }
  }
  const predecessor = originalTasks.find(task => task.milestoneId === 'first')!;
  const successor = originalTasks.find(task => task.milestoneId === 'second')!;
  await prisma.taskDependency.create({ data: { taskId: successor.id, dependsOnTaskId: predecessor.id } });
  const source = await loadTeamAnalysisSource(prisma, user.id, team.id);
  const prepared = await prepareTeamAnalysis(prisma, source, '');
  const task = (key: string, title: string, existingTaskId: string | null = null) => ({
    key, title, existingTaskId, botId: bot.id, requiredRole: 'Developer', assignmentWarning: null,
    description: 'Implement this isolated synthetic scope and provide verifiable test results.',
    priority: 'NORMAL', dependsOn: [] as string[], existingTaskIds: [] as string[],
    estimatedMinutes: 30, fileScopes: [],
    steps: ['Inspect requirements for this scope.', 'Implement and verify this specific scope.'],
    acceptanceCriteria: ['The requested scope is implemented.', 'Relevant automated tests pass.'],
    verification: ['Run automated tests for this scope.'],
  });
  const milestones = roadmap.map(stage => ({
    key: stage.id === 'research' ? 'analysis-research' : stage.id === 'tests' ? 'final-tests' : stage.id,
    kind: stage.id === 'research' ? 'research' : stage.id === 'tests' ? 'tests' : 'feature',
    existingMilestoneId: stage.id, title: stage.title, description: '', dueDate: null,
    dependsOn: stage.dependsOn.map(id => id === 'research' ? 'analysis-research' : id),
    tasks: originalTasks.filter(item => item.milestoneId === stage.id).map((item, index) =>
      task(`${stage.id}-${index}`, item.title, item.id)),
  }));
  milestones.find(stage => stage.key === 'second')!.dependsOn.push('inserted');
  // The provider used a stage reference for its only reused task; expansion must not include itself.
  milestones.find(stage => stage.key === 'final-tests')!.tasks[0]!.dependsOn = ['existing:tests'];
  const inserted = {
    key: 'inserted', kind: 'feature', existingMilestoneId: null, title: 'test',
    description: 'Five requested subtasks.', dueDate: null, dependsOn: ['first'],
    tasks: Array.from({ length: 5 }, (_, index) => task(`test-${index + 1}`, `test — ${index + 1}`)),
  };
  const raw = { reply: 'Dodano punkt test pomiędzy First function i Second function, zawierający dokładnie 5 podtasków.',
    plan: { summary: 'Insert requested stage only.', milestones: [...milestones, inserted] } };
  const conversation = planningChatSchema(prepared.schema).parse(raw);
  assert.ok(conversation.plan);
  assert.deepEqual(conversation.plan.tasks.find(task => task.key === 'tests-0')!.existingTaskIds, []);
  const result = await prisma.$transaction(async tx => {
    const result = await applyCompleteTeamPlan(tx, source, conversation.plan!, randomUUID());
    await assertRoadmapTaskDependencies(tx, team.id, result.approvedRoadmap);
    return result;
  });
  assert.equal(result.addedTaskCount, 5);
  assert.equal(result.updatedTaskIds.length, originalTasks.length);
  const saved = roadmapSchema.parse((await prisma.team.findUniqueOrThrow({ where: { id: team.id } })).roadmap);
  const insertedStage = saved.find(stage => stage.title === 'test')!;
  assert.equal(saved.findIndex(stage => stage.id === insertedStage.id), saved.findIndex(stage => stage.id === 'first') + 1);
  assert.equal(saved.findIndex(stage => stage.id === 'second'), saved.findIndex(stage => stage.id === insertedStage.id) + 1);
  assert.ok(insertedStage.dependsOn.includes('first'));
  assert.ok(saved.find(stage => stage.id === 'second')!.dependsOn.includes(insertedStage.id));
  assert.deepEqual(
    saved.filter(stage => stage.id !== insertedStage.id &&
      !['repository-analysis', 'application-control'].includes(stage.id)).map(stage => stage.id),
    roadmap.map(stage => stage.id),
  );
  const tasks = await prisma.projectTask.findMany({ where: { teamId: team.id } });
  assert.equal(tasks.length, originalTasks.length + 5);
  assert.equal(tasks.filter(task => task.milestoneId === insertedStage.id).length, 5);
  for (const original of originalTasks) {
    const retained = tasks.find(task => task.id === original.id)!;
    assert.equal(retained.title, original.title);
    assert.equal(retained.botId, original.botId);
    assert.equal(retained.milestoneId, original.milestoneId);
  }
  const edges = await prisma.taskDependency.findMany({ where: { task: { teamId: team.id } } });
  assert.ok(edges.every(edge => edge.taskId !== edge.dependsOnTaskId));
  assert.ok(edges.some(edge => edge.taskId === successor.id && edge.dependsOnTaskId === predecessor.id));
  const invalid = structuredClone(raw);
  const reused = invalid.plan.milestones[0]!.tasks[0]!;
  reused.existingTaskIds = [reused.existingTaskId!];
  assert.equal(planningChatSchema(prepared.schema).safeParse(invalid).success, false,
    'Explicit self-dependencies remain invalid instead of being silently dropped.');

  for (const count of [2, 1]) {
    const before = await loadTeamAnalysisSource(prisma, user.id, team.id);
    const beforeTasks = await prisma.projectTask.findMany({ where: { teamId: team.id }, orderBy: { id: 'asc' } });
    const beforeRoadmap = roadmapSchema.parse(before.team.roadmap);
    const edit = await prepareTeamAnalysis(prisma, before, '', 'combined', undefined, undefined, true);
    assert.ok(!edit.request.instructions.includes('JEDNO WYWOŁANIE: zwróć kompletną'));
    const next = beforeRoadmap[beforeRoadmap.findIndex(stage => stage.id === 'research') + 1]!;
    const smallChange = {
      reply: `Dodano po Research punkt test-${count} z ${count} taskami.`,
      plan: {
        summary: 'Only the requested change.',
        milestones: [
          {
            key: `small-${count}`, kind: 'feature', existingMilestoneId: null, title: `test-${count}`,
            description: '', dueDate: null, dependsOn: ['existing:research'],
            tasks: Array.from({ length: count }, (_, index) => task(`small-${count}-${index}`, `Requested ${count} task ${index + 1}`)),
          },
          {
            key: 'next', kind: 'feature', existingMilestoneId: next.id,
            title: next.title, description: '', dueDate: null,
            dependsOn: [`small-${count}`], tasks: [],
          },
        ],
      },
    };
    const parsed = planningChatSchema(edit.schema).parse(smallChange);
    assert.ok(parsed.plan);
    assert.equal(planningChatSchema(prepared.schema).safeParse(smallChange).success, false,
      'Full document generation retains its completeness requirements.');
    const changed = await prisma.$transaction(async tx => {
      const result = await applyCompleteTeamPlan(tx, before, parsed.plan!, randomUUID(), true);
      await assertRoadmapTaskDependencies(tx, team.id, result.approvedRoadmap);
      return result;
    });
    assert.equal(changed.addedTaskCount, count);
    assert.deepEqual(changed.updatedTaskIds, []);
    const afterTasks = await prisma.projectTask.findMany({ where: { id: { in: beforeTasks.map(task => task.id) } }, orderBy: { id: 'asc' } });
    assert.deepEqual(afterTasks, beforeTasks, 'A small chat edit does not rewrite any unrelated task.');
    const after = roadmapSchema.parse((await prisma.team.findUniqueOrThrow({ where: { id: team.id } })).roadmap);
    const position = after.findIndex(stage => stage.title === `test-${count}`);
    assert.equal(position, after.findIndex(stage => stage.id === 'research') + 1);
    assert.ok(after.find(stage => stage.id === next.id)!.dependsOn.includes(after[position]!.id));
    assert.deepEqual(new Set(after.filter(stage => stage.id !== after[position]!.id).map(stage => stage.id)),
      new Set(beforeRoadmap.map(stage => stage.id)));
  }
});
