import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api.dart';

enum WorkspaceAiRecoveryMode { workspace, projectBrief }

class WorkspaceAiRecoveryMonitor extends StatefulWidget {
  const WorkspaceAiRecoveryMonitor({
    required this.api,
    required this.child,
    this.mode = WorkspaceAiRecoveryMode.workspace,
    this.operationId,
    super.key,
  });

  final ApiClient api;
  final Widget child;
  final WorkspaceAiRecoveryMode mode;
  final String? operationId;

  @override
  State<WorkspaceAiRecoveryMonitor> createState() =>
      _WorkspaceAiRecoveryMonitorState();
}

class _WorkspaceAiRecoveryMonitorState
    extends State<WorkspaceAiRecoveryMonitor> {
  final _status = ValueNotifier<Map<String, dynamic>>({});
  Timer? _timer;
  DialogRoute<void>? _route;
  NavigatorState? _navigator;
  String? _dismissed;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _check());
  }

  @override
  void didUpdateWidget(WorkspaceAiRecoveryMonitor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.operationId != widget.operationId ||
        oldWidget.mode != widget.mode) {
      _close();
      _dismissed = null;
    }
  }

  void _close() {
    final route = _route;
    _route = null;
    if (route != null && route.isActive && _navigator?.mounted == true) {
      _navigator!.removeRoute(route);
    }
  }

  Future<void> _check() async {
    if (_checking || !mounted) return;
    final mode = widget.mode;
    final operationId = widget.operationId;
    if (mode == WorkspaceAiRecoveryMode.projectBrief && operationId == null) {
      return;
    }
    _checking = true;
    try {
      final response = await widget.api.request(
        '/workspace/ai-recovery',
        queryParameters: mode == WorkspaceAiRecoveryMode.projectBrief
            ? {'operationId': operationId}
            : null,
      );
      if (!mounted ||
          widget.mode != mode ||
          widget.operationId != operationId) {
        return;
      }
      final raw = response['recovery'];
      if (raw == null) {
        _close();
        return;
      }
      if (raw is! Map ||
          raw['operationId'] is! String ||
          !const {'analysis', 'chat'}.contains(raw['scope']) ||
          !const {
            'switching',
            'working',
            'awaiting_resume',
          }.contains(raw['state'])) {
        throw const FormatException('Nieprawidłowy status przełączania AI.');
      }
      final status = Map<String, dynamic>.from(raw);
      if (mode == WorkspaceAiRecoveryMode.projectBrief) {
        if (status['scope'] != 'analysis' ||
            status['operationId'] != operationId) {
          _close();
          return;
        }
      } else if (status['scope'] == 'analysis') {
        final kind = status['kind'];
        if (kind is! String) {
          _close();
          throw const FormatException('Brakuje rodzaju zadania AI.');
        }
        if (kind == 'PROJECT_BRIEF' || kind == 'PROJECT_BRIEF_SPECIFICATION') {
          _close();
          return;
        }
      }
      if (status['state'] == 'working') {
        _close();
        return;
      }
      _status.value = status;
      if (status['operationId'] == _dismissed) return;
      if (_route != null) return;
      if (mode == WorkspaceAiRecoveryMode.projectBrief &&
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final navigator = Navigator.of(context, rootNavigator: true);
      final route = DialogRoute<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => PopScope(
          canPop: false,
          child: ValueListenableBuilder<Map<String, dynamic>>(
            valueListenable: _status,
            builder: (context, status, _) {
              final paused = status['state'] == 'awaiting_resume';
              return AlertDialog(
                title: Text(
                  paused ? 'AI czeka na wznowienie' : 'Przełączanie AI',
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!paused) ...[
                      const LinearProgressIndicator(),
                      const SizedBox(height: 16),
                      Text('Próba: ${status['attempt']}'),
                      Text('Model: ${status['to']}'),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      paused
                          ? 'Zachowano dane i ukończone etapy. Wróć do zadania i wybierz „Wznów”.'
                          : 'Kontynuujemy z innym modelem w ramach zatwierdzonej puli tokenów. Kontekst projektu pozostaje zachowany.',
                    ),
                    const Text(
                      'Rezerwacje niepewnych wywołań pozostają zablokowane do wyjaśnienia.',
                    ),
                    if (status['statusError'] case final String error)
                      Text(error),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(paused ? 'Wróć do zadania' : 'Pracuj w tle'),
                  ),
                ],
              );
            },
          ),
        ),
      );
      _navigator = navigator;
      _route = route;
      unawaited(
        navigator.push(route).whenComplete(() {
          if (_route == route) {
            _dismissed = status['operationId'] as String;
            _route = null;
          }
        }),
      );
    } catch (error) {
      debugPrint('AI_RECOVERY_STATUS_FAILED: $error');
      if (mounted && _route != null) {
        _status.value = {
          ..._status.value,
          'statusError': 'Nie można odświeżyć statusu. Nie uruchamiamy kolejnego płatnego zadania.',
        };
      }
    } finally {
      _checking = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    final route = _route;
    final navigator = _navigator;
    _route = null;
    if (route != null) {
      scheduleMicrotask(() {
        if (route.isActive && navigator?.mounted == true) {
          navigator!.removeRoute(route);
        }
      });
    }
    _status.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
