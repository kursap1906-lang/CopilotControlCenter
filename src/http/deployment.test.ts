import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import Fastify from 'fastify';
import { registerDeploymentLifecycle } from './deployment.ts';

test('deployment controls reject external callers, including spoofed forwarding headers', async () => {
  const app = Fastify();
  registerDeploymentLifecycle(app, { standby: false, backgroundIdle: () => true });
  try {
    for (const method of ['GET', 'POST'] as const) {
      const response = await app.inject({
        method, url: `/internal/deployment${method === 'POST' ? '/drain' : ''}`,
        remoteAddress: '172.18.0.2', headers: { 'x-forwarded-for': '127.0.0.1' },
      });
      assert.equal(response.statusCode, 404);
    }
  } finally { await app.close(); }
});

test('standby pauses claims; draining finishes an existing request and rejects only new ones', async () => {
  const app = Fastify();
  let backgroundIdle = false;
  const lifecycle = registerDeploymentLifecycle(app, {
    standby: true, backgroundIdle: () => backgroundIdle,
  });
  let markEntered!: () => void;
  let markFinished!: () => void;
  const entered = new Promise<void>(resolve => { markEntered = resolve; });
  const finish = new Promise<void>(resolve => { markFinished = resolve; });
  app.get('/work', async () => {
    markEntered();
    await finish;
    return { completed: true };
  });
  const control = (action?: string) => app.inject({
    method: action ? 'POST' : 'GET',
    url: `/internal/deployment${action ? `/${action}` : ''}`,
    remoteAddress: '127.0.0.1',
  });
  try {
    assert.equal(lifecycle.acceptingWork(), false);
    await control('resume');
    assert.equal(lifecycle.acceptingWork(), true);
    const request = app.inject('/work').then(response => response);
    await entered;
    const drain = (await control('drain')).json();
    assert.equal(drain.activeRequests, 1);
    assert.equal(drain.idle, false);
    assert.equal(lifecycle.acceptingWork(), false);
    assert.equal((await app.inject('/work')).statusCode, 503);
    markFinished();
    assert.deepEqual((await request).json(), { completed: true });
    assert.equal((await control()).json().idle, false);
    backgroundIdle = true;
    assert.equal((await control()).json().idle, true);
    await control('resume');
    assert.equal(lifecycle.acceptingWork(), true);
  } finally {
    markFinished();
    await app.close();
  }
});

test('activated and draining modes survive process replacement; ordinary shutdown preserves active mode', async () => {
  const directory = mkdtempSync(join(tmpdir(), 'ccc-deployment-'));
  const stateFile = join(directory, 'state');
  writeFileSync(stateFile, 'standby\n');
  try {
    for (const action of ['resume', 'drain'] as const) {
      const app = Fastify();
      const lifecycle = registerDeploymentLifecycle(app, {
        standby: true, stateFile, backgroundIdle: () => true,
      });
      await app.inject({
        method: 'POST', url: `/internal/deployment/${action}`, remoteAddress: '127.0.0.1',
      });
      assert.equal(lifecycle.acceptingWork(), action === 'resume');
      await app.close();
      assert.equal(readFileSync(stateFile, 'utf8').trim(), action === 'resume' ? 'active' : 'draining');
      const replacement = Fastify();
      const restored = registerDeploymentLifecycle(replacement, {
        standby: false, stateFile, backgroundIdle: () => true,
      });
      assert.equal(restored.acceptingWork(), action === 'resume');
      await replacement.close();
    }
  } finally { rmSync(directory, { recursive: true }); }
});

test('disconnecting a client does not retire its still-running backend operation', async () => {
  const app = Fastify();
  registerDeploymentLifecycle(app, { standby: false, backgroundIdle: () => true });
  let markEntered!: () => void;
  let markFinished!: () => void;
  const entered = new Promise<void>(resolve => { markEntered = resolve; });
  const finish = new Promise<void>(resolve => { markFinished = resolve; });
  app.get('/work', async () => {
    markEntered();
    await finish;
    return { completed: true };
  });
  const origin = await app.listen({ host: '127.0.0.1', port: 0 });
  const controller = new AbortController();
  const pending = fetch(`${origin}/work`, { signal: controller.signal }).catch(error => {
    assert.equal(error.name, 'AbortError');
  });
  try {
    await entered;
    controller.abort();
    await pending;
    const draining = await fetch(`${origin}/internal/deployment/drain`, { method: 'POST' });
    assert.equal((await draining.json()).idle, false);
    markFinished();
    let idle = false;
    for (let attempt = 0; attempt < 20; attempt++) {
      const response = await fetch(`${origin}/internal/deployment`);
      idle = (await response.json()).idle;
      if (idle) break;
      await new Promise(resolve => setTimeout(resolve, 10));
    }
    assert.equal(idle, true);
  } finally {
    markFinished();
    controller.abort();
    await app.close();
  }
});
