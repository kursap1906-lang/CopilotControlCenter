import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api.dart';
import 'community_canvas_editor.dart';
import 'community_clipboard.dart';
import 'pdf_editor_module.dart';
import 'workspace_data.dart';

typedef CommunityFilePicker =
    Future<({String name, Uint8List bytes})?> Function(List<String> extensions);

const communityPublicationKinds = {
  'ANNOUNCEMENT': 'Ogłoszenie',
  'OPEN_SOURCE': 'Open source',
};

const communityListingTypes =
    <String, ({String label, String description, IconData icon})>{
      'ADVERTISEMENT': (
        label: 'Reklama',
        description: 'Promuj grę lub aplikację wśród społeczności.',
        icon: Icons.campaign_outlined,
      ),
      'INVESTOR_SEARCH': (
        label: 'Szukam inwestora',
        description: 'Dołącz dokumenty o rozwoju i sprzedaży projektu.',
        icon: Icons.trending_up,
      ),
      'TEAM_SEARCH': (
        label: 'Szukam ludzi do zespołu',
        description: 'Grafik, programista, muzyk, tester…',
        icon: Icons.group_add_outlined,
      ),
      'BETA_TESTERS': (
        label: 'Szukam beta-testerów',
        description: 'Zbierz opinie o demie przed premierą.',
        icon: Icons.bug_report_outlined,
      ),
      'PUBLISHER_SEARCH': (
        label: 'Szukam wydawcy',
        description: 'Pokaż projekt wydawcom i platformom.',
        icon: Icons.storefront_outlined,
      ),
      'SHOWCASE': (
        label: 'Prezentacja / portfolio',
        description: 'Pochwal się efektem pracy z CCC.',
        icon: Icons.auto_awesome_outlined,
      ),
    };

const communitySections =
    <String, ({String label, String description, IconData icon})>{
      'repository': (
        label: 'Repozytorium',
        description: 'Link do kodu źródłowego — tylko dla open source.',
        icon: Icons.code,
      ),
      'roadmap': (
        label: 'Road Map',
        description: 'Kamienie milowe zaplanowane przez zespoły.',
        icon: Icons.route_outlined,
      ),
      'history': (
        label: 'Historia tworzenia',
        description:
            'Jak boty współpracowały: zadania, przebiegi, podsumowania.',
        icon: Icons.history_edu_outlined,
      ),
      'team': (
        label: 'Zespół AI',
        description: 'Zespoły i boty, które pracowały nad projektem.',
        icon: Icons.smart_toy_outlined,
      ),
      'stats': (
        label: 'Statystyki postępu',
        description: 'Ukończone zadania, przebiegi botów, zaliczone testy.',
        icon: Icons.insights_outlined,
      ),
      'changelog': (
        label: 'Changelog / pull requesty',
        description: 'Lista zmian z linkami do PR.',
        icon: Icons.merge_type,
      ),
      'techStack': (
        label: 'Stack technologiczny',
        description: 'Technologie wykryte w przebiegach botów.',
        icon: Icons.layers_outlined,
      ),
      'documents': (
        label: 'Dokumenty',
        description: 'Biznesplan, pitch deck, GDD i inne pliki.',
        icon: Icons.description_outlined,
      ),
      'demo': (
        label: 'Demo do pobrania',
        description: 'Link do dema na zewnętrznym hostingu plików.',
        icon: Icons.download_outlined,
      ),
      'contact': (
        label: 'Kontakt i współpraca',
        description: 'E-mail, strona i preferowana forma kontaktu.',
        icon: Icons.handshake_outlined,
      ),
    };

const communityDocumentCategories = <String, String>{
  'BUSINESS_PLAN': 'Biznesplan',
  'PITCH_DECK': 'Pitch deck',
  'MONETIZATION': 'Model monetyzacji',
  'MARKET_ANALYSIS': 'Analiza rynku i konkurencji',
  'FINANCIAL_PLAN': 'Plan finansowy i budżet',
  'DEVELOPMENT_PLAN': 'Plan rozwoju i harmonogram',
  'GAME_DESIGN': 'Game Design Document',
  'MARKETING_PLAN': 'Plan marketingowy i sprzedaży',
  'LEGAL': 'Prawa autorskie i licencje',
  'OTHER': 'Inny dokument',
};

const _investorChecklist = [
  'BUSINESS_PLAN',
  'PITCH_DECK',
  'MONETIZATION',
  'MARKET_ANALYSIS',
  'FINANCIAL_PLAN',
  'DEVELOPMENT_PLAN',
];

const _demoHostings = <({String name, String url, IconData icon})>[
  (
    name: 'Google Drive',
    url: 'https://drive.google.com/drive/my-drive',
    icon: Icons.add_to_drive,
  ),
  (
    name: 'Dropbox',
    url: 'https://www.dropbox.com/home',
    icon: Icons.cloud_upload_outlined,
  ),
  (name: 'MEGA', url: 'https://mega.nz/fm', icon: Icons.cloud_outlined),
  (
    name: 'itch.io',
    url: 'https://itch.io/game/new',
    icon: Icons.sports_esports_outlined,
  ),
  (
    name: 'OneDrive',
    url: 'https://onedrive.live.com/',
    icon: Icons.cloud_queue_outlined,
  ),
];

const _mimeTypes = <String, String>{
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'mp4': 'video/mp4',
  'webm': 'video/webm',
  'pdf': 'application/pdf',
  'txt': 'text/plain',
  'md': 'text/markdown',
  'docx':
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
};

const _maxUploadBytes = 7 * 1024 * 1024;
const _maxVideoUploadBytes = 30 * 1024 * 1024;

class CommunityPublicationRules {
  CommunityPublicationRules(Map<String, dynamic> json) {
    final kinds = json['kinds'];
    final types = json['types'];
    if (kinds is! Map || types is! Map) {
      throw const FormatException('Nieprawidłowe reguły publikacji.');
    }
    List<String> strings(Object? value, Set<String> allowed) {
      if (value is! List ||
          value.any((item) => item is! String || !allowed.contains(item))) {
        throw const FormatException('Nieprawidłowe reguły publikacji.');
      }
      return value.cast<String>();
    }

    for (final kind in communityPublicationKinds.keys) {
      listingTypes[kind] = strings(
        kinds[kind],
        communityListingTypes.keys.toSet(),
      );
      if (listingTypes[kind]!.isEmpty) {
        throw const FormatException('Brak typów publikacji.');
      }
    }
    for (final type in communityListingTypes.keys) {
      final rule = types[type];
      if (rule is! Map) {
        throw const FormatException('Brak reguł typu publikacji.');
      }
      final sections = strings(
        rule['sections'],
        communitySections.keys.toSet(),
      ).toSet();
      final required = strings(rule['required'], sections).toSet();
      typeRules[type] = (sections: sections, required: required);
    }
  }

  final listingTypes = <String, List<String>>{};
  final typeRules = <String, ({Set<String> sections, Set<String> required})>{};

  ({Set<String> sections, Set<String> required}) policy(
    String kind,
    String type,
  ) {
    final rule = typeRules[type]!;
    return (
      sections: {...rule.sections, if (kind == 'OPEN_SOURCE') 'repository'},
      required: {...rule.required, if (kind == 'OPEN_SOURCE') 'repository'},
    );
  }
}

Future<({String name, Uint8List bytes})?> _defaultPickFile(
  List<String> extensions,
) async {
  final files = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: extensions,
  );
  if (files.isEmpty) return null;
  final file = files.first;
  final bytes = await file.readAsBytes();
  return (name: file.name, bytes: bytes);
}

