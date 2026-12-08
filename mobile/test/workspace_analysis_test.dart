import 'dart:async';
import 'dart:typed_data';

import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/workspace/demo_attachments.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_analysis.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _job({
  String status = 'QUEUED',
  String requestKey = 'fixture-request',
}) {
  final pending = {'QUEUED', 'RUNNING', 'UNKNOWN'}.contains(status);
  return {
    'id': 'analysis',
    'teamId': 'team',
    'kind': 'TEAM_TASKS',
    'requestKey': requestKey,
    'status': status,
    'model': 'fixture-model',
    'estimatedCostMicros': pending ? null : 1583,
    'reservationHeldMicros': pending ? 1000000 : 0,
    'errorMessage': status == 'UNKNOWN' || status == 'FAILED'
        ? 'Provider response unconfirmed'
        : null,
    'result': status == 'COMPLETED'
        ? {
            'summary': 'Persisted plan',
            'taskIds': ['task'],
            'addedTaskCount': 1,
          }
        : null,
  };
}

class _AnalysisApi extends ApiClient {
  bool enabled = true;
  bool loseFirstResponse = false;
  bool unconfirmed = false;
  bool completeOnPoll = true;
  Map<String, dynamic>? job;
  Map<String, dynamic>? child;
  final history = <Map<String, dynamic>>[];
  final submissions = <Map<String, dynamic>>[];
  bool loseFirstRetryResponse = false;
  Completer<void>? assistantResponseGate;
  final retryKeys = <String>[];
  final keys = <String>[];
  int reads = 0;
  int roadmapReads = 0;
  final roadmap = <Map<String, dynamic>>[];
  final approvals = <Map<String, dynamic>>[];
  final assistantQuestions = <String>[];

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
    if (path == '/workspace/assistant/chat' && method == 'POST') {
      assistantQuestions.add((data! as Map)['message'] as String);
      await assistantResponseGate?.future;
      return {
        'answer': 'To wymaga płatnej zmiany Road Mapy.',
        'relatedToApp': true,
        'actionRequired': true,
        'actionKind': 'roadmap',
      };
    }
    if (path == '/workspace/teams/team/roadmap' && method == 'GET') {
      roadmapReads++;
      return {
        'version': '2026-10-28T08:00:00.000Z',
        'roadmap': roadmap,
        'tasks': <Object>[],
        'executions': <Object>[],
      };
    }
    if (path == '/workspace/analyses/analysis/tasks') {
      retryKeys.add((data! as Map)['requestKey'] as String);
      if (loseFirstRetryResponse && retryKeys.length == 1) {
        throw const ApiException(
          'NETWORK_ERROR',
          'Synthetic lost retry response',
        );
      }
      child = {
        ...child!,
        'status': 'QUEUED',
        'estimatedCostMicros': null,
        'reservationHeldMicros': 1000000,
        'errorMessage': null,
        'result': null,
      };
      return {'analysis': child};
    }
    if (path == '/workspace/analyses/analysis/approve') {
      approvals.add(Map<String, dynamic>.from(data! as Map));
      (job!['result'] as Map)['appliedAt'] = '2026-10-27T12:00:00.000Z';
      return {'analysis': job};
    }
    expect(path, '/workspace/teams/team/analyses');
    if (method == 'POST') {
      submissions.add(Map<String, dynamic>.from(data! as Map));
      final key = (data as Map<String, dynamic>)['requestKey'] as String;
      keys.add(key);
      if (job != null && job!['requestKey'] != key && !loseFirstResponse) {
        history.insert(0, job!);
        job = null;
      }
      job ??= _job(requestKey: key);
      if (loseFirstResponse && keys.length == 1) {
        throw const ApiException('NETWORK_ERROR', 'Synthetic lost response');
      }
      return {'analysis': job};
    }
    reads++;
    if (job != null && (completeOnPoll || unconfirmed)) {
      job = _job(
        requestKey: job!['requestKey'] as String,
        status: unconfirmed ? 'UNKNOWN' : 'COMPLETED',
      );
    }
    return {
      'enabled': enabled,
      'model': 'fixture-model',
      'maximumCostMicros': 1000000,
      'chatMaximumCostMicros': 1000000,
      'limitScope': 'ACTION',
      'analyses': [if (child != null) child, if (job != null) job, ...history],
    };
  }
}

class _ProjectCreationApi extends ApiClient {
  WorkspaceProjectDraft? createdDraft;
  Map<String, dynamic>? savedSurveyDraft;
  Map<String, dynamic>? savedAssistantConversation;
  String? suggestedPrompt;
  Map<String, dynamic>? selectedSurvey;
  final suggestedSurveys = <Map<String, dynamic>>[];
  Map<String, dynamic>? suggestedTeamContext;

  @override
  Future<void> saveWorkspaceAssistantConversation(
    String userId,
    Map<String, dynamic> conversation,
  ) async {
    expect(userId, 'test-user');
    savedAssistantConversation = Map<String, dynamic>.from(conversation);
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
    if (path == '/github/accounts/github/repositories?page=1') {
      return {
        'repositories': [
          {'id': 'repo', 'fullName': 'owner/shared', 'canPush': true},
        ],
        'nextPage': null,
      };
    }
    if (path == '/workspace/projects/project/brief-survey' && method == 'GET') {
      return {'draft': savedSurveyDraft};
    }
    if (path == '/workspace/projects/project/brief-survey') {
      savedSurveyDraft = Map<String, dynamic>.from(data! as Map);
      return {'ok': true};
    }
    if (path == '/workspace/projects/project' && method == 'PATCH') {
      expect((data! as Map)['brief'], contains('MVP'));
      return {'ok': true};
    }
    return {};
  }

  @override
  Future<Map<String, dynamic>> createWorkspaceProjectDraft({
    required String name,
    required String description,
    required String brief,
    required String githubAccountId,
    required String repository,
  }) async {
    expect(githubAccountId, 'github');
    expect(repository, 'owner/shared');
    expect(name, 'Szkic projektu AI');
    return {
      'project': {'id': 'project'},
      'teamId': null,
    };
  }

  @override
  Future<Map<String, dynamic>> suggestProjectBriefSurvey({
    required String projectId,
    required String requestKey,
    required String prompt,
    required Map<String, dynamic> survey,
    bool generateModules = false,
    bool generateQuestions = false,
    Map<String, dynamic>? teamContext,
    bool generateReferenceImages = false,
    Future<bool> Function(Map<String, dynamic>)? onTokenQuote,
  }) async {
    expect(projectId, 'project');
    expect(requestKey, matches(RegExp(r'^[0-9a-f-]{36}$')));
    suggestedPrompt = prompt;
    suggestedTeamContext = teamContext;
    expect(teamContext, isNotNull);
    suggestedSurveys.add(Map<String, dynamic>.from(survey));
    selectedSurvey = {
      'projectType': 'computer_game',
      'applicationType': null,
      'specialistDetails': {'genre': 'Strategia ekonomiczna'},
      'referenceImageIds': <String>[],
      'customProjectType': '',
      'platforms': ['web'],
      'customPlatforms': '',
      'audience': 'Gracze zainteresowani strategiami przeglądarkowymi.',
      'objective': 'Stworzenie oryginalnej gry strategicznej w przeglądarce.',
      'shortDescription': 'Oryginalna gra o rozwoju osad na archipelagu.',
      'keyFeatures': ['Rozwój osady', 'Handel między graczami'],
      'designDirection': 'Autorski, czytelny atlas wysp.',
      'languages': ['polish'],
      'customLanguage': '',
      'monetization': 'free',
      'customMonetization': '',
      'integrations': '',
      'security': '',
      'accessibility': '',
      'performance': '',
      'technologyPreferences': 'Rekomendowany stos do akceptacji.',
      'successMetrics': '',
      'constraints': '',
      'targetDate': '',
      'budget': '',
    };
    return {
      'project': {
        'name': 'Strategia Archipelagu',
        'description': 'Oryginalna gra strategiczna w przeglądarce.',
        'brief': 'Gra o rozwoju osad na archipelagu, zarządzaniu gospodarką i współpracy. MVP obejmuje samouczek, zasoby oraz handel. Parametry i reguły wymagają potwierdzenia.',
      },
      'survey': selectedSurvey,
      'assumptions': ['Szczegóły świata wymagają potwierdzenia.'],
      'openQuestions': ['Czy gra ma działać w czasie rzeczywistym?'],
      'teamRecommendation': {
        'existingTeamId': null,
        'proposedTeamName': 'Zespół Strategii',
        'proposedTeamDescription':
            'Zespół do opracowania oryginalnej gry strategicznej.',
        'botIds': <String>[],
        'rationale':
            'Nowy zespół pozwoli dobrać specjalistów do zakresu projektu.',
      },
      'scheduleAssessment': prompt.contains('[SCHEDULE_ASSESSMENT]')
          ? {
              'feasible': true,
              'complexity': 'medium',
              'rationale': 'Zakres można zrealizować etapami przy regularnej weryfikacji.',
              'suggestedDate': null,
            }
          : null,
      if (generateReferenceImages && prompt.contains('[SCHEDULE_ASSESSMENT]'))
        'referenceImages': [
          for (var index = 1; index <= 3; index++)
            {
              'id': 'reference-$index',
              'filename': 'project-reference-$index.png',
            },
        ],
      'chargedTokens': 12,
    };
  }

