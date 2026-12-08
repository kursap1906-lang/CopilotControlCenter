import assert from 'node:assert/strict';
import test from 'node:test';
import { randomUUID, createHash } from 'node:crypto';
import {
  applicationReportSchema, incidentFingerprint, sanitizeReport,
} from './application-control.ts';
import { applicationControlBundle } from './application-control-bundle.ts';
import { reproductionJobPassed } from './application-maintenance.ts';

const report = () => applicationReportSchema.parse({
  schemaVersion: 1, eventId: randomUUID(), occurredAt: new Date().toISOString(),
  kind: 'ERROR', severity: 'HIGH', title: 'Unable to save document', message: 'Save failed',
  source: 'documents.save', environment: 'production', release: 'abc123',
  reproduction: { steps: ['Create a document', 'Press Save'], expected: 'Document persists', actual: 'HTTP 500' },
});

test('reports require reproduction and reject arbitrary payload fields', () => {
  assert.equal(applicationReportSchema.safeParse({ ...report(), reproduction: {} }).success, false);
  assert.equal(applicationReportSchema.safeParse({ ...report(), password: 'no' }).success, false);
  assert.equal(applicationReportSchema.safeParse({ ...report(), severity: 'urgent' }).success, false);
});

test('redacts common secrets, personal identifiers and URL queries before storage and fingerprinting', () => {
  const input = report();
  input.message = 'Bearer secret-token-123 token=another-secret person@example.com https://user:pass@example.org/run?name=Alice';
  input.reproduction.context = { authorization: 'secret', screen: '/documents', responseBody: 'private' };
  const safe = sanitizeReport(input);
  assert.doesNotMatch(JSON.stringify(safe), /secret-token-123|another-secret|person@example|user:pass|name=Alice|"private"/);
  assert.equal(safe.reproduction.context.screen, '/documents');
  assert.equal(incidentFingerprint(safe), incidentFingerprint({ ...safe, eventId: randomUUID(), severity: 'CRITICAL', release: 'next' }));
  assert.notEqual(incidentFingerprint(safe), incidentFingerprint({ ...safe, environment: 'staging' }));
  assert.notEqual(incidentFingerprint(safe), incidentFingerprint({
    ...safe, reproduction: { ...safe.reproduction, steps: ['Different failing operation'] },
  }));
  assert.doesNotThrow(() => sanitizeReport({ ...input, title: 'token=x '.repeat(25).trim() }));
});

test('bundle contains real installable adapters and hashes of each file', async () => {
  const bundle = await applicationControlBundle();
  assert.equal(bundle.files.length, 7);
  for (const file of bundle.files) {
    assert.equal(createHash('sha256').update(file.content).digest('hex'), file.sha256);
  }
  assert.ok(bundle.files.some(file => file.path.endsWith('node.mjs') && file.content.includes('uncaughtExceptionMonitor')));
});

test('verification requires the dedicated reproduction job, never skipped or unrelated successes', () => {
  const name = 'ccc-reproduction-incident';
  assert.equal(reproductionJobPassed({ jobs: [{ name, status: 'completed', conclusion: 'success' }] }, name, 'success'), true);
  for (const conclusion of ['skipped', 'neutral', 'failure', null]) {
    assert.equal(reproductionJobPassed({ jobs: [{ name, status: 'completed', conclusion }] }, name, 'success'), false);
  }
  assert.equal(reproductionJobPassed({ jobs: [{ name: 'build', status: 'completed', conclusion: 'success' }] }, name, 'success'), false);
  assert.equal(reproductionJobPassed({ jobs: [
    { name, status: 'completed', conclusion: 'success' }, { name, status: 'completed', conclusion: 'success' },
  ] }, name, 'success'), false);
});
