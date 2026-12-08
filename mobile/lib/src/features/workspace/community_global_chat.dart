import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import 'workspace_community_profile.dart';

class _BanDialog extends StatefulWidget {
  const _BanDialog({required this.name});
  final String name;
  @override
  State<_BanDialog> createState() => _BanDialogState();
}

class _BanDialogState extends State<_BanDialog> {
  final reason = TextEditingController();
  String selected = '24';
  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Blokada: ${widget.name}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: reason,
          maxLength: 500,
          decoration: const InputDecoration(labelText: 'Powód blokady'),
        ),
        DropdownButton<String>(
          value: selected,
          isExpanded: true,
          items: const [
            DropdownMenuItem(value: '1', child: Text('1 godzina')),
            DropdownMenuItem(value: '24', child: Text('24 godziny')),
            DropdownMenuItem(value: '168', child: Text('7 dni')),
            DropdownMenuItem(value: 'permanent', child: Text('Bezterminowo')),
          ],
          onChanged: (value) => setState(() => selected = value ?? selected),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Anuluj'),
      ),
      FilledButton(
        onPressed: () {
          if (reason.text.trim().isNotEmpty) {
            Navigator.pop(context, (reason.text.trim(), selected));
          }
        },
        child: const Text('Zablokuj'),
      ),
    ],
  );
}

class CommunityGlobalChat extends StatefulWidget {
  const CommunityGlobalChat({
    required this.api,
    required this.isAdmin,
    this.onOpenProfile,
    super.key,
  });
  final ApiClient? api;
  final bool isAdmin;
  final void Function(String name, String id)? onOpenProfile;

  @override
  State<CommunityGlobalChat> createState() => _CommunityGlobalChatState();
}

