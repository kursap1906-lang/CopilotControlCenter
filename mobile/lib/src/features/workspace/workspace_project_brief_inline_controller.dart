import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'workspace_project_brief_inline_model.dart';

const Map<PdfFont, List<String>> _fontFamilies = {
  PdfFont.sans: [
    'Arial',
    'Liberation Sans',
    'Arimo',
    'Helvetica Neue',
    'Helvetica',
    'Roboto',
    'sans-serif',
  ],
  PdfFont.serif: [
    'Times New Roman',
    'Liberation Serif',
    'Tinos',
    'Times',
    'Noto Serif',
    'serif',
  ],
  PdfFont.mono: [
    'Courier New',
    'Liberation Mono',
    'Cousine',
    'Menlo',
    'Consolas',
    'monospace',
  ],
};

/// Parses `#rrggbb`; returns [fallback] for anything else.
Color briefColorFromHex(
  String hex, {
  Color fallback = const Color(0xFF334155),
}) {
  final normalized = normalizeBriefColor(hex);
  if (normalized == null) {
    return fallback;
  }
  return Color(0xFF000000 | int.parse(normalized.substring(1), radix: 16));
}

TextAlign briefTextAlign(PdfAlign align) {
  switch (align) {
    case PdfAlign.left:
      return TextAlign.left;
    case PdfAlign.center:
      return TextAlign.center;
    case PdfAlign.right:
      return TextAlign.right;
    case PdfAlign.justify:
      return TextAlign.justify;
  }
}

/// Line height multiplier of the editor: the server's value when it lies in
/// 0.8-4.0, otherwise the default 1.4.
double briefLineHeightRatio(double? ratio) {
  if (ratio == null ||
      !ratio.isFinite ||
      ratio < briefMinLineHeightFactor ||
      ratio > briefMaxLineHeightFactor) {
    return briefDefaultLineHeightRatio;
  }
  return ratio;
}

/// Text style of the in-place editor and of the optimistic previews. [scale]
/// converts PDF points to logical pixels (page width on screen / page width).
TextStyle briefTextStyle(
  PdfBlockStyle style, {
  required double scale,
  double? lineHeightRatio,
}) {
  final families = _fontFamilies[style.font]!;
  return TextStyle(
    inherit: false,
    fontFamily: families.first,
    fontFamilyFallback: families.sublist(1),
    fontSize: style.size * scale,
    textBaseline: TextBaseline.alphabetic,
    fontWeight: style.bold ? FontWeight.w700 : FontWeight.w400,
    fontStyle: style.italic ? FontStyle.italic : FontStyle.normal,
    color: briefColorFromHex(style.color),
    height: briefLineHeightRatio(lineHeightRatio),
    leadingDistribution: TextLeadingDistribution.even,
    letterSpacing: 0,
    wordSpacing: 0,
    decoration: style.underline
        ? TextDecoration.underline
        : TextDecoration.none,
  );
}

/// Forces every line to the PDF line height so the edited text lines up with
/// the text it replaces.
StrutStyle briefStrutStyle(
  PdfBlockStyle style, {
  required double scale,
  double? lineHeightRatio,
}) {
  final families = _fontFamilies[style.font]!;
  return StrutStyle(
    fontFamily: families.first,
    fontFamilyFallback: families.sublist(1),
    fontSize: style.size * scale,
    height: briefLineHeightRatio(lineHeightRatio),
    leadingDistribution: TextLeadingDistribution.even,
    forceStrutHeight: true,
  );
}

/// Block removed through the layout, as listed in the "Usunięte elementy" menu.
@immutable
class BriefHiddenItem {
  const BriefHiddenItem({
    required this.id,
    required this.label,
    required this.preview,
  });

  final String id;
  final String label;

  /// First characters of the removed text, flattened to one line.
  final String preview;
}

/// A text block being edited in place. The text lives here (not in the field
/// widget) so it survives the viewer being rebuilt and can be committed even
/// when the field is no longer mounted.
class BriefEditSession {
  BriefEditSession({
    required this.blockId,
    required this.originalText,
    this.tapPoint,
    this.selectAll = false,
  }) : text = originalText;

