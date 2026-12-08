import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

import 'token_confirmation.dart';

const _sessionKey = 'control_center.session';
const _csrfKey = 'control_center.csrf';
const _oauthStateKey = 'control_center.oauth_state';
const _assistantConversationStorageKey =
    'control_center.assistant_conversation';
final _tokenQuoteHandlerZoneKey = Object();
final _sendTimeoutZoneKey = Object();
const _configuredApiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://staging.copilotcontrolcenter.com/api',
);
final _apiBaseUrl = kIsWeb
    ? Uri.base.resolve('/api').toString()
    : _configuredApiBaseUrl;

const _apiErrorMessages = <String, String>{
  'TOKENS_INSUFFICIENT': 'Za mało tokenów. Wybierz subskrypcję lub doładuj konto w panelu konta po lewej stronie.',
  'TOKEN_REQUEST_KEY_CONFLICT': 'To żądanie doładowania dotyczyło innego pakietu. Odśwież saldo przed kolejnym doładowaniem.',
  'AI_TOKEN_QUOTE_EXPIRED':
      'Wycena wygasła. Uruchom akcję ponownie, aby wyświetlić aktualny koszt.',
  'AI_TOKEN_QUOTE_INVALID':
      'Nieprawidłowa wycena tokenów. Uruchom akcję ponownie.',
  'AI_TOKEN_QUOTE_CHANGED':
      'Dane akcji lub model zmieniły się po wycenie. Potwierdź nowy koszt.',
  'AI_TOKEN_QUOTE_FAILED':
      'Nie udało się wycenić akcji. Nie uruchomiono generowania.',
  'AI_JOB_BUDGET_TOO_LOW': 'Za mało tokenów dla wybranego zakresu. Sprawdź saldo i potwierdź nową wycenę.',
  'AI_ASSISTANT_DAILY_LIMIT':
      'Wykorzystano limit pytań asystenta. Odpowiedzi z FAQ są nadal dostępne.',
  'AI_ASSISTANT_GLOBAL_LIMIT':
      'Dzienny limit asystenta został wykorzystany. Spróbuj ponownie później.',
  'AI_ASSISTANT_INPUT_TOO_LARGE':
      'Pytanie jest zbyt długie. Skróć je i spróbuj ponownie.',
  'AI_ANALYSIS_NOT_ACTIVE': 'To zadanie AI nie jest już aktywne.',
  'PROJECT_BRIEF_APPROVAL_REQUIRED':
      'Przed generowaniem PDF przejrzyj i zatwierdź propozycję specyfikacji.',
  'PROJECT_BRIEF_SPECIFICATION_INVALID': 'Propozycja specyfikacji jest nieaktualna. Uruchom analizę ankiety ponownie.',
  'PROJECT_BRIEF_BUDGET_EXHAUSTED': 'Zatwierdzona pula tokenów została wykorzystana. Potwierdź kolejną partię przed generowaniem.',
  'AI_LIMITS_REPLACED_BY_TOKENS':
      'Akcje rozliczamy z portfela tokenów w panelu konta po lewej stronie.',
  'AI_ANALYSIS_BUDGET_EXCEEDED': 'Dane przekroczyły potwierdzoną rezerwację tokenów. Wyceń akcję ponownie. Nie uruchomiono płatnego wywołania.',
  'AI_SOURCE_CHANGED': 'Projekt lub zadania zmieniły się po analizie. Wygeneruj plan dla aktualnych danych.',
  'AI_PROPOSAL_SUPERSEDED': 'Ta propozycja została zastąpiona. Zatwierdź lub popraw najnowszą analizę.',
  'AI_PLAN_HAS_TASKS': 'Nie można usunąć etapów z istniejącymi zadaniami. Użyj połączenia planów.',
  'AI_REQUEST_KEY_CONFLICT': 'To żądanie dotyczy innych wskazówek. Zamknij okno i rozpocznij nową analizę.',
  'AI_ANALYSIS_ACTIVE':
      'Analiza jest już w kolejce lub trwa. Poczekaj na jej wynik.',
  'AI_PLAN_NO_CHANGES': 'Analiza nie znalazła zmian do zatwierdzenia.',
  'AI_TASK_MOVE_INVALID':
      'Można przenosić tylko oczekujące taski bez historii wykonania.',
  'AI_TASK_REFINEMENT_INVALID': 'Nie można zawęzić taska, który rozpoczął pracę lub zmienił się po analizie.',
  'AI_MILESTONE_DEPENDENCY_INVALID': 'Plan tworzy cykl lub odwołuje się do nieistniejącego etapu. Opisz poprawki do zależności.',
  'ROADMAP_TASK_DEPENDENCY_INVALID': 'Plan etapów musi zachować zależności istniejących tasków. Popraw kolejność etapów.',
  'ACCOUNT_ALREADY_EXISTS': 'Konto z tym adresem e-mail już istnieje.',
  'EMAIL_ALREADY_IN_USE': 'Ten adres e-mail jest już używany.',
  'BOT_NOT_FOUND': 'Nie znaleziono bota.',
  'COPILOT_TASK_NOT_FOUND':
      'Nie znaleziono potwierdzonego zadania Copilot dla tego etapu.',
  'COPILOT_TASK_SUBMISSION_UNCONFIRMED': 'Nie wiadomo, czy GitHub przyjął poprzednie zadanie. Sprawdź zadania Copilot w repozytorium przed ponowieniem.',
  'EDITOR_NOT_CONFIGURED':
      'Edytor kodu nie jest jeszcze skonfigurowany na serwerze.',
  'GITHUB_ACCOUNT_NOT_AVAILABLE':
      'Konto GitHub jest niedostępne lub wymaga ponownej autoryzacji.',
  'GITHUB_AGENT_TASK_FORBIDDEN': 'GitHub odmówił dostępu. Sprawdź plan Copilot i uprawnienia „Agent tasks” w repozytorium.',
  'GITHUB_AGENT_TASK_RATE_LIMITED': 'GitHub tymczasowo ograniczył liczbę uruchamianych zadań. Spróbuj później.',
  'GITHUB_AGENT_TASK_REJECTED': 'GitHub odrzucił żądanie uruchomienia zadania.',
  'GITHUB_OAUTH_NOT_CONFIGURED':
      'Logowanie GitHub nie jest jeszcze skonfigurowane.',
  'GITHUB_REAUTH_REQUIRED': 'Połącz ponownie konto GitHub, aby kontynuować.',
  'GITHUB_REPOSITORIES_INVALID':
      'GitHub zwrócił nieprawidłową listę repozytoriów.',
  'GITHUB_REPOSITORIES_UNAVAILABLE':
      'Nie udało się pobrać repozytoriów z GitHuba.',
  'GITHUB_REPOSITORY_MISMATCH':
      'Wybierz repozytorium zweryfikowane przez GitHub.',
  'GITHUB_REPOSITORY_NOT_FOUND':
      'Nie znaleziono repozytorium lub nie masz do niego dostępu.',
  'GITHUB_REPOSITORY_READ_ONLY':
      'Wybrane konto GitHub musi mieć prawo zapisu w repozytorium.',
  'GITHUB_SCAN_FAILED':
      'Nie udało się pobrać kompletnego stanu repozytorium z GitHub.',
  'GITHUB_SCAN_FORBIDDEN':
      'GitHub odmówił dostępu. Sprawdź uprawnienia konta do repozytorium.',
  'TASK_DEPENDENCY_CYCLE': 'Ta zależność utworzyłaby cykl w grafie zadań.',
  'TASK_DEPENDENCIES_UNMET': 'Nie można rozpocząć ani ukończyć zadania przed ukończeniem jego zależności.',
  'TASK_DEPENDENCY_INVALID':
      'Zależności muszą wskazywać zadania z tego samego projektu.',
  'TEAM_NAME_EXISTS': 'Zespół o tej nazwie już istnieje.',
  'PROJECT_REPOSITORY_REQUIRED':
      'Dodaj repozytorium GitHub do projektu przed skanowaniem.',
  'INVALID_CREDENTIALS': 'Nieprawidłowy e-mail lub hasło.',
  'INVALID_CSRF_TOKEN':
      'Nie udało się zweryfikować żądania. Odśwież stronę i spróbuj ponownie.',
  'INVALID_OAUTH_STATE':
      'Nie udało się zweryfikować logowania GitHub. Zaloguj się ponownie.',
  'INVALID_ORIGIN': 'Żądanie pochodzi z niedozwolonego adresu.',
  'INVALID_REQUEST': 'Przesłane dane są nieprawidłowe.',
  'INVALID_STAGE_ORDER':
      'Numery etapów muszą być unikalne i kolejne, zaczynając od 1.',
  'INVALID_STAGE_TRANSITION': 'Nie można zmienić statusu etapu w ten sposób.',
  'LOCAL_ACCOUNT_REQUIRED': 'Najpierw zaloguj się do aplikacji.',
  'NOTIFICATION_NOT_FOUND':
      'Powiadomienie nie istnieje lub zostało już odczytane.',
  'PULL_REQUEST_NOT_FOUND': 'Nie znaleziono pull requesta.',
  'PULL_REQUEST_UNAVAILABLE': 'Nie udało się pobrać pull requesta z GitHuba.',
  'PDF_INVALID': 'Wybrany plik nie jest prawidłowym PDF-em.',
  'PDF_PARSE_FAILED': 'Nie udało się odczytać tego PDF-a.',
  'PDF_PARSER_UNAVAILABLE': 'Parser PDF nie jest dostępny na serwerze.',
  'PDF_TEXT_NOT_FOUND':
      'PDF nie zawiera odczytywalnego tekstu. OCR nie jest skonfigurowane.',
  'PDF_TEXT_TOO_LARGE': 'Tekst w tym PDF-ie przekracza limit serwera.',
  'PDF_TOO_LARGE': 'Maksymalny rozmiar PDF-a to 10 MB.',
  'PROJECT_BRIEF_SUPERSEDED':
      'PDF projektu zmienił się. Odśwież go i otwórz ponownie.',
  'PROJECT_NOT_FOUND': 'Nie znaleziono projektu.',
  'DOCUMENT_NOT_FOUND': 'Nie znaleziono dokumentu.',
  'DOCUMENT_VERSION_CONFLICT':
      'Dokument zmienił się podczas przesyłania. Spróbuj ponownie.',
  'REVIEW_EVIDENCE_REQUIRED': 'Zatwierdzenie wymaga zielonego CI, aktualnego preview i testów manualnych. Te dowody nie są jeszcze skonfigurowane.',
  'STAGE_CHANGED_CONCURRENTLY':
      'Etap zmienił status. Odśwież widok i spróbuj ponownie.',
  'STAGE_NOT_FOUND': 'Nie znaleziono etapu.',
  'UNAUTHENTICATED': 'Zaloguj się, aby kontynuować.',
  'ATTACHMENT_TARGET_UNAVAILABLE':
      'Nie można teraz zmienić tych załączników. Odśwież widok.',
  'ATTACHMENTS_TOO_LARGE':
      'Łączny rozmiar załączników nie może przekroczyć 30 MB.',
  'BOT_DEFINITION_NAME_EXISTS': 'Bot o tej nazwie już istnieje.',
  'BOT_DEFINITION_NOT_FOUND': 'Nie znaleziono definicji bota.',
  'BOT_DEFINITION_IN_USE':
      'Nie można usunąć definicji używanej przez istniejące boty.',
  'BOT_TEMPLATE_INVALID':
      'Konfiguracja szablonu łączy niekompatybilne role lub skille.',
  'BOT_TEMPLATE_VERSION_CONFLICT':
      'Szablon zmienił się w międzyczasie. Odśwież stronę i spróbuj ponownie.',
  'INVALID_BOT_CATALOG': 'Serwer zwrócił nieprawidłowy katalog ról i skilli.',
  'BOT_NOT_IN_TEAM': 'Przypisz zadanie botowi z tego zespołu.',
  'FILE_NOT_FOUND': 'Nie znaleziono pliku.',
  'FILE_REQUIRED': 'Wybierz niepusty plik.',
  'FILE_TOO_LARGE': 'Maksymalny rozmiar pliku to 10 MB.',
  'GITHUB_RATE_LIMITED': 'GitHub ograniczył liczbę żądań. Spróbuj później.',
  'INTEGRATION_NOT_CONFIGURED': 'Najpierw zapisz konfigurację tego adaptera.',
  'INTEGRATION_TEST_FAILED':
      'Nie udało się wysłać wiadomości. Sprawdź dane adaptera.',
  'INTEGRATION_DELIVERY_NOT_FOUND':
      'Nie znaleziono zapisanej dostawy do ponowienia.',
  'BOT_INTEGRATION_NOT_FOUND': 'Nie znaleziono przypisania adaptera do bota.',
  'NOTIFICATION_DELIVERY_FAILED': 'Usługa kanału nie przyjęła powiadomienia. Sprawdź jego konfigurację i spróbuj ponownie.',
  'EMAIL_ADDRESS_REQUIRED':
      'Dodaj adres e-mail do konta przed włączeniem powiadomień.',
  'EMAIL_MUST_MATCH_ACCOUNT':
      'Powiadomienia e-mail są wysyłane na adres przypisany do konta.',
  'DISCORD_NOT_CONNECTED': 'Najpierw połącz konto Discord.',
  'DISCORD_REAUTH_REQUIRED': 'Połącz konto Discord ponownie.',
  'DISCORD_BOT_NOT_CONFIGURED':
      'Centralny bot Discord nie jest skonfigurowany na serwerze.',
  'TELEGRAM_NOT_CONFIGURED':
      'Centralny bot Telegram nie jest skonfigurowany na serwerze.',
  'INVALID_TELEGRAM_WEBHOOK': 'Nie udało się potwierdzić webhooka Telegram.',
  'PUSH_UNAVAILABLE': 'Ta przeglądarka nie może włączyć Web Push.',
  'INVALID_PUSH_SUBSCRIPTION':
      'Przeglądarka nie zwróciła prawidłowej subskrypcji Web Push.',
  'GITHUB_REPOSITORY_FORBIDDEN':
      'Wybrane konto GitHub nie ma dostępu do repozytorium.',
  'INVALID_TEAM_HIERARCHY': 'Przełożony musi należeć do tego samego zespołu.',
  'PROJECT_CHANGED': 'Projekt się zmienił. Odśwież formularz.',
  'PROJECT_REPOSITORY_CHANGED':
      'Repozytorium GitHub różni się od zapisanego w projekcie.',
  'PROJECT_REPOSITORY_LOCKED':
      'Nie można zmienić repozytorium projektu z przypisanymi zespołami.',
  'REVISION_INSTRUCTIONS_REQUIRED': 'Opisz, co zespół ma poprawić.',
  'SDK_RUNTIME_REQUIRED':
      'Sesja Copilot SDK nie jest jeszcze gotowa. Bot nie został uruchomiony.',
  'SDK_COST_POLICY_CHANGED': 'Limit zmienił się w innym oknie. Wczytaj zapisany limit przed ponowną edycją.',
  'COST_ESTIMATE_CHANGED': 'Koszty zmieniły się w innym oknie. Wczytaj zapisane koszty przed ponownym zapisem.',
  'COST_ESTIMATE_MONTH_CHANGED': 'Rozpoczął się nowy miesiąc. Wczytaj zapisane koszty i uzupełnij dopłaty.',
  'SDK_METADATA_UNAVAILABLE': 'Odczyt kredytów GitHub Copilot nie jest jeszcze dostępny. Spróbuj ponownie później.',
  'TASK_HAS_DEPENDENTS':
      'Inne zadania zależą od tego zadania. Najpierw zmień ich zależności.',
  'TASK_NOT_FOUND': 'Nie znaleziono zadania.',
  'TEAM_CHANGED': 'Zespół się zmienił. Odśwież widok.',
  'TEAM_HIERARCHY_CYCLE': 'Hierarchia współpracy nie może zawierać cyklu.',
  'TEAM_INSTANCES_REQUIRED': 'Ten zespół wymaga osobnych instancji botów.',
  'TEAM_WORKING':
      'Zespół wykonuje pracę. Poczekaj na jej zakończenie przed zmianą botów.',
  'TEAM_MEMBERS_CHANGED': 'Członkowie zespołu się zmienili. Odśwież widok.',
  'TEAM_NOT_FOUND': 'Nie znaleziono zespołu.',
  'TEAM_PROJECT_REQUIRED': 'Najpierw przypisz zespół do projektu.',
  'TEAM_MEMBER_LIMIT': 'Zespół może mieć maksymalnie 20 botów.',
  'BOT_NOT_IDLE': 'Najpierw zakończ sesję bota.',
  'BOT_HAS_TASKS': 'Najpierw przypisz zadania innemu botowi lub je usuń.',
  'BOT_ALREADY_IN_TEAM': 'Ta rola jest już w zespole.',
  'TEAM_BOT_NOT_FOUND': 'Nie znaleziono członka zespołu.',
};

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient());

