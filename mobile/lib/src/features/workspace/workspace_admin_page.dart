import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api.dart';
import '../../core/token_amount.dart';
import 'workspace_data.dart';
import 'workspace_projects_page.dart';
import 'workspace_shell.dart';
import 'workspace_search.dart';
import 'source_bot_statistics.dart';

class WorkspaceAdminPage extends StatefulWidget {
  const WorkspaceAdminPage({
    required this.api,
    required this.onActAs,
    this.accounts = const [],
    this.projects = const [],
    this.teams = const [],
    this.roles = const [],
    this.mandatoryLeaderBotIds = const {},
    this.onChanged,
    this.onConnectAccounts,
    super.key,
  });

  final ApiClient api;
  final Future<void> Function(String userId, String label) onActAs;
  final List<WorkspaceAccount> accounts;
  final List<WorkspaceProject> projects;
  final List<WorkspaceTeam> teams;
  final List<WorkspaceRole> roles;
  final Set<String> mandatoryLeaderBotIds;
  final VoidCallback? onChanged;
  final VoidCallback? onConnectAccounts;

  @override
  State<WorkspaceAdminPage> createState() => _WorkspaceAdminPageState();
}

class _WorkspaceAdminPageState extends State<WorkspaceAdminPage> {
  String _adminSection = 'admin';
  String _sourceSection = 'github';
  String? _sourceAccountId;
  String? _sourceRepository;
  String? _sourceProjectId;
  String? _sourceError;
  String? _sourceRepositoryError;
  final Map<String, WorkspaceRepositoryPage> _sourceRepositories = {};
  bool _sourceLoading = true;
  bool _sourceSaving = false;
  bool _sourceConnectingAccount = false;
  bool _sourceLoadingRepositories = false;
  bool _sourceHasMoreRepositories = false;
  WorkspaceSearchQuery _search = const WorkspaceSearchQuery();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _loginController = TextEditingController();
  final _bioController = TextEditingController();
  final _avatarController = TextEditingController();
  final _tokenAdjustmentController = TextEditingController();
  Map<String, dynamic>? _result;
  Map<String, dynamic>? _details;
  String? _selectedId;
  String? _error;
  String _profileRole = 'USER';
  String? _profilePlan;
  int _page = 1;
  bool _loading = false;
  bool _savingAccount = false;
  bool _editingProfile = false;
  bool? _scanEnabled;
  bool _savingScan = false;
  String? _scanError;
  bool _urlScannerConfigured = false;

  @override
  void initState() {
    super.initState();
    _load();
    _loadAntivirus();
    _loadSourceConfiguration();
  }

