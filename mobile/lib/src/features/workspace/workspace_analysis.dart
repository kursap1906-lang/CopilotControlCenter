import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/token_amount.dart';
import 'workspace_data.dart';
import 'demo_attachments.dart';
import 'workspace_roadmap.dart';
import 'workspace_repository_picker.dart';

const workspaceAssistantWelcome =
    'Cześć! Witaj w Copilot Control Center. Jestem asystentem aplikacji i projektu. '
    'Gotowe odpowiedzi FAQ są bezpłatne; odpowiedzi modelu są rozliczane w tokenach po potwierdzeniu wyceny. '
    'Możesz ze mną zaplanować i poprawiać etapy Road Map, dodawać lub dopracowywać '
    'szczegółowe zadania dla botów oraz omawiać projekt i załączone pliki. '
    'Napisz np. „Przed Logowaniem dodaj Rejestrację z zadaniami dla botów” albo '
    '„Dopracuj zadania backendu w Logowaniu”. '
    'Zmiany Road Mapy uruchamiam dopiero po potwierdzeniu wyceny w czacie. '
    'Nie uruchamiam botów ani nie zmieniam '
    'statusów zadań. Gdy brakuje specjalisty, zadanie pozostaje bez przypisania '
    'z ostrzeżeniem dla Ciebie. Wybierz zespół i napisz, w czym pomóc!';

typedef WorkspaceAssistantMessage = ({String question, String answer});
typedef WorkspaceAssistantDocument = ({String projectId, String documentKey});

Future<void> persistProjectAssistantConversation(
  ApiClient api,
  String projectId,
  WorkspaceAssistantConversation conversation,
) async {
  final userId = conversation.persistenceUserId;
  if (userId != null) {
    await api.saveWorkspaceAssistantConversation(userId, conversation.toJson());
    return;
  }
  final draft = await api.readProjectBriefDraft(projectId);
  if (draft == null) {
    throw const ApiException(
      'PROJECT_BRIEF_DRAFT_MISSING',
      'Brak zapisanego szkicu projektu.',
    );
  }
  await api.saveProjectBriefDraft(projectId, {
    ...draft,
    'assistantConversation': conversation.toJson(),
  });
}

class WorkspaceAssistantTopic {
  WorkspaceAssistantTopic({
    required this.id,
    required this.title,
    this.teamId,
    this.document,
    List<WorkspaceAssistantMessage>? messages,
    Map<String, dynamic>? state,
  }) : messages = messages ?? [],
       state = state ?? {};

  final String id;
  String title;
  String? teamId;
  final WorkspaceAssistantDocument? document;
  final List<WorkspaceAssistantMessage> messages;
  Map<String, dynamic> state;
  WorkspaceProjectDraft? projectDraft;
  Map<String, dynamic>? survey;
  Map<String, dynamic>? teamRecommendation;
}

class WorkspaceAssistantConversation extends ChangeNotifier {
  WorkspaceAssistantConversation() {
    final topic = WorkspaceAssistantTopic(id: _requestKey(), title: 'Ogólny');
    _topics.add(topic);
    _activeTopicId = topic.id;
  }

  static const maxTopics = 500;
  final _topics = <WorkspaceAssistantTopic>[];
  String? _activeTopicId;
  List<WorkspaceAssistantTopic> get topics =>
      List<WorkspaceAssistantTopic>.unmodifiable(_topics);
  WorkspaceAssistantTopic get activeTopic =>
      _topics.firstWhere((topic) => topic.id == _activeTopicId);
  List<WorkspaceAssistantMessage> get messages => activeTopic.messages;

  String? persistenceUserId;
  WorkspaceProjectDraft? projectDraft;
  Map<String, dynamic>? survey;
  Map<String, dynamic>? teamRecommendation;
  String? originalPrompt;
  String documentScope = 'basic';
  String? targetDate;
  bool projectMode = false;
  bool awaitingRepository = false;
  bool awaitingDocumentSetup = false;
  bool botDriving = false;
  bool chatBusy = false;
  String? botActivity;
  String? projectPrompt;
  String? projectDraftId;
  WorkspaceRepositorySelection? repositorySelection;
  String? selectedDocumentScope;

  void updateProject({
    required WorkspaceProjectDraft draft,
    required Map<String, dynamic> survey,
    required String originalPrompt,
    required String documentScope,
    required String? targetDate,
    Map<String, dynamic>? teamRecommendation,
  }) {
    projectDraft = draft;
    projectDraftId = draft.id;
    this.survey = survey;
    this.originalPrompt = originalPrompt;
    this.documentScope = documentScope;
    this.targetDate = targetDate;
    projectPrompt = originalPrompt;
    projectMode = false;
    awaitingRepository = false;
    if (teamRecommendation != null) {
      this.teamRecommendation = Map<String, dynamic>.from(teamRecommendation);
    }
    _notifyChanged();
  }

  bool selectTopic(String topicId) {
    if (topicId == _activeTopicId ||
        !_topics.any((topic) => topic.id == topicId)) {
      return false;
    }
    _captureActiveTopic();
    _activeTopicId = topicId;
    _loadActiveTopic();
    _notifyChanged();
    return true;
  }

  String? createTopic({String? title, String? teamId}) {
    if (_topics.length >= maxTopics) return null;
    _captureActiveTopic();
    final topic = WorkspaceAssistantTopic(
      id: _requestKey(),
      title: title ?? 'Temat ${_topics.length + 1}',
      teamId: teamId,
    );
    _topics.add(topic);
    _activeTopicId = topic.id;
    _loadActiveTopic();
    _notifyChanged();
    return topic.id;
  }

  String? selectDocumentTopic({
    required String projectId,
    required String documentKey,
    required String title,
  }) {
    final existing = _topics
        .where(
          (topic) =>
              topic.document?.projectId == projectId &&
              topic.document?.documentKey == documentKey,
        )
        .firstOrNull;
    if (existing != null) {
      selectTopic(existing.id);
      return existing.id;
    }
    if (_topics.length >= maxTopics) return null;
    _captureActiveTopic();
    final topic = WorkspaceAssistantTopic(
      id: _requestKey(),
      title: title.length > 100 ? title.substring(0, 100) : title,
      document: (projectId: projectId, documentKey: documentKey),
    );
    _topics.add(topic);
    _activeTopicId = topic.id;
    _loadActiveTopic();
    _notifyChanged();
    return topic.id;
  }

  bool deleteTopic(String topicId) {
    final index = _topics.indexWhere((topic) => topic.id == topicId);
    if (index < 0) return false;
    _captureActiveTopic();
    _topics.removeAt(index);
    if (_topics.isEmpty) {
      final topic = WorkspaceAssistantTopic(id: _requestKey(), title: 'Ogólny');
      _topics.add(topic);
    }
    if (_activeTopicId == topicId) {
      _activeTopicId = _topics[min(index, _topics.length - 1)].id;
      _loadActiveTopic();
    }
    _notifyChanged();
    return true;
  }

  void setActiveTopicTeam(String? teamId) {
    if (activeTopic.document != null) return;
    if (activeTopic.teamId == teamId) return;
    activeTopic.teamId = teamId;
    _notifyChanged();
  }

  void setActiveTopicTitle(String title) {
    if (activeTopic.document != null) return;
    final trimmed = title.trim();
    if (trimmed.isEmpty || activeTopic.title == trimmed) return;
    activeTopic.title = trimmed.length > 40
        ? '${trimmed.substring(0, 37)}...'
        : trimmed;
    _notifyChanged();
  }

  void setTopicTitleFromPrompt(String prompt) {
    if (messages.isNotEmpty ||
        (!activeTopic.title.startsWith('Temat ') &&
            activeTopic.title != 'Ogólny')) {
      return;
    }
    final title = prompt.trim().split(RegExp(r'\s+')).take(5).join(' ');
    if (title.isNotEmpty) setActiveTopicTitle(title);
  }

  void setChatBusy(bool busy) {
    if (chatBusy == busy) return;
    chatBusy = busy;
    notifyListeners();
  }

  List<WorkspaceAssistantMessage> messagesForTopic(String topicId) =>
      _topics.firstWhere((topic) => topic.id == topicId).messages;

  void addMessageToTopic(String topicId, WorkspaceAssistantMessage message) {
    final topic = _topics.where((item) => item.id == topicId).firstOrNull;
    if (topic == null) return;
    topic.messages.add(message);
    _notifyChanged();
  }

  void updateProjectFlow({
    required bool projectMode,
    required bool awaitingRepository,
    required bool awaitingDocumentSetup,
    required String? projectPrompt,
    required String? projectDraftId,
    required WorkspaceRepositorySelection? repositorySelection,
    required String? selectedDocumentScope,
    required String? targetDate,
  }) {
    this.projectMode = projectMode;
    this.awaitingRepository = awaitingRepository;
    this.awaitingDocumentSetup = awaitingDocumentSetup;
    this.projectPrompt = projectPrompt;
    this.projectDraftId = projectDraftId;
    this.repositorySelection = repositorySelection;
    this.selectedDocumentScope = selectedDocumentScope;
    this.targetDate = targetDate;
    _notifyChanged();
  }

  void beginProjectCreation() {
    projectDraft = null;
    survey = null;
    teamRecommendation = null;
    originalPrompt = null;
    documentScope = 'basic';
    targetDate = null;
    projectMode = true;
    awaitingRepository = false;
    awaitingDocumentSetup = false;
    botDriving = false;
    botActivity = null;
    projectPrompt = null;
    projectDraftId = null;
    repositorySelection = null;
    selectedDocumentScope = null;
    _notifyChanged();
  }

  void updateBotActivity(String activity, {required bool driving}) {
    botActivity = activity;
    botDriving = driving;
    _notifyChanged();
  }

  void interruptBotControl() {
    if (!botDriving) return;
    botDriving = false;
    botActivity = 'Sterowanie przerwane. Trwające żądanie AI może jeszcze dokończyć się w tle.';
    messages.add((question: 'Przerwij sterowanie', answer: botActivity!));
    _notifyChanged();
  }

  Map<String, dynamic> toJson() {
    _captureActiveTopic();
    final serializedMessages = {
      for (final topic in _topics)
        topic.id: [
          for (final message
              in topic.id == _activeTopicId
                  ? <WorkspaceAssistantMessage>[]
                  : topic.messages)
            {'question': message.question, 'answer': message.answer},
        ],
    };
    return {
      'activeTopicId': _activeTopicId,
      'topics': [
        for (final topic in _topics)
          {
            'id': topic.id,
            'title': topic.title,
            if (topic.teamId != null) 'teamId': topic.teamId,
            if (topic.document != null)
              'document': {
                'projectId': topic.document!.projectId,
                'documentKey': topic.document!.documentKey,
              },
            'messages': serializedMessages[topic.id] ?? const [],
            'state': topic.state,
          },
      ],
      'messages': [
        for (final message in messages)
          {'question': message.question, 'answer': message.answer},
      ],
      ..._stateJson(),
    };
  }

  Map<String, dynamic> _stateJson() => {
    'projectMode': projectMode,
    'awaitingRepository': awaitingRepository,
    'awaitingDocumentSetup': awaitingDocumentSetup,
    'botDriving': botDriving,
    if (botActivity != null) 'botActivity': botActivity,
    if (projectPrompt != null) 'projectPrompt': projectPrompt,
    if (projectDraftId != null) 'projectDraftId': projectDraftId,
    if (repositorySelection != null)
      'repositorySelection': {
        'accountId': repositorySelection!.accountId,
        'repository': repositorySelection!.repository,
      },
    if (selectedDocumentScope != null)
      'selectedDocumentScope': selectedDocumentScope,
    if (originalPrompt != null) 'originalPrompt': originalPrompt,
    'documentScope': documentScope,
    'targetDate': targetDate,
    if (teamRecommendation != null) 'teamRecommendation': teamRecommendation,
  };

  void _captureActiveTopic() {
    final topic = activeTopic;
    topic
      ..state = _stateJson()
      ..projectDraft = projectDraft
      ..survey = survey == null ? null : Map<String, dynamic>.from(survey!)
      ..teamRecommendation = teamRecommendation == null
          ? null
          : Map<String, dynamic>.from(teamRecommendation!);
  }

  void _loadActiveTopic() {
    final topic = activeTopic;
    projectDraft = topic.projectDraft;
    survey = topic.survey == null
        ? null
        : Map<String, dynamic>.from(topic.survey!);
    teamRecommendation = topic.teamRecommendation == null
        ? null
        : Map<String, dynamic>.from(topic.teamRecommendation!);
    _restoreState(topic.state);
  }

  void _restoreState(Map<String, dynamic> raw) {
    originalPrompt = raw['originalPrompt'] is String
        ? raw['originalPrompt']! as String
        : null;
    documentScope = raw['documentScope'] is String
        ? raw['documentScope']! as String
        : 'basic';
    targetDate = raw['targetDate'] is String
        ? raw['targetDate']! as String
        : null;
    teamRecommendation = raw['teamRecommendation'] is Map
        ? Map<String, dynamic>.from(raw['teamRecommendation']! as Map)
        : teamRecommendation;
    projectMode = raw['projectMode'] == true;
    awaitingRepository = raw['awaitingRepository'] == true;
    awaitingDocumentSetup = raw['awaitingDocumentSetup'] == true;
    botDriving = false;
    botActivity = raw['botDriving'] == true
        ? 'Automatyczne sterowanie zostało przerwane po ponownym otwarciu.'
        : raw['botActivity'] is String
        ? raw['botActivity']! as String
        : null;
    projectPrompt = raw['projectPrompt'] is String
        ? raw['projectPrompt']! as String
        : null;
    projectDraftId = raw['projectDraftId'] is String
        ? raw['projectDraftId']! as String
        : null;
    selectedDocumentScope = raw['selectedDocumentScope'] is String
        ? raw['selectedDocumentScope']! as String
        : null;
    final rawSelection = raw['repositorySelection'];
    repositorySelection =
        rawSelection is Map &&
            rawSelection['accountId'] is String &&
            rawSelection['repository'] is String
        ? (
            accountId: rawSelection['accountId']! as String,
            repository: rawSelection['repository']! as String,
          )
        : null;
  }

