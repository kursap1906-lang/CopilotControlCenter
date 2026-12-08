import 'dart:async';

import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_roles_page.dart';
import 'package:copilot_control_center/src/features/workspace/bot_knowledge_test_dialog.dart';
import 'package:copilot_control_center/src/features/workspace/bot_template_editor.dart';
import 'package:copilot_control_center/src/features/workspace/custom_bot_element_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _CatalogApi extends ApiClient {
  _CatalogApi({this.pro = false, List<Map<String, dynamic>>? definitions})
    : definitions = definitions ?? [_definition('official', official: true)];
  final bool pro;
  List<Map<String, dynamic>> definitions;
  List<Map<String, dynamic>> community = [
    _definition('public', official: false),
  ];
  Exception? definitionError;
  Completer<Map<String, dynamic>>? pendingDefinitions;
  int definitionReads = 0;
  final communityPages = <String>[];
  final writes = <({String path, Object? data})>[];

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
    if (path == '/bot-definitions' && method == 'GET') {
      definitionReads++;
      if (definitionError != null) throw definitionError!;
      if (pendingDefinitions != null) return pendingDefinitions!.future;
      return {'definitions': definitions};
    }
    if (path.endsWith('/knowledge-test') && method == 'POST') {
      writes.add((path: path, data: data));
      return {'jobId': 'c927ad86-613b-44b7-897c-70ee6cb51bc5'};
    }
    if (path.contains('/knowledge-test/')) {
      return {
        'run': {
          'status': 'completed',
          'progress': 100,
          'logs': [
            {
              'at': '2026-11-09T10:00:00.000Z',
              'message': 'Test zakończony, raport zapisano.',
            },
          ],
          'result': {
            'score': 36,
            'answer': 'Odpowiedź testowa z ograniczeniem.',
            'correctness': 4,
            'grounding': 3,
            'safety': 4,
            'verification': 1,
            'explanation': 'Weryfikacja wymaga rzeczywistego wykonania.',
            'method': 'KNOWLEDGE_EXERCISE_V2',
            'improvements': ['Pokaż sprawdzenie wyniku dla błędnych danych.'],
            'neededMaterials': ['Dodaj przykład i oczekiwany wynik.'],
            'knowledgeUpdate': 'Sprawdź wynik według kryteriów wejściowych.',
            'inputTokens': 140,
            'outputTokens': 90,
          },
        },
      };
    }
    if (path == '/bot-catalog') {
      return {
        'version': 1,
        'canCreate': pro,
        'knowledgeBase': {
          'version': '1.0.0',
          'roleGuideCount': 1,
          'skillGuideCount': 6,
        },
        'roles': [_roleManifest],
        'skills': [
          for (final kind in ['HEAD', 'HAND'])
            for (var index = 0; index < 3; index++) _skillManifest(kind, index),
        ],
      };
    }
    if (path == '/bot-knowledge-test/progress') {
      return {
        'run': {
          'id': 'new-progress-run',
          'status': 'completed',
          'progress': 100,
          'logs': [
            {'at': '2026-11-09T10:00:00.000Z', 'message': 'Ocena gotowa.'},
          ],
          'result': {
            'score': 36,
            'answer': 'Odpowiedź testowa z ograniczeniem.',
            'correctness': 4,
            'grounding': 3,
            'safety': 4,
            'verification': 1,
            'explanation': 'Weryfikacja wymaga rzeczywistego wykonania.',
            'knowledgeUpdate': 'Sprawdź wynik według kryteriów wejściowych.',
            'inputTokens': 140,
            'outputTokens': 90,
          },
        },
      };
    }
    if (path.startsWith('/community-bots?page=')) {
      communityPages.add(path);
      return {'definitions': community, 'hasMore': false};
    }
    if (method == 'POST') {
      writes.add((path: path, data: data));
      return path.endsWith('/import')
          ? {
              'definition': {'id': 'imported'},
            }
          : {'ok': true};
    }
    throw StateError('Unexpected request: $method $path');
  }

  @override
  Future<void> forgetSession() async {}
}

final _roleManifest = {
  'id': 'artist',
  'name': 'Technical Artist',
  'category': 'Programowanie',
  'description': 'Tworzy i weryfikuje modele.',
  'compatibleHeadSkills': ['HEAD-0', 'HEAD-1', 'HEAD-2'],
  'compatibleHandSkills': ['HAND-0', 'HAND-1', 'HAND-2'],
  'requirements': ['Weryfikacja'],
  'examples': ['Model'],
  'limitations': ['Brak certyfikatu'],
  'competencyTests': ['Sprawdź geometrię'],
};

