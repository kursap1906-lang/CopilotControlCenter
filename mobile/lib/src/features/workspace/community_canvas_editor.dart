import 'dart:async';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'community_clipboard.dart';
import 'community_video_player.dart';

const communityCanvasWidth = 1000.0;
const communityCanvasDefaultFont = 'Roboto';
const communityCanvasFonts = <String>[
  'Roboto',
  'Playfair Display',
  'Oswald',
  'JetBrains Mono',
  'Pacifico',
];
const communityCanvasFontSizes = <double>[
  12,
  14,
  16,
  18,
  20,
  24,
  28,
  32,
  40,
  48,
  64,
];
const communityCanvasPalette = <String>[
  '#ffffff',
  '#e9eef7',
  '#aebbd0',
  '#ff4d6d',
  '#ff9f43',
  '#ffd166',
  '#06d6a0',
  '#2ec4b6',
  '#4cc9f0',
  '#6f82ee',
  '#a99aff',
  '#f15f86',
];

Color? communityColorFromHex(String? value) {
  if (value == null || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
    return null;
  }
  return Color(int.parse('ff${value.substring(1)}', radix: 16));
}

String? normalizeCommunityLink(String value) {
  var text = value.trim();
  if (text.isEmpty) return null;
  if (!text.contains('://')) text = 'https://$text';
  final uri = Uri.tryParse(text);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      !uri.host.contains('.') ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri.toString();
}

final _plainUrlPattern = RegExp(
  r'''\bhttps?://[^\s<>"'`]+''',
  caseSensitive: false,
);

List<String> communityUrlsInText(String text) => [
  for (final match in _plainUrlPattern.allMatches(text))
    match.group(0)!.replaceFirst(RegExp(r'[),.;:!?\]]+$'), ''),
];

@immutable
class CommunitySpanStyle {
  const CommunitySpanStyle({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.font = communityCanvasDefaultFont,
    this.size = 16,
    this.color,
    this.highlight,
    this.link,
  });

  factory CommunitySpanStyle.fromJson(Map<String, dynamic> json) =>
      CommunitySpanStyle(
        bold: json['bold'] == true,
        italic: json['italic'] == true,
        underline: json['underline'] == true,
        strike: json['strike'] == true,
        font: communityCanvasFonts.contains(json['font'])
            ? json['font'] as String
            : communityCanvasDefaultFont,
        size: json['size'] is num
            ? (json['size'] as num).toDouble().clamp(8, 96).toDouble()
            : 16,
        color: json['color'] is String ? json['color'] as String : null,
        highlight: json['highlight'] is String
            ? json['highlight'] as String
            : null,
        link: json['link'] is String
            ? normalizeCommunityLink(json['link'] as String)
            : null,
      );

  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;
  final String font;
  final double size;
  final String? color;
  final String? highlight;
  final String? link;

  CommunitySpanStyle copyWith({
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strike,
    String? font,
    double? size,
    String? color,
    bool clearColor = false,
    String? highlight,
    bool clearHighlight = false,
    String? link,
    bool clearLink = false,
  }) => CommunitySpanStyle(
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    underline: underline ?? this.underline,
    strike: strike ?? this.strike,
    font: font ?? this.font,
    size: size ?? this.size,
    color: clearColor ? null : color ?? this.color,
    highlight: clearHighlight ? null : highlight ?? this.highlight,
    link: clearLink ? null : link ?? this.link,
  );

  Map<String, dynamic> toJson(String text) => {
    'text': text,
    if (bold) 'bold': true,
    if (italic) 'italic': true,
    if (underline) 'underline': true,
    if (strike) 'strike': true,
    if (font != communityCanvasDefaultFont) 'font': font,
    if (size != 16) 'size': size,
    if (color != null) 'color': color,
    if (highlight != null) 'highlight': highlight,
    if (link != null) 'link': link,
  };

  TextStyle toTextStyle({double scale = 1}) {
    final decorations = [
      if (underline || link != null) TextDecoration.underline,
      if (strike) TextDecoration.lineThrough,
    ];
    return TextStyle(
      fontFamily: font,
      fontSize: size * scale,
      height: 1.35,
      fontWeight: bold ? FontWeight.w800 : FontWeight.w400,
      fontVariations: [FontVariation.weight(bold ? 800 : 400)],
      fontStyle: italic ? FontStyle.italic : FontStyle.normal,
      color:
          communityColorFromHex(color) ??
          (link != null ? const Color(0xff7cc4ff) : const Color(0xffe9eef7)),
      backgroundColor: communityColorFromHex(highlight),
      decoration: decorations.isEmpty
          ? TextDecoration.none
          : TextDecoration.combine(decorations),
      decorationColor: communityColorFromHex(color) ?? const Color(0xff7cc4ff),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CommunitySpanStyle &&
      other.bold == bold &&
      other.italic == italic &&
      other.underline == underline &&
      other.strike == strike &&
      other.font == font &&
      other.size == size &&
      other.color == color &&
      other.highlight == highlight &&
      other.link == link;

  @override
  int get hashCode => Object.hash(
    bold,
    italic,
    underline,
    strike,
    font,
    size,
    color,
    highlight,
    link,
  );
}

class CommunityRichTextController extends TextEditingController {
  CommunityRichTextController({List<Map<String, dynamic>> spans = const []}) {
    loadSpans(spans);
    addListener(_syncStyles);
    addListener(_trackSelection);
  }

  String _observedText = '';
  // Mobile text fields drop the selection (offset -1) when focus moves to the
  // toolbar or a dropdown route, so formatting uses the last real selection.
  TextSelection? _pinned;
  List<CommunitySpanStyle> _styles = [];
  CommunitySpanStyle typingStyle = const CommunitySpanStyle();
  bool _typingStylePending = false;

  void loadSpans(List<Map<String, dynamic>> spans) {
    final buffer = StringBuffer();
    final styles = <CommunitySpanStyle>[];
    for (final span in spans) {
      final text = span['text'] is String ? span['text'] as String : '';
      buffer.write(text);
      styles.addAll(
        List.filled(text.length, CommunitySpanStyle.fromJson(span)),
      );
    }
    _styles = styles;
    _observedText = buffer.toString();
    value = TextEditingValue(
      text: _observedText,
      selection: TextSelection.collapsed(offset: _observedText.length),
    );
  }

  List<Map<String, dynamic>> toSpans() {
    final result = <Map<String, dynamic>>[];
    var start = 0;
    while (start < text.length) {
      final style = _styleAt(start);
      var end = start + 1;
      while (end < text.length && _styleAt(end) == style) {
        end++;
      }
      result.add(style.toJson(text.substring(start, end)));
      start = end;
    }
    return result;
  }

  CommunitySpanStyle _styleAt(int index) =>
      index < _styles.length ? _styles[index] : typingStyle;

  CommunitySpanStyle get activeStyle {
    final range = selectionRange;
    if (range != null) return _styleAt(range.$1);
    if (_typingStylePending) return typingStyle;
    final offset = selection.isValid ? selection.baseOffset : text.length;
    if (offset > 0 && offset <= _styles.length) return _styles[offset - 1];
    return typingStyle;
  }

  void _trackSelection() {
    final current = value.selection;
    if (!current.isValid) return;
    _pinned = current.isCollapsed ? null : current;
  }

  (int, int)? get selectionRange {
    var current = value.selection;
    if (!current.isValid && _pinned != null) current = _pinned!;
    if (!current.isValid || current.isCollapsed) return null;
    final start = current.start.clamp(0, text.length);
    final end = current.end.clamp(0, text.length);
    return start == end ? null : (start, end);
  }

  bool get hasSelection => selectionRange != null;

  String? get selectedText {
    final range = selectionRange;
    return range == null ? null : text.substring(range.$1, range.$2);
  }

  void apply(CommunitySpanStyle Function(CommunitySpanStyle style) change) {
    final range = selectionRange;
    if (range == null) {
      typingStyle = change(activeStyle);
      _typingStylePending = true;
      notifyListeners();
      return;
    }
    if (_styles.length != text.length) {
      _styles = List.filled(text.length, typingStyle);
    }
    for (var index = range.$1; index < range.$2; index++) {
      _styles[index] = change(_styles[index]);
    }
    notifyListeners();
  }

  void toggle(
    bool Function(CommunitySpanStyle style) isEnabled,
    CommunitySpanStyle Function(CommunitySpanStyle style, bool enabled) change,
  ) {
    final range = selectionRange;
    final styles = range == null
        ? [activeStyle]
        : [for (var i = range.$1; i < range.$2; i++) _styleAt(i)];
    final enable = !styles.every(isEnabled);
    apply((style) => change(style, enable));
  }

  void insertLink(String label, String url) {
    final current = selection.isValid
        ? selection
        : _pinned ?? TextSelection.collapsed(offset: text.length);
    final start = current.start.clamp(0, text.length);
    final end = current.end.clamp(start, text.length);
    final base = activeStyle.copyWith(link: url);
    final nextText = text.replaceRange(start, end, label);
    final nextStyles = [
      ..._styles.take(start),
      ...List.filled(label.length, base),
      ..._styles.skip(end),
    ];
    _styles = nextStyles;
    _observedText = nextText;
    value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + label.length),
    );
  }

