import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import 'bot_catalog.dart';
import 'bot_knowledge_test_dialog.dart';
import 'workspace_bot_quality.dart';
import 'bot_template_editor.dart';
import 'workspace_data.dart';
import 'workspace_shell.dart';
import 'workspace_search.dart';
import 'workspace_bot_search.dart';
import 'workspace_catalog_search.dart';

List<String> _templateSkillIds(
  Map<String, dynamic>? template,
  String pluralKey,
  String singularKey,
) {
  final plural = template?[pluralKey];
  if (plural is List) return plural.whereType<String>().toList();
  final singular = template?[singularKey];
  return singular is String ? [singular] : const [];
}

class WorkspaceRolesPage extends StatefulWidget {
  const WorkspaceRolesPage({
    required this.roles,
    required this.api,
    required this.onChanged,
    this.isAdmin = false,
    super.key,
  });

  final List<WorkspaceRole> roles;
  final ApiClient api;
  final VoidCallback onChanged;
  final bool isAdmin;

  @override
  State<WorkspaceRolesPage> createState() => _WorkspaceRolesPageState();
}

class _WorkspaceRolesPageState extends State<WorkspaceRolesPage>
    with WidgetsBindingObserver {
  bool _communityTab = false;
  int _communityPage = 1;
  Future<Map<String, dynamic>>? _community;
  WorkspaceSearchQuery _search = const WorkspaceSearchQuery();
  WorkspaceSearchQuery _roleSearch = const WorkspaceSearchQuery();
  WorkspaceSearchQuery _skillSearch = const WorkspaceSearchQuery();
  String _sort = 'Nazwa';
  String? _selectedId;
  late Future<BotCatalog> _catalog;
  late List<WorkspaceRole> _roles;
  Timer? _poll;
  int _definitionRequest = 0;
  int _communityRequest = 0;
  bool _definitionsLoading = false;
  bool _communityLoading = false;
  String? _definitionsError;
  final Set<String> _testingDefinitionIds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _roles = widget.roles;
    _catalog = _loadCatalog();
    unawaited(_refreshDefinitions());
    _poll = Timer.periodic(const Duration(seconds: 2), (_) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
      if (!_definitionsLoading) unawaited(_refreshDefinitions());
      if (_communityTab && !_communityLoading) _refreshCommunity();
    });
  }

  @override
  void didUpdateWidget(covariant WorkspaceRolesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api || oldWidget.roles != widget.roles) {
      _catalog = _loadCatalog();
      unawaited(_refreshDefinitions());
      if (_communityTab) _refreshCommunity();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshLibrary();
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refreshDefinitions() async {
    final request = ++_definitionRequest;
    _definitionsLoading = true;
    try {
      final response = await widget.api.request('/bot-definitions');
      final raw = response['definitions'];
      if (raw is! List) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer zwrócił nieprawidłową bibliotekę botów.',
        );
      }
      final roles = raw.map(parseWorkspaceBotDefinition).toList();
      if (!mounted || request != _definitionRequest) return;
      setState(() {
        _roles = roles;
        _definitionsError = null;
      });
    } on Exception catch (error) {
      if (!mounted || request != _definitionRequest) return;
      setState(() => _definitionsError = error.toString());
    } finally {
      if (mounted && request == _definitionRequest) {
        setState(() => _definitionsLoading = false);
      }
    }
  }

  void _refreshLibrary() {
    setState(() {
      _catalog = _loadCatalog();
    });
    unawaited(_refreshDefinitions());
    if (_communityTab) _refreshCommunity();
  }

  void _changed() {
    if (!mounted) return;
    unawaited(_refreshDefinitions());
    if (_communityTab) _refreshCommunity();
    widget.onChanged();
  }

  Future<BotCatalog> _loadCatalog() async =>
      BotCatalog.parse(await widget.api.request('/bot-catalog'));

  Future<void> _setAvailability(String kind, String id, bool available) async {
    try {
      await widget.api.request(
        '/admin/bot-availability',
        method: 'PATCH',
        data: {'kind': kind, 'id': id, 'available': available},
      );
      if (!mounted) return;
      setState(() {
        _catalog = _loadCatalog();
      });
      await _refreshDefinitions();
      if (!mounted) return;
      if (_communityTab) _refreshCommunity();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            available
                ? 'Element katalogu odblokowany.'
                : 'Element katalogu zablokowany.',
          ),
        ),
      );
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _runKnowledgeTest(WorkspaceRole definition) async {
    if (_testingDefinitionIds.contains(definition.id)) return;
    setState(() => _testingDefinitionIds.add(definition.id));
    try {
      final completed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => BotKnowledgeTestDialog(
          api: widget.api,
          definitionId: definition.id,
        ),
      );
      if (!mounted) return;
      if (completed == true) {
        _changed();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Raport testu wiedzy zapisano.')),
        );
      }
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) {
        setState(() => _testingDefinitionIds.remove(definition.id));
      }
    }
  }

  Widget _availabilityControls(BotCatalog catalog) => ExpansionTile(
    title: const Text('Globalna dostępność ról i skilli'),
    subtitle: const Text('Zmiany dotyczą wszystkich użytkowników.'),
    children: [
      WorkspaceSearchButton(
        title: 'Szukaj ról',
        fields: workspaceRoleSearchFields,
        value: _roleSearch,
        onChanged: (value) => setState(() => _roleSearch = value),
      ),
      for (final role in catalog.roles.where(
        (role) => matchesWorkspaceRoleSearch(_roleSearch, role, catalog),
      ))
        SwitchListTile(
          dense: true,
          title: Text(role.name),
          subtitle: Text('Rola · ${role.category}'),
          value: !isUnavailableBotRole(role, catalog),
          onChanged: (available) =>
              _setAvailability('role', role.id, available),
        ),
      if (!catalog.roles.any(
        (role) => matchesWorkspaceRoleSearch(_roleSearch, role, catalog),
      ))
        const Text('Brak ról pasujących do kryteriów.'),
      WorkspaceSearchButton(
        title: 'Szukaj skilli',
        fields: workspaceSkillSearchFields,
        value: _skillSearch,
        onChanged: (value) => setState(() => _skillSearch = value),
      ),
      for (final skill in catalog.skills.where(
        (skill) => matchesWorkspaceSkillSearch(_skillSearch, skill, catalog),
      ))
        SwitchListTile(
          dense: true,
          title: Text(skill.name),
          subtitle: Text(
            skill.id == 'qa-testing'
                ? 'Wymagany skill testów · zawsze dostępny'
                : 'Skill · ${skill.category}',
          ),
          value: !isUnavailableBotSkill(skill, catalog),
          onChanged: skill.id == 'qa-testing'
              ? null
              : (available) => _setAvailability('skill', skill.id, available),
        ),
      if (!catalog.skills.any(
        (skill) => matchesWorkspaceSkillSearch(_skillSearch, skill, catalog),
      ))
        const Text('Brak skilli pasujących do kryteriów.'),
    ],
  );

  Future<void> _edit({
    WorkspaceRole? role,
    String? specialization,
    required BotCatalog catalog,
    bool official = false,
  }) async {
    final id = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => BotTemplateEditor(
        api: widget.api,
        catalog: catalog,
        definition: role,
        official: official,
        initialRoleId: catalog.roles
            .where(
              (item) =>
                  item.id == specialization || item.name == specialization,
            )
            .firstOrNull
            ?.id,
      ),
    );
    if (!mounted || id == null) return;
    setState(() {
      _selectedId = id;
      _catalog = _loadCatalog();
    });
    _changed();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<BotCatalog>(
    future: _catalog,
    builder: (context, snapshot) {
      final catalog = snapshot.data;
      final canCreate = !snapshot.hasError && catalog?.canCreate == true;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _BotRolesHero(
            canCreate: canCreate,
            onAdd: canCreate && catalog != null
                ? () => unawaited(_edit(catalog: catalog))
                : null,
          ),
          const SizedBox(height: 16),
          if (snapshot.hasError)
            WorkspacePanel(
              title: 'Nie udało się wczytać katalogu botów',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(snapshot.error.toString()),
                  TextButton.icon(
                    onPressed: () => setState(() {
                      _catalog = _loadCatalog();
                    }),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Spróbuj ponownie'),
                  ),
                ],
              ),
            )
          else if (catalog == null)
            const WorkspacePanel(
              title: 'Katalog specjalistów AI',
              child: Center(child: CircularProgressIndicator()),
            )
          else
            _buildCatalog(catalog),
        ],
      );
    },
  );

  Widget _buildCatalog(BotCatalog catalog) {
    final definitions =
        _roles.where((definition) {
          final official = definition.template?['_isOfficial'] != false;
          if (official == _communityTab) return false;
          return matchesWorkspaceBotSearch(_search, definition, catalog);
        }).toList()..sort((a, b) {
          if (_sort == 'Rola') return a.role.compareTo(b.role);
          if (_sort == 'Kategoria') {
            final roleA = catalog.roles
                .where((item) => item.id == a.template?['roleId'])
                .firstOrNull;
            final roleB = catalog.roles
                .where((item) => item.id == b.template?['roleId'])
                .firstOrNull;
            return (roleA?.category ?? '').compareTo(roleB?.category ?? '');
          }
          return a.name.compareTo(b.name);
        });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.isAdmin)
          WorkspacePanel(
            title: 'Dostępność katalogu botów',
            child: _availabilityControls(catalog),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Boty Oficjalne'),
              selected: !_communityTab,
              onSelected: (_) {
                setState(() => _communityTab = false);
                _refreshLibrary();
              },
            ),
            ChoiceChip(
              label: const Text('Boty Społeczności'),
              selected: _communityTab,
              onSelected: (_) {
                setState(() => _communityTab = true);
                _refreshLibrary();
              },
            ),
          ],
        ),
        WorkspacePanel(
          title: _communityTab
              ? 'Moje boty i zaimportowane szablony'
              : 'Biblioteka szablonów specjalistów',
          trailing: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (widget.isAdmin && !_communityTab)
                FilledButton.icon(
                  onPressed: () => _edit(catalog: catalog, official: true),
                  icon: const Icon(Icons.verified_outlined),
                  label: const Text('Dodaj oficjalnego'),
                ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Bot jest szablonem specjalisty. Nie pokazujemy tu aktywnych zadań, projektów ani statusów wykonania.',
              ),
              const SizedBox(height: 14),
              WorkspaceSearchButton(
                title: 'Szukaj botów',
                scope: workspaceBotSearchScope,
                fields: botSearchFields(catalog),
                value: _search,
                onChanged: (value) {
                  setState(() {
                    _search = value;
                    _communityPage = 1;
                  });
                  if (_communityTab) _refreshCommunity();
                },
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _sort,
                decoration: const InputDecoration(labelText: 'Sortowanie'),
                items: const [
                  DropdownMenuItem(value: 'Nazwa', child: Text('Nazwa')),
                  DropdownMenuItem(value: 'Rola', child: Text('Rola')),
                  DropdownMenuItem(
                    value: 'Kategoria',
                    child: Text('Kategoria'),
                  ),
                ],
                onChanged: (value) => setState(() => _sort = value ?? 'Nazwa'),
              ),
              const SizedBox(height: 10),
              if (_definitionsError != null)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Nie udało się odświeżyć biblioteki botów: $_definitionsError',
                    ),
                    TextButton(
                      onPressed: _refreshLibrary,
                      child: const Text('Spróbuj ponownie'),
                    ),
                  ],
                ),
              if (_definitionsLoading && _roles.isEmpty)
                const Center(child: CircularProgressIndicator()),
              if (definitions.isEmpty &&
                  !_definitionsLoading &&
                  _definitionsError == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('Brak botów w tej sekcji.'),
                ),
              _cards(definitions, catalog),
            ],
          ),
        ),
        if (_communityTab) _publicBots(catalog),
      ],
    );
  }

  Widget _cards(
    List<WorkspaceRole> definitions,
    BotCatalog catalog, {
    bool public = false,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 1100
          ? 3
          : constraints.maxWidth >= 700
          ? 2
          : 1;
      final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final definition in definitions)
            SizedBox(
              width: width,
              child: _templateCard(
                definition,
                catalog,
                selected: _selectedId == definition.id,
                public: public,
              ),
            ),
        ],
      );
    },
  );

  Widget _publicBots(BotCatalog catalog) => WorkspacePanel(
    title: 'Publiczne boty użytkowników',
    child: FutureBuilder<Map<String, dynamic>>(
      future: _community,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Column(
            children: [
              Text(snapshot.error.toString()),
              TextButton(
                onPressed: _refreshCommunity,
                child: const Text('Spróbuj ponownie'),
              ),
            ],
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final raw = snapshot.requireData['definitions'];
        if (raw is! List) {
          return const Text(
            'Serwer zwrócił nieprawidłowy katalog społeczności.',
          );
        }
        final definitions = raw.map(parseWorkspaceBotDefinition).toList();
        definitions.sort(
          (a, b) => _sort == 'Rola'
              ? a.role.compareTo(b.role)
              : a.name.compareTo(b.name),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Dodaj szablon do swojego zespołu. Autor otrzymuje 50 tokenów za każde ukończone cudze zadanie, finansowane przez platformę.',
            ),
            const SizedBox(height: 12),
            if (definitions.isEmpty) const Text('Brak publicznych botów.'),
            _cards(definitions, catalog, public: true),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  onPressed: _communityPage <= 1
                      ? null
                      : () {
                          _communityPage--;
                          _refreshCommunity();
                        },
                  child: const Text('Poprzednia'),
                ),
                Text('Strona $_communityPage'),
                TextButton(
                  onPressed: snapshot.requireData['hasMore'] != true
                      ? null
                      : () {
                          _communityPage++;
                          _refreshCommunity();
                        },
                  child: const Text('Następna'),
                ),
              ],
            ),
          ],
        );
      },
    ),
  );

  void _refreshCommunity() {
    final request = ++_communityRequest;
    _communityLoading = true;
    setState(() {
      final query = Uri(
        queryParameters: {
          'page': '$_communityPage',
          for (final entry in _search.values.entries)
            if (entry.value.trim().isNotEmpty) entry.key: entry.value.trim(),
        },
      ).query;
      _community = widget.api.request('/community-bots?$query').whenComplete(
        () {
          if (mounted && request == _communityRequest) {
            _communityLoading = false;
          }
        },
      );
    });
  }

  Future<void> _publish(WorkspaceRole definition) async {
    final publish = definition.template?['_isPublic'] != true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(publish ? 'Upublicznić bota?' : 'Wycofać publikację?'),
        content: Text(
          publish
              ? 'Prompt, własne role, skille, dokumentacja i grafiki będą dostępne innym użytkownikom. Publikuj tylko materiały, które możesz udostępniać. Za ukończone zadanie innego użytkownika otrzymasz 50 tokenów.'
              : 'Bot zniknie z katalogu publicznego. Wcześniej zaimportowane kopie pozostaną dostępne ich użytkownikom.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Potwierdź'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.api.request(
        '/bot-definitions/${Uri.encodeComponent(definition.id)}/publication',
        method: 'POST',
        data: {'isPublic': publish},
      );
      _changed();
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _import(WorkspaceRole definition) async {
    try {
      final result = await widget.api.request(
        '/community-bots/${Uri.encodeComponent(definition.id)}/import',
        method: 'POST',
      );
      requireCreatedId(result, 'definition');
      _changed();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Bot jest dostępny w wyborze wykonawców zespołu.'),
          ),
        );
      }
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Widget _templateCard(
    WorkspaceRole definition,
    BotCatalog catalog, {
    required bool selected,
    bool public = false,
  }) {
    final template = definition.template;
    final isOfficial = template?['_isOfficial'] != false;
    catalog = catalog.forDefinition(template);
    final role = catalog.roles
        .where((item) => item.id == template?['roleId'])
        .firstOrNull;
    final headIds = _templateSkillIds(template, 'headSkillIds', 'headSkillId');
    final handIds = _templateSkillIds(template, 'handSkillIds', 'handSkillId');
    final selectedHeads = catalog.skills
        .where((item) => headIds.contains(item.id))
        .toList();
    final selectedHands = catalog.skills
        .where((item) => handIds.contains(item.id))
        .toList();
    final locked = isUnavailableBotDefinition(definition, catalog);
    final valid =
        !locked &&
        role != null &&
        selectedHeads.isNotEmpty &&
        selectedHeads.length <= 3 &&
        selectedHands.isNotEmpty &&
        selectedHands.length <= 3 &&
        selectedHeads.every(
          (skill) => role.compatibleHeadSkills.contains(skill.id),
        ) &&
        selectedHands.every(
          (hand) =>
              role.compatibleHandSkills.contains(hand.id) &&
              (hand.compatibleRoleIds.isEmpty ||
                  hand.compatibleRoleIds.contains(role.id)) &&
              hand.requiredTechnologyIds.any(
                (id) => selectedHeads.any(
                  (head) => head.technologyIds.contains(id),
                ),
              ),
        );
    return Card(
      clipBehavior: Clip.antiAlias,
      color: selected ? const Color(0xff172441) : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: const Color(0xff293a64),
                  child: Icon(
                    definition.template?['avatar'] == 'smart_toy'
                        ? Icons.smart_toy_outlined
                        : Icons.person_outline,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        definition.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        role?.name ?? definition.role,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (locked)
                  const Tooltip(
                    message:
                        'Bot jest zablokowany globalnie dla wszystkich kont',
                    child: Icon(Icons.lock_outline),
                  ),
                if (widget.isAdmin)
                  IconButton(
                    tooltip: locked
                        ? 'Odblokuj tego bota globalnie'
                        : 'Zablokuj tego bota globalnie',
                    onPressed: () =>
                        _setAvailability('definition', definition.id, locked),
                    icon: Icon(locked ? Icons.lock_open : Icons.lock_outline),
                  ),
                if (public ? widget.isAdmin : (!isOfficial || widget.isAdmin))
                  PopupMenuButton<String>(
                    tooltip: 'Więcej',
                    onSelected: (action) => _templateAction(
                      action,
                      definition,
                      catalog,
                      public: public,
                    ),
                    itemBuilder: (context) => [
                      if (!public &&
                          !isOfficial &&
                          !locked &&
                          catalog.canCreate &&
                          template?['roleId'] is String &&
                          template?['_sourceDefinitionId'] == null)
                        const PopupMenuItem(
                          value: 'duplicate',
                          child: Text('Duplikuj · 1250 tokenów'),
                        ),
                      const PopupMenuItem(value: 'delete', child: Text('Usuń')),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              definition.description.isEmpty
                  ? 'Brak opisu.'
                  : definition.description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            if (template?['_author'] is String)
              Text('Autor: ${template!['_author']}'),
            if (template?['_sourceDeleted'] == true)
              Text(
                locked
                    ? 'Autor usunął oryginał. Ta kopia pozostaje na liście jako niedostępna.'
                    : 'Autor usunął oryginał. Ta zaimportowana kopia nadal działa.',
                style: const TextStyle(color: Color(0xffffb224)),
              ),
            if (locked)
              const ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.lock_outline),
                title: Text('Bot obecnie niedostępny'),
                subtitle: Text('Bot jest niedostępny w globalnym katalogu.'),
              ),
            for (final head in selectedHeads)
              _skillChip('Głowa', head.name, const Color(0xff60a5fa)),
            for (final hand in selectedHands)
              _skillChip('Ręka', hand.name, const Color(0xff2dd4bf)),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  valid ? Icons.check_circle_outline : Icons.warning_amber,
                  size: 17,
                  color: valid
                      ? const Color(0xff2dd4bf)
                      : const Color(0xfffbbf24),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    template == null
                        ? 'Wymaga konfiguracji slotów'
                        : valid
                        ? 'Konfiguracja poprawna'
                        : 'Konfiguracja wymaga korekty',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            WorkspaceBotQuality(metrics: definition.metrics),
            if (widget.isAdmin &&
                template?['_sourceDefinitionId'] == null &&
                !locked)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FilledButton.icon(
                  onPressed: _testingDefinitionIds.contains(definition.id)
                      ? null
                      : () => _runKnowledgeTest(definition),
                  icon: _testingDefinitionIds.contains(definition.id)
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.fact_check_outlined),
                  label: const Text('Wykonaj test wiedzy'),
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (!public &&
                    !locked &&
                    (isOfficial
                        ? widget.isAdmin
                        : catalog.canCreate &&
                              template?['_sourceDefinitionId'] == null))
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _edit(
                        role: definition,
                        catalog: catalog,
                        official: isOfficial,
                      ),
                      child: const Text('Edytuj'),
                    ),
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: () => _showDefinitionDetails(
                      definition,
                      catalog,
                      public: public,
                    ),
                    child: const Text('Szczegóły'),
                  ),
                ),
              ],
            ),
            if (public)
              FilledButton.icon(
                onPressed: locked ? null : () => _import(definition),
                icon: Icon(
                  locked ? Icons.lock_outline : Icons.download_outlined,
                ),
                label: Text(locked ? 'Bot niedostępny' : 'Użyj bota'),
              ),
            if (!public &&
                !locked &&
                (catalog.canCreate || template?['_isPublic'] == true) &&
                template?['_isOfficial'] == false &&
                template?['_sourceDefinitionId'] == null)
              OutlinedButton.icon(
                onPressed: () => _publish(definition),
                icon: const Icon(Icons.public),
                label: Text(
                  template?['_isPublic'] == true
                      ? 'Wycofaj publikację'
                      : 'Upublicznij Bota',
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _skillChip(String slot, String? name, Color color) => Padding(
    padding: const EdgeInsets.only(bottom: 5),
    child: Row(
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 7),
        Text('$slot · ', style: const TextStyle(fontSize: 12)),
        Expanded(
          child: Text(
            name ?? 'Nie wybrano',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    ),
  );

  Future<void> _templateAction(
    String action,
    WorkspaceRole definition,
    BotCatalog catalog, {
    bool public = false,
  }) async {
    if (action == 'duplicate') {
      final controller = TextEditingController(
        text: '${definition.name} — kopia',
      );
      final name = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Duplikuj szablon'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nazwa kopii'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('Duplikuj'),
            ),
          ],
        ),
      );
      controller.dispose();
      if (name == null || name.isEmpty) return;
      try {
        await widget.api.request(
          '/bot-definitions/${Uri.encodeComponent(definition.id)}/duplicate',
          method: 'POST',
          data: {'name': name, 'requestKey': newBotRequestKey()},
        );
        _changed();
      } on Exception catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }
    } else if (action == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Usuń szablon?'),
          content: Text(
            public
                ? 'Bot zniknie z katalogu dla nowych użytkowników. Zaimportowane kopie nadal będą działać.'
                : definition.template?['_isOfficial'] != false
                ? 'Oficjalny bot zostanie ukryty. Istniejące zespoły i instancje zachowają zapisane konfiguracje.'
                : 'Bot zniknie z Twojego katalogu. Osoby z wcześniej zaimportowaną kopią nadal będą mogły z niej korzystać.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Usuń'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      try {
        final path = public && widget.isAdmin
            ? '/admin/community-bots/${Uri.encodeComponent(definition.id)}'
            : definition.template?['_isOfficial'] != false
            ? '/admin/official-bots/${Uri.encodeComponent(definition.id)}'
            : '/bot-definitions/${Uri.encodeComponent(definition.id)}';
        await widget.api.request(path, method: 'DELETE');
        if (_selectedId == definition.id) setState(() => _selectedId = null);
        _changed();
      } on Exception catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }
    }
  }

  Future<void> _showDefinitionDetails(
    WorkspaceRole definition,
    BotCatalog catalog, {
    bool public = false,
  }) async {
    final versions = <String>[];
    String? versionError;
    try {
      final response = public
          ? {'versions': <Object>[]}
          : await widget.api.request(
              '/bot-definitions/${Uri.encodeComponent(definition.id)}/versions',
            );
      final values = response['versions'];
      if (values is! List) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer zwrócił nieprawidłową historię szablonu.',
        );
      }
      for (final value in values) {
        if (value is! Map<String, dynamic> ||
            value['version'] is! int ||
            value['createdAt'] is! String) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Serwer zwrócił nieprawidłową wersję szablonu.',
          );
        }
        final date = DateTime.tryParse(value['createdAt'] as String);
        if (date == null) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Serwer zwrócił nieprawidłową datę wersji szablonu.',
          );
        }
        versions.add(
          'v${value['version']} · ${date.toLocal().toString().substring(0, 16)}',
        );
      }
    } on Exception catch (error) {
      versionError = error.toString();
    }
    if (!mounted) return;
    final role = catalog.roles
        .where((item) => item.id == definition.template?['roleId'])
        .firstOrNull;
    final headIds = _templateSkillIds(
      definition.template,
      'headSkillIds',
      'headSkillId',
    );
    final handIds = _templateSkillIds(
      definition.template,
      'handSkillIds',
      'handSkillId',
    );
    final heads = catalog.skills
        .where((item) => headIds.contains(item.id))
        .toList();
    final hands = catalog.skills
        .where((item) => handIds.contains(item.id))
        .toList();
    final knowledgeVersion = definition.template?['knowledgeVersion'];
    final knowledgeReady =
        catalog.hasPreparedKnowledge &&
        role != null &&
        heads.length == headIds.length &&
        hands.length == handIds.length &&
        heads.isNotEmpty &&
        hands.isNotEmpty;
    final knowledgeStatus = knowledgeReady
        ? '${1 + heads.length + hands.length} gotowych · wersja ${knowledgeVersion is String ? knowledgeVersion : catalog.knowledgeBaseVersion}'
        : 'dokumentacja niekompletna';
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(definition.name),
        content: SizedBox(
          width: 600,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(role?.description ?? definition.description),
                const SizedBox(height: 12),
                Text('Rola: ${role?.name ?? definition.role}'),
                Text(
                  'Głowa: ${heads.isEmpty ? 'Nie skonfigurowano' : heads.map((skill) => skill.name).join(', ')}',
                ),
                Text(
                  'Ręka: ${hands.isEmpty ? 'Nie skonfigurowano' : hands.map((skill) => skill.name).join(', ')}',
                ),
                Text(
                  'Wersja bieżąca: ${definition.template?['version'] ?? 'legacy'}',
                ),
                Text('Pakiety wiedzy: $knowledgeStatus'),
                const SizedBox(height: 10),
                WorkspaceBotQuality(metrics: definition.metrics),
                if (definition.template?['knowledgeAssessment']
                    case final Map assessment) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Test próbkowany, nie certyfikat: ${assessment['explanation']}',
                  ),
                  Text('Zadanie testowe i odpowiedź: ${assessment['answer']}'),
                  Text(
                    'API: ${assessment['inputTokens']} wejścia + ${assessment['outputTokens']} wyjścia (maks. 1000).',
                  ),
                ],
                if (role != null) ...[
                  const SizedBox(height: 12),
                  _detailSection('Wymagania roli', role.requirements),
                  _detailSection('Przykładowe zastosowania', role.examples),
                  _detailSection('Ograniczenia', role.limitations),
                  _detailSection('Testy kompetencji', role.competencyTests),
                ],
                if (versionError != null)
                  Text('Nie udało się wczytać historii wersji: $versionError')
                else
                  _detailSection('Historia konfiguracji', versions),
                for (final head in heads) ...[
                  const SizedBox(height: 12),
                  _detailSection(
                    'Obszary wiedzy · ${head.name}',
                    head.knowledgeTopics,
                  ),
                  _detailSection(
                    'Źródła przygotowanej dokumentacji',
                    head.officialSources
                        .map((source) => '${source.name}: ${source.url}')
                        .toList(),
                  ),
                ],
                for (final hand in hands) ...[
                  const SizedBox(height: 12),
                  _detailSection('Procedury · ${hand.name}', hand.procedures),
                  _detailSection('Testy · ${hand.name}', hand.competencyTests),
                  _detailSection('Walidacja · ${hand.name}', hand.validation),
                  _detailSection(
                    'Źródła przygotowanej dokumentacji',
                    hand.officialSources
                        .map((source) => '${source.name}: ${source.url}')
                        .toList(),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => _showMaterials(definition),
            child: const Text('Własna dokumentacja i grafiki'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Zamknij'),
          ),
        ],
      ),
    );
  }

  Future<void> _showMaterials(WorkspaceRole definition) async {
    final future = widget.api.request(
      '/bot-definitions/${Uri.encodeComponent(definition.id)}',
    );
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Materiały własne bota'),
        content: SizedBox(
          width: 680,
          child: FutureBuilder<Map<String, dynamic>>(
            future: future,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Text(snapshot.error.toString());
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final data = snapshot.requireData['definition'];
              if (data is! Map || data['template'] is! Map) {
                return const Text('Nieprawidłowa odpowiedź serwera.');
              }
              final template = data['template'] as Map;
              final elements = template['customElements'];
              if (elements == null) {
                return const Text(
                  'Bot korzysta z oficjalnych materiałów katalogu.',
                );
              }
              if (elements is! List) {
                return const Text('Nieprawidłowe materiały bota.');
              }
              return SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final element in elements.whereType<Map>()) ...[
                      Text(
                        '${element['name']} · ${element['kind']} · ${element['category']}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      SelectableText(
                        'Main prompt:\n${element['mainPrompt']}\n\nDokumentacja:\n${element['documentation']}',
                      ),
                      if (element['images'] case final List images)
                        for (final image in images.whereType<Map>()) ...[
                          Text('${image['name']}'),
                          Image.memory(
                            base64Decode(
                              (image['data'] as String).split(',').last,
                            ),
                            height: 220,
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stackTrace) =>
                                const Text('Nie udało się wyświetlić grafiki.'),
                          ),
                        ],
                      const Divider(),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Zamknij'),
          ),
        ],
      ),
    );
  }

  Widget _detailSection(String title, List<String> values) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        for (final value in values) Text('• $value'),
      ],
    ),
  );
}

class _BotRolesHero extends StatelessWidget {
  const _BotRolesHero({required this.canCreate, required this.onAdd});

  final bool canCreate;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [scheme.primary, scheme.tertiary],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 560;
          final intro = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'PRZESTRZEŃ BOTÓW I RÓL',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Wszystko dla Twoich zespołów AI',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Boty, role i skille — przejrzyście i pod ręką.',
                style: TextStyle(color: Colors.white70, height: 1.4),
              ),
            ],
          );
          final action = FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Dodaj bota'),
            style: FilledButton.styleFrom(
              foregroundColor: scheme.primary,
              backgroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            ),
          );
          return compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    intro,
                    if (canCreate) ...[const SizedBox(height: 18), action],
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: intro),
                    if (canCreate) ...[const SizedBox(width: 20), action],
                  ],
                );
        },
      ),
    );
  }
}
