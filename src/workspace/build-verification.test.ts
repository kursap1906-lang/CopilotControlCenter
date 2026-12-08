import assert from 'node:assert/strict';
import test from 'node:test';
import { assertIsolatedPreviewWorkflow, inspectBuildConfiguration, verificationResults } from './build-verification.ts';
import type { workspaceGitHubClient } from './github.ts';

const workflow = `permissions:
  contents: read
jobs:
  ccc-build:
    runs-on: ubuntu-latest
    timeout-minutes: 10
  ccc-tests:
    runs-on: ubuntu-latest
    timeout-minutes: 10
  ccc-runtime:
    runs-on: ubuntu-latest
    timeout-minutes: 10
`;

test('new preview workflows require bounded hosted isolation and separate verification jobs', () => {
  assert.doesNotThrow(() => assertIsolatedPreviewWorkflow(workflow));
  for (const invalid of [
    workflow.replaceAll('ubuntu-latest', 'self-hosted'),
    workflow.replaceAll('timeout-minutes: 10', 'timeout-minutes: 0'),
    workflow.replaceAll('ubuntu-latest', '${{ vars.RUNNER }}'),
    workflow.replace('contents: read', 'contents: write'),
    workflow.replace('ccc-tests:', 'unused:'),
    workflow.replace('permissions:\n  contents: read', 'permissions: write-all'),
    'jobs: [',
  ]) assert.throws(() => assertIsolatedPreviewWorkflow(invalid));
});

test('verification never equates a build or unreported/skipped tests with runtime success', () => {
  assert.equal(verificationResults([])['ccc-tests'], 'not_reported');
  const jobs = ['ccc-build', 'ccc-tests', 'ccc-runtime'].map((name, index) => ({
    id: index + 1, name, status: 'completed', conclusion: index === 1 ? 'skipped' : 'success', html_url: 'https://github.com/fixture/run',
  }));
  assert.deepEqual(verificationResults(jobs), { 'ccc-build': 'passed', 'ccc-tests': 'failed', 'ccc-runtime': 'passed' });
  assert.equal(verificationResults([...jobs, jobs[0]!])['ccc-build'], 'not_reported');
});

test('build detection uses exact repository files and rejects incomplete trees', async () => {
  let truncated = false;
  const github: Awaited<ReturnType<typeof workspaceGitHubClient>> = async <T>(_path: string, schema: { parse: (value: unknown) => T }) => ({
    data: schema.parse({ truncated, tree: [
      { type: 'blob', path: 'backend/pom.xml' }, { type: 'blob', path: 'mobile/pubspec.yaml' },
      { type: 'blob', path: '.github/workflows/ccc-preview.yml' }, { type: 'tree', path: 'node/package.json' },
    ] }), hasNext: false,
  });
  const result = await inspectBuildConfiguration(github, 'a'.repeat(40));
  assert.deepEqual(result.technologies, ['Flutter/Dart', 'Java/Kotlin']);
  assert.equal(result.configurations.length, 3);
  truncated = true;
  await assert.rejects(inspectBuildConfiguration(github, 'a'.repeat(40)), { code: 'BUILD_TREE_INCOMPLETE' });
});
