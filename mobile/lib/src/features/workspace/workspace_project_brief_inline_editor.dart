import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'workspace_project_brief_inline_controller.dart';
import 'workspace_project_brief_inline_model.dart';

export 'workspace_project_brief_inline_controller.dart';
export 'workspace_project_brief_inline_model.dart';
export 'workspace_project_brief_inline_toolbar.dart';

const double _fieldPad = 3;
const double _markInflate = 2;
const double _markMinExtent = 10;

/// Logical pixels per PDF point for [page]: the on-screen page width divided
/// by the page width of the block map ([fallbackPageWidth] when the map does
/// not describe the page).
double briefPageScale(
  PdfBlockMap blocks,
  int page,
  Size pageSize,
  double fallbackPageWidth,
) {
  final width = blocks.pageInfo(page)?.width ?? fallbackPageWidth;
  return width > 0 ? pageSize.width / width : 1;
}

/// Wraps the page-wide layer in the host's tap region (for pdfrx a
/// `PdfOverlayInteractionRegion`); [onTap] receives the position relative to
/// the page and returns whether the tap was handled.
typedef BriefTapRegionBuilder = Widget Function(
  BuildContext context,
  Widget child,
  bool Function(Offset local) onTap,
);

/// Hit areas, hover highlight, selection outline and the optimistic previews
/// of pending edits for one page. Place it as the first child of the page
/// overlay (it returns a [Positioned]).
class BriefBlockPageLayer extends StatefulWidget {
  const BriefBlockPageLayer({
    super.key,
    required this.controller,
    required this.pageNumber,
    required this.pageSize,
    required this.fallbackPageWidth,
    required this.interactive,
    required this.tapRegionBuilder,
    required this.onBackgroundTap,
    this.selectedColor,
    this.hoverColor,
  });

  final BriefInlineEditorController controller;

  /// 1-based page number.
  final int pageNumber;

  /// Size of the page on screen (the size of the overlay).
  final Size pageSize;

  /// Page width in PDF points, used until the block map describes the page.
  final double fallbackPageWidth;

  /// False while blocks must not react (placing an element, no map yet): taps
  /// then go straight to [onBackgroundTap].
  final bool interactive;
  final BriefTapRegionBuilder tapRegionBuilder;

  /// Tap on the page that did not hit a block (position relative to the
  /// page); returns whether it was handled.
  final bool Function(Offset local) onBackgroundTap;
  final Color? selectedColor;
  final Color? hoverColor;

  @override
  State<BriefBlockPageLayer> createState() => _BriefBlockPageLayerState();
}

class _BriefBlockPageLayerState extends State<BriefBlockPageLayer> {
  String? _hoverId;
  MouseCursor _cursor = MouseCursor.defer;

  @override
  void didUpdateWidget(BriefBlockPageLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.interactive && _hoverId != null) {
      _hoverId = null;
      _cursor = MouseCursor.defer;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: MouseRegion(
        opaque: false,
        hitTestBehavior: HitTestBehavior.translucent,
        cursor: _cursor,
        onHover: widget.interactive ? _onHover : null,
        onExit: widget.interactive
            ? (_) => _setHover(null, MouseCursor.defer)
            : null,
        child: widget.tapRegionBuilder(
          context,
          IgnorePointer(
            child: ListenableBuilder(
              listenable: widget.controller,
              builder: (context, _) => _buildMarks(context),
            ),
          ),
          _handleTap,
        ),
      ),
    );
  }

  void _onHover(PointerHoverEvent event) {
    final placement = widget.controller.hitTest(
      widget.pageNumber,
      event.localPosition,
      widget.pageSize,
    );
    final MouseCursor cursor;
    if (placement == null) {
      cursor = MouseCursor.defer;
    } else if (placement.block.isTextBlock) {
      cursor = SystemMouseCursors.text;
    } else {
      cursor = SystemMouseCursors.click;
    }
    _setHover(placement?.block.id, cursor);
  }

  void _setHover(String? id, MouseCursor cursor) {
    if (!mounted || (id == _hoverId && cursor == _cursor)) {
      return;
    }
    setState(() {
      _hoverId = id;
      _cursor = cursor;
    });
  }

  bool _handleTap(Offset local) {
    final pageSize = widget.pageSize;
    if (widget.interactive && pageSize.width > 0 && pageSize.height > 0) {
      final placement = widget.controller.hitTest(
        widget.pageNumber,
        local,
        pageSize,
      );
      if (placement != null) {
        widget.controller.tapBlock(
          placement,
          normalizedPoint: Offset(
            local.dx / pageSize.width,
            local.dy / pageSize.height,
          ),
        );
        return true;
      }
    }
    return widget.onBackgroundTap(local);
  }

  Widget _buildMarks(BuildContext context) {
    final controller = widget.controller;
    final pageSize = widget.pageSize;
    final primary = Theme.of(context).colorScheme.primary;
    final scale = briefPageScale(
      controller.blocks,
      widget.pageNumber,
      pageSize,
      widget.fallbackPageWidth,
    );
    final stale = controller.staleBlockIds;
    final editingId = controller.session?.blockId;
    final covers = <Widget>[];
    final previews = <Widget>[];
    final marks = <Widget>[];
    for (final placement in controller.blocks.placementsOnPage(
      widget.pageNumber,
    )) {
      final block = placement.block;
      final rect = placement.rect.toRect(pageSize);
      if (!controller.isVisible(block)) {
        covers.add(
          Positioned.fromRect(
            key: ValueKey('brief-cover-${placement.key}'),
            rect: rect.inflate(_markInflate),
            child: const ColoredBox(color: Colors.white),
          ),
        );
        continue;
      }
      if (placement.isFirst &&
          block.isTextBlock &&
          block.id != editingId &&
          stale.contains(block.id)) {
        previews.add(
          _PendingTextPreview(
            key: ValueKey('brief-preview-${block.id}'),
            rect: rect,
            text: controller.effectiveText(block),
            style: controller.effectiveStyle(block),
            lineHeightRatio: block.lineHeightRatio,
            scale: scale,
          ),
        );
      }
      if (!widget.interactive) {
        continue;
      }
      final selected = block.id == controller.selectedId;
      final hovered = block.id == _hoverId;
      final coveredByEditor = placement.isFirst && block.id == editingId;
      if ((selected || hovered) && !coveredByEditor) {
        marks.add(
          _BlockMark(
            key: ValueKey('brief-mark-${placement.key}'),
            rect: _markRect(rect),
            color: selected
                ? widget.selectedColor ?? primary
                : widget.hoverColor ?? primary,
            selected: selected,
          ),
        );
      }
    }
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [...covers, ...previews, ...marks],
    );
  }

  Rect _markRect(Rect rect) {
    var result = rect.inflate(_markInflate);
    if (result.height < _markMinExtent) {
      result = Rect.fromCenter(
        center: result.center,
        width: result.width,
        height: _markMinExtent,
      );
    }
    return result;
  }
}

