import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api.dart';
import '../../core/providers.dart';
import '../auth/authenticated_workspace_gate.dart';
import '../notifications/notifications_page.dart';
import '../schedule/demo_schedule_page.dart';
import 'workspace_data.dart';
import 'workspace_roles_page.dart';
import 'workspace_projects_page.dart';
import 'workspace_shell.dart';
import 'workspace_teams_page.dart';
import 'workspace_costs_page.dart';
import 'workspace_dashboard.dart';
import 'workspace_community_page.dart';
import 'workspace_github_page.dart';
import 'workspace_settings_page.dart';
import 'workspace_analysis.dart';
import 'workspace_ai_recovery.dart';
import 'workspace_token_wallet.dart';
import 'workspace_admin_page.dart';
import 'workspace_project_brief_background.dart';
import 'workspace_project_brief_generator.dart';

class LiveWorkspaceRoot extends StatelessWidget {
  const LiveWorkspaceRoot({
    this.initialPage = 0,
    this.settingsTab = 'Integracje',
    super.key,
  });

  final int initialPage;
  final String settingsTab;

  @override
  Widget build(BuildContext context) => AuthenticatedWorkspaceGate(
    builder: (context, session, logout) => LiveWorkspaceHome(
      onLogout: logout,
      session: session,
      initialPage: initialPage,
      settingsTab: settingsTab,
    ),
  );
}

class LiveWorkspaceHome extends ConsumerStatefulWidget {
  const LiveWorkspaceHome({
    required this.onLogout,
    required this.session,
    this.initialPage = 0,
    this.settingsTab = 'Integracje',
    super.key,
  });

  final Future<void> Function() onLogout;
  final Map<String, dynamic> session;
  final int initialPage;
  final String settingsTab;

  @override
  ConsumerState<LiveWorkspaceHome> createState() => _LiveWorkspaceHomeState();
}

class _LiveWorkspaceHomeState extends ConsumerState<LiveWorkspaceHome> {
  late int _page;
  bool _loggingOut = false;
  String? _teamId;
  String? _selectedProjectId;
  String? _adminActAsLabel;
  List<WorkspaceProjectBriefGeneration> _backgroundGenerations = [];
  final ValueNotifier<int> _backgroundListVersion = ValueNotifier(0);
  Timer? _generationPoll;
  bool _checkingGeneration = false;
  bool _generationConnectionNotice = false;
  String? _lastAssistantDraftId;
  late final WorkspaceCommunityMessagesController _communityMessages;
  late final WorkspaceProjectBriefGenerationController _generationController;
  late final WorkspaceAssistantConversation _assistantConversation;

  bool get _isAdmin {
    final user = widget.session['user'];
    return user is Map && user['role'] == 'ADMIN';
  }

  @override
  void initState() {
    super.initState();
    _page = widget.initialPage;
    _assistantConversation = WorkspaceAssistantConversation();
    final user = widget.session['user'];
    _assistantConversation.persistenceUserId =
        user is Map && user['id'] is String ? user['id'] as String : null;
    _assistantConversation.addListener(_onAssistantConversationChanged);
    _generationController = WorkspaceProjectBriefGenerationController(
      api: ref.read(apiClientProvider),
      userId: user is Map && user['id'] is String ? user['id'] as String : null,
    );
    _communityMessages = WorkspaceCommunityMessagesController(
      api: ref.read(apiClientProvider),
      currentUserId: user is Map && user['id'] is String
          ? user['id'] as String
          : null,
    );
    unawaited(_restoreAssistantConversation());
    unawaited(_restoreActiveGeneration());
  }

