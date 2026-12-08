import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/api.dart';
import 'workspace_data.dart';
import 'workspace_dashboard.dart';
import 'workspace_files_panel.dart';
import 'workspace_project_charts.dart';
import 'workspace_repository_picker.dart';
import 'workspace_roadmap.dart';
import 'workspace_shell.dart';
import 'workspace_search.dart';
import 'workspace_team_activity.dart';
import 'workspace_team_template_creator.dart';
import 'workspace_tasks.dart';
import 'workspace_task_graph.dart';
import 'workspace_analysis.dart';
import 'workspace_teams_page.dart';
import 'workspace_project_teams.dart';
import 'workspace_maintenance.dart';
import 'workspace_project_brief_background.dart';
import 'workspace_project_brief_generator.dart';

String _workspaceBotCountLabel(int count) {
  final lastTwo = count % 100;
  final last = count % 10;
  final noun = count == 1
      ? 'bot'
      : last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14)
      ? 'boty'
      : 'botów';
  return '$count $noun';
}

String _workspaceDocumentCountLabel(int count) {
  final lastTwo = count % 100;
  final last = count % 10;
  final noun = count == 1
      ? 'dokument'
      : last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14)
      ? 'dokumenty'
      : 'dokumentów';
  return '$count $noun';
}

String _workspaceTaskCountLabel(int count) {
  final lastTwo = count % 100;
  final last = count % 10;
  final noun = count == 1
      ? 'zadanie'
      : last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14)
      ? 'zadania'
      : 'zadań';
  return '$count $noun';
}

typedef WorkspaceProjectEditorResult = ({String id, int teamTab, bool isDraft});

Future<WorkspaceProjectEditorResult?> showWorkspaceProjectEditor(
  BuildContext context, {
  required ApiClient api,
  required List<WorkspaceAccount> accounts,
  List<WorkspaceTeam> teams = const [],
  List<WorkspaceRole> roles = const [],
  WorkspaceProject? project,
  WorkspaceProjectDraft? draft,
  WorkspaceAssistantConversation? assistantConversation,
  required VoidCallback onWorkspaceChanged,
  Future<void> Function(WorkspaceProjectBriefGeneration?)?
  onProjectBriefGenerationChanged,
  VoidCallback? onBackgrounded,
}) => showDialog<WorkspaceProjectEditorResult>(
  context: context,
  barrierDismissible: false,
  builder: (context) => _ProjectEditor(
    project: project,
    teams: teams,
    roles: roles,
    accounts: accounts,
    api: api,
    draft: draft,
    assistantConversation: assistantConversation,
    onWorkspaceChanged: onWorkspaceChanged,
    onProjectBriefGenerationChanged: onProjectBriefGenerationChanged,
    onBackgrounded: onBackgrounded,
  ),
);

class WorkspaceProjectsPage extends StatefulWidget {
  const WorkspaceProjectsPage({
    required this.projects,
    required this.teams,
    this.drafts = const [],
    required this.accounts,
    required this.api,
    required this.onChanged,
    required this.onConnectAccounts,
    this.selectedProjectId,
    this.onProjectDetailsClosed,
    this.onProjectBriefGenerationChanged,
    this.onResumeActiveGeneration,
    this.onBackgrounded,
    this.roles = const [],
    this.mandatoryLeaderBotIds = const {},
    this.sourceMode = false,
    super.key,
  });

  final List<WorkspaceProject> projects;
  final List<WorkspaceTeam> teams;
  final List<WorkspaceProjectDraft> drafts;
  final List<WorkspaceAccount> accounts;
  final ApiClient api;
  final VoidCallback onChanged;
  final VoidCallback onConnectAccounts;
  final String? selectedProjectId;
  final VoidCallback? onProjectDetailsClosed;
  final Future<void> Function(WorkspaceProjectBriefGeneration?)?
  onProjectBriefGenerationChanged;
  final Future<bool> Function(WorkspaceProjectDraft)? onResumeActiveGeneration;
  final VoidCallback? onBackgrounded;
  final List<WorkspaceRole> roles;
  final Set<String> mandatoryLeaderBotIds;
  final bool sourceMode;

  @override
  State<WorkspaceProjectsPage> createState() => _WorkspaceProjectsPageState();
}

class _WorkspaceProjectsPageState extends State<WorkspaceProjectsPage> {
  late String? _selectedId = widget.selectedProjectId;
  String? _downloadId;
  int? _projectFocusTeamTab;
  int _projectDetailTab = 0;
  String? _error;
  WorkspaceSearchQuery _search = const WorkspaceSearchQuery();

