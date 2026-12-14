import assert from 'node:assert/strict';
import test from 'node:test';
import Fastify from 'fastify';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import { copilotCapabilities, type CopilotProvider } from '../github/copilot-provider.ts';
import { encryptSecret } from '../security/secrets.ts';
import { registerTeamExecution } from './team-execution.ts';
import { registerWorkspaceRoutes } from './routes.ts';
import { executionDataSchema, requiredProjectRoadmap, sourceStageFields, sourceTaskGraphMilestone } from './team-execution-state.ts';
import { setProjectTaskWorkStatus } from './task-hierarchy.ts';

test('Source stages, graph membership and comments persist transactionally', async context => {
  const databaseUrl = process.env.SOURCE_GRAPH_TEST_DATABASE_URL;
  if (!databaseUrl) throw new Error('Disposable Source graph test database required.');
  const url = new URL(databaseUrl);
  if (url.hostname !== '127.0.0.1' || url.pathname !== '/source_graph_integration' || url.username !== 'source_test') {
    throw new Error('Refusing to run outside the isolated Source graph test database.');
  }
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  const user = await prisma.user.create({ data: { displayName: 'Source graph fixture' } });
  const account = await prisma.gitHubAccount.create({ data: {
    userId: user.id, githubUserId: `source-test-${user.id}`, login: 'source-fixture',
    encryptedAccessToken: 'unused-fixture-token', scopes: ['repo'],
  } });
  const project = await prisma.project.create({ data: { userId: user.id, name: 'Source graph fixture' } });
  await prisma.sourceWorkspace.create({ data: {
    adminUserId: user.id, projectId: project.id, githubAccountId: account.id,
  } });
  const team = await prisma.team.create({ data: {
    userId: user.id, projectId: project.id, name: `Source fixture ${user.id}`,
    roadmap: [...requiredProjectRoadmap, sourceTaskGraphMilestone],
  } });
  const start = await prisma.projectTask.create({ data: {
    userId: user.id, projectId: project.id, teamId: team.id, milestoneId: 'task-graph',
    title: 'Start', isStart: true, status: 'COMPLETED', inputs: [], outputs: ['Start'],
  } });
  const task = await prisma.projectTask.create({ data: {
    userId: user.id, projectId: project.id, teamId: team.id, milestoneId: 'task-graph',
    title: 'Task', inputs: ['in'], outputs: ['out'],
  } });
  await prisma.taskDependency.create({ data: {
    taskId: task.id, dependsOnTaskId: start.id, outputPort: 'Start', inputPort: 'in',
  } });
  const provider: CopilotProvider = {
    capabilities: copilotCapabilities,
    launchTask: async () => { throw new Error('Unexpected remote launch'); },
    getTask: async () => { throw new Error('Unexpected remote lookup'); },
  };
  const app = Fastify();
  registerWorkspaceRoutes(app, {
    prisma, encryptionKey: () => '', authenticate: async () => user.id,
    verifyRepository: async () => { throw new Error('Unexpected repository verification'); },
  });
  registerTeamExecution(app, {
    prisma, fetcher: fetch, encryptionKey: () => '', copilotProvider: provider,
    authenticate: async () => user.id, assertStart: async () => {},
  }, false);
  context.after(async () => { await app.close(); await prisma.$disconnect(); });
  const path = `/api/workspace/teams/${team.id}`;
  await test('Source custom stages generate IDs and delete only unexecuted stages without restoring an old Start', async () => {
    const custom = await prisma.team.create({ data: {
      userId: user.id, projectId: project.id, name: `Custom Source ${user.id}`,
      roadmap: [...requiredProjectRoadmap, {
        id: 'custom-source', title: 'Nowy początek', fields: sourceStageFields(1, '#49B879'),
      }],
    } });
    const base = `/api/workspace/teams/${custom.id}`;
    const getState = async () => (await app.inject({ url: `${base}/roadmap` })).json();
    const addTask = () => app.inject({
      method: 'POST', url: `${base}/tasks`, payload: { title: 'Powtarzalna nazwa', botId: null },
    });
    let graph = await getState();
    const first = await addTask();
    const second = await addTask();
    assert.equal(first.statusCode, 201, first.body);
    assert.equal(second.statusCode, 201, second.body);
    assert.notEqual(first.json().task.id, second.json().task.id);
    graph = await getState();
    assert.deepEqual(graph.sourceStages.map((stage: { id: string }) => stage.id), ['custom-source']);
    const added = await app.inject({
      method: 'POST', url: `${base}/source-stages`,
      payload: { version: graph.version, title: 'Nowy początek', description: '', color: '#49B879' },
    });
    assert.equal(added.statusCode, 201, added.body);
    const nextId = added.json().stage.id;
    assert.notEqual(nextId, 'custom-source');
    graph = await getState();
    const remove = (stageId: string) => app.inject({
      method: 'DELETE', url: `${base}/source-stages/${stageId}`,
      payload: { version: graph.version, graphVersion: graph.taskGraphVersion, confirmed: true },
    });
    assert.equal((await remove('custom-source')).statusCode, 409);
    const started = await app.inject({
      method: 'POST', url: `${base}/source-stages/${nextId}/start`,
      payload: { version: graph.version, position: { x: 400, y: 120 } },
    });
    assert.equal(started.statusCode, 201, started.body);
    graph = await getState();
    await addTask();
    assert.equal((await remove('custom-source')).statusCode, 409, 'Reject deletion of a graph changed after confirmation');
    graph = await getState();
    const removed = await remove('custom-source');
    assert.equal(removed.statusCode, 200, removed.body);
    assert.equal(await prisma.projectTask.count({ where: { teamId: custom.id, milestoneId: 'custom-source' } }), 0);
    const afterRemoval = await addTask();
    assert.equal(afterRemoval.statusCode, 201, afterRemoval.body);
    assert.equal(afterRemoval.json().task.milestoneId, nextId);
    graph = await getState();
    assert.equal(graph.sourceStages.length, 1);
    assert.equal(graph.sourceGraphTasks.filter((row: { isStart: boolean }) => row.isStart).length, 1);
    assert.equal((await remove(nextId)).statusCode, 409, 'Protect the last stage and Start');
    const historyStage = await app.inject({
      method: 'POST', url: `${base}/source-stages`,
      payload: { version: graph.version, title: 'Historia', description: '', color: '#49B879' },
    });
    const historyId = historyStage.json().stage.id;
    await prisma.projectTask.create({ data: {
      userId: user.id, projectId: project.id, teamId: custom.id, milestoneId: historyId,
      title: 'Wykonane zadanie', status: 'COMPLETED',
    } });
    graph = await getState();
    assert.equal((await remove(historyId)).statusCode, 409, 'Preserve completed work');
  });
  await test('Source restores a persistent editable Start for legacy and empty graphs', async () => {
    for (const legacy of [true, false]) {
      const empty = await prisma.team.create({ data: {
        userId: user.id, projectId: project.id, name: `Default Start ${legacy} ${user.id}`,
        roadmap: legacy ? [] : [...requiredProjectRoadmap, sourceTaskGraphMilestone],
      } });
      const root = await prisma.projectTask.create({ data: {
        userId: user.id, projectId: project.id, teamId: empty.id, title: 'Legacy task',
        milestoneId: legacy ? null : 'task-graph',
      } });
      const url = `/api/workspace/teams/${empty.id}/roadmap`;
      const first = await app.inject({ url });
      assert.equal(first.statusCode, 200, first.body);
      const graph = first.json();
      const starts = graph.sourceGraphTasks.filter((row: { isStart: boolean }) => row.isStart);
      assert.equal(starts.length, 1);
      assert.equal(starts[0].title, 'Start Etap 1');
      const repeated = (await app.inject({ url })).json();
      assert.equal(repeated.version, graph.version);
      assert.equal(repeated.sourceGraphTasks.filter((row: { isStart: boolean }) => row.isStart).length, 1);
      const preserved = repeated.sourceGraphTasks.find((row: { id: string }) => row.id === root.id);
      assert.equal(preserved.prerequisites[0].dependsOnTaskId, starts[0].id);
      assert.ok(preserved.inputs.includes(preserved.prerequisites[0].inputPort));
      const renamed = await app.inject({
        method: 'PATCH', url: `/api/workspace/teams/${empty.id}/source-stages/task-graph`,
        payload: { version: graph.version, title: 'Początek', description: 'Edytowalny etap', number: 1, color: '#49B879' },
      });
      assert.equal(renamed.statusCode, 200, renamed.body);
      assert.equal((await app.inject({ url })).json().sourceGraphTasks.find(
        (row: { isStart: boolean }) => row.isStart).title, 'Start Początek');
    }
  });
  const get = async () => {
    const response = await app.inject({ method: 'GET', url: `${path}/roadmap` });
    assert.equal(response.statusCode, 200, response.body);
    return response.json();
  };
  let state = await get();
  assert.deepEqual(state.sourceStages.map((stage: { number: number; title: string }) => [stage.number, stage.title]), [[1, 'Etap 1']]);
  const firstSubtaskResponse = await app.inject({
    method: 'POST',
    url: `/api/workspace/tasks/${task.id}/subtasks`,
    payload: {
      title: 'Validate API contract',
      description: 'Add a focused contract test.',
      botId: null,
      executionPrompt: 'Use only the authorized repository and run the focused test.',
    },
  });
  assert.equal(firstSubtaskResponse.statusCode, 201, firstSubtaskResponse.body);
  const firstSubtask = firstSubtaskResponse.json().subtask;
  assert.equal(firstSubtask.subtaskNumber, 1);
  const secondSubtaskResponse = await app.inject({
    method: 'POST',
    url: `/api/workspace/tasks/${task.id}/subtasks`,
    payload: {
      title: 'Review API contract',
      botId: null,
      dependencyIds: [firstSubtask.id],
    },
  });
  assert.equal(secondSubtaskResponse.statusCode, 201, secondSubtaskResponse.body);
  assert.equal(secondSubtaskResponse.json().subtask.subtaskNumber, 2);
  const subtaskDetails = await app.inject({
    url: `/api/workspace/tasks/${task.id}/subtasks`,
  });
  assert.equal(subtaskDetails.statusCode, 200, subtaskDetails.body);
  assert.deepEqual(subtaskDetails.json().subtasks.map((item: { subtaskNumber: number }) => item.subtaskNumber), [1, 2]);
  const nestedSubtask = await app.inject({
    method: 'POST',
    url: `/api/workspace/tasks/${firstSubtask.id}/subtasks`,
    payload: { title: 'Nested work', botId: null },
  });
  assert.equal(nestedSubtask.statusCode, 404);
  const illegalStageChange = await app.inject({
    method: 'PATCH',
    url: `/api/workspace/tasks/${firstSubtask.id}`,
    payload: { milestoneId: 'other-stage' },
  });
  assert.equal(illegalStageChange.statusCode, 409);
  assert.equal(illegalStageChange.json().code, 'SUBTASK_MILESTONE_INHERITED');
  const graphWithSubtasks = await get();
  const parentNode = graphWithSubtasks.sourceGraphTasks.find((item: { id: string }) => item.id === task.id);
  assert.equal(parentNode.subtasks.length, 2);
  assert.equal(graphWithSubtasks.sourceGraphTasks.some((item: { id: string }) => item.id === firstSubtask.id), false);
  const dependencyProtected = await app.inject({
    method: 'DELETE',
    url: `/api/workspace/tasks/${task.id}/subtasks/${firstSubtask.id}`,
  });
  assert.equal(dependencyProtected.statusCode, 409);
  assert.equal(dependencyProtected.json().code, 'SUBTASK_HAS_DEPENDENTS');
  assert.equal((await app.inject({
    method: 'DELETE',
    url: `/api/workspace/tasks/${task.id}/subtasks/${secondSubtaskResponse.json().subtask.id}`,
  })).statusCode, 204);
  assert.equal((await app.inject({
    method: 'DELETE',
    url: `/api/workspace/tasks/${task.id}/subtasks/${firstSubtask.id}`,
  })).statusCode, 204);
  state = await get();
  const create = await app.inject({
    method: 'POST', url: `${path}/source-stages`,
    payload: { version: state.version, title: 'Drugi etap', description: 'Opis', color: '#5C9BFF' },
  });

  await test('Source execution skips Start and requires every task before stage approval', async context => {
    const databaseUrl = process.env.SOURCE_GRAPH_TEST_DATABASE_URL;
    if (!databaseUrl) throw new Error('Disposable Source graph test database required.');
    const url = new URL(databaseUrl);
    if (url.hostname !== '127.0.0.1' || url.pathname !== '/source_graph_integration' || url.username !== 'source_test') {
      throw new Error('Refusing to run outside the isolated Source graph test database.');
    }
    const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
    const key = Buffer.alloc(32, 7).toString('base64url');
    const user = await prisma.user.create({ data: { displayName: 'Source execution fixture' } });
    const account = await prisma.gitHubAccount.create({ data: {
      userId: user.id, githubUserId: `execution-${user.id}`, login: 'fixture',
      encryptedAccessToken: encryptSecret('source-test-token', key),
    } });
    const project = await prisma.project.create({ data: {
      userId: user.id, name: 'Source execution fixture', repository: 'fixture/source',
      mainGithubAccountId: account.id,
    } });
    await prisma.sourceWorkspace.create({ data: {
      adminUserId: user.id, projectId: project.id, githubAccountId: account.id,
    } });
    const team = await prisma.team.create({ data: {
      userId: user.id, projectId: project.id, name: `Execution ${user.id}`, leaderProvider: 'OPENAI',
      roadmap: [
        ...requiredProjectRoadmap, sourceTaskGraphMilestone,
        { id: 'second', title: 'Następny', fields: sourceStageFields(2, '#5C9BFF') },
      ],
    } });
    const botData = { userId: user.id, projectId: project.id, repositoryId: '1',
      repository: 'fixture/source', defaultBranch: 'main', systemPrompt: 'Use tests.' };
    const leader = await prisma.bot.create({ data: { ...botData, name: 'Leader' } });
    const worker = await prisma.bot.create({ data: { ...botData, name: 'Worker' } });
    const root = await prisma.teamBot.create({ data: { teamId: team.id, botId: leader.id } });
    await prisma.teamBot.create({ data: { teamId: team.id, botId: worker.id, parentId: root.id } });
    const start = await prisma.projectTask.create({ data: {
      userId: user.id, projectId: project.id, teamId: team.id, milestoneId: 'task-graph',
      title: 'Start', isStart: true, status: 'COMPLETED', inputs: [], outputs: ['Start'],
    } });
    const first = await prisma.projectTask.create({ data: {
      userId: user.id, projectId: project.id, teamId: team.id, milestoneId: 'task-graph',
      botId: worker.id, title: 'First', inputs: ['in'], outputs: ['out'],
    } });
    const firstSubtask = await prisma.projectTask.create({ data: {
      userId: user.id, projectId: project.id, teamId: team.id, milestoneId: 'task-graph',
      parentTaskId: first.id, subtaskNumber: 1, botId: worker.id, title: 'First validation',
      executionPrompt: 'Validate the first task against its acceptance criteria.',
      inputs: ['in'], outputs: ['out'],
    } });
    const second = await prisma.projectTask.create({ data: {
      userId: user.id, projectId: project.id, teamId: team.id, milestoneId: 'task-graph',
      botId: worker.id, title: 'Second', description: 'd'.repeat(5000),
      acceptanceCriteria: Array.from({ length: 10 }, () => 'c'.repeat(700)),
      inputs: ['in'], outputs: ['out'],
    } });
    const laterStart = await prisma.projectTask.create({ data: {
      userId: user.id, projectId: project.id, teamId: team.id, milestoneId: 'second',
      title: 'Start Następny', isStart: true, status: 'COMPLETED', inputs: [], outputs: ['Start'],
    } });
    const laterTask = await prisma.projectTask.create({ data: {
      userId: user.id, projectId: project.id, teamId: team.id, milestoneId: 'second',
      botId: worker.id, title: 'Later', inputs: ['in'], outputs: ['out'],
    } });
    await prisma.taskDependency.createMany({ data: [
      { taskId: first.id, dependsOnTaskId: start.id, outputPort: 'Start', inputPort: 'in' },
      { taskId: second.id, dependsOnTaskId: first.id, outputPort: 'out', inputPort: 'in' },
      { taskId: laterTask.id, dependsOnTaskId: laterStart.id, outputPort: 'Start', inputPort: 'in' },
    ] });
    const sha = 'a'.repeat(40);
    const stageBranch = `ccc/roadmap-${team.id}-task-graph`;
    const testBranch = `ccc/test-${project.id}`;
    let merges = 0;
    const pull = { number: 1, html_url: 'https://github.com/fixture/source/pull/1',
      state: 'open', draft: false, head: { ref: stageBranch, sha }, base: { ref: testBranch } };
    const fetcher: typeof fetch = async (value, init) => {
      const path = new URL(String(value)).pathname.replace('/repos/fixture/source', '');
      if (path.startsWith('/git/ref/heads/')) return Response.json({ object: { sha } });
      if (path === '/pulls') return Response.json([pull]);
      if (path === '/pulls/1') return Response.json(pull);
      if (path.endsWith('/check-runs')) return Response.json({ check_runs: [{ status: 'completed', conclusion: 'success' }] });
      if (path.endsWith('/status')) return Response.json({ statuses: [] });
      if (path === '/pulls/1/merge' && init?.method === 'PUT') {
        merges++;
        return Response.json({ merged: true, sha });
      }
      throw new Error(`Unexpected fixture request: ${path}`);
    };
    const provider: CopilotProvider = {
      capabilities: copilotCapabilities,
      launchTask: async () => { throw new Error('Unexpected remote launch'); },
      getTask: async () => { throw new Error('Unexpected remote lookup'); },
    };
    const app = Fastify();
    const controller = registerTeamExecution(app, {
      prisma, fetcher, encryptionKey: () => key, copilotProvider: provider,
      authenticate: async () => user.id, assertStart: async () => {}, openAiEnabled: () => true,
    }, false);
    context.after(async () => { await controller.stop(); await app.close(); await prisma.$disconnect(); });
    const path = `/api/workspace/teams/${team.id}/execution`;
    const tooEarly = await app.inject({
      method: 'POST', url: `${path}/start`, payload: { milestoneId: 'second', leaderProvider: 'OPENAI' },
    });
    assert.equal(tooEarly.statusCode, 409);
    assert.equal(tooEarly.json().code, 'SOURCE_STAGE_ORDER_REQUIRED');
    const started = await app.inject({
      method: 'POST', url: `${path}/start`, payload: { milestoneId: 'task-graph', leaderProvider: 'OPENAI' },
    });
    assert.equal(started.statusCode, 202, started.body);
    const executionId = started.json().executionId as string;
    const run = await prisma.teamExecution.findUniqueOrThrow({ where: { id: executionId } });
    const parsed = executionDataSchema.safeParse(run.data);
    assert.ok(parsed.success, JSON.stringify(parsed.error?.issues));
    const data = parsed.data;
    assert.equal(data.items.length, 2);
    assert.ok(data.items.some(item => item.taskId === firstSubtask.id));
    assert.ok(data.items.every(item => item.taskId !== first.id));
    assert.ok(data.items.find(item => item.taskId === firstSubtask.id)!.description.includes(firstSubtask.executionPrompt!));
    assert.deepEqual(data.items.find(item => item.taskId === second.id)!.dependsOn, [`t-${first.id}`]);
    data.phase = 'READY';
    for (const item of data.items) item.state = 'COMPLETED';
    await prisma.teamExecution.update({ where: { id: executionId }, data: { state: 'READY', data } });
    await prisma.$transaction(tx =>
      setProjectTaskWorkStatus(tx, firstSubtask.id, 'COMPLETED'),
    );
    assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: first.id } })).status, 'COMPLETED');
    const premature = await app.inject({
      method: 'POST', url: `${path}/approve-milestone`, payload: { confirmed: true, sha },
    });
    assert.equal(premature.statusCode, 409);
    assert.equal(premature.json().code, 'SOURCE_STAGE_NOT_READY');
    assert.equal(merges, 0);
    await prisma.projectTask.update({ where: { id: second.id }, data: { status: 'COMPLETED' } });
    const approved = await app.inject({
      method: 'POST', url: `${path}/approve-milestone`, payload: { confirmed: true, sha },
    });
    assert.equal(approved.statusCode, 200, approved.body);
    assert.equal(merges, 1);
    const roadmap = (await prisma.team.findUniqueOrThrow({ where: { id: team.id } })).roadmap as { id: string; status: string }[];
    assert.equal(roadmap.find(stage => stage.id === 'task-graph')?.status, 'APPROVED');
  });
  assert.equal(create.statusCode, 201, create.body);
  const stageId = create.json().stage.id as string;
  assert.equal(create.json().stage.number, 2);
  state = await get();
  assert.equal(state.sourceStages[1].hasStart, false);
  const place = await app.inject({
    method: 'POST', url: `${path}/source-stages/${stageId}/start`,
    payload: { version: state.version, position: { x: 700, y: 200 } },
  });
  assert.equal(place.statusCode, 201, place.body);
  const secondStart = place.json().start.id as string;
  state = await get();
  const duplicate = await app.inject({
    method: 'POST', url: `${path}/source-stages/${stageId}/start`,
    payload: { version: state.version, position: { x: 800, y: 200 } },
  });
  assert.equal(duplicate.statusCode, 409);
  const reorder = await app.inject({
    method: 'PATCH', url: `${path}/source-stages/${stageId}`,
    payload: { version: state.version, title: 'Drugi etap', description: 'Opis', number: 1, color: '#E0A444' },
  });
  assert.equal(reorder.statusCode, 200, reorder.body);
  state = await get();
  assert.deepEqual(state.sourceStages.map((stage: { number: number; title: string }) => [stage.number, stage.title]), [[1, 'Drugi etap'], [2, 'Etap 1']]);
  const comments = [{ id: 'comment-test', text: 'Grupa', color: '#E0A444', x: 50, y: 50, width: 700, height: 300 }];
  const saved = await app.inject({
    method: 'PUT', url: `${path}/task-graph`,
    payload: {
      version: state.taskGraphVersion,
      positions: [
        { taskId: start.id, x: 50, y: 50 },
        { taskId: secondStart, x: 700, y: 200 },
        { taskId: task.id, x: 900, y: 200 },
      ],
      connections: [{ sourceTaskId: secondStart, sourcePort: 'Start', targetTaskId: task.id, targetPort: 'in' }],
      comments,
    },
  });
  assert.equal(saved.statusCode, 200, saved.body);
  state = await get();
  assert.deepEqual(state.sourceCanvasComments, comments);
  assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: task.id } })).milestoneId, stageId);
  assert.equal(state.sourceGraphTasks.find((item: { id: string }) => item.id === task.id).prerequisites[0].dependsOnTaskId, secondStart);
  const shared = await app.inject({
    method: 'PUT', url: `${path}/task-graph`,
    payload: {
      version: state.taskGraphVersion,
      positions: [
        { taskId: start.id, x: 50, y: 50 },
        { taskId: secondStart, x: 700, y: 200 },
        { taskId: task.id, x: 900, y: 200 },
      ],
      connections: [
        { sourceTaskId: start.id, sourcePort: 'Start', targetTaskId: task.id, targetPort: 'in' },
        { sourceTaskId: secondStart, sourcePort: 'Start', targetTaskId: task.id, targetPort: 'in' },
      ],
      comments: [],
    },
  });
  assert.equal(shared.statusCode, 409);
  state = await get();
  assert.deepEqual(state.sourceCanvasComments, comments);
  assert.equal(state.sourceGraphTasks.find((item: { id: string }) => item.id === task.id).prerequisites.length, 1);
  const stale = await app.inject({
    method: 'PATCH', url: `${path}/source-stages/${stageId}`,
    payload: { version: '2020-01-01T00:00:00.000Z', title: 'Stale', description: '', number: 1, color: '#E0A444' },
  });
  assert.equal(stale.statusCode, 409);
});