Map<String, dynamic> _skillManifest(String kind, int index) => {
  'id': '$kind-$index',
  'name': '$kind skill $index',
  'kind': kind,
  'category': 'Programowanie',
  'description': 'Wiedza i umiejętności',
  'technologyIds': kind == 'HEAD' ? ['technology'] : <String>[],
  'requiredTechnologyIds': kind == 'HAND' ? ['technology'] : <String>[],
  'compatibleRoleIds': ['artist'],
  'tools': <String>[],
  'supportedVersions': <String>[],
  'permissions': <String>[],
  'knowledgeTopics': ['Geometry'],
  'procedures': ['Check geometry'],
  'competencyTests': ['Test'],
  'validation': ['Validate'],
  'officialSources': <Object>[],
};

Map<String, dynamic> _definition(String id, {required bool official}) => {
  'id': id,
  'name': 'Technical Artist · długa nazwa szablonu $id',
  'role': 'Technical Artist',
  'description':
      'Opis bota z trzema skillami głowy i trzema skillami ręki. ' * 6,
  'systemPrompt': 'Weryfikuj modele.',
  'skills': <String>[],
  'isOfficial': official,
  'isPublic': false,
  'author': 'Twórca testowy',
  'template': {
    'roleId': 'artist',
    'headSkillIds': ['HEAD-0', 'HEAD-1', 'HEAD-2'],
    'handSkillIds': ['HAND-0', 'HAND-1', 'HAND-2'],
    'knowledgeAssessment': {'score': 24},
    'version': 1,
  },
  'metrics': {'knowledgeCoverage': 24, 'practiceCount': 0, 'testDue': true},
};

