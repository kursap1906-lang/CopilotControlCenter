import 'dart:math';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart';

// Pure-Dart model of the inline PDF text editor: the block map returned by the
// preview endpoint and the `layout` object sent back to the server. Everything
// here parses defensively - malformed input is dropped, never thrown.

const int briefMaxTextOverrides = 400;
const int briefMaxTextLength = 6000;
const int briefMaxStyleEntries = 800;
const int briefMaxHiddenBlocks = 400;
const int briefMaxInserts = 200;
const int briefMaxInsertTextLength = 4000;
const double briefMinFontSize = 6;
const double briefMaxFontSize = 72;
const double briefDefaultLineHeightRatio = 1.4;
const double briefMinLineHeightFactor = 0.8;
const double briefMaxLineHeightFactor = 4.0;

/// Swatches taken from the generated document theme.
const List<String> briefColorPalette = [
  '#0f172a',
  '#334155',
  '#475569',
  '#64748b',
  '#94a3b8',
  '#2563eb',
  '#1e3a8a',
  '#0d9488',
  '#16a34a',
  '#d97706',
  '#e11d48',
  '#7c3aed',
];

const String pdfKindFigure = 'figure';
const String pdfKindPageBreak = 'pagebreak';

final RegExp _blockIdPattern = RegExp(r'^[A-Za-z0-9_.:-]{1,160}$');
final RegExp _colorPattern = RegExp(r'^#[0-9a-fA-F]{6}$');

const double _styleSizeTolerance = 0.01;
const double _minBlockStyleSize = 1;
const double _maxBlockStyleSize = 400;
const int _maxWarnings = 20;
const int _maxWarningLength = 500;

bool isValidBriefBlockId(String id) => _blockIdPattern.hasMatch(id);

bool isValidBriefColor(String value) => _colorPattern.hasMatch(value);

/// Returns a lowercase `#rrggbb`, accepting the value with or without `#`;
/// null when [value] is not a six digit hex colour.
String? normalizeBriefColor(String? value) {
  if (value == null) {
    return null;
  }
  final trimmed = value.trim();
  final candidate = trimmed.startsWith('#') ? trimmed : '#$trimmed';
  return _colorPattern.hasMatch(candidate) ? candidate.toLowerCase() : null;
}

/// Polish name of a block kind, used for lists and tooltips.
String briefKindLabel(String kind) {
  switch (kind) {
    case 'title':
      return 'Tytuł';
    case 'heading':
      return 'Nagłówek';
    case 'subheading':
      return 'Podnagłówek';
    case 'paragraph':
      return 'Akapit';
    case 'listItem':
      return 'Punkt listy';
    case 'tableCell':
      return 'Komórka tabeli';
    case 'caption':
      return 'Podpis';
    case 'callout':
      return 'Ramka';
    case pdfKindFigure:
      return 'Rysunek';
    case pdfKindPageBreak:
      return 'Podział strony';
    default:
      return 'Element';
  }
}

double? _finiteNumber(Object? value) {
  if (value is num && value.isFinite) {
    return value.toDouble();
  }
  return null;
}

double _clamp01(double value) => max(0.0, min(1.0, value));

Object _wireNumber(double value) {
  return value == value.roundToDouble() ? value.toInt() : value;
}

T? _enumFromWire<T extends Enum>(List<T> values, Object? raw) {
  if (raw is! String) {
    return null;
  }
  for (final value in values) {
    if (value.name == raw) {
      return value;
    }
  }
  return null;
}

enum PdfFont { sans, serif, mono }

enum PdfAlign { left, center, right, justify }

enum BriefInsertKind {
  paragraph('Akapit', 'Nowy akapit'),
  heading('Nagłówek', 'Nowy nagłówek'),
  bullet('Punkt listy', 'Nowy punkt'),
  pagebreak('Nowa strona', '');

  const BriefInsertKind(this.label, this.placeholder);

  final String label;
  final String placeholder;
}

/// Rectangle normalised to the page size (`y` measured from the page top).
@immutable
class PdfBlockRect {
  const PdfBlockRect({
    required this.page,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
  });

  final int page;
  final double x;
  final double y;
  final double w;
  final double h;

  /// Clamps the rectangle to the page; null when it is unusable.
  static PdfBlockRect? tryParse(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final page = _finiteNumber(raw['page']);
    final x = _finiteNumber(raw['x']);
    final y = _finiteNumber(raw['y']);
    final w = _finiteNumber(raw['w']);
    final h = _finiteNumber(raw['h']);
    if (page == null || x == null || y == null || w == null || h == null) {
      return null;
    }
    if (page < 1 || page != page.roundToDouble()) {
      return null;
    }
    final left = _clamp01(x);
    final top = _clamp01(y);
    final width = min(w, 1 - left);
    final height = min(h, 1 - top);
    if (width <= 0 || height <= 0) {
      return null;
    }
    return PdfBlockRect(
      page: page.toInt(),
      x: left,
      y: top,
      w: width,
      h: height,
    );
  }

