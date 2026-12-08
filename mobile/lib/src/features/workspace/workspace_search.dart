import 'package:flutter/material.dart';

String normalizeWorkspaceSearch(String value) {
  const accents = 'ąćęłńóśźż';
  const plain = 'acelnoszz';
  var result = value.toLowerCase().trim();
  for (var i = 0; i < accents.length; i++) {
    result = result.replaceAll(accents[i], plain[i]);
  }
  return result;
}

class WorkspaceSearchQuery {
  const WorkspaceSearchQuery([this.values = const {}]);

  final Map<String, String> values;

  String operator [](String key) => values[key]?.trim() ?? '';
  bool get isEmpty => values.values.every((value) => value.trim().isEmpty);

  bool matches(
    Map<String, Iterable<String>> fields, {
    Map<String, num?> numbers = const {},
  }) => values.entries.every((entry) {
    if (entry.value.trim().isEmpty) return true;
    if (entry.key.endsWith('Min') || entry.key.endsWith('Max')) {
      final key = entry.key.substring(0, entry.key.length - 3);
      final actual = numbers[key];
      final threshold = num.tryParse(entry.value.replaceAll(',', '.'));
      if (actual == null || threshold == null || !threshold.isFinite) {
        return false;
      }
      return entry.key.endsWith('Min')
          ? actual >= threshold
          : actual <= threshold;
    }
    final terms = normalizeWorkspaceSearch(entry.value)
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty);
    final text = normalizeWorkspaceSearch(
      (fields[entry.key] ?? const <String>[]).join(' '),
    );
    return terms.every(text.contains);
  });
}

class WorkspaceSearchField {
  const WorkspaceSearchField(
    this.id,
    this.label,
    this.icon, {
    this.hint,
    this.options = const {},
    this.suggestions = const [],
    this.maxLength = 200,
    this.numeric = false,
    this.maximum,
    this.integer = false,
  });

  final String id;
  final String label;
  final IconData icon;
  final String? hint;
  final Map<String, String> options;
  final List<String> suggestions;
  final int maxLength;
  final bool numeric;
  final num? maximum;
  final bool integer;
}

class WorkspaceSearchButton extends StatelessWidget {
  const WorkspaceSearchButton({
    required this.title,
    required this.fields,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.scope,
    super.key,
  });

  final String title;
  final List<WorkspaceSearchField> fields;
  final WorkspaceSearchQuery value;
  final ValueChanged<WorkspaceSearchQuery> onChanged;
  final bool enabled;
  final String? scope;

  Future<void> _open(BuildContext context) async {
    final result = await showDialog<WorkspaceSearchQuery>(
      context: context,
      builder: (context) => _SearchDialog(
        title: title,
        fields: fields,
        value: value,
        scope: scope,
      ),
    );
    if (result != null && context.mounted) onChanged(result);
  }

