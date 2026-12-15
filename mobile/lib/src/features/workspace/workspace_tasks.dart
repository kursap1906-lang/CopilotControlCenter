import 'package:flutter/material.dart';

import '../../core/api.dart';
import 'workspace_data.dart';
import 'workspace_status.dart';
import 'workspace_shell.dart';
import 'workspace_agent_dialog.dart';
import 'workspace_analysis.dart';

const workspaceTaskPriorities = {
  'LOW': 'Niski',
  'NORMAL': 'Normalny',
  'HIGH': 'Wysoki',
  'URGENT': 'Pilny',
};
const workspaceTaskStatuses = {
  'TODO': 'Oczekuje',
  'IN_PROGRESS': 'W trakcie',
  'BLOCKED': 'Zablokowane',
  'COMPLETED': 'Gotowe',
};
typedef WorkspaceTaskDraft = ({
  String assigneeId,
  String title,
  String description,
  String priority,
  int? estimatedMinutes,
  List<String> acceptanceCriteria,
  List<String> fileScopes,
  List<String> inputs,
  List<String> outputs,
  List<String> dependencyIds,
});
typedef WorkspaceAssignee = ({String id, String name});

Future<WorkspaceTaskDraft?> showWorkspaceTaskEditor(
  BuildContext context, {
  required List<WorkspaceAssignee> assignees,
  String? selectedAssignee,
  WorkspaceTaskDraft? initial,
  List<WorkspaceTask> availableTasks = const [],
  List<WorkspaceSubtask> availableSubtasks = const [],
  String? taskId,
  Future<void> Function(WorkspaceTaskDraft)? onSave,
  bool allowUnassigned = false,
}) => showDialog<WorkspaceTaskDraft>(
  context: context,
  barrierDismissible: false,
  builder: (context) => _TaskEditor(
    assignees: assignees,
    selectedAssignee: selectedAssignee,
    initial: initial,
    availableTasks: availableTasks,
    availableSubtasks: availableSubtasks,
    taskId: taskId,
    onSave: onSave,
    allowUnassigned: allowUnassigned,
  ),
);

class WorkspaceBotSelector extends StatelessWidget {
  const WorkspaceBotSelector({
    required this.bots,
    required this.selected,
    required this.onChanged,
    this.enabled = true,
    super.key,
  });

  final List<WorkspaceAssignee> bots;
  final String? selected;
  final ValueChanged<String?> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      ChoiceChip(
        label: const Text('Wszystkie boty'),
        selected: selected == null,
        onSelected: enabled ? (_) => onChanged(null) : null,
      ),
      for (final bot in bots)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 240),
          child: ChoiceChip(
            label: Text(bot.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            selected: selected == bot.id,
            onSelected: enabled ? (_) => onChanged(bot.id) : null,
          ),
        ),
    ],
  );
}

class _TaskEditor extends StatefulWidget {
  const _TaskEditor({
    required this.assignees,
    required this.selectedAssignee,
    required this.initial,
    required this.availableTasks,
    required this.availableSubtasks,
    required this.taskId,
    required this.onSave,
    required this.allowUnassigned,
  });
  final List<WorkspaceAssignee> assignees;
  final String? selectedAssignee;
  final WorkspaceTaskDraft? initial;
  final List<WorkspaceTask> availableTasks;
  final List<WorkspaceSubtask> availableSubtasks;
  final String? taskId;
  final Future<void> Function(WorkspaceTaskDraft)? onSave;
  final bool allowUnassigned;