  double get area => w * h;

  Rect toRect(Size pageSize) {
    return Rect.fromLTWH(
      x * pageSize.width,
      y * pageSize.height,
      w * pageSize.width,
      h * pageSize.height,
    );
  }

  Map<String, Object?> toJson() => {
    'page': page,
    'x': x,
    'y': y,
    'w': w,
    'h': h,
  };

  @override
  bool operator ==(Object other) {
    return other is PdfBlockRect &&
        other.page == page &&
        other.x == x &&
        other.y == y &&
        other.w == w &&
        other.h == h;
  }

  @override
  int get hashCode => Object.hash(page, x, y, w, h);
}

/// Complete style of a block, as drawn by the server.
@immutable
class PdfBlockStyle {
  const PdfBlockStyle({
    this.font = PdfFont.sans,
    this.size = 10,
    this.bold = false,
    this.italic = false,
    this.color = '#334155',
    this.align = PdfAlign.left,
    this.underline = false,
    this.link = '',
  });

  static const PdfBlockStyle standard = PdfBlockStyle();

  /// Every property that is missing or invalid falls back to [fallback].
  factory PdfBlockStyle.fromJson(
    Object? raw, {
    PdfBlockStyle fallback = standard,
  }) {
    if (raw is! Map) {
      return fallback;
    }
    final size = _finiteNumber(raw['size']);
    final bold = raw['bold'];
    final italic = raw['italic'];
    final color = raw['color'];
    return PdfBlockStyle(
      font: _enumFromWire(PdfFont.values, raw['font']) ?? fallback.font,
      size:
          size != null &&
              size >= _minBlockStyleSize &&
              size <= _maxBlockStyleSize
          ? size
          : fallback.size,
      bold: bold is bool ? bold : fallback.bold,
      italic: italic is bool ? italic : fallback.italic,
      color:
          normalizeBriefColor(color is String ? color : null) ?? fallback.color,
      align: _enumFromWire(PdfAlign.values, raw['align']) ?? fallback.align,
      underline: raw['underline'] is bool
          ? raw['underline'] as bool
          : fallback.underline,
      link: normalizeBriefLink(raw['link']) ?? fallback.link,
    );
  }

  final PdfFont font;
  final double size;
  final bool bold;
  final bool italic;

  /// Lowercase `#rrggbb`.
  final String color;
  final PdfAlign align;
  final bool underline;
  final String link;

  PdfBlockStyle copyWith({
    PdfFont? font,
    double? size,
    bool? bold,
    bool? italic,
    String? color,
    PdfAlign? align,
    bool? underline,
    String? link,
  }) {
    return PdfBlockStyle(
      font: font ?? this.font,
      size: size ?? this.size,
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      color: color ?? this.color,
      align: align ?? this.align,
      underline: underline ?? this.underline,
      link: link ?? this.link,
    );
  }

  Map<String, Object?> toJson() => {
    'font': font.name,
    'size': _wireNumber(size),
    'bold': bold,
    'italic': italic,
    'color': color,
    'align': align.name,
    if (underline) 'underline': underline,
    if (link.isNotEmpty) 'link': link,
  };

  @override
  bool operator ==(Object other) {
    return other is PdfBlockStyle &&
        other.font == font &&
        other.size == size &&
        other.bold == bold &&
        other.italic == italic &&
        other.color == color &&
        other.align == align &&
        other.underline == underline &&
        other.link == link;
  }

  @override
  int get hashCode =>
      Object.hash(font, size, bold, italic, color, align, underline, link);
}

String? normalizeBriefLink(Object? value) {
  if (value is! String) return null;
  if (value.isEmpty) return '';
  final uri = Uri.tryParse(value);
  return uri != null &&
          const {'http', 'https'}.contains(uri.scheme) &&
          uri.host.isNotEmpty
      ? value
      : null;
}

/// Partial style: only the properties that differ from a block's default.
@immutable
class PdfStylePatch {
  const PdfStylePatch({
    this.font,
    this.size,
    this.bold,
    this.italic,
    this.color,
    this.align,
    this.underline,
    this.link,
  });

  static const PdfStylePatch empty = PdfStylePatch();

