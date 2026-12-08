import type { FastifyInstance, FastifyRequest } from 'fastify';
import { z } from 'zod';
import type { PrismaClient } from '../generated/prisma/client.ts';
import type { AppConfig } from '../config.ts';
import { ApiError, parseRequest } from '../http/errors.ts';
import { decryptSecret, encryptSecret } from '../security/secrets.ts';
import {
  notificationConfigSchemas,
  notificationProviders,
  deliverNotification,
  sendNotification,
  type NotificationProvider,
} from './notification-adapters.ts';
import {
  parseServiceAdapterConfig,
  serviceAdapterConfigMetadata,
  serviceAdapterConfigSchemas,
  serviceAdapterProviders,
  ServiceAdapterError,
  testServiceAdapter,
  type ServiceAdapterProvider,
} from './service-adapters.ts';
import { taskRunnerReady } from './task-runner-health.ts';

const catalog = [
  ['github', 'GitHub', 'AI i GitHub', 'Konta, repozytoria, komentarze i Pull Requests'],
  ['copilot', 'Copilot SDK', 'AI i GitHub', 'Boty wykonawcze pracujące na repozytorium projektu w izolowanym środowisku'],
  ['openai', 'OpenRouter API', 'AI i GitHub', 'Lider, chat, dokumenty, grafiki i planowanie zadan'],
  ['postgres', 'PostgreSQL', 'Bazy i storage', 'Trwałe dane aplikacji i sesji'],
  ['redis', 'Redis', 'Bazy i storage', 'Kolejki i cache'],
  ['storage', 'S3 Storage', 'Bazy i storage', 'Zewnętrzny magazyn artefaktów'],
  ['docker', 'Docker', 'Serwer i CLI', 'Izolacja środowisk agentów'],
  ['node', 'Node.js', 'Serwer i CLI', 'Uruchamianie skryptów w izolowanym sandboxie bota'],
  ['python', 'Python', 'Serwer i CLI', 'Skrypty i obliczenia'],
  ['flutter', 'Flutter SDK', 'Serwer i CLI', 'Budowanie aplikacji web i mobile'],
  ['blender', 'Blender', 'CAD i grafika', 'Modelowanie 3D i eksport GLB'],
  ['freecad', 'FreeCAD', 'CAD i grafika', 'Modele i geometria CAD'],
  ['inkscape', 'Inkscape', 'CAD i grafika', 'SVG i ilustracje'],
  ['figma', 'Figma', 'CAD i grafika', 'Projekty UI/UX'],
  ['imagemagick', 'ImageMagick', 'CAD i grafika', 'Konwersje i miniatury'],
  ['ffmpeg', 'FFmpeg', 'CAD i grafika', 'Wideo i animacje'],
  ['playwright', 'Playwright MCP', 'MCP i Skills', 'Testy przeglądarkowe'],
  ['filesystem', 'Filesystem MCP', 'MCP i Skills', 'Ograniczony dostęp do katalogów roboczych'],
  ['context7', 'Context7 MCP', 'MCP i Skills', 'Dokumentacja bibliotek'],
  ['githubmcp', 'GitHub MCP', 'MCP i Skills', 'Narzędzia repozytoriów dla agentów'],
  ['security', 'Security Skills', 'MCP i Skills', 'Przegląd bezpieczeństwa kodu'],
  ['actions', 'GitHub Actions', 'DevOps', 'Odczyt check-runs i statusów CI w szczegółach PR'],
  ['sentry', 'Sentry', 'DevOps', 'Monitoring błędów'],
  ['cloudflare', 'Cloudflare', 'DevOps', 'DNS i wdrożenia'],
  ['slack', 'Slack', 'Powiadomienia', 'Alerty i raporty'],
  ['discord', 'Discord', 'Powiadomienia', 'Alerty zespołowe'],
  ['telegram', 'Telegram', 'Powiadomienia', 'Powiadomienia mobilne'],
  ['smtp', 'SMTP / Email', 'Powiadomienia', 'Wiadomości i raporty'],
  ['webhooks', 'Webhooki wychodzące', 'Powiadomienia', 'Własne zdarzenia HTTP'],
] as const;
const notificationProviderSet = new Set<string>(notificationProviders);
const serviceAdapterProviderSet = new Set<string>(serviceAdapterProviders);
const isolatedToolProviders = [
  'docker', 'node', 'python', 'flutter', 'blender', 'freecad', 'inkscape',
  'imagemagick', 'ffmpeg', 'playwright', 'filesystem', 'security',
] as const;
const supported = new Set([
  'github', 'agents', 'copilot', 'openai', 'postgres', 'actions',
  ...notificationProviders, ...serviceAdapterProviders, ...isolatedToolProviders,
]);
const botToolProviderSet = new Set<string>([
  ...serviceAdapterProviders,
  ...isolatedToolProviders,
]);
const integrationProviderIds = [
  ...notificationProviders,
  ...serviceAdapterProviders,
  ...isolatedToolProviders,
] as const;
const integrationIdSchema = z.enum(integrationProviderIds);
const runnerToolConfigSchema = z.object({ enabled: z.literal(true) }).strict();
const automationPreferencesSchema = z.object({
  automaticMerge: z.boolean(),
  automaticCheckpoints: z.boolean(),
}).strict();
const storedAutomationPreferencesSchema = automationPreferencesSchema.partial();
const runnerToolCapability = (id: string) => `provider:${id}`;

