import assert from 'node:assert/strict';
import test from 'node:test';
import { mkdtempSync, readFileSync, readdirSync, renameSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { installApplicationControl } from './node.mjs';
import { createReport } from './common.mjs';
import { installBrowserControl } from './browser.mjs';

test('node reporter persists JSON, retries using the same event ID and retains acknowledged history', async () => {
  const directory = mkdtempSync(join(tmpdir(), 'ccc-control-test-'));
  let success = false;
  const bodies = [];
  const control = installApplicationControl({
    directory, endpoint: 'https://control.example/events', token: 'test-only',
    environment: 'test', release: 'abc123', captureConsole: false,
    fetcher: async (_url, init) => {
      bodies.push(JSON.parse(init.body));
      return Response.json({}, { status: success ? 202 : 503 });
    },
  });
  try {
    control.breadcrumb('Click save token=private');
    const eventId = control.report({
      title: 'Save failed', error: new Error('token=private'), source: 'save',
      reproduction: { steps: ['Click save'], expected: 'Saved', actual: 'Failed' },
    });
    const file = join(directory, 'pending', `${eventId}.json`);
    assert.doesNotMatch(readFileSync(file, 'utf8'), /private/);
    await assert.rejects(control.flush(), /HTTP 503/);
    assert.equal(readdirSync(join(directory, 'pending')).length, 1);
    success = true;
    await Promise.all([control.flush(), control.flush()]);
    assert.equal(bodies.length, 2);
    assert.equal(bodies[0].eventId, bodies[1].eventId);
    assert.equal(readdirSync(join(directory, 'pending')).length, 0);
    assert.equal(readdirSync(join(directory, 'sent')).length, 1);
  } finally {
    await control.close();
    rmSync(directory, { recursive: true, force: true });
  }
});

test('fatal exception and unhandled rejection persist a critical report without suppressing exit', () => {
  for (const failure of ["throw new Error('fatal fixture')", "Promise.reject(new Error('fatal fixture'))"]) {
    const directory = mkdtempSync(join(tmpdir(), 'ccc-control-crash-test-'));
    try {
      const source = `import {installApplicationControl} from ${JSON.stringify(new URL('./node.mjs', import.meta.url).href)};
        installApplicationControl({directory:${JSON.stringify(directory)},environment:'test',release:'test',captureConsole:false});
        ${failure};`;
      const result = spawnSync(process.execPath, ['--input-type=module', '-e', source], { encoding: 'utf8' });
      assert.notEqual(result.status, 0);
      const files = readdirSync(join(directory, 'pending'));
      assert.equal(files.length, 1);
      const event = JSON.parse(readFileSync(join(directory, 'pending', files[0]), 'utf8'));
      assert.equal(event.severity, 'CRITICAL');
      assert.ok(event.reproduction.steps.length);
    } finally { rmSync(directory, { recursive: true, force: true }); }
  }
});

test('report builder requires context and omits unapproved structured data', () => {
  assert.throws(() => createReport({}, {}), /requires/);
  const event = createReport({
    title: 'Warning', kind: 'WARNING',
    reproduction: { steps: ['Navigate'], expected: 'Success', actual: 'Warning', context: { email: 'private@example.com' } },
  }, { environment: 'test', release: 'v1', eventId: crypto.randomUUID() });
  assert.equal(event.reproduction.context.email, '[REDACTED]');
});

test('parallel request breadcrumbs stay isolated and interrupted atomic writes recover on restart', async () => {
  const directory = mkdtempSync(join(tmpdir(), 'ccc-control-context-test-'));
  const options = { directory, environment: 'test', release: 'v1', captureConsole: false };
  let control = installApplicationControl(options);
  try {
    const ids = await Promise.all(['operation-a', 'operation-b'].map(action => control.runWithContext(action, async () => {
      await new Promise(resolve => setImmediate(resolve));
      control.breadcrumb(`${action} completed`);
      return control.report({
        title: action, source: action,
        reproduction: { steps: [action], expected: 'Success', actual: 'Warning' },
      });
    })));
    for (const [index, id] of ids.entries()) {
      const event = JSON.parse(readFileSync(join(directory, 'pending', `${id}.json`), 'utf8'));
      assert.equal(event.breadcrumbs.length, 2);
      assert.ok(event.breadcrumbs.every(item => item.action.startsWith(index === 0 ? 'operation-a' : 'operation-b')));
    }
    await control.close();
    renameSync(join(directory, 'pending', `${ids[0]}.json`), join(directory, 'pending', `${ids[0]}.tmp`));
    control = installApplicationControl(options);
    assert.ok(readdirSync(join(directory, 'pending')).includes(`${ids[0]}.json`));
  } finally { await control.close(); rmSync(directory, { recursive: true, force: true }); }
});

test('browser reporter persists events across reload and never sends an ingestion token', async context => {
  const keys = ['location', 'localStorage', 'fetch', 'addEventListener', 'removeEventListener'];
  const prior = keys.map(key => [key, Object.getOwnPropertyDescriptor(globalThis, key)]);
  const stored = new Map();
  const target = new EventTarget();
  let online = false;
  const delivered = [];
  context.mock.method(console, 'error', () => {});
  const replacements = {
    location: new URL('https://application.example/documents'),
    localStorage: {
      get length() { return stored.size; }, key: index => [...stored.keys()][index],
      getItem: key => stored.get(key), setItem: (key, value) => stored.set(key, value),
      removeItem: key => stored.delete(key),
    },
    fetch: async (_url, init) => {
      assert.equal(init.headers.authorization, undefined);
      if (online) delivered.push(JSON.parse(init.body));
      return Response.json({}, { status: online ? 202 : 503 });
    },
    addEventListener: target.addEventListener.bind(target),
    removeEventListener: target.removeEventListener.bind(target),
  };
  for (const key of keys) Object.defineProperty(globalThis, key, { configurable: true, writable: true, value: replacements[key] });
  let control;
  try {
    assert.throws(() => installBrowserControl({ endpoint: 'https://other.example/events', environment: 'test', release: 'v1' }), /same-origin/);
    control = installBrowserControl({ environment: 'test', release: 'v1' });
    const id = control.report({
      title: 'Failed browser save', source: 'save',
      reproduction: { steps: ['Click Save'], expected: 'Saved', actual: 'Failed' },
    });
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(stored.size, 1);
    control.close();
    control = installBrowserControl({ environment: 'test', release: 'v2' });
    online = true;
    await control.flush();
    assert.equal(stored.size, 0);
    assert.equal(delivered[0].eventId, id);
    assert.equal(delivered[0].release, 'v1');
  } finally {
    control?.close();
    for (const [key, descriptor] of prior) {
      if (descriptor) Object.defineProperty(globalThis, key, descriptor);
      else delete globalThis[key];
    }
  }
});
