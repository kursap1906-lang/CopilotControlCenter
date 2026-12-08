import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'workspace_shell.dart';

class SourceStatisticsCharts extends StatelessWidget {
  const SourceStatisticsCharts({required this.data, super.key});

  final Map<String, dynamic> data;

  List<Map> _rows(String key) => (data[key] as List? ?? const []).cast<Map>();

  Map<String, double?> _sum(
    List<Map> rows,
    String Function(Map) label,
    num? Function(Map) value,
  ) {
    final result = <String, double?>{};
    for (final row in rows) {
      final key = label(row);
      final number = value(row);
      result.putIfAbsent(key, () => null);
      if (number != null) result[key] = (result[key] ?? 0) + number;
    }
    return result;
  }

  num? _tokens(Map row) {
    final values = [row['inputTokens'], row['outputTokens']].whereType<num>();
    return values.isEmpty ? null : values.reduce((a, b) => a + b);
  }

  @override
  Widget build(BuildContext context) {
    final sdk = _rows('sdkUsage');
    final leader = _rows('leaderUsage');
    final metrics = _rows('runMetrics');
    final bots = _rows('bots');
    String botName(Map row) =>
        bots
            .where((bot) => bot['id'] == row['botId'])
            .map((bot) => '${bot['name']}')
            .firstOrNull ??
        '${row['botId'] ?? 'Nieprzypisane'}';
    final duration = <String, double?>{};
    for (final group in metrics.map(botName).toSet()) {
      final rows = metrics.where((row) => botName(row) == group);
      final samples = rows.fold<int>(
        0,
        (total, row) => total + (row['durationSamples'] as int),
      );
      duration[group] = samples == 0
          ? null
          : rows.fold<double>(
                  0,
                  (total, row) =>
                      total +
                      ((row['durationSeconds'] as num?)?.toDouble() ?? 0),
                ) /
                samples;
    }
    final quota = <String, double?>{};
    for (final account in _rows('githubAccounts')) {
      final snapshots =
          ((account['sdkMetadata'] as Map?)?['quota']
              as Map?)?['quotaSnapshots'];
      if (snapshots is Map) {
        for (final entry in snapshots.entries) {
          final value = entry.value;
          if (value is Map) {
            quota['${account['login']} · ${entry.key}'] =
                (value['remainingPercentage'] as num?)?.toDouble();
          }
        }
      }
    }
    final charts = <Widget>[
      _StatisticsTrend(
        title: 'Tokeny Copilot SDK w czasie',
        rows: _rows('sdkDaily'),
        series: const {'inputTokens': 'Wejście', 'outputTokens': 'Wyjście'},
      ),
      _StatisticsTrend(
        title: 'Tokeny lidera OpenRouter w czasie',
        rows: _rows('leaderDaily'),
        series: const {'inputTokens': 'Wejście', 'outputTokens': 'Wyjście'},
      ),
      _StatisticsTrend(
        title: 'Cache Copilot SDK w czasie',
        rows: _rows('sdkDaily'),
        series: const {
          'cacheReadTokens': 'Odczyt',
          'cacheWriteTokens': 'Zapis',
        },
      ),
      _StatisticsTrend(
        title: 'Zapisany koszt OpenRouter w czasie',
        rows: _rows('leaderDaily'),
        series: const {'costMicros': 'USD'},
        usd: true,
      ),
      _StatisticsBars(
        title: 'Tokeny według bota',
        values: _sum([...sdk, ...leader], botName, _tokens),
      ),
      _StatisticsBars(
        title: 'Tokeny według modelu',
        values: _sum(
          [
            ...sdk.map((row) => {...row, 'provider': 'Copilot'}),
            ...leader.map((row) => {...row, 'provider': 'OpenRouter'}),
          ],
          (row) => '${row['provider']} · ${row['model']}',
          _tokens,
        ),
      ),
      _StatisticsBars(
        title: 'Zapisany koszt OpenRouter według bota',
        values: _sum(leader, botName, (row) => row['costMicros'] as num?),
        usd: true,
      ),
      _StatisticsBars(
        title: 'Zapisany koszt OpenRouter według modelu',
        values: _sum(
          leader,
          (row) => '${row['model']}',
          (row) => row['costMicros'] as num?,
        ),
        usd: true,
      ),
      _StatisticsBars(
        title: 'Koszt OpenRouter przypisany do zadań',
        values: _sum(_rows('leaderTaskUsage'), (row) {
          return _rows('tasks')
                  .where((task) => task['id'] == row['taskId'])
                  .map((task) => '${task['title']} (${task['id']})')
                  .firstOrNull ??
              '${row['taskId']}';
        }, (row) => row['costMicros'] as num?),
        usd: true,
      ),
      _StatisticsBars(
        title: 'Tokeny według agenta Copilot',
        values: _sum(
          sdk,
          (row) => '${row['agentId'] ?? 'Sesja główna / agent niepodany'}',
          _tokens,
        ),
      ),
      _StatisticsBars(
        title: 'Statusy zadań — cała roadmapa',
        values: _sum(
          _rows('taskCounts'),
          (row) => '${row['status']}',
          (row) => row['count'] as num,
        ),
      ),
      _StatisticsBars(
        title: 'Statusy uruchomień SDK',
        values: _sum(
          metrics,
          (row) => '${row['status']}',
          (row) => row['count'] as num,
        ),
      ),
      _StatisticsBars(
        title: 'Uruchomienia SDK według dnia UTC',
        values: _sum(
          metrics,
          (row) => '${row['date']}',
          (row) => row['count'] as num,
        ),
      ),
      _StatisticsBars(
        title: 'Średni czas wykonania SDK według bota',
        values: duration,
        suffix: ' s',
      ),
      _StatisticsBars(
        title: 'Błędy wykonania SDK według bota',
        values: _sum(
          metrics,
          botName,
          (row) => row['status'] == 'FAILED' ? row['count'] as num : 0,
        ),
      ),
      _StatisticsBars(
        title: 'Pozostały limit kont GitHub',
        values: quota,
        suffix: '%',
        scale: 100,
      ),
    ];
    final calls = [
      ...sdk,
      ...leader,
    ].fold<int>(0, (sum, row) => sum + (row['calls'] as int));
    final knownInput = [
      ...sdk,
      ...leader,
    ].fold<int>(0, (sum, row) => sum + (row['inputCalls'] as int));
    final knownOutput = [
      ...sdk,
      ...leader,
    ].fold<int>(0, (sum, row) => sum + (row['outputCalls'] as int));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkspacePanel(
          title: 'Podsumowanie i kompletność danych',
          child: Wrap(
            spacing: 24,
            runSpacing: 12,
            children: [
              Text('Zadania ogółem: ${data['totalTasks']}'),
              Text(
                'Uruchomienia SDK w zakresie: ${data['totalRuns'] ?? 'brak danych'}',
              ),
              Text(
                'Wywołania lidera w zakresie: ${data['totalLeaderCalls'] ?? 'brak danych'}',
              ),
              Text('Zdarzenia użycia modeli: $calls'),
              Text('Znane tokeny wejścia: $knownInput/$calls zdarzeń'),
              Text('Znane tokeny wyjścia: $knownOutput/$calls zdarzeń'),
              Text(
                'Zadania uruchamiane ponownie: ${(data['retries'] as Map?)?['tasksRetried'] ?? 'brak danych'}',
              ),
              Text(
                'Dodatkowe uruchomienia: ${(data['retries'] as Map?)?['additionalRuns'] ?? 'brak danych'}',
              ),
              const Text(
                'Sumy obejmują tylko zapisane wartości; braki nie są zerami. '
                'Tokeny razem = wejście + wyjście; cache pokazujemy osobno, bez ponownego doliczania. '
                'Koszt OpenRouter jest zapisaną kwotą/estymacją, nie fakturą. '
                'Koszt per zadanie nie zawiera wywołań bez przypisania do taska. '
                'Ponowienia oznaczają kolejne uruchomienia zadania, nie wewnętrzne retry dostawcy. '
                'Czas wykonania obejmuje tylko uruchomienia z poprawną datą startu i końca. '
                'Okres uruchomień obejmuje ich utworzenie lub telemetrię w zakresie; '
                'wszystkie daty wykresów są w UTC.',
              ),
            ],
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 1000 ? 2 : 1;
            final width = (constraints.maxWidth - 16 * (columns - 1)) / columns;
            return Wrap(
              spacing: 16,
              runSpacing: 16,
              children: [
                for (final chart in charts)
                  SizedBox(width: width, child: chart),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _StatisticsBars extends StatelessWidget {
  const _StatisticsBars({
    required this.title,
    required this.values,
    this.usd = false,
    this.suffix = '',
    this.scale,
  });
  final String title;
  final Map<String, double?> values;
  final bool usd;
  final String suffix;
  final double? scale;

  @override
  Widget build(BuildContext context) {
    final maximum =
        scale ?? values.values.whereType<double>().fold<double>(0, math.max);
    return WorkspacePanel(
      title: title,
      child: values.isEmpty
          ? const Text('Brak zapisanych danych w tym zakresie.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final entry in values.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Tooltip(
                      message:
                          '${entry.key}: ${_format(entry.value, usd: usd)}$suffix',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${entry.key}: ${_format(entry.value, usd: usd)}$suffix',
                          ),
                          const SizedBox(height: 4),
                          if (entry.value == null)
                            const Divider()
                          else
                            LinearProgressIndicator(
                              minHeight: 8,
                              value: maximum == 0 || entry.value == null
                                  ? 0
                                  : (entry.value! / maximum).clamp(0, 1),
                              semanticsLabel: entry.key,
                            ),
                        ],
                      ),
                    ),
                  ),
                Text(
                  scale == null
                      ? 'Skala względem największej znanej wartości.'
                      : 'Skala: 0–$scale$suffix.',
                ),
              ],
            ),
    );
  }
}

