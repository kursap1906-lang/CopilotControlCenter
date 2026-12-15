import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api.dart';
import 'workspace_data.dart';
import 'workspace_status.dart';
import 'workspace_tasks.dart';

const _nodeWidth = 272.0;
const _nodeHeaderHeight = 62.0;
const _portRowHeight = 34.0;

typedef _GraphConnection = ({
  String sourceTaskId,
  String sourcePort,
  String targetTaskId,
  String targetPort,
});

typedef _GraphStage = ({
  String id,
  int number,
  String title,
  String description,
  String color,
  String status,
  bool hasStart,
});

typedef _GraphComment = ({
  String id,
  String text,
  String color,
  double x,
  double y,
  double width,
  double height,
});

const _graphColors = <String, String>{
  '#49B879': 'Zielony',
  '#5C9BFF': 'Niebieski',
  '#9B79E8': 'Fioletowy',
  '#E0A444': 'Pomarańczowy',
  '#E16A6A': 'Czerwony',
  '#B4B7C2': 'Szary',
};

Color _graphColor(String hex) =>
    Color(int.parse('FF${hex.substring(1)}', radix: 16));

class WorkspaceTaskGraph extends StatefulWidget {
  const WorkspaceTaskGraph({
    required this.team,
    required this.api,
    required this.onChanged,
    super.key,
  });

  final WorkspaceTeam team;
  final ApiClient api;
  final VoidCallback onChanged;

  @override
  State<WorkspaceTaskGraph> createState() => _WorkspaceTaskGraphState();
}

