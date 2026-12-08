import { randomInt, timingSafeEqual } from 'node:crypto';
import nodemailer from 'nodemailer';
import webPush from 'web-push';
import { z } from 'zod';
import type { AppConfig } from '../config.ts';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { isUniqueConstraintError } from '../http/errors.ts';
import { decryptSecret, encryptSecret, hashToken } from '../security/secrets.ts';
import { AdapterDeliveryError, type NotificationMessage } from './notification-adapters.ts';

const pushSubscriptionSchema = z.object({
  endpoint: z.url().max(4096).refine(value => {
    const url = new URL(value);
    const publicPushService = [
      'fcm.googleapis.com',
      'push.services.mozilla.com',
      'push.apple.com',
      'notify.windows.com',
    ].some(domain => url.hostname === domain || url.hostname.endsWith(`.${domain}`));
    return url.protocol === 'https:' && publicPushService &&
      (!url.port || url.port === '443') && !url.username && !url.password && !url.search && !url.hash;
  }),
  expirationTime: z.number().int().positive().nullable().optional(),
  keys: z.object({
    p256dh: z.string().regex(/^[A-Za-z0-9_-]{80,100}$/)
      .refine(value => Buffer.from(value, 'base64url').length === 65),
    auth: z.string().regex(/^[A-Za-z0-9_-]{20,30}$/)
      .refine(value => Buffer.from(value, 'base64url').length === 16),
  }).strict(),
}).strict();

const categories = ['critical', 'warnings', 'information', 'reports'] as const;
export type NotificationCategory = typeof categories[number];
export type NotificationChannel = 'browserPush' | 'discord' | 'telegram' | 'email';
export type ChannelStatus = 'NOT_CONFIGURED' | 'ENABLED' | 'DISABLED' | 'REQUIRES_PERMISSION' | 'ERROR';

export interface NotificationAdapter {
  readonly channel: NotificationChannel | 'pwa';
  status(userId: string): Promise<{ status: ChannelStatus; detail: string }>;
  send(userId: string, message: NotificationMessage): Promise<void>;
  test(userId: string, message: NotificationMessage): Promise<void>;
}

type ChannelReport = {
  id: NotificationChannel | 'pwa';
  status: ChannelStatus;
  detail: string;
  configured: boolean;
  enabled: boolean;
  recipient?: string | null;
  lastDelivery?: {
    status: string;
    errorMessage: string | null;
    acceptedAt: Date | null;
    createdAt: Date;
  } | null;
};

type ServiceOptions = {
  prisma: PrismaClient;
  config: AppConfig;
  encryptionKey: () => string;
  fetcher?: typeof fetch;
  pushSender?: typeof webPush.sendNotification;
  createSmtpTransport?: typeof nodemailer.createTransport;
};

type StoredSettings = {
  enabled: boolean;
  emailEnabled: boolean;
  emailAddress: string | null;
  emailVerifiedAt: Date | null;
  discordUserId: string | null;
  discordUsername: string | null;
  discordGuildId: string | null;
  discordChannelId: string | null;
  encryptedDiscordAccessToken: string | null;
  encryptedDiscordRefreshToken: string | null;
  discordTokenExpiresAt: Date | null;
  telegramChatId: string | null;
  telegramChatType: string | null;
  telegramUsername: string | null;
  channels: unknown;
  categories: unknown;
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function messageCategory(type: string): NotificationCategory {
  const normalized = type.toUpperCase();
  if (/CRITICAL|SECURITY|FAILED|ERROR|BLOCKED/.test(normalized)) return 'critical';
  if (/WARNING|WAITING|APPROVAL|REVIEW/.test(normalized)) return 'warnings';
  if (/REPORT|SUMMARY|DIGEST/.test(normalized)) return 'reports';
  return 'information';
}

function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, character => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  })[character]!);
}

async function claimDelivery(
  prisma: PrismaClient,
  userId: string,
  key: { notificationId: string; channel: string; targetHash: string },
): Promise<{ attempts: number } | null> {
  const where = { notificationId_channel_targetHash: key };
  const previous = await prisma.notificationDeliveryLog.findUnique({
    where,
    select: { status: true, nextAttemptAt: true, attempts: true },
  });
  if (!previous) {
    try {
      return await prisma.notificationDeliveryLog.create({
        data: { userId, ...key, status: 'SENDING', attempts: 1 },
        select: { attempts: true },
      });
    } catch (error) {
      if (isUniqueConstraintError(error)) return null;
      throw error;
    }
  }
  const now = new Date();
  if (previous.status !== 'RETRY' || !previous.nextAttemptAt || previous.nextAttemptAt > now) {
    return null;
  }
  const claimed = await prisma.notificationDeliveryLog.updateMany({
    where: { ...key, status: 'RETRY', nextAttemptAt: { lte: now } },
    data: { status: 'SENDING', attempts: { increment: 1 }, errorMessage: null, nextAttemptAt: null },
  });
  return claimed.count === 1 ? { attempts: previous.attempts + 1 } : null;
}

function defaultSettings(): StoredSettings {
  return {
    enabled: true,
    emailEnabled: false,
    emailAddress: null,
    emailVerifiedAt: null,
    discordUserId: null,
    discordUsername: null,
    discordGuildId: null,
    discordChannelId: null,
    encryptedDiscordAccessToken: null,
    encryptedDiscordRefreshToken: null,
    discordTokenExpiresAt: null,
    telegramChatId: null,
    telegramChatType: null,
    telegramUsername: null,
    channels: {},
    categories: Object.fromEntries(categories.map(category => [category, true])),
  };
}