  /// Unknown keys and values of the wrong type are dropped.
  factory PdfStylePatch.fromJson(Object? raw) {
    if (raw is! Map) {
      return empty;
    }
    final size = _finiteNumber(raw['size']);
    final bold = raw['bold'];
    final italic = raw['italic'];
    final color = raw['color'];
    return PdfStylePatch(
      font: _enumFromWire(PdfFont.values, raw['font']),
      size: size != null && size >= briefMinFontSize && size <= briefMaxFontSize
          ? size
          : null,
      bold: bold is bool ? bold : null,
      italic: italic is bool ? italic : null,
      color: normalizeBriefColor(color is String ? color : null),
      align: _enumFromWire(PdfAlign.values, raw['align']),
      underline: raw['underline'] is bool ? raw['underline'] as bool : null,
      link: normalizeBriefLink(raw['link']),
    );
  }

  final PdfFont? font;
  final double? size;
  final bool? bold;
  final bool? italic;
  final String? color;
  final PdfAlign? align;
  final bool? underline;
  final String? link;

  bool get isEmpty =>
      font == null &&
      size == null &&
      bold == null &&
      italic == null &&
      color == null &&
      align == null &&
      underline == null &&
      link == null;

  /// Properties of [other] win over the ones of this patch.
  PdfStylePatch merge(PdfStylePatch other) {
    return PdfStylePatch(
      font: other.font ?? font,
      size: other.size ?? size,
      bold: other.bold ?? bold,
      italic: other.italic ?? italic,
      color: other.color ?? color,
      align: other.align ?? align,
      underline: other.underline ?? underline,
      link: other.link ?? link,
    );
  }

  /// Keeps only the properties that differ from [defaults]; colours are
  /// compared and stored in their normalised lowercase form.
  PdfStylePatch minimizedAgainst(PdfBlockStyle defaults) {
    final patchSize = size;
    final patchColor = normalizeBriefColor(color) ?? color;
    return PdfStylePatch(
      font: font == defaults.font ? null : font,
      size:
          patchSize == null ||
              (patchSize - defaults.size).abs() < _styleSizeTolerance
          ? null
          : patchSize,
      bold: bold == defaults.bold ? null : bold,
      italic: italic == defaults.italic ? null : italic,
      color:
          patchColor == null ||
              patchColor.toLowerCase() == defaults.color.toLowerCase()
          ? null
          : patchColor,
      align: align == defaults.align ? null : align,
      underline: underline == defaults.underline ? null : underline,
      link: link == defaults.link ? null : link,
    );
  }

  PdfBlockStyle applyTo(PdfBlockStyle base) {
    return base.copyWith(
      font: font,
      size: size,
      bold: bold,
      italic: italic,
      color: color,
      align: align,
      underline: underline,
      link: link,
    );
  }

  Map<String, Object?> toJson() {
    final patchSize = size;
    return {
      if (font != null) 'font': font!.name,
      if (patchSize != null) 'size': _wireNumber(patchSize),
      if (bold != null) 'bold': bold,
      if (italic != null) 'italic': italic,
      if (color != null) 'color': color,
      if (align != null) 'align': align!.name,
      if (underline != null) 'underline': underline,
      if (link != null) 'link': link,
    };
  }

  @override
  bool operator ==(Object other) {
    return other is PdfStylePatch &&
        other.font == font &&
        other.size == size &&
        other.bold == bold &&
        other.italic == italic &&
        other.color == color &&
        other.align == align &&
        other.underline == underline &&
        other.link == link;
  }

  @override
  int get hashCode =>
      Object.hash(font, size, bold, italic, color, align, underline, link);
}

/// One editable/removable block of the rendered document.
@immutable
class PdfBlock {
  PdfBlock({
    required this.id,
    required this.kind,
    required List<PdfBlockRect> rects,
    this.editable = false,
    this.removable = false,
    this.inserted = false,
    this.aiTarget = false,
    String? anchor,
    this.baseText = '',
    String? text,
    this.label = '',
    this.style = PdfBlockStyle.standard,
    PdfBlockStyle? defaultStyle,
    this.lineHeight,
  }) : rects = List.unmodifiable(rects),
       anchor = anchor ?? id,
       text = text ?? baseText,
       defaultStyle = defaultStyle ?? style;

