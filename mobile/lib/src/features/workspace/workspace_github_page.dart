import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api.dart';
import 'workspace_data.dart';
import 'workspace_repository_picker.dart';
import 'workspace_shell.dart';
import 'workspace_search.dart';

Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const FormatException('Nieprawidłowy obiekt GitHub.');
  }
  return value;
}

List<Map<String, dynamic>> _objects(Object? value) {
  if (value is! List) {
    throw const FormatException('Nieprawidłowa lista GitHub.');
  }
  return value.map(_object).toList();
}

String _text(Object? value) {
  if (value is! String) {
    throw const FormatException('Nieprawidłowy tekst GitHub.');
  }
  return value;
}

int _number(Object? value) {
  if (value is! int || value < 1) {
    throw const FormatException('Nieprawidłowy numer PR.');
  }
  return value;
}

Future<void> _open(BuildContext context, String address) async {
  final uri = Uri.tryParse(address);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'github.com' ||
      !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nie udało się otworzyć GitHub.')),
      );
    }
  }
}

class WorkspaceGitHubPage extends StatefulWidget {
  const WorkspaceGitHubPage({
    required this.api,
    required this.accounts,
    required this.projects,
    this.teams = const [],
    super.key,
  });
  final ApiClient api;
  final List<WorkspaceAccount> accounts;
  final List<WorkspaceProject> projects;
  final List<WorkspaceTeam> teams;

  @override
  State<WorkspaceGitHubPage> createState() => _WorkspaceGitHubPageState();
}

class _WorkspaceGitHubPageState extends State<WorkspaceGitHubPage> {
  WorkspaceRepositorySelection? _selection;
  List<Map<String, dynamic>> _pulls = [];
  String _filter = 'open';
  String? _error;
  int? _nextPage;
  int _generation = 0;
  bool _loading = false;
  WorkspaceSearchQuery _pullSearch = const WorkspaceSearchQuery();

  String _query(WorkspaceRepositorySelection selection) => Uri(
    queryParameters: {
      'accountId': selection.accountId,
      'repository': selection.repository,
    },
  ).query;

