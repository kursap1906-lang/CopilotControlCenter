import 'package:flutter_test/flutter_test.dart';

import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/workspace/bot_catalog.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';

void main() {
  test(
    'server availability overrides stale catalog state on every account',
    () {
      final catalog = BotCatalog(
        roles: const [],
        skills: const [],
        knowledgeBaseVersion: '1.0.0',
        roleGuideCount: 0,
        skillGuideCount: 0,
        availabilityOverrides: {
          'definitions': {'copy-a': true, 'copy-b': true},
        },
      );
      for (final id in ['copy-a', 'copy-b']) {
        final definition = parseWorkspaceBotDefinition({
          'id': id,
          'name': 'Backend',
          'role': 'Backend Developer',
          'description': '',
          'systemPrompt': 'Build APIs.',
          'skills': ['C#'],
          'unavailable': true,
          'template': {'roleId': 'backend-developer'},
        });
        expect(isUnavailableBotDefinition(definition, catalog), isTrue);
      }
    },
  );

  test(
    'QA testing skill stays available despite a stale disabled override',
    () {
      final catalog = BotCatalog(
        roles: const [],
        skills: const [],
        knowledgeBaseVersion: '1.0.0',
        roleGuideCount: 0,
        skillGuideCount: 0,
        availabilityOverrides: {
          'skills': {'qa-testing': false},
        },
      );
      const skill = BotSkillManifest(
        id: 'qa-testing',
        name: 'Testowanie QA',
        kind: 'HAND',
        category: 'Jakość i produkt',
        description: 'Przygotowuje testy.',
        technologyIds: [],
        requiredTechnologyIds: [],
        compatibleRoleIds: [],
        tools: [],
        supportedVersions: [],
        permissions: [],
        knowledgeTopics: [],
        procedures: [],
        competencyTests: [],
        validation: [],
        officialSources: [],
      );

      expect(isUnavailableBotSkill(skill, catalog), isFalse);
    },
  );

  test('parses the versioned bot role and skill manifests', () {
    final catalog = BotCatalog.parse({
      'version': 1,
      'knowledgeBase': {
        'version': '1.0.0',
        'roleGuideCount': 1,
        'skillGuideCount': 1,
      },
      'roles': [
        {
          'id': '3d-modeler',
          'name': 'Modelarz 3D',
          'category': 'Gry i 3D',
          'description': 'Tworzy modele.',
          'compatibleHeadSkills': ['blender'],
          'compatibleHandSkills': ['low-poly-modeling'],
          'requirements': ['Blender'],
          'examples': ['Model low-poly'],
          'limitations': ['Wymaga testu.'],
          'competencyTests': ['Walidacja geometrii.'],
        },
      ],
      'skills': [
        {
          'id': 'blender',
          'name': 'Blender',
          'kind': 'HEAD',
          'category': 'Gry i 3D',
          'description': 'Wiedza o Blenderze.',
          'technologyIds': ['blender'],
          'requiredTechnologyIds': [],
          'compatibleRoleIds': [],
          'tools': [],
          'supportedVersions': [],
          'permissions': [],
          'knowledgeTopics': ['Mesh'],
          'procedures': ['Sprawdź wersję.'],
          'competencyTests': ['Test wiedzy.'],
          'validation': ['Wskaż źródło.'],
          'officialSources': [
            {
              'name': 'Manual',
              'url': 'https://docs.blender.org/manual/en/latest/',
            },
          ],
        },
      ],
    });

    expect(catalog.roles.single.name, 'Modelarz 3D');
    expect(catalog.skills.single.officialSources.single.name, 'Manual');
    expect(catalog.hasPreparedKnowledge, isTrue);
    expect(isUnavailableBotRole(catalog.roles.single), isTrue);
    expect(isUnavailableBotSkill(catalog.skills.single), isTrue);
  });

  test('rejects malformed or non-HTTPS skill sources', () {
    expect(
      () => BotCatalog.parse({
        'version': 1,
        'knowledgeBase': {
          'version': '1.0.0',
          'roleGuideCount': 0,
          'skillGuideCount': 2,
        },
        'roles': [],
        'skills': [
          {
            'id': 'bad',
            'name': 'Bad',
            'kind': 'HEAD',
            'category': 'test',
            'description': 'test',
            'technologyIds': [],
            'requiredTechnologyIds': [],
            'compatibleRoleIds': [],
            'tools': [],
            'supportedVersions': [],
            'permissions': [],
            'knowledgeTopics': [],
            'procedures': [],
            'competencyTests': [],
            'validation': [],
            'officialSources': [
              {'name': 'unsafe', 'url': 'http://example.test'},
            ],
          },
        ],
      }),
      throwsA(isA<ApiException>()),
    );
  });

  test('does not lock unrelated backend roles by category and honors admin overrides', () {
    final catalog = BotCatalog.parse({
      'version': 1,
      'knowledgeBase': {
        'version': '1.0.0',
        'roleGuideCount': 1,
        'skillGuideCount': 2,
      },
      'roles': [
        {
          'id': 'backend-developer',
          'name': 'Backend Developer',
          'category': 'Gry i 3D',
          'description': 'Backend development.',
          'compatibleHeadSkills': ['csharp'],
          'compatibleHandSkills': ['backend-api'],
          'requirements': ['API'],
          'examples': ['Endpoint'],
          'limitations': ['Test required.'],
          'competencyTests': ['Run API tests.'],
        },
      ],
      'skills': [
        {
          'id': 'csharp',
          'name': 'C#',
          'kind': 'HEAD',
          'category': 'Gry i 3D',
          'description': '.NET',
          'technologyIds': ['csharp'],
          'requiredTechnologyIds': [],
          'compatibleRoleIds': [],
          'tools': [],
          'supportedVersions': [],
          'permissions': [],
          'knowledgeTopics': ['C#'],
          'procedures': ['Check types.'],
          'competencyTests': ['Compile.'],
          'validation': ['Run tests.'],
          'officialSources': [
            {
              'name': '.NET',
              'url': 'https://learn.microsoft.com/en-us/dotnet/',
            },
          ],
        },
        {
          'id': 'backend-api',
          'name': 'Backend API',
          'kind': 'HAND',
          'category': 'Gry i 3D',
          'description': 'Backend APIs.',
          'technologyIds': [],
          'requiredTechnologyIds': ['csharp'],
          'compatibleRoleIds': ['backend-developer'],
          'tools': [],
          'supportedVersions': [],
          'permissions': [],
          'knowledgeTopics': ['API'],
          'procedures': ['Validate requests.'],
          'competencyTests': ['Run API tests.'],
          'validation': ['Check responses.'],
          'officialSources': [],
        },
      ],
      'availabilityOverrides': {'roles': {}, 'skills': {}, 'definitions': {}},
    });

    expect(isUnavailableBotRole(catalog.roles.single, catalog), isFalse);
    expect(
      catalog.skills.any((skill) => isUnavailableBotSkill(skill, catalog)),
      isFalse,
    );
  });
}