  void _notifyChanged() {
    _captureActiveTopic();
    notifyListeners();
  }

  void restoreChat(Map<String, dynamic> rawConversation) {
    final previousDraft = projectDraft;
    final previousSurvey = survey;
    final rawTopics = rawConversation['topics'];
    _topics.clear();
    if (rawTopics is List) {
      for (final value in rawTopics.whereType<Map>()) {
        final id = value['id'];
        if (id is! String || id.isEmpty) continue;
        final messages = _parseMessages(value['messages']);
        final state = value['state'] is Map
            ? Map<String, dynamic>.from(value['state']! as Map)
            : <String, dynamic>{};
        final document = value['document'];
        _topics.add(
          WorkspaceAssistantTopic(
            id: id,
            title: value['title'] is String
                ? (value['title']! as String)
                : 'Temat ${_topics.length + 1}',
            teamId: value['teamId'] is String
                ? value['teamId']! as String
                : null,
            document:
                document is Map &&
                    document['projectId'] is String &&
                    document['documentKey'] is String
                ? (
                    projectId: document['projectId'] as String,
                    documentKey: document['documentKey'] as String,
                  )
                : null,
            messages: messages,
            state: state,
          ),
        );
      }
    }
    if (_topics.isEmpty) {
      _topics.add(
        WorkspaceAssistantTopic(
          id: _requestKey(),
          title: 'Ogólny',
          messages: _parseMessages(rawConversation['messages']),
          state: _stateFrom(rawConversation),
        ),
      );
    }
    final requestedActiveId = rawConversation['activeTopicId'];
    _activeTopicId =
        requestedActiveId is String &&
            _topics.any((topic) => topic.id == requestedActiveId)
        ? requestedActiveId
        : _topics.first.id;
    final active = activeTopic;
    if (rawConversation['messages'] is List) {
      active.messages
        ..clear()
        ..addAll(_parseMessages(rawConversation['messages']));
    }
    if (active.state.isEmpty) active.state = _stateFrom(rawConversation);
    if (previousDraft != null &&
        active.state['projectDraftId'] == previousDraft.id) {
      active
        ..projectDraft = previousDraft
        ..survey = previousSurvey;
    }
    _loadActiveTopic();
    _notifyChanged();
  }

  List<WorkspaceAssistantMessage> _parseMessages(Object? value) => value is List
      ? [
          for (final message in value.whereType<Map>())
            (
              question: message['question'] is String
                  ? message['question']! as String
                  : '',
              answer: message['answer'] is String
                  ? message['answer']! as String
                  : '',
            ),
        ]
      : <WorkspaceAssistantMessage>[];

  Map<String, dynamic> _stateFrom(Map<String, dynamic> raw) => {
    for (final key in const [
      'projectMode',
      'awaitingRepository',
      'awaitingDocumentSetup',
      'botDriving',
      'botActivity',
      'projectPrompt',
      'projectDraftId',
      'repositorySelection',
      'selectedDocumentScope',
      'originalPrompt',
      'documentScope',
      'targetDate',
      'teamRecommendation',
    ])
      if (raw.containsKey(key)) key: raw[key],
  };

  void restore({
    required WorkspaceProjectDraft draft,
    required Map<String, dynamic> savedDraft,
  }) {
    final savedSurvey = savedDraft['survey'];
    if (savedSurvey is! Map) return;
    final rawConversation = savedDraft['assistantConversation'];
    updateProject(
      draft: draft,
      survey: Map<String, dynamic>.from(savedSurvey),
      originalPrompt: originalPrompt ?? draft.brief,
      documentScope: savedDraft['mode'] is String
          ? savedDraft['mode']! as String
          : documentScope,
      targetDate: targetDate,
      teamRecommendation: teamRecommendation,
    );
    if (rawConversation is Map) {
      restoreChat(Map<String, dynamic>.from(rawConversation));
    }
  }

  void restoreActiveProjectDraft(
    WorkspaceProjectDraft draft,
    Map<String, dynamic> savedDraft,
  ) {
    if (activeTopic.state['projectDraftId'] != draft.id &&
        projectDraftId != draft.id) {
      return;
    }
    final savedSurvey = savedDraft['survey'];
    if (savedSurvey is! Map) return;
    projectDraft = draft;
    survey = Map<String, dynamic>.from(savedSurvey);
    final mode = savedDraft['mode'];
    if (mode is String &&
        const {'basic', 'extended', 'complete'}.contains(mode)) {
      documentScope = mode;
    }
    activeTopic
      ..projectDraft = draft
      ..survey = Map<String, dynamic>.from(survey!);
    _notifyChanged();
  }
}

class WorkspaceAssistantTopicSidebar extends StatelessWidget {
  const WorkspaceAssistantTopicSidebar({
    super.key,
    required this.conversation,
    this.onSelect,
    this.onCreate,
    this.onDelete,
  });

  final WorkspaceAssistantConversation conversation;
  final ValueChanged<WorkspaceAssistantTopic>? onSelect;
  final VoidCallback? onCreate;
  final ValueChanged<WorkspaceAssistantTopic>? onDelete;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            const Expanded(
              child: Text(
                'Tematy',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              key: const ValueKey('assistant-topic-create'),
              tooltip: 'Nowy temat',
              onPressed: onCreate,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
      ),
      const Divider(height: 1),
      Expanded(
        child: ListView.builder(
          itemCount: conversation.topics.length,
          itemBuilder: (context, index) {
            final item = conversation.topics[index];
            return ListTile(
              key: ValueKey('assistant-topic-${item.id}'),
              dense: true,
              selected: item.id == conversation.activeTopic.id,
              selectedTileColor: Theme.of(context)
                  .colorScheme
                  .secondaryContainer,
              title: Text(
                item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
              onTap: onSelect == null ? null : () => onSelect!(item),
              trailing: PopupMenuButton<String>(
                enabled: onDelete != null,
                padding: EdgeInsets.zero,
                iconSize: 18,
                tooltip: 'Opcje tematu',
                onSelected: (value) {
                  if (value == 'delete') onDelete?.call(item);
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'delete', child: Text('Usuń temat')),
                ],
              ),
            );
          },
        ),
      ),
    ],
  );
}

class WorkspacePlanningAssistant extends StatefulWidget {
  const WorkspacePlanningAssistant({
    required this.api,
    required this.teams,
    required this.onChanged,
    this.roles = const [],
    this.accounts = const [],
    this.onProjectCreated,
    this.onRestoreProjectDraft,
    this.conversation,
    this.activeTeamId,
    super.key,
  });

  final ApiClient api;
  final List<WorkspaceTeam> teams;
  final List<WorkspaceRole> roles;
  final VoidCallback onChanged;
  final List<WorkspaceAccount> accounts;
  final Future<void> Function(WorkspaceProjectDraft draft)? onProjectCreated;
  final Future<void> Function(String projectId)? onRestoreProjectDraft;
  final WorkspaceAssistantConversation? conversation;
  final String? activeTeamId;

  @override
  State<WorkspacePlanningAssistant> createState() =>
      _WorkspacePlanningAssistantState();
}

