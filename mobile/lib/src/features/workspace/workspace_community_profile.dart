import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

class WorkspaceCommunityMemberProfile {
  const WorkspaceCommunityMemberProfile({
    required this.name,
    required this.initials,
    required this.color,
    required this.bio,
    required this.specialties,
    required this.projectNames,
    this.publications = const [],
    this.listings = const [],
    this.listingTitles = const [],
    this.savedProjectNames = const [],
    this.savedProjects = const [],
    this.cccBadges = const [],
    this.communityBadges = const [],
    this.avatarUrl,
    this.portfolioUrl,
    this.githubUrl,
    this.websiteUrl,
    this.interests = const [],
    this.availability,
    this.contactNote,
    this.isAdmin = false,
    this.isCurrentUser = false,
    this.followers = 0,
    this.following = 0,
    this.isFollowing = false,
    this.ratingAverage = 0,
    this.ratingCount = 0,
    this.downloads = 0,
    this.commentCount = 0,
    this.joined = '2026',
  });

  final String name;
  final String initials;
  final Color color;
  final String bio;
  final List<String> specialties;
  final List<String> projectNames;
  final List<Map<String, dynamic>> publications;
  final List<Map<String, dynamic>> listings;
  final List<String> listingTitles;
  final List<String> savedProjectNames;
  final List<Map<String, dynamic>> savedProjects;
  final List<String> cccBadges;
  final List<String> communityBadges;
  final String? avatarUrl;
  final String? portfolioUrl;
  final String? githubUrl;
  final String? websiteUrl;
  final List<String> interests;
  final String? availability;
  final String? contactNote;
  final bool isAdmin;
  final bool isCurrentUser;
  final int followers;
  final int following;
  final bool isFollowing;
  final double ratingAverage;
  final int ratingCount;
  final int downloads;
  final int commentCount;
  final String joined;
}

class WorkspaceCommunityProfileDialog extends StatefulWidget {
  const WorkspaceCommunityProfileDialog({
    required this.profile,
    required this.onMessage,
    required this.onOpenOwnProfile,
    required this.onOpenLink,
    this.onOpenMessages,
    this.unreadMessages,
    this.onFollowChanged,
    super.key,
  });

  final WorkspaceCommunityMemberProfile profile;
  final VoidCallback onMessage;
  final VoidCallback? onOpenOwnProfile;
  final ValueChanged<String> onOpenLink;
  final VoidCallback? onOpenMessages;
  final ValueNotifier<int>? unreadMessages;

  /// Persists a follow change and returns the new follower count.
  final Future<int?> Function(bool following)? onFollowChanged;

  @override
  State<WorkspaceCommunityProfileDialog> createState() =>
      _WorkspaceCommunityProfileDialogState();
}