  /// Drops (returns null) blocks with an invalid id, kind or without any
  /// usable rectangle.
  static PdfBlock? tryParse(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final id = raw['id'];
    if (id is! String || !isValidBriefBlockId(id)) {
      return null;
    }
    final kind = raw['kind'];
    if (kind is! String || kind.trim().isEmpty) {
      return null;
    }
    final rawRects = raw['rects'];
    if (rawRects is! List) {
      return null;
    }
    final rects = <PdfBlockRect>[];
    for (final entry in rawRects) {
      final rect = PdfBlockRect.tryParse(entry);
      if (rect != null) {
        rects.add(rect);
      }
    }
    if (rects.isEmpty) {
      return null;
    }
    final rawAnchor = raw['anchor'];
    final rawBaseText = raw['baseText'];
    final rawText = raw['text'];
    final rawLabel = raw['label'];
    final style = PdfBlockStyle.fromJson(raw['style']);
    final defaultStyle = raw['defaultStyle'] is Map
        ? PdfBlockStyle.fromJson(raw['defaultStyle'], fallback: style)
        : style;
    final text = rawText is String ? rawText : null;
    final lineHeight = _finiteNumber(raw['lineHeight']);
    final lineHeightInRange =
        lineHeight != null &&
        lineHeight >= style.size * briefMinLineHeightFactor &&
        lineHeight <= style.size * briefMaxLineHeightFactor;
    return PdfBlock(
      id: id,
      kind: kind,
      rects: rects,
      editable: raw['editable'] == true,
      removable: raw['removable'] == true,
      inserted: raw['inserted'] == true,
      aiTarget: raw['aiTarget'] == true,
      anchor: rawAnchor is String && isValidBriefBlockId(rawAnchor)
          ? rawAnchor
          : null,
      baseText: rawBaseText is String ? rawBaseText : (text ?? ''),
      text: text,
      label: rawLabel is String ? rawLabel : '',
      style: style,
      defaultStyle: defaultStyle,
      lineHeight: lineHeightInRange ? lineHeight : null,
    );
  }

  final String id;
  final String kind;
  final bool editable;
  final bool removable;
  final bool inserted;
  final bool aiTarget;

  /// Id to send as `after` when inserting below this block.
  final String anchor;
  final String baseText;
  final String text;
  final String label;
  final PdfBlockStyle style;
  final PdfBlockStyle defaultStyle;

  /// Distance between baselines in PDF points; only kept when it lies within
  /// 0.8-4.0 times the font size.
  final double? lineHeight;
  final List<PdfBlockRect> rects;

  bool get isFigure => kind == pdfKindFigure;

  bool get isPageBreak => kind == pdfKindPageBreak;

  /// True for blocks whose text can be edited in place.
  bool get isTextBlock => editable && !isFigure && !isPageBreak;

  bool get isInteractive => editable || removable;

  PdfBlockRect get firstRect => rects.first;

  String get displayLabel =>
      label.trim().isNotEmpty ? label.trim() : briefKindLabel(kind);

  /// Line height as a multiple of the font size (null when the server did not
  /// send a usable value).
  double? get lineHeightRatio {
    final value = lineHeight;
    if (value == null || style.size <= 0) {
      return null;
    }
    return value / style.size;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'editable': editable,
    'removable': removable,
    'inserted': inserted,
    'aiTarget': aiTarget,
    'anchor': anchor,
    'baseText': baseText,
    'text': text,
    'style': style.toJson(),
    'defaultStyle': defaultStyle.toJson(),
    'label': label,
    if (lineHeight != null) 'lineHeight': lineHeight,
    'rects': [for (final rect in rects) rect.toJson()],
  };
}

/// A block that was removed through the layout and can be restored.
@immutable
class PdfHiddenBlock {
  const PdfHiddenBlock({
    required this.id,
    this.kind = 'paragraph',
    this.text = '',
    this.label = '',
  });

  static PdfHiddenBlock? tryParse(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final id = raw['id'];
    if (id is! String || !isValidBriefBlockId(id)) {
      return null;
    }
    final kind = raw['kind'];
    final text = raw['text'];
    final label = raw['label'];
    return PdfHiddenBlock(
      id: id,
      kind: kind is String && kind.isNotEmpty ? kind : 'paragraph',
      text: text is String ? text : '',
      label: label is String ? label : '',
    );
  }

  final String id;
  final String kind;
  final String text;
  final String label;

  String get displayLabel =>
      label.trim().isNotEmpty ? label.trim() : briefKindLabel(kind);

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'text': text,
    'label': label,
  };
}

/// Page size in PDF points (1-based page number).
@immutable
class PdfPageInfo {
  const PdfPageInfo({
    required this.page,
    required this.width,
    required this.height,
  });

  static PdfPageInfo? tryParse(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final page = _finiteNumber(raw['page']);
    final width = _finiteNumber(raw['width']);
    final height = _finiteNumber(raw['height']);
    if (page == null || width == null || height == null) {
      return null;
    }
    if (page < 1 || page != page.roundToDouble() || width <= 0 || height <= 0) {
      return null;
    }
    return PdfPageInfo(page: page.toInt(), width: width, height: height);
  }

  final int page;
  final double width;
  final double height;

  Map<String, Object?> toJson() => {
    'page': page,
    'width': width,
    'height': height,
  };
}

/// One rectangle of a block on a page (blocks can span several rectangles).
@immutable
class PdfBlockPlacement {
  const PdfBlockPlacement(this.block, this.rect, this.rectIndex);

