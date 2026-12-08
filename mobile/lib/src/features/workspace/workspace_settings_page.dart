import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api.dart';
import '../notifications/notification_browser_stub.dart'
    if (dart.library.html) '../notifications/notification_browser_web.dart'
    as notification_browser;
import 'workspace_data.dart';
import 'workspace_shell.dart';

class WorkspaceSettingsPage extends StatefulWidget {
  const WorkspaceSettingsPage({
    required this.api,
    required this.accounts,
    this.initialTab = 'Integracje',
    super.key,
  });
  final ApiClient api;
  final List<WorkspaceAccount> accounts;
  final String initialTab;

  @override
  State<WorkspaceSettingsPage> createState() => _WorkspaceSettingsPageState();
}

class _WorkspaceSettingsPageState extends State<WorkspaceSettingsPage> {
  Map<String, dynamic>? _data;
  Map<String, dynamic>? _notificationData;
  Map<String, dynamic>? _browserState;
  List<Map<String, dynamic>> _bots = [];
  Timer? _notificationRefreshTimer;
  String? _error, _selected, _notice, _testing;
  String? _selectedNotification;
  String? _pendingNotification;
  String _tab = 'Integracje';
  bool _saving = false;
  bool _notificationBusy = false;
  bool _connectingAccount = false;
  Map<String, bool> _automation = const {
    'automaticMerge': true,
    'automaticCheckpoints': false,
  };
  final TextEditingController _labelController = TextEditingController();
  final Map<String, TextEditingController> _configControllers = {
    for (final field in [
      'webhookUrl',
      'botToken',
      'chatId',
      'host',
      'port',
      'username',
      'password',
      'from',
      'to',
      'url',
      'signingSecret',
    ])
      field: TextEditingController(),
  };

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _load();
    _loadNotificationSettings(silent: true);
    _refreshBrowserState();
    _notificationRefreshTimer = Timer.periodic(const Duration(seconds: 30), (
      _,
    ) {
      _loadNotificationSettings(silent: true);
      _refreshBrowserState();
    });
  }

  @override
  void dispose() {
    _notificationRefreshTimer?.cancel();
    _labelController.dispose();
    for (final controller in _configControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final responses = await Future.wait([
        widget.api.request('/workspace/settings'),
        widget.api.request('/bots'),
      ]);
      final data = responses[0];
      if (data['integrations'] is! List ||
          data['security'] is! Map ||
          data['automation'] is! Map ||
          responses[1]['bots'] is! List) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Nieprawidłowy raport ustawień.',
        );
      }
      final automation = data['automation'] as Map;
      if (automation['automaticMerge'] is! bool ||
          automation['automaticCheckpoints'] is! bool) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Nieprawidłowe ustawienia automatyzacji.',
        );
      }
      if (mounted) {
        setState(() {
          _data = data;
          _automation = {
            'automaticMerge': automation['automaticMerge'] as bool,
            'automaticCheckpoints': automation['automaticCheckpoints'] as bool,
          };
          _bots = (responses[1]['bots'] as List)
              .whereType<Map>()
              .map((bot) => Map<String, dynamic>.from(bot))
              .toList();
          _error = null;
        });
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _saveAutomation(String key, bool enabled) async {
    final next = {..._automation, key: enabled};
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/settings/automation',
        method: 'PATCH',
        data: next,
      );
      final saved = response['automation'];
      if (saved is! Map ||
          saved['automaticMerge'] is! bool ||
          saved['automaticCheckpoints'] is! bool) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie potwierdził zapisania automatyzacji.',
        );
      }
      if (mounted) {
        setState(() {
          _automation = {
            'automaticMerge': saved['automaticMerge'] as bool,
            'automaticCheckpoints': saved['automaticCheckpoints'] as bool,
          };
          _notice = 'Zapisano ustawienia automatyzacji.';
        });
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _connectGitHubAccount() async {
    setState(() {
      _connectingAccount = true;
      _error = null;
      _notice = null;
    });
    try {
      final address = await widget.api.beginGitHubSignIn(nativeClient: !kIsWeb);
      if (!await launchUrl(
        Uri.parse(address),
        mode: kIsWeb
            ? LaunchMode.platformDefault
            : LaunchMode.externalApplication,
        webOnlyWindowName: kIsWeb ? '_self' : null,
      )) {
        throw const ApiException(
          'BROWSER_UNAVAILABLE',
          'Nie można otworzyć autoryzacji GitHub.',
        );
      }
      if (mounted) {
        setState(
          () => _notice =
              'Dokończ autoryzację GitHub. Po powrocie zobaczysz konto tutaj.',
        );
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _connectingAccount = false);
    }
  }

  Future<void> _loadNotificationSettings({bool silent = false}) async {
    try {
      final response = await widget.api.request('/notifications/settings');
      if (mounted) {
        setState(() {
          _notificationData = response;
          final connected = _pendingNotification == 'discord'
              ? response['discordUserId'] is String
              : _pendingNotification == 'telegram' &&
                    response['telegramChatType'] is String;
          if (connected) {
            _notice =
                'Połączono konto. Bot może wysyłać powiadomienia. '
                'Użyj „Wyślij test”, aby sprawdzić dostawę.';
            _pendingNotification = null;
          }
        });
      }
    } on Exception catch (error) {
      if (mounted && !silent) setState(() => _error = error.toString());
    }
  }

  Future<void> _refreshBrowserState() async {
    try {
      final state = await notification_browser.availability();
      if (mounted) setState(() => _browserState = state);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _enableBrowserPush() async {
    final settings = _notificationData;
    final vapidKey = settings?['vapidPublicKey'];
    if (vapidKey is! String || vapidKey.isEmpty) {
      setState(
        () => _error =
            'Powiadomienia Web Push nie są skonfigurowane na serwerze.',
      );
      return;
    }
    setState(() {
      _notificationBusy = true;
      _error = null;
      _notice = null;
    });
    try {
      if (_browserState?['permission'] == 'denied') {
        await _showBrowserPermissionHelp();
        return;
      }
      final result = await notification_browser.enable(vapidKey);
      if (result['status'] == 'DENIED') {
        await _refreshBrowserState();
        await _showBrowserPermissionHelp();
        return;
      }
      if (result['error'] is String) {
        throw ApiException('PUSH_UNAVAILABLE', result['error'] as String);
      }
      final subscription = result['subscription'];
      if (subscription is! Map) {
        throw const ApiException(
          'INVALID_PUSH_SUBSCRIPTION',
          'Przeglądarka nie zwróciła subskrypcji Web Push.',
        );
      }
      await widget.api.request(
        '/notifications/push-subscriptions',
        method: 'POST',
        data: {
          'subscription': Map<String, dynamic>.from(subscription),
          'installedPwa': result['installedPwa'] == true,
        },
      );
      await widget.api.request(
        '/notifications/preferences',
        method: 'PATCH',
        data: {
          'channels': {'browserPush': true},
        },
      );
      if (mounted) {
        setState(
          () => _notice = 'Powiadomienia są włączone na tym urządzeniu.',
        );
        await _loadNotificationSettings();
        await _refreshBrowserState();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<void> _showBrowserPermissionHelp() async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Zezwól na powiadomienia w przeglądarce'),
        content: const Text(
          'Przeglądarka zablokowała zgodę. Otwórz ustawienia tej witryny '
          'z ikony obok adresu strony, zmień uprawnienie „Powiadomienia” '
          'na „Zezwalaj”, wróć tutaj i odśwież status. Strona internetowa '
          'nie może samodzielnie otworzyć wewnętrznych ustawień przeglądarki.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Zamknij'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              _refreshBrowserState();
            },
            child: const Text('Odśwież status'),
          ),
        ],
      ),
    );
  }

  Future<void> _disableBrowserPush() async {
    setState(() {
      _notificationBusy = true;
      _error = null;
      _notice = null;
    });
    try {
      final result = await notification_browser.disable();
      final endpoint = result['endpoint'];
      if (endpoint is String && endpoint.isNotEmpty) {
        await widget.api.request(
          '/notifications/push-subscriptions/current',
          method: 'DELETE',
          data: {'endpoint': endpoint},
        );
      }
      if (mounted) {
        setState(() => _notice = 'Wyłączono powiadomienia na tym urządzeniu.');
        await _loadNotificationSettings();
        await _refreshBrowserState();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<void> _installPwa() async {
    try {
      final result = await notification_browser.install();
      if (mounted && result['instruction'] is String) {
        setState(() => _notice = result['instruction'] as String);
      }
      await _refreshBrowserState();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _testNotificationChannel(String channel) async {
    setState(() {
      _testing = channel;
      _error = null;
      _notice = null;
    });
    try {
      final response = await widget.api.request(
        '/notifications/$channel/test',
        method: 'POST',
        data: {},
      );
      if (mounted) {
        setState(
          () => _notice =
              '${response['message'] ?? 'Usługa kanału przyjęła test.'} Oznacza to przyjęcie przez usługę, nie odczytanie wiadomości.',
        );
        await _loadNotificationSettings();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _testing = null);
    }
  }

  Future<void> _setNotificationPreferences({
    bool? enabled,
    Map<String, bool>? channels,
    Map<String, bool>? categories,
  }) async {
    setState(() => _notificationBusy = true);
    try {
      await widget.api.request(
        '/notifications/preferences',
        method: 'PATCH',
        data: {
          'enabled': ?enabled,
          'channels': ?channels,
          'categories': ?categories,
        },
      );
      await _loadNotificationSettings();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<void> _connectDiscord() async {
    setState(() {
      _notificationBusy = true;
      _error = null;
      _notice = null;
    });
    try {
      final response = await widget.api.request(
        '/notifications/discord/connect',
        method: 'POST',
        data: {},
      );
      final authorizationUrl = response['authorizationUrl'];
      if (authorizationUrl is! String ||
          !await launchUrl(
            Uri.parse(authorizationUrl),
            mode: LaunchMode.externalApplication,
            webOnlyWindowName: '_self',
          )) {
        throw const ApiException(
          'DISCORD_OAUTH_UNAVAILABLE',
          'Nie udało się otworzyć autoryzacji Discord.',
        );
      }
      if (mounted) {
        setState(() {
          _pendingNotification = 'discord';
          _notice =
              'Dokończ logowanie i autoryzację na stronie Discord. '
              'Po potwierdzeniu bot będzie wysyłał wiadomości prywatne.';
        });
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<void> _configureDiscordChannel() async {
    setState(() {
      _notificationBusy = true;
      _error = null;
    });
    try {
      final result = await widget.api.request('/notifications/discord/guilds');
      if (!mounted) return;
      final guilds = (result['guilds'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      final guild = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Wybierz serwer Discord'),
          children: [
            for (final item in guilds)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, item),
                child: Text(
                  '${item['name']}${item['botPresent'] == true ? '' : ' · dodaj bota'}',
                ),
              ),
            if (guilds.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Brak wspólnego serwera z uprawnieniami zarządzania.',
                ),
              ),
          ],
        ),
      );
      if (guild == null || !mounted) return;
      if (guild['botPresent'] != true) {
        final inviteUrl = result['inviteUrl'];
        if (inviteUrl is String) {
          await launchUrl(
            Uri.parse(inviteUrl),
            mode: LaunchMode.externalApplication,
          );
        }
        if (mounted) {
          setState(
            () => _notice = 'Dodaj centralnego bota do serwera, a następnie odśwież konfigurację.',
          );
        }
        return;
      }
      final channelResponse = await widget.api.request(
        '/notifications/discord/guilds/${guild['id']}/channels',
      );
      if (!mounted) return;
      final channels = (channelResponse['channels'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      final channel = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('Wybierz kanał · ${guild['name']}'),
          children: [
            for (final item in channels)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, item),
                child: Text('#${item['name']}'),
              ),
            if (channels.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Bot nie widzi kanałów tekstowych na tym serwerze.',
                ),
              ),
          ],
        ),
      );
      if (channel == null || !mounted) return;
      await widget.api.request(
        '/notifications/discord/channel',
        method: 'PUT',
        data: {'guildId': guild['id'], 'channelId': channel['id']},
      );
      if (mounted) {
        setState(
          () => _notice = 'Zapisano kanał. Użyj „Wyślij test”, aby potwierdzić uprawnienia bota.',
        );
        await _loadNotificationSettings();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<void> _disconnectDiscord() async {
    await _disconnectNotification(
      '/notifications/discord',
      'Rozłączono Discord.',
    );
  }

  Future<void> _connectTelegram({bool group = false}) async {
    setState(() {
      _notificationBusy = true;
      _error = null;
      _notice = null;
    });
    try {
      final response = await widget.api.request(
        '/notifications/telegram/connect',
        method: 'POST',
        data: {},
      );
      if (!mounted) return;
      final link = group ? response['groupUrl'] : response['privateUrl'];
      if (link is! String ||
          !await launchUrl(
            Uri.parse(link),
            mode: LaunchMode.externalApplication,
            webOnlyWindowName: '_self',
          )) {
        throw const ApiException(
          'TELEGRAM_LINK_UNAVAILABLE',
          'Nie udało się otworzyć centralnego bota Telegram.',
        );
      }
      if (mounted) {
        setState(() {
          _pendingNotification = 'telegram';
          _notice =
              'Zaloguj się w Telegramie, jeśli to konieczne, i kliknij '
              'Start w bocie. Czekamy na potwierdzenie — samo logowanie '
              'nie włącza powiadomień.';
        });
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<void> _disconnectTelegram() async {
    await _disconnectNotification(
      '/notifications/telegram',
      'Rozłączono Telegram.',
    );
  }

  Future<void> _disconnectNotification(String path, String message) async {
    setState(() {
      _notificationBusy = true;
      _error = null;
    });
    try {
      await widget.api.request(path, method: 'DELETE');
      if (mounted) {
        setState(() {
          _notice = message;
          _pendingNotification = null;
        });
        await _loadNotificationSettings();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<String?> _promptValue({
    required String title,
    required String label,
    TextInputType keyboardType = TextInputType.text,
  }) async {
    var value = '';
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          onChanged: (text) => value = text,
          autofocus: true,
          keyboardType: keyboardType,
          decoration: InputDecoration(labelText: label),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, value.trim()),
            child: const Text('Dalej'),
          ),
        ],
      ),
    );
  }

  Future<void> _verifyEmailCode() async {
    final code = await _promptValue(
      title: 'Weryfikacja adresu e-mail',
      label: 'Kod z wiadomości',
      keyboardType: TextInputType.number,
    );
    if (code == null || code.isEmpty || !mounted) return;
    try {
      await widget.api.request(
        '/notifications/email/verify',
        method: 'POST',
        data: {'code': code},
      );
      if (mounted) {
        setState(() => _notice = 'Adres e-mail zweryfikowano i włączono.');
        await _loadNotificationSettings();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _enableEmail() async {
    setState(() {
      _notificationBusy = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/notifications/email/enable',
        method: 'POST',
        data: {},
      );
      if (response['status'] == 'REQUIRES_PERMISSION') {
        if (mounted) setState(() => _notice = response['message']?.toString());
        await _verifyEmailCode();
      } else {
        if (mounted) {
          setState(() => _notice = 'Powiadomienia e-mail są włączone.');
        }
      }
      if (mounted) await _loadNotificationSettings();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<void> _test(Map<String, dynamic> integration) async {
    final id = integration['id'] as String;
    String? accountId;
    if (id == 'github' || id == 'actions' || id == 'agents') {
      accountId = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Wybierz konto do sprawdzenia'),
          children: [
            for (final account in widget.accounts.where(
              (account) => account.active,
            ))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, account.id),
                child: Text('@${account.login}'),
              ),
            if (!widget.accounts.any((account) => account.active))
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Najpierw połącz konto GitHub.'),
              ),
          ],
        ),
      );
      if (accountId == null || !mounted) return;
    }
    setState(() {
      _testing = id;
      _notice = null;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/settings/integrations/$id/test',
        method: 'POST',
        data: {'accountId': ?accountId},
      );
      if (response['message'] is! String) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Brak wyniku sprawdzenia.',
        );
      }
      if (mounted) setState(() => _notice = response['message'] as String);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _testing = null);
    }
  }

  Future<void> _saveNotificationConfig(Map<String, dynamic> integration) async {
    final id = integration['id'] as String;
    final values = {
      for (final entry in _configControllers.entries)
        entry.key: entry.value.text.trim(),
    };
    final Map<String, dynamic> configuration;
    switch (id) {
      case 'slack':
      case 'discord':
        configuration = {'webhookUrl': values['webhookUrl']};
        break;
      case 'telegram':
        configuration = {
          'botToken': values['botToken'],
          'chatId': values['chatId'],
        };
        break;
      case 'smtp':
        final port = int.tryParse(values['port'] ?? '');
        if (port != 465 && port != 587) {
          setState(() => _error = 'Port SMTP musi mieć wartość 465 lub 587.');
          return;
        }
        configuration = {
          'host': values['host'],
          'port': port,
          'username': values['username'],
          'password': values['password'],
          'from': values['from'],
          'to': values['to'],
        };
        break;
      case 'webhooks':
        configuration = {
          'url': values['url'],
          if ((values['signingSecret'] ?? '').isNotEmpty)
            'signingSecret': values['signingSecret'],
        };
        break;
      default:
        return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.api.request(
        '/workspace/settings/integrations/$id/config',
        method: 'PUT',
        data: {
          'label': _labelController.text.trim().isEmpty
              ? integration['name']
              : _labelController.text.trim(),
          'configuration': configuration,
        },
      );
      if (mounted) {
        for (final controller in _configControllers.values) {
          controller.clear();
        }
        setState(
          () => _notice =
              'Zapisano szyfrowaną konfigurację ${integration['name']}.',
        );
        await _load();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _enableRunnerTool(Map<String, dynamic> integration) async {
    final id = integration['id'] as String;
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.api.request(
        '/workspace/settings/integrations/$id/config',
        method: 'PUT',
        data: {
          'label': integration['name'],
          'configuration': {'enabled': true},
        },
      );
      if (mounted) {
        setState(() => _notice = 'Włączono adapter ${integration['name']}.');
        await _load();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  TextEditingController _fieldController(String id) =>
      _configControllers.putIfAbsent(id, () => TextEditingController());

  Future<void> _saveServiceAdapterConfig(
    Map<String, dynamic> integration,
  ) async {
    final fields = (integration['configurationFields'] as List? ?? const [])
        .whereType<Map>()
        .map((field) => Map<String, dynamic>.from(field))
        .toList();
    final Map<String, dynamic> configuration = {};
    for (final field in fields) {
      final id = field['id']?.toString();
      if (id == null || id.isEmpty) continue;
      if (field['type'] == 'boolean') {
        configuration[id] = true;
        continue;
      }
      final value = _fieldController(id).text.trim();
      if (value.isEmpty && field['required'] != false) {
        setState(() => _error = 'Uzupełnij pole: ${field['label'] ?? id}.');
        return;
      }
      if (value.isEmpty) continue;
      if (field['type'] == 'integer') {
        final parsed = int.tryParse(value);
        if (parsed == null) {
          setState(
            () => _error =
                'Pole ${field['label'] ?? id} musi być liczbą całkowitą.',
          );
          return;
        }
        configuration[id] = parsed;
      } else {
        configuration[id] = value;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.api.request(
        '/workspace/settings/integrations/${integration['id']}/config',
        method: 'PUT',
        data: {
          'label': _labelController.text.trim().isEmpty
              ? integration['name']
              : _labelController.text.trim(),
          'configuration': configuration,
        },
      );
      if (mounted) {
        for (final field in fields) {
          final id = field['id']?.toString();
          if (id != null && field['secret'] == true) {
            _fieldController(id).clear();
          }
        }
        setState(
          () => _notice =
              'Zapisano szyfrowaną konfigurację ${integration['name']}.',
        );
        await _load();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _serviceAdapterConfigForm(Map<String, dynamic> integration) {
    final fields = (integration['configurationFields'] as List? ?? const [])
        .whereType<Map>()
        .map((field) => Map<String, dynamic>.from(field));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _labelController,
          decoration: const InputDecoration(labelText: 'Nazwa konfiguracji'),
        ),
        for (final field in fields)
          if (field['type'] == 'boolean')
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.lock_outline),
              title: Text(field['label']?.toString() ?? field['id'].toString()),
              subtitle: Text(
                field['description']?.toString() ?? 'Wymagane przez dostawcę.',
              ),
            )
          else
            TextField(
              controller: _fieldController(field['id'].toString()),
              obscureText: field['secret'] == true,
              keyboardType: field['type'] == 'integer'
                  ? TextInputType.number
                  : field['type'] == 'url'
                  ? TextInputType.url
                  : field['type'] == 'email'
                  ? TextInputType.emailAddress
                  : TextInputType.text,
              decoration: InputDecoration(
                labelText: field['label']?.toString() ?? field['id'].toString(),
                helperText:
                    integration['configured'] == true && field['secret'] == true
                    ? 'Zapisany sekret jest ukryty; wpisanie nowej wartości go zastąpi.'
                    : field['description']?.toString(),
              ),
            ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: _saving
                  ? null
                  : () => _saveServiceAdapterConfig(integration),
              child: Text(
                integration['configured'] == true
                    ? 'Zapisz zmiany'
                    : 'Zapisz konfigurację',
              ),
            ),
            if (integration['configured'] == true)
              OutlinedButton(
                onPressed: _saving
                    ? null
                    : () => _removeNotificationConfig(
                        integration['id'].toString(),
                      ),
                child: const Text('Usuń konfigurację'),
              ),
          ],
        ),
        if (integration['configured'] == true)
          OutlinedButton.icon(
            onPressed: _testing == null ? () => _test(integration) : null,
            icon: const Icon(Icons.science_outlined),
            label: Text(
              _testing == integration['id']
                  ? 'Sprawdzanie…'
                  : 'Testuj połączenie',
            ),
          ),
        if (integration['configured'] == true &&
            integration['botAccessAvailable'] == true) ...[
          const SizedBox(height: 8),
          Text(
            'Dostęp dla botów',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const Text(
            'Boty mogą używać tylko ograniczonych operacji tego adaptera. Sekrety pozostają po stronie runnera.',
          ),
          for (final bot in _bots)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(bot['name']?.toString() ?? 'Bot'),
              value: (integration['assignedBots'] as List? ?? const [])
                  .whereType<Map>()
                  .any((entry) => entry['id'] == bot['id']),
              onChanged: _saving
                  ? null
                  : (value) => _assignBotIntegration(
                      bot['id'].toString(),
                      integration['id'].toString(),
                      value == true,
                    ),
            ),
        ] else if (integration['configured'] == true) ...[
          const SizedBox(height: 8),
          const Text(
            'Połączenie działa, ale izolowany wykonawca nie zgłosił jeszcze obsługi tego adaptera. Przypisanie botowi będzie dostępne po jego wdrożeniu.',
          ),
        ],
      ],
    );
  }

  Future<void> _removeNotificationConfig(String id) async {
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.api.request(
        '/workspace/settings/integrations/$id/config',
        method: 'DELETE',
      );
      if (mounted) {
        setState(
          () => _notice = 'Usunięto konfigurację i przypisania adaptera.',
        );
        await _load();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _assignBotIntegration(
    String botId,
    String integrationId,
    bool assigned,
  ) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.request(
        '/bots/$botId/integrations/$integrationId',
        method: assigned ? 'PUT' : 'DELETE',
      );
      await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _retryDelivery(String deliveryId) async {
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/settings/integrations/deliveries/$deliveryId/retry',
        method: 'POST',
      );
      final delivery = response['delivery'];
      if (delivery is! Map || delivery['status'] != 'DELIVERED') {
        throw const ApiException(
          'INTEGRATION_TEST_FAILED',
          'Ponowna wysyłka nie powiodła się. Sprawdź konfigurację kanału.',
        );
      }
      if (mounted) {
        setState(() => _notice = 'Powiadomienie zostało ponownie wysłane.');
        await _load();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  bool _isNotificationChannel(String id) =>
      const {'slack', 'discord', 'telegram', 'smtp', 'webhooks'}.contains(id);

  Widget _notificationConfigForm(Map<String, dynamic> integration) {
    final id = integration['id'] as String;
    final fields = switch (id) {
      'slack' || 'discord' => [('webhookUrl', 'Adres webhooka HTTPS', false)],
      'telegram' => [
        ('botToken', 'Token bota', true),
        ('chatId', 'Chat ID', false),
      ],
      'smtp' => [
        ('host', 'Host SMTP', false),
        ('port', 'Port TLS (465 lub 587)', false),
        ('username', 'Użytkownik', false),
        ('password', 'Hasło SMTP', true),
        ('from', 'Adres nadawcy', false),
        ('to', 'Adres odbiorcy', false),
      ],
      'webhooks' => [
        ('url', 'Adres docelowy HTTPS', false),
        ('signingSecret', 'Sekret podpisu HMAC (opcjonalny)', true),
      ],
      _ => const <(String, String, bool)>[],
    };
    final configured = integration['configured'] == true;
    final assignedBots = (integration['assignedBots'] as List? ?? const [])
        .whereType<Map>()
        .map((bot) => bot['id']?.toString())
        .whereType<String>()
        .toSet();
    final lastDelivery = integration['lastDelivery'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _labelController,
          decoration: const InputDecoration(labelText: 'Nazwa konfiguracji'),
        ),
        for (final (key, label, secret) in fields)
          TextField(
            controller: _configControllers[key],
            obscureText: secret,
            decoration: InputDecoration(
              labelText: label,
              helperText: configured && secret
                  ? 'Wpisanie nowej wartości zastąpi zapisany sekret.'
                  : null,
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _saving
                  ? null
                  : () => _saveNotificationConfig(integration),
              icon: const Icon(Icons.save_outlined),
              label: Text(configured ? 'Zapisz zmiany' : 'Zapisz konfigurację'),
            ),
            if (configured)
              OutlinedButton(
                onPressed: _saving ? null : () => _removeNotificationConfig(id),
                child: const Text('Usuń konfigurację'),
              ),
            if (configured)
              OutlinedButton.icon(
                onPressed: _testing == null ? () => _test(integration) : null,
                icon: const Icon(Icons.send_outlined),
                label: Text(
                  _testing == id ? 'Wysyłanie testu…' : 'Wyślij test',
                ),
              ),
          ],
        ),
        if (lastDelivery is Map) ...[
          const SizedBox(height: 10),
          Text(
            'Ostatnia dostawa: ${lastDelivery['status'] == 'DELIVERED' ? 'wysłana' : 'nieudana'}'
            '${lastDelivery['errorMessage'] == null ? '' : ' · ${lastDelivery['errorMessage']}'}',
          ),
          if (lastDelivery['status'] == 'FAILED')
            TextButton(
              onPressed: _saving
                  ? null
                  : () => _retryDelivery(lastDelivery['id'].toString()),
              child: const Text('Ponów wysyłkę'),
            ),
        ],
        if (configured) ...[
          const SizedBox(height: 16),
          Text(
            'Kanały powiadomień przypisane do botów',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const Text(
            'Powiadomienia o starcie i zakończeniu zadania oraz gotowym etapie '
            'trafią tylko do zaznaczonych kanałów. '
            'To nie udostępnia botowi narzędzi ani sekretów adaptera.',
          ),
          for (final bot in _bots)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(bot['name']?.toString() ?? 'Bot'),
              value: assignedBots.contains(bot['id']?.toString()),
              onChanged: _saving
                  ? null
                  : (value) => _assignBotIntegration(
                      bot['id'].toString(),
                      id,
                      value == true,
                    ),
            ),
        ],
      ],
    );
  }

  Widget _notificationField(Map<String, dynamic> integration, String title) =>
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              _notificationConfigForm(integration),
            ],
          ),
        ),
      );

  Map<String, dynamic> _notificationChannel(String id) {
    final channels = (_notificationData?['channels'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item));
    return channels.where((item) => item['id'] == id).firstOrNull ??
        <String, dynamic>{};
  }

  String _notificationStatus(String status) => switch (status) {
    'ENABLED' => 'Włączono',
    'DISABLED' => 'Wyłączono',
    'REQUIRES_PERMISSION' => 'Wymaga uprawnień',
    'ERROR' => 'Błąd',
    _ => 'Nie skonfigurowano',
  };

  Widget _notificationCard({
    required String id,
    required IconData icon,
    required String title,
    required String status,
    required String detail,
    required String instructions,
    Widget? preference,
    List<Widget> quickActions = const [],
    required List<Widget> actions,
  }) {
    final selected = _selectedNotification == id;
    void select() =>
        setState(() => _selectedNotification = selected ? null : id);
    final channel = _notificationChannel(id);
    final lastDelivery = channel['lastDelivery'];
    final deliveryStatus = lastDelivery is Map
        ? switch (lastDelivery['status']) {
            'ACCEPTED' => 'Przyjęta przez usługę',
            'FAILED' => 'Nieudana',
            'RETRY' => 'Oczekuje na ponowienie',
            _ => 'Oczekuje na wysłanie',
          }
        : null;
    return Card(
      key: ValueKey('notification-card-$id'),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? Colors.indigo : Colors.grey.shade300,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: select,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(icon, color: Colors.blue),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  Chip(
                    label: Text(_notificationStatus(status)),
                    visualDensity: VisualDensity.compact,
                  ),
                  Icon(selected ? Icons.expand_less : Icons.expand_more),
                ],
              ),
              const SizedBox(height: 8),
              Text(detail),
              if (quickActions.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: quickActions),
              ],
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: select,
                  icon: const Icon(Icons.tune_outlined),
                  label: Text(selected ? 'Zwiń konfigurację' : 'Konfiguruj'),
                ),
              ),
              if (selected) ...[
                const Divider(),
                Text(
                  'Konfiguracja · $title',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(instructions),
                if (channel['configured'] != true) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Aktywacja i test będą dostępne po skonfigurowaniu tego kanału '
                    'przez administratora na serwerze. Nie wpisuj tutaj tokenów ani haseł.',
                  ),
                ],
                if (preference != null) ...[
                  const SizedBox(height: 8),
                  preference,
                ],
                if (actions.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, children: actions),
                ],
                if (lastDelivery is Map) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Ostatnia dostawa: $deliveryStatus'
                    '${lastDelivery['errorMessage'] == null ? '' : ' · ${lastDelivery['errorMessage']}'}',
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _notificationGrid(List<Widget> cards) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth >= 550
          ? (constraints.maxWidth - 12) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          for (final card in cards) SizedBox(width: width, child: card),
        ],
      );
    },
  );

  bool _channelPreferenceEnabled(String channel) {
    final preferences = _notificationData?['channelPreferences'];
    return preferences is! Map || preferences[channel] != false;
  }

  List<Widget> _pushActions(
    bool localPush,
    bool supported,
    String? permission,
  ) {
    final configured =
        _notificationChannel('browserPush')['configured'] == true;
    final enabled = localPush && _channelPreferenceEnabled('browserPush');
    return [
      FilledButton.icon(
        onPressed: _notificationBusy || !configured || !supported
            ? null
            : enabled
            ? _disableBrowserPush
            : _enableBrowserPush,
        icon: Icon(
          enabled
              ? Icons.notifications_off_outlined
              : Icons.notifications_active_outlined,
        ),
        label: Text(enabled ? 'Wyłącz' : 'Włącz'),
      ),
      if (permission == 'default' && supported && configured)
        const Text('Po kliknięciu „Włącz” przeglądarka poprosi o zgodę.'),
      if (localPush)
        OutlinedButton.icon(
          onPressed:
              _notificationBusy ||
                  _testing != null ||
                  !configured ||
                  !enabled ||
                  permission != 'granted' ||
                  _notificationData?['enabled'] == false
              ? null
              : () => _testNotificationChannel('browserPush'),
          icon: const Icon(Icons.send_outlined),
          label: Text(_testing == 'browserPush' ? 'Wysyłanie…' : 'Wyślij test'),
        ),
    ];
  }

  List<Widget> _messagingActions(String channel, bool connected) {
    final configured = _notificationChannel(channel)['configured'] == true;
    final enabled = _channelPreferenceEnabled(channel);
    final pending = _pendingNotification == channel;
    return [
      FilledButton.icon(
        onPressed: _notificationBusy || !configured
            ? null
            : connected
            ? () => _setNotificationPreferences(channels: {channel: !enabled})
            : channel == 'discord'
            ? _connectDiscord
            : () => _connectTelegram(),
        icon: Icon(
          connected && enabled
              ? Icons.notifications_off_outlined
              : Icons.notifications_active_outlined,
        ),
        label: Text(
          connected && enabled
              ? 'Wyłącz'
              : pending
              ? 'Ponów połączenie'
              : 'Włącz',
        ),
      ),
      if (pending && !connected)
        const Text('Oczekiwanie na potwierdzenie połączenia…'),
      if (connected)
        OutlinedButton.icon(
          onPressed:
              _notificationBusy ||
                  _testing != null ||
                  !configured ||
                  !enabled ||
                  _notificationData?['enabled'] == false
              ? null
              : () => _testNotificationChannel(channel),
          icon: const Icon(Icons.send_outlined),
          label: Text(_testing == channel ? 'Wysyłanie…' : 'Wyślij test'),
        ),
    ];
  }

  Widget _notificationPreferenceSwitch(String channel, String title) {
    final preferences = _notificationData?['channelPreferences'];
    final value = preferences is Map && preferences[channel] is bool
        ? preferences[channel] as bool
        : true;
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      value: value,
      onChanged: _notificationBusy
          ? null
          : (enabled) => channel == 'browserPush' && enabled
                ? _enableBrowserPush()
                : _setNotificationPreferences(channels: {channel: enabled}),
    );
  }

  Widget _notificationCategorySwitch(String category, String label) {
    final categories = _notificationData?['categories'];
    final enabled = categories is Map && categories[category] is bool
        ? categories[category] as bool
        : true;
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      value: enabled,
      onChanged: _notificationBusy
          ? null
          : (value) =>
                _setNotificationPreferences(categories: {category: value}),
    );
  }

  Widget _notificationsTab() {
    final data = _notificationData;
    if (data == null) {
      return const Padding(
        padding: EdgeInsets.all(18),
        child: LinearProgressIndicator(),
      );
    }
    final browser = _notificationChannel('browserPush');
    final discord = _notificationChannel('discord');
    final telegram = _notificationChannel('telegram');
    final email = _notificationChannel('email');
    final browserState = _browserState ?? const <String, dynamic>{};
    final subscriptions = data['subscriptions'] as List? ?? const [];
    final localPush = browserState['hasSubscription'] == true;
    final pushSupported = browserState['supported'] == true;
    final permission = browserState['permission']?.toString();
    final pushDetail = !pushSupported
        ? browserState['reason']?.toString() ??
              'Ta przeglądarka nie obsługuje Web Push.'
        : permission == 'denied'
        ? 'Zgoda jest zablokowana w ustawieniach przeglądarki. Zmień ją w ustawieniach witryny.'
        : '${subscriptions.length} urządzeń ma zapisaną subskrypcję. ${browser['detail'] ?? ''}';
    final discordConnected = data['discordUserId'] is String;
    final telegramConnected = data['telegramChatType'] is String;
    final emailVerified = data['emailVerified'] == true;
    final pwaInstalled = browserState['installedPwa'] == true;
    final masterEnabled = data['enabled'] != false;
    final localPushStatus = browser['configured'] != true
        ? 'NOT_CONFIGURED'
        : permission == 'denied' || permission == 'default'
        ? 'REQUIRES_PERMISSION'
        : localPush && masterEnabled && _channelPreferenceEnabled('browserPush')
        ? browser['status'] == 'ERROR'
              ? 'ERROR'
              : 'ENABLED'
        : 'DISABLED';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Wszystkie powiadomienia'),
          subtitle: const Text('Główny przełącznik dla wszystkich kanałów.'),
          value: masterEnabled,
          onChanged: _notificationBusy
              ? null
              : (enabled) => _setNotificationPreferences(enabled: enabled),
        ),
        if (!masterEnabled)
          const Text(
            'Wysyłka jest wstrzymana dla wszystkich kanałów. '
            'Włącz „Wszystkie powiadomienia”, aby otrzymywać wiadomości.',
          ),
        _notificationGrid([
          _notificationCard(
            id: 'browserPush',
            icon: Icons.notifications_active_outlined,
            title: 'Powiadomienia przeglądarkowe',
            instructions:
                'Włącz powiadomienia i zaakceptuj zgodę przeglądarki. '
                'Po zablokowaniu zgody użyj „Jak odblokować”. '
                'Subskrypcja dotyczy tego urządzenia; po aktywacji możesz wysłać test.',
            status: localPushStatus,
            detail: pushDetail,
            preference: browser['configured'] == true && pushSupported
                ? _notificationPreferenceSwitch(
                    'browserPush',
                    'Wysyłaj Web Push na połączone urządzenia',
                  )
                : null,
            quickActions: _pushActions(localPush, pushSupported, permission),
            actions: [
              if (permission == 'denied')
                OutlinedButton.icon(
                  onPressed: _notificationBusy
                      ? null
                      : _showBrowserPermissionHelp,
                  icon: const Icon(Icons.settings_outlined),
                  label: const Text('Jak odblokować'),
                ),
              if (localPush)
                OutlinedButton.icon(
                  onPressed: _notificationBusy ? null : _disableBrowserPush,
                  icon: const Icon(Icons.notifications_off_outlined),
                  label: const Text('Usuń subskrypcję'),
                ),
            ],
          ),
          _notificationCard(
            id: 'pwa',
            icon: Icons.install_mobile_outlined,
            title: 'Powiadomienia aplikacji (PWA)',
            instructions:
                'Zainstaluj aplikację i uruchom ją z jej ikony. '
                'Kliknij „Włącz” i zaakceptuj zgodę przeglądarki. '
                'Ten kafelek i „Powiadomienia przeglądarkowe” '
                'korzystają z tej samej subskrypcji.',
            status: localPushStatus,
            detail: pwaInstalled
                ? 'Ta instalacja korzysta z tej samej subskrypcji Web Push co przeglądarka — nie wysyłamy duplikatów.'
                : browserState['isAppleMobile'] == true
                ? 'Na iOS/iPadOS dodaj aplikację do ekranu początkowego i uruchom ją z ikony, aby włączyć Web Push.'
                : 'Instalacja PWA i przeglądarka współdzielą jeden kanał Web Push.',
            quickActions: _pushActions(localPush, pushSupported, permission),
            actions: [
              if (!pwaInstalled && browser['configured'] == true)
                OutlinedButton.icon(
                  onPressed: _notificationBusy ? null : _installPwa,
                  icon: const Icon(Icons.install_mobile_outlined),
                  label: const Text('Zainstaluj aplikację'),
                ),
            ],
          ),
          _notificationCard(
            id: 'discord',
            icon: Icons.chat_bubble_outline,
            title: 'Discord',
            instructions:
                'Kliknij „Włącz” i zaloguj się na oficjalnej stronie Discord. '
                'Zatwierdź autoryzację. Nick zostanie pobrany automatycznie. '
                'Domyślnie bot wysyła wiadomości prywatne (DM). '
                'Ustawienia prywatności Discord muszą pozwalać na wiadomości od bota. '
                'Aby odbierać je na serwerze, użyj „Wybierz kanał”, '
                'dodaj centralnego bota i wybierz kanał tekstowy. '
                'Na koniec wyślij test. Sam nick lub link zaproszenia nie łączy konta.',
            status: discord['status']?.toString() ?? 'NOT_CONFIGURED',
            detail: discord['detail']?.toString() ?? '',
            quickActions: _messagingActions('discord', discordConnected),
            preference: discordConnected
                ? _notificationPreferenceSwitch(
                    'discord',
                    'Wysyłaj powiadomienia na Discord',
                  )
                : null,
            actions: [
              if (discordConnected && discord['configured'] == true) ...[
                OutlinedButton.icon(
                  onPressed: _notificationBusy
                      ? null
                      : _configureDiscordChannel,
                  icon: const Icon(Icons.tune_outlined),
                  label: const Text('Wybierz kanał'),
                ),
                TextButton(
                  onPressed: _notificationBusy ? null : _disconnectDiscord,
                  child: const Text('Rozłącz'),
                ),
              ],
            ],
          ),
          _notificationCard(
            id: 'telegram',
            icon: Icons.send_outlined,
            title: 'Telegram',
            instructions:
                'Kliknij „Włącz”, zaloguj się w Telegramie, jeśli to konieczne, '
                'i kliknij Start w centralnym bocie. Samo logowanie nie wystarczy. '
                'Nick zostanie pobrany automatycznie po potwierdzeniu połączenia. '
                'Połączenie grupy wymaga uprawnień administratora. '
                'Na koniec wyślij test.',
            status: telegram['status']?.toString() ?? 'NOT_CONFIGURED',
            detail: telegram['detail']?.toString() ?? '',
            quickActions: _messagingActions('telegram', telegramConnected),
            preference: telegramConnected
                ? _notificationPreferenceSwitch(
                    'telegram',
                    'Wysyłaj powiadomienia na Telegram',
                  )
                : null,
            actions: [
              if (telegram['configured'] == true)
                OutlinedButton(
                  onPressed: _notificationBusy
                      ? null
                      : () => _connectTelegram(group: true),
                  child: const Text(
                    'Połącz grupę zamiast wiadomości prywatnych',
                  ),
                ),
              if (telegramConnected && telegram['configured'] == true) ...[
                TextButton(
                  onPressed: _notificationBusy ? null : _disconnectTelegram,
                  child: const Text('Rozłącz'),
                ),
              ],
            ],
          ),
          _notificationCard(
            id: 'email',
            icon: Icons.email_outlined,
            title: 'E-mail',
            instructions:
                'Powiadomienia trafiają na adres przypisany do Twojego konta. '
                'Włącz kanał i wpisz kod otrzymany e-mailem. '
                'Po zmianie adresu konta trzeba ponownie go zweryfikować. '
                'Po weryfikacji możesz włączać i wyłączać wysyłkę oraz wysłać test.',
            status: email['status']?.toString() ?? 'NOT_CONFIGURED',
            detail: [
              email['detail']?.toString() ?? '',
              if (data['emailAddress'] is String)
                data['emailAddress'].toString(),
            ].where((part) => part.isNotEmpty).join(' · '),
            quickActions: [
              FilledButton.icon(
                onPressed:
                    _notificationBusy ||
                        email['configured'] != true ||
                        data['emailAddress'] is! String
                    ? null
                    : emailVerified
                    ? () => _setNotificationPreferences(
                        channels: {
                          'email': !_channelPreferenceEnabled('email'),
                        },
                      )
                    : _enableEmail,
                icon: Icon(
                  emailVerified && _channelPreferenceEnabled('email')
                      ? Icons.notifications_off_outlined
                      : Icons.notifications_active_outlined,
                ),
                label: Text(
                  emailVerified && _channelPreferenceEnabled('email')
                      ? 'Wyłącz'
                      : 'Włącz',
                ),
              ),
              if (emailVerified)
                OutlinedButton.icon(
                  onPressed:
                      _notificationBusy ||
                          _testing != null ||
                          email['configured'] != true ||
                          !_channelPreferenceEnabled('email') ||
                          !masterEnabled
                      ? null
                      : () => _testNotificationChannel('email'),
                  icon: const Icon(Icons.send_outlined),
                  label: Text(
                    _testing == 'email' ? 'Wysyłanie…' : 'Wyślij test',
                  ),
                ),
            ],
            actions: [
              if (email['configured'] == true &&
                  !emailVerified &&
                  data['emailAddress'] is! String)
                FilledButton.icon(
                  onPressed: () => context.go('/profile'),
                  icon: const Icon(Icons.mail_outline),
                  label: const Text('Dodaj e-mail do konta'),
                ),
            ],
            preference: emailVerified
                ? _notificationPreferenceSwitch(
                    'email',
                    'Wysyłaj powiadomienia na adres konta',
                  )
                : null,
          ),
        ]),
        const SizedBox(height: 12),
        Text(
          'Kategorie powiadomień',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        _notificationCategorySwitch('critical', 'Krytyczne'),
        _notificationCategorySwitch('warnings', 'Ostrzeżenia'),
        _notificationCategorySwitch('information', 'Informacje'),
        _notificationCategorySwitch('reports', 'Raporty'),
      ],
    );
  }

  Widget _githubAccountsTab() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: const LinearGradient(
            colors: [Color(0xff111827), Color(0xff263b66)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Icon(
                Icons.code_rounded,
                color: Colors.white,
                size: 32,
              ),
            ),
            const SizedBox(width: 16),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Twoje konta GitHub',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 5),
                  Text(
                    'Bezpieczne połączenie OAuth. '
                    'Tokeny pozostają zaszyfrowane na serwerze.',
                    style: TextStyle(height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          onPressed: _connectingAccount ? null : _connectGitHubAccount,
          icon: _connectingAccount
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.add_rounded),
          label: Text(_connectingAccount ? 'Łączenie…' : 'Dodaj konto GitHub'),
        ),
      ),
      const SizedBox(height: 12),
      if (widget.accounts.isEmpty)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                Icon(
                  Icons.account_circle_outlined,
                  size: 34,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 14),
                const Expanded(
                  child: Text(
                    'Nie ma jeszcze połączonego konta. Dodaj konto, aby '
                    'wybierać repozytoria projektów dla botów Copilot SDK.',
                    style: TextStyle(height: 1.45),
                  ),
                ),
              ],
            ),
          ),
        )
      else
        for (final account in widget.accounts)
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 8,
              ),
              leading: CircleAvatar(
                radius: 24,
                backgroundColor: account.active
                    ? Colors.green.withValues(alpha: .12)
                    : Colors.orange.withValues(alpha: .12),
                child: Icon(
                  Icons.code_rounded,
                  color: account.active ? Colors.green : Colors.orange,
                ),
              ),
              title: Text(
                '@${account.login}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(
                  account.active
                      ? 'Aktywne · ${account.scopes.join(', ')}'
                      : 'Wymaga ponownej autoryzacji',
                ),
              ),
              trailing: Icon(
                account.active
                    ? Icons.check_circle_rounded
                    : Icons.warning_amber_rounded,
                color: account.active ? Colors.green : Colors.orange,
              ),
            ),
          ),
      const SizedBox(height: 8),
      const Text(
        'Autoryzacja odbywa się na stronie GitHub. '
        'Aplikacja nie prosi o hasło ani kod 2FA.',
        style: TextStyle(fontSize: 12, height: 1.4),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final callbackCancelled =
        GoRouter.maybeOf(context)
            ?.routeInformationProvider
            .value
            .uri
            .queryParameters['notification'] ==
        'discord_cancelled';
    final error =
        _error ??
        (callbackCancelled
            ? 'Anulowano autoryzację Discord. Kliknij „Włącz”, aby spróbować ponownie.'
            : null);
    const visibleIntegrationIds = {'github', 'agents', 'openai', 'postgres'};
    final integrations = data == null
        ? <Map<String, dynamic>>[]
        : (data['integrations'] as List)
              .cast<Map<String, dynamic>>()
              .where((entry) => visibleIntegrationIds.contains(entry['id']))
              .toList();
    final selected = integrations
        .where((entry) => entry['id'] == _selected)
        .firstOrNull;
    return WorkspacePanel(
      title: 'Ustawienia i integracje',
      trailing: IconButton(
        tooltip: 'Odśwież ustawienia',
        onPressed: _load,
        icon: const Icon(Icons.refresh),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Osobne kontrolki dla każdej usługi, konta, narzędzia i polityki. Statusy pochodzą z backendu.',
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tab in [
                'Powiadomienia',
                'Integracje',
                'Konta GitHub',
                'Automatyzacje',
                'Bezpieczeństwo',
              ])
                ChoiceChip(
                  label: Text(tab),
                  selected: _tab == tab,
                  onSelected: (_) => setState(() => _tab = tab),
                ),
            ],
          ),
          const Divider(height: 32),
          if (error != null)
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (_notice != null)
            Padding(padding: const EdgeInsets.all(12), child: Text(_notice!)),
          if (data == null && error == null) const LinearProgressIndicator(),
          if (_tab == 'Powiadomienia') ...[
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Kanały powiadomień są przypisane do Twojego konta. Status odświeża się automatycznie.',
                  ),
                ),
                IconButton(
                  tooltip: 'Odśwież statusy',
                  onPressed: () async {
                    await _loadNotificationSettings();
                    await _refreshBrowserState();
                  },
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _notificationsTab(),
          ] else if (_tab == 'Konta GitHub') ...[
            _githubAccountsTab(),
          ] else if (_tab == 'Automatyzacje') ...[
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: const LinearGradient(
                  colors: [Color(0xff162b4d), Color(0xff24365f)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.auto_awesome_rounded,
                    size: 32,
                    color: Colors.lightBlueAccent,
                  ),
                  SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Automatyzacje z kontrolą',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Każda akcja zapisuje się na serwerze. '
                          'Akceptacja właściciela pozostaje wymagana.',
                          style: TextStyle(height: 1.4),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: SwitchListTile(
                secondary: const Icon(Icons.merge_type_rounded),
                title: const Text('Scalaj po mojej akceptacji'),
                subtitle: const Text(
                  'Po Twojej akceptacji etapu aplikacja scala PR tylko wtedy, '
                  'gdy CI jest zielone dla dokładnie tego commita. '
                  'Bez akceptacji nic się nie scala.',
                ),
                value: _automation['automaticMerge'] ?? true,
                onChanged: _saving || data == null
                    ? null
                    : (value) => _saveAutomation('automaticMerge', value),
              ),
            ),
            Card(
              child: SwitchListTile(
                secondary: const Icon(Icons.bookmark_added_outlined),
                title: const Text('Zapisuj checkpoint po scaleniu zadania'),
                subtitle: const Text(
                  'Po ukończeniu zadania zapisuje w historii projektu '
                  'checkpoint z commitem i etapem realizacji.',
                ),
                value: _automation['automaticCheckpoints'] ?? false,
                onChanged: _saving || data == null
                    ? null
                    : (value) => _saveAutomation('automaticCheckpoints', value),
              ),
            ),
          ] else if (_tab == 'Bezpieczeństwo') ...[
            for (final item in [
              (
                'Izolacja właścicieli',
                'Zapytania API sprawdzają właściciela danych.',
              ),
              ('Ochrona CSRF', 'Mutacje wymagają sesji i tokenu CSRF.'),
              (
                'Szyfrowanie sekretów',
                'Tokeny i pliki pozostają na backendzie. Nie są zwracane w raporcie ustawień.',
              ),
              (
                'Dowody review',
                'Istniejące bramki etapów wymagają zielonego CI i testu manualnego przypiętych do SHA.',
              ),
            ])
              ListTile(
                leading: const Icon(
                  Icons.verified_user_outlined,
                  color: Colors.green,
                ),
                title: Text(item.$1),
                subtitle: Text(item.$2),
              ),
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Dostęp narzędzi do botów'),
              subtitle: Text(
                'Nie jest jeszcze udostępniany. Narzędzia MCP i preview nie są aktywowane przełącznikiem UI.',
              ),
            ),
          ] else ...[
            Wrap(
              spacing: 12,
              children: [
                Chip(label: Text('Integracje: ${integrations.length}')),
                Chip(
                  label: Text(
                    'Skonfigurowane: ${integrations.where((entry) => entry['status'] == 'CONFIGURED' || entry['status'] == 'AVAILABLE').length}',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth >= 550
                    ? (constraints.maxWidth - 12) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    for (final entry in integrations)
                      SizedBox(
                        width: width,
                        child: Card(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: BorderSide(
                              color: _selected == entry['id']
                                  ? Colors.indigo
                                  : Colors.grey.shade300,
                            ),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => setState(() {
                              _selected = entry['id'] as String;
                              _notice = null;
                              _labelController.text =
                                  entry['connectionLabel']?.toString() ??
                                  entry['name']?.toString() ??
                                  '';
                            }),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        _icon(entry['category'] as String),
                                        color: Colors.blue,
                                      ),
                                      const Spacer(),
                                      const Icon(Icons.expand_more),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    entry['name'] as String,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    entry['description'] as String,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  const SizedBox(height: 10),
                                  Chip(
                                    label: Text(
                                      _status(entry['status'] as String),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            if (selected != null) ...[
              const Divider(height: 32),
              Text(
                selected['name'] as String,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 10),
              SelectableText(selected['configuration'] as String),
              const SizedBox(height: 12),
              if (_isNotificationChannel(selected['id'] as String))
                _notificationField(
                  selected,
                  selected['configured'] == true
                      ? 'Kanał skonfigurowany'
                      : 'Wymagana konfiguracja',
                )
              else if (_isRunnerTool(selected['id'] as String) &&
                  selected['supported'] == true)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (selected['configured'] != true)
                      FilledButton(
                        onPressed: _saving
                            ? null
                            : () => _enableRunnerTool(selected),
                        child: Text('Włącz ${selected['name']}'),
                      ),
                    if (selected['configured'] == true) ...[
                      OutlinedButton(
                        onPressed: _saving
                            ? null
                            : () => _removeNotificationConfig(
                                selected['id'] as String,
                              ),
                        child: const Text('Usuń konfigurację'),
                      ),
                      if (selected['status'] != 'AVAILABLE')
                        const Text(
                          'Adapter wymaga działającego izolowanego wykonawcy. Nie uruchamiamy narzędzi na serwerze API.',
                        ),
                      OutlinedButton.icon(
                        onPressed:
                            selected['status'] == 'AVAILABLE' &&
                                _testing == null
                            ? () => _test(selected)
                            : null,
                        icon: const Icon(Icons.science_outlined),
                        label: Text(
                          _testing == selected['id']
                              ? 'Sprawdzanie…'
                              : 'Sprawdź wykonawcę',
                        ),
                      ),
                      if (selected['botAccessAvailable'] == true) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Dostęp narzędzia dla botów',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Text(
                          'Przypisanie zezwala botowi używać wyłącznie funkcji tego adaptera w izolowanym wykonawcy.',
                        ),
                        for (final bot in _bots)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(bot['name']?.toString() ?? 'Bot'),
                            value:
                                (selected['assignedBots'] as List? ?? const [])
                                    .whereType<Map>()
                                    .any((entry) => entry['id'] == bot['id']),
                            onChanged: _saving
                                ? null
                                : (value) => _assignBotIntegration(
                                    bot['id'].toString(),
                                    selected['id'].toString(),
                                    value == true,
                                  ),
                          ),
                      ],
                    ],
                  ],
                )
              else if (selected['configurationFields'] is List &&
                  (selected['configurationFields'] as List).isNotEmpty)
                _serviceAdapterConfigForm(selected)
              else if (selected['supported'] == true)
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _testing == null
                          ? () => _test(selected)
                          : null,
                      icon: const Icon(Icons.science_outlined),
                      label: Text(
                        _testing == selected['id']
                            ? 'Sprawdzanie…'
                            : 'Sprawdź konfigurację',
                      ),
                    ),
                    if (selected['id'] == 'github' ||
                        selected['id'] == 'agents')
                      FilledButton(
                        onPressed: () => setState(() => _tab = 'Konta GitHub'),
                        child: const Text('Przejdź do kont GitHub'),
                      ),
                  ],
                )
              else
                const Text(
                  'Niedostępne — wymaga implementacji adaptera i kontroli uprawnień. Nie zapisujemy pozornych połączeń.',
                ),
            ],
          ],
        ],
      ),
    );
  }
}

String _status(String value) => switch (value) {
  'AVAILABLE' => 'Dostępne',
  'CONFIGURED' => 'Skonfigurowano',
  'METADATA_ONLY' => 'Tylko metadane',
  'NOT_CONFIGURED' => 'Nieskonfigurowane',
  'UNAVAILABLE' => 'Wykonawca niedostępny',
  _ => 'Adapter niedostępny',
};

bool _isRunnerTool(String id) => const {
  'docker',
  'python',
  'flutter',
  'blender',
  'freecad',
  'inkscape',
  'imagemagick',
  'ffmpeg',
  'playwright',
  'filesystem',
  'security',
}.contains(id);
IconData _icon(String category) => switch (category) {
  'AI i GitHub' => Icons.account_tree_outlined,
  'Bazy i storage' => Icons.storage_outlined,
  'Serwer i CLI' => Icons.terminal,
  'CAD i grafika' => Icons.view_in_ar_outlined,
  'MCP i Skills' => Icons.extension_outlined,
  'DevOps' => Icons.cloud_outlined,
  _ => Icons.notifications_outlined,
};
