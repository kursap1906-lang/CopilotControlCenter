import { lookup } from 'node:dns/promises';
import { isIP } from 'node:net';
import { request as httpsRequest } from 'node:https';
import { createHmac } from 'node:crypto';
import nodemailer from 'nodemailer';
import { z } from 'zod';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { decryptSecret } from '../security/secrets.ts';

export const notificationProviders = ['slack', 'discord', 'telegram', 'smtp', 'webhooks'] as const;
export type NotificationProvider = typeof notificationProviders[number];

function isNotificationProvider(value: string): value is NotificationProvider {
  return notificationProviders.some(provider => provider === value);
}

const slackConfigSchema = z.object({
  webhookUrl: z.url().refine(value => {
    const url = new URL(value);
    return url.protocol === 'https:' && url.hostname === 'hooks.slack.com' &&
      url.pathname.startsWith('/services/') && !url.username && !url.password &&
      (!url.port || url.port === '443') && !url.search && !url.hash;
  }, 'Podaj adres Slack Incoming Webhook.'),
}).strict();
const discordConfigSchema = z.object({
  webhookUrl: z.url().refine(value => {
    const url = new URL(value);
    return url.protocol === 'https:' && url.hostname === 'discord.com' &&
      /^\/api\/webhooks\/\d+\/[A-Za-z0-9._-]+$/.test(url.pathname) &&
      (!url.port || url.port === '443') && !url.search && !url.hash;
  }, 'Podaj adres Discord Webhook.'),
}).strict();
const telegramConfigSchema = z.object({
  botToken: z.string().trim().regex(/^\d{6,}:[A-Za-z0-9_-]{20,}$/),
  chatId: z.string().trim().min(1).max(128),
}).strict();
const smtpConfigSchema = z.object({
  host: z.string().trim().max(253).regex(
    /^(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/,
  ),
  port: z.union([z.literal(465), z.literal(587)]),
  username: z.string().trim().min(1).max(254),
  password: z.string().min(1).max(1024),
  from: z.email().max(254),
  to: z.email().max(254),
}).strict();
const webhookConfigSchema = z.object({
  url: z.url().refine(value => {
    const url = new URL(value);
    return url.protocol === 'https:' && !url.username && !url.password &&
      !url.hash && !isIP(url.hostname) &&
      !['localhost', 'metadata.google.internal'].includes(url.hostname) &&
      !url.hostname.endsWith('.localhost') && !url.hostname.endsWith('.local');
  }, 'Webhook musi używać publicznej domeny HTTPS.'),
  signingSecret: z.string().max(1024).optional(),
}).strict();

export const notificationConfigSchemas = {
  slack: slackConfigSchema,
  discord: discordConfigSchema,
  telegram: telegramConfigSchema,
  smtp: smtpConfigSchema,
  webhooks: webhookConfigSchema,
} satisfies Record<NotificationProvider, z.ZodType>;

export type NotificationMessage = {
  id: string;
  type: string;
  title: string;
  body: string;
  createdAt: Date;
};

export class AdapterDeliveryError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'AdapterDeliveryError';
  }
}

function isPublicAddress(address: string): boolean {
  const family = isIP(address);
  if (family === 4) {
    const [a, b] = address.split('.').map(Number);
    return a !== 0 && a !== 10 && a !== 127 &&
      !(a === 169 && b === 254) &&
      !(a === 172 && b! >= 16 && b! <= 31) &&
      !(a === 192 && b === 168) &&
      !(a === 192 && b === 0) &&
      !(a === 192 && b === 88) &&
      !(a === 198 && b === 51) &&
      !(a === 100 && b! >= 64 && b! <= 127) &&
      !(a === 198 && (b === 18 || b === 19)) &&
      !(a === 203 && b === 0 && address.split('.')[2] === '113') &&
      a! < 224;
  }
  if (family === 6) {
    const normalized = address.toLowerCase();
    return normalized !== '::' && normalized !== '::1' &&
      !normalized.startsWith('fc') && !normalized.startsWith('fd') &&
      !normalized.startsWith('fe8') && !normalized.startsWith('fe9') &&
      !normalized.startsWith('fea') && !normalized.startsWith('feb') &&
      !normalized.startsWith('ff') && !normalized.startsWith('2001:db8:') &&
      !normalized.startsWith('::ffff:');
  }
  return false;
}