  void _syncStyles() {
    final updated = text;
    if (updated == _observedText) return;
    var prefix = 0;
    while (prefix < _observedText.length &&
        prefix < updated.length &&
        _observedText.codeUnitAt(prefix) == updated.codeUnitAt(prefix)) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < _observedText.length - prefix &&
        suffix < updated.length - prefix &&
        _observedText.codeUnitAt(_observedText.length - suffix - 1) ==
            updated.codeUnitAt(updated.length - suffix - 1)) {
      suffix++;
    }
    final inserted = updated.length - prefix - suffix;
    final inherited = _typingStylePending
        ? typingStyle
        : prefix > 0 && prefix - 1 < _styles.length
        ? _styles[prefix - 1].copyWith(clearLink: true)
        : typingStyle;
    final next = [
      ..._styles.take(prefix),
      ...List.filled(inserted, inherited),
      if (suffix > 0) ..._styles.skip(_styles.length - suffix),
    ];
    _styles = next.length == updated.length
        ? next
        : List.filled(updated.length, typingStyle);
    _observedText = updated;
    _typingStylePending = false;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final spans = <TextSpan>[];
    for (final span in toSpans()) {
      spans.add(
        TextSpan(
          text: span['text'] as String,
          style: CommunitySpanStyle.fromJson(span).toTextStyle(),
        ),
      );
    }
    return TextSpan(style: style, children: spans);
  }
}

enum CommunityBlockType { text, image, gif, video }

class CommunityCanvasBlock {
  CommunityCanvasBlock({
    required this.id,
    required this.type,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.z = 0,
    this.align = TextAlign.left,
    this.background,
    this.mediaId,
    this.url,
    this.caption = '',
    this.link,
    this.fit = BoxFit.cover,
    this.filename,
    List<Map<String, dynamic>> spans = const [],
  }) : controller = type == CommunityBlockType.text
           ? CommunityRichTextController(spans: spans)
           : null;

  factory CommunityCanvasBlock.fromJson(Map<String, dynamic> json) {
    final type = CommunityBlockType.values.firstWhere(
      (value) => value.name == json['type'],
      orElse: () => CommunityBlockType.text,
    );
    double read(String key, double fallback) =>
        json[key] is num ? (json[key] as num).toDouble() : fallback;
    return CommunityCanvasBlock(
      id:
          json['id'] as String? ??
          'block-${DateTime.now().microsecondsSinceEpoch}',
      type: type,
      x: read('x', 0),
      y: read('y', 0),
      width: read('width', 400),
      height: read('height', 200),
      z: json['z'] is int ? json['z'] as int : 0,
      align: switch (json['align']) {
        'center' => TextAlign.center,
        'right' => TextAlign.right,
        'justify' => TextAlign.justify,
        _ => TextAlign.left,
      },
      background: json['background'] as String?,
      mediaId: json['mediaId'] as String?,
      url: json['url'] as String?,
      caption: json['caption'] as String? ?? '',
      link: json['link'] as String?,
      fit: json['fit'] == 'contain' ? BoxFit.contain : BoxFit.cover,
      spans: [
        for (final span in (json['spans'] as List? ?? const []))
          if (span is Map) Map<String, dynamic>.from(span),
      ],
    );
  }

  final String id;
  final CommunityBlockType type;
  double x;
  double y;
  double width;
  double height;
  int z;
  TextAlign align;
  String? background;
  String? mediaId;
  String? url;
  String caption;
  String? link;
  BoxFit fit;
  String? filename;
  final CommunityRichTextController? controller;

  bool get isText => type == CommunityBlockType.text;

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.name,
    'x': _round(x),
    'y': _round(y),
    'width': _round(width),
    'height': _round(height),
    'z': z,
    if (isText) ...{
      'align': switch (align) {
        TextAlign.center => 'center',
        TextAlign.right => 'right',
        TextAlign.justify => 'justify',
        _ => 'left',
      },
      if (background != null) 'background': background,
      'spans': controller!.toSpans(),
    } else ...{
      if (mediaId != null) 'mediaId': mediaId,
      if (mediaId == null && url != null) 'url': url,
      if (caption.trim().isNotEmpty) 'caption': caption.trim(),
      if (link != null) 'link': link,
      'fit': fit == BoxFit.contain ? 'contain' : 'cover',
    },
  };

  void dispose() => controller?.dispose();
}

double _round(double value) => (value * 10).roundToDouble() / 10;

class CommunityCanvasDocument extends ChangeNotifier {
  CommunityCanvasDocument({
    List<CommunityCanvasBlock>? blocks,
    this.height = 700,
  }) : blocks =
           blocks ??
           [
             CommunityCanvasBlock(
               id: 'text-intro',
               type: CommunityBlockType.text,
               x: 40,
               y: 40,
               width: 920,
               height: 220,
             ),
           ];

  factory CommunityCanvasDocument.fromJson(Map<String, dynamic> json) {
    final blocks = [
      for (final block in (json['blocks'] as List? ?? const []))
        if (block is Map)
          CommunityCanvasBlock.fromJson(Map<String, dynamic>.from(block)),
    ];
    return CommunityCanvasDocument(
      blocks: blocks.isEmpty ? null : blocks,
      height: json['canvasHeight'] is num
          ? (json['canvasHeight'] as num).toDouble()
          : 700,
    );
  }

  final List<CommunityCanvasBlock> blocks;
  double height;
  int _sequence = 0;

  String nextId(String prefix) =>
      '$prefix-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}-${_sequence++}';

