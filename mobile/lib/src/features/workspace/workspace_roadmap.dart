import 'dart:convert';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';

import '../../core/api.dart';
import 'workspace_data.dart';

bool _isRequiredProjectStage(Map<String, dynamic> step) =>
    const {'repository-analysis', 'application-control'}.contains(step['id']);

class WorkspaceRoadmap extends StatefulWidget {
  const WorkspaceRoadmap({
    required this.teamId,
    required this.api,
    required this.onSelected,
    this.taskBuilder,
    this.onAnalyze,
    this.onChanged,
    this.refreshKey,
    this.readOnly = false,
    super.key,
  });
  final String teamId;
  final ApiClient api;
  final ValueChanged<String?> onSelected;
  final Widget Function(
    String,
    List<WorkspaceTask>,
    List<Map<String, dynamic>>,
  )?
  taskBuilder;
  final VoidCallback? onAnalyze;
  final VoidCallback? onChanged;
  final String? refreshKey;
  final bool readOnly;
  @override
  State<WorkspaceRoadmap> createState() => _WorkspaceRoadmapState();
}

class _WorkspaceRoadmapState extends State<WorkspaceRoadmap> {
  List<Map<String, dynamic>> _steps = [];
  List<Map<String, dynamic>> _runs = [];
  List<Map<String, dynamic>> _tasks = [];
  final _transform = TransformationController();
  bool _dragging = false;
  String? _version, _selected, _error;
  bool _busy = false;
  Timer? _timer;
  int _loadGeneration = 0;
  Size? _viewport;
  Size _canvasSize = Size.zero;
  bool _needsFit = true;
  bool _showTaskNodes = true;
  Map<String, Offset> _positions = {};
  final _mergeSelection = <String>{};

  void _fit({bool overview = false}) {
    final viewport = _viewport;
    if (viewport == null || _canvasSize.isEmpty) return;
    final fitScale = math
        .min(
          (viewport.width - 24) / _canvasSize.width,
          (viewport.height - 24) / _canvasSize.height,
        )
        .clamp(0.005, 1.0);
    final readableScale = math.min(0.9, (viewport.width - 24) / 270);
    final scale = overview ? fitScale : math.max(fitScale, readableScale);
    final focus =
        _positions[_selected] ??
        (_positions.isEmpty ? Offset.zero : _positions.values.first);
    final x = _canvasSize.width * scale <= viewport.width
        ? (viewport.width - _canvasSize.width * scale) / 2
        : (viewport.width / 2 - (focus.dx + 115) * scale).clamp(
            viewport.width - _canvasSize.width * scale,
            0.0,
          );
    final y = _canvasSize.height * scale <= viewport.height
        ? 12.0
        : (12 - focus.dy * scale).clamp(
            viewport.height - _canvasSize.height * scale,
            0.0,
          );
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        overview ? (viewport.width - _canvasSize.width * scale) / 2 : x,
        overview ? (viewport.height - _canvasSize.height * scale) / 2 : y,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
    _needsFit = false;
  }