function status(enabled: boolean, configured: boolean): ChannelStatus {
  if (!configured) return 'NOT_CONFIGURED';
  return enabled ? 'ENABLED' : 'DISABLED';
}

export class BrowserPushNotificationAdapter implements NotificationAdapter {
  readonly channel: NotificationChannel | 'pwa' = 'browserPush';
  private readonly options: ServiceOptions;

  constructor(options: ServiceOptions) {
    this.options = options;
  }

  async status(userId: string) {
    const subscriptions = await this.options.prisma.webPushSubscription.count({
      where: { userId, enabled: true },
    });
    const configured = Boolean(this.options.config.VAPID_PUBLIC_KEY && this.options.config.VAPID_PRIVATE_KEY);
    return {
      status: status(subscriptions > 0, configured),
      detail: configured ? `${subscriptions} aktywnych urządzeń.` : 'Wymagana konfiguracja kluczy VAPID na serwerze.',
    };
  }

  test(userId: string, message: NotificationMessage) {
    return this.send(userId, message);
  }

  async register(userId: string, rawSubscription: unknown, installedPwa: boolean) {
    if (!this.options.config.VAPID_PUBLIC_KEY || !this.options.config.VAPID_PRIVATE_KEY) {
      throw new AdapterDeliveryError('Powiadomienia push nie są skonfigurowane na serwerze.');
    }
    const subscription = pushSubscriptionSchema.parse(rawSubscription);
    const endpointHash = hashToken(subscription.endpoint);
    const existing = await this.options.prisma.webPushSubscription.findUnique({
      where: { endpointHash },
      select: { id: true, userId: true },
    });
    if (existing && existing.userId !== userId) {
      throw new AdapterDeliveryError('Ta subskrypcja jest już przypisana do innego konta.');
    }
    const encryptedSubscription = encryptSecret(JSON.stringify(subscription), this.options.encryptionKey());
    if (existing) {
      return this.options.prisma.webPushSubscription.update({
        where: { id: existing.id },
        data: { encryptedSubscription, installedPwa, enabled: true, lastError: null },
        select: { id: true, installedPwa: true, enabled: true, createdAt: true },
      });
    }
    try {
      return await this.options.prisma.webPushSubscription.create({
        data: { userId, endpointHash, encryptedSubscription, installedPwa },
        select: { id: true, installedPwa: true, enabled: true, createdAt: true },
      });
    } catch (error) {
      const raced = await this.options.prisma.webPushSubscription.findUnique({
        where: { endpointHash },
        select: { id: true, userId: true },
      });
      if (!raced) throw error;
      if (raced.userId !== userId) {
        throw new AdapterDeliveryError('Ta subskrypcja jest już przypisana do innego konta.');
      }
      return this.options.prisma.webPushSubscription.update({
        where: { id: raced.id },
        data: { encryptedSubscription, installedPwa, enabled: true, lastError: null },
        select: { id: true, installedPwa: true, enabled: true, createdAt: true },
      });
    }
  }

  async remove(userId: string, subscriptionId: string): Promise<boolean> {
    const result = await this.options.prisma.webPushSubscription.deleteMany({
      where: { id: subscriptionId, userId },
    });
    return result.count > 0;
  }

  async send(userId: string, message: NotificationMessage): Promise<void> {
    const { VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY } = this.options.config;
    if (!VAPID_PUBLIC_KEY || !VAPID_PRIVATE_KEY) {
      throw new AdapterDeliveryError('Powiadomienia push nie są skonfigurowane na serwerze.');
    }
    const subscriptions = await this.options.prisma.webPushSubscription.findMany({
      where: { userId, enabled: true },
      select: { id: true, endpointHash: true, encryptedSubscription: true },
    });
    const sender = this.options.pushSender ?? webPush.sendNotification;
    const adapter = this.options.config;
    const payload = JSON.stringify({
      title: message.title.slice(0, 180),
      body: message.body.slice(0, 2000),
      url: '/notifications',
      notificationId: message.id,
    });
    const failures: string[] = [];

    await Promise.all(subscriptions.map(async subscription => {
      const where = {
        notificationId_channel_targetHash: {
          notificationId: message.id,
          channel: 'browserPush',
          targetHash: subscription.endpointHash,
        },
      };
      const delivery = await claimDelivery(this.options.prisma, userId, {
        notificationId: message.id,
        channel: 'browserPush',
        targetHash: subscription.endpointHash,
      });
      if (!delivery) return;
      try {
        const content = decryptSecret(subscription.encryptedSubscription, this.options.encryptionKey());
        const parsedSubscription = pushSubscriptionSchema.parse(JSON.parse(content));
        await sender(parsedSubscription, payload, {
          TTL: 60 * 60,
          urgency: 'normal',
          vapidDetails: {
            subject: adapter.VAPID_SUBJECT ?? adapter.APP_ORIGIN,
            publicKey: VAPID_PUBLIC_KEY,
            privateKey: VAPID_PRIVATE_KEY,
          },
        });
        await this.options.prisma.notificationDeliveryLog.update({
          where,
          data: { status: 'ACCEPTED', acceptedAt: new Date(), errorMessage: null },
        });
        await this.options.prisma.webPushSubscription.update({
          where: { id: subscription.id },
          data: { lastError: null },
        });
      } catch (error) {
        const statusCode = isRecord(error) && typeof error.statusCode === 'number' ? error.statusCode : null;
        if (statusCode === 404 || statusCode === 410) {
          await this.options.prisma.webPushSubscription.deleteMany({
            where: { id: subscription.id, userId },
          });
        }
        const errorMessage = statusCode === 404 || statusCode === 410
          ? 'Subskrypcja push wygasła i została usunięta.'
          : 'Usługa push nie przyjęła powiadomienia.';
        const retryable = statusCode === null || statusCode === 408 || statusCode === 429 || statusCode >= 500;
        const delaySeconds = Math.min(60 * 60, 30 * (2 ** Math.min(delivery.attempts - 1, 7)));
        await this.options.prisma.notificationDeliveryLog.update({
          where,
          data: {
            status: retryable && delivery.attempts < 5 ? 'RETRY' : 'FAILED',
            errorMessage,
            nextAttemptAt: retryable && delivery.attempts < 5
              ? new Date(Date.now() + delaySeconds * 1000)
              : null,
          },
        });
        if (statusCode !== 404 && statusCode !== 410) {
          await this.options.prisma.webPushSubscription.update({
            where: { id: subscription.id },
            data: { lastError: errorMessage },
          });
        }
        failures.push(errorMessage);
      }
    }));
    if (failures.length) throw new AdapterDeliveryError(failures[0]!);
  }
}

