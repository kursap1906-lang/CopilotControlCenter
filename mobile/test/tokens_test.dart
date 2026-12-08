import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/core/token_amount.dart';
import 'package:copilot_control_center/src/core/token_confirmation.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_token_wallet.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_shell.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _quote({num available = 500}) => {
  'ticket': 'signed-test-ticket',
  'estimatedTokens': 12.5,
  'maximumTokens': 80,
  'availableTokens': available,
  'inputTokens': 3200,
  'automaticContinuation': false,
};

class _WalletApi extends ApiClient {
  final topups = <Map<String, dynamic>>[];
  final keys = <String>{};
  int balance = 0;
  final subscriptions = <Map<String, dynamic>>[];
  int usagePages = 0;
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
    if (path == '/workspace/tokens') {
      return {
        'mode': 'TEST',
        'balance': balance,
        'available': balance,
        'reserved': 0,
        'plan': null,
        'grantMonth': '2026-10',
        'plans': {'starter': 1000, 'pro': 10000, 'business': 50000},
        'topups': [1000, 5000, 20000],
        'entries': <Map<String, dynamic>>[],
      };
    }
    if (path.startsWith('/workspace/tokens/usage')) {
      usagePages++;
      return {
        'operations': [
          {
            'id': 'operation-$usagePages',
            'kind': usagePages == 1 ? 'WORKSPACE_CHAT' : 'PROJECT_BRIEF',
            'status': 'COMPLETED',
            'createdAt': '2026-11-03T10:00:00.000Z',
            'chargedTokens': usagePages == 1 ? 9 : null,
            'providerCostTokens': usagePages == 1 ? 9 : 123,
            'reservedTokens': 0,
            'inputTokens': 2000,
            'outputTokens': 1000,
            'cachedTokens': 500,
            'model': 'fixture-model',
          },
        ],
        'next': usagePages == 1
            ? {'before': '2026-11-03T10:00:00.000Z', 'beforeId': 'operation-1'}
            : null,
      };
    }
    expect(method, 'POST');
    final body = Map<String, dynamic>.from(data! as Map);
    if (path == '/workspace/tokens/subscription') {
      subscriptions.add(body);
      return {'plan': body['plan'], 'mode': 'TEST'};
    }
    expect(path, '/workspace/tokens/topups');
    topups.add(body);
    if (keys.add(body['requestKey'] as String)) {
      balance += body['tokens'] as int;
    }
    if (topups.length == 1) {
      throw const ApiException(
        'NETWORK_ERROR',
        'Synthetic lost topup response',
      );
    }
    return {'tokens': body['tokens'], 'mode': 'TEST'};
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets(
    'usage history shows actual charges, model tokens and older uncharged costs',
    (tester) async {
      final api = _WalletApi();
      await tester.binding.setSurfaceSize(const Size(1000, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkspaceAccountPanel(
              api: api,
              user: const {'displayName': 'Fixture'},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Historia kosztów tokenów'));
      await tester.pumpAndSettle();
      expect(find.text('Pobrano: 9 tokenów'), findsOneWidget);
      expect(find.textContaining('USD'), findsNothing);
      expect(find.textContaining('wejście: 2000'), findsOneWidget);
      await tester.tap(find.text('Pokaż starsze operacje'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Historyczny koszt API: 123 tokenów'),
        findsOneWidget,
      );
      expect(find.text('Pokaż starsze operacje'), findsNothing);
      expect(api.usagePages, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('account identity and wallet controls stay in the sidebar', (
    tester,
  ) async {
    final api = _WalletApi()..balance = 46;
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1280, 900)),
          child: WorkspaceShell(
            page: 0,
            title: 'Pulpit',
            body: const Text('Workspace'),
            banner: 'Workspace',
            status: 'API',
            onNavigate: (_) {},
            onLogout: () {},
            onNotifications: () {},
            accountPanel: WorkspaceAccountPanel(
              api: api,
              user: const {'displayName': 'Ala Example'},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ala Example'), findsOneWidget);
    expect(find.text('Dostępne tokeny'), findsOneWidget);
    expect(find.text('46'), findsOneWidget);
    expect(find.text('Subskrypcja: brak'), findsOneWidget);
    expect(find.text('Doładuj tokeny'), findsOneWidget);
    expect(find.text('Zmień subskrypcję'), findsOneWidget);
  });

  testWidgets('admin navigation is hidden unless the session is an admin', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    Widget shell({required bool showAdminControls}) => MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(1280, 900)),
        child: WorkspaceShell(
          page: 0,
          title: 'Pulpit',
          body: const Text('Workspace'),
          banner: 'Workspace',
          status: 'API',
          onNavigate: (_) {},
          onLogout: () {},
          onNotifications: () {},
          showAdminControls: showAdminControls,
        ),
      ),
    );

    await tester.pumpWidget(shell(showAdminControls: false));
    expect(find.text('Centrum administratora'), findsNothing);
    await tester.pumpWidget(shell(showAdminControls: true));
    expect(find.text('Centrum administratora'), findsOneWidget);
  });

  test('API confirms a server quote before retrying the identical action exactly once', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example/api'));
    var calls = 0;
    var confirmations = 0;
    final body = {'requestKey': 'same-key', 'instructions': 'Analyze the PDF'};
    final api = ApiClient(
      dio: dio,
      confirmTokenQuote: (quote) async {
        confirmations++;
        expect(calls, 1);
        expect(quote['maximumTokens'], 80);
        return true;
      },
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          calls++;
          expect(options.method, 'POST');
          expect(options.path, '/workspace/teams/team/analyses');
          expect(options.data, body);
          if (calls == 1) {
            expect(options.headers['X-AI-Token-Quote'], isNull);
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response(
                  requestOptions: options,
                  statusCode: 409,
                  data: {
                    'error': {'code': 'AI_TOKEN_QUOTE_REQUIRED'},
                    'quote': _quote(),
                  },
                ),
              ),
            );
          } else {
            expect(options.headers['X-AI-Token-Quote'], 'signed-test-ticket');
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 202,
                data: {
                  'analysis': {'id': 'job'},
                },
              ),
            );
          }
        },
      ),
    );
    addTearDown(() => dio.close(force: true));
    final response = await api.request(
      '/workspace/teams/team/analyses',
      method: 'POST',
      data: body,
    );
    expect(response['analysis']['id'], 'job');
    expect(calls, 2);
    expect(confirmations, 1);
  });

  test('declining a quote never submits a paid action', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example/api'));
    var calls = 0;
    final api = ApiClient(dio: dio, confirmTokenQuote: (_) async => false);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          calls++;
          handler.reject(
            DioException(
              requestOptions: options,
              response: Response(
                requestOptions: options,
                statusCode: 409,
                data: {
                  'error': {'code': 'AI_TOKEN_QUOTE_REQUIRED'},
                  'quote': _quote(),
                },
              ),
            ),
          );
        },
      ),
    );
    addTearDown(() => dio.close(force: true));
    await expectLater(
      api.request(
        '/workspace/projects/project/brief-generations',
        method: 'POST',
      ),
      throwsA(
        isA<ApiException>().having(
          (error) => error.code,
          'code',
          'AI_ACTION_CANCELLED',
        ),
      ),
    );
    expect(calls, 1);
  });

  test(
    'a rejected or expired accepted quote is not automatically retried',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example/api'));
      var calls = 0;
      final api = ApiClient(dio: dio, confirmTokenQuote: (_) async => true);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            calls++;
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response(
                  requestOptions: options,
                  statusCode: 409,
                  data: calls == 1
                      ? {
                          'error': {'code': 'AI_TOKEN_QUOTE_REQUIRED'},
                          'quote': _quote(),
                        }
                      : {
                          'error': {
                            'code': 'AI_TOKEN_QUOTE_EXPIRED',
                            'message': 'Wycena wygasła.',
                          },
                        },
                ),
              ),
            );
          },
        ),
      );
      addTearDown(() => dio.close(force: true));
      await expectLater(
        api.request('/workspace/teams/team/analyses', method: 'POST'),
        throwsA(
          isA<ApiException>().having(
            (error) => error.code,
            'code',
            'AI_TOKEN_QUOTE_EXPIRED',
          ),
        ),
      );
      expect(calls, 2);
    },
  );

  testWidgets(
    'quote dialog shows estimate, maximum, balance and prevents unaffordable actions',
    (tester) async {
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: tokenQuoteNavigatorKey,
          home: Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await confirmAiTokenQuote(_quote(available: 20));
              },
              child: const Text('Analyze'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Analyze'));
      await tester.pumpAndSettle();
      expect(find.text('Szacowany koszt: 13 tokenów'), findsOneWidget);
      expect(find.text('Maksymalna rezerwacja: 80 tokenów'), findsOneWidget);
      expect(find.text('Dostępne saldo: 20 tokenów'), findsOneWidget);
      expect(find.textContaining('USD'), findsNothing);
      expect(
        find.text('Tokeny aplikacji nie są tokenami modelu.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Potwierdź i uruchom'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Anuluj'));
      await tester.pumpAndSettle();
      expect(result, false);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('token amounts always round upward to whole tokens', () {
    expect(formatTokenAmount(46.0002), '47');
    expect(formatTokenAmount(-46.0002), '-47');
    expect(formatTokenMicros(460002), '461');
    expect(formatTokenMicros(-15), '-1');
  });

  testWidgets(
    'lost topup response retains the UUID and never grants twice on retry',
    (tester) async {
      final api = _WalletApi();
      await tester.binding.setSurfaceSize(const Size(1000, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkspaceAccountPanel(
                api: api,
                user: const {'displayName': 'Ala Example'},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Ala Example'), findsOneWidget);
      expect(find.text('0'), findsOneWidget);
      for (var attempt = 0; attempt < 2; attempt++) {
        await tester.tap(find.text('Doładuj tokeny'));
        await tester.pumpAndSettle();
        expect(find.textContaining('bez płatności'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Dodaj').first);
        await tester.pumpAndSettle();
        if (attempt == 0) {
          expect(
            find.textContaining('Synthetic lost topup response'),
            findsAtLeastNWidgets(1),
          );
          await tester.tap(find.text('Zamknij'));
          await tester.pumpAndSettle();
          expect(find.text('0'), findsOneWidget);
        }
      }
      expect(api.topups, hasLength(2));
      expect(api.topups.first['requestKey'], api.topups.last['requestKey']);
      expect(find.text('1000'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('subscription options stay available in the account panel', (
    tester,
  ) async {
    final api = _WalletApi();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceAccountPanel(
            api: api,
            user: const {'displayName': 'Ala Example'},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zmień subskrypcję'));
    await tester.pumpAndSettle();
    expect(find.text('STARTER'), findsOneWidget);
    expect(find.text('PRO'), findsOneWidget);
    expect(find.text('BUSINESS'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Wybierz').at(1));
    await tester.pumpAndSettle();
    expect(api.subscriptions, [
      {'plan': 'pro'},
    ]);
    await tester.pumpWidget(const SizedBox());
  });
}