class _WorkspacePlanningAssistantState
    extends State<WorkspacePlanningAssistant> {
  static const _noTeamId = '';
  bool _open = false;
  bool _chatVisited = false;
  late WorkspaceAssistantConversation _conversation;

  @override
  void initState() {
    super.initState();
    _conversation = widget.conversation ?? WorkspaceAssistantConversation();
    if (widget.activeTeamId != null &&
        _conversation.topics.length == 1 &&
        _conversation.messages.isEmpty &&
        _conversation.projectDraftId == null) {
      _conversation.setActiveTopicTeam(widget.activeTeamId);
    }
    _conversation.addListener(_onConversationChanged);
  }

  @override
  void didUpdateWidget(covariant WorkspacePlanningAssistant oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversation != widget.conversation) {
      _conversation.removeListener(_onConversationChanged);
      _conversation = widget.conversation ?? WorkspaceAssistantConversation();
      _conversation.addListener(_onConversationChanged);
    }
  }

  @override
  void dispose() {
    _conversation.removeListener(_onConversationChanged);
    super.dispose();
  }

  void _onConversationChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _persistConversation() async {
    final userId = _conversation.persistenceUserId;
    if (userId == null) return;
    try {
      await widget.api.saveWorkspaceAssistantConversation(
        userId,
        _conversation.toJson(),
      );
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Nie udało się zapisać tematów chatu: $error'),
          ),
        );
      }
    }
  }

  void _createTopic() {
    FocusScope.of(context).unfocus();
    final topicId = _conversation.createTopic();
    if (topicId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Osiągnięto limit ${WorkspaceAssistantConversation.maxTopics} tematów chatu.',
          ),
        ),
      );
      return;
    }
    unawaited(_persistConversation());
  }

  Future<void> _restoreSelectedTopicProjectDraft() async {
    final projectId = _conversation.projectDraftId;
    if (projectId == null ||
        _conversation.projectDraft != null ||
        widget.onRestoreProjectDraft == null) {
      return;
    }
    await widget.onRestoreProjectDraft!(projectId);
  }

  Future<void> _deleteTopic(WorkspaceAssistantTopic topic) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usuń temat chatu?'),
        content: Text(
          'Historia „${topic.title}” zostanie usunięta z chatu. '
          'Zapisany szkic projektu nie zostanie usunięty.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Usuń temat'),
          ),
        ],
      ),
    );
    if (remove != true || !mounted) return;
    _conversation.deleteTopic(topic.id);
    await _persistConversation();
  }

  Future<void> _chooseTeamForActiveTopic() async {
    if (widget.teams.isEmpty) return;
    final teamId = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Wybierz zespół do Road Mapy'),
        children: [
          for (final team in widget.teams)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, team.id),
              child: Text(team.name),
            ),
        ],
      ),
    );
    if (teamId == null || !mounted) return;
    _conversation.setActiveTopicTeam(teamId);
    await _persistConversation();
  }

  @override
  Widget build(BuildContext context) {
    final teams = widget.teams;
    final conversation = _conversation;
    final topic = conversation.activeTopic;
    final selectedTeam = teams
        .where((team) => team.id == topic.teamId)
        .firstOrNull;
    final controlsEnabled = !conversation.botDriving;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = min(560.0, max(0.0, constraints.maxWidth - 24));
        final height = min(680.0, max(0.0, constraints.maxHeight - 92));
        final sidebarWidth = min(132.0, max(100.0, width * .25));
        return Stack(
          children: [
            if (_open || _chatVisited)
              Positioned(
                right: 12,
                bottom: 80,
                width: width,
                height: height,
                child: Offstage(
                  offstage: !_open,
                  child: Material(
                    elevation: 16,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    color: Theme.of(context).colorScheme.surface,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.auto_awesome),
                          title: const Text('Asystent Copilot Control Center'),
                          trailing: IconButton(
                            tooltip: 'Zamknij chat',
                            onPressed: () {
                              FocusScope.of(context).unfocus();
                              setState(() => _open = false);
                            },
                            icon: const Icon(Icons.close),
                          ),
                        ),
                        Expanded(
                          child: Row(
                            children: [
                              SizedBox(
                                width: sidebarWidth,
                                child: WorkspaceAssistantTopicSidebar(
                                  conversation: conversation,
                                  onCreate: controlsEnabled
                                      ? _createTopic
                                      : null,
                                  onDelete: controlsEnabled
                                      ? (item) => unawaited(_deleteTopic(item))
                                      : null,
                                  onSelect: controlsEnabled
                                      ? (item) {
                                          FocusScope.of(context).unfocus();
                                          conversation.selectTopic(item.id);
                                          unawaited(
                                            _restoreSelectedTopicProjectDraft(),
                                          );
                                          unawaited(_persistConversation());
                                        }
                                      : null,
                                ),
                              ),
                              const VerticalDivider(width: 1),
                              Expanded(
                                child: Column(
                                  children: [
                                    if (teams.isNotEmpty &&
                                        topic.document == null)
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          10,
                                          4,
                                          10,
                                          0,
                                        ),
                                        child: DropdownButtonFormField<String>(
                                          key: ValueKey(
                                            'assistant-topic-team-${topic.id}',
                                          ),
                                          initialValue:
                                              topic.teamId ?? _noTeamId,
                                          isExpanded: true,
                                          decoration: const InputDecoration(
                                            labelText: 'Zespół dla tematu',
                                            isDense: true,
                                          ),
                                          items: [
                                            const DropdownMenuItem(
                                              value: _noTeamId,
                                              child: Text('Bez zespołu'),
                                            ),
                                            for (final team in teams)
                                              DropdownMenuItem(
                                                value: team.id,
                                                child: Text(
                                                  team.name,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                          ],
                                          onChanged: !controlsEnabled
                                              ? null
                                              : (id) {
                                                  FocusScope.of(context)
                                                      .unfocus();
                                                  conversation
                                                      .setActiveTopicTeam(
                                                        id == _noTeamId
                                                            ? null
                                                            : id,
                                                      );
                                                  unawaited(
                                                    _persistConversation(),
                                                  );
                                                },
                                        ),
                                      ),
                                    Expanded(
                                      child: topic.document != null
                                          ? Column(
                                              children: [
                                                Expanded(
                                                  child: ListView(
                                                    padding:
                                                        const EdgeInsets.all(
                                                          12,
                                                        ),
                                                    children: [
                                                      for (final message
                                                          in topic
                                                              .messages) ...[
                                                        workspaceConversationBubble(
                                                          context,
                                                          text:
                                                              message.question,
                                                          user: true,
                                                        ),
                                                        workspaceConversationBubble(
                                                          context,
                                                          text: message.answer,
                                                          user: false,
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                                const Padding(
                                                  padding: EdgeInsets.all(12),
                                                  child: Text(
                                                    'Aby wysłać wiadomość, otwórz powiązany dokument w generatorze.',
                                                  ),
                                                ),
                                              ],
                                            )
                                          : selectedTeam == null &&
                                                topic.teamId != null
                                          ? const Center(
                                              child: Padding(
                                                padding: EdgeInsets.all(16),
                                                child: Text(
                                                  'Wybrany zespół jest niedostępny. Wybierz inny zespół dla tego tematu.',
                                                  textAlign: TextAlign.center,
                                                ),
                                              ),
                                            )
                                          : selectedTeam == null
                                          ? _StandaloneAssistantChat(
                                              key: const ValueKey(
                                                'workspace-general-chat',
                                              ),
                                              api: widget.api,
                                              accounts: widget.accounts,
                                              teams: widget.teams,
                                              roles: widget.roles,
                                              conversation: conversation,
                                              onProjectCreated:
                                                  widget.onProjectCreated,
                                              onChooseTeam:
                                                  _chooseTeamForActiveTopic,
                                            )
                                          : _AnalysisDialog(
                                              key: ValueKey(
                                                'assistant-topic-chat-${topic.id}',
                                              ),
                                              api: widget.api,
                                              teamId: selectedTeam.id,
                                              projectId: selectedTeam.projectId,
                                              onChanged: widget.onChanged,
                                              chatMode: true,
                                              conversation: conversation,
                                              topicId: topic.id,
                                            ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 12, top: 72),
                child: FloatingActionButton.small(
                  key: const ValueKey('workspace-ai-chat-bubble'),
                  heroTag: 'workspace-planning-assistant',
                  tooltip: _open
                      ? 'Zminimalizuj chat'
                      : 'Otwórz chat z asystentem',
                  onPressed: () {
                    if (_open) FocusScope.of(context).unfocus();
                    setState(() {
                      _open = !_open;
                      _chatVisited = true;
                    });
                  },
                  child: Icon(
                    _open
                        ? Icons.keyboard_arrow_down
                        : Icons.chat_bubble_outline,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

Future<void> showWorkspaceAnalysis(
  BuildContext context, {
  required ApiClient api,
  required String teamId,
  required VoidCallback onChanged,
  String? projectId,
  String? scopeMilestoneId,
  String? scopeTitle,
  bool assignmentOnly = false,
}) => showDialog<void>(
  context: context,
  builder: (context) => _AnalysisDialog(
    api: api,
    teamId: teamId,
    onChanged: onChanged,
    projectId: projectId,
    scopeMilestoneId: scopeMilestoneId,
    scopeTitle: scopeTitle,
    assignmentOnly: assignmentOnly,
  ),
);

bool _active(WorkspaceAnalysis job) =>
    job.status == 'QUEUED' || job.status == 'RUNNING';

Widget workspaceConversationBubble(
  BuildContext context, {
  required String text,
  required bool user,
  Key? key,
}) {
  final colors = Theme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final background = user
      ? colors.primaryContainer
      : colors.surfaceContainerHighest;
  return Align(
    key: key,
    alignment: user ? Alignment.centerRight : Alignment.centerLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(user ? 18 : 6),
            topRight: Radius.circular(user ? 6 : 18),
            bottomLeft: const Radius.circular(18),
            bottomRight: const Radius.circular(18),
          ),
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: .45),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 12,
                  backgroundColor: user
                      ? colors.primary
                      : colors.secondaryContainer,
                  child: Icon(
                    user ? Icons.person_outline : Icons.auto_awesome,
                    size: 15,
                    color: user
                        ? colors.onPrimary
                        : colors.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  user ? 'Ty' : 'Asystent',
                  style: textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SelectableText(
              text,
              style: textTheme.bodyMedium?.copyWith(height: 1.45),
            ),
          ],
        ),
      ),
    ),
  );
}

String _requestKey() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class _AnalysisDialog extends StatefulWidget {
  const _AnalysisDialog({
    required this.api,
    required this.teamId,
    required this.onChanged,
    this.projectId,
    this.scopeMilestoneId,
    this.scopeTitle,
    this.assignmentOnly = false,
    this.chatMode = false,
    this.conversation,
    this.topicId,
    super.key,
  });
  final ApiClient api;
  final String teamId;
  final VoidCallback onChanged;
  final String? projectId, scopeMilestoneId, scopeTitle;
  final bool assignmentOnly;
  final bool chatMode;
  final WorkspaceAssistantConversation? conversation;
  final String? topicId;

  @override
  State<_AnalysisDialog> createState() => _AnalysisDialogState();
}

class _StandaloneAssistantChat extends StatefulWidget {
  const _StandaloneAssistantChat({
    required this.api,
    required this.accounts,
    this.teams = const [],
    this.roles = const [],
    this.conversation,
    this.onProjectCreated,
    this.onChooseTeam,
    super.key,
  });

  final ApiClient api;
  final List<WorkspaceAccount> accounts;
  final List<WorkspaceTeam> teams;
  final List<WorkspaceRole> roles;
  final WorkspaceAssistantConversation? conversation;
  final Future<void> Function(WorkspaceProjectDraft draft)? onProjectCreated;
  final Future<void> Function()? onChooseTeam;

  @override
  State<_StandaloneAssistantChat> createState() =>
      _StandaloneAssistantChatState();
}

class _StandaloneAssistantChatState extends State<_StandaloneAssistantChat> {
  final _message = TextEditingController();
  final _conversationScroll = ScrollController();
  final _localMessages = <WorkspaceAssistantMessage>[];
  List<WorkspaceAssistantMessage> get _messages =>
      widget.conversation?.messages ?? _localMessages;
  bool _projectMode = false;
  bool _projectEditMode = false;
  bool _awaitingRepository = false;
  WorkspaceRepositorySelection? _repository;
  String? _projectPrompt;
  String? _projectDraftId;
  WorkspaceProjectDraft? _pendingProjectDraft;
  Map<String, dynamic>? _pendingProjectSurvey;
  String? _pendingProjectPrompt;
  String? _documentScope;
  String? _targetDate;
  String? _lastTopicId;
  bool _sending = false;
  String? _error;

  bool get _botControlActive => widget.conversation?.botDriving ?? true;

  void _updateBotActivity(String activity, {bool driving = true}) {
    widget.conversation?.updateBotActivity(activity, driving: driving);
  }

  @override
  void initState() {
    super.initState();
    widget.conversation?.addListener(_onConversationChanged);
    _restoreFlowFromConversation();
  }

  @override
  void didUpdateWidget(covariant _StandaloneAssistantChat oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversation != widget.conversation) {
      oldWidget.conversation?.removeListener(_onConversationChanged);
      widget.conversation?.addListener(_onConversationChanged);
      _restoreFlowFromConversation();
    }
  }

  @override
  void dispose() {
    widget.conversation?.removeListener(_onConversationChanged);
    _message.dispose();
    _conversationScroll.dispose();
    super.dispose();
  }

  void _restoreFlowFromConversation() {
    final conversation = widget.conversation;
    if (conversation == null) return;
    final topicId = conversation.activeTopic.id;
    if (_lastTopicId != null && _lastTopicId != topicId) {
      _message.clear();
    }
    _lastTopicId = topicId;
    _projectMode = conversation.projectMode;
    _awaitingRepository = conversation.awaitingRepository;
    _projectPrompt = conversation.projectPrompt;
    _projectDraftId = conversation.projectDraftId;
    _repository = conversation.repositorySelection;
    _documentScope = conversation.selectedDocumentScope;
    _targetDate = conversation.targetDate;
    _pendingProjectDraft = conversation.awaitingDocumentSetup
        ? conversation.projectDraft
        : null;
    _pendingProjectSurvey = conversation.awaitingDocumentSetup
        ? conversation.survey
        : null;
    _pendingProjectPrompt = conversation.awaitingDocumentSetup
        ? conversation.originalPrompt
        : null;
  }

  void _onConversationChanged() {
    if (!mounted) return;
    setState(_restoreFlowFromConversation);
  }

  void _syncProjectFlow() {
    widget.conversation?.updateProjectFlow(
      projectMode: _projectMode,
      awaitingRepository: _awaitingRepository,
      awaitingDocumentSetup: _pendingProjectDraft != null,
      projectPrompt: _projectPrompt,
      projectDraftId: _projectDraftId,
      repositorySelection: _repository,
      selectedDocumentScope: _documentScope,
      targetDate: _targetDate,
    );
  }

  void _scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_conversationScroll.hasClients) return;
      _conversationScroll.jumpTo(_conversationScroll.position.maxScrollExtent);
    });
  }

  Map<String, dynamic> _teamContext() => {
    'teams': [
      for (final team
          in widget.teams.where((team) => team.projectId == null).take(50))
        {
          'id': team.id,
          'name': team.name,
          'description': team.description.substring(
            0,
            min(500, team.description.length),
          ),
        },
    ],
    'bots': [
      for (final role
          in widget.roles
              .where(
                (role) =>
                    role.template?['_unavailable'] != true &&
                    role.template?['_sourceDeleted'] != true,
              )
              .take(100))
        {
          'id': role.id,
          'name': role.name,
          'description': role.description.substring(
            0,
            min(500, role.description.length),
          ),
          'role': role.role.substring(0, min(200, role.role.length)),
        },
    ],
  };

  Map<String, dynamic> _parseTeamRecommendation(Object? value) {
    if (value is! Map) {
      throw const FormatException('Asystent nie zwrócił rekomendacji zespołu.');
    }
    final recommendation = Map<String, dynamic>.from(value);
    final existingTeamId = recommendation['existingTeamId'];
    final botIds = recommendation['botIds'];
    if ((existingTeamId != null &&
            (existingTeamId is! String ||
                !widget.teams.any(
                  (team) => team.id == existingTeamId && team.projectId == null,
                ))) ||
        botIds is! List ||
        botIds.length > 19 ||
        botIds.any(
          (id) =>
              id is! String ||
              !widget.roles.any(
                (role) =>
                    role.id == id &&
                    role.template?['_unavailable'] != true &&
                    role.template?['_sourceDeleted'] != true,
              ),
        ) ||
        botIds.toSet().length != botIds.length ||
        recommendation['proposedTeamName'] is! String ||
        recommendation['proposedTeamDescription'] is! String ||
        recommendation['rationale'] is! String) {
      throw const FormatException(
        'Asystent zwrócił rekomendację spoza dostępnych zespołów lub botów.',
      );
    }
    return recommendation;
  }

  Future<void> _persistAssistantConversation() async {
    final conversation = widget.conversation;
    if (conversation == null) return;
    final userId = conversation.persistenceUserId;
    if (userId != null) {
      await widget.api.saveWorkspaceAssistantConversation(
        userId,
        conversation.toJson(),
      );
    }
    final projectId =
        conversation.projectDraft?.id ?? conversation.projectDraftId;
    if (projectId == null) return;
    final savedDraft = await widget.api.readProjectBriefDraft(projectId);
    if (savedDraft == null) return;
    await widget.api.saveProjectBriefDraft(projectId, {
      ...savedDraft,
      'assistantConversation': conversation.toJson(),
    });
  }

  Future<void> _persistConversationWithFeedback() async {
    try {
      await _persistAssistantConversation();
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się zapisać rozmowy: $error');
      }
    }
  }

  void _startProjectMode() {
    setState(() {
      _projectMode = true;
      _projectEditMode = false;
      _awaitingRepository = false;
      _projectPrompt = null;
      _repository = null;
      _projectDraftId = null;
      _pendingProjectDraft = null;
      _pendingProjectSurvey = null;
      _pendingProjectPrompt = null;
      _documentScope = null;
      _targetDate = null;
      _error = null;
    });
    widget.conversation?.beginProjectCreation();
    widget.conversation?.setActiveTopicTitle('Nowy projekt');
    unawaited(_persistConversationWithFeedback());
  }

  Future<void> _send() async {
    final question = _message.text.trim();
    if (_sending ||
        question.isEmpty ||
        widget.conversation?.activeTopic.document != null) {
      return;
    }
    widget.conversation?.setTopicTitleFromPrompt(question);
    if (_projectMode) {
      if (question.length < 10) {
        setState(() => _error = 'Opisz projekt w co najmniej 10 znakach.');
        return;
      }
      setState(() {
        _projectPrompt = question;
        _awaitingRepository = true;
        _repository = null;
        _messages.add((
          question: question,
          answer: 'Wybierz główne konto GitHub i wspólne repozytorium. Po wysłaniu wyboru przygotuję nazwę, opisy i odpowiedzi ankiety jako jedną spójną propozycję.',
        ));
        _message.clear();
        _error = null;
      });
      _syncProjectFlow();
      await _persistConversationWithFeedback();
      return;
    }
    if (_projectEditMode) {
      if (question.length < 10) {
        setState(() => _error = 'Opisz poprawkę w co najmniej 10 znakach.');
        return;
      }
      await _reviseProjectFromChat(question);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    widget.conversation?.setChatBusy(true);
    final topicId = widget.conversation?.activeTopic.id;
    try {
      final response = await widget.api.request(
        '/workspace/assistant/chat',
        method: 'POST',
        data: {
          'message': question,
          'requestKey': _requestKey(),
          'history': [
            for (final item in _messages.skip(
              _messages.length > 6 ? _messages.length - 6 : 0,
            ))
              {
                'question': item.question.length > 500
                    ? item.question.substring(0, 500)
                    : item.question,
                'answer': item.answer.length > 500
                    ? item.answer.substring(0, 500)
                    : item.answer,
              },
          ],
        },
      );
      final answer = response['answer'];
      if (answer is! String || response['actionRequired'] is! bool) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Asystent nie zwrócił prawidłowej odpowiedzi.',
        );
      }
      var reply = response['actionRequired'] == true
          ? '$answer\n\nAby zlecić zmianę Road Mapy, wybierz zespół AI u góry. '
                'Pozostałe zmiany wykonasz w odpowiedniej sekcji aplikacji.'
          : answer;
      final chargedTokens = response['chargedTokens'];
      if (chargedTokens is num && chargedTokens > 0) {
        reply += '\nKoszt: ${formatTokenAmount(chargedTokens)} tokenów.';
      }
      if (!mounted) return;
      if (topicId != null) {
        widget.conversation?.addMessageToTopic(topicId, (
          question: question,
          answer: reply,
        ));
      } else {
        _messages.add((question: question, answer: reply));
      }
      setState(_message.clear);
      await _persistAssistantConversation();
      _scrollToLatest();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      widget.conversation?.setChatBusy(false);
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _reviseProjectFromChat(String question) async {
    final conversation = widget.conversation;
    final draft = conversation?.projectDraft;
    final currentSurvey = conversation?.survey;
    if (conversation == null || draft == null || currentSurvey == null) {
      setState(() => _error = 'Brakuje zapisanej ankiety do poprawienia.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    conversation.setChatBusy(true);
    try {
      final savedDraft = await widget.api.readProjectBriefDraft(draft.id);
      final suggestion = await widget.api.suggestProjectBriefSurvey(
        projectId: draft.id,
        requestKey: _requestKey(),
        prompt:
            'Pierwotna wizja projektu: ${conversation.originalPrompt ?? draft.brief}\n\n'
            'Poprawki użytkownika do spójnego projektu i ankiety: $question',
        survey: currentSurvey,
        teamContext: _teamContext(),
        onTokenQuote: widget.api.confirmTokenQuote,
      );
      final rawProject = suggestion['project'];
      final rawSurvey = suggestion['survey'];
      if (rawProject is! Map || rawSurvey is! Map) {
        throw const FormatException(
          'Asystent nie zwrócił poprawionej ankiety projektu.',
        );
      }
      final project = Map<String, dynamic>.from(rawProject);
      final survey = Map<String, dynamic>.from(rawSurvey);
      final teamRecommendation = widget.teams.isEmpty && widget.roles.isEmpty
          ? conversation.teamRecommendation
          : _parseTeamRecommendation(suggestion['teamRecommendation']);
      String requiredString(String key) {
        final value = project[key];
        if (value is! String || value.trim().isEmpty) {
          throw FormatException('Asystent nie zwrócił pola projektu: $key.');
        }
        return value.trim();
      }

      final name = requiredString('name');
      final description = requiredString('description');
      final brief = requiredString('brief');
      final referenceImageIds = currentSurvey['referenceImageIds'];
      if (referenceImageIds is List) {
        survey['referenceImageIds'] = referenceImageIds;
      }
      final targetDate = conversation.targetDate;
      if (targetDate != null) survey['targetDate'] = targetDate;
      await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(draft.id)}',
        method: 'PATCH',
        data: {
          'name': name,
          'projectType': 'APPLICATION_CREATION',
          'description': description,
          'brief': brief,
        },
      );
      final updatedDraft = (
        id: draft.id,
        name: name,
        projectType: draft.projectType,
        description: description,
        repository: draft.repository,
        mainGithubAccountId: draft.mainGithubAccountId,
        brief: brief,
        repositoryContext: draft.repositoryContext,
        teamId: draft.teamId,
        teamTemplateId: draft.teamTemplateId,
        files: draft.files,
        taskCount: draft.taskCount,
        tasks: draft.tasks,
      );
      conversation.updateProject(
        draft: updatedDraft,
        survey: survey,
        originalPrompt: conversation.originalPrompt ?? draft.brief,
        documentScope: conversation.documentScope,
        targetDate: targetDate,
        teamRecommendation: teamRecommendation,
      );
      final assumptions = suggestion['assumptions'] is List
          ? (suggestion['assumptions']! as List).whereType<String>().toList()
          : const <String>[];
      final answer = StringBuffer(
        'Zapisałem poprawki w szkicu „$name” i zaktualizowałem ankietę.',
      );
      if (assumptions.isNotEmpty) {
        answer
          ..write('\n\nZałożenia do potwierdzenia:')
          ..writeAll(assumptions.map((item) => '\n• $item'));
      }
      final cost = suggestion['chargedTokens'];
      if (cost is num && cost > 0) {
        answer.write('\n\nKoszt: ${formatTokenAmount(cost)} tokenów.');
      }
      if (!mounted) return;
      setState(() {
        _messages.add((question: question, answer: answer.toString()));
        _message.clear();
      });
      await widget.api.saveProjectBriefDraft(draft.id, {
        'mode': conversation.documentScope,
        'referenceImages': savedDraft?['referenceImages'] is List
            ? savedDraft!['referenceImages']
            : const <Map<String, String>>[],
        'survey': survey,
        'step': savedDraft?['step'] ?? 0,
        'assistantConversation': conversation.toJson(),
      });
      _scrollToLatest();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      conversation.setChatBusy(false);
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickTargetDate() async {
    final today = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: today,
      firstDate: DateTime(today.year, today.month, today.day),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    setState(() {
      _targetDate =
          '${date.year.toString().padLeft(4, '0')}-'
          '${date.month.toString().padLeft(2, '0')}-'
          '${date.day.toString().padLeft(2, '0')}';
    });
    _syncProjectFlow();
    await _persistConversationWithFeedback();
  }

  Widget _repositorySelectionControls() => Column(
    key: const ValueKey('assistant-repository-selection'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 10),
      WorkspaceRepositoryPicker(
        key: ValueKey('assistant-repository-${_projectDraftId ?? 'new'}'),
        api: widget.api,
        accounts: widget.accounts,
        initialSelection: _repository,
        enabled: !_sending && _projectDraftId == null,
        onChanged: (selection) {
          setState(() => _repository = selection);
          _syncProjectFlow();
          unawaited(_persistConversationWithFeedback());
        },
      ),
      const SizedBox(height: 8),
      FilledButton.icon(
        key: const ValueKey('submit-project-repository'),
        onPressed: _sending || _repository == null
            ? null
            : _createProjectFromPrompt,
        icon: _sending
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.send),
        label: Text(
          _sending
              ? 'Przygotowuję projekt…'
              : _projectDraftId == null
              ? 'Wyślij wybór i utwórz projekt'
              : 'Ponów przygotowanie projektu',
        ),
      ),
    ],
  );

  Future<void> _continueProjectSetup() async {
    final draft = _pendingProjectDraft;
    final survey = _pendingProjectSurvey;
    final scope = _documentScope;
    final targetDate = _targetDate;
    if (_sending ||
        draft == null ||
        survey == null ||
        scope == null ||
        targetDate == null) {
      return;
    }
    final callback = widget.onProjectCreated;
    if (callback == null) {
      setState(() {
        _error =
            'Projekt jest zapisany, ale kreator projektu jest niedostępny.';
      });
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    _updateBotActivity('Analizuję termin i przygotowuję materiały projektu.');
    try {
      final brief = draft.brief.length > 4500
          ? '${draft.brief.substring(0, 4500)}…'
          : draft.brief;
      final assessmentResponse = await widget.api.suggestProjectBriefSurvey(
        projectId: draft.id,
        requestKey: _requestKey(),
        prompt: [
          '[SCHEDULE_ASSESSMENT]',
          'Projekt: ${draft.name}',
          'Zakres dokumentacji: $scope',
          'Docelowa data: $targetDate',
          'Brief projektu:\n$brief',
        ].join('\n'),
        survey: survey,
        teamContext: _teamContext(),
        generateReferenceImages: true,
        onTokenQuote: widget.api.confirmTokenQuote,
      );
      if (!_botControlActive) return;
      final rawAssessment = assessmentResponse['scheduleAssessment'];
      if (rawAssessment is! Map ||
          rawAssessment['feasible'] is! bool ||
          rawAssessment['complexity'] is! String ||
          rawAssessment['rationale'] is! String) {
        throw const FormatException(
          'AI nie zwróciło prawidłowej oceny wykonalności terminu.',
        );
      }
      final feasible = rawAssessment['feasible']! as bool;
      final complexity = rawAssessment['complexity']! as String;
      final rationale = rawAssessment['rationale']! as String;
      final suggestedDate = rawAssessment['suggestedDate'];
      final parsedSuggestedDate = suggestedDate is String
          ? DateTime.tryParse(suggestedDate)
          : null;
      if (!{'low', 'medium', 'high'}.contains(complexity) ||
          rationale.trim().length < 20 ||
          (suggestedDate != null &&
              (suggestedDate is! String ||
                  parsedSuggestedDate == null ||
                  parsedSuggestedDate.toIso8601String().substring(0, 10) !=
                      suggestedDate ||
                  suggestedDate.compareTo(targetDate) <= 0))) {
        throw const FormatException(
          'AI zwróciło nieprawidłowe szczegóły oceny terminu.',
        );
      }
      final assessmentText = StringBuffer(
        'Ocena terminu $targetDate: ${feasible ? 'realny' : 'zbyt krótki'} '
        '(złożoność: $complexity).\n$rationale',
      );
      if (!feasible) {
        if (suggestedDate is! String) {
          throw const FormatException(
            'AI odrzuciło termin bez podania realistycznej daty.',
          );
        }
        assessmentText.write(
          '\n\nProponowany późniejszy termin: $suggestedDate.',
        );
        final cost = assessmentResponse['chargedTokens'];
        if (cost is num && cost > 0) {
          assessmentText.write(
            '\nKoszt oceny: ${formatTokenAmount(cost)} tokenów.',
          );
        }
        if (!mounted) return;
        setState(() {
          _messages.add((
            question: 'Oceń termin $targetDate dla zakresu $scope.',
            answer: assessmentText.toString(),
          ));
          _targetDate = null;
        });
        _updateBotActivity(
          'Termin wymaga korekty. Sprawdź propozycję i wybierz nową datę.',
          driving: false,
        );
        _syncProjectFlow();
        await _persistAssistantConversation();
        _scrollToLatest();
        return;
      }
      if (suggestedDate != null) {
        throw const FormatException(
          'AI zwróciło sugerowaną zmianę mimo zaakceptowanego terminu.',
        );
      }
      final rawReferenceImages = assessmentResponse['referenceImages'];
      if (rawReferenceImages is! List || rawReferenceImages.length != 3) {
        throw const FormatException(
          'AI nie zwróciło dokładnie trzech obrazów referencyjnych.',
        );
      }
      final referenceImages = rawReferenceImages.map((item) {
        if (item is! Map ||
            item['id'] is! String ||
            item['filename'] is! String) {
          throw const FormatException(
            'AI zwróciło nieprawidłowy obraz referencyjny.',
          );
        }
        return {
          'id': item['id']! as String,
          'filename': item['filename']! as String,
        };
      }).toList();
      final referenceImageIds = referenceImages
          .map((image) => image['id']!)
          .toSet();
      if (referenceImageIds.length != 3) {
        throw const FormatException(
          'Obrazy referencyjne muszą mieć unikalne identyfikatory.',
        );
      }
      final assessmentCost = assessmentResponse['chargedTokens'];
      if (assessmentCost is num && assessmentCost > 0) {
        assessmentText.write(
          '\nKoszt oceny i trzech referencji: ${formatTokenAmount(assessmentCost)} tokenów.',
        );
      }
      assessmentText.write(
        '\n\nWygenerowałem i zapisałem 3 obrazy referencyjne 2048×2048.',
      );
      final datedSurvey = {
        ...survey,
        'targetDate': targetDate,
        'referenceImageIds': referenceImageIds.toList(),
      };
      _updateBotActivity('Zapisuję termin i trzy obrazy referencyjne.');
      await widget.api.saveProjectBriefDraft(draft.id, {
        'mode': scope,
        'referenceImages': referenceImages,
        'survey': datedSurvey,
        'step': 0,
      });
      if (!_botControlActive) return;
      widget.conversation?.updateProject(
        draft: draft,
        survey: datedSurvey,
        originalPrompt: _pendingProjectPrompt ?? draft.brief,
        documentScope: scope,
        targetDate: targetDate,
      );
      _messages.add((
        question: 'Oceń termin $targetDate dla zakresu $scope.',
        answer: assessmentText.toString(),
      ));
      widget.conversation?.updateProjectFlow(
        projectMode: false,
        awaitingRepository: false,
        awaitingDocumentSetup: false,
        projectPrompt: _pendingProjectPrompt ?? draft.brief,
        projectDraftId: draft.id,
        repositorySelection: _repository,
        selectedDocumentScope: scope,
        targetDate: targetDate,
      );
      await _persistAssistantConversation();
      _updateBotActivity(
        'Przechodzę do generatora dokumentacji.',
        driving: false,
      );
      await callback(draft);
      if (!mounted) return;
      setState(() {
        _pendingProjectDraft = null;
        _pendingProjectSurvey = null;
        _pendingProjectPrompt = null;
        _documentScope = null;
        _targetDate = null;
      });
      _scrollToLatest();
    } on Exception catch (error) {
      if (_botControlActive) {
        _updateBotActivity(
          'Nie udało się dokończyć przygotowania.',
          driving: false,
        );
      }
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _createProjectFromPrompt() async {
    final prompt = _projectPrompt;
    final selection = _repository;
    if (_sending || prompt == null || selection == null) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    _updateBotActivity('Przechodzę do zakładki Projekty i tworzę szkic.');
    _syncProjectFlow();
    await _persistConversationWithFeedback();
    try {
      var projectId = _projectDraftId;
      if (projectId == null) {
        _updateBotActivity('Tworzę szkic i łączę go z wybranym repozytorium.');
        final created = await widget.api.createWorkspaceProjectDraft(
          name: 'Szkic projektu AI',
          description: 'Szkic przygotowywany na podstawie promptu.',
          brief: prompt,
          githubAccountId: selection.accountId,
          repository: selection.repository,
        );
        final rawProject = created['project'];
        if (rawProject is! Map ||
            rawProject['id'] is! String ||
            (rawProject['id'] as String).isEmpty) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Serwer nie potwierdził utworzenia szkicu projektu.',
          );
        }
        projectId = rawProject['id']! as String;
        if (mounted) setState(() => _projectDraftId = projectId);
        _syncProjectFlow();
        if (!_botControlActive) return;
      }

      _updateBotActivity('Zapisuję rozmowę i stan projektu.');
      await widget.api.saveProjectBriefDraft(projectId, {
        'mode': 'basic',
        'referenceImages': const <Map<String, String>>[],
        'survey': const <String, dynamic>{},
        'step': 0,
        if (widget.conversation != null)
          'assistantConversation': widget.conversation!.toJson(),
      });
      if (!_botControlActive) return;
      _updateBotActivity(
        'Analizuję prompt i przygotowuję nazwę, opisy oraz odpowiedzi ankiety.',
      );
      final suggestion = await widget.api.suggestProjectBriefSurvey(
        projectId: projectId,
        requestKey: _requestKey(),
        prompt: prompt,
        survey: const {},
        teamContext: _teamContext(),
        onTokenQuote: widget.api.confirmTokenQuote,
      );
      if (!_botControlActive) return;
      final rawProject = suggestion['project'];
      final rawSurvey = suggestion['survey'];
      if (rawProject is! Map || rawSurvey is! Map) {
        throw const FormatException(
          'Asystent nie zwrócił pełnego opisu projektu i ankiety.',
        );
      }
      final project = Map<String, dynamic>.from(rawProject);
      final survey = Map<String, dynamic>.from(rawSurvey);
      final teamRecommendation = _parseTeamRecommendation(
        suggestion['teamRecommendation'],
      );
      String requiredString(String key) {
        final value = project[key];
        if (value is! String || value.trim().isEmpty) {
          throw FormatException('Asystent nie zwrócił pola projektu: $key.');
        }
        return value.trim();
      }

      final name = requiredString('name');
      final description = requiredString('description');
      final brief = requiredString('brief');
      _updateBotActivity('Zapisuję nazwę, opisy i odpowiedzi ankiety.');
      await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(projectId)}',
        method: 'PATCH',
        data: {
          'name': name,
          'projectType': 'APPLICATION_CREATION',
          'description': description,
          'brief': brief,
        },
      );
      if (!_botControlActive) return;
      await widget.api.saveProjectBriefDraft(projectId, {
        'mode': 'basic',
        'referenceImages': const <Map<String, String>>[],
        'survey': survey,
        'step': 0,
        if (widget.conversation != null)
          'assistantConversation': widget.conversation!.toJson(),
      });
      if (!_botControlActive) return;

      final draft = (
        id: projectId,
        name: name,
        projectType: 'APPLICATION_CREATION',
        description: description,
        repository: selection.repository,
        mainGithubAccountId: selection.accountId,
        brief: brief,
        repositoryContext: '',
        teamId: null,
        teamTemplateId: null,
        files: const <WorkspaceFile>[],
        taskCount: 0,
        tasks: const <WorkspaceTask>[],
      );
      widget.conversation?.updateProject(
        draft: draft,
        survey: survey,
        originalPrompt: prompt,
        documentScope: 'basic',
        targetDate: null,
        teamRecommendation: teamRecommendation,
      );
      await widget.api.saveProjectBriefDraft(projectId, {
        'mode': 'basic',
        'referenceImages': const <Map<String, String>>[],
        'survey': survey,
        'step': 0,
        if (widget.conversation != null)
          'assistantConversation': widget.conversation!.toJson(),
      });
      final assumptions = suggestion['assumptions'] is List
          ? (suggestion['assumptions']! as List).whereType<String>().toList()
          : const <String>[];
      final cost = suggestion['chargedTokens'];
      final accountLogin =
          widget.accounts
              .where((account) => account.id == selection.accountId)
              .map((account) => account.login)
              .firstOrNull ??
          selection.accountId;
      final completion = StringBuffer(
        'Projekt „$name” jest gotowy do przejrzenia. Uzupełniłem krótki opis, brief dla botów i ankietę; repozytorium: ${selection.repository}.',
      );
      if (assumptions.isNotEmpty) {
        completion
          ..write('\n\nZałożenia do potwierdzenia:')
          ..writeAll(assumptions.map((item) => '\n• $item'));
      }
      final teamRecommendationWarning = suggestion['teamRecommendationWarning'];
      if (teamRecommendationWarning is String &&
          teamRecommendationWarning.isNotEmpty) {
        completion.write('\n\nUwaga: $teamRecommendationWarning');
      }
      if (cost is num && cost > 0) {
        completion.write('\n\nKoszt: ${formatTokenAmount(cost)} tokenów.');
      }
      if (!mounted) return;
      setState(() {
        _messages.add((
          question: 'Konto @$accountLogin · ${selection.repository}',
          answer: completion.toString(),
        ));
        _pendingProjectDraft = draft;
        _pendingProjectSurvey = survey;
        _pendingProjectPrompt = prompt;
        _documentScope = null;
        _targetDate = null;
        _projectMode = false;
        _awaitingRepository = false;
        _projectPrompt = null;
      });
      if (widget.conversation != null) {
        widget.conversation!.awaitingDocumentSetup = true;
        widget.conversation!.selectedDocumentScope = null;
      }
      _syncProjectFlow();
      await _persistAssistantConversation();
      _updateBotActivity(
        'Propozycja projektu jest gotowa. Wybierz zakres dokumentacji i termin.',
        driving: false,
      );
      _scrollToLatest();
    } on Exception catch (error) {
      if (_botControlActive) {
        _updateBotActivity(
          'Nie udało się dokończyć przygotowania.',
          driving: false,
        );
      }
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: ListView(
          controller: _conversationScroll,
          padding: const EdgeInsets.all(12),
          children: [
            if (!_projectMode && _pendingProjectDraft == null)
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (widget.onProjectCreated != null)
                      OutlinedButton.icon(
                        key: const ValueKey('start-project-from-assistant'),
                        onPressed: _sending ? null : _startProjectMode,
                        icon: const Icon(Icons.create_new_folder_outlined),
                        label: const Text('Utwórz nowy projekt'),
                      ),
                    if (widget.onChooseTeam != null)
                      OutlinedButton.icon(
                        key: const ValueKey('assistant-action-roadmap'),
                        onPressed: _sending ? null : widget.onChooseTeam,
                        icon: const Icon(Icons.account_tree_outlined),
                        label: const Text('Przejdź do Road Mapy zespołu'),
                      ),
                  ],
                ),
              ),
            if (!_projectMode &&
                _pendingProjectDraft == null &&
                widget.onProjectCreated != null)
              const SizedBox(height: 12),
            if (!_projectMode) ...[
              workspaceConversationBubble(
                context,
                text: workspaceAssistantWelcome,
                user: false,
              ),
              const Text(
                'Pytania i odpowiedzi asystenta są zapisywane i mogą być przeglądane przez administratora; dostęp jest audytowany.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 12),
            ],
            if (_projectMode) ...[
              const Text(
                'Opisz projekt jednym promptem. Następnie wybierzesz konto GitHub i repozytorium z listy.',
              ),
            ],
            for (final entry in _messages.indexed) ...[
              workspaceConversationBubble(
                context,
                text: entry.$2.question,
                user: true,
              ),
              workspaceConversationBubble(
                context,
                text: entry.$2.answer,
                user: false,
              ),
              if (_projectMode &&
                  _awaitingRepository &&
                  entry.$1 == _messages.length - 1)
                _repositorySelectionControls(),
            ],
            if (_projectMode && _awaitingRepository && _messages.isEmpty) ...[
              _repositorySelectionControls(),
            ],
            if (_pendingProjectDraft != null) ...[
              const SizedBox(height: 12),
              const Text(
                'Wybierz zakres dokumentacji i docelową datę projektu.',
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final option in const {
                    'basic': 'Podstawowy',
                    'extended': 'Rozszerzony',
                    'complete': 'Kompletny',
                  }.entries)
                    ChoiceChip(
                      key: ValueKey('assistant-scope-${option.key}'),
                      label: Text(option.value),
                      selected: _documentScope == option.key,
                      onSelected: _sending
                          ? null
                          : (_) {
                              setState(() => _documentScope = option.key);
                              _syncProjectFlow();
                              unawaited(_persistConversationWithFeedback());
                            },
                    ),
                ],
              ),
              OutlinedButton.icon(
                key: const ValueKey('assistant-target-date'),
                onPressed: _sending ? null : _pickTargetDate,
                icon: const Icon(Icons.calendar_month_outlined),
                label: Text(
                  _targetDate == null
                      ? 'Wybierz docelową datę'
                      : 'Termin: $_targetDate',
                ),
              ),
              FilledButton.icon(
                key: const ValueKey('assistant-continue-project'),
                onPressed:
                    _sending || _documentScope == null || _targetDate == null
                    ? null
                    : _continueProjectSetup,
                icon: const Icon(Icons.arrow_forward),
                label: const Text('Oceń termin i przejdź dalej'),
              ),
            ],
            if (!_projectMode &&
                _pendingProjectDraft == null &&
                widget.conversation?.projectDraft != null)
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const ValueKey('toggle-project-chat-edits'),
                  onPressed: _sending
                      ? null
                      : () => setState(
                          () => _projectEditMode = !_projectEditMode,
                        ),
                  icon: Icon(
                    _projectEditMode ? Icons.done : Icons.edit_outlined,
                  ),
                  label: Text(
                    _projectEditMode
                        ? 'Zakończ poprawki projektu'
                        : 'Popraw ankietę i opis przez chat',
                  ),
                ),
              ),
            if (_sending) ...[
              workspaceConversationBubble(
                context,
                text: _message.text.trim(),
                user: true,
              ),
              const LinearProgressIndicator(),
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text('Asystent przygotowuje odpowiedź…'),
              ),
            ],
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      const Divider(height: 1),
      Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _message,
                minLines: 1,
                maxLines: 3,
                maxLength: _projectMode ? 6000 : 2000,
                enabled: !_sending,
                decoration: InputDecoration(
                  labelText: _projectMode
                      ? 'Opisz nowy projekt jednym promptem'
                      : _projectEditMode
                      ? 'Opisz poprawki do projektu'
                      : 'Zapytaj albo opisz projekt',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              tooltip: 'Wyślij pytanie',
              onPressed: _sending ? null : _send,
              icon: const Icon(Icons.send),
            ),
          ],
        ),
      ),
    ],
  );
}

