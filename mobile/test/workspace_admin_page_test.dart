import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_admin_page.dart';
import 'package:copilot_control_center/src/features/workspace/source_bot_statistics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _AdminApi extends ApiClient {
  final requests = <({String path, String method, Object? data})>[];
  bool scanEnabled = true;
  static const accountId = 'caaaaaaaaaaaaaaaaaaaaaaaaa';
  Map<String, dynamic>? sourceConfig;
  final statisticsQueries = <Map<String, dynamic>>[];

  Map<String, dynamic> get _account => {
    'id': accountId,
    'role': 'USER',
    'email': 'user@example.test',
    'displayName': 'User Nick',
    'identityLogin': 'github-user',
    'bio': 'Bio',
    'avatarUrl': null,
    'createdAt': '2026-10-01T00:00:00.000Z',
    'updatedAt': '2026-10-02T00:00:00.000Z',
    'lockedAt': null,
    'lockedReason': null,
    'githubAccounts': <Object>[],
    'bots': <Object>[],
    'botDefinitions': <Object>[],
    'projects': <Object>[],
    'teams': <Object>[],
    'costEntries': <Object>[],
    '_count': {
      'githubAccounts': 1,
      'bots': 2,
      'botDefinitions': 1,
      'projects': 3,
      'teams': 1,
      'aiAnalyses': 4,
      'tokenEntries': 1,
      'costEntries': 0,
      'taskRuns': 5,
    },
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
    requests.add((path: path, method: method, data: data));
    if (path == '/admin/source') {
      if (method == 'PUT') {
        final input = data as Map;
        sourceConfig = {
          'githubAccountId': input['githubAccountId'],
          'project': {
            'id': 'cbbbbbbbbbbbbbbbbbbbbbbbb',
            'name': 'Copilot Control Center',
            'repository': input['repository'],
            'defaultBranch': 'main',
          },
        };
      }
      return {'source': sourceConfig};
    }
    if (path == '/admin/source/statistics') {
      statisticsQueries.add({...?queryParameters});
      return {
        'configured': true,
        'page': 1,
        'totalTasks': 1,
        'totalRuns': 26,
        'totalLeaderCalls': 0,
        'sdkDaily': [
          {
            'date': '2026-12-07',
            'calls': 2,
            'inputTokens': 100,
            'outputTokens': 50,
            'cacheReadTokens': null,
            'cacheWriteTokens': null,
            'inputCalls': 1,
            'outputCalls': 2,
          },
        ],
        'leaderDaily': <Object>[],
        'taskCounts': [
          {'botId': 'bot1', 'status': 'COMPLETED', 'count': 1},
        ],
        'runMetrics': [
          {
            'date': '2026-12-07',
            'botId': 'bot1',
            'status': 'PR_OPENED',
            'count': 1,
            'durationSamples': 1,
            'durationSeconds': 12.5,
          },
        ],
        'retries': {'tasksRetried': 0, 'additionalRuns': 0},
        'github': {'login': 'source-user', 'sdkMetadata': null},
        'githubAccounts': [
          {
            'id': 'account1',
            'login': 'source-user',
            'selected': true,
            'sdkMetadata': null,
          },
        ],
        'bots': [
          {
            'id': 'bot1',
            'name': 'Bot Source',
            'status': 'IDLE',
            'tasks': [
              {'status': 'COMPLETED', 'count': 1},
            ],
          },
        ],
        'tasks': [
          {
            'id': 'task1',
            'title': 'Task Source',
            'status': 'COMPLETED',
            'botId': 'bot1',
            'runs': [
              {
                'bot': {'id': 'bot1', 'name': 'Bot Source'},
                'status': 'PR_OPENED',
                'startedAt': null,
                'finishedAt': null,
                'testsPassed': true,
                'testCommand': 'flutter test',
              },
            ],
            'executionAttempts': [
              {
                'id': 'attempt1',
                'attemptNumber': 1,
                'status': 'COMPLETED',
                'branch': 'ccc/source-task',
                'baseSha': 'base-sha',
                'resultSha': 'result-sha',
                'reviewDecision': 'APPROVED',
                'evidence': {
                  'report': {
                    'tests': [
                      {
                        'command': 'flutter test',
                        'result': 'passed',
                        'details': '3 tests passed',
                      },
                    ],
                  },
                },
              },
              {
                'id': 'attempt2',
                'attemptNumber': 2,
                'status': 'FAILED',
                'branch': 'ccc/source-task-retry',
                'baseSha': 'base-sha',
                'resultSha': null,
                'reviewDecision': null,
                'evidence': <String, Object>{},
              },
            ],
          },
        ],
        'sdkUsage': [
          {
            'botId': 'bot1',
            'taskId': 'task1',
            'model': 'model-test',
            'accountId': 'account1',
            'agentId': null,
            'calls': 2,
            'inputTokens': 100,
            'inputCalls': 1,
            'outputTokens': 50,
            'outputCalls': 2,
            'cacheReadTokens': null,
            'cacheWriteTokens': null,
            'cacheReadCalls': 0,
            'cacheWriteCalls': 0,
            'providerCostMicros': 123,
            'providerCostCalls': 1,
            'billingMultiplier': null,
            'multiplierCalls': 0,
          },
        ],
        'leaderUsage': <Object>[],
        'leaderTaskUsage': <Object>[],
        'attemptUsage': [
          {
            'attemptId': 'attempt1',
            'model': 'model-test',
            'agentId': null,
            'calls': 1,
            'inputTokens': 50,
            'inputCalls': 1,
            'outputTokens': 10,
            'outputCalls': 1,
            'providerCostMicros': 123,
            'providerCostCalls': 1,
          },
          {
            'attemptId': 'attempt2',
            'model': 'unknown',
            'agentId': null,
            'calls': 0,
            'inputTokens': null,
            'inputCalls': 0,
            'outputTokens': null,
            'outputCalls': 0,
            'providerCostMicros': null,
            'providerCostCalls': 0,
          },
        ],
        'openRouterBalance': {'status': 'NOT_CONFIGURED'},
      };
    }
    if (path == '/github/accounts/$accountId/repositories?page=1') {
      return {
        'repositories': [
          {'id': '123', 'fullName': 'owner/repo', 'canPush': true},
        ],
        'nextPage': null,
      };
    }
    if (path == '/admin/antivirus') {
      if (method == 'PATCH') scanEnabled = (data as Map)['enabled'] as bool;
      return {'enabled': scanEnabled, 'urlScannerConfigured': false};
    }
    if (path.startsWith('/admin/accounts?')) {
      return {
        'users': [
          {
            'id': accountId,
            'role': 'USER',
            'email': 'user@example.test',
            'displayName': 'User Nick',
            'identityLogin': 'github-user',
            'avatarUrl': null,
            'createdAt': '2026-10-01T00:00:00.000Z',
            'lockedAt': null,
            'wallet': {'plan': 'pro', 'balance': 900, 'reserved': 10},
            '_count': {'bots': 2, 'projects': 3, 'teams': 1},
          },
        ],
        'page': 1,
        'pageSize': 50,
        'total': 1,
      };
    }
    if (path.startsWith('/admin/accounts/$accountId/logs?')) {
      final kind = Uri.parse(path).queryParameters['kind'];
      return {
        'entries': kind == 'ai-usage'
            ? [
                {
                  'id': 'analysis-1',
                  'kind': 'PROJECT_BRIEF',
                  'status': 'COMPLETED',
                  'model': 'gpt-6.1-terra',
                  'tokens': 124,
                  'costUsd': 0.123456,
                  'reservedTokens': 500,
                  'reservedUsd': 0.5,
                  'inputTokens': 100,
                  'cachedTokens': 10,
                  'outputTokens': 20,
                  'createdAt': '2026-11-10',
                  'project': {'name': 'Projekt testowy'},
                },
              ]
            : kind == 'private'
            ? [
                {
                  'content': 'Prywatna wiadomość',
                  'createdAt': '2026-11-09',
                  'sender': {'displayName': 'User Nick'},
                  'conversationId': 'c1',
                },
              ]
            : <Object>[],
        'hasMore': false,
      };
    }
    if (path == '/admin/accounts/$accountId') {
      return {
        'account': _account,
        'wallet': {
          'plan': 'pro',
          'balance': 900,
          'reserved': 10,
          'granted': 1200,
          'grantMonth': '2026-10',
        },
        'tokenEntries': [
          {
            'id': 'token-1',
            'kind': 'TEST_TOKEN_TOPUP',
            'amount': 100,
            'reservedDelta': 0,
            'createdAt': '2026-10-02T00:00:00.000Z',
          },
        ],
        'billing': {
          'paymentStatus': 'NOT_INTEGRATED',
          'message': 'Test billing.',
        },
        'activity': {
          'events': [
            {
              'id': 'event-1',
              'action': 'TASK_RUN_QUEUED',
              'targetType': 'TaskRun',
              'createdAt': '2026-10-02T12:00:00.000Z',
            },
          ],
          'last30Days': 1,
        },
      };
    }
    if (path == '/admin/accounts/$accountId/lock' && method == 'PATCH') {
      return {'locked': (data as Map)['locked']};
    }
    if (path == '/admin/accounts/$accountId' && method == 'PATCH') {
      return {'updated': true};
    }
    throw StateError('Unexpected request: $method $path');
  }
}

