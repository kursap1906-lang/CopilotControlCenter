import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api.dart';
import 'workspace_data.dart';
import 'workspace_roadmap.dart';
import 'workspace_status.dart';

String _phaseLabel(String phase) => switch (phase) {
  'PLANNING' => 'Planowanie',
  'WORK' => 'Praca botów',
  'REVIEW' => 'Review',
  'READY' => 'Gotowy do sprawdzenia',
  'ERROR' => 'Wymaga uwagi',
  'STOPPED' => 'Zatrzymany',
  'RELEASED' => 'Opublikowany',
  _ => phase,
};

bool _hasCurrentTaskAcceptance(Map<String, dynamic> item) {
  final acceptance = item['ownerAcceptance'];
  return item['ownerAcceptanceCurrent'] == true &&
      item['integratedSha'] is String &&
      item['taskUpdatedAt'] is String &&
      acceptance is Map &&
      acceptance['sha'] == item['integratedSha'] &&
      acceptance['taskUpdatedAt'] == item['taskUpdatedAt'];
}

String _executionItemStatus(
  Map<String, dynamic> item,
  Map<String, dynamic>? run,
) {
  if (run?['isSource'] == true &&
      run?['milestoneId'] is String &&
      item['state'] == 'COMPLETED') {
    return _hasCurrentTaskAcceptance(item) ? 'APPROVED' : 'WAITING_APPROVAL';
  }
  return item['state'] as String? ?? 'UNKNOWN';
}

class WorkspaceTeamControl extends StatefulWidget {
  const WorkspaceTeamControl({
    required this.team,
    required this.api,
    required this.onChanged,
    required this.onCoordinationChanged,
    this.milestoneId,
    this.showRoadmap = false,
    this.sourceMode = false,
    super.key,
  });
  final WorkspaceTeam team;
  final ApiClient api;
  final VoidCallback onChanged;
  final ValueChanged<bool> onCoordinationChanged;
  final String? milestoneId;
  final bool showRoadmap;
  final bool sourceMode;
  @override
  State<WorkspaceTeamControl> createState() => _WorkspaceTeamControlState();
}

class _WorkspaceTeamControlState extends State<WorkspaceTeamControl> {
  Timer? _timer;
  bool _busy = false;
  String? _error;
  String _leaderProvider = 'GITHUB';
  bool _providerEdited = false;
  bool _leaderLocked = false;
  String? _startRequestKey;
  Map<String, dynamic>? _execution;
  Map<String, dynamic>? _buildDetails;
  String? _milestoneId;
  List<({String id, String title, int number, bool hasStart})> _sourceStages =
      [];
  String get _path => '/workspace/teams/${widget.team.id}/execution';