  final PdfBlock block;
  final PdfBlockRect rect;
  final int rectIndex;

  bool get isFirst => rectIndex == 0;

  String get key => '${block.id}#$rectIndex';
}

/// Picks the smallest placement under [point] (page pixel coordinates). Rects
/// are inflated by [slop] and have at least [minExtent] size, so thin blocks
/// such as page breaks stay tappable.
PdfBlockPlacement? hitTestPlacements(
  Iterable<PdfBlockPlacement> placements,
  Offset point,
  Size pageSize, {
  double slop = 2,
  double minExtent = 14,
}) {
  PdfBlockPlacement? best;
  var bestArea = double.infinity;
  for (final placement in placements) {
    final rect = placement.rect.toRect(pageSize);
    var area = rect.inflate(slop);
    if (area.width < minExtent) {
      area = Rect.fromCenter(
        center: area.center,
        width: minExtent,
        height: area.height,
      );
    }
    if (area.height < minExtent) {
      area = Rect.fromCenter(
        center: area.center,
        width: area.width,
        height: minExtent,
      );
    }
    if (!area.contains(point)) {
      continue;
    }
    final size = rect.width * rect.height;
    if (size < bestArea) {
      best = placement;
      bestArea = size;
    }
  }
  return best;
}

/// The block map returned next to a preview PDF.
class PdfBlockMap {
  PdfBlockMap({
    List<PdfPageInfo> pages = const [],
    List<PdfBlock> blocks = const [],
    List<PdfHiddenBlock> hidden = const [],
    List<String> warnings = const [],
  }) : pages = List.unmodifiable(pages),
       blocks = List.unmodifiable(blocks),
       hidden = List.unmodifiable(hidden),
       warnings = List.unmodifiable(warnings);

  static final PdfBlockMap empty = PdfBlockMap();

  /// Never throws: anything that is not a map yields [empty], malformed
  /// entries are dropped and duplicate ids keep the first occurrence.
  factory PdfBlockMap.fromJson(Object? raw) {
    if (raw is! Map) {
      return empty;
    }
    final pages = <PdfPageInfo>[];
    final rawPages = raw['pages'];
    if (rawPages is List) {
      for (final entry in rawPages) {
        final page = PdfPageInfo.tryParse(entry);
        if (page != null && pages.every((known) => known.page != page.page)) {
          pages.add(page);
        }
      }
    }
    final blocks = <PdfBlock>[];
    final seenBlocks = <String>{};
    final rawBlocks = raw['blocks'];
    if (rawBlocks is List) {
      for (final entry in rawBlocks) {
        final block = PdfBlock.tryParse(entry);
        if (block != null && seenBlocks.add(block.id)) {
          blocks.add(block);
        }
      }
    }
    final hidden = <PdfHiddenBlock>[];
    final seenHidden = <String>{};
    final rawHidden = raw['hidden'];
    if (rawHidden is List) {
      for (final entry in rawHidden) {
        final item = PdfHiddenBlock.tryParse(entry);
        if (item != null && seenHidden.add(item.id)) {
          hidden.add(item);
        }
      }
    }
    final warnings = <String>[];
    final rawWarnings = raw['warnings'];
    if (rawWarnings is List) {
      for (final entry in rawWarnings) {
        if (entry is String &&
            entry.trim().isNotEmpty &&
            warnings.length < _maxWarnings) {
          final text = entry.trim();
          warnings.add(
            text.length > _maxWarningLength
                ? text.substring(0, _maxWarningLength)
                : text,
          );
        }
      }
    }
    return PdfBlockMap(
      pages: pages,
      blocks: blocks,
      hidden: hidden,
      warnings: warnings,
    );
  }

  final List<PdfPageInfo> pages;
  final List<PdfBlock> blocks;
  final List<PdfHiddenBlock> hidden;
  final List<String> warnings;

  late final Map<String, PdfBlock> byId = {
    for (final block in blocks) block.id: block,
  };

  late final Map<String, PdfHiddenBlock> hiddenById = {
    for (final item in hidden) item.id: item,
  };

  late final Map<int, PdfPageInfo> _pagesByNumber = {
    for (final page in pages) page.page: page,
  };

  late final Map<int, List<PdfBlockPlacement>> _placementsByPage =
      _indexPlacements();

  bool get isEmpty => blocks.isEmpty && hidden.isEmpty && pages.isEmpty;

  PdfPageInfo? pageInfo(int page) => _pagesByNumber[page];

  List<PdfBlockPlacement> placementsOnPage(int page) {
    return _placementsByPage[page] ?? const [];
  }