class _AnalysisDialogState extends State<_AnalysisDialog> {
  WorkspaceAnalysisInfo? _info;
  final _notified = <String>{};
  final _freeMessages =
      <({String question, String answer, String actionKind})>[];
  Timer? _poll;
  String? _pendingKey;
  String? _error;
  bool _loading = true;
  bool _submitting = false;
  bool _freeChatBusy = false;
  bool _assistantAwaitingResume = false;
  Map<String, dynamic>? _inlineQuote;
  Completer<bool>? _inlineQuoteCompleter;
  final _instructions = TextEditingController();
  String? _pendingInstructions, _pendingRevisionOf;
  String? _pendingRoadmapVersion;
  final _retryKeys = <String, String>{};
  List<DemoFile> _files = [];
  final _uploadedFileIds = <String>[];
  final _chatScroll = ScrollController();
  final _latestAssistantMessageKey = GlobalKey();
  bool _previewExpanded = false;

  Widget _roadmapPreview() => Card(
    key: const ValueKey('analysis-roadmap-preview'),
    clipBehavior: Clip.antiAlias,
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: WorkspaceRoadmap(
        teamId: widget.teamId,
        api: widget.api,
        readOnly: true,
        onSelected: (_) {},
        refreshKey: [
          for (final job in _info?.analyses ?? <WorkspaceAnalysis>[])
            '${job.id}:${job.status}:${job.events.length}:${job.pendingStageCount}',
        ].join('|'),
      ),
    ),
  );

  Future<void> _retryTasks(WorkspaceAnalysis job) async {
    final parentId = job.status == 'PAUSED'
        ? job.id
        : job.parentAnalysisId ?? (job.stagedError != null ? job.id : null);
    if (parentId == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          job.status == 'PAUSED'
              ? 'Wznowić pracę AI?'
              : 'Ponowić rozpisanie zadań?',
        ),
        content: const Text(
          'Road Map pozostaje zapisana. Ponowienie jest osobną akcją AI. Przed startem potwierdzisz koszt i rezerwację tokenów. Nie uruchomimy botów.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Ponów rozpisanie'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    final key = _retryKeys.putIfAbsent(parentId, _requestKey);
    try {
      await widget.api.request(
        '/workspace/analyses/$parentId/${job.status == 'PAUSED' ? 'resume' : 'tasks'}',
        method: 'POST',
        data: {'requestKey': key},
      );
      _retryKeys.remove(parentId);
      await _refresh();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  String get _path =>
      '/workspace/teams/${Uri.encodeComponent(widget.teamId)}/analyses';

  Future<bool> _confirmQuoteInline(Map<String, dynamic> quote) {
    final completer = Completer<bool>();
    setState(() {
      _inlineQuote = quote;
      _inlineQuoteCompleter = completer;
    });
    _scrollChat();
    return completer.future;
  }

  void _resolveInlineQuote(bool accepted) {
    final completer = _inlineQuoteCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete(accepted);
    }
    setState(() {
      _inlineQuote = null;
      _inlineQuoteCompleter = null;
    });
  }

  Future<void> _persistTopicConversation() async {
    final conversation = widget.conversation;
    final userId = conversation?.persistenceUserId;
    if (conversation == null || userId == null) return;
    await widget.api.saveWorkspaceAssistantConversation(
      userId,
      conversation.toJson(),
    );
  }

  void _sendQuickQuestion(String message) {
    _instructions.text = message;
    setState(() {});
    unawaited(_sendAssistantQuestion());
  }

  Future<void> _sendAssistantQuestion() async {
    final message = _instructions.text.trim();
    if (_freeChatBusy ||
        message.isEmpty ||
        widget.conversation?.activeTopic.document != null) {
      return;
    }
    if (_files.isNotEmpty) {
      await _start();
      return;
    }
    setState(() {
      _freeChatBusy = true;
      _assistantAwaitingResume = false;
      _error = null;
    });
    widget.conversation?.setChatBusy(true);
    try {
      final response = await widget.api.requestWithTokenQuote(
        '/workspace/assistant/chat',
        method: 'POST',
        onTokenQuote: _confirmQuoteInline,
        data: {
          'message': message,
          'teamId': widget.teamId,
          'requestKey': _requestKey(),
          'history': [
            for (final item in _freeMessages.skip(
              _freeMessages.length > 6 ? _freeMessages.length - 6 : 0,
            ))
              {
                'question': item.question.length > 500
                    ? item.question.substring(0, 500)
                    : item.question,
                'answer': item.answer.length > 500
                    ? item.answer.substring(0, 500)
                    : item.answer,
              },
          ],
        },
      );
      final answer = response['answer'];
      final actionKind = response['actionKind'];
      if (answer is! String ||
          actionKind is! String ||
          response['relatedToApp'] is! bool ||
          response['actionRequired'] is! bool) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Asystent nie zwrócił prawidłowej odpowiedzi.',
        );
      }
      var displayAnswer = answer;
      final chargedTokens = response['chargedTokens'];
      if (chargedTokens is num && chargedTokens > 0) {
        displayAnswer +=
            '\nKoszt: ${formatTokenAmount(chargedTokens)} tokenów.';
      }
      final heldTokens = response['uncertainHeldTokens'];
      if (heldTokens is num && heldTokens > 0) {
        displayAnswer +=
            '\nNiepewne wywołania: ${formatTokenAmount(heldTokens)} tokenów nadal zarezerwowanych do wyjaśnienia.';
      }
      if (response['actionRequired'] == true &&
          !const {'roadmap', 'tasks'}.contains(actionKind)) {
        displayAnswer += '\n\nZmiany botów, ról i skilli nie są jeszcze obsługiwane jako akcje czatu.';
      }
      final topicId = widget.topicId;
      if (topicId != null) {
        widget.conversation?.addMessageToTopic(topicId, (
          question: message,
          answer: displayAnswer,
        ));
        await _persistTopicConversation();
      }
      if (!mounted) return;
      setState(() {
        _freeMessages.add((
          question: message,
          answer: displayAnswer,
          actionKind: response['actionRequired'] == true ? actionKind : 'none',
        ));
        _instructions.clear();
      });
      _scrollChat(focusAssistant: true);
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _assistantAwaitingResume =
              error is ApiException &&
              const {
                'AI_RECOVERY_EXHAUSTED',
                'AI_RECOVERY_TOKENS_REQUIRED',
              }.contains(error.code);
        });
      }
    } finally {
      widget.conversation?.setChatBusy(false);
      if (mounted) setState(() => _freeChatBusy = false);
    }
  }

  Future<void> _startPaidRoadmapAction(String message) async {
    _instructions.text = message;
    setState(() {});
    await _start();
  }

  @override
  void initState() {
    super.initState();
    final conversation = widget.conversation;
    final topicId = widget.topicId;
    if (conversation != null && topicId != null) {
      _freeMessages.addAll([
        for (final message in conversation.messagesForTopic(topicId))
          (
            question: message.question,
            answer: message.answer,
            actionKind: 'none',
          ),
      ]);
    }
    _refresh();
  }

  @override
  void dispose() {
    _poll?.cancel();
    final completer = _inlineQuoteCompleter;
    if (completer != null && !completer.isCompleted) completer.complete(false);
    _instructions.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  void _schedule() {
    _poll?.cancel();
    if (_info?.analyses.any(_active) == true) {
      _poll = Timer(const Duration(seconds: 3), _refresh);
    }
  }

  void _notify(Iterable<WorkspaceAnalysis> jobs) {
    var changed = false;
    for (final job in jobs) {
      if (job.status == 'COMPLETED' &&
          !job.chatReply &&
          _notified.add(job.id)) {
        changed = true;
      }
    }
    if (changed) widget.onChanged();
  }

  Future<void> _refresh() async {
    _poll?.cancel();
    try {
      final result = parseWorkspaceAnalysisInfo(
        await widget.api.request(
          widget.scopeMilestoneId == null
              ? _path
              : '$_path?milestoneId=${Uri.encodeComponent(widget.scopeMilestoneId!)}',
        ),
        teamId: widget.teamId,
      );
      if (!mounted) return;
      setState(() {
        _info = result;
        _error = null;
        _loading = false;
        if (_pendingKey != null &&
            result.analyses.any((job) => job.requestKey == _pendingKey)) {
          _pendingKey = null;
          _pendingInstructions = null;
          _pendingRevisionOf = null;
          _uploadedFileIds.clear();
          _instructions.clear();
        }
      });
      _notify(result.analyses);
      _schedule();
      _scrollChat();
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _start({WorkspaceAnalysis? revision}) async {
    final info = _info;
    if (_submitting ||
        info == null ||
        !info.enabled ||
        info.analyses.any(_active)) {
      return;
    }
    if (_pendingKey == null &&
        (widget.scopeMilestoneId != null || widget.chatMode) &&
        _instructions.text.trim().isEmpty &&
        _files.isEmpty &&
        !widget.assignmentOnly) {
      setState(() => _error = 'Opisz zmianę w taskach albo dodaj pliki.');
      return;
    }
    if (_pendingKey == null &&
        !widget.chatMode &&
        !widget.assignmentOnly &&
        widget.scopeMilestoneId == null &&
        revision == null) {
      setState(() => _submitting = true);
      try {
        final roadmap = await widget.api.request(
          '/workspace/teams/${widget.teamId}/roadmap',
        );
        final version = roadmap['version'];
        if (version is! String ||
            DateTime.tryParse(version) == null ||
            roadmap['roadmap'] is! List ||
            roadmap['tasks'] is! List) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Nie udało się potwierdzić planu przed nową analizą.',
          );
        }
        if (!mounted) return;
        if ((roadmap['roadmap'] as List).isNotEmpty ||
            (roadmap['tasks'] as List).isNotEmpty) {
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Wyczyścić plan i rozpocząć analizę?'),
              content: const Text(
                'Najpierw usuniemy wszystkie punkty starej Road Map i niezaczęte taski tego zespołu. '
                'Historia wykonanych i rozpoczętych prac oraz ich wymagane zależności pozostaną, odłączone od punktów. '
                'Następnie AI przygotuje nowy plan. Jeśli analiza się nie powiedzie, Road Map pozostanie pusta. '
                'Chat i edycja tasków pojedynczego punktu nie czyszczą całego planu.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Anuluj'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Wyczyść i analizuj'),
                ),
              ],
            ),
          );
          if (confirmed != true || !mounted) return;
        }
        _pendingRoadmapVersion = version;
      } on Exception catch (error) {
        if (mounted) setState(() => _error = error.toString());
        return;
      } finally {
        if (mounted) setState(() => _submitting = false);
      }
    }
    if (!mounted) return;
    _poll?.cancel();
    setState(() {
      _submitting = true;
      _error = null;
      if (_pendingKey == null) {
        _pendingInstructions = widget.assignmentOnly
            ? 'Jako lider zdecyduj o przydziale istniejących nieprzypisanych tasków tego punktu. Zachowaj zakres i jawnie opisz luki kompetencji oraz uzasadnienie wyboru dostępnego wykonawcy.'
            : _instructions.text.trim();
        _pendingRevisionOf = revision?.id;
      }
      _pendingKey ??= _requestKey();
    });
    if (widget.chatMode) widget.conversation?.setChatBusy(true);
    try {
      for (final file in [..._files]) {
        final projectId = widget.projectId;
        if (projectId == null) {
          throw const ApiException(
            'PROJECT_REQUIRED',
            'Dołączenie plików wymaga projektu zespołu.',
          );
        }
        final response = await widget.api.uploadWorkspaceFile(
          collection: 'projects',
          ownerId: projectId,
          filename: file.name,
          bytes: file.bytes,
        );
        final uploaded = parseWorkspaceFile(response['file']);
        _uploadedFileIds.add(uploaded.id);
        _files = [..._files]..remove(file);
      }
      final submission = {
        'requestKey': _pendingKey,
        'autoApply': true,
        if (widget.chatMode) 'chatMode': true,
        if (!widget.chatMode &&
            widget.scopeMilestoneId == null &&
            !widget.assignmentOnly)
          'staged': true,
        if (_pendingRoadmapVersion != null) ...{
          'resetRoadmap': true,
          'roadmapVersion': _pendingRoadmapVersion,
        },
        if (_pendingInstructions?.isNotEmpty == true)
          'instructions': _pendingInstructions,
        if (_pendingRevisionOf != null) 'revisionOf': _pendingRevisionOf,
        if (widget.scopeMilestoneId != null)
          'scopeMilestoneId': widget.scopeMilestoneId,
        if (widget.assignmentOnly) 'assignmentOnly': true,
        if (_uploadedFileIds.isNotEmpty) 'fileIds': [..._uploadedFileIds],
      };
      final response = widget.chatMode
          ? await widget.api.requestWithTokenQuote(
              _path,
              method: 'POST',
              data: submission,
              onTokenQuote: _confirmQuoteInline,
            )
          : await widget.api.request(_path, method: 'POST', data: submission);
      final job = parseWorkspaceAnalysis(
        response['analysis'],
        teamId: widget.teamId,
      );
      if (job.requestKey != _pendingKey) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie potwierdził tej analizy.',
        );
      }

      if (!mounted) return;
      final clearedRoadmap = _pendingRoadmapVersion != null;
      setState(() {
        _pendingKey = null;
        _pendingInstructions = null;
        _pendingRevisionOf = null;
        _pendingRoadmapVersion = null;
        _instructions.clear();
        _uploadedFileIds.clear();
        _info = (
          enabled: info.enabled,
          model: info.model,
          maximumCostMicros: info.maximumCostMicros,
          chatMaximumCostMicros: info.chatMaximumCostMicros,
          analyses: [
            job,
            ...info.analyses.where((item) => item.id != job.id),
          ].take(10).toList(),
        );
      });
      if (clearedRoadmap) widget.onChanged();
      _notify([job]);
      _schedule();
      _scrollChat();
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          if (error is ApiException && error.code == 'ROADMAP_CHANGED') {
            _pendingKey = null;
            _pendingRoadmapVersion = null;
          }
          if (error is ApiException && error.code == 'AI_ACTION_CANCELLED') {
            _pendingKey = null;
            _pendingInstructions = null;
            _pendingRevisionOf = null;
          }
        });
        _scrollChat();
      }
    } finally {
      if (widget.chatMode) widget.conversation?.setChatBusy(false);
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _approve(WorkspaceAnalysis job, String mode) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Zatwierdź wygenerowany plan'),
        content: Text(
          mode == 'append'
              ? 'Dodać propozycję do Road Map i przenieść wskazane oczekujące taski do właściwych etapów? Zachowamy ID, przypisania i historię. Rozpisanie zadań przez AI zużywa tokeny konta; przed zapisem potwierdzisz wycenę. Nie uruchomimy wykonawców.'
              : 'Zastąpić planowane etapy bez zadań? Zachowamy zatwierdzone etapy, ID tasków i historię. Rozpisanie zadań przez AI zużywa tokeny konta; przed zapisem potwierdzisz wycenę. Nie uruchomimy wykonawców.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Zatwierdzam plan'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/analyses/${job.id}/approve',
        method: 'POST',
        data: {'mode': mode, 'version': job.sourceVersion, 'confirmed': true},
      );
      final saved = parseWorkspaceAnalysis(
        response['analysis'],
        teamId: widget.teamId,
      );
      if (!mounted) return;
      final info = _info!;
      setState(
        () => _info = (
          enabled: info.enabled,
          model: info.model,
          maximumCostMicros: info.maximumCostMicros,
          chatMaximumCostMicros: info.chatMaximumCostMicros,
          analyses: [
            for (final item in info.analyses)
              item.id == saved.id ? saved : item,
          ],
        ),
      );
      widget.onChanged();
      await _refresh();
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _scrollChat({bool focusAssistant = false}) {
    if (!widget.chatMode ||
        (_info?.analyses.isNotEmpty != true &&
            _freeMessages.isEmpty &&
            _pendingKey == null &&
            _error == null)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _chatScroll.hasClients) {
        final messageContext = _latestAssistantMessageKey.currentContext;
        if (focusAssistant && messageContext != null) {
          Scrollable.ensureVisible(
            messageContext,
            alignment: 1,
            duration: const Duration(milliseconds: 200),
          );
          return;
        }
        _chatScroll.animateTo(
          _chatScroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Widget _bubble(String text, {bool user = false, Key? key}) =>
      workspaceConversationBubble(context, text: text, user: user, key: key);

  Widget _chat(WorkspaceAnalysisInfo? info, bool busy) {
    final jobs = [...?info?.analyses];
    final previousFailures = jobs
        .skip(1)
        .where((job) => job.status == 'FAILED')
        .toList();
    final visibleJobs = jobs.where(
      (job) => job.status != 'FAILED' || job.id == jobs.first.id,
    );
    final canSend =
        !_loading &&
        !busy &&
        !_freeChatBusy &&
        (widget.chatMode || info?.enabled == true) &&
        (_pendingKey != null ||
            _instructions.text.trim().isNotEmpty ||
            _files.isNotEmpty);
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              controller: _chatScroll,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _bubble(workspaceAssistantWelcome),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Pytania i odpowiedzi asystenta są zapisywane i mogą być przeglądane przez administratora; dostęp jest audytowany.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  if (_loading && !widget.chatMode)
                    const LinearProgressIndicator(),
                  if (info != null && !info.enabled)
                    const Text(
                      'Płatne zadania AI są teraz niedostępne. Pytania o aplikację i odpowiedzi z FAQ nadal działają.',
                    ),
                  if (widget.chatMode &&
                      _freeMessages.isEmpty &&
                      !_freeChatBusy)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: const ValueKey('assistant-action-roadmap'),
                            onPressed: busy
                                ? null
                                : () => _sendQuickQuestion(
                                    'Oceń aktualną Road Mapę tego zespołu i wskaż brakujące etapy oraz ryzyka. Nie zapisuj zmian.',
                                  ),
                            icon: const Icon(Icons.account_tree_outlined),
                            label: const Text('Przeanalizuj Road Mapę'),
                          ),
                          OutlinedButton.icon(
                            key: const ValueKey('assistant-action-team-tasks'),
                            onPressed: busy
                                ? null
                                : () => _sendQuickQuestion(
                                    'Zaproponuj spójny podział najważniejszych zadań tego zespołu między jego boty. Nie zapisuj zmian.',
                                  ),
                            icon: const Icon(Icons.checklist_outlined),
                            label: const Text('Omów zadania botów'),
                          ),
                        ],
                      ),
                    ),
                  for (final (index, exchange) in _freeMessages.indexed) ...[
                    _bubble(exchange.question, user: true),
                    _bubble(
                      exchange.answer,
                      key:
                          index == _freeMessages.length - 1 &&
                              !const {
                                'roadmap',
                                'tasks',
                              }.contains(exchange.actionKind)
                          ? _latestAssistantMessageKey
                          : null,
                    ),
                    if (const {
                      'roadmap',
                      'tasks',
                    }.contains(exchange.actionKind))
                      Align(
                        key: index == _freeMessages.length - 1
                            ? _latestAssistantMessageKey
                            : null,
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: busy || info?.enabled != true
                              ? null
                              : () =>
                                    _startPaidRoadmapAction(exchange.question),
                          icon: const Icon(Icons.payments_outlined),
                          label: const Text(
                            'Przygotuj płatną zmianę Road Mapy / zadań',
                          ),
                        ),
                      ),
                  ],
                  if (_freeChatBusy && _instructions.text.trim().isNotEmpty)
                    _bubble(_instructions.text.trim(), user: true),
                  if (_freeChatBusy) ...[
                    const LinearProgressIndicator(),
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('Asystent przygotowuje odpowiedź…'),
                    ),
                  ],
                  if (previousFailures.isNotEmpty)
                    ExpansionTile(
                      title: Text(
                        'Nieudane próby w historii (${previousFailures.length})',
                      ),
                      subtitle: const Text(
                        'Nie blokują nowych wiadomości. Każda akcja AI zużywa tokeny konta.',
                      ),
                      children: [
                        for (final job in previousFailures.reversed)
                          ListTile(
                            title: Text(job.instructions ?? 'Analiza projektu'),
                            subtitle: Text(
                              job.errorMessage ?? 'Nie zastosowano zmian.',
                            ),
                          ),
                      ],
                    ),
                  for (final job in visibleJobs.toList().reversed) ...[
                    if (job.instructions != null)
                      _bubble(
                        [
                          job.instructions!,
                          for (final name in job.attachmentNames)
                            'Załącznik: $name',
                        ].join('\n'),
                        user: true,
                      ),
                    if (job.summary != null) _bubble(job.summary!),
                    if (_active(job)) ...[
                      const LinearProgressIndicator(),
                      const Text('Asystent przygotowuje odpowiedź…'),
                    ],
                    if (job.applied)
                      Text(
                        'Zapisano zmiany · nowe taski: ${job.addedTaskCount ?? 0} · poprawione: ${job.updatedTaskCount}',
                      ),
                    if (job.summary != null && !job.applied && !job.chatReply)
                      const Text(
                        'Historyczny wynik analizy — nie jest potwierdzeniem zapisu zmian.',
                      ),
                    if (job.errorMessage != null)
                      _bubble('Nie zastosowano zmian: ${job.errorMessage}'),
                    if (job.status == 'PAUSED')
                      OutlinedButton.icon(
                        onPressed: busy ? null : () => _retryTasks(job),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Wznów'),
                      ),
                    if (job.status == 'UNKNOWN')
                      const Text(
                        'Nie potwierdzono rozliczenia. Nie ponawiamy płatnego wywołania automatycznie.',
                      ),
                    if (job.estimatedCostMicros != null)
                      Text(
                        'Koszt: ${formatTokenMicros(job.estimatedCostMicros!)} tokenów',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    const SizedBox(height: 8),
                  ],
                  if (_pendingKey != null)
                    _bubble(
                      _pendingInstructions ?? 'Wiadomość z załącznikami',
                      user: true,
                    ),
                  if (_inlineQuote != null)
                    Card(
                      color: Theme.of(context).colorScheme.secondaryContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'Ta zmiana wymaga płatnej pracy AI',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            Text(
                              'Szacunkowo ${formatTokenAmount((_inlineQuote!['estimatedTokens'] as num).toDouble())} tokenów · maksymalna rezerwacja ${formatTokenAmount((_inlineQuote!['maximumTokens'] as num).toDouble())} tokenów.',
                            ),
                            Text(
                              'Dostępne saldo: ${formatTokenAmount((_inlineQuote!['availableTokens'] as num).toDouble())} tokenów.',
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 8,
                              children: [
                                TextButton(
                                  onPressed: () => _resolveInlineQuote(false),
                                  child: const Text('Odrzuć'),
                                ),
                                FilledButton(
                                  onPressed:
                                      (_inlineQuote!['availableTokens']
                                              as num) >=
                                          (_inlineQuote!['maximumTokens']
                                              as num)
                                      ? () => _resolveInlineQuote(true)
                                      : null,
                                  child: const Text('Potwierdź i rozpocznij'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (_error != null)
                    Text(
                      _error!,
                      style: TextStyle(
                        color: _assistantAwaitingResume
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (_assistantAwaitingResume)
                    OutlinedButton.icon(
                      onPressed: _freeChatBusy ? null : _sendAssistantQuestion,
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Wznów'),
                    ),
                  if (_pendingKey != null && !_submitting)
                    const Text(
                      'Nie potwierdzono wysłania. Ponów potwierdzenie z tym samym identyfikatorem — bez drugiego płatnego żądania.',
                    ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight * .5),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _instructions,
                    enabled: !busy && !_freeChatBusy && _pendingKey == null,
                    minLines: 1,
                    maxLines: 3,
                    maxLength: widget.chatMode ? 2000 : 4000,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Wiadomość do asystenta',
                      hintText:
                          'Zapytaj o aplikację lub opisz zmianę w Road Mapie…',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (widget.projectId != null)
                    ExpansionTile(
                      title: Text(
                        'Załączniki (${_files.length + _uploadedFileIds.length})',
                      ),
                      tilePadding: EdgeInsets.zero,
                      children: [
                        DemoAttachments(
                          files: _files,
                          enabled: !busy && _pendingKey == null,
                          caption: 'Pliki zapisujemy w projekcie. Nie dodawaj sekretów.',
                          onChanged: (files) => setState(() => _files = files),
                        ),
                      ],
                    ),
                  Text(
                    widget.chatMode
                        ? 'FAQ jest bezpłatne. Odpowiedzi modelu, analiza plików i zmiany w projekcie wymagają potwierdzenia wyceny tokenów.'
                        : 'Przed wysłaniem wiadomości zobaczysz koszt i dostępne saldo tokenów.',
                    style: const TextStyle(fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Odśwież rozmowę',
                  onPressed: _submitting ? null : _refresh,
                  icon: const Icon(Icons.refresh),
                ),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: canSend
                        ? () => widget.chatMode && _pendingKey == null
                              ? _sendAssistantQuestion()
                              : _start()
                        : null,
                    icon: Icon(
                      widget.chatMode ? Icons.chat_bubble_outline : Icons.send,
                    ),
                    label: Text(
                      _submitting
                          ? 'Wysyłanie…'
                          : _freeChatBusy
                          ? 'Sprawdzam pytanie…'
                          : _pendingKey != null
                          ? 'Ponów potwierdzenie'
                          : widget.chatMode
                          ? 'Wyślij pytanie'
                          : 'Wyślij wiadomość',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final analyses = [...?info?.analyses];
    final latest = widget.scopeMilestoneId != null
        ? analyses.firstOrNull
        : analyses.where((job) => job.phase != 'tasks').firstOrNull;
    final latestChild = analyses
        .where(
          (job) => job.phase == 'tasks' && job.parentAnalysisId == latest?.id,
        )
        .firstOrNull;
    final current = analyses
        .where(
          (job) =>
              job.id == latest?.id ||
              (latest == null
                  ? job == analyses.firstOrNull
                  : job == latestChild),
        )
        .toList();
    final history = analyses.where((job) => !current.contains(job)).toList();
    final waiting =
        latest?.proposal != null &&
        !latest!.applied &&
        (latest.proposal!['milestones'] as List).isNotEmpty;
    final busy = _submitting || analyses.any(_active);
    if (widget.chatMode) return _chat(info, busy);
    final child = current.where((job) => job.phase == 'tasks').firstOrNull;
    final saved = latest?.applied == true;
    final staged = latest?.staged == true && widget.scopeMilestoneId == null;
    final stagedLast = child ?? latest;
    final stagedFailed =
        staged &&
        (child?.status == 'FAILED' || stagedLast?.stagedError != null);
    final stagedDone =
        staged &&
        stagedLast?.status == 'COMPLETED' &&
        stagedLast!.pendingStageCount == 0 &&
        stagedLast.stagedError == null;
    final ready =
        saved &&
        (widget.scopeMilestoneId != null ||
            (staged
                ? stagedDone
                : latest?.phase == 'combined' || child?.status == 'COMPLETED'));
    final showPreview =
        widget.scopeMilestoneId == null && !widget.assignmentOnly;
    final activity = SingleChildScrollView(
      key: const ValueKey('analysis-activity-panel'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Praca AI', style: Theme.of(context).textTheme.titleLarge),
          const Text(
            'Rzeczywiste etapy generowania i zapisane wyniki. Analiza nie uruchamia wykonawców.',
          ),
          for (final job in current) _AnalysisActivity(job: job),
          if (widget.scopeMilestoneId == null)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Chip(
                  avatar: Icon(
                    latest?.status == 'COMPLETED'
                        ? Icons.check
                        : Icons.description_outlined,
                  ),
                  label: const Text('1. Analiza dokumentów'),
                ),
                Chip(
                  avatar: Icon(
                    saved ? Icons.check : Icons.account_tree_outlined,
                  ),
                  label: const Text('2. Etapy i szczegółowe taski'),
                ),
                Chip(
                  avatar: Icon(ready ? Icons.check : Icons.task_alt),
                  label: const Text('3. Taski na diagramie'),
                ),
              ],
            ),
          Text(
            widget.scopeMilestoneId != null
                ? widget.assignmentOnly
                      ? 'Lider oceni nieprzypisane taski i dostępnych wykonawców. Luki kompetencji pozostaną jawne. Ta decyzja nie uruchamia botów.'
                      : 'Opisz potrzebne taski lub dołącz pliki. AI pracuje tylko w tym punkcie: dopisuje brakujące zadania i dopracowuje oczekujące, bez zmieniania innych etapów. Brak specjalisty oznacza task bez bota i ostrzeżenie.'
                : 'Research i dokumentacja → etapy funkcjonalne z zadaniami → testy końcowe. '
                      'Nowa analiza najpierw czyści starą Road Map i niezaczęte taski tego zespołu. Historia prac pozostaje zachowana. '
                      'Najpierw powstaje szczegółowa Road Map (każda funkcja i ekran osobno), potem AI automatycznie rozpisuje '
                      'każdy etap na pełny pipeline: projekt UI, grafika 2D, kontrakt API, backend, frontend, integracja i testy. '
                      'Analiza nie uruchamia botów.',
          ),
          Text(
            'Przed startem potwierdzisz wycenę tokenów. Road Map powstaje w pierwszym wywołaniu, '
            'taski w kolejnych partiach po 3 etapy; każda partia zużywa saldo konta.',
          ),
          ExpansionTile(
            title: const Text('Materiały, koszty i bezpieczeństwo'),
            children: const [
              Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Do OpenRouter wysyłamy brief, kontekst, zapisane materiały/PDF, role, '
                  'Road Map i istniejące taski. PDF z odczytanym tekstem analizujemy jako pełny tekst '
                  'bez warstwy graficznej; obrazy jako podglądy do 1280 px. Oryginały pozostają bez zmian. '
                  'Dla lidera OpenRouter także wycinek kodu GitHub '
                  '(do 12 plików, 16 KB na plik, 64 KB łącznie). Nie dodawaj sekretów. '
                  'Koszty pomniejszają wspólny portfel tokenów konta. '
                  'Nowa analiza zapisuje Road Map, a następnie automatycznie rozpisuje taski partiami (osobne płatne wywołania). '
                  'Do zakończenia wszystkich partii nie można uruchomić kolejnej analizy. '
                  'Przy problemach przełączamy model tylko w zatwierdzonej puli tokenów. Niepewne rezerwacje pozostają zablokowane.',
                ),
              ),
            ],
          ),
          if (info != null) ...[
            const SizedBox(height: 8),
            Text('Model: ${info.model}'),
            if (!info.enabled)
              const Text(
                'Analiza OpenRouter nie jest teraz dostępna. Nie rozpoczęto płatnego wywołania.',
              ),
          ],
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (_pendingKey != null && !_submitting)
            const Text(
              'Nie potwierdzono zapisu. Odśwież historię albo ponów potwierdzenie '
              'z tym samym identyfikatorem — nie utworzymy drugiego płatnego żądania.',
            ),
          if (waiting)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Wymagane zatwierdzenie: poniżej jest wyłącznie najnowsza propozycja. '
                'Sprawdź etapy i zatwierdź lub opisz poprawki. Starsze analizy są tylko historią.',
              ),
            ),
          if (saved)
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  ready
                      ? widget.scopeMilestoneId != null
                            ? 'Gotowe — taski w wybranym punkcie zostały zapisane. Pozostałe etapy nie zostały zmienione.'
                            : 'Gotowe — Road Map i taski są zapisane. Otwórz diagram, aby zobaczyć zadania pod etapami.'
                      : stagedFailed || child?.status == 'FAILED'
                      ? 'Etapy zapisane. Generowanie tasków nie powiodło się — szczegóły i ponowienie poniżej.'
                      : staged
                      ? 'Road Map zapisana. Trwa rozpisywanie tasków${child?.batchIndex != null ? ': partia ${child!.batchIndex} z ${child.batchTotal}' : ''}. '
                            'Diagram aktualizuje się po każdej partii.'
                      : 'Etapy zapisane. Trwa automatyczne budowanie tasków botów; diagram zaktualizuje się po zakończeniu.',
                ),
              ),
            ),
          for (final job in current)
            _AnalysisResult(
              job: job,
              onApprove: _submitting || job.applied || job.proposal == null
                  ? null
                  : (mode) => _approve(job, mode),
              onRetry:
                  _submitting ||
                      info!.analyses.any(_active) ||
                      (job.parentAnalysisId == null &&
                          job.stagedError == null &&
                          job.status != 'PAUSED')
                  ? null
                  : () => _retryTasks(job),
            ),
          const SizedBox(height: 12),
          if (!widget.assignmentOnly)
            TextField(
              controller: _instructions,
              enabled: !busy && _pendingKey == null,
              minLines: 2,
              maxLines: 5,
              maxLength: 4000,
              decoration: InputDecoration(
                labelText: widget.scopeMilestoneId != null
                    ? 'Opisz taski lub zmiany w tym punkcie'
                    : latest?.status == 'COMPLETED'
                    ? 'Poprawki do planu'
                    : 'Wskazówki do analizy (opcjonalne)',
                hintText: 'Np. rozdziel Logowanie i Panel klienta, dodaj testy API przed integracją.',
                border: const OutlineInputBorder(),
              ),
            ),
          if (!widget.assignmentOnly && widget.projectId != null)
            DemoAttachments(
              files: _files,
              enabled: !busy && _pendingKey == null,
              maxTotalBytes: null,
              caption: 'Pliki do tej wiadomości: do 10 MB/plik, bez łącznego limitu rozmiaru. Zapiszemy je w projekcie i uwzględnimy w analizie. Nie dodawaj sekretów.',
              onChanged: (files) => setState(() => _files = files),
            ),
          if (_uploadedFileIds.isNotEmpty)
            Text('Przesłane załączniki: ${_uploadedFileIds.length}.'),
          if (latest?.status == 'COMPLETED' &&
              !latest!.applied &&
              widget.scopeMilestoneId == null)
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                onPressed: busy || info?.enabled != true
                    ? null
                    : () {
                        if (_instructions.text.trim().isEmpty) {
                          setState(
                            () => _error =
                                'Opisz poprawki do planu przed wysłaniem.',
                          );
                          return;
                        }
                        _start(revision: latest);
                      },
                icon: const Icon(Icons.edit_note),
                label: const Text('Zastosuj poprawki z AI (wycena tokenów)'),
              ),
            ),
          if (history.isNotEmpty)
            ExpansionTile(
              title: Text(
                'Historia analiz (${history.length}) — tylko do odczytu',
              ),
              children: [
                for (final job in history)
                  ListTile(
                    leading: const Icon(Icons.history),
                    title: Text(
                      job.summary ?? 'Analiza ${job.status}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      'Archiwum · ${job.applied ? 'zastosowana' : 'zastąpiona nowszą analizą'} · ${job.id}',
                    ),
                  ),
              ],
            ),
          if (info != null && info.analyses.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('Brak wcześniejszych analiz tego zespołu.'),
            ),
          if (showPreview && MediaQuery.sizeOf(context).width < 1000)
            ExpansionTile(
              title: const Text('Podgląd Road Map'),
              onExpansionChanged: (expanded) =>
                  setState(() => _previewExpanded = expanded),
              children: [
                if (_previewExpanded)
                  SizedBox(height: 600, child: _roadmapPreview()),
              ],
            ),
        ],
      ),
    );
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
      title: Text(
        widget.assignmentOnly
            ? 'Decyzja lidera o przydziale'
            : widget.scopeMilestoneId != null
            ? 'Edytuj taski AI — ${widget.scopeTitle ?? 'wybrany punkt'}'
            : 'Studio Road Map',
      ),
      content: SizedBox(
        width: showPreview ? 1360 : 820,
        height: min(800, max(240, MediaQuery.sizeOf(context).height - 180)),
        child: showPreview && MediaQuery.sizeOf(context).width >= 1000
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: 400, child: activity),
                  const SizedBox(width: 16),
                  Expanded(child: _roadmapPreview()),
                ],
              )
            : activity,
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : _refresh,
          child: const Text('Odśwież historię'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            widget.scopeMilestoneId != null
                ? 'Wróć do tasków'
                : saved
                ? 'Pokaż Road Map'
                : 'Zamknij',
          ),
        ),
        FilledButton(
          onPressed:
              _loading ||
                  _submitting ||
                  info == null ||
                  !info.enabled ||
                  info.analyses.any(_active)
              ? null
              : () => _start(),
          child: Text(
            _submitting
                ? 'Zapisujemy…'
                : _pendingKey != null
                ? 'Ponów potwierdzenie'
                : widget.assignmentOnly
                ? 'Poproś lidera o przydział'
                : widget.scopeMilestoneId != null
                ? 'Zastosuj zmiany w taskach'
                : 'Analizuj i zapisz plan',
          ),
        ),
      ],
    );
  }
}

