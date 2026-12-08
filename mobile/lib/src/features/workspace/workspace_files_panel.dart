import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/api.dart';
import 'demo_attachments.dart';
import 'workspace_data.dart';
import 'workspace_shell.dart';

class WorkspaceFilesPanel extends StatefulWidget {
  const WorkspaceFilesPanel({
    required this.api,
    required this.collection,
    required this.ownerId,
    required this.files,
    required this.onChanged,
    this.editablePdfId,
    this.onEditPdf,
    this.onFilesChanged,
    this.onPendingFilesChanged,
    super.key,
  });

  final ApiClient api;
  final String collection;
  final String ownerId;
  final List<WorkspaceFile> files;
  final VoidCallback onChanged;
  final String? editablePdfId;
  final ValueChanged<WorkspaceFile>? onEditPdf;
  final ValueChanged<List<WorkspaceFile>>? onFilesChanged;
  final ValueChanged<bool>? onPendingFilesChanged;

  @override
  State<WorkspaceFilesPanel> createState() => _WorkspaceFilesPanelState();
}

class _WorkspaceFilesPanelState extends State<WorkspaceFilesPanel> {
  static const _maximumPreviewBytes = 30 * 1024 * 1024;

  late List<WorkspaceFile> _files;
  int _fileRequest = 0;
  final Map<String, Future<Uint8List>> _imagePreviews = {};
  List<DemoFile> _draft = [];
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _files = [...widget.files];
    widget.api.workspaceFileChanges.addListener(_onFilesChanged);
  }

  @override
  void didUpdateWidget(covariant WorkspaceFilesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api) {
      oldWidget.api.workspaceFileChanges.removeListener(_onFilesChanged);
      widget.api.workspaceFileChanges.addListener(_onFilesChanged);
    }
    if (oldWidget.ownerId != widget.ownerId ||
        oldWidget.collection != widget.collection ||
        oldWidget.api != widget.api) {
      _fileRequest++;
      _imagePreviews.clear();
      _files = [...widget.files];
    } else if (oldWidget.files != widget.files) {
      _files = [...widget.files];
    }
  }

  @override
  void dispose() {
    widget.api.workspaceFileChanges.removeListener(_onFilesChanged);
    super.dispose();
  }

  void _onFilesChanged() {
    if (widget.collection == 'projects' &&
        widget.api.workspaceFileChanges.value?.projectId == widget.ownerId) {
      unawaited(_reloadFiles());
    }
  }

  Future<void> _reloadFiles() async {
    final request = ++_fileRequest;
    try {
      final response = await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.ownerId)}/files',
      );
      final raw = response['files'];
      if (raw is! List || raw.any((file) => file is! Map<String, dynamic>)) {
        throw const FormatException('Serwer nie zwrócił listy załączników.');
      }
      final files = raw.map(parseWorkspaceFile).toList();
      if (!mounted || request != _fileRequest) return;
      setState(() {
        _files = files;
        _error = null;
      });
      widget.onFilesChanged?.call(files);
    } on Exception catch (error) {
      if (mounted && request == _fileRequest) {
        setState(() => _error = 'Nie udało się odświeżyć załączników: $error');
      }
    }
  }

  void _setDraft(List<DemoFile> files) {
    setState(() => _draft = files);
    widget.onPendingFilesChanged?.call(files.isNotEmpty);
  }

  Future<void> _upload() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final uploadedFiles = [..._files];
      for (final file in [..._draft]) {
        final response = await widget.api.uploadWorkspaceFile(
          collection: widget.collection,
          ownerId: widget.ownerId,
          filename: file.name,
          bytes: file.bytes,
        );
        uploadedFiles.add(parseWorkspaceFile(response['file']));
        if (mounted) setState(() => _files = [...uploadedFiles]);
        widget.onFilesChanged?.call(uploadedFiles);
        if (!mounted) return;
        _setDraft([..._draft]..remove(file));
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _error = 'Nie udało się przesłać wszystkich plików: $error',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        widget.onChanged();
      }
    }
  }

  Future<void> _download(WorkspaceFile file) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await widget.api.downloadWorkspaceFile(file.id);
      if (!mounted) return;
      if (bytes.length != file.sizeBytes) {
        throw const ApiException(
          'INVALID_FILE_RESPONSE',
          'Pobrany plik ma inny rozmiar niż zapisane metadane.',
        );
      }
      await FilePicker.saveFile(
        fileName: file.filename,
        bytes: bytes,
        mimeType: 'application/octet-stream',
      );
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się pobrać pliku: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _isImage(WorkspaceFile file) => RegExp(
    r'\.(png|jpe?g|webp|gif)$',
    caseSensitive: false,
  ).hasMatch(file.filename);

  List<WorkspaceFile> get _images => _files.where(_isImage).toList();

  Widget _imagePreview(WorkspaceFile file) => SizedBox(
    width: 210,
    child: Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: _busy ? null : () => _preview(file),
            child: SizedBox(
              height: 140,
              child: FutureBuilder<Uint8List>(
                future: _imageBytes(file),
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Center(
                      child: Icon(Icons.broken_image_outlined, size: 36),
                    );
                  }
                  final bytes = snapshot.data;
                  return bytes == null
                      ? const Center(
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Image.memory(
                          bytes,
                          key: ValueKey('attachment-image-preview-${file.id}'),
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stackTrace) =>
                              const Center(
                                child: Icon(
                                  Icons.broken_image_outlined,
                                  size: 36,
                                ),
                              ),
                        );
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    file.filename,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: 'Usuń załącznik',
                  onPressed: _busy ? null : () => _delete(file),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Future<Uint8List> _imageBytes(WorkspaceFile file) =>
      _imagePreviews.putIfAbsent(file.id, () async {
        if (file.sizeBytes < 0 || file.sizeBytes > _maximumPreviewBytes) {
          throw const ApiException(
            'INVALID_FILE_RESPONSE',
            'Obraz jest zbyt duży do wyświetlenia w podglądzie.',
          );
        }
        final bytes = await widget.api.downloadWorkspaceFile(file.id);
        if (bytes.length != file.sizeBytes) {
          throw const ApiException(
            'INVALID_FILE_RESPONSE',
            'Pobrany obraz ma inny rozmiar niż zapisane metadane.',
          );
        }
        return bytes;
      });

  Future<void> _preview(WorkspaceFile file) async {
    try {
      final bytes = await _imageBytes(file);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: InteractiveViewer(
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) => const Center(
                  child: Text('Nie można wyświetlić tego obrazu.'),
                ),
              ),
            ),
          ),
        ),
      );
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się wyświetlić obrazu: $error');
      }
    }
  }

  Widget _fileChip(WorkspaceFile file) {
    final image = _isImage(file);
    InputChip chip(Widget avatar) => InputChip(
      avatar: avatar,
      label: Text('${file.filename} (${(file.sizeBytes / 1024).ceil()} KB)'),
      tooltip: image ? 'Pokaż podgląd obrazu' : 'Pobierz plik',
      onPressed: _busy
          ? null
          : image
          ? () => _preview(file)
          : () => _download(file),
      onDeleted: _busy ? null : () => _delete(file),
    );
    if (!image) {
      return _withPdfEditor(file, chip(const Icon(Icons.cloud_done, size: 16)));
    }
    return FutureBuilder<Uint8List>(
      future: _imageBytes(file),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        return _withPdfEditor(
          file,
          chip(
            bytes == null
                ? Icon(
                    snapshot.hasError
                        ? Icons.broken_image_outlined
                        : Icons.image_outlined,
                    size: 16,
                  )
                : CircleAvatar(
                    radius: 12,
                    child: ClipOval(
                      child: Image.memory(
                        bytes,
                        width: 24,
                        height: 24,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) =>
                            const Icon(Icons.broken_image_outlined, size: 16),
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }

  Widget _withPdfEditor(WorkspaceFile file, Widget chip) {
    final onEditPdf = widget.onEditPdf;
    if (onEditPdf == null ||
        widget.editablePdfId != file.id ||
        !file.filename.toLowerCase().endsWith('.pdf')) {
      return chip;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        chip,
        IconButton(
          key: ValueKey('edit-pdf-${file.id}'),
          tooltip: 'Otwórz PDF w edytorze',
          onPressed: _busy ? null : () => onEditPdf(file),
          icon: const Icon(Icons.edit_document),
        ),
      ],
    );
  }

  Future<void> _delete(WorkspaceFile file) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usunąć załącznik?'),
        content: Text(file.filename),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Usuń'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.deleteWorkspaceFile(file.id);
      if (mounted) {
        setState(
          () => _files = [
            for (final current in _files)
              if (current.id != file.id) current,
          ],
        );
        widget.onFilesChanged?.call(_files);
        widget.onChanged();
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się usunąć pliku: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => WorkspacePanel(
    title: 'Załączniki',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_files.isEmpty) const Text('Brak plików zapisanych na serwerze.'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [for (final file in _files) _fileChip(file)],
        ),
        if (_images.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final file in _images) _imagePreview(file)],
          ),
        ],
        const SizedBox(height: 16),
        DemoAttachments(
          files: _draft,
          enabled: !_busy,
          existingBytes: _files.fold(0, (sum, file) => sum + file.sizeBytes),
          caption: 'PDF, obrazy i inne pliki · 10 MB/plik, 30 MB łącznie. Wybrane pliki wyślij przyciskiem poniżej.',
          onChanged: _setDraft,
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _busy || _draft.isEmpty ? null : _upload,
          icon: const Icon(Icons.cloud_upload),
          label: const Text('Prześlij wybrane pliki'),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              if (widget.collection == 'projects')
                TextButton(
                  onPressed: _reloadFiles,
                  child: const Text('Odśwież załączniki'),
                ),
            ],
          ),
      ],
    ),
  );
}