  @override
  State<_TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<_TaskEditor> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.initial?.title ?? '');
  late final _description = TextEditingController(
    text: widget.initial?.description ?? '',
  );
  late String? _assignee = _initialAssignee();
  late String _priority = widget.initial?.priority ?? 'NORMAL';
  late final _dependencyIds = {...?widget.initial?.dependencyIds};
  late final _minutes = TextEditingController(
    text: widget.initial?.estimatedMinutes?.toString() ?? '',
  );
  late final _criteria = TextEditingController(
    text: widget.initial?.acceptanceCriteria.join('\n') ?? '',
  );
  late final _fileScopes = TextEditingController(
    text: widget.initial?.fileScopes.join('\n') ?? '',
  );
  late final _inputs = [
    for (final input in widget.initial?.inputs ?? const <String>[])
      TextEditingController(text: input),
    if (widget.initial == null || (widget.initial?.inputs.isEmpty ?? false))
      TextEditingController(text: 'Wejście'),
  ];
  late final _outputs = [
    for (final output in widget.initial?.outputs ?? const <String>[])
      TextEditingController(text: output),
    if (widget.initial == null || (widget.initial?.outputs.isEmpty ?? false))
      TextEditingController(text: 'Wyjście'),
  ];
  bool _saving = false;
  String? _error;

  String? _initialAssignee() {
    final id = widget.initial?.assigneeId ?? widget.selectedAssignee;
    if (widget.allowUnassigned && (id == null || id.isEmpty)) return '';
    return widget.assignees.any((bot) => bot.id == id) ? id : null;
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _minutes.dispose();
    _criteria.dispose();
    _fileScopes.dispose();
    for (final input in _inputs) {
      input.dispose();
    }
    for (final output in _outputs) {
      output.dispose();
    }
    super.dispose();
  }

  List<String> _portValues(List<TextEditingController> ports) => [
    for (final port in ports)
      if (port.text.trim().isNotEmpty) port.text.trim(),
  ];

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_portValues(_inputs).isEmpty || _portValues(_outputs).isEmpty) {
      setState(() => _error = 'Każdy task musi mieć wejście i wyjście.');
      return;
    }
    final assignee = _assignee;
    if (assignee == null) {
      setState(() => _error = 'Wybierz bota.');
      return;
    }
    final draft = (
      assigneeId: assignee,
      title: _title.text.trim(),
      description: _description.text.trim(),
      priority: _priority,
      estimatedMinutes: _minutes.text.trim().isEmpty
          ? null
          : int.parse(_minutes.text.trim()),
      acceptanceCriteria: _criteria.text
          .split('\n')
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList(),
      fileScopes: _fileScopes.text
          .split('\n')
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList(),
      inputs: _portValues(_inputs),
      outputs: _portValues(_outputs),
      dependencyIds: _dependencyIds.toList(),
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave?.call(draft);
      if (mounted) Navigator.pop(context, draft);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(widget.initial == null ? 'Dodaj task' : 'Edytuj task'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _assignee,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Bot odpowiedzialny',
                  ),
                  items: [
                    if (widget.allowUnassigned)
                      const DropdownMenuItem(
                        value: '',
                        child: Text('Bez przypisania — decyzja lidera'),
                      ),
                    for (final bot in widget.assignees)
                      DropdownMenuItem(value: bot.id, child: Text(bot.name)),
                  ],
                  validator: (value) => value == null ? 'Wybierz bota.' : null,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _assignee = value),
                ),
                const SizedBox(height: 12),
                WorkspaceTextField(
                  controller: _title,
                  label: 'Tytuł taska',
                  maxLength: 200,
                  isRequired: true,
                  enabled: !_saving,
                ),
                WorkspaceTextField(
                  controller: _description,
                  label: 'Opis taska',
                  maxLength: 5000,
                  lines: 4,
                  enabled: !_saving,
                ),
                DropdownButtonFormField<String>(
                  initialValue: _priority,
                  decoration: const InputDecoration(labelText: 'Priorytet'),
                  items: [
                    for (final priority in workspaceTaskPriorities.entries)
                      DropdownMenuItem(
                        value: priority.key,
                        child: Text(priority.value),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) {
                          if (value != null) setState(() => _priority = value);
                        },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _minutes,
                  enabled: !_saving,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Szacowany czas (minuty, opcjonalny)',
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) return null;
                    final minutes = int.tryParse(value.trim());
                    return minutes == null || minutes < 1 || minutes > 10080
                        ? 'Podaj od 1 do 10080 minut.'
                        : null;
                  },
                ),
                TextFormField(
                  controller: _criteria,
                  enabled: !_saving,
                  minLines: 2,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: 'Kryteria ukończenia (jedno w wierszu)',
                  ),
                  validator: (value) {
                    final items = (value ?? '')
                        .split('\n')
                        .map((item) => item.trim())
                        .where((item) => item.isNotEmpty);
                    return items.length > 10 ||
                            items.any((item) => item.length > 700)
                        ? 'Maksymalnie 10 kryteriów, po 700 znaków.'
                        : null;
                  },
                ),
                TextFormField(
                  controller: _fileScopes,
                  enabled: !_saving,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'Zakresy plików do pracy równoległej (po jednym w wierszu)',
                    helperText: 'Np. src/api lub src/ui. Puste = praca wyłączna. Bez globów i ..',
                  ),
                  validator: (value) {
                    final paths = (value ?? '')
                        .split('\n')
                        .map((item) => item.trim())
                        .where((item) => item.isNotEmpty);
                    return paths.length > 30 ||
                            paths.any(
                              (path) =>
                                  path.length > 500 ||
                                  path.startsWith('/') ||
                                  RegExp(r'[\\*?]').hasMatch(path) ||
                                  path
                                      .split('/')
                                      .any(
                                        (part) =>
                                            part.isEmpty ||
                                            part == '.' ||
                                            part == '..',
                                      ),
                            )
                        ? 'Podaj do 30 względnych ścieżek bez globów i ..'
                        : null;
                  },
                ),
                const SizedBox(height: 12),
                _TaskPortEditor(
                  label: 'Wejścia',
                  ports: _inputs,
                  enabled: !_saving,
                  onChanged: () => setState(() {}),
                ),
                const SizedBox(height: 12),
                _TaskPortEditor(
                  label: 'Wyjścia',
                  ports: _outputs,
                  enabled: !_saving,
                  onChanged: () => setState(() {}),
                ),
                if (widget.availableTasks.any(
                  (task) => task.id != widget.taskId,
                )) ...[
                  const SizedBox(height: 12),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Zależne od — taski do ukończenia wcześniej'),
                  ),
                  for (final task in widget.availableTasks.where(
                    (task) => task.id != widget.taskId,
                  ))
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _dependencyIds.contains(task.id),
                      title: Text(task.title),
                      subtitle: Text(
                        workspaceTaskStatuses[task.status] ?? task.status,
                      ),
                      onChanged: _saving
                          ? null
                          : (selected) => setState(() {
                              if (selected == true) {
                                _dependencyIds.add(task.id);
                              } else {
                                _dependencyIds.remove(task.id);
                              }
                            }),
                    ),
                ],
                if (widget.availableSubtasks.any(
                  (subtask) => subtask.id != widget.taskId,
                )) ...[
                  const SizedBox(height: 12),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Zależne od — subtaski do ukończenia wcześniej',
                    ),
                  ),
                  for (final subtask in widget.availableSubtasks.where(
                    (subtask) => subtask.id != widget.taskId,
                  ))
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _dependencyIds.contains(subtask.id),
                      title: Text('${subtask.number}. ${subtask.title}'),
                      subtitle: Text(
                        workspaceTaskStatuses[subtask.status] ?? subtask.status,
                      ),
                      onChanged: _saving
                          ? null
                          : (selected) => setState(() {
                              if (selected == true) {
                                _dependencyIds.add(subtask.id);
                              } else {
                                _dependencyIds.remove(subtask.id);
                              }
                            }),
                    ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Anuluj'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Zapisywanie…' : 'Zapisz task'),
        ),
      ],
    ),
  );
}

