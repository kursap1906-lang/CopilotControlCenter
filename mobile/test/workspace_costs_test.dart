import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_costs_page.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_dashboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _metadata({String status = 'READY'}) => {
  'status': status,
  'fetchedAt': status == 'READY' ? '2026-10-26T19:00:00Z' : null,
  'autoAvailable': status == 'READY' ? true : null,
  'errorMessage': null,
  'quota': status == 'READY'
      ? {
          'quotaSnapshots': {
            'ai_credits': {
              'isUnlimitedEntitlement': false,
              'entitlementRequests': 1000,
              'usedRequests': 123.5,
              'remainingPercentage': 87.65,
              'overage': 0,
              'overageAllowedWithExhaustedQuota': false,
              'resetDate': '2026-11-01',
            },
          },
        }
      : null,
};

Map<String, dynamic> _response({
  Map<String, dynamic>? policy,
  Map<String, dynamic>? metadata,
  bool enabled = true,
  Map<String, dynamic>? aiPolicy,
}) => {
  'sdk': {
    'model': 'auto',
    'currency': 'USD',
    'executionAvailable': false,
    'providerBudgetManagedByApplication': false,
    'metadataEnabled': enabled,
    'policy': policy,
    'accounts': [
      {
        'id': 'account',
        'login': 'actual-fixture-account',
        'status': 'ACTIVE',
        'metadata': metadata,
      },
    ],
  },
  'openai': {
    'policy': ?aiPolicy,
    'calls': 2,
    'currency': 'USD',
    'month': '2026-10',
    'model': 'fixture-analysis-model',
    'limitScope': 'ACTION',
    'maximumActionLimitMicros': 10000000,
    'spentMicros': 1117,
    'reservedMicros': 1000000,
    'unknownCount': 1,
    'monthlyHistory': <Map<String, dynamic>>[
      {'month': '2026-09', 'spentMicros': 3000000, 'actionCount': 2},
      {'month': '2026-10', 'spentMicros': 1117, 'actionCount': 2},
    ],
    'completedWorkByKind': <Map<String, dynamic>>[
      {'kind': 'DIAGNOSTIC', 'spentMicros': 1117, 'actionCount': 1},
    ],
    'recent': <Map<String, dynamic>>[
      {
        'kind': 'DIAGNOSTIC',
        'status': 'COMPLETED',
        'estimatedCostMicros': 1117,
      },
      {'kind': 'TEAM_TASKS', 'status': 'UNKNOWN', 'estimatedCostMicros': null},
    ],
  },
};

Map<String, dynamic> _forecast({bool available = true}) => {
  'method': 'OBSERVED_USAGE',
  'generatedAt': '2026-10-30T08:00:00Z',
  'endOfMonthMicros': available ? 100000 : null,
  'nextMonthMicros': available ? 1700000 : null,
  'remainingHours': 0,
  'nextMonthHours': 17 / 6,
  'sampleHours': available ? 1 / 6 : 0,
  'sampleCount': available ? 1 : 0,
  'borrowedRateTeams': 0,
  'missingTeamNames': available ? <String>[] : ['Alpha'],
  'unscheduledTeamNames': <String>[],
};

Map<String, dynamic> _botEarnings({bool empty = false}) => {
  'date': '2026-11-03',
  'month': '2026-11',
  'timezone': 'UTC',
  'todayMicros': empty ? 0 : 150000,
  'monthMicros': empty ? 0 : 250000,
  'todayRewardCount': empty ? 0 : 3,
  'monthRewardCount': empty ? 0 : 5,
  'dailyHistory': [
    {
      'date': '2026-11-01',
      'earnedMicros': empty ? 0 : 100000,
      'rewardCount': empty ? 0 : 2,
    },
    {'date': '2026-11-02', 'earnedMicros': 0, 'rewardCount': 0},
    {
      'date': '2026-11-03',
      'earnedMicros': empty ? 0 : 150000,
      'rewardCount': empty ? 0 : 3,
    },
  ],
  'monthlyHistory': [
    for (var month = 6; month <= 11; month++)
      {
        'month': '2026-${month.toString().padLeft(2, '0')}',
        'earnedMicros': empty
            ? 0
            : month == 10
            ? 50000
            : month == 11
            ? 250000
            : 0,
        'rewardCount': empty
            ? 0
            : month == 10
            ? 1
            : month == 11
            ? 5
            : 0,
      },
  ],
};

