import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/schedule/demo_schedule_page.dart';
import 'package:copilot_control_center/src/features/schedule/project_schedule_dialog.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _schedule = (
  timezone: 'Europe/Warsaw',
  enabled: true,
  allTeams: true,
  teamIds: <String>[],
  windows: [
    (day: 0, start: '09:00', end: '17:00'),
    (day: 1, start: '09:00', end: '17:00'),
    (day: 2, start: '09:00', end: '17:00'),
    (day: 3, start: '09:00', end: '17:00'),
    (day: 4, start: '09:00', end: '17:00'),
  ],
  exceptions: <WorkspaceCalendarException>[],
);

Widget _page({
  List<WorkspaceCalendarProject> projects = const [],
  WorkspaceTeamSchedule? schedule = _schedule,
  Map<String, WorkspaceTeamSchedule> teamSchedules = const {},
  WorkspaceCosts? costs,
  Future<WorkspaceCalendarActivityResult> Function(DateTime, DateTime)?
  loadActivities,
  Future<void> Function(String, WorkspaceTeamSchedule)? onSaveTeam,
}) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: TeamSchedulePage(
        teamCount: 2,
        botCount: 4,
        schedule: schedule,
        teamSchedules: teamSchedules,
        costs: costs,
        costsLoading: false,
        projects: projects,
        loadActivities: loadActivities,
        onSaveTeam: onSaveTeam,
      ),
    ),
  ),
);

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label).first;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

const _project = (
  id: 'project-a',
  name: 'Portal',
  teams: [(id: 'team-a', name: 'Frontend'), (id: 'team-b', name: 'Backend')],
);

void main() {
  testWidgets('calendar removes the legacy hours, expenses, and week preview', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _page(projects: [_project], onSaveTeam: (_, _) async {}),
    );
    await tester.pumpAndSettle();

    expect(find.text('Kalendarz zespołów'), findsOneWidget);
    expect(find.text('Aktywność w danym dniu'), findsOneWidget);
    expect(find.text('Harmonogramy projektów'), findsOneWidget);
    expect(find.text('Portal'), findsOneWidget);
    expect(find.text('Wspólne godziny pracy'), findsNothing);
    expect(find.text('Zapisz wspólny harmonogram'), findsNothing);
    expect(find.text('Podgląd tygodnia'), findsNothing);
    expect(find.textContaining('Wydatki'), findsNothing);
    expect(find.text('Wydane kredyty AI'), findsNothing);
    expect(find.byType(DropdownButtonFormField<String?>), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide calendar places the selected-day activity beside it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_page());
    await tester.pumpAndSettle();

    final calendar = find
        .ancestor(
          of: find.text('Kalendarz zespołów'),
          matching: find.byType(Card),
        )
        .first;
    final activity = find
        .ancestor(
          of: find.text('Aktywność w danym dniu'),
          matching: find.byType(Card),
        )
        .first;
    expect(
      tester.getTopLeft(calendar).dx,
      lessThan(tester.getTopLeft(activity).dx),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('project opens full screen with first team selected by default', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? savedTeamId;
    WorkspaceTeamSchedule? savedSchedule;

    await tester.pumpWidget(
      _page(
        schedule: null,
        projects: [_project],
        onSaveTeam: (teamId, value) async {
          savedTeamId = teamId;
          savedSchedule = value;
        },
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, 'Portal');

    expect(tester.getSize(find.byType(Dialog)), const Size(390, 844));
    expect(find.text('Harmonogram projektu'), findsOneWidget);
    expect(find.text('Prognoza według harmonogramu'), findsOneWidget);
    expect(find.text('40 h'), findsNWidgets(2));

    final frontend = find.widgetWithText(ChoiceChip, 'Frontend');
    final backend = find.widgetWithText(ChoiceChip, 'Backend');
    expect(tester.widget<ChoiceChip>(frontend).selected, isTrue);
    expect(tester.widget<ChoiceChip>(backend).selected, isFalse);

    await tester.tap(backend);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(frontend).selected, isFalse);
    expect(tester.widget<ChoiceChip>(backend).selected, isTrue);

    await _tap(tester, 'Zapisz harmonogram');
    expect(savedTeamId, 'team-b');
    expect(savedSchedule!.enabled, isTrue);
    expect(savedSchedule!.windows.map((window) => window.day), [0, 1, 2, 3, 4]);
    expect(find.text('Harmonogram projektu'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('calendar shows selected-day activity and credits', (
    tester,
  ) async {
    final now = DateTime.now();
    final date =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    await tester.pumpWidget(
      _page(
        loadActivities: (_, _) async => (
          activities: [
            (
              id: 'pdf-1',
              date: date,
              createdAt: now.toIso8601String(),
              kind: 'PROJECT_BRIEF',
              title: 'Generowanie PDF',
              status: 'COMPLETED',
              detail: 'Generowanie PDF · Portal',
              teamName: null,
              projectName: 'Portal',
              credits: 42,
            ),
          ],
          truncated: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Aktywność w danym dniu'), findsOneWidget);
    expect(find.text('Generowanie PDF'), findsOneWidget);
    expect(find.textContaining('42 kred.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('calendar DTO rejects invalid schedule windows and activity dates', () {
    expect(
      () => parseWorkspaceTeamSchedule({
        'timezone': 'UTC',
        'enabled': true,
        'allTeams': false,
        'teamIds': ['team-a'],
        'windows': [
          {'day': 7, 'start': '17:00', 'end': '09:00'},
        ],
        'exceptions': [],
      }),
      throwsA(isA<ApiException>()),
    );
    expect(
      () => parseWorkspaceCalendarActivityResult({
        'truncated': false,
        'activities': [
          {
            'id': 'activity',
            'date': '2026-02-30',
            'createdAt': '2026-02-30T12:00:00Z',
            'kind': 'PROJECT_BRIEF',
            'title': 'Generowanie PDF',
            'status': 'COMPLETED',
            'detail': 'Opis',
            'teamName': null,
            'projectName': null,
            'credits': 10,
          },
        ],
      }),
      throwsA(isA<ApiException>()),
    );
  });
}