export class PwaNotificationAdapter extends BrowserPushNotificationAdapter {
  override readonly channel: NotificationChannel | 'pwa' = 'pwa';
}

export class EmailNotificationAdapter implements NotificationAdapter {
  readonly channel = 'email' as const;
  private readonly options: ServiceOptions;

  constructor(options: ServiceOptions) {
    this.options = options;
  }

  async status(userId: string) {
    const [settings, user] = await Promise.all([
      this.options.prisma.notificationSettings.findUnique({
        where: { userId },
        select: { emailEnabled: true, emailAddress: true, emailVerifiedAt: true },
      }),
      this.options.prisma.user.findUnique({
        where: { id: userId },
        select: { email: true },
      }),
    ]);
    const accountEmail = user?.email?.trim().toLowerCase() ?? null;
    const addressMatchesAccount = Boolean(
      accountEmail && settings?.emailAddress?.trim().toLowerCase() === accountEmail,
    );
    return {
      status: !this.configured() ? 'NOT_CONFIGURED' as const
        : settings?.emailEnabled && addressMatchesAccount && settings.emailVerifiedAt ? 'ENABLED' as const
          : accountEmail && (!addressMatchesAccount || !settings?.emailVerifiedAt)
            ? 'REQUIRES_PERMISSION' as const
            : 'DISABLED' as const,
      detail: !this.configured() ? 'Wymagana konfiguracja SMTP na serwerze.'
        : !accountEmail ? 'Dodaj adres e-mail do konta.'
          : !addressMatchesAccount || !settings?.emailVerifiedAt ? 'Adres e-mail konta wymaga weryfikacji.'
            : 'Zweryfikowany adres e-mail konta.',
    };
  }

  test(userId: string, message: NotificationMessage) {
    return this.send(userId, message);
  }

  configured(): boolean {
    const config = this.options.config;
    return Boolean(config.SMTP_HOST && config.SMTP_PORT && config.SMTP_USER &&
      config.SMTP_PASSWORD && config.SMTP_FROM);
  }

  async send(userId: string, message: NotificationMessage): Promise<void> {
    const config = this.options.config;
    if (!this.configured()) throw new AdapterDeliveryError('Serwer poczty SMTP nie jest skonfigurowany.');
    const [settings, user] = await Promise.all([
      this.options.prisma.notificationSettings.findUnique({
        where: { userId },
        select: { emailEnabled: true, emailAddress: true, emailVerifiedAt: true },
      }),
      this.options.prisma.user.findUnique({
        where: { id: userId },
        select: { email: true },
      }),
    ]);
    const accountEmail = user?.email?.trim().toLowerCase() ?? null;
    if (!settings?.emailEnabled || !accountEmail ||
        settings.emailAddress?.trim().toLowerCase() !== accountEmail || !settings.emailVerifiedAt) {
      throw new AdapterDeliveryError('Adres e-mail nie jest włączony i zweryfikowany.');
    }
    let transport: ReturnType<typeof nodemailer.createTransport> | undefined;
    try {
      transport = (this.options.createSmtpTransport ?? nodemailer.createTransport)({
        host: config.SMTP_HOST,
        port: config.SMTP_PORT,
        secure: config.SMTP_PORT === 465,
        requireTLS: config.SMTP_PORT === 587,
        auth: { user: config.SMTP_USER, pass: config.SMTP_PASSWORD },
        connectionTimeout: 10_000,
        greetingTimeout: 10_000,
        socketTimeout: 15_000,
      });
      const safeTitle = escapeHtml(message.title);
      const safeBody = escapeHtml(message.body).replace(/\r?\n/g, '<br>');
      await transport.sendMail({
        from: config.SMTP_FROM,
        to: accountEmail,
        subject: message.title.replace(/[\r\n]+/g, ' ').slice(0, 180),
        text: `${message.title}\n\n${message.body}`,
        html: `<main><h1>${safeTitle}</h1><p>${safeBody}</p><p><a href="${new URL('/notifications', config.APP_ORIGIN).toString()}">Otwórz powiadomienia</a></p></main>`,
        messageId: `<${message.id}@${new URL(config.APP_ORIGIN).hostname}>`,
      });
    } catch {
      throw new AdapterDeliveryError('Serwer SMTP nie przyjął wiadomości.');
    } finally {
      transport?.close();
    }
  }
}

export class DiscordNotificationAdapter implements NotificationAdapter {
  readonly channel = 'discord' as const;
  private readonly options: ServiceOptions;

  constructor(options: ServiceOptions) {
    this.options = options;
  }