class ApiClient {
  final _workspaceFileChanges =
      ValueNotifier<({String projectId, int revision})?>(null);

  ValueListenable<({String projectId, int revision})?>
  get workspaceFileChanges => _workspaceFileChanges;

  void notifyWorkspaceFilesChanged(String projectId) {
    _workspaceFileChanges.value = (
      projectId: projectId,
      revision: (_workspaceFileChanges.value?.revision ?? 0) + 1,
    );
  }

  ApiClient({
    FlutterSecureStorage? storage,
    Dio? dio,
    this.confirmTokenQuote = confirmAiTokenQuote,
  }) : _storage = storage ?? const FlutterSecureStorage(),
       _dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: _apiBaseUrl,
               connectTimeout: const Duration(seconds: 20),
               receiveTimeout: const Duration(seconds: 15),
               sendTimeout: const Duration(seconds: 15),
               headers: const {'Accept': 'application/json'},
             ),
           ) {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final session = await _storage.read(key: _sessionKey);
          if (session != null && session.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $session';
            final csrf = await _storage.read(key: _csrfKey);
            if (csrf != null && csrf.isNotEmpty) {
              options.headers['X-CSRF-Token'] = csrf;
            }
          }
          final actingAsUserId = _adminActAsUserId;
          if (actingAsUserId == null) {
            options.headers.remove('X-Admin-Act-As');
          } else {
            options.headers['X-Admin-Act-As'] = actingAsUserId;
          }
          handler.next(options);
        },
      ),
    );
  }

  final FlutterSecureStorage _storage;
  final Dio _dio;
  final Future<bool> Function(Map<String, dynamic>) confirmTokenQuote;
  String? _adminActAsUserId;

  void setAdminActAsUser(String? userId) {
    _adminActAsUserId = userId;
  }

  Future<Map<String, dynamic>> generateProjectBriefUiScreen({
    required String projectId,
    required String requestKey,
    required String prompt,
    required Map<String, dynamic> survey,
    required List<String> referenceImageIds,
    required Future<bool> Function(Map<String, dynamic>) onTokenQuote,
  }) => requestWithTokenQuote(
    '/workspace/projects/${Uri.encodeComponent(projectId)}/brief-ui/screens/generate',
    method: 'POST',
    data: {
      'requestKey': requestKey,
      'prompt': prompt,
      'survey': survey,
      'referenceImageIds': referenceImageIds,
    },
    onTokenQuote: onTokenQuote,
  );

  Future<Map<String, dynamic>> suggestProjectBriefSurvey({
    required String projectId,
    required String requestKey,
    required String prompt,
    required Map<String, dynamic> survey,
    Map<String, dynamic>? teamContext,
    bool generateReferenceImages = false,
    bool generateQuestions = false,
    bool generateModules = false,
    Future<bool> Function(Map<String, dynamic>)? onTokenQuote,
  }) {
    final path =
        '/workspace/projects/${Uri.encodeComponent(projectId)}/brief-survey/suggest';
    final data = {
      'requestKey': requestKey,
      'prompt': prompt,
      'survey': survey,
      'teamContext': ?teamContext,
      'generateReferenceImages': generateReferenceImages,
      'generateQuestions': generateQuestions,
      if (generateModules) 'generateModules': true,
    };
    if (onTokenQuote == null) {
      return request(
        path,
        method: 'POST',
        data: data,
        receiveTimeout: const Duration(minutes: 3),
      );
    }

    return requestWithTokenQuote(
      path,
      method: 'POST',
      data: data,
      onTokenQuote: onTokenQuote,
    );
  }

  Future<Map<String, dynamic>> createWorkspaceProjectDraft({
    required String name,
    required String description,
    required String brief,
    required String githubAccountId,
    required String repository,
  }) => request(
    '/workspace/projects',
    method: 'POST',
    data: {
      'name': name,
      'description': description,
      'brief': brief,
      'projectType': 'APPLICATION_CREATION',
      'githubAccountId': githubAccountId,
      'repository': repository,
      'draft': true,
    },
  );

  Future<Map<String, dynamic>?> readProjectBriefDraft(String projectId) async {
    final response = await request(
      '/workspace/projects/${Uri.encodeComponent(projectId)}/brief-survey',
    );
    final serverDraft = response['draft'];
    if (serverDraft is Map<String, dynamic>) return serverDraft;
    if (serverDraft != null) {
      throw const FormatException('Serwer zwrócił nieprawidłowy stan ankiety.');
    }
    final local = await _storage.read(
      key: 'control_center.brief_draft.$projectId',
    );
    if (local == null) return null;
    final decoded = jsonDecode(local);
    if (decoded is! Map) {
      throw const FormatException(
        'Zapisana wersja robocza ankiety jest nieprawidłowa.',
      );
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<void> saveProjectBriefDraft(
    String projectId,
    Map<String, dynamic> draft,
  ) async {
    await request(
      '/workspace/projects/${Uri.encodeComponent(projectId)}/brief-survey',
      method: 'PUT',
      data: draft,
    );
    await _storage.delete(key: 'control_center.brief_draft.$projectId');
  }

  Future<Map<String, dynamic>?> readWorkspaceAssistantConversation(
    String userId,
  ) async {
    final value = await _storage.read(
      key: '$_assistantConversationStorageKey.$userId',
    );
    if (value == null) return null;
    final decoded = jsonDecode(value);
    if (decoded is! Map) {
      throw const FormatException(
        'Zapisana rozmowa asystenta ma nieprawidłowy format.',
      );
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<void> saveWorkspaceAssistantConversation(
    String userId,
    Map<String, dynamic> conversation,
  ) => _storage.write(
    key: '$_assistantConversationStorageKey.$userId',
    value: jsonEncode(conversation),
  );

  Future<void> clearProjectBriefDraft(String projectId) async {
    await request(
      '/workspace/projects/${Uri.encodeComponent(projectId)}/brief-survey',
      method: 'DELETE',
    );
    await _storage.delete(key: 'control_center.brief_draft.$projectId');
  }

  Future<void> restartProjectBriefGeneration(String projectId) async {
    await request(
      '/workspace/projects/${Uri.encodeComponent(projectId)}/brief-generations/reset',
      method: 'POST',
      connectTimeout: const Duration(seconds: 45),
      receiveTimeout: const Duration(seconds: 45),
    );
    await _storage.delete(key: 'control_center.brief_draft.$projectId');
  }

  Future<void> registerAccount({
    required String email,
    required String password,
    String? displayName,
  }) async {
    final response = await request(
      '/auth/register',
      method: 'POST',
      data: {
        'email': email,
        'password': password,
        if (displayName != null && displayName.trim().isNotEmpty)
          'displayName': displayName.trim(),
      },
    );
    await _storeSession(response);
  }

  Future<void> signIn({required String email, required String password}) async {
    final response = await request(
      '/auth/login',
      method: 'POST',
      data: {'email': email, 'password': password},
    );
    await _storeSession(response);
  }

  Future<Map<String, dynamic>> loadSession() async {
    final response = await request('/session', withCredentials: true);
    final user = response['user'];
    if (user is! Map ||
        user['id'] is! String ||
        (user['id'] as String).isEmpty ||
        response['githubAccounts'] is! List) {
      throw const ApiException(
        'INVALID_SESSION_RESPONSE',
        'Serwer zwrócił nieprawidłowe dane sesji.',
      );
    }
    return response;
  }

  Future<Map<String, dynamic>> createProject({
    required String name,
    required String description,
    String? repository,
  }) => request(
    '/projects',
    method: 'POST',
    data: {
      'name': name,
      'description': description,
      if (repository != null && repository.isNotEmpty) 'repository': repository,
    },
  );

  Future<List<Map<String, dynamic>>> searchCommunityMembers(
    String query,
  ) async {
    final response = await request(
      '/community/members',
      queryParameters: {'query': query},
    );
    final members = response['members'];
    if (members is! List || members.any((member) => member is! Map)) {
      throw const ApiException(
        'INVALID_COMMUNITY_RESPONSE',
        'Serwer zwrócił nieprawidłową listę użytkowników.',
      );
    }
    return members
        .cast<Map>()
        .map((member) => Map<String, dynamic>.from(member))
        .toList();
  }

  Future<List<Map<String, dynamic>>> loadCommunityConversations() async {
    final response = await request('/community/conversations');
    final conversations = response['conversations'];
    if (conversations is! List ||
        conversations.any((conversation) => conversation is! Map)) {
      throw const ApiException(
        'INVALID_COMMUNITY_RESPONSE',
        'Serwer zwrócił nieprawidłową listę rozmów.',
      );
    }
    return conversations
        .cast<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Future<Map<String, dynamic>> openCommunityConversation(String recipientId) =>
      request(
        '/community/conversations',
        method: 'POST',
        data: {'recipientId': recipientId},
      );

  Future<List<Map<String, dynamic>>> loadCommunityMessages(
    String conversationId,
  ) async {
    final response = await request(
      '/community/conversations/${Uri.encodeComponent(conversationId)}/messages',
    );
    final messages = response['messages'];
    if (messages is! List || messages.any((message) => message is! Map)) {
      throw const ApiException(
        'INVALID_COMMUNITY_RESPONSE',
        'Serwer zwrócił nieprawidłową historię wiadomości.',
      );
    }
    return messages
        .cast<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Future<Map<String, dynamic>> sendCommunityMessage({
    required String conversationId,
    required String content,
  }) => request(
    '/community/conversations/${Uri.encodeComponent(conversationId)}/messages',
    method: 'POST',
    data: {'content': content},
  );

  Future<void> markCommunityConversationRead(String conversationId) async {
    await request(
      '/community/conversations/${Uri.encodeComponent(conversationId)}/read',
      method: 'POST',
    );
  }

  String communityMediaUrl(String mediaId) =>
      '$baseUrl/community/media/${Uri.encodeComponent(mediaId)}';

  Future<Map<String, dynamic>> uploadCommunityMedia({
    required String filename,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    // Videos can be up to 30 MB, far beyond the default 15 s send timeout.
    final response = await runZoned(
      () => request(
        '/community/media',
        method: 'POST',
        data: {
          'filename': filename,
          'mimeType': mimeType,
          'contentBase64': base64Encode(bytes),
        },
      ),
      zoneValues: {_sendTimeoutZoneKey: const Duration(minutes: 5)},
    );
    final media = response['media'];
    if (media is! Map || media['id'] is! String) {
      throw const ApiException(
        'INVALID_COMMUNITY_RESPONSE',
        'Serwer nie zwrócił identyfikatora przesłanego pliku.',
      );
    }
    return Map<String, dynamic>.from(media);
  }

  Future<List<Map<String, dynamic>>> loadCommunityPublications() async {
    final response = await request('/community/projects');
    final publications = response['publications'];
    if (publications is! List || publications.any((item) => item is! Map)) {
      throw const ApiException(
        'INVALID_COMMUNITY_RESPONSE',
        'Serwer zwrócił nieprawidłową listę publikacji.',
      );
    }
    return publications
        .cast<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Future<Map<String, dynamic>> loadCommunityProjectPreview(String projectId) =>
      request('/community/projects/preview/${Uri.encodeComponent(projectId)}');

  Future<Set<String>> loadCommunityPublishedProjectIds() async {
    final response = await request('/community/projects/published-ids');
    final ids = response['projectIds'];
    if (ids is! List || ids.any((id) => id is! String)) {
      throw const ApiException(
        'INVALID_COMMUNITY_RESPONSE',
        'Serwer zwrócił nieprawidłową listę opublikowanych projektów.',
      );
    }
    return ids.cast<String>().toSet();
  }

  Future<Map<String, dynamic>> publishCommunityProject(
    Map<String, dynamic> publication,
  ) => request('/community/projects', method: 'POST', data: publication);

  Future<void> deleteCommunityPublication(String publicationId) async {
    await request(
      '/community/projects/${Uri.encodeComponent(publicationId)}',
      method: 'DELETE',
    );
  }

  List<Map<String, dynamic>> _communityList(
    Map<String, dynamic> response,
    String key,
    String message,
  ) {
    final items = response[key];
    if (items is! List || items.any((item) => item is! Map)) {
      throw ApiException('INVALID_COMMUNITY_RESPONSE', message);
    }
    return items
        .cast<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Map<String, dynamic> _communityMap(
    Map<String, dynamic> response,
    String key,
    String message,
  ) {
    final value = response[key];
    if (value is! Map) {
      throw ApiException('INVALID_COMMUNITY_RESPONSE', message);
    }
    return Map<String, dynamic>.from(value);
  }

  Future<Map<String, Map<String, dynamic>>> loadCommunityProjectStats() async {
    final stats = _communityMap(
      await request('/community/project-stats'),
      'stats',
      'Serwer zwrócił nieprawidłowe statystyki projektów.',
    );
    return {
      for (final entry in stats.entries)
        if (entry.value is Map)
          entry.key: Map<String, dynamic>.from(entry.value as Map),
    };
  }

  Future<Map<String, dynamic>> rateCommunityProject(
    String publicationId,
    int value,
  ) async => _communityMap(
    await request(
      '/community/projects/${Uri.encodeComponent(publicationId)}/rating',
      method: 'PUT',
      data: {'value': value},
    ),
    'stats',
    'Serwer nie zwrócił oceny projektu.',
  );

  Future<void> setCommunityProjectSaved(
    String publicationId, {
    required bool saved,
  }) async {
    await request(
      '/community/projects/${Uri.encodeComponent(publicationId)}/save',
      method: saved ? 'PUT' : 'DELETE',
    );
  }

  Future<Map<String, dynamic>> recordCommunityDownload(
    String publicationId,
  ) async => _communityMap(
    await request(
      '/community/projects/${Uri.encodeComponent(publicationId)}/download',
      method: 'POST',
    ),
    'stats',
    'Serwer nie zwrócił liczby pobrań.',
  );

  Future<List<Map<String, dynamic>>> loadCommunityListings() async =>
      _communityList(
        await request('/community/listings'),
        'listings',
        'Serwer zwrócił nieprawidłową listę ogłoszeń.',
      );

  Future<Map<String, dynamic>> createCommunityListing(
    Map<String, dynamic> listing,
  ) async => _communityMap(
    await request('/community/listings', method: 'POST', data: listing),
    'listing',
    'Serwer nie zwrócił zapisanego ogłoszenia.',
  );

  Future<void> deleteCommunityListing(String listingId) async {
    await request(
      '/community/listings/${Uri.encodeComponent(listingId)}',
      method: 'DELETE',
    );
  }

  /// [target] is `projects` or `listings`.
  Future<List<Map<String, dynamic>>> loadCommunityComments(
    String target,
    String id,
  ) async => _communityList(
    await request('/community/$target/${Uri.encodeComponent(id)}/comments'),
    'comments',
    'Serwer zwrócił nieprawidłową listę komentarzy.',
  );

  Future<Map<String, dynamic>> postCommunityComment(
    String target,
    String id, {
    required String body,
    List<String> attachmentIds = const [],
  }) async => _communityMap(
    await request(
      '/community/$target/${Uri.encodeComponent(id)}/comments',
      method: 'POST',
      data: {'body': body, 'attachmentIds': attachmentIds},
    ),
    'comment',
    'Serwer nie zwrócił zapisanego komentarza.',
  );

  Future<Map<String, dynamic>> loadCommunityMemberProfile(
    String memberId,
  ) async => _communityMap(
    await request('/community/members/${Uri.encodeComponent(memberId)}'),
    'profile',
    'Serwer zwrócił nieprawidłowy profil.',
  );

  Future<Map<String, dynamic>> setCommunityFollow(
    String memberId, {
    required bool following,
  }) => request(
    '/community/members/${Uri.encodeComponent(memberId)}/follow',
    method: following ? 'PUT' : 'DELETE',
  );

  Future<Map<String, dynamic>> createTeam({
    required String name,
    required String description,
  }) => request(
    '/teams',
    method: 'POST',
    data: {'name': name, 'description': description},
  );

  Future<void> setTeamBot({
    required String teamId,
    required String botId,
    required bool assigned,
  }) async {
    await request(
      '/teams/$teamId/bots/$botId',
      method: assigned ? 'POST' : 'DELETE',
      data: assigned ? {'botId': botId} : null,
    );
  }

  Future<Map<String, dynamic>> createProjectTask({
    required String projectId,
    required String title,
    required String description,
    required List<String> dependencyIds,
  }) => request(
    '/projects/$projectId/tasks',
    method: 'POST',
    data: {
      'title': title,
      'description': description,
      'dependencyIds': dependencyIds,
    },
  );

  Future<Map<String, dynamic>> updateProjectTask({
    required String taskId,
    required String status,
  }) => request('/tasks/$taskId', method: 'PATCH', data: {'status': status});

  Future<void> updateProjectTaskDependencies({
    required String taskId,
    required List<String> dependencyIds,
  }) async {
    await request(
      '/tasks/$taskId/dependencies',
      method: 'PUT',
      data: {'dependencyIds': dependencyIds},
    );
  }

  Future<Map<String, dynamic>> createProjectMessage({
    required String projectId,
    required String content,
  }) => request(
    '/projects/$projectId/messages',
    method: 'POST',
    data: {'content': content},
  );

  Future<Map<String, dynamic>> createProjectHelpRequest({
    required String projectId,
    required String title,
    required String description,
  }) => request(
    '/projects/$projectId/help-requests',
    method: 'POST',
    data: {'title': title, 'description': description},
  );

  Future<Map<String, dynamic>> resolveProjectHelpRequest({
    required String projectId,
    required String helpRequestId,
  }) => request(
    '/projects/$projectId/help-requests/$helpRequestId',
    method: 'PATCH',
    data: {'status': 'RESOLVED'},
  );

  Future<Map<String, dynamic>> createProjectCheckpoint({
    required String projectId,
    required String title,
    required String notes,
    String? commitSha,
    String? progressStage,
  }) => request(
    '/projects/$projectId/checkpoints',
    method: 'POST',
    data: {
      'title': title,
      'notes': notes,
      if (commitSha case final String sha when sha.isNotEmpty) 'commitSha': sha,
      if (progressStage case final String stage) 'progressStage': stage,
    },
  );

  Future<Map<String, dynamic>> scanProject({
    required String projectId,
    required String githubAccountId,
  }) => request(
    '/projects/$projectId/scan',
    method: 'POST',
    data: {'githubAccountId': githubAccountId},
  );

  Future<void> setProjectRepository({
    required String projectId,
    required String repository,
  }) async {
    await request(
      '/projects/$projectId',
      method: 'PATCH',
      data: {'repository': repository},
    );
  }

  Future<Map<String, dynamic>> uploadProjectPdf({
    required String projectId,
    required String filename,
    required Uint8List bytes,
    String? teamId,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/projects/$projectId/documents',
        queryParameters: {'filename': filename, 'teamId': ?teamId},
        data: bytes,
        options: Options(contentType: 'application/pdf'),
      );
      return response.data ?? <String, dynamic>{};
    } on DioException catch (error) {
      throw _apiExceptionFromDio(error);
    }
  }

  Future<Map<String, dynamic>> getProjectDocumentVersion({
    required String documentId,
    required int version,
  }) => request('/documents/$documentId/versions/$version');

  Future<Uint8List> downloadProjectDocument({
    required String documentId,
    required int version,
  }) async {
    try {
      final response = await _dio.get<List<int>>(
        '/documents/$documentId/versions/$version/download',
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) {
        throw const ApiException(
          'EMPTY_DOCUMENT',
          'Serwer zwrócił pusty plik.',
        );
      }
      return Uint8List.fromList(bytes);
    } on DioException catch (error) {
      throw _apiExceptionFromDio(error);
    }
  }

  Future<void> deleteProjectDocument(String documentId) async {
    await request('/documents/$documentId', method: 'DELETE');
  }

  Future<Map<String, dynamic>> uploadWorkspaceFile({
    required String collection,
    required String ownerId,
    required String filename,
    required Uint8List bytes,
  }) async {
    if (!const {'projects', 'messages', 'revisions'}.contains(collection)) {
      throw ArgumentError.value(
        collection,
        'collection',
        'Unknown file collection',
      );
    }
    final result = await _uploadWorkspaceFile(
      path: '/workspace/$collection/${Uri.encodeComponent(ownerId)}/files',
      filename: filename,
      bytes: bytes,
      maxBytes: 10 * 1024 * 1024,
      sizeError: 'Wybierz niepusty plik o rozmiarze do 10 MB.',
    );
    if (collection == 'projects') notifyWorkspaceFilesChanged(ownerId);
    return result;
  }

  Future<Map<String, dynamic>> uploadProjectBriefReferenceImage({
    required String projectId,
    required String filename,
    required Uint8List bytes,
  }) => _uploadWorkspaceFile(
    path:
        '/workspace/projects/${Uri.encodeComponent(projectId)}/brief-reference-images',
    filename: filename,
    bytes: bytes,
    maxBytes: 50 * 1024 * 1024,
    sizeError: 'Wybierz prawidłowe zdjęcie PNG/JPEG o rozmiarze do 50 MB.',
    sendTimeout: const Duration(minutes: 5),
    receiveTimeout: const Duration(minutes: 3),
  );

  Future<Map<String, dynamic>> _uploadWorkspaceFile({
    required String path,
    required String filename,
    required Uint8List bytes,
    required int maxBytes,
    required String sizeError,
    Duration? sendTimeout,
    Duration? receiveTimeout,
  }) async {
    if (bytes.isEmpty) {
      throw const ApiException('FILE_REQUIRED', 'Wybierz niepusty plik.');
    }
    if (bytes.length > maxBytes) {
      throw ApiException('FILE_TOO_LARGE', sizeError);
    }
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        path,
        queryParameters: {'filename': filename},
        data: bytes,
        options: Options(
          contentType: 'application/octet-stream',
          sendTimeout: sendTimeout,
          receiveTimeout: receiveTimeout,
        ),
      );
      final result = response.data;
      if (result == null || result['file'] is! Map<String, dynamic>) {
        throw const ApiException(
          'INVALID_FILE_RESPONSE',
          'Serwer nie potwierdził zapisu pliku.',
        );
      }
      return result;
    } on DioException catch (error) {
      throw _apiExceptionFromDio(error);
    }
  }

  Future<Map<String, dynamic>> importProjectBriefPdf({
    required String projectId,
    required String sourceAnalysisId,
    required String sourceUpdatedAt,
    required String filename,
    required Uint8List bytes,
  }) async {
    if (bytes.isEmpty || bytes.length > 10 * 1024 * 1024) {
      throw const ApiException(
        'FILE_SIZE_INVALID',
        'Wybierz edytowany PDF o rozmiarze do 10 MB.',
      );
    }
    if (String.fromCharCodes(bytes.take(5)) != '%PDF-') {
      throw const ApiException(
        'PDF_INVALID',
        'Wybrany plik nie wygląda na dokument PDF.',
      );
    }
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/workspace/projects/${Uri.encodeComponent(projectId)}/brief-editor/import',
        queryParameters: {
          'sourceAnalysisId': sourceAnalysisId,
          'sourceUpdatedAt': sourceUpdatedAt,
          'filename': filename,
        },
        data: bytes,
        options: Options(contentType: 'application/pdf'),
      );
      final result = response.data;
      if (result == null || result['file'] is! Map<String, dynamic>) {
        throw const ApiException(
          'INVALID_FILE_RESPONSE',
          'Serwer nie potwierdził importu edytowanego PDF-a.',
        );
      }
      return result;
    } on DioException catch (error) {
      throw _apiExceptionFromDio(error);
    }
  }

  Future<Uint8List> downloadWorkspaceFile(String fileId) async {
    try {
      final response = await _dio.get<List<int>>(
        '/workspace/files/${Uri.encodeComponent(fileId)}/download',
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(minutes: 3),
        ),
      );
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) {
        throw const ApiException('EMPTY_FILE', 'Serwer zwrócił pusty plik.');
      }
      return Uint8List.fromList(bytes);
    } on DioException catch (error) {
      throw _apiExceptionFromDio(error);
    }
  }

  Future<Uint8List?> downloadProjectBriefPreview(
    String analysisId, {
    String? document,
  }) async {
    try {
      final response = await _requestWithReadRetry<List<int>>(
        '/workspace/analyses/${Uri.encodeComponent(analysisId)}/project-brief-preview',
        queryParameters: {
          'refresh': DateTime.now().microsecondsSinceEpoch,
          'document': ?document,
        },
        options: Options(
          method: 'GET',
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(minutes: 3),
          headers: const {
            'Cache-Control': 'no-cache, no-store',
            'Pragma': 'no-cache',
          },
        ),
      );
      final bytes = response.data;
      return bytes == null || bytes.isEmpty ? null : Uint8List.fromList(bytes);
    } on DioException catch (error) {
      throw _apiExceptionFromDio(error);
    }
  }

  Future<({Uint8List? bytes, Object? blocks, Object? layout})>
  loadProjectBriefPreviewEditor(
    String analysisId, {
    Map<String, dynamic>? layout,
  }) async {
    try {
      final response = await request(
        '/workspace/analyses/${Uri.encodeComponent(analysisId)}/project-brief-preview-edit',
        method: 'POST',
        data: layout == null ? <String, dynamic>{} : {'layout': layout},
      );
      final encodedPdf = response['previewPdfBase64'];
      final bytes = encodedPdf is String && encodedPdf.isNotEmpty
          ? Uint8List.fromList(base64Decode(encodedPdf))
          : null;
      if (bytes != null &&
          (bytes.length < 100 ||
              String.fromCharCodes(bytes.take(5)) != '%PDF-')) {
        throw const ApiException(
          'INVALID_FILE_RESPONSE',
          'Serwer zwrócił nieprawidłowy podgląd PDF.',
        );
      }
      return (
        bytes: bytes,
        blocks: response['blocks'],
        layout: response['layout'],
      );
    } on DioException catch (error) {
      throw _apiExceptionFromDio(error);
    }
  }

  Future<void> deleteWorkspaceFile(String fileId) async {
    try {
      final response = await _dio.delete<Object?>(
        '/workspace/files/${Uri.encodeComponent(fileId)}',
      );
      if (response.statusCode != 204) {
        throw const ApiException(
          'INVALID_FILE_RESPONSE',
          'Serwer nie potwierdził usunięcia pliku.',
        );
      }
    } on DioException catch (error) {
      throw _apiExceptionFromDio(error);
    }
  }

  Future<void> _storeSession(Map<String, dynamic> response) async {
    final session = response['sessionToken'];
    final csrf = response['csrfToken'];
    if (session is! String || csrf is! String) {
      throw const ApiException(
        'INVALID_SESSION_RESPONSE',
        'Serwer nie zwrócił prawidłowej sesji.',
      );
    }
    _adminActAsUserId = null;
    await _storage.write(key: _sessionKey, value: session);
    await _storage.write(key: _csrfKey, value: csrf);
  }

  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Object? data,
    Map<String, dynamic>? queryParameters,
    bool withCredentials = false,
    Duration? connectTimeout,
    Duration? receiveTimeout,
  }) async {
    try {
      final response = await _requestWithReadRetry<Map<String, dynamic>>(
        path,
        data: data,
        queryParameters: queryParameters,
        options: Options(
          method: method,
          connectTimeout: connectTimeout,
          sendTimeout: Zone.current[_sendTimeoutZoneKey] as Duration?,
          receiveTimeout:
              receiveTimeout ??
              (method == 'GET'
                  ? null
                  : path == '/workspace/assistant/chat'
                  ? const Duration(minutes: 15)
                  : const Duration(minutes: 3)),
          extra: withCredentials ? const {'withCredentials': true} : null,
        ),
      );
      return response.data ?? <String, dynamic>{};
    } on DioException catch (error) {
      final body = error.response?.data;
      if (body is Map &&
          body['error'] is Map &&
          body['error']['code'] == 'AI_TOKEN_QUOTE_REQUIRED') {
        final quote = body['quote'];
        if (quote is! Map<String, dynamic> ||
            quote['ticket'] is! String ||
            quote['maximumTokens'] is! num ||
            quote['availableTokens'] is! num ||
            quote['estimatedTokens'] is! num) {
          throw const ApiException(
            'AI_TOKEN_QUOTE_INVALID',
            'Serwer nie zwrócił prawidłowej wyceny tokenów.',
          );
        }
        final scopedHandler = Zone.current[_tokenQuoteHandlerZoneKey];
        final confirm =
            scopedHandler is Future<bool> Function(Map<String, dynamic>)
            ? scopedHandler
            : confirmTokenQuote;
        if (!await confirm(quote)) {
          throw const ApiException(
            'AI_ACTION_CANCELLED',
            'Anulowano akcję AI. Nie pobrano tokenów.',
          );
        }
        try {
          final response = await _dio.request<Map<String, dynamic>>(
            path,
            data: data,
            queryParameters: queryParameters,
            options: Options(
              method: method,
              connectTimeout: connectTimeout,
              headers: {'X-AI-Token-Quote': quote['ticket']},
              receiveTimeout:
                  receiveTimeout ??
                  (path == '/workspace/assistant/chat'
                      ? const Duration(minutes: 15)
                      : const Duration(minutes: 3)),
              extra: withCredentials ? const {'withCredentials': true} : null,
            ),
          );
          return response.data ?? <String, dynamic>{};
        } on DioException catch (confirmationError) {
          throw _apiExceptionFromDio(confirmationError);
        }
      }
      throw _apiExceptionFromDio(error);
    }
  }

  Future<Response<T>> _requestWithReadRetry<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    required Options options,
  }) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _dio.request<T>(
          path,
          data: data,
          queryParameters: queryParameters,
          options: options,
        );
      } on DioException catch (error) {
        final transient =
            {
              DioExceptionType.connectionTimeout,
              DioExceptionType.connectionError,
              DioExceptionType.receiveTimeout,
            }.contains(error.type) ||
            {502, 503, 504}.contains(error.response?.statusCode);
        if (options.method != 'GET' || attempt >= 1 || !transient) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  Future<Map<String, dynamic>> requestWithTokenQuote(
    String path, {
    String method = 'GET',
    Object? data,
    bool withCredentials = false,
    required Future<bool> Function(Map<String, dynamic>) onTokenQuote,
  }) => runZoned(
    () => request(
      path,
      method: method,
      data: data,
      withCredentials: withCredentials,
    ),
    zoneValues: {_tokenQuoteHandlerZoneKey: onTokenQuote},
  );

  ApiException _apiExceptionFromDio(DioException error) {
    final body = error.response?.data;
    if (body is Map && body['error'] is Map) {
      final apiError = Map<String, dynamic>.from(body['error'] as Map);
      final code = apiError['code'] is String
          ? apiError['code']! as String
          : 'API_ERROR';
      final serverMessage = apiError['message'];
      return ApiException(
        code,
        _apiErrorMessages[code] ??
            (serverMessage is String && serverMessage.trim().isNotEmpty
                ? serverMessage.trim()
                : 'Serwer zgłosił błąd ($code), ale nie podał jego opisu.'),
        error.response?.statusCode,
        apiError['fieldErrors'] is Map
            ? {
                for (final entry in (apiError['fieldErrors'] as Map).entries)
                  if (entry.key is String && entry.value is String)
                    entry.key as String: entry.value as String,
              }
            : const {},
        const {502, 503, 504}.contains(error.response?.statusCode),
      );
    }
    if (error.response != null) {
      final statusCode = error.response!.statusCode;
      return ApiException(
        'INVALID_API_ERROR_RESPONSE',
        statusCode == null
            ? 'Serwer zwrócił odpowiedź w nieoczekiwanym formacie, bez czytelnego opisu błędu.'
            : 'Serwer zwrócił odpowiedź HTTP $statusCode bez czytelnego opisu błędu.',
        statusCode,
        const {},
        const {502, 503, 504}.contains(statusCode),
      );
    }
    final unavailable =
        error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout;
    return ApiException(
      unavailable ? 'SERVER_UNAVAILABLE' : 'NETWORK_ERROR',
      switch (error.type) {
        DioExceptionType.connectionError => 'Utracono połączenie z serwerem. Nie można potwierdzić wyniku żądania; zadanie na serwerze może nadal trwać.',
        DioExceptionType.connectionTimeout => 'Nie udało się potwierdzić połączenia z serwerem przed upływem limitu czasu. Sprawdź status zadania przed ponowieniem operacji.',
        DioExceptionType.sendTimeout => 'Wysyłanie żądania przekroczyło limit czasu; nie wiadomo, czy serwer je otrzymał.',
        DioExceptionType.receiveTimeout => 'Serwer nie zwrócił odpowiedzi w wyznaczonym czasie. Wynik operacji może być nieznany; sprawdź jej status przed ponowieniem.',
        DioExceptionType.transformTimeout => 'Przetwarzanie odpowiedzi serwera przekroczyło limit czasu. Wynik operacji może być nieznany; sprawdź jej status przed ponowieniem.',
        DioExceptionType.badCertificate => 'Połączenie odrzucono, ponieważ nie udało się zweryfikować certyfikatu serwera.',
        DioExceptionType.cancel => 'Żądanie przerwano w aplikacji. Nie można potwierdzić, czy serwer zdążył wykonać operację.',
        DioExceptionType.badResponse =>
          'Serwer zwrócił odpowiedź w nieoczekiwanym formacie.',
        DioExceptionType.unknown => 'Nie można ustalić wyniku żądania do serwera. Sprawdź status operacji przed ponowieniem.',
      },
      error.response?.statusCode,
      const {},
      {
        DioExceptionType.connectionError,
        DioExceptionType.connectionTimeout,
        DioExceptionType.receiveTimeout,
      }.contains(error.type),
    );
  }

  Future<String> beginGitHubSignIn({required bool nativeClient}) async {
    final data = await request(
      '/auth/github/start',
      method: 'POST',
      data: {'client': nativeClient ? 'NATIVE' : 'BROWSER'},
      withCredentials: !nativeClient,
    );
    final url = data['authorizationUrl'];
    final state = data['state'];
    if (url is! String || state is! String) {
      throw const ApiException(
        'INVALID_OAUTH_RESPONSE',
        'Serwer nie zwrócił linku logowania.',
      );
    }
    await _storage.write(key: _oauthStateKey, value: state);
    return url;
  }

  Future<void> exchangeOAuthHandoff(String code, String state) async {
    final expectedState = await _storage.read(key: _oauthStateKey);
    if (expectedState == null || expectedState != state) {
      throw const ApiException(
        'INVALID_OAUTH_STATE',
        'Weryfikacja logowania nie powiodła się. Zaloguj się ponownie.',
      );
    }

    final response = await request(
      '/auth/github/session/exchange',
      method: 'POST',
      data: {'code': code, 'state': state},
    );
    await _storeSession(response);
    await _storage.delete(key: _oauthStateKey);
  }

  Future<void> forgetSession() async {
    _adminActAsUserId = null;
    await _storage.delete(key: _sessionKey);
    await _storage.delete(key: _csrfKey);
    await _storage.delete(key: _oauthStateKey);
  }

  Future<void> signOut() async {
    try {
      await request('/auth/logout', method: 'POST', withCredentials: true);
    } on ApiException catch (error) {
      if (error.code != 'UNAUTHENTICATED') rethrow;
    }
    await forgetSession();
  }

  Future<String?> currentSession() => _storage.read(key: _sessionKey);
  String get baseUrl => _apiBaseUrl;
}

