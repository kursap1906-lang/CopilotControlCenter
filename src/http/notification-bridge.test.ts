import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';

const source = readFileSync(new URL('../../mobile/web/notification-bridge.js', import.meta.url), 'utf8');

function bridge(initialPermission = 'default', result = 'granted', existing = false) {
  const events: string[] = [];
  const subscription = {
    endpoint: 'https://push.example.test/subscription',
    toJSON: () => ({ endpoint: subscription.endpoint, keys: { auth: 'auth', p256dh: 'key' } }),
    unsubscribe: async () => {
      events.push('unsubscribe');
      return true;
    },
  };
  const worker = {
    pushManager: {
      getSubscription: async () => existing ? subscription : null,
      subscribe: async () => {
        events.push('subscribe');
        return subscription;
      },
    },
    unregister: async () => {
      events.push('unregister');
      return true;
    },
  };
  const window = {
    isSecureContext: true,
    PushManager: {},
    Notification: {},
    addEventListener: () => {},
    matchMedia: () => ({ matches: false }),
    cccNotificationBridge: undefined as {
      enable: (key: string) => Promise<{ status: string; subscription?: unknown; error?: string }>;
      disable: () => Promise<{ endpoint: string | null }>;
    } | undefined,
  };
  const notification = {
    permission: initialPermission,
    requestPermission: () => {
      events.push('permission');
      notification.permission = result;
      return Promise.resolve(result);
    },
  };
  runInNewContext(source, {
    window,
    navigator: {
      userAgent: 'Firefox',
      platform: 'Linux',
      maxTouchPoints: 0,
      serviceWorker: {
        register: async () => {
          events.push('register');
          return worker;
        },
        getRegistration: async () => worker,
      },
    },
    Notification: notification,
    atob: (value: string) => Buffer.from(value, 'base64').toString('binary'),
    Uint8Array,
  });
  return { api: window.cccNotificationBridge!, events };
}

test('Web Push requests native permission immediately in the enable click before any asynchronous registration', async () => {
  const { api, events } = bridge();
  const pending = api.enable('A'.repeat(87));
  assert.deepEqual(events, ['permission']);
  const result = await pending;
  assert.equal(result.status, 'ENABLED');
  assert.deepEqual(events, ['permission', 'register', 'subscribe']);
  assert.ok(result.subscription);
});

for (const permission of ['denied', 'default']) {
  test(`Web Push never subscribes when permission result is ${permission}`, async () => {
    const { api, events } = bridge('default', permission);
    const result = await api.enable('A'.repeat(87));
    assert.equal(result.status, permission === 'denied' ? 'DENIED' : 'REQUIRES_PERMISSION');
    assert.deepEqual(events, ['permission']);
    assert.equal(result.subscription, undefined);
    assert.ok(result.error);
  });
}

test('Web Push does not repeat native prompt after a previous block', async () => {
  const { api, events } = bridge('denied');
  assert.equal((await api.enable('A'.repeat(87))).status, 'DENIED');
  assert.deepEqual(events, []);
});

test('Web Push reuses an existing subscription without prompting or duplicating PWA delivery', async () => {
  const { api, events } = bridge('granted', 'granted', true);
  assert.equal((await api.enable('A'.repeat(87))).status, 'ENABLED');
  assert.deepEqual(events, ['register']);
});

test('Web Push disable unsubscribes the current device and returns its endpoint for server cleanup', async () => {
  const { api, events } = bridge('granted', 'granted', true);
  const result = await api.disable();
  assert.equal(result.endpoint, 'https://push.example.test/subscription');
  assert.deepEqual(events, ['unsubscribe', 'unregister']);
});
