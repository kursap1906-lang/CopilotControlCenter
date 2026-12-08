import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/workspace/bot_catalog.dart';
import 'package:copilot_control_center/src/features/workspace/bot_template_editor.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_catalog_search.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_search.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_team_search.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _skill(String id, String name, String kind) => {
  'id': id,
  'name': name,
  'kind': kind,
  'category': 'Programowanie',
  'description': 'Interfejs i testy',
  'technologyIds': ['react'],
  'requiredTechnologyIds': ['react'],
  'compatibleRoleIds': ['web'],
  'tools': ['Vitest'],
  'supportedVersions': ['19'],
  'permissions': <String>[],
  'knowledgeTopics': ['Dostępność'],
  'procedures': <String>[],
  'competencyTests': <String>[],
  'validation': <String>[],
  'officialSources': <Object>[],
};

BotCatalog _catalog() => BotCatalog.parse({
  'version': 1,
  'canCreate': false,
  'knowledgeBase': {'version': '1', 'roleGuideCount': 2, 'skillGuideCount': 3},
  'roles': [
    for (final name in ['Frontend', 'Backend'])
      {
        'id': name == 'Frontend' ? 'web' : 'backend',
        'name': name,
        'category': 'Programowanie',
        'description': name == 'Frontend' ? 'Dostępne interfejsy' : 'Serwery',
        'compatibleHeadSkills': ['react-head', 'testing-head'],
        'compatibleHandSkills': ['react-hand'],
        'requirements': ['Weryfikacja'],
        'examples': <String>[],
        'limitations': <String>[],
        'competencyTests': <String>[],
      },
  ],
  'skills': [
    _skill('react-head', 'React knowledge', 'HEAD'),
    _skill('testing-head', 'Testing knowledge', 'HEAD'),
    _skill('react-hand', 'React implementation', 'HAND'),
  ],
});

WorkspaceRole _bot() => parseWorkspaceBotDefinition({
  'id': 'bot',
  'name': 'Specjalista UI',
  'role': 'Frontend',
  'description': '',
  'systemPrompt': 'Prompt',
  'skills': ['React knowledge'],
  'template': {
    'roleId': 'web',
    'headSkillIds': ['react-head'],
  },
});

WorkspaceTeam _team({
  String id = 'team',
  String? projectId,
  bool working = false,
  List<String> botIds = const ['bot'],
}) => (
  id: id,
  name: 'Zespół UI',
  description: 'Interfejs',
  projectId: projectId,
  leaderProvider: 'OPENAI',
  templateBotIds: botIds,
  updatedAt: '2026-11-03T00:00:00Z',
  isWorking: working,
  members: <WorkspaceMember>[],
  tasks: <WorkspaceTask>[],
);

