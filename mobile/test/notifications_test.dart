import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/auth/backend_workspace_app.dart';
import 'package:copilot_control_center/src/features/notifications/notifications_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _NotificationApi extends ApiClient {
  final items = <Map<String, dynamic>>[
    {
      'id': 'notification-0',
      'type': 'PROJECT_COMPLETED',
      'title': 'Projekt gotowy do odbioru',
      'body': 'Zespół zakończył wszystkie etapy projektu.',
      'createdAt': '2026-11-01T10:00:00Z',
      'readAt': null,
    },
  ];
  final calls = <String>[];
  bool fail = false;
  bool invalidResponse = false;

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
    if (path == '/session') {
      return {
        'user': {'id': 'owner'},
        'githubAccounts': <Object>[],
      };
    }
    if (path == '/workspace') {
      return {
        'definitions': <Object>[],
        'projects': <Object>[],
        'teams': <Object>[],
      };
    }
    if (path == '/workspace/settings') {
      return {
        'integrations': <Object>[],
        'security': <String, dynamic>{},
        'automation': {'automaticMerge': true, 'automaticCheckpoints': false},
      };
    }
    if (path == '/bots') return {'bots': <Object>[]};
    if (path == '/notifications/settings') {
      return {
        'enabled': true,
        'channels': <Object>[],
        'channelPreferences': <String, bool>{},
        'categories': <String, bool>{},
        'subscriptions': <Object>[],
      };
    }
    if (path == '/workspace/tokens') {
      return {
        'balance': 0,
        'available': 0,
        'reserved': 0,
        'plans': <String, dynamic>{},
        'topups': <Object>[],
        'entries': <Object>[],
        'mode': 'TEST',
      };
    }
    final uri = Uri.parse(path);
    if (uri.path == '/notifications') {
      if (fail) {
        throw const ApiException(
          'UNAVAILABLE',
          'Nie można pobrać powiadomień.',
        );
      }
      if (invalidResponse) return {'notifications': 'invalid'};
      final cursor = uri.queryParameters['cursor'];
      final start = cursor == null
          ? 0
          : items.indexWhere((item) => item['id'] == cursor) + 1;
      final limit = int.parse(uri.queryParameters['limit'] ?? '30');
      return {
        'notifications': items
            .skip(start)
            .take(limit)
            .map((item) => {...item})
            .toList(),
      };
    }
    if (uri.path.endsWith('/read') && method == 'PATCH') {
      final id = uri.pathSegments[1];
      items.firstWhere((item) => item['id'] == id)['readAt'] =
          '2026-11-01T11:00:00Z';
      return {'id': id, 'read': true};
    }
    throw StateError('Unexpected request: $method $path');
  }
}

Future<void> _mount(
  WidgetTester tester,
  _NotificationApi api, {
  String? route,
}) async {
  tester.view.physicalSize = const Size(1440, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: route == null
          ? const MaterialApp(home: Scaffold(body: NotificationsPage()))
          : BackendWorkspaceApp(
              initialUri: Uri.parse('https://example.test$route'),
            ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('notifications show real content and persist read status', (
    tester,
  ) async {
    final api = _NotificationApi();
    await _mount(tester, api);
    expect(find.text('Projekt gotowy do odbioru'), findsOneWidget);
    expect(
      find.text('Zespół zakończył wszystkie etapy projektu.'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Oznacz jako przeczytane'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('PATCH /notifications/notification-0/read'));
    expect(find.byTooltip('Oznacz jako przeczytane'), findsNothing);
    await _close(tester);
  });

  testWidgets(
    'notifications refresh automatically and retain content on errors',
    (tester) async {
      final api = _NotificationApi();
      await _mount(tester, api);
      api.items.insert(0, {
        ...api.items.first,
        'id': 'new',
        'title': 'Nowy raport',
      });
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.text('Nowy raport'), findsOneWidget);
      api.fail = true;
      await tester.tap(find.byTooltip('Odśwież'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Nie można pobrać powiadomień.'),
        findsOneWidget,
      );
      expect(find.text('Nowy raport'), findsOneWidget);
      api.fail = false;
      await tester.tap(find.byTooltip('Ponów'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Nie można pobrać powiadomień.'),
        findsNothing,
      );
      await _close(tester);
    },
  );

  testWidgets('older notifications are paginated instead of silently omitted', (
    tester,
  ) async {
    final api = _NotificationApi();
    api.items.addAll(
      List.generate(
        30,
        (index) => {
          ...api.items.first,
          'id': 'notification-${index + 1}',
          'title': 'Zdarzenie ${index + 1}',
          'readAt': '2026-11-01T11:00:00Z',
        },
      ),
    );
    await _mount(tester, api);
    final more = find.text('Wczytaj starsze powiadomienia');
    await tester.scrollUntilVisible(more, 500);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(
      api.calls,
      contains('GET /notifications?limit=30&cursor=notification-29'),
    );
    await tester.scrollUntilVisible(find.text('Zdarzenie 30'), 300);
    expect(find.text('Zdarzenie 30'), findsOneWidget);
    expect(more, findsNothing);
    await _close(tester);
  });

  testWidgets(
    'malformed notification responses show an error rather than an empty inbox',
    (tester) async {
      final api = _NotificationApi()..invalidResponse = true;
      await _mount(tester, api);
      expect(
        find.textContaining('nieprawidłową listę powiadomień'),
        findsOneWidget,
      );
      expect(find.text('Nie ma nowych powiadomień.'), findsNothing);
      await _close(tester);
    },
  );

  testWidgets(
    'workspace bell opens the real inbox in the authenticated scope',
    (tester) async {
      final api = _NotificationApi();
      await _mount(tester, api, route: '/workspace');
      await tester.tap(find.byTooltip('Powiadomienia'));
      await tester.pumpAndSettle();
      expect(find.text('Powiadomienia SDK'), findsNothing);
      expect(find.text('Powiadomienia'), findsWidgets);
      expect(find.text('Projekt gotowy do odbioru'), findsOneWidget);
      await tester.tap(find.text('Zamknij'));
      await tester.pumpAndSettle();
      expect(find.byType(NotificationsPage), findsNothing);
      await _close(tester);
    },
  );

  testWidgets(
    'Discord authorization returns to notification settings with cancellation feedback',
    (tester) async {
      final api = _NotificationApi();
      await _mount(
        tester,
        api,
        route: '/workspace?tab=settings&section=notifications&notification=discord_cancelled',
      );
      expect(find.text('Powiadomienia przeglądarkowe'), findsOneWidget);
      expect(find.text('Discord'), findsOneWidget);
      expect(
        find.textContaining('Anulowano autoryzację Discord.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ChoiceChip>(
              find.widgetWithText(ChoiceChip, 'Powiadomienia'),
            )
            .selected,
        isTrue,
      );
      await _close(tester);
    },
  );

  testWidgets(
    'push and email notification route opens the authenticated inbox',
    (tester) async {
      final api = _NotificationApi();
      await _mount(tester, api, route: '/notifications');
      expect(find.text('Nie znaleziono strony panelu.'), findsNothing);
      expect(find.text('Projekt gotowy do odbioru'), findsOneWidget);
      expect(api.calls, contains('GET /session'));
      await _close(tester);
    },
  );
}
