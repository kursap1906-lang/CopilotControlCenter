import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api.dart';
import 'community_canvas_editor.dart';
import 'community_global_chat.dart';
import 'community_clipboard.dart';
import 'community_publication_details.dart';
import 'community_publish_project_page.dart';
import 'community_video_player.dart';
import 'demo_attachments.dart';
import 'workspace_data.dart';
import 'workspace_community_profile.dart';

class WorkspaceCommunityPage extends StatefulWidget {
  const WorkspaceCommunityPage({
    this.projects,
    this.onOpenProjects,
    this.currentUser,
    this.onOpenOwnProfile,
    this.messagesController,
    this.onOpenMessages,
    this.api,
    super.key,
  });

  final List<WorkspaceProject>? projects;
  final VoidCallback? onOpenProjects;
  final Map<String, dynamic>? currentUser;
  final VoidCallback? onOpenOwnProfile;
  final WorkspaceCommunityMessagesController? messagesController;
  final void Function({String? conversation})? onOpenMessages;
  final ApiClient? api;

  @override
  State<WorkspaceCommunityPage> createState() => _WorkspaceCommunityPageState();
}

enum _CommunityTab { projects, listings, chat }

class _CommunityProject {
  const _CommunityProject({
    required this.id,
    required this.name,
    required this.description,
    required this.author,
    required this.initials,
    required this.color,
    required this.tags,
    required this.rating,
    required this.ratingCount,
    required this.downloads,
    this.repositoryUrl,
    this.demoUrl,
    this.videoUrl,
    this.featured = false,
    this.publication,
    this.ownerId,
    this.ownerIsAdmin = false,
  });

  final String id;
  final String name;
  final String description;
  final String author;
  final String initials;
  final Color color;
  final List<String> tags;
  final double rating;
  final int ratingCount;
  final int downloads;
  final String? repositoryUrl;
  final String? demoUrl;
  final String? videoUrl;
  final bool featured;
  final Map<String, dynamic>? publication;
  final String? ownerId;
  final bool ownerIsAdmin;

  String? get scanStatus => publication?['scanStatus'] as String?;
}

class _CommunityListing {
  const _CommunityListing({
    required this.id,
    required this.title,
    required this.description,
    required this.author,
    required this.category,
    required this.specialty,
    required this.price,
    required this.initials,
    required this.color,
    this.details = const {},
    this.skills = const [],
    this.attachments = const [],
    this.media = const [],
    this.descriptionStyles = const [],
    this.remoteFiles = const [],
    this.ownerId,
    this.commentCount = 0,
  });

  final String id;
  final String title;
  final String description;
  final String author;
  final String category;
  final String specialty;
  final String price;
  final String initials;
  final Color color;
  final Map<String, String> details;
  final List<String> skills;
  final List<String> attachments;
  final List<DemoFile> media;
  final List<_CommunityTextStyle?> descriptionStyles;
  final List<_CommunityRemoteFile> remoteFiles;
  final String? ownerId;
  final int commentCount;
}

class _CommunityRemoteFile {
  const _CommunityRemoteFile({
    required this.name,
    required this.mimeType,
    required this.url,
  });

  final String name;
  final String mimeType;
  final String url;

  bool get isImage => mimeType.startsWith('image/');
  bool get isVideo => mimeType.startsWith('video/');
}

class _CommunityComment {
  const _CommunityComment({
    required this.author,
    required this.initials,
    required this.body,
    required this.color,
    this.attachments = const [],
    this.timeLabel = 'teraz',
    this.authorId,
    this.remoteFiles = const [],
  });

  final String author;
  final String initials;
  final String body;
  final Color color;
  final List<String> attachments;
  final String timeLabel;
  final String? authorId;
  final List<_CommunityRemoteFile> remoteFiles;
}

class _CommunityMessage {
  const _CommunityMessage({
    required this.author,
    required this.initials,
    required this.preview,
    required this.color,
    this.conversationId,
    this.memberId,
    this.unreadCount = 0,
    this.unread = false,
    this.isAdmin = false,
  });

  final String author;
  final String initials;
  final String preview;
  final Color color;
  final String? conversationId;
  final String? memberId;
  final int unreadCount;
  final bool unread;
  final bool isAdmin;

  String get threadId => conversationId ?? author;
}

class _CommunityChatMessage {
  const _CommunityChatMessage({
    required this.senderId,
    required this.content,
    required this.createdAt,
  });

  final String senderId;
  final String content;
  final DateTime? createdAt;
}

const _seedProjects = <_CommunityProject>[
  _CommunityProject(
    id: 'starfall',
    name: 'Starfall: Echoes of Andromeda',
    description:
        'Niezależna gra eksploracyjna z proceduralnie generowanymi planetami. '
        'Odkrywaj układy, zbieraj artefakty i twórz własną flotę.',
    author: 'Kamil Nowak',
    initials: 'KN',
    color: Color(0xff8265f5),
    tags: ['Gra', 'Unity', 'Demo'],
    rating: 4.9,
    ratingCount: 128,
    downloads: 1840,
    repositoryUrl: 'https://github.com',
    demoUrl: 'https://itch.io',
    videoUrl: 'https://youtube.com',
    featured: true,
  ),
  _CommunityProject(
    id: 'pixel-forge',
    name: 'Pixel Forge',
    description:
        'Lekki edytor pixel artu stworzony z myślą o szybkich prototypach '
        'i współpracy zespołowej.',
    author: 'Maja Zielińska',
    initials: 'MZ',
    color: Color(0xff1eb89b),
    tags: ['Narzędzie', 'Flutter', 'Open source'],
    rating: 4.7,
    ratingCount: 86,
    downloads: 960,
    repositoryUrl: 'https://github.com',
  ),
  _CommunityProject(
    id: 'neon-drift',
    name: 'Neon Drift',
    description:
        'Szybkie wyścigi arcade w neonowym mieście. Sprawdź najnowszy build '
        'i podziel się opinią z twórcą.',
    author: 'Oskar Wójcik',
    initials: 'OW',
    color: Color(0xfff15f86),
    tags: ['Gra', 'Godot', 'Wczesny dostęp'],
    rating: 4.6,
    ratingCount: 54,
    downloads: 522,
    demoUrl: 'https://itch.io',
  ),
];

List<WorkspaceProject> get _demoWorkspaceProjects => [
  for (final project in _seedProjects)
    (
      id: project.id,
      name: project.name,
      projectType: 'APPLICATION_CREATION',
      description: project.description,
      repository: null,
      mainGithubAccountId: null,
      brief: '',
      repositoryContext: '',
      isWorking: false,
      files: const <WorkspaceFile>[],
      documents: const <WorkspaceDocument>[],
      tasks: const <WorkspaceTask>[],
    ),
];

const _seedListings = <_CommunityListing>[
  _CommunityListing(
    id: 'listing-art-search',
    title: 'Szukam grafika 2D do gry indie',
    description:
        'Potrzebujemy zestawu postaci i kilku animacji idle do gry platformowej. '
        'Podeślij portfolio i dostępność.',
    author: 'PixelFox Studio',
    category: 'Szukam grafika',
    specialty: 'Grafika i multimedia',
    price: 'Wynagrodzenie w tokenach do ustalenia',
    initials: 'PF',
    color: Color(0xffed9b52),
    skills: ['Grafika 2D', 'Spine', 'Unity'],
  ),
  _CommunityListing(
    id: 'listing-3d-services',
    title: 'Wykonam modele 3D i assety do gier',
    description:
        'Blender, low-poly i stylizowane otoczenia. Mam wolne moce na małe '
        'i średnie zlecenia.',
    author: 'Tomek 3D',
    category: 'Usługi',
    specialty: 'Grafika i multimedia',
    price: 'Cena w tokenach do ustalenia',
    initials: 'T3',
    color: Color(0xff538cf5),
    skills: ['Blender', 'Low-poly', 'Game art'],
  ),
  _CommunityListing(
    id: 'listing-unity-job',
    title: 'Junior Unity Developer szuka pracy',
    description:
        'Dwa ukończone projekty i doświadczenie z C#, UI oraz optymalizacją '
        'na urządzenia mobilne.',
    author: 'Natalia K.',
    category: 'Szukam pracy',
    specialty: 'Programowanie i IT',
    price: 'Zdalnie · pełny etat',
    initials: 'NK',
    color: Color(0xffb06de5),
    skills: ['Unity', 'C#', 'Mobile'],
  ),
];

const _seedMessages = <_CommunityMessage>[
  _CommunityMessage(
    author: 'Maja Zielińska',
    initials: 'MZ',
    preview: 'Dzięki za ocenę! Planuję dodać eksport sprite sheetów.',
    color: Color(0xff1eb89b),
    unreadCount: 1,
    unread: true,
  ),
  _CommunityMessage(
    author: 'PixelFox Studio',
    initials: 'PF',
    preview: 'Czy możesz podesłać link do portfolio?',
    color: Color(0xffed9b52),
  ),
  _CommunityMessage(
    author: 'CCC Admin',
    initials: 'CA',
    preview: 'Witaj w Community! Zobacz zasady publikacji.',
    color: Color(0xfff05260),
    isAdmin: true,
    unreadCount: 1,
    unread: true,
  ),
];