  List<CommunityCanvasBlock> get ordered =>
      [...blocks]..sort((a, b) => a.z.compareTo(b.z));

  int get topLayer =>
      blocks.fold(0, (value, block) => math.max(value, block.z));

  void changed() => notifyListeners();

  void add(CommunityCanvasBlock block) {
    block.z = topLayer + 1;
    blocks.add(block);
    fitHeight();
    notifyListeners();
  }

  void remove(CommunityCanvasBlock block) {
    blocks.remove(block);
    block.dispose();
    notifyListeners();
  }

  double nextFreeY() => blocks.fold(
    40,
    (value, block) => math.max(value, block.y + block.height + 24),
  );

  void fitHeight() {
    final needed = blocks.fold<double>(
      200,
      (value, block) => math.max(value, block.y + block.height + 40),
    );
    if (needed > height) height = math.min(needed, 20000);
  }

  String get plainText => blocks
      .where((block) => block.isText)
      .map((block) => block.controller!.text.trim())
      .where((text) => text.isNotEmpty)
      .join('\n\n');

  bool get isEmpty =>
      plainText.isEmpty && blocks.every((block) => block.isText);

  List<String> get links => [
    for (final block in blocks)
      if (block.isText) ...[
        for (final span in block.controller!.toSpans()) ...[
          if (span['link'] is String) span['link'] as String,
          ...communityUrlsInText(span['text'] as String),
        ],
      ] else ...[
        if (block.mediaId == null && block.url != null) block.url!,
        if (block.link != null) block.link!,
      ],
  ];

  List<String> get mediaIds => [
    for (final block in blocks)
      if (block.mediaId != null) block.mediaId!,
  ];

  Map<String, dynamic> toJson() {
    fitHeight();
    return {
      'version': 1,
      'canvasWidth': communityCanvasWidth.toInt(),
      'canvasHeight': _round(height),
      'blocks': [for (final block in ordered) block.toJson()],
    };
  }

  @override
  void dispose() {
    for (final block in blocks) {
      block.dispose();
    }
    super.dispose();
  }
}

typedef CommunityMediaUploader = Future<CommunityUploadedMedia?> Function(
  CommunityBlockType type,
);
typedef CommunityPastedMediaUploader = Future<CommunityUploadedMedia?> Function(
  CommunityPastedImage image,
);
typedef CommunityMediaUrlResolver = String Function(String mediaId);

class CommunityUploadedMedia {
  const CommunityUploadedMedia({
    required this.id,
    required this.filename,
    this.aspectRatio,
  });

  final String id;
  final String filename;
  final double? aspectRatio;
}

class CommunityCanvasEditor extends StatefulWidget {
  const CommunityCanvasEditor({
    required this.document,
    required this.mediaUrl,
    this.onUpload,
    this.onUploadPasted,
    this.clipboardImages,
    this.onOpenLink,
    super.key,
  });

  final CommunityCanvasDocument document;
  final CommunityMediaUrlResolver mediaUrl;
  final CommunityMediaUploader? onUpload;
  final CommunityPastedMediaUploader? onUploadPasted;
  final CommunityClipboardImages? clipboardImages;
  final ValueChanged<String>? onOpenLink;

  @override
  State<CommunityCanvasEditor> createState() => _CommunityCanvasEditorState();
}

class _CommunityCanvasEditorState extends State<CommunityCanvasEditor> {
  CommunityCanvasBlock? _selected;
  bool _snap = true;
  bool _uploading = false;
  final Map<String, FocusNode> _focusNodes = {};
  final _canvasFocus = FocusNode(debugLabel: 'community-canvas');
  late final CommunityClipboardImages _clipboard =
      widget.clipboardImages ?? platformCommunityClipboardImages();
  VoidCallback? _removePasteListener;
  bool _dropHover = false;
  static const _maxDroppedFiles = 10;
  Offset? _moveOrigin;
  CommunityCanvasBlock? _swapTarget;

  CommunityCanvasDocument get _document => widget.document;

  @override
  void initState() {
    super.initState();
    _removePasteListener = _clipboard.listen(_onPaste);
    _document.addListener(_refresh);
    _selected = _document.blocks.firstWhere(
      (block) => block.isText,
      orElse: () => _document.blocks.first,
    );
    for (final block in _document.blocks) {
      block.controller?.addListener(_refresh);
    }
  }

