import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/api.dart';
import 'bot_knowledge_test_dialog.dart';
import 'bot_catalog.dart';
import 'bot_document_picker.dart';
import 'custom_bot_element_editor.dart';
import 'workspace_data.dart';
import 'workspace_search.dart';
import 'workspace_catalog_search.dart';

class BotTemplateEditor extends StatefulWidget {
  const BotTemplateEditor({
    required this.api,
    required this.catalog,
    this.definition,
    this.initialRoleId,
    this.official = false,
    super.key,
  });

  final ApiClient api;
  final BotCatalog catalog;
  final WorkspaceRole? definition;
  final String? initialRoleId;
  final bool official;

  @override
  State<BotTemplateEditor> createState() => _BotTemplateEditorState();
}

class _BotTemplateEditorState extends State<BotTemplateEditor>
    with SingleTickerProviderStateMixin {
  static const _steps = [
    'Dane podstawowe',
    'Rola',
    'Skill głowy',
    'Skill ręki',
    'Walidacja',
    'Podsumowanie',
    'Zapis',
  ];

  late final _name = TextEditingController(text: widget.definition?.name ?? '');
  late final _description = TextEditingController(
    text: widget.definition?.description ?? '',
  );
  late final _prompt = TextEditingController(
    text: widget.definition?.systemPrompt ?? '',
  );
  late final _language = TextEditingController(text: _stored('language', 'pl'));
  late final _style = TextEditingController(
    text: _stored('communicationStyle', 'Rzeczowy i klarowny'),
  );
  late BotCatalog _catalog = widget.catalog;
  String? _requestKey;
  late String? _roleId = _findRoleId();
  late final List<String> _headSkillIds = _findSkillIds('HEAD');
  late final List<String> _handSkillIds = _findSkillIds('HAND');
  late String _autonomy = _stored('autonomy', 'SUPERVISED');
  late final Set<String> _permissions = _storedList('permissions').toSet();
  final _documents = <Map<String, dynamic>>[];
  final _documentUploads = <Map<String, String>>[];
  final _form = GlobalKey<FormState>();
  late final _robotMotion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..repeat(reverse: true);
  int _step = 0;
  bool _saving = false;
  String? _error;
  WorkspaceSearchQuery _roleSearch = const WorkspaceSearchQuery();
  WorkspaceSearchQuery _headSearch = const WorkspaceSearchQuery();
  WorkspaceSearchQuery _handSearch = const WorkspaceSearchQuery();

  @override
  void initState() {
    super.initState();
    _name.addListener(_refreshRobotName);
    final storedDocuments = widget.definition?.template?['documents'];
    if (storedDocuments is List) {
      for (final document in storedDocuments) {
        if (document is Map &&
            document['name'] is String &&
            document['text'] is String &&
            document['sizeBytes'] is int) {
          _documents.add({
            'name': document['name'] as String,
            'text': document['text'] as String,
            'sizeBytes': document['sizeBytes'] as int,
          });
        }
      }
    }
  }

  void _refreshRobotName() {
    if (mounted) setState(() {});
  }

  Future<Map<String, dynamic>> _saveWithKnowledgeProgress(
    Future<Map<String, dynamic>> Function() save,
  ) async {
    final current = await widget.api.request('/bot-knowledge-test/progress');
    if (!mounted) return save();
    final rawRun = current['run'];
    final runId = rawRun is Map ? rawRun['id'] : null;
    final previousRunId = runId is String ? runId : null;
    final saveCompleted = Completer<bool>();
    final progressDialog = showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => BotKnowledgeTestDialog(
        api: widget.api,
        previousRunId: previousRunId,
        saveCompleted: saveCompleted.future,
      ),
    );
    try {
      final response = await save();
      saveCompleted.complete(true);
      await progressDialog;
      return response;
    } on Exception {
      if (!saveCompleted.isCompleted) saveCompleted.complete(false);
      await progressDialog;
      rethrow;
    }
  }

  String _stored(String key, String fallback) {
    final value = widget.definition?.template?[key];
    return value is String && value.isNotEmpty ? value : fallback;
  }

  int _storedVersion() {
    final value = widget.definition?.template?['version'];
    return value is int && value >= 0 ? value : 0;
  }

  List<String> _storedList(String key) {
    final value = widget.definition?.template?[key];
    if (value is List) return value.whereType<String>().toList();
    return const [];
  }

  String? _findRoleId() {
    final saved = _stored('roleId', '');
    if (_catalog.roles.any((item) => item.id == saved)) return saved;
    final role = widget.definition?.role ?? widget.initialRoleId ?? '';
    return _catalog.roles
        .where((item) => item.id == role || item.name == role)
        .firstOrNull
        ?.id;
  }

  List<String> _findSkillIds(String kind) {
    final pluralKey = kind == 'HEAD' ? 'headSkillIds' : 'handSkillIds';
    final singularKey = kind == 'HEAD' ? 'headSkillId' : 'handSkillId';
    final saved = _storedList(pluralKey);
    final ids = saved.isNotEmpty ? saved : [_stored(singularKey, '')];
    final existing = widget.definition?.skills ?? const <String>[];
    final valid = ids
        .where(
          (id) =>
              _catalog.skills.any((item) => item.id == id && item.kind == kind),
        )
        .take(3)
        .toList();
    if (valid.isNotEmpty) return valid;
    return _catalog.skills
        .where((item) => item.kind == kind && existing.contains(item.name))
        .take(3)
        .map((item) => item.id)
        .toList();
  }

  BotRoleManifest? get _role =>
      _catalog.roles.where((item) => item.id == _roleId).firstOrNull;
  List<BotSkillManifest> get _heads => _headSkillIds
      .map((id) => _catalog.skills.where((item) => item.id == id).firstOrNull)
      .whereType<BotSkillManifest>()
      .toList();
  List<BotSkillManifest> get _hands => _handSkillIds
      .map((id) => _catalog.skills.where((item) => item.id == id).firstOrNull)
      .whereType<BotSkillManifest>()
      .toList();

  int get _selectedDocumentCount {
    final selectedIds = [_roleId, ..._headSkillIds, ..._handSkillIds];
    return selectedIds.fold(0, (total, id) {
      final element = _catalog.customElements
          .where((item) => item['id'] == id)
          .firstOrNull;
      final count = element?['documentCount'];
      return total + (count is int ? count : 0);
    });
  }

  Future<void> _pickDocuments() async {
    try {
      final additions = await pickBotDocumentUploads(
        existingCount: _documents.length + _documentUploads.length,
        existingBytes:
            _documents.fold<int>(
              0,
              (total, document) => total + (document['sizeBytes'] as int),
            ) +
            _documentUploads.fold<int>(
              0,
              (total, document) =>
                  total + base64Decode(document['data']!).length,
            ),
      );
      if (additions.isEmpty || !mounted) return;
      setState(() {
        _documentUploads.addAll(additions);
        _error = null;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  List<String> get _validationErrors {
    final errors = <String>[];
    final role = _role;
    if (role == null) errors.add('Wybierz prawidłową rolę z katalogu.');
    if (role != null && isUnavailableBotRole(role, _catalog)) {
      errors.add('Rola ${role.name} jest obecnie niedostępna.');
    }
    if (_heads.isEmpty || _heads.length > 3) {
      errors.add('Wybierz od jednego do trzech skilli umysłowych.');
    }
    if (_hands.isEmpty || _hands.length > 3) {
      errors.add('Wybierz od jednego do trzech skilli praktycznych.');
    }
    if (role == null || _heads.isEmpty || _hands.isEmpty) return errors;
    for (final head in _heads) {
      if (isUnavailableBotSkill(head, _catalog)) {
        errors.add('Skill ${head.name} jest obecnie niedostępny.');
      }
      if (head.kind != 'HEAD' || !role.compatibleHeadSkills.contains(head.id)) {
        errors.add('${head.name} nie jest kompatybilny z rolą ${role.name}.');
      }
    }
    for (final hand in _hands) {
      if (isUnavailableBotSkill(hand, _catalog)) {
        errors.add('Skill ${hand.name} jest obecnie niedostępny.');
      }
      if (hand.kind != 'HAND' || !role.compatibleHandSkills.contains(hand.id)) {
        errors.add('${hand.name} nie jest kompatybilny z rolą ${role.name}.');
      }
      if (hand.compatibleRoleIds.isNotEmpty &&
          !hand.compatibleRoleIds.contains(role.id)) {
        errors.add('${hand.name} nie jest przeznaczony dla roli ${role.name}.');
      }
      if (!hand.requiredTechnologyIds.any(
        (id) => _heads.any((head) => head.technologyIds.contains(id)),
      )) {
        final required = hand.requiredTechnologyIds
            .map(
              (id) =>
                  _catalog.skills
                      .where((skill) => skill.id == id)
                      .firstOrNull
                      ?.name ??
                  id,
            )
            .join(' lub ');
        errors.add(
          '${hand.name} wymaga wiedzy $required lub innego kompatybilnego środowiska.',
        );
      }
    }
    if (!_catalog.hasPreparedKnowledge) {
      errors.add('Przygotowana dokumentacja wiedzy nie jest kompletna.');
    }
    return errors;
  }

  Future<void> _createElement(String kind) async {
    final id = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => CustomBotElementEditor(
        api: widget.api,
        catalog: _catalog,
        kind: kind,
        roleId: _roleId,
      ),
    );
    if (id == null || !mounted) return;
    try {
      final catalog = BotCatalog.parse(
        await widget.api.request('/bot-catalog'),
      );
      if (!mounted) return;
      setState(() {
        _catalog = catalog;
        if (kind == 'ROLE') {
          _roleId = id;
          _headSkillIds.clear();
          _handSkillIds.clear();
        } else {
          final selected = kind == 'HEAD' ? _headSkillIds : _handSkillIds;
          if (selected.length < 3) selected.add(id);
        }
        _error = null;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  @override
  void dispose() {
    _robotMotion.dispose();
    _name.removeListener(_refreshRobotName);
    for (final controller in [
      _name,
      _description,
      _prompt,
      _language,
      _style,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_catalog.canCreate && !widget.official) {
      setState(
        () => _error = 'Własne boty wymagają subskrypcji Pro lub Business.',
      );
      return;
    }
    if (_name.text.trim().isEmpty ||
        _language.text.trim().isEmpty ||
        _style.text.trim().isEmpty) {
      setState(() {
        _step = 0;
        _error = 'Uzupełnij nazwę, język i styl komunikacji.';
      });
      return;
    }
    final errors = _validationErrors;
    if (errors.isNotEmpty) {
      setState(() {
        _error = errors.join('\n');
        _step = 4;
      });
      return;
    }
    final role = _role!;
    final heads = _heads;
    final hands = _hands;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final definition = widget.definition;
      if (definition == null && !widget.official) {
        _requestKey ??= newBotRequestKey();
      }
      final response = await _saveWithKnowledgeProgress(
        () => widget.api.request(
          widget.official
              ? definition == null
                    ? '/admin/official-bots'
                    : '/admin/official-bots/${Uri.encodeComponent(definition.id)}'
              : definition == null
              ? '/bot-definitions'
              : '/bot-definitions/${Uri.encodeComponent(definition.id)}',
          method: definition == null ? 'POST' : 'PATCH',
          data: {
            if (definition == null && !widget.official)
              'requestKey': _requestKey,
            'name': _name.text.trim(),
            'role': role.name,
            'description': _description.text.trim(),
            'systemPrompt': _prompt.text.trim().isEmpty
                ? '${role.description}\n\nWiedza:\n'
                      '${heads.map((skill) => '- ${skill.name}: ${skill.description}').join('\n')}\n\n'
                      'Umiejętności praktyczne:\n'
                      '${hands.map((skill) => '- ${skill.name}: ${skill.description}').join('\n')}\n\n'
                      'Styl komunikacji: ${_style.text.trim()}.\n'
                      'Autonomia: $_autonomy. Wykonuj wyłącznie operacje dozwolone '
                      'przez użytkownika i wymagaj zgody na działania poza zakresem.'
                : _prompt.text.trim(),
            'skills': [...heads, ...hands].map((skill) => skill.name).toList(),
            'template': {
              'version': _storedVersion(),
              'knowledgeVersion': _catalog.knowledgeBaseVersion,
              'roleId': role.id,
              'headSkillIds': heads.map((skill) => skill.id).toList(),
              'handSkillIds': hands.map((skill) => skill.id).toList(),
              'language': _language.text.trim(),
              'communicationStyle': _style.text.trim(),
              'autonomy': _autonomy,
              'permissions': _permissions.toList()..sort(),
              'requiredTools':
                  hands.expand((skill) => skill.tools).toSet().toList()..sort(),
              'knowledgePackages': [
                'role:${role.id}',
                ...heads.map((skill) => 'skill:${skill.id}'),
                ...hands.map((skill) => 'skill:${skill.id}'),
              ],
              'documents': _documents,
              'documentUploads': _documentUploads,
              'avatar': 'smart_toy',
            },
          },
        ),
      );
      final String id;
      if (definition == null) {
        id = requireCreatedId(response, 'definition');
      } else {
        if (response['ok'] != true) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Serwer nie potwierdził zapisu szablonu.',
          );
        }
        id = definition.id;
      }
      if (mounted) Navigator.pop(context, id);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _nextStep() {
    if (_step == 0 && !(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _step++;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 860;
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: SizedBox(
        width: (size.width - 24).clamp(280.0, 1180.0).toDouble(),
        height: (size.height - 24).clamp(300.0, 850.0).toDouble(),
        child: Column(
          children: [
            _header(context),
            Expanded(
              child: wide
                  ? Row(
                      children: [
                        SizedBox(width: 320, child: _robotPanel()),
                        const VerticalDivider(width: 1),
                        Expanded(child: _configurationPanel()),
                      ],
                    )
                  : Column(
                      children: [
                        SizedBox(height: 180, child: _robotPanel()),
                        const Divider(height: 1),
                        Expanded(child: _configurationPanel()),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
    child: Row(
      children: [
        const Icon(Icons.smart_toy_outlined),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            widget.definition == null
                ? 'Kreator szablonu specjalisty'
                : 'Edytuj szablon specjalisty',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        IconButton(
          tooltip: 'Zamknij',
          onPressed: _saving ? null : () => Navigator.pop(context),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );

  Widget _robotPanel() => Container(
    margin: const EdgeInsets.all(16),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xff101d39), Color(0xff15122c)],
      ),
      border: Border.all(color: const Color(0xff34486c)),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 250;
        return Row(
          children: [
            SizedBox(
              width: compact ? 100 : 150,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _name.text.trim().isEmpty ? 'Twój bot' : _name.text.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  AnimatedBuilder(
                    animation: _robotMotion,
                    builder: (context, child) => Transform.translate(
                      offset: Offset(0, -3 * _robotMotion.value),
                      child: child,
                    ),
                    child: Container(
                      width: compact ? 78 : 110,
                      height: compact ? 86 : 122,
                      decoration: BoxDecoration(
                        color: const Color(0xff24385c),
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(
                          color: const Color(0xff50c8ff),
                          width: 2,
                        ),
                        boxShadow: const [
                          BoxShadow(color: Color(0x4443baff), blurRadius: 22),
                        ],
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _eye(),
                              const SizedBox(width: 15),
                              _eye(),
                            ],
                          ),
                          Container(
                            width: 46,
                            height: 24,
                            decoration: BoxDecoration(
                              color: const Color(0xff312c55),
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(
                                color: const Color(0xffa78bfa),
                              ),
                            ),
                            child: const Icon(
                              Icons.hub_outlined,
                              size: 15,
                              color: Color(0xffc4b5fd),
                            ),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (var index = 0; index < 3; index++)
                                _slotIndicator(
                                  _headSkillIds.length > index,
                                  const Color(0xff60a5fa),
                                ),
                              const SizedBox(width: 6),
                              for (var index = 0; index < 3; index++)
                                _slotIndicator(
                                  _handSkillIds.length > index,
                                  const Color(0xff2dd4bf),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (!compact) ...[
                    const SizedBox(height: 10),
                    Text(
                      _role?.name ?? 'Wybierz rolę',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xffc4b5fd)),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _robotSlot(
                    'GŁOWA · WIEDZA (${_headSkillIds.length}/3)',
                    _heads.map((skill) => skill.name).join(', '),
                    const Color(0xff60a5fa),
                  ),
                  const SizedBox(height: 8),
                  _robotSlot(
                    'KLATKA · ROLA',
                    _role?.name,
                    const Color(0xffa78bfa),
                  ),
                  const SizedBox(height: 8),
                  _robotSlot(
                    'RĘKA · PRAKTYKA (${_handSkillIds.length}/3)',
                    _hands.map((skill) => skill.name).join(', '),
                    const Color(0xff2dd4bf),
                  ),
                  if (!compact) ...[
                    const SizedBox(height: 14),
                    const Text(
                      'Szablon specjalisty · bez przypisanego projektu',
                      style: TextStyle(color: Color(0xffb7c3d8), fontSize: 11),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _eye() => Container(
    width: 15,
    height: 15,
    decoration: const BoxDecoration(
      color: Color(0xff67e8f9),
      shape: BoxShape.circle,
      boxShadow: [BoxShadow(color: Color(0xff22d3ee), blurRadius: 10)],
    ),
  );

  Widget _slotIndicator(bool selected, Color color) => Container(
    width: 12,
    height: 12,
    decoration: BoxDecoration(
      color: selected ? color : Colors.transparent,
      shape: BoxShape.circle,
      border: Border.all(color: color),
    ),
  );

  Widget _robotSlot(String title, String? value, Color color) => Container(
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      border: Border.all(color: color.withValues(alpha: 0.45)),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: TextStyle(color: color, fontSize: 10)),
        Text(
          value ?? 'Pusty slot',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
      ],
    ),
  );

  Widget _configurationPanel() => Padding(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var index = 0; index < _steps.length; index++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text('${index + 1}. ${_steps[index]}'),
                    selected: _step == index,
                    onSelected: _saving
                        ? null
                        : (_) => setState(() => _step = index),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Form(
            key: _form,
            child: SingleChildScrollView(child: _stepBody()),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            TextButton(
              onPressed: _saving || _step == 0
                  ? null
                  : () => setState(() => _step--),
              child: const Text('Wstecz'),
            ),
            const Spacer(),
            if (_step < _steps.length - 1)
              FilledButton.icon(
                onPressed: _saving ? null : _nextStep,
                icon: const Icon(Icons.arrow_forward),
                label: const Text('Dalej'),
              )
            else
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                label: const Text('Zapisz szablon'),
              ),
          ],
        ),
      ],
    ),
  );

  Widget _stepBody() => switch (_step) {
    0 => _basicDetails(),
    1 => _rolePicker(),
    2 => _skillPicker(kind: 'HEAD'),
    3 => _skillPicker(kind: 'HAND'),
    4 => _validationPanel(),
    5 => _summary(),
    _ => _saveConfirmation(),
  };

  Widget _basicDetails() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Dane podstawowe', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 14),
      _textField(_name, 'Nazwa szablonu', max: 100, required: true),
      _textField(_description, 'Krótki opis', max: 5000, lines: 3),
      _textField(_language, 'Język', max: 16, required: true),
      _textField(_style, 'Styl komunikacji', max: 100, required: true),
      _textField(_prompt, 'Dodatkowe instrukcje', max: 20000, lines: 5),
      const SizedBox(height: 8),
      Text(
        'Wiedza dla całego bota',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const Text(
        'Załączniki będą dodane do jego dokumentacji obok wiedzy wybranej roli i skilli.',
      ),
      OutlinedButton.icon(
        onPressed: _saving || _documents.length + _documentUploads.length >= 5
            ? null
            : _pickDocuments,
        icon: const Icon(Icons.attach_file),
        label: Text(
          'Dodaj pliki bota (${_documents.length + _documentUploads.length}/5)',
        ),
      ),
      const Text(
        'PDF, TXT, MD, CSV, JSON, HTML lub XML · do 2 MB na plik · 10 MB łącznie',
      ),
      for (final document in _documents)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.description_outlined),
          title: Text(
            document['name'] as String,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: IconButton(
            tooltip: 'Usuń załącznik',
            onPressed: _saving
                ? null
                : () => setState(() => _documents.remove(document)),
            icon: const Icon(Icons.delete_outline),
          ),
        ),
      for (final document in _documentUploads)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.description_outlined),
          title: Text(document['name']!, overflow: TextOverflow.ellipsis),
          trailing: IconButton(
            tooltip: 'Usuń załącznik',
            onPressed: _saving
                ? null
                : () => setState(() => _documentUploads.remove(document)),
            icon: const Icon(Icons.delete_outline),
          ),
        ),
      const Text(
        'To zapisuje szablon. Nie tworzy instancji, nie uruchamia zadań i nie wymaga projektu.',
      ),
    ],
  );

  Widget _rolePicker() {
    final roles = _catalog.roles
        .where(
          (role) => matchesWorkspaceRoleSearch(_roleSearch, role, _catalog),
        )
        .toList();
    final categories = roles.map((item) => item.category).toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Wybierz rolę', style: Theme.of(context).textTheme.titleLarge),
        if (_catalog.canCreate)
          OutlinedButton.icon(
            onPressed: _saving ? null : () => _createElement('ROLE'),
            icon: const Icon(Icons.add),
            label: const Text('Utwórz własną rolę'),
          ),
        const SizedBox(height: 8),
        WorkspaceSearchButton(
          title: 'Szukaj ról',
          fields: workspaceRoleSearchFields,
          value: _roleSearch,
          enabled: !_saving,
          onChanged: (value) => setState(() => _roleSearch = value),
        ),
        if (roles.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('Brak ról pasujących do kryteriów.'),
          ),
        for (final category in categories) ...[
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: Text(
              category,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final role in roles.where(
                (item) => item.category == category,
              ))
                _selectableTile(
                  title: role.name,
                  subtitle: role.description,
                  selected: _roleId == role.id,
                  locked: isUnavailableBotRole(role, _catalog),
                  color: const Color(0xffa78bfa),
                  onTap: isUnavailableBotRole(role, _catalog)
                      ? null
                      : () => setState(() {
                          _roleId = role.id;
                          _headSkillIds.removeWhere(
                            (id) => !role.compatibleHeadSkills.contains(id),
                          );
                          _handSkillIds.removeWhere(
                            (id) => !role.compatibleHandSkills.contains(id),
                          );
                          _error = null;
                        }),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _skillPicker({required String kind}) {
    final role = _role;
    final isHead = kind == 'HEAD';
    final skills = _catalog.skills.where((skill) {
      if (skill.kind != kind) return false;
      if (!matchesWorkspaceSkillSearch(
        isHead ? _headSearch : _handSearch,
        skill,
        _catalog,
      )) {
        return false;
      }
      if (role == null) return true;
      if (isHead) return role.compatibleHeadSkills.contains(skill.id);
      return role.compatibleHandSkills.contains(skill.id) &&
          (_heads.isEmpty ||
              skill.requiredTechnologyIds.any(
                (id) => _heads.any((head) => head.technologyIds.contains(id)),
              ));
    });
    final selectedSkills = isHead ? _heads : _hands;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          isHead
              ? 'Skill głowy · wiedza (${selectedSkills.length}/3)'
              : 'Skill ręki · praktyka (${selectedSkills.length}/3)',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        if (_catalog.canCreate)
          OutlinedButton.icon(
            onPressed: _saving ? null : () => _createElement(kind),
            icon: const Icon(Icons.add),
            label: Text(
              isHead ? 'Utwórz własny skill głowy' : 'Utwórz własny skill ręki',
            ),
          ),
        Text(
          'Wybierz maksymalnie 3 skille. Kliknij ponownie wybrany skill, aby go usunąć.',
        ),
        const SizedBox(height: 12),
        WorkspaceSearchButton(
          title: isHead ? 'Szukaj skilli HEAD' : 'Szukaj skilli HAND',
          fields: workspaceSkillSearchFields,
          value: isHead ? _headSearch : _handSearch,
          enabled: !_saving,
          scope: 'Wyszukiwanie zawęża skille zgodne z wybraną rolą i konfiguracją. Nie zmienia wybranych skilli.',
          onChanged: (value) => setState(() {
            if (isHead) {
              _headSearch = value;
            } else {
              _handSearch = value;
            }
          }),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final skill in selectedSkills)
              InputChip(
                label: Text(skill.name),
                onDeleted: _saving ? null : () => _selectSkill(kind, skill),
              ),
          ],
        ),
        DragTarget<BotSkillManifest>(
          onWillAcceptWithDetails: (details) =>
              details.data.kind == kind &&
              !isUnavailableBotSkill(details.data, _catalog),
          onAcceptWithDetails: (details) => _selectSkill(kind, details.data),
          builder: (context, candidates, rejected) => Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: candidates.isEmpty
                  ? const Color(0xff15213a)
                  : const Color(0xff223a58),
              border: Border.all(
                color: isHead
                    ? const Color(0xff60a5fa)
                    : const Color(0xff2dd4bf),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  isHead ? Icons.psychology_outlined : Icons.back_hand_outlined,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    selectedSkills.isEmpty
                        ? (isHead
                              ? 'Wybierz skill umysłowy'
                              : 'Wybierz skill praktyczny')
                        : selectedSkills.map((skill) => skill.name).join(', '),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final skill in skills)
              if (isUnavailableBotSkill(skill, _catalog))
                _skillChoice(skill, kind)
              else
                Draggable<BotSkillManifest>(
                  data: skill,
                  feedback: Material(
                    color: Colors.transparent,
                    child: Chip(label: Text(skill.name)),
                  ),
                  childWhenDragging: Opacity(
                    opacity: 0.4,
                    child: _skillChoice(skill, kind),
                  ),
                  child: _skillChoice(skill, kind),
                ),
          ],
        ),
        if (skills.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Brak zgodnych skilli pasujących do kryteriów. Zmień filtry lub konfigurację roli.',
            ),
          ),
        for (final skill in selectedSkills) _skillManifestPreview(skill),
      ],
    );
  }

  Widget _skillChoice(BotSkillManifest skill, String kind) {
    final selectedIds = kind == 'HEAD' ? _headSkillIds : _handSkillIds;
    final locked = isUnavailableBotSkill(skill, _catalog);
    return SizedBox(
      width: 230,
      child: Card(
        color: locked
            ? Theme.of(context).colorScheme.surfaceContainerHighest
            : null,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: locked ? null : () => _selectSkill(kind, skill),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      kind == 'HEAD'
                          ? Icons.psychology
                          : Icons.handyman_outlined,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        skill.name,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: locked
                              ? Theme.of(context).colorScheme.onSurfaceVariant
                              : null,
                        ),
                      ),
                    ),
                    if (locked) const Icon(Icons.lock_outline, size: 18),
                    if (selectedIds.contains(skill.id))
                      const Icon(
                        Icons.check_circle,
                        color: Color(0xff2dd4bf),
                        size: 18,
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  skill.description,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 8),
                Text(
                  locked ? 'Obecnie niedostępny · 3D, Unreal i Unity' : 'Wynik tego skilla będzie liczony po wykonaniu i ocenie zadań bota.',
                  style: TextStyle(
                    color: locked
                        ? Theme.of(context).colorScheme.onSurfaceVariant
                        : const Color(0xfffbbf24),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _selectSkill(String kind, BotSkillManifest skill) {
    if (isUnavailableBotSkill(skill, _catalog)) return;
    setState(() {
      final selected = kind == 'HEAD' ? _headSkillIds : _handSkillIds;
      if (selected.contains(skill.id)) {
        selected.remove(skill.id);
      } else if (selected.length >= 3) {
        _error = kind == 'HEAD'
            ? 'Możesz wybrać maksymalnie 3 skille głowy.'
            : 'Możesz wybrać maksymalnie 3 skille ręki.';
        return;
      } else {
        selected.add(skill.id);
      }
      _error = null;
    });
  }

  Widget _skillManifestPreview(BotSkillManifest skill) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text('Manifest: ${skill.name}'),
      childrenPadding: const EdgeInsets.only(bottom: 8),
      children: [
        _bulletSection('Obszary wiedzy', skill.knowledgeTopics),
        _bulletSection('Procedury', skill.procedures),
        _bulletSection('Testy kompetencji', skill.competencyTests),
        _bulletSection('Walidacja', skill.validation),
        _bulletSection('Wymagane narzędzia', skill.tools),
        if (skill.officialSources.isNotEmpty)
          _bulletSection(
            'Źródła przygotowanej dokumentacji',
            skill.officialSources
                .map((source) => '${source.name}: ${source.url}')
                .toList(),
          ),
      ],
    ),
  );

  Widget _validationPanel() {
    final errors = _validationErrors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Walidacja konfiguracji',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        if (errors.isEmpty)
          const ListTile(
            leading: Icon(Icons.check_circle, color: Color(0xff2dd4bf)),
            title: Text('Konfiguracja szablonu jest zgodna z katalogiem.'),
            subtitle: Text(
              'To nie potwierdza dostępności programów na komputerze ani działania adapterów.',
            ),
          )
        else
          for (final error in errors)
            ListTile(
              leading: const Icon(
                Icons.warning_amber,
                color: Color(0xfffbbf24),
              ),
              title: Text(error),
            ),
        if (_hands.isNotEmpty)
          _bulletSection('Wymagania praktyczne', [
            ..._hands.expand((skill) => skill.requiredTechnologyIds),
            ..._hands.expand((skill) => skill.tools),
            ..._hands.expand((skill) => skill.permissions),
            ..._hands.expand((skill) => skill.validation),
          ]),
        DropdownButtonFormField<String>(
          initialValue: _autonomy,
          decoration: const InputDecoration(labelText: 'Poziom autonomii'),
          items: const [
            DropdownMenuItem(
              value: 'ASSISTED',
              child: Text('Asystowany · każda akcja wymaga zgody'),
            ),
            DropdownMenuItem(
              value: 'SUPERVISED',
              child: Text('Nadzorowany · zgoda dla operacji zewnętrznych'),
            ),
            DropdownMenuItem(
              value: 'BOUNDED',
              child: Text('Ograniczony · wyłącznie jawna allowlista'),
            ),
          ],
          onChanged: _saving
              ? null
              : (value) => setState(() => _autonomy = value ?? 'SUPERVISED'),
        ),
        const SizedBox(height: 10),
        const Text('Domyślne uprawnienia'),
        for (final (id, label) in [
          ('local-file-read', 'Odczyt plików w zatwierdzonym katalogu'),
          ('local-file-write', 'Zapis plików w zatwierdzonym katalogu'),
          ('launch-approved-app', 'Uruchamianie zatwierdzonych programów'),
          ('export-artifact', 'Eksport zatwierdzonych rezultatów'),
        ])
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(label),
            value: _permissions.contains(id),
            onChanged: _saving
                ? null
                : (enabled) => setState(() {
                    if (enabled == true) {
                      _permissions.add(id);
                    } else {
                      _permissions.remove(id);
                    }
                  }),
          ),
      ],
    );
  }

  Widget _summary() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Podsumowanie', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 12),
      _summaryLine('Nazwa', _name.text),
      _summaryLine('Rola', _role?.name ?? 'Nie wybrano'),
      _summaryLine(
        'Głowa · wiedza (${_heads.length}/3)',
        _heads.isEmpty
            ? 'Nie wybrano'
            : _heads.map((skill) => skill.name).join(', '),
      ),
      _summaryLine(
        'Ręka · praktyka (${_hands.length}/3)',
        _hands.isEmpty
            ? 'Nie wybrano'
            : _hands.map((skill) => skill.name).join(', '),
      ),
      _summaryLine(
        'Pakiety wiedzy',
        _catalog.hasPreparedKnowledge
            ? '${_catalog.knowledgeBaseVersion} · rola + '
                  '${_heads.length + _hands.length} skille · dokumentacja katalogowa włączona'
            : 'Dokumentacja niekompletna',
      ),
      _summaryLine(
        'Własne załączniki wiedzy',
        _selectedDocumentCount + _documents.length + _documentUploads.length ==
                0
            ? 'Brak'
            : '${_selectedDocumentCount + _documents.length + _documentUploads.length} plików zostanie dołączonych do wiedzy bota',
      ),
      _summaryLine('Język', _language.text),
      _summaryLine('Styl', _style.text),
      _summaryLine('Autonomia', _autonomy),
      _summaryLine(
        'Uprawnienia',
        _permissions.isEmpty ? 'Brak' : _permissions.join(', '),
      ),
      const SizedBox(height: 12),
      const SizedBox(height: 12),
      const Text(
        'Przy zapisie wykonamy krytyczny, próbkowany test API konfiguracji, bez dawnego progu 1000 tokenów modelu. Wynik nie jest certyfikatem kompetencji. Utworzenie bota kosztuje 1250 tokenów konta, test jest w cenie. Limit planu: 5 własnych botów.',
      ),
    ],
  );

  Widget _saveConfirmation() {
    final errors = _validationErrors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Gotowy do zapisu', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        if (errors.isNotEmpty)
          for (final error in errors)
            ListTile(
              leading: const Icon(
                Icons.error_outline,
                color: Color(0xfff87171),
              ),
              title: Text(error),
            )
        else
          const ListTile(
            leading: Icon(Icons.verified_outlined, color: Color(0xff2dd4bf)),
            title: Text('Walidacja konfiguracji zakończona pomyślnie.'),
            subtitle: Text(
              'Zapis uruchomi test wiedzy, ale nie zadania projektu. Utworzenie: 1250 tokenów (test w cenie). Edycja: ponowny test i wycofanie publikacji.',
            ),
          ),
        if (_error != null) Text(_error!),
      ],
    );
  }

  Widget _summaryLine(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 140,
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(child: Text(value)),
      ],
    ),
  );

  Widget _selectableTile({
    required String title,
    required String subtitle,
    required bool selected,
    required Color color,
    required VoidCallback? onTap,
    bool locked = false,
  }) => SizedBox(
    width: 250,
    child: Card(
      color: selected ? color.withValues(alpha: 0.15) : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(
                locked
                    ? Icons.lock_outline
                    : selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                color: locked ? Theme.of(context).colorScheme.outline : color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      locked ? '$title · niedostępna' : title,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: locked
                            ? Theme.of(context).colorScheme.onSurfaceVariant
                            : null,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _bulletSection(String title, List<String> items) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (items.isEmpty)
          const Text('Brak zdefiniowanych pozycji.')
        else
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text('• $item'),
            ),
      ],
    ),
  );

  Widget _textField(
    TextEditingController controller,
    String label, {
    required int max,
    int lines = 1,
    bool required = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      enabled: !_saving,
      minLines: lines,
      maxLines: lines,
      maxLength: max,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      validator: required
          ? (value) => value == null || value.trim().isEmpty
                ? 'To pole jest wymagane.'
                : null
          : null,
    ),
  );
}