class _AnalysisActivity extends StatelessWidget {
  const _AnalysisActivity({required this.job});
  final WorkspaceAnalysis job;

  @override
  Widget build(BuildContext context) {
    const labels = {
      'source_loading_started': 'Wczytywanie dokumentów i danych projektu',
      'source_loaded': 'Materiały zostały wczytane',
      'source_validation_completed': 'Sprawdzono aktualność materiałów',
      'input_counting_started': 'Sprawdzanie kontekstu i rezerwacji tokenów',
      'input_counting_completed': 'Zakończono sprawdzanie rezerwacji',
      'openai_request_started': 'Model opracowuje plan i zależności',
      'openai_response_received': 'Odebrano odpowiedź modelu',
      'result_source_validated': 'Sprawdzono wynik przed zapisem',
      'completed': 'Wynik został zapisany',
      'provider_recovery': 'Odzyskiwanie wywołania w zatwierdzonej puli',
      'provider_rate_limit_wait': 'Oczekiwanie na dostępność API',
      'model_fallback': 'Wybór dostępnego modelu zastępczego',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              job.phase == 'tasks'
                  ? 'Rozpisywanie tasków${job.batchIndex == null ? '' : ' · partia ${job.batchIndex}/${job.batchTotal}'}'
                  : 'Analiza i budowanie Road Map',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (_active(job)) const LinearProgressIndicator(),
            if (job.events.isEmpty)
              Text(
                job.status == 'QUEUED'
                    ? 'Żądanie zapisane. Oczekuje na wykonawcę AI.'
                    : job.status == 'RUNNING'
                    ? 'Analiza trwa. Oczekujemy na informacje o kolejnym etapie.'
                    : 'Szczegóły wyniku poniżej.',
              ),
            for (final event in job.events)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.check_circle_outline, size: 16),
                    const SizedBox(width: 8),
                    Expanded(child: Text(labels[event.phase] ?? event.phase)),
                    const SizedBox(width: 8),
                    Text(
                      TimeOfDay.fromDateTime(event.at.toLocal())
                          .format(context),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AnalysisResult extends StatelessWidget {
  const _AnalysisResult({required this.job, this.onApprove, this.onRetry});
  final WorkspaceAnalysis job;
  final Future<void> Function(String)? onApprove;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final milestones = job.proposal?['milestones'] as List? ?? const [];
    final pending =
        job.proposal != null && !job.applied && milestones.isNotEmpty;
    const labels = {
      'QUEUED': 'Oczekuje w kolejce',
      'RUNNING': 'Trwa analiza',
      'COMPLETED': 'Analiza zakończona',
      'FAILED': 'Analiza nie została zastosowana',
      'UNKNOWN': 'Nie potwierdzono rozliczenia',
      'PAUSED': 'AI czeka na wznowienie',
      'CANCELLED': 'Analiza anulowana',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${job.scopeMilestoneId != null
                  ? 'Taski punktu: '
                  : job.phase == 'roadmap'
                  ? '1. Road Map: '
                  : job.phase == 'tasks' && job.batchIndex != null
                  ? '2. Taski — partia ${job.batchIndex} z ${job.batchTotal}: '
                  : job.phase == 'tasks'
                  ? '2. Zadania botów: '
                  : ''}${pending ? 'Czeka na zatwierdzenie' : labels[job.status]!}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (_active(job)) const LinearProgressIndicator(),
            if (job.summary != null) Text(job.summary!),
            if (job.updatedTaskCount > 0)
              Text(
                'Dopracowano lub przydzielono istniejących tasków: ${job.updatedTaskCount}',
              ),
            if (job.repositoryEvidence case final repository?) ...[
              const SizedBox(height: 8),
              SelectableText(
                'Analizowany kod: ${repository.branch}\nSHA: ${repository.commit}',
              ),
              Text(
                'Przeczytane pliki (${repository.paths.length}): ${repository.paths.join(', ')}',
              ),
              const Text(
                'To ograniczony wycinek kodu, nie audyt całego repozytorium. '
                'Zmiana SHA przed zatwierdzeniem wymaga nowej analizy.',
              ),
              if (repository.partial)
                const Text(
                  'Limit kontekstu: część pasujących plików pominięto.',
                ),
            ],
            if (job.proposal != null) ...[
              if (job.applied &&
                  milestones.any(
                    (step) => (step['taskIds'] as List? ?? const []).isNotEmpty,
                  ))
                Text(
                  'Uporządkowano istniejących tasków: ${milestones.fold<int>(0, (sum, step) => sum + ((step['taskIds'] as List?)?.length ?? 0))}. '
                  'Są przypisane do zatwierdzonych etapów funkcjonalnych.',
                ),
              if (pending)
                Text(
                  'Nowe etapy: ${milestones.where((step) => step['existingMilestoneId'] == null).length} · '
                  'Etapy do uzupełnienia: ${milestones.where((step) => step['existingMilestoneId'] != null).length}. '
                  'Taski botów powstaną po zatwierdzeniu.',
                ),
              if (pending)
                Text(
                  'Istniejące taski do uporządkowania: ${milestones.fold<int>(0, (sum, step) => sum + ((step['taskIds'] as List?)?.length ?? 0))}. '
                  'Zachowamy ID i przypisania. Proponowane zawężenia szerokich tasków pokazano przy etapach.',
                ),
              Text(
                job.applied
                    ? job.phase == 'roadmap'
                          ? 'Road Map zapisana. Postęp rozpisywania zadań botów jest widoczny w tym oknie.'
                          : 'Plan zatwierdzony i zapisany.'
                    : milestones.isEmpty
                    ? 'Analiza nie znalazła brakującego zakresu. Nie dodano etapów ani zadań.'
                    : 'Propozycja — nie zmieniono Road Map ani zadań.',
              ),
              if (pending)
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: onApprove == null
                          ? null
                          : () => onApprove!('append'),
                      child: const Text('Połącz z Road Map'),
                    ),
                    OutlinedButton(
                      onPressed: onApprove == null
                          ? null
                          : () => onApprove!('replace'),
                      child: const Text('Zastąp planowane etapy'),
                    ),
                  ],
                ),
              for (final step in job.proposal!['milestones'] as List)
                ExpansionTile(
                  title: Text(step['title'] as String),
                  subtitle: Text(
                    'Termin: ${step['dueDate'] ?? 'nie ustalono'} · Zależności: ${(step['dependsOn'] as List).join(', ')}'
                    '${(step['taskRefinements'] as List? ?? const []).isEmpty ? '' : '\nPodział szerokich tasków: ${(step['taskRefinements'] as List).length}'}',
                  ),
                  children: [
                    Text(step['description'] as String),
                    if (step['existingMilestoneId'] != null)
                      const Text(
                        'Uzupełnienie istniejącego etapu — bez duplikatu.',
                      ),
                    if ((step['taskIds'] as List? ?? const []).isNotEmpty)
                      Text(
                        'Przeniesienie oczekujących tasków: ${(step['taskIds'] as List).length}',
                      ),
                    for (final edit
                        in step['taskRefinements'] as List? ?? const [])
                      ListTile(
                        leading: const Icon(Icons.content_cut),
                        title: Text('Zawężenie taska: ${edit['title']}'),
                        subtitle: Text(
                          '${edit['description']}\n'
                          '${(edit['acceptanceCriteria'] as List).join('\n')}',
                        ),
                      ),
                    for (final task in (job.proposal!['tasks'] as List).where(
                      (task) => task['milestoneKey'] == step['key'],
                    ))
                      ListTile(
                        title: Text(task['title'] as String),
                        subtitle: Text(
                          'Bot: ${task['botId']} · ${task['priority']} · ${task['estimatedMinutes']} min\n'
                          'Zależności: ${(task['dependsOn'] as List).join(', ')}\n'
                          '${(task['acceptanceCriteria'] as List).join('\n')}',
                        ),
                      ),
                  ],
                ),
            ],
            if (job.addedTaskCount != null)
              Text('Dodano tasków: ${job.addedTaskCount}'),
            if (job.errorMessage != null) Text(job.errorMessage!),
            if (job.stagedError != null)
              Text(
                'Rozpisywanie kolejnych etapów zatrzymane: ${job.stagedError}. Pozostało etapów: ${job.pendingStageCount}.',
              ),
            if (job.status == 'PAUSED' ||
                (job.phase == 'tasks' && job.status == 'FAILED') ||
                job.stagedError != null)
              OutlinedButton(
                onPressed: onRetry,
                child: Text(
                  job.status == 'PAUSED'
                      ? 'Wznów'
                      : job.status == 'COMPLETED'
                      ? 'Wyceń i zatwierdź kolejną partię'
                      : 'Ponów rozpisanie zadań botów',
                ),
              ),
            if (job.estimatedCostMicros != null)
              Text(
                'Koszt: ${formatTokenMicros(job.estimatedCostMicros!)} tokenów',
              ),
            if (job.reservationHeldMicros > 0)
              Text(
                'Rezerwacja: ${formatTokenMicros(job.reservationHeldMicros)} tokenów',
              ),
            if (job.status == 'UNKNOWN')
              const Text(
                'Rezerwacja pozostaje zajęta do wyjaśnienia rozliczenia. Nie ponowiono wywołania.',
              ),
          ],
        ),
      ),
    );
  }
}