  @override
  void dispose() {
    _removePasteListener?.call();
    _document.removeListener(_refresh);
    for (final block in _document.blocks) {
      block.controller?.removeListener(_refresh);
    }
    for (final node in _focusNodes.values) {
      node.dispose();
    }
    _canvasFocus.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  double _snapValue(double value) =>
      _snap ? (value / 10).roundToDouble() * 10 : value;

  CommunityRichTextController? get _text =>
      _selected?.isText == true ? _selected!.controller : null;

  FocusNode _focusFor(CommunityCanvasBlock block) =>
      _focusNodes.putIfAbsent(block.id, FocusNode.new);

  void _select(CommunityCanvasBlock block) {
    if (!block.isText) _canvasFocus.requestFocus();
    if (_selected == block) return;
    setState(() => _selected = block);
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _addText() {
    final block = CommunityCanvasBlock(
      id: _document.nextId('text'),
      type: CommunityBlockType.text,
      x: 40,
      y: _document.nextFreeY(),
      width: 920,
      height: 160,
    );
    block.controller!.addListener(_refresh);
    _document.add(block);
    setState(() => _selected = block);
  }

  Future<void> _addMedia(
    CommunityBlockType type, {
    required bool upload,
  }) async {
    String? mediaId;
    String? url;
    String? filename;
    double? aspect;
    if (upload) {
      if (widget.onUpload == null) return;
      setState(() => _uploading = true);
      try {
        final media = await widget.onUpload!(type);
        if (media == null) return;
        mediaId = media.id;
        filename = media.filename;
        aspect = media.aspectRatio;
      } on Exception catch (error) {
        _showMessage('Nie udało się przesłać pliku: $error');
        return;
      } finally {
        if (mounted) setState(() => _uploading = false);
      }
    } else {
      url = await _askForUrl(
        title: switch (type) {
          CommunityBlockType.video => 'Wideo z linku',
          CommunityBlockType.gif => 'GIF z linku',
          _ => 'Obraz z linku',
        },
        hint: switch (type) {
          CommunityBlockType.video => 'https://youtube.com/watch?v=…',
          _ => 'https://…/obraz.png',
        },
        httpsOnly: true,
      );
      if (url == null) return;
    }
    if (!mounted) return;
    _placeMedia(
      type,
      mediaId: mediaId,
      url: url,
      filename: filename,
      aspect: aspect,
    );
  }

  void _onPaste(Future<CommunityPastedImage> image) {
    // The listener is document-wide; ignore pastes aimed at a dialog on top.
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    _insertPasted(image);
  }

  Future<void> _insertPasted(FutureOr<CommunityPastedImage> pending) =>
      _insertFiles([pending]);

  /// Uploads pasted or dropped files one by one and places them on the
  /// canvas, centred on [at] (canvas coordinates) when given.
  Future<void> _insertFiles(
    List<FutureOr<CommunityPastedImage?>> pending, {
    Offset? at,
  }) async {
    final upload = widget.onUploadPasted;
    if (upload == null) {
      _showMessage('Dodawanie plików wymaga połączenia z serwerem CCC.');
      return;
    }
    if (_uploading) {
      _showMessage('Poczekaj na zakończenie przesyłania poprzedniego pliku.');
      return;
    }
    setState(() => _uploading = true);
    var offset = 0.0;
    try {
      for (final item in pending) {
        final CommunityPastedImage? file;
        try {
          file = await item;
        } on Object catch (error) {
          _showMessage('Nie udało się odczytać pliku: $error');
          continue;
        }
        if (file == null) continue;
        try {
          final media = await upload(file);
          if (media == null || !mounted) continue;
          _placeMedia(
            file.isVideo
                ? CommunityBlockType.video
                : file.isGif
                ? CommunityBlockType.gif
                : CommunityBlockType.image,
            mediaId: media.id,
            filename: media.filename,
            aspect: media.aspectRatio,
            at: at == null ? null : at + Offset(offset, offset),
          );
          offset += 30;
        } on Exception catch (error) {
          _showMessage('Nie udało się przesłać ${file.name}: $error');
        }
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _onDrop(DropDoneDetails details, double scale) async {
    setState(() => _dropHover = false);
    final files = details.files.take(_maxDroppedFiles).toList();
    if (details.files.length > _maxDroppedFiles) {
      _showMessage('Naraz można upuścić maksymalnie $_maxDroppedFiles plików.');
    }
    final rejected = <String>[];
    Future<CommunityPastedImage?> read(DropItem file) async {
      final bytes = await file.readAsBytes();
      final mimeType = communityMediaMimeType(file.name, bytes);
      if (mimeType == null) {
        rejected.add(file.name);
        return null;
      }
      final extension = communityDroppedMediaExtensions[mimeType]!;
      final base = file.name.contains('.')
          ? file.name.substring(0, file.name.lastIndexOf('.'))
          : file.name;
      return CommunityPastedImage(
        mimeType: mimeType,
        bytes: bytes,
        name: '${base.isEmpty ? 'plik' : base}.$extension',
      );
    }

    await _insertFiles([
      for (final file in files) read(file),
    ], at: details.localPosition / scale);
    if (rejected.isNotEmpty && mounted) {
      _showMessage(
        'Pominięto nieobsługiwane pliki: ${rejected.join(', ')}. '
        'Do opisu można upuścić obrazy (PNG, JPG, GIF, WebP) i wideo (MP4, WebM).',
      );
    }
  }

  Future<void> _pasteFromClipboard() async {
    CommunityPastedImage? image;
    try {
      image = await _clipboard.read();
    } on Object {
      image = null;
    }
    if (image != null) {
      await _insertPasted(image);
      return;
    }
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    final url = text == null ? null : normalizeCommunityLink(text.trim());
    if (!mounted) return;
    if (url != null && url.startsWith('https://')) {
      _placeMedia(
        url.toLowerCase().split('?').first.endsWith('.gif')
            ? CommunityBlockType.gif
            : CommunityBlockType.image,
        url: url,
      );
      return;
    }
    _showMessage(
      'Schowek nie zawiera obrazu. Skopiuj obraz i naciśnij Ctrl+V '
      '(Cmd+V) nad edytorem opisu.',
    );
  }

  void _placeMedia(
    CommunityBlockType type, {
    String? mediaId,
    String? url,
    String? filename,
    double? aspect,
    Offset? at,
  }) {
    const width = 460.0;
    final height = type == CommunityBlockType.video
        ? width * 9 / 16
        : aspect != null && aspect > 0
        ? (width / aspect).clamp(80, 900).toDouble()
        : 300.0;
    final block = CommunityCanvasBlock(
      id: _document.nextId(type.name),
      type: type,
      x: at == null
          ? 270
          : _snapValue(
              (at.dx - width / 2).clamp(0, communityCanvasWidth - width),
            ),
      y: at == null
          ? _document.nextFreeY()
          : _snapValue(math.max(0, at.dy - height / 2)),
      width: width,
      height: height,
      mediaId: mediaId,
      url: url,
      filename: filename,
    );
    _document.add(block);
    setState(() => _selected = block);
  }

  Future<String?> _askForUrl({
    required String title,
    required String hint,
    bool httpsOnly = false,
  }) async {
    final controller = TextEditingController();
    String? error;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 420,
            child: TextField(
              key: const ValueKey('community-canvas-url-field'),
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(
                hintText: hint,
                errorText: error,
                prefixIcon: const Icon(Icons.link),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              key: const ValueKey('community-canvas-url-confirm'),
              onPressed: () {
                final value = normalizeCommunityLink(controller.text);
                if (value == null ||
                    (httpsOnly && !value.startsWith('https://'))) {
                  setDialogState(
                    () => error = httpsOnly
                        ? 'Podaj poprawny link HTTPS.'
                        : 'Podaj poprawny link http(s).',
                  );
                  return;
                }
                Navigator.pop(context, value);
              },
              child: const Text('Dodaj'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _linkSelection() async {
    final text = _text;
    if (text == null) return;
    if (!text.hasSelection) {
      await _insertLink();
      return;
    }
    final url = await _askForUrl(
      title: 'Zamień zaznaczenie w link',
      hint: 'https://twoja-strona.pl',
    );
    if (url == null) return;
    text.apply((style) => style.copyWith(link: url));
  }

  Future<void> _insertLink() async {
    final text = _text;
    if (text == null) return;
    final labelController = TextEditingController();
    final urlController = TextEditingController();
    String? error;
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Wstaw tekst z linkiem'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  key: const ValueKey('community-link-label'),
                  controller: labelController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Wyświetlany tekst',
                    hintText: 'np. Zagraj w demo',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('community-link-url'),
                  controller: urlController,
                  decoration: InputDecoration(
                    labelText: 'Adres',
                    hintText: 'https://…',
                    errorText: error,
                  ),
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
              key: const ValueKey('community-link-confirm'),
              onPressed: () {
                final url = normalizeCommunityLink(urlController.text);
                if (url == null) {
                  setDialogState(() => error = 'Podaj poprawny link.');
                  return;
                }
                final label = labelController.text.trim();
                Navigator.pop(context, (label.isEmpty ? url : label, url));
              },
              child: const Text('Wstaw'),
            ),
          ],
        ),
      ),
    );
    labelController.dispose();
    urlController.dispose();
    if (result != null) text.insertLink(result.$1, result.$2);
  }

  void _bringForward(CommunityCanvasBlock block) {
    block.z = _document.topLayer + 1;
    _document.changed();
  }

  void _sendBackward(CommunityCanvasBlock block) {
    final lowest = _document.blocks.fold(
      block.z,
      (value, item) => math.min(value, item.z),
    );
    block.z = lowest - 1 < 0 ? 0 : lowest - 1;
    if (block.z == 0) {
      for (final item in _document.blocks) {
        if (item != block) item.z += 1;
      }
    }
    _document.changed();
  }

  void _delete(CommunityCanvasBlock block) {
    if (_document.blocks.length == 1) {
      _showMessage('Opis musi zawierać co najmniej jeden element.');
      return;
    }
    block.controller?.removeListener(_refresh);
    _focusNodes.remove(block.id)?.dispose();
    _document.remove(block);
    setState(() => _selected = _document.blocks.first);
  }

  void _move(CommunityCanvasBlock block, Offset delta, double scale) {
    block.x = (block.x + delta.dx / scale)
        .clamp(0, communityCanvasWidth - block.width)
        .toDouble();
    block.y = math.max(0, block.y + delta.dy / scale);
    final center = Offset(
      block.x + block.width / 2,
      block.y + block.height / 2,
    );
    _swapTarget = _moveOrigin == null
        ? null
        : _document.ordered.reversed
              .where(
                (other) =>
                    other != block &&
                    Rect.fromLTWH(
                      other.x,
                      other.y,
                      other.width,
                      other.height,
                    ).contains(center),
              )
              .firstOrNull;
    _document.fitHeight();
    _document.changed();
  }

  void _beginMove(CommunityCanvasBlock block) {
    _select(block);
    FocusScope.of(context).unfocus();
    _moveOrigin = Offset(block.x, block.y);
    _swapTarget = null;
  }

  void _finishMove(CommunityCanvasBlock block, {bool cancel = false}) {
    final origin = _moveOrigin;
    final target = _swapTarget;
    _moveOrigin = null;
    _swapTarget = null;
    if (origin != null && cancel) {
      block.x = origin.dx;
      block.y = origin.dy;
    } else if (origin != null && target != null) {
      block.x = target.x
          .clamp(0, communityCanvasWidth - block.width)
          .toDouble();
      block.y = target.y;
      target.x = origin.dx
          .clamp(0, communityCanvasWidth - target.width)
          .toDouble();
      target.y = origin.dy;
    }
    _settle(block);
  }

  Future<void> _showPreview() async {
    FocusScope.of(context).unfocus();
    final document = _document.toJson();
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        key: const ValueKey('community-presentation-preview'),
        insetPadding: const EdgeInsets.all(16),
        child: SizedBox(
          width: 1000,
          height: MediaQuery.sizeOf(context).height * .85,
          child: Column(
            children: [
              ListTile(
                title: const Text('Podgląd prezentacji'),
                trailing: IconButton(
                  tooltip: 'Zamknij podgląd',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  child: CommunityCanvasView(
                    document: document,
                    mediaUrl: widget.mediaUrl,
                    onOpenLink: widget.onOpenLink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _resize(CommunityCanvasBlock block, Offset delta, double scale) {
    block.width = (block.width + delta.dx / scale)
        .clamp(60, communityCanvasWidth - block.x)
        .toDouble();
    block.height = math.max(40, block.height + delta.dy / scale);
    _document.fitHeight();
    _document.changed();
  }

  void _settle(CommunityCanvasBlock block) {
    block.x = _snapValue(block.x)
        .clamp(0, communityCanvasWidth - 60)
        .toDouble();
    block.y = _snapValue(block.y);
    block.width = _snapValue(block.width)
        .clamp(60, communityCanvasWidth - block.x)
        .toDouble();
    block.height = math.max(40, _snapValue(block.height));
    _document.fitHeight();
    _document.changed();
  }

  KeyEventResult _nudge(FocusNode node, KeyEvent event) {
    final block = _selected;
    if (block == null ||
        block.isText ||
        (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final step = HardwareKeyboard.instance.isShiftPressed ? 10.0 : 1.0;
    final delta = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => Offset(-step, 0),
      LogicalKeyboardKey.arrowRight => Offset(step, 0),
      LogicalKeyboardKey.arrowUp => Offset(0, -step),
      LogicalKeyboardKey.arrowDown => Offset(0, step),
      _ => null,
    };
    if (delta == null) return KeyEventResult.ignored;
    _move(block, delta, 1);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: Alignment.centerRight,
        child: OutlinedButton.icon(
          key: const ValueKey('community-preview-button'),
          onPressed: _showPreview,
          icon: const Icon(Icons.visibility_outlined),
          label: const Text('Podgląd prezentacji'),
        ),
      ),
      const SizedBox(height: 8),
      TextFieldTapRegion(child: _toolbar()),
      const SizedBox(height: 10),
      LayoutBuilder(
        builder: (context, constraints) {
          final scale = constraints.maxWidth / communityCanvasWidth;
          return DropTarget(
            enable: widget.onUploadPasted != null,
            onDragEntered: (_) => setState(() => _dropHover = true),
            onDragExited: (_) => setState(() => _dropHover = false),
            onDragDone: (details) => _onDrop(details, scale),
            child: Focus(
              focusNode: _canvasFocus,
              onKeyEvent: _nudge,
              child: Container(
                key: const ValueKey('community-canvas'),
                height: _document.height * scale,
                decoration: BoxDecoration(
                  color: const Color(0xff0f1828),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xff35445c)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    if (_snap)
                      Positioned.fill(
                        child: CustomPaint(painter: _GridPainter(scale * 20)),
                      ),
                    for (final block in _document.ordered)
                      _positioned(block, scale),
                    if (_dropHover)
                      const Positioned.fill(child: _DropOverlay()),
                  ],
                ),
              ),
            ),
          );
        },
      ),
      const SizedBox(height: 8),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TextButton.icon(
            onPressed: () {
              _document.height += 200;
              _document.changed();
            },
            icon: const Icon(Icons.expand, size: 18),
            label: const Text('Wydłuż płótno'),
          ),
          TextButton.icon(
            onPressed: _document.height <= 400
                ? null
                : () {
                    final minimum = _document.blocks.fold<double>(
                      200,
                      (value, block) =>
                          math.max(value, block.y + block.height + 20),
                    );
                    _document.height = math.max(
                      minimum,
                      _document.height - 200,
                    );
                    _document.changed();
                  },
            icon: const Icon(Icons.compress, size: 18),
            label: const Text('Skróć'),
          ),
          const Text(
            'Przesuwaj uchwytem ze strzałkami. Upuść na środku innego kafelka, aby zamienić je miejscami. Rozmiar zmienisz dużym uchwytem w prawym dolnym rogu.',
            style: TextStyle(color: Color(0xff8ea6c8), fontSize: 11),
          ),
        ],
      ),
      if (_selected != null) ...[
        const SizedBox(height: 8),
        _inspector(_selected!),
      ],
    ],
  );

  Widget _positioned(CommunityCanvasBlock block, double scale) {
    final selected = block == _selected;
    return Positioned(
      key: ValueKey('community-block-${block.id}'),
      left: block.x * scale,
      top: block.y * scale,
      width: block.width * scale,
      height: block.height * scale,
      child: GestureDetector(
        dragStartBehavior: DragStartBehavior.down,
        behavior: HitTestBehavior.translucent,
        onTapDown: (_) => _select(block),
        onPanStart: block.isText ? null : (_) => _beginMove(block),
        onPanUpdate: block.isText
            ? null
            : (details) => _move(block, details.delta, scale),
        onPanEnd: block.isText ? null : (_) => _finishMove(block),
        onPanCancel: block.isText
            ? null
            : () => _finishMove(block, cancel: true),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: block.isText
                      ? communityColorFromHex(block.background)
                      : null,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: block == _swapTarget
                        ? const Color(0xff06d6a0)
                        : selected
                        ? const Color(0xffa99aff)
                        : const Color(0x3335445c),
                    width: selected ? 2 : 1,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: block.isText
                      ? _textEditor(block, scale)
                      : CommunityMediaView(
                          block: block,
                          mediaUrl: widget.mediaUrl,
                          editing: true,
                        ),
                ),
              ),
            ),
            Positioned(
              right: math.min(48, math.max(0, block.width * scale - 44)),
              top: 0,
              child: Tooltip(
                message: 'Przesuń kafelek / zamień miejscami',
                child: GestureDetector(
                  dragStartBehavior: DragStartBehavior.down,
                  key: ValueKey('community-block-move-${block.id}'),
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => _beginMove(block),
                  onPanUpdate: (details) => _move(block, details.delta, scale),
                  onPanEnd: (_) => _finishMove(block),
                  onPanCancel: () => _finishMove(block, cancel: true),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.move,
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: const Color(0xffa99aff),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(
                        Icons.open_with,
                        size: 24,
                        color: Color(0xff101826),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (selected)
              Positioned(
                right: 0,
                bottom: 0,
                child: Tooltip(
                  message: 'Zmień rozmiar kafelka',
                  child: GestureDetector(
                    dragStartBehavior: DragStartBehavior.down,
                    key: ValueKey('community-block-resize-${block.id}'),
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (details) =>
                        _resize(block, details.delta, scale),
                    onPanEnd: (_) => _settle(block),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeDownRight,
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: const Color(0xffa99aff),
                          border: Border.all(
                            color: const Color(0xff101826),
                            width: 2,
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Icon(
                          Icons.open_in_full,
                          size: 24,
                          color: Color(0xff101826),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _textEditor(CommunityCanvasBlock block, double scale) => FittedBox(
    fit: BoxFit.fill,
    alignment: Alignment.topLeft,
    child: SizedBox(
      width: block.width,
      height: block.height,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: TextField(
          key: ValueKey('community-text-${block.id}'),
          controller: block.controller,
          focusNode: _focusFor(block),
          onTap: () => _select(block),
          maxLines: null,
          expands: true,
          textAlign: block.align,
          textAlignVertical: TextAlignVertical.top,
          style: const CommunitySpanStyle().toTextStyle(),
          decoration: const InputDecoration(
            isCollapsed: true,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            hintText: 'Opisz swój projekt… Zaznacz tekst, aby go sformatować.',
          ),
        ),
      ),
    ),
  );

  Widget _toolbar() {
    final text = _text;
    final style = text?.activeStyle ?? const CommunitySpanStyle();
    final textEnabled = text != null;
    Widget toggle(
      String key,
      IconData icon,
      String tooltip,
      bool active,
      VoidCallback onPressed,
    ) => IconButton(
      key: ValueKey('community-format-$key'),
      tooltip: tooltip,
      isSelected: active,
      onPressed: textEnabled ? onPressed : null,
      icon: Icon(icon),
      style: IconButton.styleFrom(
        backgroundColor: active ? const Color(0x33a99aff) : null,
      ),
    );
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xff172338),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xff35445c)),
      ),
      child: Wrap(
        spacing: 4,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 170,
            child: DropdownButtonFormField<String>(
              key: const ValueKey('community-format-font'),
              initialValue: style.font,
              isDense: true,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Czcionka',
                isDense: true,
              ),
              items: [
                for (final font in communityCanvasFonts)
                  DropdownMenuItem(
                    value: font,
                    child: Text(
                      font,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: font),
                    ),
                  ),
              ],
              onChanged: textEnabled
                  ? (value) {
                      if (value != null) {
                        text.apply((style) => style.copyWith(font: value));
                      }
                    }
                  : null,
            ),
          ),
          SizedBox(
            width: 92,
            child: DropdownButtonFormField<double>(
              key: const ValueKey('community-format-size'),
              initialValue: communityCanvasFontSizes.contains(style.size)
                  ? style.size
                  : null,
              isDense: true,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Rozmiar',
                isDense: true,
              ),
              items: [
                for (final size in communityCanvasFontSizes)
                  DropdownMenuItem(value: size, child: Text('${size.toInt()}')),
              ],
              onChanged: textEnabled
                  ? (value) {
                      if (value != null) {
                        text.apply((style) => style.copyWith(size: value));
                      }
                    }
                  : null,
            ),
          ),
          const _ToolbarDivider(),
          toggle('bold', Icons.format_bold, 'Pogrubienie', style.bold, () {
            text!.toggle(
              (style) => style.bold,
              (style, enabled) => style.copyWith(bold: enabled),
            );
          }),
          toggle('italic', Icons.format_italic, 'Kursywa', style.italic, () {
            text!.toggle(
              (style) => style.italic,
              (style, enabled) => style.copyWith(italic: enabled),
            );
          }),
          toggle(
            'underline',
            Icons.format_underlined,
            'Podkreślenie',
            style.underline,
            () => text!.toggle(
              (style) => style.underline,
              (style, enabled) => style.copyWith(underline: enabled),
            ),
          ),
          toggle(
            'strike',
            Icons.format_strikethrough,
            'Przekreślenie',
            style.strike,
            () => text!.toggle(
              (style) => style.strike,
              (style, enabled) => style.copyWith(strike: enabled),
            ),
          ),
          _ColorMenu(
            key: const ValueKey('community-format-color'),
            icon: Icons.format_color_text,
            tooltip: 'Kolor tekstu',
            current: style.color,
            enabled: textEnabled,
            onSelected: (value) => text!.apply(
              (style) => value == null
                  ? style.copyWith(clearColor: true)
                  : style.copyWith(color: value),
            ),
          ),
          _ColorMenu(
            key: const ValueKey('community-format-highlight'),
            icon: Icons.border_color,
            tooltip: 'Zakreślacz',
            current: style.highlight,
            enabled: textEnabled,
            onSelected: (value) => text!.apply(
              (style) => value == null
                  ? style.copyWith(clearHighlight: true)
                  : style.copyWith(highlight: value),
            ),
          ),
          const _ToolbarDivider(),
          for (final (align, icon, label) in [
            (TextAlign.left, Icons.format_align_left, 'Do lewej'),
            (TextAlign.center, Icons.format_align_center, 'Wyśrodkuj'),
            (TextAlign.right, Icons.format_align_right, 'Do prawej'),
            (TextAlign.justify, Icons.format_align_justify, 'Wyjustuj'),
          ])
            toggle(
              'align-${align.name}',
              icon,
              label,
              _selected?.isText == true && _selected!.align == align,
              () {
                _selected!.align = align;
                _document.changed();
              },
            ),
          const _ToolbarDivider(),
          toggle(
            'link',
            Icons.add_link,
            'Link na zaznaczeniu / wstaw link',
            style.link != null,
            _linkSelection,
          ),
          toggle('unlink', Icons.link_off, 'Usuń link', false, () {
            text!.apply((style) => style.copyWith(clearLink: true));
          }),
          toggle(
            'clear',
            Icons.format_clear,
            'Wyczyść formatowanie',
            false,
            () => text!.apply((_) => const CommunitySpanStyle()),
          ),
          const _ToolbarDivider(),
          PopupMenuButton<String>(
            key: const ValueKey('community-insert-menu'),
            tooltip: 'Wstaw element',
            enabled: !_uploading,
            onSelected: (value) {
              switch (value) {
                case 'text':
                  _addText();
                case 'link':
                  _insertLink();
                case 'image-upload':
                  _addMedia(CommunityBlockType.image, upload: true);
                case 'image-url':
                  _addMedia(CommunityBlockType.image, upload: false);
                case 'gif-upload':
                  _addMedia(CommunityBlockType.gif, upload: true);
                case 'gif-url':
                  _addMedia(CommunityBlockType.gif, upload: false);
                case 'video-upload':
                  _addMedia(CommunityBlockType.video, upload: true);
                case 'video-url':
                  _addMedia(CommunityBlockType.video, upload: false);
                case 'paste':
                  _pasteFromClipboard();
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'paste',
                child: ListTile(
                  leading: Icon(Icons.content_paste),
                  title: Text('Wklej obraz ze schowka'),
                  subtitle: Text('lub Ctrl+V / Cmd+V w edytorze'),
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'text',
                child: ListTile(
                  leading: Icon(Icons.text_fields),
                  title: Text('Pole tekstowe'),
                ),
              ),
              const PopupMenuItem(
                value: 'link',
                child: ListTile(
                  leading: Icon(Icons.link),
                  title: Text('Tekst z linkiem'),
                ),
              ),
              const PopupMenuDivider(),
              if (widget.onUpload != null)
                const PopupMenuItem(
                  value: 'image-upload',
                  child: ListTile(
                    leading: Icon(Icons.image_outlined),
                    title: Text('Obraz z dysku'),
                  ),
                ),
              const PopupMenuItem(
                value: 'image-url',
                child: ListTile(
                  leading: Icon(Icons.add_photo_alternate_outlined),
                  title: Text('Obraz z linku'),
                ),
              ),
              if (widget.onUpload != null)
                const PopupMenuItem(
                  value: 'gif-upload',
                  child: ListTile(
                    leading: Icon(Icons.gif_box_outlined),
                    title: Text('GIF z dysku'),
                  ),
                ),
              const PopupMenuItem(
                value: 'gif-url',
                child: ListTile(
                  leading: Icon(Icons.gif_outlined),
                  title: Text('GIF z linku'),
                ),
              ),
              if (widget.onUpload != null)
                const PopupMenuItem(
                  value: 'video-upload',
                  child: ListTile(
                    leading: Icon(Icons.video_file_outlined),
                    title: Text('Wideo z dysku (MP4/WebM)'),
                  ),
                ),
              const PopupMenuItem(
                value: 'video-url',
                child: ListTile(
                  leading: Icon(Icons.smart_display_outlined),
                  title: Text('Wideo z linku (YouTube, Vimeo…)'),
                ),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Chip(
                avatar: _uploading
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.add_box_outlined, size: 18),
                label: Text(_uploading ? 'Przesyłanie…' : 'Wstaw'),
              ),
            ),
          ),
          FilterChip(
            key: const ValueKey('community-canvas-snap'),
            label: const Text('Siatka'),
            avatar: const Icon(Icons.grid_4x4, size: 16),
            selected: _snap,
            onSelected: (value) => setState(() => _snap = value),
          ),
        ],
      ),
    );
  }

  Widget _inspector(CommunityCanvasBlock block) {
    Widget number(String label, double value, ValueChanged<double> onChanged) =>
        SizedBox(
          width: 92,
          child: TextFormField(
            key: ValueKey(
              'community-inspector-$label-${block.id}-${value.round()}',
            ),
            initialValue: value.round().toString(),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: label, isDense: true),
            onFieldSubmitted: (text) {
              final parsed = double.tryParse(text);
              if (parsed == null) return;
              onChanged(parsed);
              _settle(block);
            },
          ),
        );
    return Container(
      key: const ValueKey('community-canvas-inspector'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xff131d2e),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xff2a3850)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Chip(
            avatar: Icon(switch (block.type) {
              CommunityBlockType.text => Icons.text_fields,
              CommunityBlockType.image => Icons.image_outlined,
              CommunityBlockType.gif => Icons.gif_box_outlined,
              CommunityBlockType.video => Icons.smart_display_outlined,
            }, size: 16),
            label: Text(switch (block.type) {
              CommunityBlockType.text => 'Tekst',
              CommunityBlockType.image => 'Obraz',
              CommunityBlockType.gif => 'GIF',
              CommunityBlockType.video => 'Wideo',
            }),
          ),
          number('X', block.x, (value) => block.x = value),
          number('Y', block.y, (value) => block.y = value),
          number('Szer.', block.width, (value) => block.width = value),
          number('Wys.', block.height, (value) => block.height = value),
          IconButton(
            tooltip: 'Wyśrodkuj poziomo',
            onPressed: () {
              block.x = ((communityCanvasWidth - block.width) / 2)
                  .roundToDouble();
              _document.changed();
            },
            icon: const Icon(Icons.align_horizontal_center),
          ),
          IconButton(
            tooltip: 'Pełna szerokość',
            onPressed: () {
              block.x = 0;
              block.width = communityCanvasWidth;
              _document.changed();
            },
            icon: const Icon(Icons.width_full_outlined),
          ),
          IconButton(
            tooltip: 'Na wierzch',
            onPressed: () => _bringForward(block),
            icon: const Icon(Icons.flip_to_front),
          ),
          IconButton(
            tooltip: 'Na spód',
            onPressed: () => _sendBackward(block),
            icon: const Icon(Icons.flip_to_back),
          ),
          if (block.isText)
            _ColorMenu(
              icon: Icons.format_color_fill,
              tooltip: 'Tło pola tekstowego',
              current: block.background,
              enabled: true,
              onSelected: (value) {
                block.background = value;
                _document.changed();
              },
            )
          else ...[
            SegmentedButton<BoxFit>(
              segments: const [
                ButtonSegment(value: BoxFit.cover, label: Text('Wypełnij')),
                ButtonSegment(value: BoxFit.contain, label: Text('Dopasuj')),
              ],
              selected: {block.fit},
              onSelectionChanged: (value) {
                block.fit = value.first;
                _document.changed();
              },
            ),
            SizedBox(
              width: 220,
              child: TextFormField(
                key: ValueKey('community-caption-${block.id}'),
                initialValue: block.caption,
                maxLength: 300,
                decoration: const InputDecoration(
                  labelText: 'Podpis',
                  isDense: true,
                  counterText: '',
                ),
                onChanged: (value) {
                  block.caption = value;
                  _document.changed();
                },
              ),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final url = await _askForUrl(
                  title: 'Link po kliknięciu w media',
                  hint: 'https://…',
                );
                if (url == null) return;
                block.link = url;
                _document.changed();
              },
              icon: const Icon(Icons.link, size: 16),
              label: Text(block.link == null ? 'Dodaj link' : 'Zmień link'),
            ),
          ],
          IconButton(
            key: ValueKey('community-block-delete-${block.id}'),
            tooltip: 'Usuń element',
            onPressed: () => _delete(block),
            icon: const Icon(Icons.delete_outline, color: Color(0xffff7a90)),
          ),
        ],
      ),
    );
  }
}

