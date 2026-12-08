import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:copilot_control_center/src/core/api.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_data.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_analysis.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_project_brief_generator.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_files_panel.dart';
import 'package:copilot_control_center/src/features/workspace/community_clipboard.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_project_brief_editor.dart';
import 'package:copilot_control_center/src/features/workspace/pdf_editor_module.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_project_brief_developer_editor.dart';
import 'package:copilot_control_center/src/features/workspace/workspace_project_brief_inline_editor.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart' as picker;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, SystemChannels;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

String _minimalPdf() {
  final output = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (final object in [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << >> >>',
  ]) {
    offsets.add(output.length);
    output
      ..write('${offsets.length - 1} 0 obj\n')
      ..write('$object\nendobj\n');
  }
  final xrefOffset = output.length;
  output
    ..write('xref\n0 ${offsets.length}\n')
    ..write('0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    output.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  output
    ..write('trailer\n<< /Size ${offsets.length} /Root 1 0 R >>\n')
    ..write('startxref\n$xrefOffset\n%%EOF');
  return output.toString();
}

class _SavePicker extends picker.FilePickerPlatform {
  String? filename;
  Uint8List? bytes;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(picker.FilePickerStatus)? onFileSaving,
    picker.WindowsOptions windowsOptions = const picker.WindowsOptions(),
    picker.LinuxOptions linuxOptions = const picker.LinuxOptions(),
    picker.WebOptions webOptions = const picker.WebOptions(),
  }) async {
    filename = fileName;
    this.bytes = bytes;
    return Uri.parse('file:///saved.pdf');
  }
}

class _Clipboard implements CommunityClipboardImages {
  int reads = 0;
  final image = CommunityPastedImage(
    mimeType: 'image/png',
    name: 'wklejony.png',
    bytes: base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6Vf8AAAAASUVORK5CYII=',
    ),
  );

  @override
  VoidCallback listen(ValueChanged<Future<CommunityPastedImage>> onPaste) =>
      () {};

  @override
  Future<CommunityPastedImage?> read() async {
    reads++;
    return image;
  }
}

