import assert from 'node:assert/strict';
import test from 'node:test';
import { ApiError } from '../http/errors.ts';
import { completeTeamRoadmap, materialInput, planningMaterialInput, resolveTeamPlanRoadmap, stagedTaskBatch, teamPlanSchema, validateAnalysisFilename } from './team-analysis.ts';
import sharp from 'sharp';
import { randomBytes } from 'node:crypto';
import { ensureRequiredProjectRoadmap, orderRoadmapTasks, roadmapSchema, requiredProjectRoadmap, taskFileScopePattern, taskFileScopesSchema } from '../workspace/team-execution-state.ts';
import { loadOptionalRepositoryContext, loadRepositoryContext } from './repository-context.ts';
import { z } from 'zod';
import type { workspaceGitHubClient } from '../workspace/github.ts';
import { AiAnalysisControlError } from './budget.ts';

test('analysis control errors preserve their action and message in strip-only mode', () => {
  for (const action of ['PAUSED', 'CANCELLED'] as const) {
    const error = new AiAnalysisControlError(action);
    assert.ok(error instanceof Error);
    assert.equal(error.action, action);
    assert.equal(error.message, `AI_ANALYSIS_${action}`);
  }
});

test('repository context is bounded, pinned to SHA, excludes sensitive paths and never invents unread files', async () => {
  const calls: string[] = [];
  let truncated = false, credential = false;
  const github: Awaited<ReturnType<typeof workspaceGitHubClient>> = async <T>(path: string, schema: z.ZodType<T>) => {
    calls.push(path);
    const text = credential ? `sk-${'a'.repeat(30)}` : 'export const login = true;';
    const data = path.startsWith('/git/ref/') ? { object: { sha: 'a'.repeat(40) } } :
      path.startsWith('/git/trees/') ? { truncated, tree: [
        { path: '.env', type: 'blob', size: 10 },
        { path: 'src/credentials.json', type: 'blob', size: 10 },
        { path: 'src/generated/client.ts', type: 'blob', size: 10 },
        ...Array.from({ length: 15 }, (_, i) => ({ path: `src/file-${i}.ts`, type: 'blob', size: Buffer.byteLength(text) })),
      ] } : { encoding: 'base64', content: Buffer.from(text).toString('base64'), size: Buffer.byteLength(text) };
    return { data: schema.parse(data), hasNext: false };
  };
  const context = await loadRepositoryContext(github, 'feature/login');
  assert.equal(context.files.length, 12);
  assert.equal(context.eligibleFileCount, 15);
  assert.equal(context.partial, true);
  assert.ok(calls.filter(path => path.startsWith('/contents/')).every(path => path.endsWith(`?ref=${'a'.repeat(40)}`)));
  assert.ok(!calls.some(path => /credentials|\.env|generated/.test(path)));
  truncated = true;
  await assert.rejects(loadRepositoryContext(github, 'main'), { code: 'AI_REPOSITORY_TREE_INCOMPLETE' });
  truncated = false; credential = true;
  await assert.rejects(loadRepositoryContext(github, 'main'), { code: 'AI_REPOSITORY_CREDENTIAL_DETECTED' });
});

test('a GitHub repository conflict does not block material-based analysis, but other errors remain visible', async () => {
  const conflict: Awaited<ReturnType<typeof workspaceGitHubClient>> = async () => {
    throw new ApiError(409, 'GITHUB_REPOSITORY_CONFLICT', 'GitHub conflict');
  };
  assert.equal(await loadOptionalRepositoryContext(conflict, 'main'), null);

  const forbidden: Awaited<ReturnType<typeof workspaceGitHubClient>> = async () => {
    throw new ApiError(403, 'GITHUB_PERMISSION_DENIED', 'GitHub permission denied');
  };
  await assert.rejects(loadOptionalRepositoryContext(forbidden, 'main'), {
    code: 'GITHUB_PERMISSION_DENIED',
  });
});

test('AI materials preserve UTF-8 text and reject unsupported or binary-disguised files explicitly', () => {
  assert.deepEqual(materialInput('brief.md', Buffer.from('Zażółć gęślą jaźń')), [
    { type: 'input_text', text: 'Materiał projektu: "brief.md"' },
    { type: 'input_text', text: 'Zażółć gęślą jaźń' },
  ]);
  for (const filename of ['archive.zip', 'program.exe', '.env', 'animation.gif', 'unknown']) {
    assert.throws(() => validateAnalysisFilename(filename), (error: unknown) => error instanceof ApiError && error.code === 'AI_UNSUPPORTED_FILE');
  }
  for (const bytes of [Buffer.from([255, 255]), Buffer.from('text\0binary')]) {
    assert.throws(() => materialInput('brief.txt', bytes), (error: unknown) => error instanceof ApiError && error.code === 'AI_TEXT_ENCODING_INVALID');
  }
});

