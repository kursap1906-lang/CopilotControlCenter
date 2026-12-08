import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import test from 'node:test';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import { claimAiAnalysis, markAiGenerationStarted, settleAiAnalysis } from './budget.ts';
import { projectBriefFingerprint, projectBriefSurveySchema } from './project-brief.ts';
import {
  deliverProjectBriefBackgroundNotification, processProjectBriefBackground,
} from './project-brief-background.ts';
import { analysisModel } from './openai.ts';

test('background handoffs reserve incrementally, stop on revocation and resume safely', async t => {
  const url = process.env.PROJECT_BRIEF_TEST_DATABASE_URL;
  if (!url || new URL(url).hostname !== '127.0.0.1' ||
      new URL(url).pathname !== '/project_brief_integration') throw new Error('Disposable database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: url }) });
  t.after(() => prisma.$disconnect());
  const settings = { automaticApproval: true, incrementTokens: 100, resumeInterrupted: true, notifications: true };
  const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 500_000 } } } });
  const project = await prisma.project.create({ data: { userId: user.id, name: 'Background test' } });
  await prisma.$executeRaw`UPDATE "Project" SET "briefBackgroundSettings" = ${JSON.stringify(settings)}::jsonb WHERE "id" = ${project.id}`;
  const survey = projectBriefSurveySchema.parse({
    projectType: 'application', platforms: ['web'], languages: ['polish'], monetization: 'free',
    audience: 'Operators', objective: 'Manage tasks', shortDescription: 'Task management application',
    keyFeatures: ['Task management'],
  });

  const now = new Date();
  const month = now.toISOString().slice(0, 7);
  await prisma.aiBudgetPeriod.upsert({ where: { month }, create: { month }, update: {} });
  const specification = await prisma.aiAnalysis.create({
    data: {
      userId: user.id, projectId: project.id, kind: 'PROJECT_BRIEF_SPECIFICATION',
      status: 'COMPLETED', requestKey: randomUUID(), inputFingerprint: projectBriefFingerprint(project, survey, 'basic'),
      inputContext: { survey, sourceUpdatedAt: project.updatedAt.toISOString(), documentMode: 'basic',
        generationStage: 'specification', tokenConsent: 'survey_analysis', background: settings },
      model: analysisModel, budgetMonth: month, reservedCostMicros: 1000, estimatedCostMicros: 1000, finishedAt: now,
    },
  });
  assert.equal(await processProjectBriefBackground(prisma), true);
  const first = await prisma.aiAnalysis.findFirstOrThrow({
    where: { projectId: project.id, kind: 'PROJECT_BRIEF' },
  });
  assert.equal(first.status, 'QUEUED');
  assert.equal(first.reservedCostMicros, 100_000);
  assert.equal(await processProjectBriefBackground(prisma), false);
  const firstClaim = await claimAiAnalysis(prisma);
  assert.equal(firstClaim?.id, first.id);
  const requeued = await claimAiAnalysis(prisma, new Date(Date.now() + 360_000));
  assert.equal(requeued?.id, first.id);
  assert.equal(requeued?.status, 'RUNNING');
  await settleAiAnalysis(prisma, first.id, requeued!.leaseToken!, {
    status: 'PAUSED', billing: { kind: 'not_charged' },
    errorCode: 'PROJECT_BRIEF_CONTINUATION_REQUIRED', errorMessage: 'Potrzebna większa pula.',
  }, new Date(Date.now() + 360_000));
  assert.equal(await processProjectBriefBackground(prisma), true);
  const attempts = await prisma.aiAnalysis.findMany({
    where: { projectId: project.id, kind: 'PROJECT_BRIEF' }, orderBy: { createdAt: 'asc' },
  });
  assert.equal(attempts.length, 2);
  assert.equal(attempts[1]!.reservedCostMicros, 200_000);
  const currentSettings = { ...settings, automaticApproval: false };
  await prisma.$executeRaw`UPDATE "Project" SET "briefBackgroundSettings" = ${JSON.stringify(currentSettings)}::jsonb WHERE "id" = ${project.id}`;
  const secondClaim = await claimAiAnalysis(prisma);
  assert.equal(secondClaim?.id, attempts[1]!.id);
  await settleAiAnalysis(prisma, secondClaim!.id, secondClaim!.leaseToken!, {
    status: 'PAUSED', billing: { kind: 'not_charged' },
    errorCode: 'PROJECT_BRIEF_CONTINUATION_REQUIRED', errorMessage: 'Potrzebna większa pula.',
  });
  assert.equal(await processProjectBriefBackground(prisma), true);
  assert.equal(await prisma.aiAnalysis.count({ where: { projectId: project.id, kind: 'PROJECT_BRIEF' } }), 2);
  const notification = await prisma.notification.findFirstOrThrow({ where: { userId: user.id } });
  let deliveries = 0;
  await deliverProjectBriefBackgroundNotification(prisma, async message => {
    assert.equal(message.id, notification.id);
    deliveries++;
  });
  await deliverProjectBriefBackgroundNotification(prisma, async () => { deliveries++; });
  assert.equal(deliveries, 1);
  const wallet = await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: user.id } });
  assert.equal(wallet.reservedMicros, 0n);
  assert.equal(wallet.balanceMicros, 500_000n);
});