String _format(num? value, {bool usd = false}) {
  if (value == null) return 'brak danych';
  if (usd) return '\$${(value / 1000000).toStringAsFixed(6)}';
  return value == value.roundToDouble()
      ? '${value.toInt()}'
      : value.toStringAsFixed(2);
}

const _seriesColors = [Color(0xFF4F7DED), Color(0xFF2E9D72)];

class _StatisticsTrend extends StatelessWidget {
  const _StatisticsTrend({
    required this.title,
    required this.rows,
    required this.series,
    this.usd = false,
  });
  final String title;
  final List<Map> rows;
  final Map<String, String> series;
  final bool usd;

  @override
  Widget build(BuildContext context) {
    final hasValues = rows.any(
      (row) => series.keys.any((key) => row[key] is num),
    );
    final values = rows
        .expand((row) => series.keys.map((key) => row[key]))
        .whereType<num>();
    final maximum = values.fold<double>(
      0,
      (total, value) => math.max(total, value.toDouble()),
    );
    return WorkspacePanel(
      title: title,
      child: !hasValues
          ? const Text('Brak zapisanych danych w tym zakresie.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 16,
                  children: [
                    for (final entry in series.entries.indexed)
                      Text(
                        entry.$2.value,
                        style: TextStyle(color: _seriesColors[entry.$1]),
                      ),
                  ],
                ),
                Text('Maksimum osi Y: ${_format(maximum, usd: usd)}'),
                SizedBox(
                  height: 160,
                  child: CustomPaint(
                    painter: _TrendPainter(rows, series.keys.toList()),
                  ),
                ),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Text('${rows.first['date']}'),
                    Text('${rows.last['date']}'),
                  ],
                ),
                const Text('UTC · brak odczytu to przerwa, nie zero.'),
                ExpansionTile(
                  title: const Text('Dokładne wartości i kompletność'),
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: [
                          const DataColumn(label: Text('Dzień UTC')),
                          for (final label in series.values)
                            DataColumn(label: Text(label)),
                          const DataColumn(label: Text('Zdarzenia')),
                          const DataColumn(
                            label: Text('Znane wejście / wyjście / koszt'),
                          ),
                        ],
                        rows: [
                          for (final row in rows)
                            DataRow(
                              cells: [
                                DataCell(Text('${row['date']}')),
                                for (final key in series.keys)
                                  DataCell(
                                    Text(_format(row[key] as num?, usd: usd)),
                                  ),
                                DataCell(Text('${row['calls']}')),
                                DataCell(
                                  Text(
                                    '${row['inputCalls'] ?? '—'} / ${row['outputCalls'] ?? '—'} / ${row['costCalls'] ?? '—'}',
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter(this.rows, this.keys);
  final List<Map> rows;
  final List<String> keys;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 8.0;
    final width = math.max(0.0, size.width - 2 * inset);
    final height = math.max(0.0, size.height - 2 * inset);
    final maximum = rows
        .expand((row) => keys.map((key) => row[key]))
        .whereType<num>()
        .fold<double>(1, (a, b) => math.max(a, b.toDouble()));
    final first = DateTime.parse('${rows.first['date']}')
        .millisecondsSinceEpoch;
    final last = DateTime.parse('${rows.last['date']}').millisecondsSinceEpoch;
    final axis = Paint()
      ..color = const Color(0xFFACB5C4)
      ..strokeWidth = 1;
    for (var index = 0; index <= 4; index++) {
      final y = inset + height * index / 4;
      canvas.drawLine(Offset(inset, y), Offset(inset + width, y), axis);
    }
    for (final entry in keys.indexed) {
      final paint = Paint()
        ..color = _seriesColors[entry.$1]
        ..strokeWidth = 2;
      Offset? previous;
      int? previousDate;
      for (final row in rows) {
        final value = row[entry.$2];
        final date = DateTime.parse('${row['date']}').millisecondsSinceEpoch;
        if (value is! num) {
          previous = null;
          previousDate = null;
          continue;
        }
        final point = Offset(
          inset +
              (last == first
                  ? width / 2
                  : (date - first) / (last - first) * width),
          inset + height * (1 - value / maximum),
        );
        if (previous != null &&
            previousDate != null &&
            date - previousDate <= 86400000) {
          canvas.drawLine(previous, point, paint);
        }
        canvas.drawCircle(point, 3, paint);
        previous = point;
        previousDate = date;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter oldDelegate) =>
      oldDelegate.rows != rows || oldDelegate.keys != keys;
}
