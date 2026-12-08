import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api.dart';
import '../workspace/workspace_data.dart';
import 'community_profile_tab.dart';

class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({required this.session, super.key});

  final Map<String, dynamic> session;

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _bioController = TextEditingController();
  final _avatarController = TextEditingController();
  String? _avatarValue;
  Uint8List? _avatarBytes;
  Map<String, dynamic>? _user;
  String? _error;
  String? _notice;
  String _achievementFilter = 'Wszystkie';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final rawUser = widget.session['user'];
    if (rawUser is! Map) {
      _error = 'Serwer nie zwrócił danych Twojego profilu.';
      return;
    }
    _user = Map<String, dynamic>.from(rawUser);
    _nameController.text = _stringValue(_user!['displayName']);
    _emailController.text = _stringValue(_user!['email']);
    _bioController.text = _stringValue(_user!['bio']);
    final avatar = _user!['avatarUrl'];
    if (avatar is String && avatar.isNotEmpty) {
      if (avatar.startsWith('data:image/')) {
        _avatarValue = avatar;
        _readAvatarDataUri(avatar);
      } else {
        _avatarValue = avatar;
        _avatarController.text = avatar;
      }
    }
  }

  String _stringValue(Object? value) => value is String ? value : '';

  void _readAvatarDataUri(String value) {
    final separator = value.indexOf(',');
    if (separator < 0) return;
    try {
      _avatarBytes = base64Decode(value.substring(separator + 1));
    } on FormatException {
      _avatarBytes = null;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _bioController.dispose();
    _avatarController.dispose();
    super.dispose();
  }

  String get _displayName {
    final name = _nameController.text.trim();
    if (name.isNotEmpty) return name;
    final login = _user?['identityLogin'];
    if (login is String && login.trim().isNotEmpty) return login.trim();
    return 'Twórca CCC';
  }

  int get _profileCompletion {
    final completed = [
      _nameController.text.trim().isNotEmpty,
      _emailController.text.trim().isNotEmpty,
      _bioController.text.trim().isNotEmpty,
      _avatarValue?.isNotEmpty == true,
    ].where((value) => value).length;
    return completed * 25;
  }

  int get _savedProfileCompletion {
    final user = _user;
    if (user == null) return 0;
    final completed = [
      user['displayName'] is String &&
          (user['displayName'] as String).trim().isNotEmpty,
      user['email'] is String && (user['email'] as String).trim().isNotEmpty,
      user['bio'] is String && (user['bio'] as String).trim().isNotEmpty,
      user['avatarUrl'] is String &&
          (user['avatarUrl'] as String).trim().isNotEmpty,
    ].where((value) => value).length;
    return completed * 25;
  }

  Future<void> _pickAvatar() async {
    setState(() {
      _error = null;
      _notice = null;
    });
    try {
      final files = await FilePicker.pickFiles(type: FileType.image);
      if (files.isEmpty) return;
      final file = files.first;
      final bytes = await file.readAsBytes();
      final extension = file.extension?.toLowerCase();
      final mimeType = switch (extension) {
        'png' => 'image/png',
        'jpg' || 'jpeg' => 'image/jpeg',
        'webp' => 'image/webp',
        _ => null,
      };
      if (mimeType == null || !_hasValidImageHeader(bytes, mimeType)) {
        throw const FormatException(
          'Wybierz prawidłowy plik PNG, JPG lub WebP.',
        );
      }
      if (bytes.length > 350 * 1024) {
        throw const FormatException('Awatar może mieć maksymalnie 350 KB.');
      }
      if (!mounted) return;
      setState(() {
        _avatarBytes = bytes;
        _avatarValue = 'data:$mimeType;base64,${base64Encode(bytes)}';
        _avatarController.clear();
        _notice = 'Awatar gotowy do zapisania.';
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  bool _hasValidImageHeader(List<int> bytes, String mimeType) {
    if (mimeType == 'image/png') {
      const signature = [137, 80, 78, 71, 13, 10, 26, 10];
      return bytes.length >= signature.length &&
          List.generate(signature.length, (index) => bytes[index]).join(',') ==
              signature.join(',');
    }
    if (mimeType == 'image/jpeg') {
      return bytes.length >= 3 &&
          bytes[0] == 0xff &&
          bytes[1] == 0xd8 &&
          bytes[2] == 0xff;
    }
    return bytes.length >= 12 &&
        ascii.decode(bytes.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
        ascii.decode(bytes.sublist(8, 12), allowInvalid: true) == 'WEBP';
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    final name = _nameController.text.trim();
    final email = _emailController.text.trim();
    final bio = _bioController.text.trim();
    final avatarUrl = _avatarValue;
    try {
      final response = await ref
          .read(apiClientProvider)
          .request(
            '/profile',
            method: 'PATCH',
            data: {
              'displayName': name,
              'email': email,
              'bio': bio,
              'avatarUrl': avatarUrl ?? '',
            },
          );
      final savedUser = response['user'];
      if (savedUser is! Map ||
          savedUser['displayName'] != name ||
          savedUser['email'] != email.toLowerCase() ||
          savedUser['bio'] != bio ||
          savedUser['avatarUrl'] != avatarUrl) {
        throw const ApiException(
          'INVALID_PROFILE_RESPONSE',
          'Serwer nie potwierdził zapisania wszystkich danych profilu.',
        );
      }
      if (mounted) {
        setState(() {
          _user = Map<String, dynamic>.from(savedUser);
          _notice = 'Profil został zaktualizowany.';
        });
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _clearAvatar() {
    setState(() {
      _avatarValue = null;
      _avatarBytes = null;
      _avatarController.clear();
      _notice = 'Awatar zostanie usunięty po zapisaniu profilu.';
      _error = null;
    });
  }

  ImageProvider<Object>? get _avatarImage {
    final bytes = _avatarBytes;
    if (bytes != null) return MemoryImage(bytes);
    final value = _avatarValue;
    if (value != null && value.startsWith('https://')) {
      return NetworkImage(value);
    }
    final login = _user?['identityLogin'];
    if (login is String && login.trim().isNotEmpty) {
      return NetworkImage(
        'https://github.com/${Uri.encodeComponent(login.trim())}.png',
      );
    }
    return null;
  }

  Widget _avatar({double radius = 44}) {
    final image = _avatarImage;
    final size = radius * 2;
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: image == null
            ? _avatarFallback(radius)
            : Image(
                image: image,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) =>
                    _avatarFallback(radius),
              ),
      ),
    );
  }

  Widget _avatarFallback(double radius) => CircleAvatar(
    radius: radius,
    backgroundColor: Theme.of(context).colorScheme.primaryContainer,
    child: Text(
      _displayName.characters.first.toUpperCase(),
      style: TextStyle(fontSize: radius * .75, fontWeight: FontWeight.w700),
    ),
  );

  Widget _profileField({
    required String label,
    required TextEditingController controller,
    required String? Function(String?)? validator,
    String? hint,
    int maxLength = 80,
    int maxLines = 1,
    TextInputType? keyboardType,
    String? helperText,
    ValueChanged<String>? onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      controller: controller,
      validator: validator,
      maxLength: maxLength,
      maxLines: maxLines,
      keyboardType: keyboardType,
      onChanged: (value) {
        onChanged?.call(value);
        setState(() {});
      },
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helperText,
        alignLabelWithHint: maxLines > 1,
        counterText: maxLines > 1 ? null : '',
      ),
    ),
  );

  Widget _creatorPreview(BuildContext context) {
    final theme = Theme.of(context);
    final githubLogin = _user?['identityLogin'];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              theme.colorScheme.primaryContainer.withValues(alpha: .8),
              theme.colorScheme.surface,
              theme.colorScheme.tertiaryContainer.withValues(alpha: .4),
            ],
          ),
        ),
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'KARTA TWÓRCY CCC',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
                const Chip(
                  avatar: Icon(Icons.lock_outline, size: 15),
                  label: Text('Prywatny podgląd'),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 26),
            Row(
              children: [
                _avatar(radius: 38),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge,
                      ),
                      if (githubLogin is String && githubLogin.isNotEmpty)
                        Text('@$githubLogin', style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              _bioController.text.trim().isEmpty
                  ? 'Dodaj kilka słów o sobie i o tym, co tworzysz z CCC.'
                  : _bioController.text.trim(),
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
            ),
            const SizedBox(height: 22),
            const Divider(),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  Icons.rocket_launch_outlined,
                  size: 18,
                  color: theme.colorScheme.secondary,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Twoje projekty CCC pojawią się tu w centrum społeczności.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _communityCard(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.diversity_3_outlined,
                  color: theme.colorScheme.secondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Centrum społeczności',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const Chip(label: Text('Podgląd')),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Pokaż projekty CCC, uzupełnij wizytówkę twórcy i poznaj '
              'społeczność. Twój nick, opis oraz awatar są pobierane z profilu.',
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: const [
                _CommunityTag(
                  icon: Icons.widgets_outlined,
                  label: 'Portfolio produktów',
                ),
                _CommunityTag(
                  icon: Icons.thumb_up_alt_outlined,
                  label: 'Opinie społeczności',
                ),
                _CommunityTag(
                  icon: Icons.link_rounded,
                  label: 'Udostępniane wizytówki',
                ),
              ],
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: () => context.go('/workspace?tab=community'),
                icon: const Icon(Icons.diversity_3_outlined),
                label: const Text('Otwórz Community'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<WorkspaceTask> _allTasks(WorkspaceData data) {
    final tasks = <String, WorkspaceTask>{};
    for (final project in data.projects) {
      for (final task in project.tasks) {
        tasks[task.id] = task;
      }
    }
    for (final team in data.teams) {
      for (final task in team.tasks) {
        tasks[task.id] = task;
      }
    }
    return tasks.values.toList(growable: false);
  }

  Widget _workspaceTab(
    AsyncValue<WorkspaceData> workspace,
    Widget Function(WorkspaceData data) builder,
  ) => workspace.when(
    data: builder,
    error: (error, stackTrace) => ListView(
      padding: const EdgeInsets.all(20),
      children: [
        _MessageBanner(
          icon: Icons.cloud_off_outlined,
          message: 'Nie udało się wczytać danych workspace: $error',
          color: Theme.of(context).colorScheme.error,
        ),
        const SizedBox(height: 12),
        Center(
          child: OutlinedButton.icon(
            onPressed: () => ref.invalidate(workspaceDataProvider),
            icon: const Icon(Icons.refresh),
            label: const Text('Spróbuj ponownie'),
          ),
        ),
      ],
    ),
    loading: () => const Center(child: CircularProgressIndicator()),
  );

  Widget _profileTab(String joinedLabel) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 36),
    children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'TWOJE MIEJSCE W CCC',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.4,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Zbuduj swój profil twórcy',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              Text(
                'Ustaw nick, opowiedz o sobie i przygotuj wizytówkę na przyszłe '
                'centrum społeczności CCC.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: Chip(
                  avatar: Icon(
                    _user?['role'] == 'ADMIN'
                        ? Icons.admin_panel_settings_outlined
                        : Icons.person_outline,
                    size: 18,
                  ),
                  label: Text(
                    _user?['role'] == 'ADMIN'
                        ? 'Rola konta: Admin'
                        : 'Rola konta: Użytkownik',
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                _MessageBanner(
                  icon: Icons.error_outline,
                  message: _error!,
                  color: Theme.of(context).colorScheme.error,
                ),
              ],
              if (_notice != null) ...[
                const SizedBox(height: 16),
                _MessageBanner(
                  icon: Icons.check_circle_outline,
                  message: _notice!,
                  color: Theme.of(context).colorScheme.secondary,
                ),
              ],
              const SizedBox(height: 22),
              LayoutBuilder(
                builder: (context, constraints) {
                  final editCard = _editCard(context, joinedLabel);
                  final previewColumn = Column(
                    children: [
                      _creatorPreview(context),
                      const SizedBox(height: 14),
                      _communityCard(context),
                    ],
                  );
                  if (constraints.maxWidth < 820) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        editCard,
                        const SizedBox(height: 16),
                        previewColumn,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 6, child: editCard),
                      const SizedBox(width: 18),
                      Expanded(flex: 5, child: previewColumn),
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),
              _completionCard(context, _profileCompletion / 100),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _portfolioTab(WorkspaceData data) {
    final theme = Theme.of(context);
    final tasks = _allTasks(data);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1060),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('PORTFOLIO', style: _eyebrow(theme)),
                const SizedBox(height: 8),
                Text(
                  'Projekty, które tworzysz',
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  'Prywatny przegląd projektów z workspace. Gdy uruchomimy '
                  'centrum społeczności, tutaj wybierzesz produkty do pokazania.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _PortfolioStat(
                      icon: Icons.folder_copy_outlined,
                      label: 'Projekty',
                      value: '${data.projects.length}',
                    ),
                    _PortfolioStat(
                      icon: Icons.task_alt_outlined,
                      label: 'Zadania',
                      value: '${tasks.length}',
                    ),
                    _PortfolioStat(
                      icon: Icons.description_outlined,
                      label: 'Dokumenty',
                      value:
                          '${data.projects.fold<int>(0, (total, project) => total + project.documents.length)}',
                    ),
                    _PortfolioStat(
                      icon: Icons.groups_outlined,
                      label: 'Zespoły',
                      value: '${data.teams.length}',
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (data.projects.isEmpty)
                  _EmptyPortfolio(
                    onOpenWorkspace: () => context.go('/workspace'),
                  )
                else
                  for (final project in data.projects)
                    _ProjectShowcaseCard(project: project),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _impactTab(WorkspaceData data) {
    final theme = Theme.of(context);
    final tasks = _allTasks(data);
    final completed = tasks.where((task) => task.status == 'COMPLETED').length;
    final inProgress = tasks
        .where((task) => task.status == 'IN_PROGRESS')
        .length;
    final blocked = tasks.where((task) => task.status == 'BLOCKED').length;
    final todo = tasks.where((task) => task.status == 'TODO').length;
    final members = data.teams.fold<int>(
      0,
      (total, team) => total + team.members.length,
    );
    final totalSteps = tasks.length;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1060),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('ŚLAD TWÓRCY', style: _eyebrow(theme)),
                const SizedBox(height: 8),
                Text(
                  'Twoja praca w liczbach',
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  'Prywatne statystyki obliczone z Twoich rzeczywistych projektów, '
                  'zespołów i zadań w CCC.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _ImpactMetric(
                      icon: Icons.folder_special_outlined,
                      label: 'Projekty',
                      value: '${data.projects.length}',
                      detail: 'własne przestrzenie pracy',
                      color: theme.colorScheme.primary,
                    ),
                    _ImpactMetric(
                      icon: Icons.groups_2_outlined,
                      label: 'Zespoły AI',
                      value: '${data.teams.length}',
                      detail: '$members połączonych członków',
                      color: theme.colorScheme.secondary,
                    ),
                    _ImpactMetric(
                      icon: Icons.task_alt_outlined,
                      label: 'Ukończone',
                      value: '$completed',
                      detail: 'z ${tasks.length} zadań',
                      color: Colors.green,
                    ),
                    _ImpactMetric(
                      icon: Icons.auto_awesome_mosaic_outlined,
                      label: 'Role i boty',
                      value: '${data.roles.length}',
                      detail: 'własnych definicji ról',
                      color: Colors.deepPurpleAccent,
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Puls projektów',
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Stan wszystkich unikalnych zadań; połączone zadania '
                          'nie są liczone podwójnie.',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 20),
                        _TaskStatusBar(
                          total: totalSteps,
                          completed: completed,
                          inProgress: inProgress,
                          blocked: blocked,
                          todo: todo,
                        ),
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 18,
                          runSpacing: 10,
                          children: [
                            _LegendDot(
                              label: 'Ukończone · $completed',
                              color: Colors.green,
                            ),
                            _LegendDot(
                              label: 'W toku · $inProgress',
                              color: theme.colorScheme.primary,
                            ),
                            _LegendDot(
                              label: 'Oczekujące · $todo',
                              color: theme.colorScheme.outline,
                            ),
                            _LegendDot(
                              label: 'Zablokowane · $blocked',
                              color: theme.colorScheme.error,
                            ),
                          ],
                        ),
                        if (tasks.isEmpty) ...[
                          const SizedBox(height: 16),
                          const Text(
                            'Gdy dodasz pierwsze zadanie do projektu, zobaczysz tu jego postęp.',
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        Icon(
                          Icons.insights_outlined,
                          size: 30,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Twórczy kierunek',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                completed > 0
                                    ? 'Dowożenie: masz już $completed ukończonych zadań. '
                                          'Każdy zakończony etap buduje historię Twoich produktów.'
                                    : data.projects.isNotEmpty
                                    ? 'Eksplorowanie: projekty już czekają. '
                                          'Dodaj zadania, aby zobaczyć, jak rośnie ich realizacja.'
                                    : 'Początek drogi: utwórz pierwszy projekt i zbuduj '
                                          'w CCC własny sposób pracy.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  height: 1.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _achievementsTab(WorkspaceData data) {
    final theme = Theme.of(context);
    final tasks = _allTasks(data);
    final completed = tasks.where((task) => task.status == 'COMPLETED').length;
    final documentCount = data.projects.fold<int>(
      0,
      (total, project) => total + project.documents.length,
    );
    final repositoryProjects = data.projects
        .where((project) => project.repository?.trim().isNotEmpty == true)
        .length;
    final teammates = data.teams.fold<int>(
      0,
      (total, team) => total + team.members.length,
    );
    final achievements = <_CreatorAchievement>[
      ..._achievementTrack(
        category: 'Projekty',
        title: 'Kolekcjoner pomysłów',
        description: 'Twórz projekty i rozwijaj własne portfolio.',
        icon: Icons.rocket_launch_outlined,
        progress: data.projects.length,
        targets: const [1, 3, 5, 10, 25],
      ),
      ..._achievementTrack(
        category: 'Zadania',
        title: 'Mistrz dowożenia',
        description: 'Doprowadzaj zadania do statusu ukończone.',
        icon: Icons.task_alt_outlined,
        progress: completed,
        targets: const [1, 5, 10, 25, 50, 100],
      ),
      ..._achievementTrack(
        category: 'Zespoły AI',
        title: 'Dowódca zespołów',
        description: 'Buduj zespoły i rozwijaj współpracę agentów.',
        icon: Icons.groups_2_outlined,
        progress: data.teams.length,
        targets: const [1, 3, 5, 10, 25],
      ),
      ..._achievementTrack(
        category: 'Dokumentacja',
        title: 'Strażnik wiedzy',
        description: 'Dodawaj dokumenty do swoich projektów.',
        icon: Icons.auto_stories_outlined,
        progress: documentCount,
        targets: const [1, 3, 5, 10, 25],
      ),
      ..._achievementTrack(
        category: 'Role i boty',
        title: 'Kuźnia ról',
        description: 'Projektuj własne role i definicje botów.',
        icon: Icons.smart_toy_outlined,
        progress: data.roles.length,
        targets: const [1, 3, 5, 10, 25],
      ),
      ..._achievementTrack(
        category: 'GitHub',
        title: 'Most do kodu',
        description: 'Połącz projekty CCC z repozytoriami GitHub.',
        icon: Icons.hub_outlined,
        progress: repositoryProjects,
        targets: const [1, 3, 5, 10],
      ),
      ..._achievementTrack(
        category: 'Współpraca',
        title: 'Animator współpracy',
        description: 'Rozwijaj zespoły, dodając do nich członków.',
        icon: Icons.diversity_3_outlined,
        progress: teammates,
        targets: const [1, 5, 10, 25, 50],
      ),
      ..._achievementTrack(
        category: 'Profil twórcy',
        title: 'Gotowy na społeczność',
        description: 'Uzupełniaj zapisane elementy swojej wizytówki.',
        icon: Icons.account_box_outlined,
        progress: _savedProfileCompletion ~/ 25,
        targets: const [1, 2, 3, 4],
      ),
    ];
    final unlocked = achievements
        .where((achievement) => achievement.isUnlocked)
        .length;
    final visible = achievements.where((achievement) {
      return switch (_achievementFilter) {
        'Zdobyte' => achievement.isUnlocked,
        'Do zdobycia' => !achievement.isUnlocked,
        _ => true,
      };
    }).toList();
    final categories = visible
        .map((achievement) => achievement.category)
        .toSet();
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1060),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('TWOJE KAMIENIE MILOWE', style: _eyebrow(theme)),
                const SizedBox(height: 8),
                Text(
                  'Osiągnięcia, które coś znaczą',
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  '39 poziomów w 8 ścieżkach. Każda odznaka odblokowuje się '
                  'automatycznie za rzeczywiste działania w CCC.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Row(
                      children: [
                        Icon(
                          Icons.workspace_premium_outlined,
                          size: 32,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$unlocked z ${achievements.length} poziomów zdobytych',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 5),
                              LinearProgressIndicator(
                                value: unlocked / achievements.length,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final filter in const [
                      'Wszystkie',
                      'Do zdobycia',
                      'Zdobyte',
                    ])
                      FilterChip(
                        label: Text(filter),
                        selected: _achievementFilter == filter,
                        onSelected: (_) =>
                            setState(() => _achievementFilter = filter),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final category in const [
                  'Projekty',
                  'Zadania',
                  'Zespoły AI',
                  'Dokumentacja',
                  'Role i boty',
                  'GitHub',
                  'Współpraca',
                  'Profil twórcy',
                ])
                  if (categories.contains(category)) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(2, 16, 2, 8),
                      child: Row(
                        children: [
                          Text(category, style: theme.textTheme.titleMedium),
                          const SizedBox(width: 8),
                          Text(
                            '${achievements.where((item) => item.category == category && item.isUnlocked).length}/'
                            '${achievements.where((item) => item.category == category).length}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    for (final achievement in visible.where(
                      (item) => item.category == category,
                    ))
                      _AchievementCard(achievement: achievement),
                  ],
                if (visible.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        _achievementFilter == 'Zdobyte'
                            ? 'Jeszcze żadna odznaka nie jest zdobyta. Każda ścieżka zaczyna się od pierwszego kroku!'
                            : 'Gratulacje — zdobyłeś już wszystkie dostępne poziomy!',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<_CreatorAchievement> _achievementTrack({
    required String category,
    required String title,
    required String description,
    required IconData icon,
    required int progress,
    required List<int> targets,
  }) {
    const tiers = ['Brąz', 'Srebro', 'Złoto', 'Platyna', 'Diament', 'Legenda'];
    const tierColors = [
      Color(0xFFCD7F32),
      Color(0xFF9AA4B2),
      Color(0xFFE0B422),
      Color(0xFF68C7D5),
      Color(0xFF7C8CFF),
      Color(0xFFCA78FF),
    ];
    return [
      for (var index = 0; index < targets.length; index++)
        _CreatorAchievement(
          category: category,
          icon: icon,
          title: title,
          tier: '${tiers[index]} · poziom ${index + 1}',
          description: description,
          progress: progress,
          target: targets[index],
          color: tierColors[index],
        ),
    ];
  }

  TextStyle? _eyebrow(ThemeData theme) => theme.textTheme.labelMedium?.copyWith(
    color: theme.colorScheme.primary,
    fontWeight: FontWeight.w800,
    letterSpacing: 1.3,
  );

  @override
  Widget build(BuildContext context) {
    final user = _user;
    final workspace = ref.watch(workspaceDataProvider);
    final createdAt = user?['createdAt'];
    final joinedLabel = createdAt is String
        ? createdAt.substring(0, createdAt.length < 10 ? createdAt.length : 10)
        : 'Twoje konto CCC';

    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Wróć do workspace',
            onPressed: () => context.go('/workspace'),
            icon: const Icon(Icons.arrow_back),
          ),
          title: const Text('Mój profil'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: MediaQuery.sizeOf(context).width < 440
                  ? IconButton(
                      tooltip: _saving
                          ? 'Zapisywanie profilu'
                          : 'Zapisz profil',
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                    )
                  : FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                      label: Text(_saving ? 'Zapisywanie' : 'Zapisz profil'),
                    ),
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: const [
              Tab(icon: Icon(Icons.person_outline), text: 'Profil'),
              Tab(
                icon: Icon(Icons.auto_awesome_mosaic_outlined),
                text: 'Portfolio',
              ),
              Tab(icon: Icon(Icons.insights_outlined), text: 'Ślad twórcy'),
              Tab(
                icon: Icon(Icons.workspace_premium_outlined),
                text: 'Osiągnięcia',
              ),
              Tab(icon: Icon(Icons.people_outline), text: 'Community'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _profileTab(joinedLabel),
            _workspaceTab(workspace, _portfolioTab),
            _workspaceTab(workspace, _impactTab),
            _workspaceTab(workspace, _achievementsTab),
            CommunityProfileTab(
              api: ref.read(apiClientProvider),
              userId: '${user?['id'] ?? ''}',
            ),
          ],
        ),
      ),
    );
  }

  Widget _editCard(BuildContext context, String joinedLabel) {
    final theme = Theme.of(context);
    final identityLogin = _user?['identityLogin'];
    final githubAccounts = widget.session['githubAccounts'];
    final linkedAccounts = githubAccounts is List ? githubAccounts.length : 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Dane profilu', style: theme.textTheme.titleLarge),
              const SizedBox(height: 5),
              Text(
                'Te informacje pomagają innym poznać Ciebie i Twoje projekty.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  _avatar(radius: 38),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Zdjęcie profilowe',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'PNG, JPG lub WebP · maks. 350 KB',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _saving ? null : _pickAvatar,
                              icon: const Icon(Icons.add_a_photo_outlined),
                              label: const Text('Wybierz zdjęcie'),
                            ),
                            if (_avatarValue != null)
                              TextButton(
                                onPressed: _saving ? null : _clearAvatar,
                                child: const Text('Usuń'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _profileField(
                label: 'Nick',
                controller: _nameController,
                hint: 'Jak mamy się do Ciebie zwracać?',
                maxLength: 80,
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Wpisz nick wyświetlany w CCC.'
                    : null,
              ),
              _profileField(
                label: 'Adres e-mail',
                controller: _emailController,
                hint: 'ty@przyklad.pl',
                maxLength: 254,
                keyboardType: TextInputType.emailAddress,
                helperText: 'Nowy adres będzie używany przy logowaniu.',
                validator: (value) {
                  final email = value?.trim() ?? '';
                  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
                    return 'Wpisz prawidłowy adres e-mail.';
                  }
                  return null;
                },
              ),
              _profileField(
                label: 'O Tobie',
                controller: _bioController,
                hint: 'Co tworzysz? Nad czym teraz pracujesz?',
                maxLength: 320,
                maxLines: 4,
                validator: (_) => null,
              ),
              _profileField(
                label: 'Link do awatara',
                controller: _avatarController,
                hint: 'https://...',
                maxLength: 2048,
                keyboardType: TextInputType.url,
                helperText: 'Możesz wkleić link HTTPS zamiast przesyłać plik.',
                onChanged: (value) {
                  _avatarValue = value.trim().isEmpty ? null : value.trim();
                  _avatarBytes = null;
                },
                validator: (value) {
                  final url = value?.trim() ?? '';
                  if (url.isEmpty) return null;
                  final parsed = Uri.tryParse(url);
                  if (parsed == null ||
                      parsed.scheme != 'https' ||
                      parsed.host.isEmpty) {
                    return 'Podaj bezpieczny link HTTPS.';
                  }
                  return null;
                },
              ),
              const Divider(height: 30),
              Row(
                children: [
                  const Icon(Icons.alternate_email, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      identityLogin is String && identityLogin.isNotEmpty
                          ? 'Połączony GitHub: @$identityLogin'
                          : 'Konto GitHub nie jest połączone',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  Text(
                    '$joinedLabel · ${linkedAccounts == 1 ? '1 konto GitHub' : '$linkedAccounts kont GitHub'}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _completionCard(BuildContext context, double progress) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              height: 44,
              child: CircularProgressIndicator(
                value: progress,
                strokeWidth: 4,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
              ),
            ),
            const SizedBox(width: 15),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Twój profil jest uzupełniony w $_profileCompletion%',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Dodaj nick, e-mail, krótki opis i awatar, aby przygotować '
                    'kompletną wizytówkę.',
                    style: theme.textTheme.bodySmall,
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

class _PortfolioStat extends StatelessWidget {
  const _PortfolioStat({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 150,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(icon, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(value, style: theme.textTheme.titleLarge),
                    Text(label, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProjectShowcaseCard extends StatelessWidget {
  const _ProjectShowcaseCard({required this.project});

  final WorkspaceProject project;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = project.tasks.length;
    final completed = project.tasks
        .where((task) => task.status == 'COMPLETED')
        .length;
    final inProgress = project.tasks
        .where((task) => task.status == 'IN_PROGRESS')
        .length;
    final description = project.description.trim().isNotEmpty
        ? project.description.trim()
        : project.brief.trim().isNotEmpty
        ? project.brief.trim()
        : 'Dodaj opis projektu w workspace, aby przygotować jego wizytówkę.';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.rocket_launch_outlined,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    project.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const Chip(
                  avatar: Icon(Icons.lock_outline, size: 15),
                  label: Text('Prywatny'),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(description, style: theme.textTheme.bodyMedium),
            if (project.repository != null &&
                project.repository!.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    Icons.code_rounded,
                    size: 17,
                    color: theme.colorScheme.secondary,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      project.repository!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            if (total > 0) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$completed z $total zadań ukończonych',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  if (inProgress > 0)
                    Text(
                      '$inProgress w toku',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: completed / total),
              const SizedBox(height: 14),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _MiniFact(icon: Icons.task_alt_outlined, label: '$total zadań'),
                _MiniFact(
                  icon: Icons.description_outlined,
                  label:
                      '${project.documents.length} ${project.documents.length == 1 ? 'dokument' : 'dokumentów'}',
                ),
                _MiniFact(
                  icon: Icons.attach_file_rounded,
                  label: '${project.files.length} plików',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniFact extends StatelessWidget {
  const _MiniFact({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Chip(
    avatar: Icon(icon, size: 15),
    label: Text(label),
    visualDensity: VisualDensity.compact,
  );
}

class _EmptyPortfolio extends StatelessWidget {
  const _EmptyPortfolio({required this.onOpenWorkspace});

  final VoidCallback onOpenWorkspace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          children: [
            Icon(
              Icons.lightbulb_outline_rounded,
              size: 42,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text('Czas na pierwszy projekt', style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            const Text(
              'Utwórz projekt w workspace, a pojawi się tutaj jako część '
              'Twojego prywatnego portfolio.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onOpenWorkspace,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Otwórz workspace'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImpactMetric extends StatelessWidget {
  const _ImpactMetric({
    required this.icon,
    required this.label,
    required this.value,
    required this.detail,
    required this.color,
  });

  final IconData icon;
  final String label;
  final String value;
  final String detail;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 238,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color),
              const SizedBox(height: 12),
              Text(value, style: theme.textTheme.headlineMedium),
              Text(label, style: theme.textTheme.titleSmall),
              const SizedBox(height: 3),
              Text(detail, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

class _TaskStatusBar extends StatelessWidget {
  const _TaskStatusBar({
    required this.total,
    required this.completed,
    required this.inProgress,
    required this.blocked,
    required this.todo,
  });

  final int total;
  final int completed;
  final int inProgress;
  final int blocked;
  final int todo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (total == 0) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: const ColoredBox(
          color: Colors.black12,
          child: SizedBox(height: 14),
        ),
      );
    }
    final segments = <(int, Color)>[
      (completed, Colors.green),
      (inProgress, theme.colorScheme.primary),
      (todo, theme.colorScheme.outline),
      (blocked, theme.colorScheme.error),
    ].where((segment) => segment.$1 > 0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        height: 14,
        child: Row(
          children: [
            for (final segment in segments)
              Expanded(
                flex: segment.$1,
                child: ColoredBox(color: segment.$2),
              ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

class _CreatorAchievement {
  const _CreatorAchievement({
    required this.category,
    required this.icon,
    required this.title,
    required this.tier,
    required this.description,
    required this.progress,
    required this.target,
    required this.color,
  });

  final String category;
  final IconData icon;
  final String title;
  final String tier;
  final String description;
  final int progress;
  final int target;
  final Color color;

  bool get isUnlocked => progress >= target;
  double get fraction => (progress / target).clamp(0, 1).toDouble();
}

class _AchievementCard extends StatelessWidget {
  const _AchievementCard({required this.achievement});

  final _CreatorAchievement achievement;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unlocked = achievement.isUnlocked;
    final count = achievement.progress > achievement.target
        ? achievement.target
        : achievement.progress;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: (unlocked ? achievement.color : theme.disabledColor)
                    .withValues(alpha: .13),
                shape: BoxShape.circle,
              ),
              child: Icon(
                unlocked ? achievement.icon : Icons.lock_outline,
                color: unlocked ? achievement.color : theme.disabledColor,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          achievement.title,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      Text(
                        achievement.tier,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: unlocked
                              ? achievement.color
                              : theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    achievement.description,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: achievement.fraction,
                    color: unlocked ? achievement.color : null,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              unlocked ? 'Odblokowana' : '$count/${achievement.target}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: unlocked ? achievement.color : theme.disabledColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CommunityTag extends StatelessWidget {
  const _CommunityTag({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Chip(
    avatar: Icon(icon, size: 16),
    label: Text(label),
    visualDensity: VisualDensity.compact,
  );
}

class _MessageBanner extends StatelessWidget {
  const _MessageBanner({
    required this.icon,
    required this.message,
    required this.color,
  });

  final IconData icon;
  final String message;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: color.withValues(alpha: .4)),
    ),
    child: Row(
      children: [
        Icon(icon, color: color),
        const SizedBox(width: 10),
        Expanded(child: Text(message)),
      ],
    ),
  );
}
