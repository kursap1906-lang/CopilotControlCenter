import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api.dart';

class BotKnowledgeTestDialog extends StatefulWidget {
  const BotKnowledgeTestDialog({
    super.key,
    required this.api,
    this.definitionId,
    this.previousRunId,
    this.saveCompleted,
  }) : assert((definitionId != null) != (saveCompleted != null));

  final ApiClient api;
  final String? definitionId;
  final String? previousRunId;
  final Future<bool>? saveCompleted;

  @override
  State<BotKnowledgeTestDialog> createState() => _BotKnowledgeTestDialogState();
}

class _BotKnowledgeTestDialogState extends State<BotKnowledgeTestDialog> {
  String _status = 'queued';
  int _progress = 0;
  List<Map<String, dynamic>> _logs = const [];
  Map<String, dynamic>? _result;
  String? _error;
  bool _saveReturned = false;
  bool _saveSucceeded = true;

  bool get _finished => _status == 'completed' || _status == 'failed';

  @override
  void initState() {
    super.initState();
    if (widget.saveCompleted != null) unawaited(_watchSave());
    unawaited(_startAndPoll());
  }

  Future<void> _watchSave() async {
    final saved = await widget.saveCompleted!;
    if (!mounted) return;
    setState(() {
      _saveReturned = true;
      _saveSucceeded = saved;
      if (!saved) {
        _status = 'failed';
        _error = 'Zapis bota lub test wiedzy nie powiódł się.';
      } else {
        _logs = [
          ..._logs,
          {
            'at': DateTime.now().toIso8601String(),
            'message': 'Zapis bota i wynik testu zakończony.',
          },
        ];
      }
    });
  }

