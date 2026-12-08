import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, LogicalKeyboardKey;
import 'package:pdfrx/pdfrx.dart';

import '../../core/api.dart';
import 'community_clipboard.dart';
import 'workspace_analysis.dart';
import 'workspace_data.dart';
import 'workspace_project_brief_inline_editor.dart';

String _requestKey() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class WorkspaceProjectBriefEditorView extends StatefulWidget {
  const WorkspaceProjectBriefEditorView({
    super.key,
    required this.api,
    required this.project,
    required this.onChanged,
    this.embedded = false,
    this.clipboard,
    this.assistantConversation,
    this.onDocumentSaved,
    this.initialLayout,
    this.initialLayoutAnalysisId,
    this.lockDocumentTopic = false,
    this.activeDocument = true,
    this.documentChatOpen = false,
    this.onDocumentChatOpenChanged,
    this.avoidBottomRightOverlay = false,
  });

  final ApiClient api;
  final WorkspaceProject project;
  final VoidCallback onChanged;
  final bool embedded;
  final CommunityClipboardImages? clipboard;
  final WorkspaceAssistantConversation? assistantConversation;
  final ValueChanged<String>? onDocumentSaved;
  final BriefLayout? initialLayout;
  final String? initialLayoutAnalysisId;
  final bool lockDocumentTopic;
  final bool activeDocument;
  final bool documentChatOpen;
  final ValueChanged<bool>? onDocumentChatOpenChanged;
  final bool avoidBottomRightOverlay;

  @override
  WorkspaceProjectBriefEditorViewState createState() =>
      WorkspaceProjectBriefEditorViewState();
}

/// One undo/redo step: the document, the free elements and the inline text
/// layout.
typedef _EditorSnapshot = ({
  Map<String, dynamic> document,
  List<Map<String, dynamic>> elements,
  BriefLayout layout,
});

/// A preview that arrived while a text field was being edited; it is swapped
/// in once the edit ends (unless a newer preview was requested meanwhile).
typedef _DeferredPreview = ({
  Uint8List bytes,
  PdfBlockMap blocks,
  BriefLayout layout,
  int sequence,
});

