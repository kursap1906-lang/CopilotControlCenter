import { randomBytes } from 'node:crypto';
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { z } from 'zod';
import type { AppConfig } from '../config.ts';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { createRandomToken, decryptSecret, encryptSecret, hashToken } from '../security/secrets.ts';
import { ApiError, isUniqueConstraintError, parseRequest } from '../http/errors.ts';
import { AdapterDeliveryError } from './notification-adapters.ts';
import {
  NotificationService,
  pushSubscriptionSchema,
  type NotificationChannel,
} from './notification-service.ts';

const discordTokenSchema = z.object({
  access_token: z.string().min(1),
  refresh_token: z.string().min(1),
  expires_in: z.number().int().positive(),
  token_type: z.literal('Bearer'),
}).passthrough();
const discordIdentitySchema = z.object({
  id: z.string().regex(/^\d{17,20}$/),
  username: z.string().min(1).max(64),
});
const discordGuildSchema = z.object({
  id: z.string().regex(/^\d{17,20}$/),
  name: z.string().min(1).max(100),
  permissions: z.string().regex(/^\d+$/),
});
const discordChannelSchema = z.object({
  id: z.string().regex(/^\d{17,20}$/),
  name: z.string().min(1).max(100),
  type: z.number().int(),
  guild_id: z.string().regex(/^\d{17,20}$/),
});
const telegramUpdateSchema = z.object({
  message: z.object({
    from: z.object({
      id: z.union([z.number().int(), z.string()]),
      username: z.string().optional(),
    }),
    chat: z.object({
      id: z.union([z.number().int(), z.string()]),
      type: z.enum(['private', 'group', 'supergroup', 'channel']),
      title: z.string().optional(),
    }),
    text: z.string().optional(),
  }),
}).passthrough();

type SettingsRouteOptions = {
  prisma: PrismaClient;
  config: AppConfig;
  service: NotificationService;
  encryptionKey: () => string;
  fetcher: typeof fetch;
  authenticate: (request: FastifyRequest, mutation: boolean) => Promise<string>;
};

function notificationError(error: unknown): never {
  if (error instanceof AdapterDeliveryError) {
    throw new ApiError(502, 'NOTIFICATION_DELIVERY_FAILED', error.message);
  }
  if (error instanceof z.ZodError) {
    throw new ApiError(400, 'INVALID_REQUEST', 'Dane powiadomienia są nieprawidłowe.');
  }
  throw error;
}

function discordCallbackUrl(config: AppConfig): string {
  return `${config.PUBLIC_API_URL.replace(/\/$/, '')}/api/notifications/discord/callback`;
}

function discordAuthorizeUrl(config: AppConfig, state: string): string {
  const url = new URL('https://discord.com/oauth2/authorize');
  url.searchParams.set('client_id', config.DISCORD_CLIENT_ID!);
  url.searchParams.set('response_type', 'code');
  url.searchParams.set('redirect_uri', discordCallbackUrl(config));
  url.searchParams.set('scope', 'identify guilds');
  url.searchParams.set('state', state);
  return url.toString();
}

function discordPermissionAllowed(permissions: string): boolean {
  try {
    const bits = BigInt(permissions);
    return (bits & 8n) !== 0n || (bits & 32n) !== 0n;
  } catch {
    return false;
  }
}

const discordBotGuildCache = new Map<string, { present: boolean; expiresAt: number }>();