  @override
  void initState() {
    super.initState();
    _milestoneId = widget.milestoneId;
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_busy) _load();
    });
  }

  @override
  void didUpdateWidget(covariant WorkspaceTeamControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.milestoneId != oldWidget.milestoneId) {
      _milestoneId = widget.milestoneId;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final response = await widget.api.request(_path);
      final roadmap = widget.sourceMode
          ? await widget.api.request(
              '/workspace/teams/${widget.team.id}/roadmap',
            )
          : null;
      final stages = <({String id, String title, int number, bool hasStart})>[];
      if (roadmap != null) {
        final rawStages = roadmap['sourceStages'];
        if (rawStages is! List) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Nieprawidłowa lista etapów Source.',
          );
        }
        for (final stage in rawStages) {
          if (stage is! Map ||
              stage['id'] is! String ||
              stage['title'] is! String ||
              stage['number'] is! int ||
              stage['hasStart'] is! bool ||
              stage['status'] is! String) {
            throw const ApiException(
              'INVALID_WORKSPACE_RESPONSE',
              'Nieprawidłowy etap Source.',
            );
          }
          if (stage['status'] != 'APPROVED') {
            stages.add((
              id: stage['id'] as String,
              title: stage['title'] as String,
              number: stage['number'] as int,
              hasStart: stage['hasStart'] as bool,
            ));
          }
        }
      }
      final execution = response['execution'];
      if (execution != null &&
          (execution is! Map<String, dynamic> ||
              execution['phase'] is! String ||
              execution['items'] is! List ||
              execution['events'] is! List)) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Nieprawidłowy stan koordynatora zespołu.',
        );
      }
      if (mounted) {
        final changed = jsonEncode(execution) != jsonEncode(_execution);
        setState(() {
          _execution = execution as Map<String, dynamic>?;
          if (execution != null) _startRequestKey = null;
          if (widget.sourceMode) {
            _sourceStages = stages;
            if (!stages.any((stage) => stage.id == _milestoneId)) {
              _milestoneId = stages.firstOrNull?.id;
            }
          }
          _leaderLocked = response['leaderLocked'] == true;
          if ((_leaderLocked || !_providerEdited) &&
              ['GITHUB', 'OPENAI'].contains(response['leaderProvider'])) {
            _leaderProvider = response['leaderProvider'] as String;
          }
          _error = null;
        });
        final phase = _execution?['phase'];
        widget.onCoordinationChanged(
          phase != null && !['STOPPED', 'RELEASED'].contains(phase),
        );
        if (changed) widget.onChanged();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _action(
    String action,
    String confirmation, {
    Map<String, dynamic>? data,
  }) async {
    final provider = action == 'start'
        ? _leaderProvider
        : _execution?['leaderProvider'] ?? _leaderProvider;
    if (provider == 'OPENAI' &&
        {'start', 'resume', 'revise-milestone'}.contains(action)) {
      try {
        final wallet = await widget.api.request('/workspace/tokens');
        final available = wallet['available'];
        final maximum = wallet['automationMaximumTokens'];
        if (available is! num || maximum is! num) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Nie udało się odczytać salda i wyceny pracy lidera.',
          );
        }
        confirmation =
            '$confirmation\n\nDostępne: ${available.ceil()} tokenów. '
            'Automatyczne decyzje lidera zużywają tokeny konta: maksymalna rezerwacja '
            '${maximum.ceil()} tokenów na decyzję. '
            'Potwierdzenie zezwala na kolejne decyzje w trakcie tej pracy; '
            'każda rozliczana jest według rzeczywistego zużycia API. '
            'Przy braku środków lider zatrzyma się. GitHub rozlicza pracę wykonawców osobno.';
        if (!mounted) return;
      } on Exception catch (error) {
        if (mounted) setState(() => _error = error.toString());
        return;
      }
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Potwierdź działanie'),
        content: Text(confirmation),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Potwierdzam'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final requestData = <String, dynamic>{...?data};
      if (action == 'start') {
        final requestKey = _startRequestKey ??= _newStartRequestKey();
        requestData['requestKey'] = requestKey;
      }
      await widget.api.request(
        '$_path/$action',
        method: 'POST',
        data: requestData,
      );
      if (action == 'start') _startRequestKey = null;
      await _load();
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () =>
              _error = '$error\nSprawdź stan GitHub przed ponowieniem zapisu.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _newStartRequestKey() {
    final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final value = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }

  Future<void> _approveMilestone() async {
    final execution = _execution;
    final sha = execution?['milestoneSha'];
    final rawItems = execution?['items'];
    if (sha is! String || rawItems is! List) {
      setState(
        () => _error = 'Brakuje danych ukończonego etapu. Odśwież widok.',
      );
      return;
    }
    final items = rawItems.whereType<Map<String, dynamic>>().toList();
    final ratings = <String, String>{};
    final reasons = <String, TextEditingController>{};
    for (final item in items) {
      final taskId = item['taskId'];
      final previous = item['feedback'];
      if (taskId is! String || previous is! Map<String, dynamic>) continue;
      if (previous['rating'] is String)
        ratings[taskId] = previous['rating'] as String;
      if (previous['reason'] is String) {
        reasons[taskId] = TextEditingController(
          text: previous['reason'] as String,
        );
      }
    }
    final feedback = await showDialog<List<Map<String, dynamic>>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, updateDialog) {
          final invalidReason = ratings.entries.any(
            (entry) =>
                entry.value == 'DOWN' &&
                (reasons[entry.key]?.text.trim().length ?? 0) < 10,
          );
          return AlertDialog(
            title: const Text('Ocena pracy botów'),
            content: SizedBox(
              width: 620,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Ocena jest opcjonalna. Przy 👎 uzasadnienie i zredagowane logi zadania trafią na serwer na 12 miesięcy. Sekrety i tokeny są usuwane; logi nie są wysyłane do zewnętrznego modelu.',
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final item in items)
                          if (item['taskId'] is String) ...[
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                item['title']?.toString() ?? 'Zadanie',
                              ),
                              subtitle: Text(
                                'Bot: ${item['botName'] ?? item['botId'] ?? 'nieznany'}',
                              ),
                              trailing: Wrap(
                                spacing: 4,
                                children: [
                                  IconButton(
                                    tooltip: 'Dobra praca',
                                    isSelected: ratings[item['taskId']] == 'UP',
                                    selectedIcon: const Icon(
                                      Icons.thumb_up,
                                      color: Color(0xff36b37e),
                                    ),
                                    icon: const Icon(Icons.thumb_up_outlined),
                                    onPressed: () => updateDialog(() {
                                      ratings[item['taskId'] as String] = 'UP';
                                    }),
                                  ),
                                  IconButton(
                                    tooltip: 'Wymaga poprawy',
                                    isSelected:
                                        ratings[item['taskId']] == 'DOWN',
                                    selectedIcon: const Icon(
                                      Icons.thumb_down,
                                      color: Color(0xffe5484d),
                                    ),
                                    icon: const Icon(Icons.thumb_down_outlined),
                                    onPressed: () => updateDialog(() {
                                      ratings[item['taskId'] as String] =
                                          'DOWN';
                                      reasons.putIfAbsent(
                                        item['taskId'] as String,
                                        TextEditingController.new,
                                      );
                                    }),
                                  ),
                                ],
                              ),
                            ),
                            if (ratings[item['taskId']] == 'DOWN')
                              TextField(
                                controller: reasons.putIfAbsent(
                                  item['taskId'] as String,
                                  TextEditingController.new,
                                ),
                                minLines: 2,
                                maxLines: 4,
                                maxLength: 2000,
                                decoration: const InputDecoration(
                                  labelText:
                                      'Co poszło nie tak? (min. 10 znaków)',
                                  border: OutlineInputBorder(),
                                ),
                                onChanged: (_) => updateDialog(() {}),
                              ),
                            const Divider(),
                          ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Anuluj'),
              ),
              FilledButton(
                onPressed: invalidReason
                    ? null
                    : () => Navigator.pop(
                        context,
                        ratings.entries
                            .map(
                              (entry) => {
                                'taskId': entry.key,
                                'rating': entry.value,
                                if (entry.value == 'DOWN')
                                  'reason': reasons[entry.key]!.text.trim(),
                              },
                            )
                            .toList(),
                      ),
                child: const Text('Dalej'),
              ),
            ],
          );
        },
      ),
    );
    for (final controller in reasons.values) {
      controller.dispose();
    }
    if (!mounted || feedback == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Potwierdzić etap?'),
        content: Text(
          execution?['sourceStagingSha'] is String
              ? 'Potwierdzasz przetestowanie tego commita na staging? Akceptacja zleci automatyczne opublikowanie dokładnie tej wersji na main i wdrożenie produkcji.'
              : 'Po ponownej weryfikacji GitHub etap zostanie scalony na gałąź testową. Gałąź main pozostanie bez zmian.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Wróć'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Potwierdzam'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (feedback.isNotEmpty) {
        await widget.api.request(
          '$_path/feedback',
          method: 'POST',
          data: {'feedback': feedback},
        );
      }
      await widget.api.request(
        '$_path/approve-milestone',
        method: 'POST',
        data: {'sha': sha, 'confirmed': true},
      );
      await _load();
      widget.onChanged();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(String value) async {
    final url = Uri.tryParse(value);
    if (url == null ||
        url.scheme != 'https' ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        !await launchUrl(url, mode: LaunchMode.externalApplication)) {
      if (mounted) {
        setState(() => _error = 'Nie udało się otworzyć adresu HTTPS.');
      }
    }
  }

  Future<void> _inspectBuild() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await widget.api.request('$_path/build');
      if (response['technologies'] is! List ||
          response['configurations'] is! List ||
          response['jobs'] is! List ||
          response['artifacts'] is! List ||
          response['verification'] is! Map<String, dynamic>) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Nieprawidłowy raport kompilacji.',
        );
      }
      if (mounted) setState(() => _buildDetails = response);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reconcile(
    Map<String, dynamic> run,
    List<Map<String, dynamic>> items,
  ) async {
    final pending = items
        .where((item) => ['SUBMITTING', 'MERGING'].contains(item['state']))
        .firstOrNull;
    final key =
        pending?['key'] as String? ??
        (run['milestonePull'] != null
            ? 'milestone'
            : run['leaderTaskId'] == null
            ? 'leader'
            : 'release');
    final bool hasRecoveryMarker;
    if (key == 'leader') {
      hasRecoveryMarker = run['leaderSubmissionMarker'] is String;
    } else if (pending?['taskIdExternal'] != null) {
      hasRecoveryMarker = pending?['reviewSubmissionMarker'] is String;
    } else {
      hasRecoveryMarker = pending?['submissionMarker'] is String;
    }
    final showLegacyRecoveryDialog =
        pending?['state'] != 'MERGING' &&
        !['release', 'milestone'].contains(key) &&
        !hasRecoveryMarker;
    final controller = TextEditingController();
    String? remoteId;
    if (showLegacyRecoveryDialog) {
      final dialog = DialogRoute<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Sprawdź poprzednie zadanie'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Krok: $key. Panel najpierw wyszuka zadanie w repozytorium po gałęzi i czasie. Jeśli nie znajdzie dokładnie jednego wyniku, możesz wkleić ID z GitHub. Nie uruchomimy duplikatu.',
              ),
              TextField(
                controller: controller,
                decoration: const InputDecoration(
                  labelText: 'GitHub task ID (opcjonalnie)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('Sprawdź GitHub'),
            ),
          ],
        ),
      );
      remoteId = await Navigator.of(context).push(dialog);
      await dialog.completed;
    }

    controller.dispose();
    if (!mounted || showLegacyRecoveryDialog && remoteId == null) return;
    await _action(
      'reconcile',
      key == 'milestone'
          ? 'Sprawdź PR #${run['milestonePull']} na GitHub. Jeśli nadal jest otwarty, scal go ręcznie. Panel zweryfikuje stan przed oznaczeniem etapu jako zatwierdzonego.'
          : pending?['state'] == 'MERGING'
          ? 'Sprawdź PR #${pending?['pullNumber']} na GitHub. Panel odczyta jego stan i nie ponowi scalania.'
          : hasRecoveryMarker
          ? 'Przeszukaj GitHub w poszukiwaniu zadania z zapamiętanym znacznikiem i oczekiwaną gałęzią. Powiąż wyłącznie jedno dokładne dopasowanie; przy braku lub wielu wynikach pozostaw wykonanie zablokowane. Nie wysyłaj nowego zadania.'
          : 'Przeszukaj GitHub po repozytorium, gałęzi i czasie utworzenia; powiąż tylko jedno dopasowanie. Możesz podać ID ręcznie, jeśli automatyczne wyszukiwanie nie da jednoznacznego wyniku. Nie wysyłaj nowego zadania.',
      data: {
        'key': key,
        if (showLegacyRecoveryDialog && remoteId?.isNotEmpty == true)
          'remoteTaskId': remoteId,
      },
    );
  }

  Future<void> _revise() async {
    final controller = TextEditingController();
    final dialog = DialogRoute<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Poprawki całego etapu'),
        content: TextField(
          controller: controller,
          minLines: 3,
          maxLines: 8,
          maxLength: 4000,
          decoration: const InputDecoration(
            labelText: 'Co lider i zespół mają poprawić? (min. 10 znaków)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().length >= 10) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('Przekaż liderowi'),
          ),
        ],
      ),
    );
    final reason = await Navigator.of(context).push(dialog);
    await dialog.completed;
    controller.dispose();
    if (reason != null && mounted) {
      await _action(
        'revise-milestone',
        _execution?['leaderProvider'] == 'OPENAI'
            ? 'Przekazać uwagi liderowi OpenRouter? W godzinach pracy przygotuje małe zadania odpowiednich specjalistów, zależności i testy. Poprawki pozostaną na gałęziach wykonawców i zostaną zintegrowane w tym samym etapie; main wymaga osobnej zgody.'
            : 'Przekazać poprawki liderowi na tej samej wspólnej gałęzi etapu?',
        data: {'reason': reason},
      );
    }
  }

  Future<void> _requestTaskChanges(Map<String, dynamic> item) async {
    final controller = TextEditingController();
    final dialog = DialogRoute<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, updateDialog) => AlertDialog(
          title: Text('Poprawki: ${item['title']}'),
          content: TextField(
            controller: controller,
            minLines: 3,
            maxLines: 8,
            maxLength: 1500,
            decoration: const InputDecoration(
              labelText: 'Co należy poprawić? (min. 10 znaków)',
            ),
            onChanged: (_) => updateDialog(() {}),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: controller.text.trim().length < 10
                  ? null
                  : () => Navigator.pop(context, controller.text.trim()),
              child: const Text('Przekaż poprawki'),
            ),
          ],
        ),
      ),
    );
    final reason = await Navigator.of(context).push(dialog);
    await dialog.completed;
    controller.dispose();
    final sha = item['integratedSha'];
    final version = item['taskUpdatedAt'];
    if (reason != null && mounted && sha is String && version is String) {
      await _action(
        'request-task-changes',
        'Zlecić poprawki tylko dla tego zadania? Pozostałe zaakceptowane zadania zachowają swoje decyzje; ten SHA i wersja zostaną unieważnione.',
        data: {
          'key': item['key'],
          'sha': sha,
          'version': version,
          'reason': reason,
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final run = _execution;
    final phase = run?['phase'] as String?;
    final active = phase != null && !['STOPPED', 'RELEASED'].contains(phase);
    final items = (run?['items'] as List? ?? [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final preview = run?['preview'] is Map<String, dynamic>
        ? run!['preview'] as Map<String, dynamic>
        : null;
    final events = (run?['events'] as List? ?? [])
        .whereType<Map<String, dynamic>>()
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showRoadmap)
          WorkspaceRoadmap(
            teamId: widget.team.id,
            api: widget.api,
            onSelected: (id) => setState(() => _milestoneId = id),
          ),
        Text(
          'Sterowanie zespołem',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(
          (_execution?['leaderProvider'] ?? _leaderProvider) == 'OPENAI'
              ? 'Wybierz zaakceptowany etap Road Map. Lider OpenRouter uruchamia gotowe zadania przez Copilot SDK z centralnym kluczem OpenRouter BYOK. Równoległość wymaga różnych botów i rozłącznych zakresów plików. Wyniki SDK wymagają przeglądu, push i PR. PR są kolejno integrowane na gałęzi etapu; przejście na test i main wymaga Twojej zgody. Statusy odświeżane co 15 sekund.'
              : 'Wybierz etap Road Map. Lider planuje i uruchamia boty po kolei na wspólnej gałęzi; każdy czyta dokumentację i handoffy poprzedników. Ty zatwierdzasz cały etap, nie pojedyncze zadania. Statusy odświeżane automatycznie co 15 sekund.',
        ),
        if (widget.sourceMode)
          DropdownButtonFormField<String>(
            key: ValueKey('source-stage-${_milestoneId ?? 'none'}'),
            initialValue: _milestoneId,
            decoration: const InputDecoration(labelText: 'Etap Source'),
            items: [
              for (final stage in _sourceStages)
                DropdownMenuItem(
                  value: stage.id,
                  child: Text(
                    '${stage.number}. ${stage.title}${stage.hasStart ? '' : ' — dodaj Start'}',
                  ),
                ),
            ],
            onChanged: active
                ? null
                : (value) => setState(() => _milestoneId = value),
          ),
        Card(
          margin: const EdgeInsets.symmetric(vertical: 14),
          color: Theme.of(context).colorScheme.primaryContainer
              .withValues(alpha: 0.32),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      active ? Icons.sync : Icons.groups_2_outlined,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        active ? 'Zespół pracuje' : 'Gotowi do pracy',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        phase == null ? 'Nieuruchomiony' : _phaseLabel(phase),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final sideBySide = constraints.maxWidth >= 540;
                    final width = sideBySide
                        ? (constraints.maxWidth - 10) / 2
                        : constraints.maxWidth;
                    final startButton = SizedBox(
                      width: width,
                      height: 58,
                      child: FilledButton.icon(
                        onPressed:
                            _busy ||
                                active ||
                                (widget.sourceMode &&
                                    !_sourceStages.any(
                                      (stage) =>
                                          stage.id == _milestoneId &&
                                          stage.hasStart,
                                    ))
                            ? null
                            : () => _action(
                                'start',
                                _leaderProvider == 'OPENAI'
                                    ? 'Uruchomić zaakceptowane taski etapu? Lider i sesje Copilot SDK korzystają z centralnego portfela OpenRouter. Osobne gałęzie wykonawców będą integrowane na gałęzi etapu po review i CI. Test i main wymagają osobnej zgody.'
                                    : 'Uruchomić cały zespół? Lider przygotuje plan i uruchomi potrzebne boty przez Copilot SDK z centralnym kluczem OpenRouter BYOK. Sesje mogą zużywać kredyty OpenRouter. Zwykłe PR będą scalane na gałąź testową po review lidera i CI. Main pozostanie bez zmian.',
                                data: {
                                  if (_milestoneId != null)
                                    'milestoneId': _milestoneId,
                                  'leaderProvider': _leaderProvider,
                                },
                              ),
                        icon: const Icon(Icons.play_arrow_rounded, size: 25),
                        label: const Text(
                          'Start zespołu',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    );
                    final buildButton = SizedBox(
                      width: width,
                      height: 58,
                      child: OutlinedButton.icon(
                        onPressed:
                            _busy ||
                                (!active && run?['milestoneApproved'] != true)
                            ? null
                            : () => _action(
                                'preview',
                                'Zbudować aktualną aplikację z gałęzi bieżącego etapu (albo test po zatwierdzeniu) na GitHub Actions? Workflow zapisany przez programistów ma uruchomić aplikację i opublikować link do testów. Podgląd będzie publiczny. Brak konfiguracji lub hostingu zostanie pokazany jako błąd, nie jako działający podgląd.',
                              ),
                        icon: const Icon(Icons.rocket_launch_outlined),
                        label: const Text(
                          'Kompilacja / podgląd projektu',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    );
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [startButton, buildButton],
                    );
                  },
                ),
                if (active && run?['waitingReason'] is String) ...[
                  const SizedBox(height: 10),
                  Text(run!['waitingReason'] as String),
                ],
              ],
            ),
          ),
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 12),
          title: const Text('Ustawienia lidera i sterowanie zaawansowane'),
          subtitle: Text(
            _leaderLocked
                ? 'Lider OpenRouter · ustawienie zablokowane'
                : 'Lider: ${_leaderProvider == 'OPENAI' ? 'OpenRouter' : 'Copilot SDK'}',
          ),
          children: [
            if (!active)
              DropdownButtonFormField<String>(
                key: ValueKey(_leaderProvider),
                isExpanded: true,
                initialValue: _leaderProvider,
                decoration: const InputDecoration(
                  labelText: 'Wykonawczy lider zespołu',
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'GITHUB',
                    child: Text('GitHub — dotychczasowy plan i wspólna gałąź'),
                  ),
                  DropdownMenuItem(
                    value: 'OPENAI',
                    child: Text(
                      'OpenRouter — zaakceptowane taski i raporty wykonawców',
                    ),
                  ),
                ],
                onChanged: _busy || _leaderLocked
                    ? null
                    : (value) {
                        if (value != null) {
                          setState(() {
                            _leaderProvider = value;
                            _providerEdited = true;
                          });
                        }
                      },
              ),
            if (_leaderLocked)
              const Text(
                'Lider OpenRouter jest obowiązkowy. Konto GitHub służy wyłącznie do operacji na repozytorium (odczyt, commit, push), nie do uruchamiania lidera.',
              ),
            if (run != null)
              SelectableText(
                'Stan: $phase\nGałąź testowa: ${run['testBranch']}\nLider: ${widget.team.members.where((member) => member.botId == run['leaderBotId']).firstOrNull?.name ?? run['leaderBotId']}',
              ),
            if (run?['planSummary'] is String)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Plan i pokrycie wymagań lidera'),
                children: [SelectableText(run!['planSummary'] as String)],
              ),
            IconButton(
              onPressed: _busy ? null : _load,
              tooltip: 'Odśwież koordynatora',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
        if (run?['autoAdvance'] is Map &&
            run?['autoAdvance']['status'] == 'PENDING')
          Text(
            'Etap ${run?['autoAdvance']['milestoneId']} zostanie uruchomiony automatycznie po weryfikacji bramek.',
          ),
        if (run?['autoAdvance'] is Map &&
            run?['autoAdvance']['status'] == 'BLOCKED')
          SelectableText(
            'Automatyczne uruchomienie kolejnego etapu zostało zablokowane: ${run?['autoAdvance']['error'] ?? 'Odśwież stan i uruchom etap ręcznie.'}',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (run?['ownerRevision'] != null)
          Text(
            phase == 'ERROR'
                ? 'Plan poprawek zatrzymany. Sprawdź błąd lidera; nie uruchomiono wykonawców poprawek.'
                : 'Uwagi zapisane. Lider planuje zadania poprawek w godzinach pracy; '
                      'wynik pojawi się automatycznie. Nie uruchomiono jeszcze wykonawców poprawek.',
          ),
        if (phase == 'ERROR' &&
            run?['ownerRevision'] != null &&
            run?['uncertain'] != true &&
            (run?['error'] as String? ?? '').startsWith(
              'OWNER_REVISION_REQUIRES_APPROVAL:',
            ))
          OutlinedButton(
            onPressed: _busy ? null : _revise,
            child: const Text('Zmień zablokowane uwagi'),
          ),
        if (_error != null)
          SelectableText(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (run?['uncertain'] == true)
          const Text(
            'Wysyłka mogła dotrzeć do GitHub, ale panel nie otrzymał potwierdzenia. Użyj „Start zespołu” — system automatycznie sprawdzi poprzednią wysyłkę i wznowi znalezione zadanie. Ponowi wysyłkę tylko po bezpiecznej weryfikacji braku zadania, PR i własnych commitów. Jeśli stan pozostaje niejednoznaczny, niczego nie wyśle.',
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (run != null)
              OutlinedButton.icon(
                onPressed: _busy ? null : _inspectBuild,
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Konfiguracja, testy i artefakty'),
              ),
            if (run?['leaderProvider'] == 'OPENAI' &&
                run?['milestoneApproved'] != true &&
                ['ERROR', 'READY'].contains(phase) &&
                preview?['success'] != true &&
                items.every((item) => item['state'] == 'COMPLETED'))
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _action(
                        'build-repair',
                        'Przekazać rzeczywisty raport błędu lub brak konfiguracji liderowi i zatwierdzić jedno zadanie naprawcze? Bot wykona je zdalnie, zgodnie z kalendarzem i budżetem. Nie nastąpi merge do test/main.',
                        data: {'confirmed': true},
                      ),
                child: const Text('Przekaż naprawę kompilacji liderowi'),
              ),
            if (preview?['success'] == true && preview?['url'] is String)
              FilledButton.tonalIcon(
                onPressed: () => _open(preview!['url'] as String),
                icon: const Icon(Icons.open_in_new),
                label: const Text('Otwórz aplikację do testów'),
              ),
            if (preview?['buildUrl'] is String)
              TextButton(
                onPressed: () => _open(preview!['buildUrl'] as String),
                child: const Text('Logi kompilacji'),
              ),
            if (phase == 'READY' &&
                preview?['success'] == true &&
                (run?['milestoneId'] == null ||
                    run?['milestoneApproved'] == true))
              FilledButton.icon(
                onPressed: _busy
                    ? null
                    : () => _action(
                        'release',
                        'Potwierdzasz, że przetestowałeś aplikację dla commita ${preview!['sha']} i zatwierdzasz scalenie gałęzi testowej do main? Operacja tworzy/używa PR i respektuje zabezpieczenia GitHuba.',
                        data: {'sha': preview['sha'], 'confirmed': true},
                      ),
                icon: const Icon(Icons.merge),
                label: const Text('Zatwierdź i przenieś do main'),
              ),
            if (phase == 'ERROR' && run?['uncertain'] != true)
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _action(
                        'resume',
                        'Sprawdziłeś i usunąłeś przyczynę blokady na GitHub? Koordynator wznowi odczyt i pracę od zapisanego kroku. Niepotwierdzone zgłoszenia wymagają osobnego wyjaśnienia i nie będą ponawiane.',
                      ),
                child: const Text('Wznów po usunięciu blokady'),
              ),
            if (run?['milestoneId'] != null &&
                run?['milestoneApproved'] != true &&
                phase == 'READY') ...[
              FilledButton(
                onPressed: _busy || run?['milestoneSha'] == null
                    ? null
                    : _approveMilestone,
                child: const Text('Oceń zadania i zatwierdź etap'),
              ),
              OutlinedButton(
                onPressed: _busy ? null : _revise,
                child: const Text('Wprowadź poprawki etapu'),
              ),
            ],
            if (active)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _action(
                        'stop',
                        'Zatrzymać koordynatora? Już wysłane zadania nie są automatycznie anulowane. Sprawdź i zakończ wykonania SDK przed nowym uruchomieniem.',
                      ),
                child: const Text('Zatrzymaj koordynację'),
              ),
            if (run?['uncertain'] == true)
              OutlinedButton(
                onPressed: _busy ? null : () => _reconcile(run!, items),
                child: Text(
                  run?['milestonePull'] != null
                      ? 'Sprawdź scalanie etapu na GitHub'
                      : 'Sprawdź zadanie na GitHub',
                ),
              ),
            IconButton(
              onPressed: _busy ? null : _load,
              tooltip: 'Odśwież koordynatora',
              icon: const Icon(Icons.refresh),
            ),
            TextButton.icon(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) =>
                    _TeamMessageHistory(api: widget.api, team: widget.team),
              ),
              icon: const Icon(Icons.forum_outlined),
              label: const Text('Pełna historia komunikacji'),
            ),
          ],
        ),
        if (run != null) ...[
          if (preview?['verification'] is Map)
            Text('Weryfikacja Actions: ${preview!['verification']}'),
          if (_buildDetails != null)
            ExpansionTile(
              initiallyExpanded: true,
              title: const Text('Konfiguracja i dowody GitHub Actions'),
              children: [
                Text(
                  'Technologie: ${(_buildDetails!['technologies'] as List).join(", ")}',
                ),
                SelectableText(
                  'Konfiguracje: ${(_buildDetails!['configurations'] as List).join(", ")}',
                ),
                SelectableText(
                  'Aktualny SHA: ${_buildDetails!['sha']}\nSHA wyników: ${_buildDetails!['verificationSha'] ?? "brak uruchomienia"}',
                ),
                const Text(
                  'ccc-build = kompilacja; ccc-tests = testy automatyczne; ccc-runtime = test uruchomienia. not_reported oznacza brak osobnego dowodu, nie sukces. Wyniki to konkluzje zdefiniowanych zadań Actions, nie niezależny audyt ich kodu.',
                ),
                Text('${_buildDetails!['verification']}'),
                if (_buildDetails!['jobsTruncated'] == true ||
                    _buildDetails!['artifactsTruncated'] == true)
                  const Text(
                    'GitHub zwrócił niepełną listę. Sprawdź pełny raport w Actions.',
                  ),
                for (final job in _buildDetails!['jobs'] as List)
                  TextButton(
                    onPressed: () => _open(job['html_url'] as String),
                    child: Text(
                      '${job['name']}: ${job['conclusion'] ?? job['status']} — logi i ostrzeżenia',
                    ),
                  ),
                for (final artifact in _buildDetails!['artifacts'] as List)
                  TextButton(
                    onPressed: artifact['expired'] == true
                        ? null
                        : () => _open(artifact['url'] as String),
                    child: Text(
                      'Artefakt ${artifact['name']} (${artifact['size_in_bytes']} B)${artifact['expired'] == true ? " — wygasł" : ""}',
                    ),
                  ),
              ],
            ),
          if (run['waitingReason'] is String)
            Text(run['waitingReason'] as String),
          for (final message in (run['messages'] as List? ?? []).reversed)
            ExpansionTile(
              title: Text('Komunikacja · ${message['createdAt']}'),
              subtitle: Text(
                '${message['botId']} → ${message['recipientBotId'] ?? 'zespół'}',
              ),
              children: [
                SelectableText(message['content'] as String),
                if (message['payload'] != null)
                  SelectableText(
                    const JsonEncoder.withIndent('  ')
                        .convert(message['payload']),
                  ),
              ],
            ),
          if (run['error'] is String)
            SelectableText(
              run['error'] as String,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          for (final member in widget.team.members)
            Builder(
              builder: (context) {
                final assigned = items
                    .where((item) => item['botId'] == member.botId)
                    .toList();
                final completed = assigned
                    .where((item) => item['state'] == 'COMPLETED')
                    .length;
                final working = assigned.any(
                  (item) => [
                    'RUNNING',
                    'REVIEWING',
                    'SUBMITTING',
                  ].contains(item['state']),
                );
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${member.name}: $completed/${assigned.length} zadań zakończonych${working ? ' · pracuje / review' : ''}',
                      ),
                      LinearProgressIndicator(
                        value: assigned.isEmpty
                            ? 0
                            : completed / assigned.length,
                        semanticsLabel: 'Ukończone zadania bota ${member.name}',
                      ),
                    ],
                  ),
                );
              },
            ),
          for (final item in items)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${item['title']} · ${_executionItemStatus(item, run)}',
                      style: TextStyle(
                        color: workspaceStatusColor(
                          _executionItemStatus(item, run),
                        ),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: item['state'] == 'COMPLETED'
                          ? 1
                          : item['state'] == 'PENDING'
                          ? 0
                          : null,
                      semanticsLabel: 'Postęp zadania ${item['title']}',
                    ),
                    Text(
                      item['state'] == 'COMPLETED'
                          ? 'Ukończone — 100%'
                          : item['state'] == 'PENDING'
                          ? 'Oczekuje — 0%'
                          : 'W toku — GitHub nie udostępnia procentu wykonania',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    Text(
                      'Bot: ${widget.team.members.where((member) => member.botId == item['botId']).firstOrNull?.name ?? item['botId']} · Akceptacja: ${item['approval']}',
                    ),
                    if (_hasCurrentTaskAcceptance(item))
                      SelectableText(
                        'Zaakceptowane SHA ${item['integratedSha']} · wersja ${item['taskUpdatedAt']}',
                      ),
                    if (item['taskIdExternal'] is String)
                      SelectableText('GitHub task: ${item['taskIdExternal']}'),
                    if (item['reviewReason'] is String)
                      SelectableText(item['reviewReason'] as String),
                    if (item['pullNumber'] is int)
                      TextButton(
                        onPressed: () => _open(
                          'https://github.com/${run['repository']}/pull/${item['pullNumber']}',
                        ),
                        child: Text('Otwórz PR #${item['pullNumber']}'),
                      ),
                    if (item['state'] == 'OWNER_REVIEW' &&
                        (run['milestoneId'] == null ||
                            run['leaderProvider'] == 'OPENAI'))
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => _action(
                                'approve-task',
                                item['headSha'] == null
                                    ? 'Zezwolić na start zadania: ${item['title']}? Zapoznaj się z jego zakresem.'
                                    : 'Zatwierdzić PR dla SHA ${item['headSha']} i scalić na test? Main pozostaje bez zmian.',
                                data: {
                                  'key': item['key'],
                                  if (item['headSha'] != null)
                                    'sha': item['headSha'],
                                },
                              ),
                        child: Text(
                          item['headSha'] == null
                              ? 'Zezwól na start zadania'
                              : 'Zatwierdź przyrost na test',
                        ),
                      ),
                    if (run['isSource'] == true &&
                        run['milestoneId'] is String &&
                        run['phase'] == 'READY' &&
                        item['state'] == 'COMPLETED' &&
                        item['integratedSha'] is String &&
                        item['taskUpdatedAt'] is String &&
                        !_hasCurrentTaskAcceptance(item))
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => _action(
                                'approve-task',
                                'Zaakceptować zadanie ${item['title']} dla SHA ${item['integratedSha']} i aktualnej wersji specyfikacji?',
                                data: {
                                  'key': item['key'],
                                  'sha': item['integratedSha'],
                                  'version': item['taskUpdatedAt'],
                                },
                              ),
                        child: const Text('Zaakceptuj zadanie i SHA'),
                      ),
                    if (run['isSource'] == true &&
                        run['milestoneId'] is String &&
                        run['phase'] == 'READY' &&
                        item['state'] == 'COMPLETED' &&
                        item['integratedSha'] is String &&
                        item['taskUpdatedAt'] is String)
                      OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => _requestTaskChanges(item),
                        child: const Text('Poproś o poprawki do zadania'),
                      ),
                    ExpansionTile(
                      title: const Text('Szczegółowy prompt'),
                      children: [SelectableText(item['description'] as String)],
                    ),
                  ],
                ),
              ),
            ),
          ExpansionTile(
            title: const Text('Dziennik decyzji i pracy'),
            children: [
              for (final event in events.reversed)
                ListTile(
                  dense: true,
                  title: Text(event['message'] as String),
                  subtitle: Text(event['at'] as String),
                ),
            ],
          ),
        ],
        const Divider(),
      ],
    );
  }
}

