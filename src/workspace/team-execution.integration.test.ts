import assert from 'node:assert/strict';
import test from 'node:test';
import Fastify from 'fastify';
import { randomUUID } from 'node:crypto';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import { encryptSecret } from '../security/secrets.ts';
import { ApiError } from '../http/errors.ts';
import { copilotCapabilities, type CopilotProvider } from '../github/copilot-provider.ts';
import { registerTeamExecution } from './team-execution.ts';
import { executionDataSchema } from './team-execution-state.ts';
import { botProfileFingerprint } from './bot-metrics.ts';

test('persistent remote team: leader plans, owner gates, test integration, real deployment and exact-SHA main approval', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' || new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable workspace integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  const user = await prisma.user.create({
    data: {
      displayName: `Coordinator fixture ${randomUUID()}`,
      workspaceAutomation: { automaticMerge: true, automaticCheckpoints: true },
    },
  });
  const key = Buffer.alloc(32, 7).toString('base64url');
  const account = await prisma.gitHubAccount.create({ data: { userId: user.id, githubUserId: randomUUID(), login: 'fixture', encryptedAccessToken: encryptSecret('synthetic-team-token', key), scopes: ['repo'] } });
  const project = await prisma.project.create({ data: { userId: user.id, name: 'Coordinator fixture', repository: 'fixture/coordinator', defaultBranch: 'main', mainGithubAccountId: account.id, brief: 'Build a working application.' } });
  const team = await prisma.team.create({ data: { userId: user.id, projectId: project.id, name: `Team ${randomUUID()}` } });
  const botData = { userId: user.id, projectId: project.id, repositoryId: '123', repository: 'fixture/coordinator', defaultBranch: 'main', systemPrompt: 'Use tested increments.' };
  const leader = await prisma.bot.create({ data: { ...botData, name: 'Leader' } });
  const definition = await prisma.botDefinition.create({
    data: {
      userId: user.id,
      name: 'Documented developer',
      role: 'Modelarz 3D',
      description: 'Uses prepared skill references.',
      systemPrompt: 'Use tested increments.',
      skills: ['Blender', 'Modelowanie low-poly'],
      template: {
        version: 1,
        knowledgeVersion: '1.0.0',
        roleId: '3d-modeler',
        headSkillId: 'blender',
        handSkillId: 'low-poly-modeling',
        language: 'pl',
        communicationStyle: 'Rzeczowy',
        autonomy: 'SUPERVISED',
        permissions: [],
        requiredTools: [],
        knowledgePackages: ['role:3d-modeler', 'skill:blender', 'skill:low-poly-modeling'],
        avatar: 'smart_toy',
      },
    },
  });
  const developer = await prisma.bot.create({
    data: { ...botData, definitionId: definition.id, name: 'Developer' },
  });
  const root = await prisma.teamBot.create({ data: { teamId: team.id, botId: leader.id } });
  await prisma.teamBot.create({ data: { teamId: team.id, botId: developer.id, parentId: root.id } });
  const manualTask = await prisma.projectTask.create({
    data: {
      userId: user.id,
      projectId: project.id,
      teamId: team.id,
      botId: developer.id,
      title: 'Build ccc-preview workflow',
      description: 'Manual parent task and its children must remain intact.',
    },
  });
  const manualPrerequisite = await prisma.projectTask.create({
    data: {
      userId: user.id,
      projectId: project.id,
      teamId: team.id,
      botId: developer.id,
      title: 'Reviewed application migration',
      description: 'A separate manual task that remains a prerequisite.',
    },
  });
  const manualSubtask = await prisma.projectTask.create({
    data: {
      userId: user.id,
      projectId: project.id,
      teamId: team.id,
      botId: developer.id,
      parentTaskId: manualTask.id,
      subtaskNumber: 1,
      title: 'Manual preview verification',
      description: 'Keep this manually authored subtask unchanged.',
    },
  });
  await prisma.taskDependency.create({
    data: {
      taskId: manualSubtask.id,
      dependsOnTaskId: manualPrerequisite.id,
    },
  });
  const mainSha = 'a'.repeat(40);
  const testBranch = `ccc/test-${project.id}`;
  const refs = new Map([['main', mainSha]]);
  const pulls = new Map<number, { number: number; html_url: string; state: string; draft: boolean; merged?: boolean; head: { ref: string; sha: string }; base: { ref: string } }>();
  const merges: string[] = [];
  const submittedTasks = new Map<string, { prompt: string; branch: string; createdAt: string }>();
  let launched = 0;
  let lostTaskId = '';
  let taskStatusReads = 0;
  let outsideHours = false;
  let simulateLostSubmission = false;
  let hideSubmittedTasks = false;
  let simulateLostMerge = false;
  let roadmapMode = false;
  let planRequestId: string | undefined;
  let workflowOk = true;
  let deploymentOk = true;
  let requestSha = 'e'.repeat(40);
  let workflowContent = 'name: Preview\non: push\njobs: {}';
  const jsonFile = (json: unknown) => ({ sha: 'f'.repeat(40), encoding: 'base64', content: Buffer.from(JSON.stringify(json)).toString('base64') });
  const fetcher: typeof fetch = async (value, init) => {
    assert.equal(new Headers(init?.headers).get('authorization'), 'Bearer synthetic-team-token');
    const url = new URL(String(value));
    const path = url.pathname.replace('/repos/fixture/coordinator', '');
    const body = init?.body ? JSON.parse(String(init.body)) : null;
    if (path.startsWith('/git/ref/heads/')) {
      const ref = decodeURIComponent(path.slice('/git/ref/heads/'.length));
      return refs.has(ref) ? Response.json({ object: { sha: refs.get(ref) } }) : Response.json({}, { status: 404 });
    }
    if (path.startsWith('/compare/')) {
      const [base, head] = path.slice('/compare/'.length).split('...');
      const identical = refs.get(decodeURIComponent(head!)) === refs.get(decodeURIComponent(base!));
      return Response.json({
        status: identical ? 'identical' : 'ahead',
        ahead_by: identical ? 0 : 1,
      });
    }
    if (path === '/git/refs') {
      refs.set(body.ref.replace('refs/heads/', ''), body.sha);
      return Response.json({ ref: body.ref }, { status: 201 });
    }
    if (path === '/contents/.ccc/team-plan.json') return Response.json(jsonFile({
      requestId: planRequestId,
      summary: 'Build configuration, application increment and deployment.',
      tasks: [
        { key: 'build', botId: developer.id, title: 'Build ccc-preview workflow', description: 'Implement the real build, tests and deployment configuration, with evidence.', dependsOn: [], approval: 'leader' },
        { key: 'build-implementation', parentKey: 'build', botId: developer.id, title: 'Implement the preview workflow', description: 'Implement the real preview workflow, build verification, deployment evidence and documented startup.', dependsOn: [], approval: 'leader' },
        { key: 'migration', botId: developer.id, title: 'Reviewed application migration', description: 'Implement the owner-approved application increment and verify the full migration.', dependsOn: ['build-implementation'], approval: roadmapMode ? 'leader' : 'owner' },
      ],
    }));
    if (path.startsWith('/contents/.ccc/reviews/')) {
      const itemKey = path.split('/').at(-1)!.replace('.json', '');
      const pull = [...pulls.values()].at(-1)!;
      const reviewedSha = roadmapMode
        ? refs.get(url.searchParams.get('ref') ?? '') ?? pull.head.sha
        : pull.head.sha;
      return Response.json(jsonFile({ sha: reviewedSha, decision: roadmapMode || itemKey.startsWith('build') ? 'approve' : 'owner', reason: 'Reviewed actual diff and successful tests for the exact SHA.' }));
    }
    if (path === '/pulls' && init?.method === 'POST') {
      const number = pulls.size + 1;
      const pull = { number, html_url: `https://github.com/fixture/coordinator/pull/${number}`, state: 'open', draft: false, head: { ref: body.head, sha: refs.get(body.head)! }, base: { ref: body.base } };
      pulls.set(number, pull); return Response.json(pull, { status: 201 });
    }
    if (path === '/pulls') return Response.json([...pulls.values()].filter(pull => (url.searchParams.get('state') === 'all' || pull.state === (url.searchParams.get('state') ?? 'open')) && (!url.searchParams.get('head') || `fixture:${pull.head.ref}` === url.searchParams.get('head')) && (!url.searchParams.get('base') || pull.base.ref === url.searchParams.get('base'))));
    if (/^\/pulls\/\d+$/.test(path)) return Response.json(pulls.get(Number(path.split('/')[2])));
    if (/^\/pulls\/\d+\/merge$/.test(path)) {
      const pull = pulls.get(Number(path.split('/')[2]))!;
      assert.equal(body.sha, pull.head.sha);
      merges.push(pull.base.ref); pull.state = 'closed'; refs.set(pull.base.ref, pull.head.sha);
      pull.merged = true;
      if (simulateLostMerge) throw new TypeError('Synthetic lost merge response');
      return Response.json({ merged: true, sha: pull.head.sha });
    }
    if (path.endsWith('/check-runs')) return Response.json({ check_runs: [{ status: 'completed', conclusion: 'success' }] });
    if (path.endsWith('/status')) return Response.json({ statuses: [] });
    if (path.startsWith('/compare/')) return Response.json({ status: 'ahead' });
    if (path.endsWith('/contents/.github/workflows/ccc-preview.yml')) return Response.json({ encoding: 'base64', content: Buffer.from(workflowContent).toString('base64'), sha: 'f'.repeat(40) });
    if (path === '/contents/.ccc/preview-request.json' && init?.method === 'PUT') {
      refs.set(testBranch, requestSha); return Response.json({ commit: { sha: requestSha } }, { status: 201 });
    }
    if (path === '/contents/.ccc/preview-request.json') return Response.json({}, { status: 404 });
    if (path.startsWith('/contents/')) return Response.json({}, { status: 404 });
    if (path === '/actions/runs') return Response.json({ workflow_runs: [{ id: 101, head_sha: requestSha, status: 'completed', conclusion: workflowOk ? 'success' : 'failure', html_url: 'https://github.com/fixture/coordinator/actions/runs/101', path: '.github/workflows/ccc-preview.yml' }] });
    if (path === '/deployments') return Response.json(deploymentOk ? [{ id: 202, sha: requestSha }] : []);
    if (path === '/deployments/202/statuses') return Response.json([{ state: 'success', environment_url: 'https://fixture.github.io/coordinator/' }]);
    throw new Error(`Unexpected GitHub request ${init?.method ?? 'GET'} ${path}`);
  };
  const provider: CopilotProvider = {
    capabilities: copilotCapabilities,
    launchTask: async input => {
      launched++;
      const taskId = `remote-${launched}`;
      const createdAt = new Date().toISOString();
      submittedTasks.set(taskId, {
        prompt: input.prompt,
        branch: input.headBranch!,
        createdAt,
      });
      if (simulateLostSubmission) {
        lostTaskId = taskId;
        throw new TypeError('Synthetic lost submission response');
      }
      assert.equal(input.baseBranch, testBranch);
      assert.ok(input.headBranch?.startsWith('ccc/'));
      assert.ok(input.prompt.includes('Nie scalaj PR ani nie pushuj do main'));
      if (input.headBranch === `ccc/bot-${developer.id}`) {
        assert.match(input.prompt, /Pakiety: role:3d-modeler, skill:blender, skill:low-poly-modeling/);
        assert.match(input.prompt, /Pakiet skilla: low-poly-modeling/);
      }
      if (input.prompt.includes('"requestId"')) planRequestId = input.prompt.match(/"requestId":"([a-f0-9-]+)"/)?.[1];
      if (roadmapMode) {
        assert.match(input.headBranch!, /^ccc\/roadmap-/);
        if (!input.prompt.includes('Przeprowadź review')) {
          refs.set(input.headBranch!, '7'.repeat(40));
          const current = [...pulls.values()].find(pull => pull.head.ref === input.headBranch && pull.state === 'open');
          if (current) current.head.sha = refs.get(input.headBranch!)!;
          else {
            const number = pulls.size + 1;
            pulls.set(number, { number, html_url: `https://github.com/fixture/coordinator/pull/${number}`, state: 'open', draft: false, head: { ref: input.headBranch!, sha: refs.get(input.headBranch!)! }, base: { ref: testBranch } });
          }
        }
      }
      if (input.headBranch === `ccc/bot-${developer.id}`) {
        const head = launched === 2 ? 'b'.repeat(40) : 'c'.repeat(40);
        refs.set(input.headBranch, head);
        const number = pulls.size + 1;
        pulls.set(number, { number, html_url: `https://github.com/fixture/coordinator/pull/${number}`, state: 'open', draft: false, head: { ref: input.headBranch, sha: head }, base: { ref: testBranch } });
      }
      return { id: taskId, state: 'queued', created_at: createdAt };
    },
    findTasksForRecovery: async input => [...submittedTasks.entries()]
      .filter(([, task]) =>
        !hideSubmittedTasks &&
        task.branch === input.headBranch &&
        (!input.marker || task.prompt.includes(input.marker)) &&
        Date.parse(task.createdAt) >= Date.parse(input.createdAfter),
      )
      .map(([taskId, task]) => ({
        id: taskId,
        state: 'in_progress' as const,
        created_at: task.createdAt,
        sessions: [{
          id: `session-${taskId}`,
          state: 'in_progress' as const,
          created_at: task.createdAt,
          head_ref: task.branch,
          prompt: task.prompt,
        }],
      })),
    getTask: async input => {
      taskStatusReads++;
      const submitted = submittedTasks.get(input.taskId);
      return {
        id: input.taskId, state: 'completed',
        ...(submitted ? {
          created_at: submitted.createdAt,
          sessions: [{
            id: 'verified-session',
            state: 'completed' as const,
            head_ref: submitted.branch,
            created_at: submitted.createdAt,
            prompt: submitted.prompt,
          }],
        } : {}),
      };
    },
  };
  const app = Fastify();
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ error: { code: error.code, message: error.message } });
    throw error;
  });
  const controller = registerTeamExecution(app, {
    prisma, fetcher, copilotProvider: provider, encryptionKey: () => key,
    assertStart: async () => {
      if (outsideHours) {
        throw new ApiError(409, 'OUTSIDE_WORK_WINDOW', 'Kalendarz zamknął okno pracy.');
      }
    },
    authenticate: async request => request.headers['x-fixture-user'] === 'other' ? 'other-user' : user.id,
  }, false);
  context.after(async () => { await controller.stop(); await app.close(); await prisma.$disconnect(); });
  const path = `/api/workspace/teams/${team.id}/execution`;
  const post = (action: string, payload: Record<string, unknown> = {}) => app.inject({ method: 'POST', url: `${path}/${action}`, payload });
  assert.equal((await app.inject({ url: path })).json().execution, null);
  assert.equal(launched, 0);
  const startRequestKey = randomUUID();
  const simultaneousStarts = await Promise.all([
    post('start', { requestKey: startRequestKey }),
    post('start', { requestKey: startRequestKey }),
  ]);
  assert.deepEqual(simultaneousStarts.map(result => result.statusCode), [202, 202]);
  const start = simultaneousStarts.find(result => result.statusCode === 202);
  assert.ok(start, simultaneousStarts.map(result => result.body).join('\n'));
  const id = start.json().executionId;
  assert.ok(simultaneousStarts.every(result => result.json().executionId === id));
  assert.equal((await post('start', { requestKey: startRequestKey })).json().executionId, id);
  const reusedKey = await post('start', { requestKey: startRequestKey, parallelism: 3 });
  assert.equal(reusedKey.statusCode, 409);
  assert.equal(reusedKey.json().error.code, 'TEAM_START_KEY_REUSED');
  assert.equal((await post('start')).statusCode, 409);
  const data = async () => executionDataSchema.parse((await prisma.teamExecution.findUniqueOrThrow({ where: { id } })).data);
  await controller.tick(id);
  assert.equal((await data()).phase, 'PLANNING');
  assert.equal((await data()).calendarClosed, false);
  assert.ok(await prisma.botMessage.findFirst({
    where: { eventKey: `${id}:calendar:initial`, recipientBotId: leader.id },
  }));
  outsideHours = true;
  const readsBeforeClosedWindow = taskStatusReads;
  const launchesBeforeClosedWindow = launched;
  await controller.tick(id);
  const waiting = await data();
  assert.equal(waiting.phase, 'PLANNING');
  assert.equal(waiting.calendarClosed, true);
  assert.match(waiting.waitingReason!, /do następnego okna/);
  assert.equal(taskStatusReads, readsBeforeClosedWindow);
  assert.equal(launched, launchesBeforeClosedWindow);
  assert.equal(await prisma.notification.count({
    where: { userId: user.id, type: 'TEAM_WORK_WINDOW_WAITING' },
  }), 1);
  assert.ok(await prisma.botMessage.findFirst({
    where: {
      eventKey: `${id}:calendar:${waiting.calendarTransitionCount}`,
      recipientBotId: leader.id,
    },
  }));
  await controller.tick(id);
  assert.equal(await prisma.notification.count({
    where: { userId: user.id, type: 'TEAM_WORK_WINDOW_WAITING' },
  }), 1);
  outsideHours = false;
  await controller.tick(id);
  assert.equal((await data()).calendarClosed, false);
  assert.equal(taskStatusReads, readsBeforeClosedWindow + 1);
  assert.equal(await prisma.notification.count({
    where: { userId: user.id, type: 'TEAM_CALENDAR_OPENED' },
  }), 1);
  await controller.tick(id);
  assert.equal((await data()).items.length, 2);
  assert.equal((await data()).items[1]?.approval, 'owner');
  const preservedManualTask = await prisma.projectTask.findUniqueOrThrow({
    where: { id: manualTask.id },
  });
  const preservedManualSubtask = await prisma.projectTask.findUniqueOrThrow({
    where: { id: manualSubtask.id },
  });
  const executionPlan = await data();
  const plannedSubtask = await prisma.projectTask.findUniqueOrThrow({
    where: { id: executionPlan.items[0]!.taskId },
  });
  const plannedParent = await prisma.projectTask.findUniqueOrThrow({
    where: { id: plannedSubtask.parentTaskId! },
  });
  assert.equal(preservedManualTask.description, 'Manual parent task and its children must remain intact.');
  assert.equal(preservedManualTask.botId, developer.id);
  assert.equal(preservedManualSubtask.parentTaskId, manualTask.id);
  assert.equal(preservedManualSubtask.description, 'Keep this manually authored subtask unchanged.');
  assert.equal(plannedParent.title, 'Build ccc-preview workflow');
  assert.equal(plannedSubtask.title, 'Implement the preview workflow');
  assert.equal(plannedSubtask.subtaskNumber, 1);
  assert.equal(plannedSubtask.parentTaskId, plannedParent.id);
  assert.notEqual(executionPlan.items[1]?.taskId, manualPrerequisite.id);
  assert.ok(await prisma.taskDependency.findUnique({
    where: {
      taskId_dependsOnTaskId: {
        taskId: manualSubtask.id,
        dependsOnTaskId: manualPrerequisite.id,
      },
    },
  }));
  assert.notEqual(executionPlan.items[0]?.taskId, manualTask.id);
  await controller.tick(id); await controller.tick(id); await controller.tick(id);
  assert.deepEqual(merges, [testBranch]);
  assert.equal(refs.get('main'), mainSha);
  await controller.tick(id);
  const ownerGate = (await data()).items[1]!;
  assert.equal(ownerGate.state, 'OWNER_REVIEW');
  assert.equal((await app.inject({ method: 'POST', url: `${path}/approve-task`, headers: { 'x-fixture-user': 'other' }, payload: { key: ownerGate.key } })).statusCode, 404);
  assert.equal((await post('approve-task', { key: ownerGate.key })).statusCode, 200);
  await controller.tick(id); await controller.tick(id); await controller.tick(id);
  const reviewed = (await data()).items[1]!;
  assert.equal(reviewed.state, 'OWNER_REVIEW');
  assert.equal((await post('approve-task', { key: reviewed.key, sha: 'd'.repeat(40) })).statusCode, 409);
  assert.equal((await post('approve-task', { key: reviewed.key, sha: reviewed.headSha })).statusCode, 200);
  await controller.tick(id);
  assert.equal((await data()).phase, 'READY');
  assert.equal((await prisma.projectTask.findUniqueOrThrow({
    where: { id: plannedParent.id },
  })).status, 'COMPLETED');
  const attempts = await prisma.teamExecutionAttempt.findMany({
    where: { executionId: id },
    orderBy: [{ taskId: 'asc' }, { attemptNumber: 'asc' }],
  });
  assert.equal(attempts.length, 2);
  assert.ok(attempts.every(attempt =>
    attempt.attemptNumber === 1 &&
    attempt.prompt.includes('CCC recovery marker:') &&
    /^[a-f0-9]{40}$/.test(attempt.baseSha) &&
    /^[a-f0-9]{40}$/.test(attempt.resultSha ?? '') &&
    attempt.status === 'COMPLETED' &&
    attempt.reviewPrompt?.includes('CCC recovery marker:') &&
    ['approve', 'owner'].includes(attempt.reviewDecision ?? '') &&
    attempt.reviewReason?.length,
  ));
  assert.equal((await post('release', { sha: refs.get(testBranch), confirmed: true })).statusCode, 409);
  const preview = await post('preview');
  assert.equal(preview.statusCode, 200, preview.body);
  await controller.tick(id);
  assert.equal((await data()).preview?.success, true);
  assert.equal((await data()).preview?.url, 'https://fixture.github.io/coordinator/');
  refs.set(testBranch, 'd'.repeat(40));
  assert.equal((await post('release', { sha: requestSha, confirmed: true })).statusCode, 409);
  refs.set(testBranch, requestSha);
  const release = await post('release', { sha: requestSha, confirmed: true });
  assert.equal(release.statusCode, 200, release.body);
  assert.equal((await data()).phase, 'RELEASED');
  assert.equal(refs.get('main'), requestSha);
  assert.deepEqual(merges, [testBranch, testBranch, 'main']);
  const checkpoints = await prisma.projectCheckpoint.findMany({
    where: { projectId: project.id },
    orderBy: { createdAt: 'asc' },
  });
  assert.equal(checkpoints.length, 2);
  assert.ok(checkpoints.every(checkpoint => checkpoint.progressStage === 'IMPLEMENTATION'));
  assert.equal(launched, 5);
  // A build without a deployed application must never unlock main.
  const saved = await data();
  saved.phase = 'READY'; saved.preview = undefined;
  await prisma.teamExecution.update({ where: { id }, data: { state: 'READY', data: JSON.parse(JSON.stringify(saved)) } });
  deploymentOk = false; requestSha = '9'.repeat(40);
  assert.equal((await post('preview')).statusCode, 200);
  await controller.tick(id);
  assert.equal((await data()).phase, 'ERROR');
  assert.match((await data()).error!, /PREVIEW_DEPLOYMENT_MISSING/);
  assert.equal((await post('release', { sha: requestSha, confirmed: true })).statusCode, 409);
  workflowOk = false; deploymentOk = true; requestSha = '8'.repeat(40);
  assert.equal((await post('preview')).statusCode, 200);
  await controller.tick(id);
  assert.match((await data()).error!, /PREVIEW_BUILD_FAILED/);
  assert.equal((await post('stop')).statusCode, 200);
  const secondStart = await post('start');
  assert.equal(secondStart.statusCode, 202, secondStart.body);
  simulateLostSubmission = true;
  const secondId = secondStart.json().executionId;
  await controller.tick(secondId);
  const uncertain = executionDataSchema.parse((await prisma.teamExecution.findUniqueOrThrow({ where: { id: secondId } })).data);
  assert.equal(uncertain.phase, 'ERROR');
  assert.equal(uncertain.uncertain, true);
  const secondData = async () => executionDataSchema.parse((await prisma.teamExecution.findUniqueOrThrow({ where: { id: secondId } })).data);
  const legacyUncertain = await secondData();
  const recoveryMarker = legacyUncertain.leaderSubmissionMarker;
  const recoveryStartedAt = legacyUncertain.leaderSubmissionStartedAt;
  delete legacyUncertain.leaderSubmissionMarker;
  delete legacyUncertain.leaderSubmissionStartedAt;
  await prisma.teamExecution.update({
    where: { id: secondId },
    data: { data: JSON.parse(JSON.stringify(legacyUncertain)) },
  });
  const beforeRetry = launched;
  assert.equal((await post('resume')).statusCode, 409);
  assert.equal((await post('stop')).statusCode, 200);
  assert.equal((await post('start')).statusCode, 409);
  hideSubmittedTasks = true;
  assert.equal((await post('reconcile', { key: 'leader' })).statusCode, 409);
  assert.equal((await secondData()).uncertain, true);
  assert.equal(launched, beforeRetry);
  hideSubmittedTasks = false;
  assert.equal((await post('reconcile', { key: 'leader' })).statusCode, 409);
  const unmarkedData = await secondData();
  assert.equal(unmarkedData.uncertain, true);
  await prisma.teamExecution.update({
    where: { id: secondId },
    data: { data: JSON.parse(JSON.stringify({
      ...unmarkedData,
      leaderSubmissionMarker: recoveryMarker,
      leaderSubmissionStartedAt: recoveryStartedAt,
    })) },
  });
  const reconciled = await post('reconcile', { key: 'leader' });
  assert.equal(reconciled.statusCode, 200, reconciled.body);
  assert.equal(launched, beforeRetry);
  const restored = executionDataSchema.parse((await prisma.teamExecution.findUniqueOrThrow({ where: { id: secondId } })).data);
  assert.equal(restored.leaderTaskId, lostTaskId);
  assert.equal(restored.phase, 'PLANNING');
  assert.equal(restored.uncertain, false);
  assert.equal((await post('stop')).statusCode, 200);
  simulateLostSubmission = false;
  const thirdStart = await post('start');
  assert.equal(thirdStart.statusCode, 202, thirdStart.body);
  const thirdId = thirdStart.json().executionId;
  const thirdData = async () => executionDataSchema.parse((await prisma.teamExecution.findUniqueOrThrow({ where: { id: thirdId } })).data);
  await controller.tick(thirdId);
  await controller.tick(thirdId);
  await controller.tick(thirdId);
  const plannedThird = await thirdData();
  assert.ok(plannedThird.items.some(item => item.state === 'PENDING'), JSON.stringify({
    phase: plannedThird.phase, items: plannedThird.items.map(({ key, state }) => ({ key, state })),
  }));
  simulateLostSubmission = true;
  await controller.tick(thirdId);
  const thirdUncertain = await thirdData();
  assert.equal(thirdUncertain.uncertain, true);
  const thirdItem = thirdUncertain.items.find(item => item.state === 'SUBMITTING');
  assert.ok(thirdItem, JSON.stringify({
    phase: thirdUncertain.phase, uncertain: thirdUncertain.uncertain,
    items: thirdUncertain.items.map(({ key, state, taskIdExternal }) => ({ key, state, taskIdExternal })),
  }));
  const lostThirdTaskId = lostTaskId;
  hideSubmittedTasks = true;
  const beforeSafeRetry = launched;
  const developerLaunchesBeforeSafeRetry = [...submittedTasks.values()]
    .filter(task => task.branch === `ccc/bot-${developer.id}`).length;
  assert.equal((await post('reconcile', { key: thirdItem.key, confirmNoTask: true })).statusCode, 409);
  const recentAttempt = await thirdData();
  assert.equal(recentAttempt.uncertain, true);
  assert.equal(launched, beforeSafeRetry);
  const staleAttempt = await thirdData();
  const staleItem = staleAttempt.items.find(item => item.key === thirdItem.key)!;
  staleItem.submissionStartedAt = new Date(Date.now() - 11 * 60_000).toISOString();
  delete staleItem.taskIdExternal;
  await prisma.teamExecution.update({
    where: { id: thirdId },
    data: { data: JSON.parse(JSON.stringify(staleAttempt)) },
  });
  submittedTasks.delete(lostThirdTaskId);
  refs.set(staleItem.branch, 'f'.repeat(40));
  const changedBranch = await post('reconcile', { key: staleItem.key, confirmNoTask: true });
  assert.equal(changedBranch.statusCode, 409);
  assert.equal((await thirdData()).uncertain, true);
  const baseBranch = staleAttempt.leaderProvider === 'OPENAI'
    ? staleAttempt.leaderBranch
    : staleAttempt.testBranch;
  refs.set(staleItem.branch, refs.get(baseBranch)!);
  pulls.set(999, {
    number: 999,
    html_url: 'https://github.com/fixture/coordinator/pull/999',
    state: 'closed',
    draft: false,
    head: { ref: staleItem.branch, sha: refs.get(staleItem.branch)! },
    base: { ref: baseBranch },
  });
  const existingPull = await post('reconcile', { key: staleItem.key, confirmNoTask: true });
  assert.equal(existingPull.statusCode, 409);
  assert.equal((await thirdData()).uncertain, true);
  pulls.delete(999);
  for (const [number, pull] of pulls) {
    if (pull.head.ref === staleItem.branch) pulls.delete(number);
  }
  const confirmedNoTask = await post('reconcile', { key: staleItem.key, confirmNoTask: true });
  assert.equal(confirmedNoTask.statusCode, 200, confirmedNoTask.body);
  const safeToRetry = await thirdData();
  assert.equal(safeToRetry.uncertain, false);
  assert.equal(safeToRetry.items.find(item => item.key === staleItem.key)?.state, 'PENDING');
  const notSubmitted = await prisma.teamExecutionAttempt.findFirstOrThrow({
    where: { executionId: thirdId, itemKey: staleItem.key },
  });
  assert.equal(notSubmitted.attemptNumber, 1);
  assert.equal(notSubmitted.status, 'NOT_SUBMITTED');
  assert.ok(notSubmitted.finishedAt);
  assert.ok(notSubmitted.prompt.includes('CCC recovery marker:'));
  assert.equal((await post('stop')).statusCode, 200);
  simulateLostSubmission = false;
  hideSubmittedTasks = false;
  await prisma.bot.update({
    where: { id: developer.id },
    data: {
      automation: {
        botTemplate: {
          roleId: '3d-modeler',
          headSkillIds: [],
          handSkillIds: [],
        },
      },
    },
  });
  const automaticStart = await post('start');
  assert.equal(automaticStart.statusCode, 202, automaticStart.body);
  const safeRetryId = automaticStart.json().executionId as string;
  assert.notEqual(safeRetryId, thirdId);
  const safeRetryData = async () => executionDataSchema.parse(
    (await prisma.teamExecution.findUniqueOrThrow({ where: { id: safeRetryId } })).data,
  );
  let preflightFailure = await safeRetryData();
  for (let attempt = 0; preflightFailure.phase !== 'ERROR' && attempt < 5; attempt++) {
    await controller.tick(safeRetryId);
    preflightFailure = await safeRetryData();
  }
  assert.equal(preflightFailure.phase, 'ERROR');
  assert.equal(preflightFailure.uncertain, false);
  assert.match(preflightFailure.error ?? '', /BOT_KNOWLEDGE_TEMPLATE_INVALID/);
  assert.equal(preflightFailure.items.find(item => item.key === staleItem.key)?.state, 'PENDING');
  assert.equal([...submittedTasks.values()]
    .filter(task => task.branch === `ccc/bot-${developer.id}`).length, developerLaunchesBeforeSafeRetry);
  await prisma.bot.update({ where: { id: developer.id }, data: { automation: {} } });
  assert.equal((await post('resume')).statusCode, 200);
  await controller.tick(safeRetryId);
  const relaunched = await safeRetryData();
  assert.equal([...submittedTasks.values()]
    .filter(task => task.branch === `ccc/bot-${developer.id}`).length, developerLaunchesBeforeSafeRetry + 1);
  assert.equal(relaunched.items.find(item => item.key === staleItem.key)?.state, 'RUNNING');
  assert.ok(relaunched.items.find(item => item.key === staleItem.key)?.taskIdExternal);
  assert.equal((await post('stop')).statusCode, 200);
  roadmapMode = true;
  const roadmapPath = `/api/workspace/teams/${team.id}/roadmap`;
  const version = (await app.inject({ url: roadmapPath })).json().version;
  const roadmap = [{ id: 'login', title: 'Ekran logowania', description: 'Working login flow with validation and handoffs.', dueDate: '2026-11-15', fields: { priority: 'High' }, status: 'PLANNED' }];
  const savedRoadmap = await app.inject({ method: 'PUT', url: roadmapPath, payload: { version, roadmap } });
  assert.equal(savedRoadmap.statusCode, 200, savedRoadmap.body);
  assert.equal((await post('start')).statusCode, 409);
  const milestoneStart = await post('start', { milestoneId: 'login' });
  assert.equal(milestoneStart.statusCode, 202, milestoneStart.body);
  const milestoneId = milestoneStart.json().executionId;
  const milestoneData = async () => executionDataSchema.parse((await prisma.teamExecution.findUniqueOrThrow({ where: { id: milestoneId } })).data);
  await controller.tick(milestoneId); await controller.tick(milestoneId);
  const planned = await milestoneData();
  assert.ok(planned.items.every(item => item.branch === planned.leaderBranch && item.approval === 'leader'));
  const priorMerges = merges.length;
  // Both workers and the leader reuse exactly one branch; no per-task merge or owner approval.
  for (let index = 0; index < 7; index++) await controller.tick(milestoneId);
  const ready = await milestoneData();
  assert.equal(ready.phase, 'READY', JSON.stringify(ready));
  assert.ok(ready.items.every(item => item.state === 'COMPLETED'));
  assert.equal(merges.length, priorMerges);
  const feedbackTask = ready.items[0]!;
  const metricBeforeFeedback = await prisma.botProfileMetric.findUniqueOrThrow({
    where: { fingerprint: botProfileFingerprint(definition.template)! },
  });
  await prisma.botMessage.create({
    data: {
      botId: developer.id,
      teamId: team.id,
      executionId: milestoneId,
      taskId: feedbackTask.taskId,
      role: 'ASSISTANT',
      status: 'SENT',
      content: 'token=ghp_abcdefghijklmnopqrstuvwxyz123456',
    },
  });
  const submittedFeedback = await post('feedback', {
    feedback: [{
      taskId: feedbackTask.taskId,
      rating: 'DOWN',
      reason: 'Wynik nie spełnia kryteriów akceptacji.',
    }],
  });
  assert.equal(submittedFeedback.statusCode, 200, submittedFeedback.body);
  const storedFeedback = await prisma.botTaskFeedback.findUniqueOrThrow({
    where: { taskId_botId: { taskId: feedbackTask.taskId, botId: developer.id } },
  });
  assert.equal(storedFeedback.rating, 'DOWN');
  assert.equal(storedFeedback.reason, 'Wynik nie spełnia kryteriów akceptacji.');
  assert.ok(JSON.stringify(storedFeedback.logs).includes('token=[REDACTED]'));
  assert.ok(!JSON.stringify(storedFeedback.logs).includes('ghp_'));
  assert.equal((await prisma.botProfileMetric.findUniqueOrThrow({
    where: { fingerprint: botProfileFingerprint(definition.template)! },
  })).negativeFeedbackCount, metricBeforeFeedback.negativeFeedbackCount + 1);
  assert.equal((await post('feedback', {
    feedback: [{ taskId: feedbackTask.taskId, rating: 'DOWN', reason: 'Za krótko' }],
  })).statusCode, 400);
  assert.equal((await post('approve-milestone', { sha: '6'.repeat(40), confirmed: true })).statusCode, 409);
  simulateLostMerge = true;
  const milestoneApproval = await post('approve-milestone', { sha: '7'.repeat(40), confirmed: true });
  assert.equal(milestoneApproval.statusCode, 502, milestoneApproval.body);
  assert.equal((await milestoneData()).uncertain, true);
  assert.equal((await post('resume')).statusCode, 409);
  simulateLostMerge = false;
  const reconcileMilestone = await post('reconcile', { key: 'milestone' });
  assert.equal(reconcileMilestone.statusCode, 200, reconcileMilestone.body);
  assert.equal(merges.length, priorMerges + 1);
  const roadmapAfter = (await app.inject({ url: roadmapPath })).json();
  assert.equal(roadmapAfter.roadmap[0].status, 'APPROVED');
  assert.equal((await milestoneData()).milestoneApproved, true);
  assert.equal((await post('start', { milestoneId: 'login' })).statusCode, 409);
  const tamper = await app.inject({ method: 'PUT', url: roadmapPath, payload: { version: roadmapAfter.version, roadmap: [{ ...roadmap[0], status: 'PLANNED' }] } });
  assert.equal(tamper.statusCode, 409);
  workflowContent = 'name: Application preview';
});