  async status(userId: string) {
    const [settings, configured] = await Promise.all([
      this.options.prisma.notificationSettings.findUnique({
        where: { userId },
        select: { discordUserId: true, discordUsername: true, discordChannelId: true },
      }),
      Promise.resolve(Boolean(this.options.config.DISCORD_CLIENT_ID &&
        this.options.config.DISCORD_CLIENT_SECRET && this.options.config.DISCORD_BOT_TOKEN)),
    ]);
    return {
      status: !configured ? 'NOT_CONFIGURED' as const
        : settings?.discordUserId ? 'ENABLED' as const : 'DISABLED' as const,
      detail: !configured ? 'Wymagana konfiguracja OAuth2 i centralnego bota Discord.'
        : settings?.discordUserId ? settings.discordChannelId
          ? `Kanał serwera · ${settings.discordUsername ?? 'Discord'}`
          : `DM · ${settings.discordUsername ?? 'Discord'}`
          : 'Połącz konto Discord; nazwę użytkownika pobierzemy automatycznie.',
    };
  }

  test(userId: string, message: NotificationMessage) {
    return this.send(userId, message);
  }

  async send(userId: string, message: NotificationMessage): Promise<void> {
    const token = this.options.config.DISCORD_BOT_TOKEN;
    if (!token) throw new AdapterDeliveryError('Bot Discord nie jest skonfigurowany na serwerze.');
    const settings = await this.options.prisma.notificationSettings.findUnique({
      where: { userId },
      select: { discordUserId: true, discordGuildId: true, discordChannelId: true },
    });
    if (!settings?.discordUserId) throw new AdapterDeliveryError('Nie połączono konta Discord.');
    const fetcher = this.options.fetcher ?? fetch;
    const headers = { authorization: `Bot ${token}`, 'content-type': 'application/json' };
    const content = `${message.title}\n${message.body}`.slice(0, 1900);
    let channelId = settings.discordChannelId;
    if (channelId && settings.discordGuildId) {
      const channelResponse = await fetcher(`https://discord.com/api/v10/channels/${channelId}`, {
        headers: { authorization: `Bot ${token}` },
        redirect: 'error',
        signal: AbortSignal.timeout(10_000),
      });
      if (!channelResponse.ok) {
        throw new AdapterDeliveryError(`Discord nie potwierdził dostępu do kanału (HTTP ${channelResponse.status}).`);
      }
      const channel = z.object({ id: z.string(), guild_id: z.string() }).safeParse(await channelResponse.json());
      if (!channel.success || channel.data.guild_id !== settings.discordGuildId) {
        throw new AdapterDeliveryError('Wybrany kanał Discord nie należy do połączonego serwera.');
      }
    } else {
      const dm = await fetcher('https://discord.com/api/v10/users/@me/channels', {
        method: 'POST',
        headers,
        body: JSON.stringify({ recipient_id: settings.discordUserId }),
        redirect: 'error',
        signal: AbortSignal.timeout(10_000),
      });
      if (!dm.ok) throw new AdapterDeliveryError(`Discord nie otworzył DM (HTTP ${dm.status}).`);
      const result = z.object({ id: z.string() }).safeParse(await dm.json());
      if (!result.success) throw new AdapterDeliveryError('Discord nie zwrócił kanału DM.');
      channelId = result.data.id;
    }
    const sent = await fetcher(`https://discord.com/api/v10/channels/${channelId}/messages`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ content }),
      redirect: 'error',
      signal: AbortSignal.timeout(10_000),
    });
    if (!sent.ok) throw new AdapterDeliveryError(`Discord nie przyjął wiadomości (HTTP ${sent.status}).`);
    const confirmed = z.object({ id: z.string() }).safeParse(await sent.json());
    if (!confirmed.success) throw new AdapterDeliveryError('Discord nie potwierdził wysłania wiadomości.');
  }
}

export class TelegramNotificationAdapter implements NotificationAdapter {
  readonly channel = 'telegram' as const;
  private readonly options: ServiceOptions;

  constructor(options: ServiceOptions) {
    this.options = options;
  }

  async status(userId: string) {
    const [settings, configured] = await Promise.all([
      this.options.prisma.notificationSettings.findUnique({
        where: { userId },
        select: { telegramChatId: true, telegramUsername: true, telegramChatType: true },
      }),
      Promise.resolve(Boolean(this.options.config.TELEGRAM_BOT_TOKEN &&
        this.options.config.TELEGRAM_BOT_USERNAME && this.options.config.TELEGRAM_WEBHOOK_SECRET)),
    ]);
    return {
      status: !configured ? 'NOT_CONFIGURED' as const
        : settings?.telegramChatId ? 'ENABLED' as const : 'DISABLED' as const,
      detail: !configured ? 'Wymagana konfiguracja centralnego bota Telegram.'
        : settings?.telegramChatId ? `${settings.telegramChatType === 'private' ? 'DM' : 'Grupa'} · ${settings.telegramUsername ?? 'Telegram'}`
          : 'Otwórz bota i kliknij Start; nazwę użytkownika pobierzemy automatycznie.',
    };
  }

  test(userId: string, message: NotificationMessage) {
    return this.send(userId, message);
  }