class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  Map<String, dynamic>? draft;
  Map<String, dynamic>? runningAnalysis;
  Map<String, dynamic>? completedAnalysis;
  final Map<String, Map<String, dynamic>> analysesById = {};
  Map<String, dynamic> backgroundSettings = {
    'automaticApproval': false,
    'incrementTokens': 1000,
    'resumeInterrupted': false,
    'notifications': true,
    'artworkRetryAttempts': 4,
  };
  bool analysisFlow = false;
  num availableTokens = 1234;
  num? availableAfterAnalysis;
  int? walletFailureOnRead;
  int generationEstimate = 600;
  int analysisFailures = 0;
  int? analysisFailureStatus;
  int failedStarts = 0;
  Map<String, dynamic>? confirmedStart;
  String? rejectedSurveyField;
  int previewDownloads = 0;
  bool failDocumentDownload = false;
  bool onlyOfficeEnabled = false;
  String previewBody = _minimalPdf();
  final Map<String, Uint8List> workspaceFiles = {};
  Map<String, dynamic>? savedPreviewLayout;
  Completer<void>? developerSaveGate;
  bool developerAiImmediate = true;
  final List<Map<String, dynamic>> developerAiEdits = [];
  Map<String, dynamic>? surveySuggestion;
  Map<String, dynamic>? uiScreenGeneration;
  final List<Map<String, dynamic>> projectFiles = [];
  List<Map<String, dynamic>> recoverableAttempts = [];
  Map<String, dynamic> briefTiles = const {
    'chapters': <Object>[],
    'visuals': <Object>[],
    'artworks': <Object>[],
  };

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (options.path.endsWith('/brief-ui/screens/generate')) {
      return ResponseBody.fromString(
        jsonEncode(uiScreenGeneration ?? const {}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/brief-background-settings')) {
      if (options.method == 'PUT') {
        backgroundSettings = Map<String, dynamic>.from(options.data as Map);
      }
      return ResponseBody.fromString(
        jsonEncode({'settings': backgroundSettings}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    final workspaceFileDownload = RegExp(r'^/workspace/files/([^/]+)/download$')
        .firstMatch(options.path);
    if (workspaceFileDownload != null) {
      final bytes =
          workspaceFiles[Uri.decodeComponent(workspaceFileDownload.group(1)!)];
      if (bytes != null) return ResponseBody.fromBytes(bytes, 200);
    }
    if (RegExp(r'/documents/[^/]+/versions/\d+/download$')
        .hasMatch(options.path)) {
      if (failDocumentDownload) {
        return ResponseBody.fromString('unavailable', 500);
      }
      return ResponseBody.fromBytes(latin1.encode(previewBody), 200);
    }
    if (options.path.endsWith(
      '/brief-generations/completed-analysis/approval',
    )) {
      final analysis = completedAnalysis!;
      final result = Map<String, dynamic>.from(analysis['result'] as Map);
      final approval = Map<String, dynamic>.from(
        result['projectBriefApproval'] as Map,
      );
      final data = options.data as Map;
      final chapters = List<int>.from(
        approval['approvedChapterIndexes'] as List,
      );
      final documents = List<String>.from(
        approval['approvedDocumentKeys'] as List,
      );
      if (data['chapterIndex'] is int &&
          !chapters.contains(data['chapterIndex'])) {
        chapters.add(data['chapterIndex'] as int);
      }
      if (data['documentKey'] is String &&
          !documents.contains(data['documentKey'])) {
        documents.add(data['documentKey'] as String);
      }
      approval
        ..['approvedChapterIndexes'] = chapters
        ..['approvedDocumentKeys'] = documents
        ..['completed'] = data['complete'] == true;
      analysis['result'] = {...result, 'projectBriefApproval': approval};
      return ResponseBody.fromString(
        jsonEncode({'analysis': analysis}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/files') && options.method == 'POST') {
      final bytes = options.data;
      if (bytes is! Uint8List) throw StateError('Expected image bytes.');
      final file = {
        'id': 'clipboard-file',
        'filename': options.queryParameters['filename'],
        'sizeBytes': bytes.length,
      };
      projectFiles.add(file);
      return ResponseBody.fromString(
        jsonEncode({'file': file}),
        201,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/files') && options.method == 'GET') {
      return ResponseBody.fromString(
        jsonEncode({'files': projectFiles}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/brief-editor/pages')) {
      return ResponseBody.fromString(
        jsonEncode({'analysisId': 'completed-analysis'}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/brief-editor')) {
      return ResponseBody.fromString(
        jsonEncode({
          'analysisId': 'completed-analysis',
          'projectUpdatedAt': '2026-11-12T12:00:00Z',
          'document': {
            'summary': 'Zapisany dokument.',
            'sections': [],
            'artworks': [],
          },
          'file': {
            'id': 'file-fixture',
            'sizeBytes': latin1.encode(previewBody).length,
          },
          'artworkFiles': [],
          'editorElements': [],
          'onlyOfficeEnabled': onlyOfficeEnabled,
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/file-fixture/download')) {
      return ResponseBody.fromBytes(latin1.encode(previewBody), 200);
    }
    if (options.path.contains('/brief-generations/requests/')) {
      return ResponseBody.fromString(
        jsonEncode({'analysis': confirmedStart}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.contains('/brief-editor/developer/edits')) {
      if (options.method == 'POST') {
        final data = options.data as Map;
        developerAiEdits.insert(0, {
          'id': 'developer-ai-job',
          'status': developerAiImmediate ? 'COMPLETED' : 'QUEUED',
          'message': data['message'],
          'target': (data['developer'] as Map)['id'],
          'document': (data['developer'] as Map)['document'],
        });
        return ResponseBody.fromString(
          jsonEncode({
            'analysis': {'id': 'developer-ai-job', 'status': 'QUEUED'},
          }),
          202,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      return ResponseBody.fromString(
        jsonEncode({'edits': developerAiEdits}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/project-brief-preview-edit') ||
        options.path.endsWith('/brief-editor/save') ||
        options.path.contains('/brief-editor/developer')) {
      if (options.path.contains('/brief-editor/developer') &&
          options.method == 'POST' &&
          options.data is Map &&
          (options.data as Map)['preview'] == false) {
        await developerSaveGate?.future;
      }
      previewDownloads += 1;
      final requestBody = options.data;
      if (requestBody is Map && requestBody['layout'] is Map) {
        savedPreviewLayout = Map<String, dynamic>.from(
          requestBody['layout'] as Map,
        );
      }
      return ResponseBody.fromString(
        jsonEncode({
          'analysisId': 'analysis-fixture',
          'projectUpdatedAt': '2026-10-28T12:00:00.000Z',
          'version': requestBody is Map && requestBody['preview'] == false
              ? 2
              : options.path.contains('/brief-editor/developer') &&
                    developerAiEdits.any(
                      (edit) =>
                          edit['document'] ==
                          options.uri.queryParameters['document'],
                    )
              ? 2
              : 1,
          'previewPdfBase64': base64Encode(latin1.encode(previewBody)),
          'blocks': {
            'pages': [
              {'page': 1, 'width': 612, 'height': 792},
            ],
            'blocks': [
              {
                'id': 'sections.0.name',
                'kind': 'heading',
                'editable': true,
                'aiTarget': true,
                'baseText': 'Wprowadzenie',
                'text': 'Wprowadzenie',
                'label': 'Tytuł rozdziału',
                'style': {
                  'font': 'sans',
                  'size': 14,
                  'bold': true,
                  'italic': false,
                  'color': '#334155',
                  'align': 'left',
                },
                'rects': [
                  {'page': 1, 'x': .1, 'y': .1, 'w': .8, 'h': .1},
                ],
              },
              if (options.path.contains('/brief-editor/developer'))
                {
                  'id': 'chapter-0-0',
                  'kind': 'paragraph',
                  'editable': true,
                  'removable': true,
                  'aiTarget': true,
                  'baseText': 'Treść rozdziału',
                  'text': 'Treść rozdziału',
                  'label': 'Akapit',
                  'style': {
                    'font': 'sans',
                    'size': 12,
                    'bold': false,
                    'italic': false,
                    'color': '#334155',
                    'align': 'left',
                  },
                  'rects': [
                    {'page': 1, 'x': .1, 'y': .3, 'w': .8, 'h': .1},
                  ],
                },
            ],
            'hidden': <Object>[],
            'warnings': <Object>[],
          },
          'layout':
              savedPreviewLayout ??
              {
                'text': <String, String>{},
                'style': <String, Object>{},
                'hidden': <Object>[],
                'inserts': <Object>[],
              },
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/project-brief-preview')) {
      previewDownloads += 1;
      return ResponseBody.fromBytes(
        latin1.encode(previewBody),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/pdf'],
        },
      );
    }
    if (options.path.endsWith('/brief-generations/recoverable')) {
      return ResponseBody.fromString(
        jsonEncode({'attempts': recoverableAttempts}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/brief-generations/reset')) {
      if (draft != null) {
        draft = {
          for (final key in ['mode', 'survey', 'referenceImages', 'step'])
            if (draft!.containsKey(key)) key: draft![key],
        };
      }
      return ResponseBody.fromString(
        '{"ok":true}',
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/project-brief-tiles')) {
      return ResponseBody.fromString(
        jsonEncode({'tiles': briefTiles, 'queuedEdits': <Object>[]}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/edits')) {
      return ResponseBody.fromString(
        '{"queuedEdit":{"status":"QUEUED"}}',
        202,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/brief-survey')) {
      if (options.method == 'PUT') {
        draft = Map<String, dynamic>.from(options.data as Map);
      }
      return ResponseBody.fromString(
        jsonEncode({'draft': draft, 'ok': true}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/brief-survey/suggest')) {
      return ResponseBody.fromString(
        jsonEncode(surveySuggestion ?? const {}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.contains('/workspace/analyses/')) {
      final selected = analysesById[options.path.split('/').last];
      if (selected != null) {
        return ResponseBody.fromString(
          jsonEncode({'analysis': selected}),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      if (analysisFailures > 0) {
        analysisFailures -= 1;
        if (analysisFailureStatus != null) {
          return ResponseBody.fromString(
            '{"error":{"code":"TEST_CONNECTION_FAILURE","message":"Status unavailable"}}',
            analysisFailureStatus!,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        }
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      }
      if (completedAnalysis != null) {
        return ResponseBody.fromString(
          jsonEncode({'analysis': completedAnalysis}),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      if (runningAnalysis != null) {
        return ResponseBody.fromString(
          jsonEncode({'analysis': runningAnalysis}),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      if (analysisFlow) {
        return ResponseBody.fromString(
          jsonEncode({
            'analysis': {
              'id': 'saved-analysis',
              'status': 'COMPLETED',
              'result': {
                'projectBriefDraft': {
                  'specification': {
                    'summary': 'Projekt po analizie ankiety',
                    'sections': [
                      {'id': 'story', 'name': 'Sceny', 'scope': 'Fabuła'},
                    ],
                    'additionalDocuments': [
                      {
                        'title': 'Scenariusz',
                        'suffix': 'extra-scenariusz',
                        'purpose': 'Fabuła i sceny.',
                        'sectionIds': ['story'],
                      },
                    ],
                  },
                  'citations': [],
                  'estimatedGenerationTokens': generationEstimate,
                  'analysisTokens': 25.001,
                },
              },
            },
          }),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      return ResponseBody.fromString(
        jsonEncode({
          'analysis': {
            'id': 'saved-analysis',
            'projectId': 'project-fixture',
            'status': 'PAUSED',
            'errorCode': 'PROJECT_BRIEF_CONTINUATION_REQUIRED',
            'errorMessage': 'Wymagana zgoda na dodatkowe tokeny.',
            'projectBriefUsage': {'totalCostMicros': 42000},
          },
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/brief-generations')) {
      if (failedStarts > 0) {
        failedStarts -= 1;
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      }
      if (rejectedSurveyField != null) {
        return ResponseBody.fromString(
          jsonEncode({
            'error': {
              'code': 'INVALID_REQUEST',
              'message': 'Invalid questionnaire.',
              'fieldErrors': {
                'survey.$rejectedSurveyField': 'Popraw treść tego pola.',
              },
            },
          }),
          400,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      return ResponseBody.fromString(
        '{"analysis":{"id":"saved-analysis"}}',
        202,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/workspace/tokens')) {
      final reads = requests
          .where((r) => r.path.endsWith('/workspace/tokens'))
          .length;
      if (reads == walletFailureOnRead) {
        return ResponseBody.fromString(
          '{"error":{"code":"TEST_WALLET_FAILURE","message":"Wallet temporarily unavailable"}}',
          500,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      return ResponseBody.fromString(
        jsonEncode({
          'available': reads > 1
              ? availableAfterAnalysis ?? availableTokens
              : availableTokens,
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (options.path.endsWith('/brief-reference-images')) {
      return ResponseBody.fromString(
        '{"file":{"id":"reference-image-fixture"}}',
        201,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return ResponseBody.fromString('{}', 500);
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _completedAnalysis({
  num? adminCostUsd,
  Map<String, dynamic>? artworkReview,
}) => {
  'id': 'completed-analysis',
  'projectId': 'project-fixture',
  'status': 'COMPLETED',
  'chargedTokens': 42,
  'adminCostUsd': ?adminCostUsd,
  'result': {
    'summary': 'Wygenerowany dokument.',
    'file': {'id': 'file-fixture', 'filename': 'dokument.pdf'},
    'sectionCount': 3,
    'citations': <Object>[],
    'totalCostMicros': 42000,
    'artworkReview': ?artworkReview,
  },
};

Map<String, dynamic> _validSurvey() => {
  'projectType': 'application',
  'platforms': ['web'],
  'languages': ['polish'],
  'audience': 'Zespoły rozwijające aplikacje.',
  'objective': 'Zapewnienie wspólnego zarządzania zadaniami.',
  'shortDescription': 'Aplikacja do zarządzania zadaniami i postępami zespołu.',
  'keyFeatures': ['Zarządzanie zadaniami'],
  'monetization': 'free',
};

Map<String, dynamic> _answeredAdaptiveQuestions() => {
  'questionSetId': 'question-set',
  'questions': [
    {
      'id': 'stack',
      'question': 'Jaki stos?',
      'options': ['A', 'B'],
      'answer': 'A',
    },
    {
      'id': 'hosting',
      'question': 'Jaki hosting?',
      'options': ['A', 'B'],
      'answer': 'B',
    },
  ],
};

Future<void> _openSurvey(
  WidgetTester tester,
  _Adapter adapter, {
  bool running = false,
}) async {
  tester.view.physicalSize = const Size(1400, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  FlutterSecureStorage.setMockInitialValues({
    'control_center.session': 'fixture-session',
    'control_center.csrf': 'fixture-csrf',
  });
  final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
    ..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showWorkspaceProjectBriefGenerator(
            context,
            api: ApiClient(dio: dio),
            project: (
              id: 'project-fixture',
              name: 'Roboczy',
              projectType: 'APPLICATION_CREATION',
              description: '',
              repository: null,
              mainGithubAccountId: null,
              brief: '',
              repositoryContext: '',
              isWorking: false,
              files: <WorkspaceFile>[],
              documents: <WorkspaceDocument>[],
              tasks: <WorkspaceTask>[],
            ),
            onChanged: () {},
          ),
          child: const Text('Otwórz'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Otwórz'));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  if (running) {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  } else {
    await tester.pumpAndSettle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
    final pdfium = File('build/native_assets/linux/libpdfium.so');
    if (pdfium.existsSync()) Pdfrx.pdfiumModulePath = pdfium.absolute.path;
    await pdfrxInitialize();
  });

  testWidgets('developer editor saves only its selected PDF version', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final adapter = _Adapter();
    adapter.developerSaveGate = Completer<void>();
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
      ..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    var savedVersion = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceProjectBriefDeveloperEditor(
            api: ApiClient(dio: dio),
            projectId: 'project-fixture',
            document: 'ui-input-dostepnosc',
            fallbackPdf: null,
            onSaved: (version) => savedVersion = version,
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    final controller = tester
        .widget<BriefFormatToolbar>(find.byType(BriefFormatToolbar))
        .controller;
    controller.select(controller.blockById('sections.0.name'));
    controller.toggleBold();
    final block = controller.blockById('sections.0.name')!;
    controller.tapBlock(PdfBlockPlacement(block, block.firstRect, 0));
    controller.updateEditingText(controller.session!, 'Zmieniony tytuł');
    await tester.pump();
    await tester.tap(find.text('Zapisz zmiany PDF'));
    await tester.pump();
    expect(
      tester
          .widget<AbsorbPointer>(
            find
                .ancestor(
                  of: find.byType(BriefFormatToolbar),
                  matching: find.byType(AbsorbPointer),
                )
                .first,
          )
          .absorbing,
      isTrue,
    );
    adapter.developerSaveGate!.complete();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pumpAndSettle();
    expect(savedVersion, 2);
    final saved = adapter.requests.lastWhere(
      (request) =>
          request.path.contains('/brief-editor/developer') &&
          request.method == 'POST' &&
          (request.data as Map)['preview'] == false,
    );
    expect((saved.data as Map)['document'], 'ui-input-dostepnosc');
    expect((saved.data as Map)['version'], 1);
    expect(
      (((saved.data as Map)['layout'] as Map)['style']
          as Map)['sections.0.name'],
      {'bold': false},
    );
    expect(
      (((saved.data as Map)['layout'] as Map)['text']
          as Map)['sections.0.name'],
      'Zmieniony tytuł',
    );
  });

  testWidgets('developer editor pastes an image into the selected PDF', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final clipboard = _Clipboard();
    final adapter = _Adapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
      ..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceProjectBriefDeveloperEditor(
            api: ApiClient(dio: dio),
            projectId: 'project-fixture',
            document: 'ui-input-dostepnosc',
            fallbackPdf: null,
            clipboard: clipboard,
            onSaved: (_) {},
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Wklej zdjęcie'))
          .onPressed,
      isNull,
    );
    final controller = tester
        .widget<BriefFormatToolbar>(find.byType(BriefFormatToolbar))
        .controller;
    controller.select(controller.blockById('chapter-0-0'));
    await tester.pump();
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Wklej zdjęcie'))
          .onPressed,
      isNotNull,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(clipboard.reads, 1);
    await tester.tap(find.text('Zapisz zmiany PDF'));
    await tester.pumpAndSettle();
    final saved = adapter.requests.lastWhere(
      (request) =>
          request.path.contains('/brief-editor/developer') &&
          request.method == 'POST' &&
          (request.data as Map)['preview'] == false,
    );
    expect((saved.data as Map)['images'], [
      {
        'fileId': 'clipboard-file',
        'after': 'chapter-0-0',
        'name': 'wklejony.png',
      },
    ]);
    expect((saved.data as Map)['document'], 'ui-input-dostepnosc');
    await tester.tap(find.text('Dodane zdjęcia (1)'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(InputChip),
        matching: find.byIcon(Icons.close),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zapisz zmiany PDF'));
    await tester.pumpAndSettle();
    final removed = adapter.requests.lastWhere(
      (request) =>
          request.path.contains('/brief-editor/developer') &&
          request.method == 'POST' &&
          (request.data as Map)['preview'] == false,
    );
    expect((removed.data as Map)['images'], isEmpty);
  });

  testWidgets('developer editor protects unsaved changes when leaving', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final adapter = _Adapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
      ..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    final key = GlobalKey<WorkspaceProjectBriefDeveloperEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceProjectBriefDeveloperEditor(
            key: key,
            api: ApiClient(dio: dio),
            projectId: 'project-fixture',
            document: 'gdd-gameplay',
            fallbackPdf: null,
            onSaved: (_) {},
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    final controller = tester
        .widget<BriefFormatToolbar>(find.byType(BriefFormatToolbar))
        .controller;
    controller.select(controller.blockById('sections.0.name'));
    controller.toggleBold();
    await tester.pump();
    final discard = key.currentState!.confirmDiscardChanges();
    await tester.pumpAndSettle();
    expect(find.text('Niezapisane zmiany PDF'), findsOneWidget);
    await tester.tap(find.text('Zostań'));
    await tester.pumpAndSettle();
    expect(await discard, isFalse);
    expect(find.text('Zapisz zmiany PDF'), findsOneWidget);
  });

  testWidgets('automatic spending requires confirmation before settings save', (
    tester,
  ) async {
    final adapter = _Adapter();
    await _openSurvey(tester, adapter);
    await tester.tap(find.byKey(const ValueKey('brief-background-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('brief-auto-approval')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('save-brief-background-settings')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('całe dostępne saldo tokenów'), findsWidgets);
    expect(adapter.backgroundSettings['automaticApproval'], false);
    await tester.tap(find.text('Anuluj').last);
    await tester.pumpAndSettle();
    expect(adapter.backgroundSettings['automaticApproval'], false);
    await tester.tap(
      find.byKey(const ValueKey('save-brief-background-settings')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('confirm-brief-automatic-spending')),
    );
    await tester.pumpAndSettle();
    expect(adapter.backgroundSettings['automaticApproval'], true);
  });

  testWidgets('artwork retry attempts can be changed in generator settings', (
    tester,
  ) async {
    final adapter = _Adapter();
    await _openSurvey(tester, adapter);
    await tester.tap(find.byKey(const ValueKey('brief-background-settings')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('brief-artwork-retry-attempts')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 próby').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('save-brief-background-settings')),
    );
    await tester.pumpAndSettle();
    expect(adapter.backgroundSettings['artworkRetryAttempts'], 2);
  });

  testWidgets('follows server handoff without starting a duplicate job', (
    tester,
  ) async {
    final adapter = _Adapter()
      ..draft = {
        'mode': 'basic',
        'step': 3,
        'survey': _validSurvey(),
        'referenceImages': <Object>[],
        'analysisId': 'specification',
        'generationStage': 'specification',
      }
      ..analysesById['specification'] = {
        'id': 'specification',
        'status': 'COMPLETED',
        'backgroundAutomation': true,
        'backgroundHandoff': {
          'status': 'queued',
          'nextAnalysisId': 'next-attempt',
        },
      }
      ..analysesById['next-attempt'] = {
        'id': 'next-attempt',
        'status': 'RUNNING',
        'backgroundAutomation': true,
        'workflowBudgetTokens': 1000,
        'approvedSpecificationId': 'specification',
      };
    await _openSurvey(tester, adapter, running: true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      adapter.requests.any((r) => r.path.endsWith('/analyses/next-attempt')),
      isTrue,
    );
    expect(
      adapter.requests.where(
        (r) => r.method == 'POST' && r.path.endsWith('/brief-generations'),
      ),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('waits for the server handoff and shows a blocked reason', (
    tester,
  ) async {
    final adapter = _Adapter()
      ..draft = {
        'mode': 'basic',
        'step': 3,
        'survey': _validSurvey(),
        'referenceImages': <Object>[],
        'analysisId': 'specification',
        'generationStage': 'specification',
      }
      ..analysesById['specification'] = {
        'id': 'specification',
        'status': 'COMPLETED',
        'backgroundAutomation': true,
        'backgroundHandoff': null,
        'result': {
          'projectBriefDraft': {
            'specification': {'summary': 'Projekt', 'sections': []},
            'citations': [],
          },
        },
      };
    await _openSurvey(tester, adapter, running: true);
    expect(
      find.textContaining('Serwer przygotowuje kolejną pulę'),
      findsOneWidget,
    );
    expect(find.text('Zatwierdź i generuj'), findsNothing);
    adapter.analysesById['specification']!['backgroundHandoff'] = {
      'status': 'blocked',
      'message': 'Brak dostępnych tokenów na zwiększenie puli.',
    };
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Brak dostępnych tokenów'), findsOneWidget);
    expect(
      adapter.requests.where(
        (r) => r.method == 'POST' && r.path.endsWith('/brief-generations'),
      ),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('survey reference images show thumbnails without opening them', (
    tester,
  ) async {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
    );
    final adapter = _Adapter()
      ..draft = {
        'mode': 'basic',
        'step': 3,
        'survey': _validSurvey(),
        'referenceImages': [
          {'id': 'reference-image', 'filename': 'concept.png'},
        ],
      }
      ..workspaceFiles['reference-image'] = bytes;

    await _openSurvey(tester, adapter);
    final preview = find.byKey(
      const ValueKey('reference-image-preview-reference-image'),
    );
    await tester.ensureVisible(preview);
    await tester.pumpAndSettle();

    expect(preview, findsOneWidget);
    expect(tester.widget<Image>(preview).image, isA<MemoryImage>());
  });

  testWidgets(
    'UI map edits markers full-screen and lays out connected branches',
    (tester) async {
      final image = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
      );
      final screens = [
        {
          'id': 'root',
          'parentScreenId': null,
          'parentButtonId': null,
          'title': 'Start',
          'imageId': 'root-image',
          'filename': 'start.png',
          'buttons': [
            {'id': 'first', 'label': 'Pierwszy', 'x': 0.4, 'y': 0.3},
            {'id': 'second', 'label': 'Drugi', 'x': 0.6, 'y': 0.7},
          ],
        },
        {
          'id': 'child',
          'parentScreenId': 'root',
          'parentButtonId': 'first',
          'title': 'Kolejny',
          'imageId': 'child-image',
          'filename': 'child.png',
          'buttons': [
            {'id': 'third', 'label': 'Trzeci', 'x': 0.5, 'y': 0.5},
          ],
        },
      ];
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 5,
          'survey': _validSurvey(),
          'referenceImages': [
            {'id': 'root-image', 'filename': 'start.png'},
            {'id': 'child-image', 'filename': 'child.png'},
          ],
          'questionnaireWorkflow': {
            'path': 'edit',
            'scope': 'whole',
            'uiMapSubstep': 1,
            'uiScreens': screens,
            'selectedModules': ['Moduł'],
          },
        }
        ..workspaceFiles['root-image'] = image
        ..workspaceFiles['child-image'] = image;
      await _openSurvey(tester, adapter, running: true);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      await tester.pump();
      expect(
        find.byKey(const ValueKey('ui-map-fullscreen-editor')),
        findsOneWidget,
      );
      expect(
        tester
            .getSize(find.byKey(const ValueKey('ui-map-image-root-image')))
            .width,
        360,
      );
      final editorImage = tester.getRect(
        find.byKey(const ValueKey('ui-map-image-root-image')),
      );
      expect(editorImage.width, greaterThan(900));
      expect(editorImage.height, greaterThan(500));
      await tester.tap(find.byKey(const ValueKey('ui-image-zoom-in')));
      await tester.pumpAndSettle();
      expect(
        tester
            .getRect(find.byKey(const ValueKey('ui-map-image-root-image')))
            .width,
        greaterThan(editorImage.width),
      );
      await tester.tap(find.byTooltip('Dopasuj obraz'));
      await tester.pumpAndSettle();
      await tester.dragFrom(
        Offset(
          editorImage.left + editorImage.width * 0.38,
          editorImage.top + editorImage.height * 0.5,
        ),
        Offset(editorImage.width * 0.13, editorImage.height * 0.12),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Nowy');
      await tester.tap(find.text('Zapisz').last);
      await tester.pump(const Duration(milliseconds: 300));
      final workflowBeforeResize =
          adapter.draft!['questionnaireWorkflow'] as Map;
      final newButton =
          ((workflowBeforeResize['uiScreens'] as List)[0]['buttons'] as List)[2]
              as Map;
      final newId = newButton['id'] as String;
      final beforeWidth = (newButton['width'] as num).toDouble();
      final marker = find.byKey(ValueKey('ui-marker-$newId'));
      final markerBox = tester.widget<Container>(
        find.descendant(of: marker, matching: find.byType(Container)).first,
      );
      expect(
        (markerBox.decoration! as BoxDecoration).color,
        Colors.transparent,
      );
      await tester.tap(find.byKey(const ValueKey('ui-image-zoom-in')));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(ValueKey('ui-marker-resize-$newId')),
        const Offset(45, 30),
      );
      await tester.pumpAndSettle();
      final resized =
          (((adapter.draft!['questionnaireWorkflow'] as Map)['uiScreens']
                      as List)[0]['buttons']
                  as List)[2]
              as Map;
      expect(resized['width'], greaterThan(beforeWidth));
      expect(
        (resized['width'] as num).toDouble() - beforeWidth,
        closeTo(45 / (editorImage.width * 1.25), 0.02),
      );
      await tester.tap(find.byTooltip('Dopasuj obraz'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('ui-map-editor-next')));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      await tester.pump();
      expect(
        find.byKey(const ValueKey('project-ui-map-canvas')),
        findsOneWidget,
      );
      expect(find.text('Dodatkowe pytania AI'), findsNothing);
      final cards = [
        find.byKey(const ValueKey('ui-screen-root')),
        find.byKey(const ValueKey('ui-screen-child')),
        find.byKey(const ValueKey('ui-branch-second')),
        find.byKey(const ValueKey('ui-branch-third')),
      ];
      for (final card in cards) {
        expect(card, findsOneWidget);
        expect(tester.getSize(card).width, 220);
      }
      for (var i = 0; i < cards.length; i++) {
        for (var j = i + 1; j < cards.length; j++) {
          expect(
            tester.getRect(cards[i]).overlaps(tester.getRect(cards[j])),
            isFalse,
          );
        }
      }
      final savedSurvey = adapter.draft!['survey'] as Map;
      final map = savedSurvey['uiMap'] as Map;
      expect(map['coordinateSpace'], 'normalized-360x220-contain');
      final savedScreens = map['screens'] as List;
      expect(savedScreens[1]['parentButtonId'], 'first');
      expect(savedScreens[0]['buttons'][0]['x'], 0.4);
      expect(savedScreens[0]['buttons'][2]['label'], 'Nowy');
      expect(savedScreens[0]['buttons'][2]['x'], closeTo(0.38, 0.03));
      expect(savedScreens[0]['buttons'][2]['y'], closeTo(0.5, 0.03));
      expect(savedScreens[0]['buttons'][2]['width'], greaterThan(beforeWidth));
      expect(savedScreens[0]['buttons'][2]['height'], greaterThan(0));
      expect(
        (adapter.draft!['questionnaireWorkflow'] as Map)['stepOrderVersion'],
        2,
      );
      await tester.tap(find.text('Dalej'));
      await tester.pumpAndSettle();
      expect(find.text('Etap 6 z 7'), findsOneWidget);
      expect(find.text('Moduł'), findsOneWidget);
      expect(find.text('Dodatkowe pytania AI'), findsNothing);
      await tester.tap(find.text('Dalej'));
      await tester.pumpAndSettle();
      expect(find.text('Etap 7 z 7'), findsOneWidget);
      expect(find.text('Dodatkowe pytania AI'), findsOneWidget);
      await tester.tap(find.text('Wstecz'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wstecz'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('project-ui-map-canvas')),
        findsOneWidget,
      );
      final editChild = find.descendant(
        of: find.byKey(const ValueKey('ui-screen-child')),
        matching: find.text('Oznacz przyciski'),
      );
      await tester.ensureVisible(editChild);
      await tester.tap(editChild);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('ui-map-fullscreen-editor')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.byKey(const ValueKey('ui-map-screen-selector')),
            )
            .initialValue,
        'child',
      );
      await tester.tap(find.byTooltip('Wstecz'));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('project-ui-map-canvas')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      await tester.pump();
    },
  );

  testWidgets('map branches in four directions and AI uses the source screen', (
    tester,
  ) async {
    final image = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
    );
    final adapter = _Adapter()
      ..draft = {
        'mode': 'basic',
        'step': 4,
        'survey': _validSurvey(),
        'referenceImages': [
          {'id': 'root-image', 'filename': 'start.png'},
        ],
        'questionnaireWorkflow': {
          'stepOrderVersion': 2,
          'path': 'edit',
          'scope': 'whole',
          'uiMapSubstep': 2,
          'uiScreens': [
            {
              'id': 'root',
              'parentScreenId': null,
              'parentButtonId': null,
              'title': 'Panel główny',
              'imageId': 'root-image',
              'filename': 'start.png',
              'buttons': [
                {'id': 'left', 'label': 'Profil', 'x': 0.1, 'y': 0.5},
                {'id': 'right', 'label': 'Sklep', 'x': 0.9, 'y': 0.5},
                {'id': 'up', 'label': 'Mapa', 'x': 0.5, 'y': 0.1},
                {'id': 'down', 'label': 'Ustawienia', 'x': 0.5, 'y': 0.9},
              ],
            },
          ],
        },
      }
      ..workspaceFiles['root-image'] = image
      ..workspaceFiles['generated-image'] = image
      ..uiScreenGeneration = {
        'image': {'id': 'generated-image', 'filename': 'profil.png'},
        'chargedTokens': 1,
      };
    await _openSurvey(tester, adapter, running: true);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    await tester.pump();
    final root = tester.getCenter(find.byKey(const ValueKey('ui-screen-root')));
    final left = tester.getCenter(find.byKey(const ValueKey('ui-branch-left')));
    final right = tester.getCenter(
      find.byKey(const ValueKey('ui-branch-right')),
    );
    final up = tester.getCenter(find.byKey(const ValueKey('ui-branch-up')));
    final down = tester.getCenter(find.byKey(const ValueKey('ui-branch-down')));
    expect(left.dx, lessThan(root.dx));
    expect(right.dx, greaterThan(root.dx));
    expect(up.dy, lessThan(root.dy));
    expect(down.dy, greaterThan(root.dy));
    final generate = find.descendant(
      of: find.byKey(const ValueKey('ui-branch-left')),
      matching: find.byTooltip('Wygeneruj przez AI'),
    );
    await tester.tap(generate);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    await tester.pump();
    final request = adapter.requests.lastWhere(
      (request) => request.path.endsWith('/brief-ui/screens/generate'),
    );
    final body = request.data as Map;
    expect(body['prompt'], contains('Profil'));
    expect(body['prompt'], contains('Panel główny'));
    expect(body['referenceImageIds'], ['root-image']);
    final screens =
        ((adapter.draft!['questionnaireWorkflow'] as Map)['uiScreens'] as List);
    expect(screens[1]['title'], 'Profil');
    expect(screens[1]['parentButtonId'], 'left');
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('one prompt previews and applies a complete survey proposal', (
    tester,
  ) async {
    final adapter = _Adapter()
      ..draft = {
        'mode': 'basic',
        'step': 4,
        'survey': _validSurvey(),
        'referenceImages': [
          {'id': 'existing-reference', 'filename': 'owner-reference.png'},
        ],
      }
      ..surveySuggestion = {
        'project': {
          'name': 'Strategia Archipelagu',
          'description': 'Oryginalna gra strategiczna w przeglądarce.',
          'brief': 'Gra o rozwoju osad na archipelagu, zarządzaniu gospodarką, odkrywaniu wysp, handlu i współpracy. MVP obejmuje samouczek, osadę startową, podstawowe zasoby i czytelny interfejs. Szczegóły świata, parametry ekonomii i reguły rywalizacji wymagają zatwierdzenia.',
        },
        'survey': {
          'projectType': 'computer_game',
          'applicationType': null,
          'specialistDetails': {'genre': 'Strategia ekonomiczna'},
          'customProjectType': '',
          'platforms': ['web'],
          'customPlatforms': '',
          'audience': 'Gracze zainteresowani strategiami przeglądarkowymi.',
          'objective':
              'Stworzenie oryginalnej gry strategicznej w przeglądarce.',
          'shortDescription':
              'Gra strategiczna o rozwoju osady i współpracy graczy.',
          'keyFeatures': ['Rozwój osady', 'Współpraca w drużynach'],
          'designDirection': 'Czytelny, autorski interfejs fantasy.',
          'languages': ['polish'],
          'customLanguage': '',
          'monetization': 'free',
          'customMonetization': '',
          'integrations': '',
          'security': '',
          'accessibility': '',
          'performance': '',
          'technologyPreferences': 'Rekomendowany stos do potwierdzenia.',
          'successMetrics': '',
          'constraints': '',
          'targetDate': '',
          'budget': '',
          'referenceImageIds': [
            'generated-reference-1',
            'generated-reference-2',
            'generated-reference-3',
          ],
        },
        'referenceImages': [
          {
            'id': 'generated-reference-1',
            'filename': 'project-reference-1.png',
          },
          {
            'id': 'generated-reference-2',
            'filename': 'project-reference-2.png',
          },
          {
            'id': 'generated-reference-3',
            'filename': 'project-reference-3.png',
          },
        ],
        'assumptions': ['Szczegóły świata wymagają potwierdzenia.'],
        'openQuestions': ['Czy gra ma działać w czasie rzeczywistym?'],
      };
    await _openSurvey(tester, adapter);
    expect(
      find.byKey(const ValueKey('project-brief-survey-ai-chat')),
      findsOneWidget,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('project-brief-survey-ai-prompt')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('project-brief-survey-ai-prompt')),
      'Oryginalna gra strategiczna do przeglądarki o rozwoju osad i współpracy.',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('suggest-project-brief-survey')),
    );
    await tester.tap(
      find.byKey(const ValueKey('suggest-project-brief-survey')),
    );
    await tester.pumpAndSettle();

    final suggestionRequest = adapter.requests.singleWhere(
      (request) => request.path.endsWith('/brief-survey/suggest'),
    );
    expect(suggestionRequest.method, 'POST');
    expect(
      (suggestionRequest.data as Map)['prompt'],
      contains('Oryginalna gra strategiczna'),
    );
    expect((suggestionRequest.data as Map)['generateReferenceImages'], isTrue);
    expect(find.text('Podgląd propozycji AI'), findsOneWidget);
    expect(
      find.textContaining('Szczegóły świata wymagają potwierdzenia.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Czy gra ma działać w czasie rzeczywistym?'),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('apply-project-brief-survey-suggestion')),
    );
    await tester.pumpAndSettle();
    expect(adapter.draft?['survey']['projectType'], 'computer_game');
    expect(
      (adapter.draft?['referenceImages'] as List)
          .map((image) => (image as Map)['id'])
          .toList(),
      [
        'existing-reference',
        'generated-reference-1',
        'generated-reference-2',
        'generated-reference-3',
      ],
    );
    expect(adapter.draft?['survey']['referenceImageIds'], [
      'existing-reference',
      'generated-reference-1',
      'generated-reference-2',
      'generated-reference-3',
    ]);
    expect(
      adapter.draft?['survey']['sourcePrompt'],
      'Oryginalna gra strategiczna do przeglądarki o rozwoju osad i współpracy.',
    );
    expect(
      adapter.draft?['survey']['shortDescription'],
      'Gra strategiczna o rozwoju osady i współpracy graczy.',
    );
    expect(
      adapter.requests.any(
        (request) =>
            request.path.endsWith('/brief-survey') &&
            request.method == 'PUT' &&
            (request.data as Map)['survey']['projectType'] == 'computer_game',
      ),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
    await _openSurvey(tester, adapter);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('project-brief-survey-ai-prompt')),
          )
          .controller!
          .text,
      'Oryginalna gra strategiczna do przeglądarki o rozwoju osad i współpracy.',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('remove-survey-source-prompt')),
    );
    await tester.tap(find.byKey(const ValueKey('remove-survey-source-prompt')));
    await tester.pumpAndSettle();
    expect(
      (adapter.draft!['survey'] as Map).containsKey('sourcePrompt'),
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('new-project AI survey is a separate final step', (tester) async {
    final adapter = _Adapter()
      ..draft = {
        'mode': 'basic',
        'step': 3,
        'survey': _validSurvey(),
        'referenceImages': <Object>[],
      };
    await _openSurvey(tester, adapter);

    expect(find.text('Etap 4 z 5'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('project-brief-survey-ai-chat')),
      findsNothing,
    );
    await tester.tap(find.text('Dalej'));
    await tester.pumpAndSettle();
    expect(find.text('Etap 5 z 5'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(Form), matching: find.text('Ankieta AI')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('project-brief-survey-ai-chat')),
      findsOneWidget,
    );
    expect(find.text('Dodatkowe pytania AI'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('existing-project flow requires the map before modules', (
    tester,
  ) async {
    final adapter = _Adapter()
      ..draft = {
        'mode': 'basic',
        'step': 3,
        'survey': _validSurvey(),
        'referenceImages': <Object>[],
        'questionnaireWorkflow': {
          'path': 'edit',
          'scope': 'whole',
          'selectedModules': ['Logowanie'],
          'suggestedModules': ['Logowanie'],
        },
      };
    await _openSurvey(tester, adapter);

    expect(find.text('Etap 4 z 7'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('project-brief-survey-ai-chat')),
      findsNothing,
    );
    await tester.tap(find.text('Dalej'));
    await tester.pumpAndSettle();
    expect(find.text('Etap 5 z 7'), findsOneWidget);
    expect(find.byKey(const ValueKey('upload-ui-root-screen')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('project-brief-survey-ai-chat')),
      findsNothing,
    );

    await tester.tap(find.text('Dalej'));
    await tester.pumpAndSettle();
    expect(find.text('Wgraj obraz ekranu początkowego.'), findsOneWidget);
    expect(find.text('Wybierz funkcje i moduły do realizacji'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('module suggestions receive the map and preserve selections', (
    tester,
  ) async {
    final image = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
    );
    final screens = [
      {
        'id': 'root',
        'parentScreenId': null,
        'parentButtonId': null,
        'title': 'Start',
        'imageId': 'root-image',
        'filename': 'start.png',
        'buttons': [
          {'id': 'next', 'label': 'Dalej', 'x': 0.5, 'y': 0.5},
        ],
      },
      {
        'id': 'child',
        'parentScreenId': 'root',
        'parentButtonId': 'next',
        'title': 'Profil',
        'imageId': 'child-image',
        'filename': 'profil.png',
        'buttons': <Object>[],
      },
    ];
    final adapter = _Adapter()
      ..draft = {
        'mode': 'basic',
        'step': 5,
        'survey': _validSurvey(),
        'referenceImages': [
          {'id': 'root-image', 'filename': 'start.png'},
          {'id': 'child-image', 'filename': 'profil.png'},
        ],
        'questionnaireWorkflow': {
          'stepOrderVersion': 2,
          'path': 'edit',
          'scope': 'whole',
          'uiMapSubstep': 2,
          'uiScreens': screens,
          'selectedModules': ['Istniejący moduł'],
        },
      }
      ..workspaceFiles['root-image'] = image
      ..workspaceFiles['child-image'] = image
      ..surveySuggestion = {
        'modules': ['Profil użytkownika', '  Ustawienia  '],
        'chargedTokens': 2,
      };
    await _openSurvey(tester, adapter);
    final suggest = find.byKey(
      const ValueKey('suggest-existing-project-modules'),
    );
    await tester.ensureVisible(suggest);
    await tester.tap(suggest);
    await tester.pumpAndSettle();
    expect(find.text('Profil użytkownika'), findsOneWidget);
    expect(find.text('Istniejący moduł'), findsOneWidget);
    final request = adapter.requests.lastWhere(
      (request) => request.path.endsWith('/brief-survey/suggest'),
    );
    final body = request.data as Map;
    expect(body['generateModules'], isTrue);
    final map = (body['survey'] as Map)['uiMap'] as Map;
    expect((map['screens'] as List)[1]['parentButtonId'], 'next');
    final workflow = adapter.draft!['questionnaireWorkflow'] as Map;
    expect(workflow['selectedModules'], contains('Istniejący moduł'));
    expect(workflow['spentTokens'], 2);
    adapter.surveySuggestion = {
      'modules': ['OK moduł', 123],
      'chargedTokens': 1,
    };
    await tester.ensureVisible(suggest);
    await tester.tap(suggest);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('AI nie zwróciło listy modułów do wyboru.'),
      findsOneWidget,
    );
    expect(find.text('Profil użytkownika'), findsOneWidget);
  });

  testWidgets('legacy module step without a map requires the map', (
    tester,
  ) async {
    final adapter = _Adapter()
      ..draft = {
        'mode': 'basic',
        'step': 4,
        'survey': _validSurvey(),
        'referenceImages': <Object>[],
        'questionnaireWorkflow': {
          'path': 'edit',
          'scope': 'whole',
          'selectedModules': ['Wybrany moduł'],
        },
      };
    await _openSurvey(tester, adapter);
    expect(find.text('Etap 5 z 7'), findsOneWidget);
    expect(find.byKey(const ValueKey('upload-ui-root-screen')), findsOneWidget);
    expect(find.text('Wybierz funkcje i moduły do realizacji'), findsNothing);
  });

  testWidgets('legacy module step migrates after an existing map', (
    tester,
  ) async {
    final adapter = _Adapter()
      ..draft = {
        'mode': 'basic',
        'step': 4,
        'survey': _validSurvey(),
        'referenceImages': <Object>[],
        'questionnaireWorkflow': {
          'path': 'edit',
          'scope': 'whole',
          'uiMapSubstep': 2,
          'uiScreens': [
            {
              'id': 'root',
              'parentScreenId': null,
              'title': 'Start',
              'imageId': 'root-image',
              'filename': 'start.png',
              'buttons': <Object>[],
            },
          ],
          'selectedModules': ['Wybrany moduł'],
        },
      };
    await _openSurvey(tester, adapter);
    expect(find.text('Etap 6 z 7'), findsOneWidget);
    expect(find.text('Wybrany moduł'), findsOneWidget);
  });

  testWidgets(
    'opens the project brief generator instead of the standalone PDF editor',
    (tester) async {
      final adapter = _Adapter();
      await _openSurvey(tester, adapter);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('project-brief-generator-page')),
        findsOneWidget,
      );
      expect(find.text('Generuj projekt z ankiety'), findsOneWidget);
      expect(find.text('Generator · edycja PDF · Roboczy'), findsNothing);
      expect(
        adapter.requests.where(
          (request) =>
              request.path.endsWith('/brief-survey') && request.method != 'GET',
        ),
        isEmpty,
      );
      expect(
        adapter.requests.where((request) => request.path.endsWith('/tokens')),
        isNotEmpty,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('edits transferred from generation must be saved in the PDF', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final adapter = _Adapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
      ..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    final editorKey = GlobalKey<WorkspaceProjectBriefEditorViewState>();
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceProjectBriefEditorView(
          key: editorKey,
          api: ApiClient(dio: dio),
          project: (
            id: 'project-fixture',
            name: 'Roboczy',
            projectType: 'APPLICATION_CREATION',
            description: '',
            repository: null,
            mainGithubAccountId: null,
            brief: '',
            repositoryContext: '',
            isWorking: false,
            files: <WorkspaceFile>[],
            documents: <WorkspaceDocument>[],
            tasks: <WorkspaceTask>[],
          ),
          onChanged: () {},
          initialLayout: BriefLayout(
            text: const {'sections.0.name': 'Zmieniony tytuł'},
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Niezapisane zmiany'), findsOneWidget);
    final discard = editorKey.currentState!.confirmDiscardChanges();
    await tester.pumpAndSettle();
    expect(find.text('Niezapisane zmiany PDF'), findsOneWidget);
    await tester.tap(find.text('Anuluj'));
    await tester.pumpAndSettle();
    expect(await discard, isFalse);
    await tester.tap(find.text('Zapisz PDF'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pumpAndSettle();
    final save = adapter.requests.lastWhere(
      (request) =>
          request.path.endsWith('/brief-editor/save') &&
          (request.data as Map)['preview'] != true,
    );
    expect(((save.data as Map)['layout'] as Map)['text'], {
      'sections.0.name': 'Zmieniony tytuł',
    });
  });

  testWidgets('editor rejects a topic belonging to another PDF', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final conversation = WorkspaceAssistantConversation();
    conversation.selectDocumentTopic(
      projectId: 'project-fixture',
      documentKey: 'gdd-gameplay',
      title: 'GDD',
    );
    final adapter = _Adapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
      ..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceProjectBriefEditorView(
          api: ApiClient(dio: dio),
          assistantConversation: conversation,
          project: (
            id: 'project-fixture',
            name: 'Roboczy',
            projectType: 'APPLICATION_CREATION',
            description: '',
            repository: null,
            mainGithubAccountId: null,
            brief: '',
            repositoryContext: '',
            isWorking: false,
            files: <WorkspaceFile>[],
            documents: <WorkspaceDocument>[],
            tasks: <WorkspaceTask>[],
          ),
          onChanged: () {},
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.text('Ten temat należy do innego dokumentu PDF.'),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField).last).enabled,
      isFalse,
    );
    expect(
      adapter.requests.where(
        (request) => request.path.endsWith('/brief-edits'),
      ),
      isEmpty,
    );
  });

  testWidgets('page tools insert a blank page through the versioned PDF API', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final adapter = _Adapter();
    adapter.onlyOfficeEnabled = true;
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
      ..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceProjectBriefEditorView(
          api: ApiClient(dio: dio),
          project: (
            id: 'project-fixture',
            name: 'Roboczy',
            projectType: 'APPLICATION_CREATION',
            description: '',
            repository: null,
            mainGithubAccountId: null,
            brief: '',
            repositoryContext: '',
            isWorking: false,
            files: <WorkspaceFile>[],
            documents: <WorkspaceDocument>[],
            tasks: <WorkspaceTask>[],
          ),
          onChanged: () {},
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Otwórz pełny edytor PDF'), findsOneWidget);
    for (final action in [
      'insertBlankPage',
      'duplicatePage',
      'deletePage',
      'rotatePage',
    ]) {
      expect(find.byKey(ValueKey('pdf-page-tool-$action')), findsOneWidget);
    }
    await tester.tap(
      find.byKey(const ValueKey('pdf-page-tool-insertBlankPage')),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
    await tester.pumpAndSettle();

    final request = adapter.requests.singleWhere(
      (request) => request.path.endsWith('/brief-editor/pages'),
    );
    expect((request.data as Map)['operation'], {
      'action': 'insertBlankPage',
      'afterPage': 1,
    });
    expect(
      find.text('Dodano pustą stronę za stroną 1. Zapisano nową wersję PDF.'),
      findsOneWidget,
    );
    expect(find.text('Prostokąt'), findsOneWidget);
    expect(find.text('Elipsa'), findsOneWidget);
    expect(find.text('Linia'), findsOneWidget);
    expect(find.text('Strzałka'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pdf-shape-tool-arrow')));
    await tester.pumpAndSettle();
    expect(find.text('Wybierz miejsce kształtu'), findsOneWidget);
  });

  testWidgets('embedded editor selects and locks its document topic', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    FlutterSecureStorage.setMockInitialValues({});
    final conversation = WorkspaceAssistantConversation()
      ..persistenceUserId = 'user-fixture';
    final general = conversation.activeTopic.id;
    final adapter = _Adapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
      ..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceProjectBriefEditorView(
          api: ApiClient(dio: dio),
          assistantConversation: conversation,
          embedded: true,
          lockDocumentTopic: true,
          project: (
            id: 'project-fixture',
            name: 'Roboczy',
            projectType: 'APPLICATION_CREATION',
            description: '',
            repository: null,
            mainGithubAccountId: null,
            brief: '',
            repositoryContext: '',
            isWorking: false,
            files: <WorkspaceFile>[],
            documents: <WorkspaceDocument>[],
            tasks: <WorkspaceTask>[],
          ),
          onChanged: () {},
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(
      find.byKey(const ValueKey('project-brief-ai-chat-bubble')),
    );
    await tester.pumpAndSettle();
    expect(conversation.activeTopic.document?.projectId, 'project-fixture');
    expect(conversation.activeTopic.document?.documentKey, 'specification');
    final topic = conversation.activeTopic.id;
    await tester.tap(find.byKey(ValueKey('assistant-topic-$general')));
    await tester.pump();
    expect(conversation.activeTopic.id, topic);
    expect(find.byKey(const ValueKey('editor-chat-new-topic')), findsNothing);
  });

  testWidgets(
    'a saved PDF appears in mounted attachments without rebuilding its project',
    (tester) async {
      final adapter = _Adapter();
      final dio = Dio(
        BaseOptions(baseUrl: 'https://workspace.example.test/api'),
      )..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      final api = ApiClient(dio: dio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkspaceFilesPanel(
              api: api,
              collection: 'projects',
              ownerId: 'project-fixture',
              files: const [],
              onChanged: () {},
            ),
          ),
        ),
      );
      adapter.projectFiles.add({
        'id': 'new-pdf',
        'filename': 'nowy-dokument.pdf',
        'sizeBytes': 1234,
      });
      api.notifyWorkspaceFilesChanged('other-project');
      await tester.pumpAndSettle();
      expect(adapter.requests, isEmpty);
      api.notifyWorkspaceFilesChanged('project-fixture');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(find.text('nowy-dokument.pdf (2 KB)'), findsOneWidget);
      expect(
        adapter.requests.single.path,
        endsWith('/projects/project-fixture/files'),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      api.notifyWorkspaceFilesChanged('project-fixture');
      expect(adapter.requests, hasLength(1));
    },
  );

  testWidgets(
    'pasting an image uploads it without AI and preserves ordinary text paste',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      FlutterSecureStorage.setMockInitialValues({});
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': _validSurvey(),
          'referenceImages': <Object>[],
        };
      final dio = Dio(
        BaseOptions(baseUrl: 'https://workspace.example.test/api'),
      )..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      final clipboard = _Clipboard();
      final api = ApiClient(dio: dio);
      final editor = MaterialApp(
        home: WorkspaceProjectBriefEditorView(
          api: api,
          project: (
            id: 'project-fixture',
            name: 'Roboczy',
            projectType: 'APPLICATION_CREATION',
            description: '',
            repository: null,
            mainGithubAccountId: null,
            brief: '',
            repositoryContext: '',
            isWorking: false,
            files: <WorkspaceFile>[],
            documents: <WorkspaceDocument>[],
            tasks: <WorkspaceTask>[],
          ),
          onChanged: () {},
          clipboard: clipboard,
        ),
      );
      await tester.pumpWidget(editor);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('editor-chat-new-topic')));
      await tester.pumpAndSettle();
      expect(
        ((adapter.draft!['assistantConversation'] as Map)['topics'] as List)
            .length,
        2,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(editor);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Edycja PDF'), findsOneWidget);
      await tester.tap(find.text('Wklej zdjęcie'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(clipboard.reads, 1);
      expect(adapter.projectFiles.single['filename'], 'wklejony.png');
      expect(api.workspaceFileChanges.value?.projectId, 'project-fixture');
      expect(
        find.textContaining('Zdjęcie dodano do załączników.'),
        findsOneWidget,
      );
      expect(
        adapter.requests
            .where((request) => request.method == 'POST')
            .every(
              (request) =>
                  request.path.endsWith('/files') ||
                  (request.path.endsWith('/brief-editor/save') &&
                      (request.data as Map)['preview'] == true),
            ),
        true,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async => call.method == 'Clipboard.getData'
                ? {'text': 'wklejony tekst'}
                : null,
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final field = find.byType(TextField).last;
      await tester.tap(field);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(clipboard.reads, 1);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'wklejony tekst',
      );
      final controller = tester
          .widget<BriefHiddenBlocksButton>(find.byType(BriefHiddenBlocksButton))
          .controller;
      controller.select(controller.blockById('sections.0.name')!);
      controller.toggleBold();
      await tester.pump();
      await tester.enterText(field, 'Popraw opis projektu');
      await tester.tap(find.text('Wyślij do AI'));
      await tester.pump();
      expect(
        find.text('Zapisz ręczne zmiany PDF przed wysłaniem prośby do AI.'),
        findsOneWidget,
      );
      expect(
        adapter.requests.where(
          (request) => request.path.endsWith('/brief-edits'),
        ),
        isEmpty,
      );
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Popraw opis projektu',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  test(
    'preview editor sends manual layout and returns the block map',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'control_center.session': 'fixture-session',
        'control_center.csrf': 'fixture-csrf',
      });
      final adapter = _Adapter();
      final dio = Dio(
        BaseOptions(baseUrl: 'https://workspace.example.test/api'),
      )..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      final layout = {
        'text': {'sections.0.name': 'Nagłówek edytowany ręcznie'},
        'style': <String, Object>{},
        'hidden': <Object>[],
        'inserts': <Object>[],
      };

      final preview = await ApiClient(dio: dio)
          .loadProjectBriefPreviewEditor('analysis-fixture', layout: layout);

      expect(preview.bytes, isNotNull);
      expect(String.fromCharCodes(preview.bytes!.take(5)), '%PDF-');
      expect(preview.blocks, isA<Map>());
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.method, 'POST');
      expect((adapter.requests.single.data as Map)['layout'], layout);
    },
  );

  for (final completed in [false, true]) {
    for (final category in ['illustrations', 'references', 'descriptions']) {
      testWidgets(
        'regenerates only $category with consent (completed=$completed)',
        (tester) async {
          final adapter = _Adapter()
            ..draft = {
              'mode': 'basic',
              'step': 3,
              'survey': _validSurvey(),
              'referenceImages': <Object>[],
              'analysisId': 'source-document',
              'generationStage': 'generate',
              'workflowBudgetTokens': 500,
            };
          if (completed) {
            adapter.completedAnalysis = _completedAnalysis();
          }
          await _openSurvey(tester, adapter);
          for (final key in ['illustrations', 'references', 'descriptions']) {
            expect(find.byKey(ValueKey('regenerate-$key')), findsOneWidget);
          }
          final button = find.byKey(ValueKey('regenerate-$category'));
          await tester.ensureVisible(button);
          await tester.tap(button);
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(TextButton, 'Anuluj').last);
          await tester.pumpAndSettle();
          expect(
            adapter.requests.where(
              (r) => r.path.endsWith('/brief-generations'),
            ),
            isEmpty,
          );
          await tester.tap(button);
          await tester.pumpAndSettle();
          final confirm = find.text('Zatwierdź pulę i generuj od nowa');
          await tester.tap(confirm);
          await tester.pumpAndSettle();
          expect(
            find.text('Podaj dodatnią, całkowitą liczbę tokenów.'),
            findsOneWidget,
          );
          expect(
            adapter.requests.where(
              (r) => r.path.endsWith('/brief-generations'),
            ),
            isEmpty,
          );
          await tester.enterText(
            find.byKey(const ValueKey('regeneration-token-pool')),
            '200',
          );
          await tester.tap(confirm);
          await tester.pumpAndSettle();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pumpAndSettle();
          final payload =
              adapter.requests
                      .where((r) => r.path.endsWith('/brief-generations'))
                      .single
                      .data
                  as Map;
          expect(payload['regenerateCategory'], category);
          expect(payload['resumeAnalysisId'], 'source-document');
          expect(payload['tokenConsent'], 'workflow');
          expect(payload['workflowBudgetTokens'], 200);
          if (completed) expect(adapter.draft!['analysisId'], 'saved-analysis');
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets(
    'unconfirmed regeneration preserves category and request key across reopening',
    (tester) async {
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': _validSurvey(),
          'referenceImages': <Object>[],
          'analysisId': 'source-document',
          'generationStage': 'generate',
          'workflowBudgetTokens': 500,
        }
        ..failedStarts = 1;
      await _openSurvey(tester, adapter);
      final button = find.byKey(const ValueKey('regenerate-illustrations'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('regeneration-token-pool')),
        '200',
      );
      await tester.tap(find.text('Zatwierdź pulę i generuj od nowa'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      final first = Map<String, dynamic>.from(
        adapter.requests
                .where((r) => r.path.endsWith('/brief-generations'))
                .single
                .data
            as Map,
      );
      expect(adapter.draft!['generationRegenerateCategory'], 'illustrations');
      await tester.pumpWidget(const SizedBox());
      await _openSurvey(tester, adapter);
      await tester.tap(find.text('Wznów od zapisanego etapu'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('resume-total-token-pool')),
        '200',
      );
      await tester.tap(find.text('Zatwierdź pulę i wznów'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      final requests = adapter.requests
          .where((r) => r.path.endsWith('/brief-generations'))
          .toList();
      expect(requests, hasLength(2));
      expect(requests.last.data, first);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final status in ['PAUSED', 'FAILED', 'UNKNOWN', 'QUEUED', 'RUNNING']) {
    testWidgets('cumulative tokens survive reopening a $status generation', (
      tester,
    ) async {
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': _validSurvey(),
          'referenceImages': <Object>[],
          'analysisId': 'latest-attempt',
          'generationStage': 'generate',
          'workflowBudgetTokens': 500,
        }
        ..runningAnalysis = {
          'id': 'latest-attempt',
          'projectId': 'project-fixture',
          'status': status,
          'projectBriefUsage': {
            'totalCostMicros': 150123,
            'currentCostMicros': 10123,
            'previousAttemptsCostMicros': 130000,
            'specificationCostMicros': 10000,
            'unresolvedReservationMicros': status == 'UNKNOWN' ? 5000 : 0,
          },
          'result': {
            'projectBriefProgress': {
              'phase': 'chapter_started',
              'costMicros': 10123,
            },
          },
        };
      for (var reopening = 0; reopening < 2; reopening++) {
        await _openSurvey(
          tester,
          adapter,
          running: status == 'RUNNING' || status == 'QUEUED',
        );
        expect(
          find.text('Rozliczono: 150,12 tokenów aplikacji'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Zatwierdzona pula maksymalna: 500'),
          findsOneWidget,
        );
        expect(find.textContaining('bieżąca próba'), findsNothing);
        expect(find.textContaining('przed wznowieniem'), findsNothing);
        expect(find.textContaining('Niepotwierdzona rezerwacja'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
      }
      expect(
        adapter.requests.where((r) => r.path.endsWith('/brief-generations')),
        isEmpty,
      );
    });
  }

  for (final (phase, message) in [
    (
      'visual_references_started',
      'Analizuję perspektywę, budynki, materiały i układ UI',
    ),
    (
      'visual_references_checkpointed',
      'Zapisano wspólny kontekst obrazów referencyjnych',
    ),
  ]) {
    testWidgets('reference context phase $phase has an explicit log message', (
      tester,
    ) async {
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': _validSurvey(),
          'referenceImages': <Object>[],
          'analysisId': 'saved-analysis',
          'generationStage': 'generate',
        }
        ..runningAnalysis = {
          'id': 'saved-analysis',
          'projectId': 'project-fixture',
          'status': 'PAUSED',
          'errorCode': 'PROJECT_BRIEF_CONTINUATION_REQUIRED',
          'result': {
            'projectBriefProgress': {'phase': phase},
            'projectBriefEvents': [
              {'phase': phase, 'at': '2031-01-01T10:00:00.000Z'},
            ],
          },
        };
      await _openSurvey(tester, adapter);
      expect(find.textContaining(message), findsWidgets);
      expect(
        adapter.requests.where((r) => r.path.endsWith('/brief-generations')),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final committed in [false, true]) {
    testWidgets(
      'lost resume response recovers committed=$committed with the same idempotency key and no duplicate start',
      (tester) async {
        final adapter = _Adapter()
          ..draft = {
            'mode': 'basic',
            'step': 3,
            'survey': _validSurvey(),
            'referenceImages': <Object>[],
            'analysisId': 'original-attempt',
            'generationStage': 'generate',
          }
          ..runningAnalysis = {
            'id': 'original-attempt',
            'projectId': 'project-fixture',
            'status': 'PAUSED',
            'result': {
              'projectBriefProgress': {
                'phase': 'chapter_checkpointed',
                'completedSections': 24,
                'totalSections': 24,
              },
            },
          };
        await _openSurvey(tester, adapter);
        adapter.failedStarts = 1;
        adapter.confirmedStart = committed
            ? {'id': 'confirmed-attempt', 'status': 'QUEUED'}
            : null;
        adapter.runningAnalysis = {
          'id': 'confirmed-attempt',
          'projectId': 'project-fixture',
          'status': 'PAUSED',
          'result': {
            'projectBriefProgress': {
              'phase': 'chapter_checkpointed',
              'completedSections': 24,
              'totalSections': 24,
            },
          },
        };
        await tester.tap(find.text('Wznów od zapisanego etapu'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('resume-total-token-pool')),
          '100',
        );
        await tester.tap(find.text('Zatwierdź pulę i wznów'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();
        final generationStarts = adapter.requests.where(
          (r) => r.method == 'POST' && r.path.endsWith('/brief-generations'),
        );
        final first = generationStarts.single;
        final key = (first.data as Map)['requestKey'];
        expect(
          adapter.requests.where(
            (r) => r.path.endsWith('/brief-generations/requests/$key'),
          ),
          hasLength(1),
        );
        if (committed) {
          expect(adapter.draft?['analysisId'], 'confirmed-attempt');
          expect(
            find.textContaining('Nie potwierdzono startu generowania'),
            findsNothing,
          );
          expect(
            adapter.requests.where(
              (r) =>
                  r.method == 'POST' && r.path.endsWith('/brief-generations'),
            ),
            hasLength(1),
          );
        } else {
          expect(
            find.textContaining('Nie potwierdzono startu generowania'),
            findsOneWidget,
          );
          expect(adapter.draft?['analysisId'], 'original-attempt');
          expect(adapter.draft?['generationRequestKey'], key);
          expect(adapter.draft?['generationStartUnconfirmed'], true);
          await tester.pumpWidget(const SizedBox());
          adapter.runningAnalysis = {
            'id': 'original-attempt',
            'projectId': 'project-fixture',
            'status': 'PAUSED',
            'errorCode': 'PROJECT_BRIEF_CONTINUATION_REQUIRED',
            'result': {
              'projectBriefProgress': {
                'phase': 'chapter_checkpointed',
                'completedSections': 24,
                'totalSections': 24,
              },
            },
          };
          await _openSurvey(tester, adapter);
          await tester.tap(find.text('Wznów od zapisanego etapu'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('resume-total-token-pool')),
            '100',
          );
          await tester.tap(find.text('Zatwierdź pulę i wznów'));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pumpAndSettle();
          final posts = adapter.requests
              .where(
                (r) =>
                    r.method == 'POST' && r.path.endsWith('/brief-generations'),
              )
              .toList();
          expect(posts, hasLength(2));
          expect(
            (posts.last.data as Map)['requestKey'],
            key,
            reason: 'Unconfirmed start must not create another request key on the next explicit click.',
          );
          expect(
            posts.last.data,
            posts.first.data,
            reason: 'Reload must preserve the approved budget and resume payload, not ask for another allowance.',
          );
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final failureStatus in <int?>[null, 503]) {
    testWidgets(
      'status reconnects after $failureStatus without restarting the saved generation or discarding its PDF',
      (tester) async {
        final adapter = _Adapter()
          ..draft = {
            'mode': 'basic',
            'step': 3,
            'survey': _validSurvey(),
            'referenceImages': <Object>[],
            'analysisId': 'running-analysis',
            'generationStage': 'generate',
          }
          ..runningAnalysis = {
            'id': 'running-analysis',
            'projectId': 'project-fixture',
            'status': 'RUNNING',
            'result': {
              'projectBriefProgress': {
                'phase': 'chapter_checkpointed',
                'completedSections': 5,
                'totalSections': 12,
              },
            },
          };
        await _openSurvey(tester, adapter);
        final generationProgress = find.byKey(
          const ValueKey('document-generation-progress'),
        );
        expect(generationProgress, findsOneWidget);
        expect(find.text('Trwa generowanie dokumentacji'), findsOneWidget);
        final pdfKey = tester
            .widget<PdfViewer>(find.byType(PdfViewer))
            .documentRef
            .key;
        adapter.analysisFailures = 4;
        adapter.analysisFailureStatus = failureStatus;
        await tester.pump(const Duration(seconds: 2));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 700)),
        );
        await tester.pump();
        expect(
          find.textContaining('Automatycznie sprawdzę to samo zadanie za 2 s'),
          findsOneWidget,
        );
        expect(find.text('Wznów od zapisanego etapu'), findsNothing);
        expect(
          tester.widget<PdfViewer>(find.byType(PdfViewer)).documentRef.key,
          pdfKey,
        );
        await tester.pump(const Duration(seconds: 2));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 500));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        expect(
          find.textContaining('Automatycznie sprawdzę to samo zadanie za 4 s'),
          findsOneWidget,
        );
        adapter.runningAnalysis = {
          'id': 'running-analysis',
          'projectId': 'project-fixture',
          'status': 'PAUSED',
          'result': {
            'projectBriefProgress': {
              'phase': 'chapter_checkpointed',
              'completedSections': 6,
              'totalSections': 12,
            },
          },
        };
        await tester.pump(const Duration(seconds: 4));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Automatycznie sprawdzę to samo zadanie'),
          findsNothing,
        );
        expect(find.text('Wznów od zapisanego etapu'), findsOneWidget);
        expect(generationProgress, findsNothing);
        expect(
          adapter.requests.where(
            (r) => r.method == 'POST' && r.path.endsWith('/brief-generations'),
          ),
          isEmpty,
        );
        expect(
          adapter.requests
              .where(
                (r) =>
                    r.path.contains('/workspace/analyses/') &&
                    !r.path.endsWith('/project-brief-preview') &&
                    !r.path.endsWith('/project-brief-preview-edit') &&
                    !r.path.endsWith('/project-brief-tiles'),
              )
              .every((r) => r.path.endsWith('/running-analysis')),
          isTrue,
        );
        expect(adapter.draft?['analysisId'], 'running-analysis');
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'authentication failure stops monitoring instead of reconnecting forever',
    (tester) async {
      final adapter = _Adapter()
        ..analysisFailures = 1
        ..analysisFailureStatus = 401
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': _validSurvey(),
          'referenceImages': <Object>[],
          'analysisId': 'running-analysis',
          'generationStage': 'generate',
        };
      await _openSurvey(tester, adapter);
      expect(
        find.textContaining('Automatycznie sprawdzę to samo zadanie'),
        findsNothing,
      );
      expect(find.text('Sprawdź status generowania'), findsOneWidget);
      expect(
        adapter.requests.where((r) => r.path.endsWith('/running-analysis')),
        hasLength(1),
      );
      expect(
        adapter.requests.where(
          (r) => r.method == 'POST' && r.path.endsWith('/brief-generations'),
        ),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'unknown provider outcome releases unused tokens and requires resume consent',
    (tester) async {
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': _validSurvey(),
          'referenceImages': <Object>[],
          'analysisId': 'latest-attempt',
          'resumeAnalysisId': 'older-attempt',
          'generationStage': 'generate',
        }
        ..runningAnalysis = {
          'id': 'latest-attempt',
          'projectId': 'project-fixture',
          'status': 'UNKNOWN',
          'errorCode': 'OPENAI_UNAVAILABLE',
          'errorMessage': 'Nie potwierdzono odpowiedzi OpenRouter.',
          'result': {
            'projectBriefProgress': {
              'phase': 'stage_request_started',
              'completedSections': 9,
              'totalSections': 12,
            },
          },
        };
      await _openSurvey(tester, adapter);
      expect(find.text('Wznów od zapisanego etapu'), findsOneWidget);
      expect(adapter.draft?['analysisId'], 'latest-attempt');
      expect(adapter.draft?['resumeAnalysisId'], 'latest-attempt');
      await tester.tap(find.text('Wróć do ankiety'));
      await tester.pumpAndSettle();
      expect(find.text('Etap 1 z 5'), findsOneWidget);
      expect(find.text('Wróć do generowania'), findsOneWidget);
      await tester.tap(find.text('Wróć do generowania'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wznów od zapisanego etapu'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('może jeszcze zostać rozliczony'),
        findsOneWidget,
      );
      expect(
        adapter.requests.where((r) => r.path.endsWith('/brief-generations')),
        isEmpty,
      );
      await tester.tap(find.text('Pozostaw wstrzymane'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wznów od zapisanego etapu'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('resume-total-token-pool')),
        '100',
      );
      await tester.tap(find.text('Zatwierdź pulę i wznów'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      final request = adapter.requests
          .where((r) => r.path.endsWith('/brief-generations'))
          .single;
      expect((request.data as Map)['resumeAnalysisId'], 'latest-attempt');
      expect((request.data as Map)['acknowledgeUncertainRetry'], true);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'recovering an older interrupted generation restores its own survey without a paid request',
    (tester) async {
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 0,
          'survey': _validSurvey(),
          'referenceImages': <Object>[],
          'analysisId': 'newer-one-chapter',
          'generationStage': 'generate',
          'approvedSpecificationId': 'newer-specification',
          'workflowBudgetTokens': 100,
        }
        ..recoverableAttempts = [
          {
            'analysisId': 'older-24-chapters',
            'status': 'UNKNOWN',
            'completedSections': 24,
            'createdAt': '2026-11-10T16:23:00Z',
            'documentMode': 'complete',
            'survey': {
              ..._validSurvey(),
              'shortDescription':
                  'Oryginalny opis ze starszej zapisanej próby.',
            },
            'workflowBudgetTokens': 3000,
          },
        ]
        ..runningAnalysis = {
          'id': 'newer-one-chapter',
          'projectId': 'project-fixture',
          'status': 'CANCELLED',
          'result': {
            'projectBriefProgress': {
              'phase': 'chapter_checkpointed',
              'completedSections': 1,
              'totalSections': 24,
            },
          },
        };
      await _openSurvey(tester, adapter);
      await tester.tap(find.text('Wróć do ankiety'));
      await tester.pumpAndSettle();
      adapter.runningAnalysis = {
        'id': 'older-24-chapters',
        'projectId': 'project-fixture',
        'status': 'UNKNOWN',
        'result': {
          'projectBriefProgress': {
            'phase': 'stage_request_started',
            'completedSections': 24,
            'totalSections': 24,
          },
        },
      };
      await tester.tap(find.text('Odzyskaj zapisany postęp'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zapisane rozdziały: 24'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Wznów od zapisanego etapu'), findsOneWidget);
      expect(
        adapter.draft?['survey']['shortDescription'],
        'Oryginalny opis ze starszej zapisanej próby.',
      );
      expect(adapter.draft?['analysisId'], 'older-24-chapters');
      expect(adapter.draft?['workflowBudgetTokens'], 3000);
      expect(
        adapter.requests.where(
          (r) => r.path.endsWith('/analyses/newer-specification'),
        ),
        hasLength(1),
        reason: 'Recovering an older attempt must not inherit a specification from the newer saved draft.',
      );
      expect(
        adapter.requests.where(
          (r) => r.method == 'POST' && r.path.endsWith('/brief-generations'),
        ),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'refresh replaces the PDF viewer source identity instead of keeping the first chapter document cached',
    (tester) async {
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': _validSurvey(),
          'referenceImages': <Object>[],
          'analysisId': 'saved-analysis',
          'generationStage': 'generate',
        }
        ..runningAnalysis = {
          'id': 'saved-analysis',
          'projectId': 'project-fixture',
          'status': 'PAUSED',
          'result': {
            'projectBriefProgress': {
              'phase': 'chapter_checkpointed',
              'completedSections': 9,
              'totalSections': 12,
            },
          },
        };
      await _openSurvey(tester, adapter);
      final viewer = find.byType(PdfViewer);
      expect(viewer, findsOneWidget);
      final initial = tester.widget<PdfViewer>(viewer).documentRef.key;
      final refreshButton = tester.widget<IconButton>(
        find.byWidgetPredicate(
          (widget) => widget is IconButton && widget.tooltip == 'Odśwież PDF',
        ),
      );
      expect(refreshButton.onPressed, isNotNull);
      refreshButton.onPressed!();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      final refreshed = tester.widget<PdfViewer>(viewer).documentRef.key;
      expect(refreshed, isNot(initial));
      expect(adapter.previewDownloads, greaterThan(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'restored incomplete survey navigates to and marks an invalid hidden field',
    (tester) async {
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': {..._validSurvey(), 'shortDescription': 'Krótko'},
          'referenceImages': <Object>[],
        };
      await _openSurvey(tester, adapter);
      await tester.tap(find.text('Dalej'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('Rozpocznij analizę ankiety i generowanie dokumentacji'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Etap 3 z 5'), findsOneWidget);
      final field = find.widgetWithText(TextFormField, 'Opis pomysłu *');
      final state = tester.state<FormFieldState<String>>(field);
      expect(state.hasError, isTrue);
      expect(state.errorText, contains('co najmniej 20'));
      final rect = tester.getRect(field);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThan(tester.view.physicalSize.height));
      expect(
        adapter.requests.where((r) => r.path.endsWith('/brief-generations')),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'adaptive questions are optional, saved and restored with custom answers',
    (tester) async {
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': _validSurvey(),
          'referenceImages': <Object>[],
        }
        ..surveySuggestion = {
          'questionSetId': 'question-set',
          'questions': [
            {
              'id': 'engine',
              'question': 'Jaki silnik?',
              'options': ['Unreal', 'Unity'],
            },
            {
              'id': 'code',
              'question': 'Jak pisać kod?',
              'options': ['C++', 'Blueprint'],
            },
          ],
          'chargedTokens': 1,
        };
      await _openSurvey(tester, adapter);
      await tester.tap(find.text('Dalej'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Przygotuj pytania AI'));
      await tester.tap(find.text('Przygotuj pytania AI'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('adaptive-engine')));
      await tester.tap(find.byKey(const ValueKey('adaptive-engine')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unreal').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('adaptive-code')));
      await tester.tap(find.byKey(const ValueKey('adaptive-code')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inna odpowiedź').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('adaptive-custom-code')),
        'Rust',
      );
      await tester.tap(find.text('Zapisz stan ankiety'));
      await tester.pumpAndSettle();
      final questions =
          (adapter.draft!['survey']['adaptiveQuestions']['questions'] as List);
      expect(questions[0]['answer'], 'Unreal');
      expect(questions[1]['answer'], 'Rust');
      await tester.pumpWidget(const SizedBox());
      await _openSurvey(tester, adapter);
      expect(
        find.byKey(const ValueKey('adaptive-custom-code')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('adaptive-custom-code')),
            )
            .initialValue,
        'Rust',
      );
      expect(
        adapter.requests.where((r) => r.path.endsWith('/brief-survey/suggest')),
        hasLength(1),
      );
      expect(
        find.text(
          'AI może dobrać dodatkowe pytania do projektu. To opcjonalna część ankiety - odpowiedzi możesz pominąć.',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'server field errors survive the API and scroll to an earlier survey step',
    (tester) async {
      final adapter = _Adapter()
        ..rejectedSurveyField = 'shortDescription'
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': {
            ..._validSurvey(),
            'adaptiveQuestions': _answeredAdaptiveQuestions(),
          },
          'referenceImages': <Object>[],
        };
      await _openSurvey(tester, adapter);
      await tester.tap(find.text('Dalej'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('Rozpocznij analizę ankiety i generowanie dokumentacji'),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Etap 3 z 5'), findsOneWidget);
      final field = find.widgetWithText(TextFormField, 'Opis pomysłu *');
      expect(
        tester.state<FormFieldState<String>>(field).errorText,
        'Popraw treść tego pola.',
      );
      expect(tester.getRect(field).top, greaterThanOrEqualTo(0));
      await tester.enterText(
        field,
        'Poprawiony szczegółowy opis projektu i jego zachowania.',
      );
      await tester.pumpAndSettle();
      expect(tester.state<FormFieldState<String>>(field).hasError, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('empty platform selection is marked red and scrolled into view', (
    tester,
  ) async {
    final adapter = _Adapter()
      ..draft = {
        'mode': 'basic',
        'step': 2,
        'survey': {..._validSurvey(), 'platforms': <String>[]},
        'referenceImages': <Object>[],
      };
    await _openSurvey(tester, adapter);
    final description = find.widgetWithText(TextFormField, 'Opis pomysłu *');
    await tester.ensureVisible(description);
    await tester.tap(find.text('Dalej'));
    await tester.pumpAndSettle();
    expect(find.text('Etap 3 z 5'), findsOneWidget);
    expect(find.text('Wybierz co najmniej jedną opcję.'), findsOneWidget);
    expect(
      tester.getRect(find.text('Platformy docelowe * (od 1 do 8)')).top,
      greaterThanOrEqualTo(0),
    );
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'reference image uploads use the larger dedicated project endpoint',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'control_center.session': 'fixture-session',
        'control_center.csrf': 'fixture-csrf',
      });
      final adapter = _Adapter();
      final dio = Dio(
        BaseOptions(baseUrl: 'https://workspace.example.test/api'),
      )..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));

      final response = await ApiClient(dio: dio)
          .uploadProjectBriefReferenceImage(
            projectId: 'project-fixture',
            filename: 'reference.png',
            bytes: Uint8List(3 * 1024 * 1024),
          );

      expect(response['file'], {'id': 'reference-image-fixture'});
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.method, 'POST');
      expect(
        adapter.requests.single.path,
        '/workspace/projects/project-fixture/brief-reference-images',
      );
    },
  );

  testWidgets('project generator opens as a page and advances the survey', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'control_center.session': 'fixture-session',
      'control_center.csrf': 'fixture-csrf',
    });
    final adapter = _Adapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
      ..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    final api = ApiClient(dio: dio);
    const project = (
      id: 'project-fixture',
      name: 'Gra testowa',
      projectType: 'APPLICATION_CREATION',
      description: 'Poprzedni opis',
      repository: 'example/game',
      mainGithubAccountId: null,
      brief: 'Poprzedni brief',
      repositoryContext: '',
      isWorking: false,
      files: <WorkspaceFile>[],
      documents: <WorkspaceDocument>[],
      tasks: <WorkspaceTask>[],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showWorkspaceProjectBriefGenerator(
              context,
              api: api,
              project: project,
              teamName: 'Zespół testowy',
              onChanged: () {},
            ),
            child: const Text('Generuj projekt z ankiety'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Generuj projekt z ankiety'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('project-brief-generator-page')),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.text('Generuj Dokumentację Projektu z Ankiety'),
      findsOneWidget,
    );
    expect(find.textContaining('Wypełnij ankietę'), findsOneWidget);
    expect(find.byKey(const ValueKey('projectBriefModebasic')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('projectBriefModeextended')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('projectBriefModecomplete')),
      findsOneWidget,
    );
    expect(
      find.textContaining('Wycena na podstawie ankiety'),
      findsNWidgets(3),
    );
    expect(find.textContaining('Najtańszy zakres.'), findsOneWidget);
    expect(find.text('Dostępne tokeny: 1234'), findsOneWidget);
    expect(find.text('Etap 1 z 5'), findsOneWidget);
    final semantics = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.byKey(const ValueKey('survey-step-1'))),
      matchesSemantics(label: 'Krok 1 z 5: Zakres, bieżący'),
    );
    semantics.dispose();
    await tester.tap(find.text('Dalej'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('questionnaire-create-new-project')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('questionnaire-edit-existing-project')),
      findsOneWidget,
    );
    final createProjectChoice = find.byKey(
      const ValueKey('questionnaire-create-new-project'),
    );
    await tester.ensureVisible(createProjectChoice);
    await tester.tap(createProjectChoice);
    await tester.pumpAndSettle();
    expect(find.text('Etap 2 z 5'), findsOneWidget);
    expect(find.text('Zapisz stan ankiety'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('projectBriefProjectType')),
      findsOneWidget,
    );
    expect(
      tester.getSize(find.byType(SingleChildScrollView)).height,
      greaterThan(0),
    );
    final projectTypeDropdown = tester.widget<DropdownButtonFormField<String>>(
      find.byKey(const ValueKey('projectBriefProjectType')),
    );
    expect(projectTypeDropdown.onChanged, isNotNull);
    await tester.ensureVisible(
      find.byKey(const ValueKey('projectBriefProjectType')),
    );
    await tester.tap(find.byKey(const ValueKey('projectBriefProjectType')));
    await tester.pumpAndSettle();
    expect(find.text('Aplikacja'), findsWidgets);
    await tester.tap(find.text('Aplikacja').last);
    await tester.pumpAndSettle();
    expect(find.text('Uprawnienia i kontrola dostępu'), findsOneWidget);
    expect(find.text('Użytkownicy i uprawnienia'), findsNothing);
    await tester.tap(find.text('Zapisz stan ankiety'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(adapter.draft!['step'], 1);
    expect((adapter.draft!['survey'] as Map)['projectType'], 'application');
    await tester.tap(find.text('Anuluj'));
    await tester.pumpAndSettle();
    expect(find.text('Generuj projekt z ankiety'), findsOneWidget);
    expect(
      adapter.requests.where((request) => request.method == 'POST'),
      isEmpty,
    );
    await tester.tap(find.text('Generuj projekt z ankiety'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Etap 2 z 5'), findsOneWidget);
    expect(find.text('Uprawnienia i kontrola dostępu'), findsOneWidget);
    await tester.tap(find.text('Anuluj'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'existing-project single-change questionnaire skips the full survey and saves selected modules',
    (tester) async {
      final adapter = _Adapter();
      await _openSurvey(tester, adapter);
      await tester.tap(find.text('Dalej'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('questionnaire-edit-existing-project')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('questionnaire-edit-single-feature')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ankieta pojedynczej zmiany'), findsOneWidget);
      expect(find.text('Etap 2 z 3'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Co chcesz dodać lub zmienić? *'),
        'Logowanie przez Google',
      );
      await tester.enterText(
        find.widgetWithText(
          TextFormField,
          'Jaki problem ma rozwiązać ta zmiana? *',
        ),
        'Użytkownicy mają logować się szybko i bez hasła.',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Kto będzie z niej korzystać? *'),
        'Nowi użytkownicy aplikacji',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Jak ma działać krok po kroku? *'),
        'Użytkownik wybiera konto Google, potwierdza zgodę, a system tworzy konto.',
      );
      await tester.enterText(
        find.widgetWithText(
          TextFormField,
          'Po czym poznamy, że jest gotowa? *',
        ),
        'Konto jest utworzone, a błąd jest pokazany w razie niepowodzenia.',
      );
      await tester.tap(find.text('Dalej'));
      await tester.pumpAndSettle();

      expect(
        find.text('Wybierz funkcje i moduły do realizacji'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('custom-edit-module')),
        'Integracja OAuth z Google',
      );
      await tester.tap(find.text('Dodaj moduł do listy'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('edit-module-Integracja OAuth z Google')),
        findsOneWidget,
      );
      await tester.tap(find.text('Zapisz stan ankiety'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      final workflow = adapter.draft!['questionnaireWorkflow'] as Map;
      expect(workflow['path'], 'edit');
      expect(workflow['scope'], 'single');
      expect(
        workflow['selectedModules'],
        contains('Integracja OAuth z Google'),
      );
      final survey = adapter.draft!['survey'] as Map;
      expect(survey['objective'], contains('logować się szybko'));
      expect(survey['keyFeatures'], contains('Integracja OAuth z Google'));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'paused generation opens a split workspace and requests a new total token pool',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      FlutterSecureStorage.setMockInitialValues({
        'control_center.session': 'fixture-session',
        'control_center.csrf': 'fixture-csrf',
      });
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': {
            'projectType': 'application',
            'platforms': ['web'],
          },
          'referenceImages': <Object>[],
          'workflowBudgetTokens': 150,
          'generationStage': 'generate',
        };
      final dio = Dio(
        BaseOptions(baseUrl: 'https://workspace.example.test/api'),
      )..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showWorkspaceProjectBriefGenerator(
                context,
                api: ApiClient(dio: dio),
                project: (
                  id: 'project-fixture',
                  name: 'Roboczy',
                  projectType: 'APPLICATION_CREATION',
                  description: '',
                  repository: 'example/game',
                  mainGithubAccountId: null,
                  brief: '',
                  repositoryContext: '',
                  isWorking: false,
                  files: <WorkspaceFile>[],
                  documents: <WorkspaceDocument>[],
                  tasks: <WorkspaceTask>[],
                ),
                onChanged: () {},
                activeGeneration: (
                  analysisId: 'saved-analysis',
                  projectId: 'project-fixture',
                  generationStage: 'generate',
                  status: 'RUNNING',
                  teamId: null,
                  teamName: null,
                  documentMode: null,
                  approvedSpecificationId: null,
                  sourceAnalysisId: null,
                  resumeAnalysisId: 'resume-analysis',
                  survey: null,
                ),
              ),
              child: const Text('Otwórz'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Otwórz'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('project-brief-generation-workspace')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('project-brief-ai-chat-bubble')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('generated-document-1')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('generated-document-1')));
      await tester.pumpAndSettle();
      expect(
        adapter.requests.any(
          (request) =>
              request.path.endsWith('/project-brief-preview') &&
              request.queryParameters['document'] == 'gdd-gameplay',
        ),
        isTrue,
      );
      await tester.tap(find.byKey(const ValueKey('generated-document-0')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('project-brief-ai-chat-bubble')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chat AI · poprawki do dokumentacji'), findsOneWidget);
      expect(
        tester
            .getRect(find.byKey(const ValueKey('project-brief-ai-chat-panel')))
            .overlaps(
              tester.getRect(
                find.byKey(const ValueKey('generation-pdf-preview')),
              ),
            ),
        isFalse,
      );
      await tester.tap(find.byKey(const ValueKey('generated-document-1')));
      await tester.pumpAndSettle();
      expect(find.text('Roboczy · GDD — projekt rozgrywki'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('generated-document-0')));
      await tester.pumpAndSettle();
      expect(find.text('Roboczy · Pełna specyfikacja'), findsWidgets);
      expect(
        find.byKey(const ValueKey('workspace-ai-chat-bubble')),
        findsNothing,
      );
      expect(
        ((adapter.draft!['assistantConversation'] as Map)['topics'] as List)
            .length,
        3,
      );
      final topics =
          (adapter.draft!['assistantConversation'] as Map)['topics'] as List;
      expect(
        topics.where(
          (topic) =>
              (topic as Map)['document']?['projectId'] == 'project-fixture' &&
              (topic['document'] as Map)['documentKey'] == 'specification',
        ),
        hasLength(1),
      );
      expect(
        topics.where(
          (topic) =>
              (topic as Map)['document']?['projectId'] == 'project-fixture' &&
              (topic['document'] as Map)['documentKey'] == 'gdd-gameplay',
        ),
        hasLength(1),
      );
      await tester.tap(find.byTooltip('Zwiń panel chatu'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      final previewBounds = tester.getRect(
        find.byKey(const ValueKey('generation-pdf-preview')),
      );
      for (var i = 0; i < 5; i++) {
        final rect = tester.getRect(
          find.byKey(ValueKey('generated-document-$i')),
        );
        expect(rect.right, lessThanOrEqualTo(previewBounds.right));
        expect(rect.bottom, lessThanOrEqualTo(previewBounds.bottom));
        expect(rect.bottom, lessThanOrEqualTo(844));
      }
      tester.view.physicalSize = const Size(320, 568);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(
        find.byKey(const ValueKey('generated-document-4')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .getRect(find.byKey(const ValueKey('generated-document-4')))
            .bottom,
        lessThanOrEqualTo(568),
      );
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('project-brief-ai-chat-bubble')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .getRect(find.byKey(const ValueKey('project-brief-ai-chat-panel')))
            .overlaps(
              tester.getRect(
                find.byKey(const ValueKey('generation-pdf-preview')),
              ),
            ),
        isFalse,
      );
      await tester.tap(find.byTooltip('Zwiń panel chatu'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1400, 900);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('project-brief-ai-chat-bubble')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chat AI · poprawki do dokumentacji'), findsOneWidget);
      await tester.tap(find.byTooltip('Zwiń panel chatu'));
      await tester.pumpAndSettle();
      final chat = tester.getRect(
        find.byKey(const ValueKey('document-token-budget')),
      );
      final preview = tester.getRect(find.textContaining('Dokument PDF'));
      expect(chat.left, lessThan(preview.left));
      expect(chat.top, closeTo(preview.top, 16));
      expect(
        adapter.requests.where(
          (request) => request.path.endsWith('/brief-generations'),
        ),
        isEmpty,
      );
      await tester.tap(find.text('Ustaw nową pulę i wznów'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Dostępne teraz na koncie: 1234'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Zużyto w tym dokumencie: 42,00'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextFormField), '0');
      await tester.tap(find.text('Zatwierdź pulę i wznów'));
      await tester.pumpAndSettle();
      expect(
        find.text('Podaj dodatnią, całkowitą liczbę tokenów.'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextFormField), '42');
      await tester.tap(find.text('Zatwierdź pulę i wznów'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Pula musi być większa niż 42'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextFormField), '100');
      await tester.tap(find.text('Zatwierdź pulę i wznów'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)),
      );
      await tester.pumpAndSettle();
      final generation = adapter.requests
          .where((request) => request.path.endsWith('/brief-generations'))
          .single;
      expect((generation.data as Map)['workflowBudgetTokens'], 100);
      expect((generation.data as Map)['resumeAnalysisId'], 'saved-analysis');
      expect((generation.data as Map)['tokenConsent'], 'workflow');
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getTopLeft(find.textContaining('Dokument PDF')).dy,
        greaterThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('document-token-budget')))
              .dy,
        ),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('generation AI chat opens as a bubble without a tile picker', (
    tester,
  ) async {
    final adapter = _Adapter()
      ..draft = {
        'mode': 'basic',
        'step': 3,
        'survey': _validSurvey(),
        'referenceImages': <Object>[],
        'analysisId': 'running-analysis',
        'generationStage': 'generate',
      }
      ..runningAnalysis = {
        'id': 'running-analysis',
        'projectId': 'project-fixture',
        'status': 'RUNNING',
        'result': {
          'projectBriefProgress': {
            'phase': 'chapter_checkpointed',
            'completedSections': 1,
            'totalSections': 4,
          },
        },
      };
    await _openSurvey(tester, adapter, running: true);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(
      find.byKey(const ValueKey('project-brief-ai-chat-bubble')),
    );
    await tester.pump();
    final chat = find.byKey(const ValueKey('project-brief-ai-chat-panel'));
    expect(chat, findsOneWidget);
    expect(
      find.descendant(of: chat, matching: find.byType(ChoiceChip)),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('generation-chat-reference')),
      findsNothing,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('queue-generation-ai-edit')),
          )
          .onPressed,
      isNull,
    );
    adapter.runningAnalysis = {
      'id': 'running-analysis',
      'projectId': 'project-fixture',
      'status': 'PAUSED',
      'result': {
        'projectBriefProgress': {
          'phase': 'chapter_checkpointed',
          'completedSections': 1,
          'totalSections': 4,
        },
      },
    };
    await tester.pump(const Duration(seconds: 2));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'selects and downloads each versioned developer PDF and returns to the main PDF',
    (tester) async {
      final savePicker = _SavePicker();
      final oldPicker = picker.FilePickerPlatform.instance;
      picker.FilePickerPlatform.instance = savePicker;
      addTearDown(() => picker.FilePickerPlatform.instance = oldPicker);
      final completed = _completedAnalysis();
      final titles = [
        'GDD — projekt rozgrywki',
        'Architektura techniczna i struktura repozytorium',
        'UI, sterowanie i dostępność',
        'QA, build, release i utrzymanie',
      ];
      final suffixes = [
        'gdd-gameplay',
        'architektura-techniczna',
        'ui-input-dostepnosc',
        'qa-build-release',
      ];
      (completed['result'] as Map<String, dynamic>)['developerFiles'] = [
        for (var i = 0; i < titles.length; i++)
          {
            'documentId': 'doc-$i',
            'version': 1,
            'filename': 'doc-$i.pdf',
            'title': titles[i],
            'suffix': suffixes[i],
          },
      ];
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': _validSurvey(),
          'referenceImages': <Object>[],
          'analysisId': 'completed-analysis',
          'generationStage': 'generate',
          'workflowBudgetTokens': 500,
        }
        ..completedAnalysis = completed;
      await _openSurvey(tester, adapter);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      final selector = find.byKey(
        const ValueKey('generated-document-selector'),
      );
      expect(selector, findsOneWidget);
      tester.view.physicalSize = const Size(420, 800);
      await tester.pumpAndSettle();
      final selectorRect = tester.getRect(selector);
      final previewRect = tester.getRect(
        find.byKey(const ValueKey('generation-pdf-preview')),
      );
      final buttonRects = <Rect>[];
      for (var i = 0; i < 5; i++) {
        final button = find.byKey(ValueKey('generated-document-$i'));
        final rect = tester.getRect(button);
        buttonRects.add(rect);
        expect(rect.left, greaterThanOrEqualTo(selectorRect.left));
        expect(rect.right, lessThanOrEqualTo(selectorRect.right));
        expect(rect.bottom, lessThanOrEqualTo(selectorRect.bottom));
        expect(rect.bottom, lessThanOrEqualTo(previewRect.bottom));
        expect(rect.bottom, lessThanOrEqualTo(800));
        if (buttonRects.length > 1) {
          final previous = buttonRects[buttonRects.length - 2];
          if (rect.top == previous.top) {
            expect(rect.left, greaterThanOrEqualTo(previous.right));
          } else {
            expect(rect.top, greaterThanOrEqualTo(previous.bottom));
          }
        }
        final chip = tester.widget<ChoiceChip>(button);
        expect(chip.selected, i == 0);
        if (i == 0) {
          expect(chip.selectedColor, const Color(0xff15803d));
          expect(chip.labelStyle?.color, Colors.white);
        }
      }
      expect(buttonRects.last.top, greaterThan(buttonRects.first.top));
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = const Size(1400, 1100);
      await tester.pumpAndSettle();
      final editorBefore = tester.state<WorkspaceProjectBriefEditorViewState>(
        find.byType(WorkspaceProjectBriefEditorView),
      );
      await tester.tap(
        find.byKey(const ValueKey('project-brief-ai-chat-bubble')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Roboczy · Pełna specyfikacja'), findsWidgets);
      adapter.failDocumentDownload = true;
      await tester.tap(find.byKey(const ValueKey('generated-document-1')));
      await tester.pumpAndSettle();
      expect(find.text('Roboczy · GDD — projekt rozgrywki'), findsWidgets);
      expect(
        find.textContaining('Nie udało się pobrać podglądu'),
        findsOneWidget,
      );
      adapter.failDocumentDownload = false;
      await tester.tap(find.text('Ponów podgląd'));
      await tester.pumpAndSettle();
      expect(find.byType(PdfViewer), findsOneWidget);
      final developerController = tester
          .widget<BriefFormatToolbar>(find.byType(BriefFormatToolbar))
          .controller;
      developerController.select(developerController.blockById('chapter-0-0'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Odniesienie z PDF: Akapit'), findsOneWidget);
      adapter.developerAiImmediate = false;
      await tester.enterText(
        find.byKey(const ValueKey('generation-ai-edit-message')),
        'Doprecyzuj wyłącznie ten akapit.',
      );
      await tester.tap(find.byKey(const ValueKey('queue-generation-ai-edit')));
      await tester.pumpAndSettle();
      final aiRequest = adapter.requests.lastWhere(
        (request) =>
            request.path.contains('/brief-editor/developer/edits') &&
            request.method == 'POST',
      );
      expect((aiRequest.data as Map)['developer'], {
        'document': 'gdd-gameplay',
        'version': 1,
        'id': 'chapter-0-0',
        'content': 'Treść rozdziału',
      });
      expect(find.text('w kolejce'), findsOneWidget);
      developerController.select(
        developerController.blockById('sections.0.name'),
      );
      developerController.toggleBold();
      await tester.pump();
      adapter.developerAiEdits.first['status'] = 'COMPLETED';
      await tester.ensureVisible(find.text('Odśwież poprawki AI'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Odśwież poprawki AI'));
      await tester.pumpAndSettle();
      expect(find.text('gotowe'), findsOneWidget);
      expect(find.textContaining('Skopiuj niezapisane zmiany'), findsOneWidget);
      await tester.ensureVisible(find.text('Odśwież poprawki AI'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Odśwież poprawki AI'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Skopiuj niezapisane zmiany'), findsOneWidget);
      final mainLoadsBefore = adapter.requests
          .where((request) => request.path.endsWith('/brief-editor'))
          .length;
      await tester.tap(find.byKey(const ValueKey('generated-document-0')));
      await tester.pumpAndSettle();
      expect(find.text('Niezapisane zmiany PDF'), findsOneWidget);
      await tester.tap(find.text('Zostań'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('generated-document-1')),
            )
            .selected,
        isTrue,
      );
      await tester.tap(find.byKey(const ValueKey('generated-document-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Odrzuć zmiany'));
      await tester.pumpAndSettle();
      expect(
        adapter.requests
            .where((request) => request.path.endsWith('/brief-editor'))
            .length,
        greaterThan(mainLoadsBefore),
      );
      await tester.tap(find.byKey(const ValueKey('generated-document-1')));
      await tester.pumpAndSettle();
      adapter.requests.clear();
      for (var i = 0; i < titles.length; i++) {
        final version = i == 0 ? 2 : 1;
        await tester.ensureVisible(
          find.byKey(ValueKey('generated-document-${i + 1}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('generated-document-${i + 1}')));
        await tester.pumpAndSettle();
        final selected = tester.widget<ChoiceChip>(
          find.byKey(ValueKey('generated-document-${i + 1}')),
        );
        expect(selected.selected, isTrue);
        expect(selected.selectedColor, const Color(0xff15803d));
        expect(selected.labelStyle?.color, Colors.white);
        expect(
          tester
              .widget<ChoiceChip>(
                find.byKey(const ValueKey('generated-document-0')),
              )
              .selected,
          isFalse,
        );
        expect(
          adapter.requests
              .where(
                (r) => r.path.endsWith(
                  '/documents/doc-$i/versions/$version/download',
                ),
              )
              .length,
          1,
        );
        expect(
          tester
              .widget<PdfViewer>(find.byType(PdfViewer))
              .params
              .pageOverlaysBuilder,
          isNotNull,
        );
        await tester.tap(
          find.byKey(const ValueKey('download-selected-document')),
        );
        await tester.pumpAndSettle();
        expect(savePicker.filename, 'doc-$i.pdf');
        expect(savePicker.bytes, isNotEmpty);
        expect(
          adapter.requests
              .where(
                (r) => r.path.endsWith(
                  '/documents/doc-$i/versions/$version/download',
                ),
              )
              .length,
          2,
        );
      }
      await tester.ensureVisible(
        find.byKey(const ValueKey('generated-document-0')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('generated-document-0')));
      await tester.pumpAndSettle();
      expect(find.text('Roboczy · Pełna specyfikacja'), findsWidgets);
      expect(
        tester.state<WorkspaceProjectBriefEditorViewState>(
          find.byType(WorkspaceProjectBriefEditorView),
        ),
        same(editorBefore),
      );
      expect(
        tester
            .widget<PdfViewer>(find.byType(PdfViewer))
            .params
            .pageOverlaysBuilder,
        isNotNull,
      );
      await tester.tap(
        find.byKey(const ValueKey('download-selected-document')),
      );
      await tester.pumpAndSettle();
      expect(savePicker.filename, 'dokument.pdf');
      expect(
        adapter.requests.any((r) => r.path.endsWith('/file-fixture/download')),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'restarting a completed generation clears progress while keeping the survey',
    (tester) async {
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': _validSurvey(),
          'referenceImages': <Object>[],
          'analysisId': 'completed-analysis',
          'generationStage': 'generate',
          'workflowBudgetTokens': 500,
        }
        ..completedAnalysis = _completedAnalysis();
      await _openSurvey(tester, adapter);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      expect(find.text('Dokumentacja gotowa'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('project-brief-generation-workspace')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('restart-project-brief-generation')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Zacząć dokumentację od początku?'), findsOneWidget);
      await tester.tap(find.text('Usuń postęp i zacznij od początku'));
      await tester.pumpAndSettle();
      expect(
        adapter.requests.any(
          (request) =>
              request.path.endsWith('/brief-generations/reset') &&
              request.method == 'POST',
        ),
        isTrue,
      );
      expect(adapter.draft!.containsKey('analysisId'), isFalse);
      expect(
        (adapter.draft!['survey'] as Map)['shortDescription'],
        _validSurvey()['shortDescription'],
      );
      expect(
        find.textContaining('Postęp generowania został usunięty'),
        findsOneWidget,
      );
      expect(find.text('Dokumentacja gotowa'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'rate-limit waiting shows provider retry time without restarting the task',
    (tester) async {
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': _validSurvey(),
          'referenceImages': <Object>[],
          'analysisId': 'waiting-analysis',
          'generationStage': 'generate',
        }
        ..runningAnalysis = {
          'id': 'waiting-analysis',
          'projectId': 'project-fixture',
          'status': 'RUNNING',
          'result': {
            'projectBriefProgress': {
              'phase': 'provider_rate_limit_wait',
              'completedSections': 24,
              'totalSections': 24,
            },
            'projectBriefEvents': [
              {
                'phase': 'provider_rate_limit_wait',
                'attempt': 1,
                'waitSeconds': 12,
              },
            ],
          },
        };
      await _openSurvey(tester, adapter);
      expect(
        find.textContaining('OpenRouter chwilowo ograniczyło tempo żądań'),
        findsWidgets,
      );
      expect(find.textContaining('ponowienie za 12 s'), findsOneWidget);
      expect(find.textContaining('próba 1'), findsOneWidget);
      expect(
        adapter.requests.where(
          (r) => r.method == 'POST' && r.path.endsWith('/brief-generations'),
        ),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'running generation shows the model and complexity chosen for the current stage',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      FlutterSecureStorage.setMockInitialValues({
        'control_center.session': 'fixture-session',
        'control_center.csrf': 'fixture-csrf',
      });
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': {
            'projectType': 'application',
            'platforms': ['web'],
          },
          'referenceImages': <Object>[],
          'workflowBudgetTokens': 150,
          'analysisId': 'saved-analysis',
          'generationStage': 'generate',
        }
        ..runningAnalysis = {
          'id': 'saved-analysis',
          'projectId': 'project-fixture',
          'status': 'RUNNING',
          'serverTime': '2031-01-01T10:00:20.000Z',
          'workerHeartbeatAt': '2031-01-01T10:00:15.000Z',
          'projectBriefUsage': {'totalCostMicros': 42000},
          'projectBriefTiming': {
            'averageStageSeconds': 95,
            'estimatedRemainingSeconds': 1680,
          },
          'result': {
            'projectBriefEvents': [
              {'phase': 'triage_started', 'at': '2031-01-01T10:00:01.000Z'},
              {
                'phase': 'stage_request_started',
                'stage': 'chapter',
                'model': 'GPT-6.1 Terra',
                'complexity': 4,
                'at': '2031-01-01T10:00:10.000Z',
              },
            ],
            'projectBriefProgress': {
              'phase': 'stage_request_started',
              'stage': 'chapter',
              'model': 'GPT-6.1 Terra',
              'complexity': 4,
              'completedSections': 9,
              'totalSections': 12,
              'completedArtworks': 4,
              'totalArtworks': 7,
              'currentArtwork': 5,
            },
          },
        };
      final dio = Dio(
        BaseOptions(baseUrl: 'https://workspace.example.test/api'),
      )..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      var backgrounded = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showWorkspaceProjectBriefGenerator(
                context,
                api: ApiClient(dio: dio),
                project: (
                  id: 'project-fixture',
                  name: 'Roboczy',
                  projectType: 'APPLICATION_CREATION',
                  description: '',
                  repository: 'example/game',
                  mainGithubAccountId: null,
                  brief: '',
                  repositoryContext: '',
                  isWorking: false,
                  files: <WorkspaceFile>[],
                  documents: <WorkspaceDocument>[],
                  tasks: <WorkspaceTask>[],
                ),
                onChanged: () {},
                onBackgrounded: () => backgrounded += 1,
              ),
              child: const Text('Otwórz'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Otwórz'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      // The running state animates the progress bar, so settle explicitly.
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.text('Model bieżącego etapu: GPT-6.1 Terra · złożoność 4/5'),
        findsOneWidget,
      );
      expect(find.text('Bot pracuje teraz'), findsOneWidget);
      expect(find.text('Do ukończenia: około 28 min'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining('model: GPT-6.1 Terra · złożoność: 4/5'),
        150,
        scrollable: find
            .descendant(
              of: find.byKey(
                const ValueKey('project-brief-generation-workspace'),
              ),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(
        find.textContaining('model: GPT-6.1 Terra · złożoność: 4/5'),
        findsOneWidget,
      );
      expect(find.textContaining('concept arty: 4/7'), findsWidgets);
      expect(find.textContaining('concept art: 5/7'), findsWidgets);
      expect(find.textContaining('concept arty: 4/3'), findsNothing);
      expect(adapter.previewDownloads, greaterThan(0));
      expect(
        adapter.requests.any(
          (request) => request.path.endsWith('/project-brief-preview-edit'),
        ),
        isTrue,
      );
      final previewRequest = adapter.requests.firstWhere(
        (request) => request.path.endsWith('/project-brief-preview-edit'),
      );
      expect(previewRequest.method, 'POST');
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(
        find.byKey(const ValueKey('background-generation-action')),
      );
      await tester.tap(
        find.byKey(const ValueKey('background-generation-action')),
      );
      await tester.pump();
      expect(find.text('Zapisywanie…'), findsOneWidget);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        adapter.requests.any(
          (request) =>
              request.path.endsWith('/brief-survey') && request.method == 'PUT',
        ),
        isTrue,
        reason:
            '${adapter.requests.map((request) => '${request.method} ${request.path}')}',
      );
      expect(
        find.byKey(const ValueKey('project-brief-generator-page')),
        findsNothing,
      );
      expect(adapter.draft?['analysisId'], 'saved-analysis');
      expect(adapter.draft?['survey']['platforms'], ['web']);
      expect(backgrounded, 1);

      await tester.tap(find.text('Otwórz'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.byKey(const ValueKey('project-brief-generation-workspace')),
        findsOneWidget,
      );
      expect(
        adapter.requests.where(
          (request) => request.path.endsWith('/brief-generations'),
        ),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
      final requestsAfterDispose = adapter.requests.length;
      await tester.pump(const Duration(seconds: 2));
      expect(adapter.requests, hasLength(requestsAfterDispose));
    },
  );

  for (final allocation in <int?>[null, 175, 250]) {
    testWidgets(
      'analysis-only consent shows balance and ${allocation == null ? 'declining retains specification' : 'allocation $allocation starts once even if estimate exceeds balance'}',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        FlutterSecureStorage.setMockInitialValues({
          'control_center.session': 'fixture-session',
          'control_center.csrf': 'fixture-csrf',
        });
        final adapter = _Adapter()
          ..analysisFlow = true
          ..availableTokens = allocation == null ? 1234 : 137094
          ..availableAfterAnalysis = allocation == null ? 1208 : 137068
          ..walletFailureOnRead = allocation == 250 ? 2 : null
          ..generationEstimate = allocation == null ? 600 : 200000
          ..draft = {
            'mode': 'basic',
            'step': 4,
            'survey': {
              'projectType': 'application',
              'platforms': ['web'],
              'languages': ['polish'],
              'audience': 'Zespoły rozwijające aplikacje.',
              'objective': 'Zapewnienie wspólnego zarządzania zadaniami.',
              'shortDescription':
                  'Aplikacja do zarządzania zadaniami i postępami zespołu.',
              'keyFeatures': ['Zarządzanie zadaniami'],
              'monetization': 'free',
              'adaptiveQuestions': _answeredAdaptiveQuestions(),
            },
            'referenceImages': <Object>[],
          };
        final dio = Dio(
          BaseOptions(baseUrl: 'https://workspace.example.test/api'),
        )..httpClientAdapter = adapter;
        addTearDown(() => dio.close(force: true));
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showWorkspaceProjectBriefGenerator(
                  context,
                  api: ApiClient(dio: dio),
                  project: (
                    id: 'project-fixture',
                    name: 'Roboczy',
                    projectType: 'APPLICATION_CREATION',
                    description: '',
                    repository: 'example/game',
                    mainGithubAccountId: null,
                    brief: '',
                    repositoryContext: '',
                    isWorking: false,
                    files: <WorkspaceFile>[],
                    documents: <WorkspaceDocument>[],
                    tasks: <WorkspaceTask>[],
                  ),
                  onChanged: () {},
                ),
                child: const Text('Otwórz'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Otwórz'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Wycena po analizie ankiety'), findsNothing);
        await tester.tap(
          find.text('Rozpocznij analizę ankiety i generowanie dokumentacji'),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 400)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Wycena po analizie ankiety'), findsOneWidget);
        expect(
          find.textContaining(
            'około ${adapter.generationEstimate} tokenów aplikacji',
          ),
          findsNWidgets(2),
        );
        expect(find.text('Rozliczona analiza: 26 tokenów.'), findsOneWidget);
        if (allocation == 250) {
          expect(
            find.textContaining('Dostępne teraz na koncie: —'),
            findsOneWidget,
          );
          expect(
            tester
                .widget<FilledButton>(
                  find.widgetWithText(FilledButton, 'Zatwierdź i generuj PDF'),
                )
                .onPressed,
            isNull,
          );
          await tester.tap(find.text('Odśwież saldo'));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pumpAndSettle();
        }
        expect(
          find.text(
            'Dostępne teraz na koncie: ${adapter.availableAfterAnalysis!.toStringAsFixed(2).replaceFirst('.', ',')} tokenów',
          ),
          findsOneWidget,
        );
        expect(
          adapter.requests.where((r) => r.path.endsWith('/workspace/tokens')),
          hasLength(allocation == 250 ? 3 : 2),
        );
        final generations = adapter.requests
            .where((r) => r.path.endsWith('/brief-generations'))
            .toList();
        expect(generations, hasLength(1));
        expect(
          (generations.single.data as Map)['tokenConsent'],
          'survey_analysis',
        );
        expect(
          (generations.single.data as Map).containsKey('workflowBudgetTokens'),
          isFalse,
        );
        expect(
          adapter.requests.where((r) => r.path.endsWith('/brief-estimate')),
          isEmpty,
        );
        if (allocation == null) {
          await tester.tap(find.text('Zapisz i dokończ później'));
          await tester.pumpAndSettle();
          expect(find.text('Projekt po analizie ankiety'), findsOneWidget);
          expect(find.text('Scenariusz'), findsOneWidget);
          expect(find.textContaining('Fabuła i sceny.'), findsOneWidget);
          expect(find.textContaining('Rozdziały: Sceny'), findsOneWidget);
          expect(adapter.draft!['approvedSpecificationId'], 'saved-analysis');
          expect(adapter.draft!['workflowBudgetTokens'], isNull);
          expect(
            adapter.requests.where(
              (r) => r.path.endsWith('/brief-generations'),
            ),
            hasLength(1),
          );
        } else {
          final pool = find.byKey(const ValueKey('generation-token-pool'));
          for (final invalid in ['0', '137095', '1.5']) {
            await tester.enterText(pool, invalid);
            await tester.tap(find.text('Zatwierdź i generuj PDF'));
            await tester.pumpAndSettle();
            expect(find.text('Wycena po analizie ankiety'), findsOneWidget);
            expect(
              adapter.requests.where(
                (r) => r.path.endsWith('/brief-generations'),
              ),
              hasLength(1),
            );
          }
          await tester.enterText(pool, allocation.toString());
          adapter.completedAnalysis = _completedAnalysis();
          await tester.tap(find.text('Zatwierdź i generuj PDF'));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 400)),
          );
          await tester.pumpAndSettle();
          final starts = adapter.requests
              .where((r) => r.path.endsWith('/brief-generations'))
              .toList();
          expect(starts, hasLength(2));
          final data = starts.last.data as Map;
          expect(data['generationStage'], 'generate');
          expect(data['tokenConsent'], 'workflow');
          expect(data['approvedSpecificationId'], 'saved-analysis');
          expect(data['workflowBudgetTokens'], allocation + 26);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'completed document shows only total usage against its approved token pool',
    (tester) async {
      for (final adminCostUsd in [null, 0.123456]) {
        await tester.pumpWidget(const SizedBox());
        FlutterSecureStorage.setMockInitialValues({
          'control_center.session': 'fixture-session',
          'control_center.csrf': 'fixture-csrf',
        });
        var continueCalls = 0;
        final adapter = _Adapter()
          ..projectFiles.add({
            'id': 'file-fixture',
            'filename': 'dokument.pdf',
            'sizeBytes': 1024,
          })
          ..draft = {
            'mode': 'basic',
            'step': 3,
            'survey': {
              'projectType': 'application',
              'platforms': ['web'],
            },
            'referenceImages': <Object>[],
            'analysisId': 'completed-analysis',
            'generationStage': 'generate',
            'workflowBudgetTokens': 500,
          }
          ..completedAnalysis = _completedAnalysis(
            adminCostUsd: adminCostUsd,
            artworkReview: {
              'status': 'needs_review',
              'reviewedArtworkCount': 4,
              'findings': ['Brakuje concept artu głównej zakładki.'],
              'unresolvedRisks': <String>[],
            },
          );
        final dio = Dio(
          BaseOptions(baseUrl: 'https://workspace.example.test/api'),
        )..httpClientAdapter = adapter;
        addTearDown(() => dio.close(force: true));

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showWorkspaceProjectBriefGenerator(
                  context,
                  api: ApiClient(dio: dio),
                  project: (
                    id: 'project-fixture',
                    name: 'Roboczy',
                    projectType: 'APPLICATION_CREATION',
                    description: '',
                    repository: 'example/game',
                    mainGithubAccountId: null,
                    brief: '',
                    repositoryContext: '',
                    isWorking: false,
                    files: <WorkspaceFile>[],
                    documents: <WorkspaceDocument>[],
                    tasks: <WorkspaceTask>[],
                  ),
                  onChanged: () {},
                  onContinue: () async {
                    continueCalls++;
                  },
                ),
                child: const Text('Otwórz'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Otwórz'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Rozliczono: 42,00 tokenów aplikacji'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Zatwierdzona pula maksymalna: 500'),
          findsOneWidget,
        );
        expect(find.textContaining('Koszt AI (USD)'), findsNothing);
        expect(find.textContaining('Koszty etapów:'), findsNothing);
        expect(find.textContaining('Tokeny modelu:'), findsNothing);
        final continueButton = find.byKey(
          const ValueKey('continue-after-project-brief'),
        );
        await tester.ensureVisible(continueButton);
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Kontrola concept artów: wymaga weryfikacji · sprawdzono 4',
          ),
          findsOneWidget,
        );
        expect(
          find.text('• Brakuje concept artu głównej zakładki.'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('project-brief-generation-workspace')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('open-completed-project-brief-editor')),
          findsNothing,
        );
        expect(find.byType(WorkspaceProjectBriefEditorView), findsOneWidget);
        expect(find.byType(PdfEditorModule), findsOneWidget);
        expect(find.text('Wklej zdjęcie'), findsOneWidget);
        expect(find.text('Wstaw zdjęcie'), findsOneWidget);
        expect(continueButton, findsOneWidget);
        expect(
          adapter.requests.any((request) => request.path.endsWith('/files')),
          isTrue,
        );
        expect(continueCalls, 0);
        await tester.tap(continueButton);
        await tester.pumpAndSettle();
        expect(continueCalls, 1);
      }
    },
  );

  testWidgets(
    'generated chapters and PDFs must each be approved before saving attachments',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      FlutterSecureStorage.setMockInitialValues({
        'control_center.session': 'fixture-session',
        'control_center.csrf': 'fixture-csrf',
      });
      var continueCalls = 0;
      final analysis = _completedAnalysis();
      analysis['result'] = {
        ...(analysis['result'] as Map<String, dynamic>),
        'document': {
          'sections': [
            {
              'name': 'Cel projektu',
              'purpose': 'Opis celu aplikacji.',
              'userExperience': 'Użytkownik zarządza zadaniami.',
              'interfaceDescription': 'Ekran główny pokazuje zadania.',
              'components': [
                {'name': 'Lista zadań', 'description': 'Pokazuje zadania.'},
              ],
              'steps': [
                {'title': 'Dodanie', 'details': 'Użytkownik dodaje zadanie.'},
              ],
              'risks': ['Nieczytelna lista.'],
              'tests': ['Sprawdzić listę zadań.'],
            },
          ],
        },
        'developerFiles': [
          {
            'documentId': 'developer-document-fixture',
            'version': 1,
            'title': 'GDD — projekt rozgrywki',
            'suffix': 'gdd-gameplay',
            'filename': 'gdd.pdf',
          },
          {
            'documentId': 'scenario-document-fixture',
            'version': 1,
            'title': 'Scenariusz',
            'suffix': 'extra-scenariusz',
            'filename': 'scenariusz.pdf',
          },
        ],
        'projectBriefApproval': {
          'approvedChapterIndexes': <int>[],
          'approvedDocumentKeys': <String>[],
          'completed': false,
        },
      };
      final adapter = _Adapter()
        ..draft = {
          'mode': 'basic',
          'step': 3,
          'survey': {
            'projectType': 'application',
            'platforms': ['web'],
          },
          'referenceImages': <Object>[],
          'analysisId': 'completed-analysis',
          'generationStage': 'generate',
          'workflowBudgetTokens': 500,
        }
        ..completedAnalysis = analysis;
      adapter.workspaceFiles['file-fixture'] = latin1.encode(_minimalPdf());
      final dio = Dio(
        BaseOptions(baseUrl: 'https://workspace.example.test/api'),
      )..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showWorkspaceProjectBriefGenerator(
                context,
                api: ApiClient(dio: dio),
                project: (
                  id: 'project-fixture',
                  name: 'Roboczy',
                  projectType: 'APPLICATION_CREATION',
                  description: '',
                  repository: null,
                  mainGithubAccountId: null,
                  brief: '',
                  repositoryContext: '',
                  isWorking: false,
                  files: <WorkspaceFile>[],
                  documents: <WorkspaceDocument>[],
                  tasks: <WorkspaceTask>[],
                ),
                onChanged: () {},
                onContinue: () async {
                  continueCalls++;
                },
              ),
              child: const Text('Otwórz'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Otwórz'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('project-brief-approval-dialog')),
        findsOneWidget,
      );
      expect(
        find.textContaining('dopiero po zatwierdzeniu wszystkich elementów'),
        findsOneWidget,
      );
      await tester.tap(find.text('Rozpocznij przegląd'));
      await tester.pumpAndSettle();

      expect(find.text('Opis celu aplikacji.'), findsNothing);
      expect(find.text('Użytkownik zarządza zadaniami.'), findsNothing);
      expect(find.text('Potwierdź'), findsOneWidget);
      expect(
        adapter.requests.any(
          (request) => request.path.endsWith('/files/file-fixture/download'),
        ),
        isTrue,
      );
      final continueButton = find.byKey(
        const ValueKey('continue-after-project-brief'),
      );
      expect(continueButton, findsNothing);
      final approveChapter = find.byKey(const ValueKey('approve-chapter-0'));
      await tester.ensureVisible(approveChapter);
      await tester.tap(approveChapter);
      await tester.pumpAndSettle();
      final approveMain = find.byKey(const ValueKey('approve-document-main'));
      await tester.ensureVisible(approveMain);
      await tester.tap(approveMain);
      await tester.pumpAndSettle();
      expect(continueButton, findsNothing);

      final approveDeveloperPdf = find.byKey(
        const ValueKey('approve-document-gdd-gameplay'),
      );
      await tester.ensureVisible(approveDeveloperPdf);
      await tester.tap(approveDeveloperPdf);
      await tester.pumpAndSettle();
      expect(continueButton, findsNothing);
      final approveScenario = find.byKey(
        const ValueKey('approve-document-extra-scenariusz'),
      );
      await tester.ensureVisible(approveScenario);
      await tester.tap(approveScenario);
      await tester.pumpAndSettle();
      await tester.ensureVisible(continueButton);
      expect(continueButton, findsOneWidget);
      await tester.tap(continueButton);
      await tester.pumpAndSettle();

      expect(continueCalls, 1);
      final approvalRequests = adapter.requests
          .where((request) => request.path.endsWith('/approval'))
          .toList();
      expect(approvalRequests, hasLength(5));
      expect(
        (approvalRequests.last.data as Map<String, dynamic>)['complete'],
        isTrue,
      );
      expect(
        (analysis['result'] as Map<String, dynamic>)['projectBriefApproval'],
        containsPair('completed', true),
      );
    },
  );
}
