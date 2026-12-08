import 'package:flutter/material.dart';

import '../workspace/workspace_data.dart';
import 'project_schedule_dialog.dart';

class DemoSchedulePage extends StatelessWidget {
  const DemoSchedulePage({required this.agents, super.key});

  final List<({String id, String name})> agents;

  @override
  Widget build(BuildContext context) => TeamSchedulePage(
    teamCount: agents.isEmpty ? 0 : 1,
    botCount: agents.length,
  );
}

class TeamSchedulePage extends StatelessWidget {
  const TeamSchedulePage({
    required this.teamCount,
    required this.botCount,
    this.teams = const [],
    this.teamSchedules = const {},
    this.schedule,
    this.costs,
    this.costsLoading = false,
    this.costsError,
    this.onRetryCosts,
    this.loadActivities,
    this.projects = const [],
    this.onSave,
    this.onSaveTeam,
    this.onClearTeamSchedule,
    super.key,
  });

  final int teamCount;
  final int botCount;
  final List<({String id, String name})> teams;
  final Map<String, WorkspaceTeamSchedule> teamSchedules;
  final WorkspaceTeamSchedule? schedule;
  final WorkspaceCosts? costs;
  final bool costsLoading;
  final String? costsError;
  final VoidCallback? onRetryCosts;
  final Future<WorkspaceCalendarActivityResult> Function(DateTime, DateTime)?
  loadActivities;
  final List<WorkspaceCalendarProject> projects;
  final Future<void> Function(WorkspaceTeamSchedule)? onSave;
  final Future<void> Function(String, WorkspaceTeamSchedule)? onSaveTeam;
  final Future<void> Function(String)? onClearTeamSchedule;

  @override
  Widget build(BuildContext context) {
    final scopeLabel = schedule == null
        ? 'Brak aktywnego harmonogramu'
        : !schedule!.enabled
        ? 'Harmonogram wyłączony'
        : schedule!.allTeams
        ? 'Harmonogram dla wszystkich zespołów'
        : 'Harmonogram dla ${schedule!.teamIds.length} zespołów';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onSaveTeam != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Icon(
                  schedule?.enabled == true
                      ? Icons.schedule_rounded
                      : Icons.schedule_outlined,
                  color: Theme.of(context).colorScheme.onSecondaryContainer,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    schedule?.enabled == true
                        ? 'Harmonogram blokuje nowe zadania poza godzinami pracy, wznawia kolejkę w następnym oknie i informuje właściciela oraz lidera. Zadania już przekazane zdalnemu dostawcy mogą dokończyć się poza harmonogramem.'
                        : 'Wybierz projekt poniżej, aby ustawić godziny pracy przypisanego zespołu.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        _CalendarOverview(
          teamCount: teamCount,
          botCount: botCount,
          scopeLabel: scopeLabel,
          schedule: schedule,
          loadActivities: loadActivities,
        ),
        if (projects.isNotEmpty && onSaveTeam != null) ...[
          const SizedBox(height: 16),
          _ProjectSchedules(
            projects: projects,
            schedule: schedule,
            teamSchedules: teamSchedules,
            onSaveTeam: onSaveTeam!,
            costs: costs,
            costsLoading: costsLoading,
            costsError: costsError,
          ),
        ],
      ],
    );
  }
}

typedef _ScheduledTeamDay = ({
  String timezone,
  List<String> windows,
  int minutes,
});

class _CalendarOverview extends StatefulWidget {
  const _CalendarOverview({
    required this.teamCount,
    required this.botCount,
    required this.scopeLabel,
    required this.schedule,
    required this.loadActivities,
  });

  final int teamCount;
  final int botCount;
  final String scopeLabel;
  final WorkspaceTeamSchedule? schedule;
  final Future<WorkspaceCalendarActivityResult> Function(DateTime, DateTime)?
  loadActivities;

  @override
  State<_CalendarOverview> createState() => _CalendarOverviewState();
}