class _ToolbarDivider extends StatelessWidget {
  const _ToolbarDivider();

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 28,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: const Color(0xff35445c),
  );
}

class _ColorMenu extends StatelessWidget {
  const _ColorMenu({
    required this.icon,
    required this.tooltip,
    required this.current,
    required this.enabled,
    required this.onSelected,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final String? current;
  final bool enabled;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: tooltip,
    enabled: enabled,
    onSelected: (value) => onSelected(value == 'none' ? null : value),
    itemBuilder: (context) => [
      PopupMenuItem(
        enabled: false,
        child: SizedBox(
          width: 210,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final color in communityCanvasPalette)
                InkWell(
                  key: ValueKey('community-color-$color'),
                  onTap: () => Navigator.pop(context, color),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: communityColorFromHex(color),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: current == color
                            ? Colors.white
                            : const Color(0xff35445c),
                        width: current == color ? 2 : 1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      const PopupMenuItem(value: 'none', child: Text('Bez koloru')),
    ],
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: enabled ? null : Theme.of(context).disabledColor),
          Container(
            width: 20,
            height: 3,
            color: communityColorFromHex(current) ?? Colors.transparent,
          ),
        ],
      ),
    ),
  );
}

class _DropOverlay extends StatelessWidget {
  const _DropOverlay();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      key: const ValueKey('community-canvas-drop-overlay'),
      decoration: BoxDecoration(
        color: const Color(0xcc0b1424),
        border: Border.all(color: const Color(0xff7b61ff), width: 2),
        borderRadius: BorderRadius.circular(14),
      ),
      child: const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.file_download_outlined, size: 48, color: Colors.white),
            SizedBox(height: 8),
            Text(
              'Upuść obrazy, GIF-y lub wideo, aby dodać je w tym miejscu',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    ),
  );
}