  async send(userId: string, message: NotificationMessage): Promise<void> {
    const token = this.options.config.TELEGRAM_BOT_TOKEN;
    if (!token) throw new AdapterDeliveryError('Bot Telegram nie jest skonfigurowany na serwerze.');
    const settings = await this.options.prisma.notificationSettings.findUnique({
      where: { userId },
      select: { telegramChatId: true },
    });
    if (!settings?.telegramChatId) throw new AdapterDeliveryError('Nie połączono konta Telegram.');
    const response = await (this.options.fetcher ?? fetch)(
      `https://api.telegram.org/bot${token}/sendMessage`,
      {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({
          chat_id: settings.telegramChatId,
          text: `${message.title}\n${message.body}`.slice(0, 4000),
          disable_web_page_preview: true,
        }),
        redirect: 'error',
        signal: AbortSignal.timeout(10_000),
      },
    );
    const result = z.discriminatedUnion('ok', [
      z.object({ ok: z.literal(true), result: z.object({ message_id: z.number() }) }),
      z.object({ ok: z.literal(false), error_code: z.number().optional(), description: z.string().optional() }),
    ]).safeParse(await response.json());
    const errorCode = result.success && result.data.ok === false
      ? result.data.error_code
      : response.status;
    if (!response.ok || !result.success || !result.data.ok) {
      if (errorCode === 400 || errorCode === 403) {
        await this.options.prisma.notificationSettings.updateMany({
          where: { userId, telegramChatId: settings.telegramChatId },
          data: { telegramChatId: null, telegramChatType: null, telegramUsername: null },
        });
        throw new AdapterDeliveryError('Bot Telegram nie może już wysłać wiadomości na ten czat. Połącz go ponownie.');
      }
      if (!response.ok) throw new AdapterDeliveryError(`Telegram nie przyjął wiadomości (HTTP ${response.status}).`);
      throw new AdapterDeliveryError('Telegram nie potwierdził wysłania wiadomości.');
    }
  }
}

export class NotificationService {
  readonly browserPush: BrowserPushNotificationAdapter;
  readonly pwa: PwaNotificationAdapter;
  readonly discord: DiscordNotificationAdapter;
  readonly telegram: TelegramNotificationAdapter;
  readonly email: EmailNotificationAdapter;
  private readonly options: ServiceOptions;
  private retrying = false;

  constructor(options: ServiceOptions) {
    this.options = options;
    this.browserPush = new BrowserPushNotificationAdapter(options);
    this.pwa = new PwaNotificationAdapter(options);
    this.discord = new DiscordNotificationAdapter(options);
    this.telegram = new TelegramNotificationAdapter(options);
    this.email = new EmailNotificationAdapter(options);
  }

