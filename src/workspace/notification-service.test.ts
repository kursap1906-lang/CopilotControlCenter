import assert from 'node:assert/strict';
import test from 'node:test';
import type { PrismaClient } from '../generated/prisma/client.ts';
import { parseConfig } from '../config.ts';
import { encryptSecret } from '../security/secrets.ts';
import { AdapterDeliveryError, type NotificationMessage } from './notification-adapters.ts';
import { NotificationService } from './notification-service.ts';

const encryptionKey = Buffer.alloc(32, 7).toString('base64url');
const pushSubscription = {
  endpoint: 'https://fcm.googleapis.com/fcm/send/subscription-id',
  keys: {
    p256dh: Buffer.alloc(65, 1).toString('base64url'),
    auth: Buffer.alloc(16, 2).toString('base64url'),
  },
};

function config(overrides: NodeJS.ProcessEnv = {}) {
  return parseConfig({
    NODE_ENV: 'test',
    DATABASE_URL: 'postgresql://127.0.0.1:5432/control_center_test',
    APP_ORIGIN: 'https://app.example.test',
    PUBLIC_API_URL: 'https://api.example.test',
    APP_ENCRYPTION_KEY: encryptionKey,
    VAPID_PUBLIC_KEY: 'A'.repeat(87),
    VAPID_PRIVATE_KEY: 'A'.repeat(43),
    VAPID_SUBJECT: 'mailto:admin@example.test',
    ...overrides,
  });
}

function makeService(
  overrides: Record<string, unknown> = {},
  environment: NodeJS.ProcessEnv = {},
  options: Record<string, unknown> = {},
) {
  const prisma = {
    user: {
      findUnique: async () => null,
    },
    notificationSettings: {
      findUnique: async () => null,
      upsert: async ({ create }: { create: Record<string, unknown> }) => create,
      update: async ({ data }: { data: Record<string, unknown> }) => data,
      updateMany: async () => ({ count: 0 }),
    },
    webPushSubscription: {
      findMany: async () => [],
      findUnique: async () => null,
      count: async () => 0,
      create: async ({ data }: { data: Record<string, unknown> }) => data,
      update: async ({ data }: { data: Record<string, unknown> }) => data,
      deleteMany: async () => ({ count: 0 }),
    },
    notificationDeliveryLog: {
      findUnique: async () => null,
      create: async ({ data }: { data: Record<string, unknown> }) => data,
      upsert: async ({ create }: { create: Record<string, unknown> }) => create,
      update: async ({ data }: { data: Record<string, unknown> }) => data,
      updateMany: async () => ({ count: 0 }),
      findMany: async () => [],
    },
    ...overrides,
  };
  return new NotificationService({
    prisma: prisma as unknown as PrismaClient,
    config: config(environment),
    encryptionKey: () => encryptionKey,
    ...options,
  });
}

const message: NotificationMessage = {
  id: 'notification-id',
  type: 'SYSTEM_TEST',
  title: 'Test',
  body: 'Test message',
  createdAt: new Date(),
};

test('push registration refuses a subscription already owned by another user', async () => {
  let created = false;
  const service = makeService({
    webPushSubscription: {
      findUnique: async () => ({ id: 'device-id', userId: 'owner-id' }),
      create: async () => {
        created = true;
        return {};
      },
    },
  });

  await assert.rejects(
    service.registerPush('different-user', pushSubscription, false),
    (error: unknown) => error instanceof AdapterDeliveryError &&
      /przypisana do innego konta/.test(error.message),
  );
  assert.equal(created, false);
});

test('push registration recovers an idempotent same-user concurrent registration', async () => {
  let lookups = 0;
  let updateData: Record<string, unknown> | undefined;
  const service = makeService({
    webPushSubscription: {
      findUnique: async () => {
        lookups += 1;
        return lookups === 1 ? null : { id: 'device-id', userId: 'user-id' };
      },
      create: async () => {
        throw new Error('unique endpoint race');
      },
      update: async ({ data }: { data: Record<string, unknown> }) => {
        updateData = data;
        return { id: 'device-id', enabled: true, installedPwa: false, createdAt: new Date() };
      },
    },
  });

  const result = await service.registerPush('user-id', pushSubscription, false);
  assert.equal(result.id, 'device-id');
  assert.equal(updateData?.enabled, true);
  assert.equal(typeof updateData?.encryptedSubscription, 'string');
  assert.equal(String(updateData?.encryptedSubscription).includes(pushSubscription.endpoint), false);
});

