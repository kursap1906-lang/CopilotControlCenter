import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_maintenance.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_maintenance_overview.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_dashboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _MaintenanceApi extends ApiClient {
  final writes = <({String path, String method, Object? body})>[];
  bool failLoad = false;
  final control = <String, dynamic>{
    'enabled': false,
    'teamId': 'team',
    'intervalMinutes': 1440,
    'tokenConfigured': true,
  };
  final incidents = <Map<String, dynamic>>[
    {
      'id': 'incident',
      'title': 'Błąd zapisu',
      'kind': 'ERROR',
      'severity': 'CRITICAL',
      'status': 'AWAITING_RELEASE',
      'occurrences': 4,
      'report': {
        'reproduction': {
          'steps': ['Otwórz dokument', 'Zapisz'],
        },
      },
      'verification': {'sha': 'abc'},
    },
  ];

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
    if (method == 'GET') {
      if (failLoad) {
        throw const ApiException('OFFLINE', 'Nie można pobrać raportów.');
      }
      return {
        'control': Map<String, dynamic>.from(control),
        'incidents': incidents,
      };
    }
    writes.add((path: path, method: method, body: data));
    if (method == 'PUT') {
      control.addAll(Map<String, dynamic>.from(data! as Map));
    }
    return {'ok': true, 'incidentId': 'feature'};
  }
}

const WorkspaceTeam team = (
  id: 'team',
  name: 'Utrzymanie',
  description: '',
  projectId: 'project',
  leaderProvider: 'OPENAI',
  templateBotIds: [],
  updatedAt: '',
  isWorking: false,
  members: [],
  tasks: [],
);