  Future<void> _load({int page = 1}) async {
    final selection = _selection;
    if (selection == null) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/github/pulls?${_query(selection)}&state=$_filter&page=$page',
      );
      final pulls = _objects(response['pulls']);
      for (final pull in pulls) {
        _number(pull['number']);
        _text(pull['title']);
        _text(pull['state']);
        _text(pull['url']);
      }
      final next = response['nextPage'] == null
          ? null
          : _number(response['nextPage']);
      if (!mounted || generation != _generation) return;
      setState(() {
        _pulls = page == 1
            ? pulls
            : {
                ...{for (final pull in _pulls) pull['number']: pull},
                ...{for (final pull in pulls) pull['number']: pull},
              }.values.toList();
        _nextPage = next;
      });
    } on Exception catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  void _select(WorkspaceRepositorySelection? selection) {
    setState(() {
      ++_generation;
      _selection = selection;
      _pulls = [];
      _error = null;
      _nextPage = null;
      _loading = false;
      _pullSearch = const WorkspaceSearchQuery();
    });
    if (selection != null) _load();
  }

  Future<void> _create() async {
    final selection = _selection;
    if (selection == null) return;
    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          _CreatePullDialog(api: widget.api, query: _query(selection)),
    );
    if (created == true && mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final projects = widget.projects
        .where(
          (project) =>
              project.mainGithubAccountId != null && project.repository != null,
        )
        .toList();
    final visiblePulls = _pulls.where((pull) {
      return _pullSearch.matches({
        'q': [
          '#${pull['number']}',
          pull['title'] as String,
          pull['author']?.toString() ?? '',
        ],
        'number': ['#${pull['number']}'],
        'title': [pull['title'] as String],
        'author': [pull['author']?.toString() ?? ''],
        'state': [pull['state'] as String],
      });
    }).toList();
    final openCount = _pulls.where((pull) {
      final state = (pull['state'] as String).toLowerCase();
      return state == 'open' || state == 'draft';
    }).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GitHubHero(
          connectedAccountCount: widget.accounts
              .where((account) => account.active)
              .length,
          repository: _selection?.repository,
          projectCount: projects.length,
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth < 520 ? 2 : 3;
            const spacing = 12.0;
            final width =
                (constraints.maxWidth - spacing * (columns - 1)) / columns;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                _GitHubMetric(
                  width: width,
                  label: 'Konta',
                  value:
                      '${widget.accounts.where((account) => account.active).length}',
                  icon: Icons.account_circle_outlined,
                  color: const Color(0xFF9270D9),
                ),
                _GitHubMetric(
                  width: width,
                  label: 'Repozytoria projektów',
                  value: '${projects.length}',
                  icon: Icons.source_outlined,
                  color: const Color(0xFF4F7DED),
                ),
                _GitHubMetric(
                  width: width,
                  label: 'Otwarte PR',
                  value: _selection == null ? '—' : '$openCount',
                  icon: Icons.call_merge_rounded,
                  color: const Color(0xFF2E9D72),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 18),
        WorkspacePanel(
          title: 'Wybierz repozytorium',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (projects.isNotEmpty) ...[
                Text(
                  'Szybki wybór projektu',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final project in projects)
                      ActionChip(
                        avatar: const Icon(Icons.folder_outlined, size: 17),
                        label: Text(project.name),
                        onPressed: () => _select((
                          accountId: project.mainGithubAccountId!,
                          repository: project.repository!,
                        )),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                const Divider(),
              ],
              WorkspaceRepositoryPicker(
                api: widget.api,
                accounts: widget.accounts,
                onChanged: _select,
                requirePush: false,
              ),
            ],
          ),
        ),
        if (_selection != null) ...[
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pull Requests',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _selection!.repository,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton.filledTonal(
                tooltip: 'Odśwież PR',
                onPressed: _loading ? null : () => _load(),
                icon: const Icon(Icons.refresh_rounded),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _create,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Nowy PR'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final state in [
                ('open', 'Otwarte'),
                ('closed', 'Zamknięte'),
                ('all', 'Wszystkie'),
              ])
                ChoiceChip(
                  label: Text(state.$2),
                  selected: _filter == state.$1,
                  onSelected: _filter == state.$1
                      ? null
                      : (_) {
                          setState(() {
                            _filter = state.$1;
                            _pulls = [];
                          });
                          _load();
                        },
                ),
              if (_pulls.isNotEmpty)
                Chip(
                  avatar: const Icon(Icons.list_alt_rounded, size: 16),
                  label: Text('${_pulls.length} PR'),
                ),
            ],
          ),
          if (_pulls.isNotEmpty) ...[
            const SizedBox(height: 12),
            WorkspaceSearchButton(
              title: 'Szukaj pull requestów',
              value: _pullSearch,
              scope: 'Filtry dotyczą wczytanych PR w wybranym repozytorium i stanie. Użyj „Więcej Pull Requestów”, aby rozszerzyć wyniki.',
              onChanged: (value) => setState(() => _pullSearch = value),
              fields: const [
                WorkspaceSearchField('q', 'Dowolny szczegół', Icons.search),
                WorkspaceSearchField('title', 'Tytuł PR', Icons.call_merge),
                WorkspaceSearchField(
                  'number',
                  'Numer PR',
                  Icons.tag,
                  hint: 'Np. #123',
                ),
                WorkspaceSearchField('author', 'Autor', Icons.person_outline),
                WorkspaceSearchField(
                  'state',
                  'Status PR',
                  Icons.pending_actions,
                  options: {
                    'open': 'Otwarty',
                    'draft': 'Szkic',
                    'closed': 'Zamknięty',
                    'merged': 'Scalony',
                  },
                ),
              ],
            ),
          ],
        ],
        if (_loading) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
        ],
        if (_error != null)
          WorkspacePanel(
            title: 'Nie udało się wczytać PR',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_error!),
                TextButton.icon(
                  onPressed: _loading ? null : () => _load(),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Ponów odczyt'),
                ),
              ],
            ),
          ),
        if (!_loading && _error == null && _selection != null && _pulls.isEmpty)
          _PullEmptyState(filter: _filter),
        if (_pulls.isNotEmpty && visiblePulls.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(child: Text('Nie znaleziono pasujących PR.')),
          ),
        for (final pull in visiblePulls)
          _PullRequestCard(
            pull: pull,
            onTap: () => showDialog<void>(
              context: context,
              builder: (context) => _PullDetail(
                api: widget.api,
                query: _query(_selection!),
                number: _number(pull['number']),
                stages: {
                  for (final team in widget.teams.where(
                    (team) => widget.projects.any(
                      (project) =>
                          project.id == team.projectId &&
                          project.repository == _selection!.repository,
                    ),
                  ))
                    for (final member in team.members)
                      for (final stage in member.stages.where(
                        (stage) =>
                            stage.status != 'APPROVED' &&
                            stage.status != 'CANCELLED',
                      ))
                        stage.id: '${member.name} · ${stage.title}',
                },
              ),
            ),
          ),
        if (_nextPage != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: OutlinedButton.icon(
                onPressed: _loading ? null : () => _load(page: _nextPage!),
                icon: const Icon(Icons.expand_more_rounded),
                label: const Text('Więcej Pull Requestów'),
              ),
            ),
          ),
      ],
    );
  }
}