  @override
  void didUpdateWidget(covariant WorkspaceProjectsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedProjectId != oldWidget.selectedProjectId) {
      _selectedId = widget.selectedProjectId;
      _projectFocusTeamTab = null;
      _projectDetailTab = 0;
    }
  }

  Future<void> _edit([WorkspaceProject? project]) =>
      _openEditor(project: project);

  Future<void> _resumeDraft(WorkspaceProjectDraft draft) async {
    if (await widget.onResumeActiveGeneration?.call(draft) == true) return;
    await _openEditor(draft: draft);
  }

  Future<void> _openEditor({
    WorkspaceProject? project,
    WorkspaceProjectDraft? draft,
  }) async {
    final result = await showWorkspaceProjectEditor(
      context,
      project: project,
      draft: draft,
      teams: widget.teams,
      roles: widget.roles,
      accounts: widget.accounts,
      api: widget.api,
      onWorkspaceChanged: widget.onChanged,
      onProjectBriefGenerationChanged: widget.onProjectBriefGenerationChanged,
      onBackgrounded: widget.onBackgrounded,
    );
    if (result == null || !mounted) return;
    setState(() {
      _selectedId = result.isDraft ? null : result.id;
      _projectFocusTeamTab = result.teamTab;
    });
    widget.onChanged();
  }

  Future<void> _deleteProject(WorkspaceProject project) => _deleteProjectById(
    project.id,
    project.name,
    isWorking: project.isWorking,
  );

  Future<void> _deleteProjectById(
    String id,
    String name, {
    bool isWorking = false,
  }) async {
    if (isWorking) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Zatrzymaj wszystkie zadania projektu przed jego usunięciem.',
          ),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usuń projekt?'),
        content: Text(
          'Projekt „$name” i jego zespoły zostaną ukryte. Zapisane zadania, pliki i historia pozostaną zachowane.',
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
        '/workspace/projects/${Uri.encodeComponent(id)}',
        method: 'DELETE',
      );
      setState(() {
        if (_selectedId == id) _selectedId = null;
        _error = null;
      });
      widget.onChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Projekt został ukryty. Dane zachowano.'),
          ),
        );
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _download(WorkspaceDocument document) async {
    setState(() {
      _downloadId = document.id;
      _error = null;
    });
    try {
      final bytes = await widget.api.downloadProjectDocument(
        documentId: document.id,
        version: document.version,
      );
      if (!mounted) return;
      await FilePicker.saveFile(
        fileName: document.filename,
        bytes: bytes,
        mimeType: 'application/pdf',
      );
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się pobrać PDF-a: $error');
      }
    } finally {
      if (mounted) setState(() => _downloadId = null);
    }
  }

  Widget _details(WorkspaceProject project) {
    final teams = widget.teams
        .where((team) => team.projectId == project.id)
        .toList();
    final memberNames = {
      for (final team in teams)
        for (final member in team.members) member.botId: member.name,
    };
    final done = project.tasks
        .where((task) => task.status == 'COMPLETED')
        .length;
    final tabs = widget.sourceMode
        ? ['Przegląd', 'Roadmapa i zadania', 'Zespoły']
        : [
            'Przegląd',
            'Roadmapa i zadania',
            'Zespoły',
            'Utrzymanie',
            'Materiały',
          ];
    final activeTasks = project.tasks.where(
      (task) => task.status != 'COMPLETED',
    );
    final completedTasks = project.tasks.where(
      (task) => task.status == 'COMPLETED',
    );
    final section = switch (_projectDetailTab) {
      0 => <Widget>[
        for (final team in teams)
          WorkspaceTeamCard(
            key: ValueKey('project-approval-${project.id}-${team.id}'),
            team: team,
            api: widget.api,
            approvalsOnly: true,
            onOpen: null,
            onChanged: widget.onChanged,
          ),
        WorkspacePanel(
          title: 'Podsumowanie projektu',
          trailing: Wrap(
            spacing: 8,
            children: [
              if (!widget.sourceMode) ...[
                OutlinedButton.icon(
                  onPressed: () => _edit(project),
                  icon: const Icon(Icons.edit),
                  label: const Text('Edytuj opis i materiały'),
                ),
                OutlinedButton.icon(
                  onPressed: project.isWorking
                      ? null
                      : () => _deleteProject(project),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Usuń'),
                ),
              ],
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                project.projectType == 'APPLICATION_MAINTENANCE'
                    ? 'Utrzymanie aplikacji'
                    : 'Tworzenie aplikacji',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 8),
              SelectableText(
                project.repository ?? 'Brak przypisanego repozytorium',
              ),
              const SizedBox(height: 8),
              SelectableText(project.description),
              if (project.isWorking)
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.pending_outlined),
                    title: Text('Projekt wykonuje pracę'),
                    subtitle: Text(
                      'Zatrzymaj wszystkie zadania przed jego usunięciem.',
                    ),
                  ),
                ),
            ],
          ),
        ),
        WorkspaceProjectAnalytics(
          tasks: project.tasks,
          teamCount: teams.length,
        ),
      ],
      1 => <Widget>[
        if (teams.isEmpty)
          WorkspacePanel(
            title: 'Roadmapa',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Dodaj zespół projektu, aby otworzyć canvas Road Map i '
                  'planować etapy oraz zadania.',
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () => setState(() => _projectDetailTab = 2),
                  icon: const Icon(Icons.groups_outlined),
                  label: const Text('Przejdź do zespołów'),
                ),
              ],
            ),
          )
        else
          for (final team in teams)
            _ProjectTeamWorkspace(
              key: ValueKey('project-team-${project.id}-${team.id}'),
              project: project,
              team: team,
              roles: widget.roles,
              mandatoryLeaderBotIds: widget.mandatoryLeaderBotIds,
              accounts: widget.accounts,
              initialTab: _projectFocusTeamTab ?? 0,
              api: widget.api,
              onChanged: widget.onChanged,
              allowAiRoadmapGeneration: !widget.sourceMode,
            ),
        WorkspacePanel(
          title: 'Aktywne zadania',
          child: activeTasks.isEmpty
              ? const Text('Brak aktywnych zadań w tym projekcie.')
              : Column(
                  children: [
                    for (final task in activeTasks)
                      ListTile(
                        leading: const Icon(Icons.pending_actions_outlined),
                        title: Text(task.title),
                        subtitle: Text(
                          '${task.botId == null ? 'Bez przypisania' : memberNames[task.botId] ?? 'Bot ${task.botId}'} · ${workspaceTaskStatuses[task.status]}',
                        ),
                      ),
                  ],
                ),
        ),
        WorkspacePanel(
          title: 'Ukończone zadania',
          child: completedTasks.isEmpty
              ? const Text('Nie ma jeszcze ukończonych zadań.')
              : Column(
                  children: [
                    for (final task in completedTasks)
                      ListTile(
                        leading: const Icon(Icons.check_circle),
                        title: Text(task.title),
                        subtitle: Text(
                          '${task.botId == null ? 'Bez przypisania' : memberNames[task.botId] ?? 'Bot ${task.botId}'} · ${workspaceTaskStatuses[task.status]} · priorytet: ${workspaceTaskPriorities[task.priority]}${task.description.isEmpty ? '' : '\n${task.description}'}',
                        ),
                      ),
                  ],
                ),
        ),
      ],
      2 => <Widget>[
        ProjectTeamsPanel(
          key: ValueKey('project-teams-${project.id}'),
          project: project,
          teams: teams,
          availableTeams: widget.teams,
          roles: widget.roles,
          api: widget.api,
          onChanged: widget.onChanged,
          onGenerationChanged: widget.onProjectBriefGenerationChanged,
        ),
      ],
      3 => <Widget>[
        WorkspaceMaintenancePanel(
          key: ValueKey('project-maintenance-${project.id}'),
          projectId: project.id,
          teams: teams,
          api: widget.api,
          onChanged: widget.onChanged,
        ),
      ],
      _ => <Widget>[
        WorkspacePanel(
          title: 'Dostarczone dokumenty',
          child: Text(
            'Dostarczone dokumenty: ${project.documents.length + project.files.length} (PDF, obrazy i inne pliki). Materiały są wspólne dla zespołów projektu.',
          ),
        ),
        WorkspacePanel(
          title: 'Opis zadania i materiały dla zespołu',
          child: SelectableText(
            project.brief.isEmpty
                ? 'Nie dodano jeszcze pełnego opisu zadania.'
                : project.brief,
          ),
        ),
        WorkspacePanel(
          title: 'Profil projektu · kontekst dla botów',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                project.repositoryContext.isEmpty
                    ? 'Nie zapisano jeszcze kontekstu repozytorium.'
                    : project.repositoryContext,
              ),
              const SizedBox(height: 12),
              const Text(
                'Skanowanie z AI będzie dostępne po konfiguracji OpenRouter. Nie zastępujemy go samą listą plików repozytorium.',
              ),
            ],
          ),
        ),
        WorkspaceFilesPanel(
          key: ValueKey('project-files-${project.id}'),
          api: widget.api,
          collection: 'projects',
          ownerId: project.id,
          files: project.files,
          onChanged: widget.onChanged,
        ),
        if (project.documents.any((document) => document.teamId == null))
          WorkspacePanel(
            title: 'Wcześniej zapisane dokumenty PDF',
            child: Column(
              children: [
                for (final document in project.documents.where(
                  (document) => document.teamId == null,
                ))
                  ListTile(
                    leading: const Icon(Icons.picture_as_pdf),
                    title: Text(document.filename),
                    subtitle: Text('Wersja ${document.version}'),
                    trailing: IconButton(
                      tooltip: 'Pobierz ${document.filename}',
                      onPressed: _downloadId != null
                          ? null
                          : () => _download(document),
                      icon: const Icon(Icons.download),
                    ),
                  ),
                if (_downloadId != null) const LinearProgressIndicator(),
              ],
            ),
          ),
      ],
    };
    final completedRatio = project.tasks.isEmpty
        ? 0.0
        : done / project.tasks.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.sourceMode)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () {
                setState(() {
                  _selectedId = null;
                  _projectFocusTeamTab = null;
                  _projectDetailTab = 0;
                  _error = null;
                });
                widget.onProjectDetailsClosed?.call();
              },
              icon: const Icon(Icons.arrow_back),
              label: const Text('Lista projektów'),
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        project.name,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    if (!widget.sourceMode)
                      IconButton(
                        tooltip: 'Edytuj projekt',
                        onPressed: () => _edit(project),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Chip(
                      avatar: const Icon(Icons.groups_outlined, size: 18),
                      label: Text('${teams.length} zespołów'),
                    ),
                    Chip(
                      avatar: const Icon(Icons.task_alt, size: 18),
                      label: Text(
                        '$done/${project.tasks.length} ukończonych zadań',
                      ),
                    ),
                    Chip(
                      avatar: const Icon(Icons.folder_open_outlined, size: 18),
                      label: Text(
                        '${project.documents.length + project.files.length} materiałów',
                      ),
                    ),
                  ],
                ),
                if (project.tasks.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: completedRatio),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (index, tab) in tabs.indexed)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(tab),
                    selected: _projectDetailTab == index,
                    onSelected: (_) =>
                        setState(() => _projectDetailTab = index),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        ...section,
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.projects
        .where((project) => project.id == _selectedId)
        .firstOrNull;
    if (selected != null) return _details(selected);
    final connected = widget.accounts.any((account) => account.active);
    final projects = widget.projects.where((project) {
      final complete =
          project.tasks.isNotEmpty &&
          project.tasks.every((task) => task.status == 'COMPLETED');
      return _search.matches({
        'q': [project.name, project.repository ?? '', project.description],
        'name': [project.name],
        'repository': [project.repository ?? ''],
        'description': [project.description],
        'type': [project.projectType],
        'status': [
          if (complete) 'completed',
          if (project.tasks.any((task) => task.status != 'COMPLETED')) 'active',
        ],
      });
    }).toList();
    final taskCount = widget.projects.fold<int>(
      0,
      (sum, project) => sum + project.tasks.length,
    );
    final inProgressCount = widget.projects.fold<int>(
      0,
      (sum, project) =>
          sum +
          project.tasks.where((task) => task.status == 'IN_PROGRESS').length,
    );
    final completedCount = widget.projects.fold<int>(
      0,
      (sum, project) =>
          sum +
          project.tasks.where((task) => task.status == 'COMPLETED').length,
    );
    final documentCount = widget.projects.fold<int>(
      0,
      (sum, project) => sum + project.documents.length + project.files.length,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ProjectsHero(
          connected: connected,
          onAdd: connected ? _edit : null,
          onConnect: widget.onConnectAccounts,
        ),
        if (widget.drafts.isNotEmpty) ...[
          const SizedBox(height: 16),
          WorkspacePanel(
            title: 'Projekty robocze',
            child: Column(
              children: [
                for (final draft in widget.drafts)
                  Card(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final compact = constraints.maxWidth < 560;
                          final details = Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                draft.name,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                draft.taskCount == 0
                                    ? 'Projekt wymaga dokończenia. Zadania pojawią się po ich wygenerowaniu.'
                                    : 'Wygenerowane zadania (${_workspaceTaskCountLabel(draft.taskCount)}) są nieaktywne. Dokończ projekt, aby móc je uruchomić.',
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                              if (draft.repository != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  draft.repository!,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                ),
                              ],
                              if (draft.tasks.isNotEmpty) ...[
                                const Divider(height: 20),
                                for (final task in draft.tasks.take(3))
                                  ListTile(
                                    dense: true,
                                    enabled: false,
                                    contentPadding: EdgeInsets.zero,
                                    leading: const Icon(Icons.lock_outline),
                                    title: Text(task.title),
                                    subtitle: const Text(
                                      'Uzupełnij projekt do końca, aby odblokować to zadanie.',
                                    ),
                                  ),
                                if (draft.taskCount > draft.tasks.length)
                                  Text(
                                    'i ${_workspaceTaskCountLabel(draft.taskCount - draft.tasks.length)} oczekuje na dokończenie projektu',
                                  ),
                              ],
                            ],
                          );
                          final action = Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: () => _resumeDraft(draft),
                                icon: const Icon(Icons.edit_note_outlined),
                                label: const Text('Dokończ projekt'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () =>
                                    _deleteProjectById(draft.id, draft.name),
                                icon: const Icon(Icons.delete_outline),
                                label: const Text('Usuń projekt roboczy'),
                              ),
                            ],
                          );
                          if (compact) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                details,
                                const SizedBox(height: 12),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: action,
                                ),
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(child: details),
                              const SizedBox(width: 12),
                              action,
                            ],
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth < 520 ? 2 : 4;
            final spacing = 12.0;
            final width =
                (constraints.maxWidth - spacing * (columns - 1)) / columns;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                _OverviewMetric(
                  width: width,
                  label: 'Projekty',
                  value: '${widget.projects.length}',
                  icon: Icons.folder_copy_outlined,
                  accent: Theme.of(context).colorScheme.primary,
                ),
                _OverviewMetric(
                  width: width,
                  label: 'W trakcie',
                  value: '$inProgressCount',
                  icon: Icons.timelapse_rounded,
                  accent: const Color(0xFF4F7DED),
                ),
                _OverviewMetric(
                  width: width,
                  label: 'Ukończone',
                  value: '$completedCount / $taskCount',
                  icon: Icons.task_alt_rounded,
                  accent: const Color(0xFF2E9D72),
                ),
                _OverviewMetric(
                  width: width,
                  label: 'Dostarczone dokumenty',
                  value: '$documentCount',
                  icon: Icons.attach_file_rounded,
                  accent: const Color(0xFFE07A58),
                ),
              ],
            );
          },
        ),
        if (widget.projects.isNotEmpty && _search.isEmpty) ...[
          const SizedBox(height: 12),
          WorkspaceProjectsAnalytics(
            projects: widget.projects,
            onProjectTap: (id) => setState(() {
              _selectedId = id;
              _projectFocusTeamTab = null;
              _projectDetailTab = 0;
              _error = null;
            }),
          ),
        ],
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(
              child: Text(
                'Twoje projekty',
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            Text(
              '${projects.length}',
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (widget.projects.isNotEmpty) ...[
          WorkspaceSearchButton(
            title: 'Szukaj projektów',
            value: _search,
            onChanged: (value) => setState(() => _search = value),
            fields: const [
              WorkspaceSearchField('q', 'Dowolny szczegół', Icons.search),
              WorkspaceSearchField(
                'name',
                'Nazwa projektu',
                Icons.folder_outlined,
              ),
              WorkspaceSearchField('repository', 'Repozytorium', Icons.code),
              WorkspaceSearchField(
                'description',
                'Opis',
                Icons.description_outlined,
              ),
              WorkspaceSearchField(
                'type',
                'Typ projektu',
                Icons.category_outlined,
                options: {
                  'APPLICATION_CREATION': 'Tworzenie aplikacji',
                  'APPLICATION_MAINTENANCE': 'Utrzymanie aplikacji',
                },
              ),
              WorkspaceSearchField(
                'status',
                'Status',
                Icons.pending_actions,
                options: {'active': 'Aktywne', 'completed': 'Zakończone'},
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (widget.projects.isEmpty && widget.drafts.isEmpty)
          _ProjectEmptyState(
            connected: connected,
            onAdd: connected ? _edit : null,
            onConnect: widget.onConnectAccounts,
          )
        else if (widget.projects.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                'Dokończ projekt roboczy, aby opublikować go na liście projektów.',
                textAlign: TextAlign.center,
              ),
            ),
          )
        else if (projects.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text('Nie znaleziono projektów pasujących do filtrów.'),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 720;
              final cardWidth = wide
                  ? (constraints.maxWidth - 14) / 2
                  : constraints.maxWidth;
              return Wrap(
                spacing: 14,
                runSpacing: 14,
                children: [
                  for (final project in projects)
                    SizedBox(
                      width: cardWidth,
                      child: _ProjectCard(
                        project: project,
                        teamCount: widget.teams
                            .where((team) => team.projectId == project.id)
                            .length,
                        onTap: () => setState(() {
                          _selectedId = project.id;
                          _projectFocusTeamTab = null;
                          _error = null;
                        }),
                        onDelete: () => _deleteProject(project),
                        approvals: [
                          for (final team in widget.teams.where(
                            (team) => team.projectId == project.id,
                          ))
                            WorkspaceTeamCard(
                              key: ValueKey('project-card-approval-${team.id}'),
                              team: team,
                              api: widget.api,
                              approvalsOnly: true,
                              onOpen: null,
                              onChanged: widget.onChanged,
                            ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _ProjectsHero extends StatelessWidget {
  const _ProjectsHero({
    required this.connected,
    required this.onAdd,
    required this.onConnect,
  });

  final bool connected;
  final VoidCallback? onAdd;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xff31205a), Color(0xff54213d)],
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
                'PRZESTRZEŃ PROJEKTÓW',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Wszystko w jednym miejscu',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Projekty, zespoły AI i dokumenty PDF — '
                'przejrzyście i pod ręką.',
                style: TextStyle(color: Colors.white70, height: 1.4),
              ),
            ],
          );
          final action = FilledButton.icon(
            onPressed: connected ? onAdd : onConnect,
            icon: Icon(connected ? Icons.add_rounded : Icons.link_rounded),
            label: Text(connected ? 'Dodaj projekt' : 'Połącz GitHub'),
            style: FilledButton.styleFrom(
              foregroundColor: const Color(0xff31205a),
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

class _OverviewMetric extends StatelessWidget {
  const _OverviewMetric({
    required this.width,
    required this.label,
    required this.value,
    required this.icon,
    required this.accent,
  });

  final double width;
  final String label;
  final String value;
  final IconData icon;
  final Color accent;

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
            Icon(icon, color: accent),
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

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    required this.project,
    required this.teamCount,
    required this.onTap,
    required this.onDelete,
    required this.approvals,
  });

  final WorkspaceProject project;
  final int teamCount;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final List<Widget> approvals;

  @override
  Widget build(BuildContext context) {
    final documentCount = project.documents.length + project.files.length;
    final completed = project.tasks
        .where((task) => task.status == 'COMPLETED')
        .length;
    final progress = project.tasks.isEmpty
        ? 0.0
        : completed / project.tasks.length;
    final complete = project.tasks.isNotEmpty && progress == 1;
    final scheme = Theme.of(context).colorScheme;
    final accent = complete ? const Color(0xFF2E9D72) : const Color(0xFF4F7DED);
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.11),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.folder_copy_outlined,
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          project.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          project.repository ?? 'Bez repozytorium',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          project.projectType == 'APPLICATION_MAINTENANCE'
                              ? 'Utrzymanie aplikacji'
                              : 'Tworzenie aplikacji',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: project.isWorking
                        ? 'Nie można usunąć projektu podczas pracy'
                        : 'Opcje projektu',
                    onSelected: (value) {
                      if (value == 'delete') onDelete();
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'delete',
                        enabled: !project.isWorking,
                        child: Text('Usuń projekt'),
                      ),
                    ],
                    child: const Icon(Icons.more_vert_rounded),
                  ),
                ],
              ),
              if (project.description.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  project.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: LinearProgressIndicator(
                        minHeight: 7,
                        value: progress,
                        color: accent,
                        backgroundColor: scheme.surfaceContainerHighest,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${(progress * 100).round()}%',
                    style: Theme.of(context).textTheme.labelLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _ProjectInfoChip(
                    icon: Icons.task_alt_outlined,
                    label: '$completed/${project.tasks.length} zadań',
                  ),
                  _ProjectInfoChip(
                    icon: Icons.groups_2_outlined,
                    label: '$teamCount zespołów',
                  ),
                  _ProjectInfoChip(
                    icon: Icons.attach_file_rounded,
                    label: _workspaceDocumentCountLabel(documentCount),
                  ),
                ],
              ),
              ...approvals,
            ],
          ),
        ),
      ),
    );
  }
}

