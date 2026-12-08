import assert from 'node:assert/strict';
import test from 'node:test';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';
import { Antivirus } from './antivirus.ts';
import type { LocalFileScanner } from './local-file-scanner.ts';
import type { ScanTarget, VirusTotalScanner } from '../workspace/community-link-scanner.ts';

function setup(initial: boolean | null) {
  let enabled = initial;
  const files: Uint8Array[] = [];
  const urls: ScanTarget[] = [];
  let fail = false;
  const store = {
    antivirusSettings: { findUnique: async () => enabled === null ? null : { enabled } },
  } as unknown as PrismaClient;
  const local = {
    scan: async (bytes: Uint8Array) => {
      files.push(bytes);
      if (fail) throw new ApiError(422, 'ANTIVIRUS_MALICIOUS', 'malware');
    },
  } as LocalFileScanner;
  const remote = {
    configured: true,
    scanAll: async (targets: ScanTarget[]) => {
      urls.push(...targets);
      return targets.map(target => ({
        kind: target.kind, target: target.target, source: target.source,
        verdict: 'CLEAN' as const, malicious: 0, suspicious: 0, harmless: 1,
      }));
    },
  } as unknown as VirusTotalScanner;
  return {
    antivirus: new Antivirus(store, local, remote), files, urls,
    enable: (value: boolean | null) => { enabled = value; },
    malicious: () => { fail = true; },
  };
}

const targets: ScanTarget[] = [
  { kind: 'file', target: 'file.txt', source: 'upload', filename: 'file.txt', mimeType: 'text/plain', sha256: 'a'.repeat(64), content: Buffer.from('file') },
  { kind: 'url', target: 'https://example.com/', source: 'description' },
];

test('enabled policy scans files locally and URLs separately', async () => {
  const state = setup(true);
  const result = await state.antivirus.scanTargets(targets);
  assert.equal(result.status, 'CLEAN');
  assert.equal(state.files.length, 1);
  assert.equal(state.urls.length, 1);
  assert.equal(result.results.length, 2);
});

test('disabled policy neither scans nor reports clean, and applies immediately', async () => {
  const state = setup(false);
  assert.deepEqual(await state.antivirus.scanTargets(targets), { status: 'UNVERIFIED', results: [] });
  await state.antivirus.scanFile(Buffer.from('test'));
  assert.equal(state.files.length, 0);
  assert.equal(state.urls.length, 0);
  state.enable(true);
  await state.antivirus.scanFile(Buffer.from('test'));
  assert.equal(state.files.length, 1);
});

test('missing settings and malicious file fail closed', async () => {
  const state = setup(null);
  await assert.rejects(state.antivirus.scanFile(Buffer.from('test')), (error: unknown) =>
    error instanceof ApiError && error.code === 'ANTIVIRUS_SETTINGS_UNAVAILABLE');
  state.enable(true);
  state.malicious();
  await assert.rejects(state.antivirus.scanTargets(targets), (error: unknown) =>
    error instanceof ApiError && error.code === 'ANTIVIRUS_MALICIOUS');
  assert.equal(state.urls.length, 0);
});
