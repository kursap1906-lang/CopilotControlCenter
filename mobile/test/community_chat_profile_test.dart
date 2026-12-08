import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/profile/community_profile_tab.dart';
import 'package:copilot_control_center/src/features/workspace/community_global_chat.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_community_profile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeCommunityApi extends ApiClient {
  final calls = <(String, String, Object?)>[];
  final messages = <Map<String, dynamic>>[];
  Map<String, dynamic>? profile;
  Map<String, dynamic>? ban;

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
    calls.add((path, method, data));
    if (path == '/community/chat' && method == 'GET') {
      return {'messages': messages, 'ban': ban};
    }
    if (path == '/community/chat' && method == 'POST') {
      messages.add({
        'id': 'message-1',
        'content': (data as Map)['content'],
        'createdAt': '2026-01-01',
        'author': {'id': 'u1', 'displayName': 'Ala', 'isAdmin': false},
      });
      return {'id': 'message-1'};
    }
    if (path == '/community/profile' && method == 'GET') {
      return {'profile': profile};
    }
    if (path == '/community/profile' && method == 'PUT') {
      profile = Map<String, dynamic>.from(data as Map);
      return {'profile': profile};
    }
    if (path == '/community/chat/bans' && method == 'GET') return {'bans': []};
    if (path.startsWith('/community/chat/bans/') && method == 'PUT') {
      return {'ok': true};
    }
    throw ApiException('UNEXPECTED_TEST_REQUEST', path);
  }

  @override
  Future<Map<String, dynamic>> loadCommunityMemberProfile(String id) async => {
    'stats': {'publicationCount': 1, 'followers': 3},
    'publications': [
      {'title': 'Moja gra'},
    ],
    'cccBadges': ['Członek CCC'],
    'communityBadges': ['Pierwszy projekt'],
  };
}

void main() {
  void resize(WidgetTester tester) {
    tester.view.physicalSize = const Size(1100, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('global chat sends and refreshes server messages', (
    tester,
  ) async {
    resize(tester);
    final api = FakeCommunityApi();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CommunityGlobalChat(api: api, isAdmin: false)),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Cześć społeczności');
    await tester.tap(find.byTooltip('Wyślij'));
    await tester.pump();
    expect(find.textContaining('Cześć społeczności'), findsOneWidget);
    expect(api.calls.where((call) => call.$2 == 'POST').length, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('admin can ban a chat author and view restrictions', (
    tester,
  ) async {
    resize(tester);
    final api = FakeCommunityApi();
    api.messages.add({
      'id': 'm1',
      'content': 'Wiadomość',
      'author': {'id': 'u1', 'displayName': 'Ala', 'isAdmin': false},
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CommunityGlobalChat(api: api, isAdmin: true)),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zablokuj czat'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Spam');
    await tester.tap(find.text('Zablokuj'));
    await tester.pumpAndSettle();
    expect(
      api.calls.where((call) => call.$1 == '/community/chat/bans/u1').single.$3,
      {'reason': 'Spam', 'durationHours': 24},
    );
    await tester.tap(find.text('Zarządzaj blokadami'));
    await tester.pumpAndSettle();
    expect(find.text('Brak aktywnych blokad.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('chat author opens the profile using the user ID', (
    tester,
  ) async {
    resize(tester);
    final api = FakeCommunityApi();
    api.messages.add({
      'id': 'm1',
      'content': 'Wiadomość',
      'author': {'id': 'u1', 'displayName': 'Ala', 'isAdmin': true},
    });
    (String, String)? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityGlobalChat(
            api: api,
            isAdmin: false,
            onOpenProfile: (name, id) => selected = (name, id),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('community-chat-author-u1')));
    expect(selected, ('Ala', 'u1'));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('profile chart displays actual counts including zero values', (
    tester,
  ) async {
    resize(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceCommunityProfileDialog(
            profile: const WorkspaceCommunityMemberProfile(
              name: 'Ala',
              initials: 'A',
              color: Colors.blue,
              bio: 'Twórczyni',
              specialties: [],
              projectNames: ['Gra'],
              publications: [
                {
                  'id': 'publication-1',
                  'title': 'Gra',
                  'summary': 'Rozbudowany opis udostępnionego projektu.',
                  'kind': 'OPEN_SOURCE',
                  'tags': ['Unity', 'RPG'],
                },
              ],
              listings: [
                {
                  'id': 'listing-1',
                  'title': 'Szukam grafika',
                  'description': 'Dołącz do zespołu przy nowej grze.',
                  'category': 'TEAM',
                  'skills': ['Blender'],
                },
              ],
              followers: 3,
              commentCount: 2,
              cccBadges: ['Profil uzupełniony', 'Projekt w CCC'],
              communityBadges: ['Pierwszy projekt', 'Open source'],
              ratingAverage: 4.5,
              ratingCount: 8,
            ),
            onMessage: () {},
            onOpenOwnProfile: null,
            onOpenLink: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Aktywność Community'), findsOneWidget);
    final dialog = tester.getSize(
      find.byKey(const ValueKey('community-profile-dialog')),
    );
    expect(dialog.width, 1100);
    expect(dialog.height, 1500);
    for (final tab in [
      'Przegląd',
      'Projekty',
      'Ogłoszenia',
      'Odznaczenia',
      'Statystyki',
      'O mnie',
      'Zapisane',
    ]) {
      expect(find.widgetWithText(Tab, tab), findsOneWidget);
    }
    await tester.tap(find.widgetWithText(Tab, 'Projekty'));
    await tester.pumpAndSettle();
    expect(
      find.text('Rozbudowany opis udostępnionego projektu.'),
      findsOneWidget,
    );
    expect(find.text('OPEN_SOURCE'), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, 'Odznaczenia'));
    await tester.pumpAndSettle();
    expect(find.text('Profil uzupełniony'), findsOneWidget);
    expect(find.text('Open source'), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, 'Statystyki'));
    await tester.pumpAndSettle();
    expect(find.text('Oceny projektów'), findsOneWidget);
    expect(find.text('Twórczość i wkład'), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, 'Ogłoszenia'));
    await tester.pumpAndSettle();
    expect(find.text('Dołącz do zespołu przy nowej grze.'), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, 'Przegląd'));
    await tester.pumpAndSettle();
    final indicators = tester
        .widgetList<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        )
        .toList();
    expect(indicators.map((item) => item.value).toList(), [
      1 / 3,
      0,
      1,
      2 / 3,
      0,
    ]);
  });

  testWidgets('community profile saves public data and shows real badges', (
    tester,
  ) async {
    resize(tester);
    final api = FakeCommunityApi();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityProfileTab(api: api, userId: 'u1'),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Moja gra'), findsOneWidget);
    expect(find.text('Pierwszy projekt'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(
        TextField,
        'Umiejętności i specjalizacje (oddziel przecinkami)',
      ),
      'Flutter, Grafika',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Portfolio HTTPS'),
      'https://example.com',
    );
    await tester.ensureVisible(find.text('Zapisz profil Community'));
    await tester.tap(find.text('Zapisz profil Community'));
    await tester.pump();
    expect(api.profile!['skills'], ['Flutter', 'Grafika']);
    expect(api.profile!['portfolioUrl'], 'https://example.com');
  });
}