class _ProjectInfoChip extends StatelessWidget {
  const _ProjectInfoChip({required this.icon, required this.label});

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

class _ProjectEmptyState extends StatelessWidget {
  const _ProjectEmptyState({
    required this.connected,
    required this.onAdd,
    required this.onConnect,
  });

  final bool connected;
  final VoidCallback? onAdd;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) => WorkspacePanel(
    title: 'Zacznij od pierwszego projektu',
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          Icon(
            Icons.folder_open_rounded,
            size: 48,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 12),
          const Text(
            'Dodaj projekt, aby zebrać w jednym miejscu repozytorium, zespoły '
            'i dokumenty PDF.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: connected ? onAdd : onConnect,
            icon: Icon(connected ? Icons.add_rounded : Icons.link_rounded),
            label: Text(connected ? 'Dodaj projekt' : 'Połącz konto GitHub'),
          ),
        ],
      ),
    ),
  );
}

class _ProjectTeamWorkspace extends StatefulWidget {
  const _ProjectTeamWorkspace({
    required this.project,
    required this.team,
    required this.api,
    required this.onChanged,
    required this.roles,
    required this.mandatoryLeaderBotIds,
    required this.accounts,
    required this.initialTab,
    required this.allowAiRoadmapGeneration,
    super.key,
  });