class _GitHubHero extends StatelessWidget {
  const _GitHubHero({
    required this.connectedAccountCount,
    required this.repository,
    required this.projectCount,
  });

  final int connectedAccountCount;
  final String? repository;
  final int projectCount;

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
          final introduction = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'GITHUB WORKSPACE',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 11,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Kod i współpraca w jednym miejscu',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                repository ?? 'Przeglądaj Pull Requesty i status zmian w swoich repozytoriach.',
                style: const TextStyle(color: Colors.white70, height: 1.4),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _HeroBadge(
                    icon: Icons.account_circle_outlined,
                    label: '$connectedAccountCount aktywnych kont',
                  ),
                  _HeroBadge(
                    icon: Icons.folder_open_outlined,
                    label: '$projectCount projektów',
                  ),
                ],
              ),
            ],
          );
          final emblem = Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(24),
            ),
            child: const Icon(
              Icons.merge_rounded,
              size: 40,
              color: Colors.white,
            ),
          );
          return compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [introduction, const SizedBox(height: 16), emblem],
                )
              : Row(
                  children: [
                    Expanded(child: introduction),
                    const SizedBox(width: 20),
                    emblem,
                  ],
                );
        },
      ),
    );
  }
}

class _HeroBadge extends StatelessWidget {
  const _HeroBadge({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(30),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: Colors.white),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
      ],
    ),
  );
}

class _GitHubMetric extends StatelessWidget {
  const _GitHubMetric({
    required this.width,
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  final double width;
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _PullRequestCard extends StatelessWidget {
  const _PullRequestCard({required this.pull, required this.onTap});

  final Map<String, dynamic> pull;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final state = (pull['state'] as String).toLowerCase();
    final merged = state == 'merged';
    final closed = state == 'closed';
    final draft = state == 'draft';
    final color = merged
        ? const Color(0xFF9270D9)
        : closed
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : draft
        ? const Color(0xFF4F7DED)
        : const Color(0xFF2E9D72);
    final label = merged
        ? 'Scalony'
        : closed
        ? 'Zamknięty'
        : state == 'draft'
        ? 'Wersja robocza'
        : 'Otwarty';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  merged ? Icons.merge_rounded : Icons.call_merge_rounded,
                  color: color,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '#${pull['number']} · ${pull['title']}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 7,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _PullStateBadge(label: label, color: color),
                        _BranchBadge(
                          label: '${pull['head']} → ${pull['base']}',
                        ),
                        Text(
                          '@${pull['author']}',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 16,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PullStateBadge extends StatelessWidget {
  const _PullStateBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.13),
      borderRadius: BorderRadius.circular(30),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700),
    ),
  );
}

class _BranchBadge extends StatelessWidget {
  const _BranchBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(30),
    ),
    child: Text(label, style: Theme.of(context).textTheme.labelSmall),
  );
}

class _PullEmptyState extends StatelessWidget {
  const _PullEmptyState({required this.filter});

  final String filter;

