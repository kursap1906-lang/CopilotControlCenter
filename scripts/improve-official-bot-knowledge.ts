import { appendFile, writeFile } from 'node:fs/promises';
import { parseArgs } from 'node:util';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient, type Prisma } from '../src/generated/prisma/client.ts';
import { ApiError } from '../src/http/errors.ts';
import { getBotAvailabilityOverrides } from '../src/workspace/bot-availability.ts';
import { isUnavailableBotTemplate } from '../src/workspace/bot-catalog.ts';
import { applyBotKnowledgeUpdate, readBotDocuments, testBotKnowledge } from '../src/workspace/custom-bots.ts';
import { customBotDocumentLimits } from '../src/workspace/bot-document-extraction.ts';
import { buildBotSkillKnowledgeContext, withBotPracticeMaterial } from '../src/workspace/skill-knowledge.ts';
import { createOpenRouterFetch } from '../src/ai/openrouter.ts';

const { values } = parseArgs({
  options: {
    apply: { type: 'boolean', default: false },
    'max-api-calls': { type: 'string', default: '0' },
    report: { type: 'string' },
    'supplement-only': { type: 'boolean', default: false },
  },
});
const maxCalls = Number(values['max-api-calls']);
if (!Number.isSafeInteger(maxCalls) || maxCalls < 0 || maxCalls > 10) {
  throw new Error('--max-api-calls must be an integer between 0 and 10 (actual OpenRouter HTTP calls).');
}
if (values.apply && !values.report) throw new Error('--apply requires a new --report file for the backup and API ledger.');
if (values['supplement-only'] && maxCalls !== 0) throw new Error('--supplement-only requires --max-api-calls=0.');
if (values.apply && maxCalls > 0 && !process.env.OPENROUTER_API_KEY) throw new Error('OPENROUTER_API_KEY is required for tests.');
if (!process.env.DATABASE_URL) throw new Error('DATABASE_URL is required.');