  Future<void> _loadSourceConfiguration() async {
    try {
      final response = await widget.api.request('/admin/source');
      final source = response['source'];
      String? accountId;
      String? repository;
      String? projectId;
      if (source != null) {
        if (source is! Map ||
            source['githubAccountId'] is! String ||
            source['project'] is! Map ||
            (source['project'] as Map)['id'] is! String ||
            (source['project'] as Map)['repository'] is! String) {
          throw const ApiException(
            'INVALID_ADMIN_RESPONSE',
            'Serwer zwrócił nieprawidłową konfigurację Source.',
          );
        }
        accountId = source['githubAccountId'] as String;
        final project = source['project'] as Map;
        repository = project['repository'] as String;
        projectId = project['id'] as String;
      } else {
        accountId = widget.accounts
            .where((account) => account.active)
            .firstOrNull
            ?.id;
      }
      if (!mounted) return;
      setState(() {
        _sourceAccountId = accountId;
        _sourceRepository = repository;
        _sourceProjectId = projectId;
        _sourceError = null;
        _sourceLoading = false;
      });
      if (accountId != null) await _loadSourceRepositories(accountId);
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _sourceError = error is ApiException ? error.message : '$error';
          _sourceLoading = false;
        });
      }
    }
  }

  Future<void> _loadSourceRepositories(String accountId, {int page = 1}) async {
    setState(() {
      _sourceLoadingRepositories = true;
      _sourceRepositoryError = null;
    });
    try {
      final loaded = await loadWorkspaceRepositoryPage(
        widget.api,
        accountId,
        page: page,
      );
      if (!mounted || accountId != _sourceAccountId) return;
      final current = _sourceRepositories[accountId];
      final repositories = page == 1 || current == null
          ? loaded.repositories
          : [
              ...current.repositories,
              ...loaded.repositories.where(
                (repository) => !current.repositories.any(
                  (existing) => existing.id == repository.id,
                ),
              ),
            ];
      setState(() {
        _sourceRepositories[accountId] = (
          repositories: repositories,
          nextPage: loaded.nextPage,
        );
        _sourceHasMoreRepositories = loaded.nextPage != null;
      });
    } on Exception catch (error) {
      if (mounted && accountId == _sourceAccountId) {
        setState(
          () => _sourceRepositoryError = error is ApiException
              ? error.message
              : '$error',
        );
      }
    } finally {
      if (mounted && accountId == _sourceAccountId) {
        setState(() => _sourceLoadingRepositories = false);
      }
    }
  }

  Future<void> _connectSourceAccount() async {
    setState(() {
      _sourceConnectingAccount = true;
      _sourceError = null;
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
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _sourceError = error is ApiException ? error.message : '$error',
        );
      }
    } finally {
      if (mounted) setState(() => _sourceConnectingAccount = false);
    }
  }

  Future<void> _saveSourceRepository() async {
    final accountId = _sourceAccountId;
    final repository = _sourceRepository;
    if (accountId == null || repository == null) return;
    setState(() {
      _sourceSaving = true;
      _sourceError = null;
    });
    try {
      final response = await widget.api.request(
        '/admin/source',
        method: 'PUT',
        data: {'githubAccountId': accountId, 'repository': repository},
      );
      final source = response['source'];
      final project = source is Map ? source['project'] : null;
      if (source is! Map ||
          source['githubAccountId'] != accountId ||
          project is! Map ||
          project['id'] is! String ||
          project['repository'] != repository) {
        throw const ApiException(
          'INVALID_ADMIN_RESPONSE',
          'Serwer nie potwierdził konfiguracji repozytorium Source.',
        );
      }
      if (mounted) {
        setState(() {
          _sourceProjectId = project['id'] as String;
          _sourceError = null;
        });
        widget.onChanged?.call();
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _sourceError = error is ApiException ? error.message : '$error',
        );
      }
    } finally {
      if (mounted) setState(() => _sourceSaving = false);
    }
  }

  Future<void> _loadAntivirus() async {
    try {
      final result = await widget.api.request('/admin/antivirus');
      if (result['enabled'] is! bool ||
          result['urlScannerConfigured'] is! bool) {
        throw const ApiException(
          'INVALID_ADMIN_RESPONSE',
          'Nieprawidłowy stan skanera.',
        );
      }
      if (!mounted) return;
      setState(() {
        _scanEnabled = result['enabled'] as bool;
        _urlScannerConfigured = result['urlScannerConfigured'] as bool;
        _scanError = null;
      });
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _scanError = error is ApiException ? error.message : '$error',
        );
      }
    }
  }

  Future<void> _setAntivirus(bool enabled) async {
    if (!enabled) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Wyłączyć skanowanie?'),
          content: const Text(
            'Pliki i linki nie będą sprawdzane. Niebezpieczna zawartość może trafić na serwer i do użytkowników.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Wyłącz ochronę'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() {
      _savingScan = true;
      _scanError = null;
    });
    try {
      final result = await widget.api.request(
        '/admin/antivirus',
        method: 'PATCH',
        data: {'enabled': enabled},
      );
      if (result['enabled'] is! bool ||
          result['urlScannerConfigured'] is! bool) {
        throw const ApiException(
          'INVALID_ADMIN_RESPONSE',
          'Serwer nie potwierdził ustawienia.',
        );
      }
      if (mounted) {
        setState(() {
          _scanEnabled = result['enabled'] as bool;
          _urlScannerConfigured = result['urlScannerConfigured'] as bool;
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _scanError = error is ApiException ? error.message : '$error',
        );
      }
    } finally {
      if (mounted) setState(() => _savingScan = false);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _loginController.dispose();
    _bioController.dispose();
    _avatarController.dispose();
    _tokenAdjustmentController.dispose();
    super.dispose();
  }

  Future<void> _load({int? page}) async {
    setState(() {
      _loading = true;
      _error = null;
      if (page != null) _page = page;
    });
    try {
      final query = Uri(queryParameters: {..._search.values, 'page': '$_page'})
          .query;
      final result = await widget.api.request('/admin/accounts?$query');
      if (result['users'] is! List || result['total'] is! num) {
        throw const ApiException(
          'INVALID_ADMIN_RESPONSE',
          'Serwer zwrócił nieprawidłową listę kont.',
        );
      }
      if (!mounted) return;
      setState(() {
        _result = result;
        _loading = false;
      });
      if (_selectedId != null) {
        await _loadDetails(_selectedId!);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error.toString();
        });
      }
    }
  }

  Future<void> _loadDetails(String id) async {
    try {
      final result = await widget.api.request(
        '/admin/accounts/${Uri.encodeComponent(id)}',
      );
      if (!mounted) return;
      setState(() {
        _selectedId = id;
        _details = result;
        _error = null;
        if (!_editingProfile) _syncProfile(result);
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  void _syncProfile(Map<String, dynamic> details) {
    final account = details['account'];
    if (account is! Map<String, dynamic>) return;
    final wallet = details['wallet'];
    _nameController.text = account['displayName'] as String? ?? '';
    _emailController.text = account['email'] as String? ?? '';
    _loginController.text = account['identityLogin'] as String? ?? '';
    _bioController.text = account['bio'] as String? ?? '';
    _avatarController.text = account['avatarUrl'] as String? ?? '';
    _profileRole = account['role'] as String? ?? 'USER';
    _profilePlan = wallet is Map<String, dynamic>
        ? wallet['plan'] as String?
        : null;
    _tokenAdjustmentController.clear();
  }

  void _startProfileEdit() {
    final details = _details;
    if (details == null) return;
    setState(() {
      _syncProfile(details);
      _editingProfile = true;
    });
  }

  Future<void> _saveProfile() async {
    final account = _details?['account'];
    if (account is! Map<String, dynamic>) return;
    final adjustmentText = _tokenAdjustmentController.text.trim();
    final adjustment = adjustmentText.isEmpty
        ? null
        : int.tryParse(adjustmentText);
    if (adjustmentText.isNotEmpty &&
        (adjustment == null ||
            adjustment == 0 ||
            adjustment.abs() > 10000000)) {
      setState(
        () => _error = 'Korekta tokenów musi być liczbą od -10 000 000 do 10 000 000 i nie może wynosić 0.',
      );
      return;
    }
    setState(() {
      _savingAccount = true;
      _error = null;
    });
    final payload = <String, dynamic>{
      if (_nameController.text.trim().isNotEmpty)
        'displayName': _nameController.text.trim(),
      'email': _emailController.text.trim().isEmpty
          ? null
          : _emailController.text.trim(),
      'bio': _bioController.text.trim(),
      'avatarUrl': _avatarController.text.trim(),
      'role': _profileRole,
      'plan': _profilePlan,
    };
    if (adjustment != null) {
      payload['tokenAdjustment'] = adjustment;
    }
    try {
      await widget.api.request(
        '/admin/accounts/${Uri.encodeComponent(account['id'] as String)}',
        method: 'PATCH',
        data: payload,
      );
      if (!mounted) return;
      setState(() => _editingProfile = false);
      await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _savingAccount = false);
    }
  }

  Future<void> _editResource(
    String type,
    Map<String, dynamic> item,
    Map<String, String> labels,
  ) async {
    final details = _details;
    final account = details?['account'];
    if (account is! Map<String, dynamic>) return;
    final initial = <String, String>{
      for (final field in labels.keys)
        field: field == 'skills'
            ? (item[field] as List? ?? const []).join('\n')
            : item[field]?.toString() ?? '',
    };
    final data = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => _EditResourceDialog(
        title: 'Edytuj ${labels['name'] ?? 'element'}',
        labels: labels,
        initial: initial,
        type: type,
      ),
    );
    if (data == null) return;
    try {
      await widget.api.request(
        '/admin/accounts/${Uri.encodeComponent(account['id'] as String)}'
        '/resources/$type/${Uri.encodeComponent(item['id'] as String)}',
        method: 'PATCH',
        data: data,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Zmiany zapisane.')));
      await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _setLocked(bool locked) async {
    final account = _details?['account'];
    if (account is! Map<String, dynamic>) return;
    final reasonController = TextEditingController();
    final reason = locked
        ? await showDialog<String>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Zablokuj konto'),
              content: TextField(
                controller: reasonController,
                autofocus: true,
                maxLength: 1000,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Powód blokady (opcjonalnie)',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Anuluj'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(
                    dialogContext,
                    reasonController.text.trim(),
                  ),
                  child: const Text('Zablokuj konto'),
                ),
              ],
            ),
          )
        : '';
    reasonController.dispose();
    if (reason == null) return;
    try {
      await widget.api.request(
        '/admin/accounts/${Uri.encodeComponent(account['id'] as String)}/lock',
        method: 'PATCH',
        data: {'locked': locked, if (locked) 'reason': reason},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            locked ? 'Konto zablokowane.' : 'Blokada konta zdjęta.',
          ),
        ),
      );
      await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  String _date(dynamic value) {
    if (value is! String) return '—';
    final date = DateTime.tryParse(value);
    if (date == null) return '—';
    return '${date.day.toString().padLeft(2, '0')}.'
        '${date.month.toString().padLeft(2, '0')}.${date.year}';
  }

  String _dateTime(dynamic value) {
    if (value is! String) return '—';
    final date = DateTime.tryParse(value)?.toLocal();
    if (date == null) return '—';
    return '${_date(date.toIso8601String())} '
        '${date.hour.toString().padLeft(2, '0')}:'
        '${date.minute.toString().padLeft(2, '0')}';
  }

  Widget _section(
    String title,
    List<Widget> children, {
    String? subtitle,
  }) => WorkspacePanel(
    title: title,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (subtitle != null) ...[Text(subtitle), const SizedBox(height: 8)],
        if (children.isEmpty) const Text('Brak danych.') else ...children,
      ],
    ),
  );

  Widget _accountOverview(
    Map<String, dynamic> counts,
    Map<String, dynamic>? wallet,
    Map activity,
  ) {
    final metrics = <(String, String, IconData, Color)>[
      (
        'Boty',
        '${counts['bots'] ?? 0}',
        Icons.smart_toy_outlined,
        const Color(0xFF8A78E8),
      ),
      (
        'Projekty',
        '${counts['projects'] ?? 0}',
        Icons.folder_open_outlined,
        const Color(0xFF5485E8),
      ),
      (
        'Zespoły',
        '${counts['teams'] ?? 0}',
        Icons.groups_outlined,
        const Color(0xFF21A78A),
      ),
      (
        'Uruchomienia',
        '${counts['taskRuns'] ?? 0}',
        Icons.bolt_outlined,
        const Color(0xFFE9A438),
      ),
      (
        'Analizy AI',
        '${counts['aiAnalyses'] ?? 0}',
        Icons.auto_awesome_outlined,
        const Color(0xFFCB6CC6),
      ),
      (
        'Saldo tokenów',
        formatTokenAmount((wallet?['balance'] as num?) ?? 0),
        Icons.account_balance_wallet_outlined,
        const Color(0xFF39A9C6),
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth < 520 ? 2 : 3;
        final gap = 10.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final (label, value, icon, color) in metrics)
                SizedBox(
                  width: width,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: color.withValues(alpha: .16),
                            foregroundColor: color,
                            child: Icon(icon),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  value,
                                  style: Theme.of(context).textTheme.titleLarge
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _rows(
    List<dynamic> values,
    String Function(Map<String, dynamic>) title,
    String Function(Map<String, dynamic>) subtitle, {
    Widget? Function(Map<String, dynamic>)? trailing,
  }) => Column(
    children: [
      for (final item in values)
        if (item is Map<String, dynamic>)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(title(item)),
            subtitle: Text(subtitle(item)),
            trailing: trailing?.call(item),
          ),
    ],
  );

  Widget _accountDetails() {
    final details = _details;
    if (details == null) return const SizedBox.shrink();
    final account = details['account'];
    if (account is! Map<String, dynamic>) return const SizedBox.shrink();
    final wallet = details['wallet'] is Map<String, dynamic>
        ? details['wallet'] as Map<String, dynamic>
        : null;
    final locked = account['lockedAt'] != null;
    final counts = account['_count'] is Map<String, dynamic>
        ? account['_count'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final bots = account['bots'] as List? ?? const [];
    final definitions = account['botDefinitions'] as List? ?? const [];
    final projects = account['projects'] as List? ?? const [];
    final teams = account['teams'] as List? ?? const [];
    final github = account['githubAccounts'] as List? ?? const [];
    final costs = account['costEntries'] as List? ?? const [];
    final entries = details['tokenEntries'] as List? ?? const [];
    final activity = details['activity'] as Map? ?? const {};
    final activityEvents = activity['events'] as List? ?? const [];
    final billing = details['billing'] as Map? ?? const {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkspacePanel(
          title: 'Profil konta',
          trailing: Wrap(
            spacing: 8,
            children: [
              if (!_editingProfile)
                OutlinedButton.icon(
                  onPressed: _startProfileEdit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edytuj profil'),
                )
              else ...[
                TextButton(
                  onPressed: _savingAccount
                      ? null
                      : () => setState(() {
                          _editingProfile = false;
                          _syncProfile(details);
                        }),
                  child: const Text('Anuluj'),
                ),
                FilledButton.icon(
                  onPressed: _savingAccount ? null : _saveProfile,
                  icon: _savingAccount
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined),
                  label: const Text('Zapisz'),
                ),
              ],
              if (!locked)
                FilledButton.icon(
                  onPressed: () => widget.onActAs(
                    account['id'] as String,
                    (account['displayName'] ??
                            account['email'] ??
                            account['identityLogin'] ??
                            account['id'])
                        .toString(),
                  ),
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Otwórz konto'),
                ),
              FilledButton.tonalIcon(
                onPressed: () => _setLocked(!locked),
                icon: Icon(locked ? Icons.lock_open : Icons.lock_outline),
                label: Text(locked ? 'Odblokuj' : 'Zablokuj'),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 30,
                    backgroundImage:
                        account['avatarUrl'] is String &&
                            (account['avatarUrl'] as String).startsWith(
                              'https://',
                            )
                        ? NetworkImage(account['avatarUrl'] as String)
                        : null,
                    child:
                        account['avatarUrl'] is String &&
                            (account['avatarUrl'] as String).startsWith(
                              'https://',
                            )
                        ? null
                        : const Icon(Icons.person_outline, size: 30),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (account['displayName'] ??
                                  account['email'] ??
                                  'Konto użytkownika')
                              .toString(),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(
                          '${account['email'] ?? 'Brak e-maila'} · @${account['identityLogin'] ?? 'brak loginu'}',
                        ),
                      ],
                    ),
                  ),
                  Chip(
                    avatar: Icon(
                      locked ? Icons.lock_outline : Icons.check_circle_outline,
                      size: 18,
                    ),
                    label: Text(locked ? 'Zablokowane' : 'Aktywne'),
                    backgroundColor: locked
                        ? Theme.of(context).colorScheme.errorContainer
                        : Theme.of(context).colorScheme.primaryContainer,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_editingProfile) ...[
                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(labelText: 'Nazwa / nick'),
                ),
                TextField(
                  controller: _emailController,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'E-mail'),
                ),
                TextField(
                  controller: _loginController,
                  readOnly: true,
                  decoration: const InputDecoration(
                    labelText: 'Login GitHub (tożsamość)',
                  ),
                ),
                TextField(
                  controller: _bioController,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Bio'),
                ),
                TextField(
                  controller: _avatarController,
                  decoration: const InputDecoration(
                    labelText: 'Avatar URL (HTTPS)',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: 220,
                      child: DropdownButtonFormField<String>(
                        initialValue: _profileRole,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Rola'),
                        items: const [
                          DropdownMenuItem(
                            value: 'USER',
                            child: Text('Użytkownik'),
                          ),
                          DropdownMenuItem(
                            value: 'ADMIN',
                            child: Text('Administrator'),
                          ),
                        ],
                        onChanged: _savingAccount
                            ? null
                            : (value) => setState(
                                () => _profileRole = value ?? 'USER',
                              ),
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child: DropdownButtonFormField<String?>(
                        initialValue: _profilePlan,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Plan testowy',
                        ),
                        items: const [
                          DropdownMenuItem<String?>(
                            value: null,
                            child: Text('Brak planu'),
                          ),
                          DropdownMenuItem<String?>(
                            value: 'starter',
                            child: Text('Starter'),
                          ),
                          DropdownMenuItem<String?>(
                            value: 'pro',
                            child: Text('Pro'),
                          ),
                          DropdownMenuItem<String?>(
                            value: 'business',
                            child: Text('Business'),
                          ),
                        ],
                        onChanged: _savingAccount
                            ? null
                            : (value) => setState(() => _profilePlan = value),
                      ),
                    ),
                    SizedBox(
                      width: 240,
                      child: TextField(
                        controller: _tokenAdjustmentController,
                        keyboardType: const TextInputType.numberWithOptions(
                          signed: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Korekta tokenów (+/-)',
                          helperText: 'Opcjonalna korekta salda',
                        ),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                Text('ID konta: ${account['id']}'),
                Text('Rola: ${account['role'] ?? 'USER'}'),
                Text('Bio: ${account['bio'] ?? '—'}'),
                Text('Utworzono: ${_date(account['createdAt'])}'),
                Text('Ostatnia aktualizacja: ${_date(account['updatedAt'])}'),
              ],
              if (locked) ...[
                const SizedBox(height: 8),
                Text(
                  'KONTO ZABLOKOWANE${account['lockedReason'] is String && (account['lockedReason'] as String).isNotEmpty ? ': ${account['lockedReason']}' : ''}',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
        _accountOverview(counts, wallet, activity),
        _AdminUserLogs(
          key: ValueKey(account['id']),
          api: widget.api,
          userId: '${account['id']}',
        ),
        WorkspacePanel(
          title: 'Aktywność · ostatnie 30 dni',
          trailing: Chip(label: Text('${activity['last30Days'] ?? 0} zdarzeń')),
          child: _AdminActivityChart(events: activityEvents),
        ),
        _section('Subskrypcja i tokeny', [
          Text('Plan: ${wallet?['plan'] ?? 'Brak'} · tryb testowy'),
          Text(
            'Saldo: ${formatTokenAmount((wallet?['balance'] as num?) ?? 0)} tokenów',
          ),
          Text(
            'Zarezerwowane: ${formatTokenAmount((wallet?['reserved'] as num?) ?? 0)} tokenów',
          ),
          Text(
            'Przyznane w bieżącym okresie: ${formatTokenAmount((wallet?['granted'] as num?) ?? 0)} tokenów',
          ),
          Text('Okres przyznania: ${wallet?['grantMonth'] ?? '—'}'),
          const Divider(),
          _rows(
            entries,
            (entry) => '${entry['kind']} · ${entry['amount']} tokenów',
            (entry) => _date(entry['createdAt']),
          ),
        ]),
        _section('Płatności', [
          Text('Status: ${billing['paymentStatus'] ?? 'NOT_INTEGRATED'}'),
          Text(
            '${billing['message'] ?? 'Brak potwierdzonych danych płatniczych.'}',
          ),
          const SizedBox(height: 8),
          _rows(
            costs,
            (entry) =>
                '${entry['description']} · ${entry['amountMinor']} ${entry['currency']}',
            (entry) =>
                '${entry['category']} · ${entry['source']} · ${_date(entry['occurredOn'])}',
          ),
        ], subtitle: 'Zarejestrowane koszty nie potwierdzają opłacenia subskrypcji.'),
        WorkspacePanel(
          title: 'Historia konta',
          trailing: Text('${activityEvents.length} ostatnich zdarzeń'),
          child: activityEvents.isEmpty
              ? const Text('Brak zarejestrowanej aktywności.')
              : Column(
                  children: [
                    for (final value in activityEvents)
                      if (value is Map)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const CircleAvatar(
                            child: Icon(Icons.bolt_outlined),
                          ),
                          title: Text(
                            (value['action'] ?? 'Zdarzenie')
                                .toString()
                                .replaceAll('_', ' '),
                          ),
                          subtitle: Text(
                            '${value['targetType'] ?? 'Konto'} · ${_dateTime(value['createdAt'])}',
                          ),
                        ),
                  ],
                ),
        ),
        _section('Zasoby konta', [
          Text('Aktywne połączenia GitHub: ${counts['githubAccounts'] ?? 0}'),
          _rows(
            github,
            (item) => item['login']?.toString() ?? 'GitHub',
            (item) => '${item['status']} · ${_date(item['createdAt'])}',
          ),
          const Divider(),
          Text('Boty: ${counts['bots'] ?? 0}'),
          _rows(
            bots,
            (item) => '${item['name']} · ${item['status']}',
            (item) => 'Projekt: ${(item['project'] as Map?)?['name'] ?? '—'}',
            trailing: (item) => IconButton(
              tooltip: 'Edytuj bota',
              onPressed: () => _editResource('bot', item, const {
                'name': 'Nazwa',
                'systemPrompt': 'Prompt systemowy',
                'repository': 'Repozytorium',
                'defaultBranch': 'Domyślna gałąź',
              }),
              icon: const Icon(Icons.edit_outlined),
            ),
          ),
          const Divider(),
          Text('Definicje botów: ${counts['botDefinitions'] ?? 0}'),
          _rows(
            definitions,
            (item) => '${item['name']} · ${item['role']}',
            (item) => item['deletedAt'] == null
                ? (item['isPublic'] == true
                      ? 'Publiczna definicja'
                      : 'Prywatna definicja')
                : 'Usunięta ${_date(item['deletedAt'])}',
            trailing: (item) => item['deletedAt'] == null
                ? IconButton(
                    tooltip: 'Edytuj definicję',
                    onPressed: () =>
                        _editResource('bot-definition', item, const {
                          'name': 'Nazwa',
                          'role': 'Rola',
                          'description': 'Opis',
                          'systemPrompt': 'Prompt systemowy',
                          'skills': 'Skille (jeden na wiersz)',
                        }),
                    icon: const Icon(Icons.edit_outlined),
                  )
                : null,
          ),
          const Divider(),
          Text('Projekty: ${counts['projects'] ?? 0}'),
          _rows(
            projects,
            (item) => item['name']?.toString() ?? 'Projekt',
            (item) =>
                '${item['repository'] ?? 'Bez repozytorium'}${item['deletedAt'] == null ? '' : ' · usunięty'}',
            trailing: (item) => item['deletedAt'] == null
                ? IconButton(
                    tooltip: 'Edytuj projekt',
                    onPressed: () => _editResource('project', item, const {
                      'name': 'Nazwa',
                      'description': 'Opis',
                      'repository': 'Repozytorium (właściciel/nazwa)',
                      'brief': 'Brief projektu',
                      'repositoryContext': 'Kontekst repozytorium',
                    }),
                    icon: const Icon(Icons.edit_outlined),
                  )
                : null,
          ),
          const Divider(),
          Text('Zespoły: ${counts['teams'] ?? 0}'),
          _rows(
            teams,
            (item) => item['name']?.toString() ?? 'Zespół',
            (item) {
              final memberBots = (item['bots'] as List? ?? const [])
                  .map((member) => (member as Map?)?['bot'])
                  .whereType<Map>()
                  .map((bot) => bot['name'])
                  .whereType<String>()
                  .join(', ');
              return 'Projekt: ${(item['project'] as Map?)?['name'] ?? '—'} · Boty: ${memberBots.isEmpty ? '—' : memberBots}';
            },
            trailing: (item) => item['deletedAt'] == null
                ? IconButton(
                    tooltip: 'Edytuj zespół',
                    onPressed: () => _editResource('team', item, const {
                      'name': 'Nazwa',
                      'description': 'Opis',
                    }),
                    icon: const Icon(Icons.edit_outlined),
                  )
                : null,
          ),
        ]),
      ],
    );
  }

  Widget _sectionNavigation() => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: SegmentedButton<String>(
      key: const ValueKey('admin-section-navigation'),
      segments: const [
        ButtonSegment(
          value: 'admin',
          label: Text('Centrum administratora'),
          icon: Icon(Icons.admin_panel_settings_outlined),
        ),
        ButtonSegment(
          value: 'source',
          label: Text('Source'),
          icon: Icon(Icons.code),
        ),
      ],
      selected: {_adminSection},
      onSelectionChanged: (selection) =>
          setState(() => _adminSection = selection.first),
    ),
  );

  Widget _sourceNavigation() => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: SegmentedButton<String>(
      key: const ValueKey('admin-source-navigation'),
      segments: const [
        ButtonSegment(
          value: 'github',
          label: Text('GitHub'),
          icon: Icon(Icons.account_circle_outlined),
        ),
        ButtonSegment(
          value: 'source',
          label: Text('Source'),
          icon: Icon(Icons.folder_open_outlined),
        ),
        ButtonSegment(
          value: 'statistics',
          label: Text('Statystyki botów'),
          icon: Icon(Icons.analytics_outlined),
        ),
      ],
      selected: {_sourceSection},
      onSelectionChanged: (selection) =>
          setState(() => _sourceSection = selection.first),
    ),
  );

  Widget _sourceGitHubContent() {
    final activeAccounts = widget.accounts
        .where((account) => account.active)
        .toList();
    final accountId = _sourceAccountId;
    final repositories = accountId == null
        ? const <WorkspaceRepository>[]
        : _sourceRepositories[accountId]?.repositories ?? const [];
    final writableRepositories = repositories
        .where((repository) => repository.canPush)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkspacePanel(
          title: 'Konta GitHub dla Source',
          trailing: FilledButton.icon(
            onPressed: _sourceConnectingAccount ? null : _connectSourceAccount,
            icon: _sourceConnectingAccount
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add),
            label: Text(
              _sourceConnectingAccount ? 'Łączenie…' : 'Dodaj konto GitHub',
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Połączone konta możesz przełączać. Tokeny są przechowywane zaszyfrowane po stronie serwera.',
              ),
              if (widget.accounts.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('Nie ma jeszcze połączonego konta GitHub.'),
                )
              else ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const ValueKey('source-github-account'),
                  initialValue:
                      activeAccounts.any((account) => account.id == accountId)
                      ? accountId
                      : null,
                  decoration: const InputDecoration(labelText: 'Konto GitHub'),
                  items: [
                    for (final account in activeAccounts)
                      DropdownMenuItem(
                        value: account.id,
                        child: Text('@${account.login}'),
                      ),
                  ],
                  onChanged: _sourceSaving
                      ? null
                      : (value) {
                          if (value == null) return;
                          setState(() {
                            _sourceAccountId = value;
                            _sourceRepository = null;
                            _sourceError = null;
                          });
                          _loadSourceRepositories(value);
                        },
                ),
                for (final account in widget.accounts.where(
                  (account) => !account.active,
                ))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.warning_amber_outlined),
                    title: Text(
                      '@${account.login} · wymaga ponownego łączenia',
                    ),
                    subtitle: const Text(
                      'Otwórz ustawienia kont GitHub, aby odnowić autoryzację.',
                    ),
                    trailing: TextButton(
                      onPressed: widget.onConnectAccounts,
                      child: const Text('Ustawienia'),
                    ),
                  ),
                if (accountId != null) ...[
                  const SizedBox(height: 12),
                  if (_sourceLoadingRepositories)
                    const LinearProgressIndicator(),
                  if (_sourceRepositoryError != null)
                    WorkspacePanel(
                      title: 'Nie udało się pobrać repozytoriów',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_sourceRepositoryError!),
                          TextButton(
                            onPressed: () => _loadSourceRepositories(accountId),
                            child: const Text('Spróbuj ponownie'),
                          ),
                        ],
                      ),
                    ),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('source-github-repository'),
                    initialValue:
                        writableRepositories.any(
                          (repository) =>
                              repository.fullName == _sourceRepository,
                        )
                        ? _sourceRepository
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Repozytorium aplikacji',
                    ),
                    items: [
                      for (final repository in writableRepositories)
                        DropdownMenuItem(
                          value: repository.fullName,
                          child: Text(repository.fullName),
                        ),
                    ],
                    onChanged: _sourceSaving || _sourceLoadingRepositories
                        ? null
                        : (value) => setState(() => _sourceRepository = value),
                  ),
                  if (writableRepositories.isEmpty &&
                      !_sourceLoadingRepositories &&
                      _sourceRepositoryError == null)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'To konto nie ma widocznych repozytoriów z prawem zapisu.',
                      ),
                    ),
                  if (_sourceHasMoreRepositories)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _sourceLoadingRepositories
                            ? null
                            : () {
                                final nextPage =
                                    _sourceRepositories[accountId]?.nextPage;
                                if (nextPage != null) {
                                  _loadSourceRepositories(
                                    accountId,
                                    page: nextPage,
                                  );
                                }
                              },
                        icon: const Icon(Icons.expand_more),
                        label: const Text('Pokaż więcej repozytoriów'),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      key: const ValueKey('source-save-repository'),
                      onPressed:
                          _sourceSaving ||
                              _sourceLoadingRepositories ||
                              _sourceRepository == null
                          ? null
                          : _saveSourceRepository,
                      icon: _sourceSaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                      label: const Text('Zapisz repozytorium Source'),
                    ),
                  ),
                ],
              ],
              if (_sourceError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _sourceError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (_sourceLoading)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sourceContent() {
    if (_sourceSection == 'github') return _sourceGitHubContent();
    if (_sourceSection == 'statistics') {
      return SourceBotStatistics(api: widget.api);
    }
    final projectId = _sourceProjectId;
    if (projectId == null) {
      return const WorkspacePanel(
        title: 'Projekt Source nie jest skonfigurowany',
        child: Text(
          'Najpierw wybierz konto GitHub i repozytorium w zakładce GitHub.',
        ),
      );
    }
    final project = widget.projects
        .where((project) => project.id == projectId)
        .firstOrNull;
    if (project == null) {
      return WorkspacePanel(
        title: 'Wczytywanie projektu Source',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextButton(
              onPressed: widget.onChanged,
              child: const Text('Odśwież projekt'),
            ),
          ],
        ),
      );
    }
    return WorkspaceProjectsPage(
      projects: widget.projects,
      teams: widget.teams,
      accounts: widget.accounts,
      api: widget.api,
      onChanged: widget.onChanged ?? () {},
      onConnectAccounts: widget.onConnectAccounts ?? () {},
      selectedProjectId: project.id,
      roles: widget.roles,
      mandatoryLeaderBotIds: widget.mandatoryLeaderBotIds,
      sourceMode: true,
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _sectionNavigation(),
      if (_adminSection == 'source') ...[
        _sourceNavigation(),
        _sourceContent(),
      ] else
        _buildAdminContent(context),
    ],
  );

  Widget _buildAdminContent(BuildContext context) {
    final result = _result;
    final users = result?['users'] as List? ?? const [];
    final total = (result?['total'] as num?)?.toInt() ?? 0;
    final pageSize = (result?['pageSize'] as num?)?.toInt() ?? 50;
    final pages = total == 0 ? 1 : (total + pageSize - 1) ~/ pageSize;
    if (_selectedId != null) {
      if (_details == null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() {
                  _selectedId = null;
                  _details = null;
                }),
                icon: const Icon(Icons.arrow_back),
                label: const Text('Wróć do listy kont'),
              ),
            ),
            if (_error != null)
              WorkspacePanel(title: 'Wystąpił błąd', child: Text(_error!)),
            const Center(
              child: Padding(
                padding: EdgeInsets.all(48),
                child: CircularProgressIndicator(),
              ),
            ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() {
                _selectedId = null;
                _details = null;
                _editingProfile = false;
                _error = null;
              }),
              icon: const Icon(Icons.arrow_back),
              label: const Text('Wróć do listy kont'),
            ),
          ),
          if (_error != null)
            WorkspacePanel(title: 'Wystąpił błąd', child: Text(_error!)),
          _accountDetails(),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkspacePanel(
          title: 'Ochrona antywirusowa',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                key: const ValueKey('admin-antivirus-switch'),
                title: const Text('Wymuszaj skanowanie'),
                subtitle: Text(
                  _scanEnabled == null
                      ? 'Nie udało się ustalić stanu ochrony.'
                      : _scanEnabled!
                      ? 'Pliki są skanowane lokalnie. Brak wyniku blokuje operację.'
                      : 'Ochrona wyłączona: pliki i linki nie są skanowane.',
                ),
                value: _scanEnabled ?? false,
                onChanged: _scanEnabled == null || _savingScan
                    ? null
                    : _setAntivirus,
              ),
              if (_scanEnabled == true && !_urlScannerConfigured)
                const Text(
                  'VirusTotal nie jest skonfigurowany: publikowanie linków będzie blokowane.',
                  style: TextStyle(color: Colors.orangeAccent),
                ),
              if (_scanError != null) ...[
                Text(
                  _scanError!,
                  style: const TextStyle(color: Colors.redAccent),
                ),
                TextButton(
                  onPressed: _loadAntivirus,
                  child: const Text('Ponów odczyt stanu'),
                ),
              ],
            ],
          ),
        ),
        WorkspacePanel(
          title: 'Centrum administratora',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Podgląd kont, zasobów, tokenów i planów. Zmiany administracyjne są rejestrowane w audycie.',
              ),
              const SizedBox(height: 12),
              WorkspaceSearchButton(
                title: 'Szukaj kont',
                value: _search,
                enabled: !_loading,
                onChanged: (value) {
                  setState(() => _search = value);
                  _load(page: 1);
                },
                fields: const [
                  WorkspaceSearchField(
                    'q',
                    'Dowolny szczegół',
                    Icons.search,
                    maxLength: 120,
                  ),
                  WorkspaceSearchField(
                    'email',
                    'E-mail',
                    Icons.email_outlined,
                    maxLength: 254,
                  ),
                  WorkspaceSearchField(
                    'name',
                    'Nick',
                    Icons.person_outline,
                    maxLength: 120,
                  ),
                  WorkspaceSearchField(
                    'login',
                    'Login GitHub',
                    Icons.code,
                    maxLength: 120,
                  ),
                  WorkspaceSearchField(
                    'status',
                    'Stan konta',
                    Icons.lock_outline,
                    options: {'active': 'Aktywne', 'locked': 'Zablokowane'},
                  ),
                  WorkspaceSearchField(
                    'role',
                    'Rola',
                    Icons.badge_outlined,
                    options: {'USER': 'Użytkownik', 'ADMIN': 'Administrator'},
                  ),
                  WorkspaceSearchField(
                    'plan',
                    'Plan',
                    Icons.workspace_premium_outlined,
                    options: {
                      'none': 'Bez planu',
                      'starter': 'Starter',
                      'pro': 'Pro',
                      'business': 'Business',
                    },
                  ),
                ],
              ),
              IconButton(
                tooltip: 'Odśwież',
                onPressed: _loading ? null : () => _load(),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        if (_error != null)
          WorkspacePanel(title: 'Wystąpił błąd', child: Text(_error!)),
        if (_loading && result == null)
          const Center(child: CircularProgressIndicator())
        else ...[
          WorkspacePanel(
            title: 'Wyniki wyszukiwania · $total',
            child: Column(
              children: [
                if (users.isEmpty)
                  const ListTile(
                    title: Text('Brak kont spełniających kryteria.'),
                  ),
                for (final value in users)
                  if (value is Map<String, dynamic>)
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundImage:
                              value['avatarUrl'] is String &&
                                  (value['avatarUrl'] as String).startsWith(
                                    'https://',
                                  )
                              ? NetworkImage(value['avatarUrl'] as String)
                              : null,
                          child:
                              value['avatarUrl'] is String &&
                                  (value['avatarUrl'] as String).startsWith(
                                    'https://',
                                  )
                              ? null
                              : Icon(
                                  value['lockedAt'] == null
                                      ? Icons.person_outline
                                      : Icons.lock_outline,
                                ),
                        ),
                        title: Text(
                          (value['displayName'] ??
                                  value['email'] ??
                                  value['identityLogin'] ??
                                  'Konto bez nicku')
                              .toString(),
                        ),
                        subtitle: Text(
                          '${value['email'] ?? 'Brak e-maila'} · '
                          '@${value['identityLogin'] ?? 'brak loginu'} · ${value['role']} · '
                          '${value['lockedAt'] == null ? 'Aktywne' : 'Zablokowane'}\n'
                          'Boty ${value['_count']?['bots'] ?? 0} · '
                          'Projekty ${value['_count']?['projects'] ?? 0} · '
                          'Zespoły ${value['_count']?['teams'] ?? 0}',
                        ),
                        isThreeLine: true,
                        trailing: SizedBox(
                          width: 145,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '${formatTokenAmount((value['wallet']?['balance'] as num?) ?? 0)} tokenów',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text('Plan: ${value['wallet']?['plan'] ?? '—'}'),
                            ],
                          ),
                        ),
                        onTap: () {
                          setState(() {
                            _selectedId = value['id'] as String;
                            _details = null;
                          });
                          _loadDetails(value['id'] as String);
                        },
                      ),
                    ),
                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text('Strona $_page z $pages'),
                    IconButton(
                      tooltip: 'Poprzednia strona',
                      onPressed: _page > 1 && !_loading
                          ? () => _load(page: _page - 1)
                          : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    IconButton(
                      tooltip: 'Następna strona',
                      onPressed: _page < pages && !_loading
                          ? () => _load(page: _page + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _AdminUserLogs extends StatefulWidget {
  const _AdminUserLogs({required this.api, required this.userId, super.key});

  final ApiClient api;
  final String userId;

  @override
  State<_AdminUserLogs> createState() => _AdminUserLogsState();
}

class _AdminUserLogsState extends State<_AdminUserLogs> {
  static const _kinds = <({String value, String label, IconData icon})>[
    (
      value: 'private',
      label: 'Wiadomości prywatne',
      icon: Icons.forum_outlined,
    ),
    (value: 'assistant', label: 'Asystent CCC', icon: Icons.support_agent),
    (value: 'planning', label: 'Planowanie AI', icon: Icons.auto_awesome),
    (
      value: 'bot',
      label: 'Wiadomości botów AI',
      icon: Icons.smart_toy_outlined,
    ),
    (value: 'global', label: 'Czat globalny', icon: Icons.public),
    (value: 'activity', label: 'Aktywność · 30 dni', icon: Icons.history),
    (
      value: 'ai-usage',
      label: 'Akcje AI · tokeny i USD',
      icon: Icons.payments_outlined,
    ),
  ];

  String _kind = 'private';
  int _page = 1;
  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _result;

  String get _kindLabel =>
      _kinds.firstWhere((kind) => kind.value == _kind).label;

  Future<void> _load(int page) async {
    final kind = _kind;
    setState(() {
      _loading = true;
      _error = null;
      _result = null;
    });
    try {
      final result = await widget.api.request(
        '/admin/accounts/${Uri.encodeComponent(widget.userId)}/logs?kind=$kind&page=$page',
      );
      if (result['entries'] is! List || result['hasMore'] is! bool) {
        throw const ApiException(
          'INVALID_ADMIN_RESPONSE',
          'Nieprawidłowa odpowiedź dziennika.',
        );
      }
      if (!mounted || kind != _kind) return;
      setState(() {
        _result = result;
        _page = page;
      });
    } on Exception catch (error) {
      if (mounted && kind == _kind) {
        setState(
          () => _error = error is ApiException ? error.message : '$error',
        );
      }
    } finally {
      if (mounted && kind == _kind) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => WorkspacePanel(
    title: 'Dzienniki użytkownika',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.shield_outlined),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Dostęp do treści rozmów jest audytowany. Aktywność obejmuje żądania zmieniające dane i jest przechowywana przez 30 dni.',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Wybierz rodzaj dziennika',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final kind in _kinds)
              ChoiceChip(
                key: ValueKey('admin-user-log-kind-${kind.value}'),
                avatar: Icon(kind.icon, size: 18),
                label: Text(kind.label),
                selected: _kind == kind.value,
                onSelected: _loading
                    ? null
                    : (selected) {
                        if (!selected) return;
                        setState(() {
                          _kind = kind.value;
                          _page = 1;
                          _result = null;
                          _error = null;
                        });
                      },
              ),
          ],
        ),
        if (_kind == 'assistant') ...[
          const SizedBox(height: 8),
          const Text(
            'Historia asystenta obejmuje odpowiedzi zapisane po wprowadzeniu tej funkcji.',
          ),
        ],
        if (_kind == 'ai-usage') ...[
          const SizedBox(height: 8),
          const Text(
            'Koszt dostawcy według rozliczenia aplikacji, nie faktura. '
            'Rezerwacja nie jest kosztem zużycia. Kwoty USD są dostępne tylko administratorom.',
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const ValueKey('admin-user-log-load'),
              onPressed: _loading ? null : () => _load(1),
              icon: const Icon(Icons.manage_search),
              label: const Text('Otwórz dziennik'),
            ),
            if (_result != null)
              OutlinedButton.icon(
                key: const ValueKey('admin-user-log-refresh'),
                onPressed: _loading ? null : () => _load(_page),
                icon: const Icon(Icons.refresh),
                label: const Text('Odśwież'),
              ),
          ],
        ),
        if (_loading) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.error_outline,
                  color: Theme.of(context).colorScheme.onErrorContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_result case final result?) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  _kindLabel,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              Chip(
                avatar: const Icon(Icons.receipt_long_outlined, size: 18),
                label: Text(
                  '${(result['entries'] as List).length} wpisów · strona $_page',
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if ((result['entries'] as List).isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    const Icon(Icons.inbox_outlined),
                    const SizedBox(width: 12),
                    Text(
                      'Brak wpisów w kategorii „$_kindLabel”.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
          for (final entry in result['entries'] as List)
            if (entry is Map) _buildLogEntry(context, entry),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _loading || _page <= 1
                    ? null
                    : () => _load(_page - 1),
                icon: const Icon(Icons.arrow_back),
                label: const Text('Poprzednia'),
              ),
              Chip(
                avatar: const Icon(Icons.layers_outlined, size: 18),
                label: Text('Strona $_page'),
              ),
              FilledButton.tonalIcon(
                onPressed: _loading || result['hasMore'] != true
                    ? null
                    : () => _load(_page + 1),
                icon: const Icon(Icons.arrow_forward),
                label: const Text('Następna'),
              ),
            ],
          ),
        ],
      ],
    ),
  );

  Widget _buildLogEntry(BuildContext context, Map entry) {
    final theme = Theme.of(context);
    final details = _entryDetails(entry);
    final kind = _kinds.firstWhere((kind) => kind.value == _kind);
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: theme.colorScheme.secondaryContainer,
                  child: Icon(
                    kind.icon,
                    size: 19,
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _entryTitle(entry),
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Icon(
                            Icons.schedule,
                            size: 14,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          Text(
                            _entryTimestamp(entry['createdAt']),
                            style: theme.textTheme.labelSmall,
                          ),
                          if (_kind == 'ai-usage')
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text('${entry['status'] ?? '—'}'),
                            ),
                          if (_kind == 'activity')
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text('HTTP ${entry['status'] ?? '—'}'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            _entryBody(context, entry),
            if (details.isNotEmpty) ...[
              const SizedBox(height: 12),
              _metadataSection(context, details),
            ],
          ],
        ),
      ),
    );
  }

  Widget _entryBody(BuildContext context, Map entry) {
    switch (_kind) {
      case 'assistant':
      case 'planning':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _contentSection(
              context,
              label: _kind == 'planning' ? 'Polecenie' : 'Pytanie',
              icon: Icons.person_outline,
              content: '${entry['question'] ?? 'Brak treści'}',
            ),
            const SizedBox(height: 10),
            _contentSection(
              context,
              label: 'Odpowiedź',
              icon: Icons.smart_toy_outlined,
              content: '${entry['answer'] ?? 'Brak odpowiedzi'}',
            ),
          ],
        );
      case 'ai-usage':
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (entry['tokens'] is num)
              _metricTile(
                context,
                label: 'Zużyte tokeny',
                value: formatTokenAmount(entry['tokens'] as num),
                icon: Icons.bolt,
              ),
            _metricTile(
              context,
              label: 'Koszt dostawcy',
              value: entry['costUsd'] is num
                  ? '${(entry['costUsd'] as num).toStringAsFixed(6)} USD'
                  : 'Nie rozliczono',
              icon: Icons.payments_outlined,
            ),
            if (entry['reservedTokens'] is num)
              _metricTile(
                context,
                label: 'Rezerwacja tokenów',
                value: formatTokenAmount(entry['reservedTokens'] as num),
                icon: Icons.lock_clock_outlined,
              ),
            if (entry['reservedUsd'] is num)
              _metricTile(
                context,
                label: 'Rezerwacja kosztu',
                value:
                    '${(entry['reservedUsd'] as num).toStringAsFixed(6)} USD',
                icon: Icons.account_balance_wallet_outlined,
              ),
          ],
        );
      case 'activity':
        return _contentSection(
          context,
          label: 'Żądanie',
          icon: Icons.route_outlined,
          content: '${entry['method'] ?? '—'}  ${entry['route'] ?? '—'}',
          monospace: true,
        );
      case 'bot':
      case 'global':
      case 'private':
        return _contentSection(
          context,
          label: 'Treść wiadomości',
          icon: Icons.chat_bubble_outline,
          content: '${entry['content'] ?? 'Brak treści wiadomości'}',
        );
      default:
        return Text(
          _entryContent(entry),
          style: Theme.of(context).textTheme.bodyMedium,
        );
    }
  }

  Widget _contentSection(
    BuildContext context, {
    required String label,
    required IconData icon,
    required String content,
    bool monospace = false,
  }) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: theme.colorScheme.primary),
              const SizedBox(width: 7),
              Text(label, style: theme.textTheme.labelLarge),
            ],
          ),
          const SizedBox(height: 8),
          SelectableText(
            content,
            style: monospace
                ? theme.textTheme.bodyMedium?.copyWith(fontFamily: 'monospace')
                : theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }

  Widget _metricTile(
    BuildContext context, {
    required String label,
    required String value,
    required IconData icon,
  }) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 140, maxWidth: 230),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: theme.colorScheme.primary),
              const SizedBox(width: 6),
              Flexible(child: Text(label, style: theme.textTheme.labelMedium)),
            ],
          ),
          const SizedBox(height: 5),
          Text(value, style: theme.textTheme.titleSmall),
        ],
      ),
    );
  }

  Widget _metadataSection(
    BuildContext context,
    List<({String label, String value})> details,
  ) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Szczegóły', style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          for (var index = 0; index < details.length; index++) ...[
            if (index > 0) const Divider(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 112,
                  child: Text(
                    details[index].label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SelectableText(
                    details[index].value,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _entryTitle(Map entry) => switch (_kind) {
    'ai-usage' =>
      '${entry['kind'] ?? 'Akcja AI'} · ${entry['status'] ?? '—'} · ${entry['model'] ?? 'model nieznany'}',
    'assistant' => 'Rozmowa z asystentem',
    'planning' => 'Czat planowania AI · ${entry['status'] ?? '—'}',
    'activity' => 'Żądanie ${entry['status'] ?? '—'}',
    'bot' =>
      '${(entry['bot'] as Map?)?['name'] ?? 'Bot'} · ${entry['role'] ?? 'wiadomość'}',
    _ => _kindLabel,
  };

  String _entryContent(Map entry) =>
      '${entry['content'] ?? 'Brak treści wiadomości'}';

  List<({String label, String value})> _entryDetails(Map entry) => [
    if (_kind == 'ai-usage') ...[
      (
        label: 'Projekt',
        value: '${(entry['project'] as Map?)?['name'] ?? 'Bez projektu'}',
      ),
      (
        label: 'Tokeny',
        value:
            'Wejście: ${entry['inputTokens'] ?? '—'} · cache: ${entry['cachedTokens'] ?? '—'} · wyjście: ${entry['outputTokens'] ?? '—'}',
      ),
    ],
    if (_kind == 'private') ...[
      (
        label: 'Nadawca',
        value: '${(entry['sender'] as Map?)?['displayName'] ?? 'Użytkownik'}',
      ),
      (
        label: 'Uczestnicy',
        value:
            '${((entry['conversation'] as Map?)?['participantOne'] as Map?)?['displayName'] ?? 'Użytkownik'} / ${((entry['conversation'] as Map?)?['participantTwo'] as Map?)?['displayName'] ?? 'Użytkownik'}',
      ),
      (label: 'Rozmowa', value: '${entry['conversationId'] ?? '—'}'),
    ],
    if (_kind == 'bot') ...[
      (label: 'Bot', value: '${(entry['bot'] as Map?)?['name'] ?? 'Bot'}'),
      (label: 'Rola', value: '${entry['role'] ?? '—'}'),
    ],
    if (_kind == 'assistant' && entry['source'] != null)
      (label: 'Źródło', value: '${entry['source']}'),
    if (_kind == 'activity' && entry['actorId'] != widget.userId)
      (
        label: 'Wykonujący',
        value: 'Administrator działający w imieniu konta (${entry['actorId']})',
      ),
  ];

  String _entryTimestamp(Object? value) {
    if (value is! String || value.isEmpty) return 'Data nieznana';
    final date = DateTime.tryParse(value);
    if (date == null) return value;
    final local = date.toLocal();
    String twoDigits(int number) => number.toString().padLeft(2, '0');
    return '${twoDigits(local.day)}.${twoDigits(local.month)}.${local.year} '
        '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
  }
}

class _AdminActivityChart extends StatelessWidget {
  const _AdminActivityChart({required this.events});

  final List<dynamic> events;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final firstDay = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(const Duration(days: 29));
    final days = List<int>.filled(30, 0);
    for (final event in events) {
      if (event is! Map || event['createdAt'] is! String) continue;
      final date = DateTime.tryParse(event['createdAt'] as String)?.toLocal();
      if (date == null) continue;
      final index = DateTime(
        date.year,
        date.month,
        date.day,
      ).difference(firstDay).inDays;
      if (index >= 0 && index < days.length) days[index]++;
    }
    final maxCount = days.fold<int>(
      1,
      (current, value) => value > current ? value : current,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 130,
          width: double.infinity,
          child: CustomPaint(
            painter: _AdminActivityPainter(
              values: days,
              maxValue: maxCount,
              color: Theme.of(context).colorScheme.primary,
              gridColor: Theme.of(context).dividerColor,
            ),
          ),
        ),
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [Text('30 dni temu'), Text('Dzisiaj')],
        ),
        const SizedBox(height: 6),
        Text(
          '${events.length} ostatnich zdarzeń w dzienniku; słupki pokazują dostępne zdarzenia z ostatnich 30 dni.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _AdminActivityPainter extends CustomPainter {
  const _AdminActivityPainter({
    required this.values,
    required this.maxValue,
    required this.color,
    required this.gridColor,
  });

  final List<int> values;
  final int maxValue;
  final Color color;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final baseline = size.height - 8;
    final grid = Paint()
      ..color = gridColor.withValues(alpha: .45)
      ..strokeWidth = 1;
    for (var line = 0; line < 3; line++) {
      final y = baseline - line * (baseline / 2);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final gap = 3.0;
    final barWidth = (size.width - gap * (values.length - 1)) / values.length;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    for (var i = 0; i < values.length; i++) {
      final height = (baseline - 12) * values[i] / maxValue;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          i * (barWidth + gap),
          baseline - height,
          barWidth,
          height.clamp(2, baseline),
        ),
        const Radius.circular(3),
      );
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(_AdminActivityPainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.maxValue != maxValue ||
      oldDelegate.color != color ||
      oldDelegate.gridColor != gridColor;
}

class _EditResourceDialog extends StatefulWidget {
  const _EditResourceDialog({
    required this.title,
    required this.labels,
    required this.initial,
    required this.type,
  });

  final String title;
  final Map<String, String> labels;
  final Map<String, String> initial;
  final String type;

  @override
  State<_EditResourceDialog> createState() => _EditResourceDialogState();
}

class _EditResourceDialogState extends State<_EditResourceDialog> {
  late final _controllers = {
    for (final entry in widget.initial.entries)
      entry.key: TextEditingController(text: entry.value),
  };

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _save() {
    final result = <String, dynamic>{};
    for (final entry in _controllers.entries) {
      if (entry.key == 'skills') {
        result[entry.key] = entry.value.text
            .split('\n')
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toList();
      } else {
        result[entry.key] = entry.value.text.trim();
      }
    }
    if (widget.type == 'project' && (result['repository'] as String).isEmpty) {
      result['repository'] = null;
    }
    Navigator.pop(context, result);
  }

  int _maxLength(String field) => switch (field) {
    'brief' || 'repositoryContext' => 100000,
    'systemPrompt' => 20000,
    'description' => 5000,
    _ => 500,
  };

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 640,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in _controllers.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: entry.value,
                  maxLength: _maxLength(entry.key),
                  minLines:
                      entry.key == 'name' ||
                          entry.key == 'role' ||
                          entry.key == 'repository' ||
                          entry.key == 'defaultBranch'
                      ? 1
                      : 3,
                  maxLines:
                      entry.key == 'name' ||
                          entry.key == 'role' ||
                          entry.key == 'repository' ||
                          entry.key == 'defaultBranch'
                      ? 1
                      : 8,
                  decoration: InputDecoration(
                    labelText: widget.labels[entry.key],
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Anuluj'),
      ),
      FilledButton(onPressed: _save, child: const Text('Zapisz zmiany')),
    ],
  );
}
