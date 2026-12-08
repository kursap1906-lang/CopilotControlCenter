import 'package:flutter/material.dart';

import 'community_canvas_editor.dart';
import 'community_publish_project_page.dart';

class CommunityPublicationDetails extends StatelessWidget {
  const CommunityPublicationDetails({
    required this.publication,
    required this.mediaUrl,
    required this.onOpenLink,
    this.section = 'presentation',
    super.key,
  });

  final Map<String, dynamic> publication;
  final CommunityMediaUrlResolver mediaUrl;
  final ValueChanged<String> onOpenLink;
  final String section;

  Map<String, dynamic> get _snapshot => publication['snapshot'] is Map
      ? Map<String, dynamic>.from(publication['snapshot'] as Map)
      : const {};

  List<Map<String, dynamic>> _list(Object? value) => [
    for (final item in value is List ? value : const [])
      if (item is Map) Map<String, dynamic>.from(item),
  ];

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    final document = publication['document'];
    final listing = communityListingTypes[publication['listingType']];
    final roadmap = _list(snapshot['roadmap']);
    final history = _list(snapshot['history']);
    final team = _list(snapshot['team']);
    final changelog = _list(snapshot['changelog']);
    final documents = _list(publication['documents']);
    final stats = snapshot['stats'] is Map
        ? Map<String, dynamic>.from(snapshot['stats'] as Map)
        : null;
    final techStack = [
      for (final item in snapshot['techStack'] as List? ?? const [])
        if (item is String) item,
    ];
    final repository = snapshot['repository'] is Map
        ? Map<String, dynamic>.from(snapshot['repository'] as Map)
        : null;
    final demo = publication['demo'] is Map
        ? Map<String, dynamic>.from(publication['demo'] as Map)
        : null;
    final contact = snapshot['contact'] is Map
        ? Map<String, dynamic>.from(snapshot['contact'] as Map)
        : null;
    final isEmpty = switch (section) {
      'repository' => repository == null,
      'stats' => stats == null || stats.isEmpty,
      'roadmap' => roadmap.isEmpty,
      'history' => history.isEmpty,
      'team' => team.isEmpty,
      'techStack' => techStack.isEmpty,
      'changelog' => changelog.isEmpty,
      'documents' => documents.isEmpty,
      'demo' => demo == null,
      'contact' => contact == null || contact.isEmpty,
      _ => false,
    };
    return Column(
      key: const ValueKey('community-publication-details'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('Autor nie dodał jeszcze treści do tej sekcji.'),
          ),
        if (section == 'presentation')
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _Pill(
                icon: publication['kind'] == 'OPEN_SOURCE'
                    ? Icons.lock_open
                    : Icons.campaign_outlined,
                label:
                    communityPublicationKinds[publication['kind']] ??
                    'Ogłoszenie',
                color: const Color(0xff6f82ee),
              ),
              if (listing != null)
                _Pill(
                  icon: listing.icon,
                  label: listing.label,
                  color: const Color(0xffa99aff),
                ),
              CommunityScanBadge(status: publication['scanStatus'] as String?),
            ],
          ),
        if (section == 'presentation' && document is Map) ...[
          const SizedBox(height: 16),
          CommunityCanvasView(
            document: Map<String, dynamic>.from(document),
            mediaUrl: mediaUrl,
            onOpenLink: onOpenLink,
          ),
        ],
        if (section == 'demo' && demo != null)
          _Section(
            icon: Icons.download_outlined,
            title: 'Demo do pobrania',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [
                    if ('${demo['platform'] ?? ''}'.isNotEmpty)
                      demo['platform'],
                    if ('${demo['version'] ?? ''}'.isNotEmpty)
                      'v${demo['version']}',
                    if ('${demo['sizeLabel'] ?? ''}'.isNotEmpty)
                      demo['sizeLabel'],
                  ].join(' · '),
                ),
                if ('${demo['notes'] ?? ''}'.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('${demo['notes']}'),
                ],
                const SizedBox(height: 10),
                FilledButton.icon(
                  key: const ValueKey('community-publication-demo'),
                  onPressed: () => onOpenLink('${demo['url']}'),
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Pobierz demo'),
                ),
              ],
            ),
          ),
        if (section == 'repository' && repository != null)
          _Section(
            icon: Icons.code,
            title: 'Repozytorium (open source)',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _LinkRow(
                  label: '${repository['name']}',
                  url: '${repository['url']}',
                  onOpen: onOpenLink,
                ),
                const Text(
                  'Kopia kodu nie została udostępniona w tej publikacji.',
                ),
              ],
            ),
          ),
        if (section == 'stats' && stats != null)
          _Section(
            icon: Icons.insights_outlined,
            title: 'Statystyki postępu',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _Stat(
                  label: 'Zadania ukończone',
                  value: '${stats['tasksCompleted']}/${stats['tasksTotal']}',
                ),
                _Stat(label: 'W toku', value: '${stats['tasksInProgress']}'),
                _Stat(label: 'Przebiegi botów', value: '${stats['runs']}'),
                _Stat(
                  label: 'Zaliczone testy',
                  value: '${stats['testsPassed']}',
                ),
              ],
            ),
          ),
        if (section == 'roadmap' && roadmap.isNotEmpty)
          _Section(
            icon: Icons.route_outlined,
            title: 'Road Map',
            child: Column(
              children: [
                for (final (index, item) in roadmap.indexed)
                  ListTile(
                    dense: true,
                    leading: CircleAvatar(
                      radius: 13,
                      backgroundColor: item['status'] == 'APPROVED'
                          ? const Color(0xff06d6a0)
                          : const Color(0xff35445c),
                      child: Text(
                        '${index + 1}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                    title: Text('${item['title']}'),
                    subtitle: Text(
                      [
                        '${item['team'] ?? ''}',
                        if (item['dueDate'] != null)
                          'termin ${item['dueDate']}',
                        '${item['description'] ?? ''}',
                      ].where((value) => value.isNotEmpty).join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
        if (section == 'history' && history.isNotEmpty)
          _Section(
            icon: Icons.history_edu_outlined,
            title: 'Historia tworzenia — współpraca botów',
            child: Column(
              children: [
                for (final run in history.take(20))
                  ListTile(
                    dense: true,
                    leading: const Icon(
                      Icons.smart_toy_outlined,
                      color: Color(0xffa99aff),
                    ),
                    title: Text('${run['bot']} → ${run['task']}'),
                    subtitle: Text(
                      [
                        '${run['status']}',
                        if ('${run['summary'] ?? ''}'.isNotEmpty)
                          '${run['summary']}',
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(
                      '${run['at']}'.split('T').first,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xff8ea6c8),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (section == 'team' && team.isNotEmpty)
          _Section(
            icon: Icons.groups_2_outlined,
            title: 'Zespół AI',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final item in team)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xff172338),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${item['name']}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          [
                            for (final bot in item['bots'] as List? ?? const [])
                              '$bot',
                          ].join(', '),
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xffaebbd0),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        if (section == 'techStack' && techStack.isNotEmpty)
          _Section(
            icon: Icons.layers_outlined,
            title: 'Stack technologiczny',
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final item in techStack) Chip(label: Text(item))],
            ),
          ),
        if (section == 'changelog' && changelog.isNotEmpty)
          _Section(
            icon: Icons.merge_type,
            title: 'Changelog',
            child: Column(
              children: [
                for (final item in changelog)
                  _LinkRow(
                    label: '${item['title']}',
                    url: '${item['url']}',
                    onOpen: onOpenLink,
                  ),
              ],
            ),
          ),
        if (section == 'documents' && documents.isNotEmpty)
          _Section(
            icon: Icons.description_outlined,
            title: publication['listingType'] == 'INVESTOR_SEARCH'
                ? 'Dokumenty dla inwestorów'
                : 'Dokumenty',
            child: Column(
              children: [
                for (final item in documents)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.insert_drive_file_outlined),
                    title: Text('${item['title']}'),
                    subtitle: Text(
                      [
                        communityDocumentCategories[item['category']] ?? '',
                        '${item['description'] ?? ''}',
                      ].where((value) => value.isNotEmpty).join(' · '),
                    ),
                    trailing: IconButton(
                      tooltip: 'Otwórz dokument',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () => onOpenLink(
                        item['mediaId'] is String
                            ? mediaUrl(item['mediaId'] as String)
                            : '${item['url']}',
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (section == 'contact' && contact != null)
          _Section(
            icon: Icons.handshake_outlined,
            title: 'Kontakt i współpraca',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (contact['email'] is String)
                  SelectableText('E-mail: ${contact['email']}'),
                if (contact['website'] is String)
                  _LinkRow(
                    label: 'Strona',
                    url: '${contact['website']}',
                    onOpen: onOpenLink,
                  ),
                if ('${contact['note'] ?? ''}'.isNotEmpty)
                  Text('${contact['note']}'),
              ],
            ),
          ),
      ],
    );
  }
}

class CommunityScanBadge extends StatelessWidget {
  const CommunityScanBadge({required this.status, super.key});

  final String? status;

  @override
  Widget build(BuildContext context) => status == 'CLEAN'
      ? const _Pill(
          icon: Icons.verified_user,
          label: 'Linki sprawdzone antywirusem',
          color: Color(0xff06d6a0),
        )
      : const _Pill(
          icon: Icons.gpp_maybe_outlined,
          label: 'Linki niezweryfikowane',
          color: Color(0xffffd166),
        );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, required this.color});

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .14),
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: color.withValues(alpha: .6)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section({
    required this.icon,
    required this.title,
    required this.child,
  });

  final IconData icon;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xff131d2e),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xff2a3850)),
    ),
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: const Color(0xffa99aff)),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    ),
  );
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
    width: 150,
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: const Color(0xff172338),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: Color(0xff8ea6c8)),
        ),
      ],
    ),
  );
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.label,
    required this.url,
    required this.onOpen,
  });

  final String label;
  final String url;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.link, size: 18),
    title: Text(label),
    subtitle: Text(url, maxLines: 1, overflow: TextOverflow.ellipsis),
    onTap: () => onOpen(url),
  );
}