test('repository context enforces the byte cap and identifies omitted oversized files', async () => {
  const text = 'x'.repeat(16000);
  const github: Awaited<ReturnType<typeof workspaceGitHubClient>> = async <T>(path: string, schema: z.ZodType<T>) => ({
    data: schema.parse(path.startsWith('/git/ref/') ? { object: { sha: 'b'.repeat(40) } } :
      path.startsWith('/git/trees/') ? { truncated: false, tree: [
        { path: 'README.md', type: 'blob', size: 16001 },
        ...Array.from({ length: 5 }, (_, i) => ({ path: `src/file-${i}.ts`, type: 'blob', size: 16000 })),
      ] } : { encoding: 'base64', content: Buffer.from(text).toString('base64'), size: 16000 }),
    hasNext: false,
  });
  const context = await loadRepositoryContext(github, 'main');
  assert.equal(context.bytes, 64000);
  assert.equal(context.files.length, 4);
  assert.equal(context.eligibleFileCount, 6);
  assert.equal(context.partial, true);
});

test('repository context rejects inconsistent sizes, missing metadata and binary or invalid UTF-8 sources', async () => {
  for (const fixture of [
    { bytes: Buffer.from('source'), size: 1, treeSize: 1 },
    { bytes: Buffer.from('source'), size: 6, treeSize: 5 },
    { bytes: Buffer.from('source'), size: 6, treeSize: undefined },
    { bytes: Buffer.from([255]), size: 1, treeSize: 1 },
    { bytes: Buffer.from('a\0b'), size: 3, treeSize: 3 },
  ]) {
    const github: Awaited<ReturnType<typeof workspaceGitHubClient>> = async <T>(path: string, schema: z.ZodType<T>) => ({
      data: schema.parse(path.startsWith('/git/ref/') ? { object: { sha: 'b'.repeat(40) } } :
        path.startsWith('/git/trees/') ? { truncated: false, tree: [{ path: 'src/index.ts', type: 'blob', size: fixture.treeSize }] } :
          { encoding: 'base64', content: fixture.bytes.toString('base64'), size: fixture.size }),
      hasNext: false,
    });
    await assert.rejects(loadRepositoryContext(github, 'main'), { code: 'AI_REPOSITORY_FILE_INVALID' });
  }
});

test('PDF, Office and image materials retain their exact bytes with explicit MIME types', () => {
  const pdf = Buffer.from('%PDF-1.7\nSynthetic fixture');
  const inputs = materialInput('brief.PDF', pdf);
  assert.deepEqual(inputs[1], {
    type: 'input_file', filename: 'brief.PDF', file_data: `data:application/pdf;base64,${pdf.toString('base64')}`,
  });
  assert.throws(() => materialInput('bad.pdf', Buffer.from('not a pdf')), /nagłówka PDF/);
  const png = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3]);
  assert.deepEqual(materialInput('diagram.png', png)[1], {
    type: 'input_image', image_url: `data:image/png;base64,${png.toString('base64')}`, detail: 'auto',
  });
  assert.throws(() => materialInput('bad.png', pdf), /format obrazu/);
  assert.equal(materialInput('requirements.docx', Buffer.from('synthetic-office'))[1]?.type, 'input_file');
});

test('planning images are bounded previews without changing source materials or omitting images', async () => {
  const bytes = await sharp(randomBytes(2048 * 1536 * 3), {
    raw: { width: 2048, height: 1536, channels: 3 },
  }).png().toBuffer();
  const original = Buffer.from(bytes);
  const input = await planningMaterialInput('concept.png', bytes);
  const image = input.find(item => item.type === 'input_image');
  assert.ok(image?.type === 'input_image');
  const preview = Buffer.from(image.image_url.split(',')[1]!, 'base64');
  const metadata = await sharp(preview).metadata();
  assert.equal(metadata.width, 1280);
  assert.equal(metadata.height, 960);
  assert.ok(preview.length < bytes.length / 2);
  assert.deepEqual(bytes, original);
  await assert.rejects(planningMaterialInput('bad.png', Buffer.from([
    137, 80, 78, 71, 13, 10, 26, 10,
  ])), { code: 'AI_IMAGE_INVALID' });
});

