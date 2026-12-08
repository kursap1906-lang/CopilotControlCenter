import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, LogicalKeyboardKey;
import 'package:pdfrx/pdfrx.dart';

import '../../core/api.dart';
import 'community_clipboard.dart';
import 'workspace_project_brief_inline_editor.dart';

class WorkspaceProjectBriefDeveloperEditor extends StatefulWidget {
  const WorkspaceProjectBriefDeveloperEditor({
    super.key,
    required this.api,
    required this.projectId,
    required this.document,
    required this.fallbackPdf,
    required this.onSaved,
    this.onLoaded,
    this.clipboard,
    this.onSelectionChanged,
  });

  final ApiClient api;
  final String projectId;
  final String document;
  final Uint8List? fallbackPdf;
  final ValueChanged<int> onSaved;
  final void Function(
    String document,
    String analysisId,
    String updatedAt,
    int version,
  )?
  onLoaded;
  final CommunityClipboardImages? clipboard;
  final ValueChanged<PdfBlock?>? onSelectionChanged;

  @override
  State<WorkspaceProjectBriefDeveloperEditor> createState() =>
      WorkspaceProjectBriefDeveloperEditorState();
}

class WorkspaceProjectBriefDeveloperEditorState
    extends State<WorkspaceProjectBriefDeveloperEditor> {
  final _viewer = PdfViewerController();
  late final _clipboard =
      widget.clipboard ?? platformCommunityClipboardImages();
  late final BriefInlineEditorController _inline = BriefInlineEditorController(
    onLayoutChanged: (_) {
      setState(() => _dirty = true);
      if (!_inline.isEditing) _schedulePreview();
    },
    onEditingEnded: _schedulePreview,
    onError: (message) => setState(() => _error = message),
    onSelectionChanged: (block) => widget.onSelectionChanged?.call(block),
  );
  Timer? _timer;
  Uint8List? _pdf;
  String? _analysisId;
  String? _updatedAt;
  int? _version;
  int _revision = 0;
  int _sequence = 0;
  bool _dirty = false;
  bool _busy = false;
  String? _error;
  List<({String fileId, String after, String name})> _images = [];

  String get _endpoint =>
      '/workspace/projects/${Uri.encodeComponent(widget.projectId)}/brief-editor/developer';

  ({
    String analysisId,
    String updatedAt,
    int version,
    String id,
    String content,
  })?
  get aiTarget {
    final block = _inline.selectedBlock;
    final analysisId = _analysisId;
    final updatedAt = _updatedAt;
    final version = _version;
    if (_busy ||
        _dirty ||
        _inline.hasPendingTextChange ||
        block == null ||
        !block.aiTarget ||
        analysisId == null ||
        updatedAt == null ||
        version == null ||
        !RegExp(r'^chapter-(0|[1-9]\d*)(-(0|[1-9]\d*))?$').hasMatch(block.id)) {
      return null;
    }
    return (
      analysisId: analysisId,
      updatedAt: updatedAt,
      version: version,
      id: block.id,
      content: _inline.effectiveText(block),
    );
  }

  Future<bool> reloadAfterAi() async {
    if (_busy || _dirty || _inline.hasPendingTextChange) return false;
    await _load();
    return _error == null;
  }

  void clearAiSelection() => _inline.select(null);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(
    covariant WorkspaceProjectBriefDeveloperEditor oldWidget,
  ) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document != widget.document) {
      _timer?.cancel();
      _sequence++;
      _pdf = null;
      _analysisId = null;
      _updatedAt = null;
      _version = null;
      _dirty = false;
      _images = [];
      _inline.reset();
      unawaited(_load());
    } else if (_analysisId == null &&
        _error != null &&
        widget.fallbackPdf != null) {
      _pdf = widget.fallbackPdf;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _inline.dispose();
    super.dispose();
  }

  Future<bool> confirmDiscardChanges() async {
    if (_busy) return false;
    if (!_dirty && !_inline.hasPendingTextChange) return true;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Niezapisane zmiany PDF'),
            content: const Text('Opuścić dokument bez zapisania zmian?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Zostań'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Odrzuć zmiany'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _load() async {
    final sequence = ++_sequence;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '$_endpoint?document=${Uri.encodeQueryComponent(widget.document)}',
      );
      final analysisId = response['analysisId'];
      final updatedAt = response['projectUpdatedAt'];
      final version = response['version'];
      if (analysisId is! String || updatedAt is! String || version is! int) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Niepełne dane dokumentu PDF.',
        );
      }
      final layout = BriefLayout.fromJson(response['layout']);
      final bytes = _parsePdf(response);
      final blocks = PdfBlockMap.fromJson(response['blocks']);
      final rawImages = response['images'];
      if (rawImages != null && rawImages is! List) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Nieprawidłowa lista zdjęć PDF.',
        );
      }
      final images = <({String fileId, String after, String name})>[];
      for (final image in (rawImages as List? ?? const [])) {
        if (image is! Map ||
            image['fileId'] is! String ||
            image['after'] is! String ||
            image['name'] is! String) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Nieprawidłowe zdjęcie PDF.',
          );
        }
        images.add((
          fileId: image['fileId'] as String,
          after: image['after'] as String,
          name: image['name'] as String,
        ));
      }
      if (!mounted || sequence != _sequence) return;
      _inline.reset(layout: layout);
      _inline.setBlocks(blocks, renderedLayout: layout);
      setState(() {
        _analysisId = analysisId;
        _updatedAt = updatedAt;
        _version = version;
        _images = images;
        _pdf = bytes;
        _busy = false;
        _dirty = false;
        _revision++;
      });
      widget.onLoaded?.call(widget.document, analysisId, updatedAt, version);
    } on Exception catch (error) {
      if (mounted && sequence == _sequence) {
        setState(() {
          _busy = false;
          _error = error.toString();
          _pdf = widget.fallbackPdf;
        });
      }
    }
  }

  Uint8List _parsePdf(Map<String, dynamic> response) {
    final encoded = response['previewPdfBase64'];
    if (encoded is! String || encoded.isEmpty) {
      throw const ApiException(
        'INVALID_WORKSPACE_RESPONSE',
        'Brak podglądu PDF.',
      );
    }
    final bytes = base64Decode(encoded);
    if (bytes.length < 100 || String.fromCharCodes(bytes.take(5)) != '%PDF-') {
      throw const ApiException(
        'INVALID_FILE_RESPONSE',
        'Podgląd PDF jest nieprawidłowy.',
      );
    }
    return bytes;
  }

  void _schedulePreview() {
    if (_busy || !mounted) return;
    _timer?.cancel();
    final sequence = ++_sequence;
    _timer = Timer(const Duration(milliseconds: 350), () {
      unawaited(_submit(preview: true, sequence: sequence));
    });
  }

  Future<void> _submit({required bool preview, required int sequence}) async {
    final analysisId = _analysisId;
    final updatedAt = _updatedAt;
    final version = _version;
    if (analysisId == null || updatedAt == null || version == null) return;
    final layout = _inline.layout.copy();
    if (!preview) {
      setState(() {
        _busy = true;
        _error = null;
      });
    }
    try {
      final response = await widget.api.request(
        _endpoint,
        method: 'POST',
        receiveTimeout: const Duration(minutes: 3),
        data: {
          'document': widget.document,
          'sourceAnalysisId': analysisId,
          'sourceUpdatedAt': updatedAt,
          'version': version,
          'layout': layout.toJson(),
          'images': [
            for (final image in _images)
              {
                'fileId': image.fileId,
                'after': image.after,
                'name': image.name,
              },
          ],
          'preview': preview,
        },
      );
      final bytes = _parsePdf(response);
      final blocks = PdfBlockMap.fromJson(response['blocks']);
      if (!mounted || sequence != _sequence) return;
      if (preview && _inline.isEditing) return;
      if (!preview) {
        if (response['projectUpdatedAt'] is! String ||
            response['version'] is! int) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Niepełne potwierdzenie zapisu PDF.',
          );
        }
        _updatedAt = response['projectUpdatedAt'] as String;
        _version = response['version'] as int;
      }
      _inline.setBlocks(blocks, renderedLayout: layout);
      setState(() {
        _pdf = bytes;
        _revision++;
        _busy = false;
        _error = null;
        if (!preview) _dirty = false;
      });
      if (!preview) widget.onSaved(_version!);
    } on Exception catch (error) {
      if (mounted && sequence == _sequence) {
        setState(() {
          _busy = false;
          _error = error.toString();
        });
      }
    }
  }

  Future<void> _save() async {
    _inline.commitEdit();
    _timer?.cancel();
    final sequence = ++_sequence;
    await _submit(preview: false, sequence: sequence);
  }

  String? get _imageAnchor {
    final id = _inline.selectedBlock?.id;
    return id != null &&
            RegExp(r'^(title|chapter-(0|[1-9]\d*)(-(0|[1-9]\d*))?)$')
                .hasMatch(id)
        ? id
        : null;
  }

  Future<void> _selectImage() async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['png', 'jpg', 'jpeg'],
      );
      if (picked.isEmpty) return;
      await _stageImage(picked.single.name, await picked.single.readAsBytes());
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _pasteImage() async {
    try {
      final image = await _clipboard.read();
      if (image == null) {
        throw const ApiException(
          'CLIPBOARD_IMAGE_REQUIRED',
          'Schowek nie zawiera zdjęcia. Użyj „Wstaw zdjęcie”.',
        );
      }
      await _stageImage(image.name, image.bytes);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _stageImage(String name, Uint8List bytes) async {
    final anchor = _imageAnchor;
    if (!mounted || _busy) return;
    if (anchor == null) {
      throw const ApiException(
        'IMAGE_ANCHOR_REQUIRED',
        'Zaznacz tekst, pod którym chcesz umieścić zdjęcie.',
      );
    }
    if (_images.length >= 100) {
      throw const ApiException(
        'IMAGE_LIMIT',
        'W dokumencie może być najwyżej 100 zdjęć.',
      );
    }
    final mime = communityImageMimeType(bytes);
    if (mime != 'image/png' && mime != 'image/jpeg') {
      throw const ApiException('INVALID_IMAGE', 'Użyj zdjęcia PNG lub JPEG.');
    }
    _inline.commitEdit();
    _timer?.cancel();
    _sequence++;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await widget.api.uploadWorkspaceFile(
        collection: 'projects',
        ownerId: widget.projectId,
        filename: name,
        bytes: bytes,
      );
      final file = response['file'];
      if (file is! Map || file['id'] is! String) {
        throw const ApiException(
          'INVALID_FILE_RESPONSE',
          'Serwer nie zapisał zdjęcia.',
        );
      }
      if (!mounted) return;
      setState(() {
        _images = [
          ..._images,
          (
            fileId: file['id'] as String,
            after: anchor,
            name: name.length > 200 ? name.substring(0, 200) : name,
          ),
        ];
        _dirty = true;
        _busy = false;
      });
      _schedulePreview();
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  void _removeImage(String fileId) {
    if (_busy) return;
    setState(() {
      _images = _images.where((image) => image.fileId != fileId).toList();
      _dirty = true;
      _error = null;
    });
    _schedulePreview();
  }

  List<Widget> _pageOverlays(BuildContext context, Rect rect, PdfPage page) => [
    BriefBlockPageLayer(
      controller: _inline,
      pageNumber: page.pageNumber,
      pageSize: rect.size,
      fallbackPageWidth: page.width,
      interactive: !_busy && _analysisId != null,
      selectedColor: const Color(0xff16a34a),
      tapRegionBuilder: (context, child, onTap) => PdfOverlayInteractionRegion(
        onTap: (details) => onTap(details.localPosition),
        child: child,
      ),
      onBackgroundTap: (_) {
        _inline.select(null);
        return false;
      },
    ),
    BriefBlockEditorField(
      controller: _inline,
      pageNumber: page.pageNumber,
      pageSize: rect.size,
      fallbackPageWidth: page.width,
    ),
  ];

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    onKeyEvent: (node, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.keyV &&
          (HardwareKeyboard.instance.isControlPressed ||
              HardwareKeyboard.instance.isMetaPressed) &&
          FocusManager.instance.primaryFocus?.context
                  ?.findAncestorStateOfType<EditableTextState>() ==
              null &&
          !_busy &&
          _analysisId != null &&
          _imageAnchor != null) {
        unawaited(_pasteImage());
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: Column(
      children: [
        Wrap(
          children: [
            ListenableBuilder(
              listenable: _inline,
              builder: (context, _) => TextButton.icon(
                onPressed: (_dirty || _inline.isEditing) && !_busy
                    ? _save
                    : null,
                icon: const Icon(Icons.save),
                label: const Text('Zapisz zmiany PDF'),
              ),
            ),
            ListenableBuilder(
              listenable: _inline,
              builder: (context, _) => TextButton.icon(
                onPressed: !_busy && _analysisId != null && _imageAnchor != null
                    ? _selectImage
                    : null,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Wstaw zdjęcie'),
              ),
            ),
            ListenableBuilder(
              listenable: _inline,
              builder: (context, _) => TextButton.icon(
                onPressed: !_busy && _analysisId != null && _imageAnchor != null
                    ? _pasteImage
                    : null,
                icon: const Icon(Icons.content_paste),
                label: const Text('Wklej zdjęcie'),
              ),
            ),
            BriefHiddenBlocksButton(controller: _inline, enabled: !_busy),
            if (_busy) const CircularProgressIndicator(),
          ],
        ),
        if (_analysisId != null)
          const Text('Aby dodać zdjęcie, zaznacz akapit lub nagłówek.'),
        if (_images.isNotEmpty)
          ExpansionTile(
            title: Text('Dodane zdjęcia (${_images.length})'),
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 140),
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final image in _images)
                        InputChip(
                          deleteIcon: const Icon(Icons.close),
                          label: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 180),
                            child: Text(
                              image.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          onDeleted: _busy
                              ? null
                              : () => _removeImage(image.fileId),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ExcludeFocus(
          excluding: _busy,
          child: AbsorbPointer(
            absorbing: _busy,
            child: BriefFormatToolbar(controller: _inline, docked: true),
          ),
        ),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        Expanded(
          child: _pdf == null
              ? Center(
                  child: _busy
                      ? const CircularProgressIndicator()
                      : const Text('Nie można otworzyć edytora PDF.'),
                )
              : PdfViewer.data(
                  _pdf!,
                  key: ValueKey(
                    'developer-editor-${widget.document}-$_revision',
                  ),
                  controller: _viewer,
                  sourceName:
                      'developer-editor-${widget.document}-$_revision.pdf',
                  params: PdfViewerParams(pageOverlaysBuilder: _pageOverlays),
                ),
        ),
      ],
    ),
  );
}
