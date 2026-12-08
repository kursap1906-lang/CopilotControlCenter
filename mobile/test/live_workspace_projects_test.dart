import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:copilot_control_center/src/control_center_theme.dart';
import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/auth/backend_workspace_app.dart';
import 'package:copilot_control_center/src/features/workspace/demo_attachments.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_files_panel.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_projects_page.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_repository_picker.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_task_graph.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/file_picker_fake.dart';

const _accounts = <WorkspaceAccount>[
  (id: 'main', login: 'owner', active: true, scopes: ['repo']),
  (id: 'other', login: 'secondary', active: true, scopes: ['repo']),
  (id: 'revoked', login: 'expired', active: false, scopes: ['repo']),
];

Map<String, dynamic> _repository(String name, {bool writable = true}) => {
  'id': name,
  'fullName': name,
  'canPush': writable,
};

Map<String, dynamic> _project() => {
  'id': 'project',
  'name': 'Real project',
  'description': 'Shared implementation',
  'repository': 'owner/repository',
  'mainGithubAccountId': 'main',
  'brief': 'Build accessible navigation.',
  'repositoryContext': 'Flutter web client.',
  'files': <Map<String, dynamic>>[],
  'documents': <Object>[],
  'tasks': [
    {
      'id': 'legacy-task',
      'title': 'Existing project-only task',
      'description': 'Preserve tasks outside teams.',
      'teamId': null,
      'botId': null,
      'priority': 'HIGH',
      'status': 'TODO',
    },
  ],
};

Map<String, dynamic> _graphTask({
  required String id,
  required String title,
  required List<String> inputs,
  required List<String> outputs,
  bool isStart = false,
  List<Object> prerequisites = const [],
}) => {
  'id': id,
  'title': title,
  'description': '',
  'teamId': 'source-team',
  'milestoneId': 'task-graph',
  'botId': null,
  'status': isStart ? 'COMPLETED' : 'TODO',
  'priority': 'NORMAL',
  'isStart': isStart,
  'inputs': inputs,
  'outputs': outputs,
  'prerequisites': prerequisites,
};

class _ProjectApi extends ApiClient {
  final projects = <Map<String, dynamic>>[];
  final teams = <Map<String, dynamic>>[];
  final requests = <String>[];
  final writes = <({String path, String method, Map<String, dynamic> body})>[];
  final repositoryResponses = <String, Future<Map<String, dynamic>>>{};
  final uploaded =
      <({String collection, String owner, String filename, Uint8List bytes})>[];
  final content = <String, Uint8List>{};
  final roadmaps = <String, List<Object>>{};
  ApiException? saveError;
  String? uploadFailure;
  Completer<Uint8List>? downloadPending;
  bool deleteConfirmed = true;
  int _fileSequence = 0;
  int draftTaskCount = 0;
  String? generationStatus;
  final Map<String, String> pendingGenerations = {};
  final Map<String, Map<String, dynamic>> briefDrafts = {};
  final Map<String, List<Object>> taskGraphs = {};
  final Map<String, List<Map<String, dynamic>>> sourceStages = {};
  final Map<String, List<Object>> sourceComments = {};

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
    requests.add('$method $path');
    if (path == '/workspace/project-brief/active') return {'analysis': null};
    if (path == '/workspace/project-brief/pending') {
      final pending = {
        ...pendingGenerations,
        if (generationStatus != null && generationStatus != 'COMPLETED')
          'project': generationStatus!,
      };
      return {
        'generations': [
          for (final entry in pending.entries)
            {
              'analysis': {
                'id': entry.key == 'project'
                    ? 'background-analysis'
                    : 'analysis-${entry.key}',
                'projectId': entry.key,
                'status': entry.value,
              },
              'recovery': {
                'generationStage': 'generate',
                'documentMode': 'basic',
                'survey': {'shortDescription': 'Ankieta projektu ${entry.key}'},
              },
            },
        ],
      };
    }
    if (method == 'POST' && path.endsWith('/restore')) {
      projects.add(_project());
      return {
        'project': {'id': 'project', 'name': 'Real project'},
      };
    }
    if (path == '/workspace/analyses/background-analysis') {
      return {
        'analysis': {
          'id': 'background-analysis',
          'projectId': 'project',
          'status': generationStatus,
        },
      };
    }
    if (path.endsWith('/project-brief-tiles')) {
      return {'tiles': <String, dynamic>{}, 'queuedEdits': <Object>[]};
    }
    if (path.startsWith('/workspace/analyses/analysis-')) {
      final projectId = path.split('/').last.substring('analysis-'.length);
      return {
        'analysis': {
          'id': 'analysis-$projectId',
          'projectId': projectId,
          'status': pendingGenerations[projectId] ?? 'COMPLETED',
        },
      };
    }
    if (method == 'GET' &&
        path.startsWith('/workspace/projects/') &&
        path.endsWith('/files')) {
      final projectId = path.split('/')[3];
      return {
        'files': projects.firstWhere(
          (project) => project['id'] == projectId,
        )['files'],
      };
    }
    if (path.endsWith('/brief-survey')) {
      final projectId = path.split('/')[3];
      if (method == 'PUT') {
        briefDrafts[projectId] = Map<String, dynamic>.from(data as Map);
        return {'ok': true};
      }
      return {'draft': briefDrafts[projectId]};
    }
    if (path == '/session') {
      return {
        'user': {'id': 'owner'},
        'githubAccounts': [
          for (final account in _accounts)
            {
              'id': account.id,
              'login': account.login,
              'status': account.active ? 'ACTIVE' : 'REVOKED',
              'scopes': account.scopes,
            },
        ],
      };
    }
    if (path == '/workspace') {
      return {
        'definitions': [],
        'projects': projects
            .where((project) => project['isDraft'] != true)
            .toList(),
        'drafts': projects
            .where((project) => project['isDraft'] == true)
            .map(
              (project) => {
                'id': project['id'],
                'name': project['name'],
                'projectType': project['projectType'],
                'description': project['description'],
                'repository': project['repository'],
                'mainGithubAccountId': project['mainGithubAccountId'],
                'brief': project['brief'],
                'repositoryContext': project['repositoryContext'] ?? '',
                'teamId': project['draftTeamId'],
                'teamTemplateId': project['teamId'],
                'files': project['files'],
                'taskCount': (project['tasks'] as List).length,
                'tasks': project['tasks'],
              },
            )
            .toList(),
        'teams': teams.where((team) {
          final projectId = team['projectId'];
          return projectId == null ||
              projects.any(
                (project) =>
                    project['id'] == projectId && project['isDraft'] != true,
              );
        }).toList(),
      };
    }
    if (method == 'GET' && path.endsWith('/maintenance')) {
      return {
        'control': {
          'enabled': false,
          'teamId': null,
          'intervalMinutes': 1440,
          'tokenConfigured': false,
        },
        'incidents': <Object>[],
      };
    }
    if (path == '/workspace/tokens') {
      return {
        'mode': 'TEST',
        'available': 500,
        'balance': 500,
        'reserved': 0,
        'plans': <String, Object>{},
        'topups': <Object>[],
        'entries': <Object>[],
      };
    }
    if (path.startsWith('/workspace/teams/') && path.endsWith('/roadmap')) {
      final teamId = path.split('/')[3];
      if (method == 'PUT') {
        roadmaps[teamId] = List<Object>.from((data as Map)['roadmap'] as List);
        return {'ok': true};
      }
      return {
        'roadmap': roadmaps[teamId] ?? <Object>[],
        'sourceStages': teamId == 'source-team'
            ? sourceStages.putIfAbsent(
                teamId,
                () => [
                  {
                    'id': 'task-graph',
                    'number': 1,
                    'title': 'Etap 1',
                    'description': '',
                    'color': '#49B879',
                    'status': 'PLANNED',
                    'hasStart': (taskGraphs[teamId] ?? []).any(
                      (task) => task is Map && task['isStart'] == true,
                    ),
                  },
                ],
              )
            : <Object>[],
        'sourceCanvasComments': sourceComments[teamId] ?? <Object>[],
        'executions': <Object>[],
        'version': '2026-10-27T00:00:00.000Z',
        'taskGraphVersion': '2026-10-27T00:00:00.000Z',
        'tasks': taskGraphs[teamId] ?? <Object>[],
      };
    }
    if (method == 'PUT' && path.endsWith('/task-graph')) {
      final body = Map<String, dynamic>.from(data as Map);
      writes.add((path: path, method: method, body: Map.of(body)));
      sourceComments[path.split('/')[3]] = List<Object>.from(
        body['comments'] as List,
      );
      final graph = taskGraphs[path.split('/')[3]] ?? <Object>[];
      for (final position in (body['positions'] as List).cast<Map>()) {
        final task = graph.cast<Map>().singleWhere(
          (task) => task['id'] == position['taskId'],
        );
        task['canvasPosition'] = {'x': position['x'], 'y': position['y']};
      }
      return {'ok': true, 'version': body['version']};
    }
    if (path.startsWith('/workspace/teams/') &&
        path.contains('/source-stages') &&
        method != 'GET') {
      final teamId = path.split('/')[3];
      final body = Map<String, dynamic>.from(data as Map);
      writes.add((path: path, method: method, body: Map.of(body)));
      final stages = sourceStages[teamId]!;
      if (method == 'DELETE') {
        final stageId = path.split('/').last;
        stages.removeWhere((stage) => stage['id'] == stageId);
        taskGraphs[teamId]!.removeWhere(
          (task) => (task as Map)['milestoneId'] == stageId,
        );
      } else if (path.endsWith('/source-stages')) {
        stages.add({
          'id': 'stage-two',
          'number': stages.length + 1,
          'title': body['title'],
          'description': body['description'],
          'color': body['color'],
          'status': 'PLANNED',
          'hasStart': false,
        });
      } else if (path.endsWith('/start')) {
        final stageId = path.split('/')[5];
        final stage = stages.singleWhere((item) => item['id'] == stageId);
        stage['hasStart'] = true;
        taskGraphs[teamId]!.add({
          ..._graphTask(
            id: 'second-start',
            title: 'Start ${stage['title']}',
            inputs: [],
            outputs: ['Start'],
            isStart: true,
          ),
          'milestoneId': stageId,
          'canvasPosition': body['position'],
        });
      } else {
        final stage = stages.singleWhere(
          (item) => item['id'] == path.split('/').last,
        );
        final previousNumber = stage['number'];
        for (final other in stages) {
          if (other != stage && other['number'] == body['number']) {
            other['number'] = previousNumber;
          }
        }
        stage.addAll({
          'title': body['title'],
          'description': body['description'],
          'number': body['number'],
          'color': body['color'],
        });
      }
      return {'ok': true};
    }
    if (path.startsWith('/workspace/teams/') &&
        path.endsWith('/analyses') &&
        method == 'GET') {
      return {
        'enabled': false,
        'model': 'test-model',
        'maximumCostMicros': 0,
        'chatMaximumCostMicros': 0,
        'limitScope': 'WALLET',
        'analyses': <Object>[],
      };
    }
    if (path.startsWith('/github/accounts/')) {
      return repositoryResponses[path] ??
          Future.value({
            'repositories': [_repository('owner/repository')],
            'nextPage': null,
          });
    }
    final body = data == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(data as Map);
    if (method != 'GET') {
      writes.add((path: path, method: method, body: Map.of(body)));
    }
    if (saveError != null) throw saveError!;
    if (path == '/workspace/projects' && method == 'POST') {
      final project = {
        ..._project(),
        ...body,
        'id': 'created-project',
        'isDraft': body['draft'] == true,
        'mainGithubAccountId': body['githubAccountId'],
        'tasks': body['draft'] == true
            ? List<Object>.generate(
                draftTaskCount,
                (index) => {
                  'id': 'draft-task-$index',
                  'title': 'Generated task $index',
                  'description': '',
                  'teamId': null,
                  'botId': null,
                  'priority': 'NORMAL',
                  'status': 'TODO',
                },
              )
            : <Object>[],
      };
      projects.add(project);
      String? teamId;
      if (body['teamId'] is String) {
        final template = teams.firstWhere(
          (team) => team['id'] == body['teamId'],
        );
        teamId = 'instance-created-project';
        teams.add({
          ...template,
          'id': teamId,
          'name': '${template['name']} · ${project['name']}',
          'projectId': 'created-project',
        });
      }
      project['draftTeamId'] = teamId;
      return {'project': project, 'teamId': teamId};
    }
    if (path.endsWith('/publish') && method == 'POST') {
      projects.firstWhere(
        (project) => path.contains(project['id'] as String),
      )['isDraft'] = false;
      return {'ok': true};
    }
    if (path.startsWith('/workspace/projects/') && method == 'DELETE') {
      final id = Uri.decodeComponent(path.split('/').last);
      projects.removeWhere((project) => project['id'] == id);
      teams.removeWhere((team) => team['projectId'] == id);
      return {'ok': true};
    }
    if (path.startsWith('/workspace/projects/') && method == 'PATCH') {
      final project = projects.firstWhere(
        (project) => path.endsWith('/${project['id']}'),
      );
      final teamId = body.remove('teamId');
      project.addAll(body);
      var assignedTeamId = project['draftTeamId'] as String?;
      if (teamId is String) {
        final selected = teams.firstWhere((team) => team['id'] == teamId);
        if (selected['projectId'] != project['id']) {
          final assigned = {
            ...selected,
            'id': 'project-team-${teams.length}',
            'name': '${selected['name']} · ${project['name']}',
            'projectId': project['id'],
          };
          teams.add(assigned);
          project['draftTeamId'] = assigned['id'];
        }
        assignedTeamId = project['draftTeamId'] as String?;
      }
      return {'ok': true, 'teamId': ?assignedTeamId};
    }
    if (path.startsWith('/workspace/files/') && method == 'DELETE') {
      if (deleteConfirmed) {
        final id = Uri.decodeComponent(path.split('/').last);
        for (final project in projects) {
          (project['files'] as List).removeWhere(
            (file) => (file as Map)['id'] == id,
          );
        }
        content.remove(id);
      }
      return {'ok': deleteConfirmed};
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
    uploaded.add((
      collection: collection,
      owner: ownerId,
      filename: filename,
      bytes: Uint8List.fromList(bytes),
    ));
    if (filename == uploadFailure) {
      throw const ApiException('UPLOAD_FAILED', 'Upload interrupted.');
    }
    final file = {
      'id': 'file-${++_fileSequence}',
      'filename': filename,
      'sizeBytes': bytes.length,
    };
    final project = projects.firstWhere((project) => project['id'] == ownerId);
    (project['files'] as List).add(file);
    content[file['id']! as String] = Uint8List.fromList(bytes);
    return {'file': file};
  }

