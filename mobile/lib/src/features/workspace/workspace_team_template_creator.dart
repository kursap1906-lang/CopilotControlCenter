import 'package:flutter/material.dart';

import '../../core/api.dart';
import 'bot_catalog.dart';
import 'workspace_data.dart';
import 'workspace_shell.dart';
import 'workspace_search.dart';
import 'workspace_bot_search.dart';
import 'workspace_bot_quality.dart';

class WorkspaceTeamTemplateCreator extends StatefulWidget {
  const WorkspaceTeamTemplateCreator({
    required this.data,
    required this.api,
    required this.botCatalog,
    required this.onChanged,
    required this.onSaved,
    required this.onCancel,
    this.team,
    this.recommendedName,
    this.recommendedDescription,
    this.recommendedBotIds = const [],
    super.key,
  });

  final WorkspaceData data;
  final ApiClient api;
  final BotCatalog? botCatalog;
  final VoidCallback onChanged;
  final ValueChanged<String> onSaved;
  final VoidCallback onCancel;
  final WorkspaceTeam? team;
  final String? recommendedName;
  final String? recommendedDescription;
  final List<String> recommendedBotIds;

  @override
  State<WorkspaceTeamTemplateCreator> createState() =>
      _WorkspaceTeamTemplateCreatorState();
}

