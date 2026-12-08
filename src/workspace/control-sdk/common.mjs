export function redact(value) {
  return String(value)
    .replace(/\b(Bearer|Basic)\s+[A-Za-z0-9._~+/-]+=*/gi, '$1 [REDACTED]')
    .replace(/((?:password|passwd|secret|token|api[_-]?key|authorization|cookie)\s*[:=]\s*)("[^"]*"|'[^']*'|[^\s&,;]+)/gi, '$1[REDACTED]')
    .replace(/\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b/gi, '[EMAIL]')
    .replace(/(https?:\/\/)[^/\s@]+@/gi, '$1[REDACTED]@')
    .replace(/(https?:\/\/[^\s?#]+)\?[^\s#]*/gi, '$1?[REDACTED]');
}

export function createReport(input, { environment, release, eventId, breadcrumbs = [] }) {
  if (!environment || !release || !input.reproduction?.steps?.length) {
    throw new Error('Application Control requires environment, release and reproduction steps.');
  }
  const text = (value, limit) => redact(value ?? '').slice(0, limit);
  return {
    schemaVersion: 1, eventId, occurredAt: new Date().toISOString(),
    kind: input.kind ?? 'ERROR', severity: input.severity ?? 'HIGH',
    title: text(input.title ?? input.error?.message ?? 'Runtime error', 200),
    message: text(input.message ?? input.error?.message ?? input.title, 4000),
    source: text(input.source ?? 'runtime', 200),
    environment: text(environment, 80), release: text(release, 100),
    stack: text(input.error?.stack ?? input.stack, 8000),
    reproduction: {
      steps: input.reproduction.steps.slice(0, 20).map(value => text(value, 1000)),
      expected: text(input.reproduction.expected, 2000),
      actual: text(input.reproduction.actual, 2000),
      context: Object.fromEntries(Object.entries(input.reproduction.context ?? {}).slice(0, 30)
        .map(([key, value]) => [text(key, 80), /password|secret|token|authorization|cookie|email|phone|address|body|payload/i.test(key)
          ? '[REDACTED]' : text(value, 1000)])),
    },
    breadcrumbs: breadcrumbs.slice(-30).map(item => ({ at: item.at, action: text(item.action, 500) })),
  };
}
