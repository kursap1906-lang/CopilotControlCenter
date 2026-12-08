import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api.dart';
import 'bot_catalog.dart';
import 'workspace_data.dart';
import 'workspace_shell.dart';
import 'workspace_maintenance_overview.dart';

class WorkspaceMaintenancePanel extends StatefulWidget {
  const WorkspaceMaintenancePanel({
    required this.projectId,
    required this.teams,
    required this.api,
    required this.onChanged,
    super.key,
  });

  final String projectId;
  final List<WorkspaceTeam> teams;
  final ApiClient api;
  final VoidCallback onChanged;

  @override
  State<WorkspaceMaintenancePanel> createState() =>
      _WorkspaceMaintenancePanelState();
}

class _WorkspaceMaintenancePanelState extends State<WorkspaceMaintenancePanel> {
  final _interval = TextEditingController(text: '1440');
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _expectedBehavior = TextEditingController();
  final _acceptanceCriteria = TextEditingController();
  final _constraints = TextEditingController();
  final List<({String filename, Uint8List bytes})> _attachments = [];
  Timer? _timer;
  Map<String, dynamic>? _control;
  List<Map<String, dynamic>> _incidents = [];
  String? _teamId;
  String? _error;
  String? _featureKey;
  bool _enabled = false;
  bool _busy = false;
  bool _edited = false;
  String? _statusFilter;
  bool _criticalOnly = false;
  String get _path => '/workspace/projects/${widget.projectId}/maintenance';

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_busy) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _interval.dispose();
    _title.dispose();
    _description.dispose();
    _expectedBehavior.dispose();
    _acceptanceCriteria.dispose();
    _constraints.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final response = await widget.api.request(_path);
      final control = response['control'];
      final incidents = response['incidents'];
      if (control is! Map<String, dynamic> ||
          control['enabled'] is! bool ||
          control['intervalMinutes'] is! int ||
          incidents is! List ||
          incidents.any(
            (item) =>
                item is! Map<String, dynamic> ||
                item['occurrences'] is! int ||
                (item['occurrences'] as int) < 1 ||
                item['severity'] is! String ||
                item['status'] is! String ||
                item['kind'] is! String,
          )) {
        throw const FormatException(
          'Nieprawidłowa odpowiedź systemu utrzymania.',
        );
      }
      if (!mounted) return;
      setState(() {
        _control = control;
        _incidents = incidents.cast<Map<String, dynamic>>();
        if (!_edited) {
          _enabled = control['enabled'] as bool;
          _teamId = control['teamId'] as String?;
          _interval.text = '${control['intervalMinutes']}';
        }
        _error = null;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      await _load();
      widget.onChanged();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final minutes = int.tryParse(_interval.text);
    if (minutes == null ||
        minutes < 5 ||
        minutes > 10080 ||
        (_enabled && _teamId == null)) {
      setState(
        () => _error = 'Wybierz zespół i częstotliwość od 5 do 10080 minut.',
      );
      return;
    }
    if (_enabled && _control?['enabled'] != true) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Włączyć automatyczne utrzymanie?'),
          content: const Text(
            'Lider będzie automatycznie analizował zgłoszenia i nowe funkcje, '
            'dopisywał roadmapę oraz uruchamiał boty. Praca zużywa tokeny konta '
            'i zasoby wykonawców zgodnie z obecnymi limitami. Krytyczne błędy '
            'omijają dzienny przegląd i okna pracy, ale nie przerywają aktywnego zadania. '
            'Publikację nadal zatwierdzasz Ty. Wyłączenie zatrzymuje nową pracę, '
            'nie anuluje zadań już wysłanych do wykonawców.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Włącz utrzymanie'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await _run(() async {
      await widget.api.request(
        _path,
        method: 'PUT',
        data: {
          'enabled': _enabled,
          'teamId': _teamId,
          'intervalMinutes': minutes,
        },
      );
      _edited = false;
    });
  }

  Future<void> _token() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Token raportowania'),
        content: const Text(
          'Nowy token unieważni poprzedni. Zapisz go wyłącznie w sekretach backendu '
          'utrzymywanej aplikacji — nigdy w repozytorium ani kodzie przeglądarki.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Generuj'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      final result = await widget.api.request('$_path/token', method: 'POST');
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Zapisz token — jest pokazany tylko teraz'),
          content: SelectableText(
            'Endpoint panelu: ${result['endpoint']}\n\n${result['token']}\n\n'
            'Ustaw pełny adres HTTPS panelu i ten token w konfiguracji backendu. '
            'Pakiet instalacyjny: /api/application-control/bundle.',
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: result['token'] as String),
                );
              },
              child: const Text('Kopiuj token'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Zapisane'),
            ),
          ],
        ),
      );
    });
  }

  Future<void> _feature() async {
    if (_title.text.trim().length < 3 || _description.text.trim().length < 10) {
      setState(
        () => _error = 'Podaj tytuł i opis funkcji (co najmniej 10 znaków).',
      );
      return;
    }
    _featureKey ??= newBotRequestKey();
    await _run(() async {
      final fileIds = <String>[];
      for (final attachment in _attachments) {
        final response = await widget.api.uploadWorkspaceFile(
          collection: 'projects',
          ownerId: widget.projectId,
          filename: attachment.filename,
          bytes: attachment.bytes,
        );
        final file = response['file'];
        if (file is! Map<String, dynamic> || file['id'] is! String) {
          throw const FormatException(
            'Serwer nie potwierdził zapisu załącznika.',
          );
        }
        fileIds.add(file['id'] as String);
      }
      await widget.api.request(
        '$_path/features',
        method: 'POST',
        data: {
          'requestId': _featureKey,
          'title': _title.text.trim(),
          'description': _description.text.trim(),
          'expectedBehavior': _expectedBehavior.text.trim(),
          'acceptanceCriteria': _acceptanceCriteria.text.trim(),
          'constraints': _constraints.text.trim(),
          'fileIds': fileIds,
        },
      );
      _title.clear();
      _description.clear();
      _expectedBehavior.clear();
      _acceptanceCriteria.clear();
      _constraints.clear();
      _attachments.clear();
      _featureKey = null;
    });
  }

  Future<void> _pickAttachments() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const [
          'png',
          'jpg',
          'jpeg',
          'webp',
          'gif',
          'pdf',
          'txt',
          'md',
          'csv',
          'json',
          'xml',
          'yaml',
          'yml',
          'zip',
          'docx',
        ],
      );
      if (result.isEmpty || !mounted) return;
      final selected = <({String filename, Uint8List bytes})>[];
      for (final file in result) {
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) {
          throw FormatException('Nie udało się odczytać pliku ${file.name}.');
        }
        selected.add((filename: file.name, bytes: bytes));
      }
      final allFiles = [..._attachments, ...selected];
      if (allFiles.length > 8 ||
          allFiles.fold<int>(0, (total, file) => total + file.bytes.length) >
              30 * 1024 * 1024 ||
          selected.any((file) => file.bytes.length > 10 * 1024 * 1024)) {
        throw const FormatException(
          'Możesz dodać maksymalnie 8 plików, do 10 MB każdy i 30 MB łącznie.',
        );
      }
      setState(() {
        _attachments
          ..clear()
          ..addAll(allFiles);
        _error = null;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _openAttachment(Map<String, dynamic> attachment) async {
    final id = attachment['id'];
    final filename = attachment['filename'];
    if (id is! String || filename is! String) return;
    try {
      final bytes = await widget.api.downloadWorkspaceFile(id);
      if (!mounted) return;
      final image = RegExp(
        r'\.(png|jpe?g|webp|gif)$',
        caseSensitive: false,
      ).hasMatch(filename);
      if (image) {
        await showDialog<void>(
          context: context,
          builder: (context) => Dialog(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: InteractiveViewer(
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
          ),
        );
      } else {
        await FilePicker.saveFile(fileName: filename, bytes: bytes);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się otworzyć załącznika: $error');
      }
    }
  }

  Future<void> _export() => _run(() async {
    final events = <dynamic>[];
    String? cursor;
    do {
      final page = await widget.api.request(
        '$_path/reports.json${cursor == null ? '' : '?after=${Uri.encodeComponent(cursor)}'}',
      );
      if (page['events'] is! List) {
        throw const FormatException('Nieprawidłowy raport JSON.');
      }
      events.addAll(page['events'] as List);
      cursor = page['nextCursor'] as String?;
    } while (cursor != null);
    await FilePicker.saveFile(
      fileName: 'application-control-reports.json',
      mimeType: 'application/json',
      bytes: Uint8List.fromList(
        utf8.encode(
          const JsonEncoder.withIndent('  ').convert({
            'schemaVersion': 1,
            'projectId': widget.projectId,
            'events': events,
          }),
        ),
      ),
    );
  });

  String _status(Object? value) => switch (value) {
    'OPEN' => 'Oczekuje na przegląd przez boty',
    'QUEUED' => 'Dodano do Road Map · oczekuje na lidera',
    'VERIFYING' => 'Lider i boty realizują oraz weryfikują',
    'AWAITING_RELEASE' => 'Zweryfikowano — czeka na Twoją publikację',
    'RESOLVED' => 'Naprawiono i scalono do main',
    _ => '$value',
  };

  String _phase(Object? value) => switch (value) {
    'START' => 'Przygotowanie pracy',
    'PLANNING' || 'PLANNING_SUBMITTING' => 'Planowanie przez lidera',
    'WORK' => 'Realizacja zadań przez boty',
    'PREVIEW' || 'PREVIEW_SUBMITTING' => 'Testy i podgląd',
    'READY' => 'Gotowe do zatwierdzenia',
    'RELEASING' => 'Publikowanie po Twojej zgodzie',
    'RELEASED' => 'Opublikowano',
    'ERROR' => 'Wymaga uwagi',
    _ => '$value',
  };

  String _botName(Object? value) {
    if (value is String) {
      for (final team in widget.teams) {
        for (final member in team.members) {
          if (member.botId == value) return member.name;
        }
      }
      return 'Bot $value';
    }
    return 'Bot nieprzypisany';
  }

  @override
  Widget build(BuildContext context) => WorkspacePanel(
    title: 'System kontroli i utrzymanie aplikacji',
    trailing: IconButton(
      tooltip: 'Odśwież raporty',
      onPressed: _busy ? null : _load,
      icon: const Icon(Icons.refresh),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy || (_control == null && _error == null))
          const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SelectableText(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_control != null) ...[
          WorkspaceMaintenanceOverview(
            control: _control!,
            incidents: _incidents,
          ),
          const SizedBox(height: 20),
        ],
        WorkspacePanel(
          title: 'Automatyzacja i raportowanie',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Błędy, warningi i anomalie są zapisywane jako JSON wraz ze sposobem '
                'odtworzenia. Domyślny przegląd: raz dziennie. Krytyczne zgłoszenia '
                'trafiają do kolejki natychmiast. Publikacja wymaga Twojej zgody.',
              ),
              SwitchListTile(
                title: const Text('Utrzymuj aplikację'),
                value: _enabled,
                onChanged: _busy || _control == null
                    ? null
                    : (value) => setState(() {
                        _enabled = value;
                        _edited = true;
                      }),
              ),
              DropdownButtonFormField<String>(
                key: ValueKey(_teamId),
                initialValue: widget.teams.any((team) => team.id == _teamId)
                    ? _teamId
                    : null,
                decoration: const InputDecoration(
                  labelText: 'Zespół utrzymania',
                ),
                items: widget.teams
                    .map(
                      (team) => DropdownMenuItem(
                        value: team.id,
                        child: Text(team.name),
                      ),
                    )
                    .toList(),
                onChanged: _busy
                    ? null
                    : (value) => setState(() {
                        _teamId = value;
                        _edited = true;
                      }),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _interval,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Przegląd co ile minut (1440 = dzień)',
                ),
                onChanged: (_) => _edited = true,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: _busy || _control == null ? null : _save,
                    child: const Text('Zapisz utrzymanie'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : _token,
                    child: Text(
                      _control?['tokenConfigured'] == true
                          ? 'Zmień token raportowania'
                          : 'Skonfiguruj raportowanie',
                    ),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : _export,
                    child: const Text('Pobierz raporty JSON'),
                  ),
                ],
              ),
              if (_control?['lastReviewAt'] != null)
                Text('Ostatni przegląd: ${_control!['lastReviewAt']}'),
              if (_control?['lastError'] != null)
                SelectableText(
                  '${_control!['lastError']}',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        WorkspacePanel(
          title: 'Rozwój aplikacji',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _title,
                enabled: !_busy,
                maxLength: 200,
                decoration: const InputDecoration(
                  labelText: 'Nowa funkcja — tytuł',
                ),
                onChanged: (_) => _featureKey = null,
              ),
              TextField(
                controller: _description,
                enabled: !_busy,
                minLines: 2,
                maxLines: 5,
                maxLength: 8000,
                decoration: const InputDecoration(
                  labelText: 'Zakres, oczekiwane zachowanie i kryteria odbioru',
                ),
                onChanged: (_) => _featureKey = null,
              ),
              TextField(
                controller: _expectedBehavior,
                enabled: !_busy,
                minLines: 2,
                maxLines: 4,
                maxLength: 4000,
                decoration: const InputDecoration(
                  labelText: 'Oczekiwane zachowanie po zmianie',
                  hintText: 'Opisz efekt widoczny dla użytkownika.',
                ),
                onChanged: (_) => _featureKey = null,
              ),
              TextField(
                controller: _acceptanceCriteria,
                enabled: !_busy,
                minLines: 2,
                maxLines: 4,
                maxLength: 4000,
                decoration: const InputDecoration(
                  labelText: 'Kryteria akceptacji',
                  hintText: 'Wypisz warunki, które muszą być spełnione.',
                ),
                onChanged: (_) => _featureKey = null,
              ),
              TextField(
                controller: _constraints,
                enabled: !_busy,
                minLines: 1,
                maxLines: 3,
                maxLength: 4000,
                decoration: const InputDecoration(
                  labelText: 'Ograniczenia i ryzyka',
                  hintText:
                      'Np. zgodność wsteczna, dane użytkowników, migracja.',
                ),
                onChanged: (_) => _featureKey = null,
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _pickAttachments,
                  icon: const Icon(Icons.attach_file),
                  label: Text(
                    _attachments.isEmpty
                        ? 'Dodaj pliki lub obrazy'
                        : 'Dodaj kolejne pliki (${_attachments.length}/8)',
                  ),
                ),
              ),
              if (_attachments.isNotEmpty)
                Card(
                  child: Column(
                    children: [
                      for (final (index, attachment) in _attachments.indexed)
                        ListTile(
                          leading:
                              RegExp(
                                r'\.(png|jpe?g|webp|gif)$',
                                caseSensitive: false,
                              ).hasMatch(attachment.filename)
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: Image.memory(
                                    attachment.bytes,
                                    width: 42,
                                    height: 42,
                                    fit: BoxFit.cover,
                                  ),
                                )
                              : const Icon(Icons.insert_drive_file_outlined),
                          title: Text(
                            attachment.filename,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${(attachment.bytes.length / (1024 * 1024)).toStringAsFixed(1)} MB',
                          ),
                          trailing: IconButton(
                            tooltip: 'Usuń ${attachment.filename}',
                            onPressed: _busy
                                ? null
                                : () => setState(
                                    () => _attachments.removeAt(index),
                                  ),
                            icon: const Icon(Icons.close),
                          ),
                        ),
                    ],
                  ),
                ),
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Do 8 plików: maks. 10 MB na plik i 30 MB łącznie. Obrazy oraz dokumenty zostaną przekazane zespołowi razem ze zgłoszeniem.',
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: _busy || _control?['teamId'] == null
                      ? null
                      : _feature,
                  icon: const Icon(Icons.add_task),
                  label: const Text('Przekaż funkcję liderowi'),
                ),
              ),
              if (_control?['enabled'] != true)
                const Text(
                  'Zgłoszone funkcje poczekają na włączenie utrzymania.',
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Zgłoszenia i postęp obsługi · ${_incidents.length}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Wszystkie'),
              selected: _statusFilter == null,
              onSelected: (_) => setState(() => _statusFilter = null),
            ),
            for (final entry in maintenanceStatuses.entries)
              ChoiceChip(
                label: Text(entry.value),
                selected: _statusFilter == entry.key,
                onSelected: (_) => setState(() => _statusFilter = entry.key),
              ),
            FilterChip(
              label: const Text('Tylko krytyczne'),
              selected: _criticalOnly,
              onSelected: (value) => setState(() => _criticalOnly = value),
            ),
          ],
        ),
        if (_incidents.isNotEmpty && !_incidents.any(_matchesFilter))
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text('Brak zgłoszeń pasujących do filtrów.'),
          ),
        if (_control == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text(
              _error == null ? 'Wczytywanie zgłoszeń…' : 'Zgłoszenia są niedostępne. Odśwież raporty, aby spróbować ponownie.',
            ),
          )
        else if (_incidents.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text(
              'Nie ma jeszcze błędów, warningów ani zgłoszonych funkcji.',
            ),
          ),
        for (final incident in _incidents.where(_matchesFilter))
          Card(
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              leading: Icon(
                incident['severity'] == 'CRITICAL' ||
                        incident['severity'] == 'HIGH'
                    ? Icons.error
                    : incident['severity'] == 'LOW'
                    ? Icons.info_outline
                    : Icons.warning_amber,
                color:
                    incident['severity'] == 'CRITICAL' ||
                        incident['severity'] == 'HIGH'
                    ? Theme.of(context).colorScheme.error
                    : Theme.of(context).colorScheme.tertiary,
              ),
              title: Text('[${incident['severity']}] ${incident['title']}'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(_status(incident['status'])),
                    ),
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.repeat, size: 16),
                      label: Text('${incident['occurrences']} wystąpień'),
                    ),
                    if (incident['lastSeenAt'] is String)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.schedule, size: 16),
                        label: Text(
                          (incident['lastSeenAt'] as String).split('T').first,
                        ),
                      ),
                  ],
                ),
              ),
              children: [
                if (incident['maintenanceProgress'] is Map)
                  Builder(
                    builder: (context) {
                      final progress = Map<String, dynamic>.from(
                        incident['maintenanceProgress'] as Map,
                      );
                      final tasks = progress['tasks'] is List
                          ? progress['tasks'] as List
                          : const [];
                      final matchingTeams = widget.teams
                          .where((team) => team.id == progress['teamId'])
                          .toList();
                      final teamName = matchingTeams.isEmpty
                          ? 'zespół utrzymania'
                          : matchingTeams.first.name;
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.smart_toy_outlined),
                              title: Text(
                                '${_phase(progress['phase'])} · $teamName',
                              ),
                              subtitle: progress['summary'] is String
                                  ? Text(progress['summary'] as String)
                                  : null,
                            ),
                            for (final task in tasks.whereType<Map>())
                              ListTile(
                                dense: true,
                                leading: Icon(
                                  task['state'] == 'COMPLETED'
                                      ? Icons.check_circle_outline
                                      : Icons.pending_outlined,
                                ),
                                title: Text('${task['title']}'),
                                subtitle: Text(
                                  'Stan: ${task['state']} · ${_botName(task['botId'])}',
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                if (incident['report'] is Map &&
                    (incident['report'] as Map)['attachments'] is List)
                  for (final attachment
                      in ((incident['report'] as Map)['attachments'] as List)
                          .whereType<Map>())
                    ListTile(
                      leading: const Icon(Icons.attach_file),
                      title: Text('${attachment['filename']}'),
                      subtitle: Text(
                        '${((attachment['sizeBytes'] as num?) ?? 0) ~/ 1024} KB · materiał przekazany botom',
                      ),
                      trailing: IconButton(
                        tooltip: 'Otwórz ${attachment['filename']}',
                        onPressed: () => _openAttachment(
                          Map<String, dynamic>.from(attachment),
                        ),
                        icon: const Icon(Icons.open_in_new),
                      ),
                    ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(
                    const JsonEncoder.withIndent('  ').convert({
                      'report': incident['report'],
                      'verification': incident['verification'],
                    }),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  bool _matchesFilter(Map<String, dynamic> incident) =>
      (_statusFilter == null || incident['status'] == _statusFilter) &&
      (!_criticalOnly || incident['severity'] == 'CRITICAL');
}