  final String blockId;
  final String originalText;

  /// Tap position in page-normalised coordinates, used to place the caret.
  final Offset? tapPoint;

  /// Select the whole text when editing starts (freshly inserted blocks).
  final bool selectAll;
  String text;

  bool get changed => text != originalText;
}

/// State machine of the inline editor: block map, local layout, selection and
/// the in-place text session. It is free of widgets so it can be unit-tested;
/// the host reacts to the callbacks (history, dirty flag, preview, AI target).
class BriefInlineEditorController extends ChangeNotifier {
  BriefInlineEditorController({
    this.onWillChangeLayout,
    this.onLayoutChanged,
    this.onSelectionChanged,
    this.onEditingEnded,
    this.onError,
  });

  /// Called right before the layout changes; [layout] still returns the old
  /// one, so hosts can snapshot it for undo.
  final VoidCallback? onWillChangeLayout;

  /// Called after the layout changed because of a user edit.
  final ValueChanged<BriefLayout>? onLayoutChanged;

  /// The selected block changed (null = selection cleared).
  final ValueChanged<PdfBlock?>? onSelectionChanged;

  /// An edit session ended and no other one is active.
  final VoidCallback? onEditingEnded;

  /// A user-facing (Polish) message about a rejected action.
  final ValueChanged<String>? onError;

  BriefLayout _layout = BriefLayout.empty;
  BriefLayout _renderedLayout = BriefLayout.empty;
  PdfBlockMap _blocks = PdfBlockMap.empty;
  String? _selectedId;
  BriefEditSession? _session;
  String? _pendingSelectId;
  Set<String>? _staleIds;
  bool _disposed = false;

  BriefLayout get layout => _layout;

  PdfBlockMap get blocks => _blocks;

  String? get selectedId => _selectedId;

  BriefEditSession? get session => _session;

  bool get isEditing => _session != null;

  /// True while the open text field differs from the text it started with.
  bool get hasPendingTextChange => _session?.changed ?? false;

  /// The selected block, when it still exists in the block map and is not
  /// hidden by the layout.
  PdfBlock? get selectedBlock {
    final id = _selectedId;
    final block = id == null ? null : _blocks.byId[id];
    return block != null && isVisible(block) ? block : null;
  }

  /// Ids of blocks whose text or style changed after the displayed PDF was
  /// rendered; the page layer previews them until the next block map arrives.
  Set<String> get staleBlockIds {
    return _staleIds ??= _changedBlockIds(_renderedLayout, _layout);
  }

  PdfBlock? blockById(String id) => _blocks.byId[id];

  bool isVisible(PdfBlock block) {
    if (block.inserted) {
      return _layout.insertById(block.id) != null;
    }
    return !_layout.isHidden(block.id);
  }

  /// Text the editor starts from: the local override, else the server text.
  String effectiveText(PdfBlock block) {
    final override = _layout.textOverrideFor(block);
    if (override != null) {
      return override;
    }
    return block.inserted ? block.text : block.baseText;
  }

  PdfBlockStyle effectiveStyle(PdfBlock block) {
    return _layout.stylePatchFor(block).applyTo(block.defaultStyle);
  }

  bool hasStyleOverride(PdfBlock block) {
    return !_layout.stylePatchFor(block).isEmpty;
  }

  PdfBlockPlacement? hitTest(int page, Offset point, Size pageSize) {
    return _blocks.hitTest(page, point, pageSize, accept: isVisible);
  }

  /// Items of the "Usunięte elementy" menu: ids hidden by the local layout
  /// that the block map can describe.
  List<BriefHiddenItem> get hiddenItems {
    final items = <BriefHiddenItem>[];
    for (final id in _layout.hidden) {
      final known = _blocks.hiddenById[id];
      final block = _blocks.byId[id];
      final String label;
      final String text;
      if (known != null) {
        label = known.displayLabel;
        text = known.text;
      } else if (block != null) {
        label = block.displayLabel;
        text = block.baseText;
      } else {
        continue;
      }
      items.add(BriefHiddenItem(id: id, label: label, preview: _preview(text)));
    }
    return items;
  }

