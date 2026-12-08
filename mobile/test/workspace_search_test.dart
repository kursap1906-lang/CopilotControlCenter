import 'package:copilot_control_center/src/features/workspace/workspace_bot_search.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_search.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

void main() {
  test('metric ranges are inclusive, numeric and exclude unknown values', () {
    final bot = parseWorkspaceBotDefinition({
      'id': 'bot',
      'name': 'Specialist',
      'role': 'Developer',
      'description': '',
      'systemPrompt': 'Prompt',
      'skills': <String>[],
      'metrics': {
        'knowledgeCoverage': 80.5,
        'knowledgeTested': true,
        'practiceCount': 12,
        'effectiveness': 71,
        'competencyIndex': 74,
        'ratingCount': 10,
      },
    });
    const query = WorkspaceSearchQuery({
      'knowledgeCoverageMin': '80,5',
      'knowledgeCoverageMax': '80.5',
      'practiceCountMin': '12',
      'practiceCountMax': '12',
      'ratingCountMin': '10',
      'effectivenessMin': '71',
      'competencyIndexMax': '74',
    });
    expect(matchesWorkspaceBotSearch(query, bot, null), isTrue);
    expect(
      matchesWorkspaceBotSearch(
        const WorkspaceSearchQuery({'knowledgeCoverageMin': '81'}),
        bot,
        null,
      ),
      isFalse,
    );
    final unknown = (
      id: bot.id,
      name: bot.name,
      role: bot.role,
      description: bot.description,
      systemPrompt: bot.systemPrompt,
      skills: bot.skills,
      template: bot.template,
      metrics: <String, dynamic>{
        'knowledgeCoverage': 0,
        'knowledgeTested': false,
        'effectiveness': null,
      },
    );
    expect(
      matchesWorkspaceBotSearch(
        const WorkspaceSearchQuery({'knowledgeCoverageMin': '0'}),
        unknown,
        null,
      ),
      isFalse,
    );
    expect(
      matchesWorkspaceBotSearch(
        const WorkspaceSearchQuery({'effectivenessMax': '100'}),
        unknown,
        null,
      ),
      isFalse,
    );
  });

  testWidgets('numeric filter tiles validate ranges and accept decimal comma', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    WorkspaceSearchQuery? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceSearchButton(
            title: 'Szukaj wskaźników',
            fields: const [
              WorkspaceSearchField(
                'scoreMin',
                'Wiedza od',
                Icons.school_outlined,
                numeric: true,
                maximum: 100,
              ),
              WorkspaceSearchField(
                'scoreMax',
                'Wiedza do',
                Icons.school_outlined,
                numeric: true,
                maximum: 100,
              ),
              WorkspaceSearchField(
                'countMin',
                'Liczba użyć',
                Icons.history,
                numeric: true,
                integer: true,
                maximum: 2147483647,
              ),
            ],
            value: const WorkspaceSearchQuery(),
            onChanged: (value) => result = value,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Szukaj wskaźników'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Wiedza od'), '101');
    await tester.tap(find.text('Pokaż wyniki'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(find.text('Podaj liczbę od 0 do 100.'), findsOneWidget);
    await tester.enterText(field('Wiedza od'), '80');
    await tester.enterText(field('Wiedza do'), '70');
    await tester.tap(find.text('Pokaż wyniki'));
    await tester.pumpAndSettle();
    expect(
      find.text('Wartość „do” nie może być mniejsza niż „od”.'),
      findsOneWidget,
    );
    await tester.enterText(field('Wiedza do'), '90');
    await tester.enterText(field('Liczba użyć'), '1.5');
    await tester.tap(find.text('Pokaż wyniki'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(
      find.text('Podaj liczbę całkowitą od 0 do 2147483647.'),
      findsOneWidget,
    );
    await tester.enterText(field('Wiedza od'), '80,5');
    await tester.enterText(field('Liczba użyć'), '12');
    await tester.tap(find.text('Pokaż wyniki'));
    await tester.pumpAndSettle();
    expect(result?.values, {
      'scoreMin': '80,5',
      'scoreMax': '90',
      'countMin': '12',
    });
    expect(tester.takeException(), isNull);
  });

  test('search combines fields and terms, ignores case and Polish accents', () {
    const query = WorkspaceSearchQuery({
      'name': 'ZOLTY bot',
      'skill': 'React TypeScript',
    });
    expect(
      query.matches({
        'name': ['Żółty Bot'],
        'skill': ['React', 'TypeScript'],
      }),
      isTrue,
    );
    expect(
      query.matches({
        'name': ['Żółty Bot'],
        'skill': ['React'],
      }),
      isFalse,
    );
    expect(
      query.matches({
        'name': ['Inny Bot'],
        'skill': ['React', 'TypeScript'],
      }),
      isFalse,
    );
    expect(const WorkspaceSearchQuery({'name': '  '}).matches({}), isTrue);
    expect(
      const WorkspaceSearchQuery({'name': '%_'}).matches({
        'name': ['Other'],
      }),
      isFalse,
    );
  });

  test('bot search resolves snapshot skills and distinguishes HEAD from HAND without catalog', () {
    final bot = parseWorkspaceBotDefinition({
      'id': 'bot',
      'name': 'Specjalista',
      'role': 'Własna rola',
      'description': 'Opis',
      'systemPrompt': 'Prompt',
      'skills': <String>[],
      'author': 'Twórca',
      'template': {
        'roleId': 'custom-role',
        'roleManifest': {'name': 'Własna rola', 'category': 'Programowanie'},
        'headSkillId': 'custom-head',
        'handSkillIds': ['custom-hand'],
        'skillManifests': [
          {
            'id': 'custom-head',
            'name': 'Wiedza React',
            'kind': 'HEAD',
            'technologyIds': ['typescript'],
          },
          {
            'id': 'custom-hand',
            'name': 'Testowanie UI',
            'kind': 'HAND',
            'requiredTechnologyIds': ['react'],
          },
        ],
      },
    });
    final data = workspaceBotSearchData(bot, null);
    expect(
      const WorkspaceSearchQuery({
        'role': 'custom-role',
        'head': 'React',
        'hand': 'Testowanie',
        'technology': 'typescript',
        'category': 'Programowanie',
        'author': 'tworca',
      }).matches(data),
      isTrue,
    );
    expect(
      const WorkspaceSearchQuery({'hand': 'Wiedza React'}).matches(data),
      isFalse,
    );
    expect(
      const WorkspaceSearchQuery({'skill': 'React Testowanie'}).matches(data),
      isTrue,
    );
  });

  for (final size in [const Size(390, 844), const Size(1280, 900)]) {
    testWidgets('tiled dialog applies, cancels and clears at $size', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var query = const WorkspaceSearchQuery();
      var changes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => WorkspaceSearchButton(
                title: 'Szukaj rzeczy',
                value: query,
                fields: const [
                  WorkspaceSearchField(
                    'name',
                    'Nazwa',
                    Icons.badge_outlined,
                    suggestions: ['Żółty Bot'],
                  ),
                  WorkspaceSearchField(
                    'status',
                    'Status',
                    Icons.pending_actions,
                    options: {'active': 'Aktywne', 'closed': 'Zamknięte'},
                  ),
                ],
                onChanged: (value) => setState(() {
                  query = value;
                  changes++;
                }),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.text('Szukaj rzeczy'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, 'Żółty Bot'));
      await tester.tap(find.text('Aktywne'));
      await tester.tap(find.text('Anuluj'));
      await tester.pumpAndSettle();
      expect(changes, 0);
      await tester.tap(find.text('Szukaj rzeczy'));
      await tester.pumpAndSettle();
      await tester.enterText(field('Nazwa'), 'Bot');
      await tester.tap(find.text('Aktywne'));
      await tester.tap(find.text('Pokaż wyniki'));
      await tester.pumpAndSettle();
      expect(query.values, {'name': 'Bot', 'status': 'active'});
      expect(find.text('Nazwa: Bot'), findsOneWidget);
      await tester.tap(find.text('Szukaj rzeczy'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field('Nazwa')).controller!.text, 'Bot');
      await tester.tap(find.text('Wyczyść kryteria'));
      await tester.tap(find.text('Pokaż wyniki'));
      await tester.pumpAndSettle();
      expect(query.isEmpty, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('bot search dialog scrolls on a narrow screen with scaled text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: WorkspaceSearchButton(
            title: 'Szukaj botów',
            fields: workspaceBotSearchFields,
            value: const WorkspaceSearchQuery(),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Szukaj botów'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(field('Autor'));
    await tester.enterText(field('Autor'), 'Twórca');
    await tester.tap(find.text('Pokaż wyniki'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