class _TeamMessageHistory extends StatefulWidget {
  const _TeamMessageHistory({required this.api, required this.team});
  final ApiClient api;
  final WorkspaceTeam team;
  @override
  State<_TeamMessageHistory> createState() => _TeamMessageHistoryState();
}

class _TeamMessageHistoryState extends State<_TeamMessageHistory> {
  final _messages = <Map<String, dynamic>>[];
  bool _busy = false, _hasMore = true;
  String? _cursor, _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/teams/${widget.team.id}/messages?limit=50${_cursor == null ? '' : '&before=${Uri.encodeComponent(_cursor!)}'}',
      );
      final messages = response['messages'];
      final cursor = response['nextCursor'];
      if (messages is! List ||
          messages.any(
            (item) =>
                item is! Map<String, dynamic> ||
                item['id'] is! String ||
                item['content'] is! String,
          ) ||
          cursor != null && cursor is! String) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Nieprawidłowa historia komunikacji zespołu.',
        );
      }
      if (!mounted) return;
      setState(() {
        _messages.addAll(messages.cast<Map<String, dynamic>>());
        _cursor = cursor as String?;
        _hasMore = cursor != null;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _name(Object? id) =>
      widget.team.members
          .where((member) => member.botId == id)
          .firstOrNull
          ?.name ??
      id?.toString() ??
      'zespół';
  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 760,
      height: 560,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(child: Text('Pełna historia komunikacji')),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                  tooltip: 'Zamknij historię',
                ),
              ],
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_busy) const LinearProgressIndicator(),
            Expanded(
              child: ListView(
                children: [
                  if (!_busy && _messages.isEmpty && _error == null)
                    const Text('Brak zapisanych wiadomości.'),
                  for (final message in _messages)
                    ExpansionTile(
                      title: Text(
                        '${_name(message['botId'])} → ${_name(message['recipientBotId'])}',
                      ),
                      subtitle: Text('${message['createdAt']}'),
                      children: [
                        SelectableText(message['content'] as String),
                        if (message['payload'] != null)
                          SelectableText(
                            const JsonEncoder.withIndent('  ')
                                .convert(message['payload']),
                          ),
                      ],
                    ),
                ],
              ),
            ),
            if (_hasMore || _error != null)
              OutlinedButton(
                onPressed: _busy ? null : _load,
                child: Text(
                  _error != null
                      ? 'Ponów odczyt historii'
                      : 'Wczytaj starsze wiadomości',
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
