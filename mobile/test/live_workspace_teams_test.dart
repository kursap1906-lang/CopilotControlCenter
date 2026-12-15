import 'dart:typed_data';

import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/auth/backend_workspace_app.dart';
import 'package:copilot_control_center/src/features/workspace/demo_attachments.dart';
import 'package:copilot_control_center/src/features/workspace/demo_collaboration.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_roadmap.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_team_control.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_tasks.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/file_picker_fake.dart';

class _TeamApi extends ApiClient {
  final definitions = [
    for (final (id, name) in [('dev', 'Developer'), ('tester', 'Tester')])
      <String, dynamic>{
        'id': id,
        'name': name,
        'role': '$name role',
        'description': '',
        'systemPrompt': '$name instructions',
        'skills': <String>[],
      },
  ];
  final project = <String, dynamic>{
    'id': 'project',
    'name': 'Shared repository',
    'description': '',
    'repository': 'owner/repository',
    'mainGithubAccountId': 'main',
    'brief': 'Shared specification',
    'repositoryContext': '',
    'files': <Map<String, dynamic>>[],
    'documents': <Object>[],
    'tasks': <Map<String, dynamic>>[],
  };
  final teams = <Map<String, dynamic>>[];
  final writes = <({String path, String method, Map<String, dynamic> body})>[];
  Map<String, dynamic>? execution;
  List<Map<String, dynamic>> roadmap = [
    {
      'id': 'initial-plan',
      'title': 'Istniejące zadania',
      'description': '',
      'dueDate': null,
      'fields': <String, String>{},
      'status': 'PLANNED',
      'dependsOn': <String>[],
      'position': {'x': 20, 'y': 20},
    },
  ];
  ApiException? saveError;
  ApiException? loadError;
  int _sequence = 0;
  Map<String, dynamic> teamSchedule = {
    'timezone': 'UTC',
    'enabled': false,
    'allTeams': true,
    'teamIds': <String>[],
    'windows': <Map<String, dynamic>>[],
    'exceptions': <Map<String, dynamic>>[],
  };
  final List<Map<String, dynamic>> calendarActivities = [];

  Map<String, dynamic> _member(String teamId, Map<String, dynamic> input) {
    final definition = definitions.firstWhere(
      (role) => role['id'] == input['definitionId'],
    );
    final botId = 'instance-$teamId-${input['definitionId']}';
    return {
      'id': 'membership-$botId',
      'botId': botId,
      'parentId': null,
      'bot': {
        'id': botId,
        'name': definition['name'],
        'definitionId': definition['id'],
        'projectId': project['id'],
        'status': 'IDLE',
        'workSchedule': null,
        'stages': <Object>[],
      },
    };
  }

  Map<String, dynamic> seedTeam(String name, {bool onlyDeveloper = false}) {
    final id = 'team-${++_sequence}';
    final team = <String, dynamic>{
      'id': id,
      'name': name,
      'description': '',
      'projectId': project['id'],
      'leaderProvider': 'GITHUB',
      'botDefinitionIds': ['dev', if (!onlyDeveloper) 'tester'],
      'updatedAt': '2026-10-26T12:00:00.000Z',
      'isWorking': false,
      'bots': [
        if (definitions.any((definition) => definition['id'] == 'dev'))
          _member(id, {'definitionId': 'dev', 'githubAccountId': 'main'}),
        if (!onlyDeveloper &&
            definitions.any((definition) => definition['id'] == 'tester'))
          _member(id, {'definitionId': 'tester', 'githubAccountId': 'other'}),
      ],
      'tasks': <Map<String, dynamic>>[],
    };
    teams.add(team);
    return team;
  }

