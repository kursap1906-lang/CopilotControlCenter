import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/api.dart';
import 'workspace_data.dart';
import 'workspace_project_brief_generator.dart';
import 'workspace_shell.dart';
import 'workspace_search.dart';
import 'workspace_team_search.dart';
import 'workspace_project_brief_background.dart';

String _projectTeamBotCount(int count) {
  final lastTwo = count % 100;
  final last = count % 10;
  final noun = count == 1
      ? 'bot'
      : last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14)
      ? 'boty'
      : 'botów';
  return '$count $noun';
}

class ProjectTeamsPanel extends StatefulWidget {
  const ProjectTeamsPanel({
    required this.project,
    required this.teams,
    required this.availableTeams,
    required this.roles,
    required this.api,
    required this.onChanged,
    this.onGenerationChanged,
    super.key,
  });

  final WorkspaceProject project;
  final List<WorkspaceTeam> teams;
  final List<WorkspaceTeam> availableTeams;
  final List<WorkspaceRole> roles;
  final ApiClient api;
  final VoidCallback onChanged;
  final Future<void> Function(WorkspaceProjectBriefGeneration?)?
  onGenerationChanged;

  @override
  State<ProjectTeamsPanel> createState() => _ProjectTeamsPanelState();
}

class _ProjectTeamsPanelState extends State<ProjectTeamsPanel> {
  String? _busyId;
  String? _error;

  Future<void> _add() async {
    final template = await showDialog<WorkspaceTeam>(
      context: context,
      builder: (context) => _AddTeamDialog(
        teams: widget.availableTeams
            .where(
              (team) => !widget.teams.any((assigned) => assigned.id == team.id),
            )
            .toList(),
        roles: widget.roles,
      ),
    );
    if (template == null || !mounted) return;
    setState(() {
      _busyId = 'new';
      _error = null;
    });
    try {
      await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}',
        method: 'PATCH',
        data: {'teamId': template.id},
      );
      widget.onChanged();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _remove(WorkspaceTeam team) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usuń zespół z projektu?'),
        content: Text(
          'Zespół „${team.name}” zostanie zatrzymany i usunięty z projektu. '
          'Zespół nie może pracować w trakcie usuwania, dlatego najpierw '
          'wstrzymamy jego koordynację. Zadania, pliki i historia zostaną zachowane.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Zatrzymaj i usuń'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busyId = team.id;
      _error = null;
    });
    try {
      try {
        await widget.api.request(
          '/workspace/teams/${Uri.encodeComponent(team.id)}/execution/stop',
          method: 'POST',
        );
      } on ApiException catch (error) {
        // Brak aktywnego wykonania oznacza, że zespół już nie pracuje.
        if (error.code != 'TEAM_EXECUTION_REQUIRED') rethrow;
      }
      await widget.api.request(
        '/workspace/teams/${Uri.encodeComponent(team.id)}',
        method: 'DELETE',
      );
      widget.onChanged();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) => WorkspacePanel(
    title: 'Zespoły AI',
    trailing: FilledButton.icon(
      onPressed: _busyId != null || widget.project.repository == null
          ? null
          : _add,
      icon: const Icon(Icons.group_add_outlined),
      label: const Text('Dodaj zespół'),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.project.repository == null)
          const Text('Przypisz repozytorium do projektu, aby dodawać zespoły.'),
        if (widget.teams.isEmpty)
          const Text('Do tego projektu nie przypisano jeszcze zespołów AI.'),
        for (final team in widget.teams)
          ListTile(
            key: ValueKey('project-team-row-${team.id}'),
            contentPadding: EdgeInsets.zero,
            leading: const CircleAvatar(child: Icon(Icons.groups_outlined)),
            title: Text(team.name),
            subtitle: Text(
              '${team.members.length} botów · ${team.tasks.length} zadań',
            ),
            trailing: _busyId == team.id
                ? const SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : IconButton(
                    tooltip: 'Usuń zespół z projektu',
                    onPressed: _busyId != null ? null : () => _remove(team),
                    icon: const Icon(Icons.group_remove_outlined),
                  ),
          ),
        if (_busyId == 'new') const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    ),
  );
}

class _AddTeamDialog extends StatefulWidget {
  const _AddTeamDialog({required this.teams, required this.roles});

  final List<WorkspaceTeam> teams;
  final List<WorkspaceRole> roles;

  @override
  State<_AddTeamDialog> createState() => _AddTeamDialogState();
}

class _AddTeamDialogState extends State<_AddTeamDialog> {
  String? _selectedId;
  WorkspaceSearchQuery _search = const WorkspaceSearchQuery();