class _DocumentDraft {
  _DocumentDraft({
    required this.title,
    required this.category,
    this.description = '',
    this.mediaId,
    this.filename,
    this.url,
  });

  String title;
  String category;
  String description;
  String? mediaId;
  String? filename;
  String? url;

  Map<String, dynamic> toJson() => {
    'title': title,
    'category': category,
    if (description.trim().isNotEmpty) 'description': description.trim(),
    if (mediaId != null) 'mediaId': mediaId else 'url': url,
  };
}

CommunityPublicationRules? _cachedPublicationRules;

Future<CommunityPublicationRules> loadCommunityPublicationRules() async {
  final cached = _cachedPublicationRules;
  if (cached != null) return cached;
  final json = jsonDecode(
    await rootBundle.loadString('assets/community_publication_rules.json'),
  );
  if (json is! Map<String, dynamic>) {
    throw const FormatException('Nieprawidłowe reguły publikacji.');
  }
  final rules = CommunityPublicationRules(json);
  _cachedPublicationRules = rules;
  return rules;
}

class CommunityPublishProjectPage extends StatefulWidget {
  const CommunityPublishProjectPage({
    required this.projects,
    required this.onCancel,
    required this.onPublished,
    this.api,
    this.onOpenProjects,
    this.pickFile,
    this.clipboardImages,
    this.publishedProjectIds = const {},
    super.key,
  });

  final List<WorkspaceProject> projects;
  final Set<String> publishedProjectIds;
  final ApiClient? api;
  final VoidCallback onCancel;
  final ValueChanged<Map<String, dynamic>> onPublished;
  final VoidCallback? onOpenProjects;
  final CommunityFilePicker? pickFile;
  final CommunityClipboardImages? clipboardImages;

  @override
  State<CommunityPublishProjectPage> createState() =>
      _CommunityPublishProjectPageState();
}