class _WorkspaceTeamTemplateCreatorState
    extends State<WorkspaceTeamTemplateCreator> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _selectedBotIds = <String>{};
  final _initialBotIds = <String>{};
  bool _saving = false;
  bool _communityBots = false;
  WorkspaceSearchQuery _search = const WorkspaceSearchQuery();
  String? _error;

  @override
  void initState() {
    super.initState();
    final team = widget.team;
    if (team == null) {
      _name.text = widget.recommendedName ?? '';
      _description.text = widget.recommendedDescription ?? '';
      _selectedBotIds.addAll(widget.recommendedBotIds);
      return;
    }
    _name.text = team.name;
    _description.text = team.description;
    final ids = team.projectId == null
        ? team.templateBotIds
        : team.members
              .map((member) => member.definitionId)
              .whereType<String>()
              .toList();
    _selectedBotIds.addAll(ids);
    _initialBotIds.addAll(ids);
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  List<WorkspaceRole> get _visibleRoles {
    return widget.data.roles.where((role) {
      final official = role.template?['_isOfficial'] != false;
      if (official == _communityBots && !_selectedBotIds.contains(role.id)) {
        return false;
      }
      return matchesWorkspaceBotSearch(_search, role, widget.botCatalog);
    }).toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  bool get _botSelectionChanged =>
      _initialBotIds.difference(_selectedBotIds).isNotEmpty ||
      _selectedBotIds.difference(_initialBotIds).isNotEmpty;

  WorkspaceMember? _memberFor(String definitionId) => widget.team?.members
      .where((member) => member.definitionId == definitionId)
      .firstOrNull;

  Future<void> _toggleBot(WorkspaceRole role) async {
    final selected = _selectedBotIds.contains(role.id);
    final team = widget.team;
    if (team?.isWorking == true) {
      setState(
        () => _error = 'Zespół wykonuje pracę. Zmiana botów będzie możliwa po jej zakończeniu.',
      );
      return;
    }
    if (!selected && isUnavailableBotDefinition(role, widget.botCatalog)) {
      setState(() => _error = 'Ten bot jest obecnie niedostępny.');
      return;
    }
    if (!selected && _selectedBotIds.length >= 19) {
      setState(
        () => _error = 'Zespół może mieć maksymalnie 19 botów wykonawczych.',
      );
      return;
    }
    if (team?.projectId != null) {
      final member = _memberFor(role.id);
      if (selected && member == null) {
        setState(() => _error = 'Nie znaleziono instancji bota w tym zespole.');
        return;
      }
      if (selected &&
          (widget.data.mandatoryLeaderBotIds.contains(member!.botId) ||
              member.status != 'IDLE')) {
        setState(
          () => _error =
              'Nie można odłączyć lidera ani bota, który nie jest bezczynny.',
        );
        return;
      }
      setState(() {
        _saving = true;
        _error = null;
      });
      try {
        final response = await widget.api.request(
          selected
              ? '/workspace/teams/${Uri.encodeComponent(team!.id)}/members/${Uri.encodeComponent(member!.id)}'
              : '/workspace/teams/${Uri.encodeComponent(team!.id)}/members',
          method: selected ? 'DELETE' : 'POST',
          data: selected ? null : {'definitionId': role.id},
        );
        if (!selected) requireCreatedId(response, 'member');
        if (!mounted) return;
        setState(() {
          if (selected) {
            _selectedBotIds.remove(role.id);
          } else {
            _selectedBotIds.add(role.id);
          }
          _error = null;
        });
        widget.onChanged();
      } on Exception catch (error) {
        if (mounted) setState(() => _error = error.toString());
      } finally {
        if (mounted) setState(() => _saving = false);
      }
      return;
    }
    setState(() {
      if (selected) {
        _selectedBotIds.remove(role.id);
      } else {
        _selectedBotIds.add(role.id);
      }
      _error = null;
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty ||
        name.length > 100 ||
        _description.text.trim().length > 2000) {
      setState(
        () => _error =
            'Podaj nazwę zespołu (do 100 znaków) i opis do 2000 znaków.',
      );
      return;
    }
    if (widget.team == null && _selectedBotIds.isEmpty) {
      setState(() => _error = 'Wybierz przynajmniej jednego bota do szablonu.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final team = widget.team;
      late final String id;
      if (team == null) {
        final response = await widget.api.request(
          '/workspace/teams',
          method: 'POST',
          data: {
            'name': name,
            'description': _description.text.trim(),
            'members': [
              for (final definitionId in _selectedBotIds)
                {'definitionId': definitionId},
            ],
          },
        );
        id = requireCreatedId(response, 'team');
      } else {
        final data = <String, dynamic>{
          'name': name,
          'description': _description.text.trim(),
          if (team.projectId == null && _botSelectionChanged)
            'botDefinitionIds': _selectedBotIds.toList(),
        };
        await widget.api.request(
          '/workspace/teams/${Uri.encodeComponent(team.id)}',
          method: 'PATCH',
          data: data,
        );
        id = team.id;
      }
      if (mounted) widget.onSaved(id);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: WorkspacePanel(
      title: widget.team == null ? 'Nowy szablon zespołu' : 'Edytuj zespół',
      trailing: TextButton(
        onPressed: _saving ? null : widget.onCancel,
        child: const Text('Anuluj'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WorkspaceTextField(
            controller: _name,
            label: 'Nazwa zespołu',
            maxLength: 100,
            isRequired: true,
            enabled: !_saving,
          ),
          WorkspaceTextField(
            controller: _description,
            label: 'Opis zespołu',
            maxLength: 2000,
            lines: 2,
            enabled: !_saving,
          ),
          if (widget.team == null ||
              (widget.team!.projectId == null &&
                  widget.team!.leaderProvider == 'OPENAI')) ...[
            const SizedBox(height: 8),
            const Card(
              child: ListTile(
                leading: Icon(Icons.auto_awesome_outlined),
                title: Text('Lider OpenRouter dodawany automatycznie'),
                subtitle: Text(
                  'Lider jest częścią zespołu od momentu utworzenia. Dostęp do repozytorium zostanie powiązany po dodaniu zespołu do projektu.',
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            widget.team == null ? 'Boty szablonu' : 'Skład zespołu',
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            widget.team == null
                ? 'Przypisz boty do zespołu. Repozytorium, dokumentację, Road Mapę i zadania skonfigurujesz później w projekcie.'
                : widget.team!.projectId == null
                ? 'Zmień nazwę, opis i skład szablonu. Zapisz zmiany przyciskiem poniżej.'
                : 'Nazwę i opis zapisz poniżej. Zmiany składu botów zapisują się od razu i są zablokowane podczas pracy zespołu.',
          ),
          const SizedBox(height: 12),
          if (widget.team?.isWorking == true)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: const ListTile(
                leading: Icon(Icons.lock_clock_outlined),
                title: Text('Zespół aktualnie pracuje'),
                subtitle: Text(
                  'Możesz zmienić nazwę i opis. Skład botów będzie dostępny po zakończeniu pracy.',
                ),
              ),
            ),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                avatar: const Icon(Icons.verified_outlined, size: 18),
                label: const Text('Oficjalne boty'),
                selected: !_communityBots,
                onSelected: _saving
                    ? null
                    : (_) => setState(() => _communityBots = false),
              ),
              ChoiceChip(
                avatar: const Icon(Icons.people_outline, size: 18),
                label: const Text('Boty społeczności'),
                selected: _communityBots,
                onSelected: _saving
                    ? null
                    : (_) => setState(() => _communityBots = true),
              ),
            ],
          ),
          const SizedBox(height: 10),
          WorkspaceSearchButton(
            title: 'Szukaj botów',
            scope: workspaceBotSearchScope,
            fields: botSearchFields(widget.botCatalog),
            value: _search,
            enabled: !_saving,
            onChanged: (value) => setState(() => _search = value),
          ),
          const SizedBox(height: 12),
          if (widget.data.roles.isEmpty)
            const Text(
              'Nie masz jeszcze dostępnych botów. Utwórz je w zakładce Boty i role.',
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final roles = _visibleRoles;
              final columns = constraints.maxWidth >= 900
                  ? 3
                  : constraints.maxWidth >= 520
                  ? 2
                  : 1;
              const spacing = 12.0;
              final width =
                  (constraints.maxWidth - spacing * (columns - 1)) / columns;
              if (roles.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    _communityBots
                        ? 'Brak botów społeczności pasujących do wyszukiwania.'
                        : 'Brak oficjalnych botów pasujących do wyszukiwania.',
                  ),
                );
              }
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final role in roles)
                    SizedBox(
                      width: width,
                      child: _BotTemplateTile(
                        role: role,
                        selected: _selectedBotIds.contains(role.id),
                        unavailable: isUnavailableBotDefinition(
                          role,
                          widget.botCatalog,
                        ),
                        enabled:
                            !_saving &&
                            widget.team?.isWorking != true &&
                            (_selectedBotIds.contains(role.id) ||
                                !isUnavailableBotDefinition(
                                  role,
                                  widget.botCatalog,
                                )) &&
                            (_selectedBotIds.contains(role.id) ||
                                _selectedBotIds.length < 19),
                        onTap: () => _toggleBot(role),
                      ),
                    ),
                ],
              );
            },
          ),
          if (_selectedBotIds.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Wybrano botów: ${_selectedBotIds.length} / 19'),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed:
                  _saving || (widget.team == null && widget.data.roles.isEmpty)
                  ? null
                  : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(
                widget.team == null ? 'Zapisz szablon' : 'Zapisz zmiany',
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _BotTemplateTile extends StatelessWidget {
  const _BotTemplateTile({
    required this.role,
    required this.selected,
    required this.unavailable,
    required this.enabled,
    required this.onTap,
  });

  final WorkspaceRole role;
  final bool selected;
  final bool unavailable;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: selected ? scheme.primaryContainer.withValues(alpha: .55) : null,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: scheme.primary.withValues(alpha: .1),
                    child: Icon(
                      Icons.smart_toy_outlined,
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          role.name,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(role.role),
                        const SizedBox(height: 4),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(
                              role.template?['_isOfficial'] == false
                                  ? 'Społecznościowy'
                                  : 'Oficjalny',
                            ),
                          ),
                        ),
                        if (role.description.isNotEmpty)
                          Text(
                            role.description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (unavailable) ...[
                        Tooltip(
                          message: 'Bot zablokowany w globalnym katalogu',
                          child: Icon(
                            Icons.lock_outline,
                            color: scheme.error,
                            semanticLabel: 'Bot zablokowany',
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Icon(
                        selected
                            ? Icons.check_circle
                            : Icons.add_circle_outline,
                        color: selected ? scheme.primary : scheme.outline,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              WorkspaceBotQuality(metrics: role.metrics),
            ],
          ),
        ),
      ),
    );
  }
}