  /// Hit-tests the interactive blocks of [page]; [accept] can exclude blocks
  /// (for example the ones hidden by the local layout).
  PdfBlockPlacement? hitTest(
    int page,
    Offset point,
    Size pageSize, {
    bool Function(PdfBlock block)? accept,
  }) {
    final candidates = placementsOnPage(page).where(
      (placement) =>
          placement.block.isInteractive &&
          (accept?.call(placement.block) ?? true),
    );
    return hitTestPlacements(candidates, point, pageSize);
  }

  Map<String, Object?> toJson() => {
    'pages': [for (final page in pages) page.toJson()],
    'blocks': [for (final block in blocks) block.toJson()],
    'hidden': [for (final item in hidden) item.toJson()],
    'warnings': List<String>.of(warnings),
  };

  Map<int, List<PdfBlockPlacement>> _indexPlacements() {
    final index = <int, List<PdfBlockPlacement>>{};
    for (final block in blocks) {
      for (var i = 0; i < block.rects.length; i++) {
        final rect = block.rects[i];
        index
            .putIfAbsent(rect.page, () => <PdfBlockPlacement>[])
            .add(PdfBlockPlacement(block, rect, i));
      }
    }
    return index;
  }
}

/// A block created by the user, rendered after the block with id [after].
@immutable
class BriefInsert {
  const BriefInsert({
    required this.id,
    required this.after,
    required this.kind,
    this.text = '',
    this.style = PdfStylePatch.empty,
  });

  static BriefInsert? tryParse(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final id = raw['id'];
    final after = raw['after'];
    final text = raw['text'];
    final kind = _enumFromWire(BriefInsertKind.values, raw['kind']);
    if (id is! String || !isValidBriefBlockId(id)) {
      return null;
    }
    if (after is! String || !isValidBriefBlockId(after) || kind == null) {
      return null;
    }
    return BriefInsert(
      id: id,
      after: after,
      kind: kind,
      text: text is String ? text : '',
      style: PdfStylePatch.fromJson(raw['style']),
    );
  }

  final String id;
  final String after;
  final BriefInsertKind kind;
  final String text;
  final PdfStylePatch style;

  BriefInsert copyWith({String? after, String? text, PdfStylePatch? style}) {
    return BriefInsert(
      id: id,
      after: after ?? this.after,
      kind: kind,
      text: text ?? this.text,
      style: style ?? this.style,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'after': after,
    'kind': kind.name,
    'text': text,
    'style': style.toJson(),
  };

  @override
  bool operator ==(Object other) {
    return other is BriefInsert &&
        other.id == id &&
        other.after == after &&
        other.kind == kind &&
        other.text == text &&
        other.style == style;
  }

  @override
  int get hashCode => Object.hash(id, after, kind, text, style);
}

/// Generates `ins-<uuid-v4>` identifiers for inserted blocks.
String newBriefInsertId([Random? random]) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return 'ins-${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// User edits of the generated document (the `layout` object of the API).
///
/// Instances are immutable: every `with…` helper returns a new layout and
/// leaves this one untouched.
@immutable
class BriefLayout {
  BriefLayout({
    Map<String, String> text = const {},
    Map<String, PdfStylePatch> style = const {},
    List<String> hidden = const [],
    List<BriefInsert> inserts = const [],
  }) : text = Map.unmodifiable(text),
       style = Map.unmodifiable(style),
       hidden = List.unmodifiable(hidden),
       inserts = List.unmodifiable(inserts);

  static final BriefLayout empty = BriefLayout();

  /// Accepts null or any value; malformed entries are dropped.
  factory BriefLayout.fromJson(Object? raw) {
    if (raw is! Map) {
      return empty;
    }
    final text = <String, String>{};
    final rawText = raw['text'];
    if (rawText is Map) {
      for (final entry in rawText.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && isValidBriefBlockId(key) && value is String) {
          text[key] = value;
        }
      }
    }
    final style = <String, PdfStylePatch>{};
    final rawStyle = raw['style'];
    if (rawStyle is Map) {
      for (final entry in rawStyle.entries) {
        final key = entry.key;
        if (key is! String || !isValidBriefBlockId(key)) {
          continue;
        }
        final patch = PdfStylePatch.fromJson(entry.value);
        if (!patch.isEmpty) {
          style[key] = patch;
        }
      }
    }
    final hidden = <String>[];
    final rawHidden = raw['hidden'];
    if (rawHidden is List) {
      for (final entry in rawHidden) {
        if (entry is String &&
            isValidBriefBlockId(entry) &&
            !hidden.contains(entry)) {
          hidden.add(entry);
        }
      }
    }
    final inserts = <BriefInsert>[];
    final rawInserts = raw['inserts'];
    if (rawInserts is List) {
      for (final entry in rawInserts) {
        final insert = BriefInsert.tryParse(entry);
        if (insert != null && inserts.every((known) => known.id != insert.id)) {
          inserts.add(insert);
        }
      }
    }
    return BriefLayout(
      text: text,
      style: style,
      hidden: hidden,
      inserts: inserts,
    );
  }