async function discordBotCanAccessGuild(guildId: string, botToken: string, fetcher: typeof fetch): Promise<boolean> {
  const cached = discordBotGuildCache.get(guildId);
  if (cached && cached.expiresAt > Date.now()) return cached.present;
  let response: Response;
  try {
    response = await fetcher(`https://discord.com/api/v10/guilds/${guildId}`, {
      headers: { authorization: `Bot ${botToken}` },
      redirect: 'error',
      signal: AbortSignal.timeout(10_000),
    });
  } catch (error) {
    if (!(error instanceof TypeError) && !(error instanceof DOMException)) throw error;
    throw new ApiError(502, 'DISCORD_GUILDS_UNAVAILABLE', 'Nie udało się zweryfikować serwerów Discord.');
  }
  if (response.status === 403 || response.status === 404) {
    if (discordBotGuildCache.size >= 500 && !discordBotGuildCache.has(guildId)) {
      const oldest = discordBotGuildCache.keys().next().value;
      if (oldest) discordBotGuildCache.delete(oldest);
    }
    discordBotGuildCache.set(guildId, { present: false, expiresAt: Date.now() + 60_000 });
    return false;
  }
  if (!response.ok) {
    throw new ApiError(502, 'DISCORD_GUILDS_UNAVAILABLE', 'Nie udało się zweryfikować serwerów Discord.');
  }
  const guild = z.object({ id: z.string() }).safeParse(await response.json());
  if (!guild.success || guild.data.id !== guildId) {
    throw new ApiError(502, 'DISCORD_INVALID_RESPONSE', 'Discord zwrócił nieprawidłowy serwer.');
  }
  if (discordBotGuildCache.size >= 500 && !discordBotGuildCache.has(guildId)) {
    const oldest = discordBotGuildCache.keys().next().value;
    if (oldest) discordBotGuildCache.delete(oldest);
  }
  discordBotGuildCache.set(guildId, { present: true, expiresAt: Date.now() + 60_000 });
  return true;
}

function sameOriginCallback(config: AppConfig, path: string): string {
  return new URL(path, config.APP_ORIGIN).toString();
}