class _CommunityPublishProjectPageState
    extends State<CommunityPublishProjectPage> {
  static const _stepTitles = [
    'Wybór projektu',
    'Opis produktu',
    'Szczegóły projektu',
    'Podsumowanie',
  ];

  int _step = 0;
  int _furthestStep = 0;
  String? _projectId;
  String _projectQuery = '';
  Set<String> _publishedProjectIds = {};
  bool _loadingPublished = false;
  String? _publishedError;
  CommunityPublicationRules? _rules;
  String? _rulesError;
  Set<String> _previousRequiredSections = {};

  Map<String, dynamic>? _preview;
  bool _loadingPreview = false;
  String? _previewError;
  bool _updatingExisting = false;

  final _title = TextEditingController();
  final _summary = TextEditingController();
  final _tagInput = TextEditingController();
  final List<String> _tags = [];
  CommunityCanvasDocument _document = CommunityCanvasDocument();
  int _documentVersion = 0;

  String _kind = 'ANNOUNCEMENT';
  String _listingType = 'ADVERTISEMENT';
  final Map<String, bool> _sections = {
    for (final key in communitySections.keys)
      key: key == 'roadmap' || key == 'stats',
  };
  final List<_DocumentDraft> _documents = [];
  final _demoUrl = TextEditingController();
  final _demoPlatform = TextEditingController();
  final _demoVersion = TextEditingController();
  final _demoSize = TextEditingController();
  final _demoNotes = TextEditingController();
  final _contactEmail = TextEditingController();
  final _contactWebsite = TextEditingController();
  final _contactNote = TextEditingController();

  bool _uploadingDocument = false;
  bool _publishing = false;
  String? _publishError;
  bool _blocked = false;
  String? _stepError;

  WorkspaceProject? get _project {
    for (final project in widget.projects) {
      if (project.id == _projectId) return project;
    }
    return null;
  }

  Map<String, dynamic> get _snapshot {
    final sections = _preview?['sections'];
    return sections is Map ? Map<String, dynamic>.from(sections) : const {};
  }

  bool get _hasRepository =>
      _snapshot['repository'] is Map || (_project?.repository != null);

  bool get _scannerConfigured => _preview?['scannerConfigured'] == true;
  bool get _scanEnforced => _preview?['scanEnforced'] != false;

  @override
  void initState() {
    super.initState();
    _publishedProjectIds = {...widget.publishedProjectIds};
    unawaited(_loadRules());
    unawaited(_loadPublishedProjects());
  }

  Future<void> _loadRules() async {
    setState(() => _rulesError = null);
    try {
      final rules = await loadCommunityPublicationRules();
      if (!mounted) return;
      setState(() {
        _rules = rules;
        _applyPolicy();
      });
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _rulesError = 'Nie udało się wczytać reguł publikacji: $error',
        );
      }
    }
  }

  void _applyPolicy() {
    final rules = _rules;
    if (rules == null) return;
    final types = rules.listingTypes[_kind]!;
    if (!types.contains(_listingType)) _listingType = types.first;
    final policy = rules.policy(_kind, _listingType);
    for (final key in communitySections.keys) {
      _sections[key] =
          policy.sections.contains(key) &&
          (policy.required.contains(key) ||
              (_sections[key] == true &&
                  !_previousRequiredSections.contains(key)));
    }
    _previousRequiredSections = policy.required;
    _stepError = null;
  }

  Future<void> _loadPublishedProjects() async {
    final api = widget.api;
    if (api == null) return;
    setState(() {
      _loadingPublished = true;
      _publishedError = null;
    });
    try {
      final ids = await api.loadCommunityPublishedProjectIds();
      if (!mounted) return;
      setState(() => _publishedProjectIds = ids);
    } on Exception catch (error) {
      if (mounted) setState(() => _publishedError = error.toString());
    } finally {
      if (mounted) setState(() => _loadingPublished = false);
    }
  }

  @override
  void dispose() {
    for (final controller in [
      _title,
      _summary,
      _tagInput,
      _demoUrl,
      _demoPlatform,
      _demoVersion,
      _demoSize,
      _demoNotes,
      _contactEmail,
      _contactWebsite,
      _contactNote,
    ]) {
      controller.dispose();
    }
    _document.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openUrl(String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) return;
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
        mounted) {
      _showMessage('Nie udało się otworzyć linku.');
    }
  }

  String _mediaUrl(String id) =>
      widget.api?.communityMediaUrl(id) ?? 'about:blank#$id';

  Future<void> _selectProject(WorkspaceProject project) async {
    if (_projectId == project.id) return;
    setState(() {
      _projectId = project.id;
      _preview = null;
      _previewError = null;
      _updatingExisting = false;
      _stepError = null;
      _furthestStep = 0;
      if (_title.text.trim().isEmpty || _title.text == _lastAutoTitle) {
        _title.text = project.name;
        _lastAutoTitle = project.name;
      }
      if (project.repository == null) _sections['repository'] = false;
    });
    final api = widget.api;
    if (api == null) return;
    setState(() => _loadingPreview = true);
    try {
      final preview = await api.loadCommunityProjectPreview(project.id);
      if (!mounted || _projectId != project.id) return;
      setState(() {
        _preview = preview;
        final existing = preview['publication'];
        if (existing is Map) _prefill(Map<String, dynamic>.from(existing));
      });
    } on Exception catch (error) {
      if (mounted && _projectId == project.id) {
        setState(() => _previewError = error.toString());
      }
    } finally {
      if (mounted && _projectId == project.id) {
        setState(() => _loadingPreview = false);
      }
    }
  }

  String? _lastAutoTitle;

  void _prefill(Map<String, dynamic> publication) {
    _updatingExisting = true;
    _title.text = publication['title'] as String? ?? _title.text;
    _summary.text = publication['summary'] as String? ?? '';
    _tags
      ..clear()
      ..addAll([
        for (final tag in publication['tags'] as List? ?? const [])
          if (tag is String) tag,
      ]);
    final document = publication['document'];
    if (document is Map) {
      _document.dispose();
      _document = CommunityCanvasDocument.fromJson(
        Map<String, dynamic>.from(document),
      );
      _documentVersion++;
    }
    if (communityPublicationKinds.containsKey(publication['kind'])) {
      _kind = publication['kind'] as String;
    }
    if (communityListingTypes.containsKey(publication['listingType'])) {
      _listingType = publication['listingType'] as String;
    }
    final sections = publication['sections'];
    if (sections is Map) {
      for (final key in communitySections.keys) {
        _sections[key] = sections[key] == true;
      }
    }
    _documents
      ..clear()
      ..addAll([
        for (final item in publication['documents'] as List? ?? const [])
          if (item is Map)
            _DocumentDraft(
              title: item['title'] as String? ?? 'Dokument',
              category:
                  communityDocumentCategories.containsKey(item['category'])
                  ? item['category'] as String
                  : 'OTHER',
              description: item['description'] as String? ?? '',
              mediaId: item['mediaId'] as String?,
              filename: item['mediaId'] is String
                  ? item['title'] as String?
                  : null,
              url: item['url'] as String?,
            ),
      ]);
    final demo = publication['demo'];
    if (demo is Map) {
      _demoUrl.text = demo['url'] as String? ?? '';
      _demoPlatform.text = demo['platform'] as String? ?? '';
      _demoVersion.text = demo['version'] as String? ?? '';
      _demoSize.text = demo['sizeLabel'] as String? ?? '';
      _demoNotes.text = demo['notes'] as String? ?? '';
    }
    final snapshot = publication['snapshot'];
    final contact = snapshot is Map ? snapshot['contact'] : null;
    if (contact is Map) {
      _contactEmail.text = contact['email'] as String? ?? '';
      _contactWebsite.text = contact['website'] as String? ?? '';
      _contactNote.text = contact['note'] as String? ?? '';
    }
    _applyPolicy();
  }

  String? _validateStep(int step) {
    if (_rules == null) return 'Zaczekaj na wczytanie reguł publikacji.';
    switch (step) {
      case 0:
        return _projectId == null
            ? 'Wybierz projekt, który chcesz opublikować.'
            : null;
      case 1:
        if (_title.text.trim().length < 3) {
          return 'Tytuł publikacji musi mieć co najmniej 3 znaki.';
        }
        if (_document.isEmpty) {
          return 'Dodaj opis projektu — tekst lub media.';
        }
        return null;
      case 2:
        final policy = _rules!.policy(_kind, _listingType);
        if (!_rules!.listingTypes[_kind]!.contains(_listingType)) {
          return 'Wybierz typ ogłoszenia pasujący do rodzaju publikacji.';
        }
        for (final key in communitySections.keys) {
          if (_sections[key] == true && !policy.sections.contains(key)) {
            return 'Sekcja „${communitySections[key]!.label}” nie pasuje do typu ogłoszenia.';
          }
          if (policy.required.contains(key) && _sections[key] != true) {
            return 'Włącz wymaganą sekcję „${communitySections[key]!.label}”.';
          }
        }
        if (_sections['repository'] == true &&
            (_kind != 'OPEN_SOURCE' || !_hasRepository)) {
          return 'Repozytorium można udostępnić tylko w projekcie open source z podłączonym repozytorium.';
        }
        if (_listingType == 'INVESTOR_SEARCH' && _documents.isEmpty) {
          return 'Szukając inwestora dodaj co najmniej jeden dokument (np. biznesplan).';
        }
        if (_sections['documents'] == true && _documents.isEmpty) {
          if (policy.required.contains('documents')) {
            return 'Wybrany typ ogłoszenia wymaga co najmniej jednego dokumentu.';
          }
          return 'Dodaj co najmniej jeden dokument albo wyłącz sekcję dokumentów.';
        }
        if (_sections['demo'] == true) {
          final url = normalizeCommunityLink(_demoUrl.text);
          if (url == null || !url.startsWith('https://')) {
            if (policy.required.contains('demo')) {
              return 'Wybrany typ ogłoszenia wymaga poprawnego linku HTTPS do dema.';
            }
            return 'Podaj poprawny link HTTPS do dema albo wyłącz sekcję demo.';
          }
        }
        if (_sections['contact'] == true) {
          final email = _contactEmail.text.trim();
          final website = _contactWebsite.text.trim();
          if (email.isEmpty && website.isEmpty) {
            if (policy.required.contains('contact')) {
              return 'Wybrany typ ogłoszenia wymaga e-maila lub strony kontaktowej.';
            }
            return 'Podaj e-mail lub stronę kontaktową albo wyłącz sekcję kontaktu.';
          }
          if (email.isNotEmpty &&
              !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
            return 'Adres e-mail kontaktu jest nieprawidłowy.';
          }
          if (website.isNotEmpty && normalizeCommunityLink(website) == null) {
            return 'Strona kontaktowa ma nieprawidłowy adres.';
          }
        }
        return null;
    }
    return null;
  }

  void _goTo(int step) {
    for (var index = 0; index < step; index++) {
      final error = _validateStep(index);
      if (error != null) {
        setState(() {
          _step = index;
          _stepError = error;
        });
        return;
      }
    }
    setState(() {
      _step = step;
      _furthestStep = step > _furthestStep ? step : _furthestStep;
      _stepError = null;
      _publishError = null;
      _blocked = false;
    });
  }

  Future<CommunityUploadedMedia?> _uploadMedia(CommunityBlockType type) async {
    final api = widget.api;
    if (api == null) {
      _showMessage('Przesyłanie plików wymaga połączenia z serwerem CCC.');
      return null;
    }
    final extensions = switch (type) {
      CommunityBlockType.gif => ['gif'],
      CommunityBlockType.video => ['mp4', 'webm'],
      _ => ['png', 'jpg', 'jpeg', 'webp', 'gif'],
    };
    final file = await (widget.pickFile ?? _defaultPickFile)(extensions);
    if (file == null) return null;
    return _uploadCanvasMedia(
      file.name,
      file.bytes,
      measure: type != CommunityBlockType.video,
    );
  }

  Future<CommunityUploadedMedia?> _uploadPastedMedia(
    CommunityPastedImage image,
  ) => _uploadCanvasMedia(image.name, image.bytes, measure: !image.isVideo);

  Future<CommunityUploadedMedia?> _uploadCanvasMedia(
    String name,
    Uint8List bytes, {
    required bool measure,
  }) async {
    if (widget.api == null) {
      _showMessage('Przesyłanie plików wymaga połączenia z serwerem CCC.');
      return null;
    }
    final uploaded = await _uploadFile(name, bytes);
    if (uploaded == null) return null;
    double? aspect;
    if (measure) {
      try {
        final image = await decodeImageFromList(bytes);
        aspect = image.width / image.height;
        image.dispose();
      } on Object {
        aspect = null;
      }
    }
    return CommunityUploadedMedia(
      id: uploaded['id'] as String,
      filename: name,
      aspectRatio: aspect,
    );
  }

  Future<Map<String, dynamic>?> _uploadFile(
    String name,
    Uint8List bytes,
  ) async {
    final extension = name.contains('.')
        ? name.split('.').last.toLowerCase()
        : '';
    final mimeType = _mimeTypes[extension];
    if (mimeType == null) {
      _showMessage('Nieobsługiwany typ pliku: .$extension');
      return null;
    }
    final video = mimeType.startsWith('video/');
    if (bytes.isEmpty ||
        bytes.length > (video ? _maxVideoUploadBytes : _maxUploadBytes)) {
      _showMessage(
        video
            ? 'Wideo może mieć maksymalnie 30 MB.'
            : 'Plik musi mieć od 1 B do 7 MB.',
      );
      return null;
    }
    return widget.api!.uploadCommunityMedia(
      filename: name,
      mimeType: mimeType,
      bytes: bytes,
    );
  }

  Future<void> _addDocument() async {
    final draft = await showDialog<_DocumentDraft>(
      context: context,
      builder: (context) => _DocumentDialog(
        canUpload: widget.api != null,
        initialCategory: _investorChecklist.firstWhere(
          (category) => !_documents.any((doc) => doc.category == category),
          orElse: () => 'OTHER',
        ),
        upload: () async {
          final file = await (widget.pickFile ?? _defaultPickFile)([
            'pdf',
            'docx',
            'xlsx',
            'pptx',
            'txt',
            'md',
          ]);
          if (file == null) return null;
          setState(() => _uploadingDocument = true);
          try {
            final media = await _uploadFile(file.name, file.bytes);
            return media == null
                ? null
                : (id: media['id'] as String, filename: file.name);
          } finally {
            if (mounted) setState(() => _uploadingDocument = false);
          }
        },
      ),
    );
    if (draft == null || !mounted) return;
    setState(() {
      _documents.add(draft);
      _sections['documents'] = true;
    });
  }

  List<({String url, String source})> get _linksToScan {
    final links = <({String url, String source})>[
      for (final link in _document.links) (url: link, source: 'Opis'),
      for (final url in communityUrlsInText(_summary.text))
        (url: url, source: 'Podsumowanie'),
      for (final document in _documents)
        if (document.url != null)
          (url: document.url!, source: 'Dokument: ${document.title}'),
      if (_sections['demo'] == true && _demoUrl.text.trim().isNotEmpty)
        (
          url: normalizeCommunityLink(_demoUrl.text) ?? _demoUrl.text,
          source: 'Demo',
        ),
      if (_sections['contact'] == true &&
          normalizeCommunityLink(_contactWebsite.text) != null)
        (url: normalizeCommunityLink(_contactWebsite.text)!, source: 'Kontakt'),
      if (_sections['repository'] == true && _snapshot['repository'] is Map)
        (
          url: (_snapshot['repository'] as Map)['url'] as String,
          source: 'Repozytorium',
        ),
    ];
    final seen = <String>{};
    return [
      for (final link in links)
        if (seen.add(link.url)) link,
    ];
  }

  int get _filesToScan => {
    ..._document.mediaIds,
    for (final document in _documents)
      if (document.mediaId != null) document.mediaId!,
  }.length;

  Map<String, dynamic> _payload() {
    final investor = _listingType == 'INVESTOR_SEARCH';
    final sections = {
      for (final entry in _sections.entries)
        entry.key:
            entry.value &&
            (entry.key != 'repository' || _kind == 'OPEN_SOURCE'),
    };
    if (investor) sections['documents'] = true;
    final email = _contactEmail.text.trim();
    final website = normalizeCommunityLink(_contactWebsite.text);
    return {
      'projectId': _projectId,
      'title': _title.text.trim(),
      'summary': _summary.text.trim(),
      'kind': _kind,
      'listingType': _listingType,
      'document': _document.toJson(),
      'sections': sections,
      'documents': sections['documents'] == true
          ? [for (final document in _documents) document.toJson()]
          : const [],
      'demo': sections['demo'] == true
          ? {
              'url': normalizeCommunityLink(_demoUrl.text),
              'platform': _demoPlatform.text.trim(),
              'version': _demoVersion.text.trim(),
              'sizeLabel': _demoSize.text.trim(),
              'notes': _demoNotes.text.trim(),
            }
          : null,
      'contact': sections['contact'] == true
          ? {
              if (email.isNotEmpty) 'email': email,
              'website': ?website,
              'note': _contactNote.text.trim(),
            }
          : null,
      'tags': _tags,
    };
  }

  Future<void> _publish() async {
    for (var step = 0; step < 3; step++) {
      final error = _validateStep(step);
      if (error != null) {
        setState(() {
          _step = step;
          _stepError = error;
        });
        return;
      }
    }
    final payload = _payload();
    final api = widget.api;
    if (api == null) {
      widget.onPublished({
        ...payload,
        'id': 'local-${_projectId!}',
        'projectName': _project?.name ?? _title.text,
        'scanStatus': 'UNVERIFIED',
        'scanResults': const [],
        'snapshot': const {},
        'updatedAt': DateTime.now().toIso8601String(),
      });
      return;
    }
    setState(() {
      _publishing = true;
      _publishError = null;
      _blocked = false;
    });
    final navigator = Navigator.of(context, rootNavigator: true);
    final progressRoute = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const PopScope(
        canPop: false,
        child: AlertDialog(
          key: ValueKey('community-publication-progress'),
          icon: Icon(Icons.shield_outlined, color: Color(0xffa99aff), size: 40),
          title: Text('Publikowanie projektu'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(),
                SizedBox(height: 18),
                Text('Serwer sprawdza publikację i przetwarza żądanie.'),
                SizedBox(height: 8),
                Text(
                  'Skanowanie linków i plików może potrwać. Serwer nie udostępnia dokładnego procentu postępu.',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    unawaited(navigator.push(progressRoute));
    try {
      final response = await api.publishCommunityProject(payload);
      final publication = response['publication'];
      if (publication is! Map) {
        throw const ApiException(
          'INVALID_COMMUNITY_RESPONSE',
          'Serwer nie zwrócił opublikowanego projektu.',
        );
      }
      if (!mounted) return;
      final scan = response['scan'];
      if (progressRoute.isActive) navigator.removeRoute(progressRoute);
      await _showScanReport(
        scan is Map ? Map<String, dynamic>.from(scan) : const {},
      );
      if (!mounted) return;
      widget.onPublished(Map<String, dynamic>.from(publication));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _publishError = error.message;
        _blocked =
            error.code == 'COMMUNITY_LINK_MALICIOUS' ||
            error.code == 'ANTIVIRUS_MALICIOUS';
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _publishError = error.toString());
    } finally {
      if (progressRoute.isActive) navigator.removeRoute(progressRoute);
      if (mounted) setState(() => _publishing = false);
    }
  }

  Future<void> _showScanReport(Map<String, dynamic> scan) async {
    final results = [
      for (final item in scan['results'] as List? ?? const [])
        if (item is Map) Map<String, dynamic>.from(item),
    ];
    final clean = scan['status'] == 'CLEAN';
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(
          clean ? Icons.verified_user : Icons.gpp_maybe_outlined,
          color: clean ? const Color(0xff06d6a0) : const Color(0xffffd166),
          size: 40,
        ),
        title: Text(
          clean
              ? 'Opublikowano — skanowanie zakończone'
              : 'Opublikowano bez skanowania',
        ),
        content: SizedBox(
          width: 520,
          child: results.isEmpty
              ? Text(
                  clean
                      ? 'Publikacja nie zawiera linków ani plików do skanowania.'
                      : 'Skanowanie jest wyłączone. Zawartość nie została sprawdzona.',
                )
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final result in results)
                        _ScanResultTile(result: result),
                    ],
                  ),
                ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Przejdź do Community'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _rules == null
      ? _rulesError == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Text(_rulesError!),
                  TextButton(
                    onPressed: _loadRules,
                    child: const Text('Spróbuj ponownie'),
                  ),
                  TextButton(
                    onPressed: widget.onCancel,
                    child: const Text('Wróć do Community'),
                  ),
                ],
              )
      : Column(
          key: const ValueKey('community-publish-page'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  key: const ValueKey('community-publish-back-to-community'),
                  tooltip: 'Wróć do Community',
                  onPressed: _publishing ? null : widget.onCancel,
                  icon: const Icon(Icons.arrow_back),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _updatingExisting
                            ? 'Aktualizuj publikację projektu'
                            : 'Opublikuj projekt w Community',
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const Text(
                        'Przygotuj prezentację, wybierz co udostępniasz i opublikuj. Linki i pliki skanujemy antywirusem.',
                        style: TextStyle(color: Color(0xffaebbd0)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _StepIndicator(
              titles: _stepTitles,
              current: _step,
              furthest: _furthestStep,
              onTap: _publishing ? null : _goTo,
            ),
            const SizedBox(height: 18),
            if (_stepError != null) ...[
              _Banner(
                key: const ValueKey('community-publish-step-error'),
                color: const Color(0xffff7a90),
                icon: Icons.error_outline,
                text: _stepError!,
              ),
              const SizedBox(height: 12),
            ],
            switch (_step) {
              0 => _projectStep(),
              1 => _descriptionStep(),
              2 => _detailsStep(),
              _ => _summaryStep(),
            },
            const SizedBox(height: 18),
            _navigation(),
          ],
        );

  Widget _navigation() => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xff131d2e),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xff2a3850)),
    ),
    child: Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (_step > 0)
          OutlinedButton.icon(
            key: const ValueKey('community-publish-previous'),
            onPressed: _publishing ? null : () => _goTo(_step - 1),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Wstecz'),
          )
        else
          TextButton(onPressed: widget.onCancel, child: const Text('Anuluj')),
        if (_step < 3)
          FilledButton.icon(
            key: const ValueKey('community-publish-next'),
            onPressed:
                _loadingPreview || _loadingPublished || _publishedError != null
                ? null
                : () {
                    final error = _validateStep(_step);
                    if (error != null) {
                      setState(() => _stepError = error);
                      return;
                    }
                    _goTo(_step + 1);
                  },
            icon: const Icon(Icons.arrow_forward),
            label: const Text('Dalej'),
          )
        else
          FilledButton.icon(
            key: const ValueKey('community-publish-submit'),
            onPressed: _publishing ? null : _publish,
            icon: _publishing
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.rocket_launch_outlined),
            label: Text(
              _publishing
                  ? 'Skanowanie i publikacja…'
                  : _updatingExisting
                  ? 'Zaktualizuj publikację'
                  : 'Opublikuj',
            ),
          ),
        Text(
          'Krok ${_step + 1} z 4',
          style: const TextStyle(color: Color(0xff8ea6c8)),
        ),
      ],
    ),
  );

  Widget _projectStep() {
    final query = _projectQuery.trim().toLowerCase();
    final projects = widget.projects
        .where((project) => !_publishedProjectIds.contains(project.id))
        .where(
          (project) =>
              query.isEmpty ||
              '${project.name} ${project.description} ${project.repository ?? ''}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    return _StepCard(
      title: '1. Wybierz projekt CCC',
      subtitle: 'Kliknij kafelek projektu, który chcesz pokazać społeczności.',
      child: _loadingPublished
          ? const Center(child: CircularProgressIndicator())
          : _publishedError != null
          ? Column(
              children: [
                _Banner(
                  color: const Color(0xffffd166),
                  icon: Icons.warning_amber,
                  text: 'Nie udało się sprawdzić publikacji: $_publishedError',
                ),
                TextButton.icon(
                  onPressed: _loadPublishedProjects,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Spróbuj ponownie'),
                ),
              ],
            )
          : widget.projects.isEmpty
          ? _EmptyProjects(onOpenProjects: widget.onOpenProjects)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('community-publish-project-search'),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Szukaj projektu…',
                  ),
                  onChanged: (value) => setState(() => _projectQuery = value),
                ),
                const SizedBox(height: 14),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = (constraints.maxWidth / 280).floor().clamp(
                      1,
                      4,
                    );
                    final width =
                        (constraints.maxWidth - (columns - 1) * 12) / columns;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final project in projects)
                          SizedBox(
                            width: width,
                            child: _ProjectTile(
                              project: project,
                              selected: project.id == _projectId,
                              onTap: () => _selectProject(project),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                if (projects.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      query.isEmpty
                          ? 'Wszystkie Twoje projekty są już opublikowane w Community.'
                          : 'Brak projektów pasujących do wyszukiwania.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                if (_loadingPreview) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
                if (_previewError != null) ...[
                  const SizedBox(height: 12),
                  _Banner(
                    color: const Color(0xffffd166),
                    icon: Icons.warning_amber,
                    text:
                        'Nie udało się pobrać danych projektu: $_previewError',
                  ),
                  TextButton.icon(
                    onPressed: () {
                      final project = _project;
                      if (project == null) return;
                      _projectId = null;
                      unawaited(_selectProject(project));
                    },
                    icon: const Icon(Icons.refresh),
                    label: const Text('Ponów pobieranie danych projektu'),
                  ),
                ],
                if (_updatingExisting) ...[
                  const SizedBox(height: 12),
                  const _Banner(
                    color: Color(0xff4cc9f0),
                    icon: Icons.info_outline,
                    text: 'Ten projekt jest już opublikowany — wczytaliśmy jego prezentację. Publikacja zaktualizuje istniejący wpis.',
                  ),
                ],
              ],
            ),
    );
  }

  Widget _descriptionStep() => _StepCard(
    title: '2. Opis produktu',
    subtitle: 'Zbuduj prezentację: formatuj tekst, dodawaj linki, obrazy, GIF-y i wideo, a potem ustaw je dokładnie na płótnie.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('community-publish-title'),
          controller: _title,
          maxLength: 120,
          decoration: const InputDecoration(
            labelText: 'Tytuł publikacji',
            prefixIcon: Icon(Icons.title),
          ),
          onChanged: (_) => setState(() {}),
        ),
        TextField(
          key: const ValueKey('community-publish-summary'),
          controller: _summary,
          maxLength: 400,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Krótki opis na kafelek (opcjonalnie)',
            prefixIcon: Icon(Icons.short_text),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final tag in _tags)
              InputChip(
                label: Text('#$tag'),
                onDeleted: () => setState(() => _tags.remove(tag)),
              ),
            SizedBox(
              width: 220,
              child: TextField(
                key: const ValueKey('community-publish-tag'),
                controller: _tagInput,
                enabled: _tags.length < 12,
                decoration: const InputDecoration(
                  labelText: 'Dodaj tag i Enter',
                  isDense: true,
                  prefixIcon: Icon(Icons.tag),
                ),
                onSubmitted: (value) {
                  final tag = value.trim().replaceAll('#', '');
                  if (tag.isEmpty || tag.length > 32 || _tags.contains(tag)) {
                    return;
                  }
                  setState(() {
                    _tags.add(tag);
                    _tagInput.clear();
                  });
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        PdfEditorModule.productDescription(
          editorKey: ValueKey('community-canvas-editor-$_documentVersion'),
          document: _document,
          mediaUrl: _mediaUrl,
          onUpload: widget.api == null ? null : _uploadMedia,
          onUploadPasted: widget.api == null ? null : _uploadPastedMedia,
          clipboardImages: widget.clipboardImages,
          onOpenLink: _openUrl,
        ),
      ],
    ),
  );

  Widget _detailsStep() {
    final investor = _listingType == 'INVESTOR_SEARCH';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StepCard(
          title: '3. Szczegóły projektu',
          subtitle: 'Określ typ publikacji i cel ogłoszenia.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                key: const ValueKey('community-publish-kind'),
                initialValue: _kind,
                decoration: const InputDecoration(
                  labelText: 'Rodzaj publikacji',
                  prefixIcon: Icon(Icons.category_outlined),
                ),
                items: [
                  for (final entry in communityPublicationKinds.entries)
                    DropdownMenuItem(
                      value: entry.key,
                      child: Text(entry.value),
                    ),
                ],
                onChanged: (value) => setState(() {
                  _kind = value ?? _kind;
                  _applyPolicy();
                }),
              ),
              const SizedBox(height: 16),
              const Text(
                'Typ ogłoszenia',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = (constraints.maxWidth / 230).floor().clamp(
                    1,
                    3,
                  );
                  final width =
                      (constraints.maxWidth - (columns - 1) * 10) / columns;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final entry in communityListingTypes.entries)
                        if (_rules!.listingTypes[_kind]!.contains(entry.key))
                          SizedBox(
                            width: width,
                            child: _ChoiceTile(
                              key: ValueKey('community-listing-${entry.key}'),
                              icon: entry.value.icon,
                              title: entry.value.label,
                              subtitle: entry.value.description,
                              selected: _listingType == entry.key,
                              onTap: () => setState(() {
                                _listingType = entry.key;
                                _applyPolicy();
                              }),
                            ),
                          ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _StepCard(
          title: 'Co pokazujesz społeczności?',
          subtitle: 'Opcje dopasowano do rodzaju i celu publikacji. Sekcje oznaczone jako wymagane muszą pozostać włączone. Udostępniaj wyłącznie publiczne dane.',
          child: Column(
            children: [
              for (final entry in communitySections.entries)
                if (_rules!
                    .policy(_kind, _listingType)
                    .sections
                    .contains(entry.key))
                  _sectionSwitch(entry.key, entry.value),
            ],
          ),
        ),
        if (_sections['documents'] == true || investor) ...[
          const SizedBox(height: 14),
          _documentsCard(investor),
        ],
        if (_sections['demo'] == true) ...[
          const SizedBox(height: 14),
          _demoCard(),
        ],
        if (_sections['contact'] == true) ...[
          const SizedBox(height: 14),
          _contactCard(),
        ],
        const SizedBox(height: 14),
        _Banner(
          color: const Color(0xff4cc9f0),
          icon: Icons.shield_outlined,
          text: !_scanEnforced
              ? 'Administrator wyłączył skanowanie. Pliki i linki nie będą sprawdzane.'
              : _preview == null || _scannerConfigured
              ? 'Pliki są skanowane lokalnie; linki sprawdza VirusTotal. Zagrożenie lub brak wyniku blokuje publikację. Sprawdzenie linku nie jest skanem pliku z zewnętrznego hostingu.'
              : 'Pliki są skanowane lokalnie. VirusTotal nie jest skonfigurowany: publikacja zawierająca linki będzie zablokowana.',
        ),
      ],
    );
  }

  String? _sectionHint(String key) {
    final snapshot = _snapshot;
    if (_preview == null) return null;
    return switch (key) {
      'repository' =>
        snapshot['repository'] is Map
            ? (snapshot['repository'] as Map)['name'] as String?
            : 'Brak podłączonego repozytorium',
      'roadmap' => '${(snapshot['roadmap'] as List?)?.length ?? 0} etapów',
      'history' => '${(snapshot['history'] as List?)?.length ?? 0} przebiegów',
      'team' => '${(snapshot['team'] as List?)?.length ?? 0} zespołów',
      'stats' =>
        snapshot['stats'] is Map
            ? '${(snapshot['stats'] as Map)['tasksCompleted']}/${(snapshot['stats'] as Map)['tasksTotal']} zadań'
            : null,
      'changelog' => '${(snapshot['changelog'] as List?)?.length ?? 0} PR',
      'techStack' => (snapshot['techStack'] as List?)?.join(', '),
      'documents' => '${_documents.length} dokumentów',
      _ => null,
    };
  }

  Widget _sectionSwitch(
    String key,
    ({String label, String description, IconData icon}) section,
  ) {
    final required = _rules!.policy(_kind, _listingType).required.contains(key);
    final repositoryUnavailable =
        key == 'repository' && (_kind != 'OPEN_SOURCE' || !_hasRepository);
    final hint = _sectionHint(key);
    return SwitchListTile(
      key: ValueKey('community-section-$key'),
      secondary: Icon(section.icon, color: const Color(0xffa99aff)),
      title: Text('${section.label}${required ? ' (wymagane)' : ''}'),
      subtitle: Text(
        [
          if (repositoryUnavailable)
            _kind != 'OPEN_SOURCE'
                ? 'Dostępne po wybraniu rodzaju „Open source”.'
                : 'Projekt nie ma podłączonego repozytorium.'
          else
            section.description,
          if (hint != null && !repositoryUnavailable) hint,
        ].join(' · '),
      ),
      value: (_sections[key] ?? false) && !repositoryUnavailable,
      onChanged: repositoryUnavailable || required
          ? null
          : (value) => setState(() => _sections[key] = value),
    );
  }

  Widget _documentsCard(bool investor) {
    final publisher = _listingType == 'PUBLISHER_SEARCH';
    final present = {for (final document in _documents) document.category};
    return _StepCard(
      key: const ValueKey('community-documents-card'),
      title: investor
          ? 'Dokumenty dla inwestora'
          : publisher
          ? 'Dokumenty dla wydawcy'
          : 'Dokumenty',
      subtitle: investor || publisher
          ? 'Opisz pomysł na rozwój i sprzedaż projektu. Zalecamy komplet dokumentów z listy kontrolnej.'
          : 'Dołącz pliki (PDF, DOCX, XLSX, PPTX, TXT, MD do 7 MB) lub linki.',
      trailing: FilledButton.tonalIcon(
        key: const ValueKey('community-add-document'),
        onPressed: _uploadingDocument ? null : _addDocument,
        icon: _uploadingDocument
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.note_add_outlined),
        label: const Text('Dodaj dokument'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (investor) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final category in _investorChecklist)
                  Chip(
                    avatar: Icon(
                      present.contains(category)
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 18,
                      color: present.contains(category)
                          ? const Color(0xff06d6a0)
                          : const Color(0xff8ea6c8),
                    ),
                    label: Text(communityDocumentCategories[category]!),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          if (_documents.isEmpty)
            const Text(
              'Nie dodano jeszcze dokumentów.',
              style: TextStyle(color: Color(0xff8ea6c8)),
            ),
          for (final document in _documents)
            ListTile(
              leading: Icon(
                document.mediaId != null
                    ? Icons.insert_drive_file_outlined
                    : Icons.link,
              ),
              title: Text(document.title),
              subtitle: Text(
                [
                  communityDocumentCategories[document.category] ?? '',
                  document.filename ?? document.url ?? '',
                ].where((value) => value.isNotEmpty).join(' · '),
              ),
              trailing: IconButton(
                tooltip: 'Usuń dokument',
                onPressed: () => setState(() => _documents.remove(document)),
                icon: const Icon(Icons.delete_outline),
              ),
            ),
        ],
      ),
    );
  }

  Widget _demoCard() => _StepCard(
    key: const ValueKey('community-demo-card'),
    title: 'Demo do pobrania',
    subtitle: 'Wgraj demo na jeden z hostingów plików i wklej publiczny link. CCC nie przechowuje plików dema.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final hosting in _demoHostings)
              OutlinedButton.icon(
                onPressed: () => _openUrl(hosting.url),
                icon: Icon(hosting.icon, size: 18),
                label: Text(hosting.name),
              ),
            if (_project?.repository != null)
              OutlinedButton.icon(
                onPressed: () => _openUrl(
                  'https://github.com/${_project!.repository}/releases/new',
                ),
                icon: const Icon(Icons.new_releases_outlined, size: 18),
                label: const Text('GitHub Releases'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('community-demo-url'),
          controller: _demoUrl,
          decoration: const InputDecoration(
            labelText: 'Link do pobrania dema (HTTPS)',
            prefixIcon: Icon(Icons.link),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            SizedBox(
              width: 200,
              child: TextField(
                controller: _demoPlatform,
                maxLength: 60,
                decoration: const InputDecoration(
                  labelText: 'Platforma',
                  hintText: 'Windows, Android…',
                  counterText: '',
                ),
              ),
            ),
            SizedBox(
              width: 140,
              child: TextField(
                controller: _demoVersion,
                maxLength: 40,
                decoration: const InputDecoration(
                  labelText: 'Wersja',
                  counterText: '',
                ),
              ),
            ),
            SizedBox(
              width: 140,
              child: TextField(
                controller: _demoSize,
                maxLength: 40,
                decoration: const InputDecoration(
                  labelText: 'Rozmiar',
                  hintText: 'np. 350 MB',
                  counterText: '',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _demoNotes,
          maxLength: 1000,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Instrukcja uruchomienia / wymagania',
          ),
        ),
      ],
    ),
  );

  Widget _contactCard() => _StepCard(
    title: 'Kontakt i współpraca',
    subtitle: 'Jak zainteresowani mogą się z Tobą skontaktować poza wiadomościami Community.',
    child: Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        SizedBox(
          width: 260,
          child: TextField(
            key: const ValueKey('community-contact-email'),
            controller: _contactEmail,
            decoration: const InputDecoration(
              labelText: 'E-mail',
              prefixIcon: Icon(Icons.alternate_email),
            ),
          ),
        ),
        SizedBox(
          width: 300,
          child: TextField(
            controller: _contactWebsite,
            decoration: const InputDecoration(
              labelText: 'Strona / portfolio',
              prefixIcon: Icon(Icons.public),
            ),
          ),
        ),
        SizedBox(
          width: 570,
          child: TextField(
            controller: _contactNote,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Notatka (np. szukam wydawcy na rynek EU)',
            ),
          ),
        ),
      ],
    ),
  );

  Widget _summaryStep() {
    final project = _project;
    final links = _linksToScan;
    final files = _filesToScan;
    final enabled = [
      for (final entry in communitySections.entries)
        if (_sections[entry.key] == true &&
            (entry.key != 'repository' || _kind == 'OPEN_SOURCE'))
          entry.value.label,
    ];
    final listing = communityListingTypes[_listingType]!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_publishError != null) ...[
          _Banner(
            key: const ValueKey('community-publish-error'),
            color: _blocked ? const Color(0xffff4d6d) : const Color(0xffff7a90),
            icon: _blocked ? Icons.gpp_bad_outlined : Icons.error_outline,
            text: _blocked
                ? '$_publishError\nUsuń lub zamień niebezpieczne linki/pliki i spróbuj ponownie.'
                : _publishError!,
          ),
          const SizedBox(height: 12),
        ],
        _StepCard(
          title: '4. Podsumowanie',
          subtitle: 'Sprawdź wszystko przed publikacją.',
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _SummaryTile(
                icon: Icons.folder_copy_outlined,
                label: 'Projekt',
                value: project?.name ?? '—',
              ),
              _SummaryTile(
                icon: Icons.title,
                label: 'Tytuł',
                value: _title.text.trim(),
              ),
              _SummaryTile(
                icon: Icons.category_outlined,
                label: 'Rodzaj',
                value: communityPublicationKinds[_kind]!,
              ),
              _SummaryTile(
                icon: listing.icon,
                label: 'Typ ogłoszenia',
                value: listing.label,
              ),
              _SummaryTile(
                icon: Icons.toggle_on_outlined,
                label: 'Udostępniane sekcje',
                value: enabled.isEmpty ? 'Tylko opis' : enabled.join(', '),
              ),
              _SummaryTile(
                icon: Icons.description_outlined,
                label: 'Dokumenty',
                value: '${_documents.length}',
              ),
              if (_sections['demo'] == true)
                _SummaryTile(
                  icon: Icons.download_outlined,
                  label: 'Demo',
                  value: normalizeCommunityLink(_demoUrl.text) ?? '—',
                ),
              if (_tags.isNotEmpty)
                _SummaryTile(
                  icon: Icons.tag,
                  label: 'Tagi',
                  value: _tags.map((tag) => '#$tag').join(' '),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _StepCard(
          key: const ValueKey('community-scan-summary'),
          title: 'Skanowanie antywirusowe',
          subtitle: !_scanEnforced
              ? 'Skanowanie jest wyłączone: linki i pliki nie zostaną sprawdzone.'
              : _scannerConfigured
              ? 'VirusTotal sprawdzi ${links.length} linków i $files plików w chwili publikacji.'
              : 'Skaner jest niedostępny. Publikacja linków i plików wymaga zakończonego skanowania; brak wyniku nie oznacza bezpieczeństwa.',
          child: links.isEmpty
              ? const Text(
                  'Brak linków zewnętrznych.',
                  style: TextStyle(color: Color(0xff8ea6c8)),
                )
              : Column(
                  children: [
                    for (final link in links)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.travel_explore, size: 20),
                        title: Text(
                          link.url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(link.source),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 14),
        _StepCard(
          title: 'Podgląd prezentacji',
          subtitle: _summary.text.trim().isEmpty
              ? 'Tak zobaczą Twój opis inni użytkownicy.'
              : _summary.text.trim(),
          child: CommunityCanvasView(
            document: _document.toJson(),
            mediaUrl: _mediaUrl,
            onOpenLink: _openUrl,
          ),
        ),
      ],
    );
  }
}