class _GridPainter extends CustomPainter {
  _GridPainter(this.step);

  final double step;

  @override
  void paint(Canvas canvas, Size size) {
    if (step < 4) return;
    final paint = Paint()
      ..color = const Color(0x0fffffff)
      ..strokeWidth = 1;
    for (var x = 0.0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = 0.0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter oldDelegate) => oldDelegate.step != step;
}

class CommunityMediaView extends StatelessWidget {
  const CommunityMediaView({
    required this.block,
    required this.mediaUrl,
    this.editing = false,
    this.onOpenLink,
    super.key,
  });

  final CommunityCanvasBlock block;
  final CommunityMediaUrlResolver mediaUrl;
  final bool editing;
  final ValueChanged<String>? onOpenLink;

  String? get source =>
      block.mediaId != null ? mediaUrl(block.mediaId!) : block.url;

  @override
  Widget build(BuildContext context) {
    final src = source;
    final Widget content;
    if (block.type == CommunityBlockType.video && src != null) {
      content = CommunityVideoPlayer(
        key: ValueKey('community-video-${block.id}'),
        source: src,
        label: block.caption.isNotEmpty
            ? block.caption
            : block.filename ?? _host(src) ?? 'Wideo',
        allowEmbed: !editing,
        onOpenExternal: editing ? null : onOpenLink,
      );
    } else if (src == null) {
      content = _VideoTile(
        label: block.caption.isNotEmpty
            ? block.caption
            : block.filename ?? _host(src) ?? 'Wideo',
        onPlay: editing || src == null || onOpenLink == null
            ? null
            : () => onOpenLink!(src),
      );
    } else {
      content = Image.network(
        src,
        fit: block.fit,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
        errorBuilder: (context, error, stack) => const _MediaPlaceholder(
          icon: Icons.broken_image_outlined,
          label: 'Nie udało się wczytać obrazu',
        ),
        loadingBuilder: (context, child, progress) => progress == null
            ? child
            : const _MediaPlaceholder(
                icon: Icons.hourglass_top,
                label: 'Wczytywanie…',
              ),
      );
    }
    final caption = block.caption.trim();
    final link = block.link;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xff0a111d)),
        content,
        if (caption.isNotEmpty && block.type != CommunityBlockType.video)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              color: const Color(0xaa000000),
              child: Text(
                caption,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white),
              ),
            ),
          ),
        if (link != null && !editing && onOpenLink != null)
          Positioned.fill(
            child: Material(
              color: Colors.transparent,
              child: InkWell(onTap: () => onOpenLink!(link)),
            ),
          ),
        if (link != null)
          const Positioned(
            top: 6,
            right: 6,
            child: Icon(Icons.link, size: 16, color: Colors.white70),
          ),
      ],
    );
  }

  static String? _host(String? value) =>
      value == null ? null : Uri.tryParse(value)?.host;
}

