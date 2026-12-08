import 'package:flutter/material.dart';

class WorkspaceBotQuality extends StatelessWidget {
  const WorkspaceBotQuality({required this.metrics, super.key});

  final Map<String, dynamic>? metrics;

  Color _competencyColor(int score) {
    final bounded = score.clamp(0, 100) / 100;
    return bounded <= .5
        ? Color.lerp(
            const Color(0xffe5484d),
            const Color(0xffffb224),
            bounded * 2,
          )!
        : Color.lerp(
            const Color(0xffffb224),
            const Color(0xffffd166),
            (bounded - .5) * 2,
          )!;
  }

  @override
  Widget build(BuildContext context) {
    int number(String key) =>
        metrics?[key] is num ? (metrics![key] as num).round() : 0;
    final coverage = number('knowledgeCoverage');
    final usage = number('practiceCount');
    final positive = number('positiveFeedbackCount');
    final negative = number('negativeFeedbackCount');
    final ratings = number('ratingCount');
    final effectiveness = metrics?['effectiveness'] is num
        ? (metrics!['effectiveness'] as num).round()
        : null;
    final index = metrics?['competencyIndex'] is num
        ? (metrics!['competencyIndex'] as num).round()
        : null;
    final level = switch (metrics?['practiceLevel']) {
      'EXPERIENCED' => 'Doświadczony',
      'LEARNING' => 'W trakcie',
      _ => 'Nowy',
    };
    final practiceColor = switch (metrics?['practiceLevel']) {
      'EXPERIENCED' => const Color(0xff36b37e),
      'LEARNING' => const Color(0xffffb224),
      _ => const Color(0xffe5484d),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          metrics?['knowledgeTested'] == true
              ? 'Ocena testu wiedzy · $coverage/100 · krytyczny test API'
              : 'Ocena testu wiedzy · brak wyniku',
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: coverage.clamp(0, 100) / 100,
            minHeight: 6,
            backgroundColor: const Color(0xff293a64),
            color: const Color(0xff60a5fa),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            Text(
              'Praktyka · $usage wykonań · $level',
              style: TextStyle(color: practiceColor, fontSize: 12),
            ),
            Text(
              'Skuteczność · ${effectiveness == null ? 'brak ocen' : '$effectiveness/100'} · 👍 $positive / 👎 $negative',
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          index == null
              ? 'Indeks kompetencji · brak ocen zadań'
              : 'Indeks kompetencji · $index/100 · $ratings ocen',
          style: TextStyle(
            color: index == null ? null : _competencyColor(index),
            fontWeight: FontWeight.w700,
            fontSize: 12,
          ),
        ),
        if (metrics?['testDue'] == true)
          Text(switch (metrics?['testDueReason']) {
            'USAGE' => 'Sprawdzenie wymagane · 20 nowych wykonań',
            'FEEDBACK' => 'Sprawdzenie wymagane · seria negatywnych ocen',
            _ => 'Sprawdzenie bazowe wymagane',
          }, style: const TextStyle(color: Color(0xffffb224), fontSize: 11)),
      ],
    );
  }
}
