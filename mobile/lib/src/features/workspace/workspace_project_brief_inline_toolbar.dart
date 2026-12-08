import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'workspace_project_brief_inline_controller.dart';
import 'workspace_project_brief_inline_model.dart';

const double _toolbarMaxWidth = 640;
const double _toolbarMargin = 8;

/// `10` for whole sizes, `8.5` otherwise.
String formatBriefSize(double size) {
  return size == size.roundToDouble()
      ? size.toInt().toString()
      : size.toStringAsFixed(1);
}

/// Formatting toolbar of the selected block. Its controls never take focus
/// (and sit in a [TextFieldTapRegion]), so the user can toggle bold and keep
/// typing in the in-place editor.
class BriefFormatToolbar extends StatelessWidget {
  const BriefFormatToolbar({
    super.key,
    required this.controller,
    this.docked = false,
  });

  final BriefInlineEditorController controller;

  /// Docked toolbars are a flat, horizontally scrollable strip; floating ones
  /// are a card that wraps onto several rows.
  final bool docked;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final block = controller.selectedBlock;
        if (block == null && !docked) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        final controls = block == null || block.isTextBlock
            ? _textControls(block, docked: docked)
            : _blockControls(context, block);
        final Widget content;
        if (docked) {
          content = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (block == null)
                const Padding(
                  key: ValueKey('brief-toolbar-hint'),
                  padding: EdgeInsets.fromLTRB(14, 8, 14, 0),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline, size: 18),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Zaznacz tekst w PDF, aby aktywować opcje formatowania.',
                        ),
                      ),
                    ],
                  ),
                ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final control in controls)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: control,
                      ),
                  ],
                ),
              ),
            ],
          );
        } else {
          content = Padding(
            padding: const EdgeInsets.all(6),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _toolbarMaxWidth),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: controls,
              ),
            ),
          );
        }
        return TextFieldTapRegion(
          child: Material(
            key: const ValueKey('brief-toolbar'),
            color: theme.colorScheme.surface,
            elevation: docked ? 0 : 6,
            shadowColor: Colors.black54,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(docked ? 0 : 10),
              side: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
            child: content,
          ),
        );
      },
    );
  }

  /// Figures and page breaks can only be removed.
  List<Widget> _blockControls(BuildContext context, PdfBlock block) {
    return [
      Text(
        block.displayLabel,
        key: const ValueKey('brief-toolbar-label'),
        style: Theme.of(context).textTheme.labelLarge,
      ),
      _deleteButton(block),
    ];
  }

  List<Widget> _textControls(PdfBlock? block, {required bool docked}) {
    final style = block == null
        ? PdfBlockStyle.standard
        : controller.effectiveStyle(block);
    final patch = block == null
        ? const PdfStylePatch()
        : controller.layout.stylePatchFor(block);
    return [
      _group([
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 6),
          child: Text('Czcionka'),
        ),
        for (final font in PdfFont.values)
          _ToolbarButton(
            key: ValueKey('brief-toolbar-font-${font.name}'),
            tooltip: _fontTooltips[font]!,
            selected: style.font == font,
            width: 44,
            onPressed: block == null
                ? null
                : () => controller.applyStyle(PdfStylePatch(font: font)),
            child: Text(
              _fontLabels[font]!,
              style: const TextStyle(fontSize: 12),
            ),
          ),
      ]),
      _group([
        _ToolbarButton(
          key: const ValueKey('brief-toolbar-size-dec'),
          tooltip: 'Zmniejsz rozmiar',
          onPressed: block != null && style.size > briefMinFontSize
              ? () => _stepSize(style.size, -1)
              : null,
          child: const Icon(Icons.remove),
        ),
        _SizeField(
          key: const ValueKey('brief-toolbar-size-input'),
          size: style.size,
          enabled: block != null,
          onSubmitted: (value) =>
              controller.applyStyle(PdfStylePatch(size: value)),
        ),
        _ToolbarButton(
          key: const ValueKey('brief-toolbar-size-inc'),
          tooltip: 'Zwiększ rozmiar',
          onPressed: block != null && style.size < briefMaxFontSize
              ? () => _stepSize(style.size, 1)
              : null,
          child: const Icon(Icons.add),
        ),
      ]),
      _group([
        _ToolbarButton(
          key: const ValueKey('brief-toolbar-bold'),
          tooltip: 'Pogrubienie (Ctrl+B)',
          selected: style.bold,
          onPressed: block == null ? null : controller.toggleBold,
          child: const Icon(Icons.format_bold),
        ),
        _ToolbarButton(
          key: const ValueKey('brief-toolbar-italic'),
          tooltip: 'Kursywa (Ctrl+I)',
          selected: style.italic,
          onPressed: block == null ? null : controller.toggleItalic,
          child: const Icon(Icons.format_italic),
        ),
        _ToolbarButton(
          key: const ValueKey('brief-toolbar-underline'),
          tooltip: 'Podkreślenie',
          selected: style.underline,
          onPressed: block == null
              ? null
              : () => controller.applyStyle(
                  PdfStylePatch(underline: !style.underline),
                ),
          child: const Icon(Icons.format_underlined),
        ),
        Builder(
          builder: (context) => _ToolbarButton(
            key: const ValueKey('brief-toolbar-link'),
            tooltip: 'Dodaj lub zmień link dla zaznaczonego tekstu',
            selected: style.link.isNotEmpty,
            width: 144,
            onPressed: block == null
                ? null
                : () => _editLink(context, style.link),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.link),
                SizedBox(width: 4),
                Text('Dodaj link', style: TextStyle(fontSize: 11)),
              ],
            ),
          ),
        ),
      ]),
      _group([
        for (final swatch in briefColorPalette)
          _ColorSwatchButton(
            key: ValueKey('brief-toolbar-color-${swatch.substring(1)}'),
            hex: swatch,
            selected: style.color.toLowerCase() == swatch,
            onPressed: block == null
                ? null
                : () => controller.applyStyle(PdfStylePatch(color: swatch)),
          ),
        _HexField(
          key: const ValueKey('brief-toolbar-color-input'),
          color: style.color,
          enabled: block != null,
          onSubmitted: block == null
              ? null
              : (value) => controller.applyStyle(PdfStylePatch(color: value)),
          onInvalid: block == null
              ? null
              : () => controller.reportError('Kolor musi mieć format #RRGGBB.'),
        ),
      ]),
      _group([
        for (final align in PdfAlign.values)
          _ToolbarButton(
            key: ValueKey('brief-toolbar-align-${align.name}'),
            tooltip: _alignTooltips[align]!,
            selected: style.align == align,
            onPressed: block == null
                ? null
                : () => controller.applyStyle(PdfStylePatch(align: align)),
            child: Icon(_alignIcons[align]),
          ),
      ]),
      _group([
        _ToolbarButton(
          key: const ValueKey('brief-toolbar-reset'),
          tooltip: 'Przywróć styl',
          width: 36,
          onPressed: block == null || patch.isEmpty
              ? null
              : controller.resetStyle,
          child: const Icon(Icons.format_clear),
        ),
        _deleteButton(block),
      ]),
      _InsertButtons(
        controller: controller,
        enabled: block != null,
        docked: docked,
      ),
    ];
  }

  Widget _deleteButton(PdfBlock? block) {
    return _ToolbarButton(
      key: const ValueKey('brief-toolbar-delete'),
      tooltip: 'Usuń blok',
      width: 36,
      onPressed: block?.removable == true ? controller.deleteSelected : null,
      child: const Icon(Icons.delete_outline),
    );
  }

  Future<void> _editLink(BuildContext context, String current) async {
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _BriefLinkDialog(current: current),
    );
    if (value != null) controller.applyStyle(PdfStylePatch(link: value));
  }

  void _stepSize(double current, double delta) {
    final next = math.min(
      briefMaxFontSize,
      math.max(briefMinFontSize, current + delta),
    );
    controller.applyStyle(PdfStylePatch(size: next));
  }

  static Widget _group(List<Widget> children) {
    return Row(mainAxisSize: MainAxisSize.min, children: children);
  }
}