  List<WorkspaceTeam> get _visible {
    return widget.teams.where((team) {
      return matchesWorkspaceTeamSearch(_search, team, widget.roles);
    }).toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  List<String> _botNames(WorkspaceTeam team) => team.members.isNotEmpty
      ? team.members.map((member) => member.name).toList()
      : team.templateBotIds.map((id) {
          return widget.roles
                  .where((role) => role.id == id)
                  .firstOrNull
                  ?.name ??
              'Bot';
        }).toList();

  @override
  Widget build(BuildContext context) => Dialog(
    constraints: const BoxConstraints(maxWidth: 920, maxHeight: 760),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 760),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const CircleAvatar(
                  radius: 24,
                  child: Icon(Icons.groups_outlined),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Dodaj zespół AI',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const Text(
                        'Wybierz zespół jako całość. Utworzymy jego kopię w tym projekcie; szablon i pozostałe projekty pozostaną bez zmian.',
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            WorkspaceSearchButton(
              title: 'Szukaj zespołu',
              value: _search,
              onChanged: (value) => setState(() => _search = value),
              fields: workspaceTeamSearchFields,
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _visible.isEmpty
                  ? Center(
                      child: Text(
                        widget.teams.isEmpty
                            ? 'Nie znaleziono zespołów do dodania. Najpierw utwórz zespół AI w zakładce Zespoły AI.'
                            : 'Brak zespołów pasujących do wyszukiwania.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final columns = constraints.maxWidth >= 620 ? 2 : 1;
                        return GridView.builder(
                          itemCount: _visible.length,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                                mainAxisExtent: 190,
                              ),
                          itemBuilder: (context, index) {
                            final team = _visible[index];
                            final selected = team.id == _selectedId;
                            final names = _botNames(team);
                            final fromOtherProject = team.projectId != null;
                            return Card(
                              key: ValueKey('add-project-team-${team.id}'),
                              clipBehavior: Clip.antiAlias,
                              color: selected
                                  ? Theme.of(context)
                                        .colorScheme
                                        .primaryContainer
                                  : null,
                              child: InkWell(
                                onTap: () =>
                                    setState(() => _selectedId = team.id),
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            selected
                                                ? Icons.radio_button_checked
                                                : Icons.groups_outlined,
                                            color: selected
                                                ? Theme.of(context)
                                                      .colorScheme
                                                      .primary
                                                : null,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              team.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleMedium,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        fromOtherProject
                                            ? 'Zespół z innego projektu · zostanie skopiowany'
                                            : 'Szablon zespołu AI',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                      if (team.description.isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          team.description,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                      const Spacer(),
                                      Text(
                                        _projectTeamBotCount(names.length),
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelLarge,
                                      ),
                                      if (names.isNotEmpty)
                                        Text(
                                          names.take(3).join(' · '),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Anuluj'),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: _selectedId == null
                      ? null
                      : () => Navigator.pop(
                          context,
                          widget.teams
                              .where((team) => team.id == _selectedId)
                              .firstOrNull,
                        ),
                  icon: const Icon(Icons.group_add_outlined),
                  label: const Text('Dodaj wybrany zespół'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class TeamDocumentsPanel extends StatefulWidget {
  const TeamDocumentsPanel({
    required this.project,
    required this.team,
    required this.api,
    required this.onChanged,
    this.onGenerationChanged,
    super.key,
  });

  final WorkspaceProject project;
  final WorkspaceTeam team;
  final ApiClient api;
  final VoidCallback onChanged;
  final Future<void> Function(WorkspaceProjectBriefGeneration?)?
  onGenerationChanged;

  @override
  State<TeamDocumentsPanel> createState() => _TeamDocumentsPanelState();
}

class _TeamDocumentsPanelState extends State<TeamDocumentsPanel> {
  bool _busy = false;
  String? _error;
  String? _message;

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await action();
      widget.onChanged();
      if (mounted) setState(() => _message = done);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _generate() => showWorkspaceProjectBriefGenerator(
    context,
    api: widget.api,
    project: widget.project,
    teamId: widget.team.id,
    teamName: widget.team.name,
    onGenerationChanged: widget.onGenerationChanged,
    onChanged: widget.onChanged,
  );

  Future<void> _upload() async {
    final List<PlatformFile> selection;
    try {
      selection = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
    } on Object catch (error) {
      setState(
        () => _error = 'Nie udało się otworzyć selektora plików: $error',
      );
      return;
    }
    if (selection.isEmpty || !mounted) return;
    final file = selection.single;
    await _run(() async {
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > 10 * 1024 * 1024) {
        throw const ApiException('PDF_SIZE', 'PDF musi mieć od 1 B do 10 MB.');
      }
      await widget.api.uploadProjectPdf(
        projectId: widget.project.id,
        filename: file.name,
        bytes: bytes,
        teamId: widget.team.id,
      );
    }, done: 'PDF zapisany. Ta sama nazwa tworzy nową wersję.');
  }

  Future<void> _download(WorkspaceDocument document) => _run(() async {
    final bytes = await widget.api.downloadProjectDocument(
      documentId: document.id,
      version: document.version,
    );
    await FilePicker.saveFile(
      fileName: document.filename,
      bytes: bytes,
      mimeType: 'application/pdf',
    );
  });

  Future<void> _delete(WorkspaceDocument document) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usunąć dokument?'),
        content: Text('Dokument „${document.filename}” zostanie ukryty.'),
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
    await _run(() => widget.api.deleteProjectDocument(document.id));
  }

  @override
  Widget build(BuildContext context) {
    final documents = widget.project.documents
        .where((document) => document.teamId == widget.team.id)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : _generate,
              icon: const Icon(Icons.auto_awesome),
              label: const Text('Generuj dokumentację z ankiety'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _upload,
              icon: const Icon(Icons.upload_file),
              label: const Text('Wgraj PDF'),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_message != null) Text(_message!),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 8),
        if (documents.isEmpty)
          const Text('Ten zespół nie ma jeszcze dokumentów.'),
        for (final document in documents)
          ListTile(
            key: ValueKey('team-document-${document.id}'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.picture_as_pdf),
            title: Text(document.filename),
            subtitle: Text('Wersja ${document.version}'),
            trailing: Wrap(
              children: [
                IconButton(
                  tooltip: 'Pobierz ${document.filename}',
                  onPressed: _busy ? null : () => _download(document),
                  icon: const Icon(Icons.download),
                ),
                IconButton(
                  tooltip: 'Usuń ${document.filename}',
                  onPressed: _busy ? null : () => _delete(document),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