  @override
  Future<Uint8List> downloadWorkspaceFile(String fileId) async =>
      downloadPending?.future ?? Uint8List.fromList(content[fileId]!);

  @override
  Future<void> deleteWorkspaceFile(String fileId) async {
    final response = await request(
      '/workspace/files/${Uri.encodeComponent(fileId)}',
      method: 'DELETE',
    );
    if (response['ok'] != true) {
      throw const ApiException(
        'INVALID_FILE_RESPONSE',
        'Serwer nie potwierdził usunięcia pliku.',
      );
    }
  }
}

Future<void> _mount(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(1440, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(child);
  await tester.pumpAndSettle();
}

Future<void> _projects(
  WidgetTester tester,
  _ProjectApi api, {
  bool details = false,
  String? section,
}) async {
  await _mount(
    tester,
    ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(api)],
      child: BackendWorkspaceApp(
        initialUri: Uri.parse('https://example.test/workspace'),
      ),
    ),
  );
  await _tap(tester, 'Projekty');
  if (details) {
    await _tap(tester, 'Real project');
    if (section != null) await _tap(tester, section);
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text).first;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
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

Future<void> _fill(WidgetTester tester, String label, String value) async {
  final field = find.widgetWithText(TextFormField, label);
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.enterText(field, value);
}