test('background handoffs are idempotent and stop on insufficient or uncertain funds', async t => {
  const url = process.env.PROJECT_BRIEF_TEST_DATABASE_URL;
  if (!url || new URL(url).hostname !== '127.0.0.1' ||
      new URL(url).pathname !== '/project_brief_integration') throw new Error('Disposable database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: url }) });
  t.after(() => prisma.$disconnect());
  const settings = { automaticApproval: true, incrementTokens: 100, resumeInterrupted: true, notifications: true };
  const survey = projectBriefSurveySchema.parse({
    projectType: 'application', platforms: ['web'], languages: ['polish'], monetization: 'free',
    audience: 'Operators', objective: 'Manage tasks', shortDescription: 'Task management application',
    keyFeatures: ['Task management'],
  });
  const month = new Date().toISOString().slice(0, 7);
  await prisma.aiBudgetPeriod.upsert({ where: { month }, create: { month }, update: {} });
  async function specification(balanceMicros: number) {
    const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros } } } });
    const project = await prisma.project.create({ data: { userId: user.id, name: 'Background test' } });
    await prisma.$executeRaw`UPDATE "Project" SET "briefBackgroundSettings" = ${JSON.stringify(settings)}::jsonb WHERE "id" = ${project.id}`;
    const job = await prisma.aiAnalysis.create({ data: {
      userId: user.id, projectId: project.id, kind: 'PROJECT_BRIEF_SPECIFICATION',
      status: 'COMPLETED', requestKey: randomUUID(), inputFingerprint: projectBriefFingerprint(project, survey, 'basic'),
      inputContext: { survey, sourceUpdatedAt: project.updatedAt.toISOString(), documentMode: 'basic',
        generationStage: 'specification', tokenConsent: 'survey_analysis', background: settings },
      model: analysisModel, budgetMonth: month, reservedCostMicros: 1000, estimatedCostMicros: 1000,
      finishedAt: new Date(),
    } });
    return { user, project, job };
  }
  const empty = await specification(0);
  assert.equal(await processProjectBriefBackground(prisma), true);
  const blocked = await prisma.projectBriefCheckpoint.findUniqueOrThrow({
    where: { analysisId_checkpointKey: { analysisId: empty.job.id, checkpointKey: 'background-handoff' } },
  });
  assert.match(JSON.stringify(blocked.result), /Brak dostępnych tokenów/);
  assert.equal(await prisma.aiAnalysis.count({ where: { projectId: empty.project.id, kind: 'PROJECT_BRIEF' } }), 0);

  const funded = await specification(500_000);
  await Promise.all(Array.from({ length: 4 }, () => processProjectBriefBackground(prisma)));
  const attempts = await prisma.aiAnalysis.findMany({ where: { projectId: funded.project.id, kind: 'PROJECT_BRIEF' } });
  assert.equal(attempts.length, 1);
  const claimed = await claimAiAnalysis(prisma);
  assert.equal(claimed?.id, attempts[0]!.id);
  await markAiGenerationStarted(prisma, claimed!.id, claimed!.leaseToken!);
  await claimAiAnalysis(prisma, new Date(Date.now() + 360_000));
  assert.equal((await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: claimed!.id } })).status, 'UNKNOWN');
  assert.equal(await processProjectBriefBackground(prisma), true);
  assert.equal(await prisma.aiAnalysis.count({ where: { projectId: funded.project.id, kind: 'PROJECT_BRIEF' } }), 1);
  const uncertain = await prisma.projectBriefCheckpoint.findUniqueOrThrow({
    where: { analysisId_checkpointKey: { analysisId: claimed!.id, checkpointKey: 'background-handoff' } },
  });
  assert.match(JSON.stringify(uncertain.result), /nie ponawiamy/i);
});