  Map<String, dynamic> addTask(
    Map<String, dynamic> team,
    Map<String, dynamic> body,
  ) {
    final task = <String, dynamic>{
      'id': 'task-${++_sequence}',
      'status': 'TODO',
      'description': '',
      'priority': 'NORMAL',
      'milestoneId': 'initial-plan',
      ...body,
      'teamId': team['id'],
    };
    (team['tasks'] as List).add(task);
    (project['tasks'] as List).add(task);
    return task;
  }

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
    if (path == '/workspace/ai-recovery' && method == 'GET') {
      return {'recovery': null};
    }
    if (path == '/workspace/project-brief/pending' && method == 'GET') {
      return {'generations': <Object>[]};
    }
    if (path.endsWith('/brief-survey')) return {'draft': null};
    if (path == '/workspace/projects/project/maintenance' && method == 'GET') {
      return {
        'control': {'enabled': false, 'intervalMinutes': 1440, 'teamId': null},
        'incidents': <Map<String, dynamic>>[],
      };
    }
    if (path == '/bot-catalog' && method == 'GET') {
      return {
        'version': 1,
        'knowledgeBase': {
          'version': '1.0.0',
          'roleGuideCount': 0,
          'skillGuideCount': 0,
        },
        'roles': <Object>[],
        'skills': <Object>[],
      };
    }
    if (path.endsWith('/analyses') && method == 'GET') {
      return {
        'enabled': true,
        'model': 'fixture-model',
        'maximumCostMicros': 1000000,
        'chatMaximumCostMicros': 1000000,
        'limitScope': 'ACTION',
        'analyses': <Object>[],
      };
    }
    if (path.endsWith('/roadmap') && method == 'GET') {
      final team = teams.firstWhere((team) => path.contains('/${team['id']}/'));
      return {
        'roadmap': roadmap,
        'executions': <Object>[],
        'version': '2026-10-27T00:00:00.000Z',
        'tasks': team['tasks'],
      };
    }
    if (path == '/workspace/tokens') {
      return {
        'mode': 'TEST',
        'available': 500,
        'automationMaximumTokens': 221.44,
      };
    }
    if (path == '/workspace/costs' && method == 'GET') {
      return {
        'sdk': {
          'model': 'auto',
          'currency': 'USD',
          'executionAvailable': false,
          'providerBudgetManagedByApplication': false,
          'metadataEnabled': false,
          'accounts': <Object>[],
        },
        'openai': {
          'currency': 'USD',
          'month': '2026-10',
          'model': 'fixture-model',
          'limitScope': 'WALLET',
          'maximumActionLimitMicros': 10000000,
          'spentMicros': 0,
          'reservedMicros': 0,
          'unknownCount': 0,
          'monthlyHistory': <Object>[],
          'completedWorkByKind': <Object>[],
          'recent': <Object>[],
        },
      };
    }
    if (path == '/schedule' && method == 'GET') {
      return {'schedule': teamSchedule};
    }
    if (path.startsWith('/workspace/calendar?') && method == 'GET') {
      return {
        'timezone': teamSchedule['timezone'],
        'truncated': false,
        'activities': calendarActivities,
      };
    }
    if (path.endsWith('/execution') && method == 'GET') {
      final team = teams.firstWhere((team) => path.contains('/${team['id']}/'));
      return {
        'execution': execution,
        'leaderProvider': team['leaderProvider'] ?? 'GITHUB',
        'leaderLocked': team['leaderProvider'] == 'OPENAI',
      };
    }
    if (path == '/session') {
      return {
        'user': {'id': 'owner'},
        'githubAccounts': [
          {
            'id': 'main',
            'login': 'owner',
            'status': 'ACTIVE',
            'scopes': ['repo'],
          },
          {
            'id': 'other',
            'login': 'secondary',
            'status': 'ACTIVE',
            'scopes': ['repo'],
          },
        ],
      };
    }
    if (path == '/workspace') {
      if (loadError != null) throw loadError!;
      return {
        'definitions': definitions,
        'projects': [project],
        'teams': teams,
      };
    }
    final body = data == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(data as Map);
    if (method != 'GET') {
      writes.add((path: path, method: method, body: body));
    }
    if (saveError != null) throw saveError!;
    if (path == '/schedule' && method == 'POST') {
      teamSchedule = Map<String, dynamic>.from(body);
      return {'schedule': teamSchedule};
    }
    if (path.endsWith('/roadmap/clear') && method == 'POST') {
      expect(body['confirmed'], isTrue);
      expect(body['version'], '2026-10-27T00:00:00.000Z');
      final team = teams.firstWhere((team) => path.contains('/${team['id']}/'));
      final tasks = (team['tasks'] as List).cast<Map<String, dynamic>>();
      final deletedIds = tasks
          .where((task) => task['status'] == 'TODO')
          .map((task) => task['id'])
          .toSet();
      tasks.removeWhere((task) => deletedIds.contains(task['id']));
      (project['tasks'] as List).removeWhere(
        (task) => deletedIds.contains((task as Map)['id']),
      );
      for (final task in tasks) {
        task['milestoneId'] = null;
      }
      roadmap = [];
      return {
        'deletedTasks': deletedIds.length,
        'preservedTasks': tasks.length,
        'version': '2026-10-27T00:00:01.000Z',
      };
    }
    if (path.endsWith('/roadmap') && method == 'PUT') {
      roadmap = (body['roadmap'] as List)
          .map((value) => Map<String, dynamic>.from(value as Map))
          .toList();
      for (final move in body['taskMoves'] as List? ?? const []) {
        final task = (project['tasks'] as List)
            .cast<Map<String, dynamic>>()
            .firstWhere((task) => task['id'] == (move as Map)['taskId']);
        task['milestoneId'] = (move as Map)['milestoneId'];
      }
      return {'ok': true};
    }
    if (path.contains('/execution/') && method == 'POST') return {'ok': true};
    if (path.startsWith('/workspace/bots/') &&
        path.endsWith('/schedule') &&
        method == 'POST') {
      final botId = path.split('/')[3];
      final member = teams
          .expand((team) => (team['bots'] as List).cast<Map<String, dynamic>>())
          .firstWhere((member) => member['botId'] == botId);
      final schedule = {'id': 'schedule-$botId', 'botId': botId, ...body};
      (member['bot'] as Map)['workSchedule'] = schedule;
      return {'schedule': schedule};
    }
    if (path == '/workspace/teams' && method == 'POST') {
      final team = seedTeam(body['name'] as String);
      team['description'] = body['description'];
      team['projectId'] = body['projectId'];
      team['botDefinitionIds'] = [
        for (final input in body['members'] as List)
          (input as Map)['definitionId'],
      ];
      if (body['projectId'] == null) {
        team['bots'] = <Object>[];
        team['tasks'] = <Object>[];
        team['leaderProvider'] = 'OPENAI';
        return {'team': team};
      }
      roadmap = (body['roadmap'] as List? ?? const [])
          .map((value) => Map<String, dynamic>.from(value as Map))
          .toList();
      team['bots'] = [
        {
          'id': 'leader-membership-${team['id']}',
          'botId': 'leader-${team['id']}',
          'parentId': null,
          'bot': {
            'id': 'leader-${team['id']}',
            'definitionId': null,
            'name': 'Lider Zespołu',
            'mandatoryOpenAiLeader': true,
            'githubAccountId': body['leaderGithubAccountId'],
            'status': 'IDLE',
            'stages': <Object>[],
            'workSchedule': null,
          },
        },
        for (final input in body['members'] as List)
          {
            ..._member(
              team['id'] as String,
              Map<String, dynamic>.from(input as Map),
            ),
            'parentId': 'leader-membership-${team['id']}',
          },
      ];
      team['leaderProvider'] = 'OPENAI';
      for (final input in body['tasks'] as List? ?? const []) {
        final task = Map<String, dynamic>.from(input as Map);
        final member = (team['bots'] as List)
            .cast<Map<String, dynamic>>()
            .firstWhere(
              (member) =>
                  (member['bot'] as Map)['definitionId'] ==
                  task['definitionId'],
            );
        task.remove('definitionId');
        addTask(team, {...task, 'botId': member['botId']});
      }
      return {'team': team};
    }
    if (path.startsWith('/workspace/teams/') &&
        path.split('/').length == 4 &&
        method == 'PATCH') {
      final team = teams.firstWhere((team) => team['id'] == path.split('/')[3]);
      team
        ..['name'] = body['name']
        ..['description'] = body['description'];
      if (body.containsKey('botDefinitionIds')) {
        team['botDefinitionIds'] = List<String>.from(
          body['botDefinitionIds'] as List,
        );
      }
      return {'ok': true};
    }
    if (path.startsWith('/workspace/teams/')) {
      final parts = path.split('/');
      final team = teams.firstWhere((team) => team['id'] == parts[3]);
      if (parts.last == 'tasks' && method == 'POST') {
        return {'task': addTask(team, body)};
      }
      if (parts.last == 'hierarchy' && method == 'PATCH') {
        if (body['updatedAt'] != team['updatedAt']) {
          throw const ApiException(
            'TEAM_CHANGED',
            'Team changed; reload hierarchy.',
          );
        }
        for (final input in body['members'] as List) {
          final update = Map<String, dynamic>.from(input as Map);
          (team['bots'] as List).cast<Map<String, dynamic>>().firstWhere(
            (member) => member['id'] == update['id'],
          )['parentId'] = update['parentId'];
        }
        team['updatedAt'] = '2026-10-26T12:00:01.000Z';
        return {'ok': true};
      }
      if (parts[4] == 'members' &&
          parts.last == 'github-account' &&
          method == 'PATCH') {
        final member = (team['bots'] as List)
            .cast<Map<String, dynamic>>()
            .firstWhere((member) => member['id'] == parts[5]);
        (member['bot'] as Map<String, dynamic>)['githubAccountId'] =
            body['githubAccountId'];
        team['updatedAt'] = '2026-10-26T12:00:04.000Z';
        return {'ok': true};
      }
      if (parts.last == 'members' && method == 'POST') {
        final member = _member(team['id'] as String, body);
        (team['bots'] as List).add(member);
        team['updatedAt'] = '2026-10-26T12:00:02.000Z';
        return {'member': member};
      }
      if (parts[4] == 'members' && method == 'DELETE') {
        final member = (team['bots'] as List)
            .cast<Map<String, dynamic>>()
            .firstWhere((member) => member['id'] == parts.last);
        if ((team['tasks'] as List).any(
          (task) => (task as Map)['botId'] == member['botId'],
        )) {
          throw const ApiException(
            'BOT_HAS_TASKS',
            'Reassign tasks before removing this bot.',
          );
        }
        (team['bots'] as List).remove(member);
        team['updatedAt'] = '2026-10-26T12:00:03.000Z';
        return {};
      }
    }
    if (path.startsWith('/workspace/tasks/') || path.startsWith('/tasks/')) {
      final task = (project['tasks'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((task) => task['id'] == path.split('/').last);
      if (method == 'DELETE') {
        (project['tasks'] as List).remove(task);
        for (final team in teams) {
          (team['tasks'] as List).remove(task);
        }
        return {};
      }
      task.addAll(body);
      return path.startsWith('/tasks/') ? {'task': task} : {'ok': true};
    }
    throw StateError('Unexpected request: $method $path');
  }

  @override
  Future<Map<String, dynamic>> uploadWorkspaceFile({
    required String collection,
    required String ownerId,
    required String filename,
    required Uint8List bytes,
  }) async {
    expect(collection, 'projects');
    expect(ownerId, 'project');
    final file = {
      'id': 'uploaded-${++_sequence}',
      'filename': filename,
      'sizeBytes': bytes.length,
    };
    (project['files'] as List).add(file);
    return {'file': file};
  }
}

Future<void> _open(
  WidgetTester tester,
  _TeamApi api, {
  String? team,
  bool roadmap = false,
}) async {
  tester.view.physicalSize = const Size(1440, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: BackendWorkspaceApp(
        initialUri: Uri.parse('https://example.test/workspace'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, 'Zespoły AI'));
  await tester.pumpAndSettle();
  if (team != null) {
    await _tap(tester, team);
    if (roadmap) {
      await _tap(tester, 'Projekty');
      await _tap(tester, api.project['name'] as String);
      await _tap(tester, 'Roadmapa i zadania');
    }
  }
}

Future<void> _openProject(
  WidgetTester tester,
  _TeamApi api,
  String team,
) async {
  await _open(tester, api, team: team);
  await _tap(tester, 'Projekty');
  await _tap(tester, api.project['name'] as String);
  await _tap(tester, 'Roadmapa i zadania');
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text).first;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _fill(WidgetTester tester, String label, String value) async {
  if (label == 'Szukaj botów') {
    await _tap(tester, label);
    final queryField = find.widgetWithText(TextField, 'Dowolny szczegół');
    await tester.ensureVisible(queryField);
    await tester.enterText(queryField, value);
    await _tap(tester, 'Pokaż wyniki');
    return;
  }
  final field = find.widgetWithText(TextField, label);
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.enterText(field, value);
}

Future<void> _select(WidgetTester tester, String label, String value) async {
  final field = find.byWidgetPredicate(
    (widget) =>
        widget is DropdownButtonFormField<String> &&
        widget.decoration.labelText == label,
  );
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(value).last);
  await tester.pumpAndSettle();
}

Future<void> _plan(WidgetTester tester, {String name = 'Frontend'}) async {
  await _tap(tester, 'Utwórz zespół');
  await _fill(tester, 'Nazwa zespołu', name);
  await _tap(tester, 'Developer');
  await _tap(tester, 'Tester');
  expect(find.text('Wspólny projekt'), findsNothing);
  expect(find.text('Road Map'), findsNothing);
}

Finder _teamWorkspace([String id = 'team-1']) =>
    find.byKey(ValueKey('project-team-project-$id'));

Finder _teamText(String text, [String id = 'team-1']) =>
    find.descendant(of: _teamWorkspace(id), matching: find.text(text));

Future<void> _tapTeam(
  WidgetTester tester,
  String text, [
  String id = 'team-1',
]) async {
  final target = _teamText(text, id).first;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _refreshCoordinator(WidgetTester tester) async {
  final button = find.byTooltip('Odśwież koordynatora');
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'AI teams list applies detailed filters without modifying teams',
    (tester) async {
      final api = _TeamApi();
      api.seedTeam('Frontend');
      final backend = api.seedTeam('Backend', onlyDeveloper: true);
      backend['isWorking'] = true;
      await _open(tester, api);
      await _tap(tester, 'Szukaj zespołów AI');
      final name = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Nazwa zespołu',
      );
      await tester.ensureVisible(name);
      await tester.enterText(name, 'Frontend');
      final idle = find.widgetWithText(ChoiceChip, 'Nie pracuje');
      await tester.ensureVisible(idle);
      await tester.tap(idle);
      await _tap(tester, 'Pokaż wyniki');
      expect(find.text('Frontend'), findsOneWidget);
      expect(find.text('Backend'), findsNothing);
      await _tap(tester, 'Frontend');
      await _tap(tester, 'Lista zespołów');
      expect(find.text('Backend'), findsNothing);
      await _tap(tester, 'Wyczyść filtry');
      expect(find.text('Backend'), findsOneWidget);
      expect(api.writes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  late TestFilePicker picker;
  setUp(() {
    final previous = FilePickerPlatform.instance;
    picker = TestFilePicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
  });

  testWidgets(
    'team creation saves only the bot template without project workflow data',
    (tester) async {
      final api = _TeamApi();
      await _open(tester, api);
      await _tap(tester, 'Utwórz zespół');
      expect(
        find.text('Lider OpenRouter dodawany automatycznie'),
        findsOneWidget,
      );
      await _fill(tester, 'Nazwa zespołu', 'Frontend template');
      await _fill(tester, 'Opis zespołu', 'Reusable frontend bot group.');
      await _tap(tester, 'Developer');
      await _tap(tester, 'Tester');
      await _tap(tester, 'Zapisz szablon');
      expect(api.teams, hasLength(1));
      final write = api.writes.single;
      expect(write.path, '/workspace/teams');
      expect(write.method, 'POST');
      expect(write.body, {
        'name': 'Frontend template',
        'description': 'Reusable frontend bot group.',
        'members': [
          {'definitionId': 'dev'},
          {'definitionId': 'tester'},
        ],
      });
      expect(api.teams.single['projectId'], isNull);
      expect(api.teams.single['bots'], isEmpty);
      expect(api.teams.single['leaderProvider'], 'OPENAI');
      expect(find.text('Boty przypisane do zespołu'), findsOneWidget);
      expect(find.text('Lider Zespołu'), findsOneWidget);
      expect(find.byType(WorkspaceRoadmap), findsNothing);
    },
  );

  testWidgets('team creator marks unavailable bots with a lock', (
    tester,
  ) async {
    final api = _TeamApi()
      ..definitions.add({
        'id': 'blocked',
        'name': 'Blocked bot',
        'role': 'Blocked specialist',
        'description': 'Unavailable from the global catalog.',
        'systemPrompt': 'Blocked instructions',
        'skills': <String>[],
        'unavailable': true,
      });
    await _open(tester, api);
    await _tap(tester, 'Utwórz zespół');
    expect(find.text('Blocked bot'), findsOneWidget);
    expect(
      find.byTooltip('Bot zablokowany w globalnym katalogu'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.text('Wybrano botów:'), findsNothing);
  });

  testWidgets('team editor marks an already selected unavailable bot', (
    tester,
  ) async {
    final api = _TeamApi()
      ..definitions.add({
        'id': 'blocked',
        'name': 'Blocked bot',
        'role': 'Blocked specialist',
        'description': 'Unavailable from the global catalog.',
        'systemPrompt': 'Blocked instructions',
        'skills': <String>[],
        'unavailable': true,
      });
    final team = api.seedTeam('Legacy template')
      ..['projectId'] = null
      ..['bots'] = <Object>[]
      ..['botDefinitionIds'] = ['blocked'];

    await _open(tester, api);
    final editButton = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'Edytuj zespół',
    );
    await tester.tap(editButton);
    await tester.pumpAndSettle();

    expect(find.text('Blocked bot'), findsOneWidget);
    expect(
      find.byTooltip('Bot zablokowany w globalnym katalogu'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.text('Wybrano botów: 1 / 19'), findsOneWidget);
    expect(team['botDefinitionIds'], ['blocked']);
  });

  testWidgets(
    'team detail shows bot tiles and team statistics without task workflow',
    (tester) async {
      final api = _TeamApi();
      final team = api.seedTeam('Frontend');
      api.addTask(team, {
        'title': 'Task visible only in project',
        'botId': (team['bots'] as List).first['botId'],
      });
      await _open(tester, api, team: 'Frontend');
      expect(find.text('Boty przypisane do zespołu'), findsOneWidget);
      expect(find.text('Statystyki zespołu'), findsOneWidget);
      expect(find.text('Developer'), findsOneWidget);
      expect(find.text('Tester'), findsOneWidget);
      expect(find.text('Task visible only in project'), findsNothing);
      expect(find.text('Road Map'), findsNothing);
      expect(find.text('Dokumentacja'), findsNothing);
      expect(find.text('Zadania według statusu'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'merging and splitting roadmap stages moves tasks without losing them',
    (tester) async {
      final api = _TeamApi();
      final team = api.seedTeam('Frontend');
      api.roadmap.add({
        ...api.roadmap.first,
        'id': 'second-stage',
        'title': 'Second stage',
        'description': 'Second scope',
        'dependsOn': ['initial-plan'],
        'position': {'x': 300, 'y': 20},
      });
      final task = api.addTask(team, {
        'title': 'Preserve me',
        'botId': (team['bots'] as List).first['botId'],
        'milestoneId': 'second-stage',
      });
      await _open(tester, api, team: 'Frontend', roadmap: true);
      await _select(tester, 'Przejdź do etapu', '1. Istniejące zadania');
      await _tap(tester, 'Zaznacz etap do połączenia');
      await _select(tester, 'Przejdź do etapu', '2. Second stage');
      await _tap(tester, 'Zaznacz etap do połączenia');
      await _tap(tester, 'Opis i edycja diagramu');
      await _tap(tester, 'Połącz zaznaczone (2)');
      await _fill(tester, 'Nazwa połączonego etapu', 'Combined scope');
      await _tap(tester, 'Połącz etapy');
      expect(api.roadmap, hasLength(1));
      expect(api.roadmap.single['title'], 'Combined scope');
      expect(task['milestoneId'], 'initial-plan');
      expect((api.project['tasks'] as List), hasLength(1));
      await _select(tester, 'Przejdź do etapu', '1. Combined scope');
      final selectedDetails = find.text('Opis i edycja diagramu').last;
      await tester.ensureVisible(selectedDetails);
      await tester.tap(selectedDetails);
      await tester.pumpAndSettle();
      await _tap(tester, 'Podziel etap');
      await _fill(tester, 'Nazwa nowego etapu', 'Split scope');
      final movingTask = find.widgetWithText(CheckboxListTile, 'Preserve me');
      expect(movingTask, findsOneWidget);
      await tester.ensureVisible(movingTask);
      await tester.tap(movingTask);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Podziel etap'));
      await tester.pumpAndSettle();
      expect(api.roadmap, hasLength(2));
      expect(task['milestoneId'], api.roadmap.last['id']);
      expect(api.roadmap.last['dependsOn'], ['initial-plan']);
      expect((api.project['tasks'] as List), hasLength(1));
    },
  );

  testWidgets(
    'diagram shows functional stage points with tasks attached below',
    (tester) async {
      final api = _TeamApi();
      final team = api.seedTeam('Frontend');
      final loginTask = api.addTask(team, {'title': 'Implement login form'});
      api.roadmap.first['title'] = 'Logowanie';
      await _open(tester, api, team: 'Frontend', roadmap: true);
      final viewer = find.byType(InteractiveViewer);
      expect(
        find.descendant(of: viewer, matching: find.text('1. Logowanie')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: viewer,
          matching: find.text('1. Implement login form'),
        ),
        findsOneWidget,
      );
      final stage = tester.getRect(find.text('1. Logowanie'));
      final task = tester.getRect(find.text('1. Implement login form'));
      expect(task.top, greaterThan(stage.bottom));
      expect(task.width, greaterThan(80));
      expect(loginTask, isNotNull);
      expect(tester.takeException(), isNull);
      await _tap(tester, 'Taski pod etapami');
      expect(find.text('1. Implement login form'), findsNothing);
      await _tap(tester, 'Taski pod etapami');
      expect(find.text('1. Implement login form'), findsOneWidget);
    },
  );

  testWidgets(
    'mouse wheel scrolls the bounded diagram without zoom, page scrolling or selection jumps',
    (tester) async {
      final api = _TeamApi();
      final team = api.seedTeam('Frontend');
      final seed = api.roadmap.first;
      api.roadmap = [
        for (var index = 0; index < 8; index++)
          {
            ...seed,
            'id': 'stage-$index',
            'title': 'Scrollable stage $index',
            'position': {'x': 20, 'y': index * 350},
          },
      ];
      for (var index = 0; index < 8; index++) {
        api.addTask(team, {
          'title': 'Scrollable task $index',
          'milestoneId': 'stage-$index',
        });
      }
      await _open(tester, api, team: 'Frontend', roadmap: true);
      final viewer = find.byType(InteractiveViewer);
      final controller = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      final viewport = tester.getRect(viewer);
      expect(viewport.width, greaterThan(640));
      final roadmapTitle = find
          .descendant(
            of: find.byType(WorkspaceRoadmap),
            matching: find.text('Road Map'),
          )
          .first;
      expect(viewport.top - tester.getRect(roadmapTitle).bottom, lessThan(300));
      await tester.ensureVisible(viewer);
      await tester.pumpAndSettle();
      final outer = tester
          .state<ScrollableState>(
            find.ancestor(of: viewer, matching: find.byType(Scrollable)).first,
          )
          .position;
      final pageOffset = outer.pixels;
      final initial = controller.value.clone();
      Future<void> wheel(double delta) async {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(viewer),
            scrollDelta: Offset(0, delta),
            kind: PointerDeviceKind.mouse,
          ),
        );
        await tester.pumpAndSettle();
      }

      await wheel(180);
      expect(controller.value.getMaxScaleOnAxis(), initial.getMaxScaleOnAxis());
      expect(
        controller.value.getTranslation().x,
        lessThan(initial.getTranslation().x - 150),
      );
      expect(outer.pixels, pageOffset);
      final beforeClick = controller.value.clone();
      await tester.tap(find.text('2. Scrollable stage 1'));
      await tester.pumpAndSettle();
      expect(controller.value, beforeClick);
      expect(find.text('Etap: Scrollable stage 1'), findsOneWidget);
      await wheel(100);
      final taskBeforeClick = controller.value.clone();
      await tester.tap(find.text('1. Scrollable task 1'));
      await tester.pumpAndSettle();
      expect(controller.value, taskBeforeClick);
      await wheel(100000);
      final end = controller.value.getTranslation().x;
      expect(end.isFinite, isTrue);
      expect(controller.value.getMaxScaleOnAxis(), initial.getMaxScaleOnAxis());
      await wheel(100000);
      expect(controller.value.getTranslation().x, end);
      await wheel(-100000);
      expect(controller.value.getTranslation().x, 0);
      expect(outer.pixels, pageOffset);
      expect(api.writes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop task groups form a non-overlapping horizontal flow despite chaotic saved positions',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _TeamApi();
      final team = api.seedTeam('Frontend');
      api.roadmap.first['title'] = 'Logowanie';
      api.roadmap.first['position'] = {'x': 9000, 'y': 7000};
      for (var index = 0; index < 5; index++) {
        api.addTask(team, {'title': 'Login increment $index'});
      }
      api.roadmap.add({
        ...api.roadmap.first,
        'id': 'contacts',
        'title': 'Kontakty',
        'dependsOn': [api.roadmap.first['id']],
        'position': {'x': 1, 'y': 1},
      });
      await _open(tester, api, team: 'Frontend', roadmap: true);
      final login = tester.getRect(find.text('1. Logowanie'));
      final contacts = tester.getRect(find.text('2. Kontakty'));
      final lastTask = tester.getRect(find.text('5. Login increment 4'));
      expect(contacts.left, greaterThan(lastTask.right));
      expect(contacts.center.dy, closeTo(login.center.dy, 1));
      expect(lastTask.width, greaterThan(80));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'legacy generated vertical plans open horizontally without rewriting the server',
    (tester) async {
      final api = _TeamApi()..seedTeam('Frontend');
      final seed = api.roadmap.first;
      api.roadmap = [
        for (var index = 0; index < 3; index++)
          {
            ...seed,
            'id': 'legacy-$index',
            'title': 'Legacy stage $index',
            'position': {'x': 20, 'y': index * 340 + 20},
          },
      ];
      await _open(tester, api, team: 'Frontend', roadmap: true);
      final first = tester.getRect(find.text('1. Legacy stage 0'));
      final second = tester.getRect(find.text('2. Legacy stage 1'));
      expect(second.left, greaterThan(first.right));
      expect(second.top, closeTo(first.top, 1));
      expect(api.roadmap[1]['position'], {'x': 20, 'y': 360});
      expect(api.writes, isEmpty);
      await tester.drag(find.text('2. Legacy stage 1'), const Offset(30, 20));
      await tester.pumpAndSettle();
      expect(api.writes, hasLength(1));
      final positions = api.roadmap
          .map((step) => step['position'] as Map)
          .toList();
      expect(positions[1]['x'] as num, greaterThan(positions[0]['x'] as num));
      expect(positions[2]['y'], positions[0]['y']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'readable mobile diagram supports explicit overview of all stages',
    (tester) async {
      final api = _TeamApi()..seedTeam('Frontend');
      final seed = api.roadmap.first;
      api.roadmap = [
        for (var index = 0; index < 30; index++)
          {
            ...seed,
            'id': 'stage-$index',
            'title': 'Stage $index',
            'position': {'x': (index % 5) * 600, 'y': (index ~/ 5) * 400},
          },
      ];
      await _open(tester, api, team: 'Frontend', roadmap: true);
      tester.view.physicalSize = const Size(520, 1400);
      await tester.pumpAndSettle();
      final viewer = find.byType(InteractiveViewer);
      await tester.ensureVisible(viewer);
      await tester.pumpAndSettle();
      final controller = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      expect(controller.value.getMaxScaleOnAxis(), greaterThanOrEqualTo(0.85));
      expect(tester.getSize(find.text('1. Stage 0')).width, greaterThan(40));
      await _tap(tester, 'Pokaż cały plan');
      final viewport = tester.getRect(viewer);
      for (var index = 0; index < 30; index++) {
        final rect = tester.getRect(find.text('${index + 1}. Stage $index'));
        expect(
          viewport.contains(rect.topLeft),
          isTrue,
          reason: 'Stage $index top-left',
        );
        expect(
          viewport.contains(rect.bottomRight),
          isTrue,
          reason: 'Stage $index bottom-right',
        );
      }
      expect(tester.takeException(), isNull);
      await _tap(tester, 'Widok czytelny');
      expect(controller.value.getMaxScaleOnAxis(), greaterThanOrEqualTo(0.85));
    },
  );

  testWidgets('desktop roadmap opens at readable scale without empty margins', (
    tester,
  ) async {
    final api = _TeamApi()..seedTeam('Frontend');
    final seed = api.roadmap.first;
    api.roadmap = [
      for (var index = 0; index < 30; index++)
        {
          ...seed,
          'id': 'stage-$index',
          'title': 'Desktop stage $index',
          'position': {
            'x': 5000 + (index % 5) * 280,
            'y': 5000 + (index ~/ 5) * 280,
          },
        },
    ];
    await _open(tester, api, team: 'Frontend', roadmap: true);
    final viewer = find.byType(InteractiveViewer);
    await tester.ensureVisible(viewer);
    await tester.pumpAndSettle();
    final controller = tester
        .widget<InteractiveViewer>(viewer)
        .transformationController!;
    expect(controller.value.getMaxScaleOnAxis(), greaterThanOrEqualTo(0.85));
    final firstNode = tester.getRect(find.text('1. Desktop stage 0'));
    expect(tester.getRect(viewer).contains(firstNode.center), isTrue);
    expect(api.roadmap.first['position'], {'x': 5000, 'y': 5000});
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'phone diagram stays readable and pans without moving saved nodes',
    (tester) async {
      final api = _TeamApi()..seedTeam('Frontend');
      final seed = api.roadmap.first;
      api.roadmap = [
        for (var index = 0; index < 12; index++)
          {
            ...seed,
            'id': 'stage-$index',
            'title': 'Phone stage $index',
            'position': {'x': 9000 + index * 10, 'y': 9000},
          },
      ];
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkspaceRoadmap(
                teamId: api.teams.first['id'] as String,
                api: api,
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final viewer = find.byType(InteractiveViewer);
      await tester.ensureVisible(viewer);
      await tester.pumpAndSettle();
      final controller = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      expect(controller.value.getMaxScaleOnAxis(), greaterThanOrEqualTo(0.85));
      final firstNode = find
          .ancestor(
            of: find.text('1. Phone stage 0'),
            matching: find.byType(GestureDetector),
          )
          .first;
      expect(tester.getRect(firstNode).width, greaterThanOrEqualTo(190));
      final before = controller.value.getTranslation().x;
      await tester.drag(firstNode, const Offset(-180, 0));
      await tester.pumpAndSettle();
      expect(controller.value.getTranslation().x, lessThan(before - 100));
      expect(api.writes, isEmpty);
      final center = tester.getCenter(viewer);
      final scaleBeforePinch = controller.value.getMaxScaleOnAxis();
      final leftFinger = await tester.startGesture(
        center - const Offset(30, 0),
        pointer: 1,
      );
      final rightFinger = await tester.startGesture(
        center + const Offset(30, 0),
        pointer: 2,
      );
      await tester.pump();
      await leftFinger.moveTo(center - const Offset(45, 0));
      await rightFinger.moveTo(center + const Offset(45, 0));
      await tester.pump();
      await leftFinger.moveTo(center - const Offset(80, 0));
      await rightFinger.moveTo(center + const Offset(80, 0));
      await tester.pump();
      await leftFinger.up();
      await rightFinger.up();
      await tester.pumpAndSettle();
      expect(
        controller.value.getMaxScaleOnAxis(),
        greaterThan(scaleBeforePinch),
      );
      await tester.ensureVisible(find.text('Widok czytelny'));
      await tester.tap(find.text('Widok czytelny'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Przybliż diagram'));
      await tester.tap(find.byTooltip('Przybliż diagram'));
      await tester.pumpAndSettle();
      expect(controller.value.getMaxScaleOnAxis(), greaterThan(1));
      await tester.ensureVisible(find.byType(DropdownButtonFormField<String>));
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('12. Phone stage 11').last,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('12. Phone stage 11').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(viewer);
      await tester.pumpAndSettle();
      final lastNode = tester.getRect(
        find.descendant(of: viewer, matching: find.text('12. Phone stage 11')),
      );
      expect(tester.getRect(viewer).contains(lastNode.center), isTrue);
      expect(api.roadmap.first['position'], {'x': 9000, 'y': 9000});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('floating assistant selects teams for individual chat topics', (
    tester,
  ) async {
    final api = _TeamApi();
    api.seedTeam('Frontend');
    api.seedTeam('Backend');
    await _open(tester, api, team: 'Frontend');
    await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
    await tester.pumpAndSettle();
    final teamSelector = find.byWidgetPredicate(
      (widget) =>
          widget is DropdownButtonFormField<String> &&
          widget.decoration.labelText == 'Zespół dla tematu',
    );
    await tester.tap(teamSelector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Frontend').last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<DropdownButtonFormField<String>>(teamSelector).initialValue,
      api.teams[0]['id'],
    );
    await tester.tap(find.byKey(const ValueKey('assistant-topic-create')));
    await tester.pumpAndSettle();
    await _select(tester, 'Zespół dla tematu', 'Backend');
    expect(
      tester.widget<DropdownButtonFormField<String>>(teamSelector).initialValue,
      api.teams[1]['id'],
    );
    await tester.tap(find.widgetWithText(ListTile, 'Pulpit'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Zamknij chat'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Otwórz chat z asystentem'), findsOneWidget);
    expect(api.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'project details provide Road Map, task editing and bot execution controls',
    (tester) async {
      final api = _TeamApi();
      final team = api.seedTeam('Frontend');
      api.addTask(team, {
        'title': 'Stage task',
        'botId': (team['bots'] as List).first['botId'],
      });
      await _openProject(tester, api, 'Frontend');
      expect(find.byType(WorkspaceRoadmap), findsOneWidget);
      expect(find.text('Analizuj dokument przez AI'), findsOneWidget);
      expect(find.text('Dodaj etap'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WorkspaceTeamTasks),
          matching: find.text('Stage task'),
        ),
        findsNothing,
      );
      await _tap(tester, '1. Istniejące zadania');
      expect(find.byTooltip('Otwórz chat z asystentem'), findsOneWidget);
      expect(_teamText('Stage task'), findsOneWidget);
      expect(find.text('Dodaj task'), findsOneWidget);
      await _tap(tester, 'Boty i uruchomienia');
      expect(find.byType(WorkspaceTeamControl), findsOneWidget);
      expect(_teamText('Stage task'), findsOneWidget);
      expect(api.writes, isEmpty);
    },
  );

  testWidgets(
    'project details own the repository connection and bot execution',
    (tester) async {
      final api = _TeamApi();
      api.seedTeam('Frontend');
      await _openProject(tester, api, 'Frontend');
      await _tap(tester, 'Przegląd');
      expect(find.text('owner/repository'), findsOneWidget);
      await _tap(tester, 'Roadmapa i zadania');
      await _tap(tester, 'Boty i uruchomienia');
      expect(find.byType(WorkspaceTeamControl), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unassigned stage tasks show a capability warning and can be edited without choosing a bot',
    (tester) async {
      final api = _TeamApi();
      final team = api.seedTeam('Frontend');
      api.addTask(team, {
        'title': 'Flutter login',
        'botId': null,
        'description': 'WYMAGANA SPECJALIZACJA: Flutter\nZESPÓŁ NIEKOMPLETNY — DECYZJA LIDERA: Brak specjalisty Flutter.',
      });
      await _open(tester, api, team: 'Frontend', roadmap: true);
      await _tap(tester, '1. Istniejące zadania');
      expect(find.text('Edytuj taski AI'), findsNothing);
      expect(find.text('Poproś lidera o przydział'), findsOneWidget);
      expect(
        find.textContaining('Zespół niekompletny: 1 tasków'),
        findsOneWidget,
      );
      expect(find.textContaining('Brak specjalisty Flutter.'), findsWidgets);
      await _tap(tester, 'Edytuj task');
      expect(find.text('Bez przypisania — decyzja lidera'), findsOneWidget);
      await _fill(tester, 'Tytuł taska', 'Flutter login validation');
      await _tap(tester, 'Zapisz task');
      expect(api.writes.single.method, 'PATCH');
      expect(api.writes.single.body['botId'], isNull);
      expect(api.writes.single.body['title'], 'Flutter login validation');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('team template excludes project tasks, roadmap and execution', (
    tester,
  ) async {
    final api = _TeamApi();
    await _open(tester, api);
    await _plan(tester);
    expect(find.text('Dokumentacja'), findsNothing);
    await _tap(tester, 'Zapisz szablon');
    expect(api.writes.single.path, '/workspace/teams');
    expect(api.writes.single.body, {
      'name': 'Frontend',
      'description': '',
      'members': [
        {'definitionId': 'dev'},
        {'definitionId': 'tester'},
      ],
    });
    expect(find.text('Boty przypisane do zespołu'), findsOneWidget);
    expect(find.byType(WorkspaceTeamControl), findsNothing);
    expect(find.byType(WorkspaceRoadmap), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _open(tester, api, team: 'Frontend');
    expect(find.text('Developer'), findsOneWidget);
    expect(find.text('Tester'), findsOneWidget);
    expect(find.byType(WorkspaceRoadmap), findsNothing);
  });

  testWidgets(
    'new team bot tiles expose measured and unavailable quality data',
    (tester) async {
      final api = _TeamApi();
      api.definitions.first['metrics'] = {
        'knowledgeTested': true,
        'knowledgeCoverage': 82,
        'practiceCount': 24,
        'practiceLevel': 'EXPERIENCED',
        'effectiveness': 75,
        'positiveFeedbackCount': 3,
        'negativeFeedbackCount': 1,
        'competencyIndex': 79,
        'ratingCount': 4,
      };
      await _open(tester, api);
      await _tap(tester, 'Utwórz zespół');
      expect(
        find.text('Ocena testu wiedzy · 82/100 · krytyczny test API'),
        findsOneWidget,
      );
      expect(find.text('Praktyka · 24 wykonań · Doświadczony'), findsOneWidget);
      expect(find.textContaining('Skuteczność · 75/100'), findsOneWidget);
      expect(find.text('Ocena testu wiedzy · brak wyniku'), findsOneWidget);
      expect(find.textContaining('Skuteczność · brak ocen'), findsOneWidget);
      expect(api.writes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'existing team can be renamed and its template bots filtered and edited',
    (tester) async {
      final api = _TeamApi();
      final team = api.seedTeam('Old name');
      team
        ..['projectId'] = null
        ..['bots'] = <Object>[]
        ..['botDefinitionIds'] = ['dev'];
      api.definitions[1]['isOfficial'] = false;

      await _open(tester, api);
      final editButton = find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Edytuj zespół',
      );
      await tester.tap(editButton);
      await tester.pumpAndSettle();
      expect(find.text('Oficjalne boty'), findsOneWidget);
      expect(find.text('Boty społeczności'), findsOneWidget);
      expect(find.text('Wybrano botów: 1 / 19'), findsOneWidget);

      await _fill(tester, 'Nazwa zespołu', 'New name');
      await _tap(tester, 'Boty społeczności');
      await _fill(tester, 'Szukaj botów', 'Tester');
      await tester.pumpAndSettle();
      expect(find.text('Tester'), findsOneWidget);
      await _fill(tester, 'Szukaj botów', 'nieistniejący bot');
      await tester.pumpAndSettle();
      expect(
        find.text('Brak botów społeczności pasujących do wyszukiwania.'),
        findsOneWidget,
      );
      await _fill(tester, 'Szukaj botów', 'Tester');
      await tester.pumpAndSettle();
      final testerTile = find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_BotTemplateTile',
      );
      await tester.ensureVisible(testerTile);
      await tester.tap(testerTile);
      await tester.pumpAndSettle();
      expect(find.text('Wybrano botów: 2 / 19'), findsOneWidget);
      await _tap(tester, 'Zapisz zmiany');

      final update = api.writes.single;
      expect(update.path, '/workspace/teams/${team['id']}');
      expect(update.method, 'PATCH');
      expect(update.body['name'], 'New name');
      expect(update.body['botDefinitionIds'], ['dev', 'tester']);
      expect(team['name'], 'New name');
      expect(team['botDefinitionIds'], ['dev', 'tester']);
    },
  );

  testWidgets(
    'project team editor adds bots through idle team membership API',
    (tester) async {
      final api = _TeamApi();
      api.seedTeam('Frontend', onlyDeveloper: true);

      await _open(tester, api);
      final editButton = find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Edytuj zespół',
      );
      await tester.tap(editButton);
      await tester.pumpAndSettle();
      await _fill(tester, 'Szukaj botów', 'Tester');
      await tester.pumpAndSettle();
      final testerTile = find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_BotTemplateTile',
      );
      await tester.ensureVisible(testerTile);
      await tester.tap(testerTile);
      await tester.pumpAndSettle();

      expect(api.writes.single.path, '/workspace/teams/team-1/members');
      expect(api.writes.single.method, 'POST');
      expect(api.writes.single.body, {'definitionId': 'tester'});
      expect(
        (api.teams.single['bots'] as List).cast<Map<String, dynamic>>().any(
          (member) => (member['bot'] as Map)['definitionId'] == 'tester',
        ),
        isTrue,
      );
    },
  );

  testWidgets('project team editor removes existing bots from idle teams', (
    tester,
  ) async {
    final api = _TeamApi();
    api.seedTeam('Frontend', onlyDeveloper: true);

    await _open(tester, api);
    final editButton = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'Edytuj zespół',
    );
    await tester.tap(editButton);
    await tester.pumpAndSettle();
    await _tap(tester, 'Developer');

    expect(
      api.writes.single.path,
      '/workspace/teams/team-1/members/membership-instance-team-1-dev',
    );
    expect(api.writes.single.method, 'DELETE');
    expect(api.teams.single['bots'], isEmpty);
  });

  testWidgets(
    'working project teams block bot changes but still allow renaming',
    (tester) async {
      final api = _TeamApi();
      final team = api.seedTeam('Frontend', onlyDeveloper: true)
        ..['isWorking'] = true;

      await _open(tester, api);
      final editButton = find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Edytuj zespół',
      );
      await tester.tap(editButton);
      await tester.pumpAndSettle();
      expect(find.text('Zespół aktualnie pracuje'), findsOneWidget);
      await _fill(tester, 'Szukaj botów', 'Tester');
      await tester.pumpAndSettle();
      final testerTile = find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_BotTemplateTile',
      );
      await tester.ensureVisible(testerTile);
      await tester.tap(testerTile);
      await tester.pumpAndSettle();
      expect(api.writes, isEmpty);

      await _fill(tester, 'Nazwa zespołu', 'Renamed while working');
      await _tap(tester, 'Zapisz zmiany');
      expect(api.writes.single.method, 'PATCH');
      expect(api.writes.single.body['name'], 'Renamed while working');
      expect(team['name'], 'Renamed while working');
    },
  );

  testWidgets(
    'AI team list shows bot templates while task progress stays in projects',
    (tester) async {
      final api = _TeamApi();
      final team = api.seedTeam('Frontend');
      api.addTask(team, {
        'title': 'Build navigation',
        'description': 'Create responsive application navigation.',
        'botId': (team['bots'] as List).first['botId'],
        'status': 'IN_PROGRESS',
        'estimatedMinutes': 35,
      });

      await _open(tester, api);

      expect(find.text('Aktualnie wykonywane zadanie'), findsNothing);
      expect(find.text('Build navigation'), findsNothing);
      expect(find.textContaining('2 botów'), findsOneWidget);

      await _tap(tester, 'Frontend');
      expect(find.text('Boty przypisane do zespołu'), findsOneWidget);
      expect(find.text('Build navigation'), findsNothing);
    },
  );

  testWidgets(
    'teams sharing a project retain independent bot instances and task filters',
    (tester) async {
      final api = _TeamApi();
      final first = api.seedTeam('Frontend');
      final second = api.seedTeam('Backend');
      api.addTask(first, {
        'title': 'Frontend only',
        'botId': (first['bots'] as List).first['botId'],
      });
      api.addTask(second, {
        'title': 'Backend only',
        'botId': (second['bots'] as List).first['botId'],
      });
      await _open(tester, api, team: 'Frontend', roadmap: true);
      await _tap(tester, '1. Istniejące zadania');
      expect(_teamText('Frontend only'), findsOneWidget);
      expect(_teamText('Backend only'), findsNothing);
      await _tapTeam(tester, 'Tester');
      expect(_teamText('Frontend only'), findsNothing);
      await _tapTeam(tester, 'Wszystkie boty');
      expect(_teamText('Frontend only'), findsOneWidget);
      await _tapTeam(tester, '1. Istniejące zadania', 'team-2');
      expect(_teamText('Frontend only', 'team-2'), findsNothing);
      expect(_teamText('Backend only', 'team-2'), findsOneWidget);
      expect(
        (first['bots'] as List).first['botId'],
        isNot((second['bots'] as List).first['botId']),
      );
    },
  );

  testWidgets(
    'empty templates are rejected and OpenRouter leaders stay outside editable bots',
    (tester) async {
      final api = _TeamApi();
      await _open(tester, api);
      await _tap(tester, 'Utwórz zespół');
      await _fill(tester, 'Nazwa zespołu', 'Leader only');
      await _tap(tester, 'Zapisz szablon');
      expect(
        find.text('Wybierz przynajmniej jednego bota do szablonu.'),
        findsOneWidget,
      );
      expect(api.writes, isEmpty);
      await _tap(tester, 'Anuluj');
      final team = api.seedTeam('Assigned');
      (team['bots'] as List).insert(0, {
        'id': 'leader-membership',
        'botId': 'leader',
        'parentId': null,
        'bot': {
          'id': 'leader',
          'name': 'Lider Zespołu',
          'definitionId': null,
          'mandatoryOpenAiLeader': true,
          'status': 'IDLE',
          'stages': <Object>[],
          'workSchedule': null,
        },
      });
      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, api);
      final editButton = find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Edytuj zespół',
      );
      await tester.tap(editButton);
      await tester.pumpAndSettle();
      expect(find.text('Lider Zespołu'), findsNothing);
      expect(find.text('Wybrano botów: 2 / 19'), findsOneWidget);
      expect(api.writes, isEmpty);
    },
  );

  testWidgets('template creator retains selected bots after server failure', (
    tester,
  ) async {
    final api = _TeamApi();
    await _open(tester, api);
    await _tap(tester, 'Utwórz zespół');
    await _fill(tester, 'Nazwa zespołu', 'Missing account');
    await _tap(tester, 'Developer');
    api.saveError = const ApiException(
      'GITHUB_REPOSITORY_READ_ONLY',
      'Repository write access denied.',
    );
    await _tap(tester, 'Zapisz szablon');
    expect(find.text('Repository write access denied.'), findsOneWidget);
    expect(api.teams, isEmpty);
    api.saveError = null;
    await _tap(tester, 'Zapisz szablon');
    expect(api.teams.single['name'], 'Missing account');
    expect(api.teams.single['botDefinitionIds'], ['dev']);
  });

  testWidgets(
    'project PDF drafts survive failed refreshes without silently losing attachments',
    (tester) async {
      final api = _TeamApi()..seedTeam('Frontend');
      await _openProject(tester, api, 'Frontend');
      await _tap(tester, 'Materiały');
      picker.selection = [TestPickedFile('specification.pdf')];
      await _tap(tester, 'Dodaj pliki');
      expect(api.writes, isEmpty);
      expect(find.text('specification.pdf (1 KB)'), findsOneWidget);
      api.loadError = const ApiException(
        'SERVER_UNAVAILABLE',
        'Refresh unavailable.',
      );
      await _tap(tester, 'Prześlij wybrane pliki');
      expect(find.text('Nie udało się odświeżyć danych'), findsOneWidget);
      expect(
        tester.widget<DemoAttachments>(find.byType(DemoAttachments)).files,
        isEmpty,
      );
      api.loadError = null;
      await _tap(tester, 'Ponów odświeżanie');
      expect(find.text('specification.pdf (1 KB)'), findsOneWidget);
      expect(
        (api.project['files'] as List).single['filename'],
        'specification.pdf',
      );
    },
  );

  testWidgets(
    'task edits persist and status is read-only and managed by the bot',
    (tester) async {
      final api = _TeamApi()..seedTeam('Frontend');
      await _open(tester, api, team: 'Frontend', roadmap: true);
      await _tap(tester, '1. Istniejące zadania');
      await _tap(tester, 'Developer');
      await _tap(tester, 'Dodaj task');
      await tester.enterText(
        find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.decoration?.labelText == 'Wejścia 1',
        ),
        'Approved specification',
      );
      await tester.enterText(
        find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.decoration?.labelText == 'Wyjścia 1',
        ),
        'Reviewed implementation',
      );
      await _fill(tester, 'Tytuł taska', 'Verify deployment');
      await _fill(tester, 'Szacowany czas (minuty, opcjonalny)', '0');
      await _tap(tester, 'Zapisz task');
      expect(find.text('Podaj od 1 do 10080 minut.'), findsOneWidget);
      await _fill(tester, 'Szacowany czas (minuty, opcjonalny)', '45');
      await _fill(
        tester,
        'Kryteria ukończenia (jedno w wierszu)',
        'Inputs are validated.\nRegression tests pass.',
      );
      await _tap(tester, 'Zapisz task');
      expect(api.project['tasks'], hasLength(1));
      expect(_teamText('Verify deployment'), findsOneWidget);
      expect(find.text('Szacowany czas: 45 min'), findsOneWidget);
      expect(find.text('- Inputs are validated.'), findsOneWidget);
      expect((api.project['tasks'] as List).single['estimatedMinutes'], 45);
      expect((api.project['tasks'] as List).single['inputs'], [
        'Approved specification',
      ]);
      expect((api.project['tasks'] as List).single['outputs'], [
        'Reviewed implementation',
      ]);
      await _tap(tester, 'Edytuj task');
      await _select(tester, 'Bot odpowiedzialny', 'Tester');
      await _select(tester, 'Priorytet', 'Wysoki');
      await _tap(tester, 'Zapisz task');
      expect(_teamText('Verify deployment'), findsNothing);
      await _tap(tester, 'Tester');
      expect(_teamText('Verify deployment'), findsOneWidget);
      expect(find.text('Tester · priorytet: Wysoki'), findsOneWidget);
      expect(find.text('Status taska'), findsNothing);
      expect(
        find.text('Status: Oczekuje — aktualizowany przez bota'),
        findsOneWidget,
      );
      expect((api.project['tasks'] as List).single['status'], 'TODO');
      expect(
        api.writes.any((write) => write.body.containsKey('status')),
        isFalse,
      );
      await _tap(tester, 'Usuń task');
      await _tap(tester, 'Anuluj');
      expect(_teamText('Verify deployment'), findsOneWidget);
      await _tap(tester, 'Usuń task');
      await _tap(tester, 'Usuń');
      expect(_teamText('Verify deployment'), findsNothing);
    },
  );

  testWidgets(
    'task save failure keeps entered text and does not fabricate a saved task',
    (tester) async {
      final api = _TeamApi()..seedTeam('Frontend');
      await _open(tester, api, team: 'Frontend', roadmap: true);
      await _tap(tester, '1. Istniejące zadania');
      await _tap(tester, 'Dodaj task');
      await _fill(tester, 'Tytuł taska', 'Unpublished task');
      await _select(tester, 'Bot odpowiedzialny', 'Developer');
      api.saveError = const ApiException(
        'SERVER_UNAVAILABLE',
        'Save unavailable.',
      );
      await _tap(tester, 'Zapisz task');
      expect(find.text('Save unavailable.'), findsOneWidget);
      expect(find.text('Unpublished task'), findsOneWidget);
      expect(api.project['tasks'], isEmpty);
      await _tap(tester, 'Anuluj');
      expect(find.text('Unpublished task'), findsNothing);
    },
  );

  testWidgets(
    'required project stages cannot be edited or removed from the roadmap',
    (tester) async {
      final api = _TeamApi()..seedTeam('Frontend');
      final seed = api.roadmap.first;
      api.roadmap = [
        {
          ...seed,
          'id': 'repository-analysis',
          'title': 'Audyt repozytorium',
          'fields': {'Priorytet': 'Pilny'},
        },
        {
          ...seed,
          'id': 'application-control',
          'title': 'Dodanie systemu kontroli aplikacji',
          'fields': {'Priorytet': 'Pilny'},
          'dependsOn': ['repository-analysis'],
          'position': {'x': 300, 'y': 20},
        },
      ];

      await _open(tester, api, team: 'Frontend', roadmap: true);

      final deleteActions = find.byWidgetPredicate(
        (widget) =>
            widget is IconButton && widget.tooltip == 'Usuń planowany etap',
      );
      expect(deleteActions, findsNWidgets(2));
      for (final action in tester.widgetList<IconButton>(deleteActions)) {
        expect(action.onPressed, isNull);
      }
      final clearAction = find.widgetWithText(
        OutlinedButton,
        'Wyczyść Road Map',
      );
      expect(tester.widget<OutlinedButton>(clearAction).onPressed, isNull);
      expect(api.writes, isEmpty);
    },
  );

  testWidgets('roadmap requires a stage title before saving', (tester) async {
    final api = _TeamApi()..seedTeam('Frontend');
    await _open(tester, api, team: 'Frontend', roadmap: true);
    await _tap(tester, 'Dodaj etap');
    await _tap(tester, 'Zapisz etap');

    expect(find.text('Wpisz nazwę etapu.'), findsOneWidget);
    expect(api.writes, isEmpty);
  });

  testWidgets(
    'clearing roadmap confirms removal and keeps started work and other teams',
    (tester) async {
      final api = _TeamApi();
      final team = api.seedTeam('Frontend');
      final other = api.seedTeam('Other team');
      api.addTask(team, {
        'title': 'Pending',
        'botId': (team['bots'] as List).first['botId'],
      });
      final started = api.addTask(team, {
        'title': 'Started',
        'status': 'IN_PROGRESS',
        'botId': (team['bots'] as List).first['botId'],
      });
      final otherTask = api.addTask(other, {
        'title': 'Other team task',
        'botId': (other['bots'] as List).first['botId'],
      });
      await _open(tester, api, team: 'Frontend', roadmap: true);
      await _tap(tester, 'Wyczyść Road Map');
      expect(api.writes, isEmpty);
      await _tap(tester, 'Anuluj');
      expect(api.roadmap, hasLength(1));
      await _tap(tester, 'Wyczyść Road Map');
      await _tap(tester, 'Wyczyść');
      expect(api.writes.single.path, '/workspace/teams/team-1/roadmap/clear');
      expect(api.roadmap, isEmpty);
      expect((team['tasks'] as List).single, started);
      expect(started['milestoneId'], isNull);
      expect((other['tasks'] as List).single, otherTask);
      expect(_teamText('1. Istniejące zadania'), findsNothing);
      expect(
        find.textContaining('Wyczyszczono Road Map. Usunięte taski: 1.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'failed clear keeps roadmap visible and reports the server error',
    (tester) async {
      final api = _TeamApi()..seedTeam('Frontend');
      await _open(tester, api, team: 'Frontend', roadmap: true);
      api.saveError = const ApiException(
        'ROADMAP_ACTIVE',
        'Stop active tasks first.',
      );
      await _tap(tester, 'Wyczyść Road Map');
      await _tap(tester, 'Wyczyść');
      expect(find.text('Stop active tasks first.'), findsOneWidget);
      expect(find.text('1. Istniejące zadania'), findsOneWidget);
      expect(api.roadmap, hasLength(1));
    },
  );
  testWidgets(
    'hierarchy uses membership ids, prevents cycles and saves full versioned snapshot',
    (tester) async {
      final api = _TeamApi()..seedTeam('Frontend');
      await _open(tester, api, team: 'Frontend', roadmap: true);
      await _tap(tester, 'Współpraca');
      await _tap(tester, 'Developer');
      await _select(tester, 'Raportuje do', 'Tester');
      await _tap(tester, 'Zapisz relację');
      expect(api.writes, isEmpty);
      await _tap(tester, 'Tester');
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.text('Developer')),
        findsNothing,
      );
      await _tap(tester, 'Anuluj');
      await _tap(tester, 'Współpraca');
      final graph = tester.widget<DemoCollaboration>(
        find.byType(DemoCollaboration),
      );
      expect(graph.parents, {
        'membership-instance-team-1-dev': 'membership-instance-team-1-tester',
      });
      await _tap(tester, 'Zapisz hierarchię');
      expect(api.writes.single.body, {
        'updatedAt': '2026-10-26T12:00:00.000Z',
        'members': [
          {
            'id': 'membership-instance-team-1-dev',
            'parentId': 'membership-instance-team-1-tester',
          },
          {'id': 'membership-instance-team-1-tester', 'parentId': null},
        ],
      });
      await tester.pumpWidget(const SizedBox());
      await _open(tester, api, team: 'Frontend', roadmap: true);
      await _tap(tester, 'Współpraca');
      expect(
        tester
            .widget<DemoCollaboration>(find.byType(DemoCollaboration))
            .parents,
        graph.parents,
      );
    },
  );

  testWidgets(
    'hierarchy conflict preserves draft and requires explicit reload',
    (tester) async {
      final api = _TeamApi()..seedTeam('Frontend');
      await _open(tester, api, team: 'Frontend', roadmap: true);
      await _tap(tester, 'Współpraca');
      await _tap(tester, 'Developer');
      await _select(tester, 'Raportuje do', 'Tester');
      await _tap(tester, 'Zapisz relację');
      api.teams.single['updatedAt'] = '2026-10-26T12:00:03.000Z';
      await _tap(tester, 'Zapisz hierarchię');
      expect(find.text('Team changed; reload hierarchy.'), findsOneWidget);
      expect(
        tester
            .widget<DemoCollaboration>(find.byType(DemoCollaboration))
            .parents,
        isNotEmpty,
      );
      await _tap(tester, 'Wczytaj aktualną hierarchię');
      expect(
        tester
            .widget<DemoCollaboration>(find.byType(DemoCollaboration))
            .parents,
        isEmpty,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Zapisz hierarchię'),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets('bot activity lists the team without starting remote jobs', (
    tester,
  ) async {
    final api = _TeamApi();
    final team = api.seedTeam('Frontend');
    api.addTask(team, {
      'title': 'First increment',
      'botId': (team['bots'] as List).first['botId'],
    });
    await _openProject(tester, api, 'Frontend');
    await _tap(tester, 'Boty i uruchomienia');
    expect(find.text('Boty zespołu — podgląd pracy'), findsOneWidget);
    expect(
      find.textContaining('Repozytorium projektu · Copilot SDK'),
      findsNWidgets(2),
    );
    expect(find.text('Start / wynik SDK'), findsOneWidget);
    expect(api.writes, isEmpty);
    await tester.pump(const Duration(seconds: 16));
    expect(api.writes, isEmpty);
  });

  testWidgets(
    'whole team start and main promotion require explicit owner confirmation',
    (tester) async {
      final api = _TeamApi()..seedTeam('Frontend');
      await _openProject(tester, api, 'Frontend');
      await _tap(tester, 'Boty i uruchomienia');
      await _tap(tester, 'Start zespołu');
      expect(api.writes, isEmpty);
      await _tap(tester, 'Anuluj');
      expect(api.writes, isEmpty);
      await _tap(tester, 'Start zespołu');
      await _tap(tester, 'Potwierdzam');
      expect(api.writes.single.path, '/workspace/teams/team-1/execution/start');
      expect(api.writes.single.body['leaderProvider'], 'GITHUB');
      expect(
        api.writes.single.body['requestKey'],
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
      expect(find.text('Zatwierdź i przenieś do main'), findsNothing);
      api.execution = {
        'phase': 'READY',
        'items': <Object>[],
        'events': <Object>[],
        'testBranch': 'ccc/test-project',
        'leaderBotId': 'instance-team-1-dev',
        'preview': {
          'sha': 'b' * 40,
          'success': true,
          'url': 'https://owner.github.io/repository/',
        },
      };
      await _refreshCoordinator(tester);
      await _tap(tester, 'Zatwierdź i przenieś do main');
      expect(api.writes.length, 1);
      await _tap(tester, 'Potwierdzam');
      expect(api.writes.last.path, '/workspace/teams/team-1/execution/release');
      expect(api.writes.last.body, {'sha': 'b' * 40, 'confirmed': true});
    },
  );

  testWidgets('starting an uncertain execution uses automatic reconciliation', (
    tester,
  ) async {
    final api = _TeamApi()
      ..seedTeam('Frontend')
      ..execution = {
        'phase': 'STOPPED',
        'uncertain': true,
        'leaderProvider': 'GITHUB',
        'items': [
          {
            'key': 'task-1',
            'state': 'SUBMITTING',
            'taskIdExternal': null,
            'submissionMarker': null,
            'description': 'Execute the requested work.',
          },
        ],
        'events': <Object>[],
      };
    await _openProject(tester, api, 'Frontend');
    Future<void> tapWithoutSettling(String label) async {
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await tapWithoutSettling('Boty i uruchomienia');
    expect(find.text('Start zespołu'), findsOneWidget);
    expect(find.text('Zweryfikuj brak zadania i ponów'), findsNothing);
    await tapWithoutSettling('Start zespołu');
    await tapWithoutSettling('Potwierdzam');
    expect(api.writes.single.path, '/workspace/teams/team-1/execution/start');
    expect(api.writes.single.body['leaderProvider'], 'GITHUB');
    expect(api.writes.single.body['requestKey'], isA<String>());
  });

  testWidgets(
    'Source task corrections target only the displayed SHA and task version',
    (tester) async {
      const taskVersion = '2026-12-14T19:30:00.000Z';
      final api = _TeamApi()
        ..seedTeam('Frontend')
        ..execution = {
          'phase': 'READY',
          'isSource': true,
          'leaderProvider': 'OPENAI',
          'milestoneId': 'source-stage',
          'milestoneTitle': 'Source stage',
          'milestoneApproved': false,
          'items': <Object>[
            {
              'key': 'task-1',
              'taskId': 'task-1',
              'title': 'Validate API',
              'description': 'Add validation and tests.',
              'botId': 'instance-team-1-dev',
              'approval': 'leader',
              'state': 'COMPLETED',
              'integratedSha': 'a' * 40,
              'taskUpdatedAt': taskVersion,
              'ownerAcceptanceCurrent': false,
            },
          ],
          'events': <Object>[],
          'leaderBotId': 'instance-team-1-dev',
        };
      await _openProject(tester, api, 'Frontend');
      await _tap(tester, 'Boty i uruchomienia');
      expect(find.text('Validate API · WAITING_APPROVAL'), findsOneWidget);
      await _tap(tester, 'Poproś o poprawki do zadania');
      const reason = 'Dodaj test regresyjny dla błędnego wejścia.';
      await _fill(tester, 'Co należy poprawić? (min. 10 znaków)', reason);
      await _tap(tester, 'Przekaż poprawki');
      expect(api.writes, isEmpty);
      await _tap(tester, 'Potwierdzam');
      expect(
        api.writes.single.path,
        '/workspace/teams/team-1/execution/request-task-changes',
      );
      expect(api.writes.single.body, {
        'key': 'task-1',
        'sha': 'a' * 40,
        'version': taskVersion,
        'reason': reason,
      });
    },
  );

  testWidgets(
    'OpenRouter owner feedback requires confirmation and shows durable planning without starting workers',
    (tester) async {
      final api = _TeamApi()
        ..seedTeam('Frontend')
        ..execution = {
          'phase': 'READY',
          'leaderProvider': 'OPENAI',
          'milestoneId': 'login',
          'milestoneTitle': 'Login',
          'milestoneApproved': false,
          'items': <Object>[],
          'events': <Object>[],
          'leaderBotId': 'instance-team-1-dev',
        };
      await _openProject(tester, api, 'Frontend');
      await _tap(tester, 'Boty i uruchomienia');
      await _tap(tester, 'Wprowadź poprawki etapu');
      const reason =
          'Popraw walidację API i formularz, następnie dodaj testy integracji.';
      await _fill(
        tester,
        'Co lider i zespół mają poprawić? (min. 10 znaków)',
        reason,
      );
      await _tap(tester, 'Przekaż liderowi');
      expect(api.writes, isEmpty);
      expect(
        find.textContaining(
          'przygotuje małe zadania odpowiednich specjalistów',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('222 tokenów na decyzję'), findsOneWidget);
      await _tap(tester, 'Potwierdzam');
      expect(
        api.writes.single.path,
        '/workspace/teams/team-1/execution/revise-milestone',
      );
      expect(api.writes.single.body, {'reason': reason});
      api.execution!['phase'] = 'WORK';
      api.execution!['ownerRevision'] = {
        'reason': reason,
        'requestKey': 'fixture-request',
      };
      await _refreshCoordinator(tester);
      expect(
        find.textContaining('Lider planuje zadania poprawek'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 16));
      expect(
        api.writes.length,
        1,
        reason: 'Polling cannot dispatch a worker or resend the revision.',
      );
      api.execution!['phase'] = 'ERROR';
      api.execution!['error'] = 'OWNER_REVISION_REQUIRES_APPROVAL: Preserve authentication safeguards.';
      await _refreshCoordinator(tester);
      expect(find.text('Zmień zablokowane uwagi'), findsOneWidget);
      expect(find.textContaining('Plan poprawek zatrzymany.'), findsOneWidget);
      expect(api.writes.length, 1);
    },
  );

  testWidgets(
    'roadmap creates a stage with calendar date and suggested criteria',
    (tester) async {
      final api = _TeamApi()..seedTeam('Frontend');
      await _open(tester, api, team: 'Frontend', roadmap: true);
      await _tap(tester, 'Dodaj etap');
      await _fill(tester, 'Nazwa etapu', 'Ekran logowania');
      await _select(tester, 'Priorytet', 'Wysoki');
      await _select(tester, 'Dla kogo jest ten etap?', 'Zespół techniczny');
      await _tap(tester, 'Testy automatyczne przechodzą');
      await _tap(tester, 'Wybierz z kalendarza');
      final calendar = tester.widget<CalendarDatePicker>(
        find.byType(CalendarDatePicker),
      );
      expect(calendar.initialDate, isNotNull);
      await tester.tap(find.text('${calendar.initialDate!.day}').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextButton).last);
      await tester.pumpAndSettle();
      await _tap(tester, 'Zapisz etap');
      expect(
        api.roadmap.last['dueDate'],
        matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
      );
      expect(api.roadmap.last['fields'], {
        'Kategoria': 'Programowanie',
        'Priorytet': 'Wysoki',
        'Odbiorca': 'Zespół techniczny',
        'Kryteria akceptacji': 'Testy automatyczne przechodzą',
      });
      final beforeDrag = api.writes.length;
      await tester.drag(find.text('2. Ekran logowania'), const Offset(60, 40));
      await tester.pumpAndSettle();
      expect(api.writes.length, beforeDrag + 1);
      final moved =
          (api.writes.last.body['roadmap'] as List).last['position'] as Map;
      expect(moved['x'] as num, greaterThan(300));
      expect(moved['y'] as num, greaterThan(20));
      await _tap(tester, '2. Ekran logowania');
      expect(find.text('Etap: Ekran logowania'), findsOneWidget);
      expect(find.text('Start zespołu'), findsNothing);
      expect(find.text('Analizuj dokument przez AI'), findsOneWidget);
      expect(find.text('Zatwierdź cały etap'), findsNothing);
      expect(api.writes.every((write) => write.method == 'PUT'), isTrue);
    },
  );

  testWidgets(
    'calendar shows the shared overview and project schedule editor',
    (tester) async {
      final api = _TeamApi()
        ..seedTeam('Frontend')
        ..seedTeam('Backend');
      await _open(tester, api);
      await tester.tap(find.widgetWithText(ListTile, 'Kalendarz'));
      await tester.pumpAndSettle();
      expect(find.text('Wspólny kalendarz zespołów'), findsOneWidget);
      expect(find.text('Kalendarz zespołów'), findsOneWidget);
      expect(find.text('Harmonogram wyłączony · 4 botów'), findsOneWidget);
      expect(find.text('Harmonogramy projektów'), findsOneWidget);
      expect(find.text('Shared repository'), findsOneWidget);

      await tester.tap(find.text('Shared repository'));
      await tester.pumpAndSettle();
      expect(find.text('Harmonogram projektu'), findsOneWidget);
      expect(find.text('Frontend'), findsWidgets);
      expect(find.text('Backend'), findsWidgets);
      expect(api.writes, isEmpty);
    },
  );

  testWidgets(
    'team editor keeps assigned bots when the server blocks removal',
    (tester) async {
      final api = _TeamApi();
      final team = api.seedTeam('Frontend', onlyDeveloper: true);
      api.addTask(team, {
        'title': 'Assigned task',
        'botId': (team['bots'] as List).first['botId'],
      });
      await _open(tester, api);
      final editButton = find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Edytuj zespół',
      );
      await tester.tap(editButton);
      await tester.pumpAndSettle();
      await _tap(tester, 'Developer');
      expect(
        find.text('Reassign tasks before removing this bot.'),
        findsOneWidget,
      );
      expect(api.writes.single.method, 'DELETE');
      expect(find.text('Developer'), findsOneWidget);
      expect((team['bots'] as List), hasLength(1));
    },
  );

  testWidgets(
    'team documents open the questionnaire generator instead of a static report',
    (tester) async {
      final api = _TeamApi();
      api.seedTeam('Frontend');
      await _openProject(tester, api, 'Frontend');
      await _tap(tester, 'Dokumenty');

      expect(find.text('Generuj dokumentację z ankiety'), findsOneWidget);
      await _tap(tester, 'Generuj dokumentację z ankiety');

      expect(
        find.text('Generuj Dokumentację Projektu z Ankiety'),
        findsOneWidget,
      );
      expect(find.text('Etap 1 z 5'), findsOneWidget);
      expect(api.writes, isEmpty);
      expect(find.text('Generuj raport PDF zespołu'), findsNothing);
    },
  );
}