  final WorkspaceProject project;
  final WorkspaceTeam team;
  final ApiClient api;
  final VoidCallback onChanged;
  final List<WorkspaceRole> roles;
  final Set<String> mandatoryLeaderBotIds;
  final List<WorkspaceAccount> accounts;
  final int initialTab;
  final bool allowAiRoadmapGeneration;

  @override
  State<_ProjectTeamWorkspace> createState() => _ProjectTeamWorkspaceState();
}

class _ProjectTeamWorkspaceState extends State<_ProjectTeamWorkspace> {
  int _tab = 0;
  String? _milestoneId;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
  }

  @override
  void didUpdateWidget(covariant _ProjectTeamWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      _tab = widget.initialTab;
    }
  }

  @override
  Widget build(BuildContext context) => WorkspacePanel(
    title: 'Zespół · ${widget.team.name}',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.team.description.isNotEmpty) Text(widget.team.description),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              avatar: const Icon(Icons.route_outlined, size: 18),
              label: Text(
                widget.allowAiRoadmapGeneration
                    ? 'Road Map i zadania'
                    : 'Graf zadań',
              ),
              selected: _tab == 0,
              onSelected: (_) => setState(() => _tab = 0),
            ),
            ChoiceChip(
              avatar: const Icon(Icons.smart_toy_outlined, size: 18),
              label: const Text('Boty i uruchomienia'),
              selected: _tab == 1,
              onSelected: (_) => setState(() => _tab = 1),
            ),
            if (widget.allowAiRoadmapGeneration)
              ChoiceChip(
                avatar: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                label: const Text('Dokumenty'),
                selected: _tab == 2,
                onSelected: (_) => setState(() => _tab = 2),
              ),
            ChoiceChip(
              label: const Text('Współpraca'),
              selected: _tab == 3,
              onSelected: (_) => setState(() => _tab = 3),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_tab == 0 && !widget.allowAiRoadmapGeneration)
          WorkspaceTaskGraph(
            key: ValueKey('source-task-graph-${widget.team.id}'),
            team: widget.team,
            api: widget.api,
            onChanged: widget.onChanged,
          )
        else if (_tab == 0)
          WorkspaceRoadmap(
            key: ValueKey('project-roadmap-${widget.team.id}'),
            teamId: widget.team.id,
            api: widget.api,
            refreshKey:
                '${widget.team.updatedAt}:${widget.team.tasks.map((task) => '${task.id}:${task.status}:${task.title}:${task.description}:${task.botId}').join('|')}',
            onSelected: (id) => setState(() => _milestoneId = id),
            onChanged: widget.onChanged,
            onAnalyze: widget.allowAiRoadmapGeneration
                ? () => showWorkspaceAnalysis(
                    context,
                    api: widget.api,
                    teamId: widget.team.id,
                    projectId: widget.project.id,
                    onChanged: widget.onChanged,
                  )
                : null,
            taskBuilder: (milestoneId, tasks, roadmap) => WorkspaceTeamTasks(
              key: ValueKey('project-tasks-${widget.team.id}-$milestoneId'),
              team: (
                id: widget.team.id,
                name: widget.team.name,
                description: widget.team.description,
                projectId: widget.team.projectId,
                leaderProvider: widget.team.leaderProvider,
                templateBotIds: widget.team.templateBotIds,
                updatedAt: widget.team.updatedAt,
                isWorking: widget.team.isWorking,
                members: widget.team.members,
                tasks: tasks,
              ),
              api: widget.api,
              onChanged: widget.onChanged,
              milestoneId: milestoneId,
              roadmap: roadmap,
            ),
          )
        else if (_tab == 1)
          WorkspaceTeamActivity(
            key: ValueKey('project-team-activity-${widget.team.id}'),
            team: widget.team,
            api: widget.api,
            onChanged: widget.onChanged,
            sourceMode: !widget.allowAiRoadmapGeneration,
            milestoneId:
                _milestoneId ??
                (!widget.allowAiRoadmapGeneration ? 'task-graph' : null),
          )
        else if (_tab == 2)
          TeamDocumentsPanel(
            key: ValueKey('project-team-documents-${widget.team.id}'),
            project: widget.project,
            team: widget.team,
            api: widget.api,
            onChanged: widget.onChanged,
          )
        else
          WorkspaceTeamConfiguration(
            key: ValueKey('project-team-configuration-${widget.team.id}-$_tab'),
            team: widget.team,
            roles: widget.roles,
            mandatoryLeaderBotIds: widget.mandatoryLeaderBotIds,
            accounts: widget.accounts,
            api: widget.api,
            repository: widget.project.repository,
            onChanged: widget.onChanged,
            hierarchy: true,
          ),
      ],
    ),
  );
}

