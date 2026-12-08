import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/token_amount.dart';
import 'workspace_data.dart';
import 'workspace_shell.dart';

class WorkspaceMetricCard extends StatelessWidget {
  const WorkspaceMetricCard({
    required this.title,
    required this.value,
    required this.icon,
    this.subtitle,
    this.color,
    this.onTap,
    this.progress,
    super.key,
  });

  final String title, value;
  final String? subtitle;
  final IconData icon;
  final Color? color;
  final VoidCallback? onTap;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final accent = color ?? Theme.of(context).colorScheme.primary;
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: (color ?? Colors.grey).withValues(alpha: .3)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      onTap == null ? icon : Icons.north_east,
                      color: accent,
                      size: 20,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
              if (progress != null) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 9,
                  borderRadius: BorderRadius.circular(8),
                  color: accent,
                  backgroundColor: accent.withValues(alpha: .12),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class WorkspaceCostSummary extends StatelessWidget {
  const WorkspaceCostSummary({required this.data, this.onTap, super.key});

  final WorkspaceCosts data;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final forecast = forecastWorkspaceAiCosts(data);
    final endOfMonth = forecast?.endOfMonthMicros;
    final details = [
      '${data.aiMonth} (UTC) · ${formatTokenMicros(data.aiSpentMicros)} wydanych kredytów AI',
      if (endOfMonth != null)
        'Prognoza według rzeczywistego zużycia: ~${formatTokenMicros(endOfMonth)} kredytów AI',
      workspaceCostForecastExplanation(data),
      if (data.aiUnknownCount > 0)
        '${data.aiUnknownCount} nierozliczonych akcji nie jest wliczonych do wydanego kosztu.',
    ].join('\n');
    return Tooltip(
      message: details,
      child: WorkspaceMetricCard(
        title: 'Wydane kredyty AI',
        value: formatTokenMicros(data.aiSpentMicros),
        subtitle: endOfMonth == null
            ? data.aiMonth
            : 'Prognoza: ~${formatTokenMicros(endOfMonth)} · ${data.aiMonth}',
        icon: Icons.bolt_outlined,
        onTap: onTap,
      ),
    );
  }
}