class _BriefLinkDialog extends StatefulWidget {
  const _BriefLinkDialog({required this.current});

  final String current;

  @override
  State<_BriefLinkDialog> createState() => _BriefLinkDialogState();
}

class _BriefLinkDialogState extends State<_BriefLinkDialog> {
  final _form = GlobalKey<FormState>();
  late final _linkController = TextEditingController(text: widget.current);
  String? _clipboardError;

  @override
  void dispose() {
    _linkController.dispose();
    super.dispose();
  }

  Future<void> _pasteLink() async {
    try {
      final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
      final pasted = clipboard?.text?.trim();
      if (!mounted) return;
      setState(() {
        if (pasted == null || pasted.isEmpty) {
          _clipboardError = 'Schowek nie zawiera adresu URL.';
          return;
        }
        _clipboardError = null;
        _linkController.value = TextEditingValue(
          text: pasted,
          selection: TextSelection.collapsed(offset: pasted.length),
        );
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(
        () => _clipboardError =
            'Nie udało się odczytać schowka: ${error.message ?? error.code}',
      );
    } on MissingPluginException catch (error) {
      if (!mounted) return;
      setState(
        () => _clipboardError =
            'Schowek jest niedostępny: ${error.message ?? 'brak obsługi platformy'}.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Link zaznaczonego tekstu'),
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _linkController,
        onChanged: (_) {
          if (_clipboardError != null) {
            setState(() => _clipboardError = null);
          }
        },
        autofocus: true,
        decoration: InputDecoration(
          labelText: 'Adres https:// lub http://',
          errorText: _clipboardError,
          suffixIcon: IconButton(
            tooltip: 'Wklej link ze schowka',
            onPressed: _pasteLink,
            icon: const Icon(Icons.content_paste),
          ),
        ),
        validator: (value) => normalizeBriefLink(value?.trim()) == null
            ? 'Podaj poprawny adres http:// lub https://.'
            : null,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Anuluj'),
      ),
      if (widget.current.isNotEmpty)
        TextButton(
          onPressed: () => Navigator.pop(context, ''),
          child: const Text('Usuń link'),
        ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, _linkController.text.trim());
          }
        },
        child: const Text('Zastosuj'),
      ),
    ],
  );
}