Future<void> _mount(WidgetTester tester, _MaintenanceApi api) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: WorkspaceMaintenancePanel(
            projectId: 'project',
            teams: const [team],
            api: api,
            onChanged: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'maintenance charts count fetched incidents and filters preserve totals',
    (tester) async {
      final api = _MaintenanceApi();
      api.incidents.addAll([
        {
          'id': 'resolved',
          'title': 'Naprawiony błąd',
          'kind': 'ERROR',
          'severity': 'CRITICAL',
          'status': 'RESOLVED',
          'occurrences': 8,
        },
        {
          'id': 'warning',
          'title': 'Powolna odpowiedź',
          'kind': 'WARNING',
          'severity': 'HIGH',
          'status': 'VERIFYING',
          'occurrences': 2,
        },
        {
          'id': 'feature',
          'title': 'Eksport',
          'kind': 'FEATURE',
          'severity': 'LOW',
          'status': 'OPEN',
          'occurrences': 1,
        },
      ]);
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _mount(tester, api);
      String metric(String title) => tester
          .widget<WorkspaceMetricCard>(
            find.widgetWithText(WorkspaceMetricCard, title),
          )
          .value;
      expect(metric('Otwarte zgłoszenia'), '3');
      expect(metric('Krytyczne nierozwiązane'), '1');
      expect(metric('Czeka na publikację'), '1');
      expect(metric('Zarejestrowane wystąpienia'), '15');
      expect(find.text('Waga zgłoszeń'), findsOneWidget);
      expect(find.text('Postęp obsługi'), findsOneWidget);
      expect(find.text('Rodzaje zgłoszeń'), findsOneWidget);
      final critical = tester.widget<LinearProgressIndicator>(
        find.byWidgetPredicate(
          (widget) =>
              widget is LinearProgressIndicator &&
              widget.semanticsLabel == 'Krytyczne · 2 z 4 zgłoszeń',
        ),
      );
      expect(critical.value, .5);
      final publication = tester.widget<LinearProgressIndicator>(
        find.byWidgetPredicate(
          (widget) =>
              widget is LinearProgressIndicator &&
              widget.semanticsLabel == 'Do publikacji · 1 z 4 zgłoszeń',
        ),
      );
      expect(publication.value, .25);
      final filter = find.widgetWithText(ChoiceChip, 'Do publikacji');
      await tester.ensureVisible(filter);
      await tester.tap(filter);
      await tester.pumpAndSettle();
      expect(find.text('[CRITICAL] Błąd zapisu'), findsOneWidget);
      expect(find.text('[CRITICAL] Naprawiony błąd'), findsNothing);
      expect(find.text('[HIGH] Powolna odpowiedź'), findsNothing);
      expect(metric('Zarejestrowane wystąpienia'), '15');
      final resolved = find.widgetWithText(ChoiceChip, 'Rozwiązane');
      await tester.ensureVisible(resolved);
      await tester.tap(resolved);
      await tester.pumpAndSettle();
      expect(find.text('[CRITICAL] Naprawiony błąd'), findsOneWidget);
      final open = find.widgetWithText(ChoiceChip, 'Nowe');
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      final onlyCritical = find.widgetWithText(FilterChip, 'Tylko krytyczne');
      await tester.ensureVisible(onlyCritical);
      await tester.tap(onlyCritical);
      await tester.pumpAndSettle();
      expect(find.text('Brak zgłoszeń pasujących do filtrów.'), findsOneWidget);
      tester.view.physicalSize = const Size(1400, 1000);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'unavailable maintenance data is not presented as zero and empty data has no fake charts',
    (tester) async {
      final api = _MaintenanceApi()..failLoad = true;
      await _mount(tester, api);
      expect(find.byType(WorkspaceMaintenanceOverview), findsNothing);
      expect(find.textContaining('Nie można pobrać raportów.'), findsOneWidget);
      api.failLoad = false;
      api.incidents.clear();
      await tester.tap(find.byTooltip('Odśwież raporty'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Brak danych do wykresów.'), findsOneWidget);
      expect(find.text('Waga zgłoszeń'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'malformed occurrence counts are reported instead of fabricated as zero',
    (tester) async {
      final api = _MaintenanceApi();
      api.incidents.single['occurrences'] = null;
      await _mount(tester, api);
      expect(
        find.textContaining('Nieprawidłowa odpowiedź systemu utrzymania.'),
        findsOneWidget,
      );
      expect(find.byType(WorkspaceMaintenanceOverview), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('shows daily default, reproduction and owner publication gate', (
    tester,
  ) async {
    final api = _MaintenanceApi();
    await _mount(tester, api);
    expect(find.text('1440'), findsOneWidget);
    final incident = find.text('[CRITICAL] Błąd zapisu');
    await tester.ensureVisible(incident);
    await tester.tap(incident);
    await tester.pumpAndSettle();
    expect(find.textContaining('Otwórz dokument'), findsOneWidget);
    expect(find.textContaining('czeka na Twoją publikację'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'enabling requires consent and persists the chosen team and frequency',
    (tester) async {
      final api = _MaintenanceApi();
      await _mount(tester, api);
      await tester.ensureVisible(find.byType(Switch));
      await tester.tap(find.byType(Switch));
      await tester.enterText(find.widgetWithText(TextField, '1440'), '60');
      await tester.ensureVisible(find.text('Zapisz utrzymanie'));
      await tester.tap(find.text('Zapisz utrzymanie'));
      await tester.pumpAndSettle();
      expect(find.text('Włączyć automatyczne utrzymanie?'), findsOneWidget);
      expect(api.writes, isEmpty);
      await tester.tap(find.text('Włącz utrzymanie'));
      await tester.pumpAndSettle();
      expect(api.writes.single.body, {
        'enabled': true,
        'teamId': 'team',
        'intervalMinutes': 60,
      });
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('submits new functions and reports backend failures explicitly', (
    tester,
  ) async {
    final api = _MaintenanceApi();
    await _mount(tester, api);
    await tester.enterText(
      find.widgetWithText(TextField, 'Nowa funkcja — tytuł'),
      'Eksport CSV',
    );
    await tester.enterText(
      find.widgetWithText(
        TextField,
        'Zakres, oczekiwane zachowanie i kryteria odbioru',
      ),
      'Eksportuj dokumenty bez zmiany ich danych.',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Oczekiwane zachowanie po zmianie'),
      'Użytkownik pobiera poprawny plik CSV.',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Kryteria akceptacji'),
      'Eksport zawiera wszystkie dokumenty.',
    );
    await tester.ensureVisible(find.text('Przekaż funkcję liderowi'));
    await tester.tap(find.text('Przekaż funkcję liderowi'));
    await tester.pumpAndSettle();
    expect(api.writes.single.path, endsWith('/maintenance/features'));
    final body = api.writes.single.body! as Map;
    expect(body['title'], 'Eksport CSV');
    expect(body['requestId'], matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(body['expectedBehavior'], 'Użytkownik pobiera poprawny plik CSV.');
    expect(body['acceptanceCriteria'], 'Eksport zawiera wszystkie dokumenty.');
    expect(body['fileIds'], isEmpty);
    api.failLoad = true;
    await tester.ensureVisible(find.byTooltip('Odśwież raporty'));
    await tester.tap(find.byTooltip('Odśwież raporty'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nie można pobrać raportów.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