  async settingsFor(userId: string) {
    const [settings, subscriptions, deliveries, user] = await Promise.all([
      this.options.prisma.notificationSettings.findUnique({ where: { userId } }),
      this.options.prisma.webPushSubscription.findMany({
        where: { userId },
        orderBy: { createdAt: 'desc' },
        select: { id: true, installedPwa: true, enabled: true, lastError: true, createdAt: true },
      }),
      this.options.prisma.notificationDeliveryLog.findMany({
        where: { userId },
        orderBy: { createdAt: 'desc' },
        take: 25,
        select: { channel: true, status: true, errorMessage: true, acceptedAt: true, createdAt: true },
      }),
      this.options.prisma.user.findUnique({
        where: { id: userId },
        select: { email: true },
      }),
    ]);
    const value = { ...defaultSettings(), ...settings };
    const accountEmail = user?.email?.trim().toLowerCase() ?? null;
    const emailAddressMatchesAccount = Boolean(
      accountEmail && value.emailAddress?.trim().toLowerCase() === accountEmail,
    );
    const emailVerified = emailAddressMatchesAccount && Boolean(value.emailVerifiedAt);
    const channels = isRecord(value.channels) ? value.channels : {};
    const globalEnabled = value.enabled !== false;
    const configuredPush = Boolean(this.options.config.VAPID_PUBLIC_KEY && this.options.config.VAPID_PRIVATE_KEY);
    const pushEnabled = subscriptions.some(subscription => subscription.enabled);
    const emailConfigured = this.email.configured();
    const discordConfigured = Boolean(this.options.config.DISCORD_CLIENT_ID &&
      this.options.config.DISCORD_CLIENT_SECRET && this.options.config.DISCORD_BOT_TOKEN);
    const telegramConfigured = Boolean(this.options.config.TELEGRAM_BOT_TOKEN &&
      this.options.config.TELEGRAM_BOT_USERNAME && this.options.config.TELEGRAM_WEBHOOK_SECRET);
    const discordConnected = Boolean(value.discordUserId);
    const telegramConnected = Boolean(value.telegramChatId);
    const report: ChannelReport[] = [
      {
        id: 'browserPush',
        status: status(pushEnabled && globalEnabled && channels.browserPush !== false, configuredPush),
        detail: configuredPush
          ? pushEnabled ? `${subscriptions.filter(subscription => subscription.enabled).length} aktywnych urządzeń.`
            : 'Zezwól na powiadomienia w przeglądarce.'
          : 'Wymagana konfiguracja kluczy VAPID na serwerze.',
        configured: configuredPush,
        enabled: pushEnabled && globalEnabled && channels.browserPush !== false,
      },
      {
        id: 'pwa',
        status: status(pushEnabled && globalEnabled && channels.browserPush !== false, configuredPush),
        detail: 'PWA korzysta z tej samej subskrypcji Web Push co przeglądarka.',
        configured: configuredPush,
        enabled: pushEnabled && globalEnabled && channels.browserPush !== false,
      },
      {
        id: 'email',
        status: !emailConfigured ? 'NOT_CONFIGURED'
          : value.emailEnabled && emailVerified && globalEnabled && channels.email !== false ? 'ENABLED'
            : accountEmail && !emailVerified ? 'REQUIRES_PERMISSION'
              : 'DISABLED',
        detail: !emailConfigured ? 'Wymagana konfiguracja SMTP na serwerze.'
          : !accountEmail ? 'Dodaj adres e-mail do konta.'
            : !emailVerified ? 'Adres e-mail konta wymaga weryfikacji.'
              : 'Zweryfikowany adres e-mail konta.',
        configured: emailConfigured,
        enabled: value.emailEnabled && emailVerified && globalEnabled && channels.email !== false,
        recipient: accountEmail,
      },
      {
        id: 'discord',
        status: !discordConfigured ? 'NOT_CONFIGURED'
          : discordConnected ? (globalEnabled && channels.discord !== false ? 'ENABLED' : 'DISABLED')
            : 'DISABLED',
        detail: !discordConfigured ? 'Wymagana konfiguracja OAuth2 Discord na serwerze.'
          : discordConnected ? value.discordChannelId ? `Kanał serwera · ${value.discordUsername ?? 'Discord'}`
            : `DM · ${value.discordUsername ?? 'Discord'}`
            : 'Połącz konto przez Discord OAuth2.',
        configured: discordConfigured && Boolean(this.options.config.DISCORD_BOT_TOKEN),
        enabled: discordConnected && globalEnabled && channels.discord !== false,
        recipient: value.discordUsername,
      },
      {
        id: 'telegram',
        status: !telegramConfigured ? 'NOT_CONFIGURED'
          : telegramConnected ? (globalEnabled && channels.telegram !== false ? 'ENABLED' : 'DISABLED')
            : 'DISABLED',
        detail: !telegramConfigured ? 'Wymagana konfiguracja centralnego bota Telegram.'
          : telegramConnected ? `${value.telegramChatType === 'private' ? 'DM' : 'Grupa'} · ${value.telegramUsername ?? 'Telegram'}`
            : 'Otwórz bota i kliknij Start.',
        configured: telegramConfigured,
        enabled: telegramConnected && globalEnabled && channels.telegram !== false,
        recipient: value.telegramUsername,
      },
    ];
    const latestByChannel = new Map<string, typeof deliveries[number]>();
    for (const delivery of deliveries) {
      if (!latestByChannel.has(delivery.channel)) latestByChannel.set(delivery.channel, delivery);
    }
    for (const channel of report) {
      const delivery = latestByChannel.get(channel.id === 'pwa' ? 'browserPush' : channel.id);
      channel.lastDelivery = delivery ?? null;
      if (channel.enabled && (delivery?.status === 'FAILED' || delivery?.status === 'RETRY')) {
        channel.status = 'ERROR';
        channel.detail = delivery.errorMessage
          ? `${channel.detail} Ostatni błąd: ${delivery.errorMessage}`
          : channel.detail;
      }
    }
    const categoriesValue = isRecord(value.categories) ? value.categories : {};
    return {
      channels: report,
      enabled: value.enabled,
      channelPreferences: {
        browserPush: channels.browserPush !== false,
        email: channels.email !== false && value.emailEnabled !== false,
        discord: channels.discord !== false,
        telegram: channels.telegram !== false,
      },
      categories: Object.fromEntries(categories.map(category => [
        category, categoriesValue[category] !== false,
      ])),
      subscriptions,
      deliveryHistory: deliveries,
      vapidPublicKey: configuredPush ? this.options.config.VAPID_PUBLIC_KEY : null,
      emailAddress: accountEmail,
      emailVerified,
      discordUserId: value.discordUserId,
      discordGuildId: value.discordGuildId,
      discordChannelId: value.discordChannelId,
      telegramChatType: value.telegramChatType,
    };
  }

  async registerPush(userId: string, subscription: unknown, installedPwa: boolean) {
    return this.browserPush.register(userId, subscription, installedPwa);
  }

  async removePush(userId: string, subscriptionId: string): Promise<void> {
    if (!await this.browserPush.remove(userId, subscriptionId)) {
      throw new AdapterDeliveryError('Nie znaleziono subskrypcji na tym koncie.');
    }
  }

  async sendChannel(userId: string, channel: NotificationChannel | 'pwa', message: NotificationMessage): Promise<void> {
    const channelKey = channel === 'pwa' ? 'browserPush' : channel;
    const settings = await this.options.prisma.notificationSettings.findUnique({ where: { userId } });
    const channelSettings = isRecord(settings?.channels) ? settings.channels : {};
    if (channelSettings[channelKey] === false) {
      throw new AdapterDeliveryError('Ten kanał jest wyłączony w preferencjach.');
    }
    const category = messageCategory(message.type);
    const categorySettings = isRecord(settings?.categories) ? settings.categories : {};
    if (categorySettings[category] === false) {
      throw new AdapterDeliveryError('Ta kategoria jest wyłączona w preferencjach.');
    }
    if (channelKey === 'browserPush') return this.browserPush.send(userId, message);
    const recipient = channelKey === 'email' ? settings?.emailAddress
      : channelKey === 'discord' ? settings?.discordChannelId ?? settings?.discordUserId
        : settings?.telegramChatId;
    if (!recipient) {
      if (channelKey === 'discord') return this.discord.send(userId, message);
      if (channelKey === 'telegram') return this.telegram.send(userId, message);
      return this.email.send(userId, message);
    }
    const targetHash = hashToken(`${channelKey}:${recipient}`);
    const where = {
      notificationId_channel_targetHash: {
        notificationId: message.id,
        channel: channelKey,
        targetHash,
      },
    };
    const delivery = await claimDelivery(this.options.prisma, userId, {
      notificationId: message.id,
      channel: channelKey,
      targetHash,
    });
    if (!delivery) return;
    try {
      if (channelKey === 'discord') await this.discord.send(userId, message);
      else if (channelKey === 'telegram') await this.telegram.send(userId, message);
      else await this.email.send(userId, message);
      await this.options.prisma.notificationDeliveryLog.update({
        where,
        data: { status: 'ACCEPTED', acceptedAt: new Date(), errorMessage: null },
      });
    } catch (error) {
      const errorMessage = error instanceof AdapterDeliveryError
        ? error.message
        : 'Nie udało się wysłać powiadomienia przez wybrany kanał.';
      const retryable = channelKey === 'email' || !(error instanceof AdapterDeliveryError) ||
        /HTTP (408|429|5\d\d)/.test(error.message);
      const delaySeconds = Math.min(60 * 60, 30 * (2 ** Math.min(delivery.attempts - 1, 7)));
      await this.options.prisma.notificationDeliveryLog.update({
        where,
        data: {
          status: retryable && delivery.attempts < 5 ? 'RETRY' : 'FAILED',
          errorMessage,
          nextAttemptAt: retryable && delivery.attempts < 5
            ? new Date(Date.now() + delaySeconds * 1000)
            : null,
        },
      });
      throw new AdapterDeliveryError(errorMessage);
    }
  }