class WorkspaceCommunityMessagesController extends ChangeNotifier {
  WorkspaceCommunityMessagesController({ApiClient? api, this.currentUserId})
    : _api = api,
      unreadCount = ValueNotifier<int>(
        api == null
            ? _seedMessages.where((message) => message.unread).length
            : 0,
      ) {
    _messages.addAll(_seedMessages);
    _threadMessages['Maja Zielińska'] = [
      _CommunityChatMessage(
        senderId: 'other',
        content: 'Dzięki za ocenę! Planuję dodać eksport sprite sheetów.',
        createdAt: null,
      ),
    ];
    _threadMessages['CCC Admin'] = [
      _CommunityChatMessage(
        senderId: 'other',
        content: 'Witaj w Community! Zobacz zasady publikacji.',
        createdAt: null,
      ),
    ];
    if (api != null) {
      _messages.clear();
      _threadMessages.clear();
      unawaited(refresh());
      _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        unawaited(_refreshActiveConversation());
      });
    }
  }

  final ApiClient? _api;
  final String? currentUserId;
  final List<_CommunityMessage> _messages = [];
  final Map<String, List<_CommunityChatMessage>> _threadMessages = {};
  final ValueNotifier<int> unreadCount;
  final List<Map<String, dynamic>> members = [];
  Timer? _refreshTimer;
  String? _activeConversationId;
  String? errorMessage;
  String? draftMessage;
  bool loading = false;
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<void> _refreshActiveConversation() async {
    await refresh();
    final active = _activeConversationId;
    if (active == null) return;
    await loadConversation(active);
    final index = _messages.indexWhere((message) => message.threadId == active);
    if (errorMessage == null &&
        index >= 0 &&
        _messages[index].unreadCount > 0) {
      await markRead(active);
    }
  }

  void startConversation(
    String name, {
    String? openingMessage,
    Color color = const Color(0xff6f82ee),
    String? initials,
    bool isAdmin = false,
  }) {
    if (_api != null) {
      draftMessage = openingMessage;
      unawaited(searchMembers(name));
      return;
    }
    final index = _messages.indexWhere((message) => message.author == name);
    if (index < 0) {
      _messages.insert(
        0,
        _CommunityMessage(
          author: name,
          initials:
              initials ??
              name
                  .split(RegExp(r'\s+'))
                  .where((part) => part.isNotEmpty)
                  .take(2)
                  .map((part) => part[0])
                  .join()
                  .toUpperCase(),
          preview: openingMessage ?? 'Nowa rozmowa',
          color: color,
          isAdmin: isAdmin,
          conversationId: name,
        ),
      );
    }
    if (openingMessage != null) {
      _threadMessages
          .putIfAbsent(name, () => [])
          .add(
            _CommunityChatMessage(
              senderId: currentUserId ?? 'current-user',
              content: openingMessage,
              createdAt: DateTime.now(),
            ),
          );
    }
    notifyListeners();
  }

  Future<void> refresh() async {
    final api = _api;
    if (api == null) return;
    loading = true;
    notifyListeners();
    try {
      final conversations = await api.loadCommunityConversations();
      _messages
        ..clear()
        ..addAll(
          conversations.map((conversation) {
            final participant = _readMap(conversation['participant']);
            final latest = conversation['latestMessage'] == null
                ? null
                : _readMap(conversation['latestMessage']);
            final name = _readString(participant, 'displayName');
            final unread = _readInt(conversation, 'unreadCount');
            final role = participant['isAdmin'] == true;
            return _CommunityMessage(
              author: name,
              initials: _initials(name),
              preview: latest == null
                  ? 'Rozpocznij rozmowę'
                  : _readString(latest, 'content'),
              color: role ? const Color(0xfff05260) : const Color(0xff6f82ee),
              conversationId: _readString(conversation, 'id'),
              memberId: _readString(participant, 'id'),
              unreadCount: unread,
              unread: unread > 0,
              isAdmin: role,
            );
          }),
        );
      if (!_disposed) {
        unreadCount.value = _messages.fold(
          0,
          (total, message) => total + message.unreadCount,
        );
      }
      errorMessage = null;
    } on Object catch (error) {
      errorMessage = error.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> searchMembers(String query) async {
    final api = _api;
    if (api == null || query.trim().length < 2) {
      members.clear();
      notifyListeners();
      return;
    }
    try {
      final results = await api.searchCommunityMembers(query.trim());
      members
        ..clear()
        ..addAll(results);
      errorMessage = null;
    } on Object catch (error) {
      errorMessage = error.toString();
    }
    notifyListeners();
  }

  Future<String?> openConversationForMember(Map<String, dynamic> member) async {
    final api = _api;
    if (api == null) return null;
    try {
      final response = await api.openCommunityConversation(
        _readString(member, 'id'),
      );
      final conversation = _readMap(response['conversation']);
      final conversationId = _readString(conversation, 'id');
      final name = _readString(member, 'displayName');
      final existing = _messages.indexWhere(
        (message) => message.threadId == conversationId,
      );
      final isAdmin =
          member['isAdmin'] == true ||
          (existing >= 0 && _messages[existing].isAdmin);
      final summary = _CommunityMessage(
        author: name,
        initials: _initials(name),
        preview: 'Rozpocznij rozmowę',
        color: isAdmin ? const Color(0xfff05260) : const Color(0xff6f82ee),
        conversationId: conversationId,
        memberId: _readString(member, 'id'),
        isAdmin: isAdmin,
      );
      if (existing < 0) {
        _messages.insert(0, summary);
      } else {
        _messages[existing] = summary;
      }
      _activeConversationId = conversationId;
      errorMessage = null;
      notifyListeners();
      await loadConversation(conversationId);
      if (errorMessage == null) await markRead(conversationId);
      return conversationId;
    } on Object catch (error) {
      errorMessage = error.toString();
      notifyListeners();
      return null;
    }
  }

  Future<void> loadConversation(String conversationId) async {
    final api = _api;
    _activeConversationId = conversationId;
    if (api == null) return;
    try {
      final messages = await api.loadCommunityMessages(conversationId);
      _threadMessages[conversationId] = messages.map((message) {
        final createdAtValue = message['createdAt'];
        return _CommunityChatMessage(
          senderId: _readString(message, 'senderId'),
          content: _readString(message, 'content'),
          createdAt: createdAtValue is String
              ? DateTime.tryParse(createdAtValue)
              : null,
        );
      }).toList();
      errorMessage = null;
      notifyListeners();
    } on Object catch (error) {
      errorMessage = error.toString();
      notifyListeners();
    }
  }

  Future<void> loadAndMarkRead(String conversationId) async {
    await loadConversation(conversationId);
    if (errorMessage == null) await markRead(conversationId);
  }

  List<_CommunityChatMessage> _messagesFor(String conversationId) =>
      _threadMessages[conversationId] ?? const [];

  Future<void> markRead(String recipient) async {
    final index = _messages.indexWhere(
      (message) => message.threadId == recipient,
    );
    if (index < 0) return;
    final api = _api;
    if (api != null) {
      try {
        await api.markCommunityConversationRead(recipient);
        await refresh();
      } on Object catch (error) {
        errorMessage = error.toString();
        notifyListeners();
      }
      return;
    }
    if (!_messages[index].unread) return;
    final message = _messages[index];
    _messages[index] = _CommunityMessage(
      author: message.author,
      initials: message.initials,
      preview: message.preview,
      color: message.color,
      conversationId: message.conversationId,
      memberId: message.memberId,
      isAdmin: message.isAdmin,
    );
    if (!_disposed) {
      unreadCount.value = _messages.where((item) => item.unread).length;
    }
    notifyListeners();
  }

  Future<void> send(String recipient, String text) async {
    final api = _api;
    if (api != null) {
      try {
        await api.sendCommunityMessage(
          conversationId: recipient,
          content: text,
        );
        await refresh();
        await loadConversation(recipient);
      } on Object catch (error) {
        errorMessage = error.toString();
        notifyListeners();
      }
      return;
    }
    _threadMessages
        .putIfAbsent(recipient, () => [])
        .add(
          _CommunityChatMessage(
            senderId: currentUserId ?? 'current-user',
            content: text,
            createdAt: DateTime.now(),
          ),
        );
    final index = _messages.indexWhere(
      (message) => message.threadId == recipient,
    );
    if (index >= 0) {
      final message = _messages.removeAt(index);
      _messages.insert(
        0,
        _CommunityMessage(
          author: message.author,
          initials: message.initials,
          preview: text,
          color: message.color,
          conversationId: message.conversationId,
          memberId: message.memberId,
          isAdmin: message.isAdmin,
        ),
      );
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _refreshTimer?.cancel();
    unreadCount.dispose();
    super.dispose();
  }

  static Map<String, dynamic> _readMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    throw const FormatException('Nieprawidłowe dane wiadomości Community.');
  }

  static String _readString(Map<String, dynamic> value, String key) {
    final field = value[key];
    if (field is String && field.isNotEmpty) return field;
    throw const FormatException('Nieprawidłowe dane wiadomości Community.');
  }

  static int _readInt(Map<String, dynamic> value, String key) {
    final field = value[key];
    if (field is int && field >= 0) return field;
    throw const FormatException('Nieprawidłowe dane wiadomości Community.');
  }

  static String _initials(String name) => name
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .take(2)
      .map((part) => part[0])
      .join()
      .toUpperCase();
}

class _WorkspaceCommunityPageState extends State<WorkspaceCommunityPage> {
  _CommunityTab _tab = _CommunityTab.projects;
  String _query = '';
  String _projectFilter = 'Wszystkie';
  final _searchController = TextEditingController();
  final Set<String> _savedProjects = {};
  final Map<String, int> _myRatings = {};
  final Map<String, List<_CommunityComment>> _projectComments = {
    'starfall': [
      _CommunityComment(
        author: 'Maja Zielińska',
        initials: 'MZ',
        body: 'Świetny klimat, czekam na pełną wersję!',
        color: Color(0xff1eb89b),
        timeLabel: 'wczoraj',
      ),
    ],
    'pixel-forge': [
      _CommunityComment(
        author: 'Oskar Wójcik',
        initials: 'OW',
        body: 'Bardzo przydatne narzędzie do prototypowania.',
        color: Color(0xfff15f86),
        timeLabel: '2 dni temu',
      ),
    ],
    'neon-drift': [],
  };
  final Map<String, List<_CommunityComment>> _listingComments = {};
  final Map<String, _CommunityProject> _publishedProjects = {};
  List<_CommunityProject> _remoteProjects = const [];
  bool _composingProject = false;
  String? _publicationsError;
  late final List<_CommunityListing> _listings = [
    if (widget.api == null) ..._seedListings,
  ];
  Map<String, Map<String, dynamic>> _projectStats = const {};
  String? _listingsError;
  late final WorkspaceCommunityMessagesController _messagesController =
      widget.messagesController ?? WorkspaceCommunityMessagesController();
  late final bool _ownsMessagesController = widget.messagesController == null;

  String get _currentDisplayName {
    final displayName = widget.currentUser?['displayName'];
    if (displayName is String && displayName.trim().isNotEmpty) {
      return displayName.trim();
    }
    final login = widget.currentUser?['identityLogin'];
    if (login is String && login.trim().isNotEmpty) return login.trim();
    return 'Twórca CCC';
  }

  String get _currentInitials {
    final parts = _currentDisplayName
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .toList();
    return parts.map((part) => part[0]).join().toUpperCase();
  }

  List<_CommunityProject> get _projects {
    if (widget.api != null) return _remoteProjects;
    if (widget.projects == null) {
      return [
        for (final project in _seedProjects)
          _publishedProjects[project.id] ?? project,
        for (final project in _publishedProjects.values)
          if (!_seedProjects.any((item) => item.id == project.id)) project,
      ];
    }
    return [
      for (final project in _publishedProjects.values)
        if (widget.projects!.any((item) => item.id == project.id)) project,
    ];
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadPublications());
    unawaited(_loadListings());
  }

  String? get _currentUserId {
    final id = widget.currentUser?['id'];
    return id is String && id.isNotEmpty ? id : null;
  }

  Future<void> _loadPublications() async {
    final api = widget.api;
    if (api == null) return;
    try {
      final statsFuture = api
          .loadCommunityProjectStats()
          .then<Map<String, Map<String, dynamic>>?>(
            (stats) => stats,
            onError: (Object _) => null,
          );
      final publications = await api.loadCommunityPublications();
      final stats = await statsFuture;
      if (!mounted) return;
      setState(() {
        if (stats != null) _applyProjectStats(stats);
        _remoteProjects = [
          for (final publication in publications)
            _projectFromPublication(publication),
        ];
        _publicationsError = null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _publicationsError = error is ApiException
            ? error.message
            : 'Nie udało się wczytać projektów Community.';
      });
    }
  }

  void _applyProjectStats(Map<String, Map<String, dynamic>> stats) {
    _projectStats = stats;
    _myRatings
      ..clear()
      ..addAll({
        for (final entry in stats.entries)
          if (entry.value['myRating'] is int)
            entry.key: entry.value['myRating'] as int,
      });
    _savedProjects
      ..clear()
      ..addAll([
        for (final entry in stats.entries)
          if (entry.value['saved'] == true) entry.key,
      ]);
  }

  void _updateProjectStats(String id, Map<String, dynamic> stats) {
    setState(() {
      _projectStats = {..._projectStats, id: stats};
      final rating = stats['myRating'];
      if (rating is int) _myRatings[id] = rating;
      _remoteProjects = [
        for (final project in _remoteProjects)
          if (project.id == id && project.publication != null)
            _projectFromPublication(project.publication!)
          else
            project,
      ];
    });
  }

  Future<void> _loadListings() async {
    final api = widget.api;
    if (api == null) return;
    try {
      final listings = await api.loadCommunityListings();
      if (!mounted) return;
      setState(() {
        _listings
          ..clear()
          ..addAll(listings.map(_listingFromJson));
        _listingsError = null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _listingsError = error is ApiException
            ? error.message
            : 'Nie udało się wczytać ogłoszeń Community.';
      });
    }
  }

  List<_CommunityRemoteFile> _remoteFiles(Object? attachments) {
    final api = widget.api;
    if (api == null || attachments is! List) return const [];
    return [
      for (final item in attachments)
        if (item is Map && item['mediaId'] is String)
          _CommunityRemoteFile(
            name: '${item['filename'] ?? 'plik'}',
            mimeType: '${item['mimeType'] ?? ''}',
            url: api.communityMediaUrl(item['mediaId'] as String),
          ),
    ];
  }

  _CommunityListing _listingFromJson(Map<String, dynamic> json) {
    final owner = json['owner'] is Map
        ? Map<String, dynamic>.from(json['owner'] as Map)
        : const <String, dynamic>{};
    final author = owner['displayName'] as String? ?? 'Twórca CCC';
    final description = '${json['description'] ?? ''}';
    final price = '${json['price'] ?? ''}'.trim();
    final workMode = '${json['workMode'] ?? ''}'.trim();
    final files = _remoteFiles(json['attachments']);
    return _CommunityListing(
      id: '${json['id']}',
      title: '${json['title'] ?? 'Ogłoszenie'}',
      description: description,
      descriptionStyles: _stylesFromSpans(json['spans'], description),
      author: author,
      category: '${json['category'] ?? 'Usługi'}',
      specialty: '${json['specialty'] ?? 'Inne'}',
      price: [
        price.isEmpty ? 'Warunki do uzgodnienia' : price,
        if (workMode.isNotEmpty) workMode,
      ].join(' · '),
      details: {
        if (json['details'] is Map)
          for (final entry in (json['details'] as Map).entries)
            if (entry.key is String && entry.value is String)
              entry.key as String: entry.value as String,
      },
      initials: WorkspaceCommunityMessagesController._initials(author),
      color: _memberColor(owner['id'] as String? ?? author),
      skills: [
        for (final skill in json['skills'] as List? ?? const [])
          if (skill is String) skill,
      ],
      remoteFiles: files,
      ownerId: owner['id'] as String?,
      commentCount: json['commentCount'] is int
          ? json['commentCount'] as int
          : 0,
    );
  }

  _CommunityComment _commentFromJson(Map<String, dynamic> json) {
    final author = json['author'] is Map
        ? Map<String, dynamic>.from(json['author'] as Map)
        : const <String, dynamic>{};
    final name = author['displayName'] as String? ?? 'Twórca CCC';
    final files = _remoteFiles(json['attachments']);
    return _CommunityComment(
      author: name,
      authorId: author['id'] as String?,
      initials: WorkspaceCommunityMessagesController._initials(name),
      body: '${json['body'] ?? ''}',
      color: _memberColor(author['id'] as String? ?? name),
      timeLabel: _relativeTime(json['createdAt']),
      remoteFiles: files,
    );
  }

  _CommunityProject _projectFromPublication(Map<String, dynamic> publication) {
    final owner = publication['owner'] is Map
        ? Map<String, dynamic>.from(publication['owner'] as Map)
        : const <String, dynamic>{};
    final author = owner['displayName'] as String? ?? _currentDisplayName;
    final snapshot = publication['snapshot'] is Map
        ? publication['snapshot'] as Map
        : const {};
    final repository = snapshot['repository'];
    final demo = publication['demo'];
    final kind = publication['kind'] as String?;
    final listing = communityListingTypes[publication['listingType']];
    final initials = author
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part[0])
        .join()
        .toUpperCase();
    const palette = [
      Color(0xff7b61ff),
      Color(0xff06d6a0),
      Color(0xffef476f),
      Color(0xff118ab2),
      Color(0xffffd166),
    ];
    final id = '${publication['id']}';
    final stats = _projectStats[id] ?? const <String, dynamic>{};
    return _CommunityProject(
      id: id,
      name:
          '${publication['title'] ?? publication['projectName'] ?? 'Projekt'}',
      description: '${publication['summary'] ?? ''}',
      author: author,
      initials: initials.isEmpty ? 'CC' : initials,
      color: palette[id.hashCode.abs() % palette.length],
      tags: [
        if (kind == 'OPEN_SOURCE') 'Open source',
        ?listing?.label,
        for (final tag in publication['tags'] as List? ?? const [])
          if (tag is String) tag,
      ],
      rating: (stats['ratingAverage'] as num? ?? 0).toDouble(),
      ratingCount: stats['ratingCount'] as int? ?? 0,
      downloads: stats['downloadCount'] as int? ?? 0,
      repositoryUrl: repository is Map ? repository['url'] as String? : null,
      demoUrl: demo is Map ? demo['url'] as String? : null,
      publication: publication,
      ownerId: owner['id'] as String?,
      ownerIsAdmin: owner['isAdmin'] == true,
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    if (_ownsMessagesController) _messagesController.dispose();
    super.dispose();
  }

  List<_CommunityProject> get _visibleProjects {
    final normalized = _query.trim().toLowerCase();
    return _projects.where((project) {
      final matchesFilter =
          _projectFilter == 'Wszystkie' ||
          project.tags.any(
            (tag) => tag.toLowerCase() == _projectFilter.toLowerCase(),
          );
      final matchesQuery =
          normalized.isEmpty ||
          '${project.name} ${project.description} ${project.author} ${project.tags.join(' ')}'
              .toLowerCase()
              .contains(normalized);
      return matchesFilter && matchesQuery;
    }).toList();
  }

  List<_CommunityListing> get _visibleListings {
    final normalized = _query.trim().toLowerCase();
    return _listings.where((listing) {
      return normalized.isEmpty ||
          '${listing.title} ${listing.description} ${listing.author} ${listing.category}'
              .toLowerCase()
              .contains(normalized);
    }).toList();
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openExternalLink(String? value, String label) async {
    if (value == null || value.trim().isEmpty) {
      _showMessage('Autor nie dodał jeszcze linku: $label.');
      return;
    }
    final uri = Uri.tryParse(value);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      _showMessage('Link do $label jest nieprawidłowy.');
      return;
    }
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
          mounted) {
        _showMessage('Nie udało się otworzyć linku do $label.');
      }
    } on Exception catch (error) {
      if (mounted) _showMessage('Nie udało się otworzyć linku: $error');
    }
  }

  Future<void> _openMemberProfile(
    String name, {
    bool currentUser = false,
    String? memberId,
  }) async {
    final ownId = _currentUserId;
    final isCurrentUser =
        currentUser ||
        (memberId != null ? memberId == ownId : name == _currentDisplayName);
    final api = widget.api;
    final remoteId = isCurrentUser ? ownId : memberId;
    WorkspaceCommunityMemberProfile? remote;
    if (api != null && (remoteId == null || remoteId.isEmpty)) {
      _showMessage(
        'Nie można otworzyć profilu: brak identyfikatora użytkownika.',
      );
      return;
    }
    if (api != null && remoteId != null) {
      try {
        remote = _profileFromJson(
          await api.loadCommunityMemberProfile(remoteId),
        );
      } on Object catch (error) {
        if (!mounted) return;
        _showMessage(
          error is ApiException
              ? error.message
              : 'Nie udało się wczytać profilu z serwera.',
        );
        return;
      }
      if (!mounted) return;
    }
    final profile =
        remote ??
        (isCurrentUser ? _currentMemberProfile() : _memberProfile(name));
    final contact = await showDialog<bool>(
      context: context,
      useSafeArea: false,
      builder: (context) => WorkspaceCommunityProfileDialog(
        profile: profile,
        onMessage: () => Navigator.pop(context, true),
        onOpenOwnProfile: isCurrentUser && widget.onOpenOwnProfile != null
            ? () {
                Navigator.pop(context);
                widget.onOpenOwnProfile!();
              }
            : null,
        onOpenLink: (url) => _openExternalLink(url, 'profilu'),
        onOpenMessages: isCurrentUser
            ? () {
                Navigator.pop(context);
                _openMessages();
              }
            : null,
        unreadMessages: _messagesController.unreadCount,
        onFollowChanged: api != null && remote != null && !isCurrentUser
            ? (following) async =>
                  (await api.setCommunityFollow(
                        remoteId!,
                        following: following,
                      ))['followers']
                      as int?
            : null,
      ),
    );
    if (contact == true && mounted && !isCurrentUser) {
      if (api != null && remoteId != null) {
        final conversation = await _messagesController
            .openConversationForMember({
              'id': remoteId,
              'displayName': profile.name,
              'isAdmin': profile.isAdmin,
            });
        if (!mounted) return;
        if (conversation == null) {
          _showMessage(
            _messagesController.errorMessage ??
                'Nie udało się otworzyć rozmowy.',
          );
          return;
        }
        _openMessages(conversation);
      } else {
        _startConversation(profile.name);
      }
    }
  }

  static WorkspaceCommunityMemberProfile _profileFromJson(
    Map<String, dynamic> json,
  ) {
    final name = json['displayName'] as String? ?? 'Twórca CCC';
    final stats = json['stats'] is Map
        ? Map<String, dynamic>.from(json['stats'] as Map)
        : const <String, dynamic>{};
    final community = json['communityProfile'] is Map
        ? Map<String, dynamic>.from(json['communityProfile'] as Map)
        : const <String, dynamic>{};
    final login = json['identityLogin'];
    final bio = json['bio'];
    final self = json['isCurrentUser'] == true;
    List<String> titles(Object? items) => [
      for (final item in items as List? ?? const [])
        if (item is Map && item['title'] is String) item['title'] as String,
    ];
    List<String> strings(Object? items) => [
      for (final item in items as List? ?? const [])
        if (item is String) item,
    ];
    List<Map<String, dynamic>> records(Object? items) => [
      for (final item in items as List? ?? const [])
        if (item is Map) Map<String, dynamic>.from(item),
    ];
    final joined = DateTime.tryParse('${json['joinedAt']}')?.toLocal();
    const months = [
      'stycznia',
      'lutego',
      'marca',
      'kwietnia',
      'maja',
      'czerwca',
      'lipca',
      'sierpnia',
      'września',
      'października',
      'listopada',
      'grudnia',
    ];
    final listings = json['listings'] as List? ?? const [];
    return WorkspaceCommunityMemberProfile(
      name: name,
      initials: WorkspaceCommunityMessagesController._initials(name),
      color: json['isAdmin'] == true
          ? const Color(0xfff05260)
          : _memberColor('${json['id'] ?? name}'),
      bio: bio is String && bio.trim().isNotEmpty
          ? bio.trim()
          : self
          ? 'Dodaj krótki opis w swoim profilu, aby inni twórcy mogli Cię lepiej poznać.'
          : 'Członek społeczności CCC.',
      specialties: {
        ...strings(community['skills']),
        for (final item in listings)
          if (item is Map && item['category'] is String)
            item['category'] as String,
      }.toList(),
      projectNames: titles(json['publications']),
      publications: records(json['publications']),
      listings: records(listings),
      listingTitles: titles(listings),
      savedProjectNames: titles(json['savedProjects']),
      savedProjects: records(json['savedProjects']),
      cccBadges: strings(json['cccBadges']),
      communityBadges: strings(json['communityBadges']),
      avatarUrl: json['avatarUrl'] as String?,
      portfolioUrl: community['portfolioUrl'] as String?,
      websiteUrl: community['websiteUrl'] as String?,
      interests: strings(community['interests']),
      availability: switch (community['availability']) {
        'AVAILABLE' => 'Dostępny do współpracy',
        'OPEN_TO_OFFERS' => 'Otwarty na propozycje',
        'UNAVAILABLE' => 'Niedostępny',
        _ => null,
      },
      contactNote: community['contactNote'] as String?,
      githubUrl: login is String && login.trim().isNotEmpty
          ? 'https://github.com/${login.trim()}'
          : null,
      isAdmin: json['isAdmin'] == true,
      isCurrentUser: self,
      followers: stats['followers'] as int? ?? 0,
      following: stats['following'] as int? ?? 0,
      isFollowing: json['isFollowing'] == true,
      ratingAverage: (stats['ratingAverage'] as num? ?? 0).toDouble(),
      ratingCount: stats['ratingCount'] as int? ?? 0,
      downloads: stats['downloads'] as int? ?? 0,
      commentCount: stats['commentCount'] as int? ?? 0,
      joined: joined == null
          ? '2026'
          : '${joined.day} ${months[joined.month - 1]} ${joined.year}',
    );
  }

  WorkspaceCommunityMemberProfile _currentMemberProfile() {
    final user = widget.currentUser ?? const <String, dynamic>{};
    final bio = user['bio'];
    final avatar = user['avatarUrl'];
    final login = user['identityLogin'];
    final role = user['role'];
    final projects = _projects
        .where((project) => project.author == _currentDisplayName)
        .map((project) => project.name)
        .toList();
    final listings = _listings
        .where((listing) => listing.author == _currentDisplayName)
        .map((listing) => listing.title)
        .toList();
    final cccBadges = <String>[
      'Członek CCC',
      if (login is String && login.trim().isNotEmpty) 'GitHub połączony',
      if (bio is String && bio.trim().isNotEmpty) 'Profil uzupełniony',
      if (role == 'ADMIN') 'Opiekun CCC',
    ];
    final communityBadges = <String>[
      if (projects.isNotEmpty) 'Pierwszy projekt',
      if (projects.length >= 3) 'Aktywny twórca',
      if (listings.isNotEmpty) 'Pomocna dłoń',
      if (_savedProjects.isNotEmpty) 'Kolekcjoner',
    ];
    return WorkspaceCommunityMemberProfile(
      name: _currentDisplayName,
      initials: _currentInitials,
      color: const Color(0xff6f82ee),
      bio: bio is String && bio.trim().isNotEmpty ? bio.trim() : 'Dodaj krótki opis w swoim profilu, aby inni twórcy mogli Cię lepiej poznać.',
      specialties: const ['Twórca CCC'],
      projectNames: projects,
      listingTitles: listings,
      savedProjectNames: _projects
          .where((project) => _savedProjects.contains(project.id))
          .map((project) => project.name)
          .toList(),
      cccBadges: cccBadges,
      communityBadges: communityBadges,
      avatarUrl: avatar is String ? avatar : null,
      githubUrl: login is String && login.trim().isNotEmpty
          ? 'https://github.com/${login.trim()}'
          : null,
      isAdmin: role == 'ADMIN',
      isCurrentUser: true,
    );
  }

  WorkspaceCommunityMemberProfile _memberProfile(String name) {
    final projects = _projects
        .where((project) => project.author == name)
        .map((project) => project.name)
        .toList();
    final listings = _listings
        .where((listing) => listing.author == name)
        .map((listing) => listing.title)
        .toList();
    final profile = switch (name) {
      'Kamil Nowak' => (
        initials: 'KN',
        color: const Color(0xff8265f5),
        bio: 'Tworzę niezależne gry eksploracyjne i eksperymentuję z proceduralnym generowaniem światów.',
        specialties: const ['Unity', 'Game design', 'C#'],
        portfolio: 'https://itch.io',
        github: 'https://github.com',
        followers: 248,
      ),
      'Maja Zielińska' => (
        initials: 'MZ',
        color: const Color(0xff1eb89b),
        bio: 'Projektantka i programistka narzędzi dla twórców gier. Lubię pixel art i otwarte projekty.',
        specialties: const ['Flutter', 'Pixel art', 'Open source'],
        portfolio: 'https://github.com',
        github: 'https://github.com',
        followers: 164,
      ),
      'Oskar Wójcik' => (
        initials: 'OW',
        color: const Color(0xfff15f86),
        bio: 'Indie developer. Buduję dynamiczne gry arcade w Godot i dbam o ich czytelny game feel.',
        specialties: const ['Godot', 'GDScript', 'Game feel'],
        portfolio: 'https://itch.io',
        github: 'https://github.com',
        followers: 93,
      ),
      'PixelFox Studio' => (
        initials: 'PF',
        color: const Color(0xffed9b52),
        bio: 'Małe studio indie. Łączymy ilustrację, animację i programowanie w grach 2D.',
        specialties: const ['Grafika 2D', 'Animacja', 'Unity'],
        portfolio: 'https://itch.io',
        github: 'https://github.com',
        followers: 316,
      ),
      'Tomek 3D' => (
        initials: 'T3',
        color: const Color(0xff538cf5),
        bio: 'Modeluję low-poly i stylizowane otoczenia do gier. Pracuję głównie w Blenderze.',
        specialties: const ['Blender', 'Modelowanie 3D', 'Game art'],
        portfolio: 'https://sketchfab.com',
        github: null,
        followers: 87,
      ),
      'Natalia K.' => (
        initials: 'NK',
        color: const Color(0xffb06de5),
        bio: 'Junior Unity Developer. Szukam zespołu, w którym rozwinę umiejętności tworzenia gier.',
        specialties: const ['Unity', 'C#', 'Mobile'],
        portfolio: 'https://github.com',
        github: 'https://github.com',
        followers: 54,
      ),
      'CCC Admin' => (
        initials: 'CA',
        color: const Color(0xfff05260),
        bio: 'Zespół administracyjny Copilot Control Center. Pomagamy rozwijać bezpieczną i przyjazną społeczność.',
        specialties: const ['Community', 'Wsparcie'],
        portfolio: null,
        github: 'https://github.com',
        followers: 1250,
      ),
      _ => (
        initials: name
            .split(RegExp(r'\s+'))
            .where((part) => part.isNotEmpty)
            .take(2)
            .map((part) => part[0])
            .join()
            .toUpperCase(),
        color: const Color(0xff6f82ee),
        bio: 'Członek społeczności CCC. Dodaj opis i specjalizacje do swojego profilu.',
        specialties: const ['Twórca CCC'],
        portfolio: null,
        github: null,
        followers: 0,
      ),
    };
    return WorkspaceCommunityMemberProfile(
      name: name,
      initials: profile.initials,
      color: profile.color,
      bio: profile.bio,
      specialties: profile.specialties,
      projectNames: projects,
      listingTitles: listings,
      cccBadges: ['Członek CCC', if (name == 'CCC Admin') 'Opiekun CCC'],
      communityBadges: [
        if (projects.isNotEmpty) 'Pierwszy projekt',
        if (projects.length >= 3) 'Aktywny twórca',
        if (listings.isNotEmpty) 'Pomocna dłoń',
      ],
      portfolioUrl: profile.portfolio,
      githubUrl: profile.github,
      followers: profile.followers,
      isAdmin: name == 'CCC Admin',
    );
  }

  void _composeProject() => setState(() => _composingProject = true);

  void _onProjectPublished(Map<String, dynamic> publication) {
    final project = _projectFromPublication(publication);
    setState(() {
      _composingProject = false;
      if (widget.api != null) {
        _remoteProjects = [
          project,
          for (final item in _remoteProjects)
            if (item.id != project.id) item,
        ];
      } else {
        _publishedProjects['${publication['projectId']}'] = _CommunityProject(
          id: '${publication['projectId']}',
          name: project.name,
          description: project.description,
          author: project.author,
          initials: project.initials,
          color: project.color,
          tags: project.tags,
          rating: 0,
          ratingCount: 0,
          downloads: 0,
          repositoryUrl: project.repositoryUrl,
          demoUrl: project.demoUrl,
          publication: publication,
        );
      }
      _projectComments.putIfAbsent(project.id, () => []);
      _tab = _CommunityTab.projects;
      _projectFilter = 'Wszystkie';
      _query = '';
      _searchController.clear();
    });
    _showMessage(
      widget.api == null
          ? 'Projekt dodany do podglądu Community.'
          : 'Projekt opublikowany w Community.',
    );
    if (widget.api != null) unawaited(_loadPublications());
  }

  Future<void> _composeListing() async {
    final api = widget.api;
    final listing = await showDialog<_CommunityListing>(
      context: context,
      builder: (context) => _ListingComposer(
        author: _currentDisplayName,
        publish: api == null
            ? null
            : (draft, {required price, required workMode}) async {
                final attachmentIds = await _uploadCommunityAttachments(
                  api,
                  draft.media,
                );
                final saved = await api.createCommunityListing({
                  'title': draft.title,
                  'category': draft.category,
                  'specialty': draft.specialty,
                  'description': draft.description,
                  'spans': _spansFromStyles(
                    draft.description,
                    draft.descriptionStyles,
                  ),
                  'price': price,
                  'workMode': workMode,
                  'skills': draft.skills,
                  'details': draft.details,
                  'attachmentIds': attachmentIds,
                });
                return _listingFromJson(saved);
              },
      ),
    );
    if (listing == null || !mounted) return;
    setState(() {
      _listings.removeWhere((item) => item.id == listing.id);
      _listings.insert(0, listing);
      _tab = _CommunityTab.listings;
      _query = '';
      _searchController.clear();
    });
    _showMessage(
      api == null
          ? 'Ogłoszenie dodane do podglądu Community.'
          : 'Ogłoszenie opublikowane w Community.',
    );
  }

  Future<void> _showProjectDetails(
    _CommunityProject project, {
    bool discussion = false,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => _CommunityDetailsDialog(
          project: project,
          initialSection: discussion ? 'discussion' : 'presentation',
          comments: _projectComments[project.id] ?? const [],
          currentUser: _currentDisplayName,
          onCommentsChanged: (comments) => setState(() {
            _projectComments[project.id] = comments;
          }),
          onAuthor: () =>
              _openMemberProfile(project.author, memberId: project.ownerId),
          onCommentAuthor: (comment) =>
              _openMemberProfile(comment.author, memberId: comment.authorId),
          onOpenLink: (url, label) {
            if (label == 'demo') unawaited(_recordDownload(project.id));
            _openExternalLink(url, label);
          },
          onContact: () => _startConversation(project.author),
          mediaUrl: widget.api?.communityMediaUrl,
          loadComments: _commentsLoader('projects', project.id),
          postComment: _commentPoster('projects', project.id),
        ),
      ),
    );
    if (widget.api != null && mounted) unawaited(_refreshProjectStats());
  }

  Future<void> _refreshProjectStats() async {
    try {
      final stats = await widget.api!.loadCommunityProjectStats();
      if (!mounted) return;
      setState(() {
        _applyProjectStats(stats);
        _remoteProjects = [
          for (final project in _remoteProjects)
            if (project.publication != null)
              _projectFromPublication(project.publication!)
            else
              project,
        ];
      });
    } on Object {
      // Stats are decorative; the feed stays usable without them.
    }
  }

  Future<void> _recordDownload(String publicationId) async {
    final api = widget.api;
    if (api == null) return;
    try {
      final stats = await api.recordCommunityDownload(publicationId);
      if (mounted) _updateProjectStats(publicationId, stats);
    } on Object {
      // Opening the demo must not depend on the download counter.
    }
  }

  Future<List<_CommunityComment>> Function()? _commentsLoader(
    String target,
    String id,
  ) {
    final api = widget.api;
    if (api == null) return null;
    return () async => [
      for (final comment in await api.loadCommunityComments(target, id))
        _commentFromJson(comment),
    ];
  }

  Future<_CommunityComment> Function(String body, List<DemoFile> files)?
  _commentPoster(String target, String id) {
    final api = widget.api;
    if (api == null) return null;
    return (body, files) async {
      final attachmentIds = await _uploadCommunityAttachments(api, files);
      final comment = await api.postCommunityComment(
        target,
        id,
        body: body,
        attachmentIds: attachmentIds,
      );
      return _commentFromJson(comment);
    };
  }

  Future<void> _rateProject(_CommunityProject project, int rating) async {
    final previous = _myRatings[project.id];
    setState(() => _myRatings[project.id] = rating);
    final api = widget.api;
    if (api == null) return;
    try {
      _updateProjectStats(
        project.id,
        await api.rateCommunityProject(project.id, rating),
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        if (previous == null) {
          _myRatings.remove(project.id);
        } else {
          _myRatings[project.id] = previous;
        }
      });
      _showMessage(
        error is ApiException ? error.message : 'Nie udało się zapisać oceny.',
      );
    }
  }

  Future<void> _toggleSaved(_CommunityProject project) async {
    final saved = !_savedProjects.contains(project.id);
    setState(() {
      if (saved) {
        _savedProjects.add(project.id);
      } else {
        _savedProjects.remove(project.id);
      }
    });
    final api = widget.api;
    if (api == null) return;
    try {
      await api.setCommunityProjectSaved(project.id, saved: saved);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        if (saved) {
          _savedProjects.remove(project.id);
        } else {
          _savedProjects.add(project.id);
        }
      });
      _showMessage(
        error is ApiException
            ? error.message
            : 'Nie udało się zapisać projektu.',
      );
    }
  }

  Future<void> _showListingDetails(
    _CommunityListing listing, {
    bool discussion = false,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => _CommunityDetailsDialog(
          listing: listing,
          initialSection: discussion ? 'discussion' : 'presentation',
          comments: _listingComments[listing.id] ?? const [],
          currentUser: _currentDisplayName,
          onCommentsChanged: (comments) => setState(() {
            _listingComments[listing.id] = comments;
          }),
          onAuthor: () =>
              _openMemberProfile(listing.author, memberId: listing.ownerId),
          onCommentAuthor: (comment) =>
              _openMemberProfile(comment.author, memberId: comment.authorId),
          onOpenLink: _openExternalLink,
          loadComments: _commentsLoader('listings', listing.id),
          postComment: _commentPoster('listings', listing.id),
          onContact: () => _startConversation(
            listing.author,
            openingMessage: 'Cześć! Piszę w sprawie: ${listing.title}',
          ),
        ),
      ),
    );
    if (widget.api != null && mounted) unawaited(_loadListings());
  }

  void _startConversation(String name, {String? openingMessage}) {
    _messagesController.startConversation(name, openingMessage: openingMessage);
    _openMessages(name);
  }

  void _openMessages([String? conversation]) {
    if (widget.onOpenMessages != null) {
      widget.onOpenMessages!(conversation: conversation);
      return;
    }
    _showMessages(initialConversation: conversation);
  }

  Future<void> _showMessages({String? initialConversation}) => showDialog<void>(
    context: context,
    builder: (context) => WorkspaceCommunityMessagesDialog(
      controller: _messagesController,
      initialConversation: initialConversation,
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_composingProject) {
      return CommunityPublishProjectPage(
        projects: widget.projects ?? _demoWorkspaceProjects,
        publishedProjectIds: _publishedProjects.keys.toSet(),
        api: widget.api,
        onOpenProjects: widget.onOpenProjects,
        onCancel: () => setState(() => _composingProject = false),
        onPublished: _onProjectPublished,
      );
    }
    return _feed(context);
  }

  Widget _feed(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          key: const ValueKey('community-open-own-profile'),
          onPressed: widget.onOpenOwnProfile,
          icon: const Icon(Icons.account_circle_outlined),
          label: const Text('Mój profil'),
        ),
      ),
      if (_publicationsError != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            _publicationsError!,
            style: const TextStyle(color: Color(0xffff8fa3)),
          ),
        ),
      _CommunityHero(
        onPublishProject: _composeProject,
        onCreateListing: _composeListing,
      ),
      const SizedBox(height: 18),
      if (widget.api == null)
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: const [
            _CommunityStat(
              icon: Icons.widgets_outlined,
              value: '128',
              label: 'projektów',
            ),
            _CommunityStat(
              icon: Icons.people_outline,
              value: '1.2k',
              label: 'twórców',
            ),
            _CommunityStat(
              icon: Icons.campaign_outlined,
              value: '34',
              label: 'ogłoszenia',
            ),
          ],
        )
      else
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _CommunityStat(
              icon: Icons.widgets_outlined,
              value: '${_remoteProjects.length}',
              label: 'projektów',
            ),
            _CommunityStat(
              icon: Icons.people_outline,
              value:
                  '${{for (final project in _remoteProjects) project.author, for (final listing in _listings) listing.author}.length}',
              label: 'twórców',
            ),
            _CommunityStat(
              icon: Icons.campaign_outlined,
              value: '${_listings.length}',
              label: 'ogłoszenia',
            ),
          ],
        ),
      const SizedBox(height: 20),
      _CommunityTabs(
        selected: _tab,
        onChanged: (tab) => setState(() => _tab = tab),
      ),
      const SizedBox(height: 14),
      if (_tab != _CommunityTab.chat) ...[
        _SearchAndFilters(
          tab: _tab,
          query: _query,
          controller: _searchController,
          selectedFilter: _projectFilter,
          onQueryChanged: (value) => setState(() => _query = value),
          onFilterChanged: (value) => setState(() => _projectFilter = value),
        ),
        const SizedBox(height: 14),
      ],
      if (_tab == _CommunityTab.projects)
        _buildProjects()
      else if (_tab == _CommunityTab.chat)
        CommunityGlobalChat(
          api: widget.api,
          isAdmin: widget.currentUser?['role'] == 'ADMIN',
          onOpenProfile: (name, id) => _openMemberProfile(name, memberId: id),
        )
      else
        _buildListings(),
      if (widget.api == null) ...[
        const SizedBox(height: 20),
        const _LocalPreviewNotice(),
      ],
    ],
  );

  Widget _buildProjects() {
    final projects = _visibleProjects;
    if (projects.isEmpty) {
      return const _EmptyCommunity(
        icon: Icons.search_off_rounded,
        title: 'Nie znaleziono projektów',
        subtitle: 'Zmień frazę lub filtr i spróbuj ponownie.',
      );
    }
    return Column(
      children: [
        for (final project in projects) ...[
          _ProjectCard(
            project: project,
            saved: _savedProjects.contains(project.id),
            myRating: _myRatings[project.id],
            commentsCount: widget.api == null
                ? _projectComments[project.id]?.length ?? 0
                : _projectStats[project.id]?['commentCount'] as int? ?? 0,
            onRate: (rating) => _rateProject(project, rating),
            onSave: () => _toggleSaved(project),
            onOpenDetails: () => _showProjectDetails(project),
            onOpenDiscussion: () =>
                _showProjectDetails(project, discussion: true),
            onAuthor: () =>
                _openMemberProfile(project.author, memberId: project.ownerId),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildListings() {
    final listings = _visibleListings;
    if (_listingsError != null) {
      return _EmptyCommunity(
        icon: Icons.cloud_off_outlined,
        title: 'Nie udało się wczytać ogłoszeń',
        subtitle: _listingsError!,
      );
    }
    if (listings.isEmpty) {
      return const _EmptyCommunity(
        icon: Icons.search_off_rounded,
        title: 'Nie znaleziono ogłoszeń',
        subtitle: 'Zmień frazę wyszukiwania lub dodaj własne ogłoszenie.',
      );
    }
    return Column(
      children: [
        for (final listing in listings) ...[
          _ListingCard(
            listing: listing,
            commentsCount: widget.api == null
                ? _listingComments[listing.id]?.length ?? 0
                : listing.commentCount,
            onOpenDetails: () => _showListingDetails(listing),
            onOpenDiscussion: () =>
                _showListingDetails(listing, discussion: true),
            onAuthor: () =>
                _openMemberProfile(listing.author, memberId: listing.ownerId),
            onContact: () => _startConversation(
              listing.author,
              openingMessage: 'Cześć! Piszę w sprawie: ${listing.title}',
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _CommunityHero extends StatelessWidget {
  const _CommunityHero({
    required this.onPublishProject,
    required this.onCreateListing,
  });

  final VoidCallback onPublishProject;
  final VoidCallback onCreateListing;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      gradient: const LinearGradient(
        colors: [Color(0xff242e54), Color(0xff20233a), Color(0xff172338)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      border: Border.all(color: const Color(0xff49527d)),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final actions = Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: onPublishProject,
              icon: const Icon(Icons.rocket_launch_outlined, size: 18),
              label: const Text('Opublikuj projekt'),
            ),
            OutlinedButton.icon(
              onPressed: onCreateListing,
              icon: const Icon(Icons.add_circle_outline, size: 18),
              label: const Text('Dodaj ogłoszenie'),
            ),
          ],
        );
        final heading = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xff9b8cff).withValues(alpha: .15),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text(
                'CCC COMMUNITY',
                style: TextStyle(
                  color: Color(0xffc7bfff),
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Twórz. Pokaż. Znajdź ludzi.',
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 7),
            const Text(
              'Odkrywaj projekty społeczności CCC, udostępniaj gry i łącz siły przy nowych pomysłach.',
              style: TextStyle(color: Color(0xffc3cbe0), height: 1.45),
            ),
          ],
        );
        if (constraints.maxWidth < 900) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [heading, const SizedBox(height: 16), actions],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: heading),
            const SizedBox(width: 20),
            actions,
          ],
        );
      },
    ),
  );
}

class _CommunityStat extends StatelessWidget {
  const _CommunityStat({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(
      color: const Color(0xff172338),
      border: Border.all(color: const Color(0xff29384e)),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17, color: const Color(0xffa99aff)),
        const SizedBox(width: 8),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(color: Color(0xffaebbd0), fontSize: 12),
        ),
      ],
    ),
  );
}