class _ProjectEditor extends StatefulWidget {
  const _ProjectEditor({
    required this.api,
    required this.accounts,
    required this.teams,
    required this.roles,
    this.project,
    this.draft,
    this.assistantConversation,
    required this.onWorkspaceChanged,
    this.onProjectBriefGenerationChanged,
    this.onBackgrounded,
  });

  final ApiClient api;
  final List<WorkspaceAccount> accounts;
  final List<WorkspaceTeam> teams;
  final List<WorkspaceRole> roles;
  final WorkspaceProject? project;
  final WorkspaceProjectDraft? draft;
  final WorkspaceAssistantConversation? assistantConversation;
  final VoidCallback onWorkspaceChanged;
  final Future<void> Function(WorkspaceProjectBriefGeneration?)?
  onProjectBriefGenerationChanged;
  final VoidCallback? onBackgrounded;

  @override
  State<_ProjectEditor> createState() => _ProjectEditorState();
}

class _ProjectEditorState extends State<_ProjectEditor>
    with SingleTickerProviderStateMixin {
  late final _assistantConversation =
      widget.assistantConversation ?? WorkspaceAssistantConversation();
  final _form = GlobalKey<FormState>();
  late final _tabs = TabController(
    length: widget.project == null ? 5 : 4,
    vsync: this,
  );
  late final _name = TextEditingController(
    text: widget.draft?.name ?? widget.project?.name ?? '',
  );
  late final _description = TextEditingController(
    text: widget.draft?.description ?? widget.project?.description ?? '',
  );
  late final _brief = TextEditingController(
    text: widget.draft?.brief ?? widget.project?.brief ?? '',
  );
  late final _context = TextEditingController(
    text:
        widget.draft?.repositoryContext ??
        widget.project?.repositoryContext ??
        '',
  );
  late String _projectType =
      widget.draft?.projectType ??
      widget.project?.projectType ??
      'APPLICATION_CREATION';
  late String? _teamId = widget.draft != null
      ? widget.draft!.teamTemplateId
      : widget.teams
                .where(
                  (team) =>
                      team.id ==
                      widget
                          .assistantConversation
                          ?.teamRecommendation?['existingTeamId'],
                )
                .firstOrNull
                ?.id ??
            widget.teams
                .where((team) => team.projectId == widget.project?.id)
                .firstOrNull
                ?.id ??
            widget.teams
                .where((team) => team.projectId == null)
                .firstOrNull
                ?.id ??
            widget.teams.firstOrNull?.id;
  late WorkspaceRepositorySelection? _repository =
      widget.draft == null ||
          widget.draft!.repository == null ||
          widget.draft!.mainGithubAccountId == null
      ? null
      : (
          accountId: widget.draft!.mainGithubAccountId!,
          repository: widget.draft!.repository!,
        );
  bool _saving = false;
  bool _teamSelectionTouched = false;
  String? _error;
  late String? _draftProjectId = widget.draft?.id;
  late String? _draftTeamId = widget.draft?.teamId;
  late String? _draftSourceTeamId = widget.draft?.teamTemplateId;
  late List<WorkspaceFile> _draftFiles = widget.draft?.files ?? [];
  int _currentStep = 0;

  @override
  void initState() {
    super.initState();
    _assistantConversation.addListener(_syncAssistantProject);
    if (widget.draft != null &&
        widget.assistantConversation?.projectDraft == null) {
      unawaited(_restoreAssistantConversation());
    }
  }

  Future<void> _restoreAssistantConversation() async {
    final draft = widget.draft;
    if (draft == null) return;
    try {
      final saved = await widget.api.readProjectBriefDraft(draft.id);
      if (!mounted || saved == null) return;
      _assistantConversation.restore(draft: draft, savedDraft: saved);
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się wznowić rozmowy: $error');
      }
    }
  }

  void _syncAssistantProject() {
    if (!mounted) return;
    final recommendedTeamId =
        _assistantConversation.teamRecommendation?['existingTeamId'];
    final shouldApplyRecommendation =
        !_teamSelectionTouched &&
        widget.draft == null &&
        _draftProjectId == null &&
        recommendedTeamId is String &&
        widget.teams.any((team) => team.id == recommendedTeamId);
    final draft = _assistantConversation.projectDraft;
    if (draft == null || draft.id != _draftProjectId) {
      if (shouldApplyRecommendation && _teamId != recommendedTeamId) {
        setState(() => _teamId = recommendedTeamId);
      }
      return;
    }
    setState(() {
      if (shouldApplyRecommendation) _teamId = recommendedTeamId;
      _name.text = draft.name;
      _description.text = draft.description;
      _brief.text = draft.brief;
      _projectType = draft.projectType;
    });
  }

  @override
  void dispose() {
    _assistantConversation.removeListener(_syncAssistantProject);
    _tabs.dispose();
    for (final controller in [_name, _description, _brief, _context]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty || !_form.currentState!.validate()) {
      _tabs.animateTo(0);
      setState(() => _error = 'Podaj nazwę projektu.');
      return;
    }
    final repository = _repository;
    final project = widget.project;
    if (project == null && repository == null) {
      _tabs.animateTo(0);
      setState(() => _error = 'Wybierz główne konto GitHub i repozytorium.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        project == null
            ? '/workspace/projects'
            : '/workspace/projects/${Uri.encodeComponent(project.id)}',
        method: project == null ? 'POST' : 'PATCH',
        data: {
          'name': _name.text.trim(),
          'projectType': _projectType,
          'description': _description.text.trim(),
          'brief': _brief.text.trim(),
          if (_teamId != null) 'teamId': _teamId,
          if (project != null) 'repositoryContext': _context.text.trim(),
          if (project == null && repository != null) ...{
            'githubAccountId': repository.accountId,
            'repository': repository.repository,
          },
        },
      );
      final String id;
      if (project == null) {
        id = requireCreatedId(response, 'project');
      } else {
        if (response['ok'] != true) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Serwer nie potwierdził zapisu projektu.',
          );
        }
        id = project.id;
      }
      if (mounted) {
        Navigator.pop(context, (
          id: id,
          teamTab: switch (_tabs.index) {
            1 => 1,
            3 => 2,
            _ => 0,
          },
          isDraft: false,
        ));
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  WorkspaceProject get _draftProject => (
    id: _draftProjectId!,
    name: _name.text.trim(),
    projectType: _projectType,
    description: _description.text.trim(),
    repository: _repository?.repository ?? widget.project?.repository,
    mainGithubAccountId:
        _repository?.accountId ?? widget.project?.mainGithubAccountId,
    brief: _brief.text.trim(),
    repositoryContext: _context.text.trim(),
    isWorking: false,
    files: _draftFiles,
    documents: const <WorkspaceDocument>[],
    tasks: const <WorkspaceTask>[],
  );

  bool get _hasGeneratedProjectBrief =>
      [...?widget.project?.files, ..._draftFiles].any((file) {
        final filename = file.filename.toLowerCase();
        return filename.startsWith('projekt-') &&
            filename.endsWith('-specyfikacja.pdf');
      });

  Future<void> _openProjectBriefGenerator() async {
    final project = widget.project;
    if (project == null && _draftProjectId == null) return;
    await showWorkspaceProjectBriefGenerator(
      context,
      api: widget.api,
      project: project ?? _draftProject,
      onGenerationChanged: widget.onProjectBriefGenerationChanged,
      onChanged: () {
        widget.onWorkspaceChanged();
        if (mounted) setState(() {});
      },
      assistantConversation: _assistantConversation,
      teamId: _teamId,
      teamName: _selectedTemplate?.name,
      onBackgrounded: _backgroundToDashboard,
    );
  }

  void _backgroundToDashboard() {
    final onBackgrounded = widget.onBackgrounded;
    final route = ModalRoute.of(context);
    if (route != null) route.navigator?.removeRoute(route);
    onBackgrounded?.call();
  }

  WorkspaceTeam? get _selectedTemplate =>
      widget.teams.where((team) => team.id == _teamId).firstOrNull;

  Future<bool> _ensureDraft() async {
    if (_name.text.trim().isEmpty || !_form.currentState!.validate()) {
      _tabs.animateTo(0);
      setState(() => _error = 'Podaj nazwę projektu.');
      return false;
    }
    final repository = _repository;
    if (repository == null) {
      _tabs.animateTo(0);
      setState(() => _error = 'Wybierz główne konto GitHub i repozytorium.');
      return false;
    }

    if (_draftProjectId != null &&
        _draftTeamId != null &&
        _draftSourceTeamId != _teamId) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Zmienić szablon zespołu?'),
          content: const Text(
            'Dotychczasowy projekt roboczy i jego materiały zostaną ukryte.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Pozostaw'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Usuń i zmień'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return false;
      try {
        await widget.api.request(
          '/workspace/projects/${Uri.encodeComponent(_draftProjectId!)}',
          method: 'DELETE',
        );
      } on Exception catch (error) {
        if (mounted) setState(() => _error = error.toString());
        return false;
      }
      _draftProjectId = null;
      _draftTeamId = null;
      _draftSourceTeamId = null;
      _draftFiles = [];
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (_draftProjectId == null) {
        final response = await widget.api.request(
          '/workspace/projects',
          method: 'POST',
          data: {
            'name': _name.text.trim(),
            'projectType': _projectType,
            'description': _description.text.trim(),
            'brief': _brief.text.trim(),
            'githubAccountId': repository.accountId,
            'repository': repository.repository,
            if (_teamId != null) 'teamId': _teamId,
            'draft': true,
          },
        );
        _draftProjectId = requireCreatedId(response, 'project');
        final teamId = response['teamId'];
        if (teamId != null && teamId is! String) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Serwer zwrócił nieprawidłowy zespół roboczy.',
          );
        }
        _draftTeamId = teamId;
        _draftSourceTeamId = _teamId;
      } else {
        final assigningNewTeam = _draftSourceTeamId != _teamId;
        final teamId = assigningNewTeam ? _teamId : (_draftTeamId ?? _teamId);
        final response = await widget.api.request(
          '/workspace/projects/${Uri.encodeComponent(_draftProjectId!)}',
          method: 'PATCH',
          data: {
            'name': _name.text.trim(),
            'projectType': _projectType,
            'description': _description.text.trim(),
            'brief': _brief.text.trim(),
            'teamId': ?teamId,
          },
        );
        if (assigningNewTeam && teamId != null) {
          final assignedTeamId = response['teamId'];
          if (assignedTeamId is! String || assignedTeamId.isEmpty) {
            throw const ApiException(
              'INVALID_WORKSPACE_RESPONSE',
              'Serwer nie zwrócił zespołu przypisanego do projektu.',
            );
          }
          _draftTeamId = assignedTeamId;
          _draftSourceTeamId = teamId;
        }
      }
      return true;
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _next() async {
    if (_saving) return;
    if (_currentStep == 0 &&
        (_name.text.trim().isEmpty || !_form.currentState!.validate())) {
      setState(() => _error = 'Podaj nazwę projektu.');
      return;
    }
    if (_currentStep == 1 && !await _ensureDraft()) return;
    if (_currentStep == 2 && _teamId != null && !await _ensureDraft()) return;
    if (!mounted) return;
    setState(() {
      _error = null;
      _currentStep++;
      _tabs.animateTo(_currentStep);
    });
  }

  Future<void> _publishDraft() async {
    if (!await _ensureDraft() || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(_draftProjectId!)}/publish',
        method: 'POST',
      );
      if (response['ok'] != true) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie potwierdził utworzenia projektu.',
        );
      }
      if (mounted) {
        Navigator.pop(context, (
          id: _draftProjectId!,
          teamTab: 0,
          isDraft: false,
        ));
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveForLater() async {
    if (_saving || !await _ensureDraft() || !mounted) return;
    Navigator.pop(context, (id: _draftProjectId!, teamTab: 0, isDraft: true));
  }

  Future<void> _cancel() async {
    if (_saving) return;
    if (_draftProjectId == null) {
      Navigator.pop(context);
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Projekt roboczy'),
        content: const Text(
          'Możesz zachować projekt i dokończyć go później albo usunąć wersję roboczą wraz z jej materiałami.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'back'),
            child: const Text('Wróć do kreatora'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'delete'),
            child: const Text('Usuń projekt roboczy'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, 'save'),
            icon: const Icon(Icons.save_outlined),
            label: const Text('Zapisz i zamknij'),
          ),
        ],
      ),
    );
    if (action == 'save' && mounted) {
      await _saveForLater();
      return;
    }
    if (action != 'delete' || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(_draftProjectId!)}',
        method: 'DELETE',
      );
      if (mounted) Navigator.pop(context);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openDraftRoadmap() async {
    if (!await _ensureDraft() || !mounted) return;
    final projectId = _draftProjectId;
    final teamId = _draftTeamId;
    if (projectId == null || teamId == null) return;
    showWorkspaceAnalysis(
      context,
      api: widget.api,
      teamId: teamId,
      projectId: projectId,
      onChanged: () {},
    );
  }

  Future<void> _openDraftDocumentation() async {
    if (!await _ensureDraft() || !mounted) return;
    final projectId = _draftProjectId;
    if (projectId == null) return;
    final team = _selectedTemplate;
    showWorkspaceProjectBriefGenerator(
      context,
      api: widget.api,
      project: _draftProject,
      teamId: _draftTeamId,
      teamName: team?.name,
      assistantConversation: _assistantConversation,
      onContinue: () async {
        try {
          final response = await widget.api.request(
            '/workspace/projects/${Uri.encodeComponent(projectId)}/files',
          );
          final rawFiles = response['files'];
          if (rawFiles is! List ||
              rawFiles.any((file) => file is! Map<String, dynamic>)) {
            throw const FormatException(
              'Serwer nie zwrócił listy załączników projektu.',
            );
          }
          if (!mounted) return;
          setState(
            () => _draftFiles = rawFiles.map(parseWorkspaceFile).toList(),
          );
          await widget.onProjectBriefGenerationChanged?.call(null);
        } on Exception catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Nie udało się potwierdzić załączników: $error'),
              ),
            );
          }
          return;
        }
        if (!mounted) return;
        Navigator.of(context, rootNavigator: true).pop();
        await _next();
      },
      onBackgrounded: _backgroundToDashboard,
      onGenerationChanged: widget.onProjectBriefGenerationChanged,
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  Widget _section(List<Widget> children) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    ],
  );

  Widget _projectTab(BuildContext context) => _section([
    Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Ustawienia projektu',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            WorkspaceTextField(
              controller: _name,
              label: 'Nazwa projektu',
              maxLength: 120,
              isRequired: true,
              enabled: !_saving,
            ),
            WorkspaceTextField(
              controller: _description,
              label: 'Krótki opis projektu',
              maxLength: 5000,
              lines: 2,
              enabled: !_saving,
            ),
            DropdownButtonFormField<String>(
              initialValue: _projectType,
              decoration: const InputDecoration(labelText: 'Rodzaj projektu'),
              items: const [
                DropdownMenuItem(
                  value: 'APPLICATION_CREATION',
                  child: Text('Tworzenie aplikacji'),
                ),
                DropdownMenuItem(
                  value: 'APPLICATION_MAINTENANCE',
                  child: Text('Utrzymanie aplikacji'),
                ),
              ],
              onChanged: _saving
                  ? null
                  : (value) {
                      if (value != null) setState(() => _projectType = value);
                    },
            ),
            const SizedBox(height: 16),
            WorkspaceTextField(
              controller: _brief,
              label: 'Pełny opis zadania dla botów',
              maxLength: 100000,
              lines: 5,
              enabled: !_saving,
            ),
            if (widget.project != null)
              WorkspaceTextField(
                controller: _context,
                label: 'Kontekst repozytorium dla botów',
                maxLength: 100000,
                lines: 5,
                enabled: !_saving,
              ),
            if (widget.project == null && _draftProjectId == null)
              WorkspaceRepositoryPicker(
                api: widget.api,
                accounts: widget.accounts,
                enabled: !_saving,
                onChanged: (value) => setState(() => _repository = value),
              )
            else
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.source_outlined),
                title: const Text('Repozytorium projektu'),
                subtitle: Text(
                  _repository?.repository ??
                      widget.project?.repository ??
                      'Brak przypisanego repozytorium',
                ),
              ),
          ],
        ),
      ),
    ),
  ]);

  Future<void> _createTeamTemplate() async {
    String? createdTeamId;
    final recommendation =
        _assistantConversation.teamRecommendation ?? const <String, dynamic>{};
    final recommendedBotIds = recommendation['botIds'] is List
        ? (recommendation['botIds']! as List).whereType<String>().toList()
        : const <String>[];
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 1050,
            maxHeight: MediaQuery.sizeOf(dialogContext).height * .92,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: WorkspaceTeamTemplateCreator(
              data: WorkspaceData(
                roles: widget.roles,
                projects: const [],
                teams: widget.teams,
              ),
              api: widget.api,
              botCatalog: null,
              recommendedName: recommendation['proposedTeamName'] is String
                  ? recommendation['proposedTeamName']! as String
                  : null,
              recommendedDescription:
                  recommendation['proposedTeamDescription'] is String
                  ? recommendation['proposedTeamDescription']! as String
                  : null,
              recommendedBotIds: recommendedBotIds,
              onChanged: widget.onWorkspaceChanged,
              onCancel: () => Navigator.of(dialogContext).pop(),
              onSaved: (id) {
                createdTeamId = id;
                Navigator.of(dialogContext).pop();
              },
            ),
          ),
        ),
      ),
    );
    if (!mounted || createdTeamId == null) return;
    widget.onWorkspaceChanged();
    setState(() => _teamId = createdTeamId);
  }

  Widget _teamTab(BuildContext context) {
    final options = widget.teams;
    final recommendation = _assistantConversation.teamRecommendation;
    final rationale = recommendation?['rationale'];
    return _section([
      Text(
        'Wybierz szablon zespołu AI',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 4),
      if (rationale is String) ...[
        Text(
          'Rekomendacja AI: $rationale',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 8),
      ],
      const Text(
        'Pierwszy dostępny szablon jest wybrany domyślnie. Road Map i dokumentacja z ankiety zostaną przypisane do jego zespołu w projekcie. Każdy projekt dostaje własne instancje botów, a oryginalny szablon pozostaje dostępny do ponownego użycia.',
      ),
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: _saving ? null : _createTeamTemplate,
          icon: const Icon(Icons.group_add_outlined),
          label: const Text('Utwórz nowy zespół AI'),
        ),
      ),
      const SizedBox(height: 12),
      for (final team in options)
        _TeamTemplateCard(
          team: team,
          roles: widget.roles,
          selected: _teamId == team.id,
          onTap: _saving
              ? null
              : () => setState(() {
                  _teamSelectionTouched = true;
                  _teamId = team.id;
                }),
        ),
      _TeamTemplateCard(
        team: null,
        roles: widget.roles,
        selected: _teamId == null,
        onTap: _saving
            ? null
            : () => setState(() {
                _teamSelectionTouched = true;
                _teamId = null;
              }),
      ),
    ]);
  }

  Widget _roadmapTab(BuildContext context) {
    if (widget.project == null && _draftTeamId != null) {
      return _section([
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Road Map i diagram projektu',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Dodawaj i edytuj etapy ręcznie albo poproś AI o propozycję. Plan zostanie zapisany w pierwszym zespole projektu.',
                ),
              ],
            ),
          ),
        ),
        WorkspaceRoadmap(
          key: ValueKey('draft-roadmap-$_draftTeamId'),
          teamId: _draftTeamId!,
          api: widget.api,
          onSelected: (_) {},
          onAnalyze: () => unawaited(_openDraftRoadmap()),
          onChanged: () {
            if (mounted) setState(() {});
          },
        ),
      ]);
    }

    return _section([
      Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.account_tree_outlined, size: 36),
              const SizedBox(height: 12),
              Text(
                'Road Map i diagram projektu',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                widget.project == null
                    ? 'Wybierz zespół AI w zakładce Boty, aby ręcznie tworzyć etapy Road Mapy i generować jej propozycję przez AI.'
                    : 'Otwórz Road Mapę zespołu, wygeneruj etapy i taski AI, a następnie przejrzyj je na diagramie.',
              ),
              if (widget.project != null) ...[
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  onPressed: _saving || _teamId == null ? null : _save,
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: const Text('Generuj Road Mapę i diagram'),
                ),
              ],
            ],
          ),
        ),
      ),
    ]);
  }

  Widget _documentsTab(BuildContext context) => _section([
    Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.description_outlined, size: 36),
            const SizedBox(height: 12),
            Text(
              'Dokumentacja i materiały',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              widget.project == null
                  ? 'Dokumentacja z ankiety zostanie automatycznie zapisana w dokumentach pierwszego zespołu AI projektu. Pozostanie tam po zatwierdzeniu projektu.'
                  : 'Wygeneruj dokumentację z ankiety dla tego projektu i zespołu.',
            ),
            if (widget.project == null) ...[
              const SizedBox(height: 16),
              WorkspaceTextField(
                controller: _brief,
                label: 'Główny prompt dokumentacji',
                maxLength: 100000,
                lines: 6,
                enabled: !_saving,
              ),
              if (_draftProjectId != null) ...[
                const SizedBox(height: 16),
                WorkspaceFilesPanel(
                  key: ValueKey('draft-project-files-$_draftProjectId'),
                  api: widget.api,
                  collection: 'projects',
                  ownerId: _draftProjectId!,
                  files: _draftFiles,
                  onChanged: () {
                    if (mounted) setState(() {});
                  },
                  onFilesChanged: (files) {
                    if (mounted) setState(() => _draftFiles = files);
                  },
                ),
              ],
            ],
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: _saving || (widget.project != null && _teamId == null)
                  ? null
                  : widget.project == null
                  ? () => unawaited(_openDraftDocumentation())
                  : _save,
              icon: const Icon(Icons.assignment_outlined),
              label: const Text('Generuj dokumentację z ankiety'),
            ),
            if (_hasGeneratedProjectBrief) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _saving
                    ? null
                    : () => unawaited(_openProjectBriefGenerator()),
                icon: const Icon(Icons.edit_document),
                label: const Text('Otwórz edytor PDF'),
              ),
            ],
          ],
        ),
      ),
    ),
  ]);

  Widget _summaryTab(BuildContext context) => _section([
    Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.fact_check_outlined, size: 36),
            const SizedBox(height: 12),
            Text(
              'Podsumowanie projektu',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_outlined),
              title: Text(_name.text.trim()),
              subtitle: Text(
                _repository?.repository ??
                    widget.project?.repository ??
                    'Nie wybrano repozytorium',
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.smart_toy_outlined),
              title: Text(_selectedTemplate?.name ?? 'Bez zespołu AI'),
              subtitle: Text(
                _selectedTemplate == null
                    ? 'Projekt zostanie utworzony bez zespołu.'
                    : 'Road Map i dokumentacja z ankiety zostaną automatycznie przypisane do tego pierwszego zespołu. Szablon zostanie skopiowany do osobnego zespołu projektu.',
              ),
            ),
            const Divider(),
            const Text(
              'Możesz wrócić do wcześniejszych kroków, aby zmienić dane, '
              'wygenerować Road Mapę lub przygotować dokumentację. Dopiero '
              'ten przycisk opublikuje projekt na liście.',
            ),
          ],
        ),
      ),
    ),
  ]);

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving && _draftProjectId == null,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_cancel());
    },
    child: Dialog.fullscreen(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Scaffold(
            appBar: AppBar(
              title: Text(
                widget.project == null ? 'Nowy projekt' : 'Edytuj projekt',
              ),
              leading: IconButton(
                tooltip: 'Zamknij kreator',
                onPressed: _saving ? null : _cancel,
                icon: const Icon(Icons.close),
              ),
              bottom: TabBar(
                controller: _tabs,
                isScrollable: true,
                physics: widget.project == null
                    ? const NeverScrollableScrollPhysics()
                    : null,
                onTap: widget.project == null
                    ? (index) {
                        if (index <= _currentStep) {
                          setState(() {
                            _currentStep = index;
                            _tabs.animateTo(index);
                          });
                        } else {
                          _tabs.animateTo(_currentStep);
                          if (index == _currentStep + 1) unawaited(_next());
                        }
                      }
                    : null,
                tabs: [
                  const Tab(icon: Icon(Icons.folder_outlined), text: 'Projekt'),
                  if (widget.project == null) ...[
                    const Tab(
                      icon: Icon(Icons.description_outlined),
                      text: 'Dokumentacja',
                    ),
                    const Tab(icon: Icon(Icons.groups_outlined), text: 'Boty'),
                  ] else ...[
                    const Tab(icon: Icon(Icons.groups_outlined), text: 'Boty'),
                    const Tab(
                      icon: Icon(Icons.description_outlined),
                      text: 'Dokumentacja',
                    ),
                  ],
                  const Tab(
                    icon: Icon(Icons.account_tree_outlined),
                    text: 'Road Map',
                  ),
                  if (widget.project == null)
                    const Tab(
                      icon: Icon(Icons.fact_check_outlined),
                      text: 'Podsumowanie',
                    ),
                ],
              ),
            ),
            body: Form(
              key: _form,
              child: Column(
                children: [
                  if (_saving) const LinearProgressIndicator(),
                  if (_error != null)
                    Material(
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: SizedBox(
                        width: double.infinity,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(_error!),
                        ),
                      ),
                    ),
                  Expanded(
                    child: TabBarView(
                      controller: _tabs,
                      physics: widget.project == null
                          ? const NeverScrollableScrollPhysics()
                          : null,
                      children: [
                        _projectTab(context),
                        if (widget.project == null) ...[
                          _documentsTab(context),
                          _teamTab(context),
                        ] else ...[
                          _teamTab(context),
                          _documentsTab(context),
                        ],
                        _roadmapTab(context),
                        if (widget.project == null) _summaryTab(context),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: widget.project == null
                    ? LayoutBuilder(
                        builder: (context, constraints) => Wrap(
                          alignment: constraints.maxWidth < 620
                              ? WrapAlignment.start
                              : WrapAlignment.spaceBetween,
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TextButton(
                              onPressed: _saving ? null : _cancel,
                              child: const Text('Anuluj'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _saving ? null : _saveForLater,
                              icon: const Icon(Icons.save_outlined),
                              label: const Text('Zapisz i dokończ później'),
                            ),
                            if (_currentStep > 0)
                              OutlinedButton.icon(
                                onPressed: _saving
                                    ? null
                                    : () => setState(() {
                                        _currentStep--;
                                        _tabs.animateTo(_currentStep);
                                      }),
                                icon: const Icon(Icons.arrow_back),
                                label: const Text('Wstecz'),
                              ),
                            FilledButton.icon(
                              onPressed: _saving
                                  ? null
                                  : _currentStep == 4
                                  ? _publishDraft
                                  : _next,
                              icon: _saving
                                  ? const SizedBox.square(
                                      dimension: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Icon(
                                      _currentStep == 4
                                          ? Icons.create_new_folder_outlined
                                          : Icons.arrow_forward,
                                    ),
                              label: Text(
                                _currentStep == 4 ? 'Utwórz projekt' : 'Dalej',
                              ),
                            ),
                          ],
                        ),
                      )
                    : Row(
                        children: [
                          TextButton(
                            onPressed: _saving ? null : _cancel,
                            child: const Text('Anuluj'),
                          ),
                          const Spacer(),
                          FilledButton.icon(
                            onPressed: _saving ? null : _save,
                            icon: _saving
                                ? const SizedBox.square(
                                    dimension: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.save_outlined),
                            label: const Text('Zapisz zmiany'),
                          ),
                        ],
                      ),
              ),
            ),
          ),
          Positioned.fill(
            child: WorkspacePlanningAssistant(
              api: widget.api,
              teams: widget.teams,
              roles: widget.roles,
              accounts: widget.accounts,
              activeTeamId: _draftTeamId ?? _teamId,
              conversation: _assistantConversation,
              onChanged: () {
                if (mounted) setState(() {});
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _TeamTemplateCard extends StatelessWidget {
  const _TeamTemplateCard({
    required this.team,
    required this.roles,
    required this.selected,
    required this.onTap,
  });

  final WorkspaceTeam? team;
  final List<WorkspaceRole> roles;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final count = team == null
        ? 0
        : team!.members.isEmpty
        ? team!.templateBotIds.length
        : team!.members.length;
    final botNames = team == null
        ? const <String>[]
        : team!.members.isNotEmpty
        ? team!.members.map((member) => member.name).toList()
        : team!.templateBotIds.map((id) {
            return roles.where((role) => role.id == id).firstOrNull?.name ??
                'Bot';
          }).toList();
    return Card(
      clipBehavior: Clip.antiAlias,
      color: selected ? Theme.of(context).colorScheme.primaryContainer : null,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                color: selected ? Theme.of(context).colorScheme.primary : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      team?.name ?? 'Dodam zespół później',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      team == null
                          ? 'Projekt utworzy się bez zespołu AI.'
                          : '${_workspaceBotCountLabel(count)} · ${team!.description.isEmpty ? 'Gotowy szablon botów' : team!.description}',
                    ),
                    if (botNames.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final name in botNames)
                            Chip(
                              avatar: const Icon(
                                Icons.smart_toy_outlined,
                                size: 16,
                              ),
                              label: Text(name),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