const Map<PdfFont, String> _fontLabels = {
  PdfFont.sans: 'Sans',
  PdfFont.serif: 'Serif',
  PdfFont.mono: 'Mono',
};

const Map<PdfFont, String> _fontTooltips = {
  PdfFont.sans: 'Czcionka bezszeryfowa (Sans)',
  PdfFont.serif: 'Czcionka szeryfowa (Serif)',
  PdfFont.mono: 'Czcionka równoszerokościowa (Mono)',
};

const Map<PdfAlign, String> _alignTooltips = {
  PdfAlign.left: 'Wyrównaj do lewej',
  PdfAlign.center: 'Wyśrodkuj',
  PdfAlign.right: 'Wyrównaj do prawej',
  PdfAlign.justify: 'Wyjustuj',
};

const Map<PdfAlign, IconData> _alignIcons = {
  PdfAlign.left: Icons.format_align_left,
  PdfAlign.center: Icons.format_align_center,
  PdfAlign.right: Icons.format_align_right,
  PdfAlign.justify: Icons.format_align_justify,
};

class _ToolbarButton extends StatelessWidget {
  const _ToolbarButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    required this.child,
    this.selected = false,
    this.width = 32,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;
  final bool selected;
  final double width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = onPressed == null
        ? scheme.onSurface.withValues(alpha: .38)
        : selected
        ? scheme.onPrimaryContainer
        : scheme.onSurface;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: selected ? scheme.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(6),
          onTap: onPressed,
          child: SizedBox(
            width: width,
            height: 32,
            child: Center(
              child: IconTheme.merge(
                data: IconThemeData(size: 18, color: foreground),
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: foreground),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorSwatchButton extends StatelessWidget {
  const _ColorSwatchButton({
    super.key,
    required this.hex,
    required this.selected,
    required this.onPressed,
  });

  final String hex;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: hex.toUpperCase(),
      child: InkWell(
        canRequestFocus: false,
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Opacity(
            opacity: onPressed == null ? .38 : 1,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: briefColorFromHex(hex),
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? scheme.primary : scheme.outlineVariant,
                  width: selected ? 2.5 : 1,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

InputDecoration _compactInputDecoration(String hint) {
  return InputDecoration(
    isDense: true,
    hintText: hint,
    contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
    border: const OutlineInputBorder(),
  );
}

/// Number input of the font size; applies on Enter and when it loses focus.
class _SizeField extends StatefulWidget {
  const _SizeField({
    super.key,
    required this.size,
    required this.enabled,
    required this.onSubmitted,
  });

  final double size;
  final bool enabled;
  final ValueChanged<double>? onSubmitted;

  @override
  State<_SizeField> createState() => _SizeFieldState();
}

class _SizeFieldState extends State<_SizeField> {
  late final TextEditingController _text = TextEditingController(
    text: formatBriefSize(widget.size),
  );
  final FocusNode _focus = FocusNode(debugLabel: 'brief-size-input');

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(_SizeField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.size != widget.size) {
      _text.text = formatBriefSize(widget.size);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focus.hasFocus) {
      _submit();
    }
  }

  void _submit() {
    if (!widget.enabled) return;
    final parsed = double.tryParse(_text.text.trim().replaceAll(',', '.'));
    if (parsed == null || !parsed.isFinite) {
      _text.text = formatBriefSize(widget.size);
      return;
    }
    final size = math.min(briefMaxFontSize, math.max(briefMinFontSize, parsed));
    _text.text = formatBriefSize(size);
    if ((size - widget.size).abs() > 0.001) {
      widget.onSubmitted?.call(size);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Rozmiar czcionki (6–72)',
      child: SizedBox(
        width: 52,
        child: TextField(
          controller: _text,
          focusNode: _focus,
          enabled: widget.enabled,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
            LengthLimitingTextInputFormatter(5),
          ],
          decoration: _compactInputDecoration(''),
          onSubmitted: widget.enabled ? (_) => _submit() : null,
          onTapOutside: (_) => _focus.unfocus(),
        ),
      ),
    );
  }
}

/// Hex input of the text colour; applies on Enter and when it loses focus.
class _HexField extends StatefulWidget {
  const _HexField({
    super.key,
    required this.color,
    required this.enabled,
    required this.onSubmitted,
    required this.onInvalid,
  });

  final String color;
  final bool enabled;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onInvalid;

  @override
  State<_HexField> createState() => _HexFieldState();
}

class _HexFieldState extends State<_HexField> {
  late final TextEditingController _text = TextEditingController(
    text: widget.color.toLowerCase(),
  );
  final FocusNode _focus = FocusNode(debugLabel: 'brief-color-input');

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(_HexField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.color != widget.color) {
      _text.text = widget.color.toLowerCase();
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focus.hasFocus) {
      _submit();
    }
  }

  void _submit() {
    if (!widget.enabled) return;
    final normalized = normalizeBriefColor(_text.text);
    if (normalized == null) {
      widget.onInvalid?.call();
      _text.text = widget.color.toLowerCase();
      return;
    }
    _text.text = normalized;
    if (normalized != widget.color.toLowerCase()) {
      widget.onSubmitted?.call(normalized);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Kolor tekstu (#RRGGBB)',
      child: SizedBox(
        width: 84,
        child: TextField(
          controller: _text,
          focusNode: _focus,
          enabled: widget.enabled,
          style: const TextStyle(fontSize: 13),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')),
            LengthLimitingTextInputFormatter(7),
          ],
          decoration: _compactInputDecoration('#RRGGBB'),
          onSubmitted: widget.enabled ? (_) => _submit() : null,
          onTapOutside: (_) => _focus.unfocus(),
        ),
      ),
    );
  }
}

class _InsertButtons extends StatelessWidget {
  const _InsertButtons({
    required this.controller,
    required this.enabled,
    required this.docked,
  });

  final BriefInlineEditorController controller;
  final bool enabled;
  final bool docked;

  @override
  Widget build(BuildContext context) {
    final buttons = [
      for (final kind in BriefInsertKind.values)
        OutlinedButton.icon(
          key: ValueKey('brief-insert-${kind.name}'),
          onPressed: enabled ? () => controller.insertBelow(kind) : null,
          icon: Icon(switch (kind) {
            BriefInsertKind.paragraph => Icons.notes_outlined,
            BriefInsertKind.heading => Icons.title,
            BriefInsertKind.bullet => Icons.format_list_bulleted,
            BriefInsertKind.pagebreak => Icons.note_add_outlined,
          }),
          label: Text(kind.label),
        ),
    ];
    if (docked) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final button in buttons)
            Padding(padding: const EdgeInsets.only(right: 6), child: button),
        ],
      );
    }
    return Wrap(spacing: 6, runSpacing: 4, children: buttons);
  }
}