export function registerNotificationRoutes(app: FastifyInstance, options: SettingsRouteOptions): void {
  const { prisma, config, service, authenticate, fetcher } = options;

  async function discordAccessToken(userId: string): Promise<string> {
    const settings = await prisma.notificationSettings.findUnique({
      where: { userId },
      select: {
        encryptedDiscordAccessToken: true,
        encryptedDiscordRefreshToken: true,
        discordTokenExpiresAt: true,
      },
    });
    if (!settings?.encryptedDiscordAccessToken) {
      throw new ApiError(409, 'DISCORD_NOT_CONNECTED', 'Najpierw połącz konto Discord.');
    }
    if (settings.discordTokenExpiresAt && settings.discordTokenExpiresAt > new Date(Date.now() + 30_000)) {
      return decryptSecret(settings.encryptedDiscordAccessToken, options.encryptionKey());
    }
    if (!settings.encryptedDiscordRefreshToken || !config.DISCORD_CLIENT_ID || !config.DISCORD_CLIENT_SECRET) {
      throw new ApiError(401, 'DISCORD_REAUTH_REQUIRED', 'Połącz konto Discord ponownie.');
    }
    let response: Response;
    try {
      response = await fetcher('https://discord.com/api/v10/oauth2/token', {
        method: 'POST',
        headers: { 'content-type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({
          client_id: config.DISCORD_CLIENT_ID,
          client_secret: config.DISCORD_CLIENT_SECRET,
          grant_type: 'refresh_token',
          refresh_token: decryptSecret(settings.encryptedDiscordRefreshToken, options.encryptionKey()),
        }),
        redirect: 'error',
        signal: AbortSignal.timeout(10_000),
      });
    } catch (error) {
      if (!(error instanceof TypeError) && !(error instanceof DOMException)) throw error;
      throw new ApiError(502, 'DISCORD_UNAVAILABLE', 'Nie udało się odświeżyć połączenia Discord.');
    }
    if (!response.ok) throw new ApiError(401, 'DISCORD_REAUTH_REQUIRED', 'Połącz konto Discord ponownie.');
    const token = discordTokenSchema.safeParse(await response.json());
    if (!token.success) throw new ApiError(502, 'DISCORD_INVALID_RESPONSE', 'Discord zwrócił nieprawidłowy token.');
    await prisma.notificationSettings.update({
      where: { userId },
      data: {
        encryptedDiscordAccessToken: encryptSecret(token.data.access_token, options.encryptionKey()),
        encryptedDiscordRefreshToken: encryptSecret(token.data.refresh_token, options.encryptionKey()),
        discordTokenExpiresAt: new Date(Date.now() + token.data.expires_in * 1000),
      },
    });
    return token.data.access_token;
  }

  async function accessibleDiscordGuilds(userId: string) {
    if (!config.DISCORD_BOT_TOKEN) {
      throw new ApiError(503, 'DISCORD_BOT_NOT_CONFIGURED', 'Centralny bot Discord nie jest skonfigurowany.');
    }
    const accessToken = await discordAccessToken(userId);
    let userResponse: Response;
    try {
      userResponse = await fetcher('https://discord.com/api/v10/users/@me/guilds?limit=200', {
        headers: { authorization: `Bearer ${accessToken}` },
        redirect: 'error',
        signal: AbortSignal.timeout(10_000),
      });
    } catch (error) {
      if (!(error instanceof TypeError) && !(error instanceof DOMException)) throw error;
      throw new ApiError(502, 'DISCORD_GUILDS_UNAVAILABLE', 'Nie udało się zweryfikować serwerów Discord.');
    }
    if (!userResponse.ok) {
      throw new ApiError(502, 'DISCORD_GUILDS_UNAVAILABLE', 'Nie udało się zweryfikować serwerów Discord.');
    }
    let payload: unknown;
    try {
      payload = await userResponse.json();
    } catch {
      throw new ApiError(502, 'DISCORD_INVALID_RESPONSE', 'Discord zwrócił nieprawidłową listę serwerów.');
    }
    const userGuilds = z.array(discordGuildSchema).safeParse(payload);
    if (!userGuilds.success) {
      throw new ApiError(502, 'DISCORD_INVALID_RESPONSE', 'Discord zwrócił nieprawidłową listę serwerów.');
    }
    const accessibleGuilds = userGuilds.data.filter(guild => discordPermissionAllowed(guild.permissions));
    const botPresence = new Map<string, boolean>();
    for (let index = 0; index < accessibleGuilds.length; index += 5) {
      const batch = accessibleGuilds.slice(index, index + 5);
      const results = await Promise.all(batch.map(async guild => [
        guild.id,
        await discordBotCanAccessGuild(guild.id, config.DISCORD_BOT_TOKEN!, fetcher),
      ] as const));
      for (const [guildId, present] of results) botPresence.set(guildId, present);
    }
    return accessibleGuilds.map(guild => ({ ...guild, botPresent: botPresence.get(guild.id) === true }));
  }

  app.get('/api/notifications/settings', async request => {
    const userId = await authenticate(request, false);
    return service.settingsFor(userId);
  });

  app.post('/api/notifications/push-subscriptions', async request => {
    const userId = await authenticate(request, true);
    const body = parseRequest(z.object({
      subscription: pushSubscriptionSchema,
      installedPwa: z.boolean().default(false),
    }).strict(), request.body);
    try {
      const subscription = await service.registerPush(userId, body.subscription, body.installedPwa);
      return { subscription, status: 'ENABLED' as const };
    } catch (error) {
      notificationError(error);
    }
  });

  app.delete('/api/notifications/push-subscriptions/:subscriptionId', async request => {
    const userId = await authenticate(request, true);
    const { subscriptionId } = parseRequest(
      z.object({ subscriptionId: z.string().cuid() }).strict(),
      request.params,
    );
    try {
      await service.removePush(userId, subscriptionId);
      return { id: subscriptionId, removed: true };
    } catch (error) {
      notificationError(error);
    }
  });

  app.delete('/api/notifications/push-subscriptions/current', async request => {
    const userId = await authenticate(request, true);
    const body = parseRequest(z.object({
      endpoint: z.url().max(4096).refine(value => {
        const url = new URL(value);
        return url.protocol === 'https:' && !url.username && !url.password && !url.hash;
      }),
    }).strict(), request.body);
    const result = await prisma.webPushSubscription.deleteMany({
      where: { userId, endpointHash: hashToken(body.endpoint) },
    });
    return { removed: result.count > 0 };
  });

  app.patch('/api/notifications/preferences', async request => {
    const userId = await authenticate(request, true);
    const body = parseRequest(z.object({
      channels: z.record(z.string(), z.boolean()).default({}),
      categories: z.record(z.string(), z.boolean()).default({}),
      enabled: z.boolean().optional(),
    }).strict(), request.body);
    try {
      await service.updatePreferences(userId, body.channels, body.categories, body.enabled);
      return { preferences: await service.settingsFor(userId) };
    } catch (error) {
      notificationError(error);
    }
  });

  app.post('/api/notifications/email/enable', {
    config: { rateLimit: { max: 5, timeWindow: '15 minutes' } },
  }, async request => {
    const userId = await authenticate(request, true);
    parseRequest(z.object({}).strict(), request.body);
    const [user, settings] = await Promise.all([
      prisma.user.findUnique({ where: { id: userId }, select: { email: true } }),
      prisma.notificationSettings.findUnique({
        where: { userId },
        select: { emailAddress: true, emailVerifiedAt: true },
      }),
    ]);
    if (!user?.email) {
      throw new ApiError(409, 'EMAIL_ADDRESS_REQUIRED', 'Najpierw dodaj adres e-mail do konta.');
    }
    const accountEmail = user.email.trim().toLowerCase();
    const verifiedAccountEmail = settings?.emailAddress?.trim().toLowerCase() === accountEmail &&
      settings.emailVerifiedAt;
    if (verifiedAccountEmail) {
      await prisma.notificationSettings.update({
        where: { userId },
        data: { emailEnabled: true },
      });
      return { status: 'ENABLED' as const, emailAddress: accountEmail };
    }
    try {
      await service.createEmailChallenge(userId, accountEmail);
      return {
        status: 'REQUIRES_PERMISSION' as const,
        emailAddress: accountEmail,
        message: 'Wysłaliśmy kod weryfikacyjny na adres e-mail konta.',
      };
    } catch (error) {
      notificationError(error);
    }
  });

  app.put('/api/notifications/email/address', {
    config: { rateLimit: { max: 5, timeWindow: '15 minutes' } },
  }, async request => {
    const userId = await authenticate(request, true);
    const body = parseRequest(z.object({ email: z.email().max(254) }).strict(), request.body);
    const user = await prisma.user.findUnique({
      where: { id: userId },
      select: { email: true },
    });
    const accountEmail = user?.email?.trim().toLowerCase();
    if (!accountEmail) {
      throw new ApiError(409, 'EMAIL_ADDRESS_REQUIRED', 'Najpierw dodaj adres e-mail do konta.');
    }
    if (body.email.trim().toLowerCase() !== accountEmail) {
      throw new ApiError(409, 'EMAIL_MUST_MATCH_ACCOUNT', 'Powiadomienia e-mail są wysyłane na adres przypisany do konta.');
    }
    try {
      await service.createEmailChallenge(userId, accountEmail);
      return {
        status: 'REQUIRES_PERMISSION' as const,
        emailAddress: accountEmail,
        message: 'Wysłaliśmy kod weryfikacyjny na adres e-mail konta.',
      };
    } catch (error) {
      notificationError(error);
    }
  });

  app.post('/api/notifications/email/verify', {
    config: { rateLimit: { max: 5, timeWindow: '15 minutes' } },
  }, async request => {
    const userId = await authenticate(request, true);
    const body = parseRequest(z.object({ code: z.string().regex(/^\d{6}$/) }).strict(), request.body);
    try {
      await service.verifyEmailChallenge(userId, body.code);
      return { status: 'ENABLED' as const };
    } catch (error) {
      notificationError(error);
    }
  });

  app.delete('/api/notifications/email', async request => {
    const userId = await authenticate(request, true);
    await prisma.notificationSettings.updateMany({
      where: { userId },
      data: { emailEnabled: false, emailChallengeHash: null, emailChallengeExpiresAt: null },
    });
    return { status: 'DISABLED' as const };
  });

  app.post('/api/notifications/:channel/test', async request => {
    const userId = await authenticate(request, true);
    const { channel } = parseRequest(z.object({
      channel: z.enum(['browserPush', 'pwa', 'discord', 'telegram', 'email']),
    }).strict(), request.params);
    parseRequest(z.object({}).strict(), request.body);
    try {
      await service.test(userId, channel as NotificationChannel | 'pwa');
      return { status: 'ACCEPTED' as const, message: 'Usługa kanału przyjęła testowe powiadomienie.' };
    } catch (error) {
      notificationError(error);
    }
  });

  app.post('/api/notifications/discord/connect', {
    config: { rateLimit: { max: 10, timeWindow: '15 minutes' } },
  }, async request => {
    const userId = await authenticate(request, true);
    parseRequest(z.object({}).strict(), request.body);
    if (!config.DISCORD_CLIENT_ID || !config.DISCORD_CLIENT_SECRET) {
      throw new ApiError(503, 'DISCORD_OAUTH_NOT_CONFIGURED', 'OAuth2 Discord nie jest skonfigurowany.');
    }
    const state = createRandomToken(32);
    await service.startDiscordOAuth(userId, state);
    return { authorizationUrl: discordAuthorizeUrl(config, state) };
  });

  app.get('/api/notifications/discord/callback', async (request, reply) => {
    const query = parseRequest(z.object({
      code: z.string().min(1).optional(),
      state: z.string().min(32).max(128),
      error: z.string().optional(),
    }).strict(), request.query);
    if (query.error || !query.code) {
      return reply.redirect(sameOriginCallback(config, '/workspace?tab=settings&section=notifications&notification=discord_cancelled'));
    }
    const link = await prisma.notificationLinkToken.findFirst({
      where: {
        provider: 'discord',
        tokenHash: hashToken(query.state),
        consumedAt: null,
        expiresAt: { gt: new Date() },
      },
      select: { id: true, userId: true },
    });
    if (!link || !config.DISCORD_CLIENT_ID || !config.DISCORD_CLIENT_SECRET) {
      throw new ApiError(400, 'INVALID_DISCORD_STATE', 'Autoryzacja Discord wygasła. Rozpocznij łączenie ponownie.');
    }
    let tokenResponse: Response;
    try {
      tokenResponse = await fetcher('https://discord.com/api/v10/oauth2/token', {
        method: 'POST',
        headers: { 'content-type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({
          client_id: config.DISCORD_CLIENT_ID,
          client_secret: config.DISCORD_CLIENT_SECRET,
          grant_type: 'authorization_code',
          code: query.code,
          redirect_uri: discordCallbackUrl(config),
        }),
        redirect: 'error',
        signal: AbortSignal.timeout(10_000),
      });
    } catch (error) {
      if (!(error instanceof TypeError) && !(error instanceof DOMException)) throw error;
      throw new ApiError(502, 'DISCORD_UNAVAILABLE', 'Nie udało się połączyć z Discord.');
    }
    if (!tokenResponse.ok) throw new ApiError(502, 'DISCORD_OAUTH_FAILED', 'Discord odrzucił autoryzację.');
    const token = discordTokenSchema.safeParse(await tokenResponse.json());
    if (!token.success) throw new ApiError(502, 'DISCORD_INVALID_RESPONSE', 'Discord zwrócił nieprawidłowy token.');
    const identityResponse = await fetcher('https://discord.com/api/v10/users/@me', {
      headers: { authorization: `Bearer ${token.data.access_token}` },
      redirect: 'error',
      signal: AbortSignal.timeout(10_000),
    });
    if (!identityResponse.ok) throw new ApiError(502, 'DISCORD_IDENTITY_FAILED', 'Discord nie potwierdził konta.');
    const identity = discordIdentitySchema.safeParse(await identityResponse.json());
    if (!identity.success) throw new ApiError(502, 'DISCORD_INVALID_RESPONSE', 'Discord zwrócił nieprawidłową tożsamość.');
    try {
      await prisma.$transaction(async transaction => {
        const consumed = await transaction.notificationLinkToken.updateMany({
          where: { id: link.id, consumedAt: null, expiresAt: { gt: new Date() } },
          data: { consumedAt: new Date() },
        });
        if (consumed.count !== 1) {
          throw new ApiError(409, 'DISCORD_STATE_USED', 'Autoryzacja Discord została już wykorzystana.');
        }
        await transaction.notificationSettings.upsert({
          where: { userId: link.userId },
          create: {
            userId: link.userId,
            discordUserId: identity.data.id,
            discordUsername: identity.data.username,
            encryptedDiscordAccessToken: encryptSecret(token.data.access_token, options.encryptionKey()),
            encryptedDiscordRefreshToken: encryptSecret(token.data.refresh_token, options.encryptionKey()),
            discordTokenExpiresAt: new Date(Date.now() + token.data.expires_in * 1000),
          },
          update: {
            discordUserId: identity.data.id,
            discordUsername: identity.data.username,
            discordGuildId: null,
            discordChannelId: null,
            encryptedDiscordAccessToken: encryptSecret(token.data.access_token, options.encryptionKey()),
            encryptedDiscordRefreshToken: encryptSecret(token.data.refresh_token, options.encryptionKey()),
            discordTokenExpiresAt: new Date(Date.now() + token.data.expires_in * 1000),
          },
        });
        await transaction.$executeRaw`
          UPDATE "NotificationSettings"
          SET channels = channels || '{"discord":true}'::jsonb
          WHERE "userId" = ${link.userId}
        `;
      });
    } catch (error) {
      if (isUniqueConstraintError(error)) {
        throw new ApiError(409, 'DISCORD_ACCOUNT_ALREADY_LINKED', 'To konto Discord jest już połączone z innym kontem aplikacji.');
      }
      throw error;
    }
    return reply.redirect(sameOriginCallback(config, '/workspace?tab=settings&section=notifications&notification=discord_connected'));
  });

  app.get('/api/notifications/discord/guilds', async request => {
    const userId = await authenticate(request, false);
    const guilds = await accessibleDiscordGuilds(userId);
    const inviteUrl = config.DISCORD_CLIENT_ID
      ? new URL(`https://discord.com/oauth2/authorize?client_id=${encodeURIComponent(config.DISCORD_CLIENT_ID)}&scope=bot%20applications.commands&permissions=3072`).toString()
      : null;
    return { guilds, inviteUrl };
  });

  app.get('/api/notifications/discord/guilds/:guildId/channels', async request => {
    const userId = await authenticate(request, false);
    const { guildId } = parseRequest(
      z.object({ guildId: z.string().regex(/^\d{17,20}$/) }).strict(),
      request.params,
    );
    const guild = (await accessibleDiscordGuilds(userId)).find(item => item.id === guildId);
    if (!guild || !guild.botPresent || !config.DISCORD_BOT_TOKEN) {
      throw new ApiError(403, 'DISCORD_GUILD_UNAVAILABLE', 'Nie masz uprawnień lub bot nie należy do tego serwera.');
    }
    const response = await fetcher(`https://discord.com/api/v10/guilds/${guildId}/channels`, {
      headers: { authorization: `Bot ${config.DISCORD_BOT_TOKEN}` },
      redirect: 'error',
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) throw new ApiError(502, 'DISCORD_CHANNELS_UNAVAILABLE', 'Nie udało się pobrać kanałów serwera.');
    const channels = z.array(discordChannelSchema).safeParse(await response.json());
    if (!channels.success) throw new ApiError(502, 'DISCORD_INVALID_RESPONSE', 'Discord zwrócił nieprawidłową listę kanałów.');
    return {
      channels: channels.data.filter(channel => channel.guild_id === guildId && [0, 5].includes(channel.type))
        .map(({ id, name, type }) => ({ id, name, type })),
    };
  });

  app.put('/api/notifications/discord/channel', async request => {
    const userId = await authenticate(request, true);
    const body = parseRequest(z.object({
      guildId: z.string().regex(/^\d{17,20}$/),
      channelId: z.string().regex(/^\d{17,20}$/),
    }).strict(), request.body);
    const guild = (await accessibleDiscordGuilds(userId)).find(item => item.id === body.guildId);
    if (!guild || !guild.botPresent) {
      throw new ApiError(403, 'DISCORD_GUILD_UNAVAILABLE', 'Nie masz uprawnień lub bot nie należy do tego serwera.');
    }
    const response = await fetcher(`https://discord.com/api/v10/guilds/${body.guildId}/channels`, {
      headers: { authorization: `Bot ${config.DISCORD_BOT_TOKEN}` },
      redirect: 'error',
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) throw new ApiError(502, 'DISCORD_CHANNELS_UNAVAILABLE', 'Nie udało się zweryfikować kanału.');
    const channels = z.array(discordChannelSchema).safeParse(await response.json());
    if (!channels.success || !channels.data.some(channel =>
      channel.id === body.channelId && channel.guild_id === body.guildId && [0, 5].includes(channel.type))) {
      throw new ApiError(400, 'DISCORD_CHANNEL_INVALID', 'Wybierz kanał tekstowy z dostępnego serwera.');
    }
    await prisma.notificationSettings.update({
      where: { userId },
      data: { discordGuildId: body.guildId, discordChannelId: body.channelId },
    });
    return { connected: true };
  });

  app.delete('/api/notifications/discord', async request => {
    const userId = await authenticate(request, true);
    await prisma.notificationSettings.updateMany({
      where: { userId },
      data: {
        discordUserId: null,
        discordUsername: null,
        discordGuildId: null,
        discordChannelId: null,
        encryptedDiscordAccessToken: null,
        encryptedDiscordRefreshToken: null,
        discordTokenExpiresAt: null,
      },
    });
    return { connected: false };
  });

  app.post('/api/notifications/telegram/connect', {
    config: { rateLimit: { max: 10, timeWindow: '15 minutes' } },
  }, async request => {
    const userId = await authenticate(request, true);
    parseRequest(z.object({}).strict(), request.body);
    const botUsername = config.TELEGRAM_BOT_USERNAME;
    if (!botUsername || !config.TELEGRAM_BOT_TOKEN || !config.TELEGRAM_WEBHOOK_SECRET) {
      throw new ApiError(503, 'TELEGRAM_NOT_CONFIGURED', 'Bot Telegram nie jest skonfigurowany.');
    }
    const token = randomBytes(32).toString('base64url');
    await service.createTelegramLink(userId, token);
    return {
      privateUrl: `https://t.me/${botUsername}?start=${encodeURIComponent(token)}`,
      groupUrl: `https://t.me/${botUsername}?startgroup=${encodeURIComponent(token)}`,
      expiresInSeconds: 600,
    };
  });

  app.delete('/api/notifications/telegram', async request => {
    const userId = await authenticate(request, true);
    await prisma.notificationSettings.updateMany({
      where: { userId },
      data: { telegramChatId: null, telegramChatType: null, telegramUsername: null },
    });
    return { connected: false };
  });

  app.post('/api/webhooks/telegram', async (request, reply) => {
    const secret = request.headers['x-telegram-bot-api-secret-token'];
    if (!await service.verifyTelegramWebhook(typeof secret === 'string' ? secret : undefined)) {
      throw new ApiError(403, 'INVALID_TELEGRAM_WEBHOOK', 'Nieprawidłowy sekret webhooka.');
    }
    const update = telegramUpdateSchema.safeParse(request.body);
    if (!update.success) return reply.status(200).send({ ok: true });
    const { message } = update.data;
    const match = message.text?.match(/^\/(?:start|link)(?:@\w+)?\s+([A-Za-z0-9_-]{32,64})$/);
    if (!match) return reply.status(200).send({ ok: true });
    const link = await prisma.notificationLinkToken.findFirst({
      where: {
        provider: 'telegram',
        tokenHash: hashToken(match[1]!),
        consumedAt: null,
        expiresAt: { gt: new Date() },
      },
      select: { id: true, userId: true },
    });
    if (!link) return reply.status(200).send({ ok: true });
    const chatId = String(message.chat.id);
    const userId = String(message.from.id);
    if (message.chat.type === 'private' && chatId !== userId) {
      return reply.status(200).send({ ok: true });
    }
    if (message.chat.type === 'group' || message.chat.type === 'supergroup') {
      if (!config.TELEGRAM_BOT_TOKEN) return reply.status(200).send({ ok: true });
      const member = await fetcher(
        `https://api.telegram.org/bot${config.TELEGRAM_BOT_TOKEN}/getChatMember?chat_id=${encodeURIComponent(chatId)}&user_id=${encodeURIComponent(userId)}`,
        { redirect: 'error', signal: AbortSignal.timeout(10_000) },
      );
      if (!member.ok) return reply.status(200).send({ ok: true });
      const membership = z.object({
        ok: z.literal(true),
        result: z.object({ status: z.enum(['creator', 'administrator', 'member', 'restricted', 'left', 'kicked']) }),
      }).safeParse(await member.json());
      if (!membership.success || !['creator', 'administrator'].includes(membership.data.result.status)) {
        return reply.status(200).send({ ok: true });
      }
    } else if (message.chat.type !== 'private') {
      return reply.status(200).send({ ok: true });
    }
    await prisma.$transaction(async transaction => {
      const consumed = await transaction.notificationLinkToken.updateMany({
        where: { id: link.id, consumedAt: null, expiresAt: { gt: new Date() } },
        data: { consumedAt: new Date() },
      });
      if (consumed.count !== 1) return;
      await transaction.notificationSettings.upsert({
        where: { userId: link.userId },
        create: {
          userId: link.userId,
          telegramChatId: chatId,
          telegramChatType: message.chat.type,
          telegramUsername: message.from.username ?? message.chat.title ?? 'Telegram',
        },
        update: {
          telegramChatId: chatId,
          telegramChatType: message.chat.type,
          telegramUsername: message.from.username ?? message.chat.title ?? 'Telegram',
        },
      });
      await transaction.$executeRaw`
        UPDATE "NotificationSettings"
        SET channels = channels || '{"telegram":true}'::jsonb
        WHERE "userId" = ${link.userId}
      `;
    });
    return reply.status(200).send({ ok: true });
  });
}