class _ScanResultTile extends StatelessWidget {
  const _ScanResultTile({required this.result});

  final Map<String, dynamic> result;

  @override
  Widget build(BuildContext context) {
    final verdict = result['verdict'];
    final (icon, color, label) = switch (verdict) {
      'CLEAN' => (
        Icons.verified,
        const Color(0xff06d6a0),
        'Brak wykrytych zagrożeń',
      ),
      'SUSPICIOUS' => (
        Icons.report_gmailerrorred,
        const Color(0xffff9f43),
        'Podejrzany',
      ),
      'MALICIOUS' => (Icons.gpp_bad, const Color(0xffff4d6d), 'Zagrożenie'),
      _ => (Icons.help_outline, const Color(0xffffd166), 'Niezweryfikowany'),
    };
    return ListTile(
      dense: true,
      leading: Icon(icon, color: color),
      title: Text(
        '${result['target']}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          label,
          '${result['source'] ?? ''}',
          if (result['reason'] is String) result['reason'] as String,
        ].where((value) => value.isNotEmpty).join(' · '),
      ),
    );
  }
}

class _StepIndicator extends StatelessWidget {
  const _StepIndicator({
    required this.titles,
    required this.current,
    required this.furthest,
    required this.onTap,
  });

  final List<String> titles;
  final int current;
  final int furthest;
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (var index = 0; index < titles.length; index++) ...[
        Expanded(
          child: InkWell(
            key: ValueKey('community-publish-step-$index'),
            borderRadius: BorderRadius.circular(12),
            onTap: onTap == null || index > furthest + 1
                ? null
                : () => onTap!(index),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: index <= current
                          ? const LinearGradient(
                              colors: [Color(0xff8265f5), Color(0xff4cc9f0)],
                            )
                          : null,
                      color: index <= current ? null : const Color(0xff172338),
                      border: Border.all(
                        color: index == current
                            ? Colors.white
                            : const Color(0xff35445c),
                        width: index == current ? 2 : 1,
                      ),
                    ),
                    child: index < current
                        ? const Icon(Icons.check, size: 18)
                        : Text(
                            '${index + 1}',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    titles[index],
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: index == current
                          ? FontWeight.w800
                          : FontWeight.w500,
                      color: index <= current
                          ? Colors.white
                          : const Color(0xff8ea6c8),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (index < titles.length - 1)
          Expanded(
            flex: 0,
            child: Container(
              width: 24,
              height: 2,
              color: index < current
                  ? const Color(0xff6f82ee)
                  : const Color(0xff35445c),
            ),
          ),
      ],
    ],
  );
}

