import assert from 'node:assert/strict';
import test from 'node:test';
import {
  botProfileFingerprint,
  botTaskUsageKey,
  calculateCompetencyIndex,
  redactFeedbackLog,
  botMetricSearchSchema,
  matchesBotMetricSearch,
  type BotProfileMetrics,
} from './bot-metrics.ts';

const profile = {
  knowledgeVersion: '1.0.0',
  roleId: 'web-developer',
  headSkillIds: ['typescript', 'react'],
  handSkillIds: ['frontend-implementation'],
};

test('metric search validates inclusive ranges and never treats unknown metrics as zero', () => {
  const metrics: BotProfileMetrics = {
    knowledgeCoverage: 80.5, knowledgeTested: true, practiceCount: 12, practiceLevel: 'EXPERIENCED',
    positiveFeedbackCount: 8, negativeFeedbackCount: 2, ratingCount: 10,
    effectiveness: 71, competencyIndex: 74, testDue: false, testDueReason: 'CURRENT',
  };
  const query = botMetricSearchSchema.parse({
    knowledgeCoverageMin: '80,5', knowledgeCoverageMax: 80.5,
    practiceCountMin: '12', practiceCountMax: '12',
    effectivenessMin: 71, effectivenessMax: 71,
    competencyIndexMin: 74, competencyIndexMax: 74, ratingCountMin: 10,
  });
  assert.equal(matchesBotMetricSearch(metrics, query), true);
  assert.equal(matchesBotMetricSearch({ ...metrics, knowledgeCoverage: 80 }, query), false);
  assert.equal(matchesBotMetricSearch({ ...metrics, effectiveness: null }, query), false);
  assert.equal(matchesBotMetricSearch(
    { ...metrics, knowledgeCoverage: 0, knowledgeTested: false },
    botMetricSearchSchema.parse({ knowledgeCoverageMin: 0 }),
  ), false);
  assert.equal(matchesBotMetricSearch(
    { ...metrics, knowledgeCoverage: 0, knowledgeTested: true },
    botMetricSearchSchema.parse({ knowledgeCoverageMax: 0 }),
  ), true);
  for (const invalid of [
    { knowledgeCoverageMin: -1 }, { knowledgeCoverageMax: 101 }, { effectivenessMin: 'NaN' },
    { practiceCountMin: 1.5 }, { ratingCountMax: Infinity },
    { competencyIndexMin: 70, competencyIndexMax: 69 },
    { knowledgeCoverageMin: '' }, { practiceCountMin: 2147483648 },
  ]) {
    assert.equal(botMetricSearchSchema.safeParse(invalid).success, false);
  }
});

test('global usage fingerprint ignores selection order but changes with profile knowledge', () => {
  assert.equal(
    botProfileFingerprint(profile),
    botProfileFingerprint({
      ...profile,
      headSkillIds: [...profile.headSkillIds].reverse(),
      handSkillIds: [...profile.handSkillIds].reverse(),
    }),
  );
  assert.notEqual(
    botProfileFingerprint(profile),
    botProfileFingerprint({ ...profile, knowledgeVersion: '2.0.0' }),
  );
  assert.equal(botProfileFingerprint({ roleId: 'legacy' }), null);
  assert.match(botTaskUsageKey('task-example'), /^[a-f0-9]{64}$/);
  assert.notEqual(botTaskUsageKey('task-example'), 'task-example');
});

test('competency index combines prepared materials and smoothed real task ratings', () => {
  assert.deepEqual(calculateCompetencyIndex(100, 0, 0), {
    effectiveness: null,
    competencyIndex: null,
  });
  assert.deepEqual(calculateCompetencyIndex(100, 1, 0), {
    effectiveness: 60,
    competencyIndex: 72,
  });
  assert.deepEqual(calculateCompetencyIndex(80, 0, 1), {
    effectiveness: 40,
    competencyIndex: 52,
  });
});

test('feedback log redaction removes secrets from keys and text', () => {
  const cleaned = redactFeedbackLog({
    authorization: 'Bearer hidden-token',
    content: 'token=ghp_abcdefghijklmnopqrstuvwxyz123456',
    report: { summary: 'API key: sk-abcdefghijklmnopqrstuvwxyz123456' },
  });
  assert.deepEqual(cleaned, {
    authorization: '[REDACTED]',
    content: 'token=[REDACTED]',
    report: { summary: 'API key: [REDACTED]' },
  });
});
