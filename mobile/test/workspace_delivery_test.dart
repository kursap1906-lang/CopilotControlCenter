import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_agent_dialog.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_dashboard.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_projects_page.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_github_page.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _DeliveryApi extends ApiClient {
  final calls = <String>[];
  final automationWrites = <Map<String, dynamic>>[];
  final notificationWrites = <Map<String, dynamic>>[];
  bool failNotificationConnect = false;
  bool failReview = false;
  final notificationSettings = <String, dynamic>{
    'enabled': true,
    'channels': <Object>[],
    'channelPreferences': <String, bool>{},
    'categories': <String, bool>{},
    'subscriptions': <Object>[],
  };
  final reviewRequests =
      <({String path, String method, Map<String, dynamic> body})>[];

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
    calls.add('$method $path');
    if (path == '/workspace/tasks/task/agent-stage') {
      return method == 'GET'
          ? {'stage': null, 'execution': 'GITHUB_HOSTED'}
          : {
              'stage': {'id': 'stage', 'status': 'PENDING'},
              'execution': 'GITHUB_HOSTED',
            };
    }
    if (path == '/stages/stage/start') {
      return {
        'stage': {'id': 'stage', 'status': 'RUNNING'},
        'task': {'state': 'queued', 'url': 'https://github.com/fixture/repo'},
      };
    }
    if (path == '/stages/stage/approve' ||
        path == '/stages/stage/request-changes') {
      final body = data == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(data as Map);
      reviewRequests.add((path: path, method: method, body: body));
      if (failReview) {
        throw const ApiException('EVIDENCE_REQUIRED', 'Brak dowodów testów.');
      }
      return {
        'stage': {
          'id': 'stage',
          'status': path.endsWith('/approve')
              ? 'APPROVED'
              : 'CHANGES_REQUESTED',
        },
      };
    }
    if (path == '/workspace/settings') {
      return {
        'integrations': [
          {
            'id': 'github',
            'name': 'GitHub',
            'category': 'AI i GitHub',
            'description': 'Repozytoria i PR',
            'supported': true,
            'status': 'CONFIGURED',
            'configuration': 'OAuth',
          },
          {
            'id': 'agents',
            'name': 'GitHub Agents',
            'category': 'AI i GitHub',
            'description': 'Zadania agentów',
            'supported': true,
            'status': 'CONFIGURED',
            'configuration': 'GitHub-hosted',
          },
          {
            'id': 'openai',
            'name': 'OpenRouter API',
            'category': 'AI i GitHub',
            'description': 'Analiza i planowanie',
            'supported': true,
            'status': 'CONFIGURED',
            'configuration': 'OpenRouter API',
          },
          {
            'id': 'postgres',
            'name': 'PostgreSQL',
            'category': 'Bazy i storage',
            'description': 'Trwałe dane',
            'supported': true,
            'status': 'CONFIGURED',
            'configuration': 'PostgreSQL',
          },
          {
            'id': 'blender',
            'name': 'Blender',
            'category': 'CAD i grafika',
            'description': 'Grafika 3D',
            'supported': false,
            'status': 'UNAVAILABLE',
            'configuration': 'Brak adaptera',
          },
        ],
        'security': <String, dynamic>{},
        'automation': {'automaticMerge': true, 'automaticCheckpoints': false},
      };
    }
    if (path == '/workspace/settings/automation' && method == 'PATCH') {
      final automation = Map<String, dynamic>.from(data as Map);
      automationWrites.add(automation);
      return {'automation': automation};
    }
    if (path == '/bots') return {'bots': <Object>[]};
    if (path == '/notifications/settings') {
      return notificationSettings;
    }
    if (path == '/notifications/discord/connect' ||
        path == '/notifications/telegram/connect') {
      if (failNotificationConnect) {
        throw const ApiException(
          'PROVIDER_UNAVAILABLE',
          'Usługa jest niedostępna.',
        );
      }
      return path.contains('/discord/')
          ? {
              'authorizationUrl':
                  'https://discord.com/oauth2/authorize?state=test',
            }
          : {
              'privateUrl': 'https://t.me/fixture_bot?start=test',
              'groupUrl': 'https://t.me/fixture_bot?startgroup=test',
            };
    }
    if (path == '/notifications/preferences' && method == 'PATCH') {
      final preferences = Map<String, dynamic>.from(data as Map);
      notificationWrites.add(preferences);
      if (preferences['channels'] is Map) {
        (notificationSettings['channelPreferences'] as Map).addAll(
          preferences['channels'] as Map,
        );
      }
      if (preferences['categories'] is Map) {
        (notificationSettings['categories'] as Map).addAll(
          preferences['categories'] as Map,
        );
      }
      return notificationSettings;
    }
    if (path == '/notifications/discord/guilds') {
      return {
        'guilds': [
          {'id': 'guild', 'name': 'Serwer testowy', 'botPresent': true},
        ],
      };
    }
    if (path == '/notifications/discord/guilds/guild/channels') {
      return {
        'channels': [
          {'id': 'channel', 'name': 'powiadomienia'},
        ],
      };
    }
    if (path == '/notifications/discord/channel' && method == 'PUT') {
      notificationWrites.add(Map<String, dynamic>.from(data as Map));
      return {};
    }
    if (path == '/notifications/discord/test' && method == 'POST') {
      return {'message': 'Discord przyjął test.'};
    }
    if (path == '/notifications/email/enable' && method == 'POST') {
      return {
        'status': 'REQUIRES_PERMISSION',
        'message': 'Wysłano kod na adres konta.',
      };
    }
    if (path == '/notifications/email/verify' && method == 'POST') {
      notificationWrites.add(Map<String, dynamic>.from(data as Map));
      notificationSettings['emailVerified'] = true;
      (notificationSettings['channelPreferences'] as Map)['email'] = true;
      return {'status': 'ENABLED'};
    }
    if (path == '/notifications/discord' && method == 'DELETE') {
      notificationSettings['discordUserId'] = null;
      return {};
    }
    if (path.startsWith('/github/accounts/account/repositories')) {
      return {
        'repositories': [
          {
            'id': 'repo',
            'fullName': 'fixture/repo',
            'name': 'repo',
            'owner': 'fixture',
            'defaultBranch': 'main',
            'isPrivate': true,
            'canPush': true,
          },
        ],
        'nextPage': null,
      };
    }
    if (path.startsWith('/workspace/github/pulls?')) {
      return {
        'pulls': [
          {
            'number': 7,
            'title': 'Tested change',
            'state': 'draft',
            'url': 'https://github.com/fixture/repo/pull/7',
            'head': 'feature',
            'base': 'main',
            'author': 'fixture',
          },
        ],
        'nextPage': null,
      };
    }
    throw StateError('Unexpected request: $method $path');
  }
}

