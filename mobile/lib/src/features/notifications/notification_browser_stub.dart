Future<Map<String, dynamic>> availability() async => {
  'supported': false,
  'installedPwa': false,
  'permission': 'unsupported',
  'reason': 'Powiadomienia Web Push są dostępne w zgodnej przeglądarce internetowej.',
};

Future<Map<String, dynamic>> enable(String vapidPublicKey) async => {
  'status': 'UNSUPPORTED',
  'error': 'Powiadomienia Web Push są dostępne w zgodnej przeglądarce internetowej.',
};

Future<Map<String, dynamic>> disable() async => {'endpoint': null};

Future<Map<String, dynamic>> install() async => {
  'installed': false,
  'instruction': 'Zainstaluj aplikację z menu obsługiwanej przeglądarki.',
};