void main() {
  testWidgets('admin Source section contains GitHub and Source tabs', (
    tester,
  ) async {
    final api = _AdminApi();
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceAdminPage(
              api: api,
              onActAs: (_, _) async {},
              accounts: [
                (
                  id: _AdminApi.accountId,
                  login: 'source-user',
                  active: true,
                  scopes: ['repo'],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Source'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('admin-source-navigation')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('source-github-repository')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('owner/repo').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('source-save-repository')));
    await tester.pumpAndSettle();
    expect(api.sourceConfig?['project']?['repository'], 'owner/repo');

    await tester.tap(find.text('Source').last);
    await tester.pumpAndSettle();
    expect(find.text('Wczytywanie projektu Source'), findsOneWidget);
    await tester.tap(find.text('Statystyki botów').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Dostawcy i limity'), findsOneWidget);
    expect(find.text('Bot Source · IDLE'), findsOneWidget);
    await tester.ensureVisible(find.text('Bot Source · IDLE'));
    await tester.tap(find.text('Bot Source · IDLE'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('100 (niepełne: 1/2)'), findsOneWidget);
    expect(
      find.textContaining('Saldo USD OpenRouter: niedostępne'),
      findsOneWidget,
    );
    final task = find.text('Task Source · COMPLETED');
    await tester.ensureVisible(task);
    await tester.tap(task);
    await tester.pumpAndSettle();
    final attempt = find.text('Próba Source 1 · COMPLETED');
    await tester.ensureVisible(attempt);
    await tester.tap(attempt);
    await tester.pumpAndSettle();
    expect(find.text('Test: flutter test · passed'), findsOneWidget);
    expect(find.textContaining('koszt: \$0.000123'), findsOneWidget);
    expect(
      find.textContaining('testy: zaliczone (flutter test)'),
      findsOneWidget,
    );
    final retry = find.text('Próba Source 2 · FAILED');
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.text('Użycie unknown'), findsNothing);
    expect(
      find.text('Brak telemetrii tej próby; nie oznacza to zerowego użycia.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Source charts support narrow screens, period filters and independent run pagination',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _AdminApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: SourceBotStatistics(api: api)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.text('Tokeny SDK (OpenRouter BYOK) w czasie'),
        findsOneWidget,
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      expect(
        find.text('Zapisany koszt OpenRouter według modelu'),
        findsOneWidget,
      );
      expect(
        find.text('Średni czas wykonania SDK według bota'),
        findsOneWidget,
      );
      expect(find.text('Pozostały limit kont GitHub'), findsOneWidget);
      await tester.tap(find.text('7 dni'));
      await tester.pumpAndSettle();
      expect(api.statisticsQueries.last['days'], 7);
      final next = find.widgetWithText(TextButton, 'Następne wykonania').first;
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(api.statisticsQueries.last['runsPage'], 2);
      expect(api.statisticsQueries.last['leaderPage'], 1);
      await tester.ensureVisible(find.text('Cała historia'));
      await tester.tap(find.text('Cała historia'));
      await tester.pumpAndSettle();
      expect(api.statisticsQueries.last['days'], 0);
      expect(api.statisticsQueries.last['runsPage'], 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('admin confirms disabling antivirus and can reenable it', (
    tester,
  ) async {
    final api = _AdminApi();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceAdminPage(api: api, onActAs: (_, _) async {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.byKey(const ValueKey('admin-antivirus-switch'));
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('Wyłączyć skanowanie?'), findsOneWidget);
    await tester.tap(find.text('Anuluj'));
    await tester.pumpAndSettle();
    expect(api.scanEnabled, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wyłącz ochronę'));
    await tester.pumpAndSettle();
    expect(api.scanEnabled, isFalse);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(api.scanEnabled, isTrue);
  });
  testWidgets('account dialog sends separate details and clears all filters', (
    tester,
  ) async {
    final api = _AdminApi();
    await tester.binding.setSurfaceSize(const Size(1280, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceAdminPage(api: api, onActAs: (_, _) async {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Szukaj kont'));
    await tester.pumpAndSettle();
    final email = find.widgetWithText(TextField, 'E-mail');
    await tester.enterText(email, 'example.test');
    await tester.tap(find.text('Zablokowane'));
    await tester.tap(find.text('Pokaż wyniki'));
    await tester.pumpAndSettle();
    expect(Uri.parse(api.requests.last.path).queryParameters, {
      'email': 'example.test',
      'status': 'locked',
      'page': '1',
    });
    await tester.tap(find.text('Wyczyść filtry'));
    await tester.pumpAndSettle();
    expect(Uri.parse(api.requests.last.path).queryParameters, {'page': '1'});
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'selecting an account opens its full inline detail and activity view',
    (tester) async {
      final api = _AdminApi();
      await tester.binding.setSurfaceSize(const Size(1280, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkspaceAdminPage(api: api, onActAs: (_, _) async {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Szukaj kont'), findsOneWidget);
      await tester.tap(find.text('Szukaj kont'));
      await tester.pumpAndSettle();
      expect(find.text('Stan konta'), findsOneWidget);
      await tester.tap(find.text('Anuluj'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('User Nick'));
      await tester.pumpAndSettle();

      expect(find.text('Historia konta'), findsOneWidget);
      expect(find.text('Aktywność · ostatnie 30 dni'), findsOneWidget);
      expect(find.text('TASK RUN QUEUED'), findsOneWidget);
      expect(find.text('Uruchomienia'), findsOneWidget);
      expect(find.text('Wróć do listy kont'), findsOneWidget);
      expect(find.text('Dzienniki użytkownika'), findsOneWidget);
      await tester.ensureVisible(find.text('Otwórz dziennik'));
      await tester.tap(find.text('Otwórz dziennik'));
      await tester.pumpAndSettle();
      expect(find.text('Prywatna wiadomość'), findsOneWidget);
      expect(
        api.requests.last.path,
        '/admin/accounts/${_AdminApi.accountId}/logs?kind=private&page=1',
      );
      expect(find.byType(ChoiceChip), findsAtLeastNWidgets(7));
      expect(find.text('Treść wiadomości'), findsOneWidget);
      expect(find.text('Szczegóły'), findsOneWidget);
      expect(find.text('Nadawca'), findsOneWidget);
      expect(find.text('User Nick'), findsAtLeastNWidgets(2));
      expect(find.text('Odśwież'), findsOneWidget);
      final logKind = find.byKey(
        const ValueKey('admin-user-log-kind-ai-usage'),
      );
      await tester.ensureVisible(logKind);
      await tester.tap(logKind);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Otwórz dziennik'));
      await tester.tap(find.text('Otwórz dziennik'));
      await tester.pumpAndSettle();
      expect(find.text('Zużyte tokeny'), findsOneWidget);
      expect(find.text('124'), findsOneWidget);
      expect(find.text('Koszt dostawcy'), findsOneWidget);
      expect(find.text('0.123456 USD'), findsOneWidget);
      expect(find.text('Rezerwacja tokenów'), findsOneWidget);
      expect(find.text('500'), findsOneWidget);
      expect(find.text('Rezerwacja kosztu'), findsOneWidget);
      expect(find.text('0.500000 USD'), findsOneWidget);
      expect(find.text('Projekt'), findsOneWidget);
      expect(find.text('Tokeny'), findsOneWidget);
      expect(
        api.requests.last.path,
        '/admin/accounts/${_AdminApi.accountId}/logs?kind=ai-usage&page=1',
      );
    },
  );

  testWidgets('profile edits stay in the account detail page, not a dialog', (
    tester,
  ) async {
    final api = _AdminApi();
    await tester.binding.setSurfaceSize(const Size(1280, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceAdminPage(api: api, onActAs: (_, _) async {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('User Nick'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edytuj profil'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Zapisz'), findsOneWidget);
    expect(find.text('Nazwa / nick'), findsOneWidget);
    expect(find.text('Plan testowy'), findsOneWidget);
  });
}