class _TaskPortEditor extends StatelessWidget {
  const _TaskPortEditor({
    required this.label,
    required this.ports,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final List<TextEditingController> ports;
  final bool enabled;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: Text(label)),
          IconButton(
            tooltip: 'Dodaj $label',
            onPressed: !enabled || ports.length >= 20
                ? null
                : () {
                    ports.add(TextEditingController());
                    onChanged();
                  },
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      for (final (index, port) in ports.indexed)
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: port,
                enabled: enabled,
                maxLength: 100,
                decoration: InputDecoration(labelText: '$label ${index + 1}'),
                validator: (value) => (value?.trim().isEmpty ?? true)
                    ? 'Podaj nazwę portu lub usuń go.'
                    : null,
              ),
            ),
            IconButton(
              tooltip: 'Usuń $label ${index + 1}',
              onPressed: !enabled
                  ? null
                  : () {
                      ports.removeAt(index).dispose();
                      onChanged();
                    },
              icon: const Icon(Icons.remove_circle_outline),
            ),
          ],
        ),
    ],
  );
}

class WorkspaceTeamTasks extends StatefulWidget {
  const WorkspaceTeamTasks({
    required this.team,
    required this.api,
    required this.onChanged,
    this.milestoneId,
    this.roadmap = const [],
    super.key,
  });
  final WorkspaceTeam team;
  final ApiClient api;
  final VoidCallback onChanged;
  final String? milestoneId;
  final List<Map<String, dynamic>> roadmap;