class _CalendarOverviewState extends State<_CalendarOverview> {
  static const _weekdays = ['Pn', 'Wt', 'Śr', 'Cz', 'Pt', 'So', 'Nd'];
  static const _months = [
    'Styczeń',
    'Luty',
    'Marzec',
    'Kwiecień',
    'Maj',
    'Czerwiec',
    'Lipiec',
    'Sierpień',
    'Wrzesień',
    'Październik',
    'Listopad',
    'Grudzień',
  ];

  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  late DateTime _selected = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    DateTime.now().day,
  );
  List<WorkspaceCalendarActivity> _activities = [];
  bool _activitiesLoading = false;
  bool _activitiesTruncated = false;
  String? _activitiesError;
  int _activityGeneration = 0;

  @override
  void initState() {
    super.initState();
    _loadActivities();
  }

  @override
  void didUpdateWidget(covariant _CalendarOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loadActivities != widget.loadActivities ||
        oldWidget.schedule?.timezone != widget.schedule?.timezone) {
      _loadActivities();
    }
  }

  void _moveMonth(int offset) {
    final next = DateTime(_month.year, _month.month + offset);
    final lastDay = DateTime(next.year, next.month + 1, 0).day;
    setState(() {
      _month = next;
      _selected = DateTime(
        next.year,
        next.month,
        _selected.day.clamp(1, lastDay).toInt(),
      );
    });
    _loadActivities();
  }

  Future<void> _loadActivities() async {
    final load = widget.loadActivities;
    final generation = ++_activityGeneration;
    if (load == null) {
      setState(() {
        _activities = [];
        _activitiesLoading = false;
        _activitiesError = null;
        _activitiesTruncated = false;
      });
      return;
    }
    final from = DateTime(_month.year, _month.month);
    final to = DateTime(_month.year, _month.month + 1, 0);
    setState(() {
      _activitiesLoading = true;
      _activitiesError = null;
    });
    try {
      final result = await load(from, to);
      if (!mounted || generation != _activityGeneration) return;
      setState(() {
        _activities = result.activities;
        _activitiesTruncated = result.truncated;
        _activitiesLoading = false;
      });
    } on Exception catch (error) {
      if (!mounted || generation != _activityGeneration) return;
      setState(() {
        _activitiesError = error.toString();
        _activitiesLoading = false;
      });
    }
  }

  String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  List<WorkspaceCalendarActivity> _activitiesFor(DateTime date) =>
      _activities.where((activity) => activity.date == _dateKey(date)).toList();

  String _activityTooltip(WorkspaceCalendarActivity activity) {
    final credits = activity.credits == null
        ? 'Koszt kredytów: brak danych'
        : 'Wydano ${activity.credits} kredytów AI';
    return '${activity.title}\n${activity.detail}\n$credits';
  }

  int _minutes(String time) {
    final parts = time.split(':');
    return int.parse(parts[0]) * 60 + int.parse(parts[1]);
  }

  List<_ScheduledTeamDay> _planFor(DateTime date) {
    final schedule = widget.schedule;
    if (schedule == null || !schedule.enabled) return const [];
    WorkspaceCalendarException? exception;
    for (final candidate in schedule.exceptions) {
      if (candidate.date == _dateKey(date)) {
        exception = candidate;
        break;
      }
    }
    final windows = exception == null
        ? schedule.windows
              .where((window) => window.day == date.weekday - 1)
              .map((window) => (start: window.start, end: window.end))
              .toList()
        : exception.windows;
    if (windows.isEmpty) return const [];
    final labels = windows
        .map((window) => '${window.start}–${window.end}')
        .toList();
    final minutes = windows.fold<int>(
      0,
      (total, window) => total + _minutes(window.end) - _minutes(window.start),
    );
    return [(timezone: schedule.timezone, windows: labels, minutes: minutes)];
  }

  String _duration(int minutes) {
    final hours = minutes ~/ 60;
    final remaining = minutes % 60;
    if (hours == 0) return '${remaining}m';
    return remaining == 0 ? '${hours}h' : '${hours}h ${remaining}m';
  }

  Color _intensityColor(BuildContext context, int minutes) {
    final theme = Theme.of(context);
    if (minutes == 0) return theme.colorScheme.surfaceContainerHighest;
    final strength = minutes <= 180
        ? .18
        : minutes <= 720
        ? .38
        : .68;
    return Color.lerp(
      theme.colorScheme.surface,
      theme.colorScheme.primary,
      strength,
    )!;
  }

  @override
  Widget build(BuildContext context) {
    final firstWeekday = DateTime(_month.year, _month.month, 1).weekday - 1;
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final cellCount = ((firstWeekday + daysInMonth + 6) ~/ 7) * 7;
    final selectedPlan = _planFor(_selected);
    final selectedMinutes = selectedPlan.fold<int>(
      0,
      (total, day) => total + day.minutes,
    );
    final selectedActivities = _activitiesFor(_selected);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final calendar = _calendarPanel(
              context,
              cellCount: cellCount,
              firstWeekday: firstWeekday,
              daysInMonth: daysInMonth,
              selectedPlan: selectedPlan,
              selectedMinutes: selectedMinutes,
            );
            final activity = _activityPanel(context, selectedActivities);
            if (constraints.maxWidth >= 900) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 6, child: calendar),
                  const SizedBox(width: 16),
                  Expanded(flex: 4, child: activity),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [calendar, const SizedBox(height: 12), activity],
            );
          },
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _calendarPanel(
    BuildContext context, {
    required int cellCount,
    required int firstWeekday,
    required int daysInMonth,
    required List<_ScheduledTeamDay> selectedPlan,
    required int selectedMinutes,
  }) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.calendar_month_rounded,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Kalendarz zespołów',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        '${widget.scopeLabel} · ${widget.botCount} botów',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Chip(
                  avatar: const Icon(Icons.groups_2_outlined, size: 17),
                  label: Text('${widget.teamCount}'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton(
                  tooltip: 'Poprzedni miesiąc',
                  onPressed: () => _moveMonth(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Text(
                    '${_months[_month.month - 1]} ${_month.year}',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Następny miesiąc',
                  onPressed: () => _moveMonth(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () {
                  final now = DateTime.now();
                  setState(() {
                    _month = DateTime(now.year, now.month);
                    _selected = DateTime(now.year, now.month, now.day);
                  });
                  _loadActivities();
                },
                icon: const Icon(Icons.today),
                label: const Text('Dzisiaj'),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final ratio = (constraints.maxWidth / 7 / 66)
                    .clamp(.62, 2.2)
                    .toDouble();
                return GridView.count(
                  crossAxisCount: 7,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.zero,
                  childAspectRatio: ratio,
                  children: [
                    for (final weekday in _weekdays)
                      Center(
                        child: Text(
                          weekday,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    for (var index = 0; index < cellCount; index++)
                      if (index < firstWeekday ||
                          index >= firstWeekday + daysInMonth)
                        const SizedBox.shrink()
                      else
                        _dayCell(
                          context,
                          DateTime(
                            _month.year,
                            _month.month,
                            index - firstWeekday + 1,
                          ),
                        ),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                _legend(context, 'Brak planu', 0),
                _legend(context, 'Lekki · do 3h', 180),
                _legend(context, 'Średni · do 12h', 720),
                _legend(context, 'Wysoki · ponad 12h', 721),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${_selected.day} ${_months[_selected.month - 1]} ${_selected.year}',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    selectedPlan.isEmpty
                        ? 'Brak zaplanowanych godzin pracy.'
                        : '${_duration(selectedMinutes)} · ${widget.scopeLabel}',
                  ),
                  for (final shift in selectedPlan)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '${shift.windows.join(', ')} · ${shift.timezone}',
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Aktywny harmonogram blokuje nowe uruchomienia poza oknem i wznawia kolejkę po jego otwarciu.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _activityPanel(
    BuildContext context,
    List<WorkspaceCalendarActivity> selectedActivities,
  ) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.bolt_rounded, color: theme.colorScheme.tertiary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Aktywność w danym dniu',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (_activitiesLoading)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${_selected.day} ${_months[_selected.month - 1]} ${_selected.year}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const Divider(height: 24),
            if (_activitiesError case final error?) ...[
              Text(
                'Nie udało się wczytać aktywności: $error',
                style: TextStyle(color: theme.colorScheme.error),
              ),
              if (widget.loadActivities != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _activitiesLoading ? null : _loadActivities,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Spróbuj ponownie'),
                  ),
                ),
            ] else if (!_activitiesLoading && selectedActivities.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Brak zapisanych aktywności tego dnia.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            for (final activity in selectedActivities)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      _activityIcon(activity.kind),
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            activity.title,
                            style: theme.textTheme.labelLarge,
                          ),
                          Text(
                            '${_timeLabel(DateTime.parse(activity.createdAt).toLocal())} · ${_statusLabel(activity.status)} · ${activity.detail}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Text(
                      activity.credits == null
                          ? 'bez rozliczenia'
                          : '${activity.credits} kred.',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            if (_activitiesTruncated)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Pokazano ostatnie aktywności. Zawęź okres, aby zobaczyć więcej.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _dayCell(BuildContext context, DateTime date) {
    final theme = Theme.of(context);
    final plan = _planFor(date);
    final activities = _activitiesFor(date);
    final minutes = plan.fold<int>(0, (total, day) => total + day.minutes);
    final selected =
        date.year == _selected.year &&
        date.month == _selected.month &&
        date.day == _selected.day;
    final today =
        date.year == DateTime.now().year &&
        date.month == DateTime.now().month &&
        date.day == DateTime.now().day;

    return Semantics(
      button: true,
      selected: selected,
      label:
          '${date.day} ${_months[date.month - 1]}: ${_duration(minutes)} wspólnej dostępności zespołu, ${activities.length} aktywności',
      child: Tooltip(
        message: activities.map(_activityTooltip).join('\n\n'),
        triggerMode: TooltipTriggerMode.longPress,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _selected = date),
          child: Container(
            margin: const EdgeInsets.all(2),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: _intensityColor(context, minutes),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected || today
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outlineVariant,
                width: selected
                    ? 2
                    : today
                    ? 1.5
                    : .6,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${date.day}',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: selected || today ? FontWeight.bold : null,
                  ),
                ),
                if (minutes > 0)
                  Text(
                    _duration(minutes),
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                if (activities.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.bolt_rounded,
                        size: 10,
                        color: theme.colorScheme.tertiary,
                      ),
                      Text(
                        '${activities.length}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  IconData _activityIcon(String kind) => switch (kind) {
    'PROJECT_BRIEF' ||
    'PROJECT_BRIEF_SPECIFICATION' => Icons.picture_as_pdf_outlined,
    'TEAM_ACTIVITY' ||
    'TEAM_TASKS' ||
    'TEAM_COORDINATION' => Icons.groups_2_outlined,
    _ => Icons.auto_awesome_outlined,
  };

  String _timeLabel(DateTime dateTime) =>
      '${dateTime.hour.toString().padLeft(2, '0')}:'
      '${dateTime.minute.toString().padLeft(2, '0')}';

  String _statusLabel(String status) => switch (status) {
    'COMPLETED' || 'READY' || 'RELEASED' => 'zakończono',
    'FAILED' || 'ERROR' => 'błąd',
    'QUEUED' || 'PENDING' => 'oczekuje',
    'RUNNING' || 'WORK' || 'PLANNING' => 'w trakcie',
    'CANCELLED' => 'anulowano',
    _ => status,
  };

  Widget _legend(BuildContext context, String label, int minutes) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(
          color: _intensityColor(context, minutes),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      const SizedBox(width: 5),
      Text(label, style: Theme.of(context).textTheme.labelSmall),
    ],
  );
}

class _ProjectSchedules extends StatelessWidget {
  const _ProjectSchedules({
    required this.projects,
    required this.schedule,
    required this.teamSchedules,
    required this.onSaveTeam,
    required this.costs,
    required this.costsLoading,
    required this.costsError,
  });

  final List<WorkspaceCalendarProject> projects;
  final WorkspaceTeamSchedule? schedule;
  final Map<String, WorkspaceTeamSchedule> teamSchedules;
  final Future<void> Function(String, WorkspaceTeamSchedule) onSaveTeam;
  final WorkspaceCosts? costs;
  final bool costsLoading;
  final String? costsError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.work_outline_rounded,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Harmonogramy projektów',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Wybierz projekt, aby ustawić harmonogram jego zespołu i zobaczyć prognozę pracy.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final project in projects)
                  SizedBox(
                    width: 240,
                    child: Card(
                      margin: EdgeInsets.zero,
                      color: theme.colorScheme.surfaceContainerLow,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => showDialog<void>(
                          context: context,
                          barrierDismissible: false,
                          builder: (context) => ProjectScheduleDialog(
                            project: project,
                            schedule: schedule,
                            teamSchedules: teamSchedules,
                            onSaveTeam: onSaveTeam,
                            costs: costs,
                            costsLoading: costsLoading,
                            costsError: costsError,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              CircleAvatar(
                                backgroundColor:
                                    theme.colorScheme.primaryContainer,
                                child: Icon(
                                  Icons.folder_open_rounded,
                                  color: theme.colorScheme.onPrimaryContainer,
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
                                      style: theme.textTheme.labelLarge,
                                    ),
                                    Text(
                                      '${project.teams.length} ${project.teams.length == 1 ? 'zespół' : 'zespołów'}',
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(Icons.chevron_right_rounded),
                            ],
                          ),
                        ),
                      ),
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
