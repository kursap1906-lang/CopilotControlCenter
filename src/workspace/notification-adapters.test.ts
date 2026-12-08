import assert from 'node:assert/strict';
import test from 'node:test';
import { encryptSecret } from '../security/secrets.ts';
import {
  AdapterDeliveryError,
  deliverNotification,
  notificationConfigSchemas,
  sendNotification,
} from './notification-adapters.ts';
import type { PrismaClient } from '../generated/prisma/client.ts';

const message = {
  id: 'notification-id',
  type: 'BOT_TEST',
  title: 'Bot gotowy',
  body: 'Etap wymaga przeglądu.',
  createdAt: new Date('2026-10-29T06:00:00.000Z'),
};

test('notification config schemas accept only secure provider endpoints', () => {
  assert.equal(notificationConfigSchemas.slack.safeParse({
    webhookUrl: 'https://hooks.slack.com/services/T/B/token',
  }).success, true);
  assert.equal(notificationConfigSchemas.slack.safeParse({
    webhookUrl: 'https://example.com/services/T/B/token',
  }).success, false);
  assert.equal(notificationConfigSchemas.discord.safeParse({
    webhookUrl: 'https://discord.com/api/webhooks/123456/token',
  }).success, true);
  assert.equal(notificationConfigSchemas.discord.safeParse({
    webhookUrl: 'https://discord.com:8443/api/webhooks/123456/token',
  }).success, false);
  assert.equal(notificationConfigSchemas.webhooks.safeParse({
    url: 'http://example.com/hook',
  }).success, false);
  assert.equal(notificationConfigSchemas.webhooks.safeParse({
    url: 'https://127.0.0.1/hook',
  }).success, false);
  assert.equal(notificationConfigSchemas.smtp.safeParse({
    host: 'smtp.example.com',
    port: 587,
    username: 'user',
    password: 'pass',
    from: 'sender@example.com',
    to: 'recipient@example.com',
  }).success, true);
  assert.equal(notificationConfigSchemas.smtp.safeParse({
    host: 'smtp.example.com',
    port: 25,
    username: 'user',
    password: 'pass',
    from: 'sender@example.com',
    to: 'recipient@example.com',
  }).success, false);
});

test('Slack, Discord and Telegram send bounded JSON messages to their fixed APIs', async () => {
  const calls: Array<{ url: string; body: Record<string, unknown> }> = [];
  const fetcher: typeof fetch = async (input, init) => {
    const url = String(input);
    calls.push({
      url,
      body: JSON.parse(String(init?.body)) as Record<string, unknown>,
    });
    return url.includes('api.telegram.org')
      ? Response.json({ ok: true })
      : new Response('ok');
  };
  await sendNotification('slack', {
    webhookUrl: 'https://hooks.slack.com/services/T/B/token',
  }, message, fetcher);
  await sendNotification('discord', {
    webhookUrl: 'https://discord.com/api/webhooks/123456/token',
  }, message, fetcher);
  await sendNotification('telegram', {
    botToken: '123456:abcdefghijklmnopqrstuv',
    chatId: '-100123',
  }, message, fetcher);

  assert.deepEqual(calls.map(call => call.url), [
    'https://hooks.slack.com/services/T/B/token',
    'https://discord.com/api/webhooks/123456/token',
    'https://api.telegram.org/bot123456:abcdefghijklmnopqrstuv/sendMessage',
  ]);
  assert.deepEqual(calls.map(call => Object.keys(call.body)), [['text'], ['content'], ['chat_id', 'text']]);
  assert.equal(calls[2]?.body.chat_id, '-100123');
  await assert.rejects(
    sendNotification('telegram', {
      botToken: '123456:abcdefghijklmnopqrstuv',
      chatId: '-100123',
    }, message, async () => Response.json({ ok: false })),
    AdapterDeliveryError,
  );
});

test('bot notifications are sent only to connections explicitly assigned to that bot', async () => {
  const key = Buffer.alloc(32, 7).toString('base64url');
  const deliveries: Array<Record<string, unknown>> = [];
  let allowed = false;
  let shouldFail = false;
  const calls: string[] = [];
  const prisma = {
    integrationConnection: {
      findMany: async () => [{
        id: 'connection-id',
        provider: 'slack',
        encryptedConfig: encryptSecret(JSON.stringify({
          webhookUrl: 'https://hooks.slack.com/services/T/B/token',
        }), key),
      }],
    },
    botIntegration: {
      findMany: async () => allowed ? [{ connectionId: 'connection-id' }] : [],
    },
    integrationDelivery: {
      upsert: async ({ create }: { create: Record<string, unknown> }) => {
        deliveries.push({ ...create });
        return { id: 'delivery-id' };
      },
      update: async ({ data }: { data: Record<string, unknown> }) => {
        deliveries.push({ ...data });
        return { id: 'delivery-id' };
      },
    },
  } as unknown as PrismaClient;
  const options = {
    prisma,
    encryptionKey: () => key,
    fetcher: async (input: string | URL | Request) => {
      calls.push(String(input));
      return shouldFail ? new Response('failed', { status: 500 }) : new Response('ok');
    },
  };
  await deliverNotification(options, { ...message, userId: 'owner-id', botId: 'bot-id' });
  assert.equal(calls.length, 0);
  assert.equal(deliveries.length, 0);

  allowed = true;
  await deliverNotification(options, { ...message, userId: 'owner-id', botId: 'bot-id' });
  assert.equal(calls.length, 1);
  assert.deepEqual(deliveries.map(delivery => delivery.status), ['SENDING', 'DELIVERED']);

  shouldFail = true;
  await deliverNotification(options, {
    ...message,
    id: 'failed-notification-id',
    userId: 'owner-id',
    botId: 'bot-id',
  });
  assert.deepEqual(deliveries.slice(-2).map(delivery => delivery.status), ['SENDING', 'FAILED']);
  assert.equal(deliveries.at(-1)?.errorMessage, 'Slack zwrócił HTTP 500.');
});