class _StepCard extends StatelessWidget {
  const _StepCard({
    required this.title,
    required this.subtitle,
    required this.child,
    this.trailing,
    super.key,
  });

  final String title;
  final String subtitle;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: const Color(0xff131d2e),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xff2a3850)),
    ),
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: const TextStyle(color: Color(0xffaebbd0)),
                    ),
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    ),
  );
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.color,
    required this.icon,
    required this.text,
    super.key,
  });

  final Color color;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .1),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: color.withValues(alpha: .5)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

class _ProjectTile extends StatelessWidget {
  const _ProjectTile({
    required this.project,
    required this.selected,
    required this.onTap,
  });

  final WorkspaceProject project;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final type = switch (project.projectType) {
      'APPLICATION_CREATION' => 'Tworzenie aplikacji',
      'APPLICATION_MAINTENANCE' => 'Utrzymanie aplikacji',
      _ => project.projectType,
    };
    final completed = project.tasks
        .where((task) => task.status == 'COMPLETED')
        .length;
    final hue = (project.name.hashCode % 360).abs().toDouble();
    return Material(
      color: selected ? const Color(0xff1f2a4a) : const Color(0xff172338),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: ValueKey('community-project-choice-${project.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 190,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected
                  ? const Color(0xffa99aff)
                  : const Color(0xff35445c),
              width: selected ? 2 : 1,
            ),
            boxShadow: selected
                ? const [BoxShadow(color: Color(0x558265f5), blurRadius: 18)]
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 62,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(15),
                  ),
                  gradient: LinearGradient(
                    colors: [
                      HSVColor.fromAHSV(1, hue, .55, .55).toColor(),
                      HSVColor.fromAHSV(1, (hue + 40) % 360, .6, .35).toColor(),
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: const Color(0x33ffffff),
                      child: Text(
                        project.name.isEmpty
                            ? '?'
                            : project.name.characters.first.toUpperCase(),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      selected ? Icons.check_circle : Icons.circle_outlined,
                      color: selected ? Colors.white : const Color(0x88ffffff),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        project.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        project.description.trim().isEmpty
                            ? type
                            : project.description.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xffaebbd0),
                          fontSize: 12,
                        ),
                      ),
                      const Spacer(),
                      Wrap(
                        spacing: 10,
                        children: [
                          _TileStat(
                            icon: Icons.task_alt,
                            label: '$completed/${project.tasks.length}',
                          ),
                          _TileStat(
                            icon: Icons.insert_drive_file_outlined,
                            label: '${project.files.length}',
                          ),
                          if (project.repository != null)
                            const _TileStat(icon: Icons.code, label: 'repo'),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TileStat extends StatelessWidget {
  const _TileStat({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 14, color: const Color(0xff8ea6c8)),
      const SizedBox(width: 3),
      Text(
        label,
        style: const TextStyle(fontSize: 11, color: Color(0xff8ea6c8)),
      ),
    ],
  );
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? const Color(0xff1f2a4a) : const Color(0xff172338),
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 96),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? const Color(0xffa99aff) : const Color(0xff35445c),
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 30, color: const Color(0xffa99aff)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xffaebbd0),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
    width: 260,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xff172338),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xff35445c)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: const Color(0xffa99aff)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 11, color: Color(0xff8ea6c8)),
              ),
              const SizedBox(height: 2),
              Text(
                value.isEmpty ? '—' : value,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _EmptyProjects extends StatelessWidget {
  const _EmptyProjects({this.onOpenProjects});

  final VoidCallback? onOpenProjects;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      children: [
        const Icon(
          Icons.folder_off_outlined,
          size: 40,
          color: Color(0xffa99aff),
        ),
        const SizedBox(height: 10),
        const Text('Nie masz jeszcze projektów do opublikowania.'),
        if (onOpenProjects != null) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: onOpenProjects,
            icon: const Icon(Icons.folder_open_outlined),
            label: const Text('Otwórz Projekty'),
          ),
        ],
      ],
    ),
  );
}

