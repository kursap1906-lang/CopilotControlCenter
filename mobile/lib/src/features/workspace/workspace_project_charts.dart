import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'workspace_data.dart';
import 'workspace_shell.dart';

class WorkspaceProjectAnalytics extends StatelessWidget {
  const WorkspaceProjectAnalytics({
    required this.tasks,
    required this.teamCount,
    super.key,
  });

  final List<WorkspaceTask> tasks;
  final int teamCount;

  @override
  Widget build(BuildContext context) {
    final completed = tasks.where((task) => task.status == 'COMPLETED').length;
    final inProgress = tasks
        .where((task) => task.status == 'IN_PROGRESS')
        .length;
    final blocked = tasks.where((task) => task.status == 'BLOCKED').length;
    final progress = tasks.isEmpty ? 0.0 : completed / tasks.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tasks.isEmpty)
          const WorkspacePanel(
            title: 'Postęp projektu',
            child: Text(
              'Brak zadań do podsumowania. Wskaźniki i wykresy uzupełnią się '
              'po dodaniu zadań do roadmapy.',
            ),
          ),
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
                _ProjectMetric(
                  width: width,
                  label: 'Zadania',
                  value: '${tasks.length}',
                  icon: Icons.task_alt_rounded,
                ),
                _ProjectMetric(
                  width: width,
                  label: 'Ukończone',
                  value: '$completed',
                  icon: Icons.check_circle_outline_rounded,
                  color: const Color(0xFF2E9D72),
                ),
                _ProjectMetric(
                  width: width,
                  label: 'W trakcie',
                  value: '$inProgress',
                  icon: Icons.timelapse_rounded,
                  color: const Color(0xFF4F7DED),
                ),
                _ProjectMetric(
                  width: width,
                  label: 'Zespoły',
                  value: '$teamCount',
                  icon: Icons.groups_2_outlined,
                  color: const Color(0xFF9270D9),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        WorkspacePanel(
          title: 'Realizacja projektu',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: LinearProgressIndicator(
                        minHeight: 9,
                        value: progress,
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                        color: const Color(0xFF2E9D72),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '${(progress * 100).round()}%',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 680;
                  final statusChart = _StatusChart(
                    tasks: tasks,
                    blockedCount: blocked,
                  );
                  final priorityChart = _PriorityChart(tasks: tasks);
                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: statusChart),
                        const SizedBox(width: 20),
                        Expanded(child: priorityChart),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      statusChart,
                      const SizedBox(height: 20),
                      priorityChart,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class WorkspaceProjectsAnalytics extends StatelessWidget {
  const WorkspaceProjectsAnalytics({
    required this.projects,
    required this.onProjectTap,
    super.key,
  });

  final List<WorkspaceProject> projects;
  final ValueChanged<String> onProjectTap;

  @override
  Widget build(BuildContext context) {
    final tasks = projects.expand((project) => project.tasks).toList();
    final blocked = tasks.where((task) => task.status == 'BLOCKED').length;
    final sortedProjects = [...projects]
      ..sort((left, right) {
        final leftProgress = left.tasks.isEmpty
            ? 0.0
            : left.tasks.where((task) => task.status == 'COMPLETED').length /
                  left.tasks.length;
        final rightProgress = right.tasks.isEmpty
            ? 0.0
            : right.tasks.where((task) => task.status == 'COMPLETED').length /
                  right.tasks.length;
        final progressOrder = leftProgress.compareTo(rightProgress);
        if (progressOrder != 0) return progressOrder;
        return right.tasks.length.compareTo(left.tasks.length);
      });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkspacePanel(
          title: 'Wykresy portfolio',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Zbiorczy obraz zadań we wszystkich projektach',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (tasks.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    'Wykresy pojawią się, gdy zespoły dodadzą zadania do projektów.',
                  ),
                )
              else ...[
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final status = _StatusChart(
                      tasks: tasks,
                      blockedCount: blocked,
                    );
                    final priority = _PriorityChart(tasks: tasks);
                    if (constraints.maxWidth >= 680) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: status),
                          const SizedBox(width: 20),
                          Expanded(child: priority),
                        ],
                      );
                    }
                    return Column(
                      children: [status, const SizedBox(height: 20), priority],
                    );
                  },
                ),
              ],
            ],
          ),
        ),
        if (sortedProjects.isNotEmpty) ...[
          const SizedBox(height: 12),
          WorkspacePanel(
            title: 'Postęp projektów',
            child: Column(
              children: [
                for (final project in sortedProjects)
                  _PortfolioProjectProgress(
                    project: project,
                    onTap: () => onProjectTap(project.id),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _PortfolioProjectProgress extends StatelessWidget {
  const _PortfolioProjectProgress({required this.project, required this.onTap});

  final WorkspaceProject project;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final completed = project.tasks
        .where((task) => task.status == 'COMPLETED')
        .length;
    final progress = project.tasks.isEmpty
        ? 0.0
        : completed / project.tasks.length;
    final active = project.tasks
        .where((task) => task.status == 'IN_PROGRESS')
        .length;
    final blocked = project.tasks
        .where((task) => task.status == 'BLOCKED')
        .length;

    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      title: Text(project.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: LinearProgressIndicator(
                minHeight: 8,
                value: progress,
                backgroundColor: Theme.of(context)
                    .colorScheme
                    .surfaceContainerHighest,
                color: const Color(0xFF2E9D72),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              project.tasks.isEmpty
                  ? 'Brak zadań'
                  : '$completed/${project.tasks.length} ukończonych'
                        '${active > 0 ? ' · $active w trakcie' : ''}'
                        '${blocked > 0 ? ' · $blocked zablokowanych' : ''}',
            ),
          ],
        ),
      ),
      trailing: Text(
        '${(progress * 100).round()}%',
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _ProjectMetric extends StatelessWidget {
  const _ProjectMetric({
    required this.width,
    required this.label,
    required this.value,
    required this.icon,
    this.color,
  });

  final double width;
  final String label;
  final String value;
  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = color ?? scheme.primary;
    return SizedBox(
      width: width,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 20, color: accent),
              ),
              const SizedBox(width: 10),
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
}

class _StatusChart extends StatelessWidget {
  const _StatusChart({required this.tasks, required this.blockedCount});

  final List<WorkspaceTask> tasks;
  final int blockedCount;

  @override
  Widget build(BuildContext context) {
    final complete = tasks.where((task) => task.status == 'COMPLETED').length;
    final progress = tasks.where((task) => task.status == 'IN_PROGRESS').length;
    final todo = tasks.where((task) => task.status == 'TODO').length;
    final colors = [
      const Color(0xFF2E9D72),
      const Color(0xFF4F7DED),
      const Color(0xFF9AA7B7),
      const Color(0xFFE07A58),
    ];
    final values = [complete, progress, todo, blockedCount];
    final labels = ['Ukończone', 'W trakcie', 'Do zrobienia', 'Zablokowane'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Zadania według statusu',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            SizedBox(
              width: 128,
              height: 128,
              child: CustomPaint(
                painter: _DonutPainter(values: values, colors: colors),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${tasks.length}',
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'zadań',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                children: [
                  for (var index = 0; index < labels.length; index++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: colors[index],
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              labels[index],
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          Text(
                            '${values[index]}',
                            style: Theme.of(context).textTheme.labelLarge,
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
    );
  }
}

class _PriorityChart extends StatelessWidget {
  const _PriorityChart({required this.tasks});

  final List<WorkspaceTask> tasks;

  @override
  Widget build(BuildContext context) {
    const priorities = ['LOW', 'NORMAL', 'HIGH', 'URGENT'];
    const labels = ['Niska', 'Zwykła', 'Wysoka', 'Pilna'];
    final values = [
      for (final priority in priorities)
        tasks.where((task) => task.priority == priority).length,
    ];
    final color = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Zadania według priorytetu',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 132,
          width: double.infinity,
          child: CustomPaint(
            painter: _LineChartPainter(
              values: values,
              color: color,
              gridColor: Theme.of(context).dividerColor.withValues(alpha: 0.45),
            ),
          ),
        ),
        const SizedBox(height: 7),
        Row(
          children: [
            for (var index = 0; index < labels.length; index++)
              Expanded(
                child: Column(
                  children: [
                    Text(
                      '${values[index]}',
                      style: Theme.of(context).textTheme.labelLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      labels[index],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({required this.values, required this.colors});

  final List<int> values;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final strokeWidth = (math.min(size.width, size.height) * 0.17).toDouble();
    final bounds = Offset.zero & size;
    final rect = bounds.deflate(strokeWidth / 2);
    final total = values.fold<int>(0, (sum, value) => sum + value);
    final background = Paint()
      ..color = colors.last.withValues(alpha: 0.12)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawArc(rect, 0, math.pi * 2, false, background);
    if (total == 0) return;
    var start = -math.pi / 2;
    for (var index = 0; index < values.length; index++) {
      final sweep = math.pi * 2 * values[index] / total;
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
            ..strokeWidth = strokeWidth,
        );
      }
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter oldDelegate) =>
      oldDelegate.values != values || oldDelegate.colors != colors;
}

class _LineChartPainter extends CustomPainter {
  const _LineChartPainter({
    required this.values,
    required this.color,
    required this.gridColor,
  });

  final List<int> values;
  final Color color;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 10.0;
    final chart = Rect.fromLTWH(
      inset,
      inset,
      math.max(0.0, size.width - inset * 2).toDouble(),
      math.max(0.0, size.height - inset * 2).toDouble(),
    );
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var row = 0; row < 3; row++) {
      final y = chart.top + chart.height * row / 2;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), grid);
    }
    if (values.isEmpty || chart.width <= 0 || chart.height <= 0) return;
    final largestValue = values.reduce(
      (left, right) => left > right ? left : right,
    );
    final maximum = largestValue == 0 ? 1.0 : largestValue.toDouble();
    final points = [
      for (var index = 0; index < values.length; index++)
        Offset(
          chart.left + chart.width * index / (values.length - 1),
          chart.bottom - chart.height * values[index] / maximum,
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
  bool shouldRepaint(_LineChartPainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.color != color ||
      oldDelegate.gridColor != gridColor;
}