  void _zoom(double factor) {
    final viewport = _viewport;
    if (viewport == null) return;
    final current = _transform.value.getMaxScaleOnAxis();
    final scale = (current * factor).clamp(0.005, 2.0);
    final ratio = scale / current;
    final translation = _transform.value.getTranslation();
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        viewport.width / 2 + (translation.x - viewport.width / 2) * ratio,
        viewport.height / 2 + (translation.y - viewport.height / 2) * ratio,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _panHorizontal(double delta) {
    final viewport = _viewport;
    if (viewport == null) return;
    final matrix = _transform.value.clone();
    final scale = matrix.getMaxScaleOnAxis();
    if (_canvasSize.width * scale <= viewport.width) return;
    final translation = matrix.getTranslation();
    matrix.setTranslationRaw(
      (translation.x + delta).clamp(
        viewport.width - _canvasSize.width * scale,
        0.0,
      ),
      translation.y,
      0,
    );
    _transform.value = matrix;
  }

  String get _path => '/workspace/teams/${widget.teamId}/roadmap';
  void _selectStep(String id, {bool reveal = false}) {
    setState(() => _selected = id);
    if (reveal) _fit();
    widget.onSelected(id);
  }

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_busy && !_dragging) _load();
    });
  }

  @override
  void didUpdateWidget(covariant WorkspaceRoadmap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshKey != oldWidget.refreshKey) _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _transform.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    try {
      final response = await widget.api.request(_path);
      if (response['roadmap'] is! List ||
          response['version'] is! String ||
          response['executions'] is! List) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Nieprawidłowa Road Map.',
        );
      }
      if (!mounted || _dragging || generation != _loadGeneration) return;
      final selectionRemoved =
          _selected != null &&
          !(response['roadmap'] as List).any(
            (step) => (step as Map)['id'] == _selected,
          );
      setState(() {
        final nextSteps = response['roadmap'] as List;
        String geometry(Iterable<dynamic> steps) => jsonEncode([
          for (final step in steps)
            [step['id'], step['position']?['x'], step['position']?['y']],
        ]);
        if (geometry(_steps) != geometry(nextSteps)) {
          _needsFit = true;
        }
        _steps = (response['roadmap'] as List)
            .map((value) => Map<String, dynamic>.from(value as Map))
            .toList();
        _runs = (response['executions'] as List)
            .map((value) => Map<String, dynamic>.from(value as Map))
            .toList();
        _tasks = (response['tasks'] as List? ?? [])
            .map((value) => Map<String, dynamic>.from(value as Map))
            .toList();
        _version = response['version'] as String;
        _mergeSelection.removeWhere(
          (id) => !_steps.any((step) => step['id'] == id),
        );
        if (selectionRemoved) _selected = null;
        _error = null;
      });
      if (selectionRemoved) widget.onSelected(null);
    } on Exception catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _error = error.toString());
      }
    }
  }

  Future<void> _save(
    List<Map<String, dynamic>> steps, {
    List<Map<String, dynamic>> taskMoves = const [],
  }) async {
    setState(() => _busy = true);
    try {
      await widget.api.request(
        _path,
        method: 'PUT',
        data: {
          'version': _version,
          'roadmap': steps,
          if (taskMoves.isNotEmpty) 'taskMoves': taskMoves,
        },
      );
      await _load();
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () =>
              _error = '$error\nNie nadpisano planu. Wczytaj aktualną wersję.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(Map<String, dynamic> step) async {
    if (_isRequiredProjectStage(step)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usunąć etap Road Map?'),
        content: Text(
          'Etap „${step['title']}” zostanie usunięty. Jeśli zawiera zadania, najpierw je przenieś lub usuń. Zależności pozostałych etapów zostaną zachowane.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Usuń etap'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _save([
      for (final current in _steps)
        if (current['id'] != step['id'])
          {
            ...current,
            'dependsOn': {
              for (final dependency in current['dependsOn'] as List? ?? [])
                if (dependency != step['id']) dependency,
              if ((current['dependsOn'] as List? ?? []).contains(step['id']))
                ...step['dependsOn'] as List? ?? [],
            }.toList(),
          },
    ]);
  }

  Future<void> _clear() async {
    final version = _version;
    if (version == null || _busy || _steps.any(_isRequiredProjectStage)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Wyczyścić Road Map?'),
        content: const Text(
          'Usuniemy wszystkie punkty i niezaczęte taski tego zespołu. '
          'Taski z historią wykonania oraz ich wymagane zależności pozostaną, '
          'ale zostaną odłączone od punktów. Historia prac i innych zespołów nie zostanie usunięta.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Wyczyść'),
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
      final response = await widget.api.request(
        '$_path/clear',
        method: 'POST',
        data: {'version': version, 'confirmed': true},
      );
      if (response['deletedTasks'] is! int ||
          response['preservedTasks'] is! int ||
          response['version'] is! String) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie potwierdził wyczyszczenia Road Map.',
        );
      }
      await _load();
      if (!mounted) return;
      widget.onChanged?.call();
      if (_error != null) {
        setState(
          () => _error =
              'Road Map została wyczyszczona, ale nie udało się odświeżyć widoku: $_error',
        );
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Wyczyszczono Road Map. Usunięte taski: ${response['deletedTasks']}. Zachowane taski z historią lub zależnościami: ${response['preservedTasks']}.',
          ),
        ),
      );
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _merge() async {
    final chosen = _steps
        .where((step) => _mergeSelection.contains(step['id']))
        .toList();
    if (chosen.length < 2 || chosen.any(_isRequiredProjectStage)) return;
    final controller = TextEditingController(
      text: chosen.map((step) => step['title']).join(' + '),
    );
    final dialog = DialogRoute<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Połącz etapy Road Map'),
        content: TextField(
          controller: controller,
          maxLength: 200,
          decoration: const InputDecoration(
            labelText: 'Nazwa połączonego etapu',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().isNotEmpty &&
                  controller.text.trim().length <= 200) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('Połącz etapy'),
          ),
        ],
      ),
    );
    final title = await Navigator.of(context).push(dialog);
    await dialog.completed;
    controller.dispose();
    if (title == null || !mounted) return;
    final first = chosen.first;
    final ids = chosen.map((step) => step['id']).toSet();
    final merged = {
      ...first,
      'title': title,
      'description': chosen
          .map(
            (step) =>
                '${step['title']}\n${step['description']}\nTermin: ${step['dueDate'] ?? 'nie ustalono'}\nPola: ${jsonEncode(step['fields'])}',
          )
          .join('\n\n'),
      'fields': {
        for (final step in chosen)
          ...Map<String, dynamic>.from(step['fields'] as Map),
      },
      'dependsOn': {
        for (final step in chosen)
          for (final id in step['dependsOn'] as List? ?? [])
            if (!ids.contains(id)) id,
      }.toList(),
    };
    await _save(
      [
        for (final step in _steps)
          if (step['id'] == first['id'])
            merged
          else if (!ids.contains(step['id']))
            {
              ...step,
              'dependsOn': {
                for (final id in step['dependsOn'] as List? ?? [])
                  if (ids.contains(id)) first['id'] else id,
              }.toList(),
            },
      ],
      taskMoves: [
        for (final task in _tasks)
          if (ids.contains(task['milestoneId']) &&
              task['milestoneId'] != first['id'])
            {'taskId': task['id'], 'milestoneId': first['id']},
      ],
    );
    if (mounted && _error == null) {
      setState(() {
        _mergeSelection.clear();
        _selected = first['id'] as String;
      });
      widget.onSelected(_selected);
    }
  }

  Future<void> _reorder(Map<String, dynamic> step, int direction) async {
    final index = _steps.indexOf(step);
    final next = index + direction;
    if (next < 0 ||
        next >= _steps.length ||
        _steps[next]['status'] == 'APPROVED') {
      return;
    }
    final reordered = [..._steps];
    reordered[index] = reordered[next];
    reordered[next] = step;
    _needsFit = true;
    await _save([
      for (final item in reordered) {...item, 'position': null},
    ]);
  }

  Future<void> _split(Map<String, dynamic> step) async {
    final controller = TextEditingController();
    final moved = <String>{};
    final dialog = DialogRoute<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Podziel etap Road Map'),
          content: SizedBox(
            width: 550,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: controller,
                    maxLength: 200,
                    decoration: const InputDecoration(
                      labelText: 'Nazwa nowego etapu',
                    ),
                  ),
                  const Text(
                    'Wybierz zadania do przeniesienia. Nowy etap zachowa opis i będzie zależny od pierwotnego.',
                  ),
                  for (final task in _tasks.where(
                    (task) => task['milestoneId'] == step['id'],
                  ))
                    CheckboxListTile(
                      title: Text(task['title'] as String),
                      value: moved.contains(task['id']),
                      onChanged: (value) => update(() {
                        if (value == true) {
                          moved.add(task['id'] as String);
                        } else {
                          moved.remove(task['id']);
                        }
                      }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () {
                if (controller.text.trim().isNotEmpty &&
                    controller.text.trim().length <= 200) {
                  Navigator.pop(context, controller.text.trim());
                }
              },
              child: const Text('Podziel etap'),
            ),
          ],
        ),
      ),
    );
    final title = await Navigator.of(context).push(dialog);
    await dialog.completed;
    controller.dispose();
    if (title == null || !mounted) return;
    final id = 'step-${DateTime.now().microsecondsSinceEpoch}';
    await _save(
      [
        for (final current in _steps) ...[
          current,
          if (current['id'] == step['id'])
            {
              ...step,
              'id': id,
              'title': title,
              'dependsOn': [step['id']],
              'position': null,
            },
        ],
      ],
      taskMoves: [
        for (final taskId in moved) {'taskId': taskId, 'milestoneId': id},
      ],
    );
  }

  Future<void> _edit([Map<String, dynamic>? step]) async {
    final title = TextEditingController(text: step?['title'] as String? ?? '');
    final description = TextEditingController(
      text: step?['description'] as String? ?? '',
    );
    final savedFields = step?['fields'] is Map
        ? Map<String, dynamic>.from(step!['fields'] as Map)
        : <String, dynamic>{};
    var dueDate = step?['dueDate'] as String?;
    var category = savedFields['Kategoria'] as String? ?? 'Programowanie';
    var priority = savedFields['Priorytet'] as String? ?? 'Normalny';
    var audience = savedFields['Odbiorca'] as String? ?? 'Cały zespół';
    String? error;
    final dependencies = Set<String>.from(step?['dependsOn'] as List? ?? []);
    final criteria = <String>{
      if (savedFields['Kryteria akceptacji'] is String)
        ...(savedFields['Kryteria akceptacji'] as String)
            .split('\n')
            .where((value) => value.isNotEmpty),
    };
    const categories = [
      'Planowanie',
      'Projektowanie',
      'Programowanie',
      'Testy',
      'Dokumentacja',
      'Wdrożenie',
      'Inne',
    ];
    const priorities = ['Niski', 'Normalny', 'Wysoki', 'Pilny'];
    const audiences = [
      'Cały zespół',
      'Lider zespołu',
      'Zespół techniczny',
      'Użytkownik końcowy',
    ];
    const suggestedTitles = [
      'Analiza i planowanie',
      'Projektowanie interfejsu',
      'Implementacja funkcji',
      'Testy i poprawki',
      'Dokumentacja projektu',
      'Wdrożenie i publikacja',
    ];
    const suggestedCriteria = [
      'Zakres etapu zrealizowany',
      'Testy automatyczne przechodzą',
      'Review kodu zakończony',
      'Widok sprawdzony na urządzeniach',
      'Dokumentacja zaktualizowana',
      'CI zakończone sukcesem',
    ];
    final dialog = DialogRoute<Map<String, dynamic>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(step == null ? 'Dodaj etap Road Map' : 'Edytuj etap'),
          content: SizedBox(
            width: 650,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: title,
                    maxLength: 200,
                    decoration: const InputDecoration(
                      labelText: 'Nazwa etapu',
                      prefixIcon: Icon(Icons.flag_outlined),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Propozycje nazw',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final suggestion in suggestedTitles)
                        ActionChip(
                          label: Text(suggestion),
                          onPressed: () => update(() {
                            title.text = suggestion;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: categories.contains(category)
                        ? category
                        : 'Inne',
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Rodzaj etapu',
                      prefixIcon: Icon(Icons.category_outlined),
                    ),
                    items: [
                      for (final value in categories)
                        DropdownMenuItem(value: value, child: Text(value)),
                    ],
                    onChanged: (value) =>
                        update(() => category = value ?? 'Inne'),
                  ),
                  TextField(
                    controller: description,
                    minLines: 3,
                    maxLines: 8,
                    maxLength: 10000,
                    decoration: const InputDecoration(
                      labelText: 'Zakres i opis dla zespołu',
                      prefixIcon: Icon(Icons.notes_outlined),
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: priorities.contains(priority)
                        ? priority
                        : 'Normalny',
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Priorytet',
                      prefixIcon: Icon(Icons.priority_high),
                    ),
                    items: [
                      for (final value in priorities)
                        DropdownMenuItem(value: value, child: Text(value)),
                    ],
                    onChanged: (value) =>
                        update(() => priority = value ?? 'Normalny'),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: audiences.contains(audience)
                        ? audience
                        : 'Cały zespół',
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Dla kogo jest ten etap?',
                      prefixIcon: Icon(Icons.groups_outlined),
                    ),
                    items: [
                      for (final value in audiences)
                        DropdownMenuItem(value: value, child: Text(value)),
                    ],
                    onChanged: (value) =>
                        update(() => audience = value ?? 'Cały zespół'),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Termin ukończenia',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final savedDate = dueDate == null
                                ? null
                                : DateTime.tryParse(dueDate!);
                            final now = DateTime.now();
                            final initialDate =
                                savedDate ??
                                DateTime(now.year, now.month, now.day);
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: initialDate.isBefore(DateTime(2000))
                                  ? DateTime(2000)
                                  : initialDate.isAfter(DateTime(2100))
                                  ? DateTime(2100)
                                  : initialDate,
                              firstDate: DateTime(2000),
                              lastDate: DateTime(2100),
                            );
                            if (picked != null) {
                              update(
                                () => dueDate =
                                    '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}',
                              );
                            }
                          },
                          icon: const Icon(Icons.calendar_month_outlined),
                          label: Text(dueDate ?? 'Wybierz z kalendarza'),
                        ),
                      ),
                      if (dueDate != null)
                        IconButton(
                          tooltip: 'Usuń termin',
                          onPressed: () => update(() => dueDate = null),
                          icon: const Icon(Icons.close),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Kryteria akceptacji',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  Text(
                    'Zaznacz, po czym poznamy, że etap jest gotowy.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final suggestion in suggestedCriteria)
                        FilterChip(
                          label: Text(suggestion),
                          selected: criteria.contains(suggestion),
                          onSelected: (selected) => update(() {
                            if (selected) {
                              criteria.add(suggestion);
                            } else {
                              criteria.remove(suggestion);
                            }
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Zależności — etapy wymagane wcześniej',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final other in _steps.where(
                        (other) => other['id'] != step?['id'],
                      ))
                        FilterChip(
                          label: Text(other['title'] as String),
                          selected: dependencies.contains(other['id']),
                          onSelected: (selected) => update(() {
                            if (selected) {
                              dependencies.add(other['id'] as String);
                            } else {
                              dependencies.remove(other['id']);
                            }
                          }),
                        ),
                    ],
                  ),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () {
                if (title.text.trim().isEmpty) {
                  update(() => error = 'Wpisz nazwę etapu.');
                  return;
                }
                Navigator.pop(context, <String, dynamic>{
                  'id':
                      step?['id'] ??
                      'step-${DateTime.now().microsecondsSinceEpoch}',
                  'title': title.text.trim(),
                  'description': description.text.trim(),
                  'dueDate': dueDate,
                  'fields': {
                    for (final entry in savedFields.entries)
                      if (!{
                        'Kategoria',
                        'Priorytet',
                        'Odbiorca',
                        'Kryteria akceptacji',
                      }.contains(entry.key))
                        entry.key: entry.value,
                    'Kategoria': category,
                    'Priorytet': priority,
                    'Odbiorca': audience,
                    if (criteria.isNotEmpty)
                      'Kryteria akceptacji': criteria.join('\n'),
                  },
                  'dependsOn': dependencies.toList(),
                  'position': step?['position'],
                  'status': step?['status'] ?? 'PLANNED',
                });
              },
              child: const Text('Zapisz etap'),
            ),
          ],
        ),
      ),
    );
    final result = await Navigator.of(context).push(dialog);
    await dialog.completed;
    title.dispose();
    description.dispose();
    if (result == null || !mounted) return;
    await _save([
      for (final current in _steps)
        if (current['id'] == result['id']) result else current,
      if (step == null) result,
    ]);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _buildRoadmap);

  Widget _buildRoadmap(BuildContext context, BoxConstraints constraints) {
    final compact = constraints.maxWidth < 600;
    final selected = _steps
        .where((step) => step['id'] == _selected)
        .firstOrNull;
    final run = _runs
        .where((run) => run['milestoneId'] == _selected)
        .firstOrNull;
    final legacyVerticalLayout = _steps.indexed.every(
      (entry) =>
          entry.$2['position'] is Map &&
          entry.$2['position']['x'] == 20 &&
          entry.$2['position']['y'] == entry.$1 * 340 + 20,
    );
    final savedPositions = <String, Offset>{
      for (final (index, step) in _steps.indexed)
        step['id'] as String: !legacyVerticalLayout && step['position'] is Map
            ? Offset(
                (step['position']['x'] as num).toDouble(),
                (step['position']['y'] as num).toDouble(),
              )
            : Offset(index * 280 + 20, 20),
    };
    final left = savedPositions.values.fold<double>(
      double.infinity,
      (value, point) => math.min(value, point.dx),
    );
    final top = savedPositions.values.fold<double>(
      double.infinity,
      (value, point) => math.min(value, point.dy),
    );
    final groupedTasks = <String, List<Map<String, dynamic>>>{
      for (final step in _steps)
        step['id'] as String: _tasks
            .where((task) => task['milestoneId'] == step['id'])
            .toList(),
    };
    final showTasks = _showTaskNodes && _tasks.isNotEmpty;
    final positions = <String, Offset>{};
    var maxHeight = 260.0;
    for (final (index, step) in _steps.indexed) {
      if (showTasks || compact) {
        positions[step['id'] as String] = Offset(20 + index * 280, 20);
        maxHeight = math.max(
          maxHeight,
          280 + (showTasks ? groupedTasks[step['id']]!.length * 68 : 0),
        );
      } else {
        positions[step['id'] as String] =
            savedPositions[step['id']]! - Offset(left - 20, top - 20);
      }
    }
    _positions = positions;
    _canvasSize = Size(
      positions.values.fold<double>(
        280,
        (value, point) => math.max(value, point.dx + 270),
      ),
      positions.values.fold<double>(
        260,
        (value, point) => math.max(value, point.dy + 260),
      ),
    );
    if (showTasks) {
      _canvasSize = Size(
        _canvasSize.width,
        math.max(_canvasSize.height, maxHeight),
      );
    }
    final selectedTasks = selected == null
        ? <WorkspaceTask>[]
        : _tasks
              .where((task) => task['milestoneId'] == selected['id'])
              .map(parseWorkspaceTask)
              .toList();
    final approvedStages = _steps
        .where((step) => step['status'] == 'APPROVED')
        .length;
    final completedTasks = _tasks
        .where((task) => task['status'] == 'COMPLETED')
        .length;
    final taskProgress = _tasks.isEmpty ? 0.0 : completedTasks / _tasks.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Road Map',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            IconButton(
              onPressed: _busy ? null : _load,
              tooltip: 'Wczytaj Road Map',
              icon: const Icon(Icons.refresh),
            ),
            if (!widget.readOnly)
              FilledButton.tonalIcon(
                onPressed: _busy || _version == null ? null : () => _edit(),
                icon: const Icon(Icons.add),
                label: const Text('Dodaj etap'),
              ),
          ],
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Chip(
                      avatar: const Icon(Icons.account_tree_outlined, size: 18),
                      label: Text('${_steps.length} etapów'),
                    ),
                    Chip(
                      avatar: const Icon(Icons.check_circle_outline, size: 18),
                      label: Text('$approvedStages zaakceptowanych'),
                    ),
                    Chip(
                      avatar: const Icon(Icons.task_alt, size: 18),
                      label: Text(
                        '$completedTasks/${_tasks.length} zadań ukończonych',
                      ),
                    ),
                  ],
                ),
                if (_tasks.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  LinearProgressIndicator(value: taskProgress),
                ],
              ],
            ),
          ),
        ),
        if (_error != null)
          SelectableText(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (_steps.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              widget.readOnly
                  ? 'Graf pojawi się po zapisaniu pierwszych etapów przez AI. Taski będą dodawane po zakończeniu kolejnych partii.'
                  : 'Zacznij od dodania pierwszego etapu, np. Ekran logowania. Nie uruchomiono żadnych botów.',
            ),
          ),
        if (!widget.readOnly)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (widget.onAnalyze != null)
                OutlinedButton.icon(
                  onPressed: _busy ? null : widget.onAnalyze,
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('Analizuj dokument przez AI'),
                ),
              OutlinedButton.icon(
                onPressed:
                    _busy ||
                        _version == null ||
                        _steps.any(_isRequiredProjectStage) ||
                        (_steps.isEmpty && _tasks.isEmpty)
                    ? null
                    : _clear,
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text('Wyczyść Road Map'),
              ),
            ],
          ),
        if (!widget.readOnly && _steps.any(_isRequiredProjectStage))
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Etapy „Audyt repozytorium” i „Dodanie systemu kontroli aplikacji” są obowiązkowe i nie można ich usunąć ani wyczyścić.',
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilterChip(
              label: const Text('Taski pod etapami'),
              selected: _showTaskNodes,
              onSelected: (value) => setState(() {
                _showTaskNodes = value;
                _needsFit = true;
              }),
            ),
            OutlinedButton.icon(
              onPressed: () => _fit(overview: true),
              icon: const Icon(Icons.fit_screen),
              label: const Text('Pokaż cały plan'),
            ),
            OutlinedButton.icon(
              onPressed: _fit,
              icon: const Icon(Icons.center_focus_strong),
              label: const Text('Widok czytelny'),
            ),
            IconButton(
              onPressed: () => _zoom(1.25),
              tooltip: 'Przybliż diagram',
              icon: const Icon(Icons.zoom_in),
            ),
            IconButton(
              onPressed: () => _zoom(0.8),
              tooltip: 'Oddal diagram',
              icon: const Icon(Icons.zoom_out),
            ),
          ],
        ),
        if (_steps.isNotEmpty)
          DropdownButtonFormField<String>(
            key: ValueKey('roadmap-selection-$_selected-${_steps.length}'),
            initialValue: _selected,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Przejdź do etapu'),
            items: [
              for (final (index, step) in _steps.indexed)
                DropdownMenuItem(
                  value: step['id'] as String,
                  child: Text(
                    '${index + 1}. ${step['title']}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (id) {
              if (id != null) _selectStep(id, reveal: true);
            },
          ),
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: constraints.maxWidth,
            height: compact ? 480 : 560,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final viewport = Size(
                  constraints.maxWidth,
                  constraints.maxHeight,
                );
                if (_viewport != viewport) {
                  _viewport = viewport;
                  _needsFit = true;
                }
                if (_needsFit) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _fit();
                  });
                }
                return Listener(
                  onPointerSignal: (event) {
                    if (event is PointerScrollEvent) {
                      GestureBinding.instance.pointerSignalResolver.register(
                        event,
                        (_) {
                          if (event.kind != PointerDeviceKind.trackpad) {
                            final delta = event.scrollDelta;
                            _panHorizontal(
                              -(delta.dx != 0 ? delta.dx : delta.dy),
                            );
                          }
                        },
                      );
                    }
                  },
                  child: GestureDetector(
                    onHorizontalDragUpdate: compact
                        ? (details) => _panHorizontal(details.delta.dx)
                        : null,
                    child: ClipRect(
                      child: InteractiveViewer(
                        transformationController: _transform,
                        boundaryMargin: const EdgeInsets.all(120),
                        constrained: false,
                        minScale: 0.005,
                        maxScale: 2,
                        // Keep pinch zoom; mouse-wheel input pans horizontally.
                        scaleFactor: double.infinity,
                        child: SizedBox(
                          width: _canvasSize.width,
                          height: _canvasSize.height,
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: CustomPaint(
                                  painter: _RoadmapEdges(
                                    _steps,
                                    positions,
                                    Theme.of(context).colorScheme.primary,
                                    taskCounts: showTasks
                                        ? {
                                            for (final entry
                                                in groupedTasks.entries)
                                              entry.key: entry.value.length,
                                          }
                                        : const {},
                                  ),
                                ),
                              ),
                              for (final (index, step) in _steps.indexed)
                                Positioned(
                                  left: positions[step['id']]!.dx,
                                  top: positions[step['id']]!.dy,
                                  child: GestureDetector(
                                    dragStartBehavior: DragStartBehavior.down,
                                    onPanUpdate:
                                        widget.readOnly ||
                                            _busy ||
                                            compact ||
                                            showTasks
                                        ? null
                                        : (details) {
                                            if (legacyVerticalLayout) {
                                              for (final item in _steps) {
                                                final point =
                                                    positions[item['id']]!;
                                                item['position'] = {
                                                  'x': point.dx.clamp(0, 10000),
                                                  'y': point.dy.clamp(0, 10000),
                                                };
                                              }
                                            }
                                            final saved = step['position'];
                                            final current = saved is Map
                                                ? Offset(
                                                    (saved['x'] as num)
                                                        .toDouble(),
                                                    (saved['y'] as num)
                                                        .toDouble(),
                                                  )
                                                : positions[step['id']]!;
                                            final next =
                                                current +
                                                details.delta /
                                                    _transform.value
                                                        .getMaxScaleOnAxis();
                                            setState(() {
                                              _dragging = true;
                                              step['position'] = {
                                                'x': next.dx.clamp(0, 10000),
                                                'y': next.dy.clamp(0, 10000),
                                              };
                                            });
                                          },
                                    onPanEnd:
                                        widget.readOnly ||
                                            _busy ||
                                            compact ||
                                            showTasks
                                        ? null
                                        : (_) {
                                            _dragging = false;
                                            _needsFit = true;
                                            _save(_steps);
                                          },
                                    onPanCancel:
                                        widget.readOnly || compact || showTasks
                                        ? null
                                        : () {
                                            _dragging = false;
                                            _load();
                                          },
                                    child: SizedBox(
                                      width: 230,
                                      height: 240,
                                      child: Card(
                                        color: step['id'] == _selected
                                            ? Theme.of(context)
                                                  .colorScheme
                                                  .primaryContainer
                                            : null,
                                        child: Semantics(
                                          button: true,
                                          selected: step['id'] == _selected,
                                          label:
                                              'Podgląd etapu ${step['title']} i jego zadań',
                                          onTap: () =>
                                              _selectStep(step['id'] as String),
                                          child: InkWell(
                                            excludeFromSemantics: true,
                                            onTap: () => _selectStep(
                                              step['id'] as String,
                                            ),
                                            child: Padding(
                                              padding: const EdgeInsets.all(14),
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                alignment: Alignment.topCenter,
                                                child: SizedBox(
                                                  width: 194,
                                                  child: Column(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      if (_isRequiredProjectStage(
                                                        step,
                                                      ))
                                                        const Chip(
                                                          visualDensity:
                                                              VisualDensity
                                                                  .compact,
                                                          avatar: Icon(
                                                            Icons.lock_outline,
                                                            size: 16,
                                                          ),
                                                          label: Text(
                                                            'Etap obowiązkowy',
                                                          ),
                                                        ),
                                                      Icon(
                                                        step['status'] ==
                                                                'APPROVED'
                                                            ? Icons.check_circle
                                                            : Icons
                                                                  .radio_button_unchecked,
                                                      ),
                                                      Text(
                                                        '${index + 1}. ${step['title']}',
                                                        textAlign:
                                                            TextAlign.center,
                                                        maxLines: 2,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                      Text(
                                                        'Termin: ${step['dueDate'] ?? 'nie ustalono'}',
                                                      ),
                                                      Text(
                                                        step['status'] ==
                                                                'APPROVED'
                                                            ? 'Zatwierdzony'
                                                            : 'Do realizacji',
                                                      ),
                                                      Builder(
                                                        builder: (context) {
                                                          final tasks = _tasks
                                                              .where(
                                                                (task) =>
                                                                    task['milestoneId'] ==
                                                                    step['id'],
                                                              )
                                                              .toList();
                                                          final done = tasks
                                                              .where(
                                                                (task) =>
                                                                    task['status'] ==
                                                                    'COMPLETED',
                                                              )
                                                              .length;
                                                          return Column(
                                                            children: [
                                                              Semantics(
                                                                container: true,
                                                                child: LinearProgressIndicator(
                                                                  semanticsLabel: 'Postęp etapu',
                                                                  value:
                                                                      tasks
                                                                          .isEmpty
                                                                      ? 0
                                                                      : done /
                                                                            tasks.length,
                                                                ),
                                                              ),
                                                              Text(
                                                                '$done/${tasks.length} zadań zakończonych',
                                                              ),
                                                            ],
                                                          );
                                                        },
                                                      ),
                                                      if (!widget.readOnly &&
                                                          step['status'] !=
                                                              'APPROVED')
                                                        IconButtonTheme(
                                                          data: IconButtonThemeData(
                                                            style:
                                                                IconButton.styleFrom(
                                                                  fixedSize:
                                                                      const Size(
                                                                        34,
                                                                        34,
                                                                      ),
                                                                  minimumSize:
                                                                      const Size(
                                                                        34,
                                                                        34,
                                                                      ),
                                                                  padding:
                                                                      EdgeInsets
                                                                          .zero,
                                                                ),
                                                          ),
                                                          child: FittedBox(
                                                            fit: BoxFit
                                                                .scaleDown,
                                                            child: Row(
                                                              mainAxisSize:
                                                                  MainAxisSize
                                                                      .min,
                                                              children: [
                                                                IconButton(
                                                                  onPressed:
                                                                      _busy ||
                                                                          _isRequiredProjectStage(
                                                                            step,
                                                                          )
                                                                      ? null
                                                                      : () => _edit(
                                                                          step,
                                                                        ),
                                                                  tooltip: 'Edytuj etap',
                                                                  icon: const Icon(
                                                                    Icons
                                                                        .edit_outlined,
                                                                  ),
                                                                ),
                                                                Checkbox(
                                                                  value: _mergeSelection
                                                                      .contains(
                                                                        step['id'],
                                                                      ),
                                                                  semanticLabel:
                                                                      'Zaznacz etap ${step['title']} do połączenia',
                                                                  onChanged:
                                                                      _busy ||
                                                                          _isRequiredProjectStage(
                                                                            step,
                                                                          )
                                                                      ? null
                                                                      : (
                                                                          value,
                                                                        ) => setState(() {
                                                                          if (value ==
                                                                              true) {
                                                                            _mergeSelection.add(
                                                                              step['id'] as String,
                                                                            );
                                                                          } else {
                                                                            _mergeSelection.remove(
                                                                              step['id'],
                                                                            );
                                                                          }
                                                                        }),
                                                                ),
                                                                IconButton(
                                                                  tooltip: 'Podziel etap',
                                                                  onPressed:
                                                                      _busy ||
                                                                          _isRequiredProjectStage(
                                                                            step,
                                                                          )
                                                                      ? null
                                                                      : () => _split(
                                                                          step,
                                                                        ),
                                                                  icon: const Icon(
                                                                    Icons
                                                                        .call_split,
                                                                  ),
                                                                ),
                                                                IconButton(
                                                                  onPressed:
                                                                      _busy ||
                                                                          index ==
                                                                              0 ||
                                                                          _steps[index -
                                                                                  1]['status'] ==
                                                                              'APPROVED'
                                                                      ? null
                                                                      : () => _reorder(
                                                                          step,
                                                                          -1,
                                                                        ),
                                                                  tooltip: 'Przenieś wcześniej',
                                                                  icon: const Icon(
                                                                    Icons
                                                                        .arrow_back,
                                                                  ),
                                                                ),
                                                                IconButton(
                                                                  onPressed:
                                                                      _busy ||
                                                                          _isRequiredProjectStage(
                                                                            step,
                                                                          )
                                                                      ? null
                                                                      : () => _delete(
                                                                          step,
                                                                        ),
                                                                  tooltip: 'Usuń planowany etap',
                                                                  icon: const Icon(
                                                                    Icons
                                                                        .delete_outline,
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
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (showTasks)
                                for (final step in _steps)
                                  for (final (index, task)
                                      in groupedTasks[step['id']]!.indexed)
                                    Positioned(
                                      key: ValueKey(
                                        'roadmap-task-${task['id']}',
                                      ),
                                      left: positions[step['id']]!.dx + 12,
                                      top:
                                          positions[step['id']]!.dy +
                                          248 +
                                          index * 68,
                                      width: 218,
                                      height: 60,
                                      child: Card(
                                        margin: EdgeInsets.zero,
                                        child: InkWell(
                                          onTap: () =>
                                              _selectStep(step['id'] as String),
                                          child: Padding(
                                            padding: const EdgeInsets.all(8),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  task['status'] == 'COMPLETED'
                                                      ? Icons
                                                            .check_circle_outline
                                                      : task['botId'] == null
                                                      ? Icons
                                                            .warning_amber_outlined
                                                      : Icons
                                                            .radio_button_unchecked,
                                                  semanticLabel:
                                                      task['botId'] == null
                                                      ? 'Zespół niekompletny — task bez wykonawcy'
                                                      : null,
                                                  size: 18,
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  child: Text(
                                                    '${index + 1}. ${task['title']}',
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .bodySmall,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (!widget.readOnly)
          ExpansionTile(
            title: const Text('Opis i edycja diagramu'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 12),
            children: [
              const Text(
                'Diagram biegnie od lewej do prawej. Przeciągaj canvas w poziomie '
                'lub przewijaj kółkiem myszy, aby zobaczyć dalsze etapy i taski. '
                'Zoom zmienisz przyciskami lub gestem szczypania. Kliknięcie punktu otwiera '
                'jego zadania bez przesuwania diagramu; lista „Przejdź do etapu” przenosi widok '
                'do wybranego punktu. Linie łączą etapy i ich zadania, a strzałki pokazują zależności. '
                'Sterowanie zespołem znajduje się w projekcie, w zakładce Boty i uruchomienia.',
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () =>
                              _save([
                                for (final step in _steps)
                                  {...step, 'position': null},
                              ]).then((_) {
                                _needsFit = true;
                                if (mounted) setState(() {});
                              }),
                    icon: const Icon(Icons.auto_fix_high),
                    label: const Text('Uporządkuj diagram'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _busy || _mergeSelection.length < 2
                        ? null
                        : _merge,
                    icon: const Icon(Icons.merge),
                    label: Text(
                      'Połącz zaznaczone (${_mergeSelection.length})',
                    ),
                  ),
                ],
              ),
            ],
          ),
        if (selected != null)
          Card(
            margin: const EdgeInsets.only(top: 12, bottom: 8),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .primaryContainer,
                        child: const Icon(Icons.flag_outlined),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Etap: ${selected['title']}',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          selected['status'] == 'APPROVED'
                              ? 'Zatwierdzony'
                              : 'W planie',
                        ),
                      ),
                    ],
                  ),
                ),
                if (selected['dueDate'] is String ||
                    (selected['fields'] as Map).isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (selected['dueDate'] is String)
                          Chip(
                            avatar: const Icon(
                              Icons.calendar_month_outlined,
                              size: 18,
                            ),
                            label: Text('Termin · ${selected['dueDate']}'),
                          ),
                        for (final key in [
                          'Kategoria',
                          'Priorytet',
                          'Odbiorca',
                        ])
                          if ((selected['fields'] as Map)[key] is String)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                '$key · ${(selected['fields'] as Map)[key]}',
                              ),
                            ),
                      ],
                    ),
                  ),
                if (!widget.readOnly && selected['status'] != 'APPROVED')
                  CheckboxListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    title: const Text('Zaznacz etap do połączenia'),
                    value: _mergeSelection.contains(selected['id']),
                    onChanged: _busy
                        ? null
                        : (value) => setState(() {
                            if (value == true) {
                              _mergeSelection.add(selected['id'] as String);
                            } else {
                              _mergeSelection.remove(selected['id']);
                            }
                          }),
                  ),
                ExpansionTile(
                  initiallyExpanded: false,
                  title: const Text('Opis i edycja diagramu'),
                  subtitle: Text(
                    selected['description'] is String &&
                            (selected['description'] as String).isNotEmpty
                        ? 'Opis, kryteria i akcje etapu'
                        : 'Dodaj opis, kryteria i ustawienia etapu',
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if ((selected['description'] as String).isNotEmpty)
                      SelectableText(selected['description'] as String)
                    else
                      Text(
                        'Nie dodano jeszcze opisu etapu.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    for (final entry in (selected['fields'] as Map).entries)
                      if (entry.key == 'Kryteria akceptacji')
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Kryteria akceptacji',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              const SizedBox(height: 4),
                              for (final criterion
                                  in entry.value
                                      .toString()
                                      .split('\n')
                                      .where((value) => value.isNotEmpty))
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 3,
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Icon(
                                        Icons.check_circle_outline,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(child: Text(criterion)),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        )
                      else if (!{
                        'Kategoria',
                        'Priorytet',
                        'Odbiorca',
                      }.contains(entry.key))
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text('${entry.key}: ${entry.value}'),
                        ),
                    if (!widget.readOnly &&
                        selected['status'] != 'APPROVED') ...[
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed:
                                _busy || _isRequiredProjectStage(selected)
                                ? null
                                : () => _edit(selected),
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('Edytuj etap'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : () => _split(selected),
                            icon: const Icon(Icons.call_split),
                            label: const Text('Podziel etap'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy || _steps.indexOf(selected) == 0
                                ? null
                                : () => _reorder(selected, -1),
                            icon: const Icon(Icons.arrow_upward),
                            label: const Text('Przesuń wcześniej'),
                          ),
                          OutlinedButton.icon(
                            onPressed:
                                _busy ||
                                    _steps.indexOf(selected) ==
                                        _steps.length - 1
                                ? null
                                : () => _reorder(selected, 1),
                            icon: const Icon(Icons.arrow_downward),
                            label: const Text('Przesuń później'),
                          ),
                          OutlinedButton.icon(
                            onPressed:
                                _busy || _isRequiredProjectStage(selected)
                                ? null
                                : () => _delete(selected),
                            icon: const Icon(Icons.delete_outline),
                            label: const Text('Usuń etap'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
                if (widget.taskBuilder != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: widget.taskBuilder!(
                      selected['id'] as String,
                      selectedTasks,
                      _steps,
                    ),
                  )
                else if (selectedTasks.isNotEmpty) ...[
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      'Zadania etapu',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  for (final task in selectedTasks)
                    ListTile(
                      title: Text(task.title),
                      subtitle: Text(task.description),
                    ),
                ] else if (run != null) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: SelectableText(
                      'Wspólna gałąź: ${run['leaderBranch']}',
                    ),
                  ),
                  for (final (index, item) in (run['items'] as List).indexed)
                    ListTile(
                      leading: CircleAvatar(child: Text('${index + 1}')),
                      title: Text(item['title'] as String),
                      subtitle: Text(
                        'Bot: ${item['botId']} · ${item['state']}',
                      ),
                    ),
                ] else
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Text(
                      'Zadania i kolejność przygotuje lider po uruchomieniu etapu.',
                    ),
                  ),
              ],
            ),
          ),
        const Divider(),
      ],
    );
  }
}

class _RoadmapEdges extends CustomPainter {
  const _RoadmapEdges(
    this.steps,
    this.positions,
    this.color, {
    this.taskCounts = const {},
  });
  final List<Map<String, dynamic>> steps;
  final Map<String, Offset> positions;
  final Color color;
  final Map<String, int> taskCounts;

  @override
  void paint(Canvas canvas, Size size) {
    final orderPen = Paint()
      ..color = color.withValues(alpha: 0.3)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    for (var index = 1; index < steps.length; index++) {
      final origin = positions[steps[index - 1]['id']]!;
      final target = positions[steps[index]['id']]!;
      canvas.drawLine(
        origin + const Offset(230, 120),
        target + const Offset(0, 120),
        orderPen,
      );
    }
    final pen = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    for (final entry in taskCounts.entries) {
      final origin = positions[entry.key]!;
      for (var index = 0; index < entry.value; index++) {
        final y = origin.dy + 278 + index * 68;
        canvas.drawPath(
          Path()
            ..moveTo(origin.dx + 4, origin.dy + 120)
            ..lineTo(origin.dx + 4, y)
            ..lineTo(origin.dx + 12, y),
          pen,
        );
      }
    }
    bool reaches(String from, String ancestor, Set<String> visited) {
      if (!visited.add(from)) return false;
      final step = steps.where((step) => step['id'] == from).firstOrNull;
      return (step?['dependsOn'] as List? ?? []).any(
        (id) => id == ancestor || reaches(id as String, ancestor, visited),
      );
    }

    for (final step in steps) {
      final dependencies = step['dependsOn'] as List? ?? [];
      for (final dependency in dependencies) {
        if (dependencies.any(
          (other) =>
              other != dependency &&
              reaches(other as String, dependency as String, <String>{}),
        )) {
          continue;
        }
        final origin = positions[dependency];
        final target = positions[step['id']];
        if (origin == null || target == null) continue;
        final start = origin + const Offset(230, 60);
        final end = target + const Offset(0, 60);
        final middle = (start.dx + end.dx) / 2;
        canvas.drawPath(
          (Path()
            ..moveTo(start.dx, start.dy)
            ..cubicTo(middle, start.dy, middle, end.dy, end.dx, end.dy)),
          pen,
        );
        canvas.drawPath(
          Path()
            ..moveTo(end.dx - 8, end.dy - 5)
            ..lineTo(end.dx, end.dy)
            ..lineTo(end.dx - 8, end.dy + 5),
          pen,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RoadmapEdges oldDelegate) => true;
}
