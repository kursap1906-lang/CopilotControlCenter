import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_agent_dialog.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _SdkApi extends ApiClient {
  final calls = <String>[];
  String status = 'AWAITING_REVIEW';
  bool? testsPassed;
  Map<String, dynamic> get run => {
    'id': 'run',
    'status': status,
    'repository': 'fixture/repo',
    'testsPassed': testsPassed,
    'files': <Object>[],
    'events': <Object>[],
  };

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Object? data,
    Map<String, dynamic>? queryParameters,
    bool withCredentials = false,
    Duration? connectTimeout,
    Duration? receiveTimeout,
  }) async {
    calls.add('$method $path');
    if (path == '/workspace/runs?taskId=task') return {'runs': [run]};
    if (path == '/workspace/runs/run') return {'run': run};
    if (method == 'POST') {
      status = switch (path) {
        '/workspace/runs/run/approve' => 'PUSHED',
        '/workspace/runs/run/push' => 'PUSHED',
        '/workspace/runs/run/pull-request' => 'PR_OPENED',
        _ => throw StateError('Unexpected mutation: $path'),
      };
      return {'run': run};
    }
    throw StateError('Unexpected request: $method $path');
  }
}

void main() {
  testWidgets('approval automatically publishes the branch but not a PR', (
    tester,
  ) async {
    final api = _SdkApi();
    var changed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showWorkspaceAgent(
                context,
                api: api,
                task: parseWorkspaceTask({
                  'id': 'task',
                  'title': 'SDK task',
                  'description': 'Verify SDK review gates',
                  'priority': 'NORMAL',
                  'status': 'IN_PROGRESS',
                  'projectId': 'project',
                  'botId': 'bot',
                }),
                onChanged: () => changed++,
              ),
              child: const Text('Open SDK'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open SDK'));
    await tester.pumpAndSettle();
    expect(api.calls.any((call) => call.startsWith('POST')), isFalse);
    final approve = find.widgetWithText(FilledButton, 'Zatwierdź wynik');
    expect(tester.widget<FilledButton>(approve).onPressed, isNull);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.tap(approve);
    await tester.pumpAndSettle();
    expect(changed, 1);
    expect(api.status, 'PUSHED');
    expect(api.calls.contains('POST /workspace/runs/run/push'), isFalse);
    await tester.tap(find.text('Utwórz PR'));
    await tester.pumpAndSettle();
    expect(api.status, 'PR_OPENED');
    expect(api.calls.any((call) => call.contains('/merge')), isFalse);
    await tester.tap(find.text('Zamknij'));
    await tester.pumpAndSettle();
  });
}