test('task plans require actual team bot IDs, valid priorities, bounded content and no extra fields', () => {
  const schema = teamPlanSchema(['team-bot']);
  const roadmapOnly = teamPlanSchema(['team-bot'], 'roadmap');
  const milestones = [{ key: 'form', title: 'Form', description: 'Validated form', dueDate: null, dependsOn: [] }];
  const task = {
    botId: 'team-bot', title: 'Implement form', description: 'Include validation tests.', priority: 'HIGH',
    key: 'form', dependsOn: [], steps: ['Inspect existing forms.', 'Implement input validation.'],
    milestoneKey: 'form', estimatedMinutes: 60,
    acceptanceCriteria: ['Invalid input is rejected.', 'Valid input is persisted.'], verification: ['Run form validation tests.'],
  };
  assert.equal(roadmapOnly.safeParse({ summary: 'Read materials first', milestones, tasks: [] }).success, true);
  assert.equal(roadmapOnly.safeParse({ summary: 'All requirements already covered', milestones: [], tasks: [] }).success, true);
  assert.equal(roadmapOnly.safeParse({ summary: 'Do not assign before approval', milestones, tasks: [task] }).success, false);
  const tasksOnly = teamPlanSchema(['team-bot'], 'tasks');
  assert.equal(tasksOnly.safeParse({ summary: 'Detailed tasks', milestones, tasks: [] }).success, false);
  assert.equal(tasksOnly.safeParse({ summary: 'Detailed tasks', milestones, tasks: [task] }).success, true);
  assert.ok(schema.safeParse({ summary: 'Plan', milestones, tasks: [task] }).success);
  assert.ok(schema.safeParse({ summary: 'Already planned', milestones: [], tasks: [] }).success);
  for (const invalid of [
    { ...task, botId: 'another-team-bot' }, { ...task, priority: 'MAXIMUM' },
    { ...task, title: 'x'.repeat(201) }, { ...task, description: '' }, { ...task, command: 'run code' },
  ]) assert.equal(schema.safeParse({ summary: 'Plan', milestones, tasks: [invalid] }).success, false);
  assert.equal(schema.safeParse({ summary: 'Plan', milestones, tasks: Array(101).fill(task) }).success, false);
  assert.equal(schema.safeParse({ summary: 'Plan', milestones, tasks: [{ ...task, dependsOn: ['form'] }] }).success, false);
  assert.equal(schema.safeParse({ summary: 'Plan', milestones, tasks: [{ ...task, description: 'x'.repeat(4500) }] }).success, false);
  assert.equal(schema.safeParse({ summary: 'Plan', milestones, tasks: [task, task] }).success, false);
  assert.equal(schema.safeParse({ summary: 'Plan', milestones, tasks: [task, { ...task, key: 'next', dependsOn: ['form'] }] }).success, true);
  assert.equal(schema.safeParse({ summary: 'Plan', milestones, tasks: [{ ...task, key: 'next', dependsOn: ['form'] }, task] }).success, true);
  assert.equal(schema.safeParse({
    summary: 'Cycle', milestones, tasks: [{ ...task, dependsOn: ['next'] }, { ...task, key: 'next', dependsOn: ['form'] }],
  }).success, false);
  assert.equal(schema.safeParse({ summary: 'Plan', milestones, tasks: [{ ...task, milestoneKey: 'missing' }] }).success, false);
  assert.equal(schema.safeParse({ summary: 'Plan', milestones: [{ ...milestones[0], dependsOn: ['form'] }], tasks: [task] }).success, false);
  const nextTask = { ...task, key: 'next', milestoneKey: 'next', dependsOn: ['form'] };
  const nextStage = { ...milestones[0], key: 'next' };
  assert.equal(schema.safeParse({ summary: 'Plan', milestones: [...milestones, nextStage], tasks: [task, nextTask] }).success, false);
  assert.equal(schema.safeParse({ summary: 'Plan', milestones: [...milestones, { ...nextStage, dependsOn: ['form'] }], tasks: [task, nextTask] }).success, true);
  assert.equal(schema.safeParse({
    summary: 'Forward stage references form a valid DAG',
    milestones: [{ ...nextStage, dependsOn: ['form'] }, ...milestones],
    tasks: [nextTask, task],
  }).success, true);
  assert.equal(schema.safeParse({
    summary: 'Stage cycle',
    milestones: [{ ...nextStage, dependsOn: ['form'] }, { ...milestones[0], dependsOn: ['next'] }],
    tasks: [nextTask, task],
  }).success, false);
  assert.equal(schema.safeParse({ summary: 'Plan', milestones, tasks: [] }).success, false);
});