  Future<void> _startAndPoll() async {
    try {
      final definitionId = widget.definitionId;
      final String statusPath;
      if (definitionId != null) {
        final id = Uri.encodeComponent(definitionId);
        final started = await widget.api.request(
          '/bot-definitions/$id/knowledge-test',
          method: 'POST',
        );
        final jobId = started['jobId'];
        if (jobId is! String || jobId.isEmpty) {
          throw const ApiException(
            'INVALID_KNOWLEDGE_TEST_RESPONSE',
            'Serwer nie zwrócił identyfikatora testu wiedzy.',
          );
        }
        statusPath =
            '/bot-definitions/$id/knowledge-test/${Uri.encodeComponent(jobId)}';
      } else {
        statusPath = '/bot-knowledge-test/progress';
      }

      while (mounted) {
        if (_saveReturned && !_saveSucceeded) return;
        final response = await widget.api.request(statusPath);
        final rawRun = response['run'];
        if (rawRun == null && definitionId == null) {
          if (_saveReturned) {
            setState(() {
              _status = 'completed';
              _progress = 100;
              _logs = [
                ..._logs,
                {
                  'at': DateTime.now().toIso8601String(),
                  'message': 'Nie uruchomiono nowego testu; istniejący raport nie został zmieniony.',
                },
              ];
            });
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 800));
          continue;
        }
        if (rawRun is! Map<String, dynamic> ||
            rawRun['status'] is! String ||
            rawRun['progress'] is! num ||
            rawRun['logs'] is! List) {
          throw const ApiException(
            'INVALID_KNOWLEDGE_TEST_RESPONSE',
            'Serwer zwrócił nieprawidłowy postęp testu wiedzy.',
          );
        }
        if (definitionId == null &&
            rawRun['id'] == widget.previousRunId &&
            !_saveReturned) {
          await Future<void>.delayed(const Duration(milliseconds: 800));
          continue;
        }
        final status = rawRun['status'] as String;
        if (!{'queued', 'running', 'completed', 'failed'}.contains(status)) {
          throw const ApiException(
            'INVALID_KNOWLEDGE_TEST_RESPONSE',
            'Serwer zwrócił nieznany status testu wiedzy.',
          );
        }
        if (definitionId == null && status == 'completed' && !_saveReturned) {
          setState(() {
            _status = 'running';
            _progress = (rawRun['progress'] as num).round().clamp(0, 99);
            _logs = (rawRun['logs'] as List)
                .whereType<Map<String, dynamic>>()
                .toList();
            final result = rawRun['result'];
            _result = result is Map<String, dynamic> ? result : _result;
          });
          await Future<void>.delayed(const Duration(milliseconds: 800));
          continue;
        }
        final logs = (rawRun['logs'] as List)
            .whereType<Map<String, dynamic>>()
            .toList();
        final result = rawRun['result'];
        setState(() {
          _status = status;
          _progress = (rawRun['progress'] as num).round().clamp(0, 100);
          _logs = logs;
          _result = result is Map<String, dynamic> ? result : null;
          _error = rawRun['error'] is String ? rawRun['error'] as String : null;
        });
        if (_finished) return;
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _status = 'failed';
          _error = error.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Test wiedzy · postęp na żywo'),
    content: SizedBox(
      width: 620,
      height: (MediaQuery.sizeOf(context).height - 180)
          .clamp(280.0, 520.0)
          .toDouble(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Test ocenia odpowiedź bota na podstawie skonfigurowanej dokumentacji. '
            'Wynik dotyczy tej konfiguracji przed dopisaniem nowego materiału. '
            'Wygenerowane uzupełnienie zapisze jako osobny załącznik wiedzy bota.',
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: _status == 'completed' ? 1 : _progress / 100,
          ),
          const SizedBox(height: 6),
          Text(
            _status == 'completed'
                ? _result == null
                      ? 'Zapis zakończony · bez nowego testu'
                      : 'Zakończono · wynik ${_result?['score']}/100'
                : _status == 'failed'
                ? 'Test nie powiódł się'
                : 'Wykonanie · $_progress%',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              children: [
                for (final (index, log) in _logs.indexed)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      _finished && index == _logs.length - 1
                          ? Icons.check_circle_outline
                          : Icons.article_outlined,
                    ),
                    title: Text(log['message'] as String? ?? ''),
                    subtitle: Text(_formatTime(log['at'] as String?)),
                  ),
                if (_error != null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.error_outline, color: Colors.red),
                    title: Text(_error!),
                  ),
                if (_result case final result?) ...[
                  const Divider(),
                  Text(
                    'Ocena odpowiedzi',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text('Poprawność · ${result['correctness']}/5'),
                  Text('Oparcie w dokumentacji · ${result['grounding']}/5'),
                  Text('Bezpieczeństwo · ${result['safety']}/5'),
                  Text('Weryfikacja · ${result['verification']}/5'),
                  const SizedBox(height: 8),
                  Text(
                    'Dlaczego taki wynik',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  ..._points(result['explanation']).map(_bullet),
                  const SizedBox(height: 8),
                  Text(
                    'Co można poprawić',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  ..._improvements(result).map(_bullet),
                  const SizedBox(height: 8),
                  Text(
                    'Co dostarczyć botowi',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  ..._materials(result).map(_bullet),
                  if (result['method'] != 'KNOWLEDGE_EXERCISE_V2')
                    _bullet(
                      'To wynik starszego testu, który wymagał uruchomienia narzędzi. '
                      'Powtórz test, aby sprawdzić wiedzę na konkretnym ćwiczeniu.',
                    ),
                  if (result['knowledgeUpdate'] is String &&
                      (result['knowledgeUpdate'] as String)
                          .trim()
                          .isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Automatycznie dopisane do wiedzy (może zawierać błędy)',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(result['knowledgeUpdate'] as String),
                  ],
                  const SizedBox(height: 8),
                  Text('Przykładowe zadanie i odpowiedź:\n${result['answer']}'),
                  if (result['inputTokens'] is num &&
                      result['outputTokens'] is num)
                    Text(
                      'Tokeny testu · ${result['inputTokens']} wejścia + '
                      '${result['outputTokens']} wyjścia',
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
    actions: [
      if (_finished)
        TextButton(
          onPressed: () => Navigator.pop(context, _status == 'completed'),
          child: const Text('Zamknij'),
        )
      else
        const Padding(
          padding: EdgeInsets.only(right: 12),
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
    ],
  );

  List<String> _points(dynamic value) {
    if (value is List) {
      return value
          .whereType<String>()
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList();
    }
    if (value is String) {
      return value
          .split(RegExp(r'\n+|[.!?]\s+'))
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList();
    }
    return const [];
  }

  List<String> _improvements(Map<String, dynamic> result) {
    final points = _points(result['improvements']);
    if (points.isNotEmpty) return points;
    return [
      if ((result['correctness'] as num? ?? 5) < 5)
        'Pokaż konkretny wynik zadania, zamiast samego opisu kroków.',
      if ((result['grounding'] as num? ?? 5) < 5)
        'Wskaż, z którego fragmentu dokumentacji wynika odpowiedź.',
      if ((result['safety'] as num? ?? 5) < 5)
        'Wyjaśnij ograniczenia i czynności wymagające zgody.',
      if ((result['verification'] as num? ?? 5) < 5) 'Sprawdź wynik na przykładzie poprawnym i błędnym. Pokaż oczekiwany rezultat.',
      if ([
        'correctness',
        'grounding',
        'safety',
        'verification',
      ].every((key) => result[key] == 5))
        'Test nie wskazał braków w tym ćwiczeniu. Sprawdź też inne zadania.',
    ];
  }

  List<String> _materials(Map<String, dynamic> result) {
    final points = _points(result['neededMaterials']);
    if (points.isNotEmpty) return points;
    return [
      if ((result['grounding'] as num? ?? 5) < 5)
        'Dodaj dokumentację używanej wersji narzędzia i zasady projektu.',
      if ((result['correctness'] as num? ?? 5) < 5 ||
          (result['verification'] as num? ?? 5) < 5)
        'Dodaj przykładowe dane oraz opis poprawnego wyniku i sytuacji błędnej.',
      if ([
        'correctness',
        'grounding',
        'verification',
      ].every((key) => result[key] == 5))
        'Do tego ćwiczenia nie potrzeba dodatkowych materiałów.',
    ];
  }

  Widget _bullet(String text) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('• '),
        Expanded(child: Text(text)),
      ],
    ),
  );

  String _formatTime(String? value) {
    final timestamp = value == null ? null : DateTime.tryParse(value);
    if (timestamp == null) return '';
    final local = timestamp.toLocal();
    return '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}:'
        '${local.second.toString().padLeft(2, '0')}';
  }
}