async function publicAddresses(hostname: string): Promise<Array<{ address: string; family: number }>> {
  const family = isIP(hostname);
  if (family) {
    if (!isPublicAddress(hostname)) throw new AdapterDeliveryError('Adres docelowy jest niedozwolony.');
    return [{ address: hostname, family }];
  }
  let addresses: Array<{ address: string; family: number }>;
  try {
    addresses = await lookup(hostname, { all: true, verbatim: true });
  } catch {
    throw new AdapterDeliveryError('Nie udało się rozwiązać publicznego adresu usługi.');
  }
  if (!addresses.length || addresses.some(({ address }) => !isPublicAddress(address))) {
    throw new AdapterDeliveryError('Adres docelowy nie wskazuje wyłącznie publicznych adresów.');
  }
  return addresses;
}

async function requestFixedProvider(
  fetcher: typeof fetch,
  url: string,
  payload: Record<string, unknown>,
  provider: string,
): Promise<Response> {
  try {
    return await fetcher(url, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(payload),
      redirect: 'error',
      signal: AbortSignal.timeout(10_000),
    });
  } catch (error) {
    if (!(error instanceof TypeError) && !(error instanceof DOMException)) throw error;
    throw new AdapterDeliveryError(`Nie udało się wysłać wiadomości do ${provider}.`);
  }
}

async function postPublicWebhook(
  target: URL,
  body: string,
  headers: Record<string, string>,
): Promise<void> {
  const addresses = await publicAddresses(target.hostname);
  const pinnedAddress = addresses[0]!;
  await new Promise<void>((resolve, reject) => {
    const request = httpsRequest({
      hostname: target.hostname,
      port: target.port || 443,
      path: `${target.pathname}${target.search}`,
      method: 'POST',
      headers: { ...headers, host: target.host, 'content-length': Buffer.byteLength(body) },
      servername: target.hostname,
      lookup: (_hostname, _options, callback) =>
        callback(null, pinnedAddress.address, pinnedAddress.family),
      timeout: 10_000,
    }, response => {
      response.resume();
      response.once('end', () => {
        if ((response.statusCode ?? 500) < 200 || (response.statusCode ?? 500) >= 300) {
          reject(new AdapterDeliveryError(`Webhook zwrócił HTTP ${response.statusCode ?? 500}.`));
        } else {
          resolve();
        }
      });
    });
    const timeout = setTimeout(
      () => request.destroy(new AdapterDeliveryError('Przekroczono czas wysyłania webhooka.')),
      10_000,
    );
    request.once('close', () => clearTimeout(timeout));
    request.once('error', error => reject(error instanceof AdapterDeliveryError
      ? error
      : new AdapterDeliveryError('Nie udało się wysłać webhooka.')));
    request.end(body);
  });
}

async function sendSmtp(config: z.infer<typeof smtpConfigSchema>, message: NotificationMessage): Promise<void> {
  const addresses = await publicAddresses(config.host);
  const target = addresses[0]!;
  try {
    const transport = nodemailer.createTransport({
      host: target.address,
      port: config.port,
      secure: config.port === 465,
      requireTLS: config.port === 587,
      tls: { servername: config.host, rejectUnauthorized: true },
      auth: { user: config.username, pass: config.password },
      connectionTimeout: 10_000,
      greetingTimeout: 10_000,
      socketTimeout: 15_000,
    });
    try {
      await transport.sendMail({
        from: config.from,
        to: config.to,
        subject: message.title.slice(0, 180),
        text: message.body,
      });
    } finally {
      transport.close();
    }
  } catch {
    throw new AdapterDeliveryError('Serwer SMTP nie przyjął wiadomości.');
  }
}