  @override
  Widget build(BuildContext context) => WorkspacePanel(
    title: 'Wszystko na bieżąco',
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Column(
        children: [
          Icon(
            Icons.check_circle_outline_rounded,
            size: 44,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 10),
          Text(
            filter == 'open'
                ? 'Brak otwartych Pull Requestów w tym repozytorium.'
                : 'Brak Pull Requestów dla wybranego filtra.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );
}

class _GitHubModal extends StatelessWidget {
  const _GitHubModal({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onClose,
    required this.content,
    required this.actions,
    this.maxWidth = 920,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback? onClose;
  final Widget content;
  final Widget actions;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 600;
    final availableHeight =
        size.height - MediaQuery.viewInsetsOf(context).bottom - 32;
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 32,
        vertical: compact ? 16 : 32,
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: math
            .max(0.0, math.min(maxWidth, size.width - (compact ? 24 : 64)))
            .toDouble(),
        height: math.max(0.0, math.min(availableHeight * 0.92, 920)).toDouble(),
        child: Column(
          children: [
            Container(
              padding: EdgeInsets.fromLTRB(compact ? 16 : 24, 18, 12, 18),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.58),
                border: Border(
                  bottom: BorderSide(color: scheme.outlineVariant),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(icon, color: scheme.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Zamknij',
                    onPressed: onClose,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(compact ? 16 : 24),
                child: content,
              ),
            ),
            Divider(height: 1, color: scheme.outlineVariant),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 12 : 24,
                vertical: 12,
              ),
              child: actions,
            ),
          ],
        ),
      ),
    );
  }
}

class _CreatePullDialog extends StatefulWidget {
  const _CreatePullDialog({required this.api, required this.query});
  final ApiClient api;
  final String query;
  @override
  State<_CreatePullDialog> createState() => _CreatePullDialogState();
}

class _CreatePullDialogState extends State<_CreatePullDialog> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController(),
      _head = TextEditingController(),
      _base = TextEditingController(text: 'main'),
      _body = TextEditingController();
  bool _draft = true, _saving = false;
  String? _error;
  @override
  void dispose() {
    _title.dispose();
    _head.dispose();
    _base.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await widget.api.request(
        '/workspace/github/pulls?${widget.query}',
        method: 'POST',
        data: {
          'title': _title.text.trim(),
          'head': _head.text.trim(),
          'base': _base.text.trim(),
          'body': _body.text,
          'draft': _draft,
        },
      );
      _number(_object(result['pull'])['number']);
      if (mounted) Navigator.pop(context, true);
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _error =
              '$error\nPrzed ponowieniem sprawdź listę PR — odpowiedź mogła zostać utracona.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _GitHubModal(
    title: 'Utwórz Pull Request',
    subtitle: 'Uzupełnij informacje o zmianach przed wysłaniem na GitHub.',
    icon: Icons.add_link_rounded,
    maxWidth: 760,
    onClose: _saving ? null : () => Navigator.pop(context),
    content: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary
                  .withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 20),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Gałąź źródłowa musi już istnieć na GitHub. '
                    'Ta operacja nie wykonuje pusha ani merge.',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          _GitHubFormHeading(
            icon: Icons.edit_note_rounded,
            title: 'Opis zmiany',
            subtitle: 'Krótko opisz, czego dotyczy Pull Request.',
          ),
          const SizedBox(height: 12),
          WorkspaceTextField(
            controller: _title,
            label: 'Tytuł PR',
            maxLength: 200,
            isRequired: true,
            enabled: !_saving,
          ),
          WorkspaceTextField(
            controller: _body,
            label: 'Opis PR',
            maxLength: 20000,
            lines: 3,
            enabled: !_saving,
          ),
          const SizedBox(height: 8),
          _GitHubFormHeading(
            icon: Icons.account_tree_outlined,
            title: 'Gałęzie',
            subtitle: 'Wybierz istniejącą gałąź źródłową i docelową.',
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final source = WorkspaceTextField(
                controller: _head,
                label: 'Gałąź źródłowa',
                maxLength: 250,
                isRequired: true,
                enabled: !_saving,
              );
              final target = WorkspaceTextField(
                controller: _base,
                label: 'Gałąź docelowa',
                maxLength: 250,
                isRequired: true,
                enabled: !_saving,
              );
              if (constraints.maxWidth < 520) {
                return Column(children: [source, target]);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: source),
                  const SizedBox(width: 16),
                  Expanded(child: target),
                ],
              );
            },
          ),
          Card(
            margin: const EdgeInsets.only(top: 4),
            child: SwitchListTile(
              secondary: const Icon(Icons.edit_document),
              title: const Text('Wersja robocza (draft)'),
              subtitle: const Text(
                'Utwórz PR jako szkic, który nie wymaga jeszcze review.',
              ),
              value: _draft,
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _draft = value),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            _GitHubErrorBanner(message: _error!),
          ],
        ],
      ),
    ),
    actions: Row(
      children: [
        Expanded(
          child: Text(
            'Wysyłasz do GitHub',
            style: Theme.of(context).textTheme.bodySmall,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Anuluj'),
        ),
        const SizedBox(width: 8),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.call_merge_rounded),
          label: Text(_saving ? 'Zapisywanie…' : 'Utwórz PR'),
        ),
      ],
    ),
  );
}