  async dispatch(message: NotificationMessage & { userId: string }): Promise<void> {
    const settings = await this.options.prisma.notificationSettings.findUnique({ where: { userId: message.userId } });
    if (settings?.enabled === false) return;
    const preferences = isRecord(settings?.channels) ? settings.channels : {};
    const categoryPreferences = isRecord(settings?.categories) ? settings.categories : {};
    if (categoryPreferences[messageCategory(message.type)] === false) return;
    const subscriptions = await this.options.prisma.webPushSubscription.count({
      where: { userId: message.userId, enabled: true },
    });
    const targets: NotificationChannel[] = [];
    if (subscriptions && preferences.browserPush !== false) targets.push('browserPush');
    if (settings?.emailEnabled && settings.emailVerifiedAt && preferences.email !== false) targets.push('email');
    if (settings?.discordUserId && preferences.discord !== false) targets.push('discord');
    if (settings?.telegramChatId && preferences.telegram !== false) targets.push('telegram');
    await Promise.all(targets.map(async channel => {
      try {
        await this.sendChannel(message.userId, channel, message);
      } catch (error) {
        if (!(error instanceof AdapterDeliveryError) && !(error instanceof z.ZodError)) throw error;
      }
    }));
  }

  async test(userId: string, channel: NotificationChannel | 'pwa'): Promise<void> {
    const notification = await this.options.prisma.notification.create({
      data: {
        userId,
        type: 'NOTIFICATION_TEST',
        title: 'Test powiadomień',
        body: 'To jest testowe powiadomienie z Copilot Control Center.',
      },
      select: { id: true, type: true, title: true, body: true, createdAt: true },
    });
    await this.sendChannel(userId, channel, notification);
  }

  async updatePreferences(
    userId: string,
    rawChannels: unknown,
    rawCategories: unknown,
    enabled?: boolean,
  ): Promise<void> {
    const preferencesSchema = z.object({
      channels: z.object({
        browserPush: z.boolean().optional(),
        email: z.boolean().optional(),
        discord: z.boolean().optional(),
        telegram: z.boolean().optional(),
      }).strict(),
      categories: z.object({
        critical: z.boolean().optional(),
        warnings: z.boolean().optional(),
        information: z.boolean().optional(),
        reports: z.boolean().optional(),
      }).strict(),
      enabled: z.boolean().optional(),
    }).strict();
    const parsed = preferencesSchema.parse({ channels: rawChannels, categories: rawCategories, enabled });
    const existing = await this.options.prisma.notificationSettings.findUnique({ where: { userId } });
    const oldChannels = isRecord(existing?.channels) ? existing.channels : {};
    const oldCategories = isRecord(existing?.categories) ? existing.categories : {};
    await this.options.prisma.notificationSettings.upsert({
      where: { userId },
      create: {
        userId,
        enabled: parsed.enabled ?? true,
        emailEnabled: parsed.channels.email ?? false,
        channels: { ...Object.fromEntries(Object.keys(oldChannels).map(key => [key, false])), ...parsed.channels },
        categories: { ...Object.fromEntries(categories.map(category => [category, oldCategories[category] !== false])), ...parsed.categories },
      },
      update: {
        ...(parsed.enabled === undefined ? {} : { enabled: parsed.enabled }),
        ...(parsed.channels.email === undefined ? {} : { emailEnabled: parsed.channels.email }),
        channels: { ...oldChannels, ...parsed.channels },
        categories: { ...oldCategories, ...parsed.categories },
      },
    });
  }