class _WorkspaceCommunityProfileDialogState
    extends State<WorkspaceCommunityProfileDialog> {
  late bool _following = widget.profile.isFollowing;
  late int _followers = widget.profile.followers;
  bool _savingFollow = false;

  Future<void> _toggleFollow() async {
    final following = !_following;
    final previous = (_following, _followers);
    setState(() {
      _following = following;
      _followers = following
          ? _followers + 1
          : (_followers > 0 ? _followers - 1 : 0);
    });
    final persist = widget.onFollowChanged;
    if (persist == null) return;
    setState(() => _savingFollow = true);
    try {
      final followers = await persist(following);
      if (!mounted) return;
      setState(() {
        if (followers != null) _followers = followers;
        _savingFollow = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _following = previous.$1;
        _followers = previous.$2;
        _savingFollow = false;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Nie udało się zapisać obserwowania.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final size = MediaQuery.sizeOf(context);
    final followers = _followers;
    return Dialog.fullscreen(
      key: const ValueKey('community-profile-dialog'),
      backgroundColor: const Color(0xff111c30),
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: DefaultTabController(
          length: 7,
          child: SafeArea(
            child: Column(
              children: [
                _profileHeader(context, profile, followers),
                Material(
                  color: const Color(0xff17243a),
                  child: TabBar(
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    indicatorColor: const Color(0xffa99aff),
                    labelColor: Colors.white,
                    unselectedLabelColor: const Color(0xffaebbd0),
                    tabs: const [
                      Tab(
                        icon: Icon(Icons.dashboard_outlined),
                        text: 'Przegląd',
                      ),
                      Tab(
                        icon: Icon(Icons.rocket_launch_outlined),
                        text: 'Projekty',
                      ),
                      Tab(
                        icon: Icon(Icons.campaign_outlined),
                        text: 'Ogłoszenia',
                      ),
                      Tab(
                        icon: Icon(Icons.military_tech_outlined),
                        text: 'Odznaczenia',
                      ),
                      Tab(
                        icon: Icon(Icons.insights_outlined),
                        text: 'Statystyki',
                      ),
                      Tab(icon: Icon(Icons.person_outline), text: 'O mnie'),
                      Tab(icon: Icon(Icons.bookmark_border), text: 'Zapisane'),
                    ],
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      _tabPage(_overview(profile, followers)),
                      _tabPage(_publicationList(profile)),
                      _tabPage(_listingList(profile)),
                      _tabPage(_badgeList(profile)),
                      _tabPage(_statistics(profile, followers)),
                      _tabPage(_about(profile)),
                      _tabPage(_savedList(profile)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _profileHeader(
    BuildContext context,
    WorkspaceCommunityMemberProfile profile,
    int followers,
  ) => Container(
    padding: const EdgeInsets.fromLTRB(20, 10, 12, 16),
    decoration: const BoxDecoration(
      gradient: LinearGradient(colors: [Color(0xff25234f), Color(0xff14263a)]),
      border: Border(bottom: BorderSide(color: Color(0xff344665))),
    ),
    child: Column(
      children: [
        Align(
          alignment: Alignment.topRight,
          child: IconButton(
            tooltip: 'Zamknij profil',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ),
        Row(
          children: [
            _ProfileAvatar(
              initials: profile.initials,
              color: profile.color,
              avatarUrl: profile.avatarUrl,
              isAdmin: profile.isAdmin,
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (profile.isAdmin)
                        const _ProfileBadge(
                          label: 'ADMIN CCC',
                          color: Color(0xffff5d6b),
                        ),
                      if (profile.isAdmin)
                        CommunityAnimatedAdminName(profile.name)
                      else
                        Text(
                          profile.name,
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Członek od ${profile.joined}',
                    style: const TextStyle(color: Color(0xffaebbd0)),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      _ProfileStat(
                        value: '${profile.projectNames.length}',
                        label: 'projektów',
                      ),
                      _ProfileStat(
                        value: '${profile.listingTitles.length}',
                        label: 'ogłoszeń',
                      ),
                      _ProfileStat(value: '$followers', label: 'obserwujących'),
                      _ProfileStat(
                        value: '${profile.downloads}',
                        label: 'pobrań',
                      ),
                      _ProfileStat(
                        value: '${profile.commentCount}',
                        label: 'komentarzy',
                      ),
                      _ProfileStat(
                        value: '${profile.ratingAverage.toStringAsFixed(1)} ★',
                        label: '${profile.ratingCount} ocen',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: _profileActions(profile),
        ),
      ],
    ),
  );

  Widget _tabPage(Widget child) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: child,
      ),
    ),
  );

  Widget _overview(
    WorkspaceCommunityMemberProfile profile,
    int followers,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Witaj na profilu ${profile.name}',
        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      Text(
        profile.bio,
        style: const TextStyle(color: Color(0xffc5cedd), height: 1.5),
      ),
      const SizedBox(height: 20),
      _ProfileActivityChart(profile: profile, followers: followers),
      const SizedBox(height: 20),
      _sectionCard('Ostatnia aktywność', [
        _metricTile(
          Icons.rocket_launch_outlined,
          'Opublikowane projekty',
          '${profile.projectNames.length}',
        ),
        _metricTile(
          Icons.campaign_outlined,
          'Aktywne ogłoszenia',
          '${profile.listingTitles.length}',
        ),
        _metricTile(
          Icons.star_outline,
          'Średnia ocen',
          '${profile.ratingAverage.toStringAsFixed(1)} / 5 · ${profile.ratingCount} ocen',
        ),
        _metricTile(
          Icons.download_outlined,
          'Pobrania projektów',
          '${profile.downloads}',
        ),
      ]),
      if (profile.specialties.isNotEmpty) ...[
        const SizedBox(height: 20),
        _sectionCard('Specjalizacje', [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in profile.specialties)
                _ProfileBadge(label: item, color: const Color(0xffa99aff)),
            ],
          ),
        ]),
      ],
    ],
  );

  Widget _publicationList(WorkspaceCommunityMemberProfile profile) {
    if (profile.publications.isEmpty) {
      return _emptyState(
        Icons.rocket_launch_outlined,
        'Brak opublikowanych projektów',
        'Projekty udostępnione w Community pojawią się tutaj.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Projekty udostępnione w Community',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 16),
        for (final project in profile.publications)
          _contentCard(
            icon: Icons.rocket_launch_rounded,
            title: '${project['title'] ?? 'Projekt'}',
            subtitle:
                '${project['summary'] ?? 'Twórca nie dodał krótkiego podsumowania.'}',
            chips: [
              if (project['kind'] is String) '${project['kind']}',
              if (project['listingType'] is String) '${project['listingType']}',
              for (final tag in project['tags'] as List? ?? const [])
                if (tag is String) tag,
            ],
          ),
      ],
    );
  }

  Widget _listingList(WorkspaceCommunityMemberProfile profile) {
    if (profile.listings.isEmpty) {
      return _emptyState(
        Icons.campaign_outlined,
        'Brak ogłoszeń',
        'Ogłoszenia użytkownika pojawią się tutaj.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Ogłoszenia i współpraca',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 16),
        for (final listing in profile.listings)
          _contentCard(
            icon: Icons.campaign_rounded,
            title: '${listing['title'] ?? 'Ogłoszenie'}',
            subtitle: '${listing['description'] ?? ''}',
            chips: [
              if (listing['category'] is String) '${listing['category']}',
              if (listing['workMode'] is String) '${listing['workMode']}',
              if (listing['price'] is String &&
                  (listing['price'] as String).isNotEmpty)
                '${listing['price']}',
              for (final skill in listing['skills'] as List? ?? const [])
                if (skill is String) skill,
            ],
          ),
      ],
    );
  }

  Widget _badgeList(WorkspaceCommunityMemberProfile profile) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Odznaczenia i osiągnięcia',
        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 18),
      _badgeSection(
        'Copilot Control Center',
        Icons.verified_user_outlined,
        profile.cccBadges,
        const Color(0xff62c7ff),
      ),
      const SizedBox(height: 18),
      _badgeSection(
        'Community',
        Icons.military_tech_outlined,
        profile.communityBadges,
        const Color(0xffffc45c),
      ),
    ],
  );

  Widget _statistics(WorkspaceCommunityMemberProfile profile, int followers) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Statystyki twórcy',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _statCard(
                Icons.rocket_launch,
                '${profile.projectNames.length}',
                'Projekty',
              ),
              _statCard(
                Icons.campaign,
                '${profile.listingTitles.length}',
                'Ogłoszenia',
              ),
              _statCard(Icons.people_alt_outlined, '$followers', 'Obserwujący'),
              _statCard(
                Icons.favorite_border,
                '${profile.following}',
                'Obserwowani',
              ),
              _statCard(Icons.download, '${profile.downloads}', 'Pobrania'),
              _statCard(
                Icons.forum_outlined,
                '${profile.commentCount}',
                'Komentarze',
              ),
              _statCard(
                Icons.star,
                profile.ratingAverage.toStringAsFixed(1),
                'Średnia ocen · ${profile.ratingCount}',
              ),
            ],
          ),
          const SizedBox(height: 18),
          _ProfileActivityChart(profile: profile, followers: followers),
          const SizedBox(height: 18),
          _RatingChart(profile: profile),
          const SizedBox(height: 18),
          _ContributionChart(profile: profile),
        ],
      );

  Widget _about(WorkspaceCommunityMemberProfile profile) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'O mnie',
        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 16),
      _sectionCard('Opis', [
        Text(profile.bio, style: const TextStyle(height: 1.6)),
      ]),
      if (profile.availability != null ||
          profile.contactNote?.isNotEmpty == true) ...[
        const SizedBox(height: 14),
        _sectionCard('Współpraca', [
          if (profile.availability != null)
            _metricTile(
              Icons.handshake_outlined,
              'Dostępność',
              profile.availability!,
            ),
          if (profile.contactNote?.isNotEmpty == true)
            Text(profile.contactNote!),
        ]),
      ],
      if (profile.specialties.isNotEmpty) ...[
        const SizedBox(height: 14),
        _sectionCard('Umiejętności', [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in profile.specialties)
                _ProfileBadge(label: item, color: const Color(0xffa99aff)),
            ],
          ),
        ]),
      ],
      if (profile.interests.isNotEmpty) ...[
        const SizedBox(height: 14),
        _sectionCard('Zainteresowania', [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in profile.interests)
                _ProfileBadge(label: item, color: const Color(0xff65d6b1)),
            ],
          ),
        ]),
      ],
      const SizedBox(height: 14),
      _sectionCard('Linki i portfolio', [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (profile.portfolioUrl != null)
              _ProfileLink(
                label: 'Portfolio',
                icon: Icons.design_services_outlined,
                onTap: () => widget.onOpenLink(profile.portfolioUrl!),
              ),
            if (profile.githubUrl != null)
              _ProfileLink(
                label: 'GitHub',
                icon: Icons.code_rounded,
                onTap: () => widget.onOpenLink(profile.githubUrl!),
              ),
            if (profile.websiteUrl != null)
              _ProfileLink(
                label: 'Strona',
                icon: Icons.open_in_new_rounded,
                onTap: () => widget.onOpenLink(profile.websiteUrl!),
              ),
            if (profile.portfolioUrl == null &&
                profile.githubUrl == null &&
                profile.websiteUrl == null)
              const Text('Użytkownik nie dodał jeszcze publicznych linków.'),
          ],
        ),
      ]),
    ],
  );

  Widget _savedList(WorkspaceCommunityMemberProfile profile) {
    if (profile.savedProjectNames.isEmpty) {
      return _emptyState(
        Icons.bookmark_border,
        'Brak zapisanych projektów',
        'Zapisane publikacje użytkownika są widoczne tylko dla niego.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Zapisane projekty',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 16),
        for (final project in profile.savedProjects)
          _contentCard(
            icon: Icons.bookmark,
            title: '${project['title'] ?? 'Projekt'}',
            subtitle: '${project['summary'] ?? ''}',
            chips: [
              if (project['kind'] is String) '${project['kind']}',
              for (final tag in project['tags'] as List? ?? const [])
                if (tag is String) tag,
            ],
          ),
      ],
    );
  }

  Widget _badgeSection(
    String title,
    IconData icon,
    List<String> badges,
    Color color,
  ) => _sectionCard(title, [
    if (badges.isEmpty)
      const Text(
        'Brak odznaczeń w tej kategorii.',
        style: TextStyle(color: Color(0xffaebbd0)),
      )
    else
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final badge in badges)
            Container(
              width: 220,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: color.withValues(alpha: .09),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: color.withValues(alpha: .35)),
              ),
              child: Column(
                children: [
                  Icon(icon, size: 34, color: color),
                  const SizedBox(height: 10),
                  Text(
                    badge,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
        ],
      ),
  ]);

  Widget _contentCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required List<String> chips,
  }) => Card(
    color: const Color(0xff17243a),
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: const Color(0xffa99aff)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              subtitle,
              style: const TextStyle(color: Color(0xffc5cedd), height: 1.5),
            ),
          ],
          if (chips.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final chip in chips)
                  _ProfileBadge(label: chip, color: const Color(0xff62c7ff)),
              ],
            ),
          ],
        ],
      ),
    ),
  );

  Widget _sectionCard(String title, List<Widget> children) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: const Color(0xff17243a),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xff344665)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 12),
        ...children,
      ],
    ),
  );

  Widget _metricTile(IconData icon, String title, String value) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon, color: const Color(0xffa99aff)),
    title: Text(title),
    trailing: Text(
      value,
      style: const TextStyle(
        color: Color(0xffc5cedd),
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _statCard(IconData icon, String value, String label) => Container(
    width: 190,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xff17243a),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xff344665)),
    ),
    child: Row(
      children: [
        Icon(icon, color: const Color(0xffa99aff)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xffaebbd0), fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _emptyState(IconData icon, String title, String message) => Container(
    padding: const EdgeInsets.all(38),
    decoration: BoxDecoration(
      color: const Color(0xff17243a),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      children: [
        Icon(icon, size: 42, color: const Color(0xffa99aff)),
        const SizedBox(height: 12),
        Text(
          title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xffaebbd0)),
        ),
      ],
    ),
  );

  Widget _profileActions(WorkspaceCommunityMemberProfile profile) => Wrap(
    alignment: WrapAlignment.center,
    spacing: 9,
    runSpacing: 9,
    children: [
      if (widget.onOpenOwnProfile != null)
        OutlinedButton.icon(
          onPressed: widget.onOpenOwnProfile,
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Edytuj profil'),
        ),
      if (profile.isCurrentUser &&
          widget.onOpenMessages != null &&
          widget.unreadMessages != null)
        ValueListenableBuilder<int>(
          valueListenable: widget.unreadMessages!,
          builder: (context, unread, child) => FilledButton.tonalIcon(
            onPressed: widget.onOpenMessages,
            icon: Badge(
              isLabelVisible: unread > 0,
              label: Text('$unread'),
              child: const Icon(Icons.forum_outlined),
            ),
            label: const Text('Wiadomości'),
          ),
        ),
      if (!profile.isCurrentUser)
        OutlinedButton.icon(
          key: const ValueKey('community-profile-follow'),
          onPressed: _savingFollow ? null : () => unawaited(_toggleFollow()),
          icon: Icon(
            _following
                ? Icons.person_remove_outlined
                : Icons.person_add_alt_1_outlined,
          ),
          label: Text(_following ? 'Obserwujesz' : 'Obserwuj'),
        ),
      if (!profile.isCurrentUser)
        FilledButton.icon(
          key: const ValueKey('community-profile-message'),
          onPressed: widget.onMessage,
          icon: const Icon(Icons.mail_outline),
          label: const Text('Wiadomość'),
        ),
    ],
  );
}