test('a reset cannot restart an old background specification', async t => {
  const url = process.env.PROJECT_BRIEF_TEST_DATABASE_URL;
  if (!url || new URL(url).hostname !== '127.0.0.1' ||
      new URL(url).pathname !== '/project_brief_integration') throw new Error('Disposable database required.');
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: url }) });
  t.after(() => prisma.$disconnect());
  const settings = { automaticApproval: true, incrementTokens: 100, resumeInterrupted: true, notifications: true };
  const user = await prisma.user.create({ data: { tokenWallet: { create: { balanceMicros: 500_000 } } } });
  const project = await prisma.project.create({ data: { userId: user.id, name: 'Reset background' } });
  await prisma.$executeRaw`UPDATE "Project" SET "briefBackgroundSettings" = ${JSON.stringify(settings)}::jsonb WHERE "id" = ${project.id}`;
  const survey = projectBriefSurveySchema.parse({
    projectType: 'application', platforms: ['web'], languages: ['polish'], monetization: 'free',
    audience: 'Operators', objective: 'Manage tasks', shortDescription: 'Task management application',
    keyFeatures: ['Task management'],
  });
  const month = new Date().toISOString().slice(0, 7);
  await prisma.aiBudgetPeriod.upsert({ where: { month }, create: { month }, update: {} });
  const specification = await prisma.aiAnalysis.create({ data: {
    userId: user.id, projectId: project.id, kind: 'PROJECT_BRIEF_SPECIFICATION',
    status: 'COMPLETED', requestKey: randomUUID(), inputFingerprint: projectBriefFingerprint(project, survey, 'basic'),
    inputContext: { survey, sourceUpdatedAt: project.updatedAt.toISOString(), documentMode: 'basic',
      generationStage: 'specification', tokenConsent: 'survey_analysis', background: settings },
    model: analysisModel, budgetMonth: month, reservedCostMicros: 1000, estimatedCostMicros: 1000,
    createdAt: new Date(Date.now() - 1000), finishedAt: new Date(),
  } });
  await prisma.auditEvent.create({ data: {
    userId: user.id, action: 'PROJECT_BRIEF_RESTARTED', targetType: 'Project', targetId: project.id,
  } });
  assert.equal(await processProjectBriefBackground(prisma), true);
  assert.equal(await prisma.aiAnalysis.count({ where: { projectId: project.id, kind: 'PROJECT_BRIEF' } }), 0);
  const checkpoint = await prisma.projectBriefCheckpoint.findUniqueOrThrow({
    where: { analysisId_checkpointKey: { analysisId: specification.id, checkpointKey: 'background-handoff' } },
  });
  assert.match(JSON.stringify(checkpoint.result), /zresetowana/);
});