  @override
  Future<void> saveProjectBriefDraft(
    String projectId,
    Map<String, dynamic> draft,
  ) async {
    expect(projectId, 'project');
    savedSurveyDraft = draft;
  }
}

class _ScopedAnalysisApi extends _AnalysisApi {
  _ScopedAnalysisApi({this.scope = 'login'});
  final String? scope;
  final uploads = <String>[];
  bool replyOnly = false;

  @override
  Future<Map<String, dynamic>> uploadWorkspaceFile({
    required String collection,
    required String ownerId,
    required String filename,
    required Uint8List bytes,
  }) async {
    expect(collection, 'projects');
    expect(ownerId, 'project');
    expect(bytes, isNotEmpty);
    uploads.add(filename);
    return {
      'file': {
        'id': 'uploaded-file',
        'filename': filename,
        'sizeBytes': bytes.length,
      },
    };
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
    const root = '/workspace/teams/team/analyses';
    if (path == '/workspace/assistant/chat' && method == 'POST') {
      final body = Map<String, dynamic>.from(data! as Map);
      expect(body['teamId'], 'team');
      assistantQuestions.add(body['message'] as String);
      return {
        'answer': replyOnly
            ? 'Możesz bezpłatnie zapytać mnie o aplikację.'
            : 'To wymaga płatnej zmiany Road Mapy.',
        'relatedToApp': true,
        'actionRequired': !replyOnly,
        'actionKind': replyOnly ? 'none' : 'roadmap',
      };
    }
    if (path.endsWith('/roadmap')) {
      return super.request(path, method: method, data: data);
    }
    expect(
      path,
      method == 'GET' && scope != null ? '$root?milestoneId=$scope' : root,
    );
    if (method == 'POST') {
      final body = Map<String, dynamic>.from(data! as Map);
      submissions.add(body);
      keys.add(body['requestKey'] as String);
      if (job != null && job!['requestKey'] != keys.last) {
        history.insert(0, job!);
        job = null;
      }
      job ??= {
        ..._job(status: 'COMPLETED', requestKey: keys.last),
        'id': 'analysis-${keys.last}',
        'phase': scope == null ? 'combined' : 'tasks',
        'scopeMilestoneId': scope,
        'instructions': body['instructions'],
        'attachmentNames': uploads,
        'result': {
          'summary': 'Zapisano szczegółowe zmiany bez duplikatów.',
          'addedTaskCount': 0,
          'taskIds': <String>[],
          'updatedTaskIds': ['existing-task'],
          'appliedAt': '2026-10-28T12:00:00.000Z',
          if (replyOnly) 'chatReply': true,
        },
      };
      if (replyOnly) {
        (job!['result'] as Map).remove('appliedAt');
        (job!['result'] as Map).remove('updatedTaskIds');
      }
      if (loseFirstResponse && keys.length == 1) {
        throw const ApiException('NETWORK_ERROR', 'Synthetic lost response');
      }
      return {'analysis': job};
    }
    return {
      'enabled': true,
      'model': 'fixture-model',
      'maximumCostMicros': 1000000,
      'chatMaximumCostMicros': 1000000,
      'limitScope': 'ACTION',
      'analyses': [if (job != null) job, ...history],
    };
  }
}