class _CommunityGlobalChatState extends State<CommunityGlobalChat> {
  final _content = TextEditingController();
  List<Map<String, dynamic>> _messages = [];
  Map<String, dynamic>? _ban;
  String? _error;
  bool _loading = true;
  bool _busy = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.api != null) {
      unawaited(_load());
      _timer = Timer.periodic(
        const Duration(seconds: 10),
        (_) => unawaited(_load()),
      );
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _content.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final response = await widget.api!.request('/community/chat');
      final messages = response['messages'];
      if (messages is! List || messages.any((item) => item is! Map)) {
        throw const ApiException(
          'INVALID_CHAT_RESPONSE',
          'Serwer zwrócił nieprawidłowe wiadomości.',
        );
      }
      if (!mounted) return;
      setState(() {
        _messages = messages
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();
        _ban = response['ban'] is Map
            ? Map<String, dynamic>.from(response['ban'] as Map)
            : null;
        _error = null;
        _loading = false;
      });
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error is ApiException
              ? error.message
              : 'Nie udało się wczytać czatu: $error';
        });
      }
    }
  }

  Future<void> _send() async {
    final text = _content.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api!.request(
        '/community/chat',
        method: 'POST',
        data: {'content': text},
      );
      _content.clear();
      await _load();
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiException
              ? error.message
              : 'Nie udało się wysłać wiadomości: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _moderate(String action, Map<String, dynamic> message) async {
    final author = message['author'] as Map;
    final id = '${author['id']}';
    String? reason;
    int? duration;
    if (action == 'ban') {
      final result = await showDialog<(String, String)>(
        context: context,
        builder: (context) => _BanDialog(name: '${author['displayName']}'),
      );
      if (result == null) return;
      reason = result.$1;
      duration = result.$2 == 'permanent' ? null : int.parse(result.$2);
    } else {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            action == 'delete' ? 'Usunąć wiadomość?' : 'Zdjąć blokadę czatu?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Potwierdź'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (action == 'delete') {
        await widget.api!.request(
          '/community/chat/${Uri.encodeComponent('${message['id']}')}',
          method: 'DELETE',
        );
      } else {
        await widget.api!.request(
          '/community/chat/bans/${Uri.encodeComponent(id)}',
          method: action == 'ban' ? 'PUT' : 'DELETE',
          data: action == 'ban'
              ? {'reason': reason, 'durationHours': duration}
              : null,
        );
      }

      await _load();
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiException
              ? error.message
              : 'Nie udało się wykonać operacji: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showBans() async {
    try {
      final response = await widget.api!.request('/community/chat/bans');
      final raw = response['bans'];
      if (raw is! List || raw.any((item) => item is! Map)) {
        throw const ApiException(
          'INVALID_CHAT_RESPONSE',
          'Serwer zwrócił nieprawidłową listę blokad.',
        );
      }
      if (!mounted) return;
      final selected = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Aktywne blokady czatu'),
          content: SizedBox(
            width: 500,
            child: raw.isEmpty
                ? const Text('Brak aktywnych blokad.')
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final item in raw)
                        ListTile(
                          title: Text('${item['displayName']}'),
                          subtitle: Text(
                            '${item['reason']} · ${item['expiresAt'] ?? 'bezterminowo'}',
                          ),
                          trailing: TextButton(
                            onPressed: () => Navigator.pop(
                              context,
                              Map<String, dynamic>.from(item),
                            ),
                            child: const Text('Zdejmij'),
                          ),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Zamknij'),
            ),
          ],
        ),
      );
      if (selected != null && mounted) {
        await _moderate('unban', {
          'author': {
            'id': selected['userId'],
            'displayName': selected['displayName'],
          },
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiException
              ? error.message
              : 'Nie udało się wczytać blokad: $error',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.api == null) {
      return const Text(
        'Czat globalny wymaga zalogowania i połączenia z serwerem.',
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xff111c30),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xff314564)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 28,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xff403c85),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Icon(
                    Icons.forum_rounded,
                    color: Color(0xffd5cbff),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Czat globalny',
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        'Twoje miejsce na rozmowę ze społecznością',
                        style: TextStyle(color: Color(0xffaabbd4)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (widget.isAdmin)
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _showBans,
                  icon: const Icon(Icons.gpp_maybe_outlined),
                  label: const Text('Zarządzaj blokadami'),
                ),
              ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'PUBLICZNY KANAŁ  ·  100 OSTATNICH WIADOMOŚCI  ·  ODŚWIEŻANIE CO 10 S',
                style: TextStyle(
                  color: Color(0xff8ea6c8),
                  fontSize: 10,
                  letterSpacing: 0.6,
                ),
              ),
            ),
            const Text(
              'Wiadomości są publiczne i mogą być przeglądane przez administratora.',
              style: TextStyle(color: Color(0xffaabbd4), fontSize: 11),
            ),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            if (_ban != null)
              Text(
                'Blokada czatu: ${_ban!['reason']}. ${_ban!['expiresAt'] == null ? 'Bezterminowa' : 'Do ${_ban!['expiresAt']}'}',
                style: const TextStyle(color: Colors.orangeAccent),
              ),
            if (_loading)
              const Center(child: CircularProgressIndicator())
            else if (_messages.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text('Brak wiadomości. Rozpocznij rozmowę.'),
              )
            else
              Container(
                height: 440,
                decoration: BoxDecoration(
                  color: const Color(0xff0c1729),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xff263a57)),
                ),
                child: ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: _messages.length,
                  itemBuilder: (context, index) {
                    final message = _messages[index];
                    final author = message['author'] is Map
                        ? message['author'] as Map
                        : const {};
                    final name = '${author['displayName'] ?? 'Twórca CCC'}'
                        .trim();
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            backgroundColor: const Color(0xff493d78),
                            child: Text(
                              name.isEmpty
                                  ? '?'
                                  : name.characters.first.toUpperCase(),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xff1a2942),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: const Color(0xff304362),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      TextButton(
                                        key: ValueKey(
                                          'community-chat-author-${author['id']}',
                                        ),
                                        style: TextButton.styleFrom(
                                          padding: EdgeInsets.zero,
                                          minimumSize: const Size(0, 40),
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        onPressed:
                                            widget.onOpenProfile != null &&
                                                author['id'] is String &&
                                                (author['id'] as String)
                                                    .isNotEmpty
                                            ? () => widget.onOpenProfile!(
                                                name,
                                                author['id'] as String,
                                              )
                                            : null,
                                        child: author['isAdmin'] == true
                                            ? CommunityAnimatedAdminName(name)
                                            : Text(
                                                name,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  color: Color(0xffc7bcff),
                                                ),
                                              ),
                                      ),
                                      Text(
                                        '${message['createdAt'] ?? ''}',
                                        style: const TextStyle(
                                          color: Color(0xff8ea6c8),
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    '${message['content'] ?? ''}',
                                    style: const TextStyle(
                                      color: Color(0xffe4ebf7),
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (widget.isAdmin)
                            PopupMenuButton<String>(
                              onSelected: (action) =>
                                  _moderate(action, message),
                              itemBuilder: (context) => [
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: Text('Usuń wiadomość'),
                                ),
                                if (author['isAdmin'] != true) ...[
                                  const PopupMenuItem(
                                    value: 'ban',
                                    child: Text('Zablokuj czat'),
                                  ),
                                  const PopupMenuItem(
                                    value: 'unban',
                                    child: Text('Zdejmij blokadę'),
                                  ),
                                ],
                              ],
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _content,
                    enabled: !_busy && _ban == null,
                    maxLength: 2000,
                    decoration: const InputDecoration(
                      labelText: 'Wiadomość do społeczności',
                      prefixIcon: Icon(Icons.edit_outlined),
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _busy || _ban != null ? null : _send,
                  tooltip: 'Wyślij',
                  icon: const Icon(Icons.send),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
