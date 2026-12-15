import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api.dart';
import 'workspace_data.dart';

Future<void> showWorkspaceAgent(
  BuildContext context, {
  required ApiClient api,
  required WorkspaceTask task,
  required VoidCallback onChanged,
}) => showDialog<void>(
  context: context,
  builder: (_) => _AgentDialog(api: api, task: task, onChanged: onChanged),
);

class _AgentDialog extends StatefulWidget {
  const _AgentDialog({
    required this.api,
    required this.task,
    required this.onChanged,
  });
  final ApiClient api;
  final WorkspaceTask task;
  final VoidCallback onChanged;

  @override
  State<_AgentDialog> createState() => _AgentDialogState();
}

class _AgentDialogState extends State<_AgentDialog> {
  Map<String, dynamic>? _run;
  List<Map<String, dynamic>> _runs = [];
  String? _error;
  bool _busy = false;
  bool _acceptUnverifiedTests = false;
  Timer? _timer;
  final _reason = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!_busy && ['QUEUED', 'RUNNING'].contains(_run?['status'])) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _reason.dispose();
    super.dispose();
  }

  Map<String, dynamic> _readRun(Map<String, dynamic> response) {
    final run = response['run'];
    if (run is! Map<String, dynamic> ||
        run['id'] is! String ||
        run['status'] is! String) {
      throw const ApiException(
        'INVALID_WORKSPACE_RESPONSE',
        'Nieprawidłowy wynik wykonawcy SDK.',
      );
    }
    return run;
  }

  Future<void> _load({String? id}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/runs?taskId=${Uri.encodeComponent(widget.task.id)}',
      );
      final values = response['runs'];
      if (values is! List) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Brak historii uruchomień SDK.',
        );
      }
      final runs = values.map((value) => _readRun({'run': value})).toList();
      final selected =
          id ??
          _run?['id'] as String? ??
          (runs.isEmpty ? null : runs.first['id'] as String);
      final run = selected == null
          ? null
          : _readRun(await widget.api.request('/workspace/runs/$selected'));
      if (!mounted) return;
      setState(() {
        _runs = runs;
        _run = run;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _mutate(String action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final path = action == 'start'
          ? '/workspace/tasks/${widget.task.id}/runs'
          : '/workspace/runs/${_run!['id']}/$action';
      final response = await widget.api.request(
        path,
        method: 'POST',
        data: switch (action) {
          'approve' => {'acceptFailingTests': _acceptUnverifiedTests},
          'reject' => {'reason': _reason.text.trim()},
          _ => <String, dynamic>{},
        },
      );
      final run = _readRun(response);
      if (!mounted) return;
      setState(() {
        _run = run;
        _acceptUnverifiedTests = false;
      });
      widget.onChanged();
      await _load(id: run['id'] as String);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPull() async {
    final uri = Uri.tryParse(_run?['pullRequestUrl'] as String? ?? '');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'github.com' ||
        uri.userInfo.isNotEmpty ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (mounted) {
        setState(() => _error = 'Nie udało się otworzyć PR na GitHub.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final run = _run;
    final status = run?['status'];
    final active = ['QUEUED', 'RUNNING'].contains(status);
    return AlertDialog(
      title: const Text('Copilot SDK — wykonanie i wynik'),
      content: SizedBox(
        width: 900,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.task.title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              const Text(
                'Bot pracuje przez Copilot SDK z centralnym kluczem OpenRouter (BYOK) na repozytorium projektu w izolowanym środowisku. Konto GitHub służy wyłącznie do dostępu do repozytorium; subskrypcja Copilot nie jest wymagana. Po zatwierdzeniu wyniku zmiany są automatycznie publikowane na osobnej gałęzi. PR i scalenie do main nie są automatyczne.',
              ),
              if (_runs.isNotEmpty)
                DropdownButtonFormField<String>(
                  key: ValueKey(run?['id']),
                  initialValue: run?['id'] as String?,
                  decoration: const InputDecoration(labelText: 'Historia SDK'),
                  items: [
                    for (final item in _runs)
                      DropdownMenuItem(
                        value: item['id'] as String,
                        child: Text('${item['id']} · ${item['status']}'),
                      ),
                  ],
                  onChanged: _busy ? null : (id) => _load(id: id),
                ),
              if (run != null) ...[
                const SizedBox(height: 12),
                SelectableText(
                  'Status: $status\nRepozytorium: ${run['repository']}\n${run['summary'] ?? ''}',
                ),
                Text(
                  'Testy: ${run['testsPassed'] == true
                      ? 'zaliczone'
                      : run['testsPassed'] == false
                      ? 'niezaliczone'
                      : 'niepotwierdzone'}',
                ),
                if (run['testOutput'] != null)
                  SelectableText(run['testOutput'] as String),
                if (run['errorMessage'] != null)
                  Text(
                    '${run['errorCode']}: ${run['errorMessage']}',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                for (final file
                    in (run['files'] as List? ?? []).whereType<Map>())
                  ExpansionTile(
                    title: Text(
                      '${file['path']} · ${file['status']} · ${file['size']} B',
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: SelectableText(
                          file['preview'] as String? ??
                              'Plik binarny lub usunięty.',
                        ),
                      ),
                    ],
                  ),
                ExpansionTile(
                  title: const Text('Postęp wykonania'),
                  children: [
                    for (final event
                        in (run['events'] as List? ?? []).whereType<Map>())
                      ListTile(
                        title: Text(event['text'] as String),
                        subtitle: Text('${event['createdAt']}'),
                      ),
                  ],
                ),
                if (status == 'AWAITING_REVIEW') ...[
                  if (run['testsPassed'] != true)
                    CheckboxListTile(
                      value: _acceptUnverifiedTests,
                      title: const Text(
                        'Świadomie akceptuję wynik bez zaliczonych testów.',
                      ),
                      onChanged: _busy
                          ? null
                          : (value) => setState(
                              () => _acceptUnverifiedTests = value == true,
                            ),
                    ),
                  TextField(
                    controller: _reason,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Powód odrzucenia (min. 3 znaki)',
                    ),
                  ),
                ],
                if (status == 'PR_OPENED')
                  const Text(
                    'PR utworzony. To nie jest potwierdzenie scalenia do main ani zatwierdzenia całego etapu Road Map.',
                  ),
              ],
              if (_busy) const LinearProgressIndicator(),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Zamknij'),
        ),
        TextButton(
          onPressed: _busy ? null : () => _load(),
          child: const Text('Odśwież'),
        ),
        if (active)
          TextButton(
            onPressed: _busy ? null : () => _mutate('cancel'),
            child: const Text('Anuluj wykonanie'),
          ),
        if (status == 'AWAITING_REVIEW') ...[
          TextButton(
            onPressed: _busy || _reason.text.trim().length < 3
                ? null
                : () => _mutate('reject'),
            child: const Text('Odrzuć'),
          ),
          FilledButton(
            onPressed:
                _busy ||
                    (run?['testsPassed'] != true && !_acceptUnverifiedTests)
                ? null
                : () => _mutate('approve'),
            child: const Text('Zatwierdź wynik'),
          ),
        ],
        if (status == 'APPROVED')
          FilledButton(
            onPressed: _busy ? null : () => _mutate('push'),
            child: const Text('Ponów publikację'),
          ),
        if (status == 'PUSHED')
          FilledButton(
            onPressed: _busy ? null : () => _mutate('pull-request'),
            child: const Text('Utwórz PR'),
          ),
        if (run?['pullRequestUrl'] != null)
          OutlinedButton(onPressed: _openPull, child: const Text('Otwórz PR')),
        if (run == null || ['FAILED', 'CANCELLED', 'REJECTED'].contains(status))
          FilledButton(
            onPressed: _busy || widget.task.status == 'COMPLETED'
                ? null
                : () => _mutate('start'),
            child: const Text('Uruchom Copilot SDK'),
          ),
      ],
    );
  }
}
