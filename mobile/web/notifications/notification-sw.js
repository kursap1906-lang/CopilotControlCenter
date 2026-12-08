self.addEventListener('push', event => {
  let message = {};
  try {
    message = event.data ? event.data.json() : {};
  } catch {
    message = { title: 'Copilot Control Center', body: event.data?.text() ?? '' };
  }
  const title = typeof message.title === 'string' && message.title
    ? message.title.slice(0, 180)
    : 'Copilot Control Center';
  const options = {
    body: typeof message.body === 'string' ? message.body.slice(0, 2000) : '',
    icon: '/icons/Icon-192.png',
    badge: '/icons/Icon-192.png',
    tag: typeof message.notificationId === 'string' ? message.notificationId : undefined,
    data: { url: typeof message.url === 'string' ? message.url : '/notifications' },
    renotify: false,
  };
  event.waitUntil(self.registration.showNotification(title, options));
});

self.addEventListener('notificationclick', event => {
  event.notification.close();
  const requested = event.notification.data?.url;
  const target = new URL(
    typeof requested === 'string' && requested.startsWith('/') ? requested : '/notifications',
    self.location.origin,
  );
  event.waitUntil((async () => {
    const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const client of windows) {
      if (new URL(client.url).origin !== self.location.origin) continue;
      await client.navigate(target.href);
      return client.focus();
    }
    return self.clients.openWindow(target.href);
  })());
});