  /// Starts over with a freshly loaded document: drops the block map, the
  /// selection and any edit. No callbacks are fired.
  void reset({BriefLayout? layout}) {
    _session = null;
    _layout = layout ?? BriefLayout.empty;
    _renderedLayout = _layout;
    _blocks = PdfBlockMap.empty;
    _selectedId = null;
    _pendingSelectId = null;
    _staleIds = null;
    _notify();
  }

  /// Replaces the layout (undo/redo). Drops the selection and any edit; no
  /// callbacks are fired - the host owns history and previews in that flow.
  void setLayout(BriefLayout layout) {
    _session = null;
    _layout = layout;
    _selectedId = null;
    _pendingSelectId = null;
    _staleIds = null;
    _notify();
  }

  /// Installs the block map of a freshly rendered preview. [renderedLayout]
  /// is the layout that was sent with that preview request (defaults to the
  /// current one). A vanished selection is cleared; a block that was just
  /// inserted is selected and opened for editing.
  void setBlocks(PdfBlockMap blocks, {BriefLayout? renderedLayout}) {
    _blocks = blocks;
    _renderedLayout = renderedLayout ?? _layout;
    _staleIds = null;
    final session = _session;
    if (session != null && !blocks.byId.containsKey(session.blockId)) {
      _session = null;
      _scheduleEditingEnded();
    }
    _pruneSelection();
    final pending = _pendingSelectId;
    final block = pending == null ? null : blocks.byId[pending];
    if (block != null) {
      _pendingSelectId = null;
      _setSelected(block);
      if (block.isTextBlock && _session == null) {
        _session = BriefEditSession(
          blockId: block.id,
          originalText: effectiveText(block),
          selectAll: true,
        );
      }
    }
    _notify();
  }

  /// A tap on one rectangle of a block: selects it and, for text blocks,
  /// opens the in-place editor (the caret follows [normalizedPoint] when the
  /// tap hit the block's first rectangle).
  void tapBlock(PdfBlockPlacement placement, {Offset? normalizedPoint}) {
    final current = _session;
    if (current != null && current.blockId == placement.block.id) {
      return;
    }
    _finishSession(current, commit: true);
    final block = _blocks.byId[placement.block.id];
    if (block == null || !isVisible(block)) {
      _notify();
      return;
    }
    _pendingSelectId = null;
    _setSelected(block);
    if (block.isTextBlock) {
      _session = BriefEditSession(
        blockId: block.id,
        originalText: effectiveText(block),
        tapPoint: placement.isFirst ? normalizedPoint : null,
      );
    }
    _notify();
  }

  /// Selects [block] without editing it (null clears the selection). An open
  /// edit of another block is committed.
  void select(PdfBlock? block) {
    final session = _session;
    if (session != null && session.blockId != block?.id) {
      _finishSession(session, commit: true);
    }
    _pendingSelectId = null;
    _setSelected(block);
    _notify();
  }

  void clearSelection() => select(null);

  /// Called by the text field whenever its text changes.
  void updateEditingText(BriefEditSession session, String text) {
    if (!identical(_session, session) || session.text == text) {
      return;
    }
    final changedBefore = session.changed;
    session.text = text;
    if (session.changed != changedBefore) {
      _notify();
    }
  }

  /// Commits the open edit (no-op when none is open).
  void commitEdit() => _finishSession(_session, commit: true);

  void commitSession(BriefEditSession session) {
    _finishSession(session, commit: true);
  }

  /// Drops the open edit and keeps the previous text.
  void cancelEdit() => _finishSession(_session, commit: false);

  void applyStyle(PdfStylePatch patch) {
    final block = selectedBlock;
    if (block == null || !block.isTextBlock || patch.isEmpty) {
      return;
    }
    _apply(_layout.withStyle(block, patch));
  }