test('push delivery skips an already accepted device delivery', async () => {
  let sent = false;
  const service = makeService({
    webPushSubscription: {
      findMany: async () => [{
        id: 'device-id',
        endpointHash: 'endpoint-hash',
        encryptedSubscription: 'encrypted',
      }],
    },
    notificationDeliveryLog: {
      findUnique: async () => ({ status: 'ACCEPTED', nextAttemptAt: null }),
      upsert: async () => {
        throw new Error('accepted delivery must not be sent again');
      },
    },
  }, {}, {
    pushSender: async () => {
      sent = true;
    },
  });

  await service.browserPush.send('user-id', message);
  assert.equal(sent, false);
});

test('concurrent push dispatch claims a notification for only one sender', async () => {
  let claimed = false;
  let sent = 0;
  const service = makeService({
    webPushSubscription: {
      findMany: async () => [{
        id: 'device-id',
        endpointHash: 'endpoint-hash',
        encryptedSubscription: encryptSecret(JSON.stringify(pushSubscription), encryptionKey),
      }],
      update: async () => ({}),
    },
    notificationDeliveryLog: {
      findUnique: async () => claimed
        ? { status: 'SENDING', nextAttemptAt: null, attempts: 1 }
        : null,
      create: async () => {
        if (claimed) throw Object.assign(new Error('unique delivery race'), { code: 'P2002' });
        claimed = true;
        return { attempts: 1 };
      },
      update: async () => ({}),
      updateMany: async () => ({ count: 0 }),
    },
  }, {}, {
    pushSender: async () => {
      sent += 1;
    },
  });

  await Promise.all([
    service.browserPush.send('user-id', message),
    service.browserPush.send('user-id', message),
  ]);
  assert.equal(sent, 1);
});

test('email challenge clears its pending verification when SMTP transport creation fails', async () => {
  const updates: Record<string, unknown>[] = [];
  const service = makeService({
    notificationSettings: {
      findUnique: async () => null,
      upsert: async ({ create }: { create: Record<string, unknown> }) => create,
      update: async ({ data }: { data: Record<string, unknown> }) => {
        updates.push(data);
        return data;
      },
    },
  }, {
    SMTP_HOST: 'smtp.example.test',
    SMTP_PORT: '587',
    SMTP_USER: 'sender',
    SMTP_PASSWORD: 'secret',
    SMTP_FROM: 'alerts@example.test',
  }, {
    createSmtpTransport: () => {
      throw new Error('SMTP transport unavailable');
    },
  });

  await assert.rejects(
    service.createEmailChallenge('user-id', 'recipient@example.test'),
    (error: unknown) => error instanceof AdapterDeliveryError &&
      /Nie udało się wysłać kodu/.test(error.message),
  );
  assert.deepEqual(updates, [{ emailChallengeHash: null, emailChallengeExpiresAt: null }]);
});

test('notification settings use the account email and require verification when the saved address differs', async () => {
  const service = makeService({
    user: {
      findUnique: async () => ({ email: 'account@example.test' }),
    },
    notificationSettings: {
      findUnique: async () => ({
        emailEnabled: true,
        emailAddress: 'old@example.test',
        emailVerifiedAt: new Date(),
        enabled: true,
        channels: {},
        categories: {},
      }),
    },
  }, {
    SMTP_HOST: 'smtp.example.test',
    SMTP_PORT: '587',
    SMTP_USER: 'sender',
    SMTP_PASSWORD: 'secret',
    SMTP_FROM: 'alerts@example.test',
  });

  const settings = await service.settingsFor('user-id');
  const email = settings.channels.find(channel => channel.id === 'email');
  assert.equal(settings.emailAddress, 'account@example.test');
  assert.equal(settings.emailVerified, false);
  assert.equal(email?.status, 'REQUIRES_PERMISSION');
  assert.equal(email?.recipient, 'account@example.test');
  assert.equal(email?.enabled, false);
});

test('email channel preference also enables or disables email delivery', async () => {
  const updates: Record<string, unknown>[] = [];
  const service = makeService({
    notificationSettings: {
      findUnique: async () => ({ channels: {}, categories: {}, emailEnabled: false }),
      upsert: async ({ update }: { update: Record<string, unknown> }) => {
        updates.push(update);
        return update;
      },
    },
  });

  await service.updatePreferences('user-id', { email: true }, {});
  await service.updatePreferences('user-id', { email: false }, {});

  assert.equal(updates[0]?.emailEnabled, true);
  assert.equal(updates[1]?.emailEnabled, false);
});

test('disabled notification categories prevent dispatch to every channel', async () => {
  let pushCounted = false;
  const service = makeService({
    notificationSettings: {
      findUnique: async () => ({ enabled: true, channels: {}, categories: { information: false } }),
    },
    webPushSubscription: {
      count: async () => {
        pushCounted = true;
        return 1;
      },
    },
  });

  await service.dispatch({ ...message, userId: 'user-id' });
  assert.equal(pushCounted, false);
});
