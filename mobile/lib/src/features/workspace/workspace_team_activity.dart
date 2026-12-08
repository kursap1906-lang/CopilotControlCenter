import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api.dart';
import 'workspace_data.dart';
import 'workspace_shell.dart';
import 'workspace_agent_dialog.dart';
import 'workspace_team_control.dart';

class WorkspaceTeamActivity extends StatefulWidget {
  const WorkspaceTeamActivity({
    required this.team,
    required this.api,
    required this.onChanged,
    this.milestoneId,
    this.sourceMode = false,
    super.key,
  });
  final WorkspaceTeam team;
  final ApiClient api;
  final VoidCallback onChanged;
  final String? milestoneId;
  final bool sourceMode;
  @override
  State<WorkspaceTeamActivity> createState() => _WorkspaceTeamActivityState();
}

class WorkspaceTeamAnalytics extends StatelessWidget {
  const WorkspaceTeamAnalytics({required this.team, super.key});

  final WorkspaceTeam team;

  @override
  Widget build(BuildContext context) {
    final activeBots = team.members
        .where((member) => member.status != 'IDLE')
        .length;
    final templateLeaderCount =
        team.projectId == null && team.leaderProvider == 'OPENAI' ? 1 : 0;
    final botCount = math.max(
      team.members.length,
      team.templateBotIds.length + templateLeaderCount,
    );
    final templateBots = team.members.isEmpty
        ? team.templateBotIds.length + templateLeaderCount
        : 0;
    final readyBots = team.members
        .where((member) => member.status == 'IDLE')
        .length;
    final failedBots = team.members
        .where((member) => member.status == 'ERROR')
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Statystyki zespołu',
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth < 520
                ? 2
                : constraints.maxWidth < 840
                ? 2
                : 4;
            const spacing = 10.0;
            final width =
                (constraints.maxWidth - spacing * (columns - 1)) / columns;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                _TeamMetric(
                  width: width,
                  label: 'Boty w zespole',
                  value: '$botCount',
                  icon: Icons.smart_toy_outlined,
                  color: const Color(0xff6c63ff),
                ),
                _TeamMetric(
                  width: width,
                  label: 'Aktywne boty',
                  value: '$activeBots',
                  icon: Icons.bolt_outlined,
                  color: const Color(0xff4788e8),
                ),
                _TeamMetric(
                  width: width,
                  label: 'Gotowe boty',
                  value: '$readyBots',
                  icon: Icons.check_circle_outline,
                  color: const Color(0xff2e9d72),
                ),
                _TeamMetric(
                  width: width,
                  label: 'Błędy botów',
                  value: '$failedBots',
                  icon: Icons.error_outline,
                  color: const Color(0xffe07a58),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) => _TeamDonutCard(
            width: constraints.maxWidth,
            title: team.members.isEmpty
                ? 'Boty zapisane w szablonie'
                : 'Bieżący status botów',
            values: [
              if (templateBots > 0)
                (
                  label: 'W szablonie',
                  value: templateBots,
                  color: const Color(0xff9270d9),
                ),
              (
                label: 'Gotowe',
                value: readyBots,
                color: const Color(0xff2e9d72),
              ),
              (
                label: 'Aktywne',
                value: activeBots - failedBots,
                color: const Color(0xff4788e8),
              ),
              (
                label: 'Błąd',
                value: failedBots,
                color: const Color(0xffe07a58),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TeamMetric extends StatelessWidget {
  const _TeamMetric({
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
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: double.tryParse(value) ?? 0),
                    duration: const Duration(milliseconds: 650),
                    curve: Curves.easeOutCubic,
                    builder: (context, number, _) => Text(
                      number.round().toString(),
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium,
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

class _TeamDonutCard extends StatelessWidget {
  const _TeamDonutCard({
    required this.width,
    required this.title,
    required this.values,
  });

  final double width;
  final String title;
  final List<({String label, int value, Color color})> values;

  @override
  Widget build(BuildContext context) {
    final total = values.fold<int>(0, (sum, item) => sum + item.value);
    return SizedBox(
      width: width,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 12),
              Row(
                children: [
                  SizedBox(
                    width: 118,
                    height: 118,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 850),
                      curve: Curves.easeOutCubic,
                      builder: (context, progress, _) => CustomPaint(
                        painter: _TeamDonutPainter(
                          values: [for (final item in values) item.value],
                          colors: [for (final item in values) item.color],
                          progress: progress,
                          trackColor: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                        ),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '$total',
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              Text(
                                'łącznie',
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final item in values)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Container(
                                  width: 9,
                                  height: 9,
                                  decoration: BoxDecoration(
                                    color: item.color,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    item.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ),
                                Text(
                                  '${item.value}',
                                  style: Theme.of(context).textTheme.labelLarge
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TeamBotProgressChart extends StatelessWidget {
  const _TeamBotProgressChart({required this.team});

  final WorkspaceTeam team;

  @override
  Widget build(BuildContext context) {
    final bots = [
      for (final member in team.members)
        if (team.tasks.any((task) => task.botId == member.botId))
          (
            name: member.name,
            value:
                team.tasks
                    .where((task) => task.botId == member.botId)
                    .where((task) => task.status == 'COMPLETED')
                    .length /
                team.tasks.where((task) => task.botId == member.botId).length,
          ),
    ];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Realizacja zadań przez boty',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              'Udział ukończonych zadań przypisanych do każdego bota.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (bots.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Text('Wykres pojawi się po przypisaniu zadań do botów.'),
              )
            else ...[
              SizedBox(
                height: 150,
                width: double.infinity,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 900),
                  curve: Curves.easeOutCubic,
                  builder: (context, progress, _) => CustomPaint(
                    painter: _TeamLinePainter(
                      values: [for (final bot in bots) bot.value],
                      color: Theme.of(context).colorScheme.primary,
                      gridColor: Theme.of(context).dividerColor
                          .withValues(alpha: 0.45),
                      progress: progress,
                    ),
                  ),
                ),
              ),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  for (final bot in bots)
                    Text(
                      '${bot.name} · ${(bot.value * 100).round()}%',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TeamBotLoadChart extends StatelessWidget {
  const _TeamBotLoadChart({required this.team});

  final WorkspaceTeam team;

  @override
  Widget build(BuildContext context) {
    final assignments = [
      for (final member in team.members)
        (
          name: member.name,
          count: team.tasks.where((task) => task.botId == member.botId).length,
        ),
    ];
    final maxCount = assignments.fold<int>(
      0,
      (largest, assignment) =>
          assignment.count > largest ? assignment.count : largest,
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Obciążenie botów',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              'Liczba zadań przypisanych do każdej instancji.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (maxCount == 0)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: Text('Brak przypisanych zadań do porównania.'),
              )
            else ...[
              SizedBox(
                height: 150,
                width: double.infinity,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 900),
                  curve: Curves.easeOutCubic,
                  builder: (context, progress, _) => CustomPaint(
                    painter: _TeamLinePainter(
                      values: [
                        for (final assignment in assignments)
                          assignment.count / maxCount,
                      ],
                      color: Theme.of(context).colorScheme.tertiary,
                      gridColor: Theme.of(context).dividerColor
                          .withValues(alpha: 0.45),
                      progress: progress,
                    ),
                  ),
                ),
              ),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  for (final assignment in assignments)
                    Text(
                      '${assignment.name} · ${assignment.count} zadań',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TeamDonutPainter extends CustomPainter {
  const _TeamDonutPainter({
    required this.values,
    required this.colors,
    required this.progress,
    required this.trackColor,
  });

  final List<int> values;
  final List<Color> colors;
  final double progress;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = (math.min(size.width, size.height) * 0.16).toDouble();
    final rect = (Offset.zero & size).deflate(stroke / 2);
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    final total = values.fold<int>(0, (sum, item) => sum + item);
    if (total == 0) return;
    var start = -math.pi / 2;
    for (var index = 0; index < values.length; index++) {
      final sweep = math.pi * 2 * values[index] / total * progress;
      if (sweep > 0) {
        canvas.drawArc(
          rect,
          start,
          sweep,
          false,
          Paint()
            ..color = colors[index]
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = stroke,
        );
      }
      start += math.pi * 2 * values[index] / total;
    }
  }

  @override
  bool shouldRepaint(_TeamDonutPainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.colors != colors ||
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor;
}

class _TeamLinePainter extends CustomPainter {
  const _TeamLinePainter({
    required this.values,
    required this.color,
    required this.gridColor,
    required this.progress,
  });

  final List<double> values;
  final Color color;
  final Color gridColor;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 12.0;
    final chart = Rect.fromLTWH(
      inset,
      inset,
      math.max(0.0, size.width - inset * 2).toDouble(),
      math.max(0.0, size.height - inset * 2).toDouble(),
    );
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var row = 0; row <= 4; row++) {
      final y = chart.bottom - chart.height * row / 4;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), grid);
    }
    if (values.isEmpty || chart.width <= 0 || chart.height <= 0) return;
    final points = [
      for (var index = 0; index < values.length; index++)
        Offset(
          values.length == 1
              ? chart.center.dx
              : chart.left + chart.width * index / (values.length - 1),
          chart.bottom -
              chart.height *
                  values[index].clamp(0.0, 1.0).toDouble() *
                  progress,
        ),
    ];
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var index = 1; index < points.length; index++) {
      path.lineTo(points[index].dx, points[index].dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    for (final point in points) {
      canvas.drawCircle(point, 5, Paint()..color = color);
      canvas.drawCircle(point, 2, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_TeamLinePainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.color != color ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.progress != progress;
}

class _WorkspaceTeamActivityState extends State<WorkspaceTeamActivity> {
  Timer? _timer;
  bool _busy = false;
  bool _coordinated = false;
  String? _error;
  final _states = <String, String>{};

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (widget.team.tasks.any((task) => task.status == 'IN_PROGRESS')) {
        _refresh();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      for (final task in widget.team.tasks.where(
        (task) => task.status == 'IN_PROGRESS',
      )) {
        final response = await widget.api.request(
          '/workspace/runs?taskId=${task.id}',
        );
        final runs = response['runs'];
        if (runs is! List ||
            runs.any((run) => run is! Map || run['status'] is! String)) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Nieprawidłowy status Copilot SDK.',
          );
        }
        if (!mounted) return;
        setState(
          () => _states[task.id] = runs.isEmpty
              ? task.status
              : runs.first['status'] as String,
        );
      }
      if (mounted) widget.onChanged();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => WorkspacePanel(
    title: 'Boty zespołu — podgląd pracy',
    trailing: IconButton(
      tooltip: 'Odśwież pracę botów',
      onPressed: _busy ? null : _refresh,
      icon: const Icon(Icons.refresh),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkspaceTeamControl(
          team: widget.team,
          api: widget.api,
          onChanged: widget.onChanged,
          milestoneId: widget.milestoneId,
          sourceMode: widget.sourceMode,
          onCoordinationChanged: (active) {
            if (mounted && active != _coordinated) {
              setState(() => _coordinated = active);
            }
          },
        ),
        const Text(
          'Poniżej etapy uruchamiane ręcznie. Podczas pracy lidera używaj sterowania zespołem powyżej — osobne starty są blokowane. Ręczne etapy nadal wymagają Twojego review.',
        ),
        const SizedBox(height: 18),
        WorkspaceTeamAnalytics(team: widget.team),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        for (final member in widget.team.members)
          Builder(
            builder: (context) {
              final tasks = widget.team.tasks
                  .where((task) => task.botId == member.botId)
                  .toList();
              final stage = member.stages
                  .where(
                    (stage) =>
                        !['APPROVED', 'CANCELLED'].contains(stage.status),
                  )
                  .firstOrNull;
              final task =
                  tasks
                      .where((task) => task.status == 'IN_PROGRESS')
                      .firstOrNull ??
                  tasks.where((task) => task.status == 'TODO').firstOrNull;
              final waiting =
                  task != null && _states[task.id] == 'AWAITING_REVIEW';
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            waiting
                                ? Icons.fact_check_outlined
                                : Icons.smart_toy_outlined,
                            color: waiting
                                ? Theme.of(context).colorScheme.tertiary
                                : Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              member.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          Chip(
                            label: Text(
                              waiting
                                  ? 'Twoja akceptacja'
                                  : task == null
                                  ? 'Gotowy'
                                  : _states[task.id] ?? task.status,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        stage == null
                            ? task?.title ?? 'Brak oczekujących zadań'
                            : 'Aktualny etap: ${stage.title}',
                      ),
                      Text(
                        'Zadania: ${tasks.where((task) => task.status == 'COMPLETED').length}/${tasks.length} ukończone',
                      ),
                      SelectableText(
                        'Repozytorium projektu · Copilot SDK (lider: OpenRouter API)',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (task != null)
                            OutlinedButton.icon(
                              onPressed: () => showWorkspaceAgent(
                                context,
                                api: widget.api,
                                task: task,
                                onChanged: widget.onChanged,
                              ),
                              icon: Icon(Icons.monitor),
                              label: Text(
                                _coordinated
                                    ? 'Wynik SDK / review'
                                    : 'Start / wynik SDK',
                              ),
                            ),
                          if (member.stages.isNotEmpty)
                            TextButton(
                              onPressed: () =>
                                  context.go('/bots/${member.botId}'),
                              child: const Text('Etapy i review'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    ),
  );
}