class _WorkspaceTaskGraphState extends State<WorkspaceTaskGraph> {
  List<WorkspaceTask> _tasks = [];
  List<_GraphStage> _stages = [];
  List<_GraphComment> _comments = [];
  final Set<String> _selectedNodes = {};
  Set<String> _commentDragNodes = {};
  final Map<String, Offset> _positions = {};
  List<_GraphConnection> _connections = [];
  String? _version;
  String? _roadmapVersion;
  String? _error;
  ({String taskId, String port})? _selectedOutput;
  bool _loading = true;
  bool _saving = false;
  bool _dirty = false;
  bool _editing = false;
  final _transform = TransformationController();
  Timer? _timer;
  Timer? _contextMenuTimer;
  int? _contextPointer;
  Offset? _contextPointerPosition;
  Offset? _contextPointerLocalPosition;
  Future<void> _browserMenuChange = Future.value();
  bool _restoreBrowserMenu = false;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_loading && !_saving && !_dirty && !_editing) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _cancelContextMenu();
    _setCanvasHover(false);
    _transform.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant WorkspaceTaskGraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.team.id != widget.team.id) _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _dirty = false;
      _selectedOutput = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/teams/${widget.team.id}/roadmap',
      );
      final tasks =
          (response['sourceGraphTasks'] as List? ??
                  response['tasks'] as List? ??
                  const [])
              .map(parseWorkspaceTask)
              .toList();
      final stages = (response['sourceStages'] as List? ?? const []).map((
        value,
      ) {
        if (value is! Map ||
            value['id'] is! String ||
            value['number'] is! int ||
            value['title'] is! String ||
            value['description'] is! String ||
            value['color'] is! String ||
            value['status'] is! String ||
            value['hasStart'] is! bool ||
            !RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(value['color'] as String)) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Nieprawidłowe dane etapów Source.',
          );
        }
        return (
          id: value['id'] as String,
          number: value['number'] as int,
          title: value['title'] as String,
          description: value['description'] as String,
          color: (value['color'] as String).toUpperCase(),
          status: value['status'] as String,
          hasStart: value['hasStart'] as bool,
        );
      }).toList();
      final comments = (response['sourceCanvasComments'] as List? ?? const [])
          .map((value) {
            if (value is! Map ||
                value['id'] is! String ||
                value['text'] is! String ||
                value['color'] is! String ||
                !RegExp(r'^#[0-9A-Fa-f]{6}$')
                    .hasMatch(value['color'] as String) ||
                value['x'] is! num ||
                value['y'] is! num ||
                value['width'] is! num ||
                value['height'] is! num) {
              throw const ApiException(
                'INVALID_WORKSPACE_RESPONSE',
                'Nieprawidłowe dane komentarzy Canvasu.',
              );
            }
            return (
              id: value['id'] as String,
              text: value['text'] as String,
              color: (value['color'] as String).toUpperCase(),
              x: (value['x'] as num).toDouble(),
              y: (value['y'] as num).toDouble(),
              width: (value['width'] as num).toDouble(),
              height: (value['height'] as num).toDouble(),
            );
          })
          .toList();
      final positions = <String, Offset>{};
      var nonStartIndex = 0;
      var startIndex = 0;
      for (final task in tasks) {
        final index = task.isStart ? startIndex++ : nonStartIndex++;
        positions[task.id] = task.canvasPosition == null
            ? (task.isStart
                  ? Offset(80, 80 + index * 240)
                  : Offset(460 + (index % 4) * 400, 80 + (index ~/ 4) * 240))
            : Offset(task.canvasPosition!.x, task.canvasPosition!.y);
      }
      final connections = <_GraphConnection>[
        for (final task in tasks)
          for (final connection in task.connections)
            (
              sourceTaskId: connection.dependsOnTaskId,
              sourcePort: connection.outputPort,
              targetTaskId: task.id,
              targetPort: connection.inputPort,
            ),
      ];
      if (!mounted) return;
      setState(() {
        _tasks = tasks;
        _stages = stages;
        _comments = comments;
        _selectedNodes.clear();
        _positions
          ..clear()
          ..addAll(positions);
        _connections = connections;
        _version =
            response['taskGraphVersion'] as String? ??
            response['version'] as String?;
        _roadmapVersion = response['version'] as String?;
        _loading = false;
      });
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error.toString();
        });
      }
    }
  }

  double _nodeHeight(WorkspaceTask task) =>
      _nodeHeaderHeight +
      math.max(task.inputs.length, task.outputs.length) * _portRowHeight +
      12 +
      (task.description.isNotEmpty ? 48 : 0) +
      (task.subtasks.isNotEmpty ? 28 : 0);

  Offset _portOffset(String taskId, String port, {required bool output}) {
    final task = _tasks.firstWhere((item) => item.id == taskId);
    final ports = output ? task.outputs : task.inputs;
    final index = math.max(0, ports.indexOf(port));
    final position = _positions[taskId] ?? Offset.zero;
    return Offset(
      position.dx + (output ? _nodeWidth : 0),
      position.dy + _nodeHeaderHeight + index * _portRowHeight + 20,
    );
  }

  Future<bool> _saveGraph() async {
    final version = _version;
    if (version == null || _saving) return false;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/teams/${widget.team.id}/task-graph',
        method: 'PUT',
        data: {
          'version': version,
          'positions': [
            for (final task in _tasks)
              {
                'taskId': task.id,
                'x': _positions[task.id]!.dx.clamp(0, 10000).toDouble(),
                'y': _positions[task.id]!.dy.clamp(0, 10000).toDouble(),
              },
          ],
          'connections': [
            for (final connection in _connections)
              {
                'sourceTaskId': connection.sourceTaskId,
                'sourcePort': connection.sourcePort,
                'targetTaskId': connection.targetTaskId,
                'targetPort': connection.targetPort,
              },
          ],
          'comments': [
            for (final comment in _comments)
              {
                'id': comment.id,
                'text': comment.text,
                'color': comment.color,
                'x': comment.x,
                'y': comment.y,
                'width': comment.width,
                'height': comment.height,
              },
          ],
        },
      );
      if (!mounted) return false;
      setState(() {
        _version = response['version'] as String? ?? version;
        _dirty = false;
      });
      widget.onChanged();
      await _load();
      return _error == null;
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _prepareChange() async {
    if (_loading || _saving) return false;
    return !_dirty || await _saveGraph();
  }

  Future<void> _addTask() async {
    if (!await _prepareChange() || !mounted) return;
    _editing = true;
    try {
      final available = _stages
          .where((stage) => stage.hasStart && stage.status != 'APPROVED')
          .toList();
      if (available.isEmpty) {
        setState(
          () => _error = 'Najpierw dodaj węzeł Start niezatwierdzonego etapu.',
        );
        return;
      }
      final selectedStage = available.length == 1
          ? available.single.id
          : await showDialog<String>(
              context: context,
              builder: (context) => SimpleDialog(
                title: const Text('Wybierz etap taska'),
                children: [
                  for (final stage in available)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(context, stage.id),
                      child: Text('${stage.number}. ${stage.title}'),
                    ),
                ],
              ),
            );
      if (selectedStage == null || !mounted) return;
      final draft = await showWorkspaceTaskEditor(
        context,
        assignees: [
          for (final member in widget.team.members)
            (id: member.botId, name: member.name),
        ],
        allowUnassigned: true,
        availableTasks: const [],
      );
      if (draft == null || !mounted) return;
      try {
        await widget.api.request(
          '/workspace/teams/${widget.team.id}/tasks',
          method: 'POST',
          data: {
            'title': draft.title,
            'description': draft.description,
            'botId': draft.assigneeId.isEmpty ? null : draft.assigneeId,
            'priority': draft.priority,
            'milestoneId': selectedStage,
            'estimatedMinutes': draft.estimatedMinutes,
            'acceptanceCriteria': draft.acceptanceCriteria,
            'fileScopes': draft.fileScopes,
            'inputs': draft.inputs,
            'outputs': draft.outputs,
            'dependencyIds': const [],
          },
        );
        widget.onChanged();
        await _load();
      } on Exception catch (error) {
        if (mounted) setState(() => _error = error.toString());
      }
    } finally {
      _editing = false;
    }
  }

  void _cancelContextMenu() {
    _contextMenuTimer?.cancel();
    _contextMenuTimer = null;
    _contextPointer = null;
    _contextPointerPosition = null;
    _contextPointerLocalPosition = null;
  }

  void _onCanvasPointerDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    if (_contextPointer != null) {
      _cancelContextMenu();
      return;
    }
    _contextPointer = event.pointer;
    _contextPointerPosition = event.position;
    _contextPointerLocalPosition = event.localPosition;
    _contextMenuTimer = Timer(const Duration(seconds: 5), () {
      final position = _contextPointerPosition;
      final localPosition = _contextPointerLocalPosition;
      _cancelContextMenu();
      if (mounted && position != null && localPosition != null) {
        _showCanvasMenu(position, localPosition);
      }
    });
  }

  void _onCanvasPointerMove(PointerMoveEvent event) {
    final position = _contextPointerPosition;
    if (event.pointer == _contextPointer &&
        position != null &&
        (event.position - position).distance > kTouchSlop) {
      _cancelContextMenu();
    }
  }

  void _setCanvasHover(bool hovering) {
    if (!kIsWeb) return;
    _browserMenuChange = _browserMenuChange.then((_) async {
      try {
        if (hovering && BrowserContextMenu.enabled) {
          await BrowserContextMenu.disableContextMenu();
          _restoreBrowserMenu = true;
        } else if (!hovering && _restoreBrowserMenu) {
          await BrowserContextMenu.enableContextMenu();
          _restoreBrowserMenu = false;
        }
      } on PlatformException catch (error) {
        if (mounted) {
          setState(() => _error = error.toString());
        } else {
          FlutterError.reportError(
            FlutterErrorDetails(exception: error, library: 'Source Canvas'),
          );
        }
      }
    });
  }

  Future<void> _showCanvasMenu(
    Offset globalPosition,
    Offset localPosition,
  ) async {
    if (_loading || _saving) return;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final position = overlay.globalToLocal(globalPosition);
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(position.dx, position.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(value: 'task', child: const Text('Dodaj nowy węzeł')),
        PopupMenuItem(value: 'stage', child: const Text('Dodaj nowy etap')),
        PopupMenuItem(
          value: 'comment',
          enabled: _selectedNodes.isNotEmpty,
          child: const Text('Dodaj komentarz do zaznaczonych'),
        ),
        for (final stage in _stages.where((item) => !item.hasStart))
          PopupMenuItem(
            value: 'start:${stage.id}',
            child: Text('Start ${stage.title}'),
          ),
        for (final stage in _stages.where((item) => !item.hasStart))
          PopupMenuItem(
            value: 'delete-stage:${stage.id}',
            enabled:
                _stages.length > 1 &&
                _tasks.any(
                  (task) => task.isStart && task.milestoneId != stage.id,
                ),
            child: Text('Usuń etap ${stage.title}'),
          ),
      ],
    );
    if (action == 'task' && mounted) await _addTask();
    if (action == 'stage' && mounted) await _editStage();
    if (action == 'comment' && mounted) await _editComment();
    if (action != null && action.startsWith('start:') && mounted) {
      await _addStart(action.substring(6), localPosition);
    }
    if (action != null && action.startsWith('delete-stage:') && mounted) {
      await _deleteStage(
        _stages.firstWhere((stage) => stage.id == action.substring(13)),
      );
    }
  }

  Future<void> _editStage([_GraphStage? stage]) async {
    if (!await _prepareChange() || !mounted) return;
    final version = _roadmapVersion;
    if (version == null) return;
    final title = TextEditingController(text: stage?.title ?? '');
    final description = TextEditingController(text: stage?.description ?? '');
    final number = TextEditingController(text: stage?.number.toString() ?? '');
    final form = GlobalKey<FormState>();
    var color = stage?.color ?? '#49B879';
    final route =
        DialogRoute<
          ({String title, String description, int? number, String color})
        >(
          context: context,
          builder: (context) => StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: Text(stage == null ? 'Dodaj nowy etap' : 'Edytuj etap'),
              content: Form(
                key: form,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextFormField(
                        controller: title,
                        maxLength: 200,
                        decoration: const InputDecoration(
                          labelText: 'Nazwa etapu',
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                            ? 'Podaj nazwę etapu.'
                            : null,
                      ),
                      TextFormField(
                        controller: description,
                        maxLength: 5000,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Opis etapu',
                        ),
                      ),
                      if (stage != null)
                        TextFormField(
                          controller: number,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Numer etapu',
                          ),
                          validator: (value) {
                            final parsed = int.tryParse(value ?? '');
                            return parsed == null ||
                                    parsed < 1 ||
                                    parsed > 1000000
                                ? 'Podaj numer od 1 do 1000000.'
                                : null;
                          },
                        ),
                      DropdownButtonFormField<String>(
                        initialValue: color,
                        decoration: const InputDecoration(
                          labelText: 'Kolor Startu',
                        ),
                        items: [
                          if (!_graphColors.containsKey(color))
                            DropdownMenuItem(value: color, child: Text(color)),
                          for (final entry in _graphColors.entries)
                            DropdownMenuItem(
                              value: entry.key,
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.circle,
                                    color: _graphColor(entry.key),
                                    size: 18,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(entry.value),
                                ],
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setDialogState(() => color = value);
                          }
                        },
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
                    if (!form.currentState!.validate()) return;
                    Navigator.pop(context, (
                      title: title.text.trim(),
                      description: description.text.trim(),
                      number: stage == null ? null : int.parse(number.text),
                      color: color,
                    ));
                  },
                  child: const Text('Zapisz etap'),
                ),
              ],
            ),
          ),
        );
    _editing = true;
    final result = await Navigator.of(context).push(route);
    await route.completed;
    _editing = false;
    title.dispose();
    description.dispose();
    number.dispose();
    if (result == null || !mounted) return;
    try {
      await widget.api.request(
        '/workspace/teams/${widget.team.id}/source-stages${stage == null ? '' : '/${stage.id}'}',
        method: stage == null ? 'POST' : 'PATCH',
        data: {
          'version': version,
          'title': result.title,
          'description': result.description,
          'color': result.color,
          if (result.number != null) 'number': result.number,
        },
      );
      widget.onChanged();
      await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _addStart(String stageId, Offset position) async {
    if (!await _prepareChange() || !mounted) return;
    final version = _roadmapVersion;
    if (version == null) return;
    try {
      await widget.api.request(
        '/workspace/teams/${widget.team.id}/source-stages/$stageId/start',
        method: 'POST',
        data: {
          'version': version,
          'position': {
            'x': position.dx.clamp(0, 10000).toDouble(),
            'y': position.dy.clamp(0, 10000).toDouble(),
          },
        },
      );
      widget.onChanged();
      await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _deleteStage(_GraphStage stage) async {
    if (!await _prepareChange() || !mounted) return;
    _editing = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usuń etap ze Startem?'),
        content: Text(
          'Etap „${stage.title}”, jego Start i niewykonane węzły zostaną usunięte. '
          'Historia wykonanych zadań jest chroniona. Tej operacji nie można cofnąć.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Usuń etap'),
          ),
        ],
      ),
    ).whenComplete(() => _editing = false);
    if (confirmed != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await widget.api.request(
        '/workspace/teams/${widget.team.id}/source-stages/${stage.id}',
        method: 'DELETE',
        data: {
          'version': _roadmapVersion,
          'graphVersion': _version,
          'confirmed': true,
        },
      );
      widget.onChanged();
      await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editComment([_GraphComment? existing]) async {
    if (existing == null && _selectedNodes.isEmpty) return;
    final controller = TextEditingController(text: existing?.text ?? '');
    final form = GlobalKey<FormState>();
    var color = existing?.color ?? '#5C9BFF';
    final route = DialogRoute<({String text, String color})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(
            existing == null ? 'Dodaj komentarz' : 'Edytuj komentarz',
          ),
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: controller,
                  maxLength: 500,
                  decoration: const InputDecoration(
                    labelText: 'Treść komentarza',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Podaj treść komentarza.'
                      : null,
                ),
                DropdownButtonFormField<String>(
                  initialValue: color,
                  decoration: const InputDecoration(
                    labelText: 'Kolor komentarza',
                  ),
                  items: [
                    if (!_graphColors.containsKey(color))
                      DropdownMenuItem(value: color, child: Text(color)),
                    for (final entry in _graphColors.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Row(
                          children: [
                            Icon(
                              Icons.circle,
                              color: _graphColor(entry.key),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Text(entry.value),
                          ],
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) update(() => color = value);
                  },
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
              onPressed: () {
                if (form.currentState!.validate()) {
                  Navigator.pop(context, (
                    text: controller.text.trim(),
                    color: color,
                  ));
                }
              },
              child: const Text('Zapisz komentarz'),
            ),
          ],
        ),
      ),
    );
    _editing = true;
    final result = await Navigator.of(context).push(route);
    await route.completed;
    _editing = false;
    controller.dispose();
    if (result == null || !mounted) return;
    setState(() {
      if (existing != null) {
        final index = _comments.indexWhere(
          (comment) => comment.id == existing.id,
        );
        if (index < 0) return;
        _comments[index] = (
          id: existing.id,
          text: result.text,
          color: result.color,
          x: existing.x,
          y: existing.y,
          width: existing.width,
          height: existing.height,
        );
      } else {
        final nodes = _tasks
            .where((task) => _selectedNodes.contains(task.id))
            .toList();
        if (nodes.isEmpty) return;
        final left = nodes
            .map((task) => _positions[task.id]!.dx)
            .reduce(math.min);
        final top = nodes
            .map((task) => _positions[task.id]!.dy)
            .reduce(math.min);
        final right = nodes
            .map((task) => _positions[task.id]!.dx + _nodeWidth)
            .reduce(math.max);
        final bottom = nodes
            .map((task) => _positions[task.id]!.dy + _nodeHeight(task))
            .reduce(math.max);
        final x = math.max(0.0, left - 24);
        final y = math.max(0.0, top - 48);
        if (_comments.length >= 200 ||
            right - x + 24 > 10000 ||
            bottom - y + 24 > 10000) {
          _error = 'Za dużo komentarzy lub zaznaczone węzły są zbyt daleko od siebie.';
          return;
        }
        var id = 'comment-${DateTime.now().microsecondsSinceEpoch}';
        var suffix = 0;
        while (_comments.any((comment) => comment.id == id)) {
          id = 'comment-${DateTime.now().microsecondsSinceEpoch}-${suffix++}';
        }
        _comments.add((
          id: id,
          text: result.text,
          color: result.color,
          x: x,
          y: y,
          width: right - x + 24,
          height: bottom - y + 24,
        ));
        _selectedNodes.clear();
      }
      _dirty = true;
    });
  }

  Widget _buildComment(_GraphComment comment) {
    final color = _graphColor(comment.color);
    return Positioned(
      left: comment.x,
      top: comment.y,
      width: comment.width,
      height: comment.height,
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.09),
                  border: Border.all(
                    color: color.withValues(alpha: 0.8),
                    width: 2,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 40,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) {
                _commentDragNodes = _tasks
                    .where((task) {
                      final position = _positions[task.id]!;
                      return position.dx >= comment.x &&
                          position.dy >= comment.y &&
                          position.dx + _nodeWidth <=
                              comment.x + comment.width &&
                          position.dy + _nodeHeight(task) <=
                              comment.y + comment.height;
                    })
                    .map((task) => task.id)
                    .toSet();
              },
              onPanUpdate: (details) {
                final index = _comments.indexWhere(
                  (item) => item.id == comment.id,
                );
                if (index < 0) return;
                final current = _comments[index];
                final scale = _transform.value.getMaxScaleOnAxis();
                var dx = details.delta.dx / scale;
                var dy = details.delta.dy / scale;
                var minX = current.x;
                var minY = current.y;
                var maxX = current.x;
                var maxY = current.y;
                for (final id in _commentDragNodes) {
                  final position = _positions[id]!;
                  minX = math.min(minX, position.dx);
                  minY = math.min(minY, position.dy);
                  maxX = math.max(maxX, position.dx);
                  maxY = math.max(maxY, position.dy);
                }
                dx = dx.clamp(-minX, 10000 - maxX).toDouble();
                dy = dy.clamp(-minY, 10000 - maxY).toDouble();
                setState(() {
                  _comments[index] = (
                    id: current.id,
                    text: current.text,
                    color: current.color,
                    x: current.x + dx,
                    y: current.y + dy,
                    width: current.width,
                    height: current.height,
                  );
                  for (final id in _commentDragNodes) {
                    _positions[id] = _positions[id]! + Offset(dx, dy);
                  }
                  _dirty = true;
                });
              },
              child: Container(
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.5),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(12),
                  ),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        comment.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Edytuj komentarz',
                      onPressed: () => _editComment(comment),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                    ),
                    IconButton(
                      tooltip: 'Usuń komentarz',
                      onPressed: () => setState(() {
                        _comments.removeWhere((item) => item.id == comment.id);
                        _dirty = true;
                      }),
                      icon: const Icon(Icons.delete_outline, size: 18),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editTask(WorkspaceTask task) async {
    if (!await _prepareChange() || !mounted) return;
    _editing = true;
    final draft = await showWorkspaceTaskEditor(
      context,
      assignees: [
        for (final member in widget.team.members)
          (id: member.botId, name: member.name),
      ],
      selectedAssignee: task.botId,
      allowUnassigned: true,
      taskId: task.id,
      initial: (
        assigneeId: task.botId ?? '',
        title: task.title,
        description: task.description,
        priority: task.priority,
        estimatedMinutes: task.estimatedMinutes,
        acceptanceCriteria: task.acceptanceCriteria,
        fileScopes: task.fileScopes,
        inputs: task.inputs,
        outputs: task.outputs,
        dependencyIds: const <String>[],
      ),
      availableTasks: const [],
    ).whenComplete(() => _editing = false);
    if (draft == null || !mounted) return;
    try {
      await widget.api.request(
        '/workspace/tasks/${task.id}',
        method: 'PATCH',
        data: {
          'title': draft.title,
          'description': draft.description,
          'botId': draft.assigneeId.isEmpty ? null : draft.assigneeId,
          'priority': draft.priority,
          'estimatedMinutes': draft.estimatedMinutes,
          'acceptanceCriteria': draft.acceptanceCriteria,
          'fileScopes': draft.fileScopes,
          'inputs': draft.inputs,
          'outputs': draft.outputs,
        },
      );
      widget.onChanged();
      await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _manageSubtasks(WorkspaceTask task) async {
    if (!await _prepareChange() || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Subtaski: ${task.title}'),
        content: SizedBox(
          width: 520,
          child: task.subtasks.isEmpty
              ? const Text('To zadanie nie ma jeszcze subtasków.')
              : ListView(
                  shrinkWrap: true,
                  children: [
                    for (final subtask in task.subtasks)
                      ListTile(
                        leading: CircleAvatar(
                          backgroundColor: workspaceStatusColor(subtask.status),
                          child: Text(subtask.number.toString()),
                        ),
                        title: Text(subtask.title),
                        subtitle: Text(
                          '${workspaceTaskStatuses[subtask.status] ?? subtask.status}'
                          '${subtask.botId == null ? ' · Bez przypisanego bota' : ''}',
                        ),
                        trailing: Wrap(
                          spacing: 4,
                          children: [
                            if (subtask.executionPrompt != null)
                              const Tooltip(
                                message: 'Ma zapisany prompt wykonawczy',
                                child: Icon(Icons.description_outlined),
                              ),
                            IconButton(
                              tooltip: 'Edytuj subtask',
                              onPressed: _saving
                                  ? null
                                  : () {
                                      Navigator.pop(dialogContext);
                                      _editSubtask(task, subtask);
                                    },
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              tooltip: 'Usuń subtask',
                              onPressed: _saving
                                  ? null
                                  : () {
                                      Navigator.pop(dialogContext);
                                      _deleteSubtask(task, subtask);
                                    },
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Zamknij'),
          ),
          FilledButton.icon(
            onPressed: _saving
                ? null
                : () async {
                    Navigator.pop(dialogContext);
                    await _createSubtask(task);
                  },
            icon: const Icon(Icons.add),
            label: const Text('Dodaj subtask'),
          ),
        ],
      ),
    );
  }

  Future<void> _createSubtask(WorkspaceTask parent) async {
    if (!mounted) return;
    final draft = await showWorkspaceTaskEditor(
      context,
      assignees: [
        for (final member in widget.team.members)
          (id: member.botId, name: member.name),
      ],
      allowUnassigned: true,
    );
    if (draft == null || !mounted) return;
    try {
      await widget.api.request(
        '/workspace/tasks/${parent.id}/subtasks',
        method: 'POST',
        data: {
          'title': draft.title,
          'description': draft.description,
          'botId': draft.assigneeId.isEmpty ? null : draft.assigneeId,
          'priority': draft.priority,
          'estimatedMinutes': draft.estimatedMinutes,
          'acceptanceCriteria': draft.acceptanceCriteria,
          'fileScopes': draft.fileScopes,
          'inputs': draft.inputs,
          'outputs': draft.outputs,
          'dependencyIds': draft.dependencyIds,
        },
      );
      widget.onChanged();
      await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _editSubtask(
    WorkspaceTask parent,
    WorkspaceSubtask subtask,
  ) async {
    _editing = true;
    final draft = await showWorkspaceTaskEditor(
      context,
      assignees: [
        for (final member in widget.team.members)
          (id: member.botId, name: member.name),
      ],
      allowUnassigned: true,
      taskId: subtask.id,
      availableSubtasks: parent.subtasks,
      initial: (
        assigneeId: subtask.botId ?? '',
        title: subtask.title,
        description: subtask.description,
        priority: subtask.priority,
        estimatedMinutes: subtask.estimatedMinutes,
        acceptanceCriteria: subtask.acceptanceCriteria,
        fileScopes: subtask.fileScopes,
        inputs: subtask.inputs,
        outputs: subtask.outputs,
        dependencyIds: subtask.dependencyIds,
      ),
    ).whenComplete(() => _editing = false);
    if (draft == null || !mounted) return;
    try {
      final response = await widget.api.request(
        '/workspace/tasks/${subtask.id}',
        method: 'PATCH',
        data: {
          'title': draft.title,
          'description': draft.description,
          'botId': draft.assigneeId.isEmpty ? null : draft.assigneeId,
          'priority': draft.priority,
          'estimatedMinutes': draft.estimatedMinutes,
          'acceptanceCriteria': draft.acceptanceCriteria,
          'fileScopes': draft.fileScopes,
          'inputs': draft.inputs,
          'outputs': draft.outputs,
          'dependencyIds': draft.dependencyIds,
        },
      );
      if (response['ok'] != true) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie potwierdził zapisu subtasku.',
        );
      }
      widget.onChanged();
      await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _deleteSubtask(
    WorkspaceTask parent,
    WorkspaceSubtask subtask,
  ) async {
    if (!await _prepareChange() || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usuń subtask?'),
        content: Text(
          'Subtask „${subtask.title}” zostanie usunięty. Historia wykonania lub zależności mogą zablokować tę operację.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Usuń'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.api.request(
        '/workspace/tasks/${parent.id}/subtasks/${subtask.id}',
        method: 'DELETE',
      );
      widget.onChanged();
      await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _deleteTask(WorkspaceTask task) async {
    if (task.isStart) return;
    if (!await _prepareChange() || !mounted) return;
    final hasChildren = _connections.any(
      (connection) => connection.sourceTaskId == task.id,
    );
    if (hasChildren) {
      setState(
        () => _error =
            'Najpierw przepnij taski zależne od „${task.title}”, aby zachować ciągłość grafu.',
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usuń task?'),
        content: Text('Task „${task.title}” zostanie usunięty z grafu.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Usuń'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.api.request('/workspace/tasks/${task.id}', method: 'DELETE');
      widget.onChanged();
      await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  void _selectInput(String taskId, String port) {
    final selected = _selectedOutput;
    if (selected == null) {
      setState(() => _error = 'Najpierw wybierz port wyjściowy taska.');
      return;
    }
    if (selected.taskId == taskId) {
      setState(() {
        _selectedOutput = null;
        _error = 'Nie można połączyć taska z samym sobą.';
      });
      return;
    }
    setState(() {
      _connections.removeWhere(
        (connection) =>
            connection.targetTaskId == taskId &&
            (connection.sourceTaskId == selected.taskId ||
                _tasks.any(
                  (task) => task.isStart && task.id == connection.sourceTaskId,
                )),
      );
      _connections.add((
        sourceTaskId: selected.taskId,
        sourcePort: selected.port,
        targetTaskId: taskId,
        targetPort: port,
      ));
      _selectedOutput = null;
      _dirty = true;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final startCount = _tasks.where((task) => task.isStart).length;
    var graphWidth = _positions.values.fold<double>(
      2200,
      (extent, position) => math.max(extent, position.dx + _nodeWidth + 160),
    );
    var graphHeight = _positions.entries.fold<double>(1400, (extent, entry) {
      final task = _tasks.where((item) => item.id == entry.key).firstOrNull;
      return math.max(
        extent,
        entry.value.dy + (task == null ? 200 : _nodeHeight(task)) + 160,
      );
    });
    for (final comment in _comments) {
      graphWidth = math.max(graphWidth, comment.x + comment.width + 160);
      graphHeight = math.max(graphHeight, comment.y + comment.height + 160);
    }
    return AbsorbPointer(
      absorbing: _saving,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Graf zadań · Blueprint',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              FilledButton.tonalIcon(
                onPressed: _loading || _saving || startCount < 1
                    ? null
                    : _addTask,
                icon: const Icon(Icons.add),
                label: const Text('Dodaj task'),
              ),
              OutlinedButton.icon(
                onPressed: _loading || _saving ? null : () => _editStage(),
                icon: const Icon(Icons.playlist_add),
                label: const Text('Dodaj nowy etap'),
              ),
              OutlinedButton.icon(
                onPressed: _saving || _selectedNodes.isEmpty
                    ? null
                    : () => _editComment(),
                icon: const Icon(Icons.comment_outlined),
                label: Text('Komentarz (${_selectedNodes.length})'),
              ),
              OutlinedButton.icon(
                onPressed: _loading || _saving || _dirty ? null : _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Odśwież'),
              ),
              FilledButton.icon(
                onPressed: !_dirty || _saving ? null : _saveGraph,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                label: Text(_dirty ? 'Zapisz graf' : 'Zapisano'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Kliknij nagłówki, aby zaznaczyć wiele węzłów i dodać komentarz. Przeciągaj nagłówki; port wyjściowy połącz z wejściowym. Przed dodaniem lub edycją węzła zmiany grafu zapisują się automatycznie.',
          ),
          if (startCount == 0)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Graf wymaga węzła Start. Dodaj go z menu Canvasu przed dodaniem tasków.',
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 12),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_tasks.isEmpty)
            const Center(child: Text('Graf nie zawiera węzła Start.'))
          else
            SizedBox(
              height: 560,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: MouseRegion(
                  onEnter: (_) => _setCanvasHover(true),
                  onExit: (_) => _setCanvasHover(false),
                  child: ColoredBox(
                    color: const Color(0xFF17191E),
                    child: InteractiveViewer(
                      transformationController: _transform,
                      constrained: false,
                      minScale: 0.3,
                      maxScale: 1.5,
                      boundaryMargin: const EdgeInsets.all(240),
                      child: SizedBox(
                        width: graphWidth,
                        height: graphHeight,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: Listener(
                                behavior: HitTestBehavior.opaque,
                                onPointerDown: _onCanvasPointerDown,
                                onPointerMove: _onCanvasPointerMove,
                                onPointerUp: (event) {
                                  if (event.pointer == _contextPointer) {
                                    _cancelContextMenu();
                                  }
                                },
                                onPointerCancel: (event) {
                                  if (event.pointer == _contextPointer) {
                                    _cancelContextMenu();
                                  }
                                },
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onSecondaryTapDown: (details) =>
                                      _showCanvasMenu(
                                        details.globalPosition,
                                        details.localPosition,
                                      ),
                                  child: const CustomPaint(
                                    painter: _BlueprintGridPainter(),
                                  ),
                                ),
                              ),
                            ),
                            for (final comment in _comments)
                              _buildComment(comment),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(
                                  painter: _GraphConnectionsPainter(
                                    connections: _connections,
                                    portOffset: _portOffset,
                                  ),
                                ),
                              ),
                            ),
                            for (final task in _tasks) _buildNode(task),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (_connections.isNotEmpty) ...[
            const SizedBox(height: 12),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('Połączenia (${_connections.length})'),
              children: [
                for (final connection in _connections)
                  ListTile(
                    dense: true,
                    title: Text(
                      '${_taskName(connection.sourceTaskId)} · ${connection.sourcePort}  →  ${_taskName(connection.targetTaskId)} · ${connection.targetPort}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Usuń połączenie',
                      onPressed: _saving
                          ? null
                          : () {
                              setState(() {
                                _connections.remove(connection);
                                _dirty = true;
                              });
                            },
                      icon: const Icon(Icons.link_off),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _taskName(String id) =>
      _tasks.where((task) => task.id == id).firstOrNull?.title ?? id;

  Widget _buildNode(WorkspaceTask task) {
    final position = _positions[task.id] ?? Offset.zero;
    final portsCount = math.max(task.inputs.length, task.outputs.length);
    final colors = Theme.of(context).colorScheme;
    final stage = _stages
        .where((item) => item.id == task.milestoneId)
        .firstOrNull;
    final statusColor = task.isStart
        ? _graphColor(stage?.color ?? '#49B879')
        : workspaceStatusColor(task.status);
    return Positioned(
      left: position.dx,
      top: position.dy,
      child: SizedBox(
        width: _nodeWidth,
        height: _nodeHeight(task),
        child: Card(
          margin: EdgeInsets.zero,
          color: const Color(0xFF242730),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: _selectedNodes.contains(task.id)
                  ? const Color(0xFF66C8FF)
                  : statusColor,
              width: _selectedNodes.contains(task.id) || task.isStart ? 3 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() {
                  if (!_selectedNodes.add(task.id)) {
                    _selectedNodes.remove(task.id);
                  }
                }),
                onPanUpdate: (details) {
                  final scale = _transform.value.getMaxScaleOnAxis();
                  setState(() {
                    _positions[task.id] = Offset(
                      (position.dx + details.delta.dx / scale)
                          .clamp(0, 10000)
                          .toDouble(),
                      (position.dy + details.delta.dy / scale)
                          .clamp(0, 10000)
                          .toDouble(),
                    );
                    _dirty = true;
                  });
                },
                child: Container(
                  height: _nodeHeaderHeight,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  color: statusColor.withValues(alpha: 0.16),
                  child: Row(
                    children: [
                      Icon(
                        task.isStart ? Icons.play_arrow : Icons.task_alt,
                        color: statusColor,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          task.isStart && stage != null
                              ? 'Start ${stage.title} · ${stage.number}'
                              : task.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (task.isStart && stage != null)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Edytuj etap',
                          onPressed: _saving ? null : () => _editStage(stage),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          color: colors.onSurface,
                        ),
                      if (task.isStart && stage != null)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Usuń etap ze Startem',
                          onPressed:
                              _saving ||
                                  _stages.length <= 1 ||
                                  !_tasks.any(
                                    (node) =>
                                        node.isStart &&
                                        node.milestoneId != stage.id,
                                  )
                              ? null
                              : () => _deleteStage(stage),
                          icon: const Icon(Icons.delete_outline, size: 18),
                          color: colors.onSurface,
                        ),
                      if (!task.isStart && task.status == 'TODO') ...[
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Subtaski (${task.subtasks.length})',
                          onPressed: _saving
                              ? null
                              : () => _manageSubtasks(task),
                          icon: const Icon(
                            Icons.account_tree_outlined,
                            size: 18,
                          ),
                          color: colors.onSurface,
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Edytuj task',
                          onPressed: _saving ? null : () => _editTask(task),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          color: colors.onSurface,
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Usuń task',
                          onPressed: _saving ? null : () => _deleteTask(task),
                          icon: const Icon(Icons.delete_outline, size: 18),
                          color: colors.onSurface,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              for (var index = 0; index < portsCount; index++)
                SizedBox(
                  height: _portRowHeight,
                  child: Row(
                    children: [
                      Expanded(
                        child: index < task.inputs.length
                            ? _portButton(
                                label: task.inputs[index],
                                icon: Icons.circle_outlined,
                                selected: false,
                                onPressed:
                                    task.status == 'TODO' &&
                                        stage?.status != 'APPROVED'
                                    ? () => _selectInput(
                                        task.id,
                                        task.inputs[index],
                                      )
                                    : null,
                                alignment: Alignment.centerLeft,
                              )
                            : const SizedBox.shrink(),
                      ),
                      Expanded(
                        child: index < task.outputs.length
                            ? _portButton(
                                label: task.outputs[index],
                                icon: Icons.circle,
                                selected:
                                    _selectedOutput?.taskId == task.id &&
                                    _selectedOutput?.port ==
                                        task.outputs[index],
                                onPressed: stage?.status != 'APPROVED'
                                    ? () {
                                        setState(() {
                                          final current = _selectedOutput;
                                          _selectedOutput =
                                              current?.taskId == task.id &&
                                                  current?.port ==
                                                      task.outputs[index]
                                              ? null
                                              : (
                                                  taskId: task.id,
                                                  port: task.outputs[index],
                                                );
                                          _error = null;
                                        });
                                      }
                                    : null,
                                alignment: Alignment.centerRight,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              if (task.description.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                  child: Text(
                    task.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ),
              if (task.subtasks.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${task.subtasks.length} subtask${task.subtasks.length == 1 ? '' : 'ów'}',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _portButton({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback? onPressed,
    required Alignment alignment,
  }) => Align(
    alignment: alignment,
    child: TextButton.icon(
      onPressed: onPressed,
      iconAlignment: alignment == Alignment.centerRight
          ? IconAlignment.end
          : IconAlignment.start,
      style: TextButton.styleFrom(
        foregroundColor: selected ? const Color(0xFF64B5F6) : Colors.white70,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon, size: 10),
      label: SizedBox(
        width: 92,
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ),
  );
}

class _BlueprintGridPainter extends CustomPainter {
  const _BlueprintGridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final minor = Paint()
      ..color = const Color(0xFF2C3039)
      ..strokeWidth = 1;
    final major = Paint()
      ..color = const Color(0xFF383D47)
      ..strokeWidth = 1.2;
    for (double x = 0; x <= size.width; x += 24) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        x % 120 == 0 ? major : minor,
      );
    }
    for (double y = 0; y <= size.height; y += 24) {
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        y % 120 == 0 ? major : minor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BlueprintGridPainter oldDelegate) => false;
}

class _GraphConnectionsPainter extends CustomPainter {
  const _GraphConnectionsPainter({
    required this.connections,
    required this.portOffset,
  });

  final List<_GraphConnection> connections;
  final Offset Function(String taskId, String port, {required bool output})
  portOffset;

  @override
  void paint(Canvas canvas, Size size) {
    for (final connection in connections) {
      final start = portOffset(
        connection.sourceTaskId,
        connection.sourcePort,
        output: true,
      );
      final end = portOffset(
        connection.targetTaskId,
        connection.targetPort,
        output: false,
      );
      final horizontal = math.max(50.0, (end.dx - start.dx) * 0.45);
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..cubicTo(
          start.dx + horizontal,
          start.dy,
          end.dx - horizontal,
          end.dy,
          end.dx,
          end.dy,
        );
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF68B7FF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
      canvas.drawCircle(end, 5, Paint()..color = const Color(0xFF68B7FF));
    }
  }

  @override
  bool shouldRepaint(covariant _GraphConnectionsPainter oldDelegate) => true;
}