class _BlockMark extends StatelessWidget {
  const _BlockMark({
    super.key,
    required this.rect,
    required this.color,
    required this.selected,
  });

  final Rect rect;
  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Positioned.fromRect(
      rect: rect,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color.withValues(alpha: selected ? .06 : .1),
          borderRadius: BorderRadius.circular(3),
          border: Border.all(
            color: color.withValues(alpha: selected ? .95 : .5),
            width: selected ? 2 : 1,
          ),
        ),
      ),
    );
  }
}

/// Shows the latest text and style of a block over the (still old) PDF until
/// the next preview has been rendered.
class _PendingTextPreview extends StatelessWidget {
  const _PendingTextPreview({
    super.key,
    required this.rect,
    required this.text,
    required this.style,
    required this.lineHeightRatio,
    required this.scale,
  });

  final Rect rect;
  final String text;
  final PdfBlockStyle style;
  final double? lineHeightRatio;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final textStyle = briefTextStyle(
      style,
      scale: scale,
      lineHeightRatio: lineHeightRatio,
    );
    return Positioned(
      left: rect.left - _fieldPad,
      top: rect.top - _fieldPad,
      width: rect.width + 2 * _fieldPad,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: rect.height + 2 * _fieldPad),
        child: ColoredBox(
          color: briefEditorBackground(textStyle.color ?? Colors.black),
          child: Padding(
            padding: const EdgeInsets.all(_fieldPad),
            child: Text(
              text,
              style: textStyle,
              strutStyle: briefStrutStyle(
                style,
                scale: scale,
                lineHeightRatio: lineHeightRatio,
              ),
              textAlign: briefTextAlign(style.align),
              textScaler: TextScaler.noScaling,
            ),
          ),
        ),
      ),
    );
  }
}

/// White (or, for light text, dark) backdrop of the in-place editor, chosen so
/// the edited text stays readable over the PDF content it hides.
Color briefEditorBackground(Color textColor) {
  return textColor.computeLuminance() > .75
      ? const Color(0xFF1E293B)
      : Colors.white;
}

/// The in-place text editor of the block being edited. Place it as the last
/// child of the page overlay (it returns a [Positioned]); it renders only on
/// the page that holds the first rectangle of the edited block.
class BriefBlockEditorField extends StatelessWidget {
  const BriefBlockEditorField({
    super.key,
    required this.controller,
    required this.pageNumber,
    required this.pageSize,
    required this.fallbackPageWidth,
  });