  async createEmailChallenge(userId: string, address: string): Promise<void> {
    const email = z.email().max(254).parse(address.trim().toLowerCase());
    if (!this.email.configured()) throw new AdapterDeliveryError('Serwer poczty SMTP nie jest skonfigurowany.');
    const code = String(randomInt(100_000, 1_000_000));
    const hash = hashToken(`${userId}:${email}:${code}`);
    await this.options.prisma.notificationSettings.upsert({
      where: { userId },
      create: {
        userId,
        emailAddress: email,
        emailVerifiedAt: null,
        emailEnabled: false,
        emailChallengeHash: hash,
        emailChallengeExpiresAt: new Date(Date.now() + 15 * 60_000),
      },
      update: {
        emailAddress: email,
        emailVerifiedAt: null,
        emailEnabled: false,
        emailChallengeHash: hash,
        emailChallengeExpiresAt: new Date(Date.now() + 15 * 60_000),
      },
    });
    const config = this.options.config;
    let transport: ReturnType<typeof nodemailer.createTransport> | undefined;
    try {
      transport = (this.options.createSmtpTransport ?? nodemailer.createTransport)({
        host: config.SMTP_HOST!,
        port: config.SMTP_PORT!,
        secure: config.SMTP_PORT === 465,
        requireTLS: config.SMTP_PORT === 587,
        auth: { user: config.SMTP_USER!, pass: config.SMTP_PASSWORD! },
        connectionTimeout: 10_000,
        greetingTimeout: 10_000,
        socketTimeout: 15_000,
      });
      await transport.sendMail({
        from: config.SMTP_FROM!,
        to: email,
        subject: 'Kod weryfikacyjny Copilot Control Center',
        text: `Twój kod weryfikacyjny to ${code}. Kod jest ważny przez 15 minut.`,
        html: `<p>Twój kod weryfikacyjny to:</p><p><strong>${code}</strong></p><p>Kod jest ważny przez 15 minut.</p>`,
      });
    } catch {
      await this.options.prisma.notificationSettings.update({
        where: { userId },
        data: { emailChallengeHash: null, emailChallengeExpiresAt: null },
      });
      throw new AdapterDeliveryError('Nie udało się wysłać kodu weryfikacyjnego.');
    } finally {
      transport?.close();
    }
  }

  async verifyEmailChallenge(userId: string, rawCode: string): Promise<void> {
    const code = z.string().regex(/^\d{6}$/).parse(rawCode);
    const settings = await this.options.prisma.notificationSettings.findUnique({ where: { userId } });
    const candidate = settings?.emailAddress
      ? Buffer.from(hashToken(`${userId}:${settings.emailAddress}:${code}`))
      : Buffer.alloc(0);
    const expected = settings?.emailChallengeHash
      ? Buffer.from(settings.emailChallengeHash)
      : Buffer.alloc(0);
    if (!settings?.emailAddress || !settings.emailChallengeHash ||
        !settings.emailChallengeExpiresAt || settings.emailChallengeExpiresAt <= new Date() ||
        candidate.length !== expected.length || !timingSafeEqual(candidate, expected)) {
      throw new AdapterDeliveryError('Kod jest nieprawidłowy lub wygasł. Wyślij nowy kod.');
    }
    const verified = await this.options.prisma.notificationSettings.updateMany({
      where: {
        userId,
        emailChallengeHash: settings.emailChallengeHash,
        emailChallengeExpiresAt: { gt: new Date() },
      },
      data: {
        emailEnabled: true,
        emailVerifiedAt: new Date(),
        emailChallengeHash: null,
        emailChallengeExpiresAt: null,
      },
    });
    if (verified.count !== 1) {
      throw new AdapterDeliveryError('Kod został już wykorzystany. Wyślij nowy kod.');
    }
  }

  async retryDueDeliveries(): Promise<void> {
    if (this.retrying) return;
    this.retrying = true;
    try {
      const due = await this.options.prisma.notificationDeliveryLog.findMany({
        where: { status: 'RETRY', nextAttemptAt: { lte: new Date() } },
        orderBy: { nextAttemptAt: 'asc' },
        take: 25,
        select: {
          userId: true,
          notification: { select: { id: true, type: true, title: true, body: true, createdAt: true } },
          channel: true,
        },
      });
      for (const delivery of due) {
        if (!['browserPush', 'email', 'discord', 'telegram'].includes(delivery.channel)) continue;
        try {
          await this.sendChannel(
            delivery.userId,
            delivery.channel as NotificationChannel,
            delivery.notification,
          );
        } catch {
          continue;
        }
      }
    } finally {
      this.retrying = false;
    }
  }

  async startDiscordOAuth(userId: string, state: string): Promise<void> {
    const config = this.options.config;
    if (!config.DISCORD_CLIENT_ID || !config.DISCORD_CLIENT_SECRET) {
      throw new AdapterDeliveryError('OAuth2 Discord nie jest skonfigurowany na serwerze.');
    }
    const tokenHash = hashToken(state);
    await this.options.prisma.notificationLinkToken.create({
      data: {
        userId, provider: 'discord', tokenHash,
        expiresAt: new Date(Date.now() + 10 * 60_000),
      },
    });
  }

  async createTelegramLink(userId: string, token: string): Promise<void> {
    const config = this.options.config;
    if (!config.TELEGRAM_BOT_USERNAME || !config.TELEGRAM_BOT_TOKEN ||
        !config.TELEGRAM_WEBHOOK_SECRET) {
      throw new AdapterDeliveryError('Bot Telegram nie jest skonfigurowany na serwerze.');
    }
    await this.options.prisma.notificationLinkToken.create({
      data: {
        userId, provider: 'telegram', tokenHash: hashToken(token),
        expiresAt: new Date(Date.now() + 10 * 60_000),
      },
    });
  }

  async verifyTelegramWebhook(secret: string | undefined): Promise<boolean> {
    const expected = this.options.config.TELEGRAM_WEBHOOK_SECRET;
    if (!secret || !expected) return false;
    return secret.length === expected.length &&
      timingSafeEqual(Buffer.from(secret), Buffer.from(expected));
  }

  encryptionKey(): string {
    return this.options.encryptionKey();
  }

  fetcher(): typeof fetch {
    return this.options.fetcher ?? fetch;
  }

  prisma(): PrismaClient {
    return this.options.prisma;
  }

  config(): AppConfig {
    return this.options.config;
  }
}

export { pushSubscriptionSchema };