class WorkspaceProjectBriefEditorViewState
    extends State<WorkspaceProjectBriefEditorView> {
  late BriefLayout? _pendingInitialLayout = widget.initialLayout;
  late final _clipboard =
      widget.clipboard ?? platformCommunityClipboardImages();
  late final _conversation =
      widget.assistantConversation ?? WorkspaceAssistantConversation();

  void _notifyDocumentChanged() {
    final fileId = _pdfFileId;
    if (fileId != null) widget.onDocumentSaved?.call(fileId);
    widget.api.notifyWorkspaceFilesChanged(widget.project.id);
    widget.onChanged();
  }

  bool get hasUnsavedChanges =>
      _pendingInitialLayout != null || _dirty || _inline.hasPendingTextChange;

  bool hasDifferentSource(String analysisId, String updatedAt) =>
      _analysisId != null &&
      (_analysisId != analysisId || _sourceUpdatedAt != updatedAt);

  Future<bool> refreshAfterOtherDocumentChanged() async {
    if (_busy || _loading) {
      if (mounted) {
        setState(
          () => _error = 'Inny PDF został zmieniony. Poczekaj na zakończenie bieżącej operacji i odśwież dokument.',
        );
      }

      return false;
    }
    if (hasUnsavedChanges) {
      if (mounted) {
        setState(
          () => _error = 'Inny PDF został zmieniony. Skopiuj niezapisane zmiany i odśwież dokument przed dalszą edycją.',
        );
      }
      return false;
    }
    await _loadDocument();
    return mounted && _error == null;
  }

  Future<bool> confirmDiscardChanges() async {
    if (_busy) return false;
    if (!hasUnsavedChanges) return true;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Niezapisane zmiany PDF'),
            content: const Text('Odrzucić niezapisane zmiany?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Anuluj'),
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

  final _prompt = TextEditingController();
  final _scrollController = ScrollController();
  final _pdfController = PdfViewerController();
  late final BriefInlineEditorController _inline = BriefInlineEditorController(
    onWillChangeLayout: _recordHistory,
    onLayoutChanged: _onInlineLayoutChanged,
    onSelectionChanged: _onInlineSelectionChanged,
    onEditingEnded: _applyDeferredPreview,
    onError: _onInlineError,
  );
  List<Map<String, dynamic>> _artworks = [];
  List<String> _artworkTitles = [];
  List<Map<String, dynamic>> _editorElements = [];
  Map<String, dynamic> _document = {};
  final Map<String, Uint8List> _artworkBytes = {};
  final Map<String, Uint8List> _editorImages = {};
  final _undoHistory = <_EditorSnapshot>[];
  final _redoHistory = <_EditorSnapshot>[];
  _DeferredPreview? _deferredPreview;
  Timer? _deferredSwapTimer;
  Matrix4? _pendingViewport;
  Timer? _previewTimer;
  Uint8List? _pdfBytes;
  String? _analysisId;
  String? _pdfFileId;
  String? _sourceUpdatedAt;
  String? _selectedFileId;
  String? _selectedArtworkId;
  String? _selectedElementId;
  Map<String, dynamic>? _selectedTarget;
  String? _placementMode;
  String? _pendingShape;
  ({int page, double x, double y})? _placement;
  String? _error;
  String? _notice;
  String? _previewWarnings;
  int _pageCount = 0;
  bool _dirty = false;
  bool _loading = true;
  bool _busy = false;
  bool _externalPdf = false;
  bool _onlyOfficeEnabled = false;
  bool _previewLoading = false;
  bool _inlineReady = false;
  bool _inlinePreviewFailed = false;
  bool _conversationLoading = false;
  bool _localDocumentChatOpen = false;
  Future<void> _topicSave = Future<void>.value();
  int _previewSequence = 0;
  int _previewRevision = 0;
  final _messages = <({String text, bool user})>[];

  bool get _conversationTargetsAnotherDocument {
    final document = _conversation.activeTopic.document;
    final matches =
        document?.projectId == widget.project.id &&
        document?.documentKey == 'specification';
    return widget.lockDocumentTopic ? !matches : document != null && !matches;
  }

  @override
  void initState() {
    super.initState();
    _conversation.addListener(_onConversationChanged);
    if (widget.assistantConversation == null) {
      unawaited(_restoreConversation());
    } else if (widget.lockDocumentTopic && widget.activeDocument && _chatOpen) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _selectDocumentTopic(),
      );
    }
    unawaited(_loadDocument());
  }

  @override
  void didUpdateWidget(covariant WorkspaceProjectBriefEditorView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.lockDocumentTopic &&
        widget.activeDocument &&
        _chatOpen &&
        (!oldWidget.activeDocument || !oldWidget.documentChatOpen)) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _selectDocumentTopic(),
      );
    }
  }

  void _selectDocumentTopic() {
    if (!mounted ||
        !widget.lockDocumentTopic ||
        !widget.activeDocument ||
        !_chatOpen ||
        _conversationLoading) {
      return;
    }
    final id = _conversation.selectDocumentTopic(
      projectId: widget.project.id,
      documentKey: 'specification',
      title: '${widget.project.name} · Pełna specyfikacja',
    );
    if (id == null) {
      setState(
        () => _error =
            'Osiągnięto limit ${WorkspaceAssistantConversation.maxTopics} tematów chatu.',
      );
      return;
    }
    unawaited(_persistTopics());
  }

  bool get _chatOpen => widget.onDocumentChatOpenChanged == null
      ? _localDocumentChatOpen
      : widget.documentChatOpen;

  void _toggleDocumentChat() {
    final open = !_chatOpen;
    if (widget.onDocumentChatOpenChanged case final callback?) {
      callback(open);
    } else {
      setState(() => _localDocumentChatOpen = open);
    }
    if (open) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _selectDocumentTopic(),
      );
    }
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    _deferredSwapTimer?.cancel();
    _inline.dispose();
    _conversation.removeListener(_onConversationChanged);
    if (widget.assistantConversation == null) _conversation.dispose();
    _prompt.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onConversationChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _restoreConversation() async {
    setState(() => _conversationLoading = true);
    try {
      final draft = await widget.api.readProjectBriefDraft(widget.project.id);
      final saved = draft?['assistantConversation'];
      if (saved is Map && mounted) {
        _conversation.restoreChat(Map<String, dynamic>.from(saved));
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się odczytać tematów: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _conversationLoading = false);
        _selectDocumentTopic();
      }
    }
  }

  Future<void> _persistTopics() async {
    _topicSave = _topicSave.then((_) async {
      try {
        await persistProjectAssistantConversation(
          widget.api,
          widget.project.id,
          _conversation,
        );
      } on Exception catch (error) {
        if (mounted) {
          setState(() => _error = 'Nie udało się zapisać tematów: $error');
        }
      }
    });
    await _topicSave;
  }

  void _createTopic() {
    if (_conversation.createTopic(title: 'Edycja PDF') == null) {
      setState(
        () => _error =
            'Osiągnięto limit ${WorkspaceAssistantConversation.maxTopics} tematów chatu.',
      );
      return;
    }
    setState(() => _error = null);
    unawaited(_persistTopics());
  }

  Future<void> _recordExchange(
    String topicId,
    String question,
    String answer,
  ) async {
    _conversation.addMessageToTopic(topicId, (
      question: question,
      answer: answer,
    ));
    if (mounted) setState(_messages.clear);
    await _persistTopics();
  }

  Future<void> _loadDocument({Matrix4? restoreViewport}) async {
    _previewTimer?.cancel();
    _deferredSwapTimer?.cancel();
    _previewSequence += 1;
    _deferredPreview = null;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-editor',
      );
      final analysisId = response['analysisId'];
      final projectUpdatedAt = response['projectUpdatedAt'];
      final document = response['document'];
      final file = response['file'];
      final artworkFiles = response['artworkFiles'];
      final editorElements = response['editorElements'];
      final externalPdf = response['externalPdf'];
      final onlyOfficeEnabled = response['onlyOfficeEnabled'];
      final documentArtworks = document is Map<String, dynamic>
          ? document['artworks']
          : null;
      if (analysisId is! String ||
          projectUpdatedAt is! String ||
          document is! Map<String, dynamic> ||
          documentArtworks is! List ||
          documentArtworks.any(
            (value) =>
                value is! Map<String, dynamic> || value['title'] is! String,
          ) ||
          file is! Map<String, dynamic> ||
          file['id'] is! String ||
          file['sizeBytes'] is! int ||
          artworkFiles is! List ||
          documentArtworks.length != artworkFiles.length ||
          artworkFiles.any(
            (value) =>
                value is! Map<String, dynamic> ||
                value['id'] is! String ||
                value['filename'] is! String ||
                value['sizeBytes'] is! int,
          )) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer zwrócił niepełny dokument do edycji.',
        );
      }
      if (editorElements is! List ||
          editorElements.any(
            (value) => value is! Map<String, dynamic> || value['id'] is! String,
          )) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer zwrócił nieprawidłowe elementy edytora PDF.',
        );
      }
      final fileData = file;
      final pdf = await widget.api.downloadWorkspaceFile(
        fileData['id']! as String,
      );
      if (pdf.length != fileData['sizeBytes']) {
        throw const ApiException(
          'INVALID_FILE_RESPONSE',
          'Pobrany PDF ma inny rozmiar niż zapisane metadane.',
        );
      }
      final artworks = artworkFiles.cast<Map<String, dynamic>>();
      final images = await Future.wait(
        artworks.map((artwork) async {
          final bytes = await widget.api.downloadWorkspaceFile(
            artwork['id']! as String,
          );
          if (bytes.length != artwork['sizeBytes']) {
            throw const ApiException(
              'INVALID_FILE_RESPONSE',
              'Pobrany concept art ma inny rozmiar niż zapisane metadane.',
            );
          }
          return (id: artwork['id']! as String, bytes: bytes);
        }),
      );
      final conceptImagesById = {
        for (final image in images) image.id: image.bytes,
      };
      final editorImageIds = editorElements
          .cast<Map<String, dynamic>>()
          .where((element) => element['type'] == 'image')
          .map((element) => element['fileId'])
          .whereType<String>()
          .toSet();
      final editorImages = await Future.wait(
        editorImageIds.map((id) async {
          final conceptBytes = conceptImagesById[id];
          if (conceptBytes != null) return (id: id, bytes: conceptBytes);
          final bytes = await widget.api.downloadWorkspaceFile(id);
          return (id: id, bytes: bytes);
        }),
      );
      if (!mounted) return;
      final inlineSupported = externalPdf != true;
      if (_pendingInitialLayout != null &&
          (!inlineSupported ||
              (widget.initialLayoutAnalysisId != null &&
                  widget.initialLayoutAnalysisId != analysisId))) {
        throw const ApiException(
          'PROJECT_BRIEF_CHANGED',
          'Dokument zmienił się podczas generowania. Nie można bezpiecznie przenieść zmian z podglądu.',
        );
      }
      final savedLayout = BriefLayout.fromJson(response['layout']);
      final initialLayout = inlineSupported ? _pendingInitialLayout : null;
      final hasTransferredChanges =
          initialLayout != null &&
          jsonEncode(initialLayout.toJson()) !=
              jsonEncode(savedLayout.toJson());
      _inline.reset(
        layout: hasTransferredChanges ? initialLayout : savedLayout,
      );
      _pendingInitialLayout = null;
      setState(() {
        _analysisId = analysisId;
        _pdfFileId = fileData['id']! as String;
        _externalPdf = externalPdf == true;
        _onlyOfficeEnabled = onlyOfficeEnabled == true;
        _sourceUpdatedAt = projectUpdatedAt;
        _artworks = artworks;
        _document = Map<String, dynamic>.from(document);
        _editorElements = editorElements.cast<Map<String, dynamic>>();
        _artworkTitles = documentArtworks
            .cast<Map<String, dynamic>>()
            .map((artwork) => artwork['title']! as String)
            .toList();
        _artworkBytes
          ..clear()
          ..addEntries(images.map((image) => MapEntry(image.id, image.bytes)));
        _editorImages
          ..clear()
          ..addEntries(
            editorImages.map((image) => MapEntry(image.id, image.bytes)),
          );
        _pdfBytes = pdf;
        _selectedArtworkId = null;
        _selectedTarget = null;
        _selectedElementId = null;
        _placementMode = null;
        _pendingShape = null;
        _placement = null;
        _dirty = hasTransferredChanges;
        if (hasTransferredChanges) {
          _notice = 'Zmiany z podglądu generowania wymagają zapisania PDF.';
        }
        _previewLoading = inlineSupported;
        _inlineReady = false;
        _inlinePreviewFailed = false;
        _previewWarnings = null;
        _pendingViewport = restoreViewport;
        _previewRevision = 0;
        _undoHistory.clear();
        _redoHistory.clear();
        _pageCount = 0;
        _loading = false;
      });
      if (inlineSupported) {
        // The first preview delivers the block map; it is not a user change,
        // so it never marks the document dirty.
        unawaited(_refreshDocumentPreview(++_previewSequence));
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error.toString();
        });
      }
    }
  }

  void _scheduleDocumentPreview() {
    _previewTimer?.cancel();
    final requestSequence = ++_previewSequence;
    setState(() {
      _previewLoading = true;
      _inlinePreviewFailed = false;
    });
    _previewTimer = Timer(const Duration(milliseconds: 350), () {
      unawaited(_refreshDocumentPreview(requestSequence));
    });
  }

  Future<void> _refreshDocumentPreview(int requestSequence) async {
    final analysisId = _analysisId;
    final updatedAt = _sourceUpdatedAt;
    if (analysisId == null || updatedAt == null) return;
    final sentLayout = _inline.layout;
    try {
      final response = await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-editor/save',
        method: 'POST',
        receiveTimeout: const Duration(minutes: 3),
        data: {
          'sourceAnalysisId': analysisId,
          'sourceUpdatedAt': updatedAt,
          'document': _document,
          'editorElements': _editorElements,
          if (!_externalPdf) 'layout': sentLayout.toJson(),
          'preview': true,
        },
      );
      final encodedPdf = response['previewPdfBase64'];
      if (encodedPdf is! String || encodedPdf.isEmpty) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie zwrócił podglądu PDF.',
        );
      }
      final bytes = base64Decode(encodedPdf);
      if (bytes.length < 100 ||
          String.fromCharCodes(bytes.take(5)) != '%PDF-') {
        throw const ApiException(
          'INVALID_FILE_RESPONSE',
          'Serwer zwrócił nieprawidłowy podgląd PDF.',
        );
      }
      final blocks = PdfBlockMap.fromJson(response['blocks']);
      if (!mounted || requestSequence != _previewSequence) return;
      if (_inline.isEditing) {
        // Replacing the viewer would drop the open text field.
        _deferredPreview = (
          bytes: bytes,
          blocks: blocks,
          layout: sentLayout,
          sequence: requestSequence,
        );
        setState(() => _previewLoading = false);
        return;
      }
      _swapPreview(bytes, blocks, sentLayout);
    } on Exception catch (error) {
      if (!mounted || requestSequence != _previewSequence) return;
      setState(() {
        _previewLoading = false;
        _inlinePreviewFailed = !_inlineReady;
        _error = 'Nie udało się odświeżyć podglądu PDF: $error';
      });
    }
  }

  void _swapPreview(
    Uint8List bytes,
    PdfBlockMap blocks,
    BriefLayout renderedLayout,
  ) {
    // The viewer is re-created for the new bytes; its scroll position and
    // zoom are put back in onViewerReady.
    if (_pdfController.isReady) {
      _pendingViewport = _pdfController.value.clone();
    }
    _inline.setBlocks(blocks, renderedLayout: renderedLayout);
    final usable = !blocks.isEmpty;
    final warnings = blocks.warnings.isEmpty
        ? null
        : 'Podgląd PDF: ${blocks.warnings.join(' ')}';
    setState(() {
      _pdfBytes = bytes;
      _previewRevision += 1;
      _previewLoading = false;
      _inlineReady = usable;
      _inlinePreviewFailed = !usable;
      _error = null;
      if (warnings != null) {
        _notice = warnings;
      } else if (!usable) {
        _notice = 'Serwer nie zwrócił mapy bloków, edycja tekstu w PDF jest niedostępna.';
      } else if (_notice != null && _notice == _previewWarnings) {
        _notice = null;
      }
      _previewWarnings = warnings;
    });
  }

  void _applyDeferredPreview() {
    if (_deferredPreview == null || !mounted) return;
    // The tap that ended the edit may still be in flight; replacing the
    // viewer right now would swallow its pointer-up.
    _deferredSwapTimer?.cancel();
    _deferredSwapTimer = Timer(
      const Duration(milliseconds: 250),
      _swapDeferredPreview,
    );
  }

  void _swapDeferredPreview() {
    final deferred = _deferredPreview;
    if (deferred == null || !mounted || _inline.isEditing) return;
    _deferredPreview = null;
    if (deferred.sequence == _previewSequence) {
      _swapPreview(deferred.bytes, deferred.blocks, deferred.layout);
    }
  }

  void _retryInlinePreview() {
    setState(() {
      _previewLoading = true;
      _inlinePreviewFailed = false;
      _error = null;
    });
    unawaited(_refreshDocumentPreview(++_previewSequence));
  }

  void _onInlineLayoutChanged(BriefLayout layout) {
    setState(() {
      _dirty = true;
      _error = null;
    });
    _scheduleDocumentPreview();
  }

  void _onInlineSelectionChanged(PdfBlock? block) {
    setState(() {
      if (block == null) {
        if (_selectedTarget?['kind'] == 'text') _selectedTarget = null;
        return;
      }
      _selectedElementId = null;
      _selectedArtworkId = null;
      _selectedTarget = block.aiTarget && !block.inserted
          ? {'kind': 'text', 'id': block.id}
          : null;
    });
  }

  void _onInlineError(String message) {
    setState(() => _error = message);
  }

  _EditorSnapshot _snapshot() => (
    document: Map<String, dynamic>.from(
      jsonDecode(jsonEncode(_document)) as Map<String, dynamic>,
    ),
    elements: _editorElements
        .map((element) => Map<String, dynamic>.from(element))
        .toList(),
    layout: _inline.layout.copy(),
  );

  void _recordHistory() {
    _undoHistory.add(_snapshot());
    if (_undoHistory.length > 50) _undoHistory.removeAt(0);
    _redoHistory.clear();
  }

  void _restoreSnapshot(_EditorSnapshot snapshot) {
    _inline.setLayout(snapshot.layout);
    setState(() {
      _document = snapshot.document;
      _editorElements = snapshot.elements;
      _selectedElementId = null;
      _selectedTarget = null;
      _dirty = true;
      _error = null;
      _notice = 'Przywrócono poprzedni stan. Zapisz PDF, aby zachować zmiany.';
    });
    _scheduleDocumentPreview();
  }

  void _undo() {
    _inline.commitEdit();
    if (_undoHistory.isEmpty || _busy) return;
    _redoHistory.add(_snapshot());
    _restoreSnapshot(_undoHistory.removeLast());
  }

  void _redo() {
    _inline.commitEdit();
    if (_redoHistory.isEmpty || _busy) return;
    _undoHistory.add(_snapshot());
    _restoreSnapshot(_redoHistory.removeLast());
  }

  void _selectElement(Map<String, dynamic> element) {
    _inline.select(null);
    setState(() {
      _selectedElementId = element['id']! as String;
      _selectedArtworkId = null;
      _selectedTarget = {
        'kind': element['type'] == 'image' ? 'image' : 'element',
        'id': element['id'],
      };
      _error = null;
    });
  }

  void _moveElement(Map<String, dynamic> element, Offset delta, Size pageSize) {
    final id = element['id'];
    final index = _editorElements.indexWhere((item) => item['id'] == id);
    if (index < 0) return;
    final current = _editorElements[index];
    final width = (current['width'] as num).toDouble();
    final height = (current['height'] as num).toDouble();
    final x = ((current['x'] as num).toDouble() + delta.dx / pageSize.width)
        .clamp(0.0, 1 - width);
    final y = ((current['y'] as num).toDouble() + delta.dy / pageSize.height)
        .clamp(0.0, 1 - height);
    setState(() {
      current['x'] = x;
      current['y'] = y;
      _dirty = true;
      _selectedElementId = id as String;
      _error = null;
    });
  }

  void _resizeElement(
    Map<String, dynamic> element,
    Offset delta,
    Size pageSize,
  ) {
    final index = _editorElements.indexWhere(
      (item) => item['id'] == element['id'],
    );
    if (index < 0) return;
    final current = _editorElements[index];
    final x = (current['x'] as num).toDouble();
    final y = (current['y'] as num).toDouble();
    final oldWidth = (current['width'] as num).toDouble();
    final oldHeight = (current['height'] as num).toDouble();
    final minimumWidth = current['type'] == 'text' ? 0.1 : 0.02;
    final minimumHeight = current['type'] == 'text' ? 0.04 : 0.02;
    setState(() {
      current['width'] = (oldWidth + delta.dx / pageSize.width).clamp(
        minimumWidth,
        1 - x,
      );
      current['height'] = (oldHeight + delta.dy / pageSize.height).clamp(
        minimumHeight,
        1 - y,
      );
      _dirty = true;
      _selectedElementId = element['id']! as String;
    });
  }

  void _placeElement(int pageNumber, double x, double y) {
    final mode = _placementMode;
    if (mode == null) return;
    if (mode == 'text') {
      unawaited(_createTextElement(pageNumber, x, y));
      return;
    }
    if (mode == 'shape') {
      _placeShape(pageNumber, x, y);
      return;
    }
    final fileId = _selectedFileId;
    if (fileId == null) {
      setState(() => _error = 'Najpierw wybierz zdjęcie do dodania.');
      return;
    }
    const width = 0.3;
    const height = 0.2;
    final placedX = x.clamp(0.0, 1 - width).toDouble();
    final placedY = y.clamp(0.0, 1 - height).toDouble();
    final element = {
      'id': _requestKey(),
      'type': 'image',
      'page': pageNumber,
      'x': placedX,
      'y': placedY,
      'width': width,
      'height': height,
      'fileId': fileId,
    };
    _recordHistory();
    setState(() {
      _editorElements.add(element);
      _selectedElementId = element['id']! as String;
      _selectedTarget = {'kind': 'image', 'id': element['id']};
      _selectedArtworkId = null;
      _placementMode = null;
      _placement = (page: pageNumber, x: placedX, y: placedY);
      _dirty = true;
      _notice = 'Zdjęcie umieszczono na stronie. Zmiana jest widoczna od razu.';
    });
  }

  void _placeShape(int pageNumber, double x, double y) {
    const width = 0.28;
    const height = 0.18;
    final placedX = x.clamp(0.0, 1 - width).toDouble();
    final placedY = y.clamp(0.0, 1 - height).toDouble();
    final shape = _pendingShape ?? 'rectangle';
    final element = {
      'id': _requestKey(),
      'type': 'shape',
      'shape': shape,
      'page': pageNumber,
      'x': placedX,
      'y': placedY,
      'width': width,
      'height': height,
      'color': '#2563EB',
    };
    _recordHistory();
    setState(() {
      _editorElements.add(element);
      _selectedElementId = element['id']! as String;
      _selectedTarget = {'kind': 'element', 'id': element['id']};
      _selectedArtworkId = null;
      _placementMode = null;
      _pendingShape = null;
      _placement = (page: pageNumber, x: placedX, y: placedY);
      _dirty = true;
      _notice =
          'Dodano kształt. Możesz go przesunąć, skalować lub zmienić kolor.';
    });
  }

  Future<void> _createTextElement(int pageNumber, double x, double y) async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Tekst · strona $pageNumber'),
        content: SizedBox(
          width: 560,
          child: TextField(
            controller: controller,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            maxLength: 2000,
            decoration: const InputDecoration(
              hintText: 'Wpisz tekst do umieszczenia na stronie',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Dodaj'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text == null || text.isEmpty || !mounted) return;
    const width = 0.7;
    const height = 0.12;
    final placedX = x.clamp(0.0, 1 - width).toDouble();
    final placedY = y.clamp(0.0, 1 - height).toDouble();
    final element = {
      'id': _requestKey(),
      'type': 'text',
      'page': pageNumber,
      'x': placedX,
      'y': placedY,
      'width': width,
      'height': height,
      'text': text,
      'fontSize': 12,
      'color': '#0F172A',
      'fontFamily': 'sans',
      'bold': false,
      'italic': false,
      'underline': false,
      'strike': false,
      'align': 'left',
    };
    _recordHistory();
    setState(() {
      _editorElements.add(element);
      _selectedElementId = element['id']! as String;
      _selectedTarget = {'kind': 'element', 'id': element['id']};
      _selectedArtworkId = null;
      _placementMode = null;
      _placement = (page: pageNumber, x: placedX, y: placedY);
      _dirty = true;
      _notice = 'Tekst dodano do strony. Wybierz „Edytuj tekst / styl”, aby zmienić jego wygląd.';
    });
  }

  Future<void> _selectImage() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['png', 'jpg', 'jpeg'],
      );
      if (result.isEmpty) return;
      final picked = result.single;
      final bytes = await picked.readAsBytes();
      await _stageImage(picked.name, bytes);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _pasteImage() async {
    if (_busy || _loading || _externalPdf) return;
    try {
      final image = await _clipboard.read();
      if (image == null) {
        throw const ApiException(
          'CLIPBOARD_IMAGE_REQUIRED',
          'Schowek nie zawiera zdjęcia lub przeglądarka nie udostępnia schowka. Użyj „Wstaw zdjęcie”.',
        );
      }
      await _stageImage(image.name, image.bytes);
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się wkleić zdjęcia: $error');
      }
    }
  }

  Future<void> _stageImage(String filename, Uint8List bytes) async {
    if (!mounted || _busy) return;
    final mimeType = communityImageMimeType(bytes);
    if (mimeType != 'image/png' && mimeType != 'image/jpeg') {
      throw const ApiException('INVALID_IMAGE', 'Użyj zdjęcia PNG lub JPEG.');
    }
    setState(() => _busy = true);
    try {
      final response = await widget.api.uploadWorkspaceFile(
        collection: 'projects',
        ownerId: widget.project.id,
        filename: filename,
        bytes: bytes,
      );
      final file = response['file'];
      if (file is! Map<String, dynamic> || file['id'] is! String) {
        throw const ApiException(
          'INVALID_FILE_RESPONSE',
          'Serwer nie zapisał zdjęcia.',
        );
      }
      if (!mounted) return;
      _inline.select(null);
      setState(() {
        _selectedFileId = file['id']! as String;
        _editorImages[file['id']! as String] = bytes;
        _placementMode = 'image';
        _pendingShape = null;
        _placement = null;
        _error = null;
        _notice = 'Zdjęcie dodano do załączników. Kliknij stronę PDF, aby je umieścić.';
      });
      widget.onChanged();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editElement(Map<String, dynamic> element) async {
    final isText = element['type'] == 'text';
    final isShape = element['type'] == 'shape';
    final textController = TextEditingController(
      text: element['text'] as String? ?? '',
    );
    final fontSizeController = TextEditingController(
      text: ((element['fontSize'] as num?)?.toDouble() ?? 12).toString(),
    );
    final colorController = TextEditingController(
      text: element['color'] as String? ?? '#0F172A',
    );
    var fontFamily = switch (element['fontFamily']) {
      'serif' => 'serif',
      'mono' => 'mono',
      _ => 'sans',
    };
    var bold = element['bold'] == true;
    var italic = element['italic'] == true;
    var underline = element['underline'] == true;
    var strike = element['strike'] == true;
    var align = switch (element['align']) {
      'center' => 'center',
      'right' => 'right',
      'justify' => 'justify',
      _ => 'left',
    };
    var shape = switch (element['shape']) {
      'ellipse' => 'ellipse',
      'line' => 'line',
      'arrow' => 'arrow',
      _ => 'rectangle',
    };
    final fields = <String, TextEditingController>{
      'x': TextEditingController(
        text: ((element['x'] as num) * 100).round().toString(),
      ),
      'y': TextEditingController(
        text: ((element['y'] as num) * 100).round().toString(),
      ),
      'width': TextEditingController(
        text: ((element['width'] as num) * 100).round().toString(),
      ),
      'height': TextEditingController(
        text: ((element['height'] as num) * 100).round().toString(),
      ),
    };
    final updated = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(
            isText
                ? 'Edytuj tekst'
                : isShape
                ? 'Edytuj kształt'
                : 'Edytuj zdjęcie',
          ),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (element['type'] == 'text') ...[
                    TextField(
                      controller: textController,
                      minLines: 2,
                      maxLines: 6,
                      maxLength: 2000,
                      decoration: const InputDecoration(labelText: 'Tekst'),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('pdf-text-font-${element['id']}'),
                            initialValue: fontFamily,
                            decoration: const InputDecoration(
                              labelText: 'Krój pisma',
                              isDense: true,
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'sans',
                                child: Text('Bezszeryfowa'),
                              ),
                              DropdownMenuItem(
                                value: 'serif',
                                child: Text('Szeryfowa'),
                              ),
                              DropdownMenuItem(
                                value: 'mono',
                                child: Text('Monospace'),
                              ),
                            ],
                            onChanged: (value) {
                              if (value != null) {
                                setDialogState(() => fontFamily = value);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 120,
                          child: TextField(
                            controller: fontSizeController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Rozmiar (pt)',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    TextField(
                      controller: colorController,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'Kolor tekstu (#RRGGBB)',
                        helperText: 'Przykład: #1E293B',
                      ),
                    ),
                    DropdownButtonFormField<String>(
                      key: ValueKey('pdf-text-align-${element['id']}'),
                      initialValue: align,
                      decoration: const InputDecoration(
                        labelText: 'Wyrównanie',
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'left',
                          child: Text('Do lewej'),
                        ),
                        DropdownMenuItem(
                          value: 'center',
                          child: Text('Wyśrodkuj'),
                        ),
                        DropdownMenuItem(
                          value: 'right',
                          child: Text('Do prawej'),
                        ),
                        DropdownMenuItem(
                          value: 'justify',
                          child: Text('Wyjustuj'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setDialogState(() => align = value);
                        }
                      },
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Pogrubienie'),
                      value: bold,
                      onChanged: (value) =>
                          setDialogState(() => bold = value ?? false),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Kursywa'),
                      value: italic,
                      onChanged: (value) =>
                          setDialogState(() => italic = value ?? false),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Podkreślenie'),
                      value: underline,
                      onChanged: (value) =>
                          setDialogState(() => underline = value ?? false),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Przekreślenie'),
                      value: strike,
                      onChanged: (value) =>
                          setDialogState(() => strike = value ?? false),
                    ),
                    const Divider(height: 24),
                  ],
                  if (isShape) ...[
                    DropdownButtonFormField<String>(
                      key: ValueKey('pdf-shape-kind-${element['id']}'),
                      initialValue: shape,
                      decoration: const InputDecoration(
                        labelText: 'Kształt',
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'rectangle',
                          child: Text('Prostokąt'),
                        ),
                        DropdownMenuItem(
                          value: 'ellipse',
                          child: Text('Elipsa'),
                        ),
                        DropdownMenuItem(value: 'line', child: Text('Linia')),
                        DropdownMenuItem(
                          value: 'arrow',
                          child: Text('Strzałka'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setDialogState(() => shape = value);
                        }
                      },
                    ),
                    TextField(
                      controller: colorController,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'Kolor kształtu (#RRGGBB)',
                        helperText: 'Przykład: #2563EB',
                      ),
                    ),
                    const Divider(height: 24),
                  ],
                  for (final entry in fields.entries)
                    TextField(
                      controller: entry.value,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText:
                            '${switch (entry.key) {
                              'x' => 'Pozycja X',
                              'y' => 'Pozycja Y',
                              'width' => 'Szerokość',
                              _ => 'Wysokość',
                            }} (%)',
                        helperText: 'Względem strony PDF',
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Zastosuj'),
            ),
          ],
        ),
      ),
    );
    if (updated == true && mounted) {
      try {
        final values = fields.map((key, controller) {
          final parsed = double.parse(controller.text) / 100;
          if (parsed < 0 ||
              parsed > 1 ||
              (key != 'x' && key != 'y' && parsed == 0)) {
            throw const FormatException();
          }
          return MapEntry(key, parsed);
        });
        if ((values['x']! + values['width']! > 1) ||
            (values['y']! + values['height']! > 1)) {
          throw const FormatException();
        }
        if (isText && textController.text.trim().isEmpty) {
          throw const FormatException();
        }
        final fontSize = double.parse(fontSizeController.text);
        final color = colorController.text.trim().toUpperCase();
        if ((isText && (fontSize < 6 || fontSize > 48)) ||
            ((isText || isShape) &&
                !RegExp(r'^#[0-9A-F]{6}$').hasMatch(color))) {
          throw const FormatException();
        }
        _recordHistory();
        setState(() {
          element.addAll(values);
          if (isText) {
            element.addAll({
              'text': textController.text.trim(),
              'fontSize': fontSize,
              'color': color,
              'fontFamily': fontFamily,
              'bold': bold,
              'italic': italic,
              'underline': underline,
              'strike': strike,
              'align': align,
            });
          } else if (isShape) {
            element.addAll({'shape': shape, 'color': color});
          }
          _dirty = true;
          _notice = isText
              ? 'Zmieniono tekst lub formatowanie. Zapisz PDF.'
              : isShape
              ? 'Zmieniono kształt. Zapisz PDF.'
              : 'Zmieniono pozycję lub rozmiar zdjęcia. Zapisz PDF.';
        });
      } on FormatException {
        setState(
          () => _error = 'Sprawdź położenie i rozmiar (1–100%), kolor #RRGGBB oraz rozmiar tekstu 6–48 pt.',
        );
      }
    }
    textController.dispose();
    fontSizeController.dispose();
    colorController.dispose();
    for (final controller in fields.values) {
      controller.dispose();
    }
  }

  Future<void> _saveChanges() async {
    _inline.commitEdit();
    final analysisId = _analysisId;
    final updatedAt = _sourceUpdatedAt;
    if (_busy || !_dirty) return;
    _previewTimer?.cancel();
    _previewSequence += 1;
    if (analysisId == null || updatedAt == null) {
      setState(
        () => _error = 'Brakuje wersji źródłowej PDF. Odśwież dokument.',
      );
      return;
    }
    final viewport = _pdfController.isReady
        ? _pdfController.value.clone()
        : null;
    setState(() {
      _busy = true;
      _previewLoading = false;
      _error = null;
      _notice = null;
    });
    try {
      await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-editor/save',
        method: 'POST',
        data: {
          'sourceAnalysisId': analysisId,
          'sourceUpdatedAt': updatedAt,
          'document': _document,
          'editorElements': _editorElements,
          if (!_externalPdf) 'layout': _inline.layout.toJson(),
        },
      );
      await _loadDocument(restoreViewport: viewport);
      if (!mounted || _error != null) return;
      setState(
        () => _notice =
            'Zapisano nową wersję PDF. Poprzedni plik pozostał w załącznikach.',
      );
      _notifyDocumentChanged();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runPageTool(String action) async {
    final analysisId = _analysisId;
    final updatedAt = _sourceUpdatedAt;
    final page = _currentPageNumber;
    if (_busy || _loading || analysisId == null || updatedAt == null) return;
    if (_dirty || _inline.hasPendingTextChange) {
      setState(() => _error = 'Najpierw zapisz bieżące zmiany w PDF.');
      return;
    }
    if (action == 'deletePage') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Usunąć stronę $page?'),
          content: const Text(
            'Zapisze się nowa wersja PDF. Poprzednia wersja pozostanie w załącznikach.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Usuń stronę'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    final operation = switch (action) {
      'insertBlankPage' => {'action': action, 'afterPage': page},
      'duplicatePage' => {'action': action, 'page': page},
      'deletePage' => {'action': action, 'page': page},
      'rotatePage' => {'action': action, 'page': page, 'degrees': 90},
      _ => throw ArgumentError.value(action, 'action', 'Unknown PDF page tool'),
    };
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-editor/pages',
        method: 'POST',
        data: {
          'sourceAnalysisId': analysisId,
          'sourceUpdatedAt': updatedAt,
          'operation': operation,
        },
      );
      await _loadDocument();
      if (!mounted || _error != null) return;
      final message = switch (action) {
        'insertBlankPage' => 'Dodano pustą stronę za stroną $page.',
        'duplicatePage' => 'Zduplikowano stronę $page.',
        'deletePage' => 'Usunięto stronę $page.',
        'rotatePage' => 'Obrócono stronę $page o 90°.',
        _ => 'Zmieniono strony PDF.',
      };
      setState(() => _notice = '$message Zapisano nową wersję PDF.');
      _notifyDocumentChanged();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _pageToolButton({
    required String action,
    required String label,
    required IconData icon,
    bool actionEnabled = true,
  }) => OutlinedButton.icon(
    key: ValueKey('pdf-page-tool-$action'),
    onPressed: !_busy && !_loading && _pdfBytes != null && actionEnabled
        ? () => _runPageTool(action)
        : null,
    icon: Icon(icon),
    label: Text(label),
  );

  List<Widget> _pageToolButtons() => [
    _pageToolButton(
      action: 'insertBlankPage',
      label: 'Wstaw stronę',
      icon: Icons.note_add_outlined,
    ),
    _pageToolButton(
      action: 'duplicatePage',
      label: 'Duplikuj stronę',
      icon: Icons.control_point_duplicate_outlined,
      actionEnabled: _pageCount < 500,
    ),
    _pageToolButton(
      action: 'deletePage',
      label: 'Usuń stronę',
      icon: Icons.delete_outline,
      actionEnabled: _pageCount > 1,
    ),
    _pageToolButton(
      action: 'rotatePage',
      label: 'Obróć stronę',
      icon: Icons.rotate_90_degrees_cw_outlined,
    ),
  ];

  Widget _shapeToolButton({
    required String shape,
    required String label,
    required IconData icon,
  }) => OutlinedButton.icon(
    key: ValueKey('pdf-shape-tool-$shape'),
    onPressed: _busy || _loading ? null : () => _startShapePlacement(shape),
    icon: Icon(icon),
    label: Text(label),
  );

  void _startShapePlacement(String shape) {
    _inline.select(null);
    setState(() {
      _pendingShape = shape;
      _placementMode = 'shape';
      _placement = null;
      _notice = 'Kliknij miejsce na stronie, aby dodać kształt.';
    });
  }

  int get _currentPageNumber =>
      _pdfController.isReady ? _pdfController.pageNumber ?? 1 : 1;

  Future<void> _openInOnlyOffice() async {
    final analysisId = _analysisId;
    if (_busy || analysisId == null || !_onlyOfficeEnabled) return;
    if (_dirty || _inline.hasPendingTextChange) {
      setState(
        () => _error =
            'Zapisz bieżące zmiany przed otwarciem pełnego edytora PDF.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await openOnlyOfficePdfEditor(
        widget.api,
        projectId: widget.project.id,
        analysisId: analysisId,
      );
      if (!mounted) return;
      setState(() {
        _notice = 'PDF otwarto w ONLYOFFICE. Zapis w edytorze automatycznie utworzy nową wersję w projekcie.';
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshExternalPdf() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _loadDocument();
      if (!mounted) return;
      if (_error == null) {
        setState(
          () =>
              _notice = 'Odświeżono podgląd najnowszej wersji PDF z projektu.',
        );
        _notifyDocumentChanged();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendPrompt() async {
    final message = _prompt.text.trim();
    final analysisId = _analysisId;
    if (_busy || _externalPdf || _conversationLoading) return;
    if (_conversationTargetsAnotherDocument) {
      setState(() => _error = 'Ten temat należy do innego dokumentu PDF.');
      return;
    }
    if (_dirty || _inline.hasPendingTextChange) {
      setState(
        () => _error = 'Zapisz ręczne zmiany PDF przed wysłaniem prośby do AI.',
      );
      return;
    }
    if (analysisId == null || message.length < 5) {
      setState(() => _error = 'Opisz zmianę w co najmniej 5 znakach.');
      return;
    }
    final topicId = _conversation.activeTopic.id;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _messages.add((text: message, user: true));
      _prompt.clear();
    });
    try {
      final response = await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-edits',
        method: 'POST',
        data: {
          'requestKey': _requestKey(),
          'sourceAnalysisId': analysisId,
          'message': message,
          if (_selectedArtworkId != null) 'artworkId': _selectedArtworkId,
          if (_selectedTarget != null) 'target': _selectedTarget,
        },
      );
      final initial = response['analysis'];
      if (initial is! Map<String, dynamic> || initial['id'] is! String) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie potwierdził rozpoczęcia edycji.',
        );
      }
      final jobId = initial['id']! as String;
      for (var attempt = 0; attempt < 150 && mounted; attempt += 1) {
        final result = await widget.api.request(
          '/workspace/analyses/${Uri.encodeComponent(jobId)}',
        );
        final analysis = result['analysis'];
        if (analysis is! Map<String, dynamic> ||
            analysis['status'] is! String) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Serwer zwrócił nieprawidłowy status edycji.',
          );
        }
        final status = analysis['status']! as String;
        if (status == 'COMPLETED') {
          await _loadDocument();
          if (!mounted || _error != null) return;
          setState(() {
            _messages.add((
              text: 'Zapisano zmiany i zaktualizowano PDF.',
              user: false,
            ));
            _notice =
                'PDF zapisany. Poprzednia wersja pozostaje w załącznikach.';
          });
          _notifyDocumentChanged();
          await _recordExchange(
            topicId,
            message,
            'Zapisano zmiany i zaktualizowano PDF.',
          );
          return;
        }
        if (status == 'FAILED' || status == 'UNKNOWN') {
          final message = analysis['errorMessage'];
          throw ApiException(
            analysis['errorCode'] is String
                ? analysis['errorCode']! as String
                : 'PROJECT_BRIEF_EDIT_FAILED',
            message is String && message.trim().isNotEmpty
                ? message.trim()
                : status == 'UNKNOWN'
                ? 'Serwer nie potwierdził wyniku edycji. Sprawdź stan dokumentu przed ponowieniem.'
                : 'Serwer oznaczył edycję jako nieudaną, ale nie podał przyczyny. Sprawdź, czy zmiany zostały zapisane.',
          );
        }
        if (status != 'QUEUED' && status != 'RUNNING') {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Serwer zwrócił nieznany status edycji.',
          );
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      if (mounted) {
        setState(() {
          _error = 'Edycja nadal trwa. Nie wysyłaj tej samej prośby ponownie.';
        });
        await _recordExchange(
          topicId,
          message,
          'Edycja nadal trwa. Sprawdź stan przed ponowieniem.',
        );
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
        await _recordExchange(
          topicId,
          message,
          'Edycja nie została potwierdzona: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _artworkPicker() => SizedBox(
    height: 118,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: _artworks.length,
      separatorBuilder: (context, index) => const SizedBox(width: 8),
      itemBuilder: (context, index) {
        final artwork = _artworks[index];
        final id = artwork['id']! as String;
        final bytes = _artworkBytes[id];
        final selected = _selectedArtworkId == id;
        return InkWell(
          onTap: _busy
              ? null
              : () => setState(() {
                  _selectedArtworkId = selected ? null : id;
                  _selectedTarget = null;
                  _error = null;
                }),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 140,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).dividerColor,
                width: selected ? 2 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: bytes == null
                      ? const Center(child: Icon(Icons.image_not_supported))
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.memory(bytes, fit: BoxFit.cover),
                        ),
                ),
                const SizedBox(height: 4),
                Text(
                  _artworkTitles[index],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  List<Widget> _pageOverlayWidgets(
    BuildContext context,
    Rect pageRect,
    PdfPage page,
  ) {
    final children = <Widget>[
      if (_externalPdf)
        Positioned.fill(
          child: PdfOverlayInteractionRegion(
            onTap: (details) =>
                _onPageBackgroundTap(page, pageRect, details.localPosition),
            child: const SizedBox.expand(),
          ),
        )
      else
        BriefBlockPageLayer(
          key: ValueKey('brief-layer-${page.pageNumber}'),
          controller: _inline,
          pageNumber: page.pageNumber,
          pageSize: pageRect.size,
          fallbackPageWidth: page.width,
          interactive: _inlineInteractive,
          tapRegionBuilder: (context, child, onTap) =>
              PdfOverlayInteractionRegion(
                onTap: (details) => onTap(details.localPosition),
                child: child,
              ),
          onBackgroundTap: (local) =>
              _onPageBackgroundTap(page, pageRect, local),
        ),
    ];

    for (final element in _editorElements.where(
      (item) => item['page'] == page.pageNumber,
    )) {
      final id = element['id']! as String;
      final selected = id == _selectedElementId;
      final isText = element['type'] == 'text';
      final isShape = element['type'] == 'shape';
      final x = (element['x'] as num).toDouble();
      final y = (element['y'] as num).toDouble();
      final width = (element['width'] as num).toDouble();
      final height = (element['height'] as num).toDouble();
      final imageBytes = isText || isShape
          ? null
          : _editorImages[element['fileId'] as String?];
      final fontScale = pageRect.width / page.width;
      final rawColor = isText || isShape
          ? element['color'] as String? ?? '#0F172A'
          : '';
      final color = rawColor.length == 7
          ? Color(int.parse(rawColor.substring(1), radix: 16) | 0xFF000000)
          : Colors.black;
      children.add(
        Positioned(
          left: x * pageRect.width,
          top: y * pageRect.height,
          width: width * pageRect.width,
          height: height * pageRect.height,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _selectElement(element),
            onDoubleTap: () => _editElement(element),
            onPanStart: (_) {
              _recordHistory();
              _selectElement(element);
            },
            onPanUpdate: (details) => _moveElement(
              element,
              details.delta,
              Size(pageRect.width, pageRect.height),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(
                  color: selected
                      ? Theme.of(context).colorScheme.primary
                      : Colors.transparent,
                  width: selected ? 2 : 0,
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (isText)
                    Padding(
                      padding: const EdgeInsets.all(3),
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: Text(
                          element['text']! as String,
                          style: TextStyle(
                            color: color,
                            fontSize:
                                ((element['fontSize'] as num).toDouble() *
                                        fontScale)
                                    .clamp(6.0, 96.0),
                            fontFamily: switch (element['fontFamily']) {
                              'serif' => 'serif',
                              'mono' => 'monospace',
                              _ => 'sans-serif',
                            },
                            fontWeight: element['bold'] == true
                                ? FontWeight.bold
                                : FontWeight.normal,
                            fontStyle: element['italic'] == true
                                ? FontStyle.italic
                                : FontStyle.normal,
                            decoration: TextDecoration.combine([
                              if (element['underline'] == true)
                                TextDecoration.underline,
                              if (element['strike'] == true)
                                TextDecoration.lineThrough,
                            ]),
                          ),
                          textAlign: switch (element['align']) {
                            'center' => TextAlign.center,
                            'right' => TextAlign.right,
                            'justify' => TextAlign.justify,
                            _ => TextAlign.left,
                          },
                          overflow: TextOverflow.clip,
                        ),
                      ),
                    )
                  else if (isShape)
                    _shapePreview(element, color)
                  else if (imageBytes != null)
                    Image.memory(imageBytes, fit: BoxFit.fill)
                  else
                    const Center(child: Icon(Icons.image_not_supported)),
                  if (selected)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (_) {
                          _recordHistory();
                          _selectElement(element);
                        },
                        onPanUpdate: (details) => _resizeElement(
                          element,
                          details.delta,
                          Size(pageRect.width, pageRect.height),
                        ),
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primary,
                            border: Border.all(color: Colors.white, width: 2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Icon(
                            Icons.drag_handle,
                            size: 12,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (!_externalPdf) {
      children.add(
        BriefBlockEditorField(
          key: ValueKey('brief-editor-${page.pageNumber}'),
          controller: _inline,
          pageNumber: page.pageNumber,
          pageSize: pageRect.size,
          fallbackPageWidth: page.width,
        ),
      );
    }
    return children;
  }

  bool get _inlineInteractive =>
      _inlineReady && _placementMode == null && !_busy && !_externalPdf;

  /// A tap on a page that did not hit a text block: places the pending
  /// element or just clears the selection.
  bool _onPageBackgroundTap(PdfPage page, Rect pageRect, Offset local) {
    if (_placementMode != null) {
      _placeElement(
        page.pageNumber,
        (local.dx / pageRect.width).clamp(0.0, 1.0),
        (local.dy / pageRect.height).clamp(0.0, 1.0),
      );
      return true;
    }
    _inline.select(null);
    if (_selectedElementId != null) {
      setState(() {
        _selectedElementId = null;
        _selectedTarget = null;
      });
    }
    return false;
  }

  /// Lets space, Home, End and the like reach the in-place text field
  /// instead of the viewer's page navigation shortcuts.
  bool? _viewerOnKey(
    PdfViewerKeyHandlerParams params,
    LogicalKeyboardKey key,
    bool isRealKeyPress,
  ) => _inline.isEditing ? false : null;

  void _onViewerReady(PdfDocument document, PdfViewerController controller) {
    if (!mounted) return;
    final viewport = _pendingViewport;
    _pendingViewport = null;
    setState(() {
      _pageCount = document.pages.length;
    });
    if (viewport != null) {
      unawaited(controller.goTo(viewport, duration: Duration.zero));
    }
  }

  void _deleteSelectedElement() {
    final id = _selectedElementId;
    if (id == null || _busy) return;
    final index = _editorElements.indexWhere((element) => element['id'] == id);
    if (index < 0) return;
    _recordHistory();
    setState(() {
      _editorElements.removeAt(index);
      _selectedElementId = null;
      _selectedTarget = null;
      _dirty = true;
      _notice = 'Usunięto zaznaczony element z podglądu PDF.';
    });
  }

  void _moveLayer(Map<String, dynamic> element, int direction) {
    final index = _editorElements.indexOf(element);
    final destination = index + direction;
    if (_busy ||
        index < 0 ||
        destination < 0 ||
        destination >= _editorElements.length) {
      return;
    }
    _recordHistory();
    setState(() {
      _editorElements.removeAt(index);
      _editorElements.insert(destination, element);
      _selectedElementId = element['id']! as String;
      _selectedTarget = {
        'kind': element['type'] == 'image' ? 'image' : 'element',
        'id': element['id'],
      };
      _dirty = true;
      _notice = direction > 0
          ? 'Przesunięto element wyżej w kolejności warstw.'
          : 'Przesunięto element niżej w kolejności warstw.';
    });
  }

  Widget _shapePreview(Map<String, dynamic> element, Color color) {
    switch (element['shape']) {
      case 'ellipse':
        return DecoratedBox(
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        );
      case 'line':
      case 'arrow':
        return CustomPaint(
          painter: _PdfOverlayShapePainter(
            color: color,
            arrow: element['shape'] == 'arrow',
          ),
          child: const SizedBox.expand(),
        );
      default:
        return DecoratedBox(decoration: BoxDecoration(color: color));
    }
  }

  Widget _pdfToolbar({required bool compact}) => _externalPdf
      ? Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ..._pageToolButtons(),
            if (_onlyOfficeEnabled)
              FilledButton.icon(
                onPressed: _busy ? null : _openInOnlyOffice,
                icon: const Icon(Icons.open_in_new),
                label: const Text('Otwórz ponownie w ONLYOFFICE'),
              ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _refreshExternalPdf,
              icon: const Icon(Icons.refresh),
              label: const Text('Odśwież podgląd'),
            ),
            if (_busy)
              const Chip(
                avatar: SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                label: Text('Przetwarzanie…'),
              ),
          ],
        )
      : _nativePdfToolbar(compact: compact);

  /// [compact] (narrow screens) keeps the actions in one horizontally
  /// scrolling row with the save button pinned, so the header does not eat the
  /// little height the viewer has there.
  Widget _nativePdfToolbar({required bool compact}) => ListenableBuilder(
    listenable: _inline,
    builder: (context, _) {
      final selectedIsText = _editorElements.any(
        (element) =>
            element['id'] == _selectedElementId && element['type'] == 'text',
      );
      final actions = <Widget>[
        ..._pageToolButtons(),
        if (_onlyOfficeEnabled)
          OutlinedButton.icon(
            onPressed: _busy ? null : _openInOnlyOffice,
            icon: const Icon(Icons.open_in_new),
            label: const Text('Otwórz pełny edytor PDF'),
          ),
        IconButton(
          tooltip: 'Cofnij',
          onPressed:
              (_undoHistory.isEmpty && !_inline.hasPendingTextChange) || _busy
              ? null
              : _undo,
          icon: const Icon(Icons.undo),
        ),
        IconButton(
          tooltip: 'Ponów',
          onPressed: _redoHistory.isEmpty || _busy ? null : _redo,
          icon: const Icon(Icons.redo),
        ),
        OutlinedButton.icon(
          onPressed: _busy
              ? null
              : () => setState(() {
                  _placementMode = null;
                  _pendingShape = null;
                  _placement = null;
                  _notice = 'Tryb zaznaczania. Kliknij element na stronie PDF.';
                }),
          icon: const Icon(Icons.near_me_outlined),
          label: const Text('Zaznacz'),
        ),
        OutlinedButton.icon(
          onPressed: _busy || _loading
              ? null
              : () {
                  _inline.select(null);
                  setState(() {
                    _placementMode = 'text';
                    _pendingShape = null;
                    _placement = null;
                    _notice = 'Kliknij miejsce na stronie, aby dodać tekst.';
                  });
                },
          icon: const Icon(Icons.text_fields),
          label: const Text('Wstaw tekst'),
        ),
        _shapeToolButton(
          shape: 'rectangle',
          label: 'Prostokąt',
          icon: Icons.rectangle_outlined,
        ),
        _shapeToolButton(
          shape: 'ellipse',
          label: 'Elipsa',
          icon: Icons.circle_outlined,
        ),
        _shapeToolButton(
          shape: 'line',
          label: 'Linia',
          icon: Icons.horizontal_rule,
        ),
        _shapeToolButton(
          shape: 'arrow',
          label: 'Strzałka',
          icon: Icons.arrow_right_alt,
        ),
        OutlinedButton.icon(
          onPressed: _busy || _loading ? null : _selectImage,
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: const Text('Wstaw zdjęcie'),
        ),
        OutlinedButton.icon(
          onPressed: _busy || _loading ? null : _pasteImage,
          icon: const Icon(Icons.content_paste),
          label: const Text('Wklej zdjęcie'),
        ),
        OutlinedButton.icon(
          onPressed: _selectedElementId == null || _busy
              ? null
              : () {
                  final selected = _editorElements.firstWhere(
                    (element) => element['id'] == _selectedElementId,
                  );
                  _editElement(selected);
                },
          icon: const Icon(Icons.tune),
          label: Text(
            selectedIsText
                ? 'Edytuj tekst / styl'
                : _editorElements.any(
                    (element) =>
                        element['id'] == _selectedElementId &&
                        element['type'] == 'shape',
                  )
                ? 'Edytuj kształt'
                : 'Edytuj zdjęcie',
          ),
        ),
        IconButton(
          tooltip: 'Usuń zaznaczenie',
          onPressed: _selectedElementId == null ? null : _deleteSelectedElement,
          icon: const Icon(Icons.delete_outline),
        ),
        BriefHiddenBlocksButton(
          controller: _inline,
          enabled: !_busy && !_loading && _inlineReady,
        ),
      ];
      final save = FilledButton.icon(
        onPressed: _busy || !(_dirty || _inline.hasPendingTextChange)
            ? null
            : _saveChanges,
        icon: const Icon(Icons.save_outlined),
        label: Text(_busy ? 'Zapisuję…' : 'Zapisz PDF'),
      );
      final pending = <Widget>[
        if (_placementMode != null)
          InputChip(
            avatar: Icon(switch (_placementMode) {
              'text' => Icons.text_fields,
              'shape' => Icons.category_outlined,
              _ => Icons.image,
            }),
            label: Text(switch (_placementMode) {
              'text' => 'Wybierz miejsce tekstu',
              'shape' => 'Wybierz miejsce kształtu',
              _ => 'Wybierz miejsce zdjęcia',
            }),
            onDeleted: () => setState(() {
              _placementMode = null;
              _pendingShape = null;
              _placement = null;
            }),
          ),
        if (_dirty || _inline.hasPendingTextChange)
          const Chip(
            avatar: Icon(Icons.pending_actions),
            label: Text('Niezapisane zmiany'),
          ),
      ];
      final inlineStatus = <Widget>[
        if (!_inlineReady && _previewLoading)
          const Chip(
            avatar: SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            label: Text('Przygotowuję edycję tekstu…'),
          ),
        if (_inlinePreviewFailed)
          ActionChip(
            avatar: const Icon(Icons.refresh, size: 18),
            label: const Text('Edycja tekstu niedostępna. Spróbuj ponownie'),
            onPressed: _retryInlinePreview,
          ),
      ];
      if (!compact) {
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [...actions, save, ...pending, ...inlineStatus],
        );
      }
      // The transient preparation status goes first so it stays visible; the
      // chips that come and go with edits go last so they never shift buttons.
      return Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final child in [
                    ...inlineStatus,
                    ...actions,
                    ...pending,
                  ]) ...[child, const SizedBox(width: 8)],
                ],
              ),
            ),
          ),
          save,
        ],
      );
    },
  );

  Widget _editorElementsPanel() {
    if (_editorElements.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      initiallyExpanded: true,
      title: Text('Elementy dodane do PDF (${_editorElements.length})'),
      children: [
        for (final entry in _editorElements.asMap().entries)
          ListTile(
            leading: Icon(switch (entry.value['type']) {
              'image' => Icons.image_outlined,
              'shape' => Icons.category_outlined,
              _ => Icons.text_fields,
            }),
            title: Text(
              switch (entry.value['type']) {
                'image' => 'Zdjęcie · strona ${entry.value['page']}',
                'shape' =>
                  '${switch (entry.value['shape']) {
                    'ellipse' => 'Elipsa',
                    'line' => 'Linia',
                    'arrow' => 'Strzałka',
                    _ => 'Prostokąt',
                  }} · strona ${entry.value['page']}',
                _ => entry.value['text'] as String,
              },
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              'Warstwa ${entry.key + 1} · ${((entry.value['x'] as num) * 100).round()}%, ${((entry.value['y'] as num) * 100).round()}%',
            ),
            trailing: Wrap(
              spacing: 0,
              children: [
                IconButton(
                  tooltip: 'Przenieś warstwę wyżej',
                  onPressed: !_busy && entry.key < _editorElements.length - 1
                      ? () => _moveLayer(entry.value, 1)
                      : null,
                  icon: const Icon(Icons.vertical_align_top),
                ),
                IconButton(
                  tooltip: 'Przenieś warstwę niżej',
                  onPressed: !_busy && entry.key > 0
                      ? () => _moveLayer(entry.value, -1)
                      : null,
                  icon: const Icon(Icons.vertical_align_bottom),
                ),
                IconButton(
                  tooltip: 'Wskaż AI ten element',
                  onPressed: _busy ? null : () => _selectElement(entry.value),
                  icon: const Icon(Icons.auto_awesome),
                ),
                IconButton(
                  tooltip: 'Edytuj treść, kształt, pozycję lub rozmiar',
                  onPressed: _busy
                      ? null
                      : () {
                          _selectElement(entry.value);
                          _editElement(entry.value);
                        },
                  icon: const Icon(Icons.tune),
                ),
                IconButton(
                  tooltip: 'Usuń element',
                  onPressed: _busy
                      ? null
                      : () {
                          _recordHistory();
                          setState(() {
                            _editorElements.remove(entry.value);
                            if (_selectedTarget?['id'] == entry.value['id']) {
                              _selectedTarget = null;
                            }
                            if (_selectedElementId == entry.value['id']) {
                              _selectedElementId = null;
                            }
                            _dirty = true;
                          });
                        },
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _pdfPane({required bool narrow}) => LayoutBuilder(
    builder: (context, constraints) {
      final short = constraints.maxHeight < 240;
      final controls = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: narrow
                ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
                : const EdgeInsets.all(10),
            child: _pdfToolbar(compact: narrow),
          ),
          if (!_externalPdf && !_busy)
            BriefFormatToolbar(controller: _inline, docked: true),
          if (_placement != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Text(
                'Wybrane miejsce: strona ${_placement!.page}, '
                'X ${(100 * _placement!.x).round()}%, Y ${(100 * _placement!.y).round()}%.',
              ),
            ),
          if (_previewLoading) const LinearProgressIndicator(),
          if (short && _pageCount > 0) _pdfHint(narrow: narrow),
        ],
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (short)
            SizedBox(
              height: constraints.maxHeight * 0.55,
              child: SingleChildScrollView(child: controls),
            )
          else
            controls,
          Expanded(
            child: _pdfBytes == null
                ? const Center(child: Text('PDF jest niedostępny.'))
                : PdfViewer.data(
                    _pdfBytes!,
                    sourceName:
                        '${_analysisId!}-${_pdfFileId!}-$_previewRevision',
                    controller: _pdfController,
                    params: PdfViewerParams(
                      pageOverlaysBuilder: _pageOverlayWidgets,
                      onViewerReady: _onViewerReady,
                      onKey: _externalPdf ? null : _viewerOnKey,
                    ),
                    key: ValueKey('$_pdfFileId-$_previewRevision'),
                  ),
          ),
          if (!short && _pageCount > 0) _pdfHint(narrow: narrow),
        ],
      );
    },
  );

  /// On narrow screens the hint is shortened to two lines; the full text stays
  /// available as a tooltip.
  Widget _pdfHint({required bool narrow}) {
    final text = _externalPdf
        ? 'Dokument ma $_pageCount stron. Kliknij stronę, aby umieścić wybrany element.'
        : 'Dokument ma $_pageCount stron. Kliknij w tekst w PDF, aby go edytować. '
              'Pasek formatowania pozwala zmienić czcionkę, rozmiar, kolor, '
              'wyrównanie, usunąć blok lub dodać nowy pod spodem.';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: narrow
          ? Tooltip(
              message: text,
              excludeFromSemantics: true,
              child: Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            )
          : Text(text),
    );
  }

  List<Widget> _chatHeader() => [
    Text(
      'AI — rozmowa i poprawki',
      style: Theme.of(context).textTheme.titleMedium,
    ),
    const SizedBox(height: 6),
    if (widget.lockDocumentTopic)
      Text(
        _conversationTargetsAnotherDocument
            ? 'Temat dokumentu jest niedostępny.'
            : _conversation.activeTopic.title,
        key: const ValueKey('editor-chat-topic-selector'),
      )
    else
      Row(
        children: [
          Expanded(
            child: DropdownButton<String>(
              key: const ValueKey('editor-chat-topic-selector'),
              value: _conversation.activeTopic.id,
              isExpanded: true,
              items: [
                for (final topic in _conversation.topics)
                  DropdownMenuItem(
                    value: topic.id,
                    child: Text(topic.title, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: _busy || _conversationLoading
                  ? null
                  : (id) {
                      if (id == null) return;
                      _conversation.selectTopic(id);
                      _prompt.clear();
                      unawaited(_persistTopics());
                    },
            ),
          ),
          IconButton(
            key: const ValueKey('editor-chat-new-topic'),
            tooltip: 'Nowy temat edycji PDF',
            onPressed: _busy || _conversationLoading ? null : _createTopic,
            icon: const Icon(Icons.add_comment_outlined),
          ),
        ],
      ),
    const Text(
      'Wskaż tekst lub obraz w edytorze, a potem opisz zmianę. AI otrzyma kontekst wybranego elementu.',
    ),
    const SizedBox(height: 8),
    _artworkPicker(),
    _editorElementsPanel(),
    if (_selectedArtworkId != null)
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: Text(
          'Wybrano ilustrację — prompt zmieni ten concept art w PDF-ie.',
          style: Theme.of(context).textTheme.labelMedium,
        ),
      ),
    if (_selectedTarget != null)
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: InputChip(
          avatar: const Icon(Icons.my_location),
          label: Text(
            'Cel AI: ${_selectedTarget!['kind']} · ${_selectedTarget!['id']}',
          ),
          onDeleted: () => setState(() => _selectedTarget = null),
        ),
      ),
  ];

  List<Widget> _chatMessages() => [
    for (final message in _conversation.messages) ...[
      _chatMessage(message.question, user: true),
      _chatMessage(message.answer, user: false),
    ],
    for (final message in _messages)
      _chatMessage(message.text, user: message.user),
    if (_notice != null)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(_notice!),
      ),
  ];

  Widget _chatMessage(String text, {required bool user}) =>
      workspaceConversationBubble(context, text: text, user: user);

  List<Widget> _chatComposer() => [
    if (_conversationTargetsAnotherDocument)
      Text(
        widget.lockDocumentTopic
            ? 'Otwórz ponownie właściwy dokument, aby wysłać wiadomość.'
            : 'Ten temat należy do innego dokumentu PDF.',
      ),
    TextField(
      controller: _prompt,
      enabled:
          !_busy &&
          !_conversationLoading &&
          !_conversationTargetsAnotherDocument,
      minLines: 2,
      maxLines: 4,
      maxLength: 2000,
      decoration: const InputDecoration(
        labelText: 'Napisz, co zmienić',
        hintText: 'Np. w systemie walki dodaj czytelny pasek zdrowia...',
        border: OutlineInputBorder(),
      ),
      onSubmitted: (_) => _sendPrompt(),
    ),
    const SizedBox(height: 8),
    FilledButton.icon(
      onPressed:
          _busy || _conversationLoading || _conversationTargetsAnotherDocument
          ? null
          : _sendPrompt,
      icon: const Icon(Icons.auto_awesome),
      label: Text(_busy ? 'AI edytuje dokument…' : 'Wyślij do AI'),
    ),
    if (_busy) ...[
      const SizedBox(height: 8),
      const LinearProgressIndicator(),
      const Text('AI aktualizuje treść i ponownie składa PDF…'),
    ],
    if (_error != null)
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          _error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
  ];

  /// On a narrow screen the panel is short, so the header, the messages and the
  /// prompt scroll together instead of overflowing (the "Cel AI" chip and the
  /// list of added elements make the fixed part taller than the panel).
  Widget _chat({required bool narrow}) {
    if (_externalPdf) return _onlyOfficeInfoPanel();
    final Widget content;
    if (narrow || widget.lockDocumentTopic) {
      content = ListView(
        key: const ValueKey('brief-editor-chat-scroll'),
        controller: _scrollController,
        children: [..._chatHeader(), ..._chatMessages(), ..._chatComposer()],
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ..._chatHeader(),
          Expanded(
            child: ListView(
              controller: _scrollController,
              children: _chatMessages(),
            ),
          ),
          ..._chatComposer(),
        ],
      );
    }
    if (!widget.lockDocumentTopic) return content;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: narrow ? 100 : 132,
          child: WorkspaceAssistantTopicSidebar(conversation: _conversation),
        ),
        const VerticalDivider(width: 1),
        Expanded(child: content),
      ],
    );
  }

  Widget _onlyOfficeInfoPanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        _onlyOfficeEnabled ? 'ONLYOFFICE PDF Editor' : 'Zewnętrzny PDF',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      Text(
        _onlyOfficeEnabled
            ? 'Ten PDF jest edytowany bezpośrednio w ONLYOFFICE. Zapis w edytorze automatycznie dodaje nową wersję do projektu; poprzedni plik pozostaje w załącznikach.'
            : 'Ten PDF pochodzi z zewnętrznego edytora. Wersja źródłowa pozostaje w załącznikach projektu.',
      ),
      const SizedBox(height: 12),
      Text(
        _onlyOfficeEnabled
            ? 'Po powrocie użyj przycisku „Odśwież podgląd”. Czat AI i nakładki pozostają wyłączone dla tego pliku — nie ma jeszcze bezpiecznego połączenia zaznaczenia ONLYOFFICE z edycją AI.'
            : 'Czat AI i nakładki są wyłączone, aby nie nadpisać zawartości tego pliku.',
      ),
      if (_busy) ...[
        const SizedBox(height: 12),
        const LinearProgressIndicator(),
      ],
      if (_notice != null)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(_notice!)),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _inline,
    builder: (context, _) => PopScope(
      canPop: !widget.activeDocument || (!_busy && !hasUnsavedChanges),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _busy || !widget.activeDocument) return;
        if (await confirmDiscardChanges() && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.keyV &&
              (HardwareKeyboard.instance.isControlPressed ||
                  HardwareKeyboard.instance.isMetaPressed) &&
              FocusManager.instance.primaryFocus?.context
                      ?.findAncestorStateOfType<EditableTextState>() ==
                  null &&
              !_loading &&
              !_busy &&
              !_externalPdf) {
            unawaited(_pasteImage());
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Scaffold(
          appBar: widget.embedded
              ? null
              : AppBar(
                  title: Text('Edytor PDF · ${widget.project.name}'),
                  leading: IconButton(
                    tooltip: 'Zamknij edytor',
                    onPressed: _busy ? null : () => Navigator.maybePop(context),
                    icon: const Icon(Icons.close),
                  ),
                  actions: [
                    IconButton(
                      tooltip: 'Odśwież PDF',
                      onPressed: _loading || _busy ? null : _loadDocument,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null && _pdfBytes == null
              ? Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _loadDocument,
                            child: const Text('Spróbuj ponownie'),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final narrow = constraints.maxWidth < 850;
                    if (widget.lockDocumentTopic) {
                      final chatWidth = min(
                        560.0,
                        max(0.0, constraints.maxWidth - 24),
                      );
                      final chatHeight = min(
                        680.0,
                        max(0.0, constraints.maxHeight - 92),
                      );
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          _pdfPane(narrow: narrow),
                          if (_chatOpen)
                            Positioned(
                              right: 12,
                              bottom: 80,
                              width: chatWidth,
                              height: chatHeight,
                              child: Material(
                                elevation: 16,
                                borderRadius: BorderRadius.circular(20),
                                clipBehavior: Clip.antiAlias,
                                color: Theme.of(context).colorScheme.surface,
                                child: Column(
                                  children: [
                                    ListTile(
                                      dense: true,
                                      leading: const Icon(Icons.auto_awesome),
                                      title: const Text(
                                        'Asystent Copilot Control Center',
                                      ),
                                      trailing: IconButton(
                                        tooltip: 'Zamknij chat',
                                        onPressed: _toggleDocumentChat,
                                        icon: const Icon(Icons.close),
                                      ),
                                    ),
                                    Expanded(child: _chat(narrow: true)),
                                  ],
                                ),
                              ),
                            ),
                          Positioned(
                            left: widget.avoidBottomRightOverlay ? 12 : null,
                            right: widget.avoidBottomRightOverlay ? null : 12,
                            bottom: 12,
                            child: FloatingActionButton.small(
                              key: const ValueKey(
                                'project-brief-ai-chat-bubble',
                              ),
                              heroTag: 'completed-brief-ai-chat-bubble',
                              tooltip: _chatOpen
                                  ? 'Zminimalizuj chat'
                                  : 'Otwórz chat AI',
                              onPressed: _toggleDocumentChat,
                              child: Icon(
                                _chatOpen
                                    ? Icons.keyboard_arrow_down
                                    : Icons.chat_bubble_outline,
                              ),
                            ),
                          ),
                        ],
                      );
                    }
                    if (narrow) {
                      return Column(
                        children: [
                          Expanded(flex: 5, child: _pdfPane(narrow: true)),
                          const Divider(height: 1),
                          Expanded(
                            flex: 6,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: _chat(narrow: true),
                            ),
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(flex: 7, child: _pdfPane(narrow: false)),
                        const VerticalDivider(width: 1),
                        SizedBox(
                          width: min(460, constraints.maxWidth * 0.4),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: _chat(narrow: false),
                          ),
                        ),
                      ],
                    );
                  },
                ),
        ),
      ),
    ),
  );
}

class _PdfOverlayShapePainter extends CustomPainter {
  const _PdfOverlayShapePainter({required this.color, required this.arrow});

  final Color color;
  final bool arrow;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    final start = Offset(0, size.height);
    final end = Offset(size.width, 0);
    canvas.drawLine(start, end, paint);
    if (!arrow) return;
    final angle = (end - start).direction + pi;
    final headLength = min(size.width, size.height) * 0.18;
    for (final side in [-1, 1]) {
      final wing =
          end + Offset.fromDirection(angle + side * pi / 6, headLength);
      canvas.drawLine(end, wing, paint);
    }
  }

  @override
  bool shouldRepaint(_PdfOverlayShapePainter oldDelegate) =>
      color != oldDelegate.color || arrow != oldDelegate.arrow;
}