  final BriefInlineEditorController controller;
  final int pageNumber;
  final Size pageSize;
  final double fallbackPageWidth;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final session = controller.session;
          final block = session == null
              ? null
              : controller.blockById(session.blockId);
          if (session == null ||
              block == null ||
              block.firstRect.page != pageNumber) {
            return const SizedBox.shrink();
          }
          final rect = block.firstRect.toRect(pageSize);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: rect.left - _fieldPad,
                top: rect.top - _fieldPad,
                width: math.max(rect.width, 48) + 2 * _fieldPad,
                child: _InlineTextField(
                  key: ObjectKey(session),
                  controller: controller,
                  session: session,
                  block: block,
                  rect: rect,
                  pageSize: pageSize,
                  scale: briefPageScale(
                    controller.blocks,
                    pageNumber,
                    pageSize,
                    fallbackPageWidth,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _InlineTextField extends StatefulWidget {
  const _InlineTextField({
    super.key,
    required this.controller,
    required this.session,
    required this.block,
    required this.rect,
    required this.pageSize,
    required this.scale,
  });

  final BriefInlineEditorController controller;
  final BriefEditSession session;
  final PdfBlock block;

  /// First rectangle of the block in page pixels.
  final Rect rect;
  final Size pageSize;
  final double scale;

  @override
  State<_InlineTextField> createState() => _InlineTextFieldState();
}

class _InlineTextFieldState extends State<_InlineTextField> {
  late final TextEditingController _text = TextEditingController(
    text: widget.session.text,
  );
  final FocusNode _focus = FocusNode(debugLabel: 'brief-inline-editor');
  bool _hadFocus = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
    _text.selection = _initialSelection();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  /// Focus loss commits the edit, but only after the field had focus once
  /// (it requests it after the first frame).
  void _onFocusChanged() {
    if (_focus.hasFocus) {
      _hadFocus = true;
    } else if (_hadFocus) {
      widget.controller.commitSession(widget.session);
    }
  }

  PdfBlockStyle get _style => widget.controller.effectiveStyle(widget.block);

  TextSelection _initialSelection() {
    final session = widget.session;
    final length = _text.text.length;
    if (session.selectAll) {
      return TextSelection(baseOffset: 0, extentOffset: length);
    }
    final tap = session.tapPoint;
    if (tap == null || length == 0) {
      return TextSelection.collapsed(offset: length);
    }
    final style = _style;
    final ratio = widget.block.lineHeightRatio;
    final painter = TextPainter(
      text: TextSpan(
        text: _text.text,
        style: briefTextStyle(
          style,
          scale: widget.scale,
          lineHeightRatio: ratio,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: briefTextAlign(style.align),
      strutStyle: briefStrutStyle(
        style,
        scale: widget.scale,
        lineHeightRatio: ratio,
      ),
      textScaler: TextScaler.noScaling,
    )..layout(minWidth: widget.rect.width, maxWidth: widget.rect.width);
    final position = painter.getPositionForOffset(
      Offset(
        tap.dx * widget.pageSize.width - widget.rect.left,
        tap.dy * widget.pageSize.height - widget.rect.top,
      ),
    );
    painter.dispose();
    return TextSelection.collapsed(offset: position.offset);
  }

  Map<ShortcutActivator, VoidCallback> get _shortcuts {
    final controller = widget.controller;
    return {
      const SingleActivator(LogicalKeyboardKey.escape): controller.cancelEdit,
      const SingleActivator(LogicalKeyboardKey.keyB, control: true):
          controller.toggleBold,
      const SingleActivator(LogicalKeyboardKey.keyB, meta: true):
          controller.toggleBold,
      const SingleActivator(LogicalKeyboardKey.keyI, control: true):
          controller.toggleItalic,
      const SingleActivator(LogicalKeyboardKey.keyI, meta: true):
          controller.toggleItalic,
      const SingleActivator(LogicalKeyboardKey.enter, control: true):
          controller.commitEdit,
      const SingleActivator(LogicalKeyboardKey.enter, meta: true):
          controller.commitEdit,
    };
  }

  @override
  Widget build(BuildContext context) {
    final style = _style;
    final ratio = widget.block.lineHeightRatio;
    final textStyle = briefTextStyle(
      style,
      scale: widget.scale,
      lineHeightRatio: ratio,
    );
    final textColor = textStyle.color ?? Colors.black;
    final lineHeight = textStyle.fontSize! * briefLineHeightRatio(ratio);
    final lines = math.max(1, (widget.rect.height / lineHeight).round());
    return MediaQuery.withNoTextScaling(
      child: Material(
        color: briefEditorBackground(textColor),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(2),
          side: BorderSide(
            color: Theme.of(context).colorScheme.primary,
            width: 1.5,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(_fieldPad),
          child: CallbackShortcuts(
            bindings: _shortcuts,
            child: TextField(
              key: const ValueKey('brief-inline-field'),
              controller: _text,
              focusNode: _focus,
              maxLines: null,
              minLines: lines,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              style: textStyle,
              strutStyle: briefStrutStyle(
                style,
                scale: widget.scale,
                lineHeightRatio: ratio,
              ),
              textAlign: briefTextAlign(style.align),
              cursorColor: textColor,
              decoration: const InputDecoration.collapsed(hintText: null),
              inputFormatters: [
                LengthLimitingTextInputFormatter(
                  widget.block.inserted
                      ? briefMaxInsertTextLength
                      : briefMaxTextLength,
                ),
              ],
              onChanged: (value) =>
                  widget.controller.updateEditingText(widget.session, value),
              onTapOutside: (_) =>
                  widget.controller.commitSession(widget.session),
            ),
          ),
        ),
      ),
    );
  }
}
