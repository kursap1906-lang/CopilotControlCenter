import { createReport, redact } from './common.mjs';

export function installBrowserControl({ endpoint = '/application-control/events', environment, release }) {
  const url = new URL(endpoint, location.href);
  if (url.origin !== location.origin) throw new Error('Use an authenticated same-origin backend relay; never expose the ingestion token.');
  const breadcrumbs = [];
  const errorLog = console.error.bind(console);
  const pending = new Map();
  const prefix = `ccc-control-v1:${environment}:`;
  for (let index = 0; index < localStorage.length; index++) {
    const key = localStorage.key(index);
    if (key?.startsWith(prefix)) {
      const event = JSON.parse(localStorage.getItem(key));
      if (!event?.eventId || event.schemaVersion !== 1) throw new Error('Invalid persisted Application Control event.');
      pending.set(event.eventId, event);
    }
  }
  let running = false;
  async function flush() {
    if (running) return;
    running = true;
    try {
      for (const [id, event] of pending) {
        const response = await fetch(url, {
          method: 'POST', credentials: 'same-origin', headers: { 'content-type': 'application/json' },
          body: JSON.stringify(event), signal: AbortSignal.timeout(10000), redirect: 'error',
        });
        if (!response.ok) throw new Error(`Application Control relay failed: HTTP ${response.status}`);
        localStorage.removeItem(`${prefix}${id}`);
        pending.delete(id);
      }
    } finally { running = false; }
  }
  function report(input) {
    const event = createReport(input, { environment, release, eventId: crypto.randomUUID(), breadcrumbs });
    if (pending.size >= 100) throw new Error('Application Control browser queue full; persist through the backend relay.');
    localStorage.setItem(`${prefix}${event.eventId}`, JSON.stringify(event));
    pending.set(event.eventId, event);
    void flush().catch(error => errorLog('Application Control: retry pending', error));
    return event.eventId;
  }
  function capture(error, source, kind = 'ERROR') {
    try {
      report({
        error: error instanceof Error ? error : new Error(String(error)), source, kind,
        severity: kind === 'WARNING' ? 'MEDIUM' : 'HIGH',
        reproduction: {
          steps: [`Open ${location.pathname}`, ...breadcrumbs.map(item => item.action)],
          expected: 'Operation completes without this diagnostic.', actual: redact(error?.message ?? error),
        },
      });
    } catch (failure) { errorLog('Application Control capture failed', failure); }
  }
  const onError = event => capture(event.error ?? event.message, 'window.error');
  const onRejection = event => capture(event.reason, 'unhandledrejection');
  const originalWarn = console.warn;
  const originalError = console.error;
  const wrappedWarn = (...args) => {
    capture(args.map(String).join(' '), 'console.warn', 'WARNING'); originalWarn.apply(console, args);
  };
  const wrappedError = (...args) => {
    capture(args.find(arg => arg instanceof Error) ?? args.map(String).join(' '), 'console.error'); originalError.apply(console, args);
  };
  console.warn = wrappedWarn; console.error = wrappedError;
  addEventListener('error', onError);
  addEventListener('unhandledrejection', onRejection);
  const timer = setInterval(() => { void flush().catch(error => errorLog('Application Control: retry pending', error)); }, 15000);
  return {
    report, flush,
    breadcrumb(action) {
      breadcrumbs.push({ at: new Date().toISOString(), action: redact(action).slice(0, 500) });
      if (breadcrumbs.length > 19) breadcrumbs.shift();
    },
    close() {
      clearInterval(timer);
      removeEventListener('error', onError); removeEventListener('unhandledrejection', onRejection);
      if (console.warn === wrappedWarn) console.warn = originalWarn;
      if (console.error === wrappedError) console.error = originalError;
    },
  };
}