Future<void> _open(
  WidgetTester tester,
  _AnalysisApi api, {
  required VoidCallback onChanged,
  String? scopeMilestoneId,
  bool assignmentOnly = false,
  bool settle = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showWorkspaceAnalysis(
              context,
              api: api,
              teamId: 'team',
              projectId: 'project',
              scopeMilestoneId: scopeMilestoneId,
              scopeTitle: scopeMilestoneId == null ? null : 'Logowanie',
              assignmentOnly: assignmentOnly,
              onChanged: onChanged,
            ),
            child: const Text('Open analysis'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open analysis'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
}

Future<void> _openAssistant(
  WidgetTester tester,
  _AnalysisApi api, {
  VoidCallback? onChanged,
  bool selectTeam = true,
  WorkspaceAssistantConversation? conversation,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: WorkspaceShell(
        page: 0,
        title: 'Pulpit',
        body: const Text('Workspace content'),
        banner: 'Workspace',
        status: 'API',
        onNavigate: (_) {},
        onLogout: () {},
        onNotifications: () {},
        assistant: WorkspacePlanningAssistant(
          api: api,
          teams: const [
            (
              id: 'team',
              name: 'Frontend',
              description: '',
              projectId: 'project',
              isWorking: false,
              leaderProvider: 'OPENAI',
              templateBotIds: <String>[],
              updatedAt: '2026-10-28T12:00:00.000Z',
              members: <WorkspaceMember>[],
              tasks: <WorkspaceTask>[],
            ),
          ],
          activeTeamId: selectTeam ? 'team' : null,
          onChanged: onChanged ?? () {},
          conversation: conversation,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test(
    'assistant topics retain independent team, messages, and project flow',
    () {
      final conversation = WorkspaceAssistantConversation()
        ..messages.add((question: 'General', answer: 'General answer.'));
      final firstTopicId = conversation.activeTopic.id;
      conversation.setActiveTopicTeam('team-a');
      conversation.updateProjectFlow(
        projectMode: true,
        awaitingRepository: true,
        awaitingDocumentSetup: false,
        projectPrompt: 'Original project prompt',
        projectDraftId: 'draft-a',
        repositorySelection: (
          accountId: 'account-a',
          repository: 'owner/repo-a',
        ),
        selectedDocumentScope: null,
        targetDate: null,
      );

      final secondTopicId = conversation.createTopic();
      expect(secondTopicId, isNotNull);
      expect(conversation.activeTopic.teamId, isNull);
      expect(conversation.projectMode, isFalse);
      conversation.messages.add((question: 'Second', answer: 'Second answer.'));
      conversation.setActiveTopicTeam('team-b');

      final restored = WorkspaceAssistantConversation()
        ..restoreChat(conversation.toJson());
      expect(restored.activeTopic.id, secondTopicId);
      expect(restored.activeTopic.teamId, 'team-b');
      expect(restored.messages.single.question, 'Second');
      expect(restored.projectMode, isFalse);

      expect(restored.selectTopic(firstTopicId), isTrue);
      expect(restored.activeTopic.teamId, 'team-a');
      expect(restored.messages.single.question, 'General');
      expect(restored.projectMode, isTrue);
      expect(restored.projectPrompt, 'Original project prompt');
      expect(restored.repositorySelection?.repository, 'owner/repo-a');
    },
  );

  test('assistant topic deletion keeps at least one topic', () {
    final conversation = WorkspaceAssistantConversation();
    final onlyTopicId = conversation.activeTopic.id;

    expect(conversation.deleteTopic(onlyTopicId), isTrue);
    expect(conversation.topics, hasLength(1));
    expect(conversation.activeTopic.messages, isEmpty);
  });

  test('document topics retain complete histories across serialization', () {
    final conversation = WorkspaceAssistantConversation();
    final ids = <String>[];
    for (var project = 0; project < 25; project++) {
      final id = conversation.selectDocumentTopic(
        projectId: 'project-$project',
        documentKey: 'gdd',
        title: 'Projekt $project · GDD',
      );
      expect(id, isNotNull);
      ids.add(id!);
      for (var message = 0; message < 110; message++) {
        conversation.addMessageToTopic(id, (
          question: 'Pytanie $project/$message',
          answer: 'Odpowiedź $project/$message',
        ));
      }
    }

    final restored = WorkspaceAssistantConversation()
      ..restoreChat(conversation.toJson());
    expect(restored.topics, hasLength(26));
    for (var project = 0; project < ids.length; project++) {
      final messages = restored.messagesForTopic(ids[project]);
      expect(messages, hasLength(110));
      expect(messages.first.question, 'Pytanie $project/0');
      expect(messages.last.answer, 'Odpowiedź $project/109');
    }
  });

  test(
    'document topics are distinct per project and persist their binding',
    () {
      final conversation = WorkspaceAssistantConversation();
      final first = conversation.selectDocumentTopic(
        projectId: 'project-a',
        documentKey: 'specification',
        title: 'Projekt A · Specyfikacja',
      );
      conversation.messages.add((question: 'Popraw', answer: 'W kolejce'));
      final second = conversation.selectDocumentTopic(
        projectId: 'project-a',
        documentKey: 'gdd',
        title: 'Projekt A · GDD',
      );
      final third = conversation.selectDocumentTopic(
        projectId: 'project-b',
        documentKey: 'specification',
        title: 'Projekt B · Specyfikacja',
      );
      expect({first, second, third}, hasLength(3));
      final restored = WorkspaceAssistantConversation()
        ..restoreChat(conversation.toJson());
      expect(
        restored.selectDocumentTopic(
          projectId: 'project-a',
          documentKey: 'specification',
          title: 'Nowa nazwa',
        ),
        first,
      );
      restored.setActiveTopicTitle('Inna nazwa');
      restored.setActiveTopicTeam('team');
      expect(restored.activeTopic.title, 'Projekt A · Specyfikacja');
      expect(restored.activeTopic.teamId, isNull);
      expect(restored.messages.single.answer, 'W kolejce');
    },
  );

  testWidgets('document topic is read only in the workspace assistant', (
    tester,
  ) async {
    final conversation = WorkspaceAssistantConversation();
    conversation.selectDocumentTopic(
      projectId: 'project',
      documentKey: 'specification',
      title: 'Projekt · Specyfikacja',
    );
    conversation.messages.add((
      question: 'Pytanie PDF',
      answer: 'Odpowiedź PDF',
    ));
    await _openAssistant(
      tester,
      _AnalysisApi(),
      selectTeam: false,
      conversation: conversation,
    );
    await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
    await tester.pumpAndSettle();
    expect(find.text('Pytanie PDF'), findsOneWidget);
    expect(find.text('Odpowiedź PDF'), findsOneWidget);
    expect(
      find.text(
        'Aby wysłać wiadomość, otwórz powiązany dokument w generatorze.',
      ),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('assistant chat offers topics and remembers selected team', (
    tester,
  ) async {
    final conversation = WorkspaceAssistantConversation();
    await _openAssistant(
      tester,
      _AnalysisApi(),
      selectTeam: false,
      conversation: conversation,
    );
    await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
    await tester.pumpAndSettle();

    expect(find.text('Tematy'), findsOneWidget);
    expect(find.text('Ogólny'), findsOneWidget);
    expect(find.text('Zespół rozmowy'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('assistant-topic-create')));
    await tester.pumpAndSettle();

    final topic = conversation.activeTopic;
    expect(topic.title, 'Temat 2');
    await tester.tap(find.byKey(ValueKey('assistant-topic-team-${topic.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Frontend').last);
    await tester.pumpAndSettle();
    expect(topic.teamId, 'team');
    expect(find.byKey(ValueKey('assistant-topic-${topic.id}')), findsOneWidget);

    await tester.tap(find.byTooltip('Opcje tematu').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usuń temat'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Usuń temat'));
    await tester.pumpAndSettle();
    expect(conversation.topics, hasLength(1));
    expect(conversation.activeTopic.id, isNot(topic.id));
  });

  test('assistant transcript and recommendation survive draft restoration', () {
    final draft = (
      id: 'project',
      name: 'Strategia Archipelagu',
      projectType: 'APPLICATION_CREATION',
      description: 'Oryginalna gra strategiczna.',
      repository: 'owner/shared',
      mainGithubAccountId: 'github',
      brief: 'Opis projektu dla botów.',
      repositoryContext: '',
      teamId: null,
      teamTemplateId: null,
      files: const <WorkspaceFile>[],
      taskCount: 0,
      tasks: const <WorkspaceTask>[],
    );
    final original = WorkspaceAssistantConversation()
      ..messages.add((question: 'Prompt', answer: 'Szkic gotowy.'))
      ..updateProject(
        draft: draft,
        survey: {'objective': 'Rozwój osady'},
        originalPrompt: 'Oryginalna gra strategiczna.',
        documentScope: 'extended',
        targetDate: '2027-06-30',
        teamRecommendation: {
          'existingTeamId': null,
          'proposedTeamName': 'Zespół Strategii',
          'proposedTeamDescription':
              'Zespół botów do projektowania gry strategicznej.',
          'botIds': ['bot-1'],
          'rationale': 'Nowy zespół pasuje do zakresu projektu.',
        },
      );
    final restored = WorkspaceAssistantConversation()
      ..restore(
        draft: draft,
        savedDraft: {
          'mode': 'extended',
          'survey': {'objective': 'Rozwój osady'},
          'assistantConversation': original.toJson(),
        },
      );

    expect(restored.messages, original.messages);
    expect(restored.originalPrompt, original.originalPrompt);
    expect(restored.documentScope, original.documentScope);
    expect(restored.targetDate, original.targetDate);
    expect(restored.teamRecommendation, original.teamRecommendation);
    expect(restored.projectDraft?.id, draft.id);
  });

  test('project prompt and GitHub selection survive assistant conversation restore', () {
    final original = WorkspaceAssistantConversation()
      ..beginProjectCreation()
      ..messages.add((
        question: 'Oryginalny prompt projektu',
        answer: 'Wybierz główne konto GitHub i wspólne repozytorium.',
      ))
      ..updateProjectFlow(
        projectMode: true,
        awaitingRepository: true,
        awaitingDocumentSetup: false,
        projectPrompt: 'Oryginalny prompt projektu',
        projectDraftId: 'draft',
        repositorySelection: (accountId: 'github', repository: 'owner/shared'),
        selectedDocumentScope: null,
        targetDate: null,
      );
    final restored = WorkspaceAssistantConversation()
      ..restoreChat(original.toJson());

    expect(restored.messages, original.messages);
    expect(restored.projectMode, isTrue);
    expect(restored.awaitingRepository, isTrue);
    expect(restored.projectPrompt, 'Oryginalny prompt projektu');
    expect(restored.projectDraftId, 'draft');
    expect(restored.repositorySelection?.accountId, 'github');
    expect(restored.repositorySelection?.repository, 'owner/shared');
  });

  test(
    'restoring an active assistant takeover returns control to the user',
    () {
      final active = WorkspaceAssistantConversation()
        ..updateBotActivity('Analizuję projekt.', driving: true);
      final restored = WorkspaceAssistantConversation()
        ..restoreChat(active.toJson());

      expect(restored.botDriving, isFalse);
      expect(restored.botActivity, contains('przerwane po ponownym otwarciu'));

      active.interruptBotControl();
      expect(active.botDriving, isFalse);
      expect(active.botActivity, contains('Sterowanie przerwane'));
      expect(active.messages.last.question, 'Przerwij sterowanie');
    },
  );

  testWidgets(
    'bot takeover locks the interface but leaves interrupt available',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var page = 0;
      var interrupted = false;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => WorkspaceShell(
              page: page,
              title: workspaceNavigation[page].$1,
              body: const Text('Widok projektu'),
              banner: 'Workspace',
              status: 'Połączono',
              onNavigate: (next) => setState(() => page = next),
              onLogout: () {},
              onNotifications: () {},
              assistantDriving: !interrupted,
              assistantActivity: interrupted
                  ? 'Sterowanie przerwane.'
                  : 'Analizuję projekt.',
              onInterruptAssistant: () => setState(() => interrupted = true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Analizuję projekt.'), findsOneWidget);
      expect(find.text('Przerwij sterowanie'), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Projekty'))
            .onTap,
        isNull,
      );

      await tester.tap(find.text('Przerwij sterowanie'));
      await tester.pumpAndSettle();
      expect(interrupted, isTrue);
      expect(find.text('Sterowanie przerwane.'), findsOneWidget);
      await tester.tap(find.text('Projekty'));
      await tester.pumpAndSettle();
      expect(page, 3);
    },
  );

  testWidgets(
    'global assistant creates a coherent project draft after GitHub selection',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _ProjectCreationApi();
      final conversation = WorkspaceAssistantConversation()
        ..persistenceUserId = 'test-user';
      WorkspaceProjectDraft? openedDraft;
      await tester.pumpWidget(
        MaterialApp(
          home: WorkspaceShell(
            page: 0,
            title: 'Pulpit',
            body: const Text('Workspace content'),
            banner: 'Workspace',
            status: 'API',
            onNavigate: (_) {},
            onLogout: () {},
            onNotifications: () {},
            assistant: WorkspacePlanningAssistant(
              api: api,
              teams: const [],
              accounts: const [
                (id: 'github', login: 'owner', active: true, scopes: ['repo']),
              ],
              onChanged: () {},
              conversation: conversation,
              onProjectCreated: (draft) async {
                openedDraft = draft;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('start-project-from-assistant')),
      );
      await tester.tap(
        find.byKey(const ValueKey('start-project-from-assistant')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Opisz projekt jednym promptem. Następnie wybierzesz konto GitHub i repozytorium z listy.',
        ),
        findsOneWidget,
      );
      await tester.enterText(
        find.byType(TextField),
        'Stwórz oryginalną grę strategiczną o rozwoju osad na archipelagu.',
      );
      await tester.tap(find.byTooltip('Wyślij pytanie'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Główne konto GitHub projektu'));
      expect(find.text('Główne konto GitHub projektu'), findsOneWidget);
      expect(
        tester
            .getTopLeft(
              find.byKey(const ValueKey('assistant-repository-selection')),
            )
            .dy,
        greaterThan(
          tester
              .getTopLeft(
                find.text(
                  'Wybierz główne konto GitHub i wspólne repozytorium. Po wysłaniu wyboru przygotuję nazwę, opisy i odpowiedzi ankiety jako jedną spójną propozycję.',
                ),
              )
              .dy,
        ),
      );

      final accountField = find.byWidgetPredicate(
        (widget) =>
            widget is DropdownButtonFormField<String> &&
            widget.decoration.labelText == 'Główne konto GitHub projektu',
      );
      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.ensureVisible(accountField);
      expect(
        tester.widget<DropdownButtonFormField<String>>(accountField).onChanged,
        isNotNull,
      );
      await tester.tap(accountField);
      await tester.pumpAndSettle();
      await tester.tap(find.text('@owner').last);
      await tester.pumpAndSettle();
      final repositoryField = find.byWidgetPredicate(
        (widget) =>
            widget is DropdownButtonFormField<String> &&
            widget.decoration.labelText == 'Wspólne repozytorium',
      );
      await tester.tap(repositoryField);
      await tester.pumpAndSettle();
      await tester.tap(find.text('owner/shared').last);
      await tester.pumpAndSettle();
      expect(
        (api.savedAssistantConversation?['repositorySelection']
            as Map)['repository'],
        'owner/shared',
      );
      final restoredConversation = WorkspaceAssistantConversation()
        ..restoreChat(api.savedAssistantConversation!);
      expect(
        restoredConversation.messages.first.question,
        'Stwórz oryginalną grę strategiczną o rozwoju osad na archipelagu.',
      );
      expect(
        restoredConversation.repositorySelection?.repository,
        'owner/shared',
      );
      await tester.tap(find.text('Wyślij wybór i utwórz projekt'));
      await tester.pumpAndSettle();

      expect(
        api.suggestedPrompt,
        'Stwórz oryginalną grę strategiczną o rozwoju osad na archipelagu.',
      );
      expect(api.savedSurveyDraft?['survey'], api.selectedSurvey);
      expect(api.savedSurveyDraft?['mode'], 'basic');
      expect(api.suggestedTeamContext?['teams'], isA<List>());
      expect(api.suggestedTeamContext?['bots'], isA<List>());
      expect(openedDraft, isNull);
      await tester.ensureVisible(
        find.byKey(const ValueKey('assistant-scope-basic')),
      );
      await tester.tap(find.byKey(const ValueKey('assistant-scope-basic')));
      await tester.ensureVisible(
        find.byKey(const ValueKey('assistant-target-date')),
      );
      await tester.tap(find.byKey(const ValueKey('assistant-target-date')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('assistant-continue-project')),
      );
      await tester.pumpAndSettle();
      expect(api.suggestedPrompt, contains('[SCHEDULE_ASSESSMENT]'));
      expect(api.suggestedPrompt, contains('Docelowa data:'));
      expect(openedDraft?.name, 'Strategia Archipelagu');
      expect(openedDraft?.repository, 'owner/shared');
      expect(openedDraft?.mainGithubAccountId, 'github');
      expect(api.savedSurveyDraft?['mode'], 'basic');
      expect(
        (api.savedSurveyDraft?['survey'] as Map)['targetDate'],
        isNotEmpty,
      );
      expect((api.savedSurveyDraft?['survey'] as Map)['referenceImageIds'], [
        'reference-1',
        'reference-2',
        'reference-3',
      ]);
      expect(api.savedSurveyDraft?['referenceImages'], hasLength(3));
      expect(
        conversation.messages.any(
          (message) => message.answer.contains('jest gotowy do przejrzenia'),
        ),
        isTrue,
      );
      expect(
        (api.savedSurveyDraft?['assistantConversation'] as Map)['messages'],
        isNotEmpty,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('toggle-project-chat-edits')),
      );
      await tester.tap(find.byKey(const ValueKey('toggle-project-chat-edits')));
      await tester.enterText(
        find.byType(TextField),
        'Dodaj sojusze i współpracę między graczami.',
      );
      await tester.tap(find.byTooltip('Wyślij pytanie'));
      await tester.pumpAndSettle();
      expect(api.suggestedSurveys, hasLength(3));
      expect(api.suggestedSurveys.last['targetDate'], isNotEmpty);
      expect(
        find.textContaining('Zapisałem poprawki w szkicu'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('assistant transcript is shared between workspace overlays', (
    tester,
  ) async {
    final api = _AnalysisApi();
    final conversation = WorkspaceAssistantConversation();

    Future<void> showAssistant() async {
      await tester.pumpWidget(
        MaterialApp(
          home: WorkspaceShell(
            page: 0,
            title: 'Pulpit',
            body: const Text('Workspace content'),
            banner: 'Workspace',
            status: 'API',
            onNavigate: (_) {},
            onLogout: () {},
            onNotifications: () {},
            assistant: WorkspacePlanningAssistant(
              api: api,
              teams: const [],
              conversation: conversation,
              onChanged: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await showAssistant();
    await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Jak zacząć projekt?');
    await tester.tap(find.byTooltip('Wyślij pytanie'));
    await tester.pumpAndSettle();
    expect(conversation.messages.single.question, 'Jak zacząć projekt?');

    await showAssistant();
    final openChat = find.byTooltip('Otwórz chat z asystentem');
    if (openChat.evaluate().isNotEmpty) await tester.tap(openChat);
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText && widget.data == 'Jak zacząć projekt?',
      ),
      findsOneWidget,
    );
    expect(
      conversation.messages.single.answer,
      startsWith('To wymaga płatnej zmiany Road Mapy.'),
    );
  });

  testWidgets('assistant continues processing while its panel is minimized', (
    tester,
  ) async {
    final api = _AnalysisApi()..assistantResponseGate = Completer<void>();
    final conversation = WorkspaceAssistantConversation();
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceShell(
          page: 0,
          title: 'Pulpit',
          body: const Text('Workspace content'),
          banner: 'Workspace',
          status: 'API',
          onNavigate: (_) {},
          onLogout: () {},
          onNotifications: () {},
          assistant: WorkspacePlanningAssistant(
            api: api,
            teams: const [],
            conversation: conversation,
            onChanged: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Jak zacząć projekt?');
    await tester.tap(find.byTooltip('Wyślij pytanie'));
    await tester.pump();
    expect(api.assistantQuestions, ['Jak zacząć projekt?']);

    await tester.tap(find.byTooltip('Zminimalizuj chat'));
    await tester.pump();
    api.assistantResponseGate!.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
    await tester.pumpAndSettle();

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText &&
            widget.data?.startsWith('To wymaga płatnej zmiany Road Mapy.') ==
                true,
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Road Map studio shows real activity beside a read-only graph and refreshes saved stages',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _AnalysisApi()
        ..completeOnPoll = false
        ..job = {
          ..._job(status: 'RUNNING'),
          'reservationHeldMicros': 2345000,
          'result': {
            'analysisEvents': [
              {'phase': 'source_loaded', 'at': '2026-11-13T10:00:00Z'},
            ],
          },
        };
      await _open(tester, api, onChanged: () {}, settle: false);
      expect(find.text('Materiały zostały wczytane'), findsOneWidget);
      final activity = find.byKey(const ValueKey('analysis-activity-panel'));
      final preview = find.byKey(const ValueKey('analysis-roadmap-preview'));
      expect(
        tester.getTopLeft(activity).dx,
        lessThan(tester.getTopLeft(preview).dx),
      );
      expect(find.text('Dodaj etap'), findsNothing);
      expect(find.text('Wyczyść Road Map'), findsNothing);
      api.roadmap.add({
        'id': 'login',
        'title': 'Ekran logowania',
        'description': 'Logowanie i walidacja',
        'dueDate': null,
        'fields': <String, dynamic>{},
        'dependsOn': <String>[],
        'position': null,
        'status': 'PLANNED',
      });
      api.job = {
        ..._job(status: 'COMPLETED'),
        'estimatedCostMicros': 1234567,
        'result': {
          'summary': 'Zapisano etapy',
          'taskIds': <String>[],
          'addedTaskCount': 0,
          'appliedAt': '2026-11-13T10:01:00Z',
          'analysisEvents': [
            {'phase': 'completed', 'at': '2026-11-13T10:01:00Z'},
          ],
        },
      };
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Wynik został zapisany'), findsOneWidget);
      expect(find.textContaining('Ekran logowania'), findsWidgets);
      expect(api.roadmapReads, greaterThan(1));
      expect(api.submissions, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Pokaż Road Map'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'mobile Road Map studio loads its read-only graph only after expanding the preview',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _AnalysisApi();
      await _open(tester, api, onChanged: () {});
      final preview = find.byKey(const ValueKey('analysis-roadmap-preview'));
      expect(preview, findsNothing);
      expect(api.roadmapReads, 0);
      final toggle = find.text('Podgląd Road Map');
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(preview, findsOneWidget);
      expect(api.roadmapReads, 1);
      expect(find.text('Wyczyść Road Map'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Zamknij'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'failed analysis shows provider error instead of rejecting valid wallet data',
    (tester) async {
      final api = _AnalysisApi()
        ..completeOnPoll = false
        ..job = {
          ..._job(status: 'FAILED'),
          'estimatedCostMicros': 0,
          'errorMessage': 'OpenRouter odrzuciło żądanie (HTTP 413).',
        };
      await _open(tester, api, onChanged: () {});
      expect(
        find.text('OpenRouter odrzuciło żądanie (HTTP 413).'),
        findsOneWidget,
      );
      expect(find.textContaining('nieprawidłowe dane obszaru'), findsNothing);
      expect(api.submissions, isEmpty);
    },
  );

  testWidgets(
    'previous failed attempts are collapsed without hiding the latest failure or blocking chat',
    (tester) async {
      final api = _ScopedAnalysisApi(scope: null)
        ..job = {
          ..._job(status: 'FAILED'),
          'id': 'latest-failure',
          'instructions': 'Latest request',
          'errorMessage': 'Current failure remains visible',
        }
        ..history.add({
          ..._job(status: 'FAILED'),
          'id': 'old-failure',
          'instructions': 'Old request',
          'errorMessage': 'Historical failure details',
        });
      await _openAssistant(tester, api);
      await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
      await tester.pumpAndSettle();
      expect(find.text('Nieudane próby w historii (1)'), findsOneWidget);
      expect(
        find.textContaining('Current failure remains visible'),
        findsOneWidget,
      );
      expect(find.text('Historical failure details'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextField, 'Wiadomość do asystenta'),
        'Nowa wiadomość',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wyślij pytanie'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Przygotuj płatną zmianę Road Mapy / zadań'));
      await tester.pumpAndSettle();
      expect(api.submissions, hasLength(1));
      expect(find.text('Nieudane próby w historii (2)'), findsOneWidget);
      await tester.ensureVisible(find.text('Nieudane próby w historii (2)'));
      await tester.tap(find.text('Nieudane próby w historii (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Historical failure details'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'floating chat welcomes for free, keeps drafts and persists a multi-turn editing conversation',
    (tester) async {
      final api = _ScopedAnalysisApi(scope: null);
      var changed = 0;
      await _openAssistant(tester, api, onChanged: () => changed++);
      expect(api.keys, isEmpty);
      expect(find.text(workspaceAssistantWelcome), findsNothing);
      final bubble = find.byTooltip('Otwórz chat z asystentem');
      final logicalWidth =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      expect(tester.getRect(bubble).right, greaterThan(logicalWidth - 24));
      await tester.tap(bubble);
      await tester.pumpAndSettle();
      expect(find.text(workspaceAssistantWelcome), findsOneWidget);
      expect(api.keys, isEmpty);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Wyślij pytanie'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(
        find.byType(TextField),
        'Przed Logowaniem dodaj Rejestrację z taskami dla botów.',
      );
      await tester.tap(find.byTooltip('Zamknij chat'));
      await tester.pumpAndSettle();
      expect(find.text('Workspace content'), findsOneWidget);
      await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        contains('Rejestrację'),
      );
      await tester.tap(find.text('Wyślij pytanie'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Przygotuj płatną zmianę Road Mapy / zadań'));
      await tester.pumpAndSettle();
      expect(api.submissions.single['chatMode'], isTrue);
      expect(api.submissions.single['autoApply'], isTrue);
      expect(api.submissions.single.containsKey('resetRoadmap'), isFalse);
      expect(api.roadmapReads, 0);
      expect(api.submissions.single.containsKey('scopeMilestoneId'), isFalse);
      expect(
        find.text('Zapisano szczegółowe zmiany bez duplikatów.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Zapisano zmiany · nowe taski: 0 · poprawione: 1'),
        findsOneWidget,
      );
      expect(changed, 1);
      await tester.enterText(
        find.byType(TextField),
        'Dopracuj walidację backendu.',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wyślij pytanie'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('Przygotuj płatną zmianę Road Mapy / zadań').last,
      );
      await tester.pumpAndSettle();
      expect(api.submissions, hasLength(2));
      expect(api.keys.toSet(), hasLength(2));
      expect(changed, 2);
      await tester.pumpWidget(const SizedBox());
      await _openAssistant(tester, api);
      await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
      await tester.pumpAndSettle();
      expect(find.text('Dopracuj walidację backendu.'), findsOneWidget);
      expect(api.keys, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ordinary chat replies do not announce saved changes or refresh the project',
    (tester) async {
      final api = _ScopedAnalysisApi(scope: null)..replyOnly = true;
      final conversation = WorkspaceAssistantConversation();
      var changed = 0;
      await _openAssistant(
        tester,
        api,
        onChanged: () => changed++,
        conversation: conversation,
      );
      await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'Cześć, w czym możesz pomóc?',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wyślij pytanie'));
      await tester.pumpAndSettle();
      expect(
        find.text('Możesz bezpłatnie zapytać mnie o aplikację.'),
        findsOneWidget,
      );
      expect(find.text('Ty'), findsOneWidget);
      expect(find.text('Asystent'), findsNWidgets(2));
      expect(find.textContaining('Zapisano zmiany ·'), findsNothing);
      expect(changed, 0);
      expect(api.keys, isEmpty);
      expect(api.submissions, isEmpty);
      expect(
        conversation.messages.single.question,
        'Cześć, w czym możesz pomóc?',
      );
      expect(
        conversation.messages.single.answer,
        'Możesz bezpłatnie zapytać mnie o aplikację.',
      );
      final restored = WorkspaceAssistantConversation()
        ..restoreChat(conversation.toJson());
      expect(restored.messages, conversation.messages);
    },
  );

  testWidgets(
    'floating chat keeps attachment ids and request key across minimization and lost-response retry',
    (tester) async {
      final api = _ScopedAnalysisApi(scope: null)..loseFirstResponse = true;
      await _openAssistant(tester, api);
      await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Załączniki (0)'));
      await tester.pumpAndSettle();
      tester.widget<DemoAttachments>(find.byType(DemoAttachments)).onChanged([
        DemoFile(name: 'login.txt', bytes: Uint8List.fromList([65, 66])),
      ]);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'Dopracuj Logowanie według pliku.',
      );
      await tester.ensureVisible(find.text('Wyślij pytanie'));
      await tester.tap(find.text('Wyślij pytanie'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Zamknij chat'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Ponów potwierdzenie'));
      await tester.tap(find.text('Ponów potwierdzenie'));
      await tester.pumpAndSettle();
      expect(api.keys, hasLength(2));
      expect(api.keys.toSet(), hasLength(1));
      expect(api.uploads, ['login.txt']);
      expect(api.submissions.last, api.submissions.first);
      expect(api.submissions.last['fileIds'], ['uploaded-file']);
    },
  );

  testWidgets(
    'mobile chat stays inside the viewport with the keyboard open and requires an explicit team',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final api = _ScopedAnalysisApi(scope: null);
      await _openAssistant(tester, api, selectTeam: false);
      await tester.tap(find.byTooltip('Otwórz chat z asystentem'));
      await tester.pumpAndSettle();
      expect(find.text(workspaceAssistantWelcome), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(api.keys, isEmpty);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Frontend').last);
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      final composer = find.widgetWithText(TextField, 'Wiadomość do asystenta');
      final rect = tester.getRect(composer);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(390));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(544));
      expect(find.byTooltip('Zamknij chat'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'scoped editor uploads once and confirms the same job after a lost response',
    (tester) async {
      final api = _ScopedAnalysisApi()..loseFirstResponse = true;
      var changed = 0;
      await _open(
        tester,
        api,
        scopeMilestoneId: 'login',
        onChanged: () => changed++,
      );
      expect(find.text('Analizuj i zapisz plan'), findsNothing);
      tester.widget<DemoAttachments>(find.byType(DemoAttachments)).onChanged([
        DemoFile(name: 'login-spec.txt', bytes: Uint8List.fromList([65, 66])),
      ]);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'Dopracuj walidację logowania.',
      );
      final submit = find.widgetWithText(
        FilledButton,
        'Zastosuj zmiany w taskach',
      );
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(api.uploads, ['login-spec.txt']);
      expect(api.submissions.single['scopeMilestoneId'], 'login');
      expect(api.submissions.single['fileIds'], ['uploaded-file']);
      expect(
        api.submissions.single['instructions'],
        'Dopracuj walidację logowania.',
      );
      expect(api.submissions.single.containsKey('revisionOf'), isFalse);
      await tester.ensureVisible(find.text('Ponów potwierdzenie'));
      await tester.tap(find.text('Ponów potwierdzenie'));
      await tester.pumpAndSettle();
      expect(api.keys.length, 2);
      expect(api.keys.toSet().length, 1);
      expect(api.uploads.length, 1);
      expect(api.submissions.last, api.submissions.first);
      expect(changed, 1);
      expect(
        find.textContaining(
          'Dopracowano lub przydzielono istniejących tasków: 1',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Zapisano szczegółowe zmiany bez duplikatów.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Wróć do tasków'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'leader assignment is explicit and scoped without a task editing prompt',
    (tester) async {
      final api = _ScopedAnalysisApi();
      await _open(
        tester,
        api,
        scopeMilestoneId: 'login',
        assignmentOnly: true,
        onChanged: () {},
      );
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(DemoAttachments), findsNothing);
      final submit = find.widgetWithText(
        FilledButton,
        'Poproś lidera o przydział',
      );
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(api.submissions.single['assignmentOnly'], isTrue);
      expect(api.submissions.single['scopeMilestoneId'], 'login');
      expect(
        api.submissions.single['instructions'],
        contains('istniejących nieprzypisanych'),
      );
      expect(api.keys.length, 1);
      await tester.tap(find.text('Wróć do tasków'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'document analysis stays separate from the floating conversation',
    (tester) async {
      final api = _ScopedAnalysisApi(scope: null);
      await _open(tester, api, onChanged: () {});
      expect(find.text('Ty'), findsNothing);
      await tester.enterText(
        find.byType(TextField),
        'Przed Logowaniem dodaj Rejestrację z taskami dla botów.',
      );
      final submit = find.widgetWithText(
        FilledButton,
        'Analizuj i zapisz plan',
      );
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(api.submissions.single.containsKey('scopeMilestoneId'), isFalse);
      expect(api.submissions.single.containsKey('revisionOf'), isFalse);
      expect(
        find.text('Zapisano szczegółowe zmiany bez duplikatów.'),
        findsOneWidget,
      );
      expect(find.text('Połącz z Road Map'), findsNothing);
      await tester.tap(find.text('Pokaż Road Map'));
      await tester.pumpAndSettle();
      await _open(tester, api, onChanged: () {});
      expect(
        find.text('Zapisano szczegółowe zmiany bez duplikatów.'),
        findsOneWidget,
      );
      expect(find.text('Ty'), findsNothing);
      expect(api.keys.length, 1);
      await tester.tap(find.text('Pokaż Road Map'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'only newest proposal is actionable and text revisions replace it',
    (tester) async {
      Map<String, dynamic> proposal(
        String id,
        String title, {
        bool applied = false,
      }) => {
        ..._job(status: 'COMPLETED'),
        'id': id,
        'phase': 'roadmap',
        'result': {
          'summary': title,
          'addedTaskCount': 0,
          'taskIds': <String>[],
          'sourceVersion': '2026-10-27T00:00:00.000Z',
          if (applied) 'appliedAt': '2026-10-27T01:00:00.000Z',
          'proposal': {
            'milestones': [
              {
                'key': 'login',
                'title': title,
                'description': 'Functional login increment',
                'dueDate': null,
                'dependsOn': <String>[],
                'taskIds': ['legacy-task'],
                'taskRefinements': [
                  {
                    'taskId': 'legacy-task',
                    'title': 'Ekran logowania',
                    'description': 'Tylko formularz logowania; panel klienta w osobnym etapie.',
                    'acceptanceCriteria': [
                      'Formularz sprawdza poprawność danych.',
                    ],
                  },
                ],
              },
            ],
            'tasks': <Map<String, dynamic>>[],
          },
        },
      };
      final api = _AnalysisApi()
        ..completeOnPoll = false
        ..job = proposal('analysis', 'Najnowsze logowanie');
      api.history.add(proposal('older', 'Stary panel klienta'));
      await _open(tester, api, onChanged: () {});
      expect(find.text('Połącz z Road Map'), findsOneWidget);
      expect(find.text('Stary panel klienta'), findsNothing);
      expect(
        find.textContaining('Podział szerokich tasków: 1'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Najnowsze logowanie').last);
      await tester.tap(find.text('Najnowsze logowanie').last);
      await tester.pumpAndSettle();
      expect(find.text('Zawężenie taska: Ekran logowania'), findsOneWidget);
      await tester.ensureVisible(
        find.text('Historia analiz (1) — tylko do odczytu'),
      );
      await tester.tap(find.text('Historia analiz (1) — tylko do odczytu'));
      await tester.pumpAndSettle();
      expect(find.text('Stary panel klienta'), findsOneWidget);
      expect(find.text('Połącz z Road Map'), findsOneWidget);
      await tester.ensureVisible(find.byType(TextField));
      await tester.enterText(
        find.byType(TextField),
        'Rozdziel Logowanie i Panel klienta.',
      );
      await tester.ensureVisible(
        find.text('Zastosuj poprawki z AI (wycena tokenów)'),
      );
      await tester.tap(find.text('Zastosuj poprawki z AI (wycena tokenów)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        api.submissions.single['instructions'],
        'Rozdziel Logowanie i Panel klienta.',
      );
      expect(api.submissions.single['revisionOf'], 'analysis');
      expect(find.text('Połącz z Road Map'), findsNothing);
      expect(find.textContaining('Wymagane zatwierdzenie:'), findsNothing);
      await tester.tap(find.text('Zamknij'));
      await tester.pumpAndSettle();

      api.job = proposal('saved-latest', 'Zapisane etapy', applied: true);
      api.child = {
        ..._job(status: 'FAILED'),
        'id': 'newest-task-attempt',
        'phase': 'tasks',
        'parentAnalysisId': 'saved-latest',
      };
      api.history.insert(0, {...api.child!, 'id': 'older-task-attempt'});
      await _open(tester, api, onChanged: () {});
      expect(find.text('Połącz z Road Map'), findsNothing);
      expect(find.textContaining('Wymagane zatwierdzenie:'), findsNothing);
      expect(find.text('Pokaż Road Map'), findsOneWidget);
      expect(find.text('Ponów rozpisanie zadań botów'), findsOneWidget);
    },
  );

  testWidgets(
    'covered requirements explicitly show no changes and no approval',
    (tester) async {
      final api = _AnalysisApi()
        ..completeOnPoll = false
        ..job = {
          ..._job(status: 'COMPLETED'),
          'phase': 'roadmap',
          'result': {
            'summary': 'Existing roadmap and tasks cover all requirements.',
            'taskIds': <String>[],
            'addedTaskCount': 0,
            'sourceVersion': '2026-10-27T00:00:00.000Z',
            'proposal': {
              'milestones': <Map<String, dynamic>>[],
              'tasks': <Map<String, dynamic>>[],
            },
          },
        };
      await _open(tester, api, onChanged: () {});
      expect(
        find.textContaining('Analiza nie znalazła brakującego zakresu.'),
        findsOneWidget,
      );
      expect(find.text('Połącz z Road Map'), findsNothing);
      expect(find.textContaining('Wymagane zatwierdzenie:'), findsNothing);
    },
  );

  testWidgets(
    'roadmap approval explains the second call and displays both phases',
    (tester) async {
      final api = _AnalysisApi()
        ..completeOnPoll = false
        ..job = {
          ..._job(status: 'COMPLETED'),
          'phase': 'roadmap',
          'result': {
            'summary': 'Small roadmap stages',
            'taskIds': <String>[],
            'addedTaskCount': 0,
            'sourceVersion': '2026-10-27T00:00:00.000Z',
            'proposal': {
              'milestones': [
                {
                  'key': 'login',
                  'title': 'Login stage',
                  'description': 'A tested login flow.',
                  'dueDate': null,
                  'dependsOn': <String>[],
                  'taskIds': ['existing-task'],
                  'existingMilestoneId': 'login-stage',
                },
              ],
              'tasks': <Map<String, dynamic>>[],
            },
          },
        };
      await _open(tester, api, onChanged: () {});
      expect(find.text('1. Road Map: Czeka na zatwierdzenie'), findsOneWidget);
      expect(find.textContaining('Wymagane zatwierdzenie:'), findsOneWidget);
      expect(
        find.textContaining('Nowe etapy: 0 · Etapy do uzupełnienia: 1'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Istniejące taski do uporządkowania: 1'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Połącz z Road Map'));
      await tester.tap(find.text('Połącz z Road Map'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('przed zapisem potwierdzisz wycenę'),
        findsOneWidget,
      );
      expect(api.approvals, isEmpty);
      api.child = {
        ..._job(),
        'id': 'task-analysis',
        'phase': 'tasks',
        'parentAnalysisId': 'analysis',
      };
      await tester.tap(find.text('Zatwierdzam plan'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(api.approvals, hasLength(1));
      expect(find.text('2. Zadania botów: Oczekuje w kolejce'), findsOneWidget);
      expect(find.textContaining('Road Map zapisana.'), findsOneWidget);
      api.child = {
        ...api.child!,
        ..._job(status: 'COMPLETED'),
        'id': 'task-analysis',
      };
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('2. Zadania botów: Analiza zakończona'), findsOneWidget);
      expect(find.text('Dodano tasków: 1'), findsOneWidget);
      expect(find.textContaining('Wymagane zatwierdzenie:'), findsNothing);
      await tester.tap(find.text('Pokaż Road Map'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'failed task planning retry requires consent and reuses request key',
    (tester) async {
      final api = _AnalysisApi()
        ..completeOnPoll = false
        ..loseFirstRetryResponse = true
        ..child = {
          ..._job(status: 'FAILED'),
          'id': 'task-analysis',
          'phase': 'tasks',
          'parentAnalysisId': 'analysis',
        };
      await _open(tester, api, onChanged: () {});
      for (var attempt = 0; attempt < 2; attempt++) {
        await tester.ensureVisible(find.text('Ponów rozpisanie zadań botów'));
        await tester.tap(find.text('Ponów rozpisanie zadań botów'));
        await tester.pumpAndSettle();
        expect(api.retryKeys, hasLength(attempt));
        await tester.tap(find.text('Ponów rozpisanie'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(api.retryKeys, hasLength(2));
      expect(api.retryKeys.first, api.retryKeys.last);
      expect(find.text('2. Zadania botów: Oczekuje w kolejce'), findsOneWidget);
      await tester.tap(find.text('Zamknij'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'generated roadmap stays a proposal until explicit merge confirmation',
    (tester) async {
      final api = _AnalysisApi()
        ..completeOnPoll = false
        ..job = {
          ..._job(status: 'COMPLETED'),
          'result': {
            'summary': 'Proposed login milestone',
            'taskIds': <String>[],
            'addedTaskCount': 0,
            'sourceVersion': '2026-10-27T00:00:00.000Z',
            'repositoryContext': {
              'branch': 'main',
              'commit': List.filled(40, 'a').join(),
              'paths': ['src/login.ts'],
              'partial': true,
            },
            'proposal': {
              'milestones': [
                {
                  'key': 'login',
                  'title': 'Login stage',
                  'description': 'A tested login flow.',
                  'dueDate': null,
                  'dependsOn': <String>[],
                },
              ],
              'tasks': [
                {
                  'key': 'login-ui',
                  'title': 'Validate login form',
                  'description': 'Validate input.',
                  'botId': 'frontend',
                  'milestoneKey': 'login',
                  'estimatedMinutes': 60,
                  'priority': 'HIGH',
                  'dependsOn': <String>[],
                  'acceptanceCriteria': ['Invalid input is rejected.'],
                },
              ],
            },
          },
        };
      await _open(tester, api, onChanged: () {});
      expect(api.keys, isEmpty);
      expect(find.textContaining('Analizowany kod: main'), findsOneWidget);
      expect(
        find.textContaining('Przeczytane pliki (1): src/login.ts'),
        findsOneWidget,
      );
      expect(
        find.text('Limit kontekstu: część pasujących plików pominięto.'),
        findsOneWidget,
      );
      expect(
        find.text('Propozycja — nie zmieniono Road Map ani zadań.'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Połącz z Road Map'));
      await tester.tap(find.text('Połącz z Road Map'));
      await tester.pumpAndSettle();
      expect(api.approvals, isEmpty);
      await tester.tap(find.text('Zatwierdzam plan'));
      await tester.pumpAndSettle();
      expect(api.approvals.single, {
        'mode': 'append',
        'version': '2026-10-27T00:00:00.000Z',
        'confirmed': true,
      });
      expect(find.text('Plan zatwierdzony i zapisany.'), findsOneWidget);
      expect(api.keys, isEmpty);
    },
  );

  testWidgets(
    'analysis requires confirmation, polls persistent result and refreshes tasks',
    (tester) async {
      final api = _AnalysisApi();
      var changes = 0;
      await _open(tester, api, onChanged: () => changes++);
      expect(api.keys, isEmpty);
      expect(
        find.textContaining('Analiza nie uruchamia botów'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Przed startem potwierdzisz wycenę tokenów'),
        findsOneWidget,
      );
      await tester.tap(find.text('Analizuj i zapisz plan'));
      await tester.pump();
      await tester.pump();
      expect(api.keys, hasLength(1));
      expect(api.submissions.single['autoApply'], isTrue);
      expect(api.submissions.single['resetRoadmap'], isTrue);
      expect(
        api.submissions.single['roadmapVersion'],
        '2026-10-28T08:00:00.000Z',
      );
      expect(
        api.keys.single,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );

      expect(find.text('Oczekuje w kolejce'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Persisted plan'), findsOneWidget);
      expect(find.text('Dodano tasków: 1'), findsOneWidget);
      expect(find.textContaining('2 tokenów'), findsOneWidget);
      expect(changes, 2);
      await tester.tap(find.text('Odśwież historię'));
      await tester.pumpAndSettle();
      expect(changes, 2);
      await tester.tap(find.text('Zamknij'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('combined analysis is saved without a second approval or call', (
    tester,
  ) async {
    final api = _AnalysisApi()
      ..completeOnPoll = false
      ..job = {
        ..._job(status: 'COMPLETED'),
        'phase': 'combined',
        'result': {
          'summary': 'Research, detailed login tasks and final tests saved',
          'taskIds': ['research', 'design', 'backend', 'frontend', 'tests'],
          'addedTaskCount': 5,
          'appliedAt': '2026-10-28T08:30:00.000Z',
          'sourceVersion': '2026-10-28T08:00:00.000Z',
          'proposal': {'milestones': <dynamic>[], 'tasks': <dynamic>[]},
        },
      };
    await _open(tester, api, onChanged: () {});
    expect(
      find.textContaining('Najpierw powstaje szczegółowa Road Map'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Gotowe — Road Map i taski są zapisane'),
      findsOneWidget,
    );
    expect(find.text('Dodano tasków: 5'), findsOneWidget);
    expect(find.text('Połącz z Road Map'), findsNothing);
    expect(find.text('Ponów rozpisanie zadań botów'), findsNothing);
    expect(api.approvals, isEmpty);
    expect(api.keys, isEmpty);
    await tester.tap(find.text('Pokaż Road Map'));
    await tester.pumpAndSettle();
  });

  testWidgets('staged plan shows batch progress and retries a failed batch', (
    tester,
  ) async {
    final api = _AnalysisApi()
      ..completeOnPoll = false
      ..job = {
        ..._job(status: 'COMPLETED'),
        'phase': 'combined',
        'staged': true,
        'result': {
          'summary': 'Detailed roadmap saved',
          'taskIds': ['research'],
          'addedTaskCount': 1,
          'appliedAt': '2026-10-28T08:30:00.000Z',
          'sourceVersion': '2026-10-28T08:00:00.000Z',
          'pendingMilestoneIds': ['login', 'profile', 'shop', 'chat'],
          'proposal': {'milestones': <dynamic>[], 'tasks': <dynamic>[]},
        },
      }
      ..child = {
        ..._job(status: 'RUNNING'),
        'id': 'batch-1',
        'phase': 'tasks',
        'staged': true,
        'parentAnalysisId': 'analysis',
        'batch': {'index': 1, 'total': 2},
      };
    await _open(tester, api, onChanged: () {}, settle: false);
    expect(find.textContaining('partia 1 z 2'), findsWidgets);
    expect(find.textContaining('Gotowe —'), findsNothing);
    api.child = {...api.child!, ..._job(status: 'FAILED'), 'id': 'batch-1'};
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.textContaining('nie powiodło się'), findsOneWidget);
    await tester.ensureVisible(find.text('Ponów rozpisanie zadań botów'));
    await tester.tap(find.text('Ponów rozpisanie zadań botów'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ponów rozpisanie'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.retryKeys, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'lost POST response keeps the same idempotency key on manual confirmation retry',
    (tester) async {
      final api = _AnalysisApi()
        ..loseFirstResponse = true
        ..completeOnPoll = false;
      api.roadmap.add({'id': 'old', 'title': 'Old roadmap'});
      await _open(tester, api, onChanged: () {});
      await tester.tap(find.text('Analizuj i zapisz plan'));
      await tester.pumpAndSettle();
      expect(api.keys, isEmpty);
      await tester.tap(find.text('Wyczyść i analizuj'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Synthetic lost response'), findsOneWidget);
      await tester.tap(find.text('Ponów potwierdzenie'));
      await tester.pump();
      await tester.pump();
      expect(api.keys, hasLength(2));
      expect(api.keys[1], api.keys[0]);
      expect(api.roadmapReads, 1);
      expect(
        api.submissions[1]['roadmapVersion'],
        api.submissions[0]['roadmapVersion'],
      );
      expect(
        api.submissions.every((body) => body['resetRoadmap'] == true),
        isTrue,
      );
      expect(api.submissions.every((body) => body['staged'] == true), isTrue);
      await tester.tap(find.text('Zamknij'));
      await tester.pumpAndSettle();
      final reads = api.reads;
      await tester.pump(const Duration(seconds: 10));
      expect(api.reads, reads);
    },
  );

  testWidgets(
    'cancelling fresh analysis leaves the previous roadmap and sends no job',
    (tester) async {
      final api = _AnalysisApi();
      api.roadmap.add({'id': 'old', 'title': 'Old roadmap'});
      await _open(tester, api, onChanged: () {});
      expect(api.roadmapReads, 0);
      await tester.tap(find.text('Analizuj i zapisz plan'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Road Map pozostanie pusta'), findsOneWidget);
      await tester.tap(find.text('Anuluj'));
      await tester.pumpAndSettle();
      expect(api.keys, isEmpty);
      expect(api.roadmap, hasLength(1));
      await tester.tap(find.text('Zamknij'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'unknown billing retains the reservation without automatic retry or fabricated cost',
    (tester) async {
      final api = _AnalysisApi()
        ..unconfirmed = true
        ..job = _job(status: 'UNKNOWN');
      await _open(tester, api, onChanged: () {});
      expect(find.text('Nie potwierdzono rozliczenia'), findsOneWidget);
      expect(find.textContaining('Rezerwacja: 1000 tokenów'), findsOneWidget);
      expect(find.textContaining('Koszt:'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      expect(api.keys, isEmpty);
      expect(api.reads, 1);
    },
  );

  testWidgets('disabled backend cannot start a paid analysis', (tester) async {
    final api = _AnalysisApi()..enabled = false;
    await _open(tester, api, onChanged: () {});
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Analizuj i zapisz plan'),
    );
    expect(button.onPressed, isNull);
    expect(api.keys, isEmpty);
  });

  test('analysis DTO rejects another team, inconsistent charges and mismatched task counts', () {
    for (final job in [
      {..._job(), 'teamId': 'another-team'},
      {..._job(status: 'UNKNOWN'), 'estimatedCostMicros': 0},
      {..._job(status: 'COMPLETED'), 'reservationHeldMicros': 1000000},
      {..._job(status: 'COMPLETED'), 'estimatedCostMicros': -1},
      {
        ..._job(status: 'COMPLETED'),
        'result': {
          'summary': 'Invalid',
          'taskIds': ['task'],
          'addedTaskCount': 2,
        },
      },
    ]) {
      expect(
        () => parseWorkspaceAnalysis(job, teamId: 'team'),
        throwsA(isA<ApiException>()),
      );
    }
  });

  test('analysis accepts wallet-based costs and actual generation events', () {
    final queued = parseWorkspaceAnalysis({
      ..._job(),
      'reservationHeldMicros': 2345000,
      'result': {
        'analysisEvents': [
          {'phase': 'source_loaded', 'at': '2026-11-13T10:00:00Z'},
        ],
      },
    }, teamId: 'team');
    expect(queued.reservationHeldMicros, 2345000);
    expect(queued.events.single.phase, 'source_loaded');
    final completed = parseWorkspaceAnalysis({
      ..._job(status: 'COMPLETED'),
      'estimatedCostMicros': 1000001,
    }, teamId: 'team');
    expect(completed.estimatedCostMicros, 1000001);
    final info = parseWorkspaceAnalysisInfo({
      'enabled': true,
      'model': 'fixture-model',
      'maximumCostMicros': 20000000,
      'chatMaximumCostMicros': 20000000,
      'limitScope': 'WALLET',
      'analyses': [_job()],
    }, teamId: 'team');
    expect(info.maximumCostMicros, 20000000);
    expect(
      () => parseWorkspaceAnalysis({
        ..._job(),
        'reservationHeldMicros': 0,
      }, teamId: 'team'),
      throwsA(isA<ApiException>()),
    );
  });
}