export function registerWorkspaceSettings(app: FastifyInstance, options: {
  prisma: PrismaClient; config: AppConfig; encryptionKey: () => string;
  fetcher: typeof fetch;
  authenticate: (request: FastifyRequest, mutation: boolean) => Promise<string>;
}): void {
  const { prisma, config, authenticate } = options;
  async function requireRunnerTool(id: string): Promise<void> {
    const runner = await prisma.sdkTaskRunnerHeartbeat.findUnique({
      where: { id: 'local-sdk' },
      select: { id: true, capabilities: true, lastSeenAt: true, workerVersion: true },
    });
    if (!config.SDK_TASK_EXECUTION_ENABLED || !runner || !taskRunnerReady(runner) ||
        !runner.capabilities.includes(runnerToolCapability(id))) {
      throw new ApiError(503, 'ADAPTER_RUNNER_UNAVAILABLE', `Izolowany wykonawca nie zgłosił gotowości dla ${id}.`);
    }
  }
  app.get('/api/workspace/settings', async request => {
    const userId = await authenticate(request, false);
    const [accounts, connections, bots, runner, owner] = await Promise.all([
      prisma.gitHubAccount.findMany({
        where: { userId }, select: { id: true, login: true, status: true },
      }),
      prisma.integrationConnection.findMany({
        where: { userId },
        select: {
          id: true, provider: true, label: true, enabled: true,
          deliveries: {
            orderBy: { createdAt: 'desc' },
            take: 1,
            select: { id: true, status: true, errorMessage: true, createdAt: true },
          },
        },
      }),
      prisma.bot.findMany({
        where: { userId },
        select: { id: true, name: true, integrations: { select: { connectionId: true } } },
      }),
      prisma.sdkTaskRunnerHeartbeat.findUnique({
        where: { id: 'local-sdk' },
        select: { id: true, capabilities: true, lastSeenAt: true, workerVersion: true },
      }),
      prisma.user.findUnique({
        where: { id: userId },
        select: { workspaceAutomation: true },
      }),
    ]);
    const active = accounts.filter(account => account.status === 'ACTIVE').length;
    const runnerCapabilities = runner?.capabilities ?? [];
    const runnerReady = config.SDK_TASK_EXECUTION_ENABLED && taskRunnerReady(runner);
    const storedAutomation = storedAutomationPreferencesSchema.parse(
      owner?.workspaceAutomation ?? {},
    );
    const connectionsByProvider = new Map(connections.map(connection => [connection.provider, connection]));
    return {
      integrations: catalog.map(([id, name, category, description]) => {
        const connection = connectionsByProvider.get(id);
        const assignedBots = connection
          ? bots.filter(bot => bot.integrations.some(binding => binding.connectionId === connection.id))
            .map(({ id: botId, name: botName }) => ({ id: botId, name: botName }))
          : [];
        return {
          id, name, category, description, supported: supported.has(id),
          status: notificationProviderSet.has(id) ? (connection?.enabled ? 'CONFIGURED' : 'NOT_CONFIGURED')
            : serviceAdapterProviderSet.has(id) ? (connection?.enabled ? 'CONFIGURED' : 'NOT_CONFIGURED')
            : isolatedToolProviders.some(provider => provider === id)
              ? (runnerReady && runnerCapabilities.includes(runnerToolCapability(id)) ? 'AVAILABLE' : 'UNAVAILABLE')
            : id === 'postgres' ? 'CONFIGURED'
            : id === 'openai' ? ((config.AI_ENABLED || config.OPENAI_ANALYSIS_ENABLED) && config.OPENROUTER_API_KEY ? 'CONFIGURED' : 'NOT_CONFIGURED')
            : id === 'github' || id === 'actions' ? (active > 0 ? 'CONFIGURED' : 'NOT_CONFIGURED')
            : id === 'copilot' ? (runnerReady ? 'CONFIGURED' : config.SDK_TASK_EXECUTION_ENABLED ? 'UNAVAILABLE' : config.SDK_METADATA_ENABLED ? 'METADATA_ONLY' : 'NOT_CONFIGURED')
            : 'UNAVAILABLE',
          configuration: id === 'github' || id === 'actions' ? 'OAuth integracji projektu; nie przypisujesz kont do botów ani nie wklejasz tokenów do formularzy.'
            : id === 'openai' ? 'AI_ENABLED=true i prywatny OPENROUTER_API_KEY na serwerze. Dobor modeli uwzglednia zadanie i jego zlozonosc. Chat, PDF, lider i planowanie korzystaja z portfela tokenow. Wycena jest rezerwacja; rozliczenie opiera sie na koszcie dostawcy.'
            : id === 'postgres' ? 'DATABASE_URL jest zarządzany przez wdrożenie. Pliki są szyfrowane w bazie; zewnętrzny S3 nie jest używany.'
            : id === 'copilot' ? 'Wykonawcy wymagają SDK_TASK_EXECUTION_ENABLED=true, połączonego konta GitHub z dostępem do repozytorium i świeżego heartbeat. Wynik wymaga przeglądu przed push i PR; lider korzysta z OpenRouter. SDK_METADATA_ENABLED osobno włącza odczyt pakietów.'
            : id === 'slack' ? 'Slack Incoming Webhook. Zapisany adres jest szyfrowany; test wysyła wiadomość testową.'
            : id === 'discord' ? 'Discord Webhook. Zapisany adres jest szyfrowany; test wysyła wiadomość testową.'
            : id === 'telegram' ? 'Telegram Bot API: token bota oraz chat ID. Token jest szyfrowany; test wysyła wiadomość testową.'
            : id === 'smtp' ? 'SMTP z wymaganym TLS: host, port 465 lub 587, dane logowania oraz adresy nadawcy i odbiorcy.'
            : id === 'webhooks' ? 'Webhook HTTPS do publicznej domeny. Opcjonalny podpis HMAC-SHA256 jest wysyłany w nagłówku x-ccc-signature.'
            : serviceAdapterProviderSet.has(id) ? 'Konfiguracja jest szyfrowana. Test i operacje bota są ograniczone do odczytu i przypisanych zasobów.'
            : isolatedToolProviders.some(provider => provider === id)
              ? 'Narzędzie może działać wyłącznie w izolowanym runnerze. Nie uruchamiamy kodu na serwerze API ani nie przekazujemy botowi socketu Dockera.'
            : 'Adapter wykonawczy nie jest wdrożony. Nie można zapisać klucza ani udostępnić tej usługi botom. Obecność narzędzia na hoście nie oznacza integracji z agentem.',
          configured: Boolean(connection?.enabled),
          configurationFields: serviceAdapterProviderSet.has(id)
            ? serviceAdapterConfigMetadata[id as ServiceAdapterProvider].map(field => ({
                id: field.name,
                label: field.label,
                type: field.type === 'number' ? 'integer' : field.type,
                secret: field.type === 'password',
                required: field.required,
                description: field.description,
              }))
            : [],
          connectionLabel: connection?.label ?? null,
          lastDelivery: connection?.deliveries[0] ?? null,
          assignedBots,
          botAccessAvailable: botToolProviderSet.has(id) &&
            runnerReady && runnerCapabilities.includes(runnerToolCapability(id)),
        };
      }),
      accounts,
      security: {
        csrf: true, encryptedSecrets: true, ownerIsolation: true,
        manualApproval: true, ciPinnedToSha: true, manualTestsPinnedToSha: true,
        previewRequired: false,
        agentToolAccessAvailable: runnerReady &&
          [...botToolProviderSet].some(provider => runnerCapabilities.includes(runnerToolCapability(provider))),
        agentExecution: 'COPILOT_SDK',
        localSdkTaskRunnerAvailable: runnerReady,
      },
      automation: {
        automaticSdkStart: false,
        automaticMerge: storedAutomation.automaticMerge ?? true,
        automaticCheckpoints: storedAutomation.automaticCheckpoints ?? false,
        schedulePersistence: true,
      },
    };
  });
  app.patch('/api/workspace/settings/automation', async request => {
    const userId = await authenticate(request, true);
    const automation = parseRequest(automationPreferencesSchema, request.body);
    const updated = await prisma.user.update({
      where: { id: userId },
      data: { workspaceAutomation: automation },
      select: { workspaceAutomation: true },
    });
    return {
      automation: automationPreferencesSchema.parse(updated.workspaceAutomation),
    };
  });
  app.post('/api/workspace/settings/integrations/:id/test', async request => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(z.object({
      id: z.enum(['github', 'agents', 'postgres', 'node', 'openai', 'copilot', 'actions', ...integrationProviderIds]),
    }).strict(), request.params);
    let message: string;
    if (notificationProviderSet.has(id)) {
      parseRequest(z.object({}).strict(), request.body);
      const connection = await prisma.integrationConnection.findFirst({
        where: { userId, provider: id, enabled: true },
        select: { encryptedConfig: true },
      });
      if (!connection) throw new ApiError(409, 'INTEGRATION_NOT_CONFIGURED', 'Najpierw zapisz konfigurację tego adaptera.');
      const testMessage = {
        id: 'integration-test',
        type: 'INTEGRATION_TEST',
        title: 'Test powiadomień Copilot Control Center',
        body: `Połączenie ${id} działa. Wiadomości z botów będą wysyłane tylko przez jawnie przypisane kanały.`,
        createdAt: new Date(),
      };
      let rawConfig: unknown;
      try {
        rawConfig = JSON.parse(decryptSecret(connection.encryptedConfig, options.encryptionKey()));
      } catch (error) {
        if (!(error instanceof SyntaxError)) throw error;
        throw new ApiError(500, 'INTEGRATION_CONFIG_INVALID', 'Zapisana konfiguracja adaptera jest nieprawidłowa.');
      }
      try {
        await sendNotification(id as NotificationProvider, rawConfig, testMessage, options.fetcher);
      } catch (error) {
        if (error instanceof Error && error.name === 'AdapterDeliveryError') {
          throw new ApiError(502, 'INTEGRATION_TEST_FAILED', error.message);
        }
        throw error;
      }
      message = `Testowa wiadomość została wysłana przez ${id}.`;
    } else if (serviceAdapterProviderSet.has(id)) {
      parseRequest(z.object({}).strict(), request.body);
      const connection = await prisma.integrationConnection.findFirst({
        where: { userId, provider: id, enabled: true },
        select: { encryptedConfig: true },
      });
      if (!connection) {
        throw new ApiError(409, 'INTEGRATION_NOT_CONFIGURED', 'Najpierw zapisz konfigurację tego adaptera.');
      }
      let rawConfig: unknown;
      try {
        rawConfig = JSON.parse(decryptSecret(connection.encryptedConfig, options.encryptionKey()));
      } catch (error) {
        if (!(error instanceof SyntaxError)) throw error;
        throw new ApiError(500, 'INTEGRATION_CONFIG_INVALID', 'Zapisana konfiguracja adaptera jest nieprawidłowa.');
      }
      try {
        await testServiceAdapter(
          id as ServiceAdapterProvider,
          parseServiceAdapterConfig(id as ServiceAdapterProvider, rawConfig),
          options.fetcher,
        );
      } catch (error) {
        if (error instanceof ServiceAdapterError) {
          throw new ApiError(502, 'INTEGRATION_TEST_FAILED', error.message);
        }
        throw error;
      }
      message = `Test połączenia ${id} zakończył się powodzeniem.`;
    } else if (isolatedToolProviders.some(provider => provider === id)) {
      parseRequest(z.object({}).strict(), request.body);
      await requireRunnerTool(id);
      const connection = await prisma.integrationConnection.findFirst({
        where: { userId, provider: id, enabled: true },
        select: { id: true },
      });
      if (!connection) {
        throw new ApiError(409, 'INTEGRATION_NOT_CONFIGURED', 'Najpierw włącz ten adapter dla swojego konta.');
      }
      message = `Izolowany wykonawca ${id} zgłosił gotowość.`;
    } else if (id === 'postgres') {
      await prisma.$queryRaw`SELECT 1`;
      message = 'Połączenie PostgreSQL działa.';
    } else if (id === 'github' || id === 'actions' || id === 'agents') {
      const { accountId } = parseRequest(z.object({ accountId: z.string().cuid() }).strict(), request.body);
      const account = await prisma.gitHubAccount.findFirst({ where: { id: accountId, userId, status: 'ACTIVE' } });
      if (!account) throw new ApiError(404, 'GITHUB_ACCOUNT_NOT_AVAILABLE', 'Wybierz własne aktywne konto.');
      if (account.tokenExpiresAt && account.tokenExpiresAt <= new Date()) {
        throw new ApiError(401, 'GITHUB_REAUTH_REQUIRED', 'Token konta wygasł. Połącz konto ponownie.');
      }
      let response: Response;
      try {
        response = await options.fetcher('https://api.github.com/user', {
          headers: { accept: 'application/vnd.github+json', authorization: `Bearer ${decryptSecret(account.encryptedAccessToken, options.encryptionKey())}` },
          redirect: 'error', signal: AbortSignal.timeout(10_000),
        });
      } catch (error) {
        if (!(error instanceof TypeError) && !(error instanceof DOMException)) throw error;
        throw new ApiError(502, 'GITHUB_UNAVAILABLE', 'Nie udało się połączyć z GitHub.');
      }
      if (!response.ok) throw new ApiError(502, 'GITHUB_CONNECTION_FAILED', `GitHub zwrócił HTTP ${response.status}.`);
      const identity = z.object({ id: z.number().int(), login: z.string() }).safeParse(await response.json());
      if (!identity.success || String(identity.data.id) !== account.githubUserId) {
        throw new ApiError(502, 'GITHUB_IDENTITY_MISMATCH', 'GitHub nie potwierdził tożsamości wybranego konta.');
      }
      message = `GitHub potwierdził konto @${identity.data.login}. Dostęp do PR i CI jest sprawdzany osobno dla repozytorium.`;
    } else if (id === 'copilot') {
      parseRequest(z.object({}).strict(), request.body ?? {});
      const runner = config.SDK_TASK_EXECUTION_ENABLED
        ? await prisma.sdkTaskRunnerHeartbeat.findUnique({ where: { id: 'local-sdk' } }) : null;
      if (config.SDK_TASK_EXECUTION_ENABLED && !taskRunnerReady(runner)) {
        throw new ApiError(503, 'SDK_EXECUTION_UNAVAILABLE', 'Izolowany wykonawca SDK nie zgłosił gotowości.');
      }
      if (!config.SDK_TASK_EXECUTION_ENABLED && !config.SDK_METADATA_ENABLED) {
        throw new ApiError(409, 'INTEGRATION_NOT_CONFIGURED', 'Usługa jest wyłączona w konfiguracji serwera.');
      }
      message = config.SDK_TASK_EXECUTION_ENABLED
        ? 'Worker Copilot SDK zgłasza gotowość. Nie wykonano płatnej sesji modelu; działanie konkretnego zadania potwierdzają jego pliki i testy.'
        : 'Włączony jest tylko odczyt metadanych. Wykonanie wymaga SDK_TASK_EXECUTION_ENABLED oraz gotowego workera.';
    } else {
      if (!(config.AI_ENABLED || config.OPENAI_ANALYSIS_ENABLED) || !config.OPENROUTER_API_KEY) throw new ApiError(409, 'INTEGRATION_NOT_CONFIGURED', 'Usługa jest wyłączona w konfiguracji serwera.');
      message = 'Konfiguracja OpenRouter jest wlaczona. Nie wykonano platnego wywolania ani weryfikacji salda dostawcy.';
    }
    await prisma.auditEvent.create({ data: {
      userId, action: 'INTEGRATION_CHECKED', targetType: 'Integration', targetId: id,
    } });
    return { message, checkedAt: new Date().toISOString() };
  });

  app.put('/api/workspace/settings/integrations/:id/config', async request => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(z.object({ id: integrationIdSchema }).strict(), request.params);
    const schema = notificationProviderSet.has(id)
      ? notificationConfigSchemas[id as NotificationProvider]
      : serviceAdapterProviderSet.has(id)
        ? serviceAdapterConfigSchemas[id as ServiceAdapterProvider]
        : runnerToolConfigSchema;
    const body = parseRequest(z.object({
      label: z.string().trim().min(1).max(80).default(id),
      configuration: schema,
    }).strict(), request.body);
    const connection = await prisma.integrationConnection.upsert({
      where: { userId_provider: { userId, provider: id } },
      create: {
        userId, provider: id, label: body.label, enabled: true,
        encryptedConfig: encryptSecret(JSON.stringify(body.configuration), options.encryptionKey()),
      },
      update: {
        label: body.label, enabled: true,
        encryptedConfig: encryptSecret(JSON.stringify(body.configuration), options.encryptionKey()),
      },
      select: { id: true, provider: true, label: true, enabled: true, updatedAt: true },
    });
    await prisma.auditEvent.create({
      data: { userId, action: 'INTEGRATION_CONFIGURED', targetType: 'Integration', targetId: id },
    });
    return { connection };
  });

  app.delete('/api/workspace/settings/integrations/:id/config', async request => {
    const userId = await authenticate(request, true);
    const { id } = parseRequest(z.object({ id: integrationIdSchema }).strict(), request.params);
    const removed = await prisma.integrationConnection.deleteMany({ where: { userId, provider: id } });
    if (!removed.count) throw new ApiError(404, 'INTEGRATION_NOT_CONFIGURED', 'Ten kanał nie ma zapisanej konfiguracji.');
    await prisma.auditEvent.create({
      data: { userId, action: 'INTEGRATION_REMOVED', targetType: 'Integration', targetId: id },
    });
    return { id, configured: false };
  });

  app.put('/api/bots/:botId/integrations/:id', async request => {
    const userId = await authenticate(request, true);
    const { botId, id } = parseRequest(z.object({
      botId: z.string().cuid(), id: integrationIdSchema,
    }).strict(), request.params);
    if (botToolProviderSet.has(id)) {
      await requireRunnerTool(id);
    }
    const [bot, connection] = await Promise.all([
      prisma.bot.findFirst({ where: { id: botId, userId }, select: { id: true } }),
      prisma.integrationConnection.findFirst({
        where: { userId, provider: id, enabled: true },
        select: { id: true },
      }),
    ]);
    if (!bot) throw new ApiError(404, 'BOT_NOT_FOUND', 'Nie znaleziono bota.');
    if (!connection) throw new ApiError(409, 'INTEGRATION_NOT_CONFIGURED', 'Najpierw skonfiguruj adapter.');
    const binding = await prisma.botIntegration.upsert({
      where: { botId_connectionId: { botId, connectionId: connection.id } },
      create: { botId, connectionId: connection.id },
      update: {},
    });
    await prisma.auditEvent.create({
      data: {
        userId, botId,
        action: notificationProviderSet.has(id) ? 'BOT_NOTIFICATION_CHANNEL_ADDED' : 'BOT_TOOL_ADAPTER_ADDED',
        targetType: 'Integration', targetId: id,
      },
    });
    return { binding };
  });

  app.delete('/api/bots/:botId/integrations/:id', async request => {
    const userId = await authenticate(request, true);
    const { botId, id } = parseRequest(z.object({
      botId: z.string().cuid(), id: integrationIdSchema,
    }).strict(), request.params);
    const removed = await prisma.botIntegration.deleteMany({
      where: { botId, bot: { userId }, connection: { provider: id, userId } },
    });
    if (!removed.count) throw new ApiError(404, 'BOT_INTEGRATION_NOT_FOUND', 'Nie znaleziono przypisania adaptera do bota.');
    await prisma.auditEvent.create({
      data: {
        userId, botId,
        action: notificationProviderSet.has(id) ? 'BOT_NOTIFICATION_CHANNEL_REMOVED' : 'BOT_TOOL_ADAPTER_REMOVED',
        targetType: 'Integration', targetId: id,
      },
    });
    return { botId, id, connected: false };
  });

  app.post('/api/workspace/settings/integrations/deliveries/:deliveryId/retry', async request => {
    const userId = await authenticate(request, true);
    const { deliveryId } = parseRequest(z.object({ deliveryId: z.string().cuid() }).strict(), request.params);
    const delivery = await prisma.integrationDelivery.findFirst({
      where: { id: deliveryId, connection: { userId } },
      select: {
        connection: { select: { id: true } },
        notification: {
          select: { id: true, userId: true, botId: true, type: true, title: true, body: true, createdAt: true },
        },
      },
    });
    if (!delivery) throw new ApiError(404, 'INTEGRATION_DELIVERY_NOT_FOUND', 'Nie znaleziono dostawy powiadomienia.');
    if (delivery.notification.botId) {
      const assignment = await prisma.botIntegration.findFirst({
        where: {
          botId: delivery.notification.botId,
          connectionId: delivery.connection.id,
        },
        select: { botId: true },
      });
      if (!assignment) {
        throw new ApiError(409, 'BOT_INTEGRATION_NOT_FOUND', 'Najpierw ponownie przypisz kanał do bota.');
      }
    }
    await deliverNotification(
      { prisma, encryptionKey: options.encryptionKey, fetcher: options.fetcher },
      delivery.notification,
      delivery.connection.id,
    );
    const updated = await prisma.integrationDelivery.findUnique({
      where: {
        connectionId_notificationId: {
          connectionId: delivery.connection.id,
          notificationId: delivery.notification.id,
        },
      },
      select: { status: true, errorMessage: true },
    });
    return { delivery: updated };
  });
}
