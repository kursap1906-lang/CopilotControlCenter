import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/token_amount.dart';

class WorkspaceAccountPanel extends StatefulWidget {
  const WorkspaceAccountPanel({
    required this.api,
    required this.user,
    this.onOpenProfile,
    super.key,
  });

  final ApiClient api;
  final Map<String, dynamic> user;
  final VoidCallback? onOpenProfile;

  @override
  State<WorkspaceAccountPanel> createState() => _WorkspaceAccountPanelState();
}

class _WorkspaceAccountPanelState extends State<WorkspaceAccountPanel> {
  Map<String, dynamic>? _wallet;
  String? _error;
  String? _pendingKey;
  int? _pendingTopup;
  bool _busy = false;
  Timer? _timer;

  String get _displayName {
    final name = widget.user['displayName'];
    if (name is String && name.trim().isNotEmpty) return name.trim();
    final login = widget.user['identityLogin'];
    if (login is String && login.trim().isNotEmpty) return login.trim();
    final email = widget.user['email'];
    if (email is String && email.trim().isNotEmpty) return email.trim();
    return 'Twoje konto';
  }

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_busy) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final wallet = await widget.api.request('/workspace/tokens');
      if (wallet['balance'] is! num ||
          wallet['available'] is! num ||
          wallet['reserved'] is! num ||
          wallet['plans'] is! Map ||
          wallet['topups'] is! List ||
          wallet['entries'] is! List ||
          wallet['mode'] != 'TEST') {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie zwrócił prawidłowego portfela tokenów.',
        );
      }
      if (mounted) {
        setState(() {
          _wallet = wallet;
          _error = null;
        });
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  String _newKey() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<void> _submit({
    required BuildContext dialogContext,
    required StateSetter setDialogState,
    required void Function(String?) setDialogError,
    String? plan,
    int? topup,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    setDialogState(() => setDialogError(null));
    try {
      if (topup != null) {
        if (_pendingTopup != topup) {
          _pendingKey = _newKey();
          _pendingTopup = topup;
        }
        await widget.api.request(
          '/workspace/tokens/topups',
          method: 'POST',
          data: {'tokens': topup, 'requestKey': _pendingKey},
        );
        _pendingKey = null;
        _pendingTopup = null;
      } else {
        await widget.api.request(
          '/workspace/tokens/subscription',
          method: 'POST',
          data: {'plan': plan},
        );
      }
      await _load();
      if (mounted && dialogContext.mounted) {
        Navigator.of(dialogContext).pop();
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              topup == null
                  ? 'Subskrypcja została zmieniona.'
                  : 'Dodano $topup tokenów do konta.',
            ),
          ),
        );
      }
    } on Exception catch (error) {
      final message = error.toString();
      if (mounted) setState(() => _error = message);
      if (dialogContext.mounted) {
        setDialogState(() => setDialogError(message));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      if (dialogContext.mounted) setDialogState(() {});
    }
  }

  void _showTopups() {
    String? dialogError;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Dialog(
          insetPadding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .primaryContainer,
                        child: Icon(
                          Icons.add_card_rounded,
                          color: Theme.of(context)
                              .colorScheme
                              .onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Doładuj tokeny',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const Text(
                              'Tryb testowy · przyznanie od razu · bez płatności',
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  for (final amount
                      in (_wallet?['topups'] as List? ??
                          const [1000, 5000, 20000]))
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: const Icon(Icons.bolt_rounded),
                        title: Text(
                          '${formatTokenAmount(amount as num)} tokenów',
                        ),
                        subtitle: const Text('Jednorazowe doładowanie konta'),
                        trailing: FilledButton(
                          onPressed: _busy
                              ? null
                              : () => _submit(
                                  dialogContext: dialogContext,
                                  setDialogState: setDialogState,
                                  setDialogError: (value) =>
                                      dialogError = value,
                                  topup: amount as int,
                                ),
                          child: const Text('Dodaj'),
                        ),
                      ),
                    ),
                  if (_busy) const LinearProgressIndicator(),
                  if (dialogError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        dialogError!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _busy
                          ? null
                          : () => Navigator.pop(dialogContext),
                      child: const Text('Zamknij'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showSubscriptions() {
    String? dialogError;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Dialog(
          insetPadding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .secondaryContainer,
                        child: Icon(
                          Icons.workspace_premium_rounded,
                          color: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Subskrypcja tokenów',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const Text(
                              'Miesięczne tokeny testowe · bez płatności',
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  for (final plan
                      in (_wallet?['plans'] as Map? ??
                              const {
                                'starter': 1000,
                                'pro': 10000,
                                'business': 50000,
                              })
                          .entries)
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: const Icon(Icons.stars_rounded),
                        title: Text(plan.key.toString().toUpperCase()),
                        subtitle: Text(
                          '${formatTokenAmount(plan.value as num)} tokenów co miesiąc',
                        ),
                        trailing: _wallet?['plan'] == plan.key
                            ? const Chip(label: Text('Aktywna'))
                            : FilledButton(
                                onPressed: _busy
                                    ? null
                                    : () => _submit(
                                        dialogContext: dialogContext,
                                        setDialogState: setDialogState,
                                        setDialogError: (value) =>
                                            dialogError = value,
                                        plan: plan.key.toString(),
                                      ),
                                child: const Text('Wybierz'),
                              ),
                      ),
                    ),
                  if (_wallet?['plan'] != null)
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _submit(
                              dialogContext: dialogContext,
                              setDialogState: setDialogState,
                              setDialogError: (value) => dialogError = value,
                            ),
                      icon: const Icon(Icons.pause_circle_outline),
                      label: const Text('Anuluj subskrypcję'),
                    ),
                  if (_busy) const LinearProgressIndicator(),
                  if (dialogError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        dialogError!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _busy
                          ? null
                          : () => Navigator.pop(dialogContext),
                      child: const Text('Zamknij'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _avatar(BuildContext context) {
    final avatar = widget.user['avatarUrl'];
    if (avatar is String && avatar.startsWith('data:image/')) {
      final separator = avatar.indexOf(',');
      if (separator >= 0) {
        try {
          return ClipOval(
            child: Image.memory(
              base64Decode(avatar.substring(separator + 1)),
              width: 42,
              height: 42,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => _fallbackAvatar(),
            ),
          );
        } on FormatException {
          return _fallbackAvatar();
        }
      }
    }
    if (avatar is String && avatar.startsWith('https://')) {
      return ClipOval(
        child: Image.network(
          avatar,
          width: 42,
          height: 42,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => _fallbackAvatar(),
        ),
      );
    }
    final login = widget.user['identityLogin'];
    if (login is String && login.trim().isNotEmpty) {
      return ClipOval(
        child: Image.network(
          'https://github.com/${Uri.encodeComponent(login.trim())}.png',
          width: 42,
          height: 42,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => _fallbackAvatar(),
        ),
      );
    }
    return _fallbackAvatar();
  }

  Widget _fallbackAvatar() {
    return CircleAvatar(
      child: Text(_displayName.characters.first.toUpperCase()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wallet = _wallet;
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: widget.onOpenProfile,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        _avatar(context),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.edit_outlined, size: 16),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Odśwież saldo',
                visualDensity: VisualDensity.compact,
                onPressed: _busy ? null : _load,
                icon: const Icon(Icons.refresh, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (wallet == null && _error == null)
            const LinearProgressIndicator(minHeight: 2),
          if (_error != null)
            Text(
              _error!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: theme.colorScheme.error, fontSize: 11),
            ),
          if (wallet != null) ...[
            Text('Dostępne tokeny', style: theme.textTheme.labelMedium),
            Text(
              formatTokenAmount(wallet['available'] as num),
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              'Subskrypcja: ${wallet['plan']?.toString().toUpperCase() ?? 'brak'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 10),
          FilledButton.tonalIcon(
            onPressed: _busy ? null : _showTopups,
            icon: const Icon(Icons.add_circle_outline),
            label: const Text('Doładuj tokeny'),
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: _busy ? null : _showSubscriptions,
            icon: const Icon(Icons.workspace_premium_outlined),
            label: const Text('Zmień subskrypcję'),
          ),
          TextButton.icon(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => _TokenUsageDialog(api: widget.api),
            ),
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('Historia kosztów tokenów'),
          ),
        ],
      ),
    );
  }
}

class _TokenUsageDialog extends StatefulWidget {
  const _TokenUsageDialog({required this.api});

  final ApiClient api;

  @override
  State<_TokenUsageDialog> createState() => _TokenUsageDialogState();
}

class _TokenUsageDialogState extends State<_TokenUsageDialog> {
  final _operations = <Map<String, dynamic>>[];
  Map<String, dynamic>? _next;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final query = _next == null
          ? ''
          : '?${Uri(queryParameters: _next!.map((key, value) => MapEntry(key, value.toString()))).query}';
      final result = await widget.api.request('/workspace/tokens/usage$query');
      final operations = result['operations'];
      final next = result['next'];
      if (operations is! List ||
          operations.any(
            (item) =>
                item is! Map<String, dynamic> ||
                item['id'] is! String ||
                item['kind'] is! String ||
                item['status'] is! String ||
                item['createdAt'] is! String,
          ) ||
          (next != null && next is! Map<String, dynamic>)) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Nieprawidłowa historia kosztów tokenów.',
        );
      }
      if (!mounted) return;
      setState(() {
        _operations.addAll(operations.cast<Map<String, dynamic>>());
        _next = next as Map<String, dynamic>?;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _label(String kind) => switch (kind) {
    'TEAM_TASKS' => 'Road Mapa / zadania / chat projektu',
    'TEAM_COORDINATION' => 'Koordynacja zespołu',
    'PROJECT_BRIEF_SPECIFICATION' => 'Analiza ankiety / specyfikacja',
    'PROJECT_BRIEF' => 'Generowanie dokumentacji PDF',
    'WORKSPACE_CHAT' => 'Rozmowa z asystentem',
    'BOT_CREATION' => 'Utworzenie bota (opłata katalogowa)',
    'BOT_CONFIGURATION_UPDATE' =>
      'Zmiana konfiguracji bota (opłata katalogowa)',
    'REPOSITORY_CONTEXT' => 'Analiza repozytorium',
    'DIAGNOSTIC' => 'Diagnostyka AI',
    _ => kind,
  };

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Historia kosztów tokenów'),
    content: SizedBox(
      width: 720,
      height: 480,
      child: ListView(
        children: [
          const Text(
            'Tokeny aplikacji rozliczają koszt API '
            'lub opłatę katalogową. Wejście, wyjście i cache poniżej to '
            'osobno raportowane tokeny modelu. Nie pobieramy ponownie opłat historycznych.',
          ),
          for (final operation in _operations)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _label(operation['kind'] as String),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    if (operation['title'] is String)
                      Text(operation['title'] as String),
                    Text('${operation['createdAt']} · ${operation['status']}'),
                    if (operation['chargedTokens'] is num)
                      Text(
                        'Pobrano: ${formatTokenAmount(operation['chargedTokens'] as num)} tokenów',
                      )
                    else if (operation['providerCostTokens'] is num)
                      Text(
                        'Historyczny koszt API: ${formatTokenAmount(operation['providerCostTokens'] as num)} tokenów '
                        '(bez obciążenia portfela)',
                      )
                    else
                      const Text('Koszt jeszcze niepotwierdzony.'),
                    if ((operation['reservedTokens'] as num? ?? 0) > 0)
                      Text(
                        'Rezerwacja: ${formatTokenAmount(operation['reservedTokens'] as num)} tokenów',
                      ),
                    if (operation['inputTokens'] is num)
                      Text(
                        'Model: ${operation['model']} · wejście: ${operation['inputTokens']} · '
                        'wyjście: ${operation['outputTokens']} · cache: ${operation['cachedTokens']}',
                      ),
                    if (operation['errorCode'] is String)
                      Text('Błąd: ${operation['errorCode']}'),
                  ],
                ),
              ),
            ),
          if (!_loading && _operations.isEmpty && _error == null)
            const Text('Brak płatnych operacji.'),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null) Text(_error!),
          if (_error != null || _next != null)
            TextButton(
              onPressed: _loading ? null : _load,
              child: Text(_error == null ? 'Pokaż starsze operacje' : 'Ponów'),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Zamknij'),
      ),
    ],
  );
}