  final Map<String, String> text;
  final Map<String, PdfStylePatch> style;
  final List<String> hidden;
  final List<BriefInsert> inserts;

  late final Set<String> hiddenIds = hidden.toSet();

  bool get isEmpty =>
      text.isEmpty && style.isEmpty && hidden.isEmpty && inserts.isEmpty;

  bool isHidden(String id) => hiddenIds.contains(id);

  BriefInsert? insertById(String id) {
    for (final insert in inserts) {
      if (insert.id == id) {
        return insert;
      }
    }
    return null;
  }

  /// Text override of [block] stored in this layout, null when there is none.
  String? textOverrideFor(PdfBlock block) {
    return block.inserted ? insertById(block.id)?.text : text[block.id];
  }

  /// Style patch of [block] stored in this layout.
  PdfStylePatch stylePatchFor(PdfBlock block) {
    if (block.inserted) {
      return insertById(block.id)?.style ?? PdfStylePatch.empty;
    }
    return style[block.id] ?? PdfStylePatch.empty;
  }

  /// Exactly the four keys of the API contract.
  Map<String, Object?> toJson() => {
    'text': {for (final entry in text.entries) entry.key: entry.value},
    'style': {
      for (final entry in style.entries) entry.key: entry.value.toJson(),
    },
    'hidden': List<String>.of(hidden),
    'inserts': [for (final insert in inserts) insert.toJson()],
  };

  /// Independent copy that shares no mutable state with this layout.
  BriefLayout copy() {
    return BriefLayout(
      text: Map<String, String>.of(text),
      style: Map<String, PdfStylePatch>.of(style),
      hidden: List<String>.of(hidden),
      inserts: List<BriefInsert>.of(inserts),
    );
  }

  /// Applies a new text to [block]: no override when it equals the base text,
  /// the block is hidden (or the insert removed) when it is empty after trim.
  BriefLayout withText(PdfBlock block, String newText) {
    final normalized = newText.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final blank = normalized.trim().isEmpty;
    if (block.inserted) {
      if (blank) {
        return withoutInsert(block.id);
      }
      return _replaceInsert(
        block.id,
        (insert) => insert.copyWith(text: normalized),
      );
    }
    if (blank) {
      return withHidden(block);
    }
    final nextText = Map<String, String>.of(text);
    if (normalized == block.baseText) {
      nextText.remove(block.id);
    } else {
      nextText[block.id] = normalized;
    }
    return _copyWith(text: nextText);
  }

  /// Merges [patch] into the stored style of [block], keeping only the
  /// properties that differ from the block's default style.
  BriefLayout withStyle(PdfBlock block, PdfStylePatch patch) {
    final merged = stylePatchFor(block)
        .merge(patch)
        .minimizedAgainst(block.defaultStyle);
    return _withStylePatch(block, merged);
  }

  BriefLayout resetStyle(PdfBlock block) =>
      _withStylePatch(block, PdfStylePatch.empty);

  /// Hides a document block; an inserted block is removed instead.
  BriefLayout withHidden(PdfBlock block) {
    if (block.inserted) {
      return withoutInsert(block.id);
    }
    if (hiddenIds.contains(block.id)) {
      return this;
    }
    return _copyWith(hidden: [...hidden, block.id]);
  }

  BriefLayout withRestored(String id) {
    if (!hiddenIds.contains(id)) {
      return this;
    }
    return _copyWith(
      hidden: [
        for (final hiddenId in hidden)
          if (hiddenId != id) hiddenId,
      ],
    );
  }

  /// Removes an insert; inserts anchored to it move to its own anchor so they
  /// are not orphaned.
  BriefLayout withoutInsert(String id) {
    final removed = insertById(id);
    if (removed == null) {
      return this;
    }
    return _copyWith(
      inserts: [
        for (final insert in inserts)
          if (insert.id != id)
            insert.after == id ? insert.copyWith(after: removed.after) : insert,
      ],
    );
  }

  /// Adds a new block below [after]. The new block is placed before inserts
  /// that already follow the same anchor, so it ends up directly below it.
  ({BriefLayout layout, String id}) withInsert({
    required String after,
    required BriefInsertKind kind,
    String? text,
    String? id,
  }) {
    final insertId = id ?? newBriefInsertId();
    final insert = BriefInsert(
      id: insertId,
      after: after,
      kind: kind,
      text: text ?? kind.placeholder,
    );
    final next = List<BriefInsert>.of(inserts);
    final firstSameAnchor = next.indexWhere(
      (existing) => existing.after == after,
    );
    if (firstSameAnchor < 0) {
      next.add(insert);
    } else {
      next.insert(firstSameAnchor, insert);
    }
    return (layout: _copyWith(inserts: next), id: insertId);
  }

