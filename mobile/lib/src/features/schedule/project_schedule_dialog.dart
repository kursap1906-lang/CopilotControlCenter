import 'package:flutter/material.dart';

import '../../core/token_amount.dart';
import '../workspace/workspace_data.dart';

typedef WorkspaceCalendarProject = ({
  String id,
  String name,
  List<({String id, String name})> teams,
});

class ProjectScheduleDialog extends StatefulWidget {
  const ProjectScheduleDialog({
    required this.project,
    required this.schedule,
    required this.teamSchedules,
    required this.onSaveTeam,
    this.costs,
    this.costsLoading = false,
    this.costsError,
    super.key,
  });

  final WorkspaceCalendarProject project;
  final WorkspaceTeamSchedule? schedule;
  final Map<String, WorkspaceTeamSchedule> teamSchedules;
  final Future<void> Function(String, WorkspaceTeamSchedule) onSaveTeam;
  final WorkspaceCosts? costs;
  final bool costsLoading;
  final String? costsError;

  @override
  State<ProjectScheduleDialog> createState() => _ProjectScheduleDialogState();
}

class _ProjectScheduleDialogState extends State<ProjectScheduleDialog> {
  static const _days = ['Pn', 'Wt', 'Śr', 'Cz', 'Pt', 'So', 'Nd'];
  final _timezone = TextEditingController(text: 'Europe/Warsaw');
  final Set<int> _activeDays = {};
  final Set<int> _editedDays = {};
  final Map<int, TimeOfDay> _starts = {};
  final Map<int, TimeOfDay> _ends = {};
  List<WorkspaceTeamScheduleWindow> _originalWindows = [];
  List<WorkspaceCalendarException> _exceptions = [];
  String? _teamId;
  bool _enabled = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final firstTeam = widget.project.teams.firstOrNull;
    if (firstTeam != null) _loadTeam(firstTeam.id);
  }

  @override
  void dispose() {
    _timezone.dispose();
    super.dispose();
  }

  WorkspaceTeamSchedule? _scheduleFor(String teamId) {
    final override = widget.teamSchedules[teamId];
    if (override != null) return override;
    final shared = widget.schedule;
    if (shared != null &&
        (shared.allTeams || shared.teamIds.contains(teamId))) {
      return shared;
    }
    return null;
  }

  TimeOfDay _parseTime(String value) => TimeOfDay(
    hour: int.parse(value.substring(0, 2)),
    minute: int.parse(value.substring(3, 5)),
  );

  String _formatTime(TimeOfDay value) =>
      '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';

  void _selectTeam(String? teamId) {
    setState(() => _loadTeam(teamId));
  }

  void _loadTeam(String? teamId) {
    _teamId = teamId;
    _activeDays.clear();
    _editedDays.clear();
    _originalWindows = [];
    _exceptions = [];
    _error = null;
    _enabled = true;
    _timezone.text = 'Europe/Warsaw';
    for (var day = 0; day < 7; day++) {
      _starts[day] = const TimeOfDay(hour: 9, minute: 0);
      _ends[day] = const TimeOfDay(hour: 17, minute: 0);
    }

    if (teamId == null) return;
    final schedule = _scheduleFor(teamId);
    if (schedule == null) {
      _activeDays.addAll([0, 1, 2, 3, 4]);
      return;
    }
    _enabled = schedule.enabled;
    _timezone.text = schedule.timezone;
    _originalWindows = [...schedule.windows];
    _exceptions = [...schedule.exceptions];
    _activeDays.addAll(schedule.windows.map((window) => window.day));
    for (var day = 0; day < 7; day++) {
      final windows =
          schedule.windows.where((window) => window.day == day).toList()
            ..sort((left, right) => left.start.compareTo(right.start));
      if (windows.isNotEmpty) {
        _starts[day] = _parseTime(windows.first.start);
        _ends[day] = _parseTime(windows.last.end);
      }
    }
  }

  int _minutes(String value) =>
      int.parse(value.substring(0, 2)) * 60 + int.parse(value.substring(3, 5));

  int _windowMinutes(String start, String end) =>
      (_minutes(end) - _minutes(start)).clamp(0, 24 * 60);

  String get _hoursLabel {
    var minutes = 0;
    for (final day in _activeDays) {
      if (_editedDays.contains(day)) {
        minutes += _windowMinutes(
          _formatTime(_starts[day]!),
          _formatTime(_ends[day]!),
        );
      } else {
        for (final window in _originalWindows.where(
          (item) => item.day == day,
        )) {
          minutes += _windowMinutes(window.start, window.end);
        }
        if (!_originalWindows.any((item) => item.day == day)) minutes += 480;
      }
    }
    if (!_enabled) return '0 h';
    final hours = minutes ~/ 60;
    final remainder = minutes % 60;
    return remainder == 0 ? '$hours h' : '$hours h $remainder min';
  }

  int _dayMinutes(int day) {
    if (!_enabled || !_activeDays.contains(day)) return 0;
    if (_editedDays.contains(day)) {
      return _windowMinutes(
        _formatTime(_starts[day]!),
        _formatTime(_ends[day]!),
      );
    }
    final windows = _originalWindows.where((item) => item.day == day);
    final total = windows.fold<int>(
      0,
      (sum, window) => sum + _windowMinutes(window.start, window.end),
    );
    return total == 0 ? 480 : total;
  }

  Future<void> _pickTime(int day, bool start) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: start ? _starts[day]! : _ends[day]!,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (!mounted || picked == null) return;
    setState(() {
      (start ? _starts : _ends)[day] = picked;
      _activeDays.add(day);
      _editedDays.add(day);
      _error = null;
    });
  }

  Future<void> _save() async {
    final teamId = _teamId;
    if (teamId == null) {
      setState(() => _error = 'Wybierz zespół przypisany do projektu.');
      return;
    }
    if (_timezone.text.trim().isEmpty) {
      setState(() => _error = 'Podaj strefę czasową, np. Europe/Warsaw.');
      return;
    }
    if (_enabled && _activeDays.isEmpty) {
      setState(() => _error = 'Wybierz co najmniej jeden dzień pracy.');
      return;
    }
    for (final day in _editedDays) {
      if (_minutes(_formatTime(_starts[day]!)) >=
          _minutes(_formatTime(_ends[day]!))) {
        setState(() => _error = 'Godzina zakończenia musi być późniejsza.');
        return;
      }
    }

    final windows = <WorkspaceTeamScheduleWindow>[];
    for (var day = 0; day < 7; day++) {
      if (!_activeDays.contains(day)) continue;
      if (!_editedDays.contains(day)) {
        windows.addAll(_originalWindows.where((window) => window.day == day));
      }
      if (_editedDays.contains(day) ||
          !_originalWindows.any((window) => window.day == day)) {
        windows.add((
          day: day,
          start: _formatTime(_starts[day]!),
          end: _formatTime(_ends[day]!),
        ));
      }
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSaveTeam(teamId, (
        timezone: _timezone.text.trim(),
        enabled: _enabled,
        allTeams: false,
        teamIds: [teamId],
        windows: windows,
        exceptions: _exceptions,
      ));
      if (mounted) Navigator.of(context).pop();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selectedTeam = widget.project.teams
        .where((team) => team.id == _teamId)
        .firstOrNull;
    final maxMinutes = List<int>.generate(
      7,
      _dayMinutes,
    ).fold<int>(0, (max, value) => value > max ? value : max);

    return Dialog(
      insetPadding: EdgeInsets.zero,
      constraints: const BoxConstraints.expand(),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: theme.colorScheme.surface,
        child: SafeArea(
          child: Column(
            children: [
              AppBar(
                leading: IconButton(
                  tooltip: 'Wróć do kalendarza',
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Harmonogram projektu'),
                    Text(
                      widget.project.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1100),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  theme.colorScheme.primaryContainer,
                                  theme.colorScheme.tertiaryContainer,
                                ],
                              ),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 25,
                                  backgroundColor: theme.colorScheme.surface,
                                  child: Icon(
                                    Icons.calendar_month_rounded,
                                    color: theme.colorScheme.primary,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Planuj czas pracy',
                                        style: theme.textTheme.titleLarge
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${widget.project.name} · harmonogram zespołu i prognoza dostępności',
                                        style: theme.textTheme.bodyMedium,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            'Zespoły przypisane do projektu',
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              for (final team in widget.project.teams)
                                ChoiceChip(
                                  selected: _teamId == team.id,
                                  selectedColor: Colors.green.shade700,
                                  labelStyle: TextStyle(
                                    color: _teamId == team.id
                                        ? Colors.white
                                        : theme.colorScheme.onSurface,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  avatar: Icon(
                                    _teamId == team.id
                                        ? Icons.check_circle_rounded
                                        : Icons.groups_2_outlined,
                                    size: 18,
                                    color: _teamId == team.id
                                        ? Colors.white
                                        : theme.colorScheme.primary,
                                  ),
                                  label: Text(team.name),
                                  onSelected: _saving
                                      ? null
                                      : (selected) {
                                          if (selected) _selectTeam(team.id);
                                        },
                                ),
                            ],
                          ),
                          if (widget.project.teams.isEmpty)
                            const Padding(
                              padding: EdgeInsets.only(top: 12),
                              child: Text(
                                'Ten projekt nie ma przypisanego zespołu. Najpierw przypisz zespół do projektu.',
                              ),
                            ),
                          if (selectedTeam != null) ...[
                            const SizedBox(height: 18),
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          Icons.groups_2_rounded,
                                          color: Colors.green.shade700,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            selectedTeam.name,
                                            style: theme.textTheme.titleLarge,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      widget.teamSchedules.containsKey(
                                            selectedTeam.id,
                                          )
                                          ? 'Zespół ma osobny harmonogram.'
                                          : _scheduleFor(selectedTeam.id) !=
                                                null
                                          ? 'Zespół korzysta teraz z harmonogramu wspólnego.'
                                          : 'Nowy harmonogram będzie dotyczył tylko tego zespołu.',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Card(
                              color: _enabled
                                  ? theme.colorScheme.primaryContainer
                                        .withValues(alpha: .35)
                                  : theme.colorScheme.surfaceContainerLow,
                              child: SwitchListTile.adaptive(
                                title: const Text('Włącz harmonogram'),
                                subtitle: Text(
                                  _enabled
                                      ? 'Nowe uruchomienia respektują wybrane godziny pracy.'
                                      : 'Harmonogram jest wyłączony.',
                                ),
                                value: _enabled,
                                onChanged: _saving
                                    ? null
                                    : (value) => setState(() {
                                        _enabled = value;
                                        _error = null;
                                      }),
                              ),
                            ),
                            TextField(
                              controller: _timezone,
                              enabled: !_saving,
                              decoration: const InputDecoration(
                                labelText: 'Strefa czasowa',
                                hintText: 'Europe/Warsaw',
                                prefixIcon: Icon(Icons.public),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Icon(
                                  Icons.view_week_outlined,
                                  color: theme.colorScheme.primary,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Plan tygodniowy',
                                        style: theme.textTheme.titleMedium,
                                      ),
                                      Text(
                                        'Włącz dni pracy i ustaw godziny dla zespołu.',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                Chip(
                                  avatar: const Icon(
                                    Icons.schedule_rounded,
                                    size: 16,
                                  ),
                                  label: Text(_hoursLabel),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            for (var day = 0; day < 7; day++)
                              _dayRow(context, day),
                            const SizedBox(height: 14),
                            _forecast(context, maxMinutes),
                            const SizedBox(height: 12),
                            _tokenUsage(context, selectedTeam.id),
                            if (_exceptions.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(
                                'Zachowano ${_exceptions.length} wyjątków i dni wolnych z harmonogramu zespołu.',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ],
                          if (_error != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              _error!,
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1100),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _saving
                                ? null
                                : () => Navigator.of(context).pop(),
                            child: const Text('Anuluj'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: FilledButton.icon(
                            onPressed: _saving || widget.project.teams.isEmpty
                                ? null
                                : _save,
                            icon: _saving
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.save_outlined),
                            label: const Text('Zapisz harmonogram'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tokenUsage(BuildContext context, String teamId) {
    final theme = Theme.of(context);
    final usage = widget.costs?.aiTeamUsage
        .where((entry) => entry.teamId == teamId)
        .fold<(int, int)>(
          (0, 0),
          (total, entry) =>
              (total.$1 + entry.spentMicros, total.$2 + entry.actionCount),
        );
    return Card(
      color: theme.colorScheme.secondaryContainer.withValues(alpha: .45),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.token_rounded, color: theme.colorScheme.secondary),
                const SizedBox(width: 8),
                Text('Zużycie AI zespołu', style: theme.textTheme.titleSmall),
              ],
            ),
            const SizedBox(height: 10),
            if (widget.costsLoading)
              const LinearProgressIndicator()
            else if (widget.costsError != null)
              Text(
                'Nie udało się wczytać danych o zużyciu: ${widget.costsError}',
                style: TextStyle(color: theme.colorScheme.error),
              )
            else if (usage == null)
              const Text('Brak danych o zużyciu AI dla tego zespołu.')
            else
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  _metric(
                    context,
                    'Wydane tokeny w tym miesiącu',
                    formatTokenMicros(usage.$1),
                  ),
                  _metric(context, 'Zarejestrowane akcje', '${usage.$2}'),
                ],
              ),
            if (widget.costs?.aiForecast?.endOfMonthMicros case final amount?)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'Prognoza całego obszaru na koniec miesiąca: ${formatTokenMicros(amount)} tokenów. To prognoza z rozliczonego użycia, nie prognoza samego zespołu.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _dayRow(BuildContext context, int day) {
    final theme = Theme.of(context);
    final active = _activeDays.contains(day);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: active
              ? theme.colorScheme.primaryContainer.withValues(alpha: .35)
              : theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 38,
              child: Text(
                _days[day],
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Switch.adaptive(
              value: active,
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      value ? _activeDays.add(day) : _activeDays.remove(day);
                      _editedDays.add(day);
                      _error = null;
                    }),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: OutlinedButton(
                onPressed: !active || _saving
                    ? null
                    : () => _pickTime(day, true),
                child: Text(_formatTime(_starts[day]!)),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: Text('–'),
            ),
            Expanded(
              child: OutlinedButton(
                onPressed: !active || _saving
                    ? null
                    : () => _pickTime(day, false),
                child: Text(_formatTime(_ends[day]!)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _forecast(BuildContext context, int maxMinutes) {
    final theme = Theme.of(context);
    final weeklyMinutes = List<int>.generate(
      7,
      _dayMinutes,
    ).fold<int>(0, (sum, minutes) => sum + minutes);
    final weeklyHours = weeklyMinutes / 60;
    final monthlyHours = weeklyHours * 4.33;
    final activeDays = List<int>.generate(
      7,
      _dayMinutes,
    ).where((minutes) => minutes > 0).length;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.tertiaryContainer.withValues(alpha: .45),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.insights_rounded, color: theme.colorScheme.tertiary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Prognoza według harmonogramu',
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _metric(context, 'Tygodniowo', _hoursLabel)),
              const SizedBox(width: 8),
              Expanded(child: _metric(context, 'Dni pracy', '$activeDays / 7')),
              const SizedBox(width: 8),
              Expanded(
                child: _metric(
                  context,
                  'Miesięcznie',
                  '${monthlyHours.toStringAsFixed(1)} h',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 92,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var day = 0; day < 7; day++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            _dayMinutes(day) == 0
                                ? '–'
                                : '${(_dayMinutes(day) / 60).toStringAsFixed(_dayMinutes(day) % 60 == 0 ? 0 : 1)}h',
                            style: theme.textTheme.labelSmall,
                          ),
                          const SizedBox(height: 4),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            height: maxMinutes == 0
                                ? 4
                                : 42 * _dayMinutes(day) / maxMinutes,
                            decoration: BoxDecoration(
                              color: _dayMinutes(day) == 0
                                  ? theme.colorScheme.outlineVariant
                                  : theme.colorScheme.primary,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(_days[day], style: theme.textTheme.labelSmall),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Szacunek czasu dostępności zespołu (4,33 tygodnia na miesiąc), nie gwarancja wykonania zadań.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _metric(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: .72),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelSmall),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
