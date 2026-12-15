import 'package:flutter/material.dart';

import '../../core/api.dart';
import 'demo_collaboration.dart';
import 'workspace_data.dart';
import 'workspace_status.dart';
import 'workspace_files_panel.dart';
import 'workspace_projects_page.dart';
import 'workspace_shell.dart';
import 'workspace_search.dart';
import 'workspace_team_search.dart';
import 'workspace_bot_search.dart';
import 'workspace_bot_quality.dart';
import 'workspace_team_activity.dart';
import 'workspace_roadmap.dart';
import 'workspace_analysis.dart';
import 'bot_catalog.dart';
import 'workspace_team_template_creator.dart';
import 'workspace_project_brief_background.dart';
import 'workspace_project_brief_generator.dart';

class WorkspaceTeamsPage extends StatefulWidget {
  const WorkspaceTeamsPage({
    required this.data,
    required this.accounts,
    required this.api,
    required this.onChanged,
    this.initialTeamId,
    this.onTeamSelected,
    this.onProjectBriefGenerationChanged,
    super.key,
  });

  final WorkspaceData data;
  final List<WorkspaceAccount> accounts;
  final ApiClient api;
  final VoidCallback onChanged;
  final String? initialTeamId;
  final ValueChanged<String?>? onTeamSelected;
  final Future<void> Function(WorkspaceProjectBriefGeneration?)?
  onProjectBriefGenerationChanged;

  @override
  State<WorkspaceTeamsPage> createState() => _WorkspaceTeamsPageState();
}

class _WorkspaceTeamsPageState extends State<WorkspaceTeamsPage> {
  late String? _selectedId = widget.initialTeamId;
  bool _creating = false;
  String? _editingTeamId;
  BotCatalog? _botCatalog;
  WorkspaceSearchQuery _teamSearch = const WorkspaceSearchQuery();

  @override
  void initState() {
    super.initState();
    _loadBotCatalog();
  }

  Future<void> _loadBotCatalog() async {
    try {
      final catalog = BotCatalog.parse(
        await widget.api.request('/bot-catalog'),
      );
      if (mounted) setState(() => _botCatalog = catalog);
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Nie udało się wczytać dostępności botów: $error'),
          ),
        );
      }
    }
  }

  void _openTeam(WorkspaceTeam team) {
    setState(() {
      _selectedId = team.id;
    });
    widget.onTeamSelected?.call(team.id);
  }

  Future<void> _deleteTeam(WorkspaceTeam team) async {
    if (team.isWorking) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Zatrzymaj wszystkie zadania zespołu przed jego usunięciem.',
          ),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usuń zespół?'),
        content: Text(
          'Zespół „${team.name}” zostanie ukryty. Historia i zapisane zadania pozostaną zachowane.',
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
    if (confirmed != true || !mounted) return;
    try {
      await widget.api.request(
        '/workspace/teams/${Uri.encodeComponent(team.id)}',
        method: 'DELETE',
      );
      if (_selectedId == team.id) {
        setState(() => _selectedId = null);
        widget.onTeamSelected?.call(null);
      }
      widget.onChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Zespół został ukryty. Historia zachowana.'),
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

  @override
  void didUpdateWidget(covariant WorkspaceTeamsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api) _loadBotCatalog();
    if (oldWidget.initialTeamId != widget.initialTeamId &&
        widget.initialTeamId != null) {
      _selectedId = widget.initialTeamId;
      _creating = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final editingTeam = widget.data.teams
        .where((team) => team.id == _editingTeamId)
        .firstOrNull;
    if (editingTeam != null) {
      return WorkspaceTeamTemplateCreator(
        data: widget.data,
        api: widget.api,
        botCatalog: _botCatalog,
        team: editingTeam,
        onChanged: widget.onChanged,
        onCancel: () => setState(() => _editingTeamId = null),
        onSaved: (id) {
          setState(() {
            _selectedId = id;
            _editingTeamId = null;
          });
          widget.onTeamSelected?.call(id);
          widget.onChanged();
        },
      );
    }
    if (_creating) {
      return WorkspaceTeamTemplateCreator(
        data: widget.data,
        api: widget.api,
        botCatalog: _botCatalog,
        onChanged: widget.onChanged,
        onCancel: () => setState(() => _creating = false),
        onSaved: (id) {
          setState(() {
            _selectedId = id;
            _creating = false;
          });
          widget.onTeamSelected?.call(id);
          widget.onChanged();
        },
      );
    }
    final team = widget.data.teams
        .where((team) => team.id == _selectedId)
        .firstOrNull;
    if (team == null) {
      final visibleTeams = widget.data.teams
          .where(
            (team) => matchesWorkspaceTeamSearch(
              _teamSearch,
              team,
              widget.data.roles,
            ),
          )
          .toList();
      final botCount = widget.data.teams.fold<int>(
        0,
        (total, team) => total + _teamBotCount(team),
      );
      final workingCount = widget.data.teams
          .where((team) => team.isWorking)
          .length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TeamsHero(
            teamCount: widget.data.teams.length,
            onCreate: () => setState(() => _creating = true),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth < 520 ? 1 : 3;
              const spacing = 12.0;
              final width =
                  (constraints.maxWidth - spacing * (columns - 1)) / columns;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  _TeamOverviewMetric(
                    width: width,
                    label: 'Zespoły',
                    value: '${widget.data.teams.length}',
                    icon: Icons.groups_outlined,
                  ),
                  _TeamOverviewMetric(
                    width: width,
                    label: 'Boty w składach',
                    value: '$botCount',
                    icon: Icons.smart_toy_outlined,
                  ),
                  _TeamOverviewMetric(
                    width: width,
                    label: 'Aktualnie pracują',
                    value: '$workingCount',
                    icon: Icons.timelapse_rounded,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          WorkspacePanel(
            title: 'Twoje zespoły AI',
            trailing: Chip(
              avatar: const Icon(Icons.groups_outlined, size: 18),
              label: Text('${widget.data.teams.length}'),
              visualDensity: VisualDensity.compact,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WorkspaceSearchButton(
                  title: 'Szukaj zespołów AI',
                  fields: workspaceTeamSearchFields,
                  value: _teamSearch,
                  onChanged: (value) => setState(() => _teamSearch = value),
                ),
                if (widget.data.teams.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Nie masz jeszcze zespołów zapisanych na serwerze.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                if (widget.data.teams.isNotEmpty && visibleTeams.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('Brak zespołów AI pasujących do kryteriów.'),
                  ),
                for (final team in visibleTeams) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _TeamListCard(
                          team: team,
                          onOpen: () => _openTeam(team),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Edytuj zespół',
                        onPressed: () => setState(() {
                          _editingTeamId = team.id;
                          _creating = false;
                        }),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      IconButton(
                        tooltip: team.isWorking
                            ? 'Nie można usunąć zespołu podczas pracy'
                            : 'Usuń zespół',
                        onPressed: team.isWorking
                            ? null
                            : () => _deleteTeam(team),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () {
                setState(() => _selectedId = null);
                widget.onTeamSelected?.call(null);
              },
              icon: const Icon(Icons.arrow_back),
              label: const Text('Lista zespołów'),
            ),
            OutlinedButton.icon(
              onPressed: () => setState(() {
                _editingTeamId = team.id;
                _creating = false;
              }),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Edytuj zespół'),
            ),
            OutlinedButton.icon(
              onPressed: team.isWorking ? null : () => _deleteTeam(team),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Usuń zespół'),
            ),
          ],
        ),
        WorkspacePanel(
          title: 'Zespół · ${team.name}',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (team.description.isNotEmpty) Text(team.description),
              const Text(
                'Szablon botów do przypisania w projekcie. Zadania, dokumentacja i Road Mapa są prowadzone w projekcie.',
              ),
            ],
          ),
        ),
        WorkspaceTeamAnalytics(team: team),
        _TeamBotPreview(team: team, roles: widget.data.roles),
      ],
    );
  }
}

class _TeamListCard extends StatelessWidget {
  const _TeamListCard({required this.team, required this.onOpen});

  final WorkspaceTeam team;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final botCount = _teamBotCount(team);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(Icons.groups_rounded, color: scheme.primary),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      team.name,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      team.description.isEmpty
                          ? 'Szablon zespołu'
                          : team.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        _TeamInfoChip(
                          icon: Icons.smart_toy_outlined,
                          label: '$botCount botów',
                        ),
                        if (team.isWorking)
                          const _TeamInfoChip(
                            icon: Icons.pending_outlined,
                            label: 'Pracuje',
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

int _teamBotCount(WorkspaceTeam team) => team.members.isEmpty
    ? team.templateBotIds.length +
          (team.projectId == null && team.leaderProvider == 'OPENAI' ? 1 : 0)
    : team.members.length;

class _TeamsHero extends StatelessWidget {
  const _TeamsHero({required this.teamCount, required this.onCreate});

  final int teamCount;
  final VoidCallback onCreate;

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
                'PRZESTRZEŃ ZESPOŁÓW AI',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Twoje zespoły, gotowe do działania',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                teamCount == 0
                    ? 'Stwórz pierwszy skład botów i przypisuj go do swoich projektów.'
                    : 'Zarządzaj składami botów i przypisuj je do swoich projektów.',
                style: const TextStyle(color: Colors.white70, height: 1.4),
              ),
            ],
          );
          final action = FilledButton.icon(
            onPressed: onCreate,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Utwórz zespół'),
            style: FilledButton.styleFrom(
              foregroundColor: scheme.primary,
              backgroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            ),
          );
          return compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [intro, const SizedBox(height: 18), action],
                )
              : Row(
                  children: [
                    Expanded(child: intro),
                    const SizedBox(width: 20),
                    action,
                  ],
                );
        },
      ),
    );
  }
}

