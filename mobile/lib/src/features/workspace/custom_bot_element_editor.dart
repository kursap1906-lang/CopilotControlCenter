import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/api.dart';
import 'bot_catalog.dart';
import 'bot_document_picker.dart';
import 'workspace_data.dart';
import 'workspace_search.dart';
import 'workspace_catalog_search.dart';

class CustomBotElementEditor extends StatefulWidget {
  const CustomBotElementEditor({
    required this.api,
    required this.catalog,
    required this.kind,
    this.roleId,
    super.key,
  });

  final ApiClient api;
  final BotCatalog catalog;
  final String kind;
  final String? roleId;

  @override
  State<CustomBotElementEditor> createState() => _CustomBotElementEditorState();
}

class _CustomBotElementEditorState extends State<CustomBotElementEditor> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _prompt = TextEditingController();
  final _documentation = TextEditingController();
  final _images = <Map<String, String>>[];
  final _documents = <Map<String, String>>[];
  final _requiredHeads = <String>{};
  late String _category =
      widget.catalog.roles
          .where((role) => !isUnavailableBotRole(role, widget.catalog))
          .firstOrNull
          ?.category ??
      widget.catalog.roles.first.category;
  late String? _roleId = widget.roleId;
  bool _saving = false;
  String? _error;
  WorkspaceSearchQuery _roleSearch = const WorkspaceSearchQuery();
  WorkspaceSearchQuery _headSearch = const WorkspaceSearchQuery();

  @override
  void dispose() {
    for (final controller in [_name, _description, _prompt, _documentation]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDocumentation() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['txt', 'md'],
      );
      if (result.isEmpty || !mounted) return;
      if (result.length != 1) {
        throw const FormatException('Wybierz jeden plik dokumentacji.');
      }
      final file = result.single;
      final length = await file.length();
      if (length != null && length > 200000) {
        throw const FormatException('Plik dokumentacji jest za duży.');
      }
      final bytes = await file.readAsBytes();
      final text = utf8.decode(bytes);
      if (text.length > 50000) {
        throw const FormatException('Dokumentacja może mieć do 50000 znaków.');
      }
      if (!mounted) return;
      setState(() {
        _documentation.text = text;
        _error = null;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _pickImages() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
      );
      if (result.isEmpty || !mounted) return;
      if (_images.length + result.length > 5) {
        throw const FormatException('Maksymalnie 5 grafik na element.');
      }
      final additions = <Map<String, String>>[];
      for (final file in result) {
        final length = await file.length();
        if (length != null && length > 2 * 1024 * 1024) {
          throw const FormatException('Grafika może mieć do 2 MB.');
        }
        final bytes = await file.readAsBytes();
        if (bytes.length > 2 * 1024 * 1024) {
          throw const FormatException('Grafika może mieć do 2 MB.');
        }
        final extension = file.extension?.toLowerCase();
        final mime = switch (extension) {
          'png' => 'image/png',
          'jpg' || 'jpeg' => 'image/jpeg',
          'webp' => 'image/webp',
          _ => throw const FormatException('Wybierz PNG, JPEG lub WebP.'),
        };
        additions.add({
          'name': file.name,
          'data': 'data:$mime;base64,${base64Encode(bytes)}',
        });
      }
      if (!mounted) return;
      setState(() {
        _images.addAll(additions);
        _error = null;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _pickDocuments() async {
    try {
      final additions = await pickBotDocumentUploads(
        existingCount: _documents.length,
        existingBytes: _documents.fold(
          0,
          (total, document) => total + base64Decode(document['data']!).length,
        ),
      );
      if (additions.isEmpty || !mounted) return;
      setState(() {
        _documents.addAll(additions);
        _error = null;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    if (widget.kind != 'ROLE' &&
        widget.catalog.roles
            .where((role) => role.id == _roleId)
            .any((role) => isUnavailableBotRole(role, widget.catalog))) {
      setState(() {
        _error = 'Skille i role związane z 3D, Unreal i Unity są obecnie niedostępne.';
      });
      return;
    }
    if (widget.kind != 'ROLE' && _roleId == null ||
        widget.kind == 'HAND' && _requiredHeads.isEmpty) {
      setState(
        () => _error = 'Wybierz rolę i wymagane skille głowy dla skilla ręki.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/custom-bot-elements',
        method: 'POST',
        data: {
          'kind': widget.kind,
          'name': _name.text.trim(),
          'category': _category,
          'description': _description.text.trim(),
          'mainPrompt': _prompt.text.trim(),
          'documentation': _documentation.text.trim(),
          'documentUploads': _documents,
          'images': _images,
          if (widget.kind != 'ROLE') 'roleId': _roleId,
          'requiredHeadSkillIds': _requiredHeads.toList(),
        },
      );
      final id = requireCreatedId(response, 'element');
      if (mounted) Navigator.pop(context, id);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label,
    int max, {
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      enabled: !_saving,
      maxLength: max,
      minLines: lines,
      maxLines: lines,
      decoration: InputDecoration(
        labelText: label,
        alignLabelWithHint: lines > 1,
        filled: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
      validator: (value) =>
          value == null || value.trim().isEmpty ? 'Pole wymagane.' : null,
    ),
  );

  Color get _accent => switch (widget.kind) {
    'ROLE' => const Color(0xffa78bfa),
    'HEAD' => const Color(0xff60a5fa),
    _ => const Color(0xff2dd4bf),
  };

  IconData get _kindIcon => switch (widget.kind) {
    'ROLE' => Icons.badge_outlined,
    'HEAD' => Icons.psychology_outlined,
    _ => Icons.handyman_outlined,
  };

  String get _kindTitle => switch (widget.kind) {
    'ROLE' => 'Nowa własna rola',
    'HEAD' => 'Nowy skill głowy',
    _ => 'Nowy skill ręki',
  };

  String get _kindDescription => switch (widget.kind) {
    'ROLE' =>
      'Zbuduj kartę roli, która określi specjalizację i zakres pracy bota.',
    'HEAD' =>
      'Dodaj wiedzę i sposób myślenia wykorzystywany przez wybraną rolę.',
    _ =>
      'Opisz praktyczne działania i wymagane umiejętności dla wybranej roli.',
  };

  double get _tileWidth =>
      (MediaQuery.sizeOf(context).width - 112).clamp(180.0, 240.0).toDouble();

  Widget _panel({
    required String title,
    required String description,
    required IconData icon,
    required Widget child,
  }) => Card(
    margin: const EdgeInsets.only(bottom: 14),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: _accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: _accent, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      description,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    ),
  );

  Widget _choiceTile({
    required String title,
    required String description,
    required IconData icon,
    required bool selected,
    required bool locked,
    required VoidCallback onTap,
  }) => SizedBox(
    width: _tileWidth,
    child: Card(
      margin: EdgeInsets.zero,
      color: selected ? _accent.withValues(alpha: 0.10) : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected
              ? _accent
              : Theme.of(context).colorScheme.outlineVariant,
          width: selected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _saving || locked ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: locked ? null : _accent, size: 20),
                  const Spacer(),
                  if (locked)
                    const Icon(Icons.lock_outline, size: 18)
                  else if (selected)
                    Icon(Icons.check_circle, color: _accent, size: 20),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                description,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (locked) ...[
                const SizedBox(height: 8),
                const Text('Zablokowany', style: TextStyle(fontSize: 11)),
              ],
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final role = widget.catalog.roles
        .where((item) => item.id == _roleId)
        .firstOrNull;
    final compatibleHeads = widget.catalog.skills.where(
      (item) =>
          item.kind == 'HEAD' &&
          (role?.compatibleHeadSkills.contains(item.id) ?? false),
    );
    final categories =
        widget.catalog.roles.map((item) => item.category).toSet().toList()
          ..sort();

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: (size.width - 32).clamp(280.0, 980.0).toDouble(),
        height: (size.height - 32).clamp(360.0, 900.0).toDouble(),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(22, 18, 12, 18),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    _accent.withValues(alpha: 0.22),
                    Theme.of(context).colorScheme.surface,
                  ],
                ),
                border: Border(
                  bottom: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: _accent.withValues(alpha: 0.17),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: _accent.withValues(alpha: 0.5)),
                    ),
                    child: Icon(_kindIcon, color: _accent, size: 27),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _kindTitle,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _kindDescription,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Zamknij',
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Form(
                key: _form,
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    _panel(
                      title: 'Tożsamość elementu',
                      description: 'Nadaj nazwę i wybierz obszar pracy.',
                      icon: Icons.tune_outlined,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _field(_name, 'Nazwa', 100),
                          Text(
                            'Kategoria',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final category in categories)
                                ChoiceChip(
                                  label: Text(category),
                                  selected: _category == category,
                                  selectedColor: _accent.withValues(alpha: 0.2),
                                  onSelected: _saving
                                      ? null
                                      : (_) => setState(
                                          () => _category = category,
                                        ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (widget.kind != 'ROLE')
                      _panel(
                        title: 'Powiązanie z rolą',
                        description: 'Skill będzie dostępny dla botów korzystających z tej roli.',
                        icon: Icons.badge_outlined,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            WorkspaceSearchButton(
                              title: 'Szukaj ról',
                              fields: workspaceRoleSearchFields,
                              value: _roleSearch,
                              enabled: !_saving,
                              onChanged: (value) =>
                                  setState(() => _roleSearch = value),
                            ),
                            if (!widget.catalog.roles.any(
                              (item) => matchesWorkspaceRoleSearch(
                                _roleSearch,
                                item,
                                widget.catalog,
                              ),
                            ))
                              const Text('Brak ról pasujących do kryteriów.'),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                for (final item in widget.catalog.roles.where(
                                  (item) => matchesWorkspaceRoleSearch(
                                    _roleSearch,
                                    item,
                                    widget.catalog,
                                  ),
                                ))
                                  _choiceTile(
                                    title: item.name,
                                    description: item.description,
                                    icon: Icons.badge_outlined,
                                    selected: _roleId == item.id,
                                    locked: isUnavailableBotRole(
                                      item,
                                      widget.catalog,
                                    ),
                                    onTap: () => setState(() {
                                      _roleId = item.id;
                                      _requiredHeads.clear();
                                      _error = null;
                                    }),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    if (widget.kind == 'HAND')
                      _panel(
                        title:
                            'Wymagane skille głowy (${_requiredHeads.length}/3)',
                        description: 'Wybierz do 3 zgodnych skilli, które zapewnią wiedzę potrzebną do działania.',
                        icon: Icons.psychology_outlined,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            WorkspaceSearchButton(
                              title: 'Szukaj skilli HEAD',
                              fields: workspaceSkillSearchFields,
                              value: _headSearch,
                              enabled: !_saving,
                              onChanged: (value) =>
                                  setState(() => _headSearch = value),
                            ),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                for (final head in compatibleHeads.where(
                                  (head) => matchesWorkspaceSkillSearch(
                                    _headSearch,
                                    head,
                                    widget.catalog,
                                  ),
                                ))
                                  _choiceTile(
                                    title: head.name,
                                    description: head.description,
                                    icon: Icons.psychology_outlined,
                                    selected: _requiredHeads.contains(head.id),
                                    locked: isUnavailableBotSkill(
                                      head,
                                      widget.catalog,
                                    ),
                                    onTap: () => setState(() {
                                      if (_requiredHeads.contains(head.id)) {
                                        _requiredHeads.remove(head.id);
                                      } else if (_requiredHeads.length < 3) {
                                        _requiredHeads.add(head.id);
                                      } else {
                                        _error = 'Możesz wybrać maksymalnie 3 skille głowy.';
                                      }
                                    }),
                                  ),
                                if (!compatibleHeads.any(
                                  (head) => matchesWorkspaceSkillSearch(
                                    _headSearch,
                                    head,
                                    widget.catalog,
                                  ),
                                ))
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 8),
                                    child: Text(
                                      'Brak zgodnych skilli pasujących do kryteriów. Wybierz rolę lub zmień filtry.',
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    _panel(
                      title: 'Opis i instrukcje',
                      description: 'Treść tych pól będzie częścią wiedzy wykorzystywanej przez bota.',
                      icon: Icons.edit_note_outlined,
                      child: Column(
                        children: [
                          _field(_description, 'Opis i zakres', 2000, lines: 2),
                          _field(_prompt, 'Główny prompt', 8000, lines: 4),
                          _field(
                            _documentation,
                            'Dokumentacja',
                            50000,
                            lines: 6,
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              onPressed: _saving ? null : _pickDocumentation,
                              icon: const Icon(Icons.upload_file),
                              label: const Text(
                                'Wczytaj dokumentację TXT / Markdown',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    _panel(
                      title: 'Załączniki wiedzy',
                      description: 'PDF, TXT, MD, CSV, JSON, HTML lub XML · do 2 MB na plik · 10 MB łącznie.',
                      icon: Icons.attach_file,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FilledButton.tonalIcon(
                              onPressed: _saving || _documents.length >= 5
                                  ? null
                                  : _pickDocuments,
                              icon: const Icon(Icons.add),
                              label: Text(
                                'Dodaj pliki (${_documents.length}/5)',
                              ),
                            ),
                          ),
                          if (_documents.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                for (final document in _documents)
                                  SizedBox(
                                    width: _tileWidth,
                                    child: Card(
                                      margin: EdgeInsets.zero,
                                      child: ListTile(
                                        leading: Icon(
                                          Icons.description_outlined,
                                          color: _accent,
                                        ),
                                        title: Text(
                                          document['name']!,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        subtitle: const Text(
                                          'Materiał referencyjny',
                                        ),
                                        trailing: IconButton(
                                          tooltip: 'Usuń załącznik',
                                          onPressed: _saving
                                              ? null
                                              : () => setState(
                                                  () => _documents.remove(
                                                    document,
                                                  ),
                                                ),
                                          icon: const Icon(
                                            Icons.delete_outline,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    _panel(
                      title: 'Grafiki referencyjne',
                      description: 'PNG, JPEG lub WebP · do 5 plików po 2 MB.',
                      icon: Icons.image_outlined,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FilledButton.tonalIcon(
                              onPressed: _saving || _images.length >= 5
                                  ? null
                                  : _pickImages,
                              icon: const Icon(
                                Icons.add_photo_alternate_outlined,
                              ),
                              label: Text(
                                'Dodaj grafiki (${_images.length}/5)',
                              ),
                            ),
                          ),
                          if (_images.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              children: [
                                for (final image in _images)
                                  SizedBox(
                                    width: 180,
                                    child: Card(
                                      clipBehavior: Clip.antiAlias,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Image.memory(
                                            base64Decode(
                                              image['data']!.split(',').last,
                                            ),
                                            height: 120,
                                            fit: BoxFit.cover,
                                            errorBuilder:
                                                (
                                                  context,
                                                  error,
                                                  stackTrace,
                                                ) => const SizedBox(
                                                  height: 120,
                                                  child: Icon(
                                                    Icons.broken_image_outlined,
                                                  ),
                                                ),
                                          ),
                                          ListTile(
                                            dense: true,
                                            title: Text(
                                              image['name']!,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            trailing: IconButton(
                                              tooltip: 'Usuń grafikę',
                                              onPressed: _saving
                                                  ? null
                                                  : () => setState(
                                                      () =>
                                                          _images.remove(image),
                                                    ),
                                              icon: const Icon(
                                                Icons.delete_outline,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (_error != null)
                      Card(
                        color: Theme.of(context).colorScheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(_error!),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(16),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final actions = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () => Navigator.pop(context),
                        child: const Text('Anuluj'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.check),
                        label: Text(
                          _saving ? 'Zapisywanie…' : 'Zapisz element',
                        ),
                      ),
                    ],
                  );
                  if (constraints.maxWidth < 680) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Limit konta: 10 ról, 10 skilli głowy i 10 skilli ręki.',
                        ),
                        const SizedBox(height: 8),
                        Align(alignment: Alignment.centerRight, child: actions),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      const Icon(Icons.info_outline, size: 18),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Limit konta: 10 ról, 10 skilli głowy i 10 skilli ręki.',
                        ),
                      ),
                      actions,
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
