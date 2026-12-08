import assert from 'node:assert/strict';
import test from 'node:test';
import Fastify from 'fastify';
import { parseConfig } from '../config.ts';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { NotificationService } from './notification-service.ts';
import { registerNotificationRoutes } from './notifications.ts';

function fixture(provider: 'discord' | 'telegram') {
  const config = parseConfig({
    NODE_ENV: 'test',
    DATABASE_URL: 'postgresql://127.0.0.1:5432/test',
    APP_ORIGIN: 'https://app.example.test',
    PUBLIC_API_URL: 'https://app.example.test',
    APP_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString('base64url'),
    DISCORD_CLIENT_ID: '12345678901234567',
    DISCORD_CLIENT_SECRET: 'fixture-secret',
    DISCORD_BOT_TOKEN: 'fixture-token',
    TELEGRAM_BOT_TOKEN: `123456:${'a'.repeat(24)}`,
    TELEGRAM_BOT_USERNAME: 'fixture_bot',
    TELEGRAM_WEBHOOK_SECRET: 'a'.repeat(32),
  });
  let consumed = false;
  const writes: { create: Record<string, unknown>; update: Record<string, unknown> }[] = [];
  const queries: { sql: string; values: unknown[] }[] = [];
  const transaction = {
    notificationLinkToken: {
      updateMany: async () => {
        if (consumed) return { count: 0 };
        consumed = true;
        return { count: 1 };
      },
    },
    notificationSettings: {
      upsert: async (data: typeof writes[number]) => {
        writes.push(data);
        return {};
      },
    },
    $executeRaw: async (parts: TemplateStringsArray, ...values: unknown[]) => {
      queries.push({ sql: parts.join('?'), values });
      return 1;
    },
  };
  const prisma = {
    notificationLinkToken: {
      findFirst: async () => consumed ? null : { id: 'link', userId: 'owner' },
    },
    $transaction: async (callback: (value: typeof transaction) => Promise<void>) => callback(transaction),
  } as unknown as PrismaClient;
  const fetcher: typeof fetch = async input => {
    const url = String(input);
    if (url.endsWith('/oauth2/token')) {
      return Response.json({
        access_token: 'fixture-access',
        refresh_token: 'fixture-refresh',
        expires_in: 3600,
        token_type: 'Bearer',
      });
    }
    if (url.endsWith('/users/@me')) {
      return Response.json({ id: '12345678901234567', username: 'fixture' });
    }
    throw new Error(`Unexpected provider request: ${url}`);
  };
  const app = Fastify();
  const encryptionKey = () => config.APP_ENCRYPTION_KEY!;
  const service = new NotificationService({ prisma, config, encryptionKey, fetcher });
  registerNotificationRoutes(app, {
    prisma, config, service, encryptionKey, fetcher,
    authenticate: async () => 'owner',
  });
  const request = provider === 'discord'
    ? { method: 'GET' as const, url: `/api/notifications/discord/callback?code=fixture&state=${'a'.repeat(32)}` }
    : {
        method: 'POST' as const,
        url: '/api/webhooks/telegram',
        headers: { 'x-telegram-bot-api-secret-token': config.TELEGRAM_WEBHOOK_SECRET! },
        payload: {
          message: {
            from: { id: 123456, username: 'fixture' },
            chat: { id: 123456, type: 'private' },
            text: `/start ${'a'.repeat(32)}`,
          },
        },
      };
  return { app, request, writes, queries };
}

for (const provider of ['discord', 'telegram'] as const) {
  test(`${provider} confirmation enables only its own preference after verified linking`, async context => {
    const { app, request, writes, queries } = fixture(provider);
    context.after(() => app.close());
    const response = await app.inject(request);
    assert.equal(response.statusCode, provider === 'discord' ? 302 : 200, response.body);
    assert.equal(writes.length, 1);
    assert.equal(queries.length, 1);
    assert.match(queries[0]!.sql, new RegExp(`channels = channels \\|\\| '\\{"${provider}":true\\}'::jsonb`));
    assert.deepEqual(queries[0]!.values, ['owner']);
    assert.equal(writes[0]!.create.userId, 'owner');
    assert.equal('enabled' in writes[0]!.update, false);
    if (provider === 'discord') {
      assert.equal(writes[0]!.update.discordGuildId, null);
      assert.equal(writes[0]!.update.discordChannelId, null);
      assert.match(response.headers.location!, /workspace\?tab=settings&section=notifications&notification=discord_connected$/);
    } else {
      assert.equal(writes[0]!.update.telegramChatId, '123456');
      assert.equal(writes[0]!.update.telegramChatType, 'private');
    }
    await app.inject(request);
    assert.equal(writes.length, 1);
    assert.equal(queries.length, 1);
  });
}

test('cancelled Discord authorization never enables delivery', async context => {
  const { app, writes, queries } = fixture('discord');
  context.after(() => app.close());
  const response = await app.inject({
    url: `/api/notifications/discord/callback?error=access_denied&state=${'a'.repeat(32)}`,
  });
  assert.equal(response.statusCode, 302);
  assert.match(response.headers.location!, /notification=discord_cancelled$/);
  assert.deepEqual(writes, []);
  assert.deepEqual(queries, []);
});

test('Telegram rejects unverified webhook without enabling delivery', async context => {
  const { app, request, writes, queries } = fixture('telegram');
  context.after(() => app.close());
  const response = await app.inject({ ...request, headers: {} });
  assert.equal(response.statusCode, 403);
  assert.deepEqual(writes, []);
  assert.deepEqual(queries, []);
});