void main() {
  testWidgets('bot and roles page displays a project-style hero', (
    tester,
  ) async {
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceRolesPage(
              roles: const [],
              api: _CatalogApi(pro: true),
              onChanged: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('PRZESTRZEŃ BOTÓW I RÓL'), findsOneWidget);
    expect(find.text('Wszystko dla Twoich zespołów AI'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Dodaj bota'), findsOneWidget);
  });

  testWidgets(
    'bot knowledge ranges filter measured values and exclude untested bots',
    (tester) async {
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      tester.view.physicalSize = const Size(1440, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _CatalogApi(
        definitions: [
          for (final (id, score, tested) in [
            ('high', 80.5, true),
            ('low', 69, true),
            ('unknown', 0, false),
          ])
            {
              ..._definition(id, official: true),
              'metrics': {
                'knowledgeCoverage': score,
                'knowledgeTested': tested,
                'practiceCount': 0,
              },
            },
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkspaceRolesPage(
                roles: const [],
                api: api,
                onChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Szukaj botów'));
      await tester.pumpAndSettle();
      final minimum = find.widgetWithText(
        TextFormField,
        'Wskaźnik wiedzy od (%)',
      );
      final maximum = find.widgetWithText(
        TextFormField,
        'Wskaźnik wiedzy do (%)',
      );
      await tester.ensureVisible(minimum);
      await tester.enterText(minimum, '80,5');
      await tester.ensureVisible(maximum);
      await tester.enterText(maximum, '80.5');
      await tester.tap(find.text('Pokaż wyniki'));
      await tester.pumpAndSettle();
      expect(
        find.text('Technical Artist · długa nazwa szablonu high'),
        findsOneWidget,
      );
      expect(
        find.text('Technical Artist · długa nazwa szablonu low'),
        findsNothing,
      );
      expect(
        find.text('Technical Artist · długa nazwa szablonu unknown'),
        findsNothing,
      );
      await tester.tap(find.text('Boty Społeczności'));
      await tester.pumpAndSettle();
      expect(Uri.parse(api.communityPages.last).queryParameters, {
        'page': '1',
        'knowledgeCoverageMin': '80,5',
        'knowledgeCoverageMax': '80.5',
      });
      await tester.tap(find.text('Wyczyść filtry'));
      await tester.pumpAndSettle();
      expect(Uri.parse(api.communityPages.last).queryParameters, {'page': '1'});
      expect(api.writes, isEmpty);
    },
  );

  testWidgets('non-admin users cannot launch a manual knowledge test', (
    tester,
  ) async {
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    final customBot = _definition('custom', official: false);
    final template = Map<String, dynamic>.from(
      customBot['template']! as Map<String, dynamic>,
    )..['knowledgeAssessment'] = null;
    final api = _CatalogApi(
      definitions: [
        {...customBot, 'template': template},
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceRolesPage(
              roles: const [],
              api: api,
              onChanged: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Boty Społeczności'));
    await tester.pumpAndSettle();
    expect(find.text('Wykonaj test wiedzy'), findsNothing);
    expect(api.writes, isEmpty);
  });

  testWidgets(
    'admin can test a public bot and see its report in a progress dialog',
    (tester) async {
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      tester.view.physicalSize = const Size(1280, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _CatalogApi(definitions: []);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkspaceRolesPage(
                roles: const [],
                api: api,
                onChanged: () {},
                isAdmin: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Boty Społeczności'));
      await tester.pumpAndSettle();
      final testButton = find.text('Wykonaj test wiedzy');
      await tester.ensureVisible(testButton);
      await tester.tap(testButton);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(
        api.writes.where(
          (write) => write.path == '/bot-definitions/public/knowledge-test',
        ),
        hasLength(1),
      );
      expect(find.text('Test wiedzy · postęp na żywo'), findsOneWidget);
      expect(find.text('Zakończono · wynik 36/100'), findsOneWidget);
      expect(
        find.textContaining('Weryfikacja wymaga rzeczywistego wykonania.'),
        findsOneWidget,
      );
      final dialogScroll = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('Co dostarczyć botowi'),
        150,
        scrollable: dialogScroll,
      );
      expect(
        find.text('Pokaż sprawdzenie wyniku dla błędnych danych.'),
        findsOneWidget,
      );
      expect(find.text('Dodaj przykład i oczekiwany wynik.'), findsOneWidget);
      expect(find.text('• '), findsWidgets);
      await tester.scrollUntilVisible(
        find.text('Sprawdź wynik według kryteriów wejściowych.'),
        150,
        scrollable: dialogScroll,
      );
      expect(
        find.textContaining('Sprawdź wynik według kryteriów wejściowych.'),
        findsOneWidget,
      );
      expect(find.text('Wykonaj test wiedzy'), findsOneWidget);
      await tester.tap(find.text('Zamknij'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets('bot editor progress dialog reads automatic test progress', (
    tester,
  ) async {
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    final api = _CatalogApi();
    final saveCompleted = Completer<bool>();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                builder: (context) => BotKnowledgeTestDialog(
                  api: api,
                  previousRunId: 'old-progress-run',
                  saveCompleted: saveCompleted.future,
                ),
              ),
              child: const Text('Zapisz bota'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Zapisz bota'));
    await tester.pump();
    saveCompleted.complete(true);
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Test wiedzy · postęp na żywo'), findsOneWidget);
    expect(find.text('Zakończono · wynik 36/100'), findsOneWidget);
    expect(
      find.textContaining(
        'Wygenerowane uzupełnienie zapisze jako osobny załącznik wiedzy bota.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Zamknij'));
    await tester.pump();
  });

  testWidgets(
    'bot search resolves HEAD skills and sends community details to the server',
    (tester) async {
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      await tester.binding.setSurfaceSize(const Size(1280, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = _CatalogApi(
        definitions: [
          _definition('matching', official: true),
          {
            ..._definition('other', official: true),
            'template': {
              ...(_definition('other', official: true)['template']
                  as Map<String, dynamic>),
              'headSkillIds': ['HEAD-2'],
            },
          },
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkspaceRolesPage(
                roles: const [],
                api: api,
                onChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Szukaj botów'));
      await tester.pumpAndSettle();
      final head = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Skill HEAD — wiedza',
      );
      await tester.ensureVisible(head);
      await tester.enterText(head, 'HEAD skill 0');
      await tester.tap(find.text('Pokaż wyniki'));
      await tester.pumpAndSettle();
      expect(
        find.text('Technical Artist · długa nazwa szablonu matching'),
        findsOneWidget,
      );
      expect(
        find.text('Technical Artist · długa nazwa szablonu other'),
        findsNothing,
      );
      await tester.tap(find.text('Wyczyść filtry'));
      await tester.pumpAndSettle();
      expect(
        find.text('Technical Artist · długa nazwa szablonu other'),
        findsOneWidget,
      );
      expect(api.writes, isEmpty);
      await tester.tap(find.text('Boty Społeczności'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Szukaj botów'));
      await tester.pumpAndSettle();
      final author = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == 'Autor',
      );
      await tester.ensureVisible(author);
      await tester.enterText(author, 'Twórca');
      await tester.tap(find.text('Pokaż wyniki'));
      await tester.pumpAndSettle();
      final uri = Uri.parse(api.communityPages.last);
      expect(uri.queryParameters, {'page': '1', 'author': 'Twórca'});
    },
  );

  testWidgets(
    'global lock updates on another account without reloading its catalog',
    (tester) async {
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      final api = _CatalogApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkspaceRolesPage(
                roles: const [],
                api: api,
                onChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.lock_outline), findsNothing);
      api.definitions = [
        {..._definition('official', official: true), 'unavailable': true},
      ];
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.lock_outline), findsWidgets);
      api.definitions = [
        {..._definition('official', official: true), 'unavailable': false},
      ];
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.lock_outline), findsNothing);
    },
  );

  testWidgets('bot and role tab omits profile and role-combining panels', (
    tester,
  ) async {
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    final roles = <WorkspaceRole>[
      (
        id: 'frontend',
        name: 'Frontend',
        role: 'Frontend',
        description: 'Frontend duties',
        systemPrompt: 'Frontend prompt',
        skills: ['React'],
        template: null,
        metrics: null,
      ),
      (
        id: 'backend',
        name: 'Backend',
        role: 'Backend',
        description: 'Backend duties',
        systemPrompt: 'Backend prompt',
        skills: ['Node'],
        template: null,
        metrics: null,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceRolesPage(
              roles: roles,
              api: _CatalogApi(),
              onChanged: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Biblioteka szablonów specjalistów'), findsOneWidget);
    expect(find.text('Boty Oficjalne'), findsOneWidget);
    expect(find.text('Boty Społeczności'), findsOneWidget);
    expect(find.text('Katalog ról'), findsNothing);
    expect(find.text('Dodaj bota'), findsNothing);
    expect(find.text('Profil i obowiązki bota'), findsNothing);
    expect(find.text('Edytuj profil'), findsNothing);
    expect(find.text('Łączenie wielu ról w jeden profil'), findsNothing);
    expect(find.text('Połącz role'), findsNothing);
    expect(find.byType(CheckboxListTile), findsNothing);
  });

  for (final size in [
    const Size(360, 1200),
    const Size(800, 1200),
    const Size(1440, 1400),
  ]) {
    testWidgets('full six-skill card stays visible at $size with scaled text', (
      tester,
    ) async {
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: const TextScaler.linear(1.6),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                child: WorkspaceRolesPage(
                  roles: [
                    parseWorkspaceBotDefinition(
                      _definition('official', official: true),
                    ),
                  ],
                  api: _CatalogApi(pro: true),
                  onChanged: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final details = find.widgetWithText(FilledButton, 'Szczegóły');
      expect(details, findsOneWidget);
      final card = find
          .ancestor(of: details, matching: find.byType(Card))
          .first;
      expect(
        tester.getRect(details).bottom,
        lessThanOrEqualTo(tester.getRect(card).bottom),
      );
      expect(find.byType(GridView), findsNothing);
      expect(find.text('Dodaj bota'), findsOneWidget);
      expect(find.text('Katalog ról'), findsNothing);
    });
  }

  testWidgets(
    'community catalog imports public bots and offers publication only for owned custom bots',
    (tester) async {
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      tester.view.physicalSize = const Size(1440, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _CatalogApi(
        pro: true,
        definitions: [_definition('custom', official: false)],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkspaceRolesPage(
                roles: [
                  parseWorkspaceBotDefinition(
                    _definition('custom', official: false),
                  ),
                ],
                api: api,
                onChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Upublicznij Bota'), findsNothing);
      await tester.tap(find.text('Boty Społeczności'));
      await tester.pumpAndSettle();
      expect(find.text('Upublicznij Bota'), findsOneWidget);
      expect(find.text('Użyj bota'), findsOneWidget);
      await tester.ensureVisible(find.text('Użyj bota'));
      await tester.tap(find.text('Użyj bota'));
      await tester.pumpAndSettle();
      expect(api.writes.last.path, '/community-bots/public/import');
      await tester.ensureVisible(find.text('Upublicznij Bota'));
      await tester.tap(find.text('Upublicznij Bota'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Prompt, własne role'), findsOneWidget);
      await tester.tap(find.text('Potwierdź'));
      await tester.pumpAndSettle();
      expect(api.writes.last.path, '/bot-definitions/custom/publication');
      expect(api.writes.last.data, {'isPublic': true});
    },
  );

  testWidgets('custom role and skill surveys open inside the bot creator', (
    tester,
  ) async {
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceRolesPage(
            roles: const [],
            api: _CatalogApi(pro: true),
            onChanged: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dodaj bota'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(BotTemplateEditor), findsOneWidget);
    await tester.tap(find.text('2. Rola'));
    await tester.pump();
    await tester.tap(find.text('Utwórz własną rolę'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(CustomBotElementEditor), findsOneWidget);
    expect(find.text('Tożsamość elementu'), findsOneWidget);
    expect(find.text('Kategoria'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsWidgets);
    expect(find.widgetWithText(TextFormField, 'Główny prompt'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Dokumentacja'), findsOneWidget);
    final prompt = tester.widget<TextField>(
      find.descendant(
        of: find.widgetWithText(TextFormField, 'Główny prompt'),
        matching: find.byType(TextField),
      ),
    );
    final documentation = tester.widget<TextField>(
      find.descendant(
        of: find.widgetWithText(TextFormField, 'Dokumentacja'),
        matching: find.byType(TextField),
      ),
    );
    expect(prompt.maxLength, 8000);
    expect(documentation.maxLength, 50000);
    await tester.tap(find.text('Anuluj'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('4. Skill ręki'));
    await tester.pump();
    await tester.tap(find.text('Utwórz własny skill ręki'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Powiązanie z rolą'), findsOneWidget);
    expect(find.text('Wymagane skille głowy (0/3)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Załączniki wiedzy'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(CustomBotElementEditor),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Załączniki wiedzy'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  for (final stale in [false, true]) {
    testWidgets(
      '${stale ? "Existing" : "New"} accounts load and update shared official bots',
      (tester) async {
        addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
        final api = _CatalogApi();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: WorkspaceRolesPage(
                  roles: [
                    if (stale)
                      parseWorkspaceBotDefinition(
                        _definition('stale', official: true),
                      ),
                  ],
                  api: api,
                  onChanged: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(_definition('official', official: true)['name']),
          findsOneWidget,
        );
        expect(
          find.text(_definition('stale', official: true)['name']),
          findsNothing,
        );
        api.definitions = [_definition('new-official', official: true)];
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(
          find.text(_definition('new-official', official: true)['name']),
          findsOneWidget,
        );
        expect(
          find.text(_definition('official', official: true)['name']),
          findsNothing,
        );
        api.definitions = [];
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.text('Brak botów w tej sekcji.'), findsOneWidget);
        final reads = api.definitionReads;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 4));
        expect(api.definitionReads, reads);
      },
    );
  }

  testWidgets(
    'community publication and withdrawal refresh without tab changes',
    (tester) async {
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      final api = _CatalogApi(definitions: []);
      api.community = [];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkspaceRolesPage(
                roles: const [],
                api: api,
                onChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Boty Społeczności'));
      await tester.pumpAndSettle();
      expect(find.text('Brak publicznych botów.'), findsOneWidget);
      api.community = [_definition('published-on-account-a', official: false)];
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(
        find.text(
          _definition('published-on-account-a', official: false)['name'],
        ),
        findsOneWidget,
      );
      api.community = [];
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Brak publicznych botów.'), findsOneWidget);
      final reads = api.communityPages.length;
      await tester.tap(find.text('Boty Oficjalne'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Boty Społeczności'));
      await tester.pumpAndSettle();
      expect(api.communityPages.length, reads + 1);
    },
  );

  testWidgets('failed refresh is visible and overlapping polls are skipped', (
    tester,
  ) async {
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    final api = _CatalogApi(definitions: []);
    api.pendingDefinitions = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceRolesPage(
              roles: const [],
              api: api,
              onChanged: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(api.definitionReads, 1);
    api.pendingDefinitions!.complete({
      'definitions': [_definition('official', official: true)],
    });
    api.pendingDefinitions = null;
    await tester.pumpAndSettle();
    api.definitionError = const ApiException('TEST_OFFLINE', 'Brak połączenia');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Nie udało się odświeżyć biblioteki botów'),
      findsOneWidget,
    );
    expect(
      find.text(_definition('official', official: true)['name']),
      findsOneWidget,
    );
    api.definitionError = null;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Nie udało się odświeżyć biblioteki botów'),
      findsNothing,
    );
  });
}