class _DocumentDialog extends StatefulWidget {
  const _DocumentDialog({
    required this.canUpload,
    required this.initialCategory,
    required this.upload,
  });

  final bool canUpload;
  final String initialCategory;
  final Future<({String id, String filename})?> Function() upload;

  @override
  State<_DocumentDialog> createState() => _DocumentDialogState();
}

class _DocumentDialogState extends State<_DocumentDialog> {
  late String _category = widget.initialCategory;
  late final _title = TextEditingController(
    text: communityDocumentCategories[widget.initialCategory],
  );
  final _description = TextEditingController();
  final _url = TextEditingController();
  ({String id, String filename})? _file;
  bool _uploading = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      _uploading = true;
      _error = null;
    });
    try {
      final file = await widget.upload();
      if (mounted && file != null) setState(() => _file = file);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = 'Nie udało się przesłać: $error');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  void _save() {
    final title = _title.text.trim();
    if (title.length < 2) {
      setState(() => _error = 'Podaj tytuł dokumentu.');
      return;
    }
    final url = normalizeCommunityLink(_url.text);
    if (_file == null && (url == null || !url.startsWith('https://'))) {
      setState(() => _error = 'Prześlij plik albo podaj link HTTPS.');
      return;
    }
    Navigator.pop(
      context,
      _DocumentDraft(
        title: title,
        category: _category,
        description: _description.text.trim(),
        mediaId: _file?.id,
        filename: _file?.filename,
        url: _file == null ? url : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Dodaj dokument'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              key: const ValueKey('community-document-category'),
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'Rodzaj dokumentu'),
              items: [
                for (final entry in communityDocumentCategories.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (value) => setState(() {
                final previousDefault = communityDocumentCategories[_category];
                _category = value ?? _category;
                if (_title.text == previousDefault) {
                  _title.text = communityDocumentCategories[_category]!;
                }
              }),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('community-document-title'),
              controller: _title,
              maxLength: 160,
              decoration: const InputDecoration(labelText: 'Tytuł'),
            ),
            TextField(
              controller: _description,
              maxLength: 1000,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Krótki opis (opcjonalnie)',
              ),
            ),
            const SizedBox(height: 6),
            if (widget.canUpload)
              OutlinedButton.icon(
                onPressed: _uploading ? null : _pick,
                icon: _uploading
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.upload_file),
                label: Text(_file?.filename ?? 'Prześlij plik (do 7 MB)'),
              ),
            if (_file == null) ...[
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('community-document-url'),
                controller: _url,
                decoration: const InputDecoration(
                  labelText: 'albo link HTTPS do dokumentu',
                  prefixIcon: Icon(Icons.link),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Color(0xffff7a90))),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Anuluj'),
      ),
      FilledButton(
        key: const ValueKey('community-document-save'),
        onPressed: _uploading ? null : _save,
        child: const Text('Dodaj'),
      ),
    ],
  );
}