test('incremental planning reuses stages, preserves work and orders prerequisites before dependants', () => {
  const previous = roadmapSchema.parse([
    { id: 'release', title: 'Release', dependsOn: ['api'], position: { x: 800, y: 900 } },
    { id: 'api', title: 'API', description: 'Existing API', fields: { Owner: 'Backend' } },
    { id: 'approved', title: 'Approved', status: 'APPROVED' },
  ]);
  const plan = teamPlanSchema([], 'roadmap').parse({
    summary: 'Fill API validation gap, then add UI integration',
    milestones: [
      { key: 'api-gap', existingMilestoneId: 'api', title: 'API', description: 'Existing API', dueDate: null, dependsOn: [] },
      { key: 'ui', existingMilestoneId: null, title: 'UI integration', description: 'Integrate tested API', dueDate: null, dependsOn: ['api-gap', 'existing:approved'] },
    ], tasks: [],
  });
  const result = resolveTeamPlanRoadmap(previous, plan, 'fixture-analysis', 'append');
  assert.equal(result.roadmap.length, 4);
  assert.equal(result.milestoneIds.get('api-gap'), 'api');
  assert.deepEqual(result.roadmap.find(step => step.id === 'api')?.fields, { Owner: 'Backend' });
  assert.deepEqual(result.roadmap.find(step => step.id === 'release')?.position, { x: 800, y: 900 });
  const ui = result.roadmap.find(step => step.title === 'UI integration')!;
  assert.deepEqual(ui.dependsOn, ['api', 'approved']);
  assert.ok(result.roadmap.indexOf(ui) > result.roadmap.findIndex(step => step.id === 'api'));
  assert.ok(result.roadmap.findIndex(step => step.id === 'release') > result.roadmap.findIndex(step => step.id === 'api'));
  for (const invalid of [
    { ...plan, milestones: [{ ...plan.milestones[0], existingMilestoneId: 'missing' }] },
    { ...plan, milestones: [{ ...plan.milestones[0], existingMilestoneId: 'approved' }] },
    { ...plan, milestones: [{ ...plan.milestones[0], description: 'Overwrite existing scope' }] },
    { ...plan, milestones: [{ ...plan.milestones[0], existingMilestoneId: null }] },
    { ...plan, milestones: [{ ...plan.milestones[0], dependsOn: ['existing:release'] }] },
    { ...plan, milestones: [{ ...plan.milestones[0], dependsOn: ['existing:missing'] }] },
    { ...plan, milestones: [plan.milestones[0], { ...plan.milestones[0], key: 'duplicate' }] },
    { ...plan, milestones: [{ ...plan.milestones[0], existingMilestoneId: null, title: 'Istniejące zadania' }] },
  ]) assert.throws(() => resolveTeamPlanRoadmap(previous, invalid, 'fixture-analysis', 'append'), ApiError);
  const dependent = {
    ...plan, milestones: [{
      key: 'release-gap', existingMilestoneId: 'release', title: 'Release', description: '', dueDate: null, dependsOn: [],
      taskIds: [], taskRefinements: [],
    }],
  };
  assert.throws(() => resolveTeamPlanRoadmap(previous, dependent, 'fixture-analysis', 'append'), /zależność/);
});

test('AI replacement plans preserve the required initial project milestones', () => {
  const plan = teamPlanSchema([], 'roadmap').parse({
    summary: 'The required setup milestones remain part of the project plan.',
    milestones: [],
    tasks: [],
  });
  const result = resolveTeamPlanRoadmap(
    requiredProjectRoadmap,
    plan,
    'fixture-analysis',
    'replace',
  );
  assert.deepEqual(
    result.roadmap.map(step => step.id),
    ['repository-analysis', 'application-control'],
  );
  assert.deepEqual(result.roadmap[1]?.dependsOn, ['repository-analysis']);
});

