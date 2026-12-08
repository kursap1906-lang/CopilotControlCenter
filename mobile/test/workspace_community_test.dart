import 'package:copilot_control_center/src/core/api.dart';

import 'dart:convert';
import 'dart:async';

import 'package:copilot_control_center/src/features/workspace/community_canvas_editor.dart';
import 'package:copilot_control_center/src/features/workspace/community_clipboard.dart';
import 'package:copilot_control_center/src/features/workspace/community_video_player.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_community_page.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_shell.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_analysis.dart';
import 'package:copilot_control_center/src/features/workspace/community_publish_project_page.dart';
import 'package:copilot_control_center/src/features/workspace/pdf_editor_module.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

WorkspaceProject _project({
  String id = 'workspace-project-1',
  String name = 'CCC Projekt testowy',
  String description = 'Opis zapisany w CCC.',
  String? repository = 'owner/ccc-project',
}) => (
  id: id,
  name: name,
  projectType: 'APPLICATION_CREATION',
  description: description,
  repository: repository,
  mainGithubAccountId: null,
  brief: '',
  repositoryContext: '',
  isWorking: false,
  files: const <WorkspaceFile>[],
  documents: const <WorkspaceDocument>[],
  tasks: const <WorkspaceTask>[],
);

Map<String, dynamic> _publication(
  String id,
  String title, {
  String scanStatus = 'CLEAN',
}) => {
  'id': id,
  'projectId': 'workspace-project-1',
  'projectName': 'CCC Projekt testowy',
  'title': title,
  'summary': '',
  'kind': 'ANNOUNCEMENT',
  'listingType': 'ADVERTISEMENT',
  'document': {
    'version': 1,
    'canvasWidth': 1000,
    'canvasHeight': 400,
    'blocks': <Object>[],
  },
  'sections': <String, Object>{},
  'snapshot': <String, Object>{},
  'documents': <Object>[],
  'demo': null,
  'tags': <String>[],
  'scanStatus': scanStatus,
  'scanResults': <Object>[],
  'owner': {'id': 'user-1', 'displayName': 'Alicja', 'isAdmin': false},
};

class _CommunityApi extends ApiClient {
  final paths = <String>[];
  final calls = <(String, String, Object?)>[];
  bool malicious = false;
  Completer<void>? publishWait;
  Map<String, dynamic>? published;
  int? myRating;
  bool following = false;
  final publishedProjectIds = <String>{};
  bool failPublishedIds = false;
  final listings = <Map<String, dynamic>>[
    {
      'id': 'listing-server',
      'title': 'Szukam animatora',
      'category': 'Szukam pracownika',
      'description': 'Animacje postaci 2D',
      'spans': [
        {'text': 'Animacje', 'bold': true},
        {'text': ' postaci 2D'},
      ],
      'price': '3000 zł',
      'workMode': 'Hybrydowo',
      'skills': ['Spine'],
      'attachments': <Object>[],
      'commentCount': 2,
      'owner': {'id': 'user-1', 'displayName': 'Alicja', 'isAdmin': false},
    },
  ];
  final comments = <Map<String, dynamic>>[
    {
      'id': 'c-1',
      'body': 'Komentarz z serwera',
      'attachments': [
        {
          'mediaId': 'media-1',
          'filename': 'plan.pdf',
          'mimeType': 'application/pdf',
          'sizeBytes': 10,
        },
      ],
      'author': {'id': 'user-1', 'displayName': 'Alicja', 'isAdmin': false},
      'createdAt': '2026-01-01T10:00:00.000Z',
    },
  ];

  Map<String, dynamic> get _stats => {
    'ratingAverage': myRating == null ? 4.0 : (4 + myRating!) / 2,
    'ratingCount': myRating == null ? 1 : 2,
    'downloadCount': 7,
    'commentCount': comments.length,
    'myRating': myRating,
    'saved': false,
  };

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
    paths.add(path);
    calls.add((method, path, data));
    if (path == '/community/projects/published-ids') {
      if (failPublishedIds) {
        throw const ApiException('NETWORK_ERROR', 'Brak połączenia.');
      }
      return {'projectIds': publishedProjectIds.toList()};
    }
    if (path == '/community/project-stats') {
      return {
        'stats': {'pub-old': _stats},
      };
    }
    if (path == '/community/projects/pub-old/rating') {
      myRating = (data! as Map)['value'] as int;
      return {'stats': _stats};
    }
    if (path == '/community/projects/pub-old/save') {
      return {'saved': method == 'PUT'};
    }
    if (path == '/community/projects/pub-old/download') {
      return {'stats': _stats};
    }
    if (path == '/community/listings' && method == 'GET') {
      return {'listings': listings};
    }
    if (path == '/community/listings' && method == 'POST') {
      final input = Map<String, dynamic>.from(data! as Map);
      final listing = {
        ...input,
        'id': 'listing-new',
        'attachments': <Object>[],
        'commentCount': 0,
        'owner': {'id': 'me', 'displayName': 'Ja', 'isAdmin': false},
      };
      listings.insert(0, listing);
      return {'listing': listing};
    }
    if (path.endsWith('/comments') && method == 'GET') {
      return {'comments': comments};
    }
    if (path.endsWith('/comments') && method == 'POST') {
      final comment = {
        'id': 'c-${comments.length + 1}',
        'body': (data! as Map)['body'],
        'attachments': <Object>[],
        'author': {'id': 'me', 'displayName': 'Ja', 'isAdmin': false},
        'createdAt': DateTime.now().toUtc().toIso8601String(),
      };
      comments.add(comment);
      return {'comment': comment};
    }
    if (path == '/community/members/user-1') {
      return {
        'profile': {
          'id': 'user-1',
          'displayName': 'Alicja',
          'identityLogin': 'alicja',
          'avatarUrl': null,
          'isAdmin': false,
          'bio': 'Bio z serwera',
          'joinedAt': '2025-03-04T10:00:00.000Z',
          'isCurrentUser': false,
          'isFollowing': following,
          'publications': [
            {'id': 'pub-old', 'title': 'Opublikowany wcześniej'},
          ],
          'listings': [
            {
              'id': 'listing-server',
              'title': 'Szukam animatora',
              'category': 'Szukam pracownika',
            },
          ],
          'savedProjects': <Object>[],
          'stats': {
            'followers': 3,
            'following': 1,
            'ratingAverage': 4.5,
            'ratingCount': 2,
            'downloads': 7,
            'commentCount': 1,
          },
          'cccBadges': ['Członek CCC', 'GitHub połączony'],
          'communityBadges': ['Pierwszy projekt', 'Wysoko oceniany'],
        },
      };
    }
    if (path == '/community/members/user-1/follow') {
      following = method == 'PUT';
      return {'following': following, 'followers': following ? 4 : 3};
    }
    if (path == '/community/projects' && method == 'GET') {
      return {
        'publications': [
          {
            ..._publication('pub-old', 'Opublikowany wcześniej'),
            'sections': {'roadmap': true, 'team': true, 'history': false},
            'snapshot': {
              'roadmap': [
                {'title': 'Wydanie demonstracyjne', 'status': 'APPROVED'},
              ],
              'team': <Object>[],
              'history': [
                {'bot': 'Dane ukryte', 'task': 'Nie pokazuj'},
              ],
            },
          },
          if (published != null) _publication('pub-new', 'Nowa publikacja'),
        ],
      };
    }
    if (path.startsWith('/community/projects/preview/')) {
      return {
        'project': {'id': 'workspace-project-1', 'name': 'CCC Projekt testowy'},
        'sections': <String, Object>{},
        'scannerConfigured': true,
        'publication': null,
      };
    }
    if (path == '/community/projects' && method == 'POST') {
      if (publishWait != null) await publishWait!.future;
      if (malicious) {
        throw const ApiException(
          'COMMUNITY_LINK_MALICIOUS',
          'Publikacja zablokowana — wykryto zagrożenie: https://evil.example/payload (Opis)',
          422,
        );
      }
      published = Map<String, dynamic>.from(data! as Map);
      publishedProjectIds.add(published!['projectId'] as String);
      return {
        'publication': _publication('pub-new', 'Nowa publikacja'),
        'scan': {'status': 'CLEAN', 'results': <Object>[]},
      };
    }
    throw StateError('Unexpected request: $method $path');
  }
}

