import assert from 'node:assert/strict';
import test from 'node:test';
import { createHash, randomUUID } from 'node:crypto';
import Fastify from 'fastify';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import { encryptSecret } from '../security/secrets.ts';
import { ApiError } from '../http/errors.ts';
import { processNextAiAnalysis } from './worker.ts';
import { analysisModel } from './openai.ts';
import { reserveAiAnalysis } from './budget.ts';
import { applyTeamPlan, loadTeamAnalysisSource, prepareTeamAnalysis, teamPlanSchema } from './team-analysis.ts';
import { registerAnalysisRoutes } from './routes.ts';
import { assertSourceStageExecution, sourceStageFields } from '../workspace/team-execution-state.ts';

test('staged analysis saves a fine Road Map first and chains per-stage task batches with retry', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' || new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  const app = Fastify();
  context.after(async () => { await app.close(); await prisma.$disconnect(); });
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.status(error.statusCode).send({ code: error.code });
    throw error;
  });
  const key = Buffer.alloc(32, 5).toString('base64url');
  const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 1_000_000_000 } } } });
  const account = await prisma.gitHubAccount.create({ data: {
    userId: user.id, githubUserId: randomUUID(), login: 'staged',
    encryptedAccessToken: encryptSecret('synthetic-staged-token', key),
  } });
  const project = await prisma.project.create({ data: { userId: user.id, name: 'Staged planning fixture' } });
  const team = await prisma.team.create({ data: {
    userId: user.id, projectId: project.id, name: `Staged ${randomUUID()}`, roadmap: [],
  } });
  const botData = { userId: user.id, projectId: project.id, repositoryId: '1',
    repository: 'fixture/staged', defaultBranch: 'main', systemPrompt: 'Plan precisely.' };
  const leader = await prisma.bot.create({ data: { ...botData, name: 'Leader' } });
  const worker = await prisma.bot.create({ data: { ...botData, name: 'Fullstack developer' } });
  const root = await prisma.teamBot.create({ data: { teamId: team.id, botId: leader.id } });
  await prisma.teamBot.create({ data: { teamId: team.id, botId: worker.id, parentId: root.id } });

  const pdf = Buffer.from('%PDF-1.7\nSynthetic planning fixture');
  const contentHash = createHash('sha256').update(pdf).digest('hex');
  const encryptedContent = encryptSecret(pdf.toString('base64'), key);
  await prisma.workspaceFile.create({ data: {
    userId: user.id, projectId: project.id, filename: 'plan.pdf',
    sizeBytes: pdf.length, contentHash, encryptedContent,
  } });
  await prisma.document.create({ data: {
    projectId: project.id, filename: 'plan.pdf',
    versions: { create: {
      uploadedById: user.id, version: 1, contentHash, encryptedContent,
      sizeBytes: pdf.length, pageCount: 1,
      extractedText: 'Complete requirements: login, profile, shop and chat.',
    } },
  } });
  const materialSource = await loadTeamAnalysisSource(prisma, user.id, team.id);
  const materialRequest = await prepareTeamAnalysis(prisma, materialSource, key);
  const content = materialRequest.request.input.flatMap(message => message.content);
  assert.ok(!content.some(item => item.type === 'input_file'));
  const fullDocument = content.filter(item => item.type === 'input_text' && item.text.startsWith('Pełny odczytany tekst'));
  assert.equal(fullDocument.length, 1, 'A PDF stored as both file and document is sent once as full extracted text.');
  assert.ok(fullDocument[0]?.type === 'input_text' && fullDocument[0].text.includes('login, profile, shop and chat.'));
  const withoutText = {
    ...materialSource, documents: materialSource.documents.map(document => ({ ...document, extractedText: '' })),
  };
  const binaryRequest = await prepareTeamAnalysis(prisma, withoutText, key);
  assert.equal(binaryRequest.request.input.flatMap(message => message.content)
    .filter(item => item.type === 'input_file').length, 1,
  'A document without extracted text is retained as a binary file, once.');

  const features = ['login', 'profile', 'shop', 'chat'];
  const roles = ['projekt UI', 'grafika 2D', 'backend', 'frontend', 'testy'];
  const task = (taskKey: string, title: string, dependsOn: string[]) => ({
    key: taskKey, dependsOn, botId: worker.id, existingTaskId: null, requiredRole: 'Fullstack developer',
    assignmentWarning: null, title, description: 'Implement the isolated scope, document contracts and pass the acceptance tests.',
    priority: 'NORMAL', estimatedMinutes: 45, fileScopes: [], existingTaskIds: [],
    steps: ['Inspect the documented project context.', 'Implement and document the specific increment.'],
    acceptanceCriteria: ['The documented contract is implemented.', 'Failure states have passing regression tests.'],
    verification: ['Run targeted tests and attach results for this SHA.'],
  });
  const calls: { instructions: string; milestoneKeys: string[] }[] = [];
  let failNextBatch = false;
  const fetcher: typeof fetch = async (value, init) => {
    const url = new URL(String(value));
    assert.equal(url.hostname, 'api.openai.com');
    if (url.pathname.endsWith('/input_tokens')) return Response.json({ object: 'response.input_tokens', input_tokens: 1000 });
    const body = JSON.parse(String(init?.body));
    const running = await prisma.aiAnalysis.findFirstOrThrow({ where: { userId: user.id, status: 'RUNNING' } });
    const progress = running.result as { analysisEvents: { phase: string }[] };
    assert.equal(progress.analysisEvents.at(-1)?.phase, 'openai_request_started');
    assert.ok(progress.analysisEvents.some(event => event.phase === 'source_loaded'));
    const inputContext = running.inputContext as { phase: string; milestones?: { key: string }[] };
    let payload: unknown;
    if (inputContext.phase === 'combined') {
      assert.ok(body.instructions.includes('KROK 1 PLANU ETAPOWEGO'));
      assert.ok(body.instructions.includes('projekt UI'));
      assert.equal(body.text.format.schema.properties.milestones.maxItems, 60);
      calls.push({ instructions: body.instructions, milestoneKeys: [] });
      payload = {
        summary: 'Szczegółowa Road Map',
        milestones: [
          { key: 'analysis-research', kind: 'research', dependsOn: [], tasks: [
            task('research', 'Research dokumentacji', []), task('repo-map', 'Mapa repozytorium', ['research']),
          ] },
          ...features.map(feature => ({ key: feature, kind: 'feature', dependsOn: ['analysis-research'], tasks: [] })),
          { key: 'final-tests', kind: 'tests', dependsOn: features, tasks: [] },
        ].map(step => ({
          ...step, title: `Etap ${step.key}`, description: `Opis etapu ${step.key}`, dueDate: null, existingMilestoneId: null,
        })),
      };
    } else {
      const keys = (inputContext.milestones ?? []).map(step => step.key);
      calls.push({ instructions: body.instructions, milestoneKeys: keys });
      assert.ok(body.instructions.includes('projekt UI'));
      if (failNextBatch) {
        failNextBatch = false;
        payload = { summary: 'Invalid', milestones: [], tasks: [] };
      } else {
        payload = {
          summary: `Taski dla ${keys.join(', ')}`, milestones: [],
          tasks: keys.flatMap(stage => roles.map((role, index) => ({
            ...task(`${stage}-${index}`, `${stage} — ${role}`, index ? [`${stage}-${index - 1}`] : []),
            milestoneKey: stage,
          }))),
        };
      }
    }
    return Response.json({
      id: `synthetic-staged-${calls.length}`, model: analysisModel, status: 'completed',
      usage: { input_tokens: 1000, input_tokens_details: { cached_tokens: 0 }, output_tokens: 500 },
      output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{
        type: 'output_text', text: JSON.stringify(payload),
      }] }],
    });
  };
  registerAnalysisRoutes(app, { prisma, enabled: () => true, authenticate: async () => user.id, encryptionKey: () => key, fetcher });
  const run = async () => {
    let processed = 0;
    while (await processNextAiAnalysis({ prisma, key: 'synthetic-openai-key', encryptionKey: () => key, fetcher, logError: () => {} })) processed++;
    return processed;
  };
  const source = await prisma.$transaction(tx => loadTeamAnalysisSource(tx, user.id, team.id));
  const first = await reserveAiAnalysis(prisma, {
    userId: user.id, projectId: project.id, teamId: team.id, kind: 'TEAM_TASKS',
    inputFingerprint: source.fingerprint, requestKey: randomUUID(),
    inputContext: { phase: 'combined', autoApply: true, staged: true, confirmEachBatch: true },
  });
  failNextBatch = false;
  // Fail the second batch once to exercise retry of an interrupted chain.
  const originalCalls = calls.length;
  const runUntilSecondBatch = async () => {
    assert.equal(await processNextAiAnalysis({ prisma, key: 'synthetic-openai-key', encryptionKey: () => key, fetcher, logError: () => {} }), true);
    const waiting = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: first.id } });
    assert.equal(waiting.status, 'COMPLETED');
    assert.equal((waiting.result as { stagedErrorCode: string }).stagedErrorCode, 'AI_ADDITIONAL_TOKENS_REQUIRED');
    assert.equal(await prisma.aiAnalysis.count({ where: { userId: user.id, status: 'QUEUED' } }), 0);
    assert.equal(calls.length, 1, 'No additional paid request is allowed without confirming the next batch.');
    const next = () => app.inject({ method: 'POST', url: `/api/workspace/analyses/${first.id}/tasks`,
      payload: { requestKey: randomUUID() } });
    assert.equal((await next()).statusCode, 200);
    assert.equal(await processNextAiAnalysis({ prisma, key: 'synthetic-openai-key', encryptionKey: () => key, fetcher, logError: () => {} }), true);
    assert.equal(await prisma.aiAnalysis.count({ where: { userId: user.id, status: 'QUEUED' } }), 0);
    assert.equal((await next()).statusCode, 200);
    failNextBatch = true;
    return run();
  };
  assert.equal(await runUntilSecondBatch(), 1);
  assert.equal(calls.length - originalCalls, 3);

  const rootJob = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: first.id } });
  assert.equal(rootJob.status, 'COMPLETED', rootJob.errorMessage ?? undefined);
  const progress = rootJob.result as { analysisEvents: { phase: string; at: string }[] };
  assert.equal(progress.analysisEvents.at(-1)?.phase, 'completed');
  assert.ok(progress.analysisEvents.every(event => Number.isFinite(Date.parse(event.at))));
  const rootResult = rootJob.result as { staged: boolean; pendingMilestoneIds: string[]; batchTotal: number; nextAnalysisId: string; addedTaskCount: number };
  assert.equal(rootResult.staged, true);
  assert.equal(rootResult.pendingMilestoneIds.length, 5);
  assert.equal(rootResult.batchTotal, 2);
  assert.equal(rootResult.addedTaskCount, 2);
  assert.deepEqual(calls[1].milestoneKeys, ['login', 'profile', 'shop']);
  assert.deepEqual(calls[2].milestoneKeys, ['chat', 'final-tests']);
  const roadmap = (await prisma.team.findUniqueOrThrow({ where: { id: team.id } })).roadmap as { id: string; title: string }[];
  assert.equal(roadmap.length, 8);
  const tasksAfterFirstBatch = await prisma.projectTask.findMany({ where: { teamId: team.id } });
  assert.equal(tasksAfterFirstBatch.length, 2 + 3 * roles.length);

  const listed = await app.inject({ method: 'GET', url: `/api/workspace/teams/${team.id}/analyses` });
  const analyses = listed.json().analyses as { id: string; status: string; phase: string; batch: { index: number; total: number } | null; parentAnalysisId: string | null }[];
  assert.equal(analyses.length, 2, 'Only the root and the newest batch are listed.');
  assert.equal(analyses[0].status, 'FAILED');
  assert.deepEqual(analyses[0].batch, { index: 2, total: 2 });
  assert.equal(analyses[0].parentAnalysisId, first.id);

  const retry = await app.inject({ method: 'POST', url: `/api/workspace/analyses/${first.id}/tasks`, payload: { requestKey: randomUUID() } });
  assert.equal(retry.statusCode, 200, retry.body);
  assert.equal(await run(), 1);
  assert.deepEqual(calls.at(-1)?.milestoneKeys, ['chat', 'final-tests']);
  const tasks = await prisma.projectTask.findMany({ where: { teamId: team.id } });
  assert.equal(tasks.length, 2 + 5 * roles.length);
  const generatedRoadmap = roadmap.filter(step => step.title.startsWith('Etap '));
  assert.equal(generatedRoadmap.length, 6);
  for (const step of generatedRoadmap) {
    const expectedTaskCount = step.title === 'Etap analysis-research' ? 2 : roles.length;
    assert.equal(tasks.filter(item => item.milestoneId === step.id).length, expectedTaskCount, step.title);
  }
  const retried = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: retry.json().analysis.id } });
  assert.equal(retried.status, 'COMPLETED', retried.errorMessage ?? undefined);
  assert.deepEqual((retried.result as { pendingMilestoneIds: string[] }).pendingMilestoneIds, []);
  assert.equal((retried.result as { nextAnalysisId?: string }).nextAnalysisId, undefined);
  const again = await app.inject({ method: 'POST', url: `/api/workspace/analyses/${first.id}/tasks`, payload: { requestKey: randomUUID() } });
  assert.equal(again.statusCode, 409);
});

