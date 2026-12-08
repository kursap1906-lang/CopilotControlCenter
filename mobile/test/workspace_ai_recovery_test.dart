import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_ai_recovery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecoveryApi extends ApiClient {
  Map<String, dynamic>? recovery;
  final queries = <Map<String, dynamic>?>[];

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
    expect(path, '/workspace/ai-recovery');
    queries.add(queryParameters);
    return {'recovery': recovery};
  }
}

void main() {
  testWidgets(
    'recovery shows actual model status above an already open dialog and closes after success',
    (tester) async {
      final api = _RecoveryApi();
      await tester.pumpWidget(
        MaterialApp(
          home: WorkspaceAiRecoveryMonitor(
            api: api,
            child: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) =>
                        const AlertDialog(title: Text('Otwarty dokument')),
                  ),
                  child: const Text('Dokument'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Dokument'));
      await tester.pumpAndSettle();
      api.recovery = {
        'operationId': 'synthetic',
        'scope': 'chat',
        'state': 'switching',
        'attempt': 2,
        'from': 'first-model',
        'to': 'second-model',
      };
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Przełączanie AI'), findsOneWidget);
      expect(find.text('Model: second-model'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      api.recovery = {...api.recovery!, 'state': 'working'};
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Przełączanie AI'), findsNothing);
      expect(find.text('Otwarty dokument'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a working model never opens the error recovery window', (
    tester,
  ) async {
    final api = _RecoveryApi()
      ..recovery = {
        'operationId': 'synthetic',
        'scope': 'chat',
        'state': 'working',
        'attempt': 1,
        'from': 'expensive-model',
        'to': 'affordable-model',
      };
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceAiRecoveryMonitor(api: api, child: const Scaffold()),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'one full pass preserves progress and stops the spinner instead of presenting a red error',
    (tester) async {
      final api = _RecoveryApi()
        ..recovery = {
          'operationId': 'synthetic',
          'scope': 'chat',
          'state': 'awaiting_resume',
          'attempt': 4,
          'from': 'last-model',
          'to': '',
        };
      await tester.pumpWidget(
        MaterialApp(
          home: WorkspaceAiRecoveryMonitor(api: api, child: const Scaffold()),
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('AI czeka na wznowienie'), findsOneWidget);
      expect(find.textContaining('Wznów'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.tap(find.text('Wróć do zadania'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('AI czeka na wznowienie'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'background generator recovery stays off the dashboard and follows its task',
    (tester) async {
      final api = _RecoveryApi()
        ..recovery = {
          'operationId': 'brief-1',
          'scope': 'analysis',
          'kind': 'PROJECT_BRIEF',
          'state': 'switching',
          'attempt': 2,
          'from': 'first-model',
          'to': 'second-model',
        };
      await tester.pumpWidget(
        MaterialApp(
          home: WorkspaceAiRecoveryMonitor(
            api: api,
            child: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => WorkspaceAiRecoveryMonitor(
                        api: api,
                        mode: WorkspaceAiRecoveryMode.projectBrief,
                        operationId: 'brief-1',
                        child: Scaffold(
                          appBar: AppBar(),
                          body: const Text('Generator'),
                        ),
                      ),
                    ),
                  ),
                  child: const Text('Otwórz generator'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Przełączanie AI'), findsNothing);

      await tester.tap(find.text('Otwórz generator'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Przełączanie AI'), findsOneWidget);
      expect(
        api.queries.any((query) => query?['operationId'] == 'brief-1'),
        isTrue,
      );
      await tester.tap(find.text('Pracuj w tle'));
      await tester.pumpAndSettle();
      expect(find.text('Przełączanie AI'), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      api.recovery = {
        ...api.recovery!,
        'kind': 'PROJECT_BRIEF_SPECIFICATION',
        'state': 'awaiting_resume',
      };
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('AI czeka na wznowienie'), findsNothing);
      await tester.tap(find.text('Otwórz generator'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('AI czeka na wznowienie'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('generator ignores recovery for another operation', (
    tester,
  ) async {
    final api = _RecoveryApi()
      ..recovery = {
        'operationId': 'other',
        'scope': 'analysis',
        'kind': 'PROJECT_BRIEF_SPECIFICATION',
        'state': 'switching',
      };
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceAiRecoveryMonitor(
          api: api,
          mode: WorkspaceAiRecoveryMode.projectBrief,
          operationId: 'brief-1',
          child: const Scaffold(),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Przełączanie AI'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('changing the generator task closes its old recovery dialog', (
    tester,
  ) async {
    final api = _RecoveryApi()
      ..recovery = {
        'operationId': 'brief-1',
        'scope': 'analysis',
        'state': 'switching',
      };
    Widget page(String id) => MaterialApp(
      home: WorkspaceAiRecoveryMonitor(
        api: api,
        mode: WorkspaceAiRecoveryMode.projectBrief,
        operationId: id,
        child: const Scaffold(),
      ),
    );
    await tester.pumpWidget(page('brief-1'));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Przełączanie AI'), findsOneWidget);
    await tester.pumpWidget(page('brief-2'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Przełączanie AI'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace still shows recovery for other AI analyses', (
    tester,
  ) async {
    final api = _RecoveryApi()
      ..recovery = {
        'operationId': 'other',
        'scope': 'analysis',
        'kind': 'TEAM_TASKS',
        'state': 'switching',
      };
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceAiRecoveryMonitor(api: api, child: const Scaffold()),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Przełączanie AI'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