class _CommunityTabs extends StatelessWidget {
  const _CommunityTabs({required this.selected, required this.onChanged});

  final _CommunityTab selected;
  final ValueChanged<_CommunityTab> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      _tabButton(
        context,
        _CommunityTab.projects,
        'Projekty',
        Icons.apps_rounded,
      ),
      _tabButton(
        context,
        _CommunityTab.listings,
        'Ogłoszenia',
        Icons.campaign_outlined,
      ),
      _tabButton(
        context,
        _CommunityTab.chat,
        'Czat globalny',
        Icons.forum_outlined,
      ),
    ],
  );

  Widget _tabButton(
    BuildContext context,
    _CommunityTab tab,
    String label,
    IconData icon,
  ) {
    final active = selected == tab;
    return TextButton.icon(
      onPressed: () => onChanged(tab),
      icon: Icon(icon, size: 17),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: active ? Colors.white : const Color(0xffbac6da),
        backgroundColor: active
            ? const Color(0xff6757d8)
            : const Color(0xff172338),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}

class _SearchAndFilters extends StatelessWidget {
  const _SearchAndFilters({
    required this.tab,
    required this.query,
    required this.controller,
    required this.selectedFilter,
    required this.onQueryChanged,
    required this.onFilterChanged,
  });

  final _CommunityTab tab;
  final String query;
  final TextEditingController controller;
  final String selectedFilter;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<String> onFilterChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextField(
        key: const ValueKey('community-search'),
        controller: controller,
        onChanged: onQueryChanged,
        decoration: InputDecoration(
          hintText: tab == _CommunityTab.projects
              ? 'Szukaj projektów, gier i twórców...'
              : 'Szukaj ogłoszeń i usług...',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: query.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Wyczyść',
                  onPressed: () {
                    controller.clear();
                    onQueryChanged('');
                  },
                  icon: const Icon(Icons.close),
                ),
        ),
      ),
      if (tab == _CommunityTab.projects) ...[
        const SizedBox(height: 10),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (final filter in [
              'Wszystkie',
              'Gra',
              'Narzędzie',
              'Open source',
            ])
              ChoiceChip(
                label: Text(filter),
                selected: selectedFilter == filter,
                onSelected: (_) => onFilterChanged(filter),
              ),
          ],
        ),
      ],
    ],
  );
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    required this.project,
    required this.saved,
    required this.myRating,
    required this.commentsCount,
    required this.onRate,
    required this.onSave,
    required this.onOpenDetails,
    required this.onOpenDiscussion,
    required this.onAuthor,
  });

  final _CommunityProject project;
  final bool saved;
  final int? myRating;
  final int commentsCount;
  final ValueChanged<int> onRate;
  final VoidCallback onSave;
  final VoidCallback onOpenDetails;
  final VoidCallback onOpenDiscussion;
  final VoidCallback onAuthor;

  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      key: ValueKey('community-project-card-${project.id}'),
      onTap: onOpenDetails,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        project.color,
                        project.color.withValues(alpha: .55),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    project.tags.contains('Gra')
                        ? Icons.sports_esports
                        : Icons.auto_awesome,
                    color: Colors.white,
                    size: 25,
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 7,
                        runSpacing: 5,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          InkWell(
                            key: ValueKey(
                              'community-project-open-${project.id}',
                            ),
                            onTap: onOpenDetails,
                            borderRadius: BorderRadius.circular(5),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text(
                                project.name,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                            ),
                          ),
                          if (project.featured)
                            const _MiniBadge(
                              label: 'POLECANE',
                              color: Color(0xffffc45c),
                            ),
                          if (project.publication != null)
                            project.scanStatus == 'CLEAN'
                                ? const _MiniBadge(
                                    label: 'Linki sprawdzone',
                                    color: Color(0xff06d6a0),
                                  )
                                : const _MiniBadge(
                                    label: 'Niezweryfikowane linki',
                                    color: Color(0xffffd166),
                                  ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      InkWell(
                        key: ValueKey('community-author-${project.id}'),
                        borderRadius: BorderRadius.circular(20),
                        onTap: onAuthor,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircleAvatar(
                                radius: 11,
                                backgroundColor: project.color.withValues(
                                  alpha: .22,
                                ),
                                child: Text(
                                  project.initials,
                                  style: TextStyle(
                                    color: project.color,
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 7),
                              Text(
                                project.author,
                                style: const TextStyle(
                                  color: Color(0xffbbc7da),
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(width: 5),
                              const Icon(
                                Icons.open_in_new,
                                size: 12,
                                color: Color(0xff8797b0),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: saved ? 'Usuń z zapisanych' : 'Zapisz projekt',
                  onPressed: onSave,
                  icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
                  color: saved ? const Color(0xffffc45c) : null,
                ),
              ],
            ),
            const SizedBox(height: 13),
            _formattedCommunityText(
              project.description,
              const [],
              const TextStyle(color: Color(0xffc5cedd), height: 1.5),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final tag in project.tags)
                  _MiniBadge(
                    label: tag,
                    color: tag == 'Open source'
                        ? const Color(0xff51d6a4)
                        : const Color(0xffa99aff),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.star_rounded,
                      color: Color(0xffffc45c),
                      size: 19,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      '${project.rating}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      ' (${project.ratingCount})',
                      style: const TextStyle(
                        color: Color(0xffaebbd0),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.download_outlined,
                      size: 17,
                      color: Color(0xffaebbd0),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${project.downloads}',
                      style: const TextStyle(
                        color: Color(0xffaebbd0),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
                TextButton.icon(
                  onPressed: onOpenDiscussion,
                  icon: const Icon(Icons.forum_outlined, size: 16),
                  label: Text('$commentsCount · dyskusja'),
                ),
                if (myRating != null)
                  Text(
                    'Twoja ocena: $myRating/5',
                    style: const TextStyle(
                      color: Color(0xffa99aff),
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
            const Divider(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 7,
              children: [
                PopupMenuButton<int>(
                  tooltip: 'Oceń projekt',
                  onSelected: onRate,
                  itemBuilder: (context) => [
                    for (var rating = 5; rating >= 1; rating--)
                      PopupMenuItem(
                        value: rating,
                        child: Row(
                          children: [
                            const Icon(
                              Icons.star_rounded,
                              color: Color(0xffffc45c),
                            ),
                            const SizedBox(width: 8),
                            Text('$rating / 5'),
                          ],
                        ),
                      ),
                  ],
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(color: const Color(0xff46536a)),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.star_outline_rounded, size: 17),
                        SizedBox(width: 7),
                        Text('Oceń'),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _ListingCard extends StatelessWidget {
  const _ListingCard({
    required this.listing,
    required this.commentsCount,
    required this.onOpenDetails,
    required this.onOpenDiscussion,
    required this.onContact,
    required this.onAuthor,
  });

  final _CommunityListing listing;
  final int commentsCount;
  final VoidCallback onOpenDetails;
  final VoidCallback onOpenDiscussion;
  final VoidCallback onContact;
  final VoidCallback onAuthor;

  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      key: ValueKey('community-listing-card-${listing.id}'),
      onTap: onOpenDetails,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  key: ValueKey('community-listing-author-${listing.title}'),
                  borderRadius: BorderRadius.circular(26),
                  onTap: onAuthor,
                  child: CircleAvatar(
                    radius: 22,
                    backgroundColor: listing.color.withValues(alpha: .2),
                    child: Text(
                      listing.initials,
                      style: TextStyle(
                        color: listing.color,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _MiniBadge(
                        label: listing.category,
                        color: const Color(0xff9d8aff),
                      ),
                      const SizedBox(height: 5),
                      _MiniBadge(
                        label: listing.specialty,
                        color: const Color(0xff74b9ff),
                      ),
                      const SizedBox(height: 7),
                      InkWell(
                        key: ValueKey('community-listing-open-${listing.id}'),
                        borderRadius: BorderRadius.circular(5),
                        onTap: onOpenDetails,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            listing.title,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      InkWell(
                        key: ValueKey(
                          'community-listing-author-name-${listing.title}',
                        ),
                        borderRadius: BorderRadius.circular(6),
                        onTap: onAuthor,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Text(
                            listing.author,
                            style: const TextStyle(
                              color: Color(0xffb8c5d9),
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _formattedCommunityText(
              listing.description,
              listing.descriptionStyles,
              const TextStyle(color: Color(0xffc5cedd), height: 1.5),
            ),
            if (listing.skills.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final skill in listing.skills)
                    _MiniBadge(label: skill, color: const Color(0xff74b9ff)),
                ],
              ),
            ],
            const SizedBox(height: 13),
            Row(
              children: [
                const Icon(
                  Icons.payments_outlined,
                  size: 17,
                  color: Color(0xff69dcae),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    listing.price,
                    style: const TextStyle(
                      color: Color(0xff69dcae),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: onContact,
                  icon: const Icon(Icons.send_outlined, size: 16),
                  label: const Text('Napisz'),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onOpenDiscussion,
                icon: const Icon(Icons.forum_outlined, size: 16),
                label: Text('$commentsCount · szczegóły i dyskusja'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class WorkspaceCommunityMessagesDialog extends StatelessWidget {
  const WorkspaceCommunityMessagesDialog({
    required this.controller,
    required this.initialConversation,
    super.key,
  });

  final WorkspaceCommunityMessagesController controller;
  final String? initialConversation;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      key: const ValueKey('community-messages-dialog'),
      insetPadding: const EdgeInsets.all(20),
      child: SizedBox(
        width: (size.width - 40).clamp(280, 900).toDouble(),
        height: (size.height - 40).clamp(260, 680).toDouble(),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                children: [
                  const Icon(Icons.forum_outlined, color: Color(0xffa99aff)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Wiadomości',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Zamknij wiadomości',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: _MessagesPanel(
                  controller: controller,
                  initialConversation: initialConversation,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<bool> showCommunityUserProfile(
  BuildContext context,
  ApiClient api,
  String id,
) async {
  try {
    final data = await api.loadCommunityMemberProfile(id);
    if (!context.mounted) return false;
    final profile = _WorkspaceCommunityPageState._profileFromJson(data);
    final result = await showDialog<bool>(
      context: context,
      useSafeArea: false,
      builder: (dialogContext) => WorkspaceCommunityProfileDialog(
        profile: profile,
        onMessage: () => Navigator.pop(dialogContext, true),
        onOpenOwnProfile: null,
        onOpenLink: (url) async {
          final uri = Uri.tryParse(url);
          if (uri == null ||
              uri.scheme != 'https' ||
              !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
            if (dialogContext.mounted) {
              ScaffoldMessenger.maybeOf(dialogContext)?.showSnackBar(
                const SnackBar(content: Text('Nie udało się otworzyć linku.')),
              );
            }
          }
        },
        onFollowChanged: profile.isCurrentUser
            ? null
            : (following) async =>
                  (await api.setCommunityFollow(
                        id,
                        following: following,
                      ))['followers']
                      as int?,
      ),
    );
    return result == true;
  } on Exception catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            error is ApiException
                ? error.message
                : 'Nie udało się wczytać profilu.',
          ),
        ),
      );
    }
    return false;
  }
}

class _MessagesPanel extends StatefulWidget {
  const _MessagesPanel({
    required this.controller,
    required this.initialConversation,
  });

  final WorkspaceCommunityMessagesController controller;
  final String? initialConversation;

  @override
  State<_MessagesPanel> createState() => _MessagesPanelState();
}

class _MessagesPanelState extends State<_MessagesPanel> {
  final _controller = TextEditingController();
  final _memberSearchController = TextEditingController();
  String? _selectedConversation;

  Future<void> _openProfile(String name, String? id) async {
    final api = widget.controller._api;
    if (api == null) {
      final projects = _seedProjects
          .where((project) => project.author == name)
          .toList();
      await showDialog<void>(
        context: context,
        useSafeArea: false,
        builder: (dialogContext) => WorkspaceCommunityProfileDialog(
          profile: WorkspaceCommunityMemberProfile(
            name: name,
            initials: WorkspaceCommunityMessagesController._initials(name),
            color: _memberColor(name),
            bio: 'Profil podglądowy Community.',
            specialties: const [],
            projectNames: projects.map((project) => project.name).toList(),
          ),
          onMessage: () {
            Navigator.pop(dialogContext);
            setState(() => _selectedConversation = name);
          },
          onOpenOwnProfile: null,
          onOpenLink: (_) {},
        ),
      );
      return;
    }
    if (id == null || id.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text(
            'Nie można otworzyć profilu: brak identyfikatora użytkownika.',
          ),
        ),
      );
      return;
    }
    final contact = await showCommunityUserProfile(context, api, id);
    if (!mounted || !contact) return;
    final conversation = await widget.controller.openConversationForMember({
      'id': id,
      'displayName': name,
    });
    if (!mounted) return;
    if (conversation == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            widget.controller.errorMessage ?? 'Nie udało się otworzyć rozmowy.',
          ),
        ),
      );
    } else {
      setState(() => _selectedConversation = conversation);
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.controller._api == null) {
      _selectedConversation = widget.initialConversation;
    } else if (widget.initialConversation case final initial?) {
      final matches = widget.controller._messages.where(
        (message) => message.threadId == initial,
      );
      if (matches.isNotEmpty) {
        _selectedConversation = initial;
      } else {
        _memberSearchController.text = initial;
        unawaited(widget.controller.searchMembers(initial));
      }
    }
    widget.controller.addListener(_refresh);
    if (_selectedConversation != null) {
      widget.controller.markRead(_selectedConversation!);
    }
  }

  void _refresh() {
    if (!mounted) return;
    final initial = widget.initialConversation;
    if (_selectedConversation == null && initial != null) {
      final existing = widget.controller._messages.where(
        (message) => message.author == initial || message.threadId == initial,
      );
      if (existing.isNotEmpty) {
        _selectedConversation = existing.first.threadId;
        unawaited(widget.controller.loadAndMarkRead(_selectedConversation!));
      }
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    _controller.dispose();
    _memberSearchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selectedMessages = widget.controller._messages.where(
      (message) => message.threadId == _selectedConversation,
    );
    final active = selectedMessages.isEmpty ? null : selectedMessages.first;
    return Container(
      constraints: const BoxConstraints(minHeight: 340),
      decoration: BoxDecoration(
        color: const Color(0xff172338),
        border: Border.all(color: const Color(0xff29384e)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 650;
          final conversationList = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: TextField(
                  controller: _memberSearchController,
                  onChanged: (query) =>
                      unawaited(widget.controller.searchMembers(query)),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.person_search_outlined),
                    hintText: 'Znajdź użytkownika',
                    suffixIcon: IconButton(
                      tooltip: 'Odśwież rozmowy',
                      onPressed: () => unawaited(widget.controller.refresh()),
                      icon: const Icon(Icons.refresh),
                    ),
                  ),
                ),
              ),
              if (_memberSearchController.text.trim().length >= 2)
                for (final member in widget.controller.members)
                  ListTile(
                    dense: true,
                    leading: _Avatar(
                      _initialsForMember(member),
                      member['isAdmin'] == true
                          ? const Color(0xfff05260)
                          : const Color(0xff6f82ee),
                      admin: member['isAdmin'] == true,
                    ),
                    title: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () => _openProfile(
                          _memberName(member),
                          member['id'] as String?,
                        ),
                        child: member['isAdmin'] == true
                            ? _AdminName(_memberName(member))
                            : Text(_memberName(member)),
                      ),
                    ),
                    trailing: const Icon(Icons.add_comment_outlined, size: 18),
                    onTap: () async {
                      final conversationId = await widget.controller
                          .openConversationForMember(member);
                      if (conversationId != null && mounted) {
                        setState(() {
                          _selectedConversation = conversationId;
                          _memberSearchController.clear();
                          _controller.text =
                              widget.controller.draftMessage ?? '';
                          widget.controller.draftMessage = null;
                        });
                      }
                    },
                  ),
              if (widget.controller.errorMessage case final error?)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  child: Text(
                    error,
                    style: const TextStyle(color: Color(0xffff8c8c)),
                  ),
                ),
              const Padding(
                padding: EdgeInsets.fromLTRB(14, 10, 14, 8),
                child: Text(
                  'ROZMOWY',
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 1,
                    color: Color(0xff9eacc2),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (widget.controller._messages.isEmpty &&
                  !widget.controller.loading)
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('Nie masz jeszcze żadnych rozmów.'),
                ),
              for (final message in widget.controller._messages)
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    dense: true,
                    selected: _selectedConversation == message.threadId,
                    leading: _Avatar(
                      message.initials,
                      message.color,
                      admin: message.isAdmin,
                    ),
                    title: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () =>
                            _openProfile(message.author, message.memberId),
                        child: message.isAdmin
                            ? _AdminName(message.author)
                            : Text(
                                message.author,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                      ),
                    ),
                    subtitle: Text(
                      message.preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: message.unread
                        ? CircleAvatar(
                            radius: 11,
                            backgroundColor: const Color(0xff6757d8),
                            child: Text(
                              '${message.unreadCount}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                              ),
                            ),
                          )
                        : null,
                    onTap: () {
                      setState(() => _selectedConversation = message.threadId);
                      unawaited(
                        widget.controller.loadAndMarkRead(message.threadId),
                      );
                    },
                  ),
                ),
            ],
          );
          final conversation = active == null
              ? const _EmptyCommunity(
                  icon: Icons.forum_outlined,
                  title: 'Wybierz rozmowę',
                  subtitle: 'Wiadomości od twórców i odpowiedzi na ogłoszenia pojawią się tutaj.',
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Text(
                        'Administrator może przeglądać treść rozmów; dostęp jest zapisywany w audycie.',
                        style: TextStyle(
                          color: Color(0xffaebbd0),
                          fontSize: 11,
                        ),
                      ),
                    ),
                    ListTile(
                      leading: _Avatar(
                        active.initials,
                        active.color,
                        admin: active.isAdmin,
                      ),
                      title: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () =>
                              _openProfile(active.author, active.memberId),
                          child: active.isAdmin
                              ? _AdminName(active.author)
                              : Text(active.author),
                        ),
                      ),
                      subtitle: const Text('Wiadomość prywatna'),
                    ),
                    const Divider(height: 1),
                    if (widget.controller.errorMessage case final error?)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          error,
                          style: const TextStyle(color: Color(0xffff8c8c)),
                        ),
                      ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(12),
                        children: [
                          if (widget.controller
                              ._messagesFor(active.threadId)
                              .isEmpty)
                            const Text(
                              'Rozpocznij rozmowę. Zachowuj życzliwość i nie udostępniaj poufnych danych.',
                              style: TextStyle(
                                color: Color(0xffaebbd0),
                                height: 1.5,
                              ),
                            ),
                          for (final message in widget.controller._messagesFor(
                            active.threadId,
                          ))
                            Align(
                              alignment:
                                  message.senderId ==
                                      (widget.controller.currentUserId ??
                                          'current-user')
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 7),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color:
                                      message.senderId ==
                                          (widget.controller.currentUserId ??
                                              'current-user')
                                      ? const Color(0xff6757d8)
                                      : const Color(0xff26364e),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(message.content),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _controller,
                              key: const ValueKey('community-message'),
                              textInputAction: TextInputAction.send,
                              onSubmitted: (_) => _send(),
                              decoration: const InputDecoration(
                                hintText: 'Napisz wiadomość...',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filled(
                            tooltip: 'Wyślij',
                            onPressed: _send,
                            icon: const Icon(Icons.send_rounded),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
          if (narrow) {
            return Column(
              children: [
                conversationList,
                const Divider(height: 1),
                conversation,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 250, child: conversationList),
              const VerticalDivider(width: 1),
              Expanded(child: conversation),
            ],
          );
        },
      ),
    );
  }

  void _send() {
    final text = _controller.text.trim();
    final recipient = _selectedConversation;
    if (text.isEmpty || recipient == null) return;
    unawaited(widget.controller.send(recipient, text));
    _controller.clear();
  }

  String _memberName(Map<String, dynamic> member) =>
      member['displayName'] is String ? member['displayName'] as String : '';

  String _initialsForMember(Map<String, dynamic> member) =>
      _memberName(member)
          .split(RegExp(r'\s+'))
          .where((part) => part.isNotEmpty)
          .take(2)
          .map((part) => part[0])
          .join()
          .toUpperCase();
}

class _CommunityTextStyle {
  const _CommunityTextStyle({
    this.fontFamily = 'Roboto',
    this.fontSize = 16,
    this.bold = false,
    this.italic = false,
    this.underline = false,
  });

  final String fontFamily;
  final double fontSize;
  final bool bold;
  final bool italic;
  final bool underline;

  _CommunityTextStyle copyWith({
    String? fontFamily,
    double? fontSize,
    bool? bold,
    bool? italic,
    bool? underline,
  }) => _CommunityTextStyle(
    fontFamily: fontFamily ?? this.fontFamily,
    fontSize: fontSize ?? this.fontSize,
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    underline: underline ?? this.underline,
  );

  TextStyle toTextStyle() => TextStyle(
    fontFamily: fontFamily,
    fontSize: fontSize,
    fontWeight: bold ? FontWeight.w800 : FontWeight.normal,
    fontStyle: italic ? FontStyle.italic : FontStyle.normal,
    decoration: underline ? TextDecoration.underline : TextDecoration.none,
  );

  @override
  bool operator ==(Object other) =>
      other is _CommunityTextStyle &&
      other.fontFamily == fontFamily &&
      other.fontSize == fontSize &&
      other.bold == bold &&
      other.italic == italic &&
      other.underline == underline;

  @override
  int get hashCode =>
      Object.hash(fontFamily, fontSize, bold, italic, underline);
}

class _CommunityRichTextController extends TextEditingController {
  _CommunityRichTextController({String text = ''})
    : _observedText = text,
      super(text: text) {
    addListener(_syncFormatsWithText);
  }

  String _observedText;
  List<_CommunityTextStyle?> _formats = [];
  _CommunityTextStyle _typingStyle = const _CommunityTextStyle();
  bool _typingStylePending = false;

  List<_CommunityTextStyle?> get formattedStyles => List.unmodifiable(_formats);
  List<_CommunityTextStyle?> get trimmedStyles {
    final trimmedStart = text.length - text.trimLeft().length;
    final trimmedLength = text.trim().length;
    return List.unmodifiable(_formats.skip(trimmedStart).take(trimmedLength));
  }

  void setDocument(String value) {
    _formats = List<_CommunityTextStyle?>.filled(value.length, null);
    _typingStyle = const _CommunityTextStyle();
    _typingStylePending = false;
    _observedText = value;
    text = value;
  }

  void toggleBold() => _toggle(
    (style, enabled) => style.copyWith(bold: enabled),
    (style) => style.bold,
  );
  void toggleItalic() => _toggle(
    (style, enabled) => style.copyWith(italic: enabled),
    (style) => style.italic,
  );
  void toggleUnderline() => _toggle(
    (style, enabled) => style.copyWith(underline: enabled),
    (style) => style.underline,
  );

  void setFontFamily(String family) =>
      _apply((style) => style.copyWith(fontFamily: family));

  void setFontSize(double size) =>
      _apply((style) => style.copyWith(fontSize: size));

  void _toggle(
    _CommunityTextStyle Function(_CommunityTextStyle, bool) change,
    bool Function(_CommunityTextStyle) isEnabled,
  ) {
    final range = _selectionRange;
    final selectedStyles = range == null
        ? [_typingStyle]
        : _formats
              .skip(range.$1)
              .take(range.$2 - range.$1)
              .map((style) => style ?? _typingStyle)
              .toList();
    final enabled =
        selectedStyles.isNotEmpty && selectedStyles.every(isEnabled) == false;
    _apply((style) => change(style, enabled));
  }

  void _apply(_CommunityTextStyle Function(_CommunityTextStyle) change) {
    final range = _selectionRange;
    if (range == null) {
      _typingStyle = change(_typingStyle);
      _typingStylePending = true;
      return;
    }
    final requiredLength = text.length;
    if (_formats.length != requiredLength) {
      _formats = List<_CommunityTextStyle?>.filled(requiredLength, null);
    }
    for (var index = range.$1; index < range.$2; index++) {
      _formats[index] = change(_formats[index] ?? _typingStyle);
    }
    notifyListeners();
  }

  (int, int)? get _selectionRange {
    final selection = value.selection;
    if (!selection.isValid || selection.isCollapsed) return null;
    final start = selection.start.clamp(0, text.length);
    final end = selection.end.clamp(0, text.length);
    return start == end ? null : (start, end);
  }

  void _syncFormatsWithText() {
    final updatedText = text;
    if (updatedText == _observedText) return;

    var prefixLength = 0;
    while (prefixLength < _observedText.length &&
        prefixLength < updatedText.length &&
        _observedText.codeUnitAt(prefixLength) ==
            updatedText.codeUnitAt(prefixLength)) {
      prefixLength++;
    }
    var suffixLength = 0;
    while (suffixLength < _observedText.length - prefixLength &&
        suffixLength < updatedText.length - prefixLength &&
        _observedText.codeUnitAt(_observedText.length - suffixLength - 1) ==
            updatedText.codeUnitAt(updatedText.length - suffixLength - 1)) {
      suffixLength++;
    }

    final insertedLength = updatedText.length - prefixLength - suffixLength;
    final inheritedStyle = _typingStylePending
        ? _typingStyle
        : prefixLength > 0 && prefixLength - 1 < _formats.length
        ? _formats[prefixLength - 1]
        : _typingStyle;
    final nextFormats = <_CommunityTextStyle?>[
      ..._formats.take(prefixLength),
      ...List<_CommunityTextStyle?>.filled(insertedLength, inheritedStyle),
      if (suffixLength > 0)
        ..._formats.skip(_formats.length - suffixLength).take(suffixLength),
    ];
    _formats = nextFormats.length == updatedText.length
        ? nextFormats
        : List<_CommunityTextStyle?>.filled(updatedText.length, null);
    _observedText = updatedText;
    _typingStylePending = false;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (text.isEmpty) return TextSpan(style: style);
    final spans = <TextSpan>[];
    var start = 0;
    while (start < text.length) {
      final format = start < _formats.length ? _formats[start] : null;
      var end = start + 1;
      while (end < text.length &&
          end < _formats.length &&
          _formats[end] == format) {
        end++;
      }
      final composing =
          withComposing &&
          value.composing.isValid &&
          value.composing.start < end &&
          value.composing.end > start;
      spans.add(
        TextSpan(
          text: text.substring(start, end),
          style: format?.toTextStyle().copyWith(
            decoration: composing
                ? TextDecoration.combine([
                    if (format.underline) TextDecoration.underline,
                    TextDecoration.underline,
                  ])
                : null,
          ),
        ),
      );
      start = end;
    }
    return TextSpan(style: style, children: spans);
  }
}

class _RichPresentationEditor extends StatefulWidget {
  const _RichPresentationEditor({
    required this.controller,
    required this.label,
    required this.hint,
    required this.maxLength,
    required this.editorKey,
    required this.previewKey,
    required this.validator,
  });

  final _CommunityRichTextController controller;
  final String label;
  final String hint;
  final int maxLength;
  final Key editorKey;
  final Key previewKey;
  final FormFieldValidator<String> validator;

  @override
  State<_RichPresentationEditor> createState() =>
      _RichPresentationEditorState();
}

class _RichPresentationEditorState extends State<_RichPresentationEditor> {
  String _fontFamily = 'Roboto';
  double _fontSize = 16;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xff172338),
          border: Border.all(color: const Color(0xff35445c)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownButton<String>(
              key: const ValueKey('community-font-family'),
              value: _fontFamily,
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 'Roboto', child: Text('Sans')),
                DropdownMenuItem(value: 'serif', child: Text('Serif')),
                DropdownMenuItem(value: 'monospace', child: Text('Mono')),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => _fontFamily = value);
                widget.controller.setFontFamily(value);
              },
            ),
            DropdownButton<double>(
              key: const ValueKey('community-font-size'),
              value: _fontSize,
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 12, child: Text('12')),
                DropdownMenuItem(value: 14, child: Text('14')),
                DropdownMenuItem(value: 16, child: Text('16')),
                DropdownMenuItem(value: 20, child: Text('20')),
                DropdownMenuItem(value: 24, child: Text('24')),
                DropdownMenuItem(value: 32, child: Text('32')),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => _fontSize = value);
                widget.controller.setFontSize(value);
              },
            ),
            IconButton(
              key: const ValueKey('community-format-bold'),
              tooltip: 'Pogrubienie',
              onPressed: widget.controller.toggleBold,
              icon: const Icon(Icons.format_bold),
            ),
            IconButton(
              key: const ValueKey('community-format-italic'),
              tooltip: 'Kursywa',
              onPressed: widget.controller.toggleItalic,
              icon: const Icon(Icons.format_italic),
            ),
            IconButton(
              key: const ValueKey('community-format-underline'),
              tooltip: 'Podkreślenie',
              onPressed: widget.controller.toggleUnderline,
              icon: const Icon(Icons.format_underlined),
            ),
          ],
        ),
      ),
      TextFormField(
        key: widget.editorKey,
        controller: widget.controller,
        maxLength: widget.maxLength,
        minLines: 5,
        maxLines: 9,
        validator: widget.validator,
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hint,
          alignLabelWithHint: true,
          helperText: 'Zaznacz tekst i użyj paska formatowania. Dodaj obrazy lub GIF-y poniżej.',
        ),
      ),
      Container(
        key: widget.previewKey,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xff111c2c),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'PODGLĄD PREZENTACJI',
              style: TextStyle(
                color: Color(0xff9eacc2),
                fontSize: 10,
                letterSpacing: 1,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: widget.controller,
              builder: (context, _, child) => _formattedCommunityText(
                widget.controller.text,
                widget.controller.formattedStyles,
                const TextStyle(color: Color(0xffd5deed), height: 1.6),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

Widget _formattedCommunityText(
  String text,
  List<_CommunityTextStyle?> styles,
  TextStyle baseStyle,
) {
  if (text.isEmpty) {
    return Text('Treść prezentacji pojawi się tutaj.', style: baseStyle);
  }
  final spans = <TextSpan>[];
  var start = 0;
  while (start < text.length) {
    final format = start < styles.length ? styles[start] : null;
    var end = start + 1;
    while (end < text.length && end < styles.length && styles[end] == format) {
      end++;
    }
    spans.add(
      TextSpan(text: text.substring(start, end), style: format?.toTextStyle()),
    );
    start = end;
  }
  return RichText(
    text: TextSpan(style: baseStyle, children: spans),
  );
}

const _memberPalette = [
  Color(0xff7b61ff),
  Color(0xff06d6a0),
  Color(0xffef476f),
  Color(0xff118ab2),
  Color(0xffed9b52),
  Color(0xffb06de5),
];

Color _memberColor(String seed) {
  var hash = 0;
  for (final unit in seed.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return _memberPalette[hash % _memberPalette.length];
}

String _relativeTime(Object? value, {DateTime? now}) {
  final date = value is String ? DateTime.tryParse(value)?.toLocal() : null;
  if (date == null) return 'teraz';
  final diff = (now ?? DateTime.now()).difference(date);
  if (diff.inMinutes < 1) return 'teraz';
  if (diff.inHours < 1) return '${diff.inMinutes} min temu';
  if (diff.inDays < 1) return '${diff.inHours} godz. temu';
  if (diff.inDays == 1) return 'wczoraj';
  if (diff.inDays < 7) return '${diff.inDays} dni temu';
  String two(int part) => part.toString().padLeft(2, '0');
  return '${two(date.day)}.${two(date.month)}.${date.year}';
}

/// Groups per-character styles into runs. Never splits a surrogate pair.
List<Map<String, Object>> _spansFromStyles(
  String text,
  List<_CommunityTextStyle?> styles,
) {
  if (text.isEmpty) return const [];
  const plain = _CommunityTextStyle();
  _CommunityTextStyle styleAt(int index) =>
      (index < styles.length ? styles[index] : null) ?? plain;
  Map<String, Object> span(String part, _CommunityTextStyle style) => {
    'text': part,
    if (style.fontFamily != plain.fontFamily) 'fontFamily': style.fontFamily,
    if (style.fontSize != plain.fontSize) 'fontSize': style.fontSize,
    if (style.bold) 'bold': true,
    if (style.italic) 'italic': true,
    if (style.underline) 'underline': true,
  };
  final spans = <Map<String, Object>>[];
  var start = 0;
  var current = styleAt(0);
  for (var index = 1; index < text.length; index++) {
    final unit = text.codeUnitAt(index);
    if (unit >= 0xdc00 && unit <= 0xdfff) continue;
    final style = styleAt(index);
    if (style == current) continue;
    spans.add(span(text.substring(start, index), current));
    start = index;
    current = style;
  }
  spans.add(span(text.substring(start), current));
  if (spans.length == 1 && spans.single.length == 1) return const [];
  return spans;
}

List<_CommunityTextStyle?> _stylesFromSpans(Object? spans, String text) {
  if (spans is! List || spans.isEmpty) return const [];
  final styles = <_CommunityTextStyle?>[];
  for (final span in spans) {
    if (span is! Map || span['text'] is! String) return const [];
    final style = _CommunityTextStyle(
      fontFamily: span['fontFamily'] as String? ?? 'Roboto',
      fontSize: (span['fontSize'] as num?)?.toDouble() ?? 16,
      bold: span['bold'] == true,
      italic: span['italic'] == true,
      underline: span['underline'] == true,
    );
    styles.addAll(List.filled((span['text'] as String).length, style));
  }
  return styles.length == text.length ? styles : const [];
}

const _documentMimeTypes = {
  'pdf': 'application/pdf',
  'txt': 'text/plain',
  'md': 'text/markdown',
  'docx':
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
};

const _listingDetailLabels = {
  'projectContext': 'Projekt i kontekst',
  'deliverable': 'Oczekiwany rezultat / zakres',
  'deadline': 'Termin realizacji',
  'role': 'Stanowisko / rola',
  'responsibilities': 'Zakres obowiązków',
  'requirements': 'Wymagania',
  'experience': 'Doświadczenie',
  'contractType': 'Rodzaj współpracy',
  'desiredRole': 'Szukana rola / specjalizacja',
  'availability': 'Dostępność',
  'portfolio': 'Portfolio (link lub opis)',
  'serviceScope': 'Zakres oferowanych usług',
  'acceptanceCriteria': 'Kryteria odbioru',
  'visualStyle': 'Styl graficzny i wymagania wizualne',
  'visualDeliverable': 'Formaty i warianty grafik',
  'techStack': 'Technologie i wersje',
  'targetPlatforms': 'Platformy docelowe',
  'repositoryAccess': 'Repozytorium i dostęp developerski',
  'audioDeliverables': 'Elementy audio do przygotowania',
  'technicalFormat': 'Formaty i parametry techniczne',
  'designDeliverables': 'Dokumenty i elementy designu',
  'referenceGames': 'Gry referencyjne i inspiracje',
  'testScope': 'Zakres i rodzaje testów',
  'reportFormat': 'Format raportowania błędów',
  'targetAudience': 'Grupa docelowa',
  'promotionChannels': 'Kanały promocji',
  'successMetrics': 'Mierniki sukcesu',
  'specialtyDescription': 'Dodatkowe wymagania branżowe',
};

String? _uploadMimeType(DemoFile file) {
  final media = communityMediaMimeType(file.name, file.bytes);
  if (media != null) return media;
  final dot = file.name.lastIndexOf('.');
  if (dot < 0) return null;
  return _documentMimeTypes[file.name.substring(dot + 1).toLowerCase()];
}

const _maxCommunityImageBytes = 7 * 1024 * 1024;
const _maxCommunityVideoBytes = 30 * 1024 * 1024;

/// Uploads attachments to the Community server and returns their media ids.
Future<List<String>> _uploadCommunityAttachments(
  ApiClient api,
  List<DemoFile> files,
) async {
  final prepared = <(DemoFile, String)>[];
  for (final file in files) {
    final mimeType = _uploadMimeType(file);
    if (mimeType == null) {
      throw ApiException(
        'COMMUNITY_UNSUPPORTED_FILE',
        'Nieobsługiwany typ pliku: ${file.name}. Dozwolone: obrazy, GIF, '
            'MP4/WebM, PDF, TXT, MD, DOCX, XLSX, PPTX.',
      );
    }
    final limit = mimeType.startsWith('video/')
        ? _maxCommunityVideoBytes
        : _maxCommunityImageBytes;
    if (file.size > limit) {
      throw ApiException(
        'COMMUNITY_MEDIA_TOO_LARGE',
        '${file.name}: maksymalnie ${limit ~/ (1024 * 1024)} MB.',
      );
    }
    prepared.add((file, mimeType));
  }
  return [
    for (final (file, mimeType) in prepared)
      (await api.uploadCommunityMedia(
            filename: file.name,
            mimeType: mimeType,
            bytes: file.bytes,
          ))['id']
          as String,
  ];
}

class _RemoteMediaGallery extends StatelessWidget {
  const _RemoteMediaGallery({required this.files, required this.onOpen});

  final List<_CommunityRemoteFile> files;
  final ValueChanged<_CommunityRemoteFile> onOpen;

  @override
  Widget build(BuildContext context) {
    final visual = files.where((file) => file.isImage || file.isVideo);
    final other = files.where((file) => !file.isImage && !file.isVideo);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (visual.isNotEmpty)
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final file in visual)
                  SizedBox(
                    width: file.isVideo ? 320 : 200,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: file.isVideo
                              ? CommunityVideoPlayer(
                                  key: ValueKey(
                                    'community-remote-video-${file.url}',
                                  ),
                                  source: file.url,
                                  label: file.name,
                                  onOpenExternal: (_) => onOpen(file),
                                )
                              : InkWell(
                                  onTap: () => onOpen(file),
                                  child: Image.network(
                                    file.url,
                                    width: 200,
                                    height: 124,
                                    fit: BoxFit.cover,
                                    errorBuilder: (context, error, stack) =>
                                        Container(
                                          width: 200,
                                          height: 124,
                                          color: const Color(0xff172338),
                                          alignment: Alignment.center,
                                          child: const Icon(
                                            Icons.broken_image_outlined,
                                          ),
                                        ),
                                  ),
                                ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xffaebbd0),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          if (other.isNotEmpty) ...[
            if (visual.isNotEmpty) const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final file in other)
                  ActionChip(
                    avatar: const Icon(Icons.download_rounded, size: 16),
                    label: Text(file.name),
                    onPressed: () => onOpen(file),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

Widget _communityMediaGallery(List<DemoFile> files) {
  final images = files.where((file) {
    final name = file.name.toLowerCase();
    return name.endsWith('.png') ||
        name.endsWith('.jpg') ||
        name.endsWith('.jpeg') ||
        name.endsWith('.webp') ||
        name.endsWith('.gif');
  }).toList();
  if (images.isEmpty) return const SizedBox.shrink();
  return Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final file in images)
          SizedBox(
            width: 180,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(
                    file.bytes,
                    width: 180,
                    height: 110,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (context, error, stackTrace) => Container(
                      width: 180,
                      height: 110,
                      color: const Color(0xff172338),
                      alignment: Alignment.center,
                      child: const Icon(Icons.broken_image_outlined),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xffaebbd0),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

typedef _ListingPublisher = Future<_CommunityListing> Function(
  _CommunityListing draft, {
  required String price,
  required String workMode,
});

class _ListingComposer extends StatefulWidget {
  const _ListingComposer({required this.author, this.publish});

  final String author;
  final _ListingPublisher? publish;

  @override
  State<_ListingComposer> createState() => _ListingComposerState();
}

class _ListingComposerState extends State<_ListingComposer> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = _CommunityRichTextController();
  final _price = TextEditingController();
  final _skills = TextEditingController();
  final _detailControllers = <String, TextEditingController>{};
  final List<DemoFile> _attachments = [];
  String _category = 'Szukam grafika';
  String _specialty = 'Grafika i multimedia';
  String _workMode = 'Zdalnie';
  String _currency = 'PLN';
  String _compensationPeriod = 'miesięcznie';
  String _taxBasis = 'brutto';
  bool _publishing = false;
  String? _publishError;

  String get _formattedCompensation {
    final amount = _price.text.trim();
    return amount.isEmpty
        ? 'Warunki do uzgodnienia'
        : '$amount $_currency $_compensationPeriod $_taxBasis';
  }

  static const _detailsByCategory = <String, List<(String, String)>>{
    'Szukam grafika': [
      ('projectContext', 'Opisz projekt, odbiorcę i kontekst zadania'),
      ('deliverable', 'Wymień konkretne materiały i formaty do dostarczenia'),
      ('visualStyle', 'Opisz styl, referencje i ograniczenia techniczne'),
      ('deadline', 'Podaj termin i ewentualne kamienie milowe'),
    ],
    'Szukam pracownika': [
      ('role', 'Jakiej roli / stanowiska szukasz?'),
      ('projectContext', 'Opisz projekt, zespół i cel rekrutacji'),
      ('responsibilities', 'Wymień główne obowiązki'),
      ('requirements', 'Podaj wymagania konieczne i mile widziane'),
      ('experience', 'Opisz wymagany poziom doświadczenia'),
      ('contractType', 'Podaj formę i wymiar współpracy'),
    ],
    'Szukam pracy': [
      ('desiredRole', 'Jakiej roli lub rodzaju zleceń szukasz?'),
      ('experience', 'Opisz doświadczenie i najważniejsze osiągnięcia'),
      ('availability', 'Podaj dostępność i preferowany wymiar pracy'),
      ('portfolio', 'Dodaj link do portfolio albo opisz załączone materiały'),
    ],
    'Usługi': [
      ('serviceScope', 'Opisz oferowane usługi i zakres realizacji'),
      ('experience', 'Opisz doświadczenie i przykładowe realizacje'),
      ('availability', 'Podaj dostępność i typowy czas realizacji'),
      ('portfolio', 'Dodaj link do portfolio albo opisz załączone materiały'),
    ],
    'Szukam wykonawcy': [
      (
        'deliverable',
        'Opisz dokładny rezultat, np. model 3D z formatami plików',
      ),
      ('projectContext', 'Podaj kontekst projektu i materiały referencyjne'),
      ('deadline', 'Podaj termin realizacji lub etapy'),
      ('acceptanceCriteria', 'Opisz kryteria odbioru i wymagane poprawki'),
    ],
    'Oferuję zlecenie': [
      (
        'deliverable',
        'Opisz dokładny rezultat, np. model 3D z formatami plików',
      ),
      ('projectContext', 'Podaj kontekst projektu i materiały referencyjne'),
      ('deadline', 'Podaj termin realizacji lub etapy'),
      ('acceptanceCriteria', 'Opisz kryteria odbioru i wymagane poprawki'),
    ],
  };

  static const _detailsBySpecialty = <String, List<(String, String)>>{
    'Grafika i multimedia': [
      ('visualStyle', 'Opisz styl, referencje i ograniczenia techniczne'),
      ('visualDeliverable', 'Podaj formaty plików, rozdzielczości i warianty'),
    ],
    'Programowanie i IT': [
      ('techStack', 'Wymień języki, silniki, biblioteki i wersje'),
      ('targetPlatforms', 'Podaj platformy, urządzenia lub systemy docelowe'),
      (
        'repositoryAccess',
        'Opisz repozytorium i wymagany sposób pracy z kodem',
      ),
    ],
    'Audio i muzyka': [
      ('audioDeliverables', 'Wymień ścieżki, efekty i liczbę wariantów'),
      ('technicalFormat', 'Podaj formaty audio, częstotliwość i wymagania'),
    ],
    'Game design': [
      ('designDeliverables', 'Wymień wymagane dokumenty i elementy designu'),
      ('referenceGames', 'Opisz gry referencyjne i inspiracje'),
    ],
    'QA i testowanie': [
      ('targetPlatforms', 'Podaj platformy, urządzenia lub systemy docelowe'),
      ('testScope', 'Opisz zakres testów i wymagane scenariusze'),
      ('reportFormat', 'Opisz oczekiwany format raportu i zgłoszeń błędów'),
    ],
    'Marketing': [
      ('targetAudience', 'Opisz grupę docelową i rynki'),
      ('promotionChannels', 'Wymień kanały promocji i wymagane materiały'),
      ('successMetrics', 'Określ cele i mierniki skuteczności'),
    ],
    'Inne': [('specialtyDescription', 'Opisz dodatkowe wymagania branżowe')],
  };

  List<(String, String)> get _activeDetailFields {
    final fields = [
      ..._detailsByCategory[_category]!,
      ..._detailsBySpecialty[_specialty]!,
    ];
    final seen = <String>{};
    return [
      for (final field in fields)
        if (seen.add(field.$1)) field,
    ];
  }

  static const _categories = [
    ('Szukam grafika', '2D, 3D, animacja i UI', Icons.palette_outlined),
    ('Szukam pracownika', 'Zespół, projekt i rekrutacja', Icons.group_add),
    ('Szukam pracy', 'Pokaż doświadczenie i portfolio', Icons.work_outline),
    ('Usługi', 'Oferuję swoje umiejętności', Icons.handyman_outlined),
    (
      'Szukam wykonawcy',
      'Zleć pojedynczą pracę, np. model 3D',
      Icons.person_search_outlined,
    ),
    (
      'Oferuję zlecenie',
      'Opublikuj jednorazowe zadanie dla wykonawcy',
      Icons.assignment_outlined,
    ),
  ];

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _price.dispose();
    _skills.dispose();
    for (final controller in _detailControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.all(20),
    constraints: BoxConstraints(
      maxWidth: 1000,
      maxHeight: MediaQuery.sizeOf(context).height * .92,
    ),
    title: const Text('Stwórz prezentację ogłoszenia'),
    content: SizedBox(
      width: (MediaQuery.sizeOf(context).width - 40).clamp(240, 920).toDouble(),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '1. Wybierz cel i kategorię ogłoszenia',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              DropdownButtonFormField<String>(
                key: const ValueKey('community-listing-specialty'),
                initialValue: _specialty,
                decoration: const InputDecoration(
                  labelText: 'Kategoria zawodowa / branża',
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'Grafika i multimedia',
                    child: Text('Grafika i multimedia'),
                  ),
                  DropdownMenuItem(
                    value: 'Programowanie i IT',
                    child: Text('Programowanie i IT'),
                  ),
                  DropdownMenuItem(
                    value: 'Audio i muzyka',
                    child: Text('Audio i muzyka'),
                  ),
                  DropdownMenuItem(
                    value: 'Game design',
                    child: Text('Game design'),
                  ),
                  DropdownMenuItem(
                    value: 'QA i testowanie',
                    child: Text('QA i testowanie'),
                  ),
                  DropdownMenuItem(
                    value: 'Marketing',
                    child: Text('Marketing'),
                  ),
                  DropdownMenuItem(value: 'Inne', child: Text('Inne')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _specialty = value);
                },
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, constraints) => Wrap(
                  spacing: 9,
                  runSpacing: 9,
                  children: [
                    for (final item in _categories)
                      SizedBox(
                        width: constraints.maxWidth < 430
                            ? constraints.maxWidth
                            : (constraints.maxWidth - 9) / 2,
                        child: _ListingCategoryTile(
                          title: item.$1,
                          subtitle: item.$2,
                          icon: item.$3,
                          selected: _category == item.$1,
                          onTap: () => setState(() {
                            _category = item.$1;
                            if (item.$1 == 'Szukam wykonawcy' ||
                                item.$1 == 'Oferuję zlecenie') {
                              _compensationPeriod = 'jednorazowo';
                            }
                          }),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                '2. Przygotuj treść ogłoszenia',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              TextFormField(
                controller: _title,
                maxLength: 100,
                decoration: const InputDecoration(
                  labelText: 'Tytuł ogłoszenia',
                  prefixIcon: Icon(Icons.title),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Podaj tytuł ogłoszenia.'
                    : null,
              ),
              _RichPresentationEditor(
                controller: _description,
                editorKey: const ValueKey(
                  'community-listing-presentation-editor',
                ),
                previewKey: const ValueKey(
                  'community-listing-presentation-preview',
                ),
                label: 'Szczegółowy opis i prezentacja',
                hint: 'Opisz zakres, wymagania, terminy i współpracę...',
                maxLength: 1000,
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Dodaj szczegóły ogłoszenia.'
                    : null,
              ),
              const SizedBox(height: 8),
              Text(
                'Szczegóły wymagane dla celu „$_category” i branży „$_specialty”',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              for (final (key, hint) in _activeDetailFields)
                TextFormField(
                  key: ValueKey('community-listing-detail-$key'),
                  controller: _detailControllers.putIfAbsent(
                    key,
                    TextEditingController.new,
                  ),
                  maxLength: 500,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: _listingDetailLabels[key],
                    hintText: hint,
                    alignLabelWithHint: true,
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'To pole jest wymagane dla wybranej kategorii.'
                      : null,
                ),
              TextFormField(
                controller: _skills,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'Umiejętności / tagi',
                  hintText: 'np. Blender, Unity, ilustracja',
                  prefixIcon: Icon(Icons.sell_outlined),
                ),
              ),
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth < 500
                      ? constraints.maxWidth
                      : (constraints.maxWidth - 10) / 2;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    children: [
                      SizedBox(
                        width: width,
                        child: TextFormField(
                          key: const ValueKey('community-listing-amount'),
                          controller: _price,
                          maxLength: 12,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: const InputDecoration(
                            labelText: 'Wynagrodzenie / stawka',
                            hintText: 'np. 8500',
                            prefixIcon: Icon(Icons.payments_outlined),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: width,
                        child: DropdownButtonFormField<String>(
                          key: const ValueKey('community-listing-currency'),
                          initialValue: _currency,
                          decoration: const InputDecoration(
                            labelText: 'Waluta',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'PLN',
                              child: Text('PLN — złoty'),
                            ),
                            DropdownMenuItem(
                              value: 'EUR',
                              child: Text('EUR — euro'),
                            ),
                            DropdownMenuItem(
                              value: 'USD',
                              child: Text('USD — dolar'),
                            ),
                            DropdownMenuItem(
                              value: 'GBP',
                              child: Text('GBP — funt'),
                            ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _currency = value);
                            }
                          },
                        ),
                      ),
                      SizedBox(
                        width: width,
                        child: DropdownButtonFormField<String>(
                          key: const ValueKey(
                            'community-listing-compensation-period',
                          ),
                          initialValue: _compensationPeriod,
                          decoration: const InputDecoration(
                            labelText: 'Okres / sposób rozliczenia',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'godzinowo',
                              child: Text('Godzinowo'),
                            ),
                            DropdownMenuItem(
                              value: 'miesięcznie',
                              child: Text('Miesięcznie'),
                            ),
                            DropdownMenuItem(
                              value: 'za projekt',
                              child: Text('Za projekt'),
                            ),
                            DropdownMenuItem(
                              value: 'jednorazowo',
                              child: Text('Jednorazowo'),
                            ),
                            DropdownMenuItem(
                              value: 'do uzgodnienia',
                              child: Text('Do uzgodnienia'),
                            ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _compensationPeriod = value);
                            }
                          },
                        ),
                      ),
                      SizedBox(
                        width: width,
                        child: DropdownButtonFormField<String>(
                          initialValue: _workMode,
                          decoration: const InputDecoration(
                            labelText: 'Tryb pracy',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'Zdalnie',
                              child: Text('Zdalnie'),
                            ),
                            DropdownMenuItem(
                              value: 'Hybrydowo',
                              child: Text('Hybrydowo'),
                            ),
                            DropdownMenuItem(
                              value: 'Na miejscu',
                              child: Text('Na miejscu'),
                            ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _workMode = value);
                            }
                          },
                        ),
                      ),
                      SizedBox(
                        width: width,
                        child: DropdownButtonFormField<String>(
                          key: const ValueKey('community-listing-tax-basis'),
                          initialValue: _taxBasis,
                          decoration: const InputDecoration(labelText: 'Kwota'),
                          items: const [
                            DropdownMenuItem(
                              value: 'brutto',
                              child: Text('Brutto'),
                            ),
                            DropdownMenuItem(
                              value: 'netto',
                              child: Text('Netto'),
                            ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _taxBasis = value);
                            }
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              Text(
                _category == 'Szukam wykonawcy' ||
                        _category == 'Oferuję zlecenie'
                    ? '3. Dodaj dokumenty i materiały do zlecenia'
                    : '3. Dodaj obrazy, dokumenty i portfolio',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              DemoAttachments(
                files: _attachments,
                onChanged: (files) => setState(() {
                  _attachments
                    ..clear()
                    ..addAll(files);
                }),
                enabled: !_publishing,
                caption: widget.publish == null
                    ? 'PNG, JPG, WebP, GIF, portfolio i dokumenty · 10 MB/plik, 30 MB łącznie'
                    : 'Obrazy, GIF, MP4/WebM, PDF, DOCX, XLSX, PPTX, TXT · '
                          'zapisywane na serwerze i skanowane antywirusem',
              ),
              if (_attachments.isNotEmpty) _communityMediaGallery(_attachments),
              if (_publishError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    _publishError!,
                    key: const ValueKey('community-listing-error'),
                    style: const TextStyle(color: Color(0xffff8fa3)),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _publishing ? null : () => Navigator.pop(context),
        child: const Text('Anuluj'),
      ),
      FilledButton(
        onPressed: _publishing
            ? null
            : () async {
                if (!_formKey.currentState!.validate()) return;
                final draft = _CommunityListing(
                  id: 'listing-${DateTime.now().microsecondsSinceEpoch}',
                  title: _title.text.trim(),
                  description: _description.text.trim(),
                  descriptionStyles: _description.trimmedStyles,
                  author: widget.author,
                  category: _category,
                  specialty: _specialty,
                  price: [_formattedCompensation, _workMode].join(' · '),
                  details: {
                    for (final (key, _) in _activeDetailFields)
                      key: _detailControllers[key]!.text.trim(),
                  },
                  initials: widget.author
                      .split(RegExp(r'\s+'))
                      .where((part) => part.isNotEmpty)
                      .take(2)
                      .map((part) => part[0])
                      .join()
                      .toUpperCase(),
                  color: const Color(0xff6f82ee),
                  skills: _skills.text
                      .split(',')
                      .map((skill) => skill.trim())
                      .where((skill) => skill.isNotEmpty)
                      .take(8)
                      .toList(),
                  attachments: _attachments.map((file) => file.name).toList(),
                  media: List.of(_attachments),
                );
                final publish = widget.publish;
                if (publish == null) {
                  Navigator.pop(context, draft);
                  return;
                }
                setState(() {
                  _publishing = true;
                  _publishError = null;
                });
                try {
                  final saved = await publish(
                    draft,
                    price: _formattedCompensation,
                    workMode: _workMode,
                  );
                  if (context.mounted) Navigator.pop(context, saved);
                } on Object catch (error) {
                  if (!mounted) return;
                  setState(() {
                    _publishing = false;
                    _publishError = error is ApiException
                        ? error.message
                        : 'Nie udało się opublikować ogłoszenia.';
                  });
                }
              },
        child: _publishing
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Dodaj ogłoszenie'),
      ),
    ],
  );
}

class _ListingCategoryTile extends StatelessWidget {
  const _ListingCategoryTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = selected
        ? Theme.of(context).colorScheme.primary
        : const Color(0xffaebbd0);
    return Material(
      color: selected
          ? Theme.of(context).colorScheme.primary.withValues(alpha: .12)
          : const Color(0xff172338),
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        key: ValueKey('community-listing-category-$title'),
        borderRadius: BorderRadius.circular(13),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border.all(
              color: selected ? accent : const Color(0xff35445c),
              width: selected ? 2 : 1,
            ),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Row(
            children: [
              Icon(icon, color: accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: Color(0xffaebbd0),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected) Icon(Icons.check_circle, color: accent, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommunityDetailsDialog extends StatefulWidget {
  const _CommunityDetailsDialog({
    this.project,
    this.listing,
    this.initialSection = 'presentation',
    required this.comments,
    required this.currentUser,
    required this.onCommentsChanged,
    required this.onAuthor,
    required this.onCommentAuthor,
    required this.onOpenLink,
    required this.onContact,
    this.mediaUrl,
    this.loadComments,
    this.postComment,
  }) : assert(project != null || listing != null);

  final _CommunityProject? project;
  final _CommunityListing? listing;
  final String initialSection;
  final List<_CommunityComment> comments;
  final String currentUser;
  final ValueChanged<List<_CommunityComment>> onCommentsChanged;
  final VoidCallback onAuthor;
  final ValueChanged<_CommunityComment> onCommentAuthor;
  final void Function(String?, String) onOpenLink;
  final VoidCallback onContact;
  final CommunityMediaUrlResolver? mediaUrl;

  /// Server-backed discussion; when null comments stay in the local preview.
  final Future<List<_CommunityComment>> Function()? loadComments;
  final Future<_CommunityComment> Function(String body, List<DemoFile> files)?
  postComment;

  @override
  State<_CommunityDetailsDialog> createState() =>
      _CommunityDetailsDialogState();
}

class _CommunityDetailsDialogState extends State<_CommunityDetailsDialog> {
  final _commentController = TextEditingController();
  final List<DemoFile> _attachments = [];
  late List<_CommunityComment> _comments = List.of(widget.comments);
  String? _commentError;
  bool _loadingComments = false;
  bool _posting = false;
  late String _selectedSection = widget.initialSection;

  @override
  void initState() {
    super.initState();
    if (widget.loadComments != null) unawaited(_loadComments());
  }

  Future<void> _loadComments() async {
    setState(() {
      _loadingComments = true;
      _comments = const [];
    });
    try {
      final comments = await widget.loadComments!();
      if (!mounted) return;
      setState(() {
        _comments = comments;
        _loadingComments = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingComments = false;
        _commentError = error is ApiException
            ? error.message
            : 'Nie udało się wczytać dyskusji.';
      });
    }
  }

  void _openRemoteFile(_CommunityRemoteFile file) =>
      widget.onOpenLink(file.url, file.name);

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final project = widget.project;
    final listing = widget.listing;
    final sections = project?.publication?['sections'];
    final enabled = sections is Map ? sections : const {};
    final tabs = <(String, String, IconData)>[
      ('presentation', 'Prezentacja', Icons.auto_awesome_outlined),
      ('discussion', 'Dyskusja', Icons.forum_outlined),
      for (final tab in const <(String, String, IconData)>[
        ('repository', 'Kod / repo', Icons.code),
        ('roadmap', 'Road Map', Icons.route_outlined),
        ('history', 'Historia tworzenia', Icons.history_edu_outlined),
        ('team', 'Zespół', Icons.groups_outlined),
        ('stats', 'Statystyki', Icons.insights_outlined),
        ('changelog', 'Zmiany', Icons.update),
        ('techStack', 'Technologie', Icons.layers_outlined),
        ('documents', 'Dokumenty', Icons.description_outlined),
        ('demo', 'Demo', Icons.download_outlined),
        ('contact', 'Kontakt', Icons.contact_mail_outlined),
      ])
        if (enabled[tab.$1] == true) tab,
    ];
    return Scaffold(
      key: const ValueKey('community-details-dialog'),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 8, 8),
              child: Row(
                children: [
                  Icon(
                    project == null
                        ? Icons.campaign_outlined
                        : Icons.rocket_launch_outlined,
                    color: const Color(0xffa99aff),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      project == null ? 'Ogłoszenie' : 'Projekt społeczności',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Zamknij szczegóły',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  for (final tab in tabs)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        key: ValueKey('community-detail-tab-${tab.$1}'),
                        selected: _selectedSection == tab.$1,
                        onSelected: (_) =>
                            setState(() => _selectedSection = tab.$1),
                        avatar: Icon(tab.$3, size: 17),
                        label: Text(tab.$2),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (_selectedSection == 'presentation' && project != null)
                    _projectPresentation(project),
                  if (_selectedSection == 'presentation' && listing != null)
                    _listingPresentation(listing),
                  if (_selectedSection != 'presentation' &&
                      _selectedSection != 'discussion' &&
                      project?.publication != null)
                    CommunityPublicationDetails(
                      publication: project!.publication!,
                      section: _selectedSection,
                      mediaUrl: widget.mediaUrl ?? (id) => 'about:blank#$id',
                      onOpenLink: (url) => widget.onOpenLink(
                        url,
                        _selectedSection == 'demo' ? 'demo' : 'link',
                      ),
                    ),
                  if (_selectedSection == 'discussion') ...[
                    const SizedBox(height: 24),
                    Row(
                      children: [
                        const Icon(
                          Icons.forum_outlined,
                          color: Color(0xffa99aff),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            'Dyskusja',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        _MiniBadge(
                          label: '${_comments.length} komentarzy',
                          color: const Color(0xff9d8aff),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_loadingComments)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_comments.isEmpty)
                      const _EmptyCommunity(
                        icon: Icons.chat_bubble_outline,
                        title: 'Rozpocznij rozmowę',
                        subtitle:
                            'Dodaj pierwszy komentarz i dołącz do dyskusji.',
                      )
                    else
                      for (final comment in _comments)
                        _ForumCommentCard(
                          comment: comment,
                          onOpenFile: _openRemoteFile,
                          onAuthor: () => widget.onCommentAuthor(comment),
                        ),
                    const SizedBox(height: 14),
                    _commentComposer(),
                    if (widget.postComment == null) ...[
                      const SizedBox(height: 16),
                      Text(
                        'Podgląd Community: komentarze i załączniki są na razie '
                        'przechowywane lokalnie.',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: const Color(0xff9eacc2)),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _projectPresentation(_CommunityProject project) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              project.color.withValues(alpha: .44),
              const Color(0xff172338),
            ],
          ),
          border: Border.all(color: project.color.withValues(alpha: .7)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final image = Container(
              width: constraints.maxWidth < 560 ? 72 : 112,
              height: constraints.maxWidth < 560 ? 72 : 112,
              decoration: BoxDecoration(
                color: project.color.withValues(alpha: .26),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Colors.white.withValues(alpha: .22)),
              ),
              child: Icon(
                project.tags.contains('Gra')
                    ? Icons.sports_esports_rounded
                    : Icons.auto_awesome_rounded,
                size: constraints.maxWidth < 560 ? 36 : 52,
                color: Colors.white,
              ),
            );
            final title = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    for (final tag in project.tags)
                      _MiniBadge(label: tag, color: project.color),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  project.name,
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 9),
                _formattedCommunityText(
                  project.description,
                  const [],
                  const TextStyle(color: Color(0xffd5deed), height: 1.55),
                ),
              ],
            );
            if (constraints.maxWidth < 560) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [image, const SizedBox(height: 14), title],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                image,
                const SizedBox(width: 18),
                Expanded(child: title),
              ],
            );
          },
        ),
      ),
      const SizedBox(height: 14),
      _authorAndStats(
        author: project.author,
        initials: project.initials,
        color: project.color,
        meta: '${project.rating} ★ · ${project.downloads} pobrań',
      ),
      if (project.publication != null)
        CommunityPublicationDetails(
          publication: project.publication!,
          section: 'presentation',
          mediaUrl: widget.mediaUrl ?? (id) => 'about:blank#$id',
          onOpenLink: (url) => widget.onOpenLink(url, 'link'),
        ),
      if (project.publication == null)
        Wrap(
          spacing: 8,
          children: [
            if (project.demoUrl != null)
              FilledButton.tonalIcon(
                onPressed: () => widget.onOpenLink(project.demoUrl, 'demo'),
                icon: const Icon(Icons.download_outlined),
                label: const Text('Pobierz demo'),
              ),
            if (project.repositoryUrl != null)
              OutlinedButton.icon(
                onPressed: () =>
                    widget.onOpenLink(project.repositoryUrl, 'repozytorium'),
                icon: const Icon(Icons.code),
                label: const Text('Repozytorium'),
              ),
          ],
        ),
    ],
  );

  Widget _listingPresentation(_CommunityListing listing) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: const LinearGradient(
            colors: [Color(0xff28334f), Color(0xff172338)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          border: Border.all(color: const Color(0xff46536a)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _MiniBadge(label: listing.category, color: const Color(0xffa99aff)),
            const SizedBox(height: 6),
            _MiniBadge(
              label: listing.specialty,
              color: const Color(0xff74b9ff),
            ),
            const SizedBox(height: 12),
            Text(
              listing.title,
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            _formattedCommunityText(
              listing.description,
              listing.descriptionStyles,
              const TextStyle(color: Color(0xffd5deed), height: 1.6),
            ),
            if (listing.details.isNotEmpty) ...[
              const SizedBox(height: 18),
              for (final entry in listing.details.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _listingDetailLabels[entry.key] ?? entry.key,
                        style: const TextStyle(
                          color: Color(0xffaebbd0),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        entry.value,
                        style: const TextStyle(
                          color: Color(0xffd5deed),
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xff69dcae).withValues(alpha: .12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                listing.price,
                style: const TextStyle(
                  color: Color(0xff69dcae),
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (listing.skills.isNotEmpty) ...[
              const SizedBox(height: 13),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final skill in listing.skills)
                    _MiniBadge(label: skill, color: const Color(0xff74b9ff)),
                ],
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 14),
      _authorAndStats(
        author: listing.author,
        initials: listing.initials,
        color: listing.color,
        meta: 'Ogłoszenie społeczności CCC',
      ),
      if (listing.media.isNotEmpty) _communityMediaGallery(listing.media),
      if (listing.remoteFiles.isNotEmpty)
        _RemoteMediaGallery(
          files: listing.remoteFiles,
          onOpen: _openRemoteFile,
        ),
      if (listing.attachments.isNotEmpty) ...[
        const SizedBox(height: 14),
        _attachmentSection(listing.attachments, title: 'Załączniki ogłoszenia'),
      ],
      const SizedBox(height: 14),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          onPressed: widget.onContact,
          icon: const Icon(Icons.mail_outline),
          label: const Text('Napisz do autora'),
        ),
      ),
    ],
  );

  Widget _authorAndStats({
    required String author,
    required String initials,
    required Color color,
    required String meta,
  }) => Card(
    color: const Color(0xff172338),
    child: ListTile(
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: .2),
        child: Text(
          initials,
          style: TextStyle(color: color, fontWeight: FontWeight.w800),
        ),
      ),
      title: Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: widget.onAuthor,
          child: Text(
            author,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      ),
      subtitle: Text(meta),
      trailing: TextButton.icon(
        onPressed: widget.onAuthor,
        icon: const Icon(Icons.account_circle_outlined, size: 18),
        label: const Text('Profil'),
      ),
    ),
  );

  Widget _attachmentSection(List<String> names, {required String title}) =>
      _ForumPanel(
        title: title,
        icon: Icons.attach_file_rounded,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final name in names)
              Chip(
                avatar: const Icon(Icons.insert_drive_file_outlined, size: 16),
                label: Text(name),
              ),
          ],
        ),
      );

  Widget _commentComposer() => _ForumPanel(
    title: 'Dodaj odpowiedź',
    icon: Icons.edit_note_rounded,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('community-forum-comment'),
          controller: _commentController,
          maxLength: 1200,
          maxLines: 3,
          decoration: InputDecoration(
            hintText: 'Podziel się opinią, pytaniem lub pomysłem...',
            errorText: _commentError,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 6),
        DemoAttachments(
          files: _attachments,
          enabled: !_posting,
          onChanged: (files) => setState(() {
            _attachments
              ..clear()
              ..addAll(files);
          }),
          caption: widget.postComment == null
              ? 'Załączniki do komentarza · pliki lokalne w tym podglądzie'
              : 'Obrazy, GIF, wideo i dokumenty · zapisywane na serwerze i '
                    'skanowane antywirusem',
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            key: const ValueKey('community-forum-submit'),
            onPressed: _posting ? null : _submitComment,
            icon: _posting
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send_rounded, size: 18),
            label: const Text('Opublikuj komentarz'),
          ),
        ),
      ],
    ),
  );

  Future<void> _submitComment() async {
    final body = _commentController.text.trim();
    if (body.isEmpty) {
      setState(() => _commentError = 'Wpisz treść komentarza.');
      return;
    }
    final post = widget.postComment;
    if (post != null) {
      setState(() {
        _posting = true;
        _commentError = null;
      });
      try {
        final comment = await post(body, List.of(_attachments));
        if (!mounted) return;
        setState(() {
          _comments = [..._comments, comment];
          _commentController.clear();
          _attachments.clear();
          _posting = false;
        });
      } on Object catch (error) {
        if (!mounted) return;
        setState(() {
          _posting = false;
          _commentError = error is ApiException
              ? error.message
              : 'Nie udało się dodać komentarza.';
        });
      }
      return;
    }
    final parts = widget.currentUser
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .toList();
    final comment = _CommunityComment(
      author: widget.currentUser,
      initials: parts.map((part) => part[0]).join().toUpperCase(),
      body: body,
      color: const Color(0xff6f82ee),
      attachments: _attachments.map((file) => file.name).toList(),
    );
    setState(() {
      _comments = [..._comments, comment];
      _commentController.clear();
      _attachments.clear();
      _commentError = null;
    });
    widget.onCommentsChanged(_comments);
  }
}

class _ForumCommentCard extends StatelessWidget {
  const _ForumCommentCard({
    required this.comment,
    this.onOpenFile,
    required this.onAuthor,
  });

  final _CommunityComment comment;
  final ValueChanged<_CommunityRemoteFile>? onOpenFile;
  final VoidCallback onAuthor;

  @override
  Widget build(BuildContext context) => Card(
    color: const Color(0xff172338),
    margin: const EdgeInsets.only(bottom: 9),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 17,
                backgroundColor: comment.color.withValues(alpha: .2),
                child: Text(
                  comment.initials,
                  style: TextStyle(
                    color: comment.color,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: onAuthor,
                    child: Text(
                      comment.author,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
              Text(
                comment.timeLabel,
                style: const TextStyle(color: Color(0xff9eacc2), fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(comment.body, style: const TextStyle(height: 1.5)),
          if (comment.attachments.isNotEmpty) ...[
            const SizedBox(height: 9),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final name in comment.attachments)
                  _MiniBadge(
                    label: 'Załącznik · $name',
                    color: const Color(0xff74b9ff),
                  ),
              ],
            ),
          ],
          if (comment.remoteFiles.isNotEmpty)
            _RemoteMediaGallery(
              files: comment.remoteFiles,
              onOpen: onOpenFile ?? (_) {},
            ),
        ],
      ),
    ),
  );
}

class _ForumPanel extends StatelessWidget {
  const _ForumPanel({
    required this.title,
    required this.icon,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xff121c2d),
      border: Border.all(color: const Color(0xff35445c)),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: const Color(0xffa99aff), size: 20),
            const SizedBox(width: 8),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .13),
      border: Border.all(color: color.withValues(alpha: .35)),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w800),
    ),
  );
}