  /// Polish messages for everything the server would reject; empty when the
  /// layout is valid.
  List<String> validate() {
    final errors = <String>[];
    void report(String message) {
      if (!errors.contains(message)) {
        errors.add(message);
      }
    }

    if (text.length > briefMaxTextOverrides) {
      report(
        'Zbyt wiele zmienionych tekstów (maks. $briefMaxTextOverrides bloków).',
      );
    }
    for (final entry in text.entries) {
      if (!isValidBriefBlockId(entry.key)) {
        report('Nieprawidłowy identyfikator bloku.');
      }
      if (entry.value.length > briefMaxTextLength) {
        report('Tekst bloku jest za długi (maks. $briefMaxTextLength znaków).');
      }
    }
    if (style.length > briefMaxStyleEntries) {
      report('Zbyt wiele zmian stylu (maks. $briefMaxStyleEntries bloków).');
    }
    for (final entry in style.entries) {
      if (!isValidBriefBlockId(entry.key)) {
        report('Nieprawidłowy identyfikator bloku.');
      }
      _validatePatch(entry.value, report);
    }
    if (hidden.length > briefMaxHiddenBlocks) {
      report('Zbyt wiele usuniętych elementów (maks. $briefMaxHiddenBlocks).');
    }
    for (final id in hidden) {
      if (!isValidBriefBlockId(id)) {
        report('Nieprawidłowy identyfikator bloku.');
      }
    }
    if (inserts.length > briefMaxInserts) {
      report('Zbyt wiele dodanych bloków (maks. $briefMaxInserts).');
    }
    for (final insert in inserts) {
      if (!isValidBriefBlockId(insert.id) ||
          !isValidBriefBlockId(insert.after)) {
        report('Nieprawidłowy identyfikator bloku.');
      }
      if (insert.text.length > briefMaxInsertTextLength) {
        report(
          'Tekst dodanego bloku jest za długi (maks. $briefMaxInsertTextLength znaków).',
        );
      }
      _validatePatch(insert.style, report);
    }
    return errors;
  }

  static void _validatePatch(
    PdfStylePatch patch,
    void Function(String) report,
  ) {
    final size = patch.size;
    if (size != null &&
        (!size.isFinite ||
            size < briefMinFontSize ||
            size > briefMaxFontSize)) {
      report(
        'Rozmiar czcionki musi mieścić się w zakresie '
        '${briefMinFontSize.toInt()}–${briefMaxFontSize.toInt()}.',
      );
    }
    final color = patch.color;
    if (color != null && !isValidBriefColor(color)) {
      report('Kolor musi mieć format #RRGGBB.');
    }
    if (patch.link != null && normalizeBriefLink(patch.link) == null) {
      report('Link musi być poprawnym adresem http:// lub https://.');
    }
  }

  BriefLayout _withStylePatch(PdfBlock block, PdfStylePatch patch) {
    if (block.inserted) {
      final insert = insertById(block.id);
      if (insert == null || insert.style == patch) {
        return this;
      }
      return _replaceInsert(
        block.id,
        (existing) => existing.copyWith(style: patch),
      );
    }
    final nextStyle = Map<String, PdfStylePatch>.of(style);
    if (patch.isEmpty) {
      nextStyle.remove(block.id);
    } else {
      nextStyle[block.id] = patch;
    }
    return _copyWith(style: nextStyle);
  }

  BriefLayout _replaceInsert(
    String id,
    BriefInsert Function(BriefInsert) update,
  ) {
    if (insertById(id) == null) {
      return this;
    }
    return _copyWith(
      inserts: [
        for (final insert in inserts) insert.id == id ? update(insert) : insert,
      ],
    );
  }

  BriefLayout _copyWith({
    Map<String, String>? text,
    Map<String, PdfStylePatch>? style,
    List<String>? hidden,
    List<BriefInsert>? inserts,
  }) {
    return BriefLayout(
      text: text ?? this.text,
      style: style ?? this.style,
      hidden: hidden ?? this.hidden,
      inserts: inserts ?? this.inserts,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is BriefLayout &&
            mapEquals(text, other.text) &&
            mapEquals(style, other.style) &&
            listEquals(hidden, other.hidden) &&
            listEquals(inserts, other.inserts);
  }

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(
      text.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
    Object.hashAllUnordered(
      style.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
    Object.hashAll(hidden),
    Object.hashAll(inserts),
  );
}