class _FakeClipboardImages implements CommunityClipboardImages {
  ValueChanged<Future<CommunityPastedImage>>? listener;
  CommunityPastedImage? stored;
  bool removed = false;

  @override
  VoidCallback listen(ValueChanged<Future<CommunityPastedImage>> onPaste) {
    listener = onPaste;
    return () => removed = true;
  }

  @override
  Future<CommunityPastedImage?> read() async => stored;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadCommunityPublicationRules();
  });
  testWidgets('workspace message bubble shows unread count on every page', (
    tester,
  ) async {
    final unreadCount = ValueNotifier<int>(3);
    addTearDown(unreadCount.dispose);
    var openedMessages = false;
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceShell(
          page: 0,
          title: 'Pulpit',
          body: const Text('Workspace'),
          banner: '',
          status: 'TEST',
          onNavigate: (_) {},
          onLogout: () {},
          onNotifications: () {},
          communityUnreadCount: unreadCount,
          onCommunityMessages: () => openedMessages = true,
        ),
      ),
    );

    expect(find.text('3'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('workspace-community-message-bubble')),
    );
    await tester.pump();
    expect(openedMessages, isTrue);
    unreadCount.value = 0;
    await tester.pump();
    expect(find.text('3'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(1280, 900), const Size(390, 844)]) {
    testWidgets('wizard navigation stays clear of both chat bubbles at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final unread = ValueNotifier<int>(2);
      addTearDown(unread.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: WorkspaceShell(
            page: 7,
            title: 'Community',
            banner: '',
            status: 'TEST',
            onNavigate: (_) {},
            onLogout: () {},
            onNotifications: () {},
            communityUnreadCount: unread,
            onCommunityMessages: () {},
            assistant: WorkspacePlanningAssistant(
              api: _CommunityApi(),
              teams: const [],
              onChanged: () {},
            ),
            body: CommunityPublishProjectPage(
              projects: [_project()],
              onCancel: () {},
              onPublished: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final next = find.byKey(const ValueKey('community-publish-next'));
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      final nextRect = tester.getRect(next);
      final messages = tester.getRect(
        find.byKey(const ValueKey('workspace-community-message-bubble')),
      );
      final ai = tester.getRect(
        find.byKey(const ValueKey('workspace-ai-chat-bubble')),
      );
      expect(nextRect.overlaps(messages), isFalse);
      expect(nextRect.overlaps(ai), isFalse);
      expect(messages.overlaps(ai), isFalse);
      expect(
        messages.center.dy,
        inInclusiveRange(size.height * .25, size.height * .75),
      );
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(
        find.text('Wybierz projekt, który chcesz opublikować.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  Future<void> openCommunity(
    WidgetTester tester, {
    List<WorkspaceProject>? projects,
    Map<String, dynamic>? currentUser,
    WorkspaceCommunityMessagesController? messagesController,
    VoidCallback? onOpenProjects,
    VoidCallback? onOpenOwnProfile,
    ApiClient? api,
  }) async {
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: WorkspaceCommunityPage(
              projects: projects,
              currentUser: currentUser,
              messagesController: messagesController,
              onOpenProjects: onOpenProjects,
              onOpenOwnProfile: onOpenOwnProfile,
              api: api,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('project search and category filters narrow the feed', (
    tester,
  ) async {
    await openCommunity(tester);
    expect(find.text('Starfall: Echoes of Andromeda'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('community-search')),
      'Neon',
    );
    await tester.pumpAndSettle();
    expect(find.text('Neon Drift'), findsOneWidget);
    expect(find.text('Starfall: Echoes of Andromeda'), findsNothing);

    await tester.tap(find.byTooltip('Wyczyść'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Narzędzie'));
    await tester.pumpAndSettle();
    expect(find.text('Pixel Forge'), findsOneWidget);
    expect(find.text('Starfall: Echoes of Andromeda'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'new publication hides published project tiles and handles all-published state',
    (tester) async {
      final api = _CommunityApi()
        ..publishedProjectIds.add('workspace-project-1');
      await openCommunity(
        tester,
        api: api,
        projects: [
          _project(),
          _project(id: 'unpublished', name: 'Jeszcze nieopublikowany'),
        ],
      );
      await tester.tap(find.text('Opublikuj projekt'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('community-project-choice-workspace-project-1'),
        ),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('community-project-choice-unpublished')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('community-publish-back-to-community')),
      );
      await tester.pumpAndSettle();
      api.publishedProjectIds.add('unpublished');
      await tester.tap(find.text('Opublikuj projekt'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('community-project-choice-unpublished')),
        findsNothing,
      );
      expect(
        find.text('Wszystkie Twoje projekty są już opublikowane w Community.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('published list failure blocks selection and can be retried', (
    tester,
  ) async {
    final api = _CommunityApi()..failPublishedIds = true;
    await openCommunity(tester, api: api, projects: [_project()]);
    await tester.tap(find.text('Opublikuj projekt'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Nie udało się sprawdzić publikacji'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('community-publish-next')),
          )
          .onPressed,
      isNull,
    );
    api.failPublishedIds = false;
    await tester.tap(find.text('Spróbuj ponownie'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(
        const ValueKey('community-project-choice-workspace-project-1'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'canvas handles are hittable, resize, swap tiles and show a clean preview',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final first = CommunityCanvasBlock(
        id: 'first',
        type: CommunityBlockType.text,
        x: 40,
        y: 40,
        width: 400,
        height: 220,
        spans: [
          {'text': 'Pierwszy tekst'},
        ],
      );
      final second = CommunityCanvasBlock(
        id: 'second',
        type: CommunityBlockType.text,
        x: 40,
        y: 360,
        width: 400,
        height: 220,
        spans: [
          {'text': 'Drugi tekst'},
        ],
      );
      final document = CommunityCanvasDocument(blocks: [first, second]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 1000,
                child: CommunityCanvasEditor(
                  document: document,
                  mediaUrl: (id) => id,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final resize = find.byKey(const ValueKey('community-block-resize-first'));
      final blockRect = tester.getRect(
        find.byKey(const ValueKey('community-block-first')),
      );
      final handleRect = tester.getRect(resize);
      expect(handleRect.size, const Size(44, 44));
      expect(blockRect.contains(handleRect.center), isTrue);
      await tester.drag(resize, const Offset(80, 60));
      await tester.pumpAndSettle();
      expect(first.width, 480);
      expect(first.height, 280);
      await tester.drag(
        find.byKey(const ValueKey('community-block-move-first')),
        const Offset(0, 320),
      );
      await tester.pumpAndSettle();
      expect(Offset(first.x, first.y), const Offset(40, 360));
      expect(Offset(second.x, second.y), const Offset(40, 40));

      await tester.tap(find.byKey(const ValueKey('community-preview-button')));
      await tester.pumpAndSettle();
      final preview = find.byKey(
        const ValueKey('community-presentation-preview'),
      );
      expect(preview, findsOneWidget);
      expect(
        find.descendant(
          of: preview,
          matching: find.byKey(const ValueKey('community-canvas-view')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: preview, matching: find.text('Pierwszy tekst')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: preview, matching: find.byType(TextField)),
        findsNothing,
      );
      expect(
        find.descendant(
          of: preview,
          matching: find.byKey(const ValueKey('community-block-resize-first')),
        ),
        findsNothing,
      );
      await tester.tap(find.byTooltip('Zamknij podgląd'));
      await tester.pumpAndSettle();
      expect(first.controller!.text, 'Pierwszy tekst');
      expect(first.y, 360);
      await tester.pumpWidget(const SizedBox.shrink());
      document.dispose();
    },
  );

  Finder canvasText() => find.byWidgetPredicate(
    (widget) =>
        widget is TextField &&
        widget.key is ValueKey<String> &&
        (widget.key! as ValueKey<String>).value.startsWith('community-text-'),
  );

  Future<void> next(WidgetTester tester) async {
    await tester.ensureVisible(
      find.byKey(const ValueKey('community-publish-next')),
    );
    await tester.tap(find.byKey(const ValueKey('community-publish-next')));
    await tester.pumpAndSettle();
  }

  Future<void> writeDescription(WidgetTester tester, String text) async {
    await tester.ensureVisible(canvasText().first);
    await tester.pumpAndSettle();
    await tester.tap(canvasText().first);
    await tester.enterText(canvasText().first, text);
    await tester.pumpAndSettle();
  }

  Future<void> insertTextBlock(WidgetTester tester) async {
    await tester.ensureVisible(
      find.byKey(const ValueKey('community-insert-menu')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('community-insert-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pole tekstowe').last);
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.pumpAndSettle();
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openPublicationDetails(
    WidgetTester tester, {
    ApiClient? api,
  }) async {
    await openCommunity(tester, projects: [_project()], api: api);
    await tester.tap(find.text('Opublikuj projekt'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(
        const ValueKey('community-project-choice-workspace-project-1'),
      ),
    );
    await tester.pumpAndSettle();
    await next(tester);
    await writeDescription(tester, 'Opis projektu do testów walidacji.');
    await next(tester);
  }

  test('publication rules use the shared complete matrix', () async {
    final rules = await loadCommunityPublicationRules();
    final json = jsonDecode(
      await rootBundle.loadString('assets/community_publication_rules.json'),
    ) as Map<String, dynamic>;
    expect(
      rules.listingTypes.keys.toSet(),
      communityPublicationKinds.keys.toSet(),
    );
    for (final kind in communityPublicationKinds.keys) {
      expect(rules.listingTypes[kind], (json['kinds'] as Map)[kind]);
      for (final type in rules.listingTypes[kind]!) {
        final policy = rules.policy(kind, type);
        final typeJson = (json['types'] as Map)[type] as Map;
        expect(policy.sections, {
          ...(typeJson['sections'] as List).cast<String>(),
          if (kind == 'OPEN_SOURCE') 'repository',
        });
        expect(policy.required, {
          ...(typeJson['required'] as List).cast<String>(),
          if (kind == 'OPEN_SOURCE') 'repository',
        });
      }
    }
    expect(
      rules.policy('ANNOUNCEMENT', 'ADVERTISEMENT').sections,
      isNot(contains('history')),
    );
    expect(
      rules.policy('ANNOUNCEMENT', 'BETA_TESTERS').required,
      containsAll(['demo', 'contact']),
    );
    expect(
      rules.policy('ANNOUNCEMENT', 'PUBLISHER_SEARCH').required,
      containsAll(['documents', 'contact']),
    );
    expect(() => CommunityPublicationRules({}), throwsFormatException);
    final malformed = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
    (malformed['types']['ADVERTISEMENT'] as Map)['required'] = ['repository'];
    expect(() => CommunityPublicationRules(malformed), throwsFormatException);
  });

  testWidgets(
    'publication kind filters tiles and requires open-source repository',
    (tester) async {
      await openPublicationDetails(tester);
      expect(
        find.byKey(const ValueKey('community-listing-INVESTOR_SEARCH')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('community-section-history')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('community-section-repository')),
        findsNothing,
      );
      await tapVisible(
        tester,
        find.byKey(const ValueKey('community-publish-kind')),
      );
      await tester.tap(find.text('Open source').last);
      await tester.pumpAndSettle();
      for (final type in [
        'ADVERTISEMENT',
        'INVESTOR_SEARCH',
        'PUBLISHER_SEARCH',
      ]) {
        expect(find.byKey(ValueKey('community-listing-$type')), findsNothing);
      }
      expect(
        find.byKey(const ValueKey('community-section-history')),
        findsOneWidget,
      );
      final repository = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('community-section-repository')),
      );
      expect(repository.value, isTrue);
      expect(repository.onChanged, isNull);
      expect(find.text('Repozytorium (wymagane)'), findsOneWidget);
      await tapVisible(
        tester,
        find.byKey(const ValueKey('community-listing-TEAM_SEARCH')),
      );
      expect(
        find.byKey(const ValueKey('community-section-history')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('community-section-stats')),
        findsNothing,
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey('community-section-contact')),
            )
            .onChanged,
        isNull,
      );
      await next(tester);
      expect(
        find.text(
          'Wybrany typ ogłoszenia wymaga e-maila lub strony kontaktowej.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'switching listing type clears disallowed data from the published payload',
    (tester) async {
      final api = _CommunityApi();
      await openPublicationDetails(tester, api: api);
      await tapVisible(
        tester,
        find.byKey(const ValueKey('community-listing-INVESTOR_SEARCH')),
      );
      expect(
        find.byKey(const ValueKey('community-documents-card')),
        findsOneWidget,
      );
      final documents = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('community-section-documents')),
      );
      expect(documents.value, isTrue);
      expect(documents.onChanged, isNull);
      await tapVisible(
        tester,
        find.byKey(const ValueKey('community-section-team')),
      );
      await tapVisible(
        tester,
        find.byKey(const ValueKey('community-contact-email')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('community-contact-email')),
        'private@example.com',
      );
      await tapVisible(
        tester,
        find.byKey(const ValueKey('community-listing-BETA_TESTERS')),
      );
      expect(
        find.byKey(const ValueKey('community-section-documents')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('community-section-team')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('community-documents-card')),
        findsNothing,
      );
      final demo = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('community-section-demo')),
      );
      expect(demo.value, isTrue);
      expect(demo.onChanged, isNull);
      await next(tester);
      expect(
        find.text(
          'Wybrany typ ogłoszenia wymaga poprawnego linku HTTPS do dema.',
        ),
        findsOneWidget,
      );
      await tapVisible(
        tester,
        find.byKey(const ValueKey('community-demo-url')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('community-demo-url')),
        'https://example.com/demo.zip',
      );
      await next(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('community-publish-submit')),
      );
      await tester.pumpAndSettle();
      api.publishWait = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('community-publish-submit')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.byKey(const ValueKey('community-publication-progress')),
        findsOneWidget,
      );
      expect(find.byType(LinearProgressIndicator), findsWidgets);
      api.publishWait!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.byKey(const ValueKey('community-publication-progress')),
        findsNothing,
      );
      await tester.tap(find.text('Przejdź do Community'));
      await tester.pumpAndSettle();
      final payload = api.published!;
      expect(payload['listingType'], 'BETA_TESTERS');
      expect((payload['sections'] as Map)['team'], isFalse);
      expect((payload['sections'] as Map)['documents'], isFalse);
      expect((payload['sections'] as Map)['demo'], isTrue);
      expect(payload['documents'], isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('publish wizard walks through four validated steps', (
    tester,
  ) async {
    await openCommunity(tester, projects: [_project()]);
    await tester.tap(find.text('Opublikuj projekt'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('community-publish-page')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('community-publication-progress')),
      findsNothing,
    );
    expect(find.byType(Dialog), findsNothing);

    await next(tester);
    expect(
      find.text('Wybierz projekt, który chcesz opublikować.'),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(
        const ValueKey('community-project-choice-workspace-project-1'),
      ),
    );
    await tester.pumpAndSettle();
    await next(tester);
    expect(find.byType(PdfEditorModule), findsOneWidget);
    expect(find.byType(CommunityCanvasEditor), findsOneWidget);

    final title = tester.widget<TextField>(
      find.byKey(const ValueKey('community-publish-title')),
    );
    expect(title.controller!.text, 'CCC Projekt testowy');
    await next(tester);
    expect(find.text('Dodaj opis projektu — tekst lub media.'), findsOneWidget);

    await writeDescription(tester, 'Bold introduction.');
    final controller =
        tester.widget<TextField>(canvasText().first).controller!
            as CommunityRichTextController;
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
    await tester.pump();
    await tester.ensureVisible(
      find.byKey(const ValueKey('community-format-bold')),
    );
    await tester.pump();
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('community-format-bold')));
    await tester.pump();
    final spans = controller.toSpans();
    expect(spans.first['text'], 'Bold');
    expect(spans.first['bold'], isTrue);
    await next(tester);

    await tapVisible(
      tester,
      find.byKey(const ValueKey('community-listing-INVESTOR_SEARCH')),
    );
    await next(tester);
    expect(
      find.text(
        'Szukając inwestora dodaj co najmniej jeden dokument (np. biznesplan).',
      ),
      findsOneWidget,
    );
    await tapVisible(
      tester,
      find.byKey(const ValueKey('community-listing-ADVERTISEMENT')),
    );
    await tapVisible(
      tester,
      find.byKey(const ValueKey('community-section-demo')),
    );
    await next(tester);
    expect(
      find.text('Podaj poprawny link HTTPS do dema albo wyłącz sekcję demo.'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('community-demo-url')),
      'https://example.itch.io/demo',
    );
    await next(tester);

    expect(
      find.byKey(const ValueKey('community-scan-summary')),
      findsOneWidget,
    );
    expect(find.textContaining('https://example.itch.io/demo'), findsWidgets);
    await tapVisible(
      tester,
      find.byKey(const ValueKey('community-publish-submit')),
    );

    expect(find.byKey(const ValueKey('community-publish-page')), findsNothing);
    expect(find.text('CCC Projekt testowy'), findsOneWidget);
    expect(find.text('Niezweryfikowane linki'), findsOneWidget);
    expect(find.text('Projekt dodany do podglądu Community.'), findsOneWidget);
    await tapVisible(tester, find.text('Opublikuj projekt'));
    expect(
      find.byKey(
        const ValueKey('community-project-choice-workspace-project-1'),
      ),
      findsNothing,
    );
    expect(
      find.text('Wszystkie Twoje projekty są już opublikowane w Community.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('publish wizard canvas fits a narrow screen', (tester) async {
    await openCommunity(tester, projects: [_project()]);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Opublikuj projekt'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(
        const ValueKey('community-project-choice-workspace-project-1'),
      ),
    );
    await tester.pumpAndSettle();
    await next(tester);

    expect(find.byKey(const ValueKey('community-canvas')), findsOneWidget);
    await writeDescription(tester, 'Mobilny opis.');
    final move = find.byKey(const ValueKey('community-block-move-text-intro'));
    final resize = find.byKey(
      const ValueKey('community-block-resize-text-intro'),
    );
    expect(tester.getRect(move).overlaps(tester.getRect(resize)), isFalse);
    expect(move.hitTestable(), findsOneWidget);
    expect(resize.hitTestable(), findsOneWidget);
    await insertTextBlock(tester);
    expect(canvasText(), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('publish wizard sends the project to the backend', (
    tester,
  ) async {
    final api = _CommunityApi();
    await openCommunity(tester, projects: [_project()], api: api);
    expect(find.text('Opublikowany wcześniej'), findsOneWidget);
    await tester.tap(find.text('Opublikuj projekt'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(
        const ValueKey('community-project-choice-workspace-project-1'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      api.paths,
      contains('/community/projects/preview/workspace-project-1'),
    );
    await next(tester);
    await writeDescription(tester, 'Zobacz https://evil.example/payload');
    await next(tester);
    await next(tester);

    api.malicious = true;
    await tapVisible(
      tester,
      find.byKey(const ValueKey('community-publish-submit')),
    );
    expect(
      find.byKey(const ValueKey('community-publication-progress')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('community-publish-page')),
      findsOneWidget,
    );
    expect(find.textContaining('wykryto zagrożenie'), findsWidgets);

    api.malicious = false;
    await tapVisible(
      tester,
      find.byKey(const ValueKey('community-publish-step-1')),
    );
    await tester.enterText(canvasText().first, 'Czysty opis projektu.');
    await tester.pumpAndSettle();
    await tapVisible(
      tester,
      find.byKey(const ValueKey('community-publish-step-3')),
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('community-publish-submit')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('community-publish-submit')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Linki sprawdzone antywirusem'), findsNothing);
    await tester.tap(find.text('Przejdź do Community'));
    await tester.pumpAndSettle();

    final payload = api.published!;
    expect(payload['projectId'], 'workspace-project-1');
    expect(payload['kind'], 'ANNOUNCEMENT');
    expect((payload['document'] as Map)['blocks'], isNotEmpty);
    expect(find.byKey(const ValueKey('community-publish-page')), findsNothing);
    expect(find.text('Linki sprawdzone'), findsWidgets);
    await tapVisible(tester, find.text('Opublikuj projekt'));
    expect(
      find.byKey(
        const ValueKey('community-project-choice-workspace-project-1'),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('server mode persists ratings, comments and follows', (
    tester,
  ) async {
    final api = _CommunityApi();
    await openCommunity(
      tester,
      api: api,
      currentUser: const {'id': 'me', 'displayName': 'Ja'},
    );
    expect(find.text('Opublikowany wcześniej'), findsOneWidget);
    expect(find.text('7'), findsWidgets);
    expect(find.text('1 · dyskusja'), findsOneWidget);
    expect(find.textContaining('przechowywane lokalnie'), findsNothing);

    await tester.tap(find.byType(PopupMenuButton<int>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 / 5'));
    await tester.pumpAndSettle();
    expect(
      api.calls,
      contains(
        isA<(String, String, Object?)>()
            .having((call) => call.$1, 'method', 'PUT')
            .having(
              (call) => call.$2,
              'path',
              '/community/projects/pub-old/rating',
            )
            .having((call) => call.$3, 'data', {'value': 5}),
      ),
    );
    expect(find.text('Twoja ocena: 5/5'), findsOneWidget);
    expect(find.text('4.5'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('community-project-card-pub-old')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('community-detail-tab-roadmap')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('community-detail-tab-history')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey('community-detail-tab-roadmap')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Wydanie demonstracyjne'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('community-detail-tab-team')));
    await tester.pumpAndSettle();
    expect(
      find.text('Autor nie dodał jeszcze treści do tej sekcji.'),
      findsOneWidget,
    );
    expect(find.textContaining('Dane ukryte'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('community-detail-tab-discussion')),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Komentarz z serwera'),
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('community-details-dialog')),
            matching: find.byType(Scrollable),
          )
          .last,
    );
    expect(find.text('Komentarz z serwera'), findsOneWidget);
    expect(find.text('plan.pdf'), findsOneWidget);
    expect(find.textContaining('przechowywane lokalnie'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'Alicja').last);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('community-profile-dialog')),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Zamknij profil'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('community-forum-comment')),
      'Zapisane na serwerze',
    );
    await tester.tap(find.byKey(const ValueKey('community-forum-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Zapisane na serwerze'), findsOneWidget);
    expect(api.comments.last['body'], 'Zapisane na serwerze');
    expect(find.text('2 komentarzy'), findsOneWidget);
    await tester.tap(find.byTooltip('Zamknij szczegóły'));
    await tester.pumpAndSettle();
    expect(find.text('2 · dyskusja'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('community-author-pub-old')));
    await tester.pumpAndSettle();
    expect(find.text('Bio z serwera'), findsOneWidget);
    expect(find.text('Członek od 4 marca 2025'), findsOneWidget);
    expect(find.text('3'), findsWidgets);
    await tester.tap(find.widgetWithText(Tab, 'Odznaczenia'));
    await tester.pumpAndSettle();
    expect(find.text('Wysoko oceniany'), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, 'Przegląd'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('community-profile-follow')));
    await tester.pumpAndSettle();
    expect(api.following, isTrue);
    expect(find.text('Obserwujesz'), findsOneWidget);
    expect(find.text('4'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('server listings load and publish with formatting', (
    tester,
  ) async {
    final api = _CommunityApi();
    await openCommunity(
      tester,
      api: api,
      currentUser: const {'id': 'me', 'displayName': 'Ja'},
    );
    await tester.tap(find.text('Ogłoszenia').first);
    await tester.pumpAndSettle();
    expect(find.text('Szukam animatora'), findsOneWidget);
    expect(find.text('Szukam grafika 2D do gry indie'), findsNothing);
    expect(find.textContaining('3000 zł · Hybrydowo'), findsOneWidget);

    await tester.tap(find.text('Dodaj ogłoszenie').first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('community-listing-category-Oferuję zlecenie')),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('3. Dodaj dokumenty i materiały do zlecenia'),
      findsOneWidget,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Tytuł ogłoszenia'),
      'Stworzenie modelu 3D',
    );
    await tester.enterText(
      find.byKey(const ValueKey('community-listing-amount')),
      '8500',
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('community-listing-presentation-editor')),
        matching: find.byType(TextField),
      ),
      'Dokumentacja i referencje do modelu',
    );
    await tester.pumpAndSettle();
    final submit = find.widgetWithText(FilledButton, 'Dodaj ogłoszenie');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(api.calls.where((call) => call.$1 == 'POST'), isEmpty);
    expect(
      find.text('To pole jest wymagane dla wybranej kategorii.'),
      findsWidgets,
    );

    for (final (key, value) in [
      ('deliverable', 'Model 3D postaci w formacie FBX'),
      ('projectContext', 'Gra fantasy, referencje dodane w załączniku'),
      ('deadline', 'Do 30 czerwca'),
      ('acceptanceCriteria', 'Tekstury 2K i jedna runda poprawek'),
      ('visualStyle', 'Stylizowane fantasy, referencje w załącznikach'),
      ('visualDeliverable', 'FBX, tekstury 2K i plik źródłowy Blender'),
    ]) {
      await tester.enterText(
        find.byKey(ValueKey('community-listing-detail-$key')),
        value,
      );
    }
    final taxBasis = find.byKey(const ValueKey('community-listing-tax-basis'));
    await tester.ensureVisible(taxBasis);
    await tester.tap(taxBasis);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Netto').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    final payload =
        api.calls
                .firstWhere(
                  (call) =>
                      call.$1 == 'POST' && call.$2 == '/community/listings',
                )
                .$3!
            as Map;
    expect(payload['title'], 'Stworzenie modelu 3D');
    expect(payload['category'], 'Oferuję zlecenie');
    expect(payload['specialty'], 'Grafika i multimedia');
    expect(payload['description'], 'Dokumentacja i referencje do modelu');
    expect(payload['workMode'], 'Zdalnie');
    expect(payload['price'], '8500 PLN jednorazowo netto');
    expect(payload['details'], {
      'deliverable': 'Model 3D postaci w formacie FBX',
      'projectContext': 'Gra fantasy, referencje dodane w załączniku',
      'deadline': 'Do 30 czerwca',
      'acceptanceCriteria': 'Tekstury 2K i jedna runda poprawek',
      'visualStyle': 'Stylizowane fantasy, referencje w załącznikach',
      'visualDeliverable': 'FBX, tekstury 2K i plik źródłowy Blender',
    });
    expect(payload['attachmentIds'], isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Stworzenie modelu 3D'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('community-listing-open-listing-new')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Oczekiwany rezultat / zakres'), findsOneWidget);
    expect(find.text('Model 3D postaci w formacie FBX'), findsOneWidget);
    expect(find.text('Ogłoszenie opublikowane w Community.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('video player', () {
    test('recognises hosted players', () {
      final youtube = CommunityHostedVideo.parse(
        'https://youtu.be/dQw4w9WgXcQ',
      );
      expect(youtube?.provider, 'YouTube');
      expect(
        youtube?.embedUrl,
        contains('youtube-nocookie.com/embed/dQw4w9WgXcQ'),
      );
      expect(
        CommunityHostedVideo.parse(
          'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        )?.thumbnailUrl,
        'https://img.youtube.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
      );
      expect(
        CommunityHostedVideo.parse('https://vimeo.com/123456')?.embedUrl,
        startsWith('https://player.vimeo.com/video/123456'),
      );
      expect(CommunityHostedVideo.parse('https://example.com/a.mp4'), isNull);
    });

    testWidgets('hosted video embeds only after Play', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 480,
              height: 270,
              child: CommunityVideoPlayer(
                source: 'https://vimeo.com/123456',
                label: 'Trailer',
                embedBuilder: (url) => Text('iframe $url'),
              ),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('community-video-play')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('community-video-embed')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('community-video-play')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('community-video-embed')),
        findsOneWidget,
      );
      expect(
        find.textContaining('player.vimeo.com/video/123456'),
        findsOneWidget,
      );
    });

    testWidgets('broken file shows an error with an external fallback', (
      tester,
    ) async {
      String? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 480,
              height: 270,
              child: CommunityVideoPlayer(
                source: 'https://example.com/media/trailer.mp4',
                label: 'trailer.mp4',
                onOpenExternal: (url) => opened = url,
                controllerFactory: _FailingVideoController.new,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('community-video-play')));
      await tester.pumpAndSettle();
      expect(find.text('Nie udało się odtworzyć wideo.'), findsOneWidget);
      await tester.tap(find.text('Otwórz w przeglądarce'));
      expect(opened, 'https://example.com/media/trailer.mp4');
    });
  });

  testWidgets('project selector shows each existing project as a tile', (
    tester,
  ) async {
    await openCommunity(
      tester,
      projects: [
        _project(),
        _project(id: 'workspace-project-2', name: 'Drugi projekt CCC'),
      ],
    );
    expect(find.text('CCC Projekt testowy'), findsNothing);
    expect(find.text('Starfall: Echoes of Andromeda'), findsNothing);
    await tester.tap(find.text('Opublikuj projekt'));
    await tester.pumpAndSettle();

    expect(find.byType(InkWell), findsWidgets);
    expect(find.text('CCC Projekt testowy'), findsOneWidget);
    expect(find.text('Drugi projekt CCC'), findsOneWidget);
    expect(find.text('1. Wybierz projekt CCC'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty project list links back to the Projects workspace', (
    tester,
  ) async {
    var openedProjects = false;
    await openCommunity(
      tester,
      projects: const [],
      onOpenProjects: () => openedProjects = true,
    );
    await tester.tap(find.text('Opublikuj projekt'));
    await tester.pumpAndSettle();

    expect(
      find.text('Nie masz jeszcze projektów do opublikowania.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Otwórz Projekty'));
    await tester.pumpAndSettle();
    expect(openedProjects, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'listing composer uses category tiles and produces a detail card',
    (tester) async {
      await openCommunity(tester);
      await tester.tap(find.text('Dodaj ogłoszenie'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('community-format-italic')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('community-listing-presentation-preview')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('community-listing-category-Usługi')),
      );
      final specialty = find.byKey(
        const ValueKey('community-listing-specialty'),
      );
      await tester.ensureVisible(specialty);
      await tester.tap(specialty);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inne').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Tytuł ogłoszenia'),
        'Wykonam ilustracje do gry',
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(
            const ValueKey('community-listing-presentation-editor'),
          ),
          matching: find.byType(TextField),
        ),
        'Przygotuję zestaw ilustracji i ekranów startowych.',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Umiejętności / tagi'),
        'Procreate, UI',
      );
      for (final (key, value) in [
        ('serviceScope', 'Ilustracje 2D i interfejsy użytkownika'),
        ('experience', 'Pięć lat pracy przy grach indie'),
        ('availability', 'Dostępność od przyszłego tygodnia'),
        ('portfolio', 'Portfolio: https://example.com/portfolio'),
        ('specialtyDescription', 'Specjalizacja w grach niezależnych'),
      ]) {
        await tester.enterText(
          find.byKey(ValueKey('community-listing-detail-$key')),
          value,
        );
      }
      await tester.tap(find.text('Dodaj ogłoszenie').last);
      await tester.pumpAndSettle();

      expect(find.text('Wykonam ilustracje do gry'), findsOneWidget);
      expect(find.text('Procreate'), findsOneWidget);
      await tester.tap(find.text('Wykonam ilustracje do gry'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('community-details-dialog')),
        findsOneWidget,
      );
      expect(find.text('Procreate'), findsWidgets);
      expect(find.text('Dyskusja'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('rating and comments update the visible project', (tester) async {
    await openCommunity(tester);

    await tester.tap(find.byType(PopupMenuButton<int>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 / 5'));
    await tester.pumpAndSettle();
    expect(find.text('Twoja ocena: 5/5'), findsOneWidget);

    await tester.tap(find.text('1 · dyskusja').first);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('community-details-dialog')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('community-detail-tab-discussion')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('community-forum-comment')),
      'Świetna oprawa i pomysł.',
    );
    await tester.tap(find.byKey(const ValueKey('community-forum-submit')));
    await tester.pumpAndSettle();
    expect(find.text('2 komentarzy'), findsOneWidget);
    expect(find.text('Świetna oprawa i pomysł.'), findsOneWidget);
    await tester.tap(find.byTooltip('Zamknij szczegóły'));
    await tester.pumpAndSettle();
    expect(find.text('Twoja ocena: 5/5'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('project authors open profiles with work and contact actions', (
    tester,
  ) async {
    await openCommunity(tester);
    await tester.tap(find.byKey(const ValueKey('community-author-starfall')));
    await tester.pump();

    expect(
      find.byKey(const ValueKey('community-profile-dialog')),
      findsOneWidget,
    );
    expect(find.text('Kamil Nowak'), findsWidgets);
    expect(find.text('Unity'), findsWidgets);
    await tester.tap(find.widgetWithText(Tab, 'Projekty'));
    await tester.pumpAndSettle();
    expect(find.text('Starfall: Echoes of Andromeda'), findsWidgets);

    await tester.tap(find.widgetWithText(Tab, 'Przegląd'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('community-profile-message')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.byKey(const ValueKey('community-messages-dialog')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('community-profile-dialog')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('community-messages-dialog')),
      findsOneWidget,
    );
    expect(find.text('Kamil Nowak'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'project details show presentation and forum attachment composer',
    (tester) async {
      await openCommunity(tester);
      await tester.tap(
        find.byKey(const ValueKey('community-project-open-starfall')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('community-details-dialog')),
        findsOneWidget,
      );
      expect(find.text('Pobierz demo'), findsOneWidget);
      expect(find.text('Dyskusja'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('community-detail-tab-discussion')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Świetny klimat, czekam na pełną wersję!'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('community-forum-comment')),
        findsOneWidget,
      );
      expect(find.text('Dodaj pliki'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('listing details open a forum thread and offer author contact', (
    tester,
  ) async {
    await openCommunity(tester);
    await tester.tap(find.text('Ogłoszenia').first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('community-listing-open-listing-art-search')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('community-details-dialog')),
      findsOneWidget,
    );
    expect(find.text('Szukam grafika 2D do gry indie'), findsWidgets);
    expect(find.text('Dyskusja'), findsOneWidget);
    expect(find.text('Napisz do autora'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('own community profile links to the existing profile editor', (
    tester,
  ) async {
    var openedEditor = false;
    await openCommunity(
      tester,
      currentUser: {
        'displayName': 'Ala Twórczyni',
        'identityLogin': 'ala-dev',
        'bio': 'Tworzę gry i narzędzia.',
        'role': 'USER',
      },
      onOpenOwnProfile: () => openedEditor = true,
    );
    await tester.tap(find.byKey(const ValueKey('community-open-own-profile')));
    await tester.pump();
    expect(openedEditor, isTrue);
    expect(
      find.byKey(const ValueKey('community-profile-dialog')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'community offers a global chat without duplicate messages button',
    (tester) async {
      await openCommunity(
        tester,
        currentUser: {'displayName': 'Ala Twórczyni', 'role': 'USER'},
      );
      expect(
        find.byKey(const ValueKey('community-open-messages')),
        findsNothing,
      );
      await tester.tap(find.text('Czat globalny'));
      await tester.pumpAndSettle();
      expect(
        find.text('Czat globalny wymaga zalogowania i połączenia z serwerem.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('messages offer selectable conversations and a composer', (
    tester,
  ) async {
    final controller = WorkspaceCommunityMessagesController();
    addTearDown(controller.dispose);
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => WorkspaceCommunityMessagesDialog(
                  controller: controller,
                  initialConversation: null,
                ),
              ),
              child: const Text('Otwórz wiadomości'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Otwórz wiadomości'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.unreadCount.value, 2);

    expect(
      find.byKey(const ValueKey('community-messages-dialog')),
      findsOneWidget,
    );
    expect(find.text('CCC Admin'), findsOneWidget);
    expect(find.text('Wybierz rozmowę'), findsOneWidget);
    await tester.tap(find.text('Maja Zielińska').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.byKey(const ValueKey('community-profile-dialog')),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Zamknij profil'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final conversationTile = find
        .ancestor(
          of: find.text('Maja Zielińska').last,
          matching: find.byType(ListTile),
        )
        .first;
    await tester.tapAt(
      tester.getTopLeft(conversationTile) + const Offset(20, 20),
    );
    await tester.pump();
    expect(controller.unreadCount.value, 1);
    expect(find.byKey(const ValueKey('community-message')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('community-message')),
      'Dziękuję za odpowiedź!',
    );
    await tester.tap(find.byTooltip('Wyślij'));
    await tester.pump();
    expect(find.text('Dziękuję za odpowiedź!'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  group('description canvas pastes images from the clipboard', () {
    Future<
      ({
        _FakeClipboardImages clipboard,
        CommunityCanvasDocument document,
        List<CommunityPastedImage> uploads,
      })
    >
    pumpEditor(WidgetTester tester) async {
      final clipboard = _FakeClipboardImages();
      final document = CommunityCanvasDocument();
      final uploads = <CommunityPastedImage>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CommunityCanvasEditor(
                document: document,
                mediaUrl: (id) => 'https://media.invalid/$id',
                clipboardImages: clipboard,
                onUploadPasted: (image) async {
                  uploads.add(image);
                  return CommunityUploadedMedia(
                    id: 'media-${uploads.length}',
                    filename: image.name,
                    aspectRatio: 2,
                  );
                },
              ),
            ),
          ),
        ),
      );
      return (clipboard: clipboard, document: document, uploads: uploads);
    }

    final png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);

    testWidgets('Ctrl+V uploads the image and places it on the canvas', (
      tester,
    ) async {
      final editor = await pumpEditor(tester);
      expect(editor.clipboard.listener, isNotNull);

      editor.clipboard.listener!(
        Future.value(CommunityPastedImage(mimeType: 'image/png', bytes: png)),
      );
      await tester.pumpAndSettle();

      expect(editor.uploads.single.bytes, png);
      expect(editor.uploads.single.name, endsWith('.png'));
      final block = editor.document.blocks.last;
      expect(block.type, CommunityBlockType.image);
      expect(block.mediaId, 'media-1');
      expect(block.width, 460);
      expect(block.height, 230);
      expect(editor.document.mediaIds, contains('media-1'));

      editor.clipboard.listener!(
        Future.value(CommunityPastedImage(mimeType: 'image/gif', bytes: png)),
      );
      await tester.pumpAndSettle();
      expect(editor.document.blocks.last.type, CommunityBlockType.gif);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      expect(editor.clipboard.removed, isTrue);
    });

    testWidgets('insert menu pastes a clipboard image', (tester) async {
      final editor = await pumpEditor(tester);
      editor.clipboard.stored = CommunityPastedImage(
        mimeType: 'image/webp',
        bytes: png,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('community-insert-menu')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('community-insert-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wklej obraz ze schowka'));
      await tester.pumpAndSettle();

      expect(editor.uploads.single.name, endsWith('.webp'));
      expect(editor.document.blocks.last.mediaId, 'media-1');
      expect(tester.takeException(), isNull);
    });
  });
}

class _FailingVideoController extends VideoPlayerController {
  _FailingVideoController(super.url) : super.networkUrl();

  @override
  Future<void> initialize() async => throw StateError('codec');
}
