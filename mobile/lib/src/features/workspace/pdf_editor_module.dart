import 'package:flutter/material.dart';

import '../../core/api.dart';
import 'community_canvas_editor.dart';
import 'community_clipboard.dart';
import 'workspace_analysis.dart';
import 'workspace_data.dart';
import 'workspace_project_brief_editor.dart';
import 'workspace_project_brief_inline_model.dart';

sealed class _PdfEditorModuleSource {
  const _PdfEditorModuleSource();
}

final class _ProjectBriefPdfSource extends _PdfEditorModuleSource {
  const _ProjectBriefPdfSource({
    required this.editorKey,
    required this.api,
    required this.project,
    required this.onChanged,
    required this.embedded,
    required this.assistantConversation,
    required this.onDocumentSaved,
    required this.initialLayout,
    required this.initialLayoutAnalysisId,
    required this.lockDocumentTopic,
    required this.activeDocument,
    required this.documentChatOpen,
    required this.onDocumentChatOpenChanged,
    required this.avoidBottomRightOverlay,
  });

  final Key? editorKey;
  final ApiClient api;
  final WorkspaceProject project;
  final VoidCallback onChanged;
  final bool embedded;
  final WorkspaceAssistantConversation? assistantConversation;
  final ValueChanged<String>? onDocumentSaved;
  final BriefLayout? initialLayout;
  final String? initialLayoutAnalysisId;
  final bool lockDocumentTopic;
  final bool activeDocument;
  final bool documentChatOpen;
  final ValueChanged<bool>? onDocumentChatOpenChanged;
  final bool avoidBottomRightOverlay;
}

final class _ProductDescriptionSource extends _PdfEditorModuleSource {
  const _ProductDescriptionSource({
    required this.editorKey,
    required this.document,
    required this.mediaUrl,
    required this.onUpload,
    required this.onUploadPasted,
    required this.clipboardImages,
    required this.onOpenLink,
  });

  final Key? editorKey;
  final CommunityCanvasDocument document;
  final CommunityMediaUrlResolver mediaUrl;
  final CommunityMediaUploader? onUpload;
  final CommunityPastedMediaUploader? onUploadPasted;
  final CommunityClipboardImages? clipboardImages;
  final ValueChanged<String>? onOpenLink;
}

class PdfEditorModule extends StatelessWidget {
  PdfEditorModule.projectBrief({
    super.key,
    Key? editorKey,
    required ApiClient api,
    required WorkspaceProject project,
    required VoidCallback onChanged,
    bool embedded = false,
    WorkspaceAssistantConversation? assistantConversation,
    ValueChanged<String>? onDocumentSaved,
    BriefLayout? initialLayout,
    String? initialLayoutAnalysisId,
    bool lockDocumentTopic = false,
    bool activeDocument = true,
    bool documentChatOpen = false,
    ValueChanged<bool>? onDocumentChatOpenChanged,
    bool avoidBottomRightOverlay = false,
  }) : _source = _ProjectBriefPdfSource(
         editorKey: editorKey,
         api: api,
         project: project,
         onChanged: onChanged,
         embedded: embedded,
         assistantConversation: assistantConversation,
         onDocumentSaved: onDocumentSaved,
         initialLayout: initialLayout,
         initialLayoutAnalysisId: initialLayoutAnalysisId,
         lockDocumentTopic: lockDocumentTopic,
         activeDocument: activeDocument,
         documentChatOpen: documentChatOpen,
         onDocumentChatOpenChanged: onDocumentChatOpenChanged,
         avoidBottomRightOverlay: avoidBottomRightOverlay,
       );

  PdfEditorModule.productDescription({
    super.key,
    Key? editorKey,
    required CommunityCanvasDocument document,
    required CommunityMediaUrlResolver mediaUrl,
    CommunityMediaUploader? onUpload,
    CommunityPastedMediaUploader? onUploadPasted,
    CommunityClipboardImages? clipboardImages,
    ValueChanged<String>? onOpenLink,
  }) : _source = _ProductDescriptionSource(
         editorKey: editorKey,
         document: document,
         mediaUrl: mediaUrl,
         onUpload: onUpload,
         onUploadPasted: onUploadPasted,
         clipboardImages: clipboardImages,
         onOpenLink: onOpenLink,
       );

  final _PdfEditorModuleSource _source;

  @override
  Widget build(BuildContext context) {
    final source = _source;
    if (source is _ProjectBriefPdfSource) {
      return WorkspaceProjectBriefEditorView(
        key: source.editorKey,
        api: source.api,
        project: source.project,
        onChanged: source.onChanged,
        embedded: source.embedded,
        assistantConversation: source.assistantConversation,
        onDocumentSaved: source.onDocumentSaved,
        initialLayout: source.initialLayout,
        initialLayoutAnalysisId: source.initialLayoutAnalysisId,
        lockDocumentTopic: source.lockDocumentTopic,
        activeDocument: source.activeDocument,
        documentChatOpen: source.documentChatOpen,
        onDocumentChatOpenChanged: source.onDocumentChatOpenChanged,
        avoidBottomRightOverlay: source.avoidBottomRightOverlay,
      );
    }

    if (source is _ProductDescriptionSource) {
      return CommunityCanvasEditor(
        key: source.editorKey,
        document: source.document,
        mediaUrl: source.mediaUrl,
        onUpload: source.onUpload,
        onUploadPasted: source.onUploadPasted,
        clipboardImages: source.clipboardImages,
        onOpenLink: source.onOpenLink,
      );
    }

    throw StateError('Nieobsługiwany tryb modułu edytora PDF.');
  }
}