/// [BriefFormatToolbar] floating above (or, when there is no room, below) the
/// selected block. [pageRectFor] returns the on-screen rectangle of a page in
/// the coordinates of the surrounding stack, or null while it is unknown.
class BriefFloatingToolbar extends StatelessWidget {
  const BriefFloatingToolbar({
    super.key,
    required this.controller,
    required this.pageRectFor,
  });

  final BriefInlineEditorController controller;
  final Rect? Function(int page) pageRectFor;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final block = controller.selectedBlock;
          final rect = block?.firstRect;
          final pageRect = rect == null ? null : pageRectFor(rect.page);
          if (rect == null || pageRect == null) {
            return const SizedBox.shrink();
          }
          final anchor = Rect.fromLTWH(
            pageRect.left + rect.x * pageRect.width,
            pageRect.top + rect.y * pageRect.height,
            rect.w * pageRect.width,
            rect.h * pageRect.height,
          );
          return CustomSingleChildLayout(
            delegate: _FloatingToolbarDelegate(anchor),
            child: BriefFormatToolbar(controller: controller),
          );
        },
      ),
    );
  }
}

class _FloatingToolbarDelegate extends SingleChildLayoutDelegate {
  const _FloatingToolbarDelegate(this.anchor);

  final Rect anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints(
      maxWidth: math.max(0, constraints.maxWidth - 2 * _toolbarMargin),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxLeft = math.max(
      _toolbarMargin,
      size.width - childSize.width - _toolbarMargin,
    );
    final maxTop = math.max(
      _toolbarMargin,
      size.height - childSize.height - _toolbarMargin,
    );
    var top = anchor.top - childSize.height - _toolbarMargin;
    if (top < _toolbarMargin) {
      top = anchor.bottom + _toolbarMargin;
    }
    final left = math.min(maxLeft, math.max(_toolbarMargin, anchor.left));
    return Offset(left, math.min(maxTop, math.max(_toolbarMargin, top)));
  }

