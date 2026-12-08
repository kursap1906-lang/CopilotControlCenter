import 'package:flutter/material.dart';

import '../../core/api.dart';

class CommunityProfileTab extends StatefulWidget {
  const CommunityProfileTab({
    required this.api,
    required this.userId,
    super.key,
  });
  final ApiClient api;
  final String userId;

  @override
  State<CommunityProfileTab> createState() => _CommunityProfileTabState();
}

class _CommunityProfileTabState extends State<CommunityProfileTab> {
  final _skills = TextEditingController();
  final _interests = TextEditingController();
  final _portfolio = TextEditingController();
  final _website = TextEditingController();
  final _contact = TextEditingController();
  String _availability = 'NOT_SPECIFIED';
  Map<String, dynamic>? _member;
  String? _error;
  String? _notice;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        widget.api.request('/community/profile'),
        widget.api.loadCommunityMemberProfile(widget.userId),
      ]);
      final raw = results[0]['profile'];
      final profile = raw is Map ? raw : const {};
      if (!mounted) return;
      setState(() {
        _skills.text = (profile['skills'] as List? ?? []).join(', ');
        _interests.text = (profile['interests'] as List? ?? []).join(', ');
        _portfolio.text = '${profile['portfolioUrl'] ?? ''}';
        _website.text = '${profile['websiteUrl'] ?? ''}';
        _contact.text = '${profile['contactNote'] ?? ''}';
        _availability = profile['availability'] as String? ?? 'NOT_SPECIFIED';
        _member = results[1];
        _loading = false;
        _error = null;
      });
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error is ApiException
              ? error.message
              : 'Nie udało się wczytać profilu Community: $error';
        });
      }
    }
  }

  List<String> _tags(String value) => value
      .split(',')
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toSet()
      .toList();

  Future<void> _save() async {
    final skills = _tags(_skills.text);
    final interests = _tags(_interests.text);
    if (skills.length > 20 ||
        interests.length > 20 ||
        [...skills, ...interests].any((item) => item.length > 40)) {
      setState(
        () => _error = 'Możesz dodać do 20 umiejętności i zainteresowań, każda do 40 znaków.',
      );
      return;
    }
    for (final value in [_portfolio.text.trim(), _website.text.trim()]) {
      if (value.isNotEmpty) {
        final uri = Uri.tryParse(value);
        if (uri == null ||
            uri.scheme != 'https' ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty) {
          setState(
            () => _error = 'Linki muszą być prawidłowymi adresami HTTPS.',
          );
          return;
        }
      }
    }
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      final response = await widget.api.request(
        '/community/profile',
        method: 'PUT',
        data: {
          'skills': skills,
          'interests': interests,
          'portfolioUrl': _portfolio.text.trim().isEmpty
              ? null
              : _portfolio.text.trim(),
          'websiteUrl': _website.text.trim().isEmpty
              ? null
              : _website.text.trim(),
          'availability': _availability,
          'contactNote': _contact.text.trim(),
        },
      );
      if (response['profile'] is! Map) {
        throw const ApiException(
          'INVALID_PROFILE_RESPONSE',
          'Serwer nie potwierdził zapisania profilu Community.',
        );
      }
      if (mounted) {
        setState(() => _notice = 'Profil Community został zapisany.');
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiException
              ? error.message
              : 'Nie udało się zapisać profilu: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    for (final controller in [
      _skills,
      _interests,
      _portfolio,
      _website,
      _contact,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_member == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error ?? 'Nie udało się wczytać profilu.'),
            TextButton(
              onPressed: () {
                setState(() => _loading = true);
                _load();
              },
              child: const Text('Spróbuj ponownie'),
            ),
          ],
        ),
      );
    }
    final member = _member!;
    final stats = member['stats'] is Map ? member['stats'] as Map : const {};
    Widget panel(String title, IconData icon, List<Widget> children) =>
        Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xff16243a),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xff314564)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(icon, color: const Color(0xffad9cff)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ...children,
            ],
          ),
        );
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xff423a7a), Color(0xff162a45)],
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0xff6657aa)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.diversity_3_rounded,
                color: Color(0xffd5cbff),
                size: 32,
              ),
              const SizedBox(height: 12),
              Text(
                'Profil Community',
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 6),
              const Text(
                'Pokaż społeczności, co tworzysz i jak można z Tobą współpracować.',
              ),
              const SizedBox(height: 8),
              const Text(
                'Te informacje są publiczne. Nie podawaj poufnych danych.',
                style: TextStyle(color: Color(0xffc7d4e8)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (_error != null)
          Text(_error!, style: const TextStyle(color: Colors.redAccent)),
        if (_notice != null)
          Text(_notice!, style: const TextStyle(color: Colors.green)),
        panel('Twoje specjalizacje', Icons.auto_awesome_outlined, [
          TextField(
            controller: _skills,
            decoration: const InputDecoration(
              labelText: 'Umiejętności i specjalizacje (oddziel przecinkami)',
            ),
          ),
          TextField(
            controller: _interests,
            decoration: const InputDecoration(
              labelText: 'Zainteresowania (oddziel przecinkami)',
            ),
          ),
        ]),
        panel('Portfolio i współpraca', Icons.link_rounded, [
          TextField(
            controller: _portfolio,
            decoration: const InputDecoration(labelText: 'Portfolio HTTPS'),
          ),
          TextField(
            controller: _website,
            decoration: const InputDecoration(labelText: 'Strona HTTPS'),
          ),
          DropdownButtonFormField<String>(
            initialValue: _availability,
            decoration: const InputDecoration(
              labelText: 'Dostępność do współpracy',
            ),
            items: const [
              DropdownMenuItem(
                value: 'NOT_SPECIFIED',
                child: Text('Nie podano'),
              ),
              DropdownMenuItem(value: 'AVAILABLE', child: Text('Dostępny')),
              DropdownMenuItem(
                value: 'OPEN_TO_OFFERS',
                child: Text('Otwarty na propozycje'),
              ),
              DropdownMenuItem(
                value: 'UNAVAILABLE',
                child: Text('Niedostępny'),
              ),
            ],
            onChanged: (value) =>
                setState(() => _availability = value ?? _availability),
          ),
          TextField(
            controller: _contact,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Preferencje kontaktu',
            ),
          ),
          const Text(
            'Linki są skanowane przed zapisem; wynik może wymagać ponowienia po odnowieniu limitu.',
          ),
          FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Zapisz profil Community'),
          ),
        ]),
        panel('Statystyki Community', Icons.insights_outlined, [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final item in <(String, Object?)>[
                ('Publikacje', stats['publicationCount']),
                ('Ogłoszenia', stats['listingCount']),
                ('Obserwujący', stats['followers']),
                ('Pobrania', stats['downloads']),
              ])
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xff223552),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${item.$2 ?? 0}',
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: Color(0xffc5b8ff),
                        ),
                      ),
                      Text(
                        item.$1,
                        style: const TextStyle(color: Color(0xffc3d0e3)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ]),
        Text(
          'Projekty Community',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        for (final item in member['publications'] as List? ?? [])
          if (item is Map)
            ListTile(
              leading: const Icon(Icons.apps),
              title: Text('${item['title']}'),
            ),
        Text(
          'Odznaczenia CCC i Community',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final badge in [
              ...member['cccBadges'] as List? ?? [],
              ...member['communityBadges'] as List? ?? [],
            ])
              Chip(label: Text('$badge')),
          ],
        ),
      ],
    );
  }
}