final _accounts = parseWorkspaceAccounts({
  'githubAccounts': [
    {
      'id': 'account',
      'login': 'fixture',
      'status': 'ACTIVE',
      'scopes': ['repo'],
    },
  ],
});

Future<void> _mount(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(1440, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('metric labels remain readable in the deployed dark theme', (
    tester,
  ) async {
    final theme = ThemeData.dark();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(
          body: WorkspaceMetricCard(
            title: 'Metric label',
            value: '5',
            subtitle: 'Metric detail',
            icon: Icons.smart_toy_outlined,
          ),
        ),
      ),
    );
    expect(
      tester.widget<Text>(find.text('Metric label')).style!.color,
      theme.colorScheme.onSurfaceVariant,
    );
    expect(
      tester.widget<Text>(find.text('Metric detail')).style!.color,
      theme.colorScheme.onSurfaceVariant,
    );
  });

  testWidgets('dashboard shows wallet errors instead of inventing a balance', (
    tester,
  ) async {
    final data = WorkspaceData.fromJson({
      'definitions': [],
      'projects': [],
      'teams': [],
    });
    var openedCosts = false;
    await _mount(
      tester,
      ProviderScope(
        overrides: [
          workspaceCostsProvider.overrideWith(
            (ref) =>
                throw const ApiException('TEST_UNAVAILABLE', 'Brak połączenia'),
          ),
          workspaceTokenBalanceProvider.overrideWith(
            (ref) =>
                throw const ApiException('TEST_UNAVAILABLE', 'Brak połączenia'),
          ),
        ],
        child: WorkspaceDashboard(
          data: data,
          onReload: () {},
          onCosts: () => openedCosts = true,
          onCreateTeam: () {},
          onTeam: (_) {},
          onProject: (_) {},
        ),
      ),
    );
    for (final title in [
      'Wszystkie boty',
      'Otwarte zadania',
      'Zakończone zadania',
      'Wydane kredyty AI',
      'Zespoły do akceptacji',
      'Pozostałe kredyty AI',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('Niedostępne'), findsOneWidget);
    await tester.tap(find.text('Wydane kredyty AI'));
    expect(openedCosts, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'project dashboard cards show task progress and preserve approval decisions',
    (tester) async {
      final api = _DeliveryApi();
      final taskData = [
        {
          'id': 'task-active',
          'title': 'Podgląd CAD i 3D',
          'description': 'Przygotuj interaktywny podgląd modelu budynku.',
          'botId': 'builder',
          'status': 'IN_PROGRESS',
          'priority': 'NORMAL',
          'estimatedMinutes': 40,
          'acceptanceCriteria': <String>[],
          'fileScopes': <String>[],
        },
        {
          'id': 'task-done',
          'title': 'Konfiguracja projektu',
          'description': '',
          'botId': 'builder',
          'status': 'COMPLETED',
          'priority': 'NORMAL',
          'estimatedMinutes': null,
          'acceptanceCriteria': <String>[],
          'fileScopes': <String>[],
        },
      ];
      final data = WorkspaceData.fromJson({
        'definitions': [
          {
            'id': 'builder-role',
            'name': 'Budowniczy',
            'role': 'Wykonawca',
            'description': '',
            'systemPrompt': '',
            'skills': <String>[],
          },
        ],
        'projects': [
          {
            'id': 'project',
            'name': 'Aplikacja budowlana',
            'description': '',
            'repository': 'owner/asystent-budowlanca',
            'mainGithubAccountId': null,
            'brief': '',
            'repositoryContext': '',
            'files': <Object>[],
            'documents': <Object>[],
            'tasks': taskData,
          },
        ],
        'teams': [
          {
            'id': 'team',
            'name': 'Asystent Budowlańca',
            'description': 'Aplikacja webowa i mobilna, kalkulatory, CAD i 3D.',
            'projectId': 'project',
            'updatedAt': '2026-10-29T12:00:00Z',
            'bots': [
              {
                'id': 'membership',
                'botId': 'builder',
                'parentId': null,
                'bot': {
                  'id': 'builder',
                  'name': 'Budowniczy',
                  'definitionId': 'builder-role',
                  'githubAccountId': 'account',
                  'status': 'RUNNING',
                  'workSchedule': null,
                  'stages': [
                    {
                      'id': 'stage',
                      'title': 'Podgląd CAD i 3D',
                      'status': 'WAITING_APPROVAL',
                    },
                  ],
                },
              },
            ],
            'tasks': taskData,
          },
        ],
      });

      final openedProjects = <String>[];
      final openedTeams = <String>[];
      await _mount(
        tester,
        ProviderScope(
          overrides: [
            apiClientProvider.overrideWithValue(api),
            workspaceCostsProvider.overrideWith(
              (ref) async =>
                  throw const ApiException('TEST_UNAVAILABLE', 'Brak danych'),
            ),
            workspaceTokenBalanceProvider.overrideWith((ref) async => 900),
          ],
          child: WorkspaceDashboard(
            data: data,
            onReload: () {},
            onCosts: () {},
            onCreateTeam: () {},
            onTeam: openedTeams.add,
            onProject: openedProjects.add,
          ),
        ),
      );

      expect(find.text('Twoje projekty'), findsOneWidget);
      expect(find.text('Twoje zespoły'), findsNothing);
      expect(find.text('Postęp projektu'), findsOneWidget);
      expect(find.text('Asystent Budowlańca'), findsOneWidget);
      expect(find.text('1/2 · 50%'), findsNWidgets(2));
      expect(find.text('Bot: Budowniczy · 40 min'), findsOneWidget);
      expect(find.text('Czeka na akceptację'), findsOneWidget);
      await tester.ensureVisible(find.text('Szczegóły projektu'));
      await tester.tap(find.text('Szczegóły projektu'));
      expect(openedProjects, ['project']);
      expect(openedTeams, isEmpty);
      await tester.ensureVisible(find.text('Asystent Budowlańca'));
      await tester.tap(find.text('Asystent Budowlańca'));
      expect(openedTeams, isEmpty);

      await tester.ensureVisible(find.text('Do poprawek'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Do poprawek'));
      await tester.pumpAndSettle();
      expect(find.text('Poproś o poprawki'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField),
        'Sprawdź poprawność wymiarów modelu.',
      );
      await tester.pumpAndSettle();
      expect(find.text('Wyślij uwagi'), findsOneWidget);
      await tester.tap(find.text('Wyślij uwagi'));
      await tester.pumpAndSettle();
      expect(api.reviewRequests.single.path, '/stages/stage/request-changes');
      expect(
        api.reviewRequests.single.body['reason'],
        'Sprawdź poprawność wymiarów modelu.',
      );

      await tester.ensureVisible(find.text('Zatwierdź').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zatwierdź'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zatwierdź').last);
      await tester.pumpAndSettle();
      expect(api.reviewRequests.last.path, '/stages/stage/approve');
      expect(tester.takeException(), isNull);
    },
  );

  for (final details in [false, true]) {
    testWidgets(
      'project ${details ? 'overview' : 'card'} reuses approvals and change requests',
      (tester) async {
        final api = _DeliveryApi();
        final data = WorkspaceData.fromJson({
          'definitions': <Object>[],
          'projects': [
            {
              'id': 'project',
              'name': 'Projekt z decyzją',
              'description': '',
              'repository': 'fixture/repo',
              'brief': '',
              'repositoryContext': '',
              'files': <Object>[],
              'documents': <Object>[],
              'tasks': <Object>[],
            },
          ],
          'teams': [
            {
              'id': 'team',
              'name': 'Zespół testowy',
              'description': '',
              'projectId': 'project',
              'updatedAt': '2026-11-10T10:00:00Z',
              'tasks': <Object>[],
              'bots': [
                {
                  'id': 'member',
                  'botId': 'bot',
                  'bot': {
                    'id': 'bot',
                    'name': 'Tester',
                    'status': 'IDLE',
                    'stages': [
                      {
                        'id': 'stage',
                        'title': 'Weryfikacja',
                        'status': 'WAITING_APPROVAL',
                      },
                      {
                        'id': 'approved',
                        'title': 'Gotowy etap',
                        'status': 'APPROVED',
                      },
                    ],
                  },
                },
              ],
            },
          ],
        });
        var reloads = 0;
        await _mount(
          tester,
          WorkspaceProjectsPage(
            projects: data.projects,
            teams: data.teams,
            accounts: const [],
            api: api,
            selectedProjectId: details ? 'project' : null,
            onChanged: () => reloads++,
            onConnectAccounts: () {},
          ),
        );
        expect(find.text('Czeka na akceptację'), findsOneWidget);
        expect(find.text('Gotowy etap'), findsNothing);
        await tester.ensureVisible(find.text('Do poprawek'));
        await tester.tap(find.text('Do poprawek'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField),
          'Popraw walidację danych wejściowych.',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Wyślij uwagi'));
        await tester.pumpAndSettle();
        expect(api.reviewRequests.single.path, '/stages/stage/request-changes');
        expect(
          api.reviewRequests.single.body['reason'],
          'Popraw walidację danych wejściowych.',
        );
        expect(reloads, 1);
        ScaffoldMessenger.of(tester.element(find.text('Do poprawek')))
            .clearSnackBars();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Zatwierdź'));
        await tester.tap(find.text('Zatwierdź'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Anuluj'));
        await tester.pumpAndSettle();
        expect(api.reviewRequests, hasLength(1));
        api.failReview = true;
        await tester.ensureVisible(find.text('Zatwierdź'));
        await tester.tap(find.text('Zatwierdź'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Zatwierdź').last);
        await tester.pumpAndSettle();
        expect(find.textContaining('Brak dowodów testów.'), findsOneWidget);
        expect(reloads, 2);
        expect(find.text('Czeka na akceptację'), findsOneWidget);
        api.failReview = false;
        await tester.ensureVisible(find.text('Zatwierdź'));
        await tester.tap(find.text('Zatwierdź'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Zatwierdź').last);
        await tester.pumpAndSettle();
        expect(api.reviewRequests.last.path, '/stages/stage/approve');
        expect(reloads, 3);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'GitHub tab selects a real account and repository before loading PRs',
    (tester) async {
      final api = _DeliveryApi();
      await _mount(
        tester,
        WorkspaceGitHubPage(api: api, accounts: _accounts, projects: const []),
      );
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('@fixture').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('fixture/repo').last);
      await tester.pumpAndSettle();
      expect(find.text('#7 · Tested change'), findsOneWidget);
      expect(api.calls.any((call) => call.startsWith('POST ')), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings keeps the curated integrations and inline accounts', (
    tester,
  ) async {
    await _mount(
      tester,
      WorkspaceSettingsPage(api: _DeliveryApi(), accounts: _accounts),
    );
    expect(find.text('GitHub'), findsOneWidget);
    expect(find.text('GitHub Agents'), findsOneWidget);
    expect(find.text('OpenRouter API'), findsOneWidget);
    expect(find.text('PostgreSQL'), findsOneWidget);
    expect(find.text('Blender'), findsNothing);
    expect(find.text('Wyszukaj integrację'), findsNothing);
    expect(find.text('Serwer i MCP'), findsNothing);
    expect(find.text('Konta GitHub'), findsOneWidget);
    expect(find.text('Automatyzacje'), findsOneWidget);
    expect(find.text('Bezpieczeństwo'), findsOneWidget);
    await tester.tap(find.text('Konta GitHub'));
    await tester.pumpAndSettle();
    expect(find.text('Twoje konta GitHub'), findsOneWidget);
    expect(find.text('Dodaj konto GitHub'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('automation switches persist checkpoint and merge preferences', (
    tester,
  ) async {
    final api = _DeliveryApi();
    await _mount(tester, WorkspaceSettingsPage(api: api, accounts: _accounts));
    await tester.tap(find.text('Automatyzacje'));
    await tester.pumpAndSettle();
    expect(find.text('Otwórz kalendarz'), findsNothing);

    final checkpointSwitch = find.widgetWithText(
      SwitchListTile,
      'Zapisuj checkpoint po scaleniu zadania',
    );
    await tester.ensureVisible(checkpointSwitch);
    await tester.tap(checkpointSwitch);
    await tester.pumpAndSettle();

    final mergeSwitch = find.widgetWithText(
      SwitchListTile,
      'Scalaj po mojej akceptacji',
    );
    await tester.ensureVisible(mergeSwitch);
    await tester.tap(mergeSwitch);
    await tester.pumpAndSettle();

    expect(api.calls, contains('PATCH /workspace/settings/automation'));
    expect(
      api.calls.where((call) => call == 'PATCH /workspace/settings/automation'),
      hasLength(2),
    );
    expect(api.automationWrites, [
      {'automaticMerge': true, 'automaticCheckpoints': true},
      {'automaticMerge': false, 'automaticCheckpoints': true},
    ]);
    expect(find.text('Zapisano ustawienia automatyzacji.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('notification settings explain when Web Push is unavailable', (
    tester,
  ) async {
    await _mount(
      tester,
      WorkspaceSettingsPage(api: _DeliveryApi(), accounts: _accounts),
    );
    await tester.tap(find.widgetWithText(ChoiceChip, 'Powiadomienia'));
    await tester.pumpAndSettle();

    expect(find.text('Powiadomienia przeglądarkowe'), findsOneWidget);
    expect(find.text('Powiadomienia aplikacji (PWA)'), findsOneWidget);
    expect(
      tester
          .widgetList<FilledButton>(find.widgetWithText(FilledButton, 'Włącz'))
          .every((button) => button.onPressed == null),
      isTrue,
    );
    expect(
      find.text(
        'Powiadomienia Web Push są dostępne w zgodnej przeglądarce internetowej.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'notification cards open configuration even without server setup',
    (tester) async {
      final api = _DeliveryApi();
      await _mount(
        tester,
        WorkspaceSettingsPage(
          api: api,
          accounts: _accounts,
          initialTab: 'Powiadomienia',
        ),
      );
      expect(find.text('Konfiguruj'), findsNWidgets(5));
      for (final title in [
        'Discord',
        'Telegram',
        'E-mail',
        'Powiadomienia przeglądarkowe',
        'Powiadomienia aplikacji (PWA)',
      ]) {
        await tester.ensureVisible(find.text(title));
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        expect(find.text('Konfiguracja · $title'), findsOneWidget);
        expect(find.text('Zwiń konfigurację'), findsOneWidget);
        expect(
          find.textContaining('Aktywacja i test będą dostępne'),
          findsOneWidget,
        );
      }
      expect(find.text('Połącz konto'), findsNothing);
      expect(find.text('Połącz Telegram'), findsNothing);
      expect(find.text('Wyślij test'), findsNothing);
      await tester.ensureVisible(find.text('Zwiń konfigurację'));
      await tester.tap(find.text('Zwiń konfigurację'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Konfiguracja ·'), findsNothing);
      expect(api.calls.any((call) => !call.startsWith('GET ')), isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('notification configure button exposes account linking', (
    tester,
  ) async {
    final api = _DeliveryApi();
    api.notificationSettings['channels'] = [
      for (final id in ['discord', 'telegram', 'email'])
        {'id': id, 'configured': true, 'status': 'DISABLED'},
    ];
    api.notificationSettings['emailAddress'] = 'account@example.com';
    await _mount(
      tester,
      WorkspaceSettingsPage(
        api: api,
        accounts: _accounts,
        initialTab: 'Powiadomienia',
      ),
    );
    for (final (id, action) in [
      ('discord', 'Włącz'),
      ('telegram', 'Włącz'),
      ('email', 'Włącz'),
    ]) {
      final configure = find.descendant(
        of: find.byKey(ValueKey('notification-card-$id')),
        matching: find.text('Konfiguruj'),
      );
      await tester.ensureVisible(configure);
      await tester.tap(configure);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(ValueKey('notification-card-$id')),
          matching: find.text(action),
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Aktywacja i test będą dostępne'),
        findsNothing,
      );
    }
    expect(find.textContaining('account@example.com'), findsOneWidget);
    expect(api.calls.any((call) => !call.startsWith('GET ')), isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Discord configuration persists channel and delivery preferences',
    (tester) async {
      final api = _DeliveryApi();
      api.notificationSettings['discordUserId'] = 'discord-user';
      api.notificationSettings['channels'] = [
        {
          'id': 'discord',
          'configured': true,
          'status': 'ENABLED',
          'detail': 'DM · fixture',
          'lastDelivery': {'status': 'FAILED', 'errorMessage': 'Brak dostępu'},
        },
      ];
      await _mount(
        tester,
        WorkspaceSettingsPage(
          api: api,
          accounts: _accounts,
          initialTab: 'Powiadomienia',
        ),
      );
      await tester.tap(find.text('Discord'));
      await tester.pumpAndSettle();
      expect(find.text('Konfiguracja · Discord'), findsOneWidget);
      expect(
        find.text('Ostatnia dostawa: Nieudana · Brak dostępu'),
        findsOneWidget,
      );
      final toggle = find.widgetWithText(
        SwitchListTile,
        'Wysyłaj powiadomienia na Discord',
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(api.notificationWrites, [
        {
          'channels': {'discord': false},
        },
      ]);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);

      await tester.ensureVisible(find.text('Wybierz kanał'));
      await tester.tap(find.text('Wybierz kanał'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Serwer testowy'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('#powiadomienia'));
      await tester.pumpAndSettle();
      expect(api.notificationWrites.last, {
        'guildId': 'guild',
        'channelId': 'channel',
      });
      expect(find.text('Konfiguracja · Discord'), findsOneWidget);

      await tester.ensureVisible(find.text('Wyślij test'));
      await tester.tap(find.text('Wyślij test'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('POST /notifications/discord/test'));
      expect(find.textContaining('Discord przyjął test.'), findsOneWidget);
      await tester.ensureVisible(find.text('Rozłącz'));
      await tester.tap(find.text('Rozłącz'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('DELETE /notifications/discord'));
      expect(find.widgetWithText(FilledButton, 'Włącz'), findsWidgets);
      expect(find.text('Rozłącz'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final channel in ['discord', 'telegram']) {
    testWidgets(
      '$channel enables through provider and waits for confirmation',
      (tester) async {
        final launched = <String>[];
        const launcher = MethodChannel('plugins.flutter.io/url_launcher');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          launcher,
          (call) async {
            if (call.method != 'launch') {
              throw StateError('Unexpected launcher call');
            }
            launched.add((call.arguments as Map)['url'] as String);
            return true;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            launcher,
            null,
          ),
        );
        final api = _DeliveryApi();
        api.notificationSettings['channels'] = [
          {'id': channel, 'configured': true, 'status': 'DISABLED'},
        ];
        await _mount(
          tester,
          WorkspaceSettingsPage(
            api: api,
            accounts: _accounts,
            initialTab: 'Powiadomienia',
          ),
        );
        final card = find.byKey(ValueKey('notification-card-$channel'));
        final enable = find.descendant(
          of: card,
          matching: find.widgetWithText(FilledButton, 'Włącz'),
        );
        await tester.ensureVisible(enable);
        await tester.tap(enable);
        await tester.pumpAndSettle();
        expect(api.calls, contains('POST /notifications/$channel/connect'));
        expect(launched, [
          channel == 'discord'
              ? 'https://discord.com/oauth2/authorize?state=test'
              : 'https://t.me/fixture_bot?start=test',
        ]);
        expect(find.text('Wiadomość prywatna'), findsNothing);
        expect(
          find.text('Oczekiwanie na potwierdzenie połączenia…'),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card, matching: find.text('Wyłącz')),
          findsNothing,
        );
        expect(api.notificationWrites, isEmpty);
        api.notificationSettings[channel == 'discord'
            ? 'discordUserId'
            : 'telegramChatType'] = channel == 'discord'
            ? 'discord-user'
            : 'private';
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(
          find.text('Oczekiwanie na potwierdzenie połączenia…'),
          findsNothing,
        );
        final disable = find.descendant(
          of: card,
          matching: find.text('Wyłącz'),
        );
        expect(disable, findsOneWidget);
        expect(
          find.descendant(of: card, matching: find.text('Wyślij test')),
          findsOneWidget,
        );
        await tester.ensureVisible(disable);
        await tester.tap(disable);
        await tester.pumpAndSettle();
        expect(api.notificationWrites.last, {
          'channels': {channel: false},
        });
        final reenable = find.descendant(
          of: card,
          matching: find.text('Włącz'),
        );
        await tester.tap(reenable);
        await tester.pumpAndSettle();
        expect(api.notificationWrites.last, {
          'channels': {channel: true},
        });
        expect(launched, hasLength(1));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('notification provider errors do not activate the channel', (
    tester,
  ) async {
    final api = _DeliveryApi()..failNotificationConnect = true;
    api.notificationSettings['channels'] = [
      {'id': 'telegram', 'configured': true, 'status': 'DISABLED'},
    ];
    await _mount(
      tester,
      WorkspaceSettingsPage(
        api: api,
        accounts: _accounts,
        initialTab: 'Powiadomienia',
      ),
    );
    final enable = find.descendant(
      of: find.byKey(const ValueKey('notification-card-telegram')),
      matching: find.text('Włącz'),
    );
    await tester.ensureVisible(enable);
    await tester.tap(enable);
    await tester.pumpAndSettle();
    expect(find.textContaining('Usługa jest niedostępna.'), findsOneWidget);
    expect(find.text('Oczekiwanie na potwierdzenie połączenia…'), findsNothing);
    expect(api.notificationWrites, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'email enable prompts only for verification code from account email',
    (tester) async {
      final api = _DeliveryApi();
      api.notificationSettings.addAll({
        'emailAddress': 'account@example.com',
        'emailVerified': false,
        'channels': [
          {'id': 'email', 'configured': true, 'status': 'REQUIRES_PERMISSION'},
        ],
      });
      await _mount(
        tester,
        WorkspaceSettingsPage(
          api: api,
          accounts: _accounts,
          initialTab: 'Powiadomienia',
        ),
      );
      final card = find.byKey(const ValueKey('notification-card-email'));
      final enable = find.descendant(of: card, matching: find.text('Włącz'));
      await tester.ensureVisible(enable);
      await tester.tap(enable);
      await tester.pumpAndSettle();
      expect(api.calls, contains('POST /notifications/email/enable'));
      expect(find.text('Weryfikacja adresu e-mail'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.text('Dalej'));
      await tester.pumpAndSettle();
      expect(api.notificationWrites.last, {'code': '123456'});
      expect(
        find.descendant(of: card, matching: find.text('Wyłącz')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'email quick actions toggle verified delivery without asking for another address',
    (tester) async {
      final api = _DeliveryApi();
      api.notificationSettings.addAll({
        'emailVerified': true,
        'emailAddress': 'account@example.com',
        'channels': [
          {'id': 'email', 'configured': true, 'status': 'ENABLED'},
        ],
      });
      await _mount(
        tester,
        WorkspaceSettingsPage(
          api: api,
          accounts: _accounts,
          initialTab: 'Powiadomienia',
        ),
      );
      final card = find.byKey(const ValueKey('notification-card-email'));
      final disable = find.descendant(of: card, matching: find.text('Wyłącz'));
      await tester.ensureVisible(disable);
      await tester.tap(disable);
      await tester.pumpAndSettle();
      expect(api.notificationWrites.last, {
        'channels': {'email': false},
      });
      final testButton = find.descendant(
        of: card,
        matching: find.widgetWithText(OutlinedButton, 'Wyślij test'),
      );
      expect(tester.widget<OutlinedButton>(testButton).onPressed, isNull);
      await tester.tap(find.descendant(of: card, matching: find.text('Włącz')));
      await tester.pumpAndSettle();
      expect(api.notificationWrites.last, {
        'channels': {'email': true},
      });
      expect(tester.widget<OutlinedButton>(testButton).onPressed, isNotNull);
      expect(find.byType(TextField), findsNothing);
      expect(api.calls.any((call) => call.contains('/email/enable')), isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'notification categories each persist independent on and off preferences',
    (tester) async {
      final api = _DeliveryApi();
      await _mount(
        tester,
        WorkspaceSettingsPage(
          api: api,
          accounts: _accounts,
          initialTab: 'Powiadomienia',
        ),
      );
      for (final (id, label) in [
        ('critical', 'Krytyczne'),
        ('warnings', 'Ostrzeżenia'),
        ('information', 'Informacje'),
        ('reports', 'Raporty'),
      ]) {
        final toggle = find.widgetWithText(SwitchListTile, label);
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(api.notificationWrites.last, {
          'categories': {id: false},
        });
        expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(api.notificationWrites.last, {
          'categories': {id: true},
        });
        expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('agent dialog never starts work until explicit GitHub launch', (
    tester,
  ) async {
    final api = _DeliveryApi();
    final task = parseWorkspaceTask({
      'id': 'task',
      'title': 'Build app',
      'description': '',
      'status': 'TODO',
      'priority': 'NORMAL',
      'botId': 'bot',
      'teamId': 'team',
    });
    await _mount(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showWorkspaceAgent(
            context,
            api: api,
            task: task,
            onChanged: () {},
          ),
          child: const Text('Agent'),
        ),
      ),
    );
    await tester.tap(find.text('Agent'));
    await tester.pumpAndSettle();
    expect(api.calls, ['GET /workspace/tasks/task/agent-stage']);
    await tester.tap(find.text('Uruchom na GitHub'));
    await tester.pumpAndSettle();
    expect(api.calls, [
      'GET /workspace/tasks/task/agent-stage',
      'POST /workspace/tasks/task/agent-stage',
      'POST /stages/stage/start',
    ]);
    expect(find.text('GitHub: queued'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