  Future<void> _restoreAssistantConversation() async {
    final userId = _assistantConversation.persistenceUserId;
    if (userId == null) return;
    final api = ref.read(apiClientProvider);
    try {
      final saved = await api.readWorkspaceAssistantConversation(userId);
      if (!mounted || saved == null) return;
      _assistantConversation.restoreChat(saved);
      final draftId = _assistantConversation.projectDraftId;
      if (draftId == null) return;
      final workspace = await ref.read(workspaceDataProvider.future);
      final draft = workspace.drafts
          .where((item) => item.id == draftId)
          .firstOrNull;
      if (draft == null) return;
      final savedDraft = await api.readProjectBriefDraft(draftId);
      if (!mounted || savedDraft == null) return;
      _assistantConversation.restore(draft: draft, savedDraft: savedDraft);
      _assistantConversation.restoreChat(saved);
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Nie udało się wznowić rozmowy AI: $error')),
        );
      }
    }
  }

  Future<void> _restoreAssistantTopicDraft(String projectId) async {
    try {
      final workspace = await ref.read(workspaceDataProvider.future);
      final draft = workspace.drafts
          .where((item) => item.id == projectId)
          .firstOrNull;
      if (draft == null) {
        throw const FormatException(
          'Nie znaleziono szkicu projektu tego tematu.',
        );
      }
      final savedDraft = await ref
          .read(apiClientProvider)
          .readProjectBriefDraft(projectId);
      if (savedDraft == null) {
        throw const FormatException(
          'Nie znaleziono zapisanej ankiety projektu.',
        );
      }
      if (!mounted || _assistantConversation.projectDraftId != projectId) {
        return;
      }
      _assistantConversation.restoreActiveProjectDraft(draft, savedDraft);
    } on Exception catch (error) {
      if (mounted && _assistantConversation.projectDraftId == projectId) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Nie udało się wznowić szkicu tematu: $error'),
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _generationPoll?.cancel();
    _backgroundListVersion.dispose();
    _assistantConversation.removeListener(_onAssistantConversationChanged);
    _assistantConversation.dispose();
    _communityMessages.dispose();
    super.dispose();
  }

  void _onAssistantConversationChanged() {
    if (!mounted) return;
    if (_assistantConversation.botDriving && _page != 3) {
      setState(() {
        _page = 3;
        _selectedProjectId = null;
      });
    } else {
      setState(() {});
    }
    final draftId = _assistantConversation.projectDraftId;
    if (draftId != _lastAssistantDraftId) {
      _lastAssistantDraftId = draftId;
      _reload();
    }
  }

  Future<void> _interruptAssistantAutomation() async {
    _assistantConversation.interruptBotControl();
    final userId = _assistantConversation.persistenceUserId;
    if (userId == null) return;
    try {
      await ref
          .read(apiClientProvider)
          .saveWorkspaceAssistantConversation(
            userId,
            _assistantConversation.toJson(),
          );
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Nie udało się zapisać przerwania: $error')),
        );
      }
    }
  }

  Future<void> _showCommunityMessages({String? conversation}) =>
      showDialog<void>(
        context: context,
        builder: (context) => WorkspaceCommunityMessagesDialog(
          controller: _communityMessages,
          initialConversation: conversation,
        ),
      );

  Future<void> _openAssistantProjectDraft(WorkspaceProjectDraft draft) async {
    final workspace = await ref.read(workspaceDataProvider.future);
    if (!mounted) return;
    setState(() {
      _page = 3;
      _selectedProjectId = null;
    });
    final result = await showWorkspaceProjectEditor(
      context,
      api: ref.read(apiClientProvider),
      accounts: parseWorkspaceAccounts(widget.session),
      teams: workspace.teams,
      roles: workspace.roles,
      draft: draft,
      assistantConversation: _assistantConversation,
      onWorkspaceChanged: _reload,
      onProjectBriefGenerationChanged: _onProjectBriefGenerationChanged,
    );
    if (!mounted) return;
    setState(() {
      _selectedProjectId = result == null || result.isDraft ? null : result.id;
    });
    _reload();
  }

  void _reload() {
    if (mounted) {
      ref.invalidate(workspaceDataProvider);
      ref.invalidate(workspaceCostsProvider);
      ref.invalidate(workspaceTokenBalanceProvider);
      ref.invalidate(scheduleProvider);
    }
  }

  Future<void> _restoreActiveGeneration() async {
    await _refreshBackgroundGeneration();
    if (mounted) _watchBackgroundGeneration();
  }

  Future<void> _onProjectBriefGenerationChanged(
    WorkspaceProjectBriefGeneration? generation,
  ) async {
    if (mounted && generation != null) {
      final current = _backgroundGenerations
          .where((item) => item.projectId == generation.projectId)
          .firstOrNull;
      if (current != null &&
          current.analysisId == generation.analysisId &&
          current.status == generation.status &&
          current.generationStage == generation.generationStage) {
        return;
      }
      setState(() {
        _backgroundGenerations = [
          for (final existing in _backgroundGenerations)
            if (existing.projectId != generation.projectId) existing,
          if (_showsBackgroundGenerationReturn(generation)) generation,
        ];
      });
      _backgroundListVersion.value++;
    }
    await _refreshBackgroundGeneration();
  }

  void _watchBackgroundGeneration() {
    _generationPoll?.cancel();
    _generationPoll = Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(_refreshBackgroundGeneration()),
    );
  }

  Future<void> _refreshBackgroundGeneration() async {
    if (_checkingGeneration) return;
    _checkingGeneration = true;
    try {
      final api = ref.read(apiClientProvider);
      final generations = await _generationController.recoverAll();
      if (!mounted) return;
      final remainingIds = generations.map((item) => item.projectId).toSet();
      final completedGenerations = _backgroundGenerations
          .where(
            (item) =>
                item.status == 'COMPLETED' &&
                item.generationStage == 'generate' &&
                !remainingIds.contains(item.projectId),
          )
          .toList();
      final currentGenerations = [...generations, ...completedGenerations];
      final removed = _backgroundGenerations
          .where(
            (item) =>
                !remainingIds.contains(item.projectId) &&
                !completedGenerations.contains(item),
          )
          .toList();
      final changed =
          _backgroundGenerations.length != currentGenerations.length ||
          List.generate(currentGenerations.length, (index) {
            if (index >= _backgroundGenerations.length) return true;
            final before = _backgroundGenerations[index];
            final after = currentGenerations[index];
            return before.projectId != after.projectId ||
                before.analysisId != after.analysisId ||
                before.status != after.status ||
                before.generationStage != after.generationStage;
          }).any((value) => value);
      if (changed) {
        setState(() => _backgroundGenerations = currentGenerations);
        _backgroundListVersion.value++;
      }
      if (removed.isNotEmpty) {
        for (final item in removed) {
          api.notifyWorkspaceFilesChanged(item.projectId);
        }
        _reload();
      }
      _generationConnectionNotice = false;
    } on Exception catch (error) {
      debugPrint('Nie udało się sprawdzić generowania dokumentacji: $error');
      if (mounted && !_generationConnectionNotice) {
        _generationConnectionNotice = true;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Nie udało się odświeżyć statusu dokumentacji. Sprawdzimy ponownie; zapisane etapy pozostają bez zmian.',
            ),
          ),
        );
      }
    } finally {
      _checkingGeneration = false;
    }
  }

  List<WorkspaceProjectBriefGeneration> get _visibleBackgroundGenerations {
    final workspace = ref.read(workspaceDataProvider);
    if (!workspace.hasValue) return [];
    return _backgroundGenerations
        .where(
          (generation) =>
              findBriefGenerationProject(
                workspace.requireValue,
                generation.projectId,
              ) !=
              null,
        )
        .toList();
  }

  Future<void> _returnToBackgroundGeneration({
    required bool openGenerator,
  }) async {
    final generations = _visibleBackgroundGenerations;
    if (generations.isEmpty) return;
    final selectedId = generations.length == 1
        ? generations.single.projectId
        : await showDialog<String>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Wybierz projekt do dokończenia'),
              content: ValueListenableBuilder<int>(
                valueListenable: _backgroundListVersion,
                builder: (context, _, _) {
                  final current = _visibleBackgroundGenerations;
                  final workspace = ref.read(workspaceDataProvider);
                  return SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (current.isEmpty)
                          const Text('Brak projektów do dokończenia.'),
                        for (final generation in current)
                          TextButton(
                            key: ValueKey(
                              'return-to-project-${generation.projectId}',
                            ),
                            onPressed: () =>
                                Navigator.pop(context, generation.projectId),
                            child: Text(
                              findBriefGenerationProject(
                                workspace.requireValue,
                                generation.projectId,
                              )!.name,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Anuluj'),
                ),
              ],
            ),
          );
    if (selectedId == null || !mounted) return;
    try {
      final latest = await _generationController.recoverAll();
      final generation =
          latest.where((item) => item.projectId == selectedId).firstOrNull ??
          _backgroundGenerations
              .where(
                (item) =>
                    item.projectId == selectedId &&
                    item.status == 'COMPLETED' &&
                    item.generationStage == 'generate',
              )
              .firstOrNull;
      final freshWorkspace = await ref.refresh(workspaceDataProvider.future);
      if (!mounted) return;
      final project = findBriefGenerationProject(freshWorkspace, selectedId);
      if (generation == null || project == null) {
        setState(() => _backgroundGenerations = latest);
        _backgroundListVersion.value++;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Projekt został usunięty lub dokumentacja jest już ukończona.',
            ),
          ),
        );
        return;
      }
      if (openGenerator) {
        _openBackgroundGeneration(project, generation);
      } else {
        await _openBackgroundProject(freshWorkspace, selectedId);
      }
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Nie udało się otworzyć projektu: $error')),
        );
      }
    }
  }

  Future<void> _openBackgroundProject(
    WorkspaceData workspace,
    String projectId,
  ) async {
    final draft = workspace.drafts
        .where((item) => item.id == projectId)
        .firstOrNull;
    setState(() {
      _page = 3;
      _selectedProjectId = draft == null ? projectId : null;
    });
    if (draft == null) return;
    final result = await showWorkspaceProjectEditor(
      context,
      api: ref.read(apiClientProvider),
      accounts: parseWorkspaceAccounts(widget.session),
      teams: workspace.teams,
      roles: workspace.roles,
      draft: draft,
      assistantConversation: _assistantConversation,
      onWorkspaceChanged: _reload,
      onProjectBriefGenerationChanged: _onProjectBriefGenerationChanged,
    );
    if (!mounted) return;
    setState(() {
      _selectedProjectId = result == null || result.isDraft ? null : result.id;
    });
    _reload();
  }

  Future<void> _openBackgroundProjectAfterGenerator(String projectId) async {
    try {
      final workspace = await ref.refresh(workspaceDataProvider.future);
      if (!mounted) return;
      if (findBriefGenerationProject(workspace, projectId) == null) {
        throw const FormatException('Nie znaleziono projektu.');
      }
      await _openBackgroundProject(workspace, projectId);
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Nie udało się otworzyć projektu: $error')),
        );
      }
    }
  }

  void _openBackgroundGeneration(
    WorkspaceProject activeProject,
    WorkspaceProjectBriefGeneration generation,
  ) {
    setState(() {
      _page = 3;
      _selectedProjectId = activeProject.id;
    });
    showWorkspaceProjectBriefGenerator(
      context,
      api: ref.read(apiClientProvider),
      project: activeProject,
      teamId: generation.teamId,
      teamName: generation.teamName,
      onChanged: _reload,
      onGenerationChanged: _onProjectBriefGenerationChanged,
      activeGeneration: generation,
      assistantConversation: _assistantConversation,
      onBackgrounded: () =>
          unawaited(_openBackgroundProjectAfterGenerator(activeProject.id)),
    );
  }

  String? get _backgroundGenerationLabel {
    final generations = _visibleBackgroundGenerations;
    if (generations.isEmpty) return null;
    if (generations.length > 1) {
      return '${generations.length} projektów ma dokumentację do dokończenia.';
    }
    final generation = generations.single;
    final workspace = ref.read(workspaceDataProvider);
    final projectName = workspace.hasValue
        ? findBriefGenerationProject(
            workspace.requireValue,
            generation.projectId,
          )?.name
        : null;
    final project = projectName == null ? 'Projekt' : '„$projectName”';
    if (generation.status == 'COMPLETED' &&
        generation.generationStage == 'generate') {
      return 'Pełna dokumentacja $project jest gotowa do użycia.';
    }
    if (generation.status == 'COMPLETED') {
      return 'Specyfikacja $project jest gotowa do zatwierdzenia.';
    }
    final state = switch (generation.status) {
      'QUEUED' => 'czeka w kolejce',
      'PAUSED' => 'jest wstrzymana',
      'FAILED' || 'UNKNOWN' => 'wymaga uwagi',
      _ => 'jest generowana',
    };
    return 'Dokumentacja $project $state w tle; nie uruchamiaj drugiego zadania.';
  }

  bool _showsBackgroundGenerationReturn(
    WorkspaceProjectBriefGeneration generation,
  ) =>
      generation.status == 'QUEUED' ||
      generation.status == 'RUNNING' ||
      generation.status == 'PAUSED' ||
      generation.status == 'FAILED' ||
      generation.status == 'UNKNOWN' ||
      (generation.status == 'COMPLETED' &&
          (generation.generationStage == 'specification' ||
              generation.generationStage == 'generate'));

  bool get _canReturnToBackgroundProject {
    final generations = _visibleBackgroundGenerations;
    return generations.isNotEmpty &&
        generations.every(
          (generation) =>
              generation.status == 'COMPLETED' &&
              generation.generationStage == 'generate',
        );
  }

  Future<void> _actAsAccount(String userId, String label) async {
    try {
      await ref
          .read(apiClientProvider)
          .request('/admin/act-as', method: 'POST', data: {'userId': userId});
      if (!mounted) return;
      ref.read(apiClientProvider).setAdminActAsUser(userId);
      setState(() {
        _adminActAsLabel = label;
        _teamId = null;
        _page = 0;
      });
      _reload();
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  void _exitAdminActAs() {
    ref.read(apiClientProvider).setAdminActAsUser(null);
    setState(() {
      _adminActAsLabel = null;
      _teamId = null;
      _page = 9;
    });
    _reload();
  }

  Future<void> _logout() async {
    setState(() => _loggingOut = true);
    try {
      await widget.onLogout();
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  Future<void> _showNotifications() async {
    final container = ProviderScope.containerOf(context);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        contentPadding: EdgeInsets.zero,
        content: SizedBox(
          width: 720,
          height: MediaQuery.sizeOf(context).height * .7,
          child: UncontrolledProviderScope(
            container: container,
            child: const NotificationsPage(),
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

  Widget _withAccounts(Widget Function(List<WorkspaceAccount>) builder) {
    try {
      return builder(parseWorkspaceAccounts(widget.session));
    } on ApiException catch (error) {
      return WorkspacePanel(
        title: 'Nie udało się wczytać kont GitHub',
        child: Text(error.toString()),
      );
    }
  }

  Widget _projects(WorkspaceData data) => _withAccounts(
    (accounts) => WorkspaceProjectsPage(
      roles: data.roles,
      mandatoryLeaderBotIds: data.mandatoryLeaderBotIds,
      projects: data.projects,
      teams: data.teams,
      drafts: data.drafts,
      selectedProjectId: _selectedProjectId,
      onProjectDetailsClosed: () => setState(() => _selectedProjectId = null),
      onBackgrounded: () {
        setState(() {
          _page = 0;
          _selectedProjectId = null;
        });
        _reload();
      },
      accounts: accounts,
      api: ref.read(apiClientProvider),
      onChanged: _reload,
      onProjectBriefGenerationChanged: _onProjectBriefGenerationChanged,
      onResumeActiveGeneration: (draft) async {
        try {
          final generations = await _generationController.recoverAll();
          if (!mounted) return true;
          final generation = generations
              .where((item) => item.projectId == draft.id)
              .firstOrNull;
          if (generation == null) return false;
          final project = findBriefGenerationProject(data, draft.id);
          if (project == null) return false;
          setState(() => _backgroundGenerations = generations);
          _backgroundListVersion.value++;
          _openBackgroundGeneration(project, generation);
          return true;
        } on Exception catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Nie udało się otworzyć generatora: $error'),
              ),
            );
          }
          return true;
        }
      },
      onConnectAccounts: () => context.go('/connect'),
    ),
  );

  Widget _dashboard(WorkspaceData data) => WorkspaceDashboard(
    data: data,
    onReload: _reload,
    onCosts: () => setState(() => _page = 5),
    onCreateTeam: () => setState(() {
      _teamId = null;
      _page = 1;
    }),
    onProject: (id) => setState(() {
      _teamId = null;
      _selectedProjectId = id;
      _page = 3;
    }),
    onTeam: (id) => setState(() {
      _teamId = id;
      _page = 1;
    }),
  );

  Widget _calendar(WorkspaceData data) {
    final costs = ref.watch(workspaceCostsProvider);
    final calendar = ref.watch(scheduleProvider);
    final botCount = data.teams
        .expand((team) => team.members)
        .map((member) => member.botId)
        .toSet()
        .length;
    return calendar.when(
      loading: () => const WorkspacePanel(
        title: 'Wspólny kalendarz zespołów',
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (error, stack) => WorkspacePanel(
        title: 'Wspólny kalendarz zespołów',
        child: Column(
          children: [
            Text('Nie udało się wczytać harmonogramu: $error'),
            TextButton.icon(
              onPressed: () => ref.invalidate(scheduleProvider),
              icon: const Icon(Icons.refresh),
              label: const Text('Spróbuj ponownie'),
            ),
          ],
        ),
      ),
      data: (raw) {
        late final WorkspaceTeamSchedule currentSchedule;
        late final Map<String, WorkspaceTeamSchedule> teamSchedules;
        try {
          currentSchedule = parseWorkspaceTeamSchedule(raw);
          teamSchedules = parseWorkspaceTeamSchedules(raw['teamSchedules']);
        } on ApiException catch (error) {
          return WorkspacePanel(
            title: 'Wspólny kalendarz zespołów',
            child: Text('Nieprawidłowy harmonogram: $error'),
          );
        }
        return WorkspacePanel(
          title: 'Wspólny kalendarz zespołów',
          child: TeamSchedulePage(
            teamCount: data.teams.length,
            botCount: botCount,
            teams: [
              for (final team in data.teams) (id: team.id, name: team.name),
            ],
            projects: [
              for (final project in data.projects)
                (
                  id: project.id,
                  name: project.name,
                  teams: [
                    for (final team in data.teams)
                      if (team.projectId == project.id)
                        (id: team.id, name: team.name),
                  ],
                ),
            ],
            teamSchedules: teamSchedules,
            schedule: currentSchedule,
            costs: costs.hasValue ? costs.requireValue : null,
            costsLoading: costs.isLoading,
            costsError: costs.hasError ? costs.error.toString() : null,
            onRetryCosts: () => ref.invalidate(workspaceCostsProvider),
            loadActivities: (from, to) async {
              String date(DateTime value) =>
                  '${value.year.toString().padLeft(4, '0')}-'
                  '${value.month.toString().padLeft(2, '0')}-'
                  '${value.day.toString().padLeft(2, '0')}';
              final response = await ref
                  .read(apiClientProvider)
                  .request(
                    '/workspace/calendar?from=${date(from)}&to=${date(to)}',
                  );
              return parseWorkspaceCalendarActivityResult(response);
            },
            onSave: (updated) async {
              final response = await ref
                  .read(apiClientProvider)
                  .request(
                    '/schedule',
                    method: 'POST',
                    data: {
                      'timezone': updated.timezone,
                      'enabled': updated.enabled,
                      'allTeams': updated.allTeams,
                      'teamIds': updated.teamIds,
                      'windows': workspaceTeamScheduleWindowsJson(
                        updated.windows,
                      ),
                      'exceptions': workspaceCalendarExceptionsJson(
                        updated.exceptions,
                      ),
                    },
                  );
              final rawSaved = response['schedule'];
              if (rawSaved is! Map<String, dynamic>) {
                throw const ApiException(
                  'INVALID_WORKSPACE_RESPONSE',
                  'Serwer nie potwierdził wspólnego harmonogramu.',
                );
              }
              final saved = parseWorkspaceTeamSchedule(rawSaved);
              if (saved.timezone != updated.timezone ||
                  saved.enabled != updated.enabled ||
                  saved.allTeams != updated.allTeams ||
                  jsonEncode(saved.teamIds) != jsonEncode(updated.teamIds) ||
                  jsonEncode(workspaceTeamScheduleWindowsJson(saved.windows)) !=
                      jsonEncode(
                        workspaceTeamScheduleWindowsJson(updated.windows),
                      ) ||
                  jsonEncode(
                        workspaceCalendarExceptionsJson(saved.exceptions),
                      ) !=
                      jsonEncode(
                        workspaceCalendarExceptionsJson(updated.exceptions),
                      )) {
                throw const ApiException(
                  'INVALID_WORKSPACE_RESPONSE',
                  'Serwer zapisał inne ustawienia wspólnego harmonogramu.',
                );
              }
              ref.invalidate(scheduleProvider);
              ref.invalidate(workspaceCostsProvider);
            },
            onSaveTeam: (teamId, updated) async {
              final response = await ref
                  .read(apiClientProvider)
                  .request(
                    '/schedule/team',
                    method: 'POST',
                    data: {
                      'teamId': teamId,
                      'timezone': updated.timezone,
                      'enabled': updated.enabled,
                      'windows': workspaceTeamScheduleWindowsJson(
                        updated.windows,
                      ),
                      'exceptions': workspaceCalendarExceptionsJson(
                        updated.exceptions,
                      ),
                    },
                  );
              final rawSaved = response['schedule'];
              if (rawSaved is! Map<String, dynamic>) {
                throw const ApiException(
                  'INVALID_WORKSPACE_RESPONSE',
                  'Serwer nie potwierdził harmonogramu zespołu.',
                );
              }
              final saved = parseWorkspaceTeamSchedule(rawSaved);
              if (saved.timezone != updated.timezone ||
                  saved.enabled != updated.enabled ||
                  saved.allTeams ||
                  saved.teamIds.length != 1 ||
                  saved.teamIds.single != teamId ||
                  jsonEncode(workspaceTeamScheduleWindowsJson(saved.windows)) !=
                      jsonEncode(
                        workspaceTeamScheduleWindowsJson(updated.windows),
                      ) ||
                  jsonEncode(
                        workspaceCalendarExceptionsJson(saved.exceptions),
                      ) !=
                      jsonEncode(
                        workspaceCalendarExceptionsJson(updated.exceptions),
                      )) {
                throw const ApiException(
                  'INVALID_WORKSPACE_RESPONSE',
                  'Serwer zapisał inne ustawienia harmonogramu zespołu.',
                );
              }
              ref.invalidate(scheduleProvider);
              ref.invalidate(workspaceCostsProvider);
            },
            onClearTeamSchedule: (teamId) async {
              final response = await ref
                  .read(apiClientProvider)
                  .request(
                    '/schedule/team/${Uri.encodeComponent(teamId)}',
                    method: 'DELETE',
                  );
              if (response['removed'] != true) {
                throw const ApiException(
                  'SCHEDULE_CHANGED',
                  'Osobny harmonogram zespołu został wcześniej zmieniony. Odśwież kalendarz.',
                );
              }
              ref.invalidate(scheduleProvider);
              ref.invalidate(workspaceCostsProvider);
            },
          ),
        );
      },
    );
  }

  Widget _pageBody(WorkspaceData data) => switch (_page) {
    0 => _dashboard(data),
    1 => _withAccounts(
      (accounts) => WorkspaceTeamsPage(
        data: data,
        accounts: accounts,
        api: ref.read(apiClientProvider),
        onChanged: _reload,
        onProjectBriefGenerationChanged: _onProjectBriefGenerationChanged,
        initialTeamId: _teamId,
        onTeamSelected: (id) => setState(() => _teamId = id),
      ),
    ),
    2 => WorkspaceRolesPage(
      roles: data.roles,
      api: ref.read(apiClientProvider),
      onChanged: _reload,
      isAdmin: _isAdmin,
    ),
    3 => _projects(data),
    6 => _calendar(data),
    7 => WorkspaceCommunityPage(
      projects: data.projects,
      currentUser: widget.session['user'] is Map
          ? Map<String, dynamic>.from(widget.session['user'] as Map)
          : const {},
      onOpenOwnProfile: () => context.go('/profile'),
      onOpenProjects: () => setState(() => _page = 3),
      messagesController: _communityMessages,
      onOpenMessages: _showCommunityMessages,
      api: ref.read(apiClientProvider),
    ),
    8 => _withAccounts(
      (accounts) => WorkspaceSettingsPage(
        api: ref.read(apiClientProvider),
        accounts: accounts,
        initialTab: widget.settingsTab,
      ),
    ),
    9 =>
      _isAdmin
          ? WorkspaceAdminPage(
              api: ref.read(apiClientProvider),
              onActAs: _actAsAccount,
              accounts: parseWorkspaceAccounts(widget.session),
              projects: data.projects,
              teams: data.teams,
              roles: data.roles,
              mandatoryLeaderBotIds: data.mandatoryLeaderBotIds,
              onChanged: _reload,
              onConnectAccounts: () => setState(() => _page = 8),
            )
          : const WorkspacePanel(
              title: 'Brak dostępu',
              child: Text(
                'Centrum administratora jest dostępne tylko dla administratorów.',
              ),
            ),
    4 => _withAccounts(
      (accounts) => WorkspaceGitHubPage(
        api: ref.read(apiClientProvider),
        accounts: accounts,
        projects: data.projects,
        teams: data.teams,
      ),
    ),
    5 => WorkspaceCostsPage(api: ref.read(apiClientProvider)),
    _ => throw StateError('Unknown workspace page: $_page'),
  };

  @override
  Widget build(BuildContext context) {
    final workspace = ref.watch(workspaceDataProvider);
    final sessionUser = widget.session['user'];
    return WorkspaceAiRecoveryMonitor(
      api: ref.read(apiClientProvider),
      child: WorkspaceShell(
        page: _page,
        adminActAsLabel: _adminActAsLabel,
        onExitAdminActAs: _exitAdminActAs,
        title: workspaceNavigation[_page].$1,
        banner:
            'Boty wykonawcze korzystają z Copilot SDK przez centralny OpenRouter BYOK i repozytorium projektu. Lider korzysta z OpenRouter API. '
            'Koordynator uruchamia przydzielone zadania i kontroluje integrację. Etap oraz main wymagają Twojej akceptacji.',
        status: 'OpenRouter · Copilot SDK',
        onNavigate: (page) => setState(() {
          _page = page;
          if (page != 3) _selectedProjectId = null;
        }),
        onLogout: _logout,
        loggingOut: _loggingOut,
        communityUnreadCount: _communityMessages.unreadCount,
        onCommunityMessages: _showCommunityMessages,
        backgroundGenerationLabel: _backgroundGenerationLabel,
        onReturnToBackgroundProject: () =>
            unawaited(_returnToBackgroundGeneration(openGenerator: false)),
        backgroundProjectReturnEnabled: _canReturnToBackgroundProject,
        onReturnToBackgroundGeneration: () =>
            unawaited(_returnToBackgroundGeneration(openGenerator: true)),
        assistantDriving: _assistantConversation.botDriving,
        assistantActivity: _assistantConversation.botActivity,
        onInterruptAssistant: () => unawaited(_interruptAssistantAutomation()),
        assistant: workspace.hasValue
            ? WorkspacePlanningAssistant(
                api: ref.read(apiClientProvider),
                teams: workspace.requireValue.teams,
                roles: workspace.requireValue.roles,
                accounts: parseWorkspaceAccounts(widget.session),
                activeTeamId: _teamId,
                onChanged: _reload,
                onProjectCreated: _openAssistantProjectDraft,
                onRestoreProjectDraft: _restoreAssistantTopicDraft,
                conversation: _assistantConversation,
              )
            : null,
        showAdminControls: _isAdmin,
        accountPanel: WorkspaceAccountPanel(
          api: ref.read(apiClientProvider),
          onOpenProfile: () => context.go('/profile'),
          user: sessionUser is Map
              ? Map<String, dynamic>.from(sessionUser)
              : const {},
        ),
        onNotifications: _showNotifications,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (workspace.hasError && workspace.hasValue)
              WorkspacePanel(
                title: 'Nie udało się odświeżyć danych',
                trailing: OutlinedButton(
                  onPressed: _reload,
                  child: const Text('Ponów odświeżanie'),
                ),
                child: Text(
                  'Zachowano ostatnio wczytane dane i otwartą edycję. ${workspace.error}',
                ),
              ),
            workspace.when(
              skipError: true,
              data: _pageBody,
              error: (error, stack) => WorkspacePanel(
                title: 'Nie udało się wczytać danych',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(error.toString()),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _reload,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Spróbuj ponownie'),
                    ),
                  ],
                ),
              ),
              loading: () => const Center(child: CircularProgressIndicator()),
            ),
          ],
        ),
      ),
    );
  }
}