  @override
  bool shouldRelayout(_FloatingToolbarDelegate oldDelegate) {
    return oldDelegate.anchor != anchor;
  }
}

/// "Usunięte elementy (n)" button: opens the list of blocks removed through
/// the layout with a "Przywróć" action for each.
class BriefHiddenBlocksButton extends StatelessWidget {
  const BriefHiddenBlocksButton({
    super.key,
    required this.controller,
    this.enabled = true,
  });

  final BriefInlineEditorController controller;

  /// False while the host cannot accept layout changes (e.g. saving).
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final count = controller.hiddenItems.length;
        return OutlinedButton.icon(
          key: const ValueKey('brief-hidden-button'),
          onPressed: enabled && count > 0 ? () => _openList(context) : null,
          icon: const Icon(Icons.visibility_off_outlined, size: 18),
          label: Text('Usunięte elementy ($count)'),
        );
      },
    );
  }

  Future<void> _openList(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Usunięte elementy'),
        content: SizedBox(
          width: 440,
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final items = controller.hiddenItems;
              if (items.isEmpty) {
                return const Text('Brak usuniętych elementów.');
              }
              return ListView.separated(
                shrinkWrap: true,
                itemCount: items.length,
                separatorBuilder: (context, index) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(item.label),
                    subtitle: item.preview.isEmpty ? null : Text(item.preview),
                    trailing: TextButton(
                      key: ValueKey('brief-restore-${item.id}'),
                      onPressed: () => controller.restore(item.id),
                      child: const Text('Przywróć'),
                    ),
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Zamknij'),
          ),
        ],
      ),
    );
  }
}
