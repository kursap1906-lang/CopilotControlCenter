import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/providers.dart';
import '../../theme.dart';

class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key});

  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage> {
  static const _pageSize = 30;
  final _items = <Map<String, dynamic>>[];
  Timer? _refreshTimer;
  bool _loading = false;
  bool _hasMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) => _load());
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _fetchPage(String? cursor) async {
    final query = Uri(
      queryParameters: {'limit': '$_pageSize', 'cursor': ?cursor},
    ).query;
    final response = await ref
        .read(apiClientProvider)
        .request('/notifications?$query');
    final notifications = response['notifications'];
    if (notifications is! List ||
        notifications.any((item) => item is! Map || item['id'] is! String)) {
      throw const ApiException(
        'INVALID_NOTIFICATION_RESPONSE',
        'Serwer zwrócił nieprawidłową listę powiadomień.',
      );
    }
    return notifications
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
  }

  Future<void> _load({bool more = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final loaded = <Map<String, dynamic>>[];
      String? cursor = more && _items.isNotEmpty
          ? _items.last['id'] as String
          : null;
      final targetCount = more ? _pageSize : _items.length;
      var hasMore = false;
      do {
        final page = await _fetchPage(cursor);
        if (!mounted) return;
        loaded.addAll(page);
        hasMore = page.length == _pageSize;
        if (page.isNotEmpty) {
          final nextCursor = page.last['id'] as String;
          if (nextCursor == cursor) {
            throw const ApiException(
              'INVALID_NOTIFICATION_RESPONSE',
              'Nie udało się wczytać dalszej historii powiadomień.',
            );
          }
          cursor = nextCursor;
        }
      } while (!more && hasMore && loaded.length < targetCount);
      setState(() {
        if (!more) _items.clear();
        final ids = _items.map((item) => item['id']).toSet();
        _items.addAll(loaded.where((item) => ids.add(item['id'])));
        _hasMore = hasMore;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _markRead(String id) {
    if (!mounted) return;
    setState(() {
      for (final item in _items.where((item) => item['id'] == id)) {
        item['readAt'] = DateTime.now().toUtc().toIso8601String();
      }
    });
    ref.invalidate(notificationsProvider);
  }

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(26, 30, 26, 18),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ZDARZENIA',
                        style: TextStyle(
                          color: AppColors.blue,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 8),
                      Text(
                        'Powiadomienia',
                        style: TextStyle(
                          fontSize: 25,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Odśwież',
                  onPressed: _loading ? null : () => _load(),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(26, 0, 26, 35),
          sliver: SliverList.list(
            children: [
              if (_loading) const LinearProgressIndicator(),
              if (_error != null)
                _ErrorMessage(message: _error!, onRetry: () => _load()),
              if (!_loading && _error == null && _items.isEmpty)
                const _EmptyNotifications(),
              for (final notification in _items)
                _NotificationRow(
                  key: ValueKey(notification['id']),
                  notification: notification,
                  onRead: () => _markRead(notification['id'] as String),
                ),
              if (_hasMore)
                TextButton.icon(
                  onPressed: _loading ? null : () => _load(more: true),
                  icon: const Icon(Icons.expand_more),
                  label: const Text('Wczytaj starsze powiadomienia'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _NotificationRow extends ConsumerWidget {
  const _NotificationRow({
    required this.notification,
    required this.onRead,
    super.key,
  });
  final Map<String, dynamic> notification;
  final VoidCallback onRead;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = notification['readAt'] == null;
    final type = notification['type']?.toString() ?? '';
    final color = _color(type);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: .1),
          child: Icon(
            _icon(notification['type']?.toString() ?? ''),
            color: color,
            size: 20,
          ),
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                notification['title'] is String &&
                        (notification['title'] as String).trim().isNotEmpty
                    ? notification['title'] as String
                    : _title(type),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (unread)
              const Icon(Icons.circle, size: 8, color: AppColors.blue),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                notification['body'] is String
                    ? notification['body'] as String
                    : _body(type),
                style: const TextStyle(color: AppColors.muted),
              ),
              if (notification['createdAt'] is String) ...[
                const SizedBox(height: 5),
                Text(
                  _createdAt(context, notification['createdAt'] as String),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
        trailing: unread
            ? IconButton(
                tooltip: 'Oznacz jako przeczytane',
                onPressed: () async {
                  try {
                    await ref
                        .read(apiClientProvider)
                        .request(
                          '/notifications/${notification['id']}/read',
                          method: 'PATCH',
                        );
                    if (context.mounted) onRead();
                  } on Exception catch (error) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(SnackBar(content: Text(error.toString())));
                    }
                  }
                },
                icon: const Icon(Icons.done_rounded),
              )
            : const Icon(Icons.check_rounded, color: AppColors.muted),
      ),
    );
  }

  static String _createdAt(BuildContext context, String value) {
    final date = DateTime.tryParse(value)?.toLocal();
    if (date == null) return value;
    final localization = MaterialLocalizations.of(context);
    return '${localization.formatMediumDate(date)} · '
        '${localization.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
  }

  static String _title(String type) => switch (type.toUpperCase()) {
    'COPILOT_TASK_STARTED' => 'Copilot rozpoczął zadanie',
    'COPILOT_TASK_QUEUED' => 'Zadanie Copilot oczekuje w kolejce',
    'COPILOT_TASK_IN_PROGRESS' => 'Copilot pracuje nad zadaniem',
    'COPILOT_TASK_COMPLETED' => 'Copilot zakończył zadanie',
    'COPILOT_TASK_FAILED' => 'Zadanie Copilot zakończyło się błędem',
    'COPILOT_TASK_TIMED_OUT' => 'Przekroczono czas wykonywania zadania Copilot',
    'COPILOT_TASK_CANCELLED' => 'Zadanie Copilot zostało anulowane',
    'COPILOT_TASK_IDLE' => 'Zadanie Copilot jest bezczynne',
    'COPILOT_TASK_WAITING_FOR_USER' => 'Copilot czeka na Twoje działanie',
    _ => 'Powiadomienie',
  };

  static String _body(String type) => switch (type.toUpperCase()) {
    'COPILOT_TASK_STARTED' => 'GitHub przyjął zadanie do wykonania. Możesz sprawdzić jego status w szczegółach bota.',
    'COPILOT_TASK_COMPLETED' =>
      'Sprawdź wynik pracy i pull request przed zatwierdzeniem etapu.',
    'COPILOT_TASK_FAILED' => 'GitHub zgłosił błąd podczas wykonywania zadania. Sprawdź jego status i spróbuj ponownie.',
    'COPILOT_TASK_TIMED_OUT' => 'GitHub przekroczył limit czasu wykonywania zadania. Sprawdź jego status.',
    'COPILOT_TASK_CANCELLED' => 'GitHub zgłosił anulowanie zadania.',
    'COPILOT_TASK_WAITING_FOR_USER' =>
      'GitHub czeka na Twoje działanie, zanim będzie mógł kontynuować.',
    'COPILOT_TASK_QUEUED' => 'Zadanie czeka na rozpoczęcie przez GitHub.',
    'COPILOT_TASK_IN_PROGRESS' => 'GitHub wykonuje zadanie.',
    'COPILOT_TASK_IDLE' => 'GitHub zgłosił, że zadanie jest bezczynne.',
    _ => 'Zarejestrowano nowe zdarzenie dotyczące zadania Copilot.',
  };

  static Color _color(String type) => switch (type.toUpperCase()) {
    'ERROR' ||
    'TESTS_FAILED' ||
    'BOT_ERROR' ||
    'COPILOT_TASK_FAILED' ||
    'COPILOT_TASK_TIMED_OUT' => AppColors.coral,
    'APPROVAL' ||
    'WAITING_APPROVAL' ||
    'PR_READY' ||
    'COPILOT_TASK_WAITING_FOR_USER' => AppColors.amber,
    'SUCCESS' ||
    'STAGE_APPROVED' ||
    'PROJECT_COMPLETED' ||
    'COPILOT_TASK_COMPLETED' => AppColors.mint,
    _ => AppColors.blue,
  };

  static IconData _icon(String type) => switch (type.toUpperCase()) {
    'ERROR' ||
    'TESTS_FAILED' ||
    'BOT_ERROR' ||
    'COPILOT_TASK_FAILED' ||
    'COPILOT_TASK_TIMED_OUT' => Icons.error_outline_rounded,
    'APPROVAL' ||
    'WAITING_APPROVAL' ||
    'PR_READY' ||
    'COPILOT_TASK_WAITING_FOR_USER' => Icons.hourglass_top_rounded,
    'SUCCESS' ||
    'STAGE_APPROVED' ||
    'PROJECT_COMPLETED' ||
    'COPILOT_TASK_COMPLETED' => Icons.check_circle_outline_rounded,
    _ => Icons.notifications_none_rounded,
  };
}

class _EmptyNotifications extends StatelessWidget {
  const _EmptyNotifications();

  @override
  Widget build(BuildContext context) => const Card(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: Row(
        children: [
          Icon(Icons.notifications_none_rounded, color: AppColors.muted),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'Nie ma nowych powiadomień.',
              style: TextStyle(color: AppColors.muted),
            ),
          ),
        ],
      ),
    ),
  );
}

class _ErrorMessage extends StatelessWidget {
  const _ErrorMessage({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          const Icon(Icons.cloud_off_outlined, color: AppColors.coral),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: AppColors.muted),
            ),
          ),
          IconButton(
            tooltip: 'Ponów',
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
    ),
  );
}
