import type { FastifyInstance, FastifyRequest } from 'fastify';
import { readFileSync, renameSync, writeFileSync } from 'node:fs';

const deploymentPath = '/internal/deployment';

export function registerDeploymentLifecycle(app: FastifyInstance, options: {
  standby: boolean;
  stateFile?: string;
  backgroundIdle: () => boolean;
}) {
  let paused = options.standby;
  let draining = false;
  if (options.stateFile) {
    const state = readFileSync(options.stateFile, 'utf8').trim();
    if (!['standby', 'active', 'draining'].includes(state)) {
      throw new Error('Invalid persisted deployment state');
    }
    paused = state !== 'active';
    draining = state === 'draining';
  }
  const persist = (state: string) => {
    if (!options.stateFile) return;
    writeFileSync(`${options.stateFile}.partial`, `${state}\n`, { mode: 0o600 });
    renameSync(`${options.stateFile}.partial`, options.stateFile);
  };
  const requests = new Set<FastifyRequest>();
  const handlers = new Set<FastifyRequest>();
  const release = async (request: FastifyRequest) => { requests.delete(request); };
  const drain = () => {
    persist('draining');
    paused = true;
    draining = true;
  };
  app.addHook('onRequest', async (request, reply) => {
    const path = request.url.split('?')[0]!;
    if (path === deploymentPath || path.startsWith(`${deploymentPath}/`)) {
      if (!['127.0.0.1', '::1', '::ffff:127.0.0.1'].includes(request.socket.remoteAddress ?? '')) {
        return reply.code(404).send({ error: { code: 'NOT_FOUND' } });
      }
      return;
    }
    if (path.startsWith('/health/')) return;
    if (draining) {
      return reply.code(503).header('retry-after', '1').send({ error: { code: 'API_DRAINING' } });
    }
    requests.add(request);
    reply.raw.once('close', () => { requests.delete(request); });
  });
  app.addHook('onRoute', route => {
    if (route.url.startsWith(deploymentPath) || route.url.startsWith('/health/')) return;
    const handler = route.handler;
    route.handler = function (request, reply) {
      handlers.add(request);
      let pending = false;
      try {
        const result = handler.call(this, request, reply);
        if (result instanceof Promise) {
          pending = true;
          return result.finally(() => { handlers.delete(request); });
        }
        return result;
      } finally {
        if (!pending) handlers.delete(request);
      }
    };
  });
  app.addHook('onResponse', release);
  app.addHook('onRequestAbort', release);
  app.addHook('onTimeout', release);
  app.addHook('preClose', async () => {
    paused = true;
    draining = true;
  });
  const status = () => ({
    protocol: 1,
    paused,
    draining,
    activeRequests: new Set([...requests, ...handlers]).size,
    idle: requests.size === 0 && handlers.size === 0 && options.backgroundIdle(),
  });
  app.get(deploymentPath, async () => status());
  app.post(`${deploymentPath}/drain`, async () => {
    drain();
    app.log.info('Deployment draining; active work will finish without cancellation');
    return status();
  });
  app.post(`${deploymentPath}/resume`, async () => {
    persist('active');
    paused = false;
    draining = false;
    app.log.info('Deployment accepting new work');
    return status();
  });
  return { acceptingWork: () => !paused };
}
