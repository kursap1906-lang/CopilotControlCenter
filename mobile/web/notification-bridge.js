(() => {
  let deferredInstallPrompt;

  window.addEventListener('beforeinstallprompt', event => {
    event.preventDefault();
    deferredInstallPrompt = event;
  });

  const isAppleMobile = () => /iPhone|iPad|iPod/.test(navigator.userAgent) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  const installed = () => window.matchMedia('(display-mode: standalone)').matches ||
    navigator.standalone === true;
  const unsupportedReason = () => {
    if (!window.isSecureContext) return 'Powiadomienia wymagają bezpiecznego połączenia HTTPS.';
    if (isAppleMobile() && !installed()) {
      return 'Na iPhonie/iPadzie najpierw dodaj aplikację do ekranu początkowego i uruchom ją z ikony.';
    }
    if (!('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) {
      return 'Ta przeglądarka lub system nie obsługuje Web Push.';
    }
    return null;
  };
  const applicationServerKey = value => {
    const padded = value.replace(/-/g, '+').replace(/_/g, '/') +
      '='.repeat((4 - value.length % 4) % 4);
    return Uint8Array.from(atob(padded), character => character.charCodeAt(0));
  };
  const registration = async () => navigator.serviceWorker.register(
    '/notifications/notification-sw.js',
    { scope: '/notifications/' },
  );

  window.cccNotificationBridge = {
    availability: async () => {
      const reason = unsupportedReason();
      const worker = reason ? null : await navigator.serviceWorker.getRegistration('/notifications/');
      const subscription = await worker?.pushManager.getSubscription();
      return {
        supported: reason === null,
        reason,
        installedPwa: installed(),
        isAppleMobile: isAppleMobile(),
        permission: 'Notification' in window ? Notification.permission : 'unsupported',
        canInstall: Boolean(deferredInstallPrompt),
        hasSubscription: Boolean(subscription),
      };
    },
    enable: async vapidPublicKey => {
      const reason = unsupportedReason();
      if (reason) return { error: reason, status: 'UNSUPPORTED' };
      let permission = Notification.permission;
      if (permission === 'default') permission = await Notification.requestPermission();
      if (permission !== 'granted') {
        return {
          error: permission === 'denied'
            ? 'Powiadomienia są zablokowane w ustawieniach przeglądarki.'
            : 'Nie udzielono zgody na powiadomienia.',
          status: permission === 'denied' ? 'DENIED' : 'REQUIRES_PERMISSION',
        };
      }
      const worker = await registration();
      const existing = await worker.pushManager.getSubscription();
      const subscription = existing ?? await worker.pushManager.subscribe({
        userVisibleOnly: true,
        applicationServerKey: applicationServerKey(vapidPublicKey),
      });
      return {
        status: 'ENABLED',
        installedPwa: installed(),
        subscription: subscription.toJSON(),
      };
    },
    disable: async () => {
      const worker = await navigator.serviceWorker.getRegistration('/notifications/');
      const subscription = await worker?.pushManager.getSubscription();
      const endpoint = subscription?.endpoint ?? null;
      if (subscription) await subscription.unsubscribe();
      if (worker) await worker.unregister();
      return { endpoint };
    },
    install: async () => {
      if (!deferredInstallPrompt) {
        return {
          installed: installed(),
          instruction: isAppleMobile()
            ? 'W Safari wybierz Udostępnij, a następnie „Do ekranu początkowego”.'
            : 'Użyj polecenia „Zainstaluj aplikację” w menu przeglądarki.',
        };
      }
      const prompt = deferredInstallPrompt;
      deferredInstallPrompt = null;
      await prompt.prompt();
      const result = await prompt.userChoice;
      return { installed: result.outcome === 'accepted' };
    },
  };
})();