test('project roadmaps restore protected urgent stages and preserve their status and position', () => {
  const roadmap = ensureRequiredProjectRoadmap(roadmapSchema.parse([
    { id: 'feature', title: 'Feature', position: { x: 200, y: 300 } },
    { id: 'repository-analysis', title: 'Changed audit', status: 'APPROVED', position: { x: 100, y: 200 } },
  ]));
  assert.deepEqual(
    roadmap.map(step => step.id),
    ['repository-analysis', 'application-control', 'feature'],
  );
  assert.equal(roadmap[0]?.title, 'Audyt repozytorium');
  assert.equal(roadmap[0]?.fields['Priorytet'], 'Pilny');
  assert.equal(roadmap[0]?.status, 'APPROVED');
  assert.deepEqual(roadmap[0]?.position, { x: 100, y: 200 });
  assert.equal(roadmap[1]?.fields['Priorytet'], 'Pilny');
});

test('roadmap task display follows prerequisites, not insertion timestamps', () => {
  const roadmap = roadmapSchema.parse([{ id: 'api', title: 'API' }, { id: 'ui', title: 'UI', dependsOn: ['api'] }]);
  const tasks = [
    { id: 'ui', milestoneId: 'ui', prerequisites: [{ dependsOnTaskId: 'validation' }] },
    { id: 'validation', milestoneId: 'api', prerequisites: [{ dependsOnTaskId: 'contract' }] },
    { id: 'contract', milestoneId: 'api', prerequisites: [] },
  ];
  assert.deepEqual(orderRoadmapTasks(tasks, roadmap).map(task => task.id), ['contract', 'validation', 'ui']);
  assert.deepEqual(tasks.map(task => task.id), ['ui', 'validation', 'contract']);
  assert.throws(() => orderRoadmapTasks([
    { id: 'a', milestoneId: 'api', prerequisites: [{ dependsOnTaskId: 'b' }] },
    { id: 'b', milestoneId: 'api', prerequisites: [{ dependsOnTaskId: 'a' }] },
  ], roadmap), /cykl/);
});

test('functional task moves preserve prerequisite stages and topological order without mutating the old plan', () => {
  const previous = roadmapSchema.parse([{ id: 'imported-tasks', title: 'Istniejące zadania' }]);
  const plan = teamPlanSchema([], 'roadmap').parse({
    summary: 'Split login and profile',
    milestones: [
      { key: 'profile', title: 'Profil', description: '', dueDate: null, dependsOn: [], taskIds: ['profile-task'] },
      { key: 'login', title: 'Logowanie', description: '', dueDate: null, dependsOn: [], taskIds: ['login-task'] },
    ],
    tasks: [],
  });
  const tasks = [
    { id: 'architecture', milestoneId: 'imported-tasks', prerequisites: [] },
    { id: 'login-task', milestoneId: 'imported-tasks', prerequisites: [{ dependsOnTaskId: 'architecture' }] },
    { id: 'profile-task', milestoneId: 'imported-tasks', prerequisites: [{ dependsOnTaskId: 'login-task' }] },
  ];
  const resolved = resolveTeamPlanRoadmap(previous, plan, 'fixture', 'append', tasks);
  assert.deepEqual(resolved.milestones.map(step => step.key), ['login', 'profile']);
  assert.deepEqual(resolved.milestones[0].dependsOn, ['existing:imported-tasks']);
  assert.deepEqual(resolved.milestones[1].dependsOn, ['login']);
  assert.deepEqual(plan.milestones[0].dependsOn, []);
  assert.deepEqual(previous[0].dependsOn, []);
  assert.throws(() => resolveTeamPlanRoadmap(previous, {
    ...plan, milestones: plan.milestones.map(step => step.key === 'login' ? { ...step, dependsOn: ['profile'] } : step),
  }, 'fixture', 'append', tasks), /cykl/);
});

test('provider and runtime file scopes reject the same unsafe path forms', () => {
  for (const path of ['src/auth.ts', '.github/workflows/test.yml', 'mobile/lib', 'file..txt', '.../valid']) {
    assert.equal(taskFileScopePattern.test(path), true, path);
    assert.equal(taskFileScopesSchema.safeParse([path]).success, true, path);
  }
  for (const path of ['/absolute', '../escape', 'src/../escape', 'src/./file', 'src//file', 'src/', 'src/**', 'src/*.ts', 'src\\file', 'src/a?b', '.','..', 'a/\0b']) {
    assert.equal(taskFileScopePattern.test(path), false, path);
    assert.equal(taskFileScopesSchema.safeParse([path]).success, false, path);
  }
});