  void toggleBold() {
    final block = selectedBlock;
    if (block != null && block.isTextBlock) {
      applyStyle(PdfStylePatch(bold: !effectiveStyle(block).bold));
    }
  }

  void toggleItalic() {
    final block = selectedBlock;
    if (block != null && block.isTextBlock) {
      applyStyle(PdfStylePatch(italic: !effectiveStyle(block).italic));
    }
  }

  void resetStyle() {
    final block = selectedBlock;
    if (block != null && block.isTextBlock) {
      _apply(_layout.resetStyle(block));
    }
  }

  /// Hides the selected block (an inserted block is removed instead).
  void deleteSelected() {
    final block = selectedBlock;
    if (block == null || !block.removable) {
      return;
    }
    if (!_apply(_layout.withHidden(block))) {
      return;
    }
    final hadSession = _session != null;
    _session = null;
    _pendingSelectId = null;
    _setSelected(null);
    _notify();
    if (hadSession) {
      _scheduleEditingEnded();
    }
  }

  /// Adds a block of [kind] below the selected one; once the next preview
  /// delivers it, it is selected and opened for editing.
  void insertBelow(BriefInsertKind kind) {
    commitEdit();
    final block = selectedBlock;
    if (block == null) {
      return;
    }
    final result = _layout.withInsert(
      after: block.inserted ? block.id : block.anchor,
      kind: kind,
    );
    _pendingSelectId = result.id;
    if (!_apply(result.layout)) {
      _pendingSelectId = null;
    }
  }

  void restore(String id) {
    _apply(_layout.withRestored(id));
  }

  void reportError(String message) => onError?.call(message);

  @override
  void dispose() {
    _disposed = true;
    _session = null;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Validates and applies [next]; returns false when nothing changed.
  bool _apply(BriefLayout next) {
    if (next == _layout) {
      return false;
    }
    final errors = next.validate();
    if (errors.isNotEmpty) {
      onError?.call(errors.first);
      return false;
    }
    onWillChangeLayout?.call();
    _layout = next;
    _staleIds = null;
    _pruneSelection();
    _notify();
    onLayoutChanged?.call(next);
    return true;
  }

  void _finishSession(BriefEditSession? session, {required bool commit}) {
    if (session == null || !identical(_session, session)) {
      return;
    }
    _session = null;
    if (commit && session.changed) {
      final block = _blocks.byId[session.blockId];
      if (block != null) {
        _apply(_layout.withText(block, session.text));
      }
    }
    _pruneSelection();
    _notify();
    _scheduleEditingEnded();
  }

  void _setSelected(PdfBlock? block) {
    if (_selectedId == block?.id) {
      return;
    }
    _selectedId = block?.id;
    onSelectionChanged?.call(block);
  }

  /// Clears the selection when its block vanished or was hidden.
  void _pruneSelection() {
    if (_selectedId != null && selectedBlock == null) {
      _setSelected(null);
    }
  }

  /// Deferred so that a tap which ends one edit and starts another does not
  /// look like "no edit in progress" to the host.
  void _scheduleEditingEnded() {
    scheduleMicrotask(() {
      if (!_disposed && _session == null) {
        onEditingEnded?.call();
      }
    });
  }

  static String _preview(String text) {
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return flat.length > 60 ? '${flat.substring(0, 60)}…' : flat;
  }

  static Set<String> _changedBlockIds(BriefLayout from, BriefLayout to) {
    final ids = <String>{};
    void diff<T>(Map<String, T> a, Map<String, T> b) {
      for (final key in {...a.keys, ...b.keys}) {
        if (a[key] != b[key]) {
          ids.add(key);
        }
      }
    }

    diff(from.text, to.text);
    diff(from.style, to.style);
    for (final insert in to.inserts) {
      final before = from.insertById(insert.id);
      if (before != null &&
          (before.text != insert.text || before.style != insert.style)) {
        ids.add(insert.id);
      }
    }
    return ids;
  }
}