class CommunityAnimatedAdminName extends StatefulWidget {
  const CommunityAnimatedAdminName(this.name, {super.key});

  final String name;

  @override
  State<CommunityAnimatedAdminName> createState() => _AnimatedAdminNameState();
}

class _AnimatedAdminNameState extends State<CommunityAnimatedAdminName>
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
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.titleLarge?.copyWith(
        color: const Color(0xffff6874),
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

class _ProfileAvatar extends StatelessWidget {
  const _ProfileAvatar({
    required this.initials,
    required this.color,
    required this.avatarUrl,
    required this.isAdmin,
  });

  final String initials;
  final Color color;
  final String? avatarUrl;
  final bool isAdmin;

  @override
  Widget build(BuildContext context) {
    ImageProvider? image;
    final value = avatarUrl?.trim();
    if (value != null && value.isNotEmpty) {
      if (value.startsWith('data:image/')) {
        final separator = value.indexOf(',');
        if (separator > 0) {
          try {
            image = MemoryImage(base64Decode(value.substring(separator + 1)));
          } on FormatException {
            image = null;
          }
        }
      } else {
        final uri = Uri.tryParse(value);
        if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
          image = NetworkImage(value);
        }
      }
    }

    final avatarColor = isAdmin ? const Color(0xffff5d6b) : color;
    return CircleAvatar(
      radius: 42,
      backgroundColor: avatarColor.withValues(alpha: .18),
      backgroundImage: image,
      onBackgroundImageError: image == null ? null : (_, _) {},
      child: image == null
          ? Text(
              initials,
              style: TextStyle(
                color: avatarColor,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            )
          : null,
    );
  }
}

class _ProfileActivityChart extends StatelessWidget {
  const _ProfileActivityChart({required this.profile, required this.followers});

  final WorkspaceCommunityMemberProfile profile;
  final int followers;

  @override
  Widget build(BuildContext context) {
    final values = <(String, int, Color)>[
      ('Projekty', profile.projectNames.length, const Color(0xffa99aff)),
      ('Ogłoszenia', profile.listingTitles.length, const Color(0xff62c7ff)),
      ('Obserwujący', followers, const Color(0xff65d6b1)),
      ('Komentarze', profile.commentCount, const Color(0xffffc45c)),
      ('Pobrania', profile.downloads, const Color(0xffff8297)),
    ];
    final maximum = values.fold<int>(
      0,
      (max, item) => item.$2 > max ? item.$2 : max,
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xff202d4d), Color(0xff16263b)],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xff394d70)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Aktywność Community',
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          const Text(
            'Łączne wartości profilu',
            style: TextStyle(color: Color(0xffaebbd0), fontSize: 12),
          ),
          const SizedBox(height: 14),
          for (final (label, count, color) in values)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  SizedBox(
                    width: 92,
                    child: Text(label, style: const TextStyle(fontSize: 12)),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: maximum == 0 ? 0 : count / maximum,
                        minHeight: 8,
                        backgroundColor: const Color(0xff35415b),
                        valueColor: AlwaysStoppedAnimation(color),
                        semanticsLabel: '$label: $count',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 42,
                    child: Text('$count', textAlign: TextAlign.end),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _RatingChart extends StatelessWidget {
  const _RatingChart({required this.profile});

  final WorkspaceCommunityMemberProfile profile;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: const Color(0xff17243a),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xff344665)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Oceny projektów',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Text(
              profile.ratingAverage.toStringAsFixed(1),
              style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.star, color: Color(0xffffc45c)),
            const SizedBox(width: 8),
            Text(
              'z 5 · ${profile.ratingCount} ocen',
              style: const TextStyle(color: Color(0xffaebbd0)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: profile.ratingAverage.clamp(0, 5) / 5,
            minHeight: 10,
            backgroundColor: const Color(0xff35415b),
            valueColor: const AlwaysStoppedAnimation(Color(0xffffc45c)),
            semanticsLabel: 'Średnia ocena ${profile.ratingAverage} na 5',
          ),
        ),
      ],
    ),
  );
}