void main() {
  late TestFilePicker picker;
  setUp(() {
    final previous = FilePickerPlatform.instance;
    picker = TestFilePicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
  });

  testWidgets(
    'background PDF completion updates an already open attachment panel',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'control_center.active_project_brief_generation.b3duZXI': jsonEncode({
          'analysisId': 'background-analysis',
          'projectId': 'project',
          'generationStage': 'generate',
          'status': 'RUNNING',
        }),
      });
      final api = _ProjectApi()
        ..projects.add(_project())
        ..generationStatus = 'RUNNING';
      await _projects(tester, api, details: true, section: 'Materiały');
      expect(find.text('gotowy.pdf (2 KB)'), findsNothing);
      api.projects.single['files'] = [
        {'id': 'generated-pdf', 'filename': 'gotowy.pdf', 'sizeBytes': 1234},
      ];
      api.generationStatus = 'COMPLETED';
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(api.requests, contains('GET /workspace/projects/project/files'));
      expect(find.text('gotowy.pdf (2 KB)'), findsOneWidget);
      expect(find.text('Wróć do generowania'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('a deleted project has no background return action', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'control_center.active_project_brief_generation.b3duZXI': jsonEncode({
        'analysisId': 'background-analysis',
        'projectId': 'project',
        'generationStage': 'generate',
        'status': 'PAUSED',
      }),
    });
    final api = _ProjectApi()..generationStatus = 'PAUSED';
    await _mount(
      tester,
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(api)],
        child: BackendWorkspaceApp(
          initialUri: Uri.parse('https://example.test/workspace'),
        ),
      ),
    );
    expect(find.text('Wróć do projektu'), findsNothing);
    expect(
      api.requests,
      isNot(contains('POST /workspace/projects/project/restore')),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'multiple unfinished projects open the selected project and disappear on completion',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final api = _ProjectApi()
        ..projects.addAll([
          _project(),
          {..._project(), 'id': 'second', 'name': 'Second project'},
        ])
        ..pendingGenerations.addAll({'project': 'PAUSED', 'second': 'PAUSED'});
      await _mount(
        tester,
        ProviderScope(
          overrides: [apiClientProvider.overrideWithValue(api)],
          child: BackendWorkspaceApp(
            initialUri: Uri.parse('https://example.test/workspace'),
          ),
        ),
      );
      await _tap(tester, 'Wróć do generowania');
      expect(find.text('Wybierz projekt do dokończenia'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('return-to-project-project')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('return-to-project-second')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('return-to-project-second')));
      await tester.pumpAndSettle();
      expect(
        api.requests,
        contains('GET /workspace/projects/second/brief-survey'),
      );
      expect(
        api.requests,
        isNot(contains('GET /workspace/projects/project/brief-survey')),
      );
      await tester.tap(find.byTooltip('Wróć').last);
      await tester.pumpAndSettle();
      api.pendingGenerations.remove('second');
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await _tap(tester, 'Wróć do generowania');
      expect(find.text('Wybierz projekt do dokończenia'), findsNothing);
      expect(
        api.requests,
        contains('GET /workspace/projects/project/brief-survey'),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'background project return is disabled before full documentation',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final api = _ProjectApi()
        ..projects.add({
          ..._project(),
          'id': 'draft',
          'name': 'Background draft',
          'isDraft': true,
          'draftTeamId': null,
          'teamId': null,
          'tasks': <Object>[],
        })
        ..pendingGenerations['draft'] = 'PAUSED';
      await _mount(
        tester,
        ProviderScope(
          overrides: [apiClientProvider.overrideWithValue(api)],
          child: BackendWorkspaceApp(
            initialUri: Uri.parse('https://example.test/workspace'),
          ),
        ),
      );
      final returnButton = find.widgetWithText(
        FilledButton,
        'Wróć do projektu',
      );
      expect(returnButton, findsOneWidget);
      expect(tester.widget<FilledButton>(returnButton).onPressed, isNull);
      await tester.tap(find.text('Wróć do projektu'));
      await tester.pumpAndSettle();
      expect(find.text('Pulpit organizacji'), findsOneWidget);
      expect(api.pendingGenerations['draft'], 'PAUSED');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'background project return opens draft after full documentation',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final api = _ProjectApi()
        ..projects.add({
          ..._project(),
          'id': 'draft',
          'name': 'Background draft',
          'isDraft': true,
          'draftTeamId': null,
          'teamId': null,
          'tasks': <Object>[],
        })
        ..pendingGenerations['draft'] = 'COMPLETED';
      await _mount(
        tester,
        ProviderScope(
          overrides: [apiClientProvider.overrideWithValue(api)],
          child: BackendWorkspaceApp(
            initialUri: Uri.parse('https://example.test/workspace'),
          ),
        ),
      );

      final returnButton = find.widgetWithText(
        FilledButton,
        'Wróć do projektu',
      );
      expect(tester.widget<FilledButton>(returnButton).onPressed, isNotNull);
      await tester.tap(returnButton);
      await tester.pumpAndSettle();
      expect(find.text('Nowy projekt'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('project-brief-generator-page')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('leaving a reopened generator returns to draft setup', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = _ProjectApi()
      ..projects.add({
        ..._project(),
        'id': 'draft',
        'name': 'Background draft',
        'isDraft': true,
        'draftTeamId': null,
        'teamId': null,
        'tasks': <Object>[],
      })
      ..pendingGenerations['draft'] = 'RUNNING';
    await _mount(
      tester,
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(api)],
        child: BackendWorkspaceApp(
          initialUri: Uri.parse('https://example.test/workspace'),
        ),
      ),
    );
    await tester.tap(find.text('Wróć do generowania'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final background = find.byKey(
      const ValueKey('background-generation-action'),
    );
    expect(background, findsOneWidget);
    await tester.ensureVisible(background);
    await tester.tap(background);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('Nowy projekt'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('project-brief-generator-page')),
      findsNothing,
    );
    expect(api.briefDrafts['draft']?['analysisId'], 'analysis-draft');
    expect(api.pendingGenerations['draft'], 'RUNNING');
    await _tap(tester, 'Dalej');
    await _tap(tester, 'Dalej');
    expect(find.text('Wybierz szablon zespołu AI'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'finishing a draft with active generation reopens its generator',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final api = _ProjectApi()
        ..projects.add({
          ..._project(),
          'id': 'draft',
          'name': 'Background draft',
          'isDraft': true,
          'draftTeamId': null,
          'teamId': null,
          'tasks': <Object>[],
        })
        ..pendingGenerations['draft'] = 'RUNNING';
      await _projects(tester, api);
      await _tap(tester, 'Dokończ projekt');
      expect(
        find.byKey(const ValueKey('project-brief-generator-page')),
        findsOneWidget,
      );
      expect(api.pendingGenerations['draft'], 'RUNNING');
      expect(
        api.requests,
        isNot(contains('POST /workspace/projects/draft/brief-generations')),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('background project return selects a published project', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = _ProjectApi()
      ..projects.addAll([
        _project(),
        {..._project(), 'id': 'second', 'name': 'Second project'},
      ])
      ..pendingGenerations['second'] = 'COMPLETED';
    await _projects(tester, api, details: true);
    await _tap(tester, 'Wróć do projektu');
    expect(find.text('Second project'), findsOneWidget);
    expect(find.text('Lista projektów'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('project-brief-generator-page')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('project choices update while the selection dialog is open', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = _ProjectApi()
      ..projects.addAll([
        _project(),
        {..._project(), 'id': 'second', 'name': 'Second project'},
      ])
      ..pendingGenerations.addAll({'project': 'PAUSED', 'second': 'PAUSED'});
    await _mount(
      tester,
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(api)],
        child: BackendWorkspaceApp(
          initialUri: Uri.parse('https://example.test/workspace'),
        ),
      ),
    );
    await _tap(tester, 'Wróć do generowania');
    api.pendingGenerations.remove('second');
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('return-to-project-second')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('return-to-project-project')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('a project deleted while selecting cannot be reopened', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = _ProjectApi()
      ..projects.addAll([
        _project(),
        {..._project(), 'id': 'second', 'name': 'Second project'},
      ])
      ..pendingGenerations.addAll({'project': 'PAUSED', 'second': 'PAUSED'});
    await _mount(
      tester,
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(api)],
        child: BackendWorkspaceApp(
          initialUri: Uri.parse('https://example.test/workspace'),
        ),
      ),
    );
    await _tap(tester, 'Wróć do generowania');
    api.projects.removeWhere((project) => project['id'] == 'second');
    await tester.tap(find.byKey(const ValueKey('return-to-project-second')));
    await tester.pumpAndSettle();
    expect(
      api.requests,
      isNot(contains('GET /workspace/projects/second/brief-survey')),
    );
    expect(find.textContaining('Projekt został usunięty'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('project search combines repository and exact project type', (
    tester,
  ) async {
    final projects = WorkspaceData.fromJson({
      'definitions': <Object>[],
      'teams': <Object>[],
      'projects': [
        {..._project(), 'projectType': 'APPLICATION_CREATION'},
        {
          ..._project(),
          'id': 'maintenance',
          'name': 'Maintenance project',
          'projectType': 'APPLICATION_MAINTENANCE',
        },
      ],
    }).projects;
    await _mount(
      tester,
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceProjectsPage(
              projects: projects,
              teams: const [],
              accounts: _accounts,
              api: _ProjectApi(),
              onChanged: () {},
              onConnectAccounts: () {},
            ),
          ),
        ),
      ),
    );
    await _tap(tester, 'Szukaj projektów');
    final repository = find.widgetWithText(TextField, 'Repozytorium');
    await tester.enterText(repository, 'owner/repository');
    final maintenance = find.widgetWithText(ChoiceChip, 'Utrzymanie aplikacji');
    await tester.ensureVisible(maintenance);
    await tester.pumpAndSettle();
    await tester.tap(maintenance);
    await tester.pumpAndSettle();
    await _tap(tester, 'Pokaż wyniki');
    expect(find.text('Maintenance project'), findsOneWidget);
    expect(find.text('Real project'), findsNothing);
    await _tap(tester, 'Wyczyść filtry');
    expect(find.text('Real project'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a dashboard-selected project opens its project details', (
    tester,
  ) async {
    final projects = WorkspaceData.fromJson({
      'definitions': <Object>[],
      'projects': [_project()],
      'teams': <Object>[],
    }).projects;
    var detailsClosed = false;
    await _mount(
      tester,
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceProjectsPage(
              projects: projects,
              teams: const [],
              accounts: _accounts,
              api: _ProjectApi(),
              onChanged: () {},
              onConnectAccounts: () {},
              selectedProjectId: 'project',
              onProjectDetailsClosed: () => detailsClosed = true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Podsumowanie projektu'), findsOneWidget);
    await _tap(tester, 'Lista projektów');
    expect(detailsClosed, isTrue);
    expect(find.text('Twoje projekty'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Source mode opens the Blueprint task graph with a protected Start node',
    (tester) async {
      final api = _ProjectApi()
        ..taskGraphs['source-team'] = [
          {
            'id': 'source-start-task',
            'title': 'Start',
            'description': 'Początek grafu.',
            'teamId': 'source-team',
            'milestoneId': 'task-graph',
            'botId': null,
            'status': 'COMPLETED',
            'priority': 'URGENT',
            'isStart': true,
            'inputs': <String>[],
            'outputs': ['Start'],
            'prerequisites': <Object>[],
          },
        ];
      final workspace = WorkspaceData.fromJson({
        'definitions': <Object>[],
        'projects': [_project()],
        'teams': [
          {
            'id': 'source-team',
            'name': 'Source team',
            'description': 'Maintains the application.',
            'projectId': 'project',
            'leaderProvider': 'OPENAI',
            'botDefinitionIds': <String>[],
            'updatedAt': '2026-10-26T12:00:00.000Z',
            'bots': <Object>[],
            'tasks': <Object>[],
          },
        ],
      });
      await _mount(
        tester,
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkspaceProjectsPage(
                projects: workspace.projects,
                teams: workspace.teams,
                accounts: _accounts,
                api: api,
                onChanged: () {},
                onConnectAccounts: () {},
                selectedProjectId: 'project',
                sourceMode: true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Lista projektów'), findsNothing);
      expect(find.text('Utrzymanie'), findsNothing);
      expect(find.text('Materiały'), findsNothing);
      await _tap(tester, 'Roadmapa i zadania');
      await tester.pumpAndSettle();
      expect(find.text('Graf zadań'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Dokumenty'), findsNothing);
      expect(find.text('Start'), findsWidgets);
      expect(find.text('Dodaj task'), findsWidgets);
      expect(find.text('Dodaj etap'), findsNothing);
      expect(find.text('Analizuj dokument przez AI'), findsNothing);
      await _tap(tester, 'Dodaj task');
      expect(find.text('Wejścia'), findsOneWidget);
      expect(find.text('Wyjścia'), findsOneWidget);
      expect(find.text('Dodaj task'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Source canvas opens the node editor on secondary click', (
    tester,
  ) async {
    final api = _ProjectApi()
      ..taskGraphs['source-team'] = [
        _graphTask(
          id: 'source-start-task',
          title: 'Start',
          inputs: [],
          outputs: ['Start'],
          isStart: true,
        ),
      ];
    final workspace = WorkspaceData.fromJson({
      'definitions': <Object>[],
      'projects': [_project()],
      'teams': [
        {
          'id': 'source-team',
          'name': 'Source team',
          'description': '',
          'projectId': 'project',
          'leaderProvider': 'OPENAI',
          'botDefinitionIds': <String>[],
          'updatedAt': '2026-10-26T12:00:00.000Z',
          'bots': <Object>[],
          'tasks': <Object>[],
        },
      ],
    });
    await _mount(
      tester,
      MaterialApp(
        home: Scaffold(
          body: WorkspaceTaskGraph(
            team: workspace.teams.single,
            api: api,
            onChanged: () {},
          ),
        ),
      ),
    );
    final point =
        tester.getTopLeft(find.byType(InteractiveViewer)) +
        const Offset(20, 20);
    final mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await mouse.down(point);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(find.text('Dodaj nowy węzeł'), findsOneWidget);
    await tester.tap(find.text('Dodaj nowy węzeł'));
    await tester.pumpAndSettle();
    expect(find.text('Wejścia'), findsOneWidget);
    expect(find.text('Wyjścia'), findsOneWidget);
  });

  testWidgets('Source canvas requires a stationary five-second touch', (
    tester,
  ) async {
    final api = _ProjectApi()
      ..taskGraphs['source-team'] = [
        _graphTask(
          id: 'source-start-task',
          title: 'Start',
          inputs: [],
          outputs: ['Start'],
          isStart: true,
        ),
      ];
    final workspace = WorkspaceData.fromJson({
      'definitions': <Object>[],
      'projects': [_project()],
      'teams': [
        {
          'id': 'source-team',
          'name': 'Source team',
          'description': '',
          'projectId': 'project',
          'leaderProvider': 'OPENAI',
          'botDefinitionIds': <String>[],
          'updatedAt': '2026-10-26T12:00:00.000Z',
          'bots': <Object>[],
          'tasks': <Object>[],
        },
      ],
    });
    await _mount(
      tester,
      MaterialApp(
        home: Scaffold(
          body: WorkspaceTaskGraph(
            team: workspace.teams.single,
            api: api,
            onChanged: () {},
          ),
        ),
      ),
    );
    final point =
        tester.getTopLeft(find.byType(InteractiveViewer)) +
        const Offset(20, 20);
    var touch = await tester.startGesture(point);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Dodaj nowy węzeł'), findsNothing);
    await touch.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Dodaj nowy węzeł'), findsNothing);
    await touch.up();
    await tester.pumpAndSettle();
    touch = await tester.startGesture(point + const Offset(80, 0));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Dodaj nowy węzeł'), findsOneWidget);
    await touch.up();
  });

  testWidgets('Source canvas creates, places and renumbers stage Starts', (
    tester,
  ) async {
    final api = _ProjectApi()
      ..taskGraphs['source-team'] = [
        _graphTask(
          id: 'source-start-task',
          title: 'Start',
          inputs: [],
          outputs: ['Start'],
          isStart: true,
        ),
      ];
    final workspace = WorkspaceData.fromJson({
      'definitions': <Object>[],
      'projects': [_project()],
      'teams': [
        {
          'id': 'source-team',
          'name': 'Source team',
          'description': '',
          'projectId': 'project',
          'leaderProvider': 'OPENAI',
          'botDefinitionIds': <String>[],
          'updatedAt': '2026-10-26T12:00:00.000Z',
          'bots': <Object>[],
          'tasks': <Object>[],
        },
      ],
    });
    await _mount(
      tester,
      MaterialApp(
        home: Scaffold(
          body: WorkspaceTaskGraph(
            team: workspace.teams.single,
            api: api,
            onChanged: () {},
          ),
        ),
      ),
    );
    final point =
        tester.getTopLeft(find.byType(InteractiveViewer)) +
        const Offset(400, 320);
    final mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await mouse.down(point);
    await mouse.up();
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is PopupMenuItem<String> && widget.value == 'stage',
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nazwa etapu'),
      'Drugi etap',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Opis etapu'),
      'Opis drugiego etapu',
    );
    await _tap(tester, 'Zapisz etap');
    expect(api.sourceStages['source-team']!.last['number'], 2);
    await mouse.down(point);
    await mouse.up();
    await tester.pumpAndSettle();
    await _tap(tester, 'Start Drugi etap');
    expect(find.text('Start Drugi etap · 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Edytuj etap').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Numer etapu'),
      '1',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nazwa etapu'),
      'Etap UI',
    );
    await _select(tester, 'Kolor Startu', 'Niebieski');
    await _tap(tester, 'Zapisz etap');
    final stages = api.sourceStages['source-team']!;
    expect(stages.first['number'], 2);
    expect(stages.last['number'], 1);
    expect(stages.last['title'], 'Etap UI');
    expect(stages.last['color'], '#5C9BFF');
    expect(find.text('Start Etap UI · 1'), findsOneWidget);
    await tester.tap(find.byTooltip('Usuń etap ze Startem').last);
    await tester.pumpAndSettle();
    expect(api.sourceStages['source-team']!.length, 2);
    await _tap(tester, 'Usuń etap');
    expect(api.sourceStages['source-team']!.length, 1);
    expect(find.text('Start Etap UI · 1'), findsNothing);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton &&
                  widget.tooltip == 'Usuń etap ze Startem',
            ),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('Source canvas saves a colored comment around selected nodes', (
    tester,
  ) async {
    final api = _ProjectApi()
      ..taskGraphs['source-team'] = [
        _graphTask(
          id: 'source-start-task',
          title: 'Start',
          inputs: [],
          outputs: ['Start'],
          isStart: true,
        ),
        _graphTask(
          id: 'task-a',
          title: 'Task A',
          inputs: ['Wejście'],
          outputs: ['Wyjście'],
          prerequisites: [
            {
              'dependsOnTaskId': 'source-start-task',
              'outputPort': 'Start',
              'inputPort': 'Wejście',
            },
          ],
        ),
      ];
    final workspace = WorkspaceData.fromJson({
      'definitions': <Object>[],
      'projects': [_project()],
      'teams': [
        {
          'id': 'source-team',
          'name': 'Source team',
          'description': '',
          'projectId': 'project',
          'leaderProvider': 'OPENAI',
          'botDefinitionIds': <String>[],
          'updatedAt': '2026-10-26T12:00:00.000Z',
          'bots': <Object>[],
          'tasks': <Object>[],
        },
      ],
    });
    await _mount(
      tester,
      MaterialApp(
        home: Scaffold(
          body: WorkspaceTaskGraph(
            team: workspace.teams.single,
            api: api,
            onChanged: () {},
          ),
        ),
      ),
    );
    await _tap(tester, 'Start Etap 1 · 1');
    await _tap(tester, 'Task A');
    await _tap(tester, 'Komentarz (2)');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Treść komentarza'),
      'Wspólny obszar',
    );
    await _select(tester, 'Kolor komentarza', 'Pomarańczowy');
    await _tap(tester, 'Zapisz komentarz');
    expect(find.text('Wspólny obszar'), findsOneWidget);
    await _tap(tester, 'Zapisz graf');
    final saved = api.writes.singleWhere(
      (write) => write.path.endsWith('/task-graph'),
    );
    final comment = (saved.body['comments'] as List).single as Map;
    expect(comment['text'], 'Wspólny obszar');
    expect(comment['color'], '#E0A444');
    expect((comment['width'] as num) > 500, isTrue);
    expect(find.text('Wspólny obszar'), findsOneWidget);
    final drag = await tester.startGesture(
      tester.getCenter(find.text('Wspólny obszar')),
    );
    await drag.moveBy(const Offset(50, 0));
    await tester.pump();
    await drag.moveBy(const Offset(30, 40));
    await drag.up();
    await tester.pumpAndSettle();
    await _tap(tester, 'Zapisz graf');
    final moved = api.writes.last.body;
    final movedComment = (moved['comments'] as List).single as Map;
    expect(movedComment['x'], (comment['x'] as num) + 30);
    expect(movedComment['y'], (comment['y'] as num) + 40);
    final movedPositions = (moved['positions'] as List).cast<Map>();
    expect(
      movedPositions.singleWhere(
        (position) => position['taskId'] == 'source-start-task',
      )['x'],
      110,
    );
    expect(
      movedPositions.singleWhere(
        (position) => position['taskId'] == 'task-a',
      )['x'],
      490,
    );
    await tester.tap(find.byTooltip('Edytuj komentarz'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Treść komentarza'),
      'Zmieniony obszar',
    );
    await _select(tester, 'Kolor komentarza', 'Niebieski');
    await _tap(tester, 'Zapisz komentarz');
    await _tap(tester, 'Zapisz graf');
    final edited = (api.writes.last.body['comments'] as List).single as Map;
    expect(edited['text'], 'Zmieniony obszar');
    expect(edited['color'], '#5C9BFF');
    expect(find.text('Zmieniony obszar'), findsOneWidget);
    await tester.tap(find.byTooltip('Usuń komentarz'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Dodaj task');
    expect(api.writes.last.body['comments'], isEmpty);
    expect(find.text('Zmieniony obszar'), findsNothing);
    expect(find.text('Wejścia'), findsOneWidget);
    await _tap(tester, 'Anuluj');
  });

  testWidgets('Source Blueprint connects named ports and saves the graph', (
    tester,
  ) async {
    final api = _ProjectApi()
      ..taskGraphs['source-team'] = [
        _graphTask(
          id: 'source-start-task',
          title: 'Start',
          inputs: [],
          outputs: ['Start'],
          isStart: true,
        ),
        _graphTask(
          id: 'task-a',
          title: 'Task A',
          inputs: ['Ready'],
          outputs: ['Done'],
          prerequisites: [
            {
              'dependsOnTaskId': 'source-start-task',
              'outputPort': 'Start',
              'inputPort': 'Ready',
            },
          ],
        ),
        _graphTask(
          id: 'task-b',
          title: 'Task B',
          inputs: ['Next'],
          outputs: ['Result'],
        ),
      ];
    final workspace = WorkspaceData.fromJson({
      'definitions': <Object>[],
      'projects': [_project()],
      'teams': [
        {
          'id': 'source-team',
          'name': 'Source team',
          'description': '',
          'projectId': 'project',
          'leaderProvider': 'OPENAI',
          'botDefinitionIds': <String>[],
          'updatedAt': '2026-10-26T12:00:00.000Z',
          'bots': <Object>[],
          'tasks': <Object>[],
        },
      ],
    });
    await _mount(
      tester,
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceProjectsPage(
              projects: workspace.projects,
              teams: workspace.teams,
              accounts: _accounts,
              api: api,
              onChanged: () {},
              onConnectAccounts: () {},
              selectedProjectId: 'project',
              sourceMode: true,
            ),
          ),
        ),
      ),
    );

    await _tap(tester, 'Roadmapa i zadania');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Zapisz graf');
    await tester.pumpAndSettle();

    final saved = api.writes.singleWhere(
      (write) => write.path.endsWith('/task-graph'),
    );
    final connections = saved.body['connections'] as List;
    expect(
      connections,
      contains(
        predicate<Map>(
          (connection) =>
              connection['sourceTaskId'] == 'task-a' &&
              connection['sourcePort'] == 'Done' &&
              connection['targetTaskId'] == 'task-b' &&
              connection['targetPort'] == 'Next',
        ),
      ),
    );
    expect(
      connections,
      isNot(
        contains(
          predicate<Map>(
            (connection) =>
                connection['sourceTaskId'] == 'source-start-task' &&
                connection['targetTaskId'] == 'task-b',
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty Source overview keeps zero metrics and charts visible', (
    tester,
  ) async {
    final workspace = WorkspaceData.fromJson({
      'definitions': <Object>[],
      'projects': [_project()..['tasks'] = <Object>[]],
      'teams': <Object>[],
    });
    await _mount(
      tester,
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceProjectsPage(
              projects: workspace.projects,
              teams: const [],
              accounts: _accounts,
              api: _ProjectApi(),
              onChanged: () {},
              onConnectAccounts: () {},
              selectedProjectId: 'project',
              sourceMode: true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Postęp projektu'), findsOneWidget);
    expect(find.textContaining('Brak zadań do podsumowania.'), findsOneWidget);
    expect(find.text('Realizacja projektu'), findsOneWidget);
    expect(find.text('Zadania według statusu'), findsOneWidget);
    expect(find.text('Zadania według priorytetu'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty Source roadmap links to team setup', (tester) async {
    final workspace = WorkspaceData.fromJson({
      'definitions': <Object>[],
      'projects': [_project()],
      'teams': <Object>[],
    });
    await _mount(
      tester,
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkspaceProjectsPage(
              projects: workspace.projects,
              teams: const [],
              accounts: _accounts,
              api: _ProjectApi(),
              onChanged: () {},
              onConnectAccounts: () {},
              selectedProjectId: 'project',
              sourceMode: true,
            ),
          ),
        ),
      ),
    );

    await _tap(tester, 'Roadmapa i zadania');
    expect(find.text('Roadmapa'), findsOneWidget);
    await _tap(tester, 'Przejdź do zespołów');
    expect(find.text('Zespoły AI'), findsOneWidget);
    expect(find.text('Dodaj zespół'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('project details show task status and priority charts', (
    tester,
  ) async {
    final api = _ProjectApi()..projects.add(_project());
    await _projects(tester, api, details: true, section: 'Przegląd');

    expect(find.text('Realizacja projektu'), findsOneWidget);
    expect(find.text('Zadania według statusu'), findsOneWidget);
    expect(find.text('Zadania według priorytetu'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'projects dashboard charts aggregate tasks and open project details',
    (tester) async {
      final secondProject = _project()
        ..['id'] = 'second-project'
        ..['name'] = 'Second project'
        ..['tasks'] = [
          {
            'id': 'completed-task',
            'title': 'Completed work',
            'description': '',
            'teamId': null,
            'botId': null,
            'priority': 'URGENT',
            'status': 'COMPLETED',
          },
          {
            'id': 'blocked-task',
            'title': 'Blocked work',
            'description': '',
            'teamId': null,
            'botId': null,
            'priority': 'HIGH',
            'status': 'BLOCKED',
          },
        ];
      final emptyProject = _project()
        ..['id'] = 'empty-project'
        ..['name'] = 'Empty project'
        ..['tasks'] = <Object>[];
      final api = _ProjectApi();
      api.projects
        ..add(_project())
        ..add(secondProject)
        ..add(emptyProject);
      await _projects(tester, api);

      final subtitle = find.textContaining(
        'Projekty, zespoły AI i dokumenty PDF',
      );
      final banner = find
          .ancestor(
            of: subtitle,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Container &&
                  widget.decoration is BoxDecoration &&
                  (widget.decoration! as BoxDecoration).gradient
                      is LinearGradient,
            ),
          )
          .first;
      final gradient =
          (tester.widget<Container>(banner).decoration! as BoxDecoration)
                  .gradient!
              as LinearGradient;
      final foreground = tester.widget<Text>(subtitle).style!.color!;
      for (var index = 0; index <= 100; index++) {
        final background = Color.lerp(
          gradient.colors.first,
          gradient.colors.last,
          index / 100,
        )!;
        final textColor = Color.alphaBlend(foreground, background);
        final contrast =
            (textColor.computeLuminance() + 0.05) /
            (background.computeLuminance() + 0.05);
        expect(contrast, greaterThanOrEqualTo(4.5));
      }

      expect(find.text('Wykresy portfolio'), findsOneWidget);
      expect(find.text('Zadania według statusu'), findsOneWidget);
      expect(find.text('Zadania według priorytetu'), findsOneWidget);
      expect(find.text('Postęp projektów'), findsOneWidget);
      expect(find.text('0/1 ukończonych'), findsOneWidget);
      expect(find.text('1/2 ukończonych · 1 zablokowanych'), findsOneWidget);
      expect(find.text('Brak zadań'), findsOneWidget);

      final projectProgress = find.widgetWithText(ListTile, 'Real project');
      await tester.ensureVisible(projectProgress);
      await tester.tap(projectProgress);
      await tester.pumpAndSettle();
      expect(find.text('Podsumowanie projektu'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'project sections keep maintenance separate from roadmap and files',
    (tester) async {
      final api = _ProjectApi()..projects.add(_project());
      await _projects(tester, api, details: true);

      expect(find.text('System kontroli i utrzymanie aplikacji'), findsNothing);
      await _tap(tester, 'Utrzymanie');
      expect(
        find.text('System kontroli i utrzymanie aplikacji'),
        findsOneWidget,
      );
      await _tap(tester, 'Materiały');
      expect(find.text('Opis zadania i materiały dla zespołu'), findsOneWidget);
      expect(find.text('System kontroli i utrzymanie aplikacji'), findsNothing);
      await _tap(tester, 'Roadmapa i zadania');
      expect(
        find.textContaining(
          'Dodaj zespół projektu, aby otworzyć canvas Road Map',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('project teams are added from AI team cards, not bot list', (
    tester,
  ) async {
    final api = _ProjectApi()
      ..projects.add(_project())
      ..teams.add({
        'id': 'reusable-team',
        'name': 'Zespół frontendowy',
        'description': 'Projektowanie i implementacja interfejsu.',
        'projectId': null,
        'botDefinitionIds': ['developer'],
        'updatedAt': '2026-10-26T12:00:00.000Z',
        'bots': <Object>[],
        'tasks': <Object>[],
      });

    await _projects(tester, api, details: true, section: 'Zespoły');
    await _tap(tester, 'Dodaj zespół');

    expect(find.text('Dodaj zespół AI'), findsOneWidget);
    expect(find.text('Zespół frontendowy'), findsOneWidget);
    expect(find.text('Oficjalne boty'), findsNothing);
    expect(find.text('Dodaj wybrany zespół'), findsOneWidget);
    await _tap(tester, 'Zespół frontendowy');
    await _tap(tester, 'Dodaj wybrany zespół');

    final write = api.writes.lastWhere(
      (write) => write.path == '/workspace/projects/project',
    );
    expect(write.method, 'PATCH');
    expect(write.body, {'teamId': 'reusable-team'});
    expect(api.teams.first['projectId'], isNull);
    expect(api.teams.last['projectId'], 'project');
    expect(api.teams.last['name'], 'Zespół frontendowy · Real project');
  });

  testWidgets('project document counts include PDFs and attachments', (
    tester,
  ) async {
    final project = _project()
      ..['files'] = [
        {'id': 'attachment-1', 'filename': 'notes.txt', 'sizeBytes': 128},
        {'id': 'attachment-2', 'filename': 'image.png', 'sizeBytes': 256},
      ]
      ..['documents'] = [
        {'id': 'document-1', 'filename': 'brief.pdf', 'currentVersion': 1},
      ];
    final api = _ProjectApi()..projects.add(project);

    await _projects(tester, api);

    expect(find.text('Dostarczone dokumenty'), findsOneWidget);
    expect(find.text('3 dokumenty'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await _projects(tester, api, details: true, section: 'Materiały');
    expect(find.textContaining('Dostarczone dokumenty: 3'), findsOneWidget);
  });

  testWidgets('repository selector ignores stale account replies', (
    tester,
  ) async {
    final api = _ProjectApi();
    final first = Completer<Map<String, dynamic>>();
    api.repositoryResponses['/github/accounts/main/repositories?page=1'] =
        first.future;
    api.repositoryResponses['/github/accounts/other/repositories?page=1'] =
        Future.value({
          'repositories': [_repository('secondary/current')],
          'nextPage': null,
        });
    final selections = <WorkspaceRepositorySelection?>[];
    await _mount(
      tester,
      MaterialApp(
        theme: controlCenterTheme(),
        home: Scaffold(
          body: WorkspaceRepositoryPicker(
            api: api,
            accounts: _accounts,
            onChanged: selections.add,
          ),
        ),
      ),
    );
    final accountField = find.byType(DropdownButtonFormField<String>).first;
    await tester.tap(accountField);
    await tester.pumpAndSettle();
    expect(find.text('@expired'), findsNothing);
    await tester.tap(find.text('@owner').last);
    await tester.pump();
    await tester.tap(accountField);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('@secondary').last);
    await tester.pumpAndSettle();
    first.complete({
      'repositories': [_repository('owner/outdated')],
      'nextPage': null,
    });
    await tester.pumpAndSettle();
    await _select(tester, 'Wspólne repozytorium', 'secondary/current');
    expect(selections.last, (
      accountId: 'other',
      repository: 'secondary/current',
    ));
    expect(find.text('owner/outdated'), findsNothing);
  });

  testWidgets(
    'documentation action creates the project draft before opening the survey',
    (tester) async {
      final api = _ProjectApi();
      await _projects(tester, api);
      await _tap(tester, 'Dodaj projekt');
      await _fill(tester, 'Nazwa projektu', 'Survey first');
      await _select(tester, 'Główne konto GitHub projektu', '@owner');
      await _select(tester, 'Wspólne repozytorium', 'owner/repository');
      await _tap(tester, 'Dalej');
      expect(api.projects, isEmpty);
      await _tap(tester, 'Generuj dokumentację z ankiety');
      expect(api.projects.single['isDraft'], isTrue);
      expect(find.text('Generuj projekt z ankiety'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'projects use paginated repositories and persist selected account',
    (tester) async {
      final api = _ProjectApi();
      api.teams.add({
        'id': 'team-template',
        'name': 'Frontend template',
        'description': 'Web specialists.',
        'projectId': null,
        'botDefinitionIds': ['developer'],
        'updatedAt': '2026-10-26T12:00:00.000Z',
        'bots': <Object>[],
        'tasks': <Object>[],
      });
      api.repositoryResponses['/github/accounts/main/repositories?page=1'] =
          Future.value({
            'repositories': [_repository('owner/read-only', writable: false)],
            'nextPage': 2,
          });
      api.repositoryResponses['/github/accounts/main/repositories?page=2'] =
          Future.value({
            'repositories': [_repository('owner/repository')],
            'nextPage': null,
          });
      await _projects(tester, api);
      await _tap(tester, 'Dodaj projekt');
      expect(
        tester
            .widget<TabBar>(find.byType(TabBar).first)
            .tabs
            .map((tab) => (tab as Tab).text)
            .toList(),
        ['Projekt', 'Dokumentacja', 'Boty', 'Road Map', 'Podsumowanie'],
      );
      await _fill(tester, 'Nazwa projektu', 'New shared project');
      await _fill(tester, 'Pełny opis zadania dla botów', 'Build navigation.');
      await _select(tester, 'Rodzaj projektu', 'Utrzymanie aplikacji');
      await _select(tester, 'Główne konto GitHub projektu', '@owner');
      final repositoryField = tester.widget<DropdownButton<String>>(
        find.descendant(
          of: find.byWidgetPredicate(
            (widget) =>
                widget is DropdownButtonFormField<String> &&
                widget.decoration.labelText == 'Wspólne repozytorium',
          ),
          matching: find.byType(DropdownButton<String>),
        ),
      );
      expect(repositoryField.items!.single.enabled, isFalse);
      await _tap(tester, 'Wczytaj więcej repozytoriów');
      await _select(tester, 'Wspólne repozytorium', 'owner/repository');
      await _tap(tester, 'Dalej');
      expect(find.text('Dokumentacja i materiały'), findsOneWidget);
      expect(find.text('Otwórz edytor PDF'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(
                FilledButton,
                'Generuj dokumentację z ankiety',
              ),
            )
            .onPressed,
        isNotNull,
      );
      await _tap(tester, 'Dalej');
      await _tap(tester, 'Frontend template');
      expect(api.projects.single['isDraft'], isTrue);
      expect(api.writes.first.body['draft'], isTrue);
      await _tap(tester, 'Dalej');
      await _tap(tester, 'Dalej');
      await _tap(tester, 'Utwórz projekt');
      expect(api.writes.first.body, {
        'name': 'New shared project',
        'projectType': 'APPLICATION_MAINTENANCE',
        'description': '',
        'brief': 'Build navigation.',
        'teamId': 'team-template',
        'githubAccountId': 'main',
        'repository': 'owner/repository',
        'draft': true,
      });
      expect(api.teams.first['projectId'], isNull);
      expect(api.teams.last['projectId'], 'created-project');
      expect(api.projects.single['isDraft'], isFalse);
      expect(find.text('Podsumowanie projektu'), findsOneWidget);
      expect(find.text('New shared project'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _projects(tester, api);
      expect(find.text('New shared project'), findsNWidgets(2));
    },
  );

  testWidgets(
    'project documentation tab opens the PDF editor for a generated brief',
    (tester) async {
      final api = _ProjectApi()
        ..projects.add({
          ..._project(),
          'id': 'generated-draft',
          'name': 'Generated documentation',
          'isDraft': true,
          'draftTeamId': null,
          'teamId': null,
          'files': [
            {
              'id': 'generated-brief',
              'filename': 'projekt-generated-documentation-specyfikacja.pdf',
              'sizeBytes': 128,
            },
          ],
          'tasks': <Object>[],
        });

      await _projects(tester, api);
      await _tap(tester, 'Dokończ projekt');
      await _tap(tester, 'Dokumentacja');

      final editorButton = find.widgetWithText(
        OutlinedButton,
        'Otwórz edytor PDF',
      );
      expect(editorButton, findsOneWidget);
      expect(tester.widget<OutlinedButton>(editorButton).onPressed, isNotNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'project drafts can be saved and resumed with inactive generated tasks',
    (tester) async {
      final api = _ProjectApi()
        ..draftTaskCount = 2
        ..teams.add({
          'id': 'draft-template',
          'name': 'Reusable team',
          'description': 'Shared bot lineup.',
          'projectId': null,
          'botDefinitionIds': ['developer'],
          'updatedAt': '2026-10-26T12:00:00.000Z',
          'bots': <Object>[],
          'tasks': <Object>[],
        });
      await _projects(tester, api);
      await _tap(tester, 'Dodaj projekt');
      await _fill(tester, 'Nazwa projektu', 'Project to finish later');
      await _select(tester, 'Główne konto GitHub projektu', '@owner');
      await _select(tester, 'Wspólne repozytorium', 'owner/repository');
      await _tap(tester, 'Dalej');
      expect(find.text('Dokumentacja i materiały'), findsOneWidget);
      await _tap(tester, 'Dalej');
      expect(find.text('Reusable team'), findsOneWidget);
      await _tap(tester, 'Dalej');
      expect(api.projects.single['isDraft'], isTrue);
      expect(api.teams.last['projectId'], 'created-project');
      expect(find.text('Zapisz i dokończ później'), findsOneWidget);
      await _tap(tester, 'Zapisz i dokończ później');

      expect(api.projects.single['isDraft'], isTrue);
      final draftUpdates = api.writes.where((write) => write.method == 'PATCH');
      expect(
        draftUpdates.every(
          (write) => write.body['teamId'] == 'instance-created-project',
        ),
        isTrue,
      );
      expect(draftUpdates, isNotEmpty);
      expect(find.text('Projekty robocze'), findsOneWidget);
      expect(
        find.text(
          'Wygenerowane zadania (2 zadania) są nieaktywne. Dokończ projekt, aby móc je uruchomić.',
        ),
        findsOneWidget,
      );
      expect(find.text('Generated task 0'), findsOneWidget);
      expect(
        find.text('Uzupełnij projekt do końca, aby odblokować to zadanie.'),
        findsNWidgets(2),
      );
      await _tap(tester, 'Dokończ projekt');

      expect(find.text('Project to finish later'), findsWidgets);
      expect(find.text('owner/repository'), findsWidgets);
      expect(find.text('Zapisz i dokończ później'), findsOneWidget);
      await _tap(tester, 'Dalej');
      expect(find.text('Dokumentacja i materiały'), findsOneWidget);
      expect(find.text('Zapisz i dokończ później'), findsOneWidget);
      await _tap(tester, 'Dalej');
      expect(find.text('Boty'), findsOneWidget);
      expect(find.text('Zapisz i dokończ później'), findsOneWidget);
      await _tap(tester, 'Dalej');
      expect(find.text('Road Map i diagram projektu'), findsOneWidget);
      expect(find.text('Zapisz i dokończ później'), findsOneWidget);
      await _tap(tester, 'Dalej');
      expect(find.text('Podsumowanie projektu'), findsOneWidget);
      expect(find.text('Zapisz i dokończ później'), findsOneWidget);
      await _tap(tester, 'Zapisz i dokończ później');
      expect(find.text('Projekty robocze'), findsOneWidget);
      expect(api.projects.single['isDraft'], isTrue);
      expect(api.projects.single['draftTeamId'], 'instance-created-project');
      expect(
        api.teams.where(
          (team) => team['projectId'] == api.projects.single['id'],
        ),
        hasLength(1),
      );
      expect(draftUpdates.length, greaterThanOrEqualTo(2));
      expect(
        draftUpdates.every(
          (write) => write.body['teamId'] == 'instance-created-project',
        ),
        isTrue,
      );
      await _tap(tester, 'Usuń projekt roboczy');
      expect(find.text('Usuń projekt?'), findsOneWidget);
      await _tap(tester, 'Anuluj');
      expect(api.projects, hasLength(1));
      await _tap(tester, 'Usuń projekt roboczy');
      await _tap(tester, 'Usuń');
      expect(api.projects, isEmpty);
      expect(find.text('Projekty robocze'), findsNothing);
    },
  );

  testWidgets('resuming an unassigned draft does not switch team templates', (
    tester,
  ) async {
    final api = _ProjectApi()
      ..projects.add({
        ..._project(),
        'id': 'unassigned-draft',
        'name': 'Unassigned draft',
        'isDraft': true,
        'draftTeamId': null,
        'teamId': null,
        'tasks': <Object>[],
      })
      ..teams.add({
        'id': 'reusable-template',
        'name': 'Reusable team',
        'description': 'Shared bot lineup.',
        'projectId': null,
        'botDefinitionIds': ['developer'],
        'updatedAt': '2026-10-26T12:00:00.000Z',
        'bots': <Object>[],
        'tasks': <Object>[],
      });

    await _projects(tester, api);
    await _tap(tester, 'Dokończ projekt');
    await _tap(tester, 'Dalej');
    await _tap(tester, 'Dalej');

    expect(find.text('Boty'), findsOneWidget);
    expect(find.text('Zmienić szablon zespołu?'), findsNothing);
    expect(
      api.writes.lastWhere((write) => write.method == 'PATCH').body,
      isNot(contains('teamId')),
    );
  });

  testWidgets('image attachments show thumbnails and an enlarged preview', (
    tester,
  ) async {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
    );
    final api = _ProjectApi()
      ..content['concept.png'] = bytes
      ..projects.add({
        ..._project(),
        'files': [
          {
            'id': 'concept.png',
            'filename': 'concept.png',
            'sizeBytes': bytes.length,
          },
        ],
      });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceFilesPanel(
            api: api,
            collection: 'projects',
            ownerId: 'project',
            files: [
              (
                id: 'concept.png',
                filename: 'concept.png',
                sizeBytes: bytes.length,
              ),
            ],
            onChanged: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('concept.png (1 KB)'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('attachment-image-preview-concept.png')),
      findsOneWidget,
    );
    expect(find.byType(CircleAvatar), findsOneWidget);
    await tester.tap(find.byTooltip('Pokaż podgląd obrazu'));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('Nie można wyświetlić tego obrazu.'), findsNothing);
  });

  testWidgets('editable PDF attachments expose the project editor action', (
    tester,
  ) async {
    final api = _ProjectApi();
    String? openedFileId;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceFilesPanel(
            api: api,
            collection: 'projects',
            ownerId: 'project',
            files: [(id: 'brief-pdf', filename: 'brief.pdf', sizeBytes: 1234)],
            editablePdfId: 'brief-pdf',
            onEditPdf: (file) => openedFileId = file.id,
            onChanged: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final editButton = find.byKey(const ValueKey('edit-pdf-brief-pdf'));
    expect(editButton, findsOneWidget);
    await tester.tap(editButton);
    expect(openedFileId, 'brief-pdf');
  });

  testWidgets('assigning a team to an unassigned draft enables its roadmap', (
    tester,
  ) async {
    final api = _ProjectApi()
      ..projects.add({
        ..._project(),
        'id': 'unassigned-draft',
        'name': 'Unassigned draft',
        'isDraft': true,
        'draftTeamId': null,
        'teamId': null,
        'tasks': <Object>[],
      })
      ..teams.add({
        'id': 'reusable-template',
        'name': 'Reusable team',
        'description': 'Shared bot lineup.',
        'projectId': null,
        'botDefinitionIds': ['developer'],
        'updatedAt': '2026-10-26T12:00:00.000Z',
        'bots': <Object>[],
        'tasks': <Object>[],
      });

    await _projects(tester, api);
    await _tap(tester, 'Dokończ projekt');
    await _tap(tester, 'Dalej');
    await _tap(tester, 'Dalej');
    await _tap(tester, 'Reusable team');
    await _tap(tester, 'Dalej');

    expect(find.text('Road Map i diagram projektu'), findsOneWidget);
    expect(find.text('Dodaj etap'), findsOneWidget);
    expect(api.projects.single['draftTeamId'], isNotNull);
    expect(
      api.writes.lastWhere((write) => write.method == 'PATCH').body['teamId'],
      'reusable-template',
    );
    expect(find.text('Zmienić szablon zespołu?'), findsNothing);
  });

  testWidgets(
    'new project validates its name and repository before creating a draft',
    (tester) async {
      final api = _ProjectApi();
      await _projects(tester, api);
      await _tap(tester, 'Dodaj projekt');

      await _tap(tester, 'Dalej');
      expect(find.text('Podaj nazwę projektu.'), findsOneWidget);
      expect(api.writes, isEmpty);

      await _fill(tester, 'Nazwa projektu', 'Validated project');
      await _tap(tester, 'Dalej');
      await _tap(tester, 'Dalej');
      expect(
        find.text('Wybierz główne konto GitHub i repozytorium.'),
        findsOneWidget,
      );
      expect(api.writes, isEmpty);
      expect(api.projects, isEmpty);
    },
  );

  testWidgets('project wizard shows editable roadmap for its first AI team', (
    tester,
  ) async {
    final api = _ProjectApi()
      ..teams.add({
        'id': 'reusable-template',
        'name': 'Reusable team',
        'description': 'Shared bot lineup.',
        'projectId': null,
        'botDefinitionIds': ['developer'],
        'updatedAt': '2026-10-26T12:00:00.000Z',
        'bots': <Object>[],
        'tasks': <Object>[],
      });
    await _projects(tester, api);
    await _tap(tester, 'Dodaj projekt');
    await _fill(tester, 'Nazwa projektu', 'Documentation project');
    await _select(tester, 'Główne konto GitHub projektu', '@owner');
    await _select(tester, 'Wspólne repozytorium', 'owner/repository');
    await _tap(tester, 'Dalej');
    await _tap(tester, 'Dalej');
    expect(api.projects.single['isDraft'], isTrue);
    expect(find.text('Boty'), findsOneWidget);
    await _tap(tester, 'Dalej');
    expect(find.text('Road Map i diagram projektu'), findsOneWidget);
    expect(find.text('Dodaj etap'), findsOneWidget);
    await _tap(tester, 'Dodaj etap');
    await tester.pumpAndSettle();
    expect(find.text('Dodaj etap Road Map'), findsOneWidget);
    final titleField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.labelText == 'Nazwa etapu',
    );
    await tester.ensureVisible(titleField);
    await tester.enterText(titleField, 'Ręczne planowanie');
    await _tap(tester, 'Zapisz etap');
    expect(
      (api.roadmaps['instance-created-project']!.single as Map)['title'],
      'Ręczne planowanie',
    );
    await _tap(tester, 'Analizuj dokument przez AI');
    await tester.pumpAndSettle();
    expect(find.text('Studio Road Map'), findsOneWidget);
    expect(
      api.requests,
      contains('GET /workspace/teams/instance-created-project/analyses'),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('project wizard can use a team already assigned to a project', (
    tester,
  ) async {
    final existingProject = _project()
      ..['id'] = 'existing-project'
      ..['isDraft'] = false;
    final api = _ProjectApi()
      ..projects.add(existingProject)
      ..teams.add({
        'id': 'existing-project-team',
        'name': 'Existing project team',
        'description': 'Reusable composition.',
        'projectId': 'existing-project',
        'botDefinitionIds': ['developer'],
        'updatedAt': '2026-10-26T12:00:00.000Z',
        'bots': <Object>[],
        'tasks': <Object>[],
      });

    await _projects(tester, api);
    await _tap(tester, 'Dodaj projekt');
    await _fill(tester, 'Nazwa projektu', 'Reuse project team');
    await _select(tester, 'Główne konto GitHub projektu', '@owner');
    await _select(tester, 'Wspólne repozytorium', 'owner/repository');
    await _tap(tester, 'Dalej');
    expect(find.text('Dokumentacja i materiały'), findsOneWidget);
    await _tap(tester, 'Dalej');
    expect(find.text('Existing project team'), findsOneWidget);
    await _tap(tester, 'Existing project team');
    await _tap(tester, 'Dalej');

    expect(api.writes.first.body['teamId'], 'existing-project-team');
    expect(api.teams.first['projectId'], 'existing-project');
    expect(api.teams.last['projectId'], 'created-project');
  });

  testWidgets(
    'project wizard auto-assigns documentation to its first AI team',
    (tester) async {
      final api = _ProjectApi()
        ..teams.add({
          'id': 'reusable-template',
          'name': 'Reusable team',
          'description': 'Shared bot lineup.',
          'projectId': null,
          'botDefinitionIds': ['developer'],
          'updatedAt': '2026-10-26T12:00:00.000Z',
          'bots': <Object>[],
          'tasks': <Object>[],
        });
      await _projects(tester, api);
      await _tap(tester, 'Dodaj projekt');
      await _fill(tester, 'Nazwa projektu', 'Documentation project');
      await _select(tester, 'Główne konto GitHub projektu', '@owner');
      await _select(tester, 'Wspólne repozytorium', 'owner/repository');
      await _tap(tester, 'Dalej');
      await _tap(tester, 'Dalej');

      expect(api.teams.first['projectId'], isNull);
      expect(api.teams.last['projectId'], 'created-project');
      await _tap(tester, 'Dokumentacja');
      expect(find.text('Generuj dokumentację z ankiety'), findsOneWidget);
      expect(find.text('Utwórz projekt'), findsNothing);
      await _fill(tester, 'Główny prompt dokumentacji', 'Dokumentuj API.');
      picker.selection = [
        TestPickedFile('requirements.txt', data: Uint8List.fromList([1, 2, 3])),
      ];
      await _tap(tester, 'Dodaj pliki');
      await _tap(tester, 'Prześlij wybrane pliki');
      expect(api.uploaded.single.collection, 'projects');
      expect(api.uploaded.single.owner, 'created-project');
      expect(api.uploaded.single.filename, 'requirements.txt');
      expect(api.uploaded.single.bytes, [1, 2, 3]);
      await _tap(tester, 'Generuj dokumentację z ankiety');
      await tester.pumpAndSettle();
      expect(
        api.writes
            .lastWhere(
              (write) => write.path == '/workspace/projects/created-project',
            )
            .body['brief'],
        'Dokumentuj API.',
      );
      expect(
        find.text('Generuj Dokumentację Projektu z Ankiety'),
        findsOneWidget,
      );
      expect(find.textContaining('Reusable team'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'project save error retains form and cancellation never creates data',
    (tester) async {
      final api = _ProjectApi()
        ..saveError = const ApiException(
          'REPOSITORY_ACCESS_DENIED',
          'Write access denied.',
        );
      await _projects(tester, api);
      await _tap(tester, 'Dodaj projekt');
      await _fill(tester, 'Nazwa projektu', 'Unpublished project');
      await _select(tester, 'Główne konto GitHub projektu', '@owner');
      await _select(tester, 'Wspólne repozytorium', 'owner/repository');
      await _tap(tester, 'Dalej');
      await _tap(tester, 'Dalej');
      expect(find.text('Write access denied.'), findsOneWidget);
      expect(api.projects, isEmpty);
      await _tap(tester, 'Projekt');
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).first)
            .controller
            ?.text,
        'Unpublished project',
      );
      await _tap(tester, 'Anuluj');
      expect(find.text('Szczegóły zadania'), findsNothing);
      expect(api.projects, isEmpty);
    },
  );

  testWidgets('cancelling a draft hides its project and team instance', (
    tester,
  ) async {
    final api = _ProjectApi()
      ..teams.add({
        'id': 'cancel-template',
        'name': 'Reusable team',
        'description': 'Shared bot lineup.',
        'projectId': null,
        'botDefinitionIds': ['developer'],
        'updatedAt': '2026-10-26T12:00:00.000Z',
        'bots': <Object>[],
        'tasks': <Object>[],
      });
    await _projects(tester, api);
    await _tap(tester, 'Dodaj projekt');
    await _fill(tester, 'Nazwa projektu', 'Cancelled draft');
    await _select(tester, 'Główne konto GitHub projektu', '@owner');
    await _select(tester, 'Wspólne repozytorium', 'owner/repository');
    await _tap(tester, 'Dalej');
    await _tap(tester, 'Dalej');
    await _tap(tester, 'Reusable team');
    await _tap(tester, 'Dalej');

    expect(api.projects.single['isDraft'], isTrue);
    await _tap(tester, 'Anuluj');
    await _tap(tester, 'Usuń projekt roboczy');
    expect(api.projects, isEmpty);
    expect(api.teams, hasLength(1));
    expect(find.text('Cancelled draft'), findsNothing);
  });

  testWidgets(
    'project detail preserves project-only tasks and edits shared context',
    (tester) async {
      final api = _ProjectApi()..projects.add(_project());
      await _projects(
        tester,
        api,
        details: true,
        section: 'Roadmapa i zadania',
      );
      expect(find.text('Existing project-only task'), findsOneWidget);
      expect(find.text('Utwórz zespół'), findsNothing);
      expect(find.text('Analizuj dokument przez AI'), findsNothing);
      await _tap(tester, 'Przegląd');
      await _tap(tester, 'Edytuj opis i materiały');
      await _fill(
        tester,
        'Kontekst repozytorium dla botów',
        'Shared architecture notes.',
      );
      await _tap(tester, 'Zapisz zmiany');
      expect(api.writes.single.method, 'PATCH');
      expect(api.writes.single.body, {
        'name': 'Real project',
        'projectType': 'APPLICATION_CREATION',
        'description': 'Shared implementation',
        'brief': 'Build accessible navigation.',
        'repositoryContext': 'Shared architecture notes.',
      });
      await _tap(tester, 'Materiały');
      expect(find.text('Shared architecture notes.'), findsOneWidget);
      await _tap(tester, 'Roadmapa i zadania');
      expect(find.text('Existing project-only task'), findsOneWidget);
    },
  );

  testWidgets(
    'binary files upload and download without converting remote metadata to empty files',
    (tester) async {
      final api = _ProjectApi()..projects.add(_project());
      final bytes = Uint8List.fromList([0, 255, 17, 128]);
      picker.selection = [
        TestPickedFile('brief.pdf', data: bytes),
        TestPickedFile('image.png', data: bytes),
        TestPickedFile('archive.zip', data: bytes),
      ];
      await _projects(tester, api, details: true, section: 'Materiały');
      await _tap(tester, 'Dodaj pliki');
      expect(api.uploaded, isEmpty);
      await _tap(tester, 'Prześlij wybrane pliki');
      expect(api.uploaded.map((file) => file.filename), [
        'brief.pdf',
        'image.png',
        'archive.zip',
      ]);
      for (final file in api.uploaded) {
        expect(file.collection, 'projects');
        expect(file.owner, 'project');
        expect(file.bytes, orderedEquals(bytes));
      }
      expect(
        tester.widget<DemoAttachments>(find.byType(DemoAttachments)).files,
        isEmpty,
      );
      await _tap(tester, 'archive.zip (1 KB)');
      expect(picker.saved.single.filename, 'archive.zip');
      expect(picker.saved.single.bytes, orderedEquals(bytes));
      await tester.pumpWidget(const SizedBox());
      await _projects(tester, api, details: true, section: 'Materiały');
      expect(find.text('brief.pdf (1 KB)'), findsOneWidget);
      expect(
        tester.widget<DemoAttachments>(find.byType(DemoAttachments)).files,
        isEmpty,
      );
    },
  );

  testWidgets('partial upload keeps only unsent drafts for explicit retry', (
    tester,
  ) async {
    final api = _ProjectApi()
      ..projects.add(_project())
      ..uploadFailure = 'second.png';
    picker.selection = [
      TestPickedFile('first.pdf'),
      TestPickedFile('second.png'),
    ];
    await _projects(tester, api, details: true, section: 'Materiały');
    await _tap(tester, 'Dodaj pliki');
    await _tap(tester, 'Prześlij wybrane pliki');
    expect(find.textContaining('Upload interrupted.'), findsOneWidget);
    expect(find.text('first.pdf (1 KB)'), findsOneWidget);
    expect(
      tester
          .widget<DemoAttachments>(find.byType(DemoAttachments))
          .files
          .single
          .name,
      'second.png',
    );
    api.uploadFailure = null;
    await _tap(tester, 'Prześlij wybrane pliki');
    expect(api.uploaded.map((file) => file.filename), [
      'first.pdf',
      'second.png',
      'second.png',
    ]);
    expect(find.text('second.png (1 KB)'), findsOneWidget);
    expect(
      tester.widget<DemoAttachments>(find.byType(DemoAttachments)).files,
      isEmpty,
    );
  });

  testWidgets(
    'file quota includes existing server files and accepts exactly 30 MB',
    (tester) async {
      final project = _project();
      project['files'] = [
        {'id': 'first', 'filename': 'first.pdf', 'sizeBytes': 10 * 1024 * 1024},
        {
          'id': 'second',
          'filename': 'second.pdf',
          'sizeBytes': 10 * 1024 * 1024,
        },
      ];
      final api = _ProjectApi()..projects.add(project);
      await _projects(tester, api, details: true, section: 'Materiały');
      picker.selection = [TestPickedFile('exact.pdf', size: 10 * 1024 * 1024)];
      await _tap(tester, 'Dodaj pliki');
      expect(
        tester
            .widget<DemoAttachments>(find.byType(DemoAttachments))
            .files
            .single
            .size,
        10 * 1024 * 1024,
      );
      picker.selection = [TestPickedFile('extra.txt', size: 1)];
      await _tap(tester, 'Dodaj pliki');
      expect(
        find.text('Limit: 10 MB na plik i 30 MB łącznie.'),
        findsOneWidget,
      );
      expect(
        tester.widget<DemoAttachments>(find.byType(DemoAttachments)).files,
        hasLength(1),
      );
      expect(api.uploaded, isEmpty);
    },
  );

  testWidgets('empty files are rejected before upload', (tester) async {
    final api = _ProjectApi()..projects.add(_project());
    picker.selection = [TestPickedFile('empty.txt', size: 0)];
    await _projects(tester, api, details: true, section: 'Materiały');
    await _tap(tester, 'Dodaj pliki');
    expect(find.text('Wybierz niepusty plik.'), findsOneWidget);
    expect(api.uploaded, isEmpty);
    expect(
      tester.widget<DemoAttachments>(find.byType(DemoAttachments)).files,
      isEmpty,
    );
  });

  testWidgets(
    'file deletion requires confirmation and actual server acknowledgement',
    (tester) async {
      final project = _project();
      project['files'] = [
        {'id': 'stored', 'filename': 'stored.bin', 'sizeBytes': 3},
      ];
      final api = _ProjectApi()
        ..projects.add(project)
        ..deleteConfirmed = false;
      await _projects(tester, api, details: true, section: 'Materiały');
      Future<void> remove() async {
        final chip = tester.widget<InputChip>(
          find.widgetWithText(InputChip, 'stored.bin (1 KB)'),
        );
        chip.onDeleted!();
        await tester.pumpAndSettle();
      }

      await remove();
      await _tap(tester, 'Anuluj');
      expect(api.writes, isEmpty);
      await remove();
      await _tap(tester, 'Usuń');
      expect(
        find.textContaining('Serwer nie potwierdził usunięcia'),
        findsOneWidget,
      );
      expect(find.text('stored.bin (1 KB)'), findsOneWidget);
      api.deleteConfirmed = true;
      await remove();
      await _tap(tester, 'Usuń');
      expect(find.text('stored.bin (1 KB)'), findsNothing);
    },
  );

  testWidgets(
    'download finishing after navigation does not open a save dialog',
    (tester) async {
      final project = _project();
      project['files'] = [
        {'id': 'stored', 'filename': 'stored.bin', 'sizeBytes': 3},
      ];
      final api = _ProjectApi()
        ..projects.add(project)
        ..downloadPending = Completer<Uint8List>();
      await _projects(tester, api, details: true, section: 'Materiały');
      final chip = find.text('stored.bin (1 KB)');
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      api.downloadPending!.complete(Uint8List(3));
      await tester.pumpAndSettle();
      expect(picker.saved, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