export async function sendNotification(
  provider: NotificationProvider,
  rawConfig: unknown,
  message: NotificationMessage,
  fetcher: typeof fetch = fetch,
): Promise<void> {
  const text = `${message.title}\n${message.body}`.slice(0, 1900);
  if (provider === 'slack') {
    const config = slackConfigSchema.parse(rawConfig);
    const response = await requestFixedProvider(fetcher, config.webhookUrl, { text }, 'Slack');
    if (!response.ok) throw new AdapterDeliveryError(`Slack zwrócił HTTP ${response.status}.`);
    return;
  }
  if (provider === 'discord') {
    const config = discordConfigSchema.parse(rawConfig);
    const response = await requestFixedProvider(fetcher, config.webhookUrl, { content: text }, 'Discord');
    if (!response.ok) throw new AdapterDeliveryError(`Discord zwrócił HTTP ${response.status}.`);
    return;
  }
  if (provider === 'telegram') {
    const config = telegramConfigSchema.parse(rawConfig);
    const response = await requestFixedProvider(
      fetcher,
      `https://api.telegram.org/bot${config.botToken}/sendMessage`,
      { chat_id: config.chatId, text },
      'Telegram',
    );
    if (!response.ok) throw new AdapterDeliveryError(`Telegram zwrócił HTTP ${response.status}.`);
    let result: unknown;
    try {
      result = await response.json();
    } catch (error) {
      if (!(error instanceof SyntaxError)) throw error;
      throw new AdapterDeliveryError('Telegram zwrócił nieprawidłowy wynik wysyłki.');
    }
    if (!z.object({ ok: z.literal(true) }).safeParse(result).success) {
      throw new AdapterDeliveryError('Telegram nie potwierdził wysłania wiadomości.');
    }
    return;
  }
  if (provider === 'smtp') {
    await sendSmtp(smtpConfigSchema.parse(rawConfig), message);
    return;
  }

  const config = webhookConfigSchema.parse(rawConfig);
  const payload = JSON.stringify({
    id: message.id,
    type: message.type,
    title: message.title.replace(/[\r\n]+/g, ' ').slice(0, 180),
    body: message.body.slice(0, 10_000),
    createdAt: message.createdAt.toISOString(),
  });
  const headers: Record<string, string> = { 'content-type': 'application/json' };
  if (config.signingSecret) {
    headers['x-ccc-signature'] = `sha256=${createHmac('sha256', config.signingSecret).update(payload).digest('hex')}`;
  }
  await postPublicWebhook(new URL(config.url), payload, headers);
}

export async function deliverNotification(
  options: {
    prisma: PrismaClient;
    encryptionKey: () => string;
    fetcher?: typeof fetch;
  },
  notification: NotificationMessage & { userId: string; botId: string | null },
  onlyConnectionId?: string,
): Promise<void> {
  const connections = await options.prisma.integrationConnection.findMany({
    where: {
      userId: notification.userId,
      enabled: true,
      provider: { in: [...notificationProviders] },
      ...(onlyConnectionId ? { id: onlyConnectionId } : {}),
    },
    select: { id: true, provider: true, encryptedConfig: true },
  });
  let selected = connections;
  if (notification.botId) {
    const assignments = await options.prisma.botIntegration.findMany({
      where: { botId: notification.botId, connectionId: { in: connections.map(({ id }) => id) } },
      select: { connectionId: true },
    });
    const allowed = new Set(assignments.map(({ connectionId }) => connectionId));
    selected = connections.filter(({ id }) => allowed.has(id));
  }

  await Promise.all(selected.map(async connection => {
    await options.prisma.integrationDelivery.upsert({
      where: { connectionId_notificationId: { connectionId: connection.id, notificationId: notification.id } },
      create: {
        connectionId: connection.id, notificationId: notification.id,
        status: 'SENDING', attempts: 1,
      },
      update: { status: 'SENDING', attempts: { increment: 1 }, errorMessage: null },
    });
    if (!isNotificationProvider(connection.provider)) {
      await options.prisma.integrationDelivery.update({
        where: { connectionId_notificationId: { connectionId: connection.id, notificationId: notification.id } },
        data: { status: 'FAILED', errorMessage: 'Ten adapter nie obsługuje dostaw powiadomień.' },
      });
      return;
    }

    let rawConfig: unknown;
    try {
      rawConfig = JSON.parse(decryptSecret(connection.encryptedConfig, options.encryptionKey())) as unknown;
    } catch (error) {
      if (!(error instanceof Error)) throw error;
      await options.prisma.integrationDelivery.update({
        where: { connectionId_notificationId: { connectionId: connection.id, notificationId: notification.id } },
        data: { status: 'FAILED', errorMessage: 'Nie udało się odczytać zapisanej konfiguracji adaptera.' },
      });
      return;
    }
    try {
      await sendNotification(
        connection.provider,
        rawConfig,
        notification,
        options.fetcher,
      );
      await options.prisma.integrationDelivery.update({
        where: { connectionId_notificationId: { connectionId: connection.id, notificationId: notification.id } },
        data: { status: 'DELIVERED', deliveredAt: new Date(), errorMessage: null },
      });
    } catch (error) {
      if (!(error instanceof AdapterDeliveryError) &&
          !(error instanceof SyntaxError) &&
          !(error instanceof z.ZodError)) throw error;
      const errorMessage = error instanceof AdapterDeliveryError
        ? error.message
        : 'Zapisana konfiguracja adaptera jest nieprawidłowa.';
      await options.prisma.integrationDelivery.update({
        where: { connectionId_notificationId: { connectionId: connection.id, notificationId: notification.id } },
        data: { status: 'FAILED', errorMessage },
      });
    }
  }));
}