class _PullDetail extends StatefulWidget {
  const _PullDetail({
    required this.api,
    required this.query,
    required this.number,
    required this.stages,
  });
  final ApiClient api;
  final String query;
  final int number;
  final Map<String, String> stages;
  @override
  State<_PullDetail> createState() => _PullDetailState();
}

class _PullDetailState extends State<_PullDetail> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _sending = false;
  String? _stageId;
  final _comment = TextEditingController();

  Future<void> _linkStage() async {
    final stageId = _stageId;
    if (stageId == null) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final result = await widget.api.request(
        '/workspace/github/pulls/${widget.number}/link-stage?${widget.query}',
        method: 'POST',
        data: {'stageId': stageId},
      );
      final botId = _text(result['botId']);
      final prId = _text(result['pullRequestId']);
      if (!mounted) return;
      final router = GoRouter.of(context);
      Navigator.pop(context);
      router.go('/bots/$botId/pull-requests/$prId');
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await widget.api.request(
        '/workspace/github/pulls/${widget.number}?${widget.query}',
      );
      _object(data['pull']);
      _objects(data['files']);
      _objects(data['comments']);
      _objects(data['checks']);
      _objects(data['statuses']);
      _text(data['ciSha']);
      if (mounted) {
        setState(() {
          _data = data;
          _error = null;
        });
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _send() async {
    if (_comment.text.trim().isEmpty) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/github/pulls/${widget.number}/comments?${widget.query}',
        method: 'POST',
        data: {'body': _comment.text.trim()},
      );
      _object(response['comment']);
      _comment.clear();
      await _load();
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _error =
              '$error\nPrzed ponowieniem odśwież komentarze; nie ponawiamy zapisu automatycznie.',
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final pull = data == null ? null : _object(data['pull']);
    final title = pull == null
        ? 'Pull Request #${widget.number}'
        : _text(pull['title']);
    final body = pull == null ? '' : pull['body'] as String? ?? '';
    return _GitHubModal(
      title: 'PR #${widget.number}',
      subtitle: title,
      icon: Icons.call_merge_rounded,
      maxWidth: 1050,
      onClose: _sending ? null : () => Navigator.pop(context),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) _GitHubErrorBanner(message: _error!),
          if (data == null && _error == null) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
            const Text('Pobieram szczegóły PR, CI, pliki i komentarze…'),
          ],
          if (data != null) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _BranchBadge(
                          label: '${pull!['head']} → ${pull['base']}',
                        ),
                        _PullStateBadge(
                          label: _pullStateLabel(_text(pull['state'])),
                          color: _pullStateColor(context, _text(pull['state'])),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _open(context, _text(pull['url'])),
                          icon: const Icon(Icons.open_in_new_rounded),
                          label: const Text('Otwórz na GitHub'),
                        ),
                        if (widget.stages.isNotEmpty)
                          FilledButton.tonalIcon(
                            onPressed: _sending || _stageId == null
                                ? null
                                : _linkStage,
                            icon: const Icon(Icons.fact_check_outlined),
                            label: const Text('Powiąż z etapem review'),
                          ),
                      ],
                    ),
                    if (widget.stages.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: _stageId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Etap bota do review',
                        ),
                        items: [
                          for (final stage in widget.stages.entries)
                            DropdownMenuItem(
                              value: stage.key,
                              child: Text(
                                stage.value,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: _sending
                            ? null
                            : (value) => setState(() => _stageId = value),
                      ),
                    ],
                    if (body.trim().isNotEmpty) ...[
                      const SizedBox(height: 14),
                      const Divider(),
                      SelectableText(body),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            _GitHubSection(
              icon: Icons.verified_outlined,
              title: 'CI i statusy',
              trailing: Text(
                '${_objects(data['checks']).length + _objects(data['statuses']).length} wyników',
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText('Sprawdzone SHA: ${data['ciSha']}'),
                  if (_objects(data['checks']).isEmpty &&
                      _objects(data['statuses']).isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'Brak wyników CI. Nie oznacza to zaliczonych testów.',
                      ),
                    ),
                  for (final check in _objects(data['checks']))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        check['conclusion'] == 'success'
                            ? Icons.check_circle_outline_rounded
                            : Icons.pending_outlined,
                        color: check['conclusion'] == 'success'
                            ? const Color(0xFF2E9D72)
                            : const Color(0xFFE0A344),
                      ),
                      title: Text(_text(check['name'])),
                      subtitle: Text(
                        '${check['status']} · ${check['conclusion'] ?? 'w toku'}',
                      ),
                    ),
                  for (final status in _objects(data['statuses']))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.rule_folder_outlined),
                      title: Text(_text(status['context'])),
                      subtitle: Text(_text(status['state'])),
                    ),
                  if (data['truncated'] == true)
                    const _GitHubWarningBanner(
                      message:
                          'Raport jest częściowy (paginacja GitHub). '
                          'Pełny wynik sprawdź na GitHub; nie traktuj go '
                          'jako kompletnego dowodu zatwierdzenia.',
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            _GitHubSection(
              icon: Icons.difference_outlined,
              title: 'Zmienione pliki',
              trailing: Text('${_objects(data['files']).length}'),
              child: _objects(data['files']).isEmpty
                  ? const Text('Brak plików do wyświetlenia.')
                  : Column(
                      children: [
                        for (final file in _objects(data['files']))
                          ExpansionTile(
                            tilePadding: EdgeInsets.zero,
                            title: Text(_text(file['filename'])),
                            subtitle: Text(
                              '${file['status']} · +${file['additions']} / '
                              '-${file['deletions']}',
                            ),
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(12),
                                child: SelectableText(
                                  file['patch'] as String? ??
                                      'Brak tekstowego diffu (np. plik binarny '
                                          'lub ograniczenie GitHub).',
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 8),
            _GitHubSection(
              icon: Icons.forum_outlined,
              title: 'Komentarze',
              trailing: Text('${_objects(data['comments']).length}'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_objects(data['comments']).isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: Text('Nie ma jeszcze komentarzy do tego PR.'),
                    ),
                  for (final comment in _objects(data['comments']))
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.person_outline_rounded),
                        ),
                        title: Text(
                          _text(
                            _object(
                              comment['user'] ?? {'login': '[deleted]'},
                            )['login'],
                          ),
                        ),
                        subtitle: SelectableText(_text(comment['body'])),
                      ),
                    ),
                  TextField(
                    controller: _comment,
                    enabled: !_sending,
                    maxLength: 20000,
                    minLines: 2,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: 'Dodaj komentarz',
                      hintText: 'Napisz wiadomość do zespołu…',
                      alignLabelWithHint: true,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: _sending ? null : _send,
                      icon: _sending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.send_rounded),
                      label: Text(
                        _sending ? 'Wysyłanie…' : 'Wyślij komentarz na GitHub',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
      actions: Row(
        children: [
          Expanded(
            child: Text(
              'Informacje pobierane bezpośrednio z GitHub',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          TextButton.icon(
            onPressed: _sending ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Odśwież'),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _sending ? null : () => Navigator.pop(context),
            child: const Text('Zamknij'),
          ),
        ],
      ),
    );
  }
}

String _pullStateLabel(String state) => switch (state.toLowerCase()) {
  'merged' => 'Scalony',
  'closed' => 'Zamknięty',
  'draft' => 'Wersja robocza',
  _ => 'Otwarty',
};

Color _pullStateColor(BuildContext context, String state) =>
    switch (state.toLowerCase()) {
      'merged' => const Color(0xFF9270D9),
      'closed' => Theme.of(context).colorScheme.onSurfaceVariant,
      _ => const Color(0xFF2E9D72),
    };

class _GitHubFormHeading extends StatelessWidget {
  const _GitHubFormHeading({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, color: Theme.of(context).colorScheme.primary),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    ],
  );
}

class _GitHubSection extends StatelessWidget {
  const _GitHubSection({
    required this.icon,
    required this.title,
    required this.child,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    ),
  );
}

class _GitHubErrorBanner extends StatelessWidget {
  const _GitHubErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ],
      ),
    );
  }
}

class _GitHubWarningBanner extends StatelessWidget {
  const _GitHubWarningBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    const color = Color(0xFFE0A344);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ],
      ),
    );
  }
}
