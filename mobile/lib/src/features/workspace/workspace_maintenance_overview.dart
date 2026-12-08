import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'workspace_dashboard.dart';
import 'workspace_shell.dart';

const maintenanceStatuses = {
  'OPEN': 'Nowe',
  'QUEUED': 'W kolejce',
  'VERIFYING': 'W realizacji',
  'AWAITING_RELEASE': 'Do publikacji',
  'RESOLVED': 'Rozwiązane',
};

class WorkspaceMaintenanceOverview extends StatelessWidget {
  const WorkspaceMaintenanceOverview({
    required this.control,
    required this.incidents,
    super.key,
  });

  final Map<String, dynamic> control;
  final List<Map<String, dynamic>> incidents;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final open = incidents.where((item) => item['status'] != 'RESOLVED').length;
    final critical = incidents
        .where(
          (item) =>
              item['severity'] == 'CRITICAL' && item['status'] != 'RESOLVED',
        )
        .length;
    final ready = incidents
        .where((item) => item['status'] == 'AWAITING_RELEASE')
        .length;
    final occurrences = incidents.fold<int>(
      0,
      (total, item) => total + (item['occurrences'] as int),
    );
    final severity = [
      for (final (key, label, color) in [
        ('CRITICAL', 'Krytyczne', const Color(0xffe5484d)),
        ('HIGH', 'Wysokie', const Color(0xffed8936)),
        ('MEDIUM', 'Średnie', const Color(0xffffb224)),
        ('LOW', 'Niskie', const Color(0xff60a5fa)),
      ])
        (
          label,
          incidents.where((item) => item['severity'] == key).length,
          color,
        ),
    ];
    final otherSeverity = incidents
        .where(
          (item) =>
              !['CRITICAL', 'HIGH', 'MEDIUM', 'LOW'].contains(item['severity']),
        )
        .length;
    if (otherSeverity > 0) {
      severity.add(('Inne', otherSeverity, scheme.outline));
    }
    final statuses = [
      for (final entry in maintenanceStatuses.entries)
        (
          entry.value,
          incidents.where((item) => item['status'] == entry.key).length,
          switch (entry.key) {
            'RESOLVED' => const Color(0xff36b37e),
            'AWAITING_RELEASE' => const Color(0xffa78bfa),
            _ => scheme.primary,
          },
        ),
    ];
    final otherStatuses = incidents
        .where((item) => !maintenanceStatuses.containsKey(item['status']))
        .length;
    if (otherStatuses > 0) {
      statuses.add(('Inne', otherStatuses, scheme.outline));
    }
    final kinds = [
      for (final (key, label, color) in [
        ('ERROR', 'Błędy', const Color(0xffe5484d)),
        ('WARNING', 'Ostrzeżenia', const Color(0xffffb224)),
        ('ANOMALY', 'Anomalie', const Color(0xff60a5fa)),
        ('FEATURE', 'Nowe funkcje', const Color(0xffa78bfa)),
      ])
        (label, incidents.where((item) => item['kind'] == key).length, color),
    ];
    final otherKinds = incidents
        .where(
          (item) => ![
            'ERROR',
            'WARNING',
            'ANOMALY',
            'FEATURE',
          ].contains(item['kind']),
        )
        .length;
    if (otherKinds > 0) {
      kinds.add(('Inne', otherKinds, scheme.outline));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [scheme.primaryContainer, scheme.tertiaryContainer],
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.monitor_heart_outlined,
                size: 32,
                color: scheme.onPrimaryContainer,
              ),
              const SizedBox(height: 10),
              Text(
                'Centrum utrzymania',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: scheme.onPrimaryContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Chip(
                    avatar: Icon(
                      control['enabled'] == true
                          ? Icons.play_circle_outline
                          : Icons.pause_circle_outline,
                      size: 18,
                    ),
                    label: Text(
                      control['enabled'] == true
                          ? 'Automatyzacja aktywna'
                          : 'Automatyzacja wyłączona',
                    ),
                  ),
                  Chip(
                    avatar: Icon(
                      control['tokenConfigured'] == true
                          ? Icons.link
                          : Icons.link_off,
                      size: 18,
                    ),
                    label: Text(
                      control['tokenConfigured'] == true
                          ? 'Token raportowania skonfigurowany'
                          : 'Raportowanie nieskonfigurowane',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Lider analizuje zgłoszenia, boty realizują poprawki. Publikacja pozostaje pod Twoją kontrolą.',
                style: TextStyle(color: scheme.onPrimaryContainer),
              ),
              if (control['nextReviewAt'] is String) ...[
                const SizedBox(height: 8),
                Text(
                  'Następny przegląd: ${control['nextReviewAt']}',
                  style: TextStyle(color: scheme.onPrimaryContainer),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 1000
                ? 4
                : constraints.maxWidth >= 500
                ? 2
                : 1;
            final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final (title, value, icon, color) in [
                  (
                    'Otwarte zgłoszenia',
                    open,
                    Icons.inbox_outlined,
                    scheme.primary,
                  ),
                  (
                    'Krytyczne nierozwiązane',
                    critical,
                    Icons.error_outline,
                    scheme.error,
                  ),
                  (
                    'Czeka na publikację',
                    ready,
                    Icons.rocket_launch_outlined,
                    scheme.tertiary,
                  ),
                  (
                    'Zarejestrowane wystąpienia',
                    occurrences,
                    Icons.repeat,
                    const Color(0xff36b37e),
                  ),
                ])
                  SizedBox(
                    width: width,
                    child: WorkspaceMetricCard(
                      title: title,
                      value: '$value',
                      icon: icon,
                      color: color,
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        Text(
          'Zakres statystyk: ${incidents.length} pobranych zgłoszeń (maks. 100, według priorytetu). '
          'Wykresy liczą zgłoszenia, nie wystąpienia; nie przedstawiają pełnej historii ani dostępności aplikacji.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        if (incidents.isEmpty)
          const WorkspacePanel(
            title: 'Statystyki zgłoszeń',
            child: Text(
              'Brak danych do wykresów. Pojawią się po otrzymaniu pierwszego zgłoszenia.',
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth >= 1000
                  ? (constraints.maxWidth - 24) / 3
                  : constraints.maxWidth;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  SizedBox(
                    width: width,
                    child: WorkspacePanel(
                      title: 'Waga zgłoszeń',
                      child: Column(
                        children: [
                          SizedBox.square(
                            dimension: 130,
                            child: CustomPaint(
                              painter: _MaintenanceDonut(severity),
                              child: Center(
                                child: Text(
                                  '${incidents.length}',
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineMedium,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          _MaintenanceBars(values: severity),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: WorkspacePanel(
                      title: 'Postęp obsługi',
                      child: _MaintenanceBars(values: statuses),
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: WorkspacePanel(
                      title: 'Rodzaje zgłoszeń',
                      child: _MaintenanceBars(values: kinds),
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

class _MaintenanceBars extends StatelessWidget {
  const _MaintenanceBars({required this.values});
  final List<(String, int, Color)> values;

  @override
  Widget build(BuildContext context) {
    final total = values.fold<int>(0, (sum, item) => sum + item.$2);
    return Column(
      children: [
        for (final (label, value, color) in values)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: Text(label)),
                    Text(
                      '$value',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: total == 0 ? 0 : value / total,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(8),
                  color: color,
                  semanticsLabel: '$label · $value z $total zgłoszeń',
                  backgroundColor: color.withValues(alpha: .12),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _MaintenanceDonut extends CustomPainter {
  const _MaintenanceDonut(this.values);
  final List<(String, int, Color)> values;

  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold<int>(0, (sum, item) => sum + item.$2);
    if (total == 0) return;
    var angle = -math.pi / 2;
    final rect = Offset.zero & size;
    for (final (_, count, color) in values) {
      final sweep = count / total * math.pi * 2;
      canvas.drawArc(
        rect.deflate(10),
        angle,
        sweep,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 12,
      );
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _MaintenanceDonut oldDelegate) =>
      oldDelegate.values != values;
}