test('Source leader plans persist executable stage tasks connected to Start', async context => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== 'workspace-db' || new URL(databaseUrl).pathname !== '/workspace_integration') throw new Error('Disposable integration database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 1_000_000_000 } } } });
  const account = await prisma.gitHubAccount.create({ data: {
    userId: user.id, githubUserId: randomUUID(), login: 'source-planning',
    encryptedAccessToken: encryptSecret('synthetic-source-planning-token', Buffer.alloc(32, 9).toString('base64url')),
  } });
  const project = await prisma.project.create({ data: { userId: user.id, name: 'Source planning fixture' } });
  const firstStageId = 'source-planning-stage-one';
  const secondStageId = 'source-planning-stage-two';
  const team = await prisma.team.create({ data: {
    userId: user.id,
    projectId: project.id,
    name: `Source planning ${randomUUID()}`,
    leaderProvider: 'OPENAI',
    roadmap: [
      { id: firstStageId, title: 'Stage one', description: '', fields: sourceStageFields(1, '#49B879'), dependsOn: [], status: 'PLANNED' },
      { id: secondStageId, title: 'Stage two', description: '', fields: sourceStageFields(2, '#49B879'), dependsOn: [], status: 'PLANNED' },
    ],
  } });
  await prisma.sourceWorkspace.create({
    data: { adminUserId: user.id, projectId: project.id, githubAccountId: account.id },
  });
  const botData = {
    userId: user.id, projectId: project.id, repositoryId: '1',
    repository: 'fixture/source-planning', defaultBranch: 'main', systemPrompt: 'Plan and execute the selected Source stage.',
  };
  const leader = await prisma.bot.create({ data: { ...botData, name: 'OpenRouter leader' } });
  const worker = await prisma.bot.create({ data: { ...botData, name: 'Source executor' } });
  const root = await prisma.teamBot.create({ data: { teamId: team.id, botId: leader.id } });
  await prisma.teamBot.create({ data: { teamId: team.id, botId: worker.id, parentId: root.id } });
  const start = await prisma.projectTask.create({ data: {
    userId: user.id, projectId: project.id, teamId: team.id,
    title: 'Start Stage one', description: '', milestoneId: firstStageId,
    isStart: true, status: 'COMPLETED', inputs: [], outputs: ['Start'],
  } });
  const source = await prisma.$transaction(tx => loadTeamAnalysisSource(tx, user.id, team.id));
  const task = (key: string, title: string, dependsOn: string[], milestoneKey = 'stage-one') => ({
    key, milestoneKey, botId: worker.id, existingTaskId: null,
    requiredRole: 'Source executor', assignmentWarning: null, title,
    description: 'Implement the isolated stage scope and record verification evidence.',
    priority: 'NORMAL' as const, estimatedMinutes: 45, fileScopes: [], dependsOn, existingTaskIds: [],
    steps: ['Inspect the current repository contract.', 'Implement and verify this stage increment.'],
    acceptanceCriteria: ['The stage increment meets its documented behavior.', 'Regression coverage passes.'],
    verification: ['Run targeted tests and record the result for this change.'],
  });
  const plan = teamPlanSchema([worker.id], 'tasks').parse({
    summary: 'Plan the Source stage as executable tasks.',
    milestones: [{
      key: 'stage-one', title: 'Stage one', description: '', dueDate: null,
      dependsOn: [], existingMilestoneId: firstStageId, taskIds: [], taskRefinements: [],
    }],
    tasks: [
      task('first', 'Stage one — API', []),
      task('second', 'Stage one — UI', ['first']),
    ],
  });
  await prisma.$transaction(tx => applyTeamPlan(
    tx, source, plan, new Map([['stage-one', firstStageId]]), randomUUID(), false, firstStageId,
  ));
  const tasks = await prisma.projectTask.findMany({
    where: { teamId: team.id, milestoneId: firstStageId },
    include: { prerequisites: { select: { dependsOnTaskId: true, outputPort: true, inputPort: true } } },
    orderBy: { title: 'asc' },
  });
  const first = tasks.find(item => item.title === 'Stage one — API')!;
  const second = tasks.find(item => item.title === 'Stage one — UI')!;
  assert.deepEqual(first.prerequisites.map(edge => [edge.dependsOnTaskId, edge.outputPort, edge.inputPort]), [
    [start.id, 'Start', 'Wejście'],
  ]);
  assert.deepEqual(second.prerequisites.map(edge => [edge.dependsOnTaskId, edge.outputPort, edge.inputPort]), [
    [first.id, 'Wyjście', 'Wejście'],
  ]);
  assertSourceStageExecution(
    (await prisma.team.findUniqueOrThrow({ where: { id: team.id } })).roadmap as Parameters<typeof assertSourceStageExecution>[0],
    tasks.map(({ id, isStart, milestoneId, status, inputs, outputs, prerequisites }) => ({
      id, isStart, milestoneId, status, inputs, outputs, prerequisites,
    })),
    firstStageId,
    false,
  );

  const missingStartSource = await prisma.$transaction(tx => loadTeamAnalysisSource(tx, user.id, team.id));
  const missingStartPlan = teamPlanSchema([worker.id], 'tasks').parse({
    summary: 'Reject an executable plan without a stage entry node.',
    milestones: [{
      key: 'stage-two', title: 'Stage two', description: '', dueDate: null,
      dependsOn: [], existingMilestoneId: secondStageId, taskIds: [], taskRefinements: [],
    }],
    tasks: [task('third', 'Stage two — API', [], 'stage-two')],
  });
  await assert.rejects(
    prisma.$transaction(tx => applyTeamPlan(
      tx, missingStartSource, missingStartPlan, new Map([['stage-two', secondStageId]]), randomUUID(), false, secondStageId,
    )),
    error => error instanceof ApiError && error.code === 'SOURCE_STAGE_START_REQUIRED',
  );
  assert.equal(await prisma.projectTask.count({ where: { teamId: team.id, title: 'Stage two — API' } }), 0);
});