class _VideoTile extends StatelessWidget {
  const _VideoTile({required this.label, this.onPlay});

  final String label;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xff101826),
    child: InkWell(
      onTap: onPlay,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xff2a1f4e), Color(0xff0f2a3a)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.play_circle_fill,
                size: 52,
                color: Color(0xffffffff),
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  label,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _MediaPlaceholder extends StatelessWidget {
  const _MediaPlaceholder({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: const Color(0xff8ea6c8)),
        const SizedBox(height: 4),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: Color(0xff8ea6c8)),
        ),
      ],
    ),
  );
}

class CommunityCanvasView extends StatefulWidget {
  const CommunityCanvasView({
    required this.document,
    required this.mediaUrl,
    this.onOpenLink,
    super.key,
  });

  final Map<String, dynamic> document;
  final CommunityMediaUrlResolver mediaUrl;
  final ValueChanged<String>? onOpenLink;

  @override
  State<CommunityCanvasView> createState() => _CommunityCanvasViewState();
}

class _CommunityCanvasViewState extends State<CommunityCanvasView> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final height = widget.document['canvasHeight'] is num
        ? (widget.document['canvasHeight'] as num).toDouble()
        : 600.0;
    final blocks = [
      for (final block in (widget.document['blocks'] as List? ?? const []))
        if (block is Map) Map<String, dynamic>.from(block),
    ]..sort((a, b) => ((a['z'] as num?) ?? 0).compareTo((b['z'] as num?) ?? 0));
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = constraints.maxWidth / communityCanvasWidth;
        return Container(
          key: const ValueKey('community-canvas-view'),
          height: height * scale,
          decoration: BoxDecoration(
            color: const Color(0xff0f1828),
            borderRadius: BorderRadius.circular(14),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [for (final json in blocks) _block(json, scale)],
          ),
        );
      },
    );
  }

  Widget _block(Map<String, dynamic> json, double scale) {
    double read(String key) =>
        json[key] is num ? (json[key] as num).toDouble() : 0;
    final type = json['type'];
    Widget child;
    if (type == 'text') {
      final spans = <InlineSpan>[];
      for (final raw in (json['spans'] as List? ?? const [])) {
        if (raw is! Map) continue;
        final span = Map<String, dynamic>.from(raw);
        final style = CommunitySpanStyle.fromJson(span);
        TapGestureRecognizer? recognizer;
        if (style.link != null && widget.onOpenLink != null) {
          recognizer = TapGestureRecognizer()
            ..onTap = () => widget.onOpenLink!(style.link!);
          _recognizers.add(recognizer);
        }
        spans.add(
          TextSpan(
            text: span['text'] as String? ?? '',
            style: style.toTextStyle(scale: scale),
            recognizer: recognizer,
            mouseCursor: recognizer == null ? null : SystemMouseCursors.click,
          ),
        );
      }
      child = Container(
        padding: EdgeInsets.all(8 * scale),
        decoration: BoxDecoration(
          color: communityColorFromHex(json['background'] as String?),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text.rich(
          TextSpan(children: spans),
          textAlign: switch (json['align']) {
            'center' => TextAlign.center,
            'right' => TextAlign.right,
            'justify' => TextAlign.justify,
            _ => TextAlign.left,
          },
          overflow: TextOverflow.fade,
        ),
      );
    } else {
      child = ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: CommunityMediaView(
          block: CommunityCanvasBlock.fromJson(json),
          mediaUrl: widget.mediaUrl,
          onOpenLink: widget.onOpenLink,
        ),
      );
    }
    return Positioned(
      left: read('x') * scale,
      top: read('y') * scale,
      width: read('width') * scale,
      height: read('height') * scale,
      child: child,
    );
  }
}