test('complete roadmap always begins with research, ends with tests and retains historical stages', () => {
  const previous = roadmapSchema.parse([{ id: 'history', title: 'Started work' }]);
  const plan = teamPlanSchema([], 'roadmap').parse({
    summary: 'Research, implementation and final tests',
    milestones: [
      { key: 'analysis-research', title: 'Analiza projektu i research', description: '', dueDate: null, dependsOn: [] },
      { key: 'login', title: 'Logowanie', description: '', dueDate: null, dependsOn: ['analysis-research'] },
      { key: 'final-tests', title: 'Testy końcowe', description: '', dueDate: null, dependsOn: ['login'] },
    ], tasks: [],
  });
  const resolved = resolveTeamPlanRoadmap(previous, plan, 'fixture', 'append');
  const result = completeTeamRoadmap(resolved, plan);
  assert.equal(result[0].title, 'Analiza projektu i research');
  assert.equal(result.at(-1)?.title, 'Testy końcowe');
  assert.ok(result.some(step => step.id === 'history'));
  assert.deepEqual(new Set(result.at(-1)?.dependsOn), new Set(result.slice(0, -1).map(step => step.id)));
  assert.ok(result.slice(1, -1).every(step => step.dependsOn.includes(result[0].id)));
  assert.ok(result.every(step => step.position === null), 'generated stages use automatic horizontal layout');
  assert.deepEqual(previous[0].dependsOn, []);
  assert.throws(() => completeTeamRoadmap(resolved, { ...plan, milestones: plan.milestones.slice(1) }), /researchem/);
  assert.throws(() => completeTeamRoadmap({
    ...resolved, roadmap: resolved.roadmap.map(step => step.id === 'history'
      ? { ...step, dependsOn: [resolved.milestoneIds.get('final-tests')!] } : step),
  }, plan), /końcowych testów/);
});

test('staged roadmap defers feature tasks and batches saved stages with consistent ancestry', () => {
  const milestones = [
    { key: 'analysis-research', title: 'Analiza projektu i research', description: '', dueDate: null, dependsOn: [] },
    { key: 'login', title: 'Logowanie', description: '', dueDate: null, dependsOn: ['analysis-research'] },
    { key: 'final-tests', title: 'Testy końcowe', description: '', dueDate: null, dependsOn: ['login'] },
  ];
  const tasks = [{
    key: 'research', milestoneKey: 'analysis-research', title: 'Research', description: 'Analiza', botId: 'bot',
    priority: 'HIGH', dependsOn: [], fileScopes: [], existingTaskId: null, assignmentReason: 'research',
  }];
  assert.throws(() => teamPlanSchema(['bot'], 'combined').parse({ summary: 'Plan', milestones, tasks }));
  const parsed = teamPlanSchema(['bot'], 'combined', true).safeParse({ summary: 'Plan', milestones, tasks });
  assert.ok(parsed.success || !parsed.error.issues.some(issue => /zada|task/i.test(issue.message)), parsed.success ? '' : parsed.error.message);

  const id = (key: string) => `ai-abcdefabcdef-${key}`;
  const roadmap = roadmapSchema.parse([
    { id: id('analysis-research'), title: 'Research', status: 'APPROVED' },
    { id: id('auth-ui'), title: 'Logowanie UI', dependsOn: [id('analysis-research')] },
    { id: id('auth-api'), title: 'Logowanie API', dependsOn: [id('auth-ui')] },
    { id: id('auth-tests'), title: 'Logowanie testy', dependsOn: [id('auth-api')] },
    { id: id('profile'), title: 'Profil', dependsOn: [id('auth-tests')] },
  ]);
  const pending = roadmap.slice(1).map(step => step.id);
  const first = stagedTaskBatch(roadmap, pending);
  assert.deepEqual(first.milestones.map(step => step.key), ['auth-ui', 'auth-api', 'auth-tests']);
  assert.deepEqual(first.milestones[0].dependsOn, [`existing:${id('analysis-research')}`]);
  assert.deepEqual(new Set(first.milestones[2].dependsOn), new Set(['auth-ui', 'auth-api']));
  assert.equal(first.milestoneIds['auth-api'], id('auth-api'));
  assert.deepEqual(first.remaining, [id('profile')]);
  teamPlanSchema([], 'roadmap').parse({ summary: 'Batch', milestones: first.milestones, tasks: [] });
  const second = stagedTaskBatch(roadmap, first.remaining);
  assert.deepEqual(second.milestones[0].dependsOn, [`existing:${id('auth-tests')}`]);
  assert.deepEqual(second.remaining, []);
  assert.equal(stagedTaskBatch(roadmap, [id('analysis-research')]).milestones.length, 0);
});