class _Avatar extends StatelessWidget {
  const _Avatar(this.initials, this.color, {this.admin = false});

  final String initials;
  final Color color;
  final bool admin;

  @override
  Widget build(BuildContext context) {
    final avatarColor = admin ? const Color(0xffff5d6b) : color;
    return CircleAvatar(
      backgroundColor: avatarColor.withValues(alpha: .22),
      child: Text(
        initials,
        style: TextStyle(color: avatarColor, fontWeight: FontWeight.w800),
      ),
    );
  }
}

class _AdminName extends StatefulWidget {
  const _AdminName(this.name);

  final String name;

  @override
  State<_AdminName> createState() => _AdminNameState();
}

class _AdminNameState extends State<_AdminName>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1250),
  )..repeat(reverse: true);
  late final Animation<double> _glow = Tween<double>(
    begin: 2,
    end: 9,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _glow,
    builder: (context, child) => Text(
      widget.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: const Color(0xffff5d6b),
        fontWeight: FontWeight.w800,
        shadows: [
          Shadow(
            color: const Color(0xfff5223b).withValues(alpha: .75),
            blurRadius: _glow.value,
          ),
        ],
      ),
    ),
  );
}

class _EmptyCommunity extends StatelessWidget {
  const _EmptyCommunity({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 18),
    child: Column(
      children: [
        Icon(icon, size: 34, color: const Color(0xff9eacc2)),
        const SizedBox(height: 10),
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 5),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xffaebbd0)),
        ),
      ],
    ),
  );
}

class _LocalPreviewNotice extends StatelessWidget {
  const _LocalPreviewNotice();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xff29243b),
      border: Border.all(color: const Color(0xff504276)),
      borderRadius: BorderRadius.circular(12),
    ),
    child: const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, size: 18, color: Color(0xffc3b4ff)),
        SizedBox(width: 9),
        Expanded(
          child: Text(
            'Podgląd Community: nowe wpisy, oceny, komentarze i wiadomości są przechowywane lokalnie w bieżącym widoku.',
            style: TextStyle(
              color: Color(0xffd0c8e8),
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ),
      ],
    ),
  );
}