class _TeamOverviewMetric extends StatelessWidget {
  const _TeamOverviewMetric({
    required this.width,
    required this.label,
    required this.value,
    required this.icon,
  });

  final double width;
  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(
              value,
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            Text(label, style: Theme.of(context).textTheme.labelMedium),
          ],
        ),
      ),
    ),
  );
}

class _TeamInfoChip extends StatelessWidget {
  const _TeamInfoChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Chip(
    avatar: Icon(icon, size: 16),
    label: Text(label),
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
  );
}

class _TeamBotPreview extends StatelessWidget {
  const _TeamBotPreview({required this.team, required this.roles});

  final WorkspaceTeam team;
  final List<WorkspaceRole> roles;

  @override
  Widget build(BuildContext context) {
    final botTiles = team.members.isEmpty
        ? [
            if (team.projectId == null && team.leaderProvider == 'OPENAI')
              (
                name: 'Lider Zespołu',
                role: 'Lider zespołu AI',
                description: 'Automatycznie przypisany lider OpenRouter.',
                status: 'OPENAI',
              ),
            for (final id in team.templateBotIds)
              if (roles.where((role) => role.id == id).firstOrNull
                  case final role?)
                (
                  name: role.name,
                  role: role.role,
                  description: role.description,
                  status: 'Szablon',
                ),
          ]
        : [
            for (final member in team.members)
              (
                name: member.name,
                role: member.definitionId == null
                    ? 'Lider zespołu'
                    : roles
                              .where((role) => role.id == member.definitionId)
                              .firstOrNull
                              ?.role ??
                          'Bot zespołu',
                description: member.definitionId == null
                    ? 'Koordynator projektu'
                    : roles
                              .where((role) => role.id == member.definitionId)
                              .firstOrNull
                              ?.description ??
                          '',
                status: member.status,
              ),
          ];
    return WorkspacePanel(
      title: 'Boty przypisane do zespołu',
      child: botTiles.isEmpty
          ? const Text('Ten zespół nie ma jeszcze przypisanych botów.')
          : LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth < 520 ? 1 : 2;
                const spacing = 12.0;
                final width =
                    (constraints.maxWidth - spacing * (columns - 1)) / columns;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final bot in botTiles)
                      SizedBox(
                        width: width,
                        child: Card(
                          margin: EdgeInsets.zero,
                          child: ListTile(
                            leading: const CircleAvatar(
                              child: Icon(Icons.smart_toy_outlined),
                            ),
                            title: Text(bot.name),
                            subtitle: Text(
                              [
                                bot.role,
                                if (bot.description.isNotEmpty) bot.description,
                              ].join('\n'),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Chip(
                              backgroundColor: workspaceStatusColor(bot.status)
                                  .withValues(alpha: 0.16),
                              label: Text(
                                bot.status,
                                style: TextStyle(
                                  color: workspaceStatusColor(bot.status),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}

class _BotRequirement {
  const _BotRequirement({this.headSkillId, this.minKnowledge = 0});
  final String? headSkillId;
  final double minKnowledge;

  bool get isEmpty => headSkillId == null && minKnowledge <= 0;

  _BotRequirement copyWith({
    String? headSkillId,
    bool clearHead = false,
    double? minKnowledge,
  }) => _BotRequirement(
    headSkillId: clearHead ? null : headSkillId ?? this.headSkillId,
    minKnowledge: minKnowledge ?? this.minKnowledge,
  );
}

class _BotDialogResult {
  const _BotDialogResult({required this.remove, required this.requirement});
  final bool remove;
  final _BotRequirement requirement;
}

class _TeamCreator extends StatefulWidget {
  const _TeamCreator({
    required this.data,
    required this.accounts,
    required this.api,
    required this.botCatalog,
    required this.onChanged,
    required this.onCancel,
    required this.onSaved,
    required this.onProjectBriefGenerationChanged,
  });
  final WorkspaceData data;
  final List<WorkspaceAccount> accounts;
  final ApiClient api;
  final BotCatalog? botCatalog;
  final VoidCallback onChanged;
  final VoidCallback onCancel;
  final ValueChanged<String> onSaved;
  final Future<void> Function(WorkspaceProjectBriefGeneration?)?
  onProjectBriefGenerationChanged;

  @override
  State<_TeamCreator> createState() => _TeamCreatorState();
}

class _TeamCreatorState extends State<_TeamCreator> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _members = <String, String?>{};
  final _requirements = <String, _BotRequirement>{};
  final _roadmap = <_TeamRoadmapDraft>[];
  String? _projectId;
  String? _error;
  int _step = 0;
  bool _saving = false;
  bool _hasPendingFiles = false;
  bool _communityBots = false;
  String? _savedTeamId;
  int _analysisRefresh = 0;
  WorkspaceSearchQuery _botSearch = const WorkspaceSearchQuery();

  String _category(WorkspaceRole role) {
    final category = role.template?['category'];
    return category is String && category.trim().isNotEmpty
        ? category.trim()
        : role.role;
  }

  List<WorkspaceRole> _visibleRoles() {
    return widget.data.roles.where((role) {
      final official = role.template?['_isOfficial'] != false;
      if (official == _communityBots) return false;
      return matchesWorkspaceBotSearch(_botSearch, role, widget.botCatalog);
    }).toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  double? _metric(WorkspaceRole role, String key) {
    final value = role.metrics?[key];
    return value is num ? value.toDouble().clamp(0, 100).toDouble() : null;
  }

  Map<String, List<WorkspaceRole>> _skillGroups(List<WorkspaceRole> roles) {
    final groups = <String, List<WorkspaceRole>>{};
    for (final role in roles) {
      final declaredCategory = role.template?['category'];
      final category =
          declaredCategory is String && declaredCategory.trim().isNotEmpty
          ? declaredCategory.trim()
          : null;
      final skills = role.skills
          .map((skill) => skill.trim())
          .where((skill) => skill.isNotEmpty)
          .toSet();
      final labels = skills.isEmpty
          ? <String>{category ?? _category(role)}
          : {
              for (final skill in skills)
                category == null ||
                        skill.toLowerCase() == category.toLowerCase()
                    ? skill
                    : '$category · $skill',
            };
      for (final label in labels) {
        groups.putIfAbsent(label, () => []).add(role);
      }
    }
    return Map.fromEntries(
      groups.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    );
  }

  List<(String, double, int)> _averageMetricBySkill(
    List<WorkspaceRole> roles,
    String key,
  ) {
    final result = <(String, double, int)>[];
    for (final entry in _skillGroups(roles).entries) {
      final values = [
        for (final role in entry.value)
          if (role.metrics?[key] is num)
            (role.metrics![key] as num).toDouble().clamp(
              0,
              key == 'practiceCount' ? 100000 : 100,
            ),
      ];
      if (values.isEmpty) continue;
      result.add((
        entry.key,
        values.reduce((sum, value) => sum + value) / values.length,
        values.length,
      ));
    }
    return result;
  }

  String _botCountLabel(int count) {
    final lastTwo = count % 100;
    final last = count % 10;
    late final String noun;
    if (count == 1) {
      noun = 'bot';
    } else if (last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14)) {
      noun = 'boty';
    } else {
      noun = 'botów';
    }
    return '$count $noun';
  }

  List<String> _declaredToolAccess(List<WorkspaceRole> roles) {
    final tools = <String>{};
    for (final role in roles) {
      for (final key in ['tools', 'permissions']) {
        final value = role.template?[key];
        if (value is List) {
          tools.addAll(
            value.whereType<String>().where((item) => item.trim().isNotEmpty),
          );
        }
      }
    }
    return tools.toList()..sort();
  }

  Widget _creatorNotice({
    required IconData icon,
    required String title,
    required String message,
    Color? color,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final accent = color ?? scheme.primary;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: .22)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: accent),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(message, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<BotSkillManifest> _skillsOf(WorkspaceRole role, String slot) {
    final template = role.template;
    final ids = <String>[
      if (template?['${slot}SkillIds'] is List)
        ...(template!['${slot}SkillIds'] as List).whereType<String>()
      else if (template?['${slot}SkillId'] is String)
        template!['${slot}SkillId'] as String,
    ];
    final catalog = widget.botCatalog?.forDefinition(template);
    return [
      for (final id in ids)
        ?catalog?.skills.where((skill) => skill.id == id).firstOrNull,
    ];
  }

  Widget _slotChips(WorkspaceRole role) {
    final heads = _skillsOf(role, 'head');
    final hands = _skillsOf(role, 'hand');
    if (heads.isEmpty && hands.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final head in heads)
            Chip(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              avatar: const Icon(Icons.psychology_outlined, size: 14),
              label: Text('Głowa: ${head.name}'),
            ),
          for (final hand in hands)
            Chip(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              avatar: const Icon(Icons.pan_tool_outlined, size: 14),
              label: Text('Ręka: ${hand.name}'),
            ),
        ],
      ),
    );
  }

  String? _requirementProblem(WorkspaceRole role, _BotRequirement requirement) {
    final headId = requirement.headSkillId;
    if (headId != null && !_skillsOf(role, 'head').any((s) => s.id == headId)) {
      return 'Bot nie posiada wymaganego skilla głowy.';
    }
    if (requirement.minKnowledge > 0) {
      final knowledge = _metric(role, 'knowledgeCoverage');
      if (knowledge == null) {
        return 'Bot nie ma jeszcze testu wiedzy, a wymagasz min. ${requirement.minKnowledge.round()}%.';
      }
      if (knowledge < requirement.minKnowledge) {
        return 'Wiedza bota (${knowledge.round()}%) jest niższa niż wymagane ${requirement.minKnowledge.round()}%.';
      }
    }
    return null;
  }

  Future<void> _openBotDialog(WorkspaceRole role) async {
    final selected = _members.containsKey(role.id);
    final heads = _skillsOf(role, 'head');
    final knowledge = _metric(role, 'knowledgeCoverage');
    final competence = _metric(role, 'competencyIndex');
    var requirement = _requirements[role.id] ?? const _BotRequirement();
    final result = await showDialog<_BotDialogResult>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) {
          final problem = _requirementProblem(role, requirement);
          return AlertDialog(
            title: Text(role.name),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      role.role,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    if (role.description.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(role.description),
                    ],
                    _slotChips(role),
                    if (knowledge != null) _smallMetric('Wiedza', knowledge),
                    if (competence != null)
                      _smallMetric('Kompetencje', competence),
                    if (knowledge == null)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text('Brak wyniku testu wiedzy.'),
                      ),
                    const Divider(height: 28),
                    Text(
                      'Wymagania wobec bota',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String?>(
                      key: ValueKey('req-head-${requirement.headSkillId}'),
                      initialValue: requirement.headSkillId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Wymagany skill głowy',
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Dowolny'),
                        ),
                        for (final head in heads)
                          DropdownMenuItem<String?>(
                            value: head.id,
                            child: Text(head.name),
                          ),
                      ],
                      onChanged: (id) => setDialog(
                        () => requirement = requirement.copyWith(
                          headSkillId: id,
                          clearHead: id == null,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Minimalny poziom wiedzy: ${requirement.minKnowledge.round()}%',
                    ),
                    Slider(
                      value: requirement.minKnowledge,
                      min: 0,
                      max: 100,
                      divisions: 20,
                      label: '${requirement.minKnowledge.round()}%',
                      onChanged: (value) => setDialog(
                        () => requirement = requirement.copyWith(
                          minKnowledge: value,
                        ),
                      ),
                    ),
                    if (problem != null)
                      Text(
                        problem,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Zamknij'),
              ),
              if (selected)
                TextButton(
                  onPressed: () => Navigator.pop(
                    context,
                    _BotDialogResult(remove: true, requirement: requirement),
                  ),
                  child: const Text('Usuń z zespołu'),
                ),
              FilledButton(
                onPressed: problem != null
                    ? null
                    : () => Navigator.pop(
                        context,
                        _BotDialogResult(
                          remove: false,
                          requirement: requirement,
                        ),
                      ),
                child: Text(selected ? 'Zapisz wymagania' : 'Dodaj do zespołu'),
              ),
            ],
          );
        },
      ),
    );
    if (result == null || !mounted) return;
    if (result.remove) {
      _requirements.remove(role.id);
      await _toggle(role, false);
      return;
    }
    if (!selected) {
      await _toggle(role, true);
      if (!_members.containsKey(role.id)) return;
    }
    setState(() {
      if (result.requirement.isEmpty) {
        _requirements.remove(role.id);
      } else {
        _requirements[role.id] = result.requirement;
      }
    });
  }

  Widget _botCard(WorkspaceRole role) {
    final selected = _members.containsKey(role.id);
    final requirement = _requirements[role.id];
    final locked = isUnavailableBotDefinition(role, widget.botCatalog);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey('team-bot-${role.id}'),
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      color: selected ? scheme.primaryContainer.withValues(alpha: .55) : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? scheme.primary : scheme.outlineVariant,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        onTap: _saving || locked ? null : () => _openBotDialog(role),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    backgroundColor: scheme.primary.withValues(alpha: .1),
                    child: Icon(
                      Icons.smart_toy_outlined,
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          role.name,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          role.role,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    locked
                        ? Icons.lock_outline
                        : selected
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    color: locked
                        ? scheme.outline
                        : selected
                        ? scheme.primary
                        : scheme.outline,
                  ),
                ],
              ),
              if (role.description.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  role.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (locked) ...[
                const SizedBox(height: 8),
                Text(
                  'Niedostępny · globalna blokada bota',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
              _slotChips(role),
              if (selected && requirement != null && !requirement.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Wymagania: ${[if (requirement.headSkillId != null) 'głowa ${_skillsOf(role, 'head').where((s) => s.id == requirement.headSkillId).firstOrNull?.name ?? requirement.headSkillId}', if (requirement.minKnowledge > 0) 'wiedza ≥ ${requirement.minKnowledge.round()}%'].join(' · ')}',
                    style: TextStyle(color: scheme.primary, fontSize: 12),
                  ),
                ),
              if (role.skills.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final skill in role.skills.take(3))
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(skill),
                        padding: EdgeInsets.zero,
                      ),
                    if (role.skills.length > 3)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text('+${role.skills.length - 3}'),
                        padding: EdgeInsets.zero,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              WorkspaceBotQuality(metrics: role.metrics),
            ],
          ),
        ),
      ),
    );
  }

  Widget _smallMetric(String label, double value) => Padding(
    padding: const EdgeInsets.only(top: 5),
    child: Row(
      children: [
        SizedBox(
          width: 84,
          child: Text(label, style: const TextStyle(fontSize: 11)),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: value / 100,
              minHeight: 6,
              backgroundColor: Theme.of(context)
                  .colorScheme
                  .surfaceContainerHighest,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text('${value.round()}/100', style: const TextStyle(fontSize: 11)),
      ],
    ),
  );

  Widget _metricChart(
    String title,
    String key,
    List<WorkspaceRole> roles, {
    String emptyMessage = 'Brak danych z ocen botów.',
  }) {
    final measured = _averageMetricBySkill(roles, key);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 12),
            if (measured.isEmpty)
              Text(emptyMessage, style: Theme.of(context).textTheme.bodySmall)
            else ...[
              Text(
                'Średnia dla botów o tej specjalizacji.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              for (final (group, average, botCount) in measured) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 3),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          group,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                      Text(
                        _botCountLabel(botCount),
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
                _smallMetric('Średnia', average),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _feedbackChart(List<WorkspaceRole> roles) {
    var positive = 0;
    var negative = 0;
    for (final role in roles) {
      final metrics = role.metrics;
      if (metrics?['positiveFeedbackCount'] is num) {
        positive += (metrics!['positiveFeedbackCount'] as num).round();
      }
      if (metrics?['negativeFeedbackCount'] is num) {
        negative += (metrics!['negativeFeedbackCount'] as num).round();
      }
    }
    final total = positive + negative;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Oceny zespołu',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            if (total == 0)
              Text(
                'Boty nie mają jeszcze ocen. Wykres uzupełni się po pierwszych zadaniach.',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Row(
                  children: [
                    if (positive > 0)
                      Expanded(
                        flex: positive,
                        child: Container(
                          height: 12,
                          color: const Color(0xff36b37e),
                        ),
                      ),
                    if (negative > 0)
                      Expanded(
                        flex: negative,
                        child: Container(
                          height: 12,
                          color: const Color(0xffe5484d),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 16,
                children: [
                  Text('👍 $positive pozytywnych'),
                  Text('👎 $negative negatywnych'),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _practiceChart(List<WorkspaceRole> roles) {
    final measured = _averageMetricBySkill(roles, 'practiceCount');
    final maximum = measured.fold<double>(
      0,
      (value, item) => item.$2 > value ? item.$2 : value,
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Doświadczenie w praktyce',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            if (measured.isEmpty)
              Text(
                'Brak zarejestrowanych wykonań.',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else ...[
              Text(
                'Średnia liczba wykonań botów w danej specjalizacji.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              for (final (group, average, botCount) in measured)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text(group)),
                          Text(
                            '${average.toStringAsFixed(1)} wykonań · ${_botCountLabel(botCount)}',
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: maximum == 0
                              ? 0.0
                              : (average / maximum).clamp(0.0, 1.0).toDouble(),
                          minHeight: 6,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _summaryStat(IconData icon, String label, String value) => SizedBox(
    width: 180,
    child: Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodySmall),
                  Text(value, style: Theme.of(context).textTheme.titleMedium),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> _analyze() async {
    if (_savedTeamId == null) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Zapisz zespół i przeanalizuj materiały'),
          content: const Text(
            'Analiza wymaga trwałego zespołu i przypisanych botów. Zapiszemy konfigurację bez uruchamiania botów i pozostaniesz w kreatorze, aby przejrzeć Road Map. Zespół będzie widoczny na liście także po zamknięciu kreatora. Koszt analizy potwierdzisz osobno.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Zapisz i przejdź do analizy'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await _save(finish: false);
    }
    final id = _savedTeamId;
    if (id == null || !mounted) return;
    await showWorkspaceAnalysis(
      context,
      api: widget.api,
      teamId: id,
      projectId: _projectId,
      onChanged: () {
        widget.onChanged();
        if (mounted) setState(() => _analysisRefresh++);
      },
    );
    if (mounted) setState(() => _analysisRefresh++);
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    for (final step in _roadmap) {
      step.dispose();
    }
    super.dispose();
  }

  void _addRoadmapStep() {
    if (_roadmap.length >= 200) return;
    setState(() {
      _roadmap.add(
        _TeamRoadmapDraft(id: 'step-${DateTime.now().microsecondsSinceEpoch}'),
      );
      _error = null;
    });
  }

  void _removeRoadmapStep(_TeamRoadmapDraft step) {
    setState(() {
      _roadmap.remove(step);
      step.dispose();
    });
  }

  Future<void> _project() async {
    final result = await showWorkspaceProjectEditor(
      context,
      api: widget.api,
      accounts: widget.accounts,
      teams: widget.data.teams,
      roles: widget.data.roles,
      onWorkspaceChanged: widget.onChanged,
      onProjectBriefGenerationChanged: widget.onProjectBriefGenerationChanged,
    );
    if (result == null || !mounted) return;
    if (result.isDraft) {
      widget.onChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Projekt roboczy zapisano. Możesz dokończyć go później w zakładce Projekty.',
          ),
        ),
      );
      return;
    }
    setState(() => _projectId = result.id);
    widget.onChanged();
  }

  Future<void> _toggle(WorkspaceRole role, bool selected) async {
    if (isUnavailableBotDefinition(role, widget.botCatalog)) {
      setState(() => _error = 'Ten bot jest obecnie niedostępny.');
      return;
    }
    if (selected) {
      if (_members.length >= 19) {
        setState(() => _error = 'Zespół może mieć maksymalnie 20 botów.');
        return;
      }
      setState(() {
        _members[role.id] = null;
        _error = null;
      });
      return;
    }
    setState(() {
      _members.remove(role.id);
    });
  }

  Future<void> _save({bool finish = true}) async {
    if (_savedTeamId case final id?) {
      if (finish) widget.onSaved(id);
      return;
    }
    String? error;
    var step = _step;
    if (_name.text.trim().isEmpty ||
        _name.text.trim().length > 100 ||
        _description.text.trim().length > 2000) {
      error = 'Podaj nazwę zespołu (do 100 znaków) i opis do 2000 znaków.';
      step = 0;
    } else if (!widget.data.projects.any(
      (project) => project.id == _projectId && project.repository != null,
    )) {
      error = 'Wybierz zapisany projekt z repozytorium GitHub.';
      step = 0;
    } else if (_members.keys.any(
      (id) => !widget.data.roles.any((role) => role.id == id),
    )) {
      error = 'Wybierz aktualne definicje botów.';
      step = 1;
    } else if (_members.keys.any((id) {
      final role = widget.data.roles
          .where((definition) => definition.id == id)
          .firstOrNull;
      return role == null ||
          isUnavailableBotDefinition(role, widget.botCatalog);
    })) {
      error = 'Usuń z zespołu boty zablokowane w globalnym katalogu.';
      step = 1;
    } else if (_requirements.entries.any((entry) {
      final role = widget.data.roles
          .where((definition) => definition.id == entry.key)
          .firstOrNull;
      return role != null &&
          _members.containsKey(entry.key) &&
          _requirementProblem(role, entry.value) != null;
    })) {
      error = 'Niektóre boty nie spełniają zadanych wymagań (skill głowy lub minimalna wiedza).';
      step = 1;
    } else if (_hasPendingFiles) {
      error =
          'Wyślij wybrane pliki lub usuń je z listy przed zapisaniem zespołu.';
      step = 0;
    } else if (_roadmap.any(
      (step) =>
          step.title.text.trim().isEmpty ||
          step.title.text.trim().length > 200 ||
          step.description.text.length > 10000,
    )) {
      error = 'Każdy etap Road Map musi mieć nazwę (do 200 znaków) i opis do 10000 znaków.';
      step = 0;
    }
    if (error != null) {
      setState(() {
        _error = error;
        _step = step;
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/teams',
        method: 'POST',
        data: {
          'name': _name.text.trim(),
          'description': _description.text.trim(),
          'projectId': _projectId,
          'members': [
            for (final entry in _members.entries) {'definitionId': entry.key},
          ],
          'tasks': [],
          'roadmap': [
            for (final step in _roadmap)
              {
                'id': step.id,
                'title': step.title.text.trim(),
                'description': step.description.text,
                'dueDate': null,
                'fields': <String, String>{},
                'dependsOn': <String>[],
                'position': null,
                'status': 'PLANNED',
              },
          ],
        },
      );
      final id = requireCreatedId(response, 'team');
      if (mounted) {
        if (finish) {
          widget.onSaved(id);
        } else {
          setState(() {
            _savedTeamId = id;
            _step = 0;
          });
          widget.onChanged();
        }
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final project = widget.data.projects
        .where((project) => project.id == _projectId)
        .firstOrNull;
    final roles = widget.data.roles
        .where((role) => _members.containsKey(role.id))
        .toList();
    final active = widget.accounts.where((account) => account.active).toList();
    return PopScope(
      canPop: !_saving,
      child: WorkspacePanel(
        title: 'Nowy zespół AI',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (index, label, icon) in [
                    (0, 'Szczegóły zespołu', Icons.folder_outlined),
                    (1, 'Boty', Icons.smart_toy_outlined),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        avatar: Icon(icon, size: 18),
                        label: Text(label),
                        selected: _step == index,
                        onSelected:
                            _saving || (_savedTeamId != null && index == 1)
                            ? null
                            : (_) => setState(() => _step = index),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: (_step + 1) / 2,
                minHeight: 6,
                backgroundColor: Theme.of(context)
                    .colorScheme
                    .surfaceContainerHighest,
              ),
            ),
            const SizedBox(height: 20),
            if (_step == 0) ...[
              WorkspaceTextField(
                controller: _name,
                label: 'Nazwa zespołu',
                maxLength: 100,
                enabled: !_saving,
              ),
              WorkspaceTextField(
                controller: _description,
                label: 'Opis zespołu',
                maxLength: 2000,
                lines: 3,
                enabled: !_saving,
              ),
              DropdownButtonFormField<String>(
                key: ValueKey('team-project-${project?.id}'),
                initialValue: project?.id,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Wspólny projekt'),
                items: [
                  for (final project in widget.data.projects.where(
                    (project) => project.repository != null,
                  ))
                    DropdownMenuItem(
                      value: project.id,
                      child: Text('${project.name} · ${project.repository}'),
                    ),
                ],
                onChanged: _saving || _hasPendingFiles
                    ? null
                    : (id) => setState(() => _projectId = id),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _saving || _hasPendingFiles || active.isEmpty
                    ? null
                    : _project,
                icon: const Icon(Icons.add),
                label: const Text('Dodaj wspólny projekt'),
              ),
              if (_hasPendingFiles)
                const Text(
                  'Przed zmianą projektu wyślij lub usuń wybrane pliki w kroku Dokumentacja.',
                ),
              const SizedBox(height: 8),
              _creatorNotice(
                icon: Icons.folder_shared_outlined,
                title: 'Wspólny kontekst projektu',
                message: 'Projekt, repozytorium i dokumentacja mogą być współdzielone między zespołami. Każdy zespół otrzyma własne instancje botów.',
              ),
              if (active.isEmpty)
                const Text('Najpierw połącz konto GitHub w ustawieniach.'),
            ],
            if (_step == 1) ...[
              _creatorNotice(
                icon: Icons.verified_user_outlined,
                title: 'Lider zespołu jest już przypisany',
                message: 'Obowiązkowa rola korzystająca z OpenRouter API. Integrację repozytorium dziedziczy z projektu.',
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: const ListTile(
                  leading: CircleAvatar(
                    child: Icon(Icons.workspace_premium_outlined),
                  ),
                  title: Text('Lider Zespołu'),
                  subtitle: Text('Rola obowiązkowa · koordynuje pracę zespołu'),
                  trailing: Icon(Icons.lock_outline),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Wybierz boty do zespołu',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                'Kliknij kafelek, aby dodać lub usunąć bota. Każda instancja otrzyma kopię promptu; boty nie zostaną uruchomione automatycznie.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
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
                value: _botSearch,
                enabled: !_saving,
                onChanged: (value) => setState(() => _botSearch = value),
              ),
              const SizedBox(height: 12),
              if (widget.data.roles.isEmpty)
                _creatorNotice(
                  icon: Icons.info_outline,
                  title: 'Brak dostępnych botów',
                  message: 'Definicje własnych botów możesz utworzyć w zakładce Boty i role.',
                ),
              if (widget.data.roles.isNotEmpty && _visibleRoles().isEmpty)
                _creatorNotice(
                  icon: Icons.search_off_outlined,
                  title: _communityBots
                      ? 'Brak botów społeczności w tym zespole'
                      : 'Nie znaleziono botów',
                  message: _communityBots
                      ? 'Zaimportuj boty społeczności w zakładce Boty i role, a potem wróć tutaj, aby dodać je do zespołu.'
                      : 'Zmień zapytanie lub wybierz inną kategorię.',
                ),
              if (_visibleRoles().isNotEmpty)
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth >= 900
                        ? 3
                        : constraints.maxWidth >= 600
                        ? 2
                        : 1;
                    final width =
                        (constraints.maxWidth - (columns - 1) * 12) / columns;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final role in _visibleRoles())
                          SizedBox(width: width, child: _botCard(role)),
                      ],
                    );
                  },
                ),
              const SizedBox(height: 12),
              _creatorNotice(
                icon: Icons.tips_and_updates_outlined,
                title: '${roles.length + 1} botów wybranych',
                message: 'Lider jest wliczony automatycznie. Repozytorium projektu i narzędzia zweryfikujesz w kolejnych krokach.',
              ),
            ],
            if (_step == 0) ...[
              const SizedBox(height: 16),
              _creatorNotice(
                icon: Icons.code,
                title: 'Copilot SDK — repozytorium projektu',
                message: project == null
                    ? 'Wybierz projekt z repozytorium.'
                    : '${project.repository} · boty wykonawcze korzystają z Copilot SDK i centralnego klucza OpenRouter BYOK. Konto GitHub projektu daje dostęp do repozytorium; nie wymaga subskrypcji Copilot. Lider pozostaje na OpenRouter API.',
              ),
            ],
            if (project != null)
              Visibility(
                key: ValueKey('wizard-materials-${project.id}'),
                visible: _step == 0,
                maintainState: true,
                child: _ProjectMaterials(
                  project: project,
                  accounts: widget.accounts,
                  teams: widget.data.teams,
                  roles: widget.data.roles,
                  api: widget.api,
                  onChanged: widget.onChanged,
                  onGenerationChanged: widget.onProjectBriefGenerationChanged,
                  onPendingFilesChanged: (pending) =>
                      setState(() => _hasPendingFiles = pending),
                ),
              ),
            if (_step == 0 && project == null)
              _creatorNotice(
                icon: Icons.folder_open_outlined,
                title: 'Wybierz projekt, aby dodać dokumentację',
                message: 'Materiały i dokumenty są przypisane do wspólnego projektu zespołu.',
              ),
            if (_step == 0) ...[
              const SizedBox(height: 16),
              _creatorNotice(
                icon: Icons.route_outlined,
                title: 'Zaplanuj etapy pracy',
                message: 'Dodaj plan ręcznie albo poproś AI o propozycję na podstawie dokumentacji. Analiza może utworzyć etapy i szczegółowe taski, ale nie uruchomi wykonawców.',
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _saving ? null : _analyze,
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('Analizuj dokument przez AI'),
                ),
              ),
              if (_savedTeamId != null) ...[
                const Text(
                  'Konfiguracja zespołu jest już zapisana. Możesz edytować plan poniżej, a boty i projekt w szczegółach zespołu.',
                ),
                WorkspaceRoadmap(
                  key: ValueKey('wizard-roadmap-$_savedTeamId'),
                  teamId: _savedTeamId!,
                  api: widget.api,
                  refreshKey: '$_analysisRefresh',
                  onSelected: (_) {},
                  onChanged: widget.onChanged,
                ),
              ],
              if (_savedTeamId == null) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Etapy planu',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Chip(
                      avatar: const Icon(Icons.flag_outlined, size: 18),
                      label: Text('${_roadmap.length}'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: _saving || _roadmap.length >= 200
                        ? null
                        : _addRoadmapStep,
                    icon: const Icon(Icons.add),
                    label: const Text('Dodaj etap Road Map'),
                  ),
                ),
                if (_roadmap.isEmpty)
                  const Text('Nie dodano jeszcze etapów Road Map.'),
                for (final (index, step) in _roadmap.indexed)
                  Card(
                    key: ValueKey(step.id),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              CircleAvatar(
                                radius: 16,
                                child: Text('${index + 1}'),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  step.title.text.trim().isEmpty
                                      ? 'Nowy etap'
                                      : step.title.text.trim(),
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Usuń etap',
                                onPressed: _saving
                                    ? null
                                    : () => _removeRoadmapStep(step),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          ),
                          TextField(
                            controller: step.title,
                            maxLength: 200,
                            enabled: !_saving,
                            decoration: const InputDecoration(
                              labelText: 'Nazwa etapu',
                            ),
                          ),
                          TextField(
                            controller: step.description,
                            minLines: 2,
                            maxLines: 6,
                            maxLength: 10000,
                            enabled: !_saving,
                            decoration: const InputDecoration(
                              labelText: 'Opis i kryteria akceptacji',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ],
            if (_step == 1) ...[
              const SizedBox(height: 20),
              _creatorNotice(
                icon: Icons.fact_check_outlined,
                title: 'Gotowi do pracy',
                message: 'Sprawdź konfigurację zespołu i oceny wybranych botów przed zapisem.',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _summaryStat(
                    Icons.smart_toy_outlined,
                    'Instancje botów',
                    '${roles.length + 1}',
                  ),
                  _summaryStat(
                    Icons.folder_outlined,
                    'Projekt',
                    project?.name ?? 'Nie wybrano',
                  ),
                  _summaryStat(
                    Icons.route_outlined,
                    'Etapy Road Map',
                    _savedTeamId == null ? '${_roadmap.length}' : 'Zapisane',
                  ),
                  _summaryStat(
                    Icons.star_outline,
                    'Oceny botów',
                    roles.any((role) => role.metrics?['ratingCount'] is num)
                        ? roles
                              .fold<int>(
                                0,
                                (sum, role) =>
                                    sum +
                                    ((role.metrics?['ratingCount'] as num?)
                                            ?.round() ??
                                        0),
                              )
                              .toString()
                        : 'Brak',
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('Nowe instancje botów: ${roles.length + 1}'),
              Text(
                'Etapy Road Map: ${_savedTeamId == null ? _roadmap.length : 'zapisane'}',
              ),
              const SizedBox(height: 16),
              Text(
                'Potencjał i jakość botów',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                'Wykresy korzystają z zapisanych testów wiedzy i ocen. Brak danych nie jest traktowany jako wynik zerowy.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth >= 760 ? 2 : 1;
                  final width =
                      (constraints.maxWidth - (columns - 1) * 12) / columns;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: width,
                        child: _metricChart(
                          'Pokrycie wiedzy',
                          'knowledgeCoverage',
                          roles,
                        ),
                      ),
                      SizedBox(
                        width: width,
                        child: _metricChart(
                          'Indeks kompetencji',
                          'competencyIndex',
                          roles,
                        ),
                      ),
                      SizedBox(
                        width: width,
                        child: _metricChart(
                          'Skuteczność',
                          'effectiveness',
                          roles,
                        ),
                      ),
                      SizedBox(width: width, child: _practiceChart(roles)),
                      SizedBox(width: width, child: _feedbackChart(roles)),
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),
              Text(
                'Narzędzia i uprawnienia',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              if (_declaredToolAccess(roles).isEmpty)
                _creatorNotice(
                  icon: Icons.shield_outlined,
                  title: 'Brak jawnej listy narzędzi',
                  message: 'Wybrane definicje nie udostępniają listy tools/permissions, więc nie oznaczamy dostępu do Blender ani innych narzędzi jako potwierdzonego.',
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tool in _declaredToolAccess(roles))
                      Chip(
                        avatar: const Icon(Icons.extension_outlined, size: 18),
                        label: Text(tool),
                      ),
                  ],
                ),
              const SizedBox(height: 12),
              _creatorNotice(
                icon: Icons.info_outline,
                title: 'Co stanie się po zapisie?',
                message: 'Otworzy się podgląd botów. Analiza dokumentu AI jest dostępna w kroku Road Map. Zapis nie uruchamia agentów ani nie zmienia GitHub.',
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (_saving) const LinearProgressIndicator(),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              children: [
                TextButton(
                  onPressed: _saving
                      ? null
                      : _savedTeamId == null
                      ? widget.onCancel
                      : () => widget.onSaved(_savedTeamId!),
                  child: Text(
                    _savedTeamId == null ? 'Anuluj' : 'Otwórz zapisany zespół',
                  ),
                ),
                if (_step > 0 && _savedTeamId == null)
                  OutlinedButton(
                    onPressed: _saving ? null : () => setState(() => _step--),
                    child: const Text('Wstecz'),
                  ),
                if (_step < 1)
                  FilledButton(
                    onPressed: _saving ? null : () => setState(() => _step++),
                    child: const Text('Dalej'),
                  ),
                if (_step == 1)
                  FilledButton(
                    onPressed: _saving ? null : () => _save(),
                    child: Text(
                      _savedTeamId == null ? 'Zapisz zespół' : 'Zakończ',
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TeamRoadmapDraft {
  _TeamRoadmapDraft({required this.id});

  final String id;
  final title = TextEditingController();
  final description = TextEditingController();

  void dispose() {
    title.dispose();
    description.dispose();
  }
}

class _ProjectMaterials extends StatelessWidget {
  const _ProjectMaterials({
    required this.project,
    required this.accounts,
    required this.teams,
    required this.roles,
    required this.api,
    required this.onChanged,
    this.onGenerationChanged,
    this.onPendingFilesChanged,
  });
  final WorkspaceProject project;
  final List<WorkspaceAccount> accounts;
  final List<WorkspaceTeam> teams;
  final List<WorkspaceRole> roles;
  final ApiClient api;
  final VoidCallback onChanged;
  final Future<void> Function(WorkspaceProjectBriefGeneration?)?
  onGenerationChanged;
  final ValueChanged<bool>? onPendingFilesChanged;

  Future<void> _edit(BuildContext context) async {
    final id = await showWorkspaceProjectEditor(
      context,
      api: api,
      accounts: accounts,
      teams: teams,
      roles: roles,
      onWorkspaceChanged: onChanged,
      onProjectBriefGenerationChanged: onGenerationChanged,
      project: project,
    );
    if (id != null && context.mounted) onChanged();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      WorkspacePanel(
        title: 'Dokumentacja i materiały projektu',
        trailing: OutlinedButton(
          onPressed: () => _edit(context),
          child: const Text('Edytuj wspólny opis'),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer
                    .withValues(alpha: .45),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.menu_book_outlined,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Jedno źródło wiedzy dla całego zespołu',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Opis, specyfikacje i pliki są współdzielone przez boty przypisane do tego projektu.',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Chip(
                  avatar: const Icon(Icons.description_outlined, size: 18),
                  label: Text('${project.files.length} plików'),
                ),
                Chip(
                  avatar: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                  label: Text('${project.documents.length} dokumentów'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => showWorkspaceProjectBriefGenerator(
                context,
                api: api,
                project: project,
                onGenerationChanged: onGenerationChanged,
                onChanged: onChanged,
              ),
              icon: const Icon(Icons.auto_awesome),
              label: const Text('Generuj projekt z ankiety'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => showWorkspaceProjectBriefGenerator(
                context,
                api: api,
                project: project,
                onGenerationChanged: onGenerationChanged,
                onChanged: onChanged,
              ),
              icon: const Icon(Icons.edit_document),
              label: const Text('Otwórz edytor PDF'),
            ),
            const SizedBox(height: 12),
            SelectableText(
              project.brief.isEmpty
                  ? 'Nie dodano jeszcze opisu zadania.'
                  : project.brief,
            ),
            if (project.repositoryContext.isNotEmpty) ...[
              const SizedBox(height: 12),
              SelectableText(project.repositoryContext),
            ],
            if (project.documents.isNotEmpty)
              const Text(
                'Wcześniej zapisane wersje PDF pobierzesz w szczegółach projektu.',
              ),
          ],
        ),
      ),
      WorkspaceFilesPanel(
        key: ValueKey('team-project-files-${project.id}'),
        api: api,
        collection: 'projects',
        ownerId: project.id,
        files: project.files,
        onChanged: onChanged,
        onPendingFilesChanged: onPendingFilesChanged,
      ),
    ],
  );
}

class WorkspaceTeamConfiguration extends StatefulWidget {
  const WorkspaceTeamConfiguration({
    required this.team,
    required this.roles,
    required this.accounts,
    required this.api,
    required this.repository,
    required this.onChanged,
    this.hierarchy = false,
    required this.mandatoryLeaderBotIds,
    super.key,
  });

  final WorkspaceTeam team;
  final List<WorkspaceRole> roles;
  final List<WorkspaceAccount> accounts;
  final ApiClient api;
  final String? repository;
  final VoidCallback onChanged;
  final bool hierarchy;
  final Set<String> mandatoryLeaderBotIds;

  @override
  State<WorkspaceTeamConfiguration> createState() =>
      _WorkspaceTeamConfigurationState();
}

class _WorkspaceTeamConfigurationState
    extends State<WorkspaceTeamConfiguration> {
  BotCatalog? _catalog;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final catalog = BotCatalog.parse(
        await widget.api.request('/bot-catalog'),
      );
      if (mounted) {
        setState(() {
          _catalog = catalog;
          _error = null;
        });
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hierarchy) {
      return _TeamHierarchy(
        team: widget.team,
        mandatoryLeaderBotIds: widget.mandatoryLeaderBotIds,
        api: widget.api,
        onChanged: widget.onChanged,
      );
    }
    if (_error != null) {
      return Column(
        children: [
          Text('Nie udało się wczytać dostępności botów: $_error'),
          TextButton(onPressed: _load, child: const Text('Spróbuj ponownie')),
        ],
      );
    }
    if (_catalog == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return _TeamMembers(
      team: widget.team,
      roles: widget.roles,
      mandatoryLeaderBotIds: widget.mandatoryLeaderBotIds,
      accounts: widget.accounts,
      api: widget.api,
      botCatalog: _catalog,
      repository: widget.repository,
      onChanged: widget.onChanged,
    );
  }
}

class _TeamMembers extends StatefulWidget {
  const _TeamMembers({
    required this.team,
    required this.roles,
    required this.mandatoryLeaderBotIds,
    required this.accounts,
    required this.api,
    required this.botCatalog,
    required this.repository,
    required this.onChanged,
  });
  final WorkspaceTeam team;
  final List<WorkspaceRole> roles;
  final Set<String> mandatoryLeaderBotIds;
  final List<WorkspaceAccount> accounts;
  final ApiClient api;
  final BotCatalog? botCatalog;
  final String? repository;
  final VoidCallback onChanged;

  @override
  State<_TeamMembers> createState() => _TeamMembersState();
}

class _TeamMembersState extends State<_TeamMembers> {
  bool _busy = false;
  String? _error;

  Future<void> _add() async {
    final added = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _MemberEditor(
        team: widget.team,
        roles: widget.roles,
        accounts: widget.accounts,
        api: widget.api,
        botCatalog: widget.botCatalog,
      ),
    );
    if (added == true && mounted) widget.onChanged();
  }

  Future<void> _remove(WorkspaceMember member) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Odłączyć bota ${member.name}?'),
        content: const Text(
          'Najpierw przenieś lub usuń jego zadania. Historia instancji pozostanie zapisana; nie jest to usunięcie definicji roli.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Odłącz bota'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.request(
        '/workspace/teams/${Uri.encodeComponent(widget.team.id)}/members/${Uri.encodeComponent(member.id)}',
        method: 'DELETE',
      );
      if (mounted) widget.onChanged();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return WorkspacePanel(
      title: 'Instancje botów i Copilot SDK',
      trailing: OutlinedButton.icon(
        onPressed: _busy || widget.team.members.length >= 20 ? null : _add,
        icon: const Icon(Icons.add),
        label: const Text('Dodaj bota do zespołu'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Każdy bot ma własne zadania i historię. Wykonawcy pracują przez Copilot SDK na repozytorium projektu. Lider korzysta z OpenRouter API.',
          ),
          for (final member in widget.team.members)
            ListTile(
              leading: const Icon(Icons.smart_toy),
              title: Text(member.name),
              subtitle: Text(
                'Instancja: ${member.botId}\nRepozytorium projektu: ${widget.repository ?? 'nie wybrano'} · status: ${member.status}',
              ),
              isThreeLine: true,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Odłącz ${member.name}',
                    onPressed:
                        _busy ||
                            member.status != 'IDLE' ||
                            widget.mandatoryLeaderBotIds.contains(member.botId)
                        ? null
                        : () => _remove(member),
                    icon: const Icon(Icons.person_remove_outlined),
                  ),
                ],
              ),
            ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }
}

class _MemberEditor extends StatefulWidget {
  const _MemberEditor({
    required this.team,
    required this.roles,
    required this.accounts,
    required this.api,
    required this.botCatalog,
  });
  final WorkspaceTeam team;
  final List<WorkspaceRole> roles;
  final List<WorkspaceAccount> accounts;
  final ApiClient api;
  final BotCatalog? botCatalog;

  @override
  State<_MemberEditor> createState() => _MemberEditorState();
}

class _MemberEditorState extends State<_MemberEditor> {
  String? _definition;
  String? _error;
  bool _saving = false;

  Future<void> _save() async {
    if (_definition == null) {
      setState(() => _error = 'Wybierz definicję bota.');
      return;
    }
    final selected = widget.roles
        .where((role) => role.id == _definition)
        .firstOrNull;
    if (selected == null ||
        isUnavailableBotDefinition(selected, widget.botCatalog)) {
      setState(() => _error = 'Ten bot jest obecnie niedostępny.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/teams/${Uri.encodeComponent(widget.team.id)}/members',
        method: 'POST',
        data: {'definitionId': _definition},
      );
      requireCreatedId(response, 'member');
      if (mounted) Navigator.pop(context, true);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.team.members
        .map((member) => member.definitionId)
        .toSet();
    final roles = widget.roles
        .where((role) => !existing.contains(role.id))
        .toList();
    final availableRoles = roles
        .where((role) => !isUnavailableBotDefinition(role, widget.botCatalog))
        .toList();
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: const Text('Dodaj nową instancję bota'),
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (roles.isEmpty)
                const Text(
                  'Nie ma nowych definicji do dodania. Utwórz własnego bota w zakładce Boty i role.',
                ),
              if (roles.isNotEmpty && availableRoles.isEmpty)
                const Text(
                  'Wszystkie pozostałe boty są zablokowane w globalnym katalogu.',
                ),
              DropdownButtonFormField<String>(
                decoration: const InputDecoration(labelText: 'Definicja bota'),
                isExpanded: true,
                items: [
                  for (final role in roles)
                    DropdownMenuItem(
                      value: role.id,
                      enabled: !isUnavailableBotDefinition(
                        role,
                        widget.botCatalog,
                      ),
                      child: Row(
                        children: [
                          Expanded(child: Text(role.name)),
                          if (isUnavailableBotDefinition(
                            role,
                            widget.botCatalog,
                          ))
                            const Icon(Icons.lock_outline, size: 18),
                        ],
                      ),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (id) => setState(() => _definition = id),
              ),
              const SizedBox(height: 12),
              const SizedBox(height: 12),
              const Text(
                'Bot używa Copilot SDK i repozytorium projektu; nie wymaga osobnego konta GitHub.',
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: _saving || availableRoles.isEmpty ? null : _save,
            child: Text(_saving ? 'Zapisywanie…' : 'Dodaj instancję'),
          ),
        ],
      ),
    );
  }
}

class _TeamHierarchy extends StatefulWidget {
  const _TeamHierarchy({
    required this.team,
    required this.mandatoryLeaderBotIds,
    required this.api,
    required this.onChanged,
  });
  final WorkspaceTeam team;
  final Set<String> mandatoryLeaderBotIds;
  final ApiClient api;
  final VoidCallback onChanged;

  @override
  State<_TeamHierarchy> createState() => _TeamHierarchyState();
}

class _TeamHierarchyState extends State<_TeamHierarchy> {
  late Map<String, String> _parents = _savedParents();
  late String _version = widget.team.updatedAt;
  bool _dirty = false;
  bool _saving = false;
  String? _error;

  Map<String, String> _savedParents() => {
    for (final member in widget.team.members) member.id: ?member.parentId,
  };

  @override
  void didUpdateWidget(covariant _TeamHierarchy oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dirty && oldWidget.team.updatedAt != widget.team.updatedAt) {
      _parents = _savedParents();
      _version = widget.team.updatedAt;
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/teams/${Uri.encodeComponent(widget.team.id)}/hierarchy',
        method: 'PATCH',
        data: {
          'updatedAt': _version,
          'members': [
            for (final member in widget.team.members)
              {'id': member.id, 'parentId': _parents[member.id]},
          ],
        },
      );
      if (response['ok'] != true) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie potwierdził zapisu hierarchii.',
        );
      }
      if (!mounted) return;
      setState(() => _dirty = false);
      widget.onChanged();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final outdated = _dirty && _version != widget.team.updatedAt;
    return WorkspacePanel(
      title: 'Współpraca zespołu',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (outdated)
            const Text(
              'Zespół zmienił się od rozpoczęcia edycji. Wczytaj aktualną hierarchię przed kolejną zmianą.',
            )
          else
            DemoCollaboration(
              enabled: !_saving,
              lockedRootId: widget.team.members
                  .where(
                    (member) =>
                        widget.mandatoryLeaderBotIds.contains(member.botId),
                  )
                  .firstOrNull
                  ?.id,
              caption: 'Kliknij bota, aby wybrać przełożonego. Strzałki pokazują hierarchię. Zapisz zmiany przyciskiem poniżej; cykle są zablokowane.',
              members: [
                for (final member in widget.team.members)
                  (id: member.id, name: member.name, role: 'Instancja zespołu'),
              ],
              parents: _parents,
              onChanged: (parents) => setState(() {
                _parents = parents;
                _dirty = true;
                _error = null;
              }),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            children: [
              FilledButton(
                onPressed: _saving || !_dirty || outdated ? null : _save,
                child: const Text('Zapisz hierarchię'),
              ),
              OutlinedButton(
                onPressed: _saving
                    ? null
                    : () {
                        setState(() {
                          _parents = _savedParents();
                          _version = widget.team.updatedAt;
                          _dirty = false;
                          _error = null;
                        });
                        widget.onChanged();
                      },
                child: const Text('Wczytaj aktualną hierarchię'),
              ),
            ],
          ),
          if (_saving) const LinearProgressIndicator(),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }
}