class _ContributionChart extends StatelessWidget {
  const _ContributionChart({required this.profile});

  final WorkspaceCommunityMemberProfile profile;

  @override
  Widget build(BuildContext context) {
    final values = <(String, int, Color)>[
      ('Publikacje', profile.projectNames.length, const Color(0xffa99aff)),
      ('Ogłoszenia', profile.listingTitles.length, const Color(0xff62c7ff)),
      (
        'Odznaczenia',
        profile.cccBadges.length + profile.communityBadges.length,
        const Color(0xffffc45c),
      ),
      ('Dyskusje', profile.commentCount, const Color(0xff65d6b1)),
    ];
    final total = values.fold<int>(0, (sum, item) => sum + item.$2);
    final maximum = values.fold<int>(
      0,
      (max, item) => item.$2 > max ? item.$2 : max,
    );
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xff17243a),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xff344665)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Twórczość i wkład',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            '$total łącznie · rozkład aktywności',
            style: const TextStyle(color: Color(0xffaebbd0), fontSize: 12),
          ),
          const SizedBox(height: 14),
          for (final (label, count, color) in values)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 100,
                    child: Text(label, style: const TextStyle(fontSize: 12)),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: maximum == 0 ? 0 : count / maximum,
                        minHeight: 9,
                        backgroundColor: const Color(0xff35415b),
                        valueColor: AlwaysStoppedAnimation(color),
                        semanticsLabel: '$label: $count',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 32,
                    child: Text('$count', textAlign: TextAlign.end),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ProfileStat extends StatelessWidget {
  const _ProfileStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
      Text(
        label,
        style: const TextStyle(color: Color(0xffaebbd0), fontSize: 12),
      ),
    ],
  );
}

class _ProfileBadge extends StatelessWidget {
  const _ProfileBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .13),
      border: Border.all(color: color.withValues(alpha: .35)),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700),
    ),
  );
}

class _ProfileLink extends StatelessWidget {
  const _ProfileLink({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onTap,
    icon: Icon(icon, size: 17),
    label: Text(label),
  );
}
