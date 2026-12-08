import { randomUUID } from 'node:crypto';
import { mkdirSync, writeFileSync, readdirSync, readFileSync, renameSync } from 'node:fs';
import { join } from 'node:path';
import { createReport, redact } from './common.mjs';
import { AsyncLocalStorage } from 'node:async_hooks';

export function installApplicationControl({
  directory, endpoint, token, environment, release,
  fetcher = globalThis.fetch, intervalMs = 15000, captureConsole = true,
}) {
  if (!directory || !environment || !release || (endpoint && !token)) {
    throw new Error('Configure a persistent directory, environment, release and server-only ingestion token.');
  }
  if (endpoint && new URL(endpoint).protocol !== 'https:' &&
      !['localhost', '127.0.0.1'].includes(new URL(endpoint).hostname)) {
    throw new Error('Application Control requires HTTPS.');
  }
  const pending = join(directory, 'pending');
  const sent = join(directory, 'sent');
  mkdirSync(pending, { recursive: true, mode: 0o700 });
  mkdirSync(sent, { recursive: true, mode: 0o700 });
  const originalWarn = console.warn;
  const originalError = console.error;
  for (const name of readdirSync(pending).filter(name => /^[a-f0-9-]{36}\.tmp$/.test(name))) {
    const event = JSON.parse(readFileSync(join(pending, name), 'utf8'));
    if (event?.eventId !== name.slice(0, -4) || event.schemaVersion !== 1) {
      throw new Error('Invalid pending Application Control record; preserve the file for inspection.');
    }
    renameSync(join(pending, name), join(pending, `${event.eventId}.json`));
  }
  const breadcrumbs = [];
  const context = new AsyncLocalStorage();
  let sending;
  const report = input => {
    const event = createReport(input, { environment, release, eventId: randomUUID(), breadcrumbs: context.getStore() ?? breadcrumbs });
    const temporary = join(pending, `${event.eventId}.tmp`);
    writeFileSync(temporary, JSON.stringify(event), { mode: 0o600, flag: 'wx', flush: true });
    renameSync(temporary, join(pending, `${event.eventId}.json`));
    return event.eventId;
  };
  const capture = (error, source, kind = 'ERROR', severity = 'HIGH') => {
    try {
      report({
        error, source, kind, severity,
        reproduction: {
          steps: (context.getStore() ?? breadcrumbs).length
            ? (context.getStore() ?? breadcrumbs).map(item => item.action)
            : [`Observed ${source}; add domain-specific reproduction context.`],
          expected: 'Operation completes without this diagnostic.',
          actual: redact(error.message ?? error),
        },
      });
    } catch (failure) {
      originalError.call(console, 'Application Control could not persist a diagnostic:', failure);
    }
  };
  const fatal = error => capture(error, 'uncaughtException', 'ERROR', 'CRITICAL');
  const warning = error => capture(error, 'process.warning', 'WARNING', 'MEDIUM');
  // Monitor rather than handle fatal exceptions: keep Node's crash and supervisor restart semantics.
  process.on('uncaughtExceptionMonitor', fatal);
  process.on('warning', warning);
  const stringify = value => value instanceof Error ? value.stack ?? value.message
    : typeof value === 'string' ? value : '[structured value omitted; use report() with safe context]';
  const wrappedWarn = (...args) => {
    capture(new Error(args.map(stringify).join(' ')), 'console.warn', 'WARNING', 'MEDIUM');
    originalWarn.apply(console, args);
  };
  const wrappedError = (...args) => {
    capture(args.find(value => value instanceof Error) ?? new Error(args.map(stringify).join(' ')), 'console.error');
    originalError.apply(console, args);
  };
  if (captureConsole) { console.warn = wrappedWarn; console.error = wrappedError; }
  async function sendPending() {
    if (!endpoint) return;
    for (const name of readdirSync(pending).filter(name => /^[a-f0-9-]{36}\.json$/.test(name)).slice(0, 50)) {
      const body = readFileSync(join(pending, name), 'utf8');
      const response = await fetcher(endpoint, {
        method: 'POST', headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
        body, signal: AbortSignal.timeout(10000), redirect: 'error',
      });
      if (!response.ok) throw new Error(`Application Control delivery failed: HTTP ${response.status}`);
      renameSync(join(pending, name), join(sent, name));
    }
  }
  const flush = () => {
    sending ??= sendPending().finally(() => { sending = undefined; });
    return sending;
  };
  const timer = setInterval(() => {
    void flush().catch(error => originalError.call(console, 'Application Control delivery retained for retry:', error));
  }, intervalMs);
  timer.unref();
  return {
    report, flush,
    runWithContext(action, callback) {
      return context.run([{ at: new Date().toISOString(), action: redact(action).slice(0, 500) }], callback);
    },
    breadcrumb(action) {
      const trail = context.getStore() ?? breadcrumbs;
      trail.push({ at: new Date().toISOString(), action: redact(action).slice(0, 500) });
      if (trail.length > 30) trail.shift();
    },
    async close() {
      clearInterval(timer);
      process.off('uncaughtExceptionMonitor', fatal);
      process.off('warning', warning);
      if (console.warn === wrappedWarn) console.warn = originalWarn;
      if (console.error === wrappedError) console.error = originalError;
      await flush();
    },
  };
}