class _CostsApi extends ApiClient {
  Map<String, dynamic>? botEarnings;
  Map<String, dynamic>? forecast;
  Map<String, dynamic>? estimate;
  final estimatesSaved = <Map<String, dynamic>>[];
  ApiException? estimateError;
  Map<String, dynamic>? aiPolicy;
  final aiSaved = <Map<String, dynamic>>[];
  Map<String, dynamic>? policy;
  Map<String, dynamic>? metadata = _metadata();
  bool enabled = true;
  bool completePoll = false;
  List<Map<String, dynamic>>? recent;
  List<Map<String, dynamic>> walletEntries = [];
  final saved = <Map<String, dynamic>>[];
  ApiException? loadError;
  int requests = 0;
  int aiSpentMicros = 1117;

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
    requests++;
    if (path == '/workspace/tokens') {
      return {
        'mode': 'TEST',
        'balance': 1000,
        'available': 900,
        'reserved': 100,
        'plan': 'starter',
        'grantMonth': '2026-10',
        'plans': {'starter': 1000, 'pro': 10000, 'business': 50000},
        'topups': [1000, 5000, 20000],
        'entries': walletEntries,
      };
    }
    if (path == '/workspace/costs') {
      if (loadError != null) throw loadError!;
      if (completePoll && metadata?['status'] == 'QUEUED') {
        metadata = _metadata();
      }
      final response = _response(
        policy: policy,
        metadata: metadata,
        enabled: enabled,
        aiPolicy: aiPolicy,
      );
      response['estimate'] = estimate;
      if (botEarnings != null) response['botEarnings'] = botEarnings;
      response['openai']['spentMicros'] = aiSpentMicros;
      if (forecast != null) {
        response['openai']['forecast'] = forecast;
        response['openai']['month'] = (forecast!['generatedAt'] as String)
            .substring(0, 7);
      }
      if (recent != null) response['openai']['recent'] = recent;
      return response;
    }
    if (path == '/workspace/costs/estimate') {
      if (estimateError != null) throw estimateError!;
      final body = Map<String, dynamic>.from(data! as Map);
      estimatesSaved.add(body);
      estimate = {...body, 'updatedAt': '2026-10-29T22:00:00Z'};
      return {'estimate': estimate};
    }
    if (path == '/workspace/costs/openai-policy') {
      expect(method, 'POST');
      final body = Map<String, dynamic>.from(data! as Map);
      aiSaved.add(body);
      aiPolicy = {...body, 'updatedAt': '2026-10-27T12:00:00Z'};
      return {'policy': aiPolicy};
    }
    if (path == '/workspace/costs/sdk-policy') {
      expect(method, 'POST');
      final body = Map<String, dynamic>.from(data! as Map);
      saved.add(body);
      if (body['updatedAt'] != policy?['updatedAt']) {
        throw const ApiException(
          'SDK_COST_POLICY_CHANGED',
          'Synthetic conflict',
        );
      }
      policy = {
        'monthlyExtraLimitMinor': body['monthlyExtraLimitMinor'],
        'updatedAt':
            '2026-10-26T19:01:${saved.length.toString().padLeft(2, '0')}Z',
      };
      return {'policy': policy};
    }
    expect(path, '/workspace/github-accounts/account/sdk-metadata');
    expect(method, 'POST');
    metadata = _metadata(status: 'QUEUED');
    return {'status': 'QUEUED', 'requestedAt': '2026-10-26T19:02:00Z'};
  }
}