void main() {
  test('role and skill detail filters combine with availability', () {
    final catalog = _catalog();
    expect(
      matchesWorkspaceRoleSearch(
        const WorkspaceSearchQuery({
          'name': 'front',
          'requirements': 'weryfikacja',
          'skill': 'React knowledge',
          'availability': 'available',
        }),
        catalog.roles.first,
        catalog,
      ),
      isTrue,
    );
    expect(
      matchesWorkspaceRoleSearch(
        const WorkspaceSearchQuery({'name': 'front'}),
        catalog.roles.last,
        catalog,
      ),
      isFalse,
    );
    expect(
      matchesWorkspaceSkillSearch(
        const WorkspaceSearchQuery({
          'name': 'React',
          'technology': 'react',
          'role': 'Frontend',
          'tools': 'Vitest',
          'version': '19',
          'topics': 'dostepnosc',
        }),
        catalog.skills.first,
        catalog,
      ),
      isTrue,
    );
    expect(
      matchesWorkspaceSkillSearch(
        const WorkspaceSearchQuery({'tools': 'Unreal'}),
        catalog.skills.first,
        catalog,
      ),
      isFalse,
    );
    expect(
      matchesWorkspaceSkillSearch(
        const WorkspaceSearchQuery({'availability': 'blocked'}),
        catalog.skills.first,
        catalog,
      ),
      isFalse,
    );
  });

  test('team filters search assigned definitions and numeric bot counts', () {
    final bot = _bot();
    const query = WorkspaceSearchQuery({
      'name': 'UI',
      'bot': 'Specjalista',
      'role': 'Frontend',
      'skill': 'React',
      'source': 'template',
      'status': 'idle',
      'botCountMin': '1',
      'botCountMax': '1',
    });
    expect(matchesWorkspaceTeamSearch(query, _team(), [bot]), isTrue);
    expect(
      matchesWorkspaceTeamSearch(query, _team(working: true), [bot]),
      isFalse,
    );
    expect(
      matchesWorkspaceTeamSearch(query, _team(projectId: 'project'), [bot]),
      isFalse,
    );
    expect(
      matchesWorkspaceTeamSearch(query, _team(botIds: []), [bot]),
      isFalse,
    );
    final team = _team(projectId: 'project');
    final projectTeam = (
      id: team.id,
      name: team.name,
      description: team.description,
      projectId: team.projectId,
      leaderProvider: team.leaderProvider,
      templateBotIds: <String>[],
      updatedAt: team.updatedAt,
      isWorking: false,
      tasks: team.tasks,
      members: <WorkspaceMember>[
        (
          id: 'member',
          botId: 'instance',
          parentId: null,
          definitionId: bot.id,
          name: 'Instancja UI',
          status: 'IDLE',
          schedule: null,
          stages: <WorkspaceStage>[],
        ),
      ],
    );
    expect(
      matchesWorkspaceTeamSearch(
        const WorkspaceSearchQuery({
          'bot': 'Instancja',
          'skill': 'React',
          'source': 'project',
          'botCountMin': '1',
        }),
        projectTeam,
        [bot],
      ),
      isTrue,
    );
  });

  testWidgets(
    'role and HEAD/HAND searches preserve selected bot configuration',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final definition = parseWorkspaceBotDefinition({
        'id': 'bot',
        'name': 'Bot',
        'role': 'Frontend',
        'description': '',
        'systemPrompt': 'Prompt',
        'skills': ['React knowledge'],
        'template': {
          'roleId': 'web',
          'headSkillIds': ['react-head'],
          'handSkillIds': ['react-hand'],
        },
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BotTemplateEditor(
              api: ApiClient(),
              catalog: _catalog(),
              definition: definition,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      Future<void> tap(String text) async {
        final target = find.text(text).first;
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pump(const Duration(milliseconds: 400));
      }

      Future<void> search(String title, String label, String value) async {
        await tap(title);
        final field = find.byWidgetPredicate(
          (widget) =>
              widget is TextField && widget.decoration?.labelText == label,
        );
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tap('Pokaż wyniki');
      }

      await tap('2. Rola');
      await search('Szukaj ról', 'Nazwa roli', 'Frontend');
      expect(find.text('Frontend'), findsWidgets);
      expect(find.text('Backend'), findsNothing);
      await tap('Wyczyść filtry');
      expect(find.text('Backend'), findsOneWidget);
      await tap('3. Skill głowy');
      await search('Szukaj skilli HEAD', 'Nazwa skilla', 'Testing');
      expect(
        find.widgetWithText(Draggable<BotSkillManifest>, 'Testing knowledge'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(Draggable<BotSkillManifest>, 'React knowledge'),
        findsNothing,
      );
      expect(find.widgetWithText(InputChip, 'React knowledge'), findsOneWidget);
      await tap('Wyczyść filtry');
      expect(
        find.widgetWithText(Draggable<BotSkillManifest>, 'React knowledge'),
        findsOneWidget,
      );
      await tap('4. Skill ręki');
      await search('Szukaj skilli HAND', 'Nazwa skilla', 'missing');
      expect(
        find.widgetWithText(
          Draggable<BotSkillManifest>,
          'React implementation',
        ),
        findsNothing,
      );
      expect(
        find.widgetWithText(InputChip, 'React implementation'),
        findsOneWidget,
      );
      await tap('Wyczyść filtry');
      expect(
        find.widgetWithText(
          Draggable<BotSkillManifest>,
          'React implementation',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}