class WorkspaceDashboard extends ConsumerWidget {
  const WorkspaceDashboard({
    required this.data,
    required this.onReload,
    required this.onCosts,
    required this.onTeam,
    required this.onProject,
    required this.onCreateTeam,
    super.key,
  });
  final WorkspaceData data;
  final VoidCallback onReload, onCosts, onCreateTeam;
  final ValueChanged<String> onTeam, onProject;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final costs = ref.watch(workspaceCostsProvider);
    final tokenBalance = ref.watch(workspaceTokenBalanceProvider);
    final tasks = {
      for (final project in data.projects)
        for (final task in project.tasks) task.id: task,
      for (final team in data.teams)
        for (final task in team.tasks) task.id: task,
    };
    final bots = {
      for (final team in data.teams)
        for (final bot in team.members) bot.botId,
    };
    final specializations = {
      for (final team in data.teams)
        for (final member in team.members)
          if (member.definitionId != null) member.definitionId,
    };
    final waitingStages = [
      for (final team in data.teams)
        for (final member in team.members)
          for (final stage in member.stages)
            if (stage.status == 'WAITING_APPROVAL')
              (team: team, member: member, stage: stage),
    ];
    final waitingTeamIds = waitingStages.map((item) => item.team.id).toSet();
    final waiting = data.teams
        .where((team) => waitingTeamIds.contains(team.id))
        .toList();
    final allTasks = tasks.values.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Pulpit organizacji',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              tooltip: 'Odśwież dane',
              onPressed: onReload,
              icon: const Icon(Icons.refresh),
            ),
            FilledButton.icon(
              onPressed: onCreateTeam,
              icon: const Icon(Icons.add),
              label: const Text('Nowy zespół'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 960
                ? 3
                : constraints.maxWidth >= 600
                ? 2
                : 1;
            final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
            Widget metric(Widget child) => ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: 172,
                minWidth: width,
                maxWidth: width,
              ),
              child: child,
            );
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                metric(
                  WorkspaceMetricCard(
                    title: 'Wszystkie boty',
                    value: '${bots.length}',
                    subtitle: '${specializations.length} specjalizacji',
                    icon: Icons.smart_toy_outlined,
                  ),
                ),
                metric(
                  WorkspaceMetricCard(
                    title: 'Otwarte zadania',
                    value:
                        '${allTasks.where((task) => task.status != 'COMPLETED').length}',
                    subtitle:
                        '${allTasks.where((task) => task.status == 'IN_PROGRESS').length} w trakcie',
                    icon: Icons.checklist,
                  ),
                ),
                metric(
                  WorkspaceMetricCard(
                    title: 'Zakończone zadania',
                    value:
                        '${allTasks.where((task) => task.status == 'COMPLETED').length}',
                    subtitle: 'łącznie w projektach i zespołach',
                    icon: Icons.done_all,
                  ),
                ),
                metric(
                  costs.when(
                    data: (data) =>
                        WorkspaceCostSummary(data: data, onTap: onCosts),
                    loading: () => WorkspaceMetricCard(
                      title: 'Wydane kredyty AI',
                      value: 'Wczytywanie…',
                      subtitle: 'Podsumowanie zużycia AI',
                      icon: Icons.bolt_outlined,
                      onTap: onCosts,
                    ),
                    error: (error, _) => WorkspaceMetricCard(
                      title: 'Wydane kredyty AI',
                      value: 'Błąd odczytu',
                      subtitle: error.toString(),
                      icon: Icons.bolt_outlined,
                      onTap: onCosts,
                    ),
                  ),
                ),
                metric(
                  WorkspaceMetricCard(
                    title: 'Zespoły do akceptacji',
                    value: '${waiting.length}',
                    subtitle: switch (waitingStages.length) {
                      1 => '1 etap wymaga uwagi',
                      >= 2 && <= 4 =>
                        '${waitingStages.length} etapy wymagają uwagi',
                      _ => '${waitingStages.length} etapów wymaga uwagi',
                    },
                    icon: Icons.fact_check_outlined,
                    color: Colors.orange,
                    onTap: () {
                      if (waiting.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Brak etapów oczekujących na potwierdzenie.',
                            ),
                          ),
                        );
                      } else {
                        onTeam(waiting.first.id);
                      }
                    },
                  ),
                ),
                metric(
                  tokenBalance.when(
                    data: (available) => WorkspaceMetricCard(
                      title: 'Pozostałe kredyty AI',
                      value: formatTokenAmount(available),
                      subtitle: 'tokenów testowych w portfelu',
                      icon: Icons.bolt_outlined,
                    ),
                    loading: () => const WorkspaceMetricCard(
                      title: 'Pozostałe kredyty AI',
                      value: 'Wczytywanie…',
                      subtitle: 'Saldo portfela',
                      icon: Icons.bolt_outlined,
                    ),
                    error: (error, _) => WorkspaceMetricCard(
                      title: 'Pozostałe kredyty AI',
                      value: 'Niedostępne',
                      subtitle: error.toString(),
                      icon: Icons.bolt_outlined,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        WorkspacePanel(
          title: 'Twoje projekty',
          trailing: Chip(
            label: Text(_workspaceProjectCountLabel(data.projects.length)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  Chip(label: Text('Definicje botów: ${data.roles.length}')),
                ],
              ),
              if (data.projects.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Nie masz jeszcze projektów zapisanych na serwerze.',
                  ),
                ),
              for (final project in data.projects) ...[
                const SizedBox(height: 12),
                WorkspaceProjectDashboardCard(
                  project: project,
                  teams: data.teams
                      .where((team) => team.projectId == project.id)
                      .toList(),
                  api: ref.read(apiClientProvider),
                  onOpenProject: () => onProject(project.id),
                  onChanged: onReload,
                ),
              ],
              if (data.teams.any(
                (team) => !data.projects.any(
                  (project) => project.id == team.projectId,
                ),
              )) ...[
                const SizedBox(height: 12),
                WorkspacePanel(
                  title: 'Zespoły bez projektu',
                  child: Column(
                    children: [
                      for (final team in data.teams.where(
                        (team) => !data.projects.any(
                          (project) => project.id == team.projectId,
                        ),
                      )) ...[
                        const SizedBox(height: 8),
                        WorkspaceTeamCard(
                          key: ValueKey('dashboard-team-${team.id}'),
                          team: team,
                          api: ref.read(apiClientProvider),
                          onOpen: () => onTeam(team.id),
                          onChanged: onReload,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

String _workspaceProjectCountLabel(int count) {
  return _workspacePolishCount(count, 'projekt', 'projekty', 'projektów');
}

String _workspacePolishCount(
  int count,
  String singular,
  String few,
  String many,
) {
  final lastTwo = count % 100;
  final last = count % 10;
  final noun = count == 1
      ? singular
      : last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14)
      ? few
      : many;
  return '$count $noun';
}

class WorkspaceProjectDashboardCard extends StatelessWidget {
  const WorkspaceProjectDashboardCard({
    required this.project,
    required this.teams,
    required this.api,
    required this.onOpenProject,
    required this.onChanged,
    super.key,
  });

  final WorkspaceProject project;
  final List<WorkspaceTeam> teams;
  final ApiClient api;
  final VoidCallback onOpenProject;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tasks = <String, WorkspaceTask>{
      for (final task in project.tasks) task.id: task,
      for (final team in teams)
        for (final task in team.tasks) task.id: task,
    }.values.toList();
    final teamTaskIds = {
      for (final team in teams)
        for (final task in team.tasks) task.id,
    };
    final standaloneTasks = tasks
        .where((task) => !teamTaskIds.contains(task.id))
        .toList();
    final completed = tasks.where((task) => task.status == 'COMPLETED').length;
    final progress = tasks.isEmpty ? 0.0 : completed / tasks.length;
    final membersByBotId = {
      for (final team in teams)
        for (final member in team.members) member.botId: member.name,
    };
    final repository = project.repository?.trim();
    final repositoryLabel = repository == null || repository.isEmpty
        ? 'Brak repozytorium'
        : repository;

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: onOpenProject,
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary.withValues(
                                alpha: .14,
                              ),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Icon(
                              Icons.folder_copy_outlined,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  project.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  [
                                    repositoryLabel,
                                    _workspacePolishCount(
                                      teams.length,
                                      'zespół',
                                      'zespoły',
                                      'zespołów',
                                    ),
                                    _workspacePolishCount(
                                      tasks.length,
                                      'zadanie',
                                      'zadania',
                                      'zadań',
                                    ),
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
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
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onOpenProject,
                icon: const Icon(Icons.open_in_new),
                label: const Text('Szczegóły projektu'),
              ),
            ),
            if (project.description.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                project.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Postęp projektu',
                    style: theme.textTheme.labelLarge,
                  ),
                ),
                Text(
                  tasks.isEmpty
                      ? 'Brak zadań'
                      : '$completed/${tasks.length} · ${(progress * 100).round()}%',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Semantics(
              label: 'Postęp zadań projektu ${project.name}',
              value: '${(progress * 100).round()}%',
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                borderRadius: BorderRadius.circular(8),
                backgroundColor: theme.colorScheme.primary.withValues(
                  alpha: .14,
                ),
              ),
            ),
            if (standaloneTasks.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final task in standaloneTasks)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(switch (task.status) {
                    'IN_PROGRESS' => Icons.timelapse,
                    'BLOCKED' => Icons.block_outlined,
                    'COMPLETED' => Icons.check_circle_outline,
                    _ => Icons.pending_actions_outlined,
                  }),
                  title: Text(task.title),
                  subtitle: Text(
                    '${switch (task.status) {
                      'IN_PROGRESS' => 'W trakcie',
                      'BLOCKED' => 'Zablokowane',
                      'COMPLETED' => 'Gotowe',
                      _ => 'Oczekuje',
                    }} · ${task.botId == null ? 'Bez przypisania' : membersByBotId[task.botId] ?? 'Bot ${task.botId}'}',
                  ),
                ),
            ],
            if (teams.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text(
                  'Nie przypisano jeszcze zespołów do projektu.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else ...[
              const SizedBox(height: 12),
              for (final team in teams) ...[
                WorkspaceTeamCard(
                  key: ValueKey('dashboard-team-${team.id}'),
                  team: team,
                  project: project,
                  api: api,
                  onOpen: null,
                  onChanged: onChanged,
                ),
                const SizedBox(height: 8),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class WorkspaceTeamCard extends StatefulWidget {
  const WorkspaceTeamCard({
    required this.team,
    required this.api,
    required this.onOpen,
    required this.onChanged,
    this.project,
    this.approvalsOnly = false,
    super.key,
  });

  final WorkspaceTeam team;
  final WorkspaceProject? project;
  final bool approvalsOnly;
  final ApiClient api;
  final VoidCallback? onOpen;
  final VoidCallback onChanged;

  @override
  State<WorkspaceTeamCard> createState() => _WorkspaceTeamCardState();
}

class _WorkspaceTeamCardState extends State<WorkspaceTeamCard> {
  String? _busyStageId;

  Future<String?> _changeReason(WorkspaceStage stage) => showDialog<String>(
    context: context,
    builder: (_) => _WorkspaceChangeReasonDialog(stage: stage),
  );

  Future<void> _review(WorkspaceStage stage, {required bool approve}) async {
    if (_busyStageId != null) return;
    String? reason;
    if (approve) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Zatwierdzić etap?'),
          content: Text(
            'Serwer zweryfikuje dowody CI i testu manualnego dla etapu „${stage.title}”.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Zatwierdź'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    } else {
      reason = await _changeReason(stage);
      if (reason == null || !mounted) return;
    }

    setState(() => _busyStageId = stage.id);
    try {
      final action = approve ? 'approve' : 'request-changes';
      final response = await widget.api.request(
        '/stages/${Uri.encodeComponent(stage.id)}/$action',
        method: 'POST',
        data: {'reason': ?reason},
      );
      final saved = response['stage'];
      final expectedStatus = approve ? 'APPROVED' : 'CHANGES_REQUESTED';
      if (saved is! Map ||
          saved['id'] != stage.id ||
          saved['status'] != expectedStatus) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie potwierdził zapisania decyzji dla tego etapu.',
        );
      }
      if (mounted) {
        widget.onChanged();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              approve
                  ? 'Etap „${stage.title}” został zatwierdzony.'
                  : 'Uwagi do etapu „${stage.title}” zostały wysłane.',
            ),
          ),
        );
      }
    } on Exception catch (error) {
      if (mounted) {
        widget.onChanged();
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _busyStageId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tasks = widget.team.tasks;
    final completed = tasks.where((task) => task.status == 'COMPLETED').length;
    final progress = tasks.isEmpty ? 0.0 : completed / tasks.length;
    final currentTask =
        tasks.where((task) => task.status == 'IN_PROGRESS').firstOrNull ??
        tasks.where((task) => task.status == 'TODO').firstOrNull;
    final currentBotId = currentTask?.botId;
    final currentBot = currentBotId == null
        ? null
        : widget.team.members
              .where((member) => member.botId == currentBotId)
              .firstOrNull;
    final currentBotName = currentBot?.name ?? currentBotId ?? 'Nieprzypisany';
    final waiting = [
      for (final member in widget.team.members)
        for (final stage in member.stages)
          if (stage.status == 'WAITING_APPROVAL')
            (member: member, stage: stage),
    ];
    final approvalActions = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final item in waiting) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(
                  Icons.schedule_outlined,
                  size: 18,
                  color: theme.colorScheme.tertiary,
                ),
                Text(
                  '${item.stage.title} · ${item.member.name}',
                  style: TextStyle(color: theme.colorScheme.tertiary),
                ),
                _TeamStatusBadge(
                  label: 'Czeka na akceptację',
                  color: theme.colorScheme.tertiary,
                ),
              ],
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              FilledButton.icon(
                onPressed: _busyStageId == null
                    ? () => _review(item.stage, approve: true)
                    : null,
                icon: _busyStageId == item.stage.id
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check, size: 18),
                label: const Text('Zatwierdź'),
              ),
              OutlinedButton(
                onPressed: _busyStageId == null
                    ? () => _review(item.stage, approve: false)
                    : null,
                child: const Text('Do poprawek'),
              ),
            ],
          ),
        ],
      ],
    );
    if (widget.approvalsOnly) {
      if (waiting.isEmpty) return const SizedBox.shrink();
      return WorkspacePanel(
        title: 'Do zatwierdzenia · ${widget.team.name}',
        child: approvalActions,
      );
    }
    final repository = widget.project?.repository;
    final repositoryLabel = repository == null || repository.trim().isEmpty
        ? widget.project == null
              ? 'Brak projektu'
              : 'Brak repozytorium'
        : repository;
    final description = widget.team.description.trim();

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: widget.onOpen,
              mouseCursor: widget.onOpen == null
                  ? MouseCursor.defer
                  : SystemMouseCursors.click,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(
                        Icons.groups_outlined,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.team.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            [
                              repositoryLabel,
                              '${widget.team.members.length} botów',
                              '${tasks.length} zadań',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (widget.onOpen != null)
                      Icon(
                        Icons.arrow_forward,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                  ],
                ),
              ),
            ),
            if (widget.project != null) ...[
              const SizedBox(height: 8),
              Text(
                'Projekt: ${widget.project!.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (description.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Icon(
                  Icons.play_circle_outline,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Aktualnie wykonywane zadanie',
                    style: theme.textTheme.labelLarge,
                  ),
                ),
                if (currentTask != null)
                  _TeamStatusBadge(
                    label: currentTask.status == 'IN_PROGRESS'
                        ? 'W toku'
                        : 'W kolejce',
                    color: currentTask.status == 'IN_PROGRESS'
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
              ],
            ),
            const SizedBox(height: 7),
            if (currentTask == null)
              Text(
                'Brak zadań w toku ani w kolejce.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else ...[
              Text(
                currentTask.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (currentTask.description.trim().isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  currentTask.description
                      .replaceAll(RegExp(r'\s+'), ' ')
                      .trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 5),
              Text(
                'Bot: $currentBotName'
                '${currentTask.estimatedMinutes == null ? '' : ' · ${currentTask.estimatedMinutes} min'}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Postęp zespołu',
                    style: theme.textTheme.labelLarge,
                  ),
                ),
                Text(
                  tasks.isEmpty
                      ? 'Brak zadań'
                      : '$completed/${tasks.length} · ${(progress * 100).round()}%',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Semantics(
              label: 'Postęp zadań zespołu ${widget.team.name}',
              value: '${(progress * 100).round()}%',
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                borderRadius: BorderRadius.circular(8),
                backgroundColor: theme.colorScheme.primary.withValues(
                  alpha: .14,
                ),
              ),
            ),
            if (waiting.isNotEmpty) ...[
              const SizedBox(height: 18),
              Divider(color: theme.colorScheme.outlineVariant),
              approvalActions,
            ],
          ],
        ),
      ),
    );
  }
}

class _WorkspaceChangeReasonDialog extends StatefulWidget {
  const _WorkspaceChangeReasonDialog({required this.stage});

  final WorkspaceStage stage;

  @override
  State<_WorkspaceChangeReasonDialog> createState() =>
      _WorkspaceChangeReasonDialogState();
}

class _WorkspaceChangeReasonDialogState
    extends State<_WorkspaceChangeReasonDialog> {
  final _controller = TextEditingController();
  bool _canSubmit = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Poproś o poprawki'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Etap: ${widget.stage.title}'),
        const SizedBox(height: 12),
        TextField(
          controller: _controller,
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          maxLength: 2000,
          decoration: const InputDecoration(
            labelText: 'Co należy poprawić?',
            border: OutlineInputBorder(),
          ),
          onChanged: (value) =>
              setState(() => _canSubmit = value.trim().isNotEmpty),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Anuluj'),
      ),
      FilledButton(
        onPressed: _canSubmit
            ? () => Navigator.pop(context, _controller.text.trim())
            : null,
        child: const Text('Wyślij uwagi'),
      ),
    ],
  );
}

class _TeamStatusBadge extends StatelessWidget {
  const _TeamStatusBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .14),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );
}