  @override
  Widget build(BuildContext context) {
    final active = fields.where((field) => value[field.id].isNotEmpty).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            enabled: enabled,
            leading: const Icon(Icons.manage_search_rounded),
            title: Text(title),
            subtitle: Text(
              active.isEmpty
                  ? 'Otwórz okno i wybierz szczegółowe kryteria'
                  : 'Aktywne kryteria: ${active.length}',
            ),
            trailing: const Icon(Icons.tune_rounded),
            onTap: enabled ? () => _open(context) : null,
          ),
        ),
        if (active.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final field in active)
                  InputChip(
                    label: Text(
                      '${field.label}: ${field.options[value[field.id]] ?? value[field.id]}',
                    ),
                    onDeleted: enabled
                        ? () => onChanged(
                            WorkspaceSearchQuery(
                              {...value.values}..remove(field.id),
                            ),
                          )
                        : null,
                  ),
                TextButton.icon(
                  onPressed: enabled
                      ? () => onChanged(const WorkspaceSearchQuery())
                      : null,
                  icon: const Icon(Icons.filter_alt_off_outlined),
                  label: const Text('Wyczyść filtry'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _SearchDialog extends StatefulWidget {
  const _SearchDialog({
    required this.title,
    required this.fields,
    required this.value,
    this.scope,
  });

  final String title;
  final List<WorkspaceSearchField> fields;
  final WorkspaceSearchQuery value;
  final String? scope;

  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  final _form = GlobalKey<FormState>();
  late final _controllers = {
    for (final field in widget.fields)
      field.id: TextEditingController(text: widget.value[field.id]),
  };

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _apply() {
    if (!(_form.currentState?.validate() ?? false)) return;
    Navigator.pop(
      context,
      WorkspaceSearchQuery({
        for (final entry in _controllers.entries)
          if (entry.value.text.trim().isNotEmpty)
            entry.key: entry.value.text.trim(),
      }),
    );
  }

  String? _validateNumber(WorkspaceSearchField field, String? raw) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) return null;
    final value = num.tryParse(text.replaceAll(',', '.'));
    if (value == null ||
        !value.isFinite ||
        value < 0 ||
        (field.maximum != null && value > field.maximum!) ||
        (field.integer && value != value.roundToDouble())) {
      return field.maximum != null
          ? 'Podaj ${field.integer ? "liczbę całkowitą" : "liczbę"} od 0 do ${field.maximum}.'
          : 'Podaj nieujemną liczbę całkowitą.';
    }
    if (field.id.endsWith('Max')) {
      final minimum =
          _controllers['${field.id.substring(0, field.id.length - 3)}Min'];
      final lower = num.tryParse(
        minimum?.text.trim().replaceAll(',', '.') ?? '',
      );
      if (lower != null && value < lower) {
        return 'Wartość „do” nie może być mniejsza niż „od”.';
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(16),
    constraints: const BoxConstraints(maxWidth: 900, maxHeight: 800),
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.manage_search_rounded),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  widget.title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: 'Zamknij wyszukiwanie',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            widget.scope ?? 'Uzupełnij wybrane szczegóły. Wyniki muszą spełniać wszystkie podane kryteria.',
          ),
          const SizedBox(height: 16),
          Flexible(
            child: SingleChildScrollView(
              child: Form(
                key: _form,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth >= 600 ? 2 : 1;
                    final width =
                        (constraints.maxWidth - (columns - 1) * 12) / columns;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final field in widget.fields)
                          SizedBox(
                            width: width,
                            child: Card.outlined(
                              margin: EdgeInsets.zero,
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(field.icon, size: 20),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            field.label,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleSmall,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    if (field.numeric)
                                      TextFormField(
                                        controller: _controllers[field.id],
                                        decoration: InputDecoration(
                                          labelText: field.label,
                                          hintText: field.hint,
                                          border: const OutlineInputBorder(),
                                        ),
                                        keyboardType:
                                            TextInputType.numberWithOptions(
                                              decimal: !field.integer,
                                            ),
                                        validator: (value) =>
                                            _validateNumber(field, value),
                                        textInputAction: TextInputAction.search,
                                        onFieldSubmitted: (_) => _apply(),
                                      )
                                    else if (field.options.isEmpty)
                                      TextField(
                                        controller: _controllers[field.id],
                                        decoration: InputDecoration(
                                          labelText: field.label,
                                          hintText: field.hint,
                                          border: const OutlineInputBorder(),
                                        ),
                                        textInputAction: TextInputAction.search,
                                        maxLength: field.maxLength,
                                        onChanged: (_) => setState(() {}),
                                        onSubmitted: (_) => _apply(),
                                      )
                                    else
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          for (final option
                                              in field.options.entries)
                                            ChoiceChip(
                                              label: Text(option.value),
                                              selected:
                                                  _controllers[field.id]!
                                                      .text ==
                                                  option.key,
                                              onSelected: (selected) =>
                                                  setState(() {
                                                    _controllers[field.id]!
                                                        .text = selected
                                                        ? option.key
                                                        : '';
                                                  }),
                                            ),
                                        ],
                                      ),
                                    if (field.suggestions.isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: [
                                          for (final suggestion
                                              in field.suggestions
                                                  .where(
                                                    (text) =>
                                                        normalizeWorkspaceSearch(
                                                          text,
                                                        ).contains(
                                                          normalizeWorkspaceSearch(
                                                            _controllers[field
                                                                    .id]!
                                                                .text,
                                                          ),
                                                        ),
                                                  )
                                                  .take(8))
                                            ActionChip(
                                              label: Text(suggestion),
                                              onPressed: () => setState(() {
                                                _controllers[field.id]!.text =
                                                    suggestion;
                                              }),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton(
                onPressed: () => setState(() {
                  for (final controller in _controllers.values) {
                    controller.clear();
                  }
                }),
                child: const Text('Wyczyść kryteria'),
              ),
              OutlinedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Anuluj'),
              ),
              FilledButton.icon(
                onPressed: _apply,
                icon: const Icon(Icons.search),
                label: const Text('Pokaż wyniki'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