  @override
  State<WorkspaceTeamTasks> createState() => _WorkspaceTeamTasksState();
}

class _WorkspaceTeamTasksState extends State<WorkspaceTeamTasks> {
  String? _selected;
  String? _busyTask;
  String? _error;

  Future<void> _edit([WorkspaceTask? task]) async {
    final result = await showWorkspaceTaskEditor(
      context,
      allowUnassigned: true,
      availableTasks: widget.team.tasks,
      taskId: task?.id,
      assignees: [
        for (final member in widget.team.members)
          (id: member.botId, name: member.name),
      ],
      selectedAssignee: _selected,
      initial: task == null
          ? null
          : (
              assigneeId: task.botId ?? '',
              title: task.title,
              description: task.description,
              priority: task.priority,
              estimatedMinutes: task.estimatedMinutes,
              acceptanceCriteria: task.acceptanceCriteria,
              fileScopes: task.fileScopes,
              inputs: task.inputs,
              outputs: task.outputs,
              dependencyIds: task.dependencyIds,
            ),
      onSave: (draft) async {
        final response = await widget.api.request(
          task == null
              ? '/workspace/teams/${Uri.encodeComponent(widget.team.id)}/tasks'
              : '/workspace/tasks/${Uri.encodeComponent(task.id)}',
          method: task == null ? 'POST' : 'PATCH',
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
            if (widget.milestoneId != null) 'milestoneId': widget.milestoneId,
          },
        );
        if (task == null) {
          parseWorkspaceTask(response['task']);
        } else if (response['ok'] != true) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Serwer nie potwierdził zapisu zadania.',
          );
        }
      },
    );
    if (result != null && mounted) widget.onChanged();
  }

  Future<void> _editAi({bool assignmentOnly = false}) async {
    final milestoneId = widget.milestoneId;
    if (milestoneId == null) return;
    final stage = widget.roadmap
        .where((step) => step['id'] == milestoneId)
        .firstOrNull;
    await showWorkspaceAnalysis(
      context,
      api: widget.api,
      teamId: widget.team.id,
      projectId: widget.team.projectId,
      scopeMilestoneId: milestoneId,
      scopeTitle: stage?['title'] as String?,
      assignmentOnly: assignmentOnly,
      onChanged: widget.onChanged,
    );
  }

  Future<void> _move(WorkspaceTask task) async {
    final target = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Przenieś task do etapu'),
        children: [
          for (final step in widget.roadmap.where(
            (step) =>
                step['id'] != widget.milestoneId &&
                step['status'] != 'APPROVED',
          ))
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, step['id'] as String),
              child: Text(step['title'] as String),
            ),
        ],
      ),
    );
    if (target == null || !mounted) return;
    setState(() {
      _busyTask = task.id;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/tasks/${Uri.encodeComponent(task.id)}',
        method: 'PATCH',
        data: {'milestoneId': target},
      );
      if (response['ok'] != true) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie potwierdził przeniesienia zadania.',
        );
      }
      if (mounted) widget.onChanged();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) {
        setState(() => _busyTask = null);
      }
    }
  }

  Future<void> _delete(WorkspaceTask task) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usunąć task?'),
        content: Text(task.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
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
    setState(() {
      _busyTask = task.id;
      _error = null;
    });
    try {
      await widget.api.request(
        '/workspace/tasks/${Uri.encodeComponent(task.id)}',
        method: 'DELETE',
      );
      if (mounted) widget.onChanged();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busyTask = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bots = [
      for (final member in widget.team.members)
        (id: member.botId, name: member.name),
    ];
    final selected = bots.any((bot) => bot.id == _selected) ? _selected : null;
    final tasks = widget.team.tasks
        .where((task) => selected == null || task.botId == selected)
        .toList();
    final names = {for (final bot in bots) bot.id: bot.name};
    return WorkspacePanel(
      title: 'Zadania zespołu',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WorkspaceBotSelector(
            bots: bots,
            selected: selected,
            enabled: _busyTask == null,
            onChanged: (value) => setState(() => _selected = value),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: bots.isEmpty || _busyTask != null ? null : _edit,
                icon: const Icon(Icons.add),
                label: const Text('Dodaj task'),
              ),
              if (widget.milestoneId != null &&
                  widget.team.tasks.any((task) => task.botId == null))
                OutlinedButton.icon(
                  onPressed: _busyTask != null
                      ? null
                      : () => _editAi(assignmentOnly: true),
                  icon: const Icon(Icons.assignment_ind_outlined),
                  label: const Text('Poproś lidera o przydział'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (widget.team.tasks.any((task) => task.botId == null))
            Text(
              'Zespół niekompletny: ${widget.team.tasks.where((task) => task.botId == null).length} tasków bez wykonawcy. '
              'Lider musi zdecydować o przydziale lub uzupełnieniu specjalizacji. Filtr „Wszystkie boty” pokazuje także nieprzypisane taski.',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (tasks.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('Brak zadań dla wybranych botów.'),
            ),
          for (final task in tasks)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      task.title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (task.isStart)
                      const Chip(
                        avatar: Icon(Icons.flag_outlined, size: 18),
                        label: Text('Start · początek grafu'),
                      ),
                    Text(
                      '${names[task.botId] ?? 'Bez przypisania'} · priorytet: ${workspaceTaskPriorities[task.priority]}',
                    ),
                    if (workspaceTaskAssignmentWarning(task)
                        case final warning?)
                      Text(
                        warning,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    if (task.description.isNotEmpty) Text(task.description),
                    if (task.inputs.isNotEmpty)
                      Text('Wejścia: ${task.inputs.join(', ')}'),
                    if (task.outputs.isNotEmpty)
                      Text('Wyjścia: ${task.outputs.join(', ')}'),
                    if (task.dependencyIds.isNotEmpty)
                      Text(
                        'Zależne od: ${widget.team.tasks.where((candidate) => task.dependencyIds.contains(candidate.id)).map((item) => item.title).join(', ')}',
                      ),
                    if (task.estimatedMinutes != null)
                      Text('Szacowany czas: ${task.estimatedMinutes} min'),
                    if (task.acceptanceCriteria.isNotEmpty) ...[
                      const Text('Kryteria ukończenia:'),
                      for (final criterion in task.acceptanceCriteria)
                        Text('- $criterion'),
                    ],
                    const SizedBox(height: 12),
                    Text(
                      'Status: ${workspaceTaskStatuses[task.status]} — aktualizowany przez bota',
                      style: TextStyle(
                        color: workspaceStatusColor(task.status),
                      ),
                    ),
                    if (!task.isStart)
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _busyTask != null || task.botId == null
                                ? null
                                : () => showWorkspaceAgent(
                                    context,
                                    api: widget.api,
                                    task: task,
                                    onChanged: widget.onChanged,
                                  ),
                            icon: const Icon(Icons.cloud_outlined),
                            label: const Text('Start / podgląd zadania'),
                          ),
                          TextButton.icon(
                            onPressed:
                                _busyTask != null ||
                                    !widget.roadmap.any(
                                      (step) =>
                                          step['id'] != widget.milestoneId &&
                                          step['status'] != 'APPROVED',
                                    )
                                ? null
                                : () => _move(task),
                            icon: const Icon(Icons.drive_file_move_outline),
                            label: const Text('Przenieś task'),
                          ),
                          TextButton.icon(
                            onPressed: _busyTask != null
                                ? null
                                : () => _edit(task),
                            icon: const Icon(Icons.edit),
                            label: const Text('Edytuj task'),
                          ),
                          TextButton.icon(
                            onPressed: _busyTask != null
                                ? null
                                : () => _delete(task),
                            icon: const Icon(Icons.delete_outline),
                            label: const Text('Usuń task'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          if (_busyTask != null) const LinearProgressIndicator(),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }
}