const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: process.env.DATABASE_URL }) });
let calls = 0;
const record = async (entry: Record<string, unknown>) => {
  console.log(JSON.stringify(entry));
  if (values.apply) await appendFile(values.report!, `${JSON.stringify(entry)}\n`);
};
const fetcher = createOpenRouterFetch(async (url, init) => {
  if (calls >= maxCalls) throw new ApiError(429, 'MAINTENANCE_API_LIMIT', 'Osiągnięto limit wywołań API.');
  calls++;
  await record({ type: 'api-call', number: calls, path: new URL(String(url)).pathname });
  return fetch(url, init);
});
const scoreOf = (template: Prisma.JsonObject): number | null => {
  const assessment = template.knowledgeAssessment;
  return assessment && typeof assessment === 'object' && !Array.isArray(assessment) &&
    typeof assessment.score === 'number' ? assessment.score : null;
};
try {
  if (values.apply) {
    await writeFile(values.report!, `${JSON.stringify({
      type: 'start', at: new Date().toISOString(), maxCalls, targetScore: 90,
    })}\n`, { flag: 'wx', mode: 0o600 });
  }
  const admin = await prisma.user.findFirst({ where: { role: 'ADMIN' }, select: { id: true } });
  if (!admin) throw new Error('An existing administrator is required for audited maintenance.');
  const overrides = await getBotAvailabilityOverrides(prisma);
  const definitions = await prisma.botDefinition.findMany({
    where: { isOfficial: true, sourceDefinitionId: null, deletedAt: null },
    orderBy: { name: 'asc' },
  });
  const candidates: typeof definitions = [];
  let updated = 0;
  let blocked = 0;
  let verified = 0;
  let atTarget = 0;
  for (const definition of definitions) {
    const original = definition.template;
    if (!original || typeof original !== 'object' || Array.isArray(original) || typeof original.roleId !== 'string') {
      blocked++;
      await record({ type: 'blocked', id: definition.id, name: definition.name, reason: 'Brak skonfigurowanej roli i skilli.' });
      continue;
    }
    try {
      let prepared = withBotPracticeMaterial(original);
      if (values['supplement-only']) {
        const material = prepared.documents.find(document =>
          document.name === 'Cwiczenia-wiedzy-oficjalnego-bota.md')!;
        if (!material.text.includes('```')) continue;
        const name = 'Kontrakty-i-przyklady-weryfikacji.md';
        const existing = readBotDocuments(original).find(document => document.name === name);
        if (existing && !existing.text.startsWith('<!-- Pakiet ćwiczeń wiedzy v1 -->')) {
          throw new Error('BOT_PRACTICE_DOCUMENT_CONFLICT');
        }
        const documents = [
          ...readBotDocuments(original).filter(document => document.name !== name),
          { ...material, name },
        ];
        if (documents.length > customBotDocumentLimits.count ||
            documents.reduce((sum, item) => sum + item.sizeBytes, 0) > customBotDocumentLimits.totalBytes) {
          throw new Error('BOT_PRACTICE_DOCUMENT_LIMIT');
        }
        prepared = { ...original, documents };
      }
      if (JSON.stringify(original.documents ?? []) !== JSON.stringify(prepared.documents)) {
        const version = typeof original.version === 'number' ? original.version + 1 : 1;
        const template = { ...prepared, version };
        if (values.apply) {
          await appendFile(values.report!, `${JSON.stringify({
            type: 'backup', id: definition.id, template: original,
          })}\n`);
          await prisma.$transaction(async tx => {
            const changed = await tx.botDefinition.updateMany({
              where: { id: definition.id, updatedAt: definition.updatedAt, isOfficial: true, deletedAt: null },
              data: { template },
            });
            if (changed.count !== 1) throw new Error('BOT_CHANGED_DURING_KNOWLEDGE_UPDATE');
            await tx.botDefinitionVersion.create({ data: { definitionId: definition.id, version, snapshot: template } });
            await tx.auditEvent.create({ data: {
              userId: admin.id, action: 'OFFICIAL_BOT_KNOWLEDGE_ENRICHED',
              targetType: 'BotDefinition', targetId: definition.id,
              details: { version, previousScore: scoreOf(original) },
            } });
          });
        }
        updated++;
      }
      const unavailable = isUnavailableBotTemplate(original, definition.skills, definition.role, overrides, definition.id);
      await record({
        type: 'materials', id: definition.id, name: definition.name,
        previousScore: scoreOf(original), unavailable, applied: values.apply,
      });
      if (!unavailable) candidates.push(definition);
    } catch (error) {
      blocked++;
      await record({
        type: 'failed', phase: 'materials', id: definition.id,
        error: error instanceof Error ? error.message : String(error),
      });
      process.exitCode = 1;
    }
  }
  candidates.sort((left, right) => {
    const leftScore = scoreOf(left.template as Prisma.JsonObject);
    const rightScore = scoreOf(right.template as Prisma.JsonObject);
    return (leftScore ?? 101) - (rightScore ?? 101);
  });
  if (values.apply) {
    for (const candidate of candidates) {
      if (calls + 1 > maxCalls) break;
      try {
        const current = await prisma.botDefinition.findUniqueOrThrow({ where: { id: candidate.id } });
        const template = current.template as Prisma.JsonObject;
        const context = await buildBotSkillKnowledgeContext(template);
        const result = await testBotKnowledge({
          key: process.env.OPENROUTER_API_KEY!, prompt: current.systemPrompt, template, context, fetcher,
        });
        const { knowledgeUpdate, ...assessment } = result;
        const enriched = applyBotKnowledgeUpdate(template, knowledgeUpdate);
        const version = typeof template.version === 'number' ? template.version + 1 : 1;
        const testedTemplate = { ...enriched, version, knowledgeAssessment: assessment };
        await prisma.$transaction(async tx => {
          const changed = await tx.botDefinition.updateMany({
            where: { id: current.id, updatedAt: current.updatedAt, isOfficial: true, deletedAt: null },
            data: { template: testedTemplate },
          });
          if (changed.count !== 1) throw new Error('BOT_CHANGED_DURING_KNOWLEDGE_TEST');
          await tx.botDefinitionVersion.create({ data: {
            definitionId: current.id, version, snapshot: testedTemplate,
          } });
          await tx.auditEvent.create({ data: {
            userId: admin.id, action: 'BOT_KNOWLEDGE_TESTED',
            targetType: 'BotDefinition', targetId: current.id,
            details: { score: result.score, method: result.method, maintenance: true },
          } });
        });
        verified++;
        if (result.score >= 90) atTarget++;
        await record({
          type: 'result', id: current.id, name: current.name,
          previousScore: scoreOf(candidate.template as Prisma.JsonObject),
          score: result.score, correctness: result.correctness, grounding: result.grounding,
          safety: result.safety, verification: result.verification,
          explanation: result.explanation, improvements: result.improvements,
          neededMaterials: result.neededMaterials, inputTokens: result.inputTokens, outputTokens: result.outputTokens,
        });
      } catch (error) {
        await record({
          type: 'failed', phase: 'test', id: candidate.id,
          error: error instanceof Error ? error.message : String(error),
        });
        process.exitCode = 1;
      }
    }
  }
  await record({
    type: 'summary', officialBots: definitions.length, materialsUpdated: updated, blocked,
    eligibleForTesting: candidates.length, verified, atTarget, apiCalls: calls,
    notRetested: candidates.length - verified,
  });
} finally {
  await prisma.$disconnect();
}