class ApiException implements Exception {
  const ApiException(
    this.code,
    this.message, [
    this.statusCode,
    this.fieldErrors = const {},
    this.isTransientConnectionError = false,
  ]);

  final String code;
  final String message;
  final int? statusCode;
  final Map<String, String> fieldErrors;
  final bool isTransientConnectionError;

  @override
  String toString() => message;
}

Future<void> openCodeEditor(ApiClient api) async {
  final response = await api.request('/auth/editor/session', method: 'POST');
  final editorUrl = response['editorUrl'];
  final uri = editorUrl is String ? Uri.tryParse(editorUrl) : null;
  final expectedHost = 'editor.${Uri.base.host}';
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != expectedHost ||
      !uri.path.startsWith('/editor')) {
    throw const ApiException(
      'INVALID_EDITOR_RESPONSE',
      'Serwer nie zwrócił prawidłowego adresu edytora.',
    );
  }

  if (!await launchUrl(uri, mode: LaunchMode.platformDefault)) {
    throw const ApiException(
      'EDITOR_LAUNCH_FAILED',
      'Nie udało się otworzyć edytora kodu.',
    );
  }
}

Future<void> openOnlyOfficePdfEditor(
  ApiClient api, {
  required String projectId,
  required String analysisId,
}) async {
  final response = await api.request(
    '/auth/onlyoffice/session',
    method: 'POST',
    data: {'projectId': projectId, 'analysisId': analysisId},
    withCredentials: true,
  );
  final editorUrl = response['editorUrl'];
  final uri = editorUrl is String ? Uri.tryParse(editorUrl) : null;
  final expectedOrigin = Uri.parse(api.baseUrl).origin;
  Map<String, String> fragment = {};
  if (uri != null) {
    try {
      fragment = Uri.splitQueryString(uri.fragment);
    } on FormatException {
      throw const ApiException(
        'INVALID_ONLYOFFICE_RESPONSE',
        'Serwer nie zwrócił prawidłowego linku do edytora PDF.',
      );
    }
  }
  if (uri == null ||
      uri.origin != expectedOrigin ||
      uri.userInfo.isNotEmpty ||
      uri.path != '/api/onlyoffice/launch' ||
      uri.query.isNotEmpty ||
      fragment.keys.toSet().difference({'ticket'}).isNotEmpty ||
      (fragment['ticket']?.isEmpty ?? true)) {
    throw const ApiException(
      'INVALID_ONLYOFFICE_RESPONSE',
      'Serwer nie zwrócił prawidłowego linku do edytora PDF.',
    );
  }
  if (!await launchUrl(uri, mode: LaunchMode.platformDefault)) {
    throw const ApiException(
      'ONLYOFFICE_LAUNCH_FAILED',
      'Nie udało się otworzyć edytora PDF.',
    );
  }
}