Future<void> _mount(WidgetTester tester, _CostsApi api) async {
  await tester.binding.setSurfaceSize(const Size(1400, 3200));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: WorkspaceCostsPage(api: api)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _expandCostsPanel(WidgetTester tester, String keyName) async {
  final tile = find.byKey(ValueKey('costs-section-$keyName'));
  final header = find
      .descendant(of: tile, matching: find.byType(ListTile))
      .first;
  await tester.ensureVisible(header);
  await tester.tap(header);
  await tester.pumpAndSettle();
}

void main() {
  test('cost categories accept wallet-billed assistant conversations', () {
    final response = _response();
    (response['openai'] as Map<String, dynamic>)['completedWorkByKind'] = [
      {'kind': 'WORKSPACE_CHAT', 'spentMicros': 6000, 'actionCount': 1},
    ];
    expect(
      parseWorkspaceCosts(response).aiCompletedWorkByKind.single.kind,
      'WORKSPACE_CHAT',
    );
  });
  test(
    'bot earnings parser validates totals, dates and nonnegative amounts',
    () {
      final response = _response()..['botEarnings'] = _botEarnings();
      final earned = parseWorkspaceCosts(response).botEarnings!;
      expect(earned.todayMicros, 150000);
      expect(earned.monthMicros, 250000);
      expect(earned.dailyHistory[1].earnedMicros, 0);
      expect(earned.monthlyHistory.length, 6);
      for (final change in [
        {'todayMicros': -1},
        {'monthMicros': 1},
        {'todayRewardCount': 1},
        {'date': '2026-11-31'},
        {'timezone': 'Europe/Warsaw'},
        {'dailyHistory': <Map<String, dynamic>>[]},
        {'monthlyHistory': <Map<String, dynamic>>[]},
      ]) {
        response['botEarnings'] = {..._botEarnings(), ...change};
        expect(
          () => parseWorkspaceCosts(response),
          throwsA(isA<ApiException>()),
        );
      }
    },
  );

  testWidgets(
    'earned token counters and daily/monthly chart switch use server rewards',
    (tester) async {
      final api = _CostsApi()..botEarnings = _botEarnings();
      await _mount(tester, api);
      expect(find.text('Zarobione dzisiaj'), findsOneWidget);
      expect(find.text('Zarobione w tym miesiącu'), findsOneWidget);
      expect(find.text('2026-11-03 (UTC) · 3 nagród'), findsOneWidget);
      expect(find.text('2026-11 (UTC) · 5 nagród'), findsOneWidget);
      expect(find.text('Zarobki dzienne · tokeny'), findsOneWidget);
      expect(
        find.byTooltip('2026-11-02 (UTC): 0 tokenów · 0 nagród'),
        findsOneWidget,
      );
      await tester.tap(find.text('Ostatnie 6 miesięcy'));
      await tester.pumpAndSettle();
      expect(find.text('Zarobki miesięczne · tokeny'), findsOneWidget);
      expect(
        find.byTooltip('2026-10 (UTC): 50 tokenów · 1 nagród'),
        findsOneWidget,
      );
      await tester.tap(find.text('Dni bieżącego miesiąca'));
      await tester.pumpAndSettle();
      expect(find.text('Zarobki dzienne · tokeny'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('earned token chart scrolls a full month on a narrow screen', (
    tester,
  ) async {
    final earnings = _botEarnings();
    earnings['date'] = '2026-11-30';
    earnings['dailyHistory'] = [
      for (var day = 1; day <= 30; day++)
        {
          'date': '2026-11-${day.toString().padLeft(2, '0')}',
          'earnedMicros': day == 1
              ? 100000
              : day == 30
              ? 150000
              : 0,
          'rewardCount': day == 1
              ? 2
              : day == 30
              ? 3
              : 0,
        },
    ];
    await _mount(tester, _CostsApi()..botEarnings = earnings);
    await tester.binding.setSurfaceSize(const Size(390, 1200));
    await tester.pumpAndSettle();
    final chart = find
        .ancestor(
          of: find.byTooltip('2026-11-30 (UTC): 150 tokenów · 3 nagród'),
          matching: find.byType(SingleChildScrollView),
        )
        .first;
    await tester.ensureVisible(chart);
    await tester.pumpAndSettle();
    final scrollable = find
        .descendant(of: chart, matching: find.byType(Scrollable))
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.pixels, 0);
    await tester.drag(chart, const Offset(-1500, 0));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    expect(tester.takeException(), isNull);
    expect(find.text('Zarobione w tym miesiącu'), findsOneWidget);
  });

  testWidgets(
    'empty rewards are real zero, while absent earnings remain unavailable',
    (tester) async {
      final api = _CostsApi()..botEarnings = _botEarnings(empty: true);
      await _mount(tester, api);
      expect(
        find.text('Brak przyznanych nagród za boty w tym okresie.'),
        findsOneWidget,
      );
      expect(find.text('Zarobione dzisiaj'), findsOneWidget);
      expect(tester.takeException(), isNull);
      api.botEarnings = null;
      await tester.tap(find.byTooltip('Odśwież koszty'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Dane zarobków niedostępne. Odśwież koszty po aktualizacji serwera.',
        ),
        findsOneWidget,
      );
      expect(find.text('Zarobione dzisiaj'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dashboard shows issued AI credits and opens cost details from its tile',
    (tester) async {
      final response = _response();
      var opened = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workspaceCostsProvider.overrideWith(
              (ref) async => parseWorkspaceCosts(response),
            ),
            workspaceTokenBalanceProvider.overrideWith((ref) async => 900),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: WorkspaceDashboard(
                  data: WorkspaceData.fromJson({
                    'definitions': [],
                    'projects': [],
                    'teams': [],
                  }),
                  onReload: () {},
                  onCosts: () => opened = true,
                  onCreateTeam: () {},
                  onTeam: (_) {},
                  onProject: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Wydane kredyty AI'), findsOneWidget);
      expect(find.text('2'), findsWidgets);
      await tester.tap(find.text('Wydane kredyty AI'));
      expect(opened, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dashboard summarizes actual AI credits without adding manual estimates',
    (tester) async {
      final response = _response();
      response['openai']['spentMicros'] = 2750000;
      response['openai']['reservedMicros'] = 90000000;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkspaceCostSummary(data: parseWorkspaceCosts(response)),
          ),
        ),
      );
      expect(find.text('2750'), findsOneWidget);
      final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
      expect(tooltip.message, contains('2750 wydanych kredytów AI'));
      expect(tooltip.message, isNot(contains('USD')));
      expect(find.text('Szacunkowy koszt / mies.'), findsNothing);
    },
  );

  test(
    'AI cost forecast uses observed utilization, not full scheduled hours',
    () {
      final response = _response();
      response['openai']['spentMicros'] = 100000;
      response['openai']['forecast'] = _forecast();
      final forecast = forecastWorkspaceAiCosts(
        parseWorkspaceCosts(response),
        now: DateTime.utc(2026, 10, 30),
      );
      expect(forecast, isNotNull);
      expect(forecast!.endOfMonthMicros, 100000);
      expect(forecast.nextMonthMicros, 1700000);
      expect(forecast.nextMonthHours, closeTo(17 / 6, 0.00001));
      expect(forecast.sampleHours, closeTo(1 / 6, 0.00001));
    },
  );

  test(
    'missing telemetry is unavailable rather than a fabricated cheap forecast',
    () {
      final response = _response();
      response['openai']['forecast'] = _forecast(available: false);
      final forecast = forecastWorkspaceAiCosts(
        parseWorkspaceCosts(response),
        now: DateTime.utc(2026, 10, 30),
      );
      expect(forecast!.endOfMonthMicros, isNull);
      expect(forecast.nextMonthMicros, isNull);
      expect(forecast.missingTeamNames, ['Alpha']);
      response['openai'].remove('forecast');
      expect(
        forecastWorkspaceAiCosts(
          parseWorkspaceCosts(response),
          now: DateTime.utc(2026, 10, 30),
        ),
        isNull,
      );
    },
  );

  test('old-month forecasts are not shown as current', () {
    final response = _response();
    response['openai']['forecast'] = _forecast();
    expect(
      forecastWorkspaceAiCosts(
        parseWorkspaceCosts(response),
        now: DateTime.utc(2026, 11, 1),
      ),
      isNull,
    );
  });

  test('invalid forecast amounts and hours fail parsing explicitly', () {
    for (final change in [
      {'nextMonthMicros': -1},
      {'sampleHours': -0.5},
      {'nextMonthHours': double.infinity},
      {'sampleCount': '1'},
      {'generatedAt': 'invalid'},
      {'method': 'UNSUPPORTED'},
    ]) {
      final response = _response();
      response['openai']['forecast'] = {..._forecast(), ...change};
      expect(() => parseWorkspaceCosts(response), throwsA(isA<ApiException>()));
    }
  });

  test('settled cost forecasts accept unknown activity duration without inventing hours', () {
    final response = _response();
    response['openai']['forecast'] = {
      ..._forecast(),
      'remainingHours': null,
      'nextMonthHours': null,
      'unscheduledTeamNames': ['Alpha'],
    };
    final forecast = forecastWorkspaceAiCosts(
      parseWorkspaceCosts(response),
      now: DateTime.utc(2026, 10, 30),
    );
    expect(forecast!.nextMonthMicros, 1700000);
    expect(forecast.nextMonthHours, isNull);
    expect(forecast.unscheduledTeamNames, ['Alpha']);
  });

  testWidgets(
    'forecast without a schedule labels hours as estimated AI activity',
    (tester) async {
      final api = _CostsApi()
        ..forecast = {
          ..._forecast(),
          'generatedAt': DateTime.now().toUtc().toIso8601String(),
          'unscheduledTeamNames': ['Alpha'],
        };
      await _mount(tester, api);
      expect(find.textContaining('h aktywności AI (szacunek)'), findsOneWidget);
      expect(find.textContaining('Bez harmonogramu (Alpha)'), findsOneWidget);
      expect(find.textContaining('h pracy zespołów'), findsNothing);
      expect(
        find.textContaining(
          'Koszty prognozujemy z wydanych kredytów w bieżącym miesiącu',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'forecast explains missing team samples instead of showing zero',
    (tester) async {
      final api = _CostsApi()
        ..forecast = {
          ..._forecast(available: false),
          'generatedAt': DateTime.now().toUtc().toIso8601String(),
        };
      await _mount(tester, api);
      expect(find.text('Brak danych'), findsNWidgets(2));
      expect(
        find.textContaining(
          'Brak danych z pełnych dni pracy AI dla zespołów: Alpha',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PDF generation and leader decisions do not prevent costs from loading',
    (tester) async {
      final api = _CostsApi()
        ..recent = [
          {
            'kind': 'PROJECT_BRIEF',
            'status': 'COMPLETED',
            'estimatedCostMicros': 12500,
          },
          {
            'kind': 'TEAM_COORDINATION',
            'status': 'UNKNOWN',
            'estimatedCostMicros': null,
          },
          {
            'kind': 'PROJECT_BRIEF_SPECIFICATION',
            'status': 'UNKNOWN',
            'estimatedCostMicros': 155196,
          },
        ];
      await _mount(tester, api);
      expect(
        find.text('Serwer zwrócił nieprawidłowe dane obszaru roboczego.'),
        findsNothing,
      );
      await _expandCostsPanel(tester, 'openai-analyses');
      await _expandCostsPanel(tester, 'github-credits');
      expect(find.text('Generowanie PDF'), findsOneWidget);
      expect(find.text('Decyzja lidera'), findsOneWidget);
      expect(find.text('Zakończono · koszt potwierdzony'), findsOneWidget);
      expect(find.text('13 kredytów AI'), findsOneWidget);
      expect(find.text('Koszt niepotwierdzony'), findsOneWidget);
      expect(
        find.text('Częściowy koszt potwierdzony · wynik niepotwierdzony'),
        findsOneWidget,
      );
      expect(find.text('156 kredytów AI'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('quota-ring-account-ai_credits')),
        findsOneWidget,
      );
    },
  );

  test('cost history accepts every supported analysis kind and rejects unknown kinds', () {
    for (final kind in [
      'TEAM_TASKS',
      'TEAM_COORDINATION',
      'REPOSITORY_CONTEXT',
      'PROJECT_BRIEF_SPECIFICATION',
      'PROJECT_BRIEF',
      'DIAGNOSTIC',
    ]) {
      for (final status in [
        'QUEUED',
        'RUNNING',
        'COMPLETED',
        'FAILED',
        'UNKNOWN',
        'PAUSED',
        'CANCELLED',
      ]) {
        final response = _response();
        response['openai']['recent'] = [
          {
            'kind': kind,
            'status': status,
            'estimatedCostMicros':
                {'COMPLETED', 'FAILED', 'PAUSED', 'CANCELLED'}.contains(status)
                ? 0
                : null,
          },
        ];
        final parsed = parseWorkspaceCosts(response);
        expect(parsed.aiRecent.single.kind, kind);
        expect(parsed.aiRecent.single.status, status);
      }
    }
    final response = _response();
    response['openai']['recent'][0]['kind'] = 'UNSUPPORTED_KIND';
    expect(() => parseWorkspaceCosts(response), throwsA(isA<ApiException>()));
  });

  testWidgets('paused and cancelled PDF work keeps the cost report readable', (
    tester,
  ) async {
    final api = _CostsApi()
      ..recent = [
        {'kind': 'PROJECT_BRIEF', 'status': 'PAUSED', 'estimatedCostMicros': 0},
        {
          'kind': 'PROJECT_BRIEF_SPECIFICATION',
          'status': 'CANCELLED',
          'estimatedCostMicros': 12500,
        },
      ];
    await _mount(tester, api);
    await _expandCostsPanel(tester, 'openai-analyses');
    final panel = find.byKey(const ValueKey('costs-section-openai-analyses'));
    expect(
      find.descendant(of: panel, matching: find.text('Wstrzymano')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.text('Anulowano')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.text('0 kredytów AI')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.text('13 kredytów AI')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'costs do not contain account token actions or the old action-limit editor',
    (tester) async {
      final api = _CostsApi()
        ..aiPolicy = {
          'chatActionLimitMicros': 1000000,
          'pdfActionLimitMicros': 1000000,
          'analysisActionLimitMicros': 1000000,
          'inputTokenLimit': 272000,
          'outputTokenLimit': 16384,
          'complexModelEnabled': false,
          'updatedAt': null,
        };
      await _mount(tester, api);
      expect(find.text('Limity na jedną akcję OpenRouter'), findsNothing);
      expect(find.text('Zapisz limity OpenRouter'), findsNothing);
      expect(find.text('Dostępne tokeny'), findsNothing);
      expect(find.text('Zmień subskrypcję'), findsNothing);
      expect(find.text('Doładuj tokeny'), findsNothing);
      expect(find.text('Składniki szacunkowego kosztu'), findsNothing);
      expect(
        find.text('Limit dodatkowych wydatków GitHub Copilot'),
        findsNothing,
      );
      expect(api.aiSaved, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'costs show provider quotas and AI credits without a spend-limit editor',
    (tester) async {
      final api = _CostsApi();
      await _mount(tester, api);
      await _expandCostsPanel(tester, 'openai-analyses');
      await _expandCostsPanel(tester, 'github-credits');
      expect(
        find.textContaining('Zadania wykonuje Copilot SDK, lider korzysta z OpenRouter API'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('quota-ring-account-ai_credits')),
        findsOneWidget,
      );
      final bar = tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('quota-bar-account-ai_credits')),
      );
      expect(bar.value, closeTo(.8765, .00001));
      expect(find.textContaining('wykorzystano: 123.5'), findsOneWidget);
      expect(find.text('2 zużytych kredytów AI'), findsOneWidget);
      expect(find.textContaining('1 nierozliczonych akcji'), findsOneWidget);
      expect(find.textContaining('Wydane kredyty AI'), findsWidgets);
      expect(find.text('Miesięczny limit dopłat (USD)'), findsNothing);
      expect(api.saved, isEmpty);
    },
  );

  testWidgets('AI analyses and GitHub package details are expandable panels', (
    tester,
  ) async {
    await _mount(tester, _CostsApi());
    expect(find.text('Analizy AI — 2026-10 (UTC)'), findsOneWidget);
    expect(find.text('Pakiety i kredyty kont GitHub'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('quota-ring-account-ai_credits')),
      findsNothing,
    );
    final analyses = find.byKey(
      const ValueKey('costs-section-openai-analyses'),
    );
    final recentDiagnostic = find.descendant(
      of: analyses,
      matching: find.text('Test syntetyczny'),
    );
    expect(recentDiagnostic, findsNothing);

    await _expandCostsPanel(tester, 'openai-analyses');
    expect(recentDiagnostic, findsOneWidget);
    expect(
      find.byKey(const ValueKey('quota-ring-account-ai_credits')),
      findsNothing,
    );

    await _expandCostsPanel(tester, 'github-credits');
    expect(
      find.byKey(const ValueKey('quota-ring-account-ai_credits')),
      findsOneWidget,
    );
    await _expandCostsPanel(tester, 'openai-analyses');
    expect(recentDiagnostic, findsNothing);
    expect(
      find.byKey(const ValueKey('quota-ring-account-ai_credits')),
      findsOneWidget,
    );
  });

  testWidgets(
    'cost page charts monthly credits and completed work, with portfolio history',
    (tester) async {
      final api = _CostsApi()
        ..aiSpentMicros = 2750000
        ..walletEntries = [
          {
            'kind': 'TEST_TOPUP',
            'amount': 1000,
            'reservedDelta': 0,
            'createdAt': '2026-10-29T20:00:00Z',
          },
        ];
      await _mount(tester, api);
      expect(
        find.text('Wydatki i porównanie miesięcy · kredyty AI'),
        findsOneWidget,
      );
      expect(find.text('Porównanie miesięcy'), findsOneWidget);
      expect(find.text('Koszt zakończonej pracy botów'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('completed-work-donut')),
        findsOneWidget,
      );
      expect(find.text('Prognoza na następny miesiąc'), findsOneWidget);
      expect(find.text('Dostępne kredyty AI'), findsOneWidget);
      expect(find.text('900'), findsOneWidget);
      expect(find.textContaining('USD'), findsNothing);
      await tester.tap(find.text('Dane płatności i historia kredytów'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Nie przechowujemy danych karty'),
        findsOneWidget,
      );
      expect(find.text('Zaktualizuj dane płatności'), findsOneWidget);
      expect(find.text('Doładowanie testowe'), findsOneWidget);
      expect(find.text('+1000 kredytów'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unknown quota is not zero and refresh polls actual metadata', (
    tester,
  ) async {
    final api = _CostsApi()..metadata = null;
    await _mount(tester, api);
    await _expandCostsPanel(tester, 'github-credits');
    expect(find.text('Nie pobrano jeszcze danych pakietu.'), findsOneWidget);
    expect(find.textContaining('wykorzystano:'), findsNothing);
    await tester.tap(find.text('Pobierz pakiet z GitHub'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Trwa odczyt metadanych GitHub…'), findsOneWidget);
    api.completePoll = true;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.textContaining('wykorzystano: 123.5'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    final reads = api.requests;
    await tester.pump(const Duration(seconds: 10));
    expect(api.requests, reads);
  });

  testWidgets('disabled metadata remains honest and spend forms are absent', (
    tester,
  ) async {
    final api = _CostsApi()..enabled = false;
    await _mount(tester, api);
    await _expandCostsPanel(tester, 'github-credits');
    expect(
      find.text('Usługa odczytu kredytów nie jest jeszcze włączona.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Pobierz pakiet z GitHub'),
          )
          .onPressed,
      isNull,
    );
    expect(find.byType(TextField), findsNothing);
    expect(api.saved, isEmpty);
  });

  test('cost DTO rejects false currencies, non-Auto models, absent quota numbers and fabricated known costs', () {
    final values = [
      (() {
        final value = _response();
        value['sdk']['model'] = 'fixed-model';
        return value;
      })(),
      (() {
        final value = _response();
        value['sdk']['currency'] = 'PLN';
        return value;
      })(),
      (() {
        final value = _response(metadata: _metadata());
        value['sdk']['accounts'][0]['metadata']['quota']['quotaSnapshots']['ai_credits']
            .remove('usedRequests');
        return value;
      })(),
      (() {
        final value = _response();
        value['openai']['recent'][1]['estimatedCostMicros'] = -1;
        return value;
      })(),
    ];
    for (final value in values) {
      expect(() => parseWorkspaceCosts(value), throwsA(isA<ApiException>()));
    }
  });

  test(
    'cost history rejects unknown statuses and inconsistent billing states',
    () {
      final cases = [
        for (final status in ['COMPLETED', 'FAILED', 'PAUSED', 'CANCELLED'])
          (status: status, cost: null),
        for (final status in ['QUEUED', 'RUNNING'])
          (status: status, cost: 0),
        (status: 'UNSUPPORTED_STATUS', cost: null),
      ];
      for (final item in cases) {
        final response = _response();
        response['openai']['recent'] = [
          {
            'kind': 'PROJECT_BRIEF',
            'status': item.status,
            'estimatedCostMicros': item.cost,
          },
        ];
        expect(
          () => parseWorkspaceCosts(response),
          throwsA(isA<ApiException>()),
          reason: '${item.status} with cost ${item.cost}',
        );
      }
    },
  );
}
