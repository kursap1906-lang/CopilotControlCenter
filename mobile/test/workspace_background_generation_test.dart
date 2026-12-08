import 'dart:convert';

import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_project_brief_background.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:copilot_control_center/src/features/workspace/workspace_shell.dart';

class _LifecycleApi extends ApiClient {
  final requests = <String>[];
  String status = 'RUNNING';
  bool discoverActive = false;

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
    if (path.endsWith('/saved-analysis')) {
      return {
        'analysis': {
          'id': 'saved-analysis',
          'projectId': 'project-fixture',
          'status': status,
        },
      };
    }
    if (path == '/workspace/project-brief/active' && discoverActive) {
      return {
        'analysis': {
          'id': 'discovered-analysis',
          'projectId': 'project-discovered',
          'status': 'PAUSED',
        },
        'recovery': {
          'survey': {'shortDescription': 'Odzyskana ankieta'},
          'documentMode': 'basic',
          'generationStage': 'generate',
          'approvedSpecificationId': 'approved-spec',
          'sourceAnalysisId': 'source-analysis',
          'resumeAnalysisId': 'resume-analysis',
        },
      };
    }
    return {};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'background return resolves draft projects as well as published projects',
    () {
      final draft = (
        id: 'draft-project',
        name: 'Szkic projektu',
        projectType: 'APPLICATION_CREATION',
        description: 'Opis',
        repository: null,
        mainGithubAccountId: null,
        brief: '',
        repositoryContext: '',
        teamId: null,
        teamTemplateId: null,
        files: <WorkspaceFile>[],
        taskCount: 0,
        tasks: <WorkspaceTask>[],
      );
      final workspace = WorkspaceData(
        roles: const [],
        projects: const [],
        teams: const [],
        drafts: [draft],
      );

      final project = findBriefGenerationProject(workspace, 'draft-project');

      expect(project?.id, 'draft-project');
      expect(project?.name, 'Szkic projektu');
      expect(project?.documents, isEmpty);
      expect(findBriefGenerationProject(workspace, 'missing'), isNull);
    },
  );

  testWidgets(
    'background generation return is available on every workspace tab',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var page = 0;
      var returned = 0;
      var projectReturned = 0;
      var projectReturnEnabled = true;
      String? generationLabel = 'Dokumentacja projektu działa w tle.';
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return WorkspaceShell(
                page: page,
                title: workspaceNavigation[page].$1,
                body: const Text('Widok karty'),
                banner: 'Informacja',
                status: 'Połączono',
                onNavigate: (next) => setState(() => page = next),
                onLogout: () {},
                onNotifications: () {},
                backgroundGenerationLabel: generationLabel,
                onReturnToBackgroundProject: () => projectReturned += 1,
                backgroundProjectReturnEnabled: projectReturnEnabled,
                onReturnToBackgroundGeneration: () => returned += 1,
              );
            },
          ),
        ),
      );

      for (var tab = 0; tab < workspaceNavigation.length; tab += 1) {
        update(() => page = tab);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('workspace-background-generation-banner')),
          findsOneWidget,
        );
        expect(find.text('Wróć do projektu'), findsOneWidget);
        expect(find.text('Wróć do generowania'), findsOneWidget);
      }

      update(() => projectReturnEnabled = false);
      await tester.pump();
      final projectButton = find.widgetWithText(
        FilledButton,
        'Wróć do projektu',
      );
      expect(tester.widget<FilledButton>(projectButton).onPressed, isNull);
      await tester.tap(projectButton);
      expect(projectReturned, 0);

      update(() => projectReturnEnabled = true);
      await tester.pump();
      await tester.tap(find.text('Wróć do projektu'));
      expect(projectReturned, 1);
      await tester.tap(find.text('Wróć do generowania'));
      expect(returned, 1);
      update(() => generationLabel = 'Generowanie jest wstrzymane.');
      await tester.pump();
      expect(
        find.byKey(const ValueKey('workspace-background-generation-banner')),
        findsOneWidget,
      );
      update(() => generationLabel = null);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('workspace-background-generation-banner')),
        findsNothing,
      );
    },
  );

  test(
    'restores a persisted active job from the server after app reload',
    () async {
      const userId = 'user-1';
      FlutterSecureStorage.setMockInitialValues({
        'control_center.active_project_brief_generation.dXNlci0x': jsonEncode({
          'analysisId': 'saved-analysis',
          'projectId': 'project-fixture',
          'generationStage': 'generate',
          'status': 'RUNNING',
        }),
      });
      final api = _LifecycleApi();
      final controller = WorkspaceProjectBriefGenerationController(
        api: api,
        userId: userId,
      );
      final recovered = await controller.recover();
      expect(recovered, (
        analysisId: 'saved-analysis',
        projectId: 'project-fixture',
        generationStage: 'generate',
        status: 'RUNNING',
        teamId: null,
        teamName: null,
        documentMode: null,
        approvedSpecificationId: null,
        sourceAnalysisId: null,
        resumeAnalysisId: null,
        survey: null,
      ));
      expect(api.requests, contains('GET /workspace/analyses/saved-analysis'));

      await controller.update(recovered);
      expect(
        await WorkspaceProjectBriefGenerationController(
          api: api,
          userId: userId,
        ).recover(),
        recovered,
      );
      api.status = 'PAUSED';
      expect((await controller.recover())?.status, 'PAUSED');
      api.status = 'UNKNOWN';
      expect((await controller.recover())?.status, 'UNKNOWN');
      api.status = 'COMPLETED';
      expect((await controller.recover())?.status, 'COMPLETED');
      await controller.update(null);
      expect(await controller.recover(), isNull);
    },
  );

  test(
    'discovers and persists an active analysis ID when local storage is empty',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final api = _LifecycleApi()..discoverActive = true;
      final controller = WorkspaceProjectBriefGenerationController(
        api: api,
        userId: 'user-2',
      );

      final recovered = await controller.recover();

      expect(recovered?.analysisId, 'discovered-analysis');
      expect(recovered?.status, 'PAUSED');
      expect(recovered?.survey?['shortDescription'], 'Odzyskana ankieta');
      expect(recovered?.documentMode, 'basic');
      expect(recovered?.approvedSpecificationId, 'approved-spec');
      expect(recovered?.resumeAnalysisId, 'resume-analysis');
      expect(api.requests, contains('GET /workspace/project-brief/active'));
      final stored = await const FlutterSecureStorage().read(
        key: 'control_center.active_project_brief_generation.dXNlci0y',
      );
      expect(jsonDecode(stored!)['analysisId'], 'discovered-analysis');
      expect(jsonDecode(stored)['projectId'], 'project-discovered');
      expect(
        jsonDecode(stored)['survey']['shortDescription'],
        'Odzyskana ankieta',
      );
      expect(jsonDecode(stored)['resumeAnalysisId'], 'resume-analysis');
    },
  );
}
