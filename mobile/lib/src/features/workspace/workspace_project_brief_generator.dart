import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../core/api.dart';
import 'workspace_data.dart';
import 'workspace_analysis.dart';
import 'workspace_ai_recovery.dart';
import 'workspace_project_brief_background.dart';
import 'workspace_project_brief_editor.dart';
import 'workspace_project_brief_developer_editor.dart';
import 'workspace_project_brief_inline_editor.dart';
import 'workspace_files_panel.dart';
import 'pdf_editor_module.dart';

class _UiTextDialog extends StatefulWidget {
  const _UiTextDialog({
    required this.title,
    required this.label,
    required this.initialValue,
  });
  final String title;
  final String label;
  final String initialValue;

  @override
  State<_UiTextDialog> createState() => _UiTextDialogState();
}

class _UiTextDialogState extends State<_UiTextDialog> {
  late final _controller = TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: 1000,
      minLines: 1,
      maxLines: 4,
      decoration: InputDecoration(labelText: widget.label),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Anuluj'),
      ),
      FilledButton(
        onPressed: () {
          final text = _controller.text.trim();
          if (text.isNotEmpty) Navigator.pop(context, text);
        },
        child: const Text('Zapisz'),
      ),
    ],
  );
}

class _UiTreeNode {
  _UiTreeNode(this.screen, this.button, this.position);
  final Map<String, dynamic> screen;
  final Map<String, dynamic>? button;
  Offset position;
}

class _UiTreeEdge {
  _UiTreeEdge(this.start, this.end);
  final Offset start;
  final Offset end;
}

class _UiTreeLayout {
  _UiTreeLayout(
    List<Map<String, dynamic>> screens,
    List<Map<String, dynamic>> roots,
  ) {
    for (final root in roots) {
      _place(screens, root, null, _freeCell(0, 0), <String>{});
    }
    final left = nodes.map((node) => node.position.dx).reduce(min);
    final top = nodes.map((node) => node.position.dy).reduce(min);
    for (final node in nodes) {
      node.position += Offset(20 - left, 20 - top);
    }
    width = nodes.map((node) => node.position.dx).reduce(max) + cardWidth + 20;
    height =
        nodes.map((node) => node.position.dy).reduce(max) + cardHeight + 20;
    for (final (parent, child, button) in _links) {
      final x =
          ((button['x'] as num?)?.toDouble() ?? 0.5) +
          ((button['width'] as num?)?.toDouble() ?? 0) / 2;
      final y =
          ((button['y'] as num?)?.toDouble() ?? 0.5) +
          ((button['height'] as num?)?.toDouble() ?? 0) / 2;
      final start =
          parent.position +
          Offset(10 + x.clamp(0, 1) * 200, 42 + y.clamp(0, 1) * 122);
      final center =
          child.position + const Offset(cardWidth / 2, cardHeight / 2);
      final targetHalfHeight = child.button == null
          ? cardHeight / 2
          : cardHeight / 2 - 30;
      final delta = start - center;
      final scale = max(
        delta.dx.abs() / (cardWidth / 2),
        delta.dy.abs() / targetHalfHeight,
      );
      edges.add(
        _UiTreeEdge(start, scale == 0 ? center : center + delta / scale),
      );
    }
  }

  static const cardWidth = 220.0;
  static const cardHeight = 250.0;
  static const columnWidth = 320.0;
  static const rowHeight = 330.0;
  final nodes = <_UiTreeNode>[];
  final edges = <_UiTreeEdge>[];
  final _occupied = <(int, int)>{};
  final _links = <(_UiTreeNode, _UiTreeNode, Map<String, dynamic>)>[];
  double width = 0;
  double height = 0;

  (int, int) _freeCell(int x, int y) {
    for (var radius = 0; ; radius++) {
      for (var dy = -radius; dy <= radius; dy++) {
        for (var dx = -radius; dx <= radius; dx++) {
          if (max(dx.abs(), dy.abs()) != radius) continue;
          final cell = (x + dx, y + dy);
          if (_occupied.add(cell)) return cell;
        }
      }
    }
  }

  _UiTreeNode _place(
    List<Map<String, dynamic>> screens,
    Map<String, dynamic> screen,
    Map<String, dynamic>? placeholder,
    (int, int) cell,
    Set<String> ancestors,
  ) {
    final node = _UiTreeNode(
      screen,
      placeholder,
      Offset(cell.$1 * columnWidth, cell.$2 * rowHeight),
    );
    nodes.add(node);
    final id = screen['id'] as String;
    if (placeholder == null && !ancestors.contains(id)) {
      final buttons = (screen['buttons'] as List? ?? const [])
          .whereType<Map>()
          .map(Map<String, dynamic>.from)
          .toList();
      var index = 0;
      for (final button in buttons) {
        final children = screens
            .where(
              (child) =>
                  child['parentScreenId'] == id &&
                  child['parentButtonId'] == button['id'] &&
                  !ancestors.contains(child['id']) &&
                  child['id'] != id,
            )
            .toList();
        final x =
            ((button['x'] as num?)?.toDouble() ?? 0.5) +
            ((button['width'] as num?)?.toDouble() ?? 0) / 2 -
            0.5;
        final y =
            ((button['y'] as num?)?.toDouble() ?? 0.5) +
            ((button['height'] as num?)?.toDouble() ?? 0) / 2 -
            0.5;
        final direction = x.abs() < 0.05 && y.abs() < 0.05
            ? [(1, 0), (0, 1), (-1, 0), (0, -1)][index % 4]
            : x.abs() >= y.abs()
            ? (x < 0 ? -1 : 1, 0)
            : (0, y < 0 ? -1 : 1);
        index++;
        for (final child in children.isEmpty ? [screen] : children) {
          final next = _freeCell(
            cell.$1 + direction.$1,
            cell.$2 + direction.$2,
          );
          final childNode = _place(
            screens,
            child,
            children.isEmpty ? button : null,
            next,
            {...ancestors, id},
          );
          _links.add((node, childNode, button));
        }
      }
    }
    return node;
  }
}

class _UiTreeEdgePainter extends CustomPainter {
  _UiTreeEdgePainter(this.edges, this.color);
  final List<_UiTreeEdge> edges;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    for (final edge in edges) {
      final middle = (edge.start.dx + edge.end.dx) / 2;
      canvas.drawPath(
        Path()
          ..moveTo(edge.start.dx, edge.start.dy)
          ..cubicTo(
            middle,
            edge.start.dy,
            middle,
            edge.end.dy,
            edge.end.dx,
            edge.end.dy,
          ),
        paint,
      );
      canvas.drawCircle(edge.start, 3, Paint()..color = color);
      canvas.drawCircle(edge.end, 3, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_UiTreeEdgePainter oldDelegate) => true;
}

const _projectTypes = <String, String>{
  'computer_game': 'Gra komputerowa',
  'application': 'Aplikacja',
  'website': 'Strona internetowa',
  'saas': 'SaaS',
  'e_commerce': 'Sklep internetowy',
  'api': 'API / platforma integracyjna',
  'automation': 'Automatyzacja',
  'other': 'Inny rodzaj',
};
const _platforms = <String, String>{
  'web': 'Przeglądarka / Web',
  'ios': 'iOS',
  'android': 'Android',
  'windows': 'Windows',
  'macos': 'macOS',
  'linux': 'Linux',
  'console': 'Konsole',
  'cloud': 'Serwer / chmura',
  'vr_ar': 'VR / AR',
  'other': 'Inna platforma',
};
const _languages = <String, String>{
  'polish': 'Polski',
  'english': 'Angielski',
  'multilingual': 'Wielojęzyczny',
  'other': 'Inny język',
};
const _monetization = <String, String>{
  'free': 'Bezpłatny',
  'one_time': 'Jednorazowy zakup',
  'subscription': 'Subskrypcja',
  'freemium': 'Freemium',
  'in_app_purchases': 'Zakupy w aplikacji',
  'advertising': 'Reklamy',
  'internal': 'Użytek wewnętrzny',
  'other': 'Inny model',
};
const _documentModes = <String, String>{
  'basic': 'Podstawowy',
  'extended': 'Rozszerzony',
  'complete': 'Kompletny',
};
const _defaultDeveloperDocumentVariants = <({String title, String suffix})>[
  (title: 'GDD — projekt rozgrywki', suffix: 'gdd-gameplay'),
  (
    title: 'Architektura techniczna i struktura repozytorium',
    suffix: 'architektura-techniczna',
  ),
  (title: 'UI, sterowanie i dostępność', suffix: 'ui-input-dostepnosc'),
  (title: 'QA, build, release i utrzymanie', suffix: 'qa-build-release'),
];
const _documentModeDetails = <String, String>{
  'basic': 'Najważniejsze funkcje i systemy w zwięzłym dokumencie. Cel: około 12 stron.',
  'extended': 'Dokładniejsza architektura, przepływy użytkownika, UI/UX i plan wdrożenia. Cel: około 50 stron.',
  'complete': 'Pełna specyfikacja wszystkich zaplanowanych systemów i scenariuszy, bez limitu stron i bez powtarzania treści.',
};
const _qualityReviewerLabels = <String, String>{
  'critic': 'Krytyk projektu',
  'consistency': 'Spójność specyfikacji',
  'scenario': 'Scenariusze użytkownika',
  'technical': 'Audyt techniczny',
  'artwork_critic': 'Krytyk concept artów',
};
typedef _SpecialistQuestion = ({String key, String label, String hint});

const _specialistQuestions = <String, List<_SpecialistQuestion>>{
  'application': [
    (
      key: 'rolesAndPermissions',
      label: 'Uprawnienia i kontrola dostępu',
      hint: 'Które operacje wymagają uprawnień? Odbiorców opiszesz w etapie 3.',
    ),
    (
      key: 'backendAndData',
      label: 'Dane i logika aplikacji',
      hint: 'Jakie informacje aplikacja przechowuje i jakie procesy obsługuje?',
    ),
    (
      key: 'authenticationAndNotifications',
      label: 'Logowanie i powiadomienia',
      hint: 'Metody logowania, odzyskiwanie konta i potrzebne powiadomienia.',
    ),
    (
      key: 'devicesAndOffline',
      label: 'Działanie offline i synchronizacja',
      hint: 'Które funkcje działają bez sieci i jak synchronizują dane?',
    ),
    (
      key: 'nativeFeatures',
      label: 'Integracje z funkcjami platformy',
      hint:
          'Jeśli dotyczy: aparat, lokalizacja, pliki, biometria lub płatności.',
    ),
    (
      key: 'adminAndIntegrations',
      label: 'Panel administracyjny i integracje',
      hint: 'Narzędzia administracyjne, raporty i systemy zewnętrzne.',
    ),
  ],
  'computer_game': [
    (
      key: 'genre',
      label: 'Gatunek gry',
      hint: 'Np. taktyczna gra turowa. Odbiorców opiszesz w etapie 3.',
    ),
    (
      key: 'coreMechanics',
      label: 'Główne mechaniki',
      hint: 'Co gracz robi najczęściej i jak wygląda pętla rozgrywki?',
    ),
    (
      key: 'worldAndStory',
      label: 'Świat i fabuła',
      hint: 'Opisz setting, konflikt, postacie lub ton historii.',
    ),
    (
      key: 'progression',
      label: 'Progresja i ekonomia',
      hint: 'Rozwój postaci, poziomów, zasobów i nagród.',
    ),
    (
      key: 'gameModes',
      label: 'Tryby gry i multiplayer',
      hint: 'Kampania, kooperacja, PvP, sesje i zapisy.',
    ),
    (
      key: 'visualAssets',
      label: 'Postacie, lokacje i budynki',
      hint: 'Jakie elementy świata powinny znaleźć się w concept artach?',
    ),
  ],
  'mobile_app': [
    (
      key: 'operatingSystems',
      label: 'Systemy i urządzenia',
      hint: 'Wersje iOS/Android, telefony, tablety lub urządzenia specjalne.',
    ),
    (
      key: 'devicesAndOffline',
      label: 'Działanie offline i synchronizacja',
      hint: 'Które funkcje działają bez sieci i jak synchronizują dane?',
    ),
    (
      key: 'authenticationAndNotifications',
      label: 'Logowanie i powiadomienia',
      hint: 'Metody logowania, odzyskiwanie konta, push i preferencje.',
    ),
    (
      key: 'nativeFeatures',
      label: 'Funkcje natywne urządzenia',
      hint: 'Aparat, lokalizacja, biometria, pliki lub płatności.',
    ),
  ],
  'web_app': [
    (
      key: 'rolesAndPermissions',
      label: 'Role i uprawnienia',
      hint: 'Typy użytkowników i zakres dostępu każdego z nich.',
    ),
    (
      key: 'backendAndData',
      label: 'Backend i dane',
      hint: 'Główne encje, przepływy danych i wymagania API.',
    ),
    (
      key: 'adminAndIntegrations',
      label: 'Panel administracyjny i integracje',
      hint: 'Narzędzia administracyjne, raporty i systemy zewnętrzne.',
    ),
  ],
  'website': [
    (
      key: 'pagesAndContent',
      label: 'Podstrony i treści',
      hint: 'Najważniejsze strony, sekcje i typy publikowanych materiałów.',
    ),
    (
      key: 'cmsAndSeo',
      label: 'CMS i SEO',
      hint: 'Sposób zarządzania treścią, języki i wymagania wyszukiwarki.',
    ),
    (
      key: 'formsAndAccessibility',
      label: 'Formularze i dostępność',
      hint: 'Formularze, ich walidacja oraz wymagania dostępności.',
    ),
  ],
  'desktop_app': [
    (
      key: 'operatingSystems',
      label: 'Systemy operacyjne',
      hint: 'Obsługiwane systemy i wymagane wersje.',
    ),
    (
      key: 'offlineAndFiles',
      label: 'Tryb offline i pliki',
      hint: 'Praca bez sieci, import/eksport i dostęp do plików.',
    ),
    (
      key: 'installationAndUpdates',
      label: 'Instalacja i aktualizacje',
      hint: 'Dystrybucja, uprawnienia, aktualizacje i kopie zapasowe.',
    ),
  ],
  'saas': [
    (
      key: 'organizationsAndRoles',
      label: 'Organizacje i role',
      hint: 'Workspace’y, członkowie, zaproszenia i uprawnienia.',
    ),
    (
      key: 'subscriptionAndLimits',
      label: 'Subskrypcje i limity',
      hint: 'Plany, limity użycia, okresy próbne i zmiana planu.',
    ),
    (
      key: 'onboardingAndBilling',
      label: 'Onboarding i rozliczenia',
      hint: 'Pierwsze uruchomienie, faktury, płatności i anulowanie.',
    ),
  ],
  'e_commerce': [
    (
      key: 'catalogAndVariants',
      label: 'Katalog i warianty produktów',
      hint: 'Kategorie, warianty, stany magazynowe i wyszukiwanie.',
    ),
    (
      key: 'checkoutAndPayments',
      label: 'Koszyk i płatności',
      hint: 'Checkout, metody płatności, podatki i odzyskiwanie koszyka.',
    ),
    (
      key: 'fulfillmentAndReturns',
      label: 'Dostawy i zwroty',
      hint: 'Realizacja zamówień, śledzenie przesyłek i reklamacje.',
    ),
  ],
  'api': [
    (
      key: 'endpointsAndData',
      label: 'Endpointy i modele danych',
      hint: 'Główne operacje, zasoby i formaty danych.',
    ),
    (
      key: 'authenticationAndLimits',
      label: 'Autoryzacja i limity',
      hint: 'Mechanizm uwierzytelniania, rate limiting i uprawnienia.',
    ),
    (
      key: 'webhooksAndVersioning',
      label: 'Webhooki i wersjonowanie',
      hint: 'Zdarzenia, ponowienia webhooków i zgodność wersji API.',
    ),
  ],
  'automation': [
    (
      key: 'triggersAndActions',
      label: 'Wyzwalacze i akcje',
      hint: 'Co uruchamia workflow i jakie wykonuje działania.',
    ),
    (
      key: 'conditionsAndIntegrations',
      label: 'Warunki i integracje',
      hint: 'Reguły, rozgałęzienia i łączone systemy.',
    ),
    (
      key: 'failuresAndMonitoring',
      label: 'Błędy i monitoring',
      hint: 'Obsługa awarii, ponowienia, alerty i historia wykonań.',
    ),
  ],
  'other': [
    (
      key: 'domainDetails',
      label: 'Szczegóły właściwe dla projektu',
      hint: 'Opisz procesy, obiekty i specjalne wymagania tej dziedziny.',
    ),
  ],
};

Future<void> showWorkspaceProjectBriefGenerator(
  BuildContext context, {
  required ApiClient api,
  required WorkspaceProject project,
  required VoidCallback onChanged,
  Future<void> Function(WorkspaceProjectBriefGeneration?)? onGenerationChanged,
  WorkspaceProjectBriefGeneration? activeGeneration,
  WorkspaceAssistantConversation? assistantConversation,
  Future<void> Function()? onContinue,
  VoidCallback? onBackgrounded,
  String? teamId,
  String? teamName,
}) => Navigator.of(context, rootNavigator: true).push<void>(
  MaterialPageRoute<void>(
    builder: (_) => _ProjectBriefGeneratorPage(
      api: api,
      project: project,
      onChanged: onChanged,
      onGenerationChanged: onGenerationChanged,
      activeGeneration: activeGeneration,
      assistantConversation: assistantConversation,
      onContinue: onContinue,
      onBackgrounded: onBackgrounded,
      teamId: teamId,
      teamName: teamName,
    ),
  ),
);

String _newProjectBriefRequestKey() {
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

class _ProjectBriefGeneratorPage extends StatefulWidget {
  const _ProjectBriefGeneratorPage({
    required this.api,
    required this.project,
    required this.onChanged,
    this.onGenerationChanged,
    this.activeGeneration,
    this.assistantConversation,
    this.onContinue,
    this.onBackgrounded,
    this.teamId,
    this.teamName,
  });

  final ApiClient api;
  final WorkspaceProject project;
  final VoidCallback onChanged;
  final Future<void> Function(WorkspaceProjectBriefGeneration?)?
  onGenerationChanged;
  final WorkspaceProjectBriefGeneration? activeGeneration;
  final WorkspaceAssistantConversation? assistantConversation;
  final Future<void> Function()? onContinue;
  final VoidCallback? onBackgrounded;
  final String? teamId;
  final String? teamName;

  @override
  State<_ProjectBriefGeneratorPage> createState() =>
      _ProjectBriefGeneratorPageState();
}

class _ProjectBriefGeneratorPageState
    extends State<_ProjectBriefGeneratorPage> {
  final _form = GlobalKey<FormState>();
  final _fieldKeys = <String, GlobalKey>{};
  final _fieldErrors = <String, String>{};
  String _requestId = _newProjectBriefRequestKey();
  bool _startUnconfirmed = false;
  final _customProjectType = TextEditingController();
  final _customPlatforms = TextEditingController();
  final _audience = TextEditingController();
  final _objective = TextEditingController();
  final _description = TextEditingController();
  final _features = TextEditingController();
  final _design = TextEditingController();
  final _customMonetization = TextEditingController();
  final _customLanguage = TextEditingController();
  final _integrations = TextEditingController();
  final _security = TextEditingController();
  final _accessibility = TextEditingController();
  final _performance = TextEditingController();
  final _technology = TextEditingController();
  final _metrics = TextEditingController();
  final _constraints = TextEditingController();
  final _surveyAiPrompt = TextEditingController();
  String _acceptedSurveyPrompt = '';
  final _queuedEditMessage = TextEditingController();
  final _targetDate = TextEditingController();
  final _budget = TextEditingController();
  final _singleFeatureName = TextEditingController();
  final _singleFeatureGoal = TextEditingController();
  final _singleFeatureUsers = TextEditingController();
  final _singleFeatureBehavior = TextEditingController();
  final _singleFeatureAcceptance = TextEditingController();
  final _customEditModule = TextEditingController();
  final Map<String, TextEditingController> _specialistDetails = {};

  Map<String, ({TextEditingController controller, int step, int min, int max})>
  get _surveyFields => {
    if (_projectType == 'other')
      'customProjectType': (
        controller: _customProjectType,
        step: 1,
        min: 2,
        max: 500,
      ),
    for (final question in _currentSpecialistQuestions)
      'specialistDetails.${question.key}': (
        controller: _specialistDetails.putIfAbsent(
          question.key,
          TextEditingController.new,
        ),
        step: 1,
        min: 0,
        max: 4000,
      ),
    if (_selectedPlatforms.contains('other'))
      'customPlatforms': (
        controller: _customPlatforms,
        step: 2,
        min: 2,
        max: 1000,
      ),
    'audience': (controller: _audience, step: 2, min: 3, max: 4000),
    'objective': (controller: _objective, step: 2, min: 10, max: 5000),
    'shortDescription': (controller: _description, step: 2, min: 20, max: 8000),
    'keyFeatures': (controller: _features, step: 2, min: 0, max: 0),
    'designDirection': (controller: _design, step: 2, min: 0, max: 5000),
    if (_selectedLanguages.contains('other'))
      'customLanguage': (
        controller: _customLanguage,
        step: 2,
        min: 2,
        max: 500,
      ),
    if (_monetizationChoice == 'other')
      'customMonetization': (
        controller: _customMonetization,
        step: 3,
        min: 2,
        max: 1000,
      ),
    'integrations': (controller: _integrations, step: 3, min: 0, max: 5000),
    'security': (controller: _security, step: 3, min: 0, max: 5000),
    'accessibility': (controller: _accessibility, step: 3, min: 0, max: 5000),
    'performance': (controller: _performance, step: 3, min: 0, max: 5000),
    'technologyPreferences': (
      controller: _technology,
      step: 3,
      min: 0,
      max: 5000,
    ),
    'successMetrics': (controller: _metrics, step: 3, min: 0, max: 5000),
    'constraints': (controller: _constraints, step: 3, min: 0, max: 8000),
    'targetDate': (controller: _targetDate, step: 3, min: 0, max: 10),
    'budget': (controller: _budget, step: 3, min: 0, max: 1000),
  };

  String _fieldPath(TextEditingController controller) => _surveyFields.entries
      .firstWhere((entry) => entry.value.controller == controller)
      .key;

  GlobalKey _fieldKey(String path) =>
      _fieldKeys.putIfAbsent(path, GlobalKey.new);

  int _fieldStep(String path) => switch (path) {
    'projectType' => 1,
    'platforms' || 'languages' => 2,
    _ => _surveyFields[path]?.step ?? 3,
  };

  String _fieldLabel(String path) => switch (path) {
    'customProjectType' => 'Własny rodzaj projektu',
    'customPlatforms' => 'Inne platformy',
    'audience' => 'Docelowi użytkownicy',
    'objective' => 'Główny cel projektu',
    'shortDescription' => 'Opis pomysłu',
    'designDirection' => 'Kierunek wizualny i UX',
    'customLanguage' => 'Inny język',
    'customMonetization' => 'Własny model finansowania',
    'integrations' => 'Integracje i usługi zewnętrzne',
    'security' => 'Wymagania bezpieczeństwa i prywatności',
    'accessibility' => 'Dostępność',
    'performance' => 'Wydajność',
    'technologyPreferences' => 'Preferencje technologiczne',
    'successMetrics' => 'Kryteria sukcesu',
    'constraints' => 'Ograniczenia i wymagania',
    'budget' => 'Orientacyjny budżet',
    _ =>
      _currentSpecialistQuestions
              .where((question) => 'specialistDetails.${question.key}' == path)
              .map((question) => question.label)
              .firstOrNull ??
          'Odpowiedź',
  };

  void _showFieldErrors(Map<String, String> errors) {
    if (errors.isEmpty || !mounted) return;
    final first = errors.keys.reduce(
      (first, next) => _fieldStep(next) < _fieldStep(first) ? next : first,
    );
    setState(() {
      _fieldErrors.addAll(errors);
      _step = _fieldStep(first);
      _error = 'Popraw zaznaczone na czerwono pola ankiety.';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _form.currentState?.validate();
      final target = _fieldKeys[first]?.currentContext;
      if (target != null) {
        unawaited(
          Scrollable.ensureVisible(
            target,
            duration: const Duration(milliseconds: 300),
            alignment: 0.15,
          ),
        );
      }
    });
  }

  bool _validateSurvey() {
    if (_questionnairePath == 'edit' && _existingProjectScope == 'single') {
      final errors = <String, String>{};
      for (final entry in {
        'singleFeatureName': (_singleFeatureName, 'Nazwa elementu', 3, 200),
        'singleFeatureGoal': (_singleFeatureGoal, 'Cel zmiany', 10, 2000),
        'singleFeatureUsers': (_singleFeatureUsers, 'Użytkownicy', 3, 2000),
        'singleFeatureBehavior': (
          _singleFeatureBehavior,
          'Oczekiwane działanie',
          10,
          4000,
        ),
        'singleFeatureAcceptance': (
          _singleFeatureAcceptance,
          'Kryteria akceptacji',
          5,
          3000,
        ),
      }.entries) {
        final (_, label, min, max) = entry.value;
        final error = _requiredText(entry.value.$1.text, label, min, max);
        if (error != null) errors[entry.key] = error;
      }
      if (errors.isNotEmpty) {
        setState(() => _error = errors.values.first);
        return false;
      }
      return true;
    }
    final errors = <String, String>{};
    if (_projectType == null) {
      errors['projectType'] = 'Wybierz rodzaj projektu.';
    }
    if (_selectedPlatforms.isEmpty || _selectedPlatforms.length > 8) {
      errors['platforms'] = 'Wybierz od 1 do 8 platform docelowych.';
    }
    if (_selectedLanguages.isEmpty) {
      errors['languages'] = 'Wybierz co najmniej jeden język.';
    }
    for (final entry in _surveyFields.entries) {
      final field = entry.value;
      final error = switch (entry.key) {
        'keyFeatures' =>
          _questionnairePath == 'edit' && _selectedEditModules.isNotEmpty
              ? null
              : _featuresError(),
        'targetDate' => _dateError(field.controller.text),
        _ =>
          field.min > 0
              ? _requiredText(
                  field.controller.text,
                  _fieldLabel(entry.key),
                  field.min,
                  field.max,
                )
              : _optionalText(
                  field.controller.text,
                  _fieldLabel(entry.key),
                  field.max,
                ),
      };
      if (error != null) errors[entry.key] = error;
    }
    if (errors.isNotEmpty) {
      _showFieldErrors(errors);
      return false;
    }
    if (_questionnairePath == 'edit') {
      final survey = _survey();
      if ((survey['constraints'] as String).length > 8000 ||
          (survey['designDirection'] as String).length > 5000) {
        setState(
          () => _error = 'Mapa interfejsu jest zbyt obszerna. Usuń część ekranów lub opisów i spróbuj ponownie.',
        );
        return false;
      }
    }
    return true;
  }

  bool _validateVisibleFields() {
    final invalid = _form.currentState?.validateGranularly();
    if (invalid == null || invalid.isNotEmpty) {
      if (invalid != null && invalid.isNotEmpty) {
        unawaited(
          Scrollable.ensureVisible(
            invalid.first.context,
            duration: const Duration(milliseconds: 300),
            alignment: 0.15,
          ),
        );
      }
      return false;
    }
    return true;
  }

  void _handleSurveyError(Exception error, String prefix) {
    final fields = <String, String>{};
    if (error is ApiException) {
      for (final entry in error.fieldErrors.entries) {
        if (!entry.key.startsWith('survey.')) continue;
        var path = entry.key.substring('survey.'.length);
        if (path.startsWith('keyFeatures.')) path = 'keyFeatures';
        if (path.startsWith('platforms.')) path = 'platforms';
        if (path.startsWith('languages.')) path = 'languages';
        if (_surveyFields.containsKey(path) ||
            const {'projectType', 'platforms', 'languages'}.contains(path)) {
          fields.putIfAbsent(path, () => entry.value);
        }
      }
    }
    if (fields.isNotEmpty) {
      _showFieldErrors(fields);
    } else if (error is ApiException &&
        error.code == 'PROJECT_BRIEF_SPECIFICATION_INVALID' &&
        mounted) {
      setState(() {
        _approvedSpecificationId = null;
        _draftSpecification = null;
        _activeAnalysisId = null;
        _activeGenerationStage = null;
        _pendingGenerationStage = 'specification';
        _resumeAnalysisId = null;
        _failedAnalysisId = null;
        _completedAnalysisId = null;
        _startUnconfirmed = false;
        _requestId = _newProjectBriefRequestKey();
        _viewingSurvey = true;
        _error = 'Ankieta lub projekt zmieniły się po analizie. Uruchom ponownie analizę ankiety, aby przygotować nową specyfikację.';
      });
      unawaited(_saveDraft());
    } else if (mounted) {
      setState(() => _error = '$prefix: $error');
    }
  }

  int get _lastQuestionnaireStep {
    if (_questionnairePath != 'edit') return 4;
    return _existingProjectScope == 'whole' ? 6 : 2;
  }

  bool get _canAdvanceUiMap =>
      _step == 4 &&
      _questionnairePath == 'edit' &&
      _existingProjectScope == 'whole' &&
      _uiMapSubstep < 2;

  Map<String, dynamic> _questionnaireWorkflow() => {
    'stepOrderVersion': 2,
    'path': _questionnairePath,
    'scope': _existingProjectScope,
    'showProjectModeChoice': _showProjectModeChoice,
    'showExistingProjectScopeChoice': _showExistingProjectScopeChoice,
    'uiMapSubstep': _uiMapSubstep,
    'selectedUiParentScreenId': _selectedUiParentScreenId,
    'uiEditorFromTree': _uiEditorFromTree,
    'uiScreens': _uiScreens,
    'selectedModules': _selectedEditModules.toList(),
    'suggestedModules': _suggestedEditModules,
    'spentTokens': _questionnaireSpentTokens,
    'singleFeatureName': _singleFeatureName.text.trim(),
    'singleFeatureGoal': _singleFeatureGoal.text.trim(),
    'singleFeatureUsers': _singleFeatureUsers.text.trim(),
    'singleFeatureBehavior': _singleFeatureBehavior.text.trim(),
    'singleFeatureAcceptance': _singleFeatureAcceptance.text.trim(),
    'adaptiveQuestions': _adaptiveQuestions,
    'adaptiveQuestionSetId': _adaptiveQuestionSetId,
    'adaptiveSurveyContext': _adaptiveSurveyContext,
  };

  String _shortUiText(Object? value, int maxLength, String fallback) {
    if (value is! String || value.trim().isEmpty) return fallback;
    final text = value.trim();
    return text.length <= maxLength ? text : '${text.substring(0, maxLength)}…';
  }

  String? _projectType;
  List<Map<String, dynamic>> _adaptiveQuestions = [];
  String? _adaptiveQuestionSetId;
  String? _adaptiveSurveyContext;
  bool _adaptiveLoading = false;
  String _monetizationChoice = 'free';
  final _selectedPlatforms = <String>{};
  final _selectedLanguages = <String>{'polish'};
  bool _busy = false;
  bool _draftSaving = false;
  bool _draftSavePending = false;
  bool _draftLoading = true;
  int? _workflowBudgetTokens;
  int? _estimatedTokens;
  num _questionnaireSpentTokens = 0;
  bool _continuationRequired = false;
  bool _surveyAiLoading = false;
  String? _surveyAiError;
  String _pendingGenerationStage = 'generate';
  num _spentTokens = 0;
  int? _estimatedRemainingSeconds;
  int? _averageStageSeconds;
  String? _completedAnalysisId;
  String? _pendingRegenerateCategory;
  String? _workerStatus;
  String? _statusConnectionError;
  final _previewController = PdfViewerController();
  Timer? _previewLayoutTimer;
  String? _previewLayoutAnalysisId;
  bool _generationPreviewChanged = false;
  BriefLayout? _completedPreviewLayout;
  late final _generationPreviewInline = BriefInlineEditorController(
    onLayoutChanged: _onGenerationPreviewLayoutChanged,
    onSelectionChanged: _onGenerationPreviewSelectionChanged,
    onEditingEnded: _scheduleGenerationPreviewRefresh,
    onError: (message) {
      if (mounted) setState(() => _previewError = message);
    },
  );
  int _previewPage = 1;
  int _step = 0;
  num? _availableTokens;
  bool _walletLoading = false;
  String? _walletError;
  bool _showProjectModeChoice = false;
  bool _showExistingProjectScopeChoice = false;
  String _questionnairePath = 'new';
  String _existingProjectScope = 'whole';
  final List<Map<String, dynamic>> _uiScreens = [];
  final Set<String> _selectedEditModules = {};
  List<String> _suggestedEditModules = const [];
  int _uiMapSubstep = 0;
  String? _selectedUiParentScreenId;
  bool _uiEditorFromTree = false;
  String _moduleSuggestionError = '';
  bool _moduleSuggestionLoading = false;
  String? _previewError;
  final List<Map<String, String>> _referenceImages = [];
  final Map<String, Future<Uint8List>> _referenceImagePreviews = {};
  final Map<String, Future<(Uint8List, Size)>> _uiImageData = {};
  final _uiImageTransform = TransformationController();
  final _uiTreeTransform = TransformationController();
  Size? _uiTreeFittedSize;
  final _uiImageViewport = GlobalKey();
  bool _uiPanView = false;
  Offset? _uiDrawStart;
  Offset? _uiDrawEnd;
  final List<String> _generationLogs = [];
  Uint8List? _livePreviewBytes;
  int _lastPreviewSectionCount = -1;
  int _lastPreviewVisualCount = -1;
  int _latestPreviewSectionCount = -1;
  int _latestPreviewVisualCount = -1;
  int _previewRefreshVersion = 0;
  bool _previewRefreshing = false;
  int _previewRevision = 0;
  String? _previewAnalysisId;
  bool _uncertainRetry = false;
  bool _viewingSurvey = false;
  bool _backgrounding = false;
  bool _backgroundSettingsLoading = false;
  bool _completed = false;
  final _completedEditorKey = GlobalKey<WorkspaceProjectBriefEditorViewState>();
  final _developerEditorKey =
      GlobalKey<WorkspaceProjectBriefDeveloperEditorState>();
  int _mainDocumentSourceRevision = 0;
  int _mainDocumentRefreshedRevision = 0;
  String? _error;
  String? _draftNotice;
  String? _activeAnalysisId;
  String? _activeGenerationStage;
  String? _generatedFilename;
  String? _generatedWorkspaceFileId;
  List<
    ({
      String documentId,
      int version,
      String title,
      String filename,
      String suffix,
    })
  >
  _developerFiles = [];
  List<({String title, String suffix})> get _developerDocumentVariants {
    final variants = [..._defaultDeveloperDocumentVariants];
    final specification = _draftSpecification?['specification'];
    final planned = specification is Map
        ? specification['additionalDocuments']
        : null;
    if (planned is List) {
      for (final item in planned.whereType<Map>()) {
        if (item['title'] is String &&
            item['suffix'] is String &&
            !variants.any((variant) => variant.suffix == item['suffix'])) {
          variants.add((
            title: item['title'] as String,
            suffix: item['suffix'] as String,
          ));
        }
      }
    }
    for (final item in _developerFiles) {
      if (!variants.any((variant) => variant.suffix == item.suffix)) {
        variants.add((title: item.title, suffix: item.suffix));
      }
    }
    return variants;
  }

  ({
    String documentId,
    int version,
    String title,
    String filename,
    String suffix,
  })?
  _developerFile(int index) {
    final suffix = _developerDocumentVariants[index].suffix;
    for (final document in _developerFiles) {
      if (document.suffix == suffix) return document;
    }
    return null;
  }

  int _selectedDocument = 0;
  int _documentRequest = 0;
  Uint8List? _developerPreviewBytes;
  bool _developerPreviewLoading = false;
  String? _developerPreviewError;
  List<WorkspaceFile> _generatedFiles = [];
  String? _generatedFilesError;
  List<Map<String, dynamic>> _generationTiles = [];
  List<Map<String, dynamic>> _queuedEdits = [];
  ({String kind, String id, String label})? _selectedGenerationTile;
  DateTime? _lastGenerationTileSync;
  bool _generationTileSyncing = false;
  bool _queuedEditSending = false;
  Timer? _developerAiPoll;
  int _developerAiRequest = 0;
  bool _developerAiRefreshPending = false;
  List<Map<String, dynamic>> _developerAiJobs = [];
  String? _queuedEditError;
  String? _queuedEditRequestKey;
  String? _queuedEditRequestFingerprint;
  String? _generatedSummary;
  List<Map<String, dynamic>> _generatedSections = [];
  final Set<int> _approvedChapterIndexes = {};
  final Set<String> _approvedDocumentKeys = {};
  bool _approvalRequired = false;
  bool _approvalComplete = false;
  bool _approvalActionBusy = false;
  bool _approvalWelcomeShown = false;
  String? _approvalError;
  String? _generatedMode;
  String? _qualityStatus;
  List<String> _qualityReviewerStatuses = const [];
  List<String> _qualityRepairs = const [];
  List<String> _qualityFindings = const [];
  List<String> _qualityRisks = const [];
  String? _artworkReviewStatus;
  int? _artworkReviewCount;
  List<String> _artworkReviewFindings = const [];
  List<String> _artworkReviewRisks = const [];
  String? _progressMessage;
  String? _currentModel;
  String? _failedAnalysisId;
  String? _resumeAnalysisId;
  String? _approvedSpecificationId;
  Map<String, dynamic>? _draftSpecification;
  String _mode = 'basic';
  int? _sections;
  int? _citations;
  int? _pageCount;
  int? _plannedArtworkCount;
  bool _teamDocumentSaving = false;
  bool _teamDocumentSaved = false;
  String? _teamDocumentError;
  bool _generationChatOpen = false;
  late final WorkspaceAssistantConversation _generationConversation;
  Future<void> _topicSave = Future<void>.value();
  bool _conversationRestored = false;
  bool _restartingGeneration = false;
  ({String kind, String id, String label})? _chatReferenceTile;

  List<String> get _approvalDocumentKeys => [
    'main',
    for (var index = 0; index < _developerDocumentVariants.length; index++)
      if (_developerFile(index) != null)
        _developerDocumentVariants[index].suffix,
  ];

  bool get _allApprovalItemsApproved =>
      !_approvalRequired ||
      (_generatedSections.isNotEmpty &&
          List.generate(
            _generatedSections.length,
            (index) => index,
          ).every(_approvedChapterIndexes.contains) &&
          _approvalDocumentKeys.every(_approvedDocumentKeys.contains));

  bool get _readOnly =>
      _draftLoading || _busy || _completed || _failedAnalysisId != null;
  bool get _canOpenGenerationChat =>
      !_draftLoading &&
      ((_completed &&
              _selectedDocument != 0 &&
              (!_approvalRequired || _approvalComplete)) ||
          ((_activeAnalysisId != null ||
                  _failedAnalysisId != null ||
                  _continuationRequired) &&
              (_activeGenerationStage ?? _pendingGenerationStage) ==
                  'generate'));
  bool get _canRestartGeneration =>
      !_busy &&
      !_restartingGeneration &&
      _activeAnalysisId == null &&
      (_completedAnalysisId != null ||
          _failedAnalysisId != null ||
          _draftSpecification != null);
  bool get _showGeneration =>
      !_viewingSurvey &&
      (_completed ||
          _busy ||
          _continuationRequired ||
          _activeAnalysisId != null ||
          _failedAnalysisId != null);

  @override
  void initState() {
    super.initState();
    _generationConversation =
        widget.assistantConversation ?? WorkspaceAssistantConversation();
    widget.assistantConversation?.addListener(_onAssistantProjectChanged);
    unawaited(_restoreDraft());
    unawaited(_loadWallet());
  }

  void _onAssistantProjectChanged() {
    final draft = widget.assistantConversation?.projectDraft;
    if (draft?.id != widget.project.id || _busy) return;
    unawaited(_restoreDraft());
  }

  Future<void> _loadWallet() async {
    if (mounted) setState(() => _walletLoading = true);
    try {
      final response = await widget.api.request('/workspace/tokens');
      final available = response['available'];
      if (available is! num || available < 0) {
        throw const FormatException(
          'Serwer zwrócił nieprawidłowe saldo tokenów.',
        );
      }
      if (mounted) {
        setState(() {
          _availableTokens = available;
          _walletError = null;
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _availableTokens = null;
          _walletError = 'Nie udało się pobrać salda tokenów: $error';
        });
      }
    } finally {
      if (mounted) setState(() => _walletLoading = false);
    }
  }

  Future<void> _restoreDraft({
    WorkspaceProjectBriefGeneration? recoveredGeneration,
    int? recoveredBudgetTokens,
  }) async {
    try {
      final savedDraft = await widget.api.readProjectBriefDraft(
        widget.project.id,
      );
      if (!mounted) return;
      if (!_conversationRestored && widget.assistantConversation == null) {
        _conversationRestored = true;
        final savedConversation = savedDraft?['assistantConversation'];
        if (savedConversation is Map) {
          _generationConversation.restoreChat(
            Map<String, dynamic>.from(savedConversation),
          );
        }
      }
      final knownGeneration =
          recoveredGeneration ??
          (widget.activeGeneration?.projectId == widget.project.id
              ? widget.activeGeneration
              : null);
      if (savedDraft == null && knownGeneration == null) return;
      final saved =
          savedDraft ??
          <String, dynamic>{
            'survey': knownGeneration?.survey,
            'mode': knownGeneration?.documentMode,
            'analysisId': knownGeneration?.analysisId,
            'generationStage': knownGeneration?.generationStage,
            'approvedSpecificationId':
                knownGeneration?.approvedSpecificationId ??
                knownGeneration?.sourceAnalysisId,
            'resumeAnalysisId': knownGeneration?.resumeAnalysisId,
          };
      final survey = knownGeneration?.survey ?? saved['survey'];
      if (recoveredGeneration == null &&
          (knownGeneration == null ||
              knownGeneration.analysisId == saved['analysisId']) &&
          saved['generationRequestKey'] is String) {
        _requestId = saved['generationRequestKey']! as String;
        _startUnconfirmed = saved['generationStartUnconfirmed'] == true;
      } else {
        _startUnconfirmed = false;
        _requestId = _newProjectBriefRequestKey();
      }
      if (survey is! Map<String, dynamic>) {
        throw const FormatException(
          'Zapisana wersja robocza ankiety jest nieprawidłowa.',
        );
      }
      String value(String key) =>
          survey[key] is String ? survey[key]! as String : '';
      void restore(TextEditingController controller, String key) {
        controller.text = value(key);
      }

      _acceptedSurveyPrompt = value('sourcePrompt');
      _surveyAiPrompt.text = _acceptedSurveyPrompt;
      restore(_customProjectType, 'customProjectType');
      restore(_customPlatforms, 'customPlatforms');
      restore(_audience, 'audience');
      restore(_objective, 'objective');
      restore(_description, 'shortDescription');
      restore(_features, 'keyFeatures');
      restore(_design, 'designDirection');
      restore(_customMonetization, 'customMonetization');
      restore(_customLanguage, 'customLanguage');
      restore(_integrations, 'integrations');
      restore(_security, 'security');
      restore(_accessibility, 'accessibility');
      restore(_performance, 'performance');
      restore(_technology, 'technologyPreferences');
      restore(_metrics, 'successMetrics');
      restore(_constraints, 'constraints');
      restore(_targetDate, 'targetDate');
      restore(_budget, 'budget');
      final features = survey['keyFeatures'];
      if (features is List) {
        _features.text = features.whereType<String>().join('\n');
      }
      final specialist = survey['specialistDetails'];
      if (specialist is Map) {
        for (final entry in specialist.entries) {
          if (entry.key is String && entry.value is String) {
            _specialistDetails
                    .putIfAbsent(
                      entry.key! as String,
                      TextEditingController.new,
                    )
                    .text =
                entry.value! as String;
          }
        }
      }
      final savedReferences = saved['referenceImages'];
      final knownReferenceIds = knownGeneration?.survey?['referenceImageIds'];
      final referenceImages = knownReferenceIds is List
          ? [
              for (final id in knownReferenceIds.whereType<String>())
                {
                  'id': id,
                  'filename': savedReferences is List
                      ? savedReferences
                                .whereType<Map>()
                                .where((entry) => entry['id'] == id)
                                .map((entry) => entry['filename'] as String)
                                .firstOrNull ??
                            'Zapisana referencja'
                      : 'Zapisana referencja',
                },
            ]
          : savedReferences;
      final platforms = survey['platforms'];
      final languages = survey['languages'];
      final savedProjectType = survey['projectType'];
      setState(() {
        _projectType =
            const {
              'mobile_app',
              'desktop_app',
              'web_app',
            }.contains(savedProjectType)
            ? 'application'
            : _projectTypes.containsKey(savedProjectType)
            ? savedProjectType! as String
            : null;
        _monetizationChoice = _monetization.containsKey(survey['monetization'])
            ? survey['monetization']! as String
            : 'free';
        _selectedPlatforms
          ..clear()
          ..addAll(
            platforms is List ? platforms.whereType<String>() : const [],
          );
        _selectedLanguages
          ..clear()
          ..addAll(
            languages is List
                ? languages.whereType<String>()
                : const ['polish'],
          );
        final recoveredMode = knownGeneration?.documentMode ?? saved['mode'];
        _mode = _documentModes.containsKey(recoveredMode)
            ? recoveredMode! as String
            : 'basic';
        _step = saved['step'] is int ? (saved['step']! as int).clamp(0, 6) : 0;
        final questionnaireWorkflow = saved['questionnaireWorkflow'];
        if (questionnaireWorkflow is Map) {
          final workflow = Map<String, dynamic>.from(questionnaireWorkflow);
          _questionnairePath = workflow['path'] == 'edit' ? 'edit' : 'new';
          _existingProjectScope = workflow['scope'] == 'single'
              ? 'single'
              : 'whole';
          _showProjectModeChoice = workflow['showProjectModeChoice'] == true;
          _showExistingProjectScopeChoice =
              workflow['showExistingProjectScopeChoice'] == true;
          _uiMapSubstep = workflow['uiMapSubstep'] is int
              ? (workflow['uiMapSubstep']! as int).clamp(0, 2)
              : 0;
          _selectedUiParentScreenId =
              workflow['selectedUiParentScreenId'] is String
              ? workflow['selectedUiParentScreenId'] as String
              : null;
          _uiEditorFromTree = workflow['uiEditorFromTree'] == true;
          _uiScreens
            ..clear()
            ..addAll(
              workflow['uiScreens'] is List
                  ? (workflow['uiScreens']! as List).whereType<Map>().map(
                      Map<String, dynamic>.from,
                    )
                  : const [],
            );
          if (_questionnairePath == 'edit' &&
              _existingProjectScope == 'whole' &&
              workflow['stepOrderVersion'] != 2) {
            if (_step == 5) {
              _step = 4;
            } else if (_step == 4 &&
                _uiScreens.any((screen) => screen['parentScreenId'] == null)) {
              _step = 5;
            }
          }
          _selectedEditModules
            ..clear()
            ..addAll(
              workflow['selectedModules'] is List
                  ? (workflow['selectedModules']! as List).whereType<String>()
                  : const [],
            );
          _suggestedEditModules = workflow['suggestedModules'] is List
              ? (workflow['suggestedModules']! as List)
                    .whereType<String>()
                    .toList()
              : const [];
          _questionnaireSpentTokens = workflow['spentTokens'] is num
              ? workflow['spentTokens']! as num
              : 0;
          _singleFeatureName.text = workflow['singleFeatureName'] is String
              ? workflow['singleFeatureName']! as String
              : '';
          _singleFeatureGoal.text = workflow['singleFeatureGoal'] is String
              ? workflow['singleFeatureGoal']! as String
              : '';
          _singleFeatureUsers.text = workflow['singleFeatureUsers'] is String
              ? workflow['singleFeatureUsers']! as String
              : '';
          _singleFeatureBehavior.text =
              workflow['singleFeatureBehavior'] is String
              ? workflow['singleFeatureBehavior']! as String
              : '';
          _singleFeatureAcceptance.text =
              workflow['singleFeatureAcceptance'] is String
              ? workflow['singleFeatureAcceptance']! as String
              : '';
          _adaptiveQuestions = workflow['adaptiveQuestions'] is List
              ? (workflow['adaptiveQuestions'] as List)
                    .whereType<Map>()
                    .map(Map<String, dynamic>.from)
                    .toList()
              : [];
          _adaptiveQuestionSetId = workflow['adaptiveQuestionSetId'] is String
              ? workflow['adaptiveQuestionSetId'] as String
              : null;
          _adaptiveSurveyContext = workflow['adaptiveSurveyContext'] is String
              ? workflow['adaptiveSurveyContext'] as String
              : null;
        }
        _workflowBudgetTokens = recoveredGeneration != null
            ? recoveredBudgetTokens
            : saved['workflowBudgetTokens'] as int?;
        _estimatedTokens = recoveredGeneration != null
            ? null
            : saved['estimatedTokens'] as int?;
        _pendingRegenerateCategory =
            saved['generationRegenerateCategory'] as String?;
        _referenceImages
          ..clear()
          ..addAll(
            referenceImages is List
                ? referenceImages.whereType<Map>().map(
                    (entry) => Map<String, String>.from(entry),
                  )
                : const [],
          );
        _draftNotice = 'Przywrócono zapisaną wersję roboczą ankiety.';
      });
      final savedAdaptive = survey['adaptiveQuestions'];
      if ((knownGeneration != null || _adaptiveQuestionSetId == null) &&
          savedAdaptive is Map &&
          savedAdaptive['questionSetId'] is String &&
          savedAdaptive['questions'] is List) {
        final restored = <Map<String, dynamic>>[];
        for (final item
            in (savedAdaptive['questions'] as List).whereType<Map>()) {
          if (item['id'] is! String ||
              item['question'] is! String ||
              item['options'] is! List ||
              item['answer'] is! String) {
            throw const FormatException(
              'Zapisane pytania AI są nieprawidłowe.',
            );
          }
          final options = List<String>.from(item['options'] as List);
          final answer = item['answer'] as String;
          final index = options.indexOf(answer);
          restored.add({
            'id': item['id'],
            'question': item['question'],
            'options': options,
            'selection': index >= 0 ? index : 'custom',
            if (index < 0) 'customAnswer': answer,
          });
        }
        setState(() {
          _adaptiveQuestions = restored;
          _adaptiveQuestionSetId = savedAdaptive['questionSetId'] as String;
          _adaptiveSurveyContext = jsonEncode(_survey(includeAdaptive: false));
        });
      }
      final specificationId = knownGeneration != null
          ? knownGeneration.approvedSpecificationId ??
                knownGeneration.sourceAnalysisId
          : saved['approvedSpecificationId'];
      _resumeAnalysisId = knownGeneration != null
          ? knownGeneration.resumeAnalysisId
          : saved['resumeAnalysisId'];
      if (specificationId is String) {
        final response = await widget.api.request(
          '/workspace/analyses/$specificationId',
        );
        final analysis = response['analysis'];
        final result = analysis is Map<String, dynamic>
            ? analysis['result']
            : null;
        final draft = result is Map<String, dynamic>
            ? result['projectBriefDraft']
            : null;
        if (mounted &&
            analysis is Map<String, dynamic> &&
            analysis['projectId'] == widget.project.id &&
            analysis['status'] == 'COMPLETED' &&
            draft is Map<String, dynamic>) {
          setState(() {
            _approvedSpecificationId = specificationId;
            _draftSpecification = draft;
            _plannedArtworkCount = draft['totalArtworks'] is int
                ? draft['totalArtworks']! as int
                : null;
          });
        }
      }
      final analysisId = knownGeneration?.analysisId ?? saved['analysisId'];
      final stage =
          knownGeneration?.generationStage ?? saved['generationStage'];
      if (analysisId is String &&
          (stage == 'generate' || stage == 'specification') &&
          mounted) {
        setState(() {
          _busy = true;
          _activeAnalysisId = analysisId;
          _activeGenerationStage = stage! as String;
          _draftLoading = false;
        });
        unawaited(
          _watchGeneration(
            analysisId,
            stage! as String,
            showBudgetPrompt: false,
            resumeAnalysisId: _resumeAnalysisId,
          ),
        );
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _error = 'Nie udało się odczytać wersji roboczej: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _draftLoading = false);
    }
  }

  Future<bool> _saveDraft() async {
    if (_draftSaving) {
      _draftSavePending = true;
      return false;
    }
    if (_draftLoading) return false;
    setState(() => _draftSaving = true);
    try {
      final savedDraft = await widget.api.readProjectBriefDraft(
        widget.project.id,
      );
      final currentConversation = _generationConversation.toJson();
      final savedConversation = savedDraft?['assistantConversation'];
      final assistantConversation =
          _generationConversation.topics.length == 1 &&
              currentConversation['messages'] is List &&
              (currentConversation['messages']! as List).isEmpty &&
              savedConversation is Map
          ? savedConversation
          : currentConversation;
      await widget.api.saveProjectBriefDraft(widget.project.id, {
        'mode': _mode,
        'generationRequestKey': _requestId,
        'generationStartUnconfirmed': _startUnconfirmed,
        'generationRegenerateCategory': ?_pendingRegenerateCategory,
        'referenceImages': _referenceImages,
        'survey': _survey(),
        'questionnaireWorkflow': _questionnaireWorkflow(),
        'step': _step,
        'approvedSpecificationId': _approvedSpecificationId,
        'workflowBudgetTokens': ?_workflowBudgetTokens,
        'estimatedTokens': ?_estimatedTokens,
        'analysisId':
            _activeAnalysisId ?? _failedAnalysisId ?? _completedAnalysisId,
        'resumeAnalysisId': _resumeAnalysisId,
        'generationStage': _activeGenerationStage ?? _pendingGenerationStage,
        'assistantConversation': assistantConversation,
      });
      if (mounted) {
        setState(
          () => _draftNotice = 'Zapisano stan ankiety w projekcie. Możesz wrócić na innym urządzeniu.',
        );
      }
      return true;
    } on Exception catch (error) {
      if (mounted) {
        _handleSurveyError(error, 'Nie udało się zapisać ankiety');
      }
      return false;
    } finally {
      if (mounted) {
        setState(() => _draftSaving = false);
        if (_draftSavePending) {
          _draftSavePending = false;
          unawaited(_saveDraft());
        }
      }
    }
  }

  @override
  void dispose() {
    _uiImageTransform.dispose();
    _uiTreeTransform.dispose();
    widget.assistantConversation?.removeListener(_onAssistantProjectChanged);
    if (widget.assistantConversation == null) _generationConversation.dispose();
    _previewLayoutTimer?.cancel();
    _developerAiPoll?.cancel();
    _generationPreviewInline.dispose();
    for (final controller in [
      _customProjectType,
      _customPlatforms,
      _audience,
      _objective,
      _description,
      _features,
      _design,
      _customMonetization,
      _customLanguage,
      _integrations,
      _security,
      _accessibility,
      _performance,
      _technology,
      _metrics,
      _constraints,
      _surveyAiPrompt,
      _queuedEditMessage,
      _targetDate,
      _budget,
      _singleFeatureName,
      _singleFeatureGoal,
      _singleFeatureUsers,
      _singleFeatureBehavior,
      _singleFeatureAcceptance,
      _customEditModule,
      ..._specialistDetails.values,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _requiredText(String? value, String label, int minimum, int maximum) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'Uzupełnij pole: $label.';
    if (text.length < minimum) {
      return 'Pole $label musi mieć co najmniej $minimum znaków.';
    }
    if (text.length > maximum) {
      return 'Pole $label może mieć maksymalnie $maximum znaków.';
    }
    return null;
  }

  String? _optionalText(String? value, String label, int maximum) {
    if ((value?.trim().length ?? 0) > maximum) {
      return 'Pole $label może mieć maksymalnie $maximum znaków.';
    }
    return null;
  }

  String? _featuresError() {
    final rows = _features.text
        .split('\n')
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    if (rows.isEmpty) return 'Dodaj co najmniej jedną kluczową funkcję.';
    if (rows.any((item) => item.length < 3 || item.length > 4000)) {
      return 'Każda funkcja musi mieć od 3 do 4000 znaków.';
    }
    return null;
  }

  String? _dateError(String? value) {
    final date = value?.trim() ?? '';
    if (date.isEmpty) return null;
    final parsed = DateTime.tryParse(date);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
        parsed == null ||
        parsed.toIso8601String().substring(0, 10) != date) {
      return 'Użyj prawidłowej daty w formacie RRRR-MM-DD.';
    }
    return null;
  }

  Future<void> _pickTargetDate() async {
    final firstDate = DateTime(2000);
    final lastDate = DateTime(2100);
    final storedDate = DateTime.tryParse(_targetDate.text.trim());
    final initialDate =
        storedDate != null &&
            !storedDate.isBefore(firstDate) &&
            !storedDate.isAfter(lastDate)
        ? storedDate
        : DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (date == null || !mounted) return;
    _targetDate.text =
        '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
    setState(() => _fieldErrors.remove('targetDate'));
  }

  Widget _targetDateField() => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      key: _fieldKey('targetDate'),
      controller: _targetDate,
      enabled: !_readOnly,
      maxLength: 10,
      keyboardType: TextInputType.datetime,
      onChanged: (_) => setState(() => _fieldErrors.remove('targetDate')),
      decoration: InputDecoration(
        labelText: 'Docelowa data (opcjonalnie)',
        hintText: 'RRRR-MM-DD',
        filled: true,
        fillColor: Theme.of(context).colorScheme.surfaceContainerLow,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        suffixIcon: IconButton(
          tooltip: 'Wybierz datę z kalendarza',
          onPressed: _readOnly ? null : _pickTargetDate,
          icon: const Icon(Icons.calendar_month_outlined),
        ),
      ),
      validator: (value) => _fieldErrors['targetDate'] ?? _dateError(value),
    ),
  );

  Map<String, String> _specialistAnswers() {
    final answers = <String, String>{};
    for (final question in _currentSpecialistQuestions) {
      final value = _specialistDetails[question.key]?.text.trim() ?? '';
      if (value.isNotEmpty) answers[question.key] = value;
    }
    return answers;
  }

  Future<Uint8List> _referenceImageBytes(String fileId) =>
      _referenceImagePreviews.putIfAbsent(
        fileId,
        () => widget.api.downloadWorkspaceFile(fileId),
      );

  Widget _referenceImagePreview(Map<String, String> image) {
    final fileId = image['id'];
    return SizedBox(
      width: 180,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 110,
              child: fileId == null
                  ? const Center(
                      child: Icon(Icons.image_not_supported_outlined),
                    )
                  : FutureBuilder<Uint8List>(
                      future: _referenceImageBytes(fileId),
                      builder: (context, snapshot) {
                        final bytes = snapshot.data;
                        if (snapshot.hasError) {
                          return const Center(
                            child: Text(
                              'Nie udało się wczytać podglądu obrazu.',
                            ),
                          );
                        }
                        return bytes == null
                            ? const Center(
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Image.memory(
                                bytes,
                                key: ValueKey(
                                  'reference-image-preview-$fileId',
                                ),
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stackTrace) =>
                                    const Center(
                                      child: Text(
                                        'Nie można wyświetlić tego obrazu.',
                                      ),
                                    ),
                              );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 2, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      image['filename'] ?? 'Zdjęcie referencyjne',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Usuń zdjęcie z ankiety',
                    onPressed: _readOnly
                        ? null
                        : () => setState(() => _referenceImages.remove(image)),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickReferenceImages({
    String? uiParentScreenId,
    String? uiParentButtonId,
    String? uiScreenTitle,
  }) async {
    try {
      if (uiScreenTitle != null && _uiScreens.length >= 10) {
        throw const FormatException(
          'Mapa może zawierać maksymalnie 10 ekranów.',
        );
      }
      if (uiScreenTitle != null &&
          uiParentScreenId == null &&
          _uiScreens.any((screen) => screen['parentScreenId'] == null)) {
        throw const FormatException('Mapa ma już ekran początkowy.');
      }
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['png', 'jpg', 'jpeg'],
      );
      if (result.isEmpty) return;
      if (uiScreenTitle != null && result.length != 1) {
        throw const FormatException(
          'Wybierz jeden obraz dla pojedynczego ekranu.',
        );
      }
      for (final picked in result) {
        final bytes = await picked.readAsBytes();
        final png =
            bytes.length >= 8 &&
            bytes.take(8).join(',') == '137,80,78,71,13,10,26,10';
        final jpeg =
            bytes.length > 3 &&
            bytes[0] == 0xff &&
            bytes[1] == 0xd8 &&
            bytes[2] == 0xff;
        if (bytes.isEmpty ||
            bytes.length > 50 * 1024 * 1024 ||
            (!png && !jpeg)) {
          throw const ApiException(
            'PROJECT_BRIEF_REFERENCE_IMAGE_INVALID',
            'Każde zdjęcie musi być prawidłowym PNG/JPEG o rozmiarze do 50 MB.',
          );
        }
        final response = await widget.api.uploadProjectBriefReferenceImage(
          projectId: widget.project.id,
          filename: picked.name,
          bytes: bytes,
        );
        final file = response['file'];
        if (file is! Map<String, dynamic> || file['id'] is! String) {
          throw const ApiException(
            'INVALID_FILE_RESPONSE',
            'Serwer nie potwierdził zapisu zdjęcia referencyjnego.',
          );
        }
        if (!mounted) return;
        setState(() {
          _referenceImages.add({
            'id': file['id']! as String,
            'filename': picked.name,
          });
          if (uiScreenTitle != null) {
            _uiScreens.add({
              'id': _newProjectBriefRequestKey(),
              'parentScreenId': uiParentScreenId,
              'parentButtonId': uiParentButtonId,
              'title': uiScreenTitle,
              'imageId': file['id']! as String,
              'filename': picked.name,
              'buttons': <Map<String, dynamic>>[],
            });
          }
          _error = null;
        });
        if (uiScreenTitle != null) await _saveDraft();
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  void _nextStep() {
    if (_busy || (_step >= _lastQuestionnaireStep && !_canAdvanceUiMap)) {
      return;
    }
    if (_step == 0) {
      setState(() {
        _showProjectModeChoice = true;
        _error = null;
      });
      return;
    }
    if (!(_step == 4 &&
            _questionnairePath == 'edit' &&
            _existingProjectScope == 'whole' &&
            _uiMapSubstep == 1) &&
        !_validateVisibleFields()) {
      return;
    }
    if (_step == 4 &&
        _questionnairePath == 'edit' &&
        _existingProjectScope == 'whole') {
      if (_uiMapSubstep == 0 &&
          !_uiScreens.any((screen) => screen['parentScreenId'] == null)) {
        setState(() => _error = 'Wgraj obraz ekranu początkowego.');
        return;
      }
      if (_uiMapSubstep < 2) {
        setState(() {
          _uiMapSubstep += 1;
          _uiEditorFromTree = false;
          _selectedUiParentScreenId ??=
              _uiScreens
                      .where((screen) => screen['parentScreenId'] == null)
                      .firstOrNull?['id']
                  as String?;
          _error = null;
        });
        unawaited(_saveDraft());
        return;
      }
    }
    if (_step == 5 &&
        _questionnairePath == 'edit' &&
        _existingProjectScope == 'whole' &&
        _selectedEditModules.isEmpty) {
      setState(() => _error = 'Zaznacz co najmniej jeden moduł do realizacji.');
      return;
    }
    setState(() {
      _step += 1;
      _error = null;
    });
    unawaited(_saveDraft());
  }

  void _previousStep() {
    if (_busy) return;
    if (_showExistingProjectScopeChoice) {
      setState(() {
        _showExistingProjectScopeChoice = false;
        _showProjectModeChoice = true;
      });
      return;
    }
    if (_showProjectModeChoice) {
      setState(() => _showProjectModeChoice = false);
      return;
    }
    if (_step == 1 && _questionnairePath == 'edit') {
      setState(() {
        _showExistingProjectScopeChoice = true;
        _step = 0;
      });
      return;
    }
    if (_step == 5 &&
        _questionnairePath == 'edit' &&
        _existingProjectScope == 'whole') {
      setState(() {
        _step = 4;
        _uiMapSubstep =
            _uiScreens.any((screen) => screen['parentScreenId'] == null)
            ? 2
            : 0;
        _uiEditorFromTree = false;
        _error = null;
      });
      unawaited(_saveDraft());
      return;
    }
    if (_step == 4 &&
        _questionnairePath == 'edit' &&
        _existingProjectScope == 'whole') {
      if (_uiMapSubstep > 0) {
        setState(() {
          if (_uiMapSubstep == 1 && _uiEditorFromTree) {
            _uiMapSubstep = 2;
            _uiEditorFromTree = false;
          } else {
            _uiMapSubstep -= 1;
          }
          _error = null;
        });
        unawaited(_saveDraft());
      } else {
        setState(() {
          _step = 3;
          _error = null;
        });
      }
      return;
    }
    if (_step <= 0) return;
    setState(() {
      _step -= 1;
      _error = null;
    });
  }

  void _startNewProjectQuestionnaire() {
    setState(() {
      _questionnairePath = 'new';
      _showProjectModeChoice = false;
      _showExistingProjectScopeChoice = false;
      _step = 1;
      _error = null;
    });
    unawaited(_saveDraft());
  }

  void _chooseExistingProjectScope(String scope) {
    setState(() {
      _questionnairePath = 'edit';
      _existingProjectScope = scope;
      _showProjectModeChoice = false;
      _showExistingProjectScopeChoice = false;
      _step = 1;
      _error = null;
    });
    unawaited(_saveDraft());
  }

  Widget _projectModeChoiceStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Co chcesz przygotować?',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 8),
      const Text(
        'Wybierz ścieżkę ankiety. Dokumentacja zostanie wygenerowana dopiero po jej wypełnieniu.',
      ),
      const SizedBox(height: 20),
      LayoutBuilder(
        builder: (context, constraints) {
          final cards = [
            _questionnaireChoiceCard(
              key: const ValueKey('questionnaire-create-new-project'),
              icon: Icons.add_box_outlined,
              title: 'Stwórz nowy projekt',
              detail: 'Przejdź do obecnej ankiety opisującej nowy produkt od podstaw.',
              onTap: _readOnly ? null : _startNewProjectQuestionnaire,
            ),
            _questionnaireChoiceCard(
              key: const ValueKey('questionnaire-edit-existing-project'),
              icon: Icons.edit_note,
              title: 'Edytuj istniejący projekt',
              detail:
                  'Opisz zmiany dla całego projektu albo tylko jednej funkcji.',
              onTap: _readOnly
                  ? null
                  : () => setState(() {
                      _showProjectModeChoice = false;
                      _showExistingProjectScopeChoice = true;
                    }),
            ),
          ];
          if (constraints.maxWidth < 620) {
            return Column(
              children: [
                for (final card in cards) ...[
                  SizedBox(width: double.infinity, child: card),
                  const SizedBox(height: 12),
                ],
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var index = 0; index < cards.length; index++) ...[
                if (index > 0) const SizedBox(width: 16),
                Expanded(child: cards[index]),
              ],
            ],
          );
        },
      ),
    ],
  );

  Widget _questionnaireChoiceCard({
    required Key key,
    required IconData icon,
    required String title,
    required String detail,
    required VoidCallback? onTap,
  }) => Card(
    key: key,
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 40, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(detail),
          ],
        ),
      ),
    ),
  );

  Widget _existingProjectScopeChoiceStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Jaki zakres chcesz zmienić?',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 8),
      const Text(
        'Wybierz cały projekt albo uproszczoną ankietę dla pojedynczej funkcji.',
      ),
      const SizedBox(height: 20),
      LayoutBuilder(
        builder: (context, constraints) {
          final cards = [
            _questionnaireChoiceCard(
              key: const ValueKey('questionnaire-edit-whole-project'),
              icon: Icons.account_tree_outlined,
              title: 'Cały projekt',
              detail: 'Opisz projekt, dodaj mapę ekranów i wybierz moduły do realizacji.',
              onTap: _readOnly
                  ? null
                  : () => _chooseExistingProjectScope('whole'),
            ),
            _questionnaireChoiceCard(
              key: const ValueKey('questionnaire-edit-single-feature'),
              icon: Icons.tune,
              title: 'Pojedyncza funkcja lub zmiana',
              detail: 'Bez wgrywania wszystkich ekranów: opisz potrzebę, zachowanie i kryteria akceptacji.',
              onTap: _readOnly
                  ? null
                  : () => _chooseExistingProjectScope('single'),
            ),
          ];
          if (constraints.maxWidth < 620) {
            return Column(
              children: [
                for (final card in cards) ...[
                  SizedBox(width: double.infinity, child: card),
                  const SizedBox(height: 12),
                ],
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var index = 0; index < cards.length; index++) ...[
                if (index > 0) const SizedBox(width: 16),
                Expanded(child: cards[index]),
              ],
            ],
          );
        },
      ),
    ],
  );

  Widget _questionnaireTokenCounter() {
    final total = _questionnaireSpentTokens + _spentTokens;
    return Card(
      key: const ValueKey('questionnaire-ai-token-usage'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            const Icon(Icons.toll_outlined),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Zużyto w ankiecie i generowaniu: ${total.toStringAsFixed(2).replaceFirst('.', ',')} tokenów AI',
              ),
            ),
            IconButton(
              tooltip: 'Odśwież saldo tokenów',
              onPressed: _walletLoading ? null : _loadWallet,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
      ),
    );
  }

  Widget _singleFeatureQuestionnaire() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Ankieta pojedynczej zmiany',
        style: TextStyle(fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 8),
      Text(
        'Projekt: ${widget.project.name}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      _editTextField(
        _singleFeatureName,
        'Co chcesz dodać lub zmienić? *',
        minimum: 3,
        maximum: 200,
        hint: 'Np. rejestracja użytkownika',
      ),
      _editTextField(
        _singleFeatureGoal,
        'Jaki problem ma rozwiązać ta zmiana? *',
        minimum: 10,
        maximum: 2000,
        lines: 3,
      ),
      _editTextField(
        _singleFeatureUsers,
        'Kto będzie z niej korzystać? *',
        minimum: 3,
        maximum: 2000,
        lines: 2,
      ),
      _editTextField(
        _singleFeatureBehavior,
        'Jak ma działać krok po kroku? *',
        minimum: 10,
        maximum: 4000,
        lines: 4,
      ),
      _editTextField(
        _singleFeatureAcceptance,
        'Po czym poznamy, że jest gotowa? *',
        minimum: 5,
        maximum: 3000,
        lines: 3,
        hint: 'Wypisz widoczne efekty i ważne przypadki brzegowe.',
      ),
      _questionnaireTokenCounter(),
    ],
  );

  Widget _editTextField(
    TextEditingController controller,
    String label, {
    required int minimum,
    required int maximum,
    int lines = 1,
    String? hint,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      key: ValueKey('edit-question-${label.hashCode}'),
      controller: controller,
      enabled: !_readOnly,
      minLines: lines,
      maxLines: lines == 1 ? 1 : lines + 2,
      maxLength: maximum,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        border: const OutlineInputBorder(),
      ),
      validator: (value) => _requiredText(value, label, minimum, maximum),
    ),
  );

  Widget _editModulesStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Wybierz funkcje i moduły do realizacji',
        style: TextStyle(fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 8),
      const Text(
        'AI przygotuje propozycję na podstawie ankiety. Możesz ją zmienić, dodać własne pozycje albo odznaczyć zbędne.',
      ),
      _questionnaireTokenCounter(),
      const SizedBox(height: 8),
      FilledButton.icon(
        key: const ValueKey('suggest-existing-project-modules'),
        onPressed: _readOnly || _moduleSuggestionLoading
            ? null
            : _suggestEditModules,
        icon: _moduleSuggestionLoading
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.auto_awesome),
        label: Text(
          _moduleSuggestionLoading
              ? 'Analizowanie ankiety…'
              : 'Utwórz listę modułów przez AI',
        ),
      ),
      if (_moduleSuggestionError.isNotEmpty)
        Text(
          _moduleSuggestionError,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      for (final module in _suggestedEditModules)
        CheckboxListTile(
          key: ValueKey('edit-module-$module'),
          value: _selectedEditModules.contains(module),
          title: Text(module),
          controlAffinity: ListTileControlAffinity.leading,
          onChanged: _readOnly
              ? null
              : (checked) => setState(() {
                  if (checked == true) {
                    _selectedEditModules.add(module);
                  } else {
                    _selectedEditModules.remove(module);
                  }
                }),
        ),
      if (_suggestedEditModules.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text('Wygeneruj propozycję AI lub dodaj własny moduł.'),
        ),
      TextField(
        key: const ValueKey('custom-edit-module'),
        controller: _customEditModule,
        enabled: !_readOnly,
        maxLength: 500,
        decoration: const InputDecoration(
          labelText: 'Dodaj własny moduł',
          border: OutlineInputBorder(),
        ),
      ),
      OutlinedButton.icon(
        onPressed: _readOnly ? null : _addCustomEditModule,
        icon: const Icon(Icons.add),
        label: const Text('Dodaj moduł do listy'),
      ),
      for (final module in _selectedEditModules.toList())
        if (!_suggestedEditModules.contains(module))
          CheckboxListTile(
            value: true,
            title: Text(module),
            controlAffinity: ListTileControlAffinity.leading,
            onChanged: _readOnly
                ? null
                : (_) => setState(() => _selectedEditModules.remove(module)),
          ),
    ],
  );

  void _addCustomEditModule() {
    final module = _customEditModule.text.trim();
    if (module.length < 3) {
      setState(() => _moduleSuggestionError = 'Wpisz nazwę modułu.');
      return;
    }
    setState(() {
      _suggestedEditModules = [..._suggestedEditModules, module];
      _selectedEditModules.add(module);
      _customEditModule.clear();
      _moduleSuggestionError = '';
    });
    unawaited(_saveDraft());
  }

  Future<String?> _promptForUiText({
    required String title,
    required String label,
    String initialValue = '',
  }) => showDialog<String>(
    context: context,
    builder: (_) =>
        _UiTextDialog(title: title, label: label, initialValue: initialValue),
  );

  Future<void> _addUiButton(Map<String, dynamic> screen, Rect bounds) async {
    final existingButtons = (screen['buttons'] as List? ?? const []).length;
    if (existingButtons >= 5) {
      setState(
        () => _error =
            'Na jednym ekranie można oznaczyć maksymalnie 5 przycisków.',
      );
      return;
    }
    final label = await _promptForUiText(
      title: 'Oznacz element interaktywny',
      label: 'Nazwa przycisku lub elementu',
    );
    if (!mounted || label == null) return;
    setState(() {
      final buttons = screen['buttons'] is List
          ? List<Map<String, dynamic>>.from(
              (screen['buttons']! as List).whereType<Map>(),
            )
          : <Map<String, dynamic>>[];
      buttons.add({
        'id': _newProjectBriefRequestKey(),
        'label': label,
        'x': bounds.left / 360,
        'y': bounds.top / 220,
        'width': bounds.width / 360,
        'height': bounds.height / 220,
      });
      screen['buttons'] = buttons;
    });
    await _saveDraft();
  }

  Future<void> _renameUiScreen(Map<String, dynamic> screen) async {
    final name = await _promptForUiText(
      title: 'Edytuj ekran',
      label: 'Nazwa ekranu',
      initialValue: screen['title'] is String ? screen['title']! as String : '',
    );
    if (!mounted || name == null) return;
    setState(() => screen['title'] = name);
    await _saveDraft();
  }

  Future<void> _renameUiButton(
    Map<String, dynamic> screen,
    Map<String, dynamic> button,
  ) async {
    final label = await _promptForUiText(
      title: 'Edytuj znacznik',
      label: 'Nazwa przycisku',
      initialValue: button['label'] is String ? button['label']! as String : '',
    );
    if (!mounted || label == null) return;
    setState(() {
      final buttons = List<Map<String, dynamic>>.from(
        (screen['buttons'] as List).whereType<Map>(),
      );
      final index = buttons.indexWhere((item) => item['id'] == button['id']);
      if (index >= 0) buttons[index] = {...buttons[index], 'label': label};
      screen['buttons'] = buttons;
    });
    await _saveDraft();
  }

  Future<void> _removeUiScreen(String screenId) async {
    final descendants = _uiScreens
        .where((screen) => screen['parentScreenId'] == screenId)
        .map((screen) => screen['id'])
        .whereType<String>()
        .toList();
    for (final childId in descendants) {
      await _removeUiScreen(childId);
    }
    if (!mounted) return;
    final removed = _uiScreens
        .where((screen) => screen['id'] == screenId)
        .firstOrNull;
    setState(() {
      _uiScreens.removeWhere((screen) => screen['id'] == screenId);
      if (removed?['imageId'] is String) {
        final id = removed!['imageId'] as String;
        if (!_uiScreens.any((screen) => screen['imageId'] == id)) {
          _referenceImages.removeWhere((image) => image['id'] == id);
        }
      }
    });
    await _saveDraft();
  }

  Future<void> _removeUiButton(
    Map<String, dynamic> screen,
    Map<String, dynamic> button,
  ) async {
    final screenId = screen['id'] as String;
    final buttonId = button['id'] as String;
    final children = _uiScreens
        .where(
          (item) =>
              item['parentScreenId'] == screenId &&
              item['parentButtonId'] == buttonId,
        )
        .map((item) => item['id'])
        .whereType<String>()
        .toList();
    for (final childId in children) {
      await _removeUiScreen(childId);
    }
    if (!mounted) return;
    setState(() {
      final buttons = List<Map<String, dynamic>>.from(
        (screen['buttons'] as List).whereType<Map>(),
      )..removeWhere((item) => item['id'] == buttonId);
      screen['buttons'] = buttons;
    });
    await _saveDraft();
  }

  List<String> _uiAncestorImageIds(String screenId) {
    final result = <String>[];
    var current = _uiScreens
        .where((screen) => screen['id'] == screenId)
        .firstOrNull;
    final visited = <String>{};
    while (current != null) {
      final id = current['id'];
      if (id is! String || !visited.add(id)) break;
      if (current['imageId'] is String) {
        result.add(current['imageId']! as String);
      }
      final parentId = current['parentScreenId'];
      current = parentId is String
          ? _uiScreens.where((screen) => screen['id'] == parentId).firstOrNull
          : null;
    }
    return result.take(3).toList().reversed.toList();
  }

  Future<void> _generateUiScreen(
    Map<String, dynamic> parent,
    Map<String, dynamic> button,
  ) async {
    if (_uiScreens.length >= 10) {
      setState(() => _error = 'Mapa może zawierać maksymalnie 10 ekranów.');
      return;
    }
    final ancestors = _uiAncestorImageIds(parent['id'] as String);
    if (ancestors.isEmpty) {
      setState(() => _error = 'Brakuje obrazu ekranu kontekstowego.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await widget.api.generateProjectBriefUiScreen(
        projectId: widget.project.id,
        requestKey: _newProjectBriefRequestKey(),
        prompt:
            'Zaprojektuj ekran lub zakładkę, do której prowadzi przycisk '
            '„${_shortUiText(button['label'], 1000, 'Przycisk')}” na ekranie '
            '„${_shortUiText(parent['title'], 1000, 'Ekran')}”. '
            'Samodzielnie ustal zawartość na podstawie nazwy, kontekstu projektu '
            'i poprzedniego obrazu. Zachowaj spójny styl.',
        survey: _survey(),
        referenceImageIds: ancestors,
        onTokenQuote: widget.api.confirmTokenQuote,
      );
      final image = response['image'];
      final chargedTokens = response['chargedTokens'];
      if (image is! Map ||
          image['id'] is! String ||
          image['filename'] is! String ||
          chargedTokens is! num ||
          chargedTokens < 0) {
        throw const FormatException(
          'Serwer nie potwierdził wygenerowania ekranu i rozliczenia tokenów.',
        );
      }
      if (!mounted) return;
      setState(() {
        _referenceImages.add({
          'id': image['id']! as String,
          'filename': image['filename']! as String,
        });
        _uiScreens.add({
          'id': _newProjectBriefRequestKey(),
          'parentScreenId': parent['id'],
          'parentButtonId': button['id'],
          'title': button['label'],
          'imageId': image['id'],
          'filename': image['filename'],
          'buttons': <Map<String, dynamic>>[],
        });
        _questionnaireSpentTokens += chargedTokens;
        _referenceImagePreviews.remove(image['id']);
      });
      await _saveDraft();
      await _loadWallet();
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się wygenerować ekranu: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editUiScreenWithAi(Map<String, dynamic> screen) async {
    final prompt = await _promptForUiText(
      title: 'Edytuj ekran przez AI',
      label: 'Jak zmienić ekran „${screen['title']}”?',
    );
    if (!mounted || prompt == null || prompt.length < 10) return;
    final imageIds = _uiAncestorImageIds(screen['id'] as String);
    if (imageIds.isEmpty) {
      setState(() => _error = 'Brakuje obrazu ekranu kontekstowego.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await widget.api.generateProjectBriefUiScreen(
        projectId: widget.project.id,
        requestKey: _newProjectBriefRequestKey(),
        prompt:
            'Edytuj istniejący ekran „${screen['title']}”. Zachowaj jego podstawowy układ i styl, wprowadź wyłącznie tę zmianę: $prompt',
        survey: _survey(),
        referenceImageIds: imageIds,
        onTokenQuote: widget.api.confirmTokenQuote,
      );
      final image = response['image'];
      final chargedTokens = response['chargedTokens'];
      if (image is! Map ||
          image['id'] is! String ||
          image['filename'] is! String ||
          chargedTokens is! num ||
          chargedTokens < 0) {
        throw const FormatException(
          'Serwer nie potwierdził edycji ekranu i rozliczenia tokenów.',
        );
      }
      if (!mounted) return;
      final previousImageId = screen['imageId'];
      setState(() {
        screen['imageId'] = image['id'];
        screen['filename'] = image['filename'];
        _referenceImages.add({
          'id': image['id']! as String,
          'filename': image['filename']! as String,
        });
        if (previousImageId is String &&
            !_uiScreens.any(
              (item) =>
                  item['id'] != screen['id'] &&
                  item['imageId'] == previousImageId,
            )) {
          _referenceImages.removeWhere((item) => item['id'] == previousImageId);
        }
        _questionnaireSpentTokens += chargedTokens;
      });
      await _saveDraft();
      await _loadWallet();
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się edytować ekranu: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _replaceUiScreenImage(Map<String, dynamic> screen) async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['png', 'jpg', 'jpeg'],
      );
      if (result.isEmpty) return;
      if (result.length != 1) {
        throw const FormatException('Wybierz jeden obraz ekranu.');
      }
      final picked = result.single;
      final bytes = await picked.readAsBytes();
      final png =
          bytes.length >= 8 &&
          bytes.take(8).join(',') == '137,80,78,71,13,10,26,10';
      final jpeg =
          bytes.length > 3 &&
          bytes[0] == 0xff &&
          bytes[1] == 0xd8 &&
          bytes[2] == 0xff;
      if (bytes.isEmpty || bytes.length > 50 * 1024 * 1024 || (!png && !jpeg)) {
        throw const ApiException(
          'PROJECT_BRIEF_REFERENCE_IMAGE_INVALID',
          'Wybierz prawidłowy obraz PNG/JPEG o rozmiarze do 50 MB.',
        );
      }
      final response = await widget.api.uploadProjectBriefReferenceImage(
        projectId: widget.project.id,
        filename: picked.name,
        bytes: bytes,
      );
      final file = response['file'];
      if (file is! Map<String, dynamic> || file['id'] is! String) {
        throw const ApiException(
          'INVALID_FILE_RESPONSE',
          'Serwer nie potwierdził zapisu nowego obrazu ekranu.',
        );
      }
      if (!mounted) return;
      final previousImageId = screen['imageId'];
      setState(() {
        screen['imageId'] = file['id'];
        screen['filename'] = picked.name;
        _referenceImages.add({
          'id': file['id']! as String,
          'filename': picked.name,
        });
        if (previousImageId is String &&
            !_uiScreens.any(
              (item) =>
                  item['id'] != screen['id'] &&
                  item['imageId'] == previousImageId,
            )) {
          _referenceImages.removeWhere((item) => item['id'] == previousImageId);
        }
      });
      await _saveDraft();
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się podmienić obrazu: $error');
      }
    }
  }

  Rect _uiButtonBounds(Map button, Rect imageRect) {
    final left = (((button['x'] as num?)?.toDouble() ?? 0.5) * 360).clamp(
      imageRect.left,
      imageRect.right - 1,
    );
    final top = (((button['y'] as num?)?.toDouble() ?? 0.5) * 220).clamp(
      imageRect.top,
      imageRect.bottom - 1,
    );
    final width = (((button['width'] as num?)?.toDouble() ?? 0.1) * 360).clamp(
      1.0,
      imageRect.right - left,
    );
    final height = (((button['height'] as num?)?.toDouble() ?? 0.08) * 220)
        .clamp(1.0, imageRect.bottom - top);
    return Rect.fromLTWH(left, top, width, height);
  }

  void _updateUiButtonBounds(
    Map<String, dynamic> screen,
    Map button,
    Rect bounds,
  ) {
    final buttons = List<Map<String, dynamic>>.from(
      (screen['buttons'] as List).whereType<Map>(),
    );
    final index = buttons.indexWhere((item) => item['id'] == button['id']);
    if (index < 0) return;
    setState(() {
      buttons[index] = {
        ...buttons[index],
        'x': bounds.left / 360,
        'y': bounds.top / 220,
        'width': bounds.width / 360,
        'height': bounds.height / 220,
      };
      screen['buttons'] = buttons;
    });
  }

  Map _currentUiButton(Map<String, dynamic> screen, Map button) =>
      (screen['buttons'] as List).whereType<Map>().firstWhere(
        (item) => item['id'] == button['id'],
        orElse: () => button,
      );

  void _zoomUiImage(double factor) {
    final current = _uiImageTransform.value;
    final oldScale = current.getMaxScaleOnAxis();
    final scale = (oldScale * factor).clamp(1.0, 5.0);
    final box = _uiImageViewport.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    final center = box.size.center(Offset.zero);
    final translation = current.getTranslation();
    final ratio = scale / oldScale;
    _uiImageTransform.value = Matrix4.identity()
      ..translateByDouble(
        center.dx - (center.dx - translation.x) * ratio,
        center.dy - (center.dy - translation.y) * ratio,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  Widget _uiScreenImage(
    Map<String, dynamic> screen, {
    bool markButtons = false,
  }) {
    final imageId = screen['imageId'];
    if (imageId is! String) {
      return const SizedBox(
        height: 180,
        child: Center(child: Text('Brak obrazu ekranu.')),
      );
    }
    return FutureBuilder<(Uint8List, Size)>(
      future: _uiImageData.putIfAbsent(imageId, () async {
        final bytes = await _referenceImageBytes(imageId);
        final image = await decodeImageFromList(bytes);
        final size = Size(image.width.toDouble(), image.height.toDouble());
        image.dispose();
        return (bytes, size);
      }),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const SizedBox(
            height: 180,
            child: Center(child: Text('Nie udało się wczytać obrazu.')),
          );
        }
        final image = snapshot.data;
        if (image == null) {
          return const SizedBox(
            height: 180,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final bytes = image.$1;
        final fitted = applyBoxFit(
          BoxFit.contain,
          image.$2,
          const Size(360, 220),
        );
        final imageRect = Alignment.center.inscribe(
          fitted.destination,
          const Rect.fromLTWH(0, 0, 360, 220),
        );
        return FittedBox(
          fit: BoxFit.contain,
          child: GestureDetector(
            dragStartBehavior: DragStartBehavior.down,
            onPanStart: markButtons && !_readOnly && !_uiPanView
                ? (details) {
                    if (!imageRect.contains(details.localPosition)) return;
                    setState(() {
                      _uiDrawStart = details.localPosition;
                      _uiDrawEnd = details.localPosition;
                      _error = null;
                    });
                  }
                : null,
            onPanUpdate: markButtons && !_readOnly && !_uiPanView
                ? (details) {
                    if (_uiDrawStart == null) return;
                    setState(
                      () => _uiDrawEnd = Offset(
                        details.localPosition.dx.clamp(
                          imageRect.left,
                          imageRect.right,
                        ),
                        details.localPosition.dy.clamp(
                          imageRect.top,
                          imageRect.bottom,
                        ),
                      ),
                    );
                  }
                : null,
            onPanEnd: markButtons && !_readOnly && !_uiPanView
                ? (_) {
                    final start = _uiDrawStart;
                    final end = _uiDrawEnd;
                    setState(() {
                      _uiDrawStart = null;
                      _uiDrawEnd = null;
                    });
                    if (start == null || end == null) return;
                    final rect = Rect.fromPoints(start, end);
                    if (rect.width < 3 || rect.height < 3) {
                      setState(
                        () => _error =
                            'Przeciągnij, aby zaznaczyć obszar przycisku.',
                      );
                      return;
                    }
                    unawaited(_addUiButton(screen, rect));
                  }
                : null,
            onPanCancel: markButtons && !_readOnly && !_uiPanView
                ? () => setState(() {
                    _uiDrawStart = null;
                    _uiDrawEnd = null;
                  })
                : null,
            child: SizedBox(
              key: ValueKey('ui-map-image-$imageId'),
              width: 360,
              height: 220,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(bytes, fit: BoxFit.contain),
                  for (final button
                      in (screen['buttons'] as List? ?? const [])
                          .whereType<Map>())
                    Positioned.fromRect(
                      rect: _uiButtonBounds(button, imageRect),
                      child: GestureDetector(
                        key: ValueKey('ui-marker-${button['id']}'),
                        behavior: HitTestBehavior.opaque,
                        onPanUpdate: !markButtons || _readOnly || _uiPanView
                            ? null
                            : (details) {
                                final rect = _uiButtonBounds(
                                  _currentUiButton(screen, button),
                                  imageRect,
                                );
                                final left = (rect.left + details.delta.dx)
                                    .clamp(
                                      imageRect.left,
                                      imageRect.right - rect.width,
                                    );
                                final top = (rect.top + details.delta.dy).clamp(
                                  imageRect.top,
                                  imageRect.bottom - rect.height,
                                );
                                _updateUiButtonBounds(
                                  screen,
                                  button,
                                  Rect.fromLTWH(
                                    left,
                                    top,
                                    rect.width,
                                    rect.height,
                                  ),
                                );
                              },
                        onPanEnd: !markButtons || _readOnly || _uiPanView
                            ? null
                            : (_) => unawaited(_saveDraft()),
                        onTap: !markButtons || _readOnly || _uiPanView
                            ? null
                            : () => _renameUiButton(
                                screen,
                                Map<String, dynamic>.from(button),
                              ),
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.transparent,
                            border: Border.all(
                              color: Colors.cyanAccent,
                              width: 1.5,
                            ),
                          ),
                          child: markButtons && !_readOnly && !_uiPanView
                              ? Align(
                                  alignment: Alignment.bottomRight,
                                  child: GestureDetector(
                                    key: ValueKey(
                                      'ui-marker-resize-${button['id']}',
                                    ),
                                    behavior: HitTestBehavior.opaque,
                                    onPanUpdate: (details) {
                                      final rect = _uiButtonBounds(
                                        _currentUiButton(screen, button),
                                        imageRect,
                                      );
                                      final right =
                                          (rect.right + details.delta.dx).clamp(
                                            rect.left + 1,
                                            imageRect.right,
                                          );
                                      final bottom =
                                          (rect.bottom + details.delta.dy)
                                              .clamp(
                                                rect.top + 1,
                                                imageRect.bottom,
                                              );
                                      _updateUiButtonBounds(
                                        screen,
                                        button,
                                        Rect.fromLTRB(
                                          rect.left,
                                          rect.top,
                                          right,
                                          bottom,
                                        ),
                                      );
                                    },
                                    onPanEnd: (_) => unawaited(_saveDraft()),
                                    child: const SizedBox(
                                      width: 10,
                                      height: 10,
                                      child: ColoredBox(
                                        color: Colors.cyanAccent,
                                      ),
                                    ),
                                  ),
                                )
                              : null,
                        ),
                      ),
                    ),
                  if (markButtons && _uiDrawStart != null && _uiDrawEnd != null)
                    Positioned.fromRect(
                      rect: Rect.fromPoints(_uiDrawStart!, _uiDrawEnd!),
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Colors.cyanAccent,
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _uiScreenCard(Map<String, dynamic> screen) {
    final id = screen['id'] as String;
    final title = screen['title'] is String
        ? screen['title']! as String
        : 'Ekran projektu';
    return Card(
      key: ValueKey('ui-screen-$id'),
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.image_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Edytuj nazwę ekranu',
                  onPressed: _readOnly ? null : () => _renameUiScreen(screen),
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  tooltip: 'Edytuj obraz ekranu przez AI',
                  onPressed: _readOnly
                      ? null
                      : () => _editUiScreenWithAi(screen),
                  icon: const Icon(Icons.auto_awesome),
                ),
                IconButton(
                  tooltip: 'Usuń ekran i jego gałęzie',
                  onPressed: _readOnly ? null : () => _removeUiScreen(id),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _uiScreenImage(screen),
            OutlinedButton.icon(
              onPressed: _readOnly ? null : () => _replaceUiScreenImage(screen),
              icon: const Icon(Icons.image_search_outlined),
              label: const Text('Wgraj inny obraz'),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item
                    in (screen['buttons'] as List? ?? const [])
                        .whereType<Map>())
                  InputChip(
                    avatar: const Icon(Icons.ads_click, size: 18),
                    label: Text(
                      item['label'] is String
                          ? item['label']! as String
                          : 'Przycisk',
                    ),
                    onPressed: _readOnly
                        ? null
                        : () => _renameUiButton(
                            screen,
                            Map<String, dynamic>.from(item),
                          ),
                    onDeleted: _readOnly
                        ? null
                        : () => _removeUiButton(
                            screen,
                            Map<String, dynamic>.from(item),
                          ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _uiMapStep() {
    final roots = _uiScreens
        .where((screen) => screen['parentScreenId'] == null)
        .toList();
    final mapInstructions = switch (_uiMapSubstep) {
      0 => 'Krok 1 z 3 · Wgraj obraz ekranu początkowego, np. logowania lub wyboru postaci.',
      1 => 'Krok 2 z 3 · Przeciągnij na obrazie, aby zaznaczyć przyciski.',
      _ => 'Krok 3 z 3 · Rozwiń drzewo ekranów i dodawaj obrazy po każdym przycisku.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(mapInstructions, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        _questionnaireTokenCounter(),
        if (_uiMapSubstep == 0) ...[
          const Text(
            'Każdy obraz jest edytowalnym ekranem. PNG/JPEG do 50 MB.',
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('upload-ui-root-screen'),
            onPressed: _readOnly
                ? null
                : () => _pickReferenceImages(uiScreenTitle: 'Ekran początkowy'),
            icon: const Icon(Icons.upload_file),
            label: const Text('Wgraj obraz ekranu początkowego'),
          ),
          for (final root in roots) _uiScreenCard(root),
        ] else ...[
          if (roots.isEmpty)
            const Text('Mapa nie ma jeszcze obrazu początkowego.')
          else
            SizedBox(
              height: 520,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final layout = _UiTreeLayout(_uiScreens, roots);
                  final bounds = Size(layout.width, layout.height);
                  if (_uiTreeFittedSize != bounds) {
                    _uiTreeFittedSize = bounds;
                    final scale = min(
                      1.0,
                      min(
                        constraints.maxWidth / bounds.width,
                        constraints.maxHeight / bounds.height,
                      ),
                    ).clamp(0.1, 1.0);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted || _uiTreeFittedSize != bounds) return;
                      _uiTreeTransform.value = Matrix4.identity()
                        ..translateByDouble(
                          (constraints.maxWidth - bounds.width * scale) / 2,
                          (constraints.maxHeight - bounds.height * scale) / 2,
                          0,
                          1,
                        )
                        ..scaleByDouble(scale, scale, 1, 1);
                    });
                  }
                  return InteractiveViewer(
                    key: const ValueKey('project-ui-map-canvas'),
                    transformationController: _uiTreeTransform,
                    constrained: false,
                    minScale: 0.1,
                    maxScale: 2.5,
                    boundaryMargin: const EdgeInsets.all(80),
                    child: _uiScreenTree(layout),
                  );
                },
              ),
            ),
        ],
      ],
    );
  }

  Widget _uiMapEditor() {
    final screen =
        _uiScreens
            .where((item) => item['id'] == _selectedUiParentScreenId)
            .firstOrNull ??
        _uiScreens.firstOrNull;
    if (screen == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Oznaczanie przycisków')),
        body: Center(
          child: TextButton(
            onPressed: _previousStep,
            child: const Text('Wróć i dodaj ekran'),
          ),
        ),
      );
    }
    return Scaffold(
      key: const ValueKey('ui-map-fullscreen-editor'),
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Wstecz',
          onPressed: _previousStep,
          icon: const Icon(Icons.arrow_back),
        ),
        title: const Text('Oznacz przyciski na obrazie'),
        actions: [
          TextButton.icon(
            key: const ValueKey('ui-map-editor-next'),
            onPressed: _nextStep,
            icon: const Icon(Icons.arrow_forward),
            label: const Text('Przejdź dalej'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: DropdownButtonFormField<String>(
                key: const ValueKey('ui-map-screen-selector'),
                initialValue: screen['id'] as String,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Ekran'),
                items: [
                  for (final item in _uiScreens)
                    DropdownMenuItem(
                      value: item['id'] as String,
                      child: Text(
                        item['title'] as String,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  setState(() {
                    _selectedUiParentScreenId = value;
                    _uiImageTransform.value = Matrix4.identity();
                    _uiDrawStart = null;
                    _uiDrawEnd = null;
                  });
                  unawaited(_saveDraft());
                },
              ),
            ),
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text(
                'Przeciągnij na obrazie, aby zaznaczyć obszar. Przeciągnij znacznik, aby go przesunąć, lub jego prawy dolny róg, aby zmienić rozmiar.',
              ),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                IconButton(
                  key: const ValueKey('ui-image-zoom-out'),
                  tooltip: 'Pomniejsz obraz',
                  onPressed: () => _zoomUiImage(1 / 1.25),
                  icon: const Icon(Icons.zoom_out),
                ),
                IconButton(
                  key: const ValueKey('ui-image-zoom-in'),
                  tooltip: 'Powiększ obraz',
                  onPressed: () => _zoomUiImage(1.25),
                  icon: const Icon(Icons.zoom_in),
                ),
                IconButton(
                  tooltip: 'Dopasuj obraz',
                  onPressed: () => _uiImageTransform.value = Matrix4.identity(),
                  icon: const Icon(Icons.fit_screen),
                ),
                FilterChip(
                  key: const ValueKey('ui-image-pan-mode'),
                  label: const Text('Przesuwaj widok'),
                  selected: _uiPanView,
                  onSelected: (value) => setState(() => _uiPanView = value),
                ),
              ],
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: SizedBox.expand(
                  key: _uiImageViewport,
                  child: InteractiveViewer(
                    transformationController: _uiImageTransform,
                    minScale: 1,
                    maxScale: 5,
                    panEnabled: _uiPanView,
                    child: _uiScreenImage(screen, markButtons: true),
                  ),
                ),
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            SizedBox(
              height: 56,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final button
                      in (screen['buttons'] as List? ?? const [])
                          .whereType<Map>())
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InputChip(
                        label: Text(
                          _shortUiText(button['label'], 40, 'Przycisk'),
                        ),
                        onPressed: _readOnly
                            ? null
                            : () => _renameUiButton(
                                screen,
                                Map<String, dynamic>.from(button),
                              ),
                        onDeleted: _readOnly
                            ? null
                            : () => _removeUiButton(
                                screen,
                                Map<String, dynamic>.from(button),
                              ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _uiScreenTree(_UiTreeLayout layout) {
    return SizedBox(
      width: layout.width,
      height: layout.height,
      child: Stack(
        children: <Widget>[
          for (final node in layout.nodes)
            Positioned(
              left: node.position.dx,
              top: node.position.dy,
              width: _UiTreeLayout.cardWidth,
              height: _UiTreeLayout.cardHeight,
              child: node.button == null
                  ? _uiTreeScreenCard(node.screen)
                  : _uiTreeAddCard(node.screen, node.button!),
            ),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _UiTreeEdgePainter(
                  layout.edges,
                  Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _uiTreeScreenCard(Map<String, dynamic> screen) {
    final id = screen['id'] as String;
    return Card(
      key: ValueKey('ui-screen-$id'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            SizedBox(
              height: 32,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _shortUiText(screen['title'], 60, 'Ekran'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  PopupMenuButton<String>(
                    padding: EdgeInsets.zero,
                    tooltip: 'Opcje ekranu',
                    onSelected: (value) {
                      switch (value) {
                        case 'buttons':
                          _openUiMapEditor(id);
                        case 'rename':
                          _renameUiScreen(screen);
                        case 'replace':
                          _replaceUiScreenImage(screen);
                        case 'ai':
                          _editUiScreenWithAi(screen);
                        case 'delete':
                          _removeUiScreen(id);
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'buttons',
                        child: Text('Oznacz przyciski'),
                      ),
                      if (!_readOnly) ...[
                        const PopupMenuItem(
                          value: 'rename',
                          child: Text('Zmień nazwę'),
                        ),
                        const PopupMenuItem(
                          value: 'replace',
                          child: Text('Wgraj inny obraz'),
                        ),
                        const PopupMenuItem(
                          value: 'ai',
                          child: Text('Edytuj obraz przez AI'),
                        ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Usuń ekran i gałęzie'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            SizedBox(width: 200, height: 122, child: _uiScreenImage(screen)),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => _openUiMapEditor(id),
              child: const Text('Oznacz przyciski'),
            ),
          ],
        ),
      ),
    );
  }

  void _openUiMapEditor(String id) {
    setState(() {
      _selectedUiParentScreenId = id;
      _uiMapSubstep = 1;
      _uiEditorFromTree = true;
      _uiImageTransform.value = Matrix4.identity();
      _uiPanView = false;
    });
    unawaited(_saveDraft());
  }

  Widget _uiTreeAddCard(
    Map<String, dynamic> screen,
    Map<String, dynamic> button,
  ) {
    return Card(
      key: ValueKey('ui-branch-${button['id']}'),
      margin: const EdgeInsets.symmetric(vertical: 30),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              _shortUiText(button['label'], 60, 'Przycisk'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Wgraj obraz',
                  onPressed: _readOnly
                      ? null
                      : () => _pickReferenceImages(
                          uiParentScreenId: screen['id'] as String,
                          uiParentButtonId: button['id'] as String,
                          uiScreenTitle:
                              '${screen['title']} → ${button['label']}',
                        ),
                  icon: const Icon(Icons.upload_file),
                ),
                IconButton(
                  tooltip: 'Wygeneruj przez AI',
                  onPressed: _readOnly
                      ? null
                      : () => _generateUiScreen(screen, button),
                  icon: const Icon(Icons.auto_awesome),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _documentScopeStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('Etap 1 z 4 · Wybierz zakres dokumentacji'),
      const SizedBox(height: 8),
      for (final mode in _documentModes.keys)
        Card(
          clipBehavior: Clip.antiAlias,
          color: _mode == mode
              ? Theme.of(context).colorScheme.primaryContainer
              : null,
          child: InkWell(
            key: ValueKey('projectBriefMode$mode'),
            onTap: _readOnly ? null : () => setState(() => _mode = mode),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Icon(
                    _mode == mode
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _documentModes[mode]!,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(_documentModeDetails[mode]!),
                        const SizedBox(height: 4),
                        Text(
                          mode == 'basic'
                              ? 'Najtańszy zakres. Wycena na podstawie ankiety przed uruchomieniem.'
                              : 'Wycena na podstawie ankiety przed uruchomieniem.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      const SizedBox(height: 8),
      if (_walletLoading)
        const LinearProgressIndicator()
      else if (_availableTokens != null)
        Text('Dostępne tokeny: ${_availableTokens!.ceil()}')
      else
        Text(
          _walletError ?? 'Nie udało się odczytać salda.',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      if (_walletError != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _walletLoading ? null : _loadWallet,
            icon: const Icon(Icons.refresh),
            label: const Text('Odśwież saldo tokenów'),
          ),
        ),
      const SizedBox(height: 4),
      const Text(
        'Szacunek zależy od długości ankiety, researchu i ewentualnych poprawek. Przed płatnym etapem system pokaże rezerwację; maksymalny koszt ustawisz w etapie 4.',
      ),
    ],
  );

  Widget _featureField() => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      key: _fieldKey('keyFeatures'),
      controller: _features,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      enabled: !_readOnly,
      minLines: 5,
      maxLines: 10,
      decoration: const InputDecoration(
        labelText: 'Kluczowe funkcje — jedna na linię *',
        hintText:
            'Opisz wszystkie potrzebne funkcje; dodaj dowolną liczbę pozycji.',
      ),
      onChanged: (_) => setState(() => _fieldErrors.remove('keyFeatures')),
      validator: (_) => _fieldErrors['keyFeatures'] ?? _featuresError(),
    ),
  );

  Map<String, dynamic> _survey({bool includeAdaptive = true}) {
    final editing = _questionnairePath == 'edit';
    final singleFeature = editing && _existingProjectScope == 'single';
    final projectContext = widget.project.brief.trim().isNotEmpty
        ? widget.project.brief.trim()
        : widget.project.description.trim();
    final originalFeatures = _features.text
        .split('\n')
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty);
    final features = <String>{
      ...originalFeatures,
      if (singleFeature) ...[
        _singleFeatureName.text.trim(),
        _singleFeatureBehavior.text.trim(),
        _singleFeatureAcceptance.text.trim(),
      ],
      ..._selectedEditModules,
    }.where((item) => item.length >= 3).toList();
    final editContext = <String>[
      if (singleFeature) ...[
        'Zakres pojedynczej zmiany: ${_singleFeatureName.text.trim()}',
        'Cel: ${_singleFeatureGoal.text.trim()}',
        'Użytkownicy: ${_singleFeatureUsers.text.trim()}',
        'Oczekiwane działanie: ${_singleFeatureBehavior.text.trim()}',
        'Kryteria akceptacji: ${_singleFeatureAcceptance.text.trim()}',
      ],
      if (editing && _selectedEditModules.isNotEmpty)
        'Moduły wybrane do realizacji:\n${_selectedEditModules.join('\n')}',
    ].join('\n\n');
    final description = _description.text.trim().isNotEmpty
        ? _description.text.trim()
        : projectContext;
    final result = <String, dynamic>{
      'projectType': singleFeature
          ? (_projectType ?? 'application')
          : _projectType,
      if (!editing && _acceptedSurveyPrompt.isNotEmpty)
        'sourcePrompt': _acceptedSurveyPrompt,
      'specialistDetails': _specialistAnswers(),
      'referenceImageIds': {
        ..._referenceImages.map((image) => image['id']).whereType<String>(),
        if (editing && _existingProjectScope == 'whole')
          ..._uiScreens.map((screen) => screen['imageId']).whereType<String>(),
      }.toList(),
      if (editing && _existingProjectScope == 'whole' && _uiScreens.isNotEmpty)
        'uiMap': {
          'coordinateSpace': 'normalized-360x220-contain',
          'screens': [
            for (final screen in _uiScreens)
              {
                'id': screen['id'],
                'parentScreenId': screen['parentScreenId'],
                'parentButtonId': screen['parentButtonId'],
                'title': screen['title'],
                'imageId': screen['imageId'],
                'filename': screen['filename'],
                'buttons': [
                  for (final button
                      in (screen['buttons'] as List? ?? const [])
                          .whereType<Map>())
                    {
                      'id': button['id'],
                      'label': button['label'],
                      'x': button['x'],
                      'y': button['y'],
                      if (button['width'] is num &&
                          button['height'] is num) ...{
                        'width': button['width'],
                        'height': button['height'],
                      },
                    },
                ],
              },
          ],
        },
      'customProjectType': _customProjectType.text.trim(),
      'platforms': _selectedPlatforms.isEmpty && singleFeature
          ? ['web']
          : _selectedPlatforms.toList(),
      'customPlatforms': _customPlatforms.text.trim(),
      'audience': _audience.text.trim().isNotEmpty
          ? _audience.text.trim()
          : singleFeature
          ? _singleFeatureUsers.text.trim()
          : '',
      'objective': _objective.text.trim().isNotEmpty
          ? _objective.text.trim()
          : singleFeature
          ? _singleFeatureGoal.text.trim()
          : '',
      'shortDescription': description.length >= 20
          ? description
          : singleFeature
          ? 'Rozwój projektu ${widget.project.name}: $description'
          : description,
      'keyFeatures': features.isNotEmpty
          ? features
          : singleFeature
          ? ['Rozwój projektu ${widget.project.name}']
          : <String>[],
      'designDirection': _design.text.trim(),
      'languages': _selectedLanguages.isEmpty && singleFeature
          ? ['polish']
          : _selectedLanguages.toList(),
      'customLanguage': _customLanguage.text.trim(),
      'monetization': _monetizationChoice,
      'customMonetization': _customMonetization.text.trim(),
      'integrations': _integrations.text.trim(),
      'security': _security.text.trim(),
      'accessibility': _accessibility.text.trim(),
      'performance': _performance.text.trim(),
      'technologyPreferences': _technology.text.trim(),
      'successMetrics': _metrics.text.trim(),
      'constraints': [
        _constraints.text.trim(),
        editContext,
      ].where((part) => part.isNotEmpty).join('\n\n'),
      'targetDate': _targetDate.text.trim(),
      'budget': _budget.text.trim(),
    };
    if (includeAdaptive &&
        _adaptiveQuestionSetId != null &&
        _adaptiveSurveyContext == jsonEncode(result) &&
        _adaptiveQuestions.isNotEmpty &&
        _adaptiveQuestions.every(
          (question) => _adaptiveAnswer(question).isNotEmpty,
        )) {
      result['adaptiveQuestions'] = {
        'questionSetId': _adaptiveQuestionSetId,
        'questions': [
          for (final question in _adaptiveQuestions)
            {
              'id': question['id'],
              'question': question['question'],
              'options': question['options'],
              'answer': _adaptiveAnswer(question),
            },
        ],
      };
    }
    return result;
  }

  List<MapEntry<String, String>> _surveySuggestionPreview(
    Map<String, dynamic> survey,
  ) {
    final projectType = survey['projectType'];
    String displayValue(String key, Object? value) => switch (key) {
      'projectType' => _projectTypes[value] ?? value?.toString() ?? '',
      'platforms' =>
        value is List
            ? value
                  .map((item) => _platforms[item] ?? item.toString())
                  .join(', ')
            : '',
      'languages' =>
        value is List
            ? value
                  .map((item) => _languages[item] ?? item.toString())
                  .join(', ')
            : '',
      'monetization' => _monetization[value] ?? value?.toString() ?? '',
      'keyFeatures' =>
        value is List ? value.whereType<String>().join('\n• ') : '',
      'specialistDetails' =>
        value is Map
            ? Map<String, dynamic>.from(value).entries
                  .map((entry) {
                    final label =
                        (_specialistQuestions[projectType] ?? const [])
                            .where((question) => question.key == entry.key)
                            .map((question) => question.label)
                            .firstOrNull ??
                        entry.key;
                    return '$label: ${entry.value}';
                  })
                  .join('\n')
            : '',
      _ => value is String ? value : value?.toString() ?? '',
    };
    String label(String key) => switch (key) {
      'projectType' => 'Rodzaj projektu',
      'platforms' => 'Platformy',
      'languages' => 'Języki',
      'monetization' => 'Model finansowania',
      'specialistDetails' => 'Pytania specjalistyczne',
      'keyFeatures' => 'Kluczowe funkcje',
      _ => _fieldLabel(key),
    };

    return [
      for (final entry in survey.entries)
        if (entry.key != 'referenceImageIds' &&
            entry.key != 'applicationType' &&
            displayValue(entry.key, entry.value).trim().isNotEmpty)
          MapEntry(label(entry.key), displayValue(entry.key, entry.value)),
    ];
  }

  Future<bool?> _confirmSurveySuggestion(
    Map<String, dynamic> survey,
    List<String> assumptions,
    List<String> openQuestions,
  ) {
    final fields = _surveySuggestionPreview(survey);
    return showDialog<bool>(
      context: context,
      builder: (context) {
        final size = MediaQuery.sizeOf(context);
        return AlertDialog(
          title: const Text('Podgląd propozycji AI'),
          content: SizedBox(
            width: min(560.0, max(260.0, size.width - 48)),
            height: min(620.0, max(220.0, size.height * 0.68)),
            child: ListView(
              children: [
                const Text(
                  'Akceptacja zastąpi odpowiedzi ankiety i doda trzy wygenerowane referencje. Wcześniej dodane zdjęcia pozostaną.',
                ),
                for (final section in [
                  ('Założenia do potwierdzenia', assumptions),
                  ('Pytania otwarte', openQuestions),
                ])
                  if (section.$2.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      section.$1,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    for (final item in section.$2)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('• $item'),
                      ),
                  ],
                const SizedBox(height: 12),
                Text(
                  'Proponowane odpowiedzi (${fields.length})',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                for (final field in fields)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          field.key,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        SelectableText(field.value),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Odrzuć propozycję'),
            ),
            FilledButton(
              key: const ValueKey('apply-project-brief-survey-suggestion'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Zastąp ankietę propozycją'),
            ),
          ],
        );
      },
    );
  }

  void _applySurveySuggestion(
    Map<String, dynamic> survey,
    List<Map<String, String>> generatedReferenceImages,
  ) {
    final projectType = survey['projectType'];
    if (projectType is! String || !_projectTypes.containsKey(projectType)) {
      throw const FormatException('AI zwróciło nieprawidłowy rodzaj projektu.');
    }
    String text(String key) =>
        survey[key] is String ? survey[key]! as String : '';
    List<String> values(String key, Map<String, String> allowed) {
      final raw = survey[key];
      if (raw is! List) return [];
      return raw.whereType<String>().where(allowed.containsKey).toList();
    }

    setState(() {
      _projectType = projectType;
      _monetizationChoice = _monetization.containsKey(survey['monetization'])
          ? survey['monetization']! as String
          : 'free';
      _selectedPlatforms
        ..clear()
        ..addAll(values('platforms', _platforms));
      _selectedLanguages
        ..clear()
        ..addAll(values('languages', _languages));
      _customProjectType.text = text('customProjectType');
      _customPlatforms.text = text('customPlatforms');
      _audience.text = text('audience');
      _objective.text = text('objective');
      _description.text = text('shortDescription');
      _features.text = survey['keyFeatures'] is List
          ? (survey['keyFeatures']! as List).whereType<String>().join('\n')
          : '';
      _design.text = text('designDirection');
      _customLanguage.text = text('customLanguage');
      _customMonetization.text = text('customMonetization');
      _integrations.text = text('integrations');
      _security.text = text('security');
      _accessibility.text = text('accessibility');
      _performance.text = text('performance');
      _technology.text = text('technologyPreferences');
      _metrics.text = text('successMetrics');
      _constraints.text = text('constraints');
      _targetDate.text = text('targetDate');
      _budget.text = text('budget');
      final existingReferenceIds = _referenceImages
          .map((image) => image['id'])
          .whereType<String>()
          .toSet();
      _referenceImages.addAll(
        generatedReferenceImages.where(
          (image) => existingReferenceIds.add(image['id']!),
        ),
      );
      for (final controller in _specialistDetails.values) {
        controller.clear();
      }
      final details = survey['specialistDetails'];
      if (details is Map) {
        for (final entry in Map<String, dynamic>.from(details).entries) {
          if ((_specialistQuestions[projectType] ?? const []).any(
            (question) => question.key == entry.key,
          )) {
            _specialistDetails
                .putIfAbsent(entry.key, TextEditingController.new)
                .text = entry.value is String
                ? entry.value! as String
                : '';
          }
        }
      }
      _fieldErrors.clear();
      _error = null;
      _surveyAiError = null;
    });
  }

  Future<void> _suggestSurveyFromPrompt() async {
    final prompt = _surveyAiPrompt.text.trim();
    if (prompt.length < 10) {
      setState(
        () => _surveyAiError = 'Opisz projekt w co najmniej 10 znakach.',
      );
      return;
    }

    setState(() {
      _surveyAiLoading = true;
      _surveyAiError = null;
    });
    try {
      final response = await widget.api.suggestProjectBriefSurvey(
        projectId: widget.project.id,
        requestKey: _newProjectBriefRequestKey(),
        prompt: prompt,
        survey: _survey(),
        generateReferenceImages: true,
      );
      final rawSurvey = response['survey'];
      if (rawSurvey is! Map) {
        throw const FormatException('AI nie zwróciło propozycji ankiety.');
      }
      final chargedTokens = response['chargedTokens'];
      if (_questionnairePath == 'edit' && chargedTokens is num) {
        if (mounted) {
          setState(() => _questionnaireSpentTokens += chargedTokens);
        }
        unawaited(_loadWallet());
      }
      final suggestion = Map<String, dynamic>.from(rawSurvey);
      final rawReferenceImages = response['referenceImages'];
      if (rawReferenceImages is! List || rawReferenceImages.length != 3) {
        throw const FormatException(
          'AI nie zwróciło kompletu trzech zapisanych referencji.',
        );
      }
      final generatedReferenceImages = <Map<String, String>>[];
      for (final image in rawReferenceImages) {
        if (image is! Map ||
            image['id'] is! String ||
            image['filename'] is! String) {
          throw const FormatException(
            'AI zwróciło nieprawidłową referencję obrazu.',
          );
        }
        generatedReferenceImages.add({
          'id': image['id']! as String,
          'filename': image['filename']! as String,
        });
      }
      final assumptions = response['assumptions'] is List
          ? (response['assumptions']! as List).whereType<String>().toList()
          : const <String>[];
      final openQuestions = response['openQuestions'] is List
          ? (response['openQuestions']! as List).whereType<String>().toList()
          : const <String>[];
      if (!mounted) return;
      setState(() => _surveyAiLoading = false);
      final accepted = await _confirmSurveySuggestion(
        suggestion,
        assumptions,
        openQuestions,
      );
      if (!mounted || accepted != true) return;
      _applySurveySuggestion(suggestion, generatedReferenceImages);
      _acceptedSurveyPrompt = prompt;
      await _saveDraft();
    } on Exception catch (error) {
      if (mounted) setState(() => _surveyAiError = error.toString());
    } finally {
      if (mounted) setState(() => _surveyAiLoading = false);
    }
  }

  Future<void> _suggestEditModules() async {
    if (_moduleSuggestionLoading) return;
    final prompt =
        _questionnairePath == 'edit' && _existingProjectScope == 'single'
        ? 'Zaproponuj moduły i zadania potrzebne do wdrożenia opisanej w ankiecie pojedynczej zmiany.'
        : 'Zaproponuj funkcje i moduły do realizacji na podstawie ankiety i mapy ekranów.';
    setState(() {
      _moduleSuggestionLoading = true;
      _moduleSuggestionError = '';
    });
    try {
      final response = await widget.api.suggestProjectBriefSurvey(
        projectId: widget.project.id,
        requestKey: _newProjectBriefRequestKey(),
        prompt: prompt,
        survey: _survey(),
        generateModules: true,
      );
      final rawModules = response['modules'];
      if (rawModules is! List ||
          rawModules.isEmpty ||
          rawModules.any(
            (item) =>
                item is! String ||
                item.trim().length < 3 ||
                item.trim().length > 500,
          )) {
        throw const FormatException('AI nie zwróciło listy modułów do wyboru.');
      }
      final modules = rawModules
          .whereType<String>()
          .map((item) => item.trim())
          .toSet()
          .toList();
      final chargedTokens = response['chargedTokens'];
      if (chargedTokens is! num || chargedTokens < 0) {
        throw const FormatException(
          'Serwer nie zwrócił informacji o zużytych tokenach AI.',
        );
      }
      if (!mounted) return;
      setState(() {
        _suggestedEditModules = modules;
        _questionnaireSpentTokens += chargedTokens;
        _moduleSuggestionError = '';
      });
      await _saveDraft();
      await _loadWallet();
    } on Exception catch (error) {
      if (mounted) setState(() => _moduleSuggestionError = error.toString());
    } finally {
      if (mounted) setState(() => _moduleSuggestionLoading = false);
    }
  }

  Widget _surveyAiPromptPanel() => Card(
    key: const ValueKey('project-brief-survey-ai-chat'),
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Opisz projekt, a AI przygotuje propozycję odpowiedzi do ankiety oraz trzy obrazy referencyjne. Generowanie obrazów zużywa tokeny.',
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('project-brief-survey-ai-prompt'),
            controller: _surveyAiPrompt,
            enabled: !_surveyAiLoading && !_readOnly,
            minLines: 3,
            maxLines: 7,
            maxLength: 6000,
            decoration: const InputDecoration(
              labelText: 'Opis całego projektu',
              hintText: 'Opisz grę lub aplikację, odbiorców, najważniejsze funkcje i oczekiwania.',
              border: OutlineInputBorder(),
            ),
          ),
          if (_acceptedSurveyPrompt.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Ostatni zaakceptowany opis jest zachowany jako kontekst. '
                    'Zmienione odpowiedzi ankiety mają pierwszeństwo.',
                  ),
                ),
                TextButton(
                  key: const ValueKey('remove-survey-source-prompt'),
                  onPressed: _readOnly || _surveyAiLoading || _draftSaving
                      ? null
                      : () {
                          setState(() {
                            _acceptedSurveyPrompt = '';
                            _surveyAiPrompt.clear();
                          });
                          unawaited(_saveDraft());
                        },
                  child: const Text('Usuń zapisany opis źródłowy'),
                ),
              ],
            ),
          if (_surveyAiError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _surveyAiError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: const ValueKey('suggest-project-brief-survey'),
              onPressed: _surveyAiLoading || _readOnly
                  ? null
                  : _suggestSurveyFromPrompt,
              icon: _surveyAiLoading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_awesome),
              label: Text(
                _surveyAiLoading
                    ? 'Przygotowywanie propozycji…'
                    : 'Przygotuj propozycję ankiety',
              ),
            ),
          ),
        ],
      ),
    ),
  );

  List<_SpecialistQuestion> get _currentSpecialistQuestions =>
      _specialistQuestions[_projectType] ?? const [];

  Widget _specialistQuestionField(_SpecialistQuestion question) => _textField(
    _specialistDetails.putIfAbsent(question.key, TextEditingController.new),
    question.label,
    maximum: 4000,
    lines: 2,
    hint: question.hint,
  );

  String _adaptiveAnswer(Map<String, dynamic> question) {
    final selection = question['selection'];
    if (selection == 'custom') {
      return (question['customAnswer'] as String? ?? '').trim();
    }
    final options = question['options'];
    if (selection is int &&
        options is List &&
        selection >= 0 &&
        selection < options.length) {
      return options[selection] is String
          ? (options[selection] as String).trim()
          : '';
    }
    return '';
  }

  bool get _adaptiveCurrent =>
      _adaptiveQuestionSetId != null &&
      _adaptiveSurveyContext == jsonEncode(_survey(includeAdaptive: false));

  Future<void> _prepareAdaptiveQuestions() async {
    if (_adaptiveLoading || !_validateVisibleFields()) {
      return;
    }
    if (_projectType == null) {
      setState(() => _error = 'Wybierz rodzaj projektu.');
      return;
    }
    if (_questionnairePath == 'edit' && _selectedEditModules.isEmpty) {
      setState(() => _error = 'Zaznacz co najmniej jeden moduł do realizacji.');
      return;
    }
    if (_questionnairePath == 'edit' &&
        _existingProjectScope == 'whole' &&
        !_uiScreens.any((screen) => screen['parentScreenId'] == null)) {
      setState(() => _error = 'Wgraj obraz ekranu początkowego.');
      return;
    }
    final survey = _survey(includeAdaptive: false);
    final surveyContext = jsonEncode(survey);
    setState(() {
      _adaptiveLoading = true;
      _error = null;
    });
    try {
      final response = await widget.api.suggestProjectBriefSurvey(
        projectId: widget.project.id,
        requestKey: _newProjectBriefRequestKey(),
        prompt: 'Przygotuj pytania do ankiety projektu.',
        survey: survey,
        generateQuestions: true,
        onTokenQuote: widget.api.confirmTokenQuote,
      );
      final raw = response['questions'];
      final id = response['questionSetId'];
      if (id is! String || raw is! List || raw.length < 2 || raw.length > 6) {
        throw const FormatException('AI zwróciło nieprawidłową ankietę.');
      }
      final questions = <Map<String, dynamic>>[];
      final ids = <String>{};
      for (final item in raw) {
        if (item is! Map ||
            item['id'] is! String ||
            item['question'] is! String ||
            item['options'] is! List ||
            (item['options'] as List).length < 2 ||
            (item['options'] as List).length > 6 ||
            !(item['options'] as List).every(
              (option) => option is String && option.trim().isNotEmpty,
            ) ||
            !ids.add(item['id'] as String)) {
          throw const FormatException('AI zwróciło nieprawidłowe pytanie.');
        }
        questions.add({
          'id': item['id'],
          'question': item['question'],
          'options': List<String>.from(item['options'] as List),
        });
      }
      if (!mounted) return;
      if (surveyContext != jsonEncode(_survey(includeAdaptive: false))) {
        throw const FormatException(
          'Ankieta zmieniła się podczas przygotowywania pytań.',
        );
      }
      setState(() {
        _adaptiveQuestions = questions;
        _adaptiveQuestionSetId = id;
        _adaptiveSurveyContext = surveyContext;
        _adaptiveLoading = false;
        final charged = response['chargedTokens'];
        if (charged is num) _questionnaireSpentTokens += charged;
      });
      await _saveDraft();
      unawaited(_loadWallet());
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się przygotować pytań AI: $error');
      }
    } finally {
      if (mounted) setState(() => _adaptiveLoading = false);
    }
  }

  Widget _adaptiveQuestionsSection() {
    final current = _adaptiveCurrent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        Text(
          'Dodatkowe pytania AI',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const Text(
          'AI może dobrać dodatkowe pytania do projektu. To opcjonalna część ankiety - odpowiedzi możesz pominąć.',
        ),
        if (_adaptiveQuestionSetId != null && !current)
          const Text('Ankieta zmieniła się. Przygotuj pytania ponownie.'),
        if (!current)
          FilledButton.tonalIcon(
            onPressed: _adaptiveLoading || _busy
                ? null
                : _prepareAdaptiveQuestions,
            icon: const Icon(Icons.auto_awesome),
            label: Text(
              _adaptiveLoading ? 'Przygotowywanie…' : 'Przygotuj pytania AI',
            ),
          ),
        if (current)
          for (final question in _adaptiveQuestions) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('adaptive-${question['id']}'),
              initialValue: question['selection'] is int
                  ? 'option:${question['selection']}'
                  : question['selection'] == 'custom'
                  ? 'custom'
                  : null,
              decoration: InputDecoration(
                labelText: question['question'] as String,
              ),
              isExpanded: true,
              items: [
                for (
                  var index = 0;
                  index < (question['options'] as List).length;
                  index++
                )
                  DropdownMenuItem(
                    value: 'option:$index',
                    child: Text(
                      (question['options'] as List)[index] as String,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                const DropdownMenuItem(
                  value: 'custom',
                  child: Text('Inna odpowiedź'),
                ),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                      question['selection'] = value == 'custom'
                          ? 'custom'
                          : int.tryParse(value?.substring(7) ?? '');
                    }),
            ),
            if (question['selection'] == 'custom')
              TextFormField(
                key: ValueKey('adaptive-custom-${question['id']}'),
                initialValue: question['customAnswer'] as String? ?? '',
                maxLength: 500,
                decoration: const InputDecoration(
                  labelText: 'Własna odpowiedź',
                ),
                onChanged: (value) =>
                    setState(() => question['customAnswer'] = value),
              ),
          ],
      ],
    );
  }

  Future<void> _submit() async {
    if (_busy ||
        _completed ||
        _adaptiveLoading ||
        _step != _lastQuestionnaireStep) {
      return;
    }
    if (!_validateSurvey() || !_validateVisibleFields()) return;
    if (_questionnairePath == 'edit' && _selectedEditModules.isEmpty) {
      setState(() => _error = 'Zaznacz co najmniej jeden moduł do realizacji.');
      return;
    }
    if (_questionnairePath == 'edit' &&
        _existingProjectScope == 'whole' &&
        !_uiScreens.any((screen) => screen['parentScreenId'] == null)) {
      setState(() => _error = 'Wgraj obraz ekranu początkowego.');
      return;
    }
    if (!await _saveDraft() || !mounted) return;
    setState(() {
      _estimatedTokens = null;
      _workflowBudgetTokens = null;
    });
    await _runGeneration(generationStage: 'specification');
  }

  Future<void> _continueWithTokens() async {
    await _loadWallet();
    if (!mounted) return;
    var tokenInput = '';
    final form = GlobalKey<FormState>();
    String tokenLabel(num value) =>
        value.toStringAsFixed(2).replaceFirst('.', ',');
    final totalPool = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Ustaw całkowitą pulę dokumentu'),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Zużyto w tym dokumencie: ${tokenLabel(_spentTokens)} tokenów',
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Dostępne teraz na koncie: ${_availableTokens == null ? '—' : tokenLabel(_availableTokens!)} tokenów',
                          ),
                          if (_walletError != null) ...[
                            const SizedBox(height: 8),
                            Text(_walletError!),
                            TextButton.icon(
                              onPressed: _walletLoading
                                  ? null
                                  : () async {
                                      await _loadWallet();
                                      setDialogState(() {});
                                    },
                              icon: const Icon(Icons.refresh),
                              label: const Text('Odśwież saldo'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Wpisz nowy limit łączny dla całego dokumentu — nie liczbę tokenów do dodania. '
                    'Po zatwierdzeniu pobrana zostanie tylko różnica względem dotychczasowego zużycia. '
                    'Niewykorzystane tokeny z poprzedniej próby są już dostępne na koncie.',
                  ),
                  if (_uncertainRetry) ...[
                    const SizedBox(height: 12),
                    Text(
                      'OpenRouter nie potwierdziło ostatniego wywołania. Jego koszt może jeszcze zostać rozliczony; '
                      'rezerwacja nie blokuje już tokenów, a generowanie wznowi od brakującego etapu.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const ValueKey('resume-total-token-pool'),
                    onChanged: (value) {
                      tokenInput = value;
                      setDialogState(() {});
                    },
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Całkowita pula tokenów',
                      suffixText: 'tokenów',
                      helperText:
                          'Musi być większa niż zużycie pokazane powyżej.',
                    ),
                    validator: (value) {
                      final amount = int.tryParse(value ?? '');
                      if (amount == null ||
                          amount <= 0 ||
                          amount > 9007199254740) {
                        return 'Podaj dodatnią, całkowitą liczbę tokenów.';
                      }
                      if (amount <= _spentTokens.ceil()) {
                        return 'Pula musi być większa niż ${_spentTokens.ceil()} już wykorzystanych tokenów.';
                      }
                      return null;
                    },
                  ),
                  if (int.tryParse(tokenInput) case final amount?
                      when amount > _spentTokens)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        'Do wykorzystania po wznowieniu: ${tokenLabel(amount - _spentTokens)} tokenów',
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Pozostaw wstrzymane'),
            ),
            FilledButton(
              onPressed: _walletError != null
                  ? null
                  : () {
                      if (form.currentState!.validate()) {
                        Navigator.pop(context, int.parse(tokenInput));
                      }
                    },
              child: const Text('Zatwierdź pulę i wznów'),
            ),
          ],
        ),
      ),
    );
    if (totalPool == null || !mounted) return;
    final preserveRequestKey =
        _startUnconfirmed && _workflowBudgetTokens == totalPool;
    setState(() {
      _workflowBudgetTokens = totalPool;
      _continuationRequired = false;
    });
    if (!await _saveDraft()) return;
    if (_pendingGenerationStage == 'specification') {
      _requestId = _newProjectBriefRequestKey();
      await _runGeneration(generationStage: 'specification');
    } else if (_failedAnalysisId case final analysisId?) {
      if (!preserveRequestKey) _requestId = _newProjectBriefRequestKey();
      await _runGeneration(
        generationStage: 'generate',
        resumeAnalysisId: analysisId,
        approvedSpecificationId: _approvedSpecificationId,
        acknowledgeUncertainRetry: _uncertainRetry,
        regenerateCategory: _pendingRegenerateCategory,
      );
    } else {
      _requestId = _newProjectBriefRequestKey();
      await _runGeneration(
        generationStage: 'generate',
        approvedSpecificationId: _approvedSpecificationId,
      );
    }
  }

  Future<void> _resume() async {
    final analysisId = _failedAnalysisId;
    if (_busy || analysisId == null) return;
    await _continueWithTokens();
  }

  Future<void> _recoverSavedGeneration() async {
    try {
      final response = await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-generations/recoverable',
      );
      if (!mounted) return;
      final attempts = (response['attempts'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final chosen = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Zapisane generowania'),
          content: SizedBox(
            width: 560,
            child: attempts.isEmpty
                ? const Text(
                    'Nie znaleziono przerwanych generowań tego projektu.',
                  )
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Wybierz zapisany postęp. Nie uruchomimy płatnego wywołania przed kliknięciem wznowienia.',
                        ),
                        for (final attempt in attempts)
                          ListTile(
                            title: Text(
                              'Zapisane rozdziały: ${attempt['completedSections']}',
                            ),
                            subtitle: Text(
                              '${attempt['createdAt']} · ${attempt['status']}',
                            ),
                            trailing: const Icon(Icons.restore),
                            onTap: () => Navigator.pop(context, attempt),
                          ),
                      ],
                    ),
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Zamknij'),
            ),
          ],
        ),
      );
      if (chosen == null || !mounted) return;
      final generation = (
        analysisId: chosen['analysisId'] as String,
        projectId: widget.project.id,
        generationStage: 'generate',
        status: chosen['status'] as String,
        teamId: widget.teamId,
        teamName: widget.teamName,
        documentMode: chosen['documentMode'] as String?,
        approvedSpecificationId: chosen['approvedSpecificationId'] as String?,
        sourceAnalysisId: null,
        resumeAnalysisId: null,
        survey: Map<String, dynamic>.from(chosen['survey'] as Map),
      );
      setState(() {
        _viewingSurvey = false;
        _draftLoading = true;
        _approvedSpecificationId = null;
        _draftSpecification = null;
      });
      await _restoreDraft(
        recoveredGeneration: generation,
        recoveredBudgetTokens: chosen['workflowBudgetTokens'] as int?,
      );
      if (mounted) {
        await _saveDraft();
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = 'Nie udało się odzyskać generowania: $error');
      }
    }
  }

  Future<void> _approveSpecification() async {
    if (_failedAnalysisId != null) {
      await _resume();
      return;
    }
    final specificationId = _approvedSpecificationId;
    if (_busy || _walletLoading || specificationId == null) return;
    if (_startUnconfirmed) {
      await _runGeneration(
        generationStage: 'generate',
        approvedSpecificationId: specificationId,
      );
      return;
    }
    final estimate = _draftSpecification?['estimatedGenerationTokens'];
    final analysisTokens = _draftSpecification?['analysisTokens'];
    if (estimate is! int || analysisTokens is! num) {
      setState(
        () => _error = 'Ta zapisana analiza nie zawiera wyceny AI. Uruchom ponownie analizę ankiety.',
      );
      return;
    }
    await _loadWallet();
    if (!mounted) return;
    final form = GlobalKey<FormState>();
    var allocationInput = estimate.toString();
    final analysisCharged = analysisTokens.ceil();
    final allocation = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Wycena po analizie ankiety'),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Szacowana pozostała dokumentacja: około $estimate tokenów aplikacji. '
                    'Dla nowych analiz szacunek obliczamy z planu, etapów i stawek modeli, z zapasem na poprawki. '
                    'To nie liczba tokenów wejścia/wyjścia modelu ani gwarantowany koszt.',
                  ),
                  if (_mode != 'basic')
                    const Text(
                      'Inwentarz ilustracji powstaje podczas generowania i może zwiększyć liczbę obrazów ponad wstępny plan. Generowanie zatrzyma się przed przekroczeniem zatwierdzonej puli.',
                    ),
                  const SizedBox(height: 12),
                  Text('Rozliczona analiza: $analysisCharged tokenów.'),
                  Text(
                    'Dostępne teraz na koncie: ${_availableTokens?.toStringAsFixed(2).replaceFirst('.', ',') ?? '—'} tokenów',
                  ),
                  if (_walletError != null) ...[
                    const SizedBox(height: 8),
                    Text(_walletError!),
                    TextButton.icon(
                      onPressed: _walletLoading
                          ? null
                          : () async {
                              final loading = _loadWallet();
                              setDialogState(() {});
                              await loading;
                              if (context.mounted) setDialogState(() {});
                            },
                      icon: const Icon(Icons.refresh),
                      label: const Text('Odśwież saldo'),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const ValueKey('generation-token-pool'),
                    initialValue: allocationInput,
                    onChanged: (value) => allocationInput = value,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Pula na dalsze generowanie',
                      suffixText: 'tokenów',
                      helperText: 'Bez ponownego opłacania analizy.',
                    ),
                    validator: (value) {
                      final amount = int.tryParse(value ?? '');
                      if (amount == null ||
                          amount <= 0 ||
                          amount > 9007199254740 - analysisCharged) {
                        return 'Podaj dodatnią, całkowitą liczbę tokenów.';
                      }
                      if (_availableTokens == null ||
                          amount > _availableTokens!) {
                        return 'Pula przekracza dostępne saldo tokenów.';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Samodzielnie przydzielasz maksymalną kwotę na rozdziały, recenzje i ilustracje. '
                    'Mniejsza pula może wymagać późniejszego wznowienia. '
                    'Nie zwiększymy jej bez Twojej zgody. '
                    'Niewykorzystane tokeny wrócą do salda po zakończeniu lub pauzie. '
                    'Anulowanie zachowuje analizę i nie uruchamia generowania.',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Zapisz i dokończ później'),
            ),
            FilledButton(
              onPressed:
                  _walletError != null ||
                      _walletLoading ||
                      _availableTokens == null
                  ? null
                  : () {
                      if (form.currentState!.validate()) {
                        Navigator.pop(context, int.parse(allocationInput));
                      }
                    },
              child: const Text('Zatwierdź i generuj PDF'),
            ),
          ],
        ),
      ),
    );
    if (allocation == null || !mounted) return;
    setState(() {
      _estimatedTokens = estimate + analysisCharged;
      _workflowBudgetTokens = allocation + analysisCharged;
    });
    if (!await _saveDraft()) return;
    _requestId = _newProjectBriefRequestKey();
    await _runGeneration(
      generationStage: 'generate',
      approvedSpecificationId: specificationId,
    );
  }

  Future<void> _controlGeneration(String action) async {
    final analysisId = _activeAnalysisId;
    if (analysisId == null) return;
    try {
      await widget.api.request(
        '/workspace/analyses/${Uri.encodeComponent(analysisId)}/control',
        method: 'POST',
        data: {'action': action},
      );
      if (mounted) {
        setState(() {
          _progressMessage = action == 'pause'
              ? 'Wstrzymam po zakończeniu bieżącego wywołania i zapisie checkpointu…'
              : 'Anuluję po zakończeniu bieżącego wywołania i zapisie checkpointu…';
        });
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _refreshLivePreview(String analysisId) async {
    _previewAnalysisId = analysisId;
    if (_previewLayoutAnalysisId != analysisId) {
      _generationPreviewInline.reset();
      _generationPreviewChanged = false;
    }

    _previewRefreshVersion += 1;
    if (_previewRefreshing) return;
    _previewRefreshing = true;
    var requestedVersion = _previewRefreshVersion;
    try {
      while (mounted) {
        final requestedAnalysisId = _previewAnalysisId!;
        final sectionCount = _latestPreviewSectionCount;
        final visualCount = _latestPreviewVisualCount;
        try {
          final requestedLayout =
              _previewLayoutAnalysisId == requestedAnalysisId
              ? _generationPreviewInline.layout
              : null;
          final preview = await widget.api.loadProjectBriefPreviewEditor(
            requestedAnalysisId,
            layout: requestedLayout?.toJson(),
          );
          final bytes = preview.bytes;
          if (mounted &&
              bytes != null &&
              _previewAnalysisId == requestedAnalysisId) {
            final layout = BriefLayout.fromJson(preview.layout);
            if (_previewLayoutAnalysisId != requestedAnalysisId) {
              _generationPreviewInline.reset(layout: layout);
              _previewLayoutAnalysisId = requestedAnalysisId;
            }
            _generationPreviewInline.setBlocks(
              PdfBlockMap.fromJson(preview.blocks),
              renderedLayout: layout,
            );
            _previewPage = _previewController.isReady
                ? _previewController.pageNumber ?? 1
                : _previewPage;
            setState(() {
              _livePreviewBytes = bytes;
              _previewRevision += 1;
              _previewError = null;
            });
            _lastPreviewSectionCount = sectionCount;
            _lastPreviewVisualCount = visualCount;
            if (_selectedDocument != 0 && !_completed) {
              unawaited(_selectGeneratedDocument(_selectedDocument));
            }
          }
        } on Exception catch (error) {
          if (mounted) {
            setState(
              () => _previewError =
                  'Nie udało się odświeżyć podglądu PDF: $error',
            );
          }
        }
        if (requestedVersion == _previewRefreshVersion) break;
        requestedVersion = _previewRefreshVersion;
      }
    } finally {
      _previewRefreshing = false;
    }
  }

  Future<void> _selectGeneratedDocument(int index) async {
    final changed = index != _selectedDocument;
    if (changed &&
        _completed &&
        _selectedDocument != 0 &&
        !(await _developerEditorKey.currentState?.confirmDiscardChanges() ??
            true)) {
      return;
    }
    if (!mounted) return;
    if (changed && _queuedEditSending) {
      setState(
        () => _queuedEditError =
            'Poczekaj na potwierdzenie dodania poprawki do kolejki.',
      );
      return;
    }
    final request = ++_documentRequest;
    if (changed) {
      _developerAiPoll?.cancel();
      _developerAiRequest++;
    }
    setState(() {
      _selectedDocument = index;
      _developerPreviewBytes = null;
      _developerPreviewError = null;
      _developerPreviewLoading =
          index != 0 || (_completed && _approvalRequired && !_approvalComplete);
      if (index == 0) {
        _previewError = null;
        if (_completed && _approvalRequired && !_approvalComplete) {
          _livePreviewBytes = null;
        }
      }
      if (changed) {
        _developerAiJobs = [];
        _developerAiRefreshPending = false;
        _chatReferenceTile = null;
        _selectedGenerationTile = null;
        _queuedEditMessage.clear();
      }
    });
    if (changed) _generationPreviewInline.select(null);
    if (changed && _generationChatOpen && _canOpenGenerationChat) {
      _selectGenerationDocumentTopic(index);
    }
    if (changed && _completed && index != 0) {
      unawaited(_refreshDeveloperAiJobs(index));
    }
    if (index == 0) {
      if (changed &&
          _mainDocumentSourceRevision != _mainDocumentRefreshedRevision) {
        final revision = _mainDocumentSourceRevision;
        if (await _completedEditorKey.currentState
                ?.refreshAfterOtherDocumentChanged() ??
            false) {
          _mainDocumentRefreshedRevision = revision;
        }
      }
      if (_completed && _approvalRequired && !_approvalComplete) {
        try {
          final fileId = _generatedWorkspaceFileId;
          if (fileId == null) {
            throw StateError('Brak zapisanego dokumentu PDF.');
          }
          final bytes = await widget.api.downloadWorkspaceFile(fileId);
          if (!mounted || request != _documentRequest) return;
          setState(() {
            _livePreviewBytes = bytes;
            _previewRevision += 1;
            _developerPreviewLoading = false;
            _previewError = null;
          });
        } on Exception catch (error) {
          if (mounted && request == _documentRequest) {
            setState(() {
              _developerPreviewLoading = false;
              _previewError = 'Nie udało się pobrać PDF: $error';
            });
          }
        }
      }
      return;
    }
    try {
      final analysisId = _activeAnalysisId ?? _failedAnalysisId;
      final document = _completed ? _developerFile(index - 1) : null;
      if (_completed && document == null) {
        throw StateError('Brak zapisanego dokumentu PDF.');
      }
      final bytes = _completed
          ? await widget.api.downloadProjectDocument(
              documentId: document!.documentId,
              version: document.version,
            )
          : analysisId == null
          ? null
          : await widget.api.downloadProjectBriefPreview(
              analysisId,
              document: _developerDocumentVariants[index - 1].suffix,
            );
      if (!mounted || request != _documentRequest) return;
      setState(() {
        _developerPreviewBytes = bytes;
        _developerPreviewLoading = false;
        if (bytes == null) {
          _developerPreviewError =
              'Podgląd pojawi się po zapisaniu pierwszego rozdziału.';
        }
      });
    } on Exception catch (error) {
      if (!mounted || request != _documentRequest) return;
      setState(() {
        _developerPreviewLoading = false;
        _developerPreviewError = 'Nie udało się pobrać podglądu: $error';
      });
    }
  }

  Future<void> _downloadSelectedDocument() async {
    final index = _selectedDocument;
    try {
      final document = index == 0 ? null : _developerFile(index - 1);
      if (index != 0 && document == null) {
        throw StateError('Brak zapisanego dokumentu PDF.');
      }
      final bytes = document == null
          ? await widget.api.downloadWorkspaceFile(_generatedWorkspaceFileId!)
          : await widget.api.downloadProjectDocument(
              documentId: document.documentId,
              version: document.version,
            );
      await FilePicker.saveFile(
        fileName: document?.filename ?? _generatedFilename!,
        bytes: bytes,
        mimeType: 'application/pdf',
      );
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          if (index == 0) {
            _previewError = 'Nie udało się pobrać PDF: $error';
          } else {
            _developerPreviewError = 'Nie udało się pobrać PDF: $error';
          }
        });
      }
    }
  }

  Future<void> _refreshGenerationTiles(
    String analysisId, {
    bool force = false,
  }) async {
    final now = DateTime.now();
    if (_generationTileSyncing ||
        !force &&
            _lastGenerationTileSync != null &&
            now.difference(_lastGenerationTileSync!) <
                const Duration(seconds: 6)) {
      return;
    }
    _generationTileSyncing = true;
    _lastGenerationTileSync = now;
    try {
      final response = await widget.api.request(
        '/workspace/analyses/${Uri.encodeComponent(analysisId)}/project-brief-tiles',
      );
      final savedTiles = response['tiles'];
      final savedQueue = response['queuedEdits'];
      if (savedTiles is! Map<String, dynamic> || savedQueue is! List) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer zwrócił nieprawidłową listę kafelków dokumentu.',
        );
      }
      const categories = {
        'chapters': 'Opis',
        'visuals': 'Wizualizacja',
        'artworks': 'Ilustracja',
      };
      final tiles = <Map<String, dynamic>>[];
      for (final entry in categories.entries) {
        final values = savedTiles[entry.key];
        if (values is! List) continue;
        var index = 0;
        for (final value in values.whereType<Map<String, dynamic>>()) {
          final itemIndex = index++;
          if (value['status'] != 'ready' ||
              value['id'] is! String ||
              value['title'] is! String) {
            continue;
          }
          tiles.add({
            'kind': entry.key == 'chapters'
                ? 'chapter'
                : entry.key == 'visuals'
                ? 'visuals'
                : 'artwork',
            'id': value['id'],
            'label': '${entry.value}: ${value['title']}',
            if (value['count'] is int) 'count': value['count'],
            if (entry.key != 'artworks') 'sectionIndex': itemIndex,
            if (entry.key == 'artworks') 'artworkIndex': itemIndex,
          });
        }
      }
      if (!mounted) return;
      setState(() {
        _generationTiles = tiles;
        _queuedEdits = savedQueue.whereType<Map<String, dynamic>>().toList();
        if (_selectedGenerationTile case final selected?
            when !tiles.any(
              (tile) =>
                  tile['kind'] == selected.kind && tile['id'] == selected.id,
            )) {
          _selectedGenerationTile = null;
        }
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _queuedEditError = error.toString());
    } finally {
      _generationTileSyncing = false;
    }
  }

  void _onGenerationPreviewSelectionChanged(PdfBlock? block) {
    if (block == null) {
      setState(() {
        _selectedGenerationTile = null;
        _chatReferenceTile = null;
      });
      return;
    }
    final sectionMatch = RegExp(r'^sections\.(\d+)\.').firstMatch(block.id);
    final artworkMatch = RegExp(r'^artworks\.(\d+)\.').firstMatch(block.id);
    final sectionIndex = sectionMatch == null
        ? null
        : int.tryParse(sectionMatch.group(1)!);
    final artworkIndex = artworkMatch == null
        ? null
        : int.tryParse(artworkMatch.group(1)!);
    final kind = artworkIndex != null
        ? 'artwork'
        : block.id.contains('.visual.')
        ? 'visuals'
        : 'chapter';
    final target = kind == 'artwork'
        ? _generationTiles.where(
            (tile) =>
                tile['kind'] == kind && tile['artworkIndex'] == artworkIndex,
          )
        : _generationTiles.where(
            (tile) =>
                tile['kind'] == kind && tile['sectionIndex'] == sectionIndex,
          );
    final fallback = _generationTiles.where(
      (tile) => tile['kind'] == 'chapter',
    );
    final matchingTile = target.firstOrNull ?? fallback.firstOrNull;
    if (matchingTile == null) {
      setState(() {
        _selectedGenerationTile = null;
        _chatReferenceTile = null;
      });
      return;
    }
    final blockText = _generationPreviewInline
        .effectiveText(block)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final blockLabel =
        '${block.displayLabel}: ${blockText.length > 180 ? '${blockText.substring(0, 180)}…' : blockText}';
    final selected = (
      kind: matchingTile['kind']! as String,
      id: matchingTile['id']! as String,
      label: blockLabel,
    );
    setState(() {
      _selectedGenerationTile = selected;
      _chatReferenceTile = selected;
    });
  }

  void _onGenerationPreviewLayoutChanged(BriefLayout _) {
    _generationPreviewChanged = true;
    _scheduleGenerationPreviewRefresh();
  }

  void _scheduleGenerationPreviewRefresh() {
    final analysisId = _activeAnalysisId ?? _failedAnalysisId;
    if (analysisId == null || !mounted) return;
    _previewLayoutTimer?.cancel();
    _previewLayoutTimer = Timer(const Duration(milliseconds: 350), () {
      unawaited(_refreshLivePreview(analysisId));
    });
  }

  List<Widget> _generationPageOverlayWidgets(
    BuildContext context,
    Rect pageRect,
    PdfPage page,
  ) => [
    BriefBlockPageLayer(
      key: ValueKey('generation-brief-layer-${page.pageNumber}'),
      controller: _generationPreviewInline,
      pageNumber: page.pageNumber,
      pageSize: pageRect.size,
      fallbackPageWidth: page.width,
      interactive: _livePreviewBytes != null,
      selectedColor: const Color(0xff16a34a),
      hoverColor: const Color(0xff9ca3af),
      tapRegionBuilder: (context, child, onTap) => PdfOverlayInteractionRegion(
        onTap: (details) => onTap(details.localPosition),
        child: child,
      ),
      onBackgroundTap: (_) {
        _generationPreviewInline.select(null);
        return false;
      },
    ),
    BriefBlockEditorField(
      key: ValueKey('generation-brief-editor-${page.pageNumber}'),
      controller: _generationPreviewInline,
      pageNumber: page.pageNumber,
      pageSize: pageRect.size,
      fallbackPageWidth: page.width,
    ),
  ];

  Future<void> _persistGenerationTopics() async {
    _topicSave = _topicSave.then((_) async {
      try {
        await persistProjectAssistantConversation(
          widget.api,
          widget.project.id,
          _generationConversation,
        );
      } on Exception catch (error) {
        if (mounted) {
          setState(
            () => _queuedEditError = 'Nie udało się zapisać tematów: $error',
          );
        }
      }
    });
    await _topicSave;
  }

  String _documentKey(int index) => index == 0
      ? 'specification'
      : _developerDocumentVariants[index - 1].suffix;

  bool get _hasCurrentDocumentTopic {
    final document = _generationConversation.activeTopic.document;
    return document?.projectId == widget.project.id &&
        document?.documentKey == _documentKey(_selectedDocument);
  }

  void _selectGenerationDocumentTopic(int index) {
    final documentTitle = index == 0
        ? 'Pełna specyfikacja'
        : _developerDocumentVariants[index - 1].title;
    final id = _generationConversation.selectDocumentTopic(
      projectId: widget.project.id,
      documentKey: _documentKey(index),
      title: '${widget.project.name} · $documentTitle',
    );
    if (id == null) {
      setState(
        () => _queuedEditError =
            'Osiągnięto limit ${WorkspaceAssistantConversation.maxTopics} tematów chatu.',
      );
      return;
    }
    setState(() {
      _queuedEditError = null;
      _queuedEditMessage.clear();
    });
    unawaited(_persistGenerationTopics());
  }

  Future<void> _refreshDeveloperAiJobs(int index) async {
    if (!mounted || !_completed || index == 0 || _selectedDocument != index) {
      return;
    }
    _developerAiPoll?.cancel();
    final request = ++_developerAiRequest;
    final document = _developerDocumentVariants[index - 1].suffix;
    try {
      final response = await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-editor/developer/edits?document=${Uri.encodeQueryComponent(document)}',
      );
      final raw = response['edits'];
      if (raw is! List || raw.any((item) => item is! Map)) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Nieprawidłowa kolejka poprawek PDF.',
        );
      }
      final edits = raw
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
      if (!mounted ||
          request != _developerAiRequest ||
          _selectedDocument != index) {
        return;
      }
      final previousPending = _developerAiJobs
          .where(
            (edit) => edit['status'] == 'QUEUED' || edit['status'] == 'RUNNING',
          )
          .map((edit) => edit['id'])
          .toSet();
      final finished = edits.any(
        (edit) =>
            edit['status'] == 'COMPLETED' &&
            previousPending.contains(edit['id']),
      );
      setState(() {
        _developerAiJobs = edits;
        if (finished) _developerAiRefreshPending = true;
        if (!_developerAiRefreshPending) _queuedEditError = null;
      });
      if (_developerAiRefreshPending) {
        final editor = _developerEditorKey.currentState;
        if (editor == null) {
          _developerAiPoll = Timer(
            const Duration(seconds: 2),
            () => unawaited(_refreshDeveloperAiJobs(index)),
          );
          return;
        }
        final refreshed = await editor.reloadAfterAi();
        if (!mounted ||
            request != _developerAiRequest ||
            _selectedDocument != index) {
          return;
        }
        if (!refreshed) {
          setState(
            () => _queuedEditError = 'Poprawka AI jest gotowa. Skopiuj niezapisane zmiany, a następnie przełącz dokument i potwierdź ich odrzucenie, aby zobaczyć aktualny PDF.',
          );
        } else {
          setState(() {
            _developerAiRefreshPending = false;
            _queuedEditError = null;
          });
          widget.api.notifyWorkspaceFilesChanged(widget.project.id);
          widget.onChanged();
          unawaited(_refreshGeneratedFiles());
        }
      }
      if (mounted &&
          request == _developerAiRequest &&
          edits.any(
            (edit) => edit['status'] == 'QUEUED' || edit['status'] == 'RUNNING',
          )) {
        _developerAiPoll = Timer(
          const Duration(seconds: 2),
          () => unawaited(_refreshDeveloperAiJobs(index)),
        );
      }
    } on Exception catch (error) {
      if (mounted && request == _developerAiRequest) {
        setState(
          () => _queuedEditError = 'Nie udało się sprawdzić kolejki: $error',
        );
      }
    }
  }

  Future<void> _sendDeveloperEdit() async {
    final index = _selectedDocument;
    final target = _developerEditorKey.currentState?.aiTarget;
    final message = _queuedEditMessage.text.trim();
    if (!_completed ||
        index == 0 ||
        !_hasCurrentDocumentTopic ||
        _queuedEditSending ||
        target == null ||
        message.length < 5) {
      return;
    }
    final document = _developerDocumentVariants[index - 1].suffix;
    final fingerprint =
        '$document\n${target.analysisId}\n${target.updatedAt}\n${target.version}\n${target.id}\n${target.content}\n$message';
    if (_queuedEditRequestFingerprint != fingerprint) {
      _queuedEditRequestFingerprint = fingerprint;
      _queuedEditRequestKey = _newProjectBriefRequestKey();
    }
    final topicId = _generationConversation.activeTopic.id;
    setState(() {
      _queuedEditSending = true;
      _queuedEditError = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-editor/developer/edits',
        method: 'POST',
        data: {
          'requestKey': _queuedEditRequestKey,
          'sourceAnalysisId': target.analysisId,
          'sourceUpdatedAt': target.updatedAt,
          'message': message,
          'developer': {
            'document': document,
            'version': target.version,
            'id': target.id,
            'content': target.content,
          },
        },
      );
      final analysis = response['analysis'];
      if (analysis is! Map || analysis['id'] is! String) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie potwierdził przyjęcia poprawki.',
        );
      }
      if (!mounted) return;
      _generationConversation.addMessageToTopic(topicId, (
        question: 'Tekst ${target.id}\n\n$message',
        answer:
            'Poprawka została przyjęta. Identyfikator zadania: ${analysis['id']}',
      ));
      _queuedEditMessage.clear();
      _queuedEditRequestKey = null;
      _queuedEditRequestFingerprint = null;
      setState(() {
        _developerAiJobs = [
          {'id': analysis['id'], 'status': 'QUEUED', 'message': message},
          ..._developerAiJobs.where((item) => item['id'] != analysis['id']),
        ];
      });
      await _persistGenerationTopics();
      await _refreshDeveloperAiJobs(index);
    } on Exception catch (error) {
      if (mounted) setState(() => _queuedEditError = error.toString());
    } finally {
      if (mounted) setState(() => _queuedEditSending = false);
    }
  }

  Future<void> _queueGenerationEdit() async {
    final analysisId = _activeAnalysisId;
    final target = _chatReferenceTile;
    final message = _queuedEditMessage.text.trim();
    if (_queuedEditSending ||
        analysisId == null ||
        target == null ||
        _selectedDocument != 0 ||
        !_hasCurrentDocumentTopic ||
        message.length < 5) {
      return;
    }
    final fingerprint =
        '${target.kind}\n${target.id}\n${target.label}\n$message';
    if (_queuedEditRequestFingerprint != fingerprint) {
      _queuedEditRequestFingerprint = fingerprint;
      _queuedEditRequestKey = _newProjectBriefRequestKey();
    }
    setState(() {
      _queuedEditSending = true;
      _queuedEditError = null;
    });
    try {
      final queuedMessage =
          'Element dokumentu wskazany w PDF: ${target.label}\n\nInstrukcja: $message';
      final topicId = _generationConversation.activeTopic.id;
      await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-generations/${Uri.encodeComponent(analysisId)}/edits',
        method: 'POST',
        data: {
          'requestKey': _queuedEditRequestKey,
          'targetKind': target.kind,
          'targetId': target.id,
          'message': queuedMessage,
        },
      );
      _queuedEditMessage.clear();
      _queuedEditRequestKey = null;
      _queuedEditRequestFingerprint = null;
      _generationConversation.addMessageToTopic(topicId, (
        question: queuedMessage,
        answer: 'Poprawka została przekazana do kolejki generowania.',
      ));
      await _persistGenerationTopics();
      await _refreshGenerationTiles(analysisId, force: true);
    } on Exception catch (error) {
      if (mounted) setState(() => _queuedEditError = error.toString());
    } finally {
      if (mounted) setState(() => _queuedEditSending = false);
    }
  }

  Widget _generationChatPanel() {
    final colors = Theme.of(context).colorScheme;
    final developerEdit = _completed && _selectedDocument != 0;
    final developerTarget = developerEdit
        ? _developerEditorKey.currentState?.aiTarget
        : null;
    final developerBusy = _developerAiJobs.any(
      (edit) => edit['status'] == 'QUEUED' || edit['status'] == 'RUNNING',
    );
    String statusLabel(Object? status) => switch (status) {
      'QUEUED' => 'w kolejce',
      'RUNNING' => 'AI poprawia',
      'COMPLETED' => 'gotowe',
      'FAILED' => 'nieudane — etap dokumentu zachowany',
      'UNKNOWN' => 'wynik niepotwierdzony — nie ponawiaj bez sprawdzenia',
      'PAUSED' => 'wstrzymane',
      'CANCELLED' => 'anulowane',
      _ => 'zapisano',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Chat AI · poprawki do dokumentacji',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
            ),
            IconButton(
              tooltip: 'Zwiń panel chatu',
              onPressed: () => setState(() => _generationChatOpen = false),
              icon: const Icon(Icons.keyboard_arrow_down),
            ),
          ],
        ),
        Text(
          _hasCurrentDocumentTopic
              ? _generationConversation.activeTopic.title
              : 'Nie wybrano tematu dokumentu.',
          key: const ValueKey('generation-chat-topic-selector'),
        ),
        if (_hasCurrentDocumentTopic)
          for (final message
              in _generationConversation.activeTopic.messages) ...[
            workspaceConversationBubble(
              context,
              text: message.question,
              user: true,
            ),
            workspaceConversationBubble(
              context,
              text: message.answer,
              user: false,
            ),
          ],
        if (_selectedDocument != 0 && !_completed)
          const Text(
            'Kolejka poprawek AI dla tego dokumentu podczas generowania nie jest jeszcze dostępna.',
          ),
        if (developerEdit &&
            _chatReferenceTile != null &&
            developerTarget == null)
          const Text(
            'Zapisz ręczne zmiany i zaznacz ponownie tekst przed wysłaniem poprawki.',
          ),
        if (_chatReferenceTile != null)
          InputChip(
            key: const ValueKey('generation-chat-reference'),
            avatar: const Icon(Icons.link, size: 18),
            label: Text(
              'Odniesienie z PDF: ${_chatReferenceTile!.label}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onDeleted: () => setState(() {
              _chatReferenceTile = null;
              _selectedGenerationTile = null;
              if (developerEdit) {
                _developerEditorKey.currentState?.clearAiSelection();
              } else {
                _generationPreviewInline.select(null);
              }
            }),
          )
        else
          Text(
            'Kliknij tekst bezpośrednio w PDF, aby go zaznaczyć i edytować. Zaznaczenie będzie odniesieniem dla chatu AI.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (_activeAnalysisId == null && !_completed)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Wznów generowanie, aby przekazać poprawkę do kolejki AI.',
            ),
          ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('generation-ai-edit-message'),
          controller: _queuedEditMessage,
          enabled:
              !_queuedEditSending &&
              _hasCurrentDocumentTopic &&
              ((developerEdit && !developerBusy) ||
                  (_activeAnalysisId != null && _selectedDocument == 0)),
          minLines: 2,
          maxLines: 4,
          maxLength: 1600,
          decoration: const InputDecoration(
            labelText: 'Poprawka dla wybranego kafelka',
            hintText: 'Np. dodaj szerszy widok średniowiecznej wioski i czytelne drogi.',
            border: OutlineInputBorder(),
          ),
        ),
        FilledButton.icon(
          key: const ValueKey('queue-generation-ai-edit'),
          onPressed:
              _queuedEditSending ||
                  !_hasCurrentDocumentTopic ||
                  _chatReferenceTile == null ||
                  (developerEdit
                      ? developerTarget == null || developerBusy
                      : _activeAnalysisId == null || _selectedDocument != 0)
              ? null
              : developerEdit
              ? _sendDeveloperEdit
              : _queueGenerationEdit,
          icon: const Icon(Icons.queue),
          label: Text(
            _queuedEditSending
                ? 'Dodawanie do kolejki…'
                : 'Dodaj poprawkę do kolejki AI',
          ),
        ),
        if (_queuedEditError != null)
          Text(_queuedEditError!, style: TextStyle(color: colors.error)),
        if (developerEdit)
          TextButton.icon(
            onPressed: () => _refreshDeveloperAiJobs(_selectedDocument),
            icon: const Icon(Icons.refresh),
            label: const Text('Odśwież poprawki AI'),
          ),
        if (developerEdit)
          for (final edit in _developerAiJobs)
            ListTile(
              dense: true,
              title: Text(
                edit['message'] is String
                    ? edit['message'] as String
                    : 'Poprawka AI',
              ),
              subtitle: Text(
                '${statusLabel(edit['status'])}${edit['errorMessage'] is String ? ' · ${edit['errorMessage']}' : ''}',
              ),
            ),
        for (final edit in _queuedEdits.where((_) => _selectedDocument == 0))
          ListTile(
            dense: true,
            leading: Icon(
              edit['status'] == 'COMPLETED'
                  ? Icons.check_circle_outline
                  : edit['status'] == 'FAILED'
                  ? Icons.error_outline
                  : Icons.schedule,
            ),
            title: Text(
              edit['message'] is String
                  ? edit['message']! as String
                  : 'Poprawka AI',
            ),
            subtitle: Text(statusLabel(edit['status'])),
          ),
      ],
    );
  }

  void _openGenerationChat() {
    if (!_generationChatOpen) {
      _selectGenerationDocumentTopic(_selectedDocument);
    }
    setState(() => _generationChatOpen = !_generationChatOpen);
  }

  Future<void> _publishGenerationStatus(
    String analysisId,
    String status,
  ) async {
    final stage = _activeGenerationStage ?? _pendingGenerationStage;
    await widget.onGenerationChanged?.call((
      analysisId: analysisId,
      projectId: widget.project.id,
      generationStage: stage,
      status: status,
      teamId: widget.teamId,
      teamName: widget.teamName,
      documentMode: _mode,
      approvedSpecificationId: _approvedSpecificationId,
      sourceAnalysisId: _draftSpecification == null
          ? null
          : _approvedSpecificationId,
      resumeAnalysisId: _resumeAnalysisId,
      survey: _survey(),
    ));
  }

  Future<void> _leaveGenerationInBackground() async {
    if (_activeAnalysisId == null || _draftSaving || _draftLoading) return;
    setState(() => _backgrounding = true);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final saved = await _saveDraft();
    if (!mounted) return;
    if (saved) {
      setState(() => _busy = false);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null) {
        route.navigator?.removeRoute(route);
        widget.onBackgrounded?.call();
      }
    } else {
      setState(() => _backgrounding = false);
    }
  }

  Future<void> _openBackgroundSettings() async {
    if (_backgroundSettingsLoading) return;
    setState(() => _backgroundSettingsLoading = true);
    try {
      final response = await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-background-settings',
      );
      final settings = response['settings'];
      if (settings is! Map<String, dynamic> ||
          settings['automaticApproval'] is! bool ||
          settings['resumeInterrupted'] is! bool ||
          settings['notifications'] is! bool ||
          settings['incrementTokens'] is! int ||
          settings['artworkRetryAttempts'] is! int) {
        throw const FormatException(
          'Serwer zwrócił nieprawidłowe ustawienia generatora.',
        );
      }
      if (!mounted) return;
      var automaticApproval = settings['automaticApproval'] as bool;
      var resumeInterrupted = settings['resumeInterrupted'] as bool;
      var notifications = settings['notifications'] as bool;
      var increment = '${settings['incrementTokens']}';
      var artworkRetryAttempts = settings['artworkRetryAttempts'] as int;
      var saving = false;
      String? error;
      final form = GlobalKey<FormState>();
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, update) => AlertDialog(
            title: const Text('Ustawienia generatora'),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Form(
                  key: form,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SwitchListTile(
                        key: const ValueKey('brief-auto-approval'),
                        title: const Text(
                          'Automatycznie zatwierdzaj pule tokenów',
                        ),
                        subtitle: const Text(
                          'Bez limitu dokumentu: generator może stopniowo wykorzystać całe dostępne saldo, także po zamknięciu aplikacji.',
                        ),
                        value: automaticApproval,
                        onChanged: saving
                            ? null
                            : (value) =>
                                  update(() => automaticApproval = value),
                      ),
                      if (automaticApproval)
                        TextFormField(
                          key: const ValueKey('brief-auto-increment'),
                          initialValue: increment,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Zwiększenie puli (tokeny)',
                          ),
                          onChanged: (value) => increment = value,
                          validator: (value) {
                            final number = int.tryParse(value ?? '');
                            return number == null ||
                                    number < 1 ||
                                    number > 2000000
                                ? 'Podaj liczbę całkowitą od 1 do 2 000 000.'
                                : null;
                          },
                        ),
                      DropdownButtonFormField<int>(
                        key: const ValueKey('brief-artwork-retry-attempts'),
                        initialValue: artworkRetryAttempts,
                        decoration: const InputDecoration(
                          labelText: 'Liczba prób generowania concept artu',
                        ),
                        items: [
                          for (var attempts = 1; attempts <= 4; attempts++)
                            DropdownMenuItem(
                              value: attempts,
                              child: Text(
                                '$attempts ${attempts == 1 ? 'próba' : 'próby'}',
                              ),
                            ),
                        ],
                        onChanged: saving
                            ? null
                            : (value) {
                                if (value != null) {
                                  update(() => artworkRetryAttempts = value);
                                }
                              },
                      ),
                      SwitchListTile(
                        key: const ValueKey('brief-auto-resume'),
                        title: const Text('Wznów po restarcie serwera'),
                        subtitle: const Text(
                          'Automatycznie tylko wtedy, gdy przerwanie nastąpiło przed płatnym żądaniem.',
                        ),
                        value: resumeInterrupted,
                        onChanged: saving
                            ? null
                            : (value) =>
                                  update(() => resumeInterrupted = value),
                      ),
                      SwitchListTile(
                        key: const ValueKey('brief-background-notifications'),
                        title: const Text(
                          'Powiadomienia o wyniku i problemach',
                        ),
                        subtitle: const Text(
                          'Dostępne kanały skonfigurujesz w ustawieniach powiadomień.',
                        ),
                        value: notifications,
                        onChanged: saving
                            ? null
                            : (value) => update(() => notifications = value),
                      ),
                      const Text(
                        'Zmiany dotyczą nowych zadań. Wyłączenie automatycznej zgody zatrzymuje również kolejne automatyczne pule aktywnego zadania.',
                      ),
                      if (error != null)
                        Text(
                          error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialogContext),
                child: const Text('Anuluj'),
              ),
              FilledButton(
                key: const ValueKey('save-brief-background-settings'),
                onPressed: saving
                    ? null
                    : () async {
                        if (!form.currentState!.validate()) return;
                        if (automaticApproval &&
                            settings['automaticApproval'] != true) {
                          final accepted = await showDialog<bool>(
                            context: dialogContext,
                            builder: (context) => AlertDialog(
                              title: const Text(
                                'Włączyć automatyczne wydatki?',
                              ),
                              content: const Text(
                                'Generator może bez kolejnych pytań wykorzystać całe dostępne saldo tokenów, również po zamknięciu aplikacji. Możesz wyłączyć tę zgodę w ustawieniach projektu.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.pop(context, false),
                                  child: const Text('Anuluj'),
                                ),
                                FilledButton(
                                  key: const ValueKey(
                                    'confirm-brief-automatic-spending',
                                  ),
                                  onPressed: () => Navigator.pop(context, true),
                                  child: const Text('Wyrażam zgodę'),
                                ),
                              ],
                            ),
                          );
                          if (accepted != true || !dialogContext.mounted) {
                            return;
                          }
                        }
                        update(() {
                          saving = true;
                          error = null;
                        });
                        try {
                          await widget.api.request(
                            '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-background-settings',
                            method: 'PUT',
                            data: {
                              'automaticApproval': automaticApproval,
                              'incrementTokens': automaticApproval
                                  ? int.parse(increment)
                                  : settings['incrementTokens'],
                              'resumeInterrupted': resumeInterrupted,
                              'notifications': notifications,
                              'artworkRetryAttempts': artworkRetryAttempts,
                            },
                          );
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext);
                          }
                        } on Exception catch (exception) {
                          if (dialogContext.mounted) {
                            update(() {
                              saving = false;
                              error =
                                  'Nie udało się zapisać ustawień: $exception';
                            });
                          }
                        }
                      },
                child: Text(saving ? 'Zapisywanie…' : 'Zapisz ustawienia'),
              ),
            ],
          ),
        ),
      );
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _error = 'Nie udało się odczytać ustawień generatora: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _backgroundSettingsLoading = false);
    }
  }

  Future<void> _saveGeneratedDocumentToTeam() async {
    final teamId = widget.teamId;
    final fileId = _generatedWorkspaceFileId;
    final filename = _generatedFilename;
    if (teamId == null ||
        fileId == null ||
        filename == null ||
        _teamDocumentSaving ||
        _teamDocumentSaved) {
      return;
    }
    setState(() {
      _teamDocumentSaving = true;
      _teamDocumentError = null;
    });
    try {
      final bytes = await widget.api.downloadWorkspaceFile(fileId);
      final result = await widget.api.uploadProjectPdf(
        projectId: widget.project.id,
        teamId: teamId,
        filename: filename,
        bytes: bytes,
      );
      if (result['document'] is! Map<String, dynamic>) {
        throw const ApiException(
          'INVALID_FILE_RESPONSE',
          'Serwer nie potwierdził zapisu dokumentacji zespołu.',
        );
      }
      if (!mounted) return;
      setState(() => _teamDocumentSaved = true);
      widget.api.notifyWorkspaceFilesChanged(widget.project.id);
      widget.onChanged();
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _teamDocumentError =
              'PDF powstał, ale nie udało się dodać go do dokumentów zespołu: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _teamDocumentSaving = false);
    }
  }

  Future<void> _openCompletedDocumentEditor() async {
    if (_completedAnalysisId == null) return;
    setState(() {
      _viewingSurvey = false;
      _selectedDocument = 0;
    });
  }

  Future<void> _showApprovalWelcome() async {
    if (!mounted || _approvalWelcomeShown || !_approvalRequired) return;
    _approvalWelcomeShown = true;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        key: const ValueKey('project-brief-approval-dialog'),
        title: const Text('Przejrzyj dokumentację'),
        content: const Text(
          'Przeczytaj każdy rozdział i każdy osobny PDF, a następnie zatwierdź je przyciskiem. Dokumentacja i concept arty pojawią się w załącznikach projektu dopiero po zatwierdzeniu wszystkich elementów i wybraniu „Przejdź dalej”.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Rozpocznij przegląd'),
          ),
        ],
      ),
    );
  }

  Future<void> _saveProjectBriefApproval(Map<String, dynamic> data) async {
    final analysisId = _completedAnalysisId;
    if (analysisId == null || _approvalActionBusy) return;
    setState(() {
      _approvalActionBusy = true;
      _approvalError = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-generations/${Uri.encodeComponent(analysisId)}/approval',
        method: 'POST',
        data: data,
      );
      final analysis = response['analysis'];
      final result = analysis is Map<String, dynamic>
          ? analysis['result']
          : null;
      final approval = result is Map<String, dynamic>
          ? result['projectBriefApproval']
          : null;
      if (approval is! Map<String, dynamic> ||
          approval['approvedChapterIndexes'] is! List ||
          approval['approvedDocumentKeys'] is! List ||
          approval['completed'] is! bool) {
        throw const FormatException(
          'Serwer nie potwierdził stanu zatwierdzenia dokumentacji.',
        );
      }
      if (!mounted) return;
      setState(() {
        _approvedChapterIndexes
          ..clear()
          ..addAll(
            (approval['approvedChapterIndexes']! as List).whereType<num>().map(
              (index) => index.toInt(),
            ),
          );
        _approvedDocumentKeys
          ..clear()
          ..addAll(
            (approval['approvedDocumentKeys']! as List).whereType<String>(),
          );
        _approvalComplete = approval['completed']! as bool;
      });
      if (_approvalComplete) {
        widget.api.notifyWorkspaceFilesChanged(widget.project.id);
        widget.onChanged();
        await _refreshGeneratedFiles();
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () =>
              _approvalError = 'Nie udało się zatwierdzić dokumentacji: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _approvalActionBusy = false);
    }
  }

  Future<void> _continueAfterGeneration() async {
    if (!await _confirmEditorDiscard() || !mounted) return;
    if (_approvalRequired && !_approvalComplete) {
      if (!_allApprovalItemsApproved) return;
      await _saveProjectBriefApproval({'complete': true});
      if (!mounted || !_approvalComplete) return;
    }
    final onContinue = widget.onContinue;
    if (onContinue == null) {
      Navigator.pop(context);
      return;
    }
    await onContinue();
  }

  Future<bool> _confirmEditorDiscard() async {
    if (!(await _developerEditorKey.currentState?.confirmDiscardChanges() ??
        true)) {
      return false;
    }
    return await _completedEditorKey.currentState?.confirmDiscardChanges() ??
        true;
  }

  Future<void> _refreshGeneratedFiles() async {
    try {
      final response = await widget.api.request(
        '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/files',
      );
      final rawFiles = response['files'];
      if (rawFiles is! List ||
          rawFiles.any((file) => file is! Map<String, dynamic>)) {
        throw const FormatException(
          'Serwer nie zwrócił listy załączników projektu.',
        );
      }
      if (mounted) {
        setState(() {
          _generatedFiles = rawFiles.map(parseWorkspaceFile).toList();
          _generatedFilesError = null;
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _generatedFilesError =
              'Nie udało się odświeżyć załączników projektu: $error',
        );
      }
    }
  }

  Future<void> _runGeneration({
    required String generationStage,
    String? resumeAnalysisId,
    bool acknowledgeUncertainRetry = false,
    String? approvedSpecificationId,
    String? regenerateCategory,
  }) async {
    setState(() {
      _busy = true;
      _activeGenerationStage = generationStage;
      _resumeAnalysisId = resumeAnalysisId;
      _viewingSurvey = false;
      _error = null;
      _progressMessage = null;
      _estimatedRemainingSeconds = null;
      _averageStageSeconds = null;
      _currentModel = null;
      _activeAnalysisId = null;
      if (resumeAnalysisId == null) _generationLogs.clear();
      if (resumeAnalysisId == null) _livePreviewBytes = null;
      _previewError = null;
      _statusConnectionError = null;
      _startUnconfirmed = true;
      _pendingRegenerateCategory = regenerateCategory;
      _documentRequest++;
      _selectedDocument = 0;
      _developerPreviewBytes = null;
      _developerPreviewError = null;
      _developerPreviewLoading = false;
      if (regenerateCategory != null) {
        _completed = false;
        _failedAnalysisId = resumeAnalysisId;
      }
      if (resumeAnalysisId == null) {
        _spentTokens = 0;
      }
      _lastPreviewSectionCount = -1;
      _lastPreviewVisualCount = -1;
    });
    try {
      if (!await _saveDraft()) return;
      Map<String, dynamic> response;
      try {
        response = await widget.api.request(
          '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-generations',
          method: 'POST',
          data: {
            'requestKey': _requestId,
            'mode': _mode,
            'survey': _survey(),
            'generationStage': generationStage,
            'tokenConsent': generationStage == 'specification'
                ? 'survey_analysis'
                : 'workflow',
            'workflowBudgetTokens': ?_workflowBudgetTokens,
            'documentTeamId': ?widget.teamId,
            'approvedSpecificationId': ?approvedSpecificationId,
            'resumeAnalysisId': ?resumeAnalysisId,
            'regenerateCategory': ?regenerateCategory,
            if (acknowledgeUncertainRetry) 'acknowledgeUncertainRetry': true,
          },
        );
      } on ApiException catch (error) {
        if (!(error.statusCode != null && error.statusCode! >= 500) &&
            !const {
              'SERVER_UNAVAILABLE',
              'NETWORK_ERROR',
            }.contains(error.code)) {
          rethrow;
        }
        try {
          response = await widget.api.request(
            '/workspace/projects/${Uri.encodeComponent(widget.project.id)}/brief-generations/requests/$_requestId',
          );
        } on Exception catch (verificationError) {
          throw ApiException(
            'PROJECT_BRIEF_START_UNCONFIRMED',
            'Nie potwierdzono startu generowania: $error Sprawdzenie zapisanego żądania również się nie powiodło: $verificationError. Zachowano identyfikator żądania i postęp; ponowienie użyje tego samego identyfikatora, aby nie utworzyć drugiej płatnej próby.',
          );
        }
        if (response['analysis'] == null) {
          throw ApiException(
            'PROJECT_BRIEF_START_UNCONFIRMED',
            'Nie potwierdzono startu generowania: $error. Serwer nie znalazł jeszcze zadania dla tego żądania. Zachowano postęp i identyfikator żądania; ponowienie nie utworzy drugiej próby dla tego samego identyfikatora.',
          );
        }
      }
      final initial = response['analysis'];
      if (initial is! Map<String, dynamic> || initial['id'] is! String) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie potwierdził rozpoczęcia generowania projektu.',
        );
      }
      final analysisId = initial['id']! as String;
      if (mounted) {
        setState(() {
          _activeAnalysisId = analysisId;
          _failedAnalysisId = null;
          _startUnconfirmed = false;
          _pendingRegenerateCategory = null;
          _readGenerationTokenUsage(initial);
        });
      }
      await _publishGenerationStatus(
        analysisId,
        initial['status'] is String ? initial['status']! as String : 'QUEUED',
      );
      await _saveDraft();
      await _watchGeneration(
        analysisId,
        generationStage,
        resumeAnalysisId: resumeAnalysisId,
      );
    } on Exception catch (error) {
      _handleSurveyError(error, 'Nie udało się uruchomić generowania');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _readGenerationTokenUsage(Map<String, dynamic> analysis) {
    final usage = analysis['projectBriefUsage'];
    if (usage == null) return;
    if (usage is! Map<String, dynamic> || usage['totalCostMicros'] is! num) {
      throw const FormatException(
        'Nieprawidłowe podsumowanie zużycia tokenów.',
      );
    }
    _spentTokens = (usage['totalCostMicros']! as num) / 1000;
    final timing = analysis['projectBriefTiming'];
    if (timing is Map<String, dynamic>) {
      _estimatedRemainingSeconds = timing['estimatedRemainingSeconds'] as int?;
      _averageStageSeconds = timing['averageStageSeconds'] as int?;
    }
  }

  String _formatGenerationDuration(int seconds) {
    final minutes = (seconds / 60).ceil();
    if (minutes < 60) return '$minutes min';
    return '${minutes ~/ 60} godz. ${minutes % 60} min';
  }

  Widget _documentTokenBudgetIndicator() {
    final budget = _workflowBudgetTokens;
    if (budget == null) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final progress = budget > 0 ? (_spentTokens / budget).clamp(0.0, 1.0) : 0.0;
    final spentLabel = _spentTokens.toStringAsFixed(2).replaceFirst('.', ',');
    return Semantics(
      key: const ValueKey('document-token-budget'),
      label:
          'Zużyte tokeny łącznie na ten dokument: $spentLabel z $budget zatwierdzonych tokenów',
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colors.secondaryContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.token, color: colors.onSecondaryContainer),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Zużyte tokeny łącznie na ten dokument',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: colors.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Rozliczono: $spentLabel tokenów aplikacji',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: colors.onSecondaryContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (_questionnairePath == 'edit' && _questionnaireSpentTokens > 0)
              Text(
                'AI ankiety i mapy UI: ${_questionnaireSpentTokens.toStringAsFixed(2).replaceFirst('.', ',')} tokenów (rozliczane poza pulą dokumentu).',
              ),
            Text(
              'Zatwierdzona pula maksymalna: $budget tokenów — nie przewidywane zużycie.',
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                backgroundColor: colors.surface,
                color: colors.primary,
              ),
            ),
            const Divider(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  _completed ? Icons.check_circle_outline : Icons.auto_awesome,
                  color: colors.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _completed
                            ? 'Dokumentacja gotowa'
                            : _busy
                            ? 'Bot pracuje teraz'
                            : 'Generowanie wstrzymane',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        _completed
                            ? 'PDF zapisany. Niewykorzystana pula została zwolniona.'
                            : _progressMessage ?? 'Przygotowuję kolejne etapy…',
                        key: const ValueKey('generator-current-activity'),
                      ),
                      if (_currentModel != null)
                        Text('Model bieżącego etapu: $_currentModel'),
                    ],
                  ),
                ),
              ],
            ),
            if (!_completed) ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.schedule, color: colors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      !_busy
                          ? 'Czas do ukończenia: wyliczę po wznowieniu.'
                          : _estimatedRemainingSeconds != null
                          ? 'Do ukończenia: około ${_formatGenerationDuration(_estimatedRemainingSeconds!)}'
                          : 'Szacuję czas na podstawie ukończonych etapów…',
                      key: const ValueKey('generator-time-estimate'),
                    ),
                  ),
                ],
              ),
              if (_busy && _averageStageSeconds != null)
                Padding(
                  padding: const EdgeInsets.only(left: 34, top: 4),
                  child: Text(
                    'Średni czas etapu: ${_formatGenerationDuration(_averageStageSeconds!)}. '
                    'Szacunek zmienia się wraz z tempem odpowiedzi OpenRouter.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _watchGeneration(
    String analysisId,
    String generationStage, {
    bool showBudgetPrompt = true,
    String? resumeAnalysisId,
  }) async {
    if (mounted) setState(() => _busy = true);
    var failedStatusReads = 0;
    try {
      for (var attempt = 0; attempt < 3600 && mounted; attempt += 1) {
        Map<String, dynamic> result;
        try {
          result = await widget.api.request(
            '/workspace/analyses/${Uri.encodeComponent(analysisId)}',
          );
        } on ApiException catch (error) {
          if (!error.isTransientConnectionError) rethrow;
          if (!mounted) return;
          failedStatusReads += 1;
          final retrySeconds = switch (failedStatusReads) {
            1 => 2,
            2 => 4,
            3 => 8,
            4 => 16,
            _ => 30,
          };
          setState(() {
            _statusConnectionError =
                'Utracono połączenie z podglądem statusu. Generowanie na serwerze może nadal trwać. '
                'Automatycznie sprawdzę to samo zadanie za $retrySeconds s — bez uruchamiania nowej generacji. '
                'Przyczyna: $error';
            _workerStatus = 'Brak połączenia — nie można teraz potwierdzić aktywności wykonawcy.';
          });
          await Future<void>.delayed(Duration(seconds: retrySeconds));
          continue;
        }
        if (!mounted) return;
        failedStatusReads = 0;
        if (_statusConnectionError != null) {
          setState(() => _statusConnectionError = null);
        }
        final analysis = result['analysis'];
        if (analysis is! Map<String, dynamic> ||
            analysis['status'] is! String) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Serwer zwrócił nieprawidłowy status generowania.',
          );
        }
        final status = analysis['status']! as String;
        await _publishGenerationStatus(analysisId, status);
        if (generationStage == 'generate' &&
            (status == 'QUEUED' || status == 'RUNNING')) {
          unawaited(_refreshGenerationTiles(analysisId));
        }
        if (mounted) {
          final serverTime = DateTime.tryParse(
            analysis['serverTime'] as String? ?? '',
          );
          final heartbeat = DateTime.tryParse(
            analysis['workerHeartbeatAt'] as String? ?? '',
          );
          setState(() {
            _readGenerationTokenUsage(analysis);
            _workerStatus = status == 'QUEUED'
                ? 'Zadanie czeka na wykonawcę.'
                : status != 'RUNNING'
                ? 'Status: $status · postęp zapisany na serwerze.'
                : serverTime == null || heartbeat == null
                ? 'Oczekiwanie na potwierdzenie aktywności wykonawcy.'
                : serverTime.difference(heartbeat).inSeconds > 90
                ? 'Brak świeżego sygnału wykonawcy. Zadanie może być zatrzymane — nie uruchamiaj drugiej kopii.'
                : 'Wykonawca aktywny · sygnał ${serverTime.difference(heartbeat).inSeconds.clamp(0, 9999)} s temu. '
                      'Oczekiwanie na wynik bieżącego etapu nie oznacza jeszcze zawieszenia modelu.';
          });
        }
        String? handoffProblem;
        var handoffBlocked = false;
        final automaticHandoff =
            analysis['backgroundAutomation'] == true &&
            ((status == 'COMPLETED' && generationStage == 'specification') ||
                (status == 'PAUSED' &&
                    const {
                      'PROJECT_BRIEF_CONTINUATION_REQUIRED',
                      'PROJECT_BRIEF_WALLET_REQUIRED',
                    }.contains(analysis['errorCode'])));
        if (automaticHandoff) {
          final handoff = analysis['backgroundHandoff'];
          if (handoff == null) {
            setState(() {
              _progressMessage = 'Serwer przygotowuje kolejną pulę tokenów…';
              _workerStatus = _progressMessage;
            });
            await Future<void>.delayed(const Duration(seconds: 2));
            continue;
          }
          if (handoff is! Map<String, dynamic> ||
              handoff['status'] is! String) {
            throw const FormatException(
              'Serwer zwrócił nieprawidłowy status pracy w tle.',
            );
          }
          if (handoff['status'] == 'queued') {
            final nextId = handoff['nextAnalysisId'];
            if (nextId is! String || nextId.isEmpty) {
              throw const FormatException(
                'Serwer nie podał kolejnego zadania dokumentacji.',
              );
            }
            setState(() {
              _approvedSpecificationId = generationStage == 'specification'
                  ? analysisId
                  : analysis['approvedSpecificationId'] as String?;
              _activeAnalysisId = nextId;
              _activeGenerationStage = 'generate';
              _pendingGenerationStage = 'generate';
              _resumeAnalysisId = generationStage == 'generate'
                  ? analysisId
                  : null;
              _progressMessage = 'Kontynuuję generowanie na serwerze…';
            });
            await _saveDraft();
            if (!mounted) return;
            await _watchGeneration(
              nextId,
              'generate',
              showBudgetPrompt: showBudgetPrompt,
            );
            return;
          }
          if (handoff['status'] != 'blocked' &&
              handoff['status'] != 'waiting') {
            throw const FormatException(
              'Nieznany status kontynuacji dokumentacji.',
            );
          }
          if (handoff['message'] is String) {
            handoffProblem = handoff['message'] as String;
            handoffBlocked = handoff['status'] == 'blocked';
          }
        }
        if (analysis['workflowBudgetTokens'] is int) {
          _workflowBudgetTokens = analysis['workflowBudgetTokens'] as int;
        }
        if (status == 'COMPLETED' && generationStage == 'specification') {
          final result = analysis['result'];
          final draft = result is Map<String, dynamic>
              ? result['projectBriefDraft']
              : null;
          if (draft is! Map<String, dynamic> ||
              draft['specification'] is! Map<String, dynamic> ||
              draft['citations'] is! List) {
            throw const ApiException(
              'INVALID_WORKSPACE_RESPONSE',
              'Serwer nie zwrócił propozycji specyfikacji do zatwierdzenia.',
            );
          }
          if (!mounted) return;
          setState(() {
            _draftSpecification = draft;
            _plannedArtworkCount = draft['totalArtworks'] is int
                ? draft['totalArtworks']! as int
                : null;
            _approvedSpecificationId = analysisId;
            _activeAnalysisId = null;
            _activeGenerationStage = null;
            _resumeAnalysisId = null;
            _progressMessage = null;
            _currentModel = null;
            if (!_startUnconfirmed || analysis['requestKey'] == _requestId) {
              _startUnconfirmed = false;
              _requestId = _newProjectBriefRequestKey();
            }
            _draftNotice = 'Specyfikacja jest gotowa do zatwierdzenia.';
            if (handoffProblem != null) _error = handoffProblem;
            final estimate = draft['estimatedGenerationTokens'];
            final analysisTokens = draft['analysisTokens'];
            if (estimate is int && analysisTokens is num) {
              _estimatedTokens = estimate + analysisTokens.ceil();
            }
          });
          await _saveDraft();
          if (showBudgetPrompt && !handoffBlocked && mounted) {
            setState(() => _busy = false);
            await _approveSpecification();
          }
          return;
        }
        final progressResult = analysis['result'];
        if (progressResult is Map<String, dynamic>) {
          final events = progressResult['projectBriefEvents'];
          if (events is List && mounted) {
            setState(() {
              if (status == 'RUNNING' &&
                  events.isNotEmpty &&
                  events.last is Map) {
                final last = events.last as Map;
                final at = DateTime.tryParse(last['at'] as String? ?? '');
                final server = DateTime.tryParse(
                  analysis['serverTime'] as String? ?? '',
                );
                if (at != null &&
                    server != null &&
                    server.difference(at).inSeconds > 180) {
                  _workerStatus =
                      'Brak nowego wyniku etapu od ${server.difference(at).inMinutes} min. '
                      '${_workerStatus ?? ''}';
                }
              }
              _generationLogs
                ..clear()
                ..addAll(
                  events.whereType<Map<String, dynamic>>().map((event) {
                    final phase = event['phase'];
                    if (phase is! String) {
                      throw const FormatException(
                        'Nieprawidłowy komunikat postępu generowania.',
                      );
                    }
                    final timestamp = DateTime.tryParse(
                      event['at'] as String? ?? '',
                    );
                    final time = timestamp == null
                        ? ''
                        : '${TimeOfDay.fromDateTime(timestamp.toLocal()).format(context)} · ';
                    final details = <String>[
                      if (phase == 'provider_rate_limit_wait' &&
                          event['waitSeconds'] is num)
                        'ponowienie za ${event['waitSeconds']} s',
                      if (phase == 'provider_rate_limit_wait' &&
                          event['attempt'] is num)
                        'próba ${event['attempt']}',
                      if (event['inputTokens'] is num)
                        'wejście: ${event['inputTokens']}',
                      if (event['outputTokens'] is num)
                        'wyjście: ${event['outputTokens']}',
                      if (event['durationMs'] is num)
                        'czas: ${((event['durationMs']! as num) / 1000).toStringAsFixed(1)} s',
                      if (event['model'] is String &&
                          (event['model']! as String).isNotEmpty)
                        'model: ${event['model']}',
                      if (event['complexity'] is num)
                        'złożoność: ${(event['complexity']! as num).toInt()}/5',
                      if (event['from'] is String && event['to'] is String)
                        '${event['from']} → ${event['to']}',
                      if (phase == 'visuals_completed') ...[
                        if (event['diagrams'] is num)
                          'diagramy: ${event['diagrams']}',
                        if (event['mockups'] is num)
                          'makiety: ${event['mockups']}',
                        if (event['charts'] is num)
                          'wykresy: ${event['charts']}',
                        if (event['tables'] is num)
                          'tabele: ${event['tables']}',
                      ],
                    ].join(' · ');
                    return '$time${_progressLabel(phase, chapterName: (event['chapterName'] ?? event['section']) as String?, reviewer: event['reviewer'] as String?, currentArtwork: phase.startsWith('concept_art') ? event['index'] as int? : null, totalArtworks: event['totalArtworks'] is int ? event['totalArtworks'] as int : _plannedArtworkCount, reason: event['reason'] as String?, stage: event['stage'] is String ? event['stage'] as String : null)}${details.isEmpty ? '' : ' · $details'}';
                  }),
                );
            });
          }
          final progress = progressResult['projectBriefProgress'];
          if (progress is Map<String, dynamic>) {
            final phase = progress['phase'];
            if (phase is String && mounted) {
              final completed = progress['completedSections'];
              final total = progress['totalSections'];
              final completedVisuals = progress['completedVisuals'];
              final totalVisuals = progress['totalVisuals'];
              final artworkCount = progress['completedArtworks'];
              final totalArtworks = progress['totalArtworks'];
              final currentChapter = progress['chapterName'];
              final reviewer = progress['reviewer'];
              final currentArtwork = progress['currentArtwork'];
              final label = _progressLabel(
                phase,
                completed: completed is int ? completed : null,
                total: total is int ? total : null,
                completedVisuals: completedVisuals is int
                    ? completedVisuals
                    : null,
                totalVisuals: totalVisuals is int ? totalVisuals : null,
                artworks: artworkCount is int ? artworkCount : null,
                totalArtworks: totalArtworks is int
                    ? totalArtworks
                    : _plannedArtworkCount,
                chapterName: currentChapter is String ? currentChapter : null,
                reviewer: reviewer is String ? reviewer : null,
                currentArtwork: currentArtwork is int ? currentArtwork : null,
                reason: progress['reason'] is String
                    ? progress['reason'] as String
                    : null,
                stage: progress['stage'] is String
                    ? progress['stage'] as String
                    : null,
              );
              final activeModel = progress['model'];
              final activeComplexity = progress['complexity'];
              final String? currentModel =
                  phase == 'stage_request_started' &&
                      activeModel is String &&
                      activeModel.isNotEmpty
                  ? activeComplexity is num
                        ? '$activeModel · złożoność ${activeComplexity.toInt()}/5'
                        : activeModel
                  : null;
              if (_currentModel != currentModel) {
                setState(() => _currentModel = currentModel);
              }
              if (_progressMessage != label) {
                setState(() {
                  _progressMessage = label;
                  if (_generationLogs.isEmpty ||
                      !_generationLogs.last.endsWith(label)) {
                    final timestamp = TimeOfDay.fromDateTime(DateTime.now())
                        .format(context);
                    _generationLogs.add('$timestamp · $label');
                    if (_generationLogs.length > 40) {
                      _generationLogs.removeAt(0);
                    }
                  }
                });
              }
              final visualsDone = completedVisuals is int
                  ? completedVisuals
                  : 0;
              _latestPreviewSectionCount = completed is int ? completed : -1;
              _latestPreviewVisualCount = visualsDone;
              if (generationStage == 'generate' &&
                  ((completed is int &&
                          completed > 0 &&
                          completed != _lastPreviewSectionCount) ||
                      (visualsDone > 0 &&
                          visualsDone != _lastPreviewVisualCount))) {
                unawaited(_refreshLivePreview(analysisId));
              }
            }
          }
        }
        if (status == 'COMPLETED') {
          final generated = analysis['result'];
          if (generated is! Map<String, dynamic> ||
              generated['summary'] is! String ||
              generated['file'] is! Map<String, dynamic>) {
            throw const ApiException(
              'INVALID_WORKSPACE_RESPONSE',
              'Serwer nie potwierdził zapisu opisu i pliku PDF.',
            );
          }
          final file = generated['file']! as Map<String, dynamic>;
          if (file['id'] is! String ||
              file['filename'] is! String ||
              generated['sectionCount'] is! int ||
              generated['citations'] is! List) {
            throw const ApiException(
              'INVALID_WORKSPACE_RESPONSE',
              'Serwer zwrócił niepełne dane wygenerowanego projektu.',
            );
          }
          final document = generated['document'];
          final rawSections = document is Map<String, dynamic>
              ? document['sections']
              : null;
          final approval = generated['projectBriefApproval'];
          if (approval is Map<String, dynamic> &&
              (rawSections is! List ||
                  approval['approvedChapterIndexes'] is! List ||
                  approval['approvedDocumentKeys'] is! List ||
                  approval['completed'] is! bool)) {
            throw const ApiException(
              'INVALID_WORKSPACE_RESPONSE',
              'Serwer zwrócił niepełny stan zatwierdzenia dokumentacji.',
            );
          }
          if (!mounted) return;
          _generationPreviewInline.commitEdit();
          _previewLayoutTimer?.cancel();
          final completedPreviewLayout =
              _generationPreviewChanged &&
                  _previewLayoutAnalysisId == analysisId
              ? _generationPreviewInline.layout.copy()
              : null;
          setState(() {
            _completed = true;
            _completedPreviewLayout = completedPreviewLayout;
            _completedAnalysisId = analysisId;
            _generatedSections = rawSections is List
                ? rawSections.whereType<Map<String, dynamic>>().toList()
                : [];
            _approvedChapterIndexes
              ..clear()
              ..addAll(
                approval is Map<String, dynamic>
                    ? (approval['approvedChapterIndexes']! as List)
                          .whereType<num>()
                          .map((index) => index.toInt())
                    : const <int>[],
              );
            _approvedDocumentKeys
              ..clear()
              ..addAll(
                approval is Map<String, dynamic>
                    ? (approval['approvedDocumentKeys']! as List)
                          .whereType<String>()
                    : const <String>[],
              );
            _approvalRequired = approval is Map<String, dynamic>;
            _approvalComplete = approval is! Map<String, dynamic>
                ? true
                : approval['completed']! as bool;
            _approvalWelcomeShown = false;
            _approvalError = null;
            _generatedSummary = generated['summary']! as String;
            _generatedWorkspaceFileId = file['id']! as String;
            _generatedFilename = file['filename']! as String;
            _documentRequest++;
            _selectedDocument = 0;
            _developerPreviewBytes = null;
            _developerPreviewError = null;
            _developerPreviewLoading = false;
            final developerFiles = generated['developerFiles'];
            _developerFiles = developerFiles is List
                ? developerFiles
                      .whereType<Map<String, dynamic>>()
                      .where(
                        (item) =>
                            item['documentId'] is String &&
                            item['version'] is int &&
                            (item['version'] as int) > 0 &&
                            item['title'] is String &&
                            item['suffix'] is String &&
                            item['filename'] is String,
                      )
                      .map(
                        (item) => (
                          documentId: item['documentId'] as String,
                          version: item['version'] as int,
                          title: item['title'] as String,
                          filename: item['filename'] as String,
                          suffix: item['suffix'] as String,
                        ),
                      )
                      .toList()
                : [];
            _sections = generated['sectionCount']! as int;
            _citations = (generated['citations']! as List).length;
            _generatedMode = generated['mode'] is String
                ? generated['mode']! as String
                : _mode;
            final quality = generated['quality'];
            _qualityStatus = quality is Map<String, dynamic>
                ? quality['status'] as String?
                : null;
            _qualityReviewerStatuses =
                quality is Map<String, dynamic> && quality['reviewers'] is List
                ? (quality['reviewers']! as List)
                      .whereType<Map<String, dynamic>>()
                      .map((reviewer) {
                        final role = reviewer['role'] as String?;
                        final status = reviewer['status'] as String?;
                        final label =
                            _qualityReviewerLabels[role] ?? 'Recenzja AI';
                        return '$label: ${status == 'passed' ? 'zaliczona' : 'wymaga weryfikacji'}';
                      })
                      .toList()
                : const [];
            _qualityRepairs =
                quality is Map<String, dynamic> && quality['repairs'] is List
                ? (quality['repairs']! as List)
                      .whereType<Map<String, dynamic>>()
                      .map((repair) => repair['sectionName'])
                      .whereType<String>()
                      .toList()
                : const [];
            _qualityFindings =
                quality is Map<String, dynamic> && quality['findings'] is List
                ? (quality['findings']! as List).whereType<String>().toList()
                : const [];
            _qualityRisks =
                quality is Map<String, dynamic> &&
                    quality['unresolvedRisks'] is List
                ? (quality['unresolvedRisks']! as List)
                      .whereType<String>()
                      .toList()
                : const [];
            final artworkReview = generated['artworkReview'];
            _artworkReviewStatus = artworkReview is Map<String, dynamic>
                ? artworkReview['status'] as String?
                : null;
            _artworkReviewCount =
                artworkReview is Map<String, dynamic> &&
                    artworkReview['reviewedArtworkCount'] is int
                ? artworkReview['reviewedArtworkCount']! as int
                : null;
            _artworkReviewFindings =
                artworkReview is Map<String, dynamic> &&
                    artworkReview['findings'] is List
                ? (artworkReview['findings']! as List)
                      .whereType<String>()
                      .toList()
                : const [];
            _artworkReviewRisks =
                artworkReview is Map<String, dynamic> &&
                    artworkReview['unresolvedRisks'] is List
                ? (artworkReview['unresolvedRisks']! as List)
                      .whereType<String>()
                      .toList()
                : const [];
            final totalCost = generated['totalCostMicros'];
            if (totalCost is num) _spentTokens = totalCost / 1000;
            _pageCount = generated['pageCount'] is int
                ? generated['pageCount']! as int
                : null;
            _progressMessage = null;
            _currentModel = null;
            _activeAnalysisId = null;
            _activeGenerationStage = null;
            _teamDocumentSaved = widget.teamId != null;
          });
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted) return;
          if (!_approvalRequired || _approvalComplete) {
            widget.api.notifyWorkspaceFilesChanged(widget.project.id);
          }
          widget.onChanged();
          await _refreshGeneratedFiles();
          await _refreshLivePreview(analysisId);
          if (_approvalRequired && !_approvalComplete) {
            await _selectGeneratedDocument(0);
          }
          await _saveDraft();
          if (_approvalRequired && !_approvalComplete) {
            unawaited(_showApprovalWelcome());
          }
          return;
        }
        if (status == 'FAILED' ||
            status == 'UNKNOWN' ||
            status == 'PAUSED' ||
            status == 'CANCELLED') {
          final message = analysis['errorMessage'];
          final continuation =
              analysis['errorCode'] == 'PROJECT_BRIEF_CONTINUATION_REQUIRED';
          final progressResult = analysis['result'];
          final progress = progressResult is Map<String, dynamic>
              ? progressResult['projectBriefProgress']
              : null;
          final phase = progress is Map<String, dynamic>
              ? progress['phase']
              : null;
          final resumable =
              (status == 'FAILED' ||
                  status == 'UNKNOWN' ||
                  status == 'PAUSED' ||
                  status == 'CANCELLED') &&
              generationStage == 'generate' &&
              (_approvedSpecificationId != null ||
                  (phase is String &&
                      (phase.startsWith('specification') ||
                          phase.startsWith('triage') ||
                          phase.startsWith('stage_') ||
                          phase.startsWith('model_') ||
                          phase.startsWith('chapter') ||
                          phase.startsWith('quality') ||
                          phase.startsWith('artwork') ||
                          phase.startsWith('visuals') ||
                          phase == 'concept_art_started' ||
                          phase == 'concept_art_completed')));
          final suggestedResumeId = analysis['resumeAnalysisId'];
          final resumeId = suggestedResumeId is String
              ? suggestedResumeId
              : analysisId;
          if (!_startUnconfirmed || analysis['requestKey'] == _requestId) {
            _startUnconfirmed = false;
            _requestId = _newProjectBriefRequestKey();
          }
          if (mounted) {
            setState(() {
              _failedAnalysisId = resumable || continuation ? resumeId : null;
              _resumeAnalysisId = resumeId;
              _uncertainRetry = status == 'UNKNOWN';
              _currentModel = null;
              _continuationRequired = continuation && !_startUnconfirmed;
              _pendingGenerationStage = generationStage;
              _activeAnalysisId = null;
              _activeGenerationStage = null;
              _error =
                  handoffProblem ??
                  (message is String && message.trim().isNotEmpty
                      ? message.trim()
                      : switch (status) {
                          'PAUSED' =>
                            resumable
                                ? 'Generowanie wstrzymano. Możesz wznowić zapisane zadanie.'
                                : 'Generowanie wstrzymano, ale nie ma zapisanego etapu, od którego można je wznowić.',
                          'CANCELLED' => 'Generowanie zatrzymano. Zapisane etapy i ankieta pozostają dostępne.',
                          'FAILED' => 'Serwer oznaczył generowanie jako nieudane, ale nie podał przyczyny. Dokument nie został ukończony.',
                          _ => 'Serwer nie potwierdził wyniku generowania. Sprawdź status zadania przed ponowieniem, aby uniknąć uruchomienia drugiego płatnego zadania.',
                        });
            });
          }
          await _publishGenerationStatus(analysisId, status);
          await _saveDraft();
          if (continuation && showBudgetPrompt && !handoffBlocked && mounted) {
            setState(() => _busy = false);
            await _continueWithTokens();
          }
          return;
        }
        if (status != 'QUEUED' && status != 'RUNNING') {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Serwer zwrócił nieznany status generowania.',
          );
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      if (mounted) {
        setState(() {
          _error = 'Generowanie nadal trwa. Nie ponawiaj tej samej ankiety z nowym identyfikatorem, aby nie utworzyć drugiego płatnego zadania.';
        });
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _progressLabel(
    String phase, {
    int? completed,
    int? total,
    int? completedVisuals,
    int? totalVisuals,
    int? artworks,
    int? totalArtworks,
    String? chapterName,
    String? reviewer,
    int? currentArtwork,
    String? reason,
    String? stage,
  }) {
    final description = switch (phase) {
      'source_loading_started' => 'Wczytywanie danych projektu…',
      'source_loaded' => 'Dane projektu wczytane.',
      'source_validation_completed' => 'Sprawdzanie aktualności danych…',
      'input_counting_started' => 'Przygotowywanie bezpiecznej wyceny…',
      'input_counting_completed' => 'Budżet generowania sprawdzony.',
      'openai_request_started' => 'Model pracuje nad bieżącym etapem…',
      'openai_response_received' => 'Odebrano i zapisano odpowiedź modelu.',
      'specification_ready_for_approval' =>
        'Analiza ankiety i wycena AI gotowe do zatwierdzenia.',
      'chapter_input_counting' =>
        'Przygotowuję materiały do kolejnego rozdziału.',
      'stage_request_started' => switch (stage) {
        'triage' => 'Najtańszy model ocenia złożoność i potrzebne ilustracje…',
        'chapter' => 'Model pisze rozdział dokumentacji…',
        'review' => 'Recenzent czyta dokumentację…',
        'repair' => 'Model poprawia rozdział po recenzji…',
        'visuals' => 'Model projektuje diagramy, makiety i tabele…',
        'artwork_review' => 'Krytyk sprawdza concept arty…',
        'visual_references' => 'Model analizuje wygląd przesłanych referencji…',
        _ => 'Model pracuje nad bieżącym etapem…',
      },
      'stage_response_saved' => 'Odpowiedź modelu zapisana na serwerze.',
      'stage_output_retry' =>
        stage == 'artwork_review' && reason == 'alternate_model'
            ? 'Kontrola concept artów nie była kompletna. Ponawiam ją na innym modelu; zapisany postęp i koszt pozostają zachowane.'
            : 'Odpowiedź była niekompletna. Ponawiam etap z większym limitem; zapisany postęp i koszt pozostają zachowane.',
      'provider_rate_limit_wait' => 'OpenRouter chwilowo ograniczyło tempo żądań. Czekam przed ponowieniem odrzuconego etapu; zapisane rozdziały pozostają bez zmian.',
      'stage_response_reused' =>
        'Odzyskano zapisaną odpowiedź modelu bez nowego płatnego wywołania.',
      'stage_response_reuse_unavailable' =>
        reason ?? 'Zapisana odpowiedź nie odpowiada bieżącym parametrom etapu.',
      'triage_started' => 'Najtańszy model ocenia złożoność rozdziałów i pokrycie najważniejszych elementów ilustracjami…',
      'artwork_coverage_assessed' =>
        totalArtworks == null
            ? 'Bot złożoności zaplanował wszystkie potrzebne concept arty.'
            : 'Bot złożoności zaplanował $totalArtworks concept artów, bez sztucznego limitu.',
      'visual_references_started' || 'visual_references_input_counting' => 'Analizuję perspektywę, budynki, materiały i układ UI z obrazów ankiety…',
      'visual_references_checkpointed' || 'visual_references_reused' => 'Zapisano wspólny kontekst obrazów referencyjnych dla opisów i wizualizacji.',
      'regeneration_completed_partial' => 'Wybrana kategoria została wygenerowana ponownie. Zapisano postęp; pozostałe brakujące elementy czekają na kontynuację.',
      'triage_checkpointed' ||
      'triage_reused' => 'Zapisano dobór modeli do rozdziałów.',
      'triage_skipped' => switch (reason) {
        'provider_rejected' => 'Model oceniający złożoność był niedostępny — modele zostaną dobrane według rozmiaru zadań.',
        'output_limit' || 'invalid_result' => 'Ocena złożoności była nieczytelna — modele zostaną dobrane według rozmiaru zadań.',
        _ => 'Pominięto ocenę złożoności — modele zostaną dobrane według rozmiaru zadań.',
      },
      'model_fallback' =>
        'Model był niedostępny — zlecenie przejął zapasowy model.',
      'model_escalated' => 'Odpowiedź tańszego modelu była zbyt słaba — rozdział przejmuje mocniejszy model.',
      'specification_checkpointed' ||
      'specification_reused' => 'Zapisano centralną specyfikację.',
      'chapter_started' => 'Opracowywanie systemów projektu…',
      'chapter_completed' ||
      'chapter_checkpointed' ||
      'chapter_reused' => 'Zapisano kolejny rozdział projektu.',
      'chapter_repair_started' => 'AI poprawia wskazany rozdział po recenzji…',
      'chapter_repaired' => 'Zapisano poprawiony rozdział.',
      'quality_input_counting' => 'Przygotowywanie kontroli jakości…',
      'quality_review_started' => 'Recenzent analizuje dokumentację…',
      'quality_checkpointed' ||
      'quality_reused' => 'Kontrola jakości dokumentacji zakończona.',
      'quality_recheck_started' => 'Ponowna kontrola poprawionego rozdziału…',
      'concept_art_started' => 'Generowanie concept artów…',
      'artwork_checkpointed' || 'artwork_reused' => 'Zapisano concept arty.',
      'artwork_review_input_counting' =>
        'Przygotowuję obrazy do kontroli concept artów…',
      'artwork_review_started' => 'Krytyk sprawdza spójność, kompletność i potrzebne ekrany concept artów…',
      'artwork_review_part_checkpointed' ||
      'artwork_review_part_reused' => 'Zapisano część kontroli concept artów.',
      'artwork_review_checkpointed' ||
      'artwork_review_reused' => 'Kontrola concept artów zakończona.',
      'artwork_review_completed' => 'Krytyk zakończył kontrolę concept artów.',
      'research_completed' => 'Research zakończony.',
      'visuals_started' =>
        'Projektuję diagramy, makiety ekranów, wykresy i tabele…',
      'visuals_completed' ||
      'visuals_checkpointed' ||
      'visuals_reused' => 'Zapisano diagramy i makiety rozdziału.',
      'visuals_skipped' => switch (reason) {
        'provider_rejected' => 'Model odrzucił zlecenie diagramów — dokument zostanie złożony z wizualiami wygenerowanymi z planu.',
        'output_limit' => 'Odpowiedź z diagramami była zbyt długa — ten rozdział dostanie wizualia z planu.',
        'invalid_result' => 'Odpowiedź z diagramami była nieprawidłowa — ten rozdział dostanie wizualia z planu.',
        _ => 'Pominięto diagramy dla tego rozdziału.',
      },
      'pdf_assembly_started' => 'Składanie dokumentu PDF…',
      'pdf_assembly_completed' => 'PDF gotowy, zapisywanie załączników…',
      _ => 'Generowanie dokumentacji projektu…',
    };
    final parts = <String>[];
    if (completed != null && total != null && total > 0) {
      parts.add('Rozdziały: $completed/$total');
    }
    if (completedVisuals != null && totalVisuals != null && totalVisuals > 0) {
      parts.add('Wizualia: $completedVisuals/$totalVisuals');
    }
    if (artworks != null) {
      parts.add(
        totalArtworks == null
            ? 'concept arty: $artworks'
            : 'concept arty: $artworks/$totalArtworks',
      );
    }
    if (chapterName != null && chapterName.isNotEmpty) {
      parts.add('Rozdział: $chapterName');
    }
    if (reviewer != null) {
      parts.add('Recenzent: ${_qualityReviewerLabels[reviewer] ?? reviewer}');
    }
    if (currentArtwork != null) {
      parts.add(
        totalArtworks == null
            ? 'concept art: $currentArtwork'
            : 'concept art: $currentArtwork/$totalArtworks',
      );
    }
    return parts.isEmpty ? description : '$description ${parts.join(' · ')}';
  }

  Widget _textField(
    TextEditingController controller,
    String label, {
    required int maximum,
    int minimum = 0,
    int lines = 1,
    String? hint,
    String? Function(String?)? validator,
    TextInputType? keyboardType,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      key: _fieldKey(_fieldPath(controller)),
      controller: controller,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      onChanged: (_) =>
          setState(() => _fieldErrors.remove(_fieldPath(controller))),
      enabled: !_readOnly,
      minLines: lines,
      maxLines: lines == 1 ? 1 : lines + 2,
      maxLength: maximum,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        filled: true,
        fillColor: Theme.of(context).colorScheme.surfaceContainerLow,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        alignLabelWithHint: lines > 1,
      ),
      validator: (value) =>
          _fieldErrors[_fieldPath(controller)] ??
          (validator != null
              ? validator(value)
              : minimum > 0
              ? _requiredText(value, label, minimum, maximum)
              : _optionalText(value, label, maximum)),
    ),
  );

  Widget _checks(
    String title,
    Map<String, String> options,
    Set<String> selected, {
    int? maximum,
  }) => FormField<Set<String>>(
    key: _fieldKey(selected == _selectedPlatforms ? 'platforms' : 'languages'),
    autovalidateMode: AutovalidateMode.onUserInteraction,
    validator: (_) =>
        _fieldErrors[selected == _selectedPlatforms
            ? 'platforms'
            : 'languages'] ??
        (selected.isEmpty
            ? 'Wybierz co najmniej jedną opcję.'
            : maximum != null && selected.length > maximum
            ? 'Wybierz maksymalnie $maximum opcji.'
            : null),
    builder: (field) => InputDecorator(
      decoration: InputDecoration(
        border: InputBorder.none,
        errorText: field.errorText,
        errorBorder: OutlineInputBorder(
          borderSide: BorderSide(color: Theme.of(context).colorScheme.error),
        ),
        enabledBorder: field.hasError
            ? OutlineInputBorder(
                borderSide: BorderSide(
                  color: Theme.of(context).colorScheme.error,
                ),
              )
            : InputBorder.none,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          Wrap(
            spacing: 4,
            runSpacing: 0,
            children: [
              for (final entry in options.entries)
                FilterChip(
                  label: Text(entry.value),
                  selected: selected.contains(entry.key),
                  onSelected: _readOnly
                      ? null
                      : (checked) {
                          setState(() {
                            if (checked &&
                                (maximum == null ||
                                    selected.length < maximum)) {
                              selected.add(entry.key);
                            } else {
                              selected.remove(entry.key);
                            }
                            _fieldErrors.remove(
                              selected == _selectedPlatforms
                                  ? 'platforms'
                                  : 'languages',
                            );
                            field.didChange(selected);
                            _error = null;
                          });
                        },
                ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _specificationReview() {
    final draft = _draftSpecification!;
    final specification = draft['specification'] as Map<String, dynamic>;
    final sections = (specification['sections'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final assumptions = (specification['assumptions'] as List? ?? const [])
        .whereType<String>()
        .toList();
    final decisions = (specification['decisions'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final citations = (draft['citations'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final additionalDocuments =
        (specification['additionalDocuments'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList();
    final estimatedPages = draft['estimatedPages'] is Map<String, dynamic>
        ? draft['estimatedPages']! as Map<String, dynamic>
        : const <String, dynamic>{};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Przejrzyj propozycję AI. PDF nie rozpocznie się, dopóki nie zatwierdzisz tej specyfikacji.',
        ),
        if (draft['estimatedGenerationTokens'] is int)
          Text(
            'Szacunek po analizie: około ${draft['estimatedGenerationTokens']} tokenów aplikacji za pozostałą dokumentację.',
          ),
        if (_draftNotice != null) ...[
          const SizedBox(height: 8),
          Text(_draftNotice!),
        ],
        const SizedBox(height: 8),
        Text(
          estimatedPages['target'] is int
              ? 'Orientacyjna objętość tekstu: około ${estimatedPages['target']} stron, bez limitu stron; wizualizacje są dodawane osobno. Generowanie kończy się po realizacji planu.'
              : 'Bez limitu stron. Generowanie kończy się po opisaniu wszystkich zaplanowanych systemów i referencji, bez powtarzania treści.',
        ),
        if (specification['summary'] is String)
          _previewBlock('Podsumowanie', specification['summary']! as String),
        if (specification['designSystem'] is String)
          _previewBlock(
            'Kierunek wizualny',
            specification['designSystem']! as String,
          ),
        const SizedBox(height: 8),
        const Text(
          'Planowane pliki PDF: pełna specyfikacja, GDD, architektura, UI i QA.',
        ),
        for (final document in additionalDocuments)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(document['title'] as String? ?? ''),
            subtitle: Text(
              [
                document['purpose'] as String? ?? '',
                if (document['sectionIds'] is List)
                  'Rozdziały: ${(document['sectionIds'] as List).map((id) {
                    final names = sections.where((section) => section['id'] == id);
                    return names.isNotEmpty ? names.first['name'] ?? id : id;
                  }).join(', ')}',
              ].join('\n'),
            ),
          ),
        const SizedBox(height: 8),
        Text('Plan rozdziałów (${sections.length})'),
        for (final section in sections)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(section['name']?.toString() ?? 'Rozdział'),
            subtitle: Text(section['scope']?.toString() ?? ''),
          ),
        if (assumptions.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text('Założenia wymagające uwagi'),
          for (final assumption in assumptions) Text('• $assumption'),
        ],
        if (decisions.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text('Proponowane decyzje'),
          for (final decision in decisions)
            Text(
              '• ${decision['decision'] ?? ''} — ${decision['rationale'] ?? ''}',
            ),
        ],
        if (citations.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text('Źródła researchu'),
          for (final citation in citations)
            Text('• ${citation['title'] ?? citation['url'] ?? ''}'),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy ? null : _approveSpecification,
          icon: const Icon(Icons.verified),
          label: const Text('Zatwierdź specyfikację i generuj PDF'),
        ),
        TextButton(
          onPressed: _busy
              ? null
              : () => setState(() {
                  _draftSpecification = null;
                  _approvedSpecificationId = null;
                  _requestId = _newProjectBriefRequestKey();
                  _error = null;
                }),
          child: const Text('Wróć do ankiety i popraw odpowiedzi'),
        ),
      ],
    );
  }

  Widget _previewBlock(String title, String value) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(value),
      ],
    ),
  );

  String get _pageTitle => widget.teamName == null
      ? 'Generuj projekt z ankiety'
      : 'Generuj Dokumentację Projektu z Ankiety';

  Widget _surveyProgress() {
    final labels = _questionnairePath == 'edit'
        ? _existingProjectScope == 'whole'
              ? const [
                  'Zakres',
                  'Rodzaj projektu',
                  'Pomysł i odbiorcy',
                  'Wymagania',
                  'Mapa Interface',
                  'Moduły',
                  'Pytania AI',
                ]
              : const ['Zakres', 'Zmiana', 'Moduły']
        : const [
            'Zakres',
            'Rodzaj projektu',
            'Pomysł i odbiorcy',
            'Wymagania',
            'Ankieta AI',
          ];
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Od pomysłu do dokumentacji',
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(color: colors.onPrimaryContainer),
          ),
          const SizedBox(height: 4),
          Text(
            'Opisz swoją wizję. Zapisuj postęp na dowolnym etapie i wróć, kiedy chcesz.',
            style: TextStyle(color: colors.onPrimaryContainer),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              for (var index = 0; index < labels.length; index++)
                Expanded(
                  child: Semantics(
                    key: ValueKey('survey-step-${index + 1}'),
                    container: true,
                    label:
                        'Krok ${index + 1} z ${labels.length}: ${labels[index]}, '
                        '${index == _step
                            ? 'bieżący'
                            : index < _step
                            ? 'ukończony'
                            : 'przed Tobą'}',
                    child: ExcludeSemantics(
                      child: Column(
                        children: [
                          CircleAvatar(
                            radius: 16,
                            backgroundColor: index <= _step
                                ? colors.primary
                                : colors.surface,
                            foregroundColor: index <= _step
                                ? colors.onPrimary
                                : colors.onSurface,
                            child: index < _step
                                ? const Icon(Icons.check, size: 18)
                                : Text('${index + 1}'),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            labels[index],
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(color: colors.onPrimaryContainer),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static const _regenerationLabels = {
    'illustrations': 'ilustracje',
    'references': 'referencje',
    'descriptions': 'opisy',
  };

  Widget _regenerationButtons() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 12),
      const Text('Generuj ponownie wybraną kategorię:'),
      for (final entry in _regenerationLabels.entries)
        OutlinedButton.icon(
          key: ValueKey('regenerate-${entry.key}'),
          onPressed: _busy || _startUnconfirmed
              ? null
              : () => _regenerateCategory(entry.key),
          icon: const Icon(Icons.refresh),
          label: Text('Generuj od nowa: ${entry.value}'),
        ),
    ],
  );

  Widget _restartGenerationButton() => OutlinedButton.icon(
    key: const ValueKey('restart-project-brief-generation'),
    onPressed: _canRestartGeneration ? _restartGenerationFromBeginning : null,
    icon: _restartingGeneration
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.restart_alt),
    label: Text(
      _restartingGeneration
          ? 'Usuwanie zapisanego postępu…'
          : 'Zacznij dokumentację od początku',
    ),
  );

  Future<void> _restartGenerationFromBeginning() async {
    if (!_canRestartGeneration) return;
    if (!await _confirmEditorDiscard() || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Zacząć dokumentację od początku?'),
        content: const Text(
          'Usuniemy zapisany PDF, wygenerowane ilustracje, checkpointy i poprawki z kolejki. '
          'Ankieta oraz dodane do niej zdjęcia referencyjne zostaną zachowane. '
          'Historia zużycia tokenów pozostanie w rozliczeniach.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Usuń postęp i zacznij od początku'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _restartingGeneration = true;
      _error = null;
    });
    try {
      await widget.api.restartProjectBriefGeneration(widget.project.id);
      if (!mounted) return;
      setState(() {
        _completed = false;
        _completedAnalysisId = null;
        _failedAnalysisId = null;
        _activeAnalysisId = null;
        _activeGenerationStage = null;
        _resumeAnalysisId = null;
        _approvedSpecificationId = null;
        _draftSpecification = null;
        _pendingGenerationStage = 'generate';
        _pendingRegenerateCategory = null;
        _workflowBudgetTokens = null;
        _estimatedTokens = null;
        _spentTokens = 0;
        _uncertainRetry = false;
        _continuationRequired = false;
        _startUnconfirmed = false;
        _busy = false;
        _viewingSurvey = true;
        _step = 3;
        _draftNotice = 'Postęp generowania został usunięty. Ankieta i zdjęcia referencyjne są zachowane.';
        _requestId = _newProjectBriefRequestKey();
        _generationChatOpen = false;
        _chatReferenceTile = null;
        _generationTiles = [];
        _queuedEdits = [];
        _selectedGenerationTile = null;
        _queuedEditError = null;
        _generationLogs.clear();
        _livePreviewBytes = null;
        _previewAnalysisId = null;
        _previewLayoutAnalysisId = null;
        _generationPreviewChanged = false;
        _completedPreviewLayout = null;
        _generationPreviewInline.reset();
        _previewRevision += 1;
        _previewError = null;
        _lastPreviewSectionCount = -1;
        _lastPreviewVisualCount = -1;
        _latestPreviewSectionCount = -1;
        _latestPreviewVisualCount = -1;
        _previewPage = 1;
        _generatedFilename = null;
        _generatedWorkspaceFileId = null;
        _documentRequest++;
        _developerFiles = [];
        _selectedDocument = 0;
        _developerPreviewBytes = null;
        _developerPreviewError = null;
        _developerPreviewLoading = false;
        _generatedSummary = null;
        _generatedSections = [];
        _approvedChapterIndexes.clear();
        _approvedDocumentKeys.clear();
        _approvalRequired = false;
        _approvalComplete = false;
        _approvalActionBusy = false;
        _approvalWelcomeShown = false;
        _approvalError = null;
        _generatedMode = null;
        _qualityStatus = null;
        _qualityReviewerStatuses = const [];
        _qualityRepairs = const [];
        _qualityFindings = const [];
        _qualityRisks = const [];
        _artworkReviewStatus = null;
        _artworkReviewCount = null;
        _artworkReviewFindings = const [];
        _artworkReviewRisks = const [];
        _sections = null;
        _citations = null;
        _pageCount = null;
        _plannedArtworkCount = null;
        _teamDocumentSaved = false;
        _teamDocumentError = null;
        _workerStatus = null;
        _statusConnectionError = null;
        _progressMessage = null;
        _currentModel = null;
        _queuedEditMessage.clear();
        _queuedEditSending = false;
        _queuedEditRequestKey = null;
        _queuedEditRequestFingerprint = null;
      });
      await widget.onGenerationChanged?.call(null);
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _error = 'Nie udało się zresetować dokumentacji: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _restartingGeneration = false);
    }
  }

  Future<void> _regenerateCategory(String category) async {
    if (!await _confirmEditorDiscard() || !mounted) return;
    final sourceId = _failedAnalysisId ?? _completedAnalysisId;
    if (_busy || _startUnconfirmed || sourceId == null) return;
    await _loadWallet();
    if (!mounted) return;
    final form = GlobalKey<FormState>();
    var tokenInput = '';
    String tokenLabel(num value) =>
        value.toStringAsFixed(2).replaceFirst('.', ',');
    final totalPool = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Generuj od nowa: ${_regenerationLabels[category]}'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(switch (category) {
                'illustrations' => 'Ponownie wygenerujemy concept arty postaci, budynków, obiektów i scenerii. Ekrany UI, makiety i opisy pozostaną bez zmian.',
                'references' => 'Ponownie wygenerujemy ekrany UI, makiety, diagramy, wykresy i tabele dla dostępnych opisów. Pozostałe ilustracje i teksty pozostaną bez zmian.',
                _ => 'Ponownie wygenerujemy wszystkie opisy rozdziałów i ich recenzje. Ilustracje i referencje pozostaną bez zmian; po zmianie tekstów mogą wymagać osobnej regeneracji.',
              }),
              const SizedBox(height: 12),
              const Text(
                'To płatna akcja. Poprzedni PDF zachowamy do zapisania nowej wersji. '
                'Jeżeli dokument jest nieukończony, zapiszemy wybraną kategorię i wstrzymamy pracę przed brakującymi elementami innych kategorii.',
              ),
              if (_uncertainRetry)
                const Text(
                  'OpenRouter nie potwierdziło ostatniego wywołania. Jego koszt może jeszcze zostać rozliczony; rezerwacja nie blokuje tokenów.',
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Zużyto w tym dokumencie: ${tokenLabel(_spentTokens)} tokenów',
                      ),
                      Text(
                        'Dostępne teraz na koncie: ${_availableTokens == null ? '—' : tokenLabel(_availableTokens!)} tokenów',
                      ),
                    ],
                  ),
                ),
              ),
              TextFormField(
                key: const ValueKey('regeneration-token-pool'),
                onChanged: (value) => tokenInput = value,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Nowa całkowita pula dokumentu',
                  suffixText: 'tokenów',
                  helperText: 'Wpisz łączny limit; nie sumę do dodania.',
                ),
                validator: (value) {
                  final amount = int.tryParse(value ?? '');
                  if (amount == null || amount <= 0 || amount > 9007199254740) {
                    return 'Podaj dodatnią, całkowitą liczbę tokenów.';
                  }
                  if (amount <= _spentTokens.ceil()) {
                    return 'Pula musi być większa niż ${_spentTokens.ceil()} już wykorzystanych tokenów.';
                  }
                  return null;
                },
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
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, int.parse(tokenInput));
              }
            },
            child: const Text('Zatwierdź pulę i generuj od nowa'),
          ),
        ],
      ),
    );
    if (totalPool == null || !mounted) return;
    setState(() {
      _workflowBudgetTokens = totalPool;
      _continuationRequired = false;
      _pendingGenerationStage = 'generate';
      _requestId = _newProjectBriefRequestKey();
    });
    await _runGeneration(
      generationStage: 'generate',
      resumeAnalysisId: sourceId,
      approvedSpecificationId: _approvedSpecificationId,
      acknowledgeUncertainRetry: _uncertainRetry,
      regenerateCategory: category,
    );
  }

  Widget _developerDocumentPreview({bool readOnly = false}) =>
      _developerPreviewLoading &&
          (_selectedDocument != 0 ||
              (_completed && _approvalRequired && !_approvalComplete))
      ? const Center(child: CircularProgressIndicator())
      : (_selectedDocument == 0 ? _livePreviewBytes : _developerPreviewBytes) ==
            null
      ? Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              _selectedDocument == 0
                  ? _completed && _approvalRequired && !_approvalComplete
                        ? 'Nie udało się załadować dokumentu PDF do zatwierdzenia.'
                        : 'PDF pojawi się po zapisaniu pierwszego rozdziału. Kolejne rozdziały będą dodawane w trakcie pracy.'
                  : 'Podgląd dokumentu jest niedostępny. Wybierz dokument ponownie, aby spróbować jeszcze raz.',
            ),
          ),
        )
      : PdfViewer.data(
          _selectedDocument == 0 ? _livePreviewBytes! : _developerPreviewBytes!,
          key: ValueKey(
            'project-brief-preview-$_previewRevision-$_selectedDocument',
          ),
          controller: _previewController,
          params: PdfViewerParams(
            pageOverlaysBuilder: !readOnly && _selectedDocument == 0
                ? _generationPageOverlayWidgets
                : null,
            onViewerReady: (document, controller) {
              unawaited(
                controller.goToPage(
                  pageNumber: (_selectedDocument == 0 ? _previewPage : 1).clamp(
                    1,
                    document.pages.length,
                  ),
                ),
              );
            },
          ),
          sourceName:
              'project-brief-$_previewAnalysisId-$_previewRevision-$_selectedDocument.pdf',
        );

  Widget _projectBriefApprovalChecklist() {
    final theme = Theme.of(context);
    String textOf(Map<String, dynamic> section, String key) =>
        section[key] is String ? section[key]! as String : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 24),
        Text('Zatwierdzanie dokumentacji', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        const Text(
          'Sprawdź dokument PDF w podglądzie, a następnie potwierdź każdy etap i osobny plik PDF.',
        ),
        if (_approvalError != null) ...[
          const SizedBox(height: 8),
          Text(
            _approvalError!,
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ],
        for (var index = 0; index < _generatedSections.length; index++)
          Builder(
            builder: (context) {
              final section = _generatedSections[index];
              final approved = _approvedChapterIndexes.contains(index);
              return ListTile(
                key: ValueKey('approval-chapter-$index'),
                leading: Icon(
                  approved ? Icons.check_circle : Icons.pending_outlined,
                  color: approved ? Colors.green : null,
                ),
                title: Text(
                  '${index + 1}. ${textOf(section, 'name')}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: approved ? const Text('Zatwierdzone') : null,
                trailing: approved
                    ? null
                    : FilledButton(
                        key: ValueKey('approve-chapter-$index'),
                        onPressed: _approvalActionBusy
                            ? null
                            : () => _saveProjectBriefApproval({
                                'chapterIndex': index,
                              }),
                        child: const Text('Potwierdź'),
                      ),
              );
            },
          ),
        const Divider(height: 24),
        Text('Osobne pliki PDF', style: theme.textTheme.titleSmall),
        ListTile(
          key: const ValueKey('approval-document-main'),
          title: const Text('Pełna specyfikacja'),
          subtitle: Text(
            _approvedDocumentKeys.contains('main')
                ? 'Zatwierdzone'
                : 'Wymaga zatwierdzenia',
          ),
          leading: Icon(
            _approvedDocumentKeys.contains('main')
                ? Icons.check_circle
                : Icons.picture_as_pdf_outlined,
            color: _approvedDocumentKeys.contains('main') ? Colors.green : null,
          ),
          trailing: Wrap(
            spacing: 4,
            children: [
              IconButton(
                tooltip: 'Otwórz pełną specyfikację PDF',
                onPressed: () => unawaited(_selectGeneratedDocument(0)),
                icon: const Icon(Icons.open_in_new),
              ),
              if (!_approvedDocumentKeys.contains('main'))
                OutlinedButton.icon(
                  key: const ValueKey('approve-document-main'),
                  onPressed: _approvalActionBusy
                      ? null
                      : () =>
                            _saveProjectBriefApproval({'documentKey': 'main'}),
                  icon: const Icon(Icons.check),
                  label: const Text('Zatwierdź'),
                ),
            ],
          ),
        ),
        for (var index = 0; index < _developerDocumentVariants.length; index++)
          if (_developerFile(index) case final document?)
            ListTile(
              key: ValueKey('approval-document-${document.title}'),
              title: Text(document.title),
              subtitle: Text(
                _approvedDocumentKeys.contains(
                      _developerDocumentVariants[index].suffix,
                    )
                    ? 'Zatwierdzone'
                    : 'Wymaga zatwierdzenia',
              ),
              leading: Icon(
                _approvedDocumentKeys.contains(
                      _developerDocumentVariants[index].suffix,
                    )
                    ? Icons.check_circle
                    : Icons.picture_as_pdf_outlined,
                color:
                    _approvedDocumentKeys.contains(
                      _developerDocumentVariants[index].suffix,
                    )
                    ? Colors.green
                    : null,
              ),
              trailing: Wrap(
                spacing: 4,
                children: [
                  IconButton(
                    tooltip: 'Otwórz ${document.title}',
                    onPressed: () =>
                        unawaited(_selectGeneratedDocument(index + 1)),
                    icon: const Icon(Icons.open_in_new),
                  ),
                  if (!_approvedDocumentKeys.contains(
                    _developerDocumentVariants[index].suffix,
                  ))
                    OutlinedButton.icon(
                      key: ValueKey(
                        'approve-document-${_developerDocumentVariants[index].suffix}',
                      ),
                      onPressed: _approvalActionBusy
                          ? null
                          : () => _saveProjectBriefApproval({
                              'documentKey':
                                  _developerDocumentVariants[index].suffix,
                            }),
                      icon: const Icon(Icons.check),
                      label: const Text('Zatwierdź'),
                    ),
                ],
              ),
            ),
        if (_allApprovalItemsApproved && !_approvalComplete)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'Wszystkie elementy zatwierdzone. Wybierz „Przejdź dalej”, aby zapisać je w projekcie.',
            ),
          ),
      ],
    );
  }

  Widget _generationWorkspace() {
    final colors = Theme.of(context).colorScheme;
    final activity = Card(
      key: const ValueKey('generation-activity-panel'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: ListView(
          children: [
            _documentTokenBudgetIndicator(),
            const SizedBox(height: 16),
            Text(
              'Asystent dokumentacji',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Rzeczywiste etapy pracy bota, nie wewnętrzny tok rozumowania.',
            ),
            if (_activeAnalysisId != null && _busy) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const ValueKey('background-generation-action'),
                onPressed: _draftSaving || _draftLoading || _backgrounding
                    ? null
                    : _leaveGenerationInBackground,
                icon: const Icon(Icons.open_in_new),
                label: Text(
                  _backgrounding ? 'Zapisywanie…' : 'Kontynuuj w tle',
                ),
              ),
            ],
            if (_busy) ...[
              const SizedBox(height: 16),
              const Text(
                'Trwa generowanie dokumentacji',
                key: ValueKey('document-generation-progress'),
              ),
            ],
            const SizedBox(height: 8),
            const Divider(height: 24),
            if (_workerStatus != null) Text(_workerStatus!),
            if (_statusConnectionError != null)
              Text(
                _statusConnectionError!,
                style: TextStyle(color: colors.error),
              ),
            if (_error != null)
              Text(_error!, style: TextStyle(color: colors.error)),
            if (_continuationRequired)
              FilledButton.icon(
                onPressed: _busy ? null : _continueWithTokens,
                icon: const Icon(Icons.token),
                label: const Text('Ustaw nową pulę i wznów'),
              ),
            if (_failedAnalysisId != null && !_continuationRequired)
              FilledButton.icon(
                onPressed: _busy ? null : _resume,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Wznów od zapisanego etapu'),
              ),
            if (!_busy && _failedAnalysisId != null)
              TextButton.icon(
                onPressed: () => setState(() {
                  _viewingSurvey = true;
                  _step = 0;
                }),
                icon: const Icon(Icons.assignment_outlined),
                label: const Text('Wróć do ankiety'),
              ),
            if (!_busy && _failedAnalysisId != null) _regenerationButtons(),
            if (_canRestartGeneration) _restartGenerationButton(),
            if (_completed && (!_approvalRequired || _approvalComplete))
              _regenerationButtons(),
            if (_completed && _approvalRequired && !_approvalComplete)
              _projectBriefApprovalChecklist(),
            if (_activeAnalysisId != null) ...[
              if (!_busy)
                FilledButton.icon(
                  onPressed: () => _watchGeneration(
                    _activeAnalysisId!,
                    _activeGenerationStage!,
                  ),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Sprawdź status generowania'),
                ),
              if (_activeGenerationStage == 'generate')
                OutlinedButton.icon(
                  onPressed: () => _controlGeneration('pause'),
                  icon: const Icon(Icons.pause),
                  label: const Text('Wstrzymaj po zapisaniu etapu'),
                ),
              TextButton.icon(
                onPressed: () => _controlGeneration('cancel'),
                icon: const Icon(Icons.cancel_outlined),
                label: const Text('Anuluj generowanie'),
              ),
            ],
            for (final entry in _generationLogs)
              Padding(
                padding: const EdgeInsets.only(bottom: 12, top: 8),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(entry),
                ),
              ),
          ],
        ),
      ),
    );
    final preview = Card(
      key: const ValueKey('generation-pdf-preview'),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_completed || (_approvalRequired && !_approvalComplete))
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const Icon(Icons.picture_as_pdf_outlined),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _selectedDocument == 0
                          ? _completed &&
                                    _approvalRequired &&
                                    !_approvalComplete
                                ? 'Dokument PDF do zatwierdzenia'
                                : 'Dokument PDF · kliknij kafelek, aby zaznaczyć lub edytować tekst'
                          : 'Dokument PDF · podgląd dokumentu deweloperskiego',
                    ),
                  ),
                  if ((_completed && _approvalRequired && !_approvalComplete) ||
                      (!_completed &&
                          (_activeAnalysisId != null ||
                              _failedAnalysisId != null)))
                    IconButton(
                      tooltip: 'Odśwież PDF',
                      onPressed: () {
                        if (_completed &&
                            _approvalRequired &&
                            !_approvalComplete) {
                          unawaited(_selectGeneratedDocument(0));
                        } else if (_selectedDocument == 0) {
                          _refreshLivePreview(
                            (_activeAnalysisId ?? _failedAnalysisId)!,
                          );
                        } else {
                          _selectGeneratedDocument(_selectedDocument);
                        }
                      },
                      icon: const Icon(Icons.refresh),
                    ),
                ],
              ),
            ),
          if (_activeGenerationStage == 'generate' ||
              _failedAnalysisId != null ||
              _completed)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Wrap(
                key: const ValueKey('generated-document-selector'),
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    key: const ValueKey('generated-document-0'),
                    label: const Text('Pełna specyfikacja'),
                    selected: _selectedDocument == 0,
                    selectedColor: const Color(0xff15803d),
                    checkmarkColor: Colors.white,
                    labelStyle: _selectedDocument == 0
                        ? const TextStyle(color: Colors.white)
                        : null,
                    onSelected: (_) => unawaited(_selectGeneratedDocument(0)),
                  ),
                  for (var i = 0; i < _developerDocumentVariants.length; i++)
                    ChoiceChip(
                      key: ValueKey('generated-document-${i + 1}'),
                      label: Text(_developerDocumentVariants[i].title),
                      selected: _selectedDocument == i + 1,
                      selectedColor: const Color(0xff15803d),
                      checkmarkColor: Colors.white,
                      labelStyle: _selectedDocument == i + 1
                          ? const TextStyle(color: Colors.white)
                          : null,
                      onSelected: _completed && _developerFile(i) == null
                          ? null
                          : (_) => unawaited(_selectGeneratedDocument(i + 1)),
                    ),
                ],
              ),
            ),
          if (_completed)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('download-selected-document'),
                      onPressed: _downloadSelectedDocument,
                      icon: const Icon(Icons.download),
                      label: const Text('Pobierz wybrany PDF'),
                    ),
                  ],
                ),
              ),
            ),
          if (_completed && _artworkReviewStatus != null)
            Padding(
              key: const ValueKey('artwork-review-report'),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Kontrola concept artów: ${_artworkReviewStatus == 'passed' ? 'zaliczona' : 'wymaga weryfikacji'}${_artworkReviewCount == null ? '' : ' · sprawdzono $_artworkReviewCount'}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  for (final finding in _artworkReviewFindings)
                    Text('• $finding'),
                  for (final risk in _artworkReviewRisks)
                    Text('• Ryzyko: $risk'),
                ],
              ),
            ),
          if (_generationTileSyncing && _generationTiles.isEmpty)
            const LinearProgressIndicator(),
          if (_selectedDocument != 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                _completed
                    ? _approvalRequired && !_approvalComplete
                          ? 'Podgląd dokumentu do zatwierdzenia.'
                          : 'Zmiany dotyczą wyłącznie wybranego dokumentu PDF.'
                    : 'Podgląd częściowy odświeża się po zapisaniu kolejnego rozdziału.',
              ),
            ),
          if ((!(_completed && _selectedDocument == 0) ||
                  (_approvalRequired && !_approvalComplete)) &&
              (_selectedDocument == 0
                      ? _previewError
                      : _developerPreviewError) !=
                  null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                (_selectedDocument == 0
                    ? _previewError
                    : _developerPreviewError)!,
                style: TextStyle(color: colors.error),
              ),
            ),
          if (_selectedDocument != 0 && _developerPreviewError != null)
            TextButton(
              onPressed: () => _selectGeneratedDocument(_selectedDocument),
              child: const Text('Ponów podgląd'),
            ),
          Expanded(
            child: _completed
                ? _approvalRequired && !_approvalComplete
                      ? _developerDocumentPreview(readOnly: true)
                      : IndexedStack(
                          index: _selectedDocument == 0 ? 0 : 1,
                          sizing: StackFit.expand,
                          children: [
                            PdfEditorModule.projectBrief(
                              editorKey: _completedEditorKey,
                              api: widget.api,
                              project: widget.project,
                              embedded: true,
                              lockDocumentTopic: true,
                              activeDocument: _selectedDocument == 0,
                              avoidBottomRightOverlay: true,
                              documentChatOpen: _generationChatOpen,
                              onDocumentChatOpenChanged: (open) {
                                setState(() => _generationChatOpen = open);
                              },
                              assistantConversation: _generationConversation,
                              initialLayout: _completedPreviewLayout,
                              initialLayoutAnalysisId: _completedAnalysisId,
                              onChanged: widget.onChanged,
                              onDocumentSaved: (fileId) {
                                setState(
                                  () => _generatedWorkspaceFileId = fileId,
                                );
                                unawaited(_refreshGeneratedFiles());
                              },
                            ),
                            _selectedDocument == 0
                                ? const SizedBox.expand()
                                : WorkspaceProjectBriefDeveloperEditor(
                                    key: _developerEditorKey,
                                    api: widget.api,
                                    projectId: widget.project.id,
                                    document:
                                        _developerDocumentVariants[_selectedDocument -
                                                1]
                                            .suffix,
                                    fallbackPdf: _developerPreviewBytes,
                                    onLoaded:
                                        (
                                          document,
                                          analysisId,
                                          updatedAt,
                                          version,
                                        ) {
                                          if (_selectedDocument == 0 ||
                                              _developerDocumentVariants[_selectedDocument -
                                                          1]
                                                      .suffix !=
                                                  document) {
                                            return;
                                          }
                                          final suffix =
                                              _developerDocumentVariants[_selectedDocument -
                                                      1]
                                                  .suffix;
                                          if (_completedEditorKey.currentState
                                                  ?.hasDifferentSource(
                                                    analysisId,
                                                    updatedAt,
                                                  ) ??
                                              false) {
                                            _mainDocumentSourceRevision++;
                                          }
                                          setState(() {
                                            _developerFiles = [
                                              for (final item
                                                  in _developerFiles)
                                                if (item.suffix == suffix)
                                                  (
                                                    documentId: item.documentId,
                                                    version: version,
                                                    title: item.title,
                                                    filename: item.filename,
                                                    suffix: item.suffix,
                                                  )
                                                else
                                                  item,
                                            ];
                                          });
                                        },
                                    onSelectionChanged: (block) {
                                      final index = _selectedDocument;
                                      WidgetsBinding.instance
                                          .addPostFrameCallback((_) {
                                            if (!mounted ||
                                                index != _selectedDocument ||
                                                index == 0) {
                                              return;
                                            }
                                            setState(() {
                                              _chatReferenceTile =
                                                  block != null &&
                                                      block.aiTarget
                                                  ? (
                                                      kind: 'developer-text',
                                                      id: block.id,
                                                      label: block.displayLabel,
                                                    )
                                                  : null;
                                            });
                                          });
                                    },
                                    onSaved: (version) {
                                      _mainDocumentSourceRevision++;
                                      final suffix =
                                          _developerDocumentVariants[_selectedDocument -
                                                  1]
                                              .suffix;
                                      setState(() {
                                        _developerFiles = [
                                          for (final item in _developerFiles)
                                            if (item.suffix == suffix)
                                              (
                                                documentId: item.documentId,
                                                version: version,
                                                title: item.title,
                                                filename: item.filename,
                                                suffix: item.suffix,
                                              )
                                            else
                                              item,
                                        ];
                                      });
                                      widget.api.notifyWorkspaceFilesChanged(
                                        widget.project.id,
                                      );
                                      widget.onChanged();
                                      unawaited(_refreshGeneratedFiles());
                                    },
                                  ),
                          ],
                        )
                : _developerDocumentPreview(),
          ),
        ],
      ),
    );
    return Padding(
      key: const ValueKey('project-brief-generation-workspace'),
      padding: const EdgeInsets.all(12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 850;
          const minNarrowActivityHeight = 120.0;
          const minNarrowPreviewHeight = 480.0;
          const narrowPanelSpacing = 8.0;
          final narrowActivityHeight = max(
            minNarrowActivityHeight,
            min(
              constraints.maxHeight * 0.5,
              constraints.maxHeight -
                  minNarrowPreviewHeight -
                  narrowPanelSpacing,
            ),
          );
          final content = wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: constraints.maxWidth * 0.36,
                      child: activity,
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: preview),
                  ],
                )
              : SingleChildScrollView(
                  child: SizedBox(
                    height: max(
                      constraints.maxHeight,
                      minNarrowActivityHeight +
                          narrowPanelSpacing +
                          minNarrowPreviewHeight,
                    ),
                    child: Column(
                      children: [
                        SizedBox(height: narrowActivityHeight, child: activity),
                        const SizedBox(height: narrowPanelSpacing),
                        Expanded(child: preview),
                      ],
                    ),
                  ),
                );
          final chatWidth = min(
            440.0,
            max(
              0.0,
              (wide ? constraints.maxWidth * 0.36 : constraints.maxWidth) - 24,
            ),
          );
          final chatHeight = min(
            680.0,
            max(
              0.0,
              (wide ? constraints.maxHeight : narrowActivityHeight) - 24,
            ),
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              content,
              if (_generationChatOpen && _canOpenGenerationChat)
                Positioned(
                  left: 12,
                  top: 12,
                  width: chatWidth,
                  height: chatHeight,
                  child: Material(
                    key: const ValueKey('project-brief-ai-chat-panel'),
                    elevation: 18,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    color: Theme.of(context).colorScheme.surface,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: min(132, max(100, chatWidth * .25)),
                          child: WorkspaceAssistantTopicSidebar(
                            conversation: _generationConversation,
                          ),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          child: SingleChildScrollView(
                            padding: EdgeInsets.fromLTRB(
                              12,
                              10,
                              12,
                              16 + MediaQuery.viewInsetsOf(context).bottom,
                            ),
                            child: _generationChatPanel(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_canOpenGenerationChat)
                Positioned(
                  right: 12,
                  top: max(0, (constraints.maxHeight - 48) / 2),
                  child: FloatingActionButton.small(
                    key: const ValueKey('project-brief-ai-chat-bubble'),
                    heroTag: 'project-brief-ai-chat-bubble',
                    tooltip: _generationChatOpen
                        ? 'Zminimalizuj chat'
                        : 'Otwórz chat AI',
                    onPressed: () {
                      if (_generationChatOpen) {
                        FocusScope.of(context).unfocus();
                      }
                      _openGenerationChat();
                    },
                    child: Icon(
                      _generationChatOpen
                          ? Icons.keyboard_arrow_down
                          : Icons.chat_bubble_outline,
                    ),
                  ),
                ),
              if (_completed && _allApprovalItemsApproved)
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: FilledButton.icon(
                    key: const ValueKey('continue-after-project-brief'),
                    onPressed: _approvalActionBusy
                        ? null
                        : _continueAfterGeneration,
                    icon: const Icon(Icons.arrow_forward),
                    label: Text(
                      _approvalRequired || widget.onContinue != null
                          ? 'Przejdź dalej'
                          : 'Zamknij generator',
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _navigation() => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.maybePop(context),
          child: Text(_completed ? 'Zamknij' : 'Anuluj'),
        ),
        if (!_completed)
          OutlinedButton.icon(
            onPressed: _draftSaving || _draftLoading
                ? null
                : () => _saveDraft(),
            icon: const Icon(Icons.save_outlined),
            label: Text(_draftSaving ? 'Zapisywanie…' : 'Zapisz stan ankiety'),
          ),
        if (!_busy && !_completed)
          OutlinedButton.icon(
            onPressed: _draftLoading ? null : _recoverSavedGeneration,
            icon: const Icon(Icons.restore),
            label: const Text('Odzyskaj zapisany postęp'),
          ),
        if (_viewingSurvey && _failedAnalysisId != null)
          FilledButton.icon(
            onPressed: () => setState(() => _viewingSurvey = false),
            icon: const Icon(Icons.arrow_forward),
            label: const Text('Wróć do generowania'),
          ),
        if (_draftNotice != null && !_completed)
          Text(_draftNotice!, style: Theme.of(context).textTheme.bodySmall),
        if (!_completed &&
            (_draftSpecification == null || _viewingSurvey) &&
            (_failedAnalysisId == null || _viewingSurvey)) ...[
          if (_step > 0 ||
              _showProjectModeChoice ||
              _showExistingProjectScopeChoice)
            OutlinedButton.icon(
              onPressed: _busy ? null : _previousStep,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Wstecz'),
            ),
          if (!_showProjectModeChoice &&
              !_showExistingProjectScopeChoice &&
              (_step < _lastQuestionnaireStep || _canAdvanceUiMap))
            FilledButton.icon(
              onPressed: _busy ? null : _nextStep,
              icon: const Icon(Icons.arrow_forward),
              label: const Text('Dalej'),
            )
          else if (!_showProjectModeChoice &&
              !_showExistingProjectScopeChoice &&
              _failedAnalysisId == null)
            FilledButton.icon(
              onPressed: _busy || _adaptiveLoading || _activeAnalysisId != null
                  ? null
                  : _submit,
              icon: const Icon(Icons.auto_awesome),
              label: Text(
                _busy
                    ? 'Analizowanie…'
                    : 'Rozpocznij analizę ankiety i generowanie dokumentacji',
              ),
            ),
          if (!_showProjectModeChoice && !_showExistingProjectScopeChoice)
            Text(
              'Etap ${_step + 1} z ${_lastQuestionnaireStep + 1}',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => WorkspaceAiRecoveryMonitor(
    api: widget.api,
    mode: WorkspaceAiRecoveryMode.projectBrief,
    operationId: _activeAnalysisId ?? _failedAnalysisId,
    child: _buildPage(context),
  );

  Widget _buildPage(BuildContext context) =>
      _step == 4 &&
          _questionnairePath == 'edit' &&
          _existingProjectScope == 'whole' &&
          _uiMapSubstep == 1 &&
          !_showGeneration
      ? _uiMapEditor()
      : PopScope(
          canPop:
              (!_busy || _backgrounding) &&
              (!_completed || _selectedDocument == 0),
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop || !_completed || _selectedDocument == 0 || _busy) {
              return;
            }
            if (await _confirmEditorDiscard() && context.mounted) {
              Navigator.of(context).pop();
            }
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Scaffold(
                key: const ValueKey('project-brief-generator-page'),
                appBar: AppBar(
                  automaticallyImplyLeading: false,
                  toolbarHeight: 72,
                  leading: IconButton(
                    tooltip: 'Wróć',
                    onPressed: _busy ? null : () => Navigator.maybePop(context),
                    icon: const Icon(Icons.arrow_back),
                  ),
                  title: Text(
                    _pageTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  actions: [
                    IconButton(
                      key: const ValueKey('brief-background-settings'),
                      tooltip: 'Ustawienia generatora',
                      onPressed: _backgroundSettingsLoading
                          ? null
                          : _openBackgroundSettings,
                      icon: const Icon(Icons.settings_outlined),
                    ),
                    if (!_completed)
                      IconButton(
                        tooltip: 'Zapisz stan ankiety',
                        onPressed: _draftLoading || _draftSaving || _busy
                            ? null
                            : () => _saveDraft(),
                        icon: const Icon(Icons.save_outlined),
                      ),
                    const SizedBox(width: 12),
                  ],
                ),
                body: _showGeneration
                    ? _generationWorkspace()
                    : SafeArea(
                        top: false,
                        child: LayoutBuilder(
                          builder: (context, constraints) => Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 1000),
                              child: SizedBox(
                                height: constraints.maxHeight,
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    children: [
                                      if (!_completed &&
                                          _draftSpecification == null)
                                        _surveyProgress(),
                                      Expanded(
                                        child: SingleChildScrollView(
                                          child: Center(
                                            child: ConstrainedBox(
                                              constraints: const BoxConstraints(
                                                maxWidth: 680,
                                              ),
                                              child: Form(
                                                key: _form,
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment
                                                          .stretch,
                                                  children: [
                                                    if (_completed) ...[
                                                      const Icon(
                                                        Icons.task_alt,
                                                        size: 40,
                                                        color: Colors.green,
                                                      ),
                                                      Text(
                                                        widget.teamName == null
                                                            ? 'Projekt został wygenerowany. Krótki opis zastąpił poprzedni opis projektu, a PDF jest już zapisany w załącznikach.'
                                                            : 'Dokumentacja projektu została wygenerowana z ankiety dla zespołu „${widget.teamName}”.',
                                                      ),
                                                      if (_generatedFilename !=
                                                          null)
                                                        Text(
                                                          'PDF: $_generatedFilename',
                                                        ),
                                                      const SizedBox(height: 8),
                                                      const Text(
                                                        'Załączniki projektu:',
                                                      ),
                                                      if (_generatedFilesError !=
                                                          null)
                                                        Text(
                                                          _generatedFilesError!,
                                                          style: TextStyle(
                                                            color: Theme.of(
                                                              context,
                                                            ).colorScheme.error,
                                                          ),
                                                        ),
                                                      WorkspaceFilesPanel(
                                                        key: ValueKey(
                                                          'generated-project-files-${widget.project.id}',
                                                        ),
                                                        api: widget.api,
                                                        collection: 'projects',
                                                        ownerId:
                                                            widget.project.id,
                                                        files: _generatedFiles,
                                                        onChanged:
                                                            widget.onChanged,
                                                        editablePdfId:
                                                            _generatedWorkspaceFileId,
                                                        onEditPdf: (_) {
                                                          unawaited(
                                                            _openCompletedDocumentEditor(),
                                                          );
                                                        },
                                                      ),
                                                      _regenerationButtons(),
                                                      _restartGenerationButton(),
                                                      if (widget.teamId !=
                                                          null) ...[
                                                        if (_teamDocumentSaving)
                                                          const LinearProgressIndicator(),
                                                        if (_teamDocumentSaved)
                                                          const Text(
                                                            'PDF został automatycznie zapisany w dokumentach tego zespołu.',
                                                          ),
                                                        if (_teamDocumentError !=
                                                            null) ...[
                                                          Text(
                                                            _teamDocumentError!,
                                                            style: TextStyle(
                                                              color: Theme.of(
                                                                context,
                                                              ).colorScheme.error,
                                                            ),
                                                          ),
                                                          OutlinedButton.icon(
                                                            onPressed:
                                                                _busy ||
                                                                    _teamDocumentSaving
                                                                ? null
                                                                : _saveGeneratedDocumentToTeam,
                                                            icon: const Icon(
                                                              Icons
                                                                  .save_outlined,
                                                            ),
                                                            label: const Text(
                                                              'Ponów zapis w dokumentach zespołu',
                                                            ),
                                                          ),
                                                        ],
                                                      ],
                                                      if (_sections != null &&
                                                          _citations != null)
                                                        Text(
                                                          'Tryb: ${_documentModes[_generatedMode] ?? 'Podstawowy'} · systemy: $_sections · strony: ${_pageCount ?? '—'} · źródła researchu: $_citations',
                                                        ),
                                                      _documentTokenBudgetIndicator(),
                                                      if (_qualityStatus !=
                                                          null)
                                                        Text(
                                                          _qualityStatus ==
                                                                  'passed'
                                                              ? 'Kontrola jakości: zaliczona'
                                                              : 'Kontrola jakości: wymaga weryfikacji',
                                                        ),
                                                      if (_qualityReviewerStatuses
                                                          .isNotEmpty) ...[
                                                        const SizedBox(
                                                          height: 8,
                                                        ),
                                                        const Text(
                                                          'Recenzje specjalistyczne:',
                                                        ),
                                                        for (final reviewer
                                                            in _qualityReviewerStatuses)
                                                          Text('• $reviewer'),
                                                      ],
                                                      if (_qualityRepairs
                                                          .isNotEmpty) ...[
                                                        const SizedBox(
                                                          height: 8,
                                                        ),
                                                        const Text(
                                                          'Rozdziały poprawione po kontroli:',
                                                        ),
                                                        for (final repair
                                                            in _qualityRepairs)
                                                          Text('• $repair'),
                                                      ],
                                                      if (_qualityFindings
                                                          .isNotEmpty) ...[
                                                        const SizedBox(
                                                          height: 8,
                                                        ),
                                                        const Text(
                                                          'Ustalenia kontroli jakości:',
                                                        ),
                                                        for (final finding
                                                            in _qualityFindings)
                                                          Text('• $finding'),
                                                      ],
                                                      if (_qualityRisks
                                                          .isNotEmpty) ...[
                                                        const SizedBox(
                                                          height: 8,
                                                        ),
                                                        const Text(
                                                          'Ryzyka do rozstrzygnięcia:',
                                                        ),
                                                        for (final risk
                                                            in _qualityRisks)
                                                          Text('• $risk'),
                                                      ],
                                                      if (_artworkReviewStatus !=
                                                          null) ...[
                                                        const SizedBox(
                                                          height: 12,
                                                        ),
                                                        Text(
                                                          'Kontrola concept artów: ${_artworkReviewStatus == 'passed' ? 'zaliczona' : 'wymaga weryfikacji'}${_artworkReviewCount == null ? '' : ' · sprawdzono $_artworkReviewCount'}',
                                                        ),
                                                        if (_artworkReviewFindings
                                                            .isNotEmpty) ...[
                                                          const SizedBox(
                                                            height: 8,
                                                          ),
                                                          const Text(
                                                            'Ustalenia krytyka concept artów:',
                                                          ),
                                                          for (final finding
                                                              in _artworkReviewFindings)
                                                            Text('• $finding'),
                                                        ],
                                                        if (_artworkReviewRisks
                                                            .isNotEmpty) ...[
                                                          const SizedBox(
                                                            height: 8,
                                                          ),
                                                          const Text(
                                                            'Ryzyka wizualne do rozstrzygnięcia:',
                                                          ),
                                                          for (final risk
                                                              in _artworkReviewRisks)
                                                            Text('• $risk'),
                                                        ],
                                                      ],
                                                      if (_generatedSummary !=
                                                          null) ...[
                                                        const SizedBox(
                                                          height: 8,
                                                        ),
                                                        SelectableText(
                                                          _generatedSummary!,
                                                        ),
                                                      ],
                                                      const SizedBox(
                                                        height: 12,
                                                      ),
                                                      FilledButton.icon(
                                                        onPressed: () async {
                                                          final onContinue =
                                                              widget.onContinue;
                                                          if (onContinue ==
                                                              null) {
                                                            Navigator.pop(
                                                              context,
                                                            );
                                                            return;
                                                          }
                                                          await onContinue();
                                                        },
                                                        icon: const Icon(
                                                          Icons.arrow_forward,
                                                        ),
                                                        label: Text(
                                                          widget.onContinue ==
                                                                  null
                                                              ? 'Zamknij generator'
                                                              : 'Dokumentacja jest gotowa — przejdź do Botów',
                                                        ),
                                                      ),
                                                    ] else if (_draftSpecification !=
                                                            null &&
                                                        !_viewingSurvey) ...[
                                                      _specificationReview(),
                                                    ] else ...[
                                                      if (_viewingSurvey &&
                                                          _failedAnalysisId !=
                                                              null) ...[
                                                        const Text(
                                                          'To podgląd ankiety przerwanego generowania. Pola są tylko do odczytu, aby zachować zgodność z zapisanymi rozdziałami. Wróć do generowania, aby kontynuować bez utraty postępu.',
                                                        ),
                                                        const SizedBox(
                                                          height: 12,
                                                        ),
                                                      ],
                                                      Text(
                                                        _questionnairePath ==
                                                                'edit'
                                                            ? 'Uzupełnij ankietę zmian dla projektu „${widget.project.name}”. Wybrane informacje i moduły trafią do tej samej dokumentacji projektu.'
                                                            : widget.teamName ==
                                                                  null
                                                            ? 'To dodatkowa, dobrowolna opcja. Wygeneruje opis, szczegółowe systemy z opisami UI/UX oraz referencje zaplanowane przez AI dla projektu. Nie zmieni zespołów ani zadań.'
                                                            : 'Wypełnij ankietę, aby wygenerować dokumentację projektu i zapisać jej PDF w dokumentach zespołu „${widget.teamName}”.',
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .bodyMedium,
                                                      ),
                                                      const SizedBox(
                                                        height: 12,
                                                      ),
                                                      if (_questionnairePath ==
                                                              'edit' &&
                                                          !_showProjectModeChoice &&
                                                          !_showExistingProjectScopeChoice)
                                                        _questionnaireTokenCounter(),
                                                      if (_showProjectModeChoice)
                                                        _projectModeChoiceStep()
                                                      else if (_showExistingProjectScopeChoice)
                                                        _existingProjectScopeChoiceStep()
                                                      else if (_step == 0)
                                                        _documentScopeStep(),
                                                      if (_step == 1 &&
                                                          _questionnairePath ==
                                                              'edit' &&
                                                          _existingProjectScope ==
                                                              'single')
                                                        _singleFeatureQuestionnaire(),
                                                      if (_step == 1 &&
                                                          !(_questionnairePath ==
                                                                  'edit' &&
                                                              _existingProjectScope ==
                                                                  'single')) ...[
                                                        const Text(
                                                          'Etap 2 · Rodzaj projektu i pytania dopasowane do niego',
                                                        ),
                                                        const SizedBox(
                                                          height: 12,
                                                        ),
                                                        KeyedSubtree(
                                                          key: _fieldKey(
                                                            'projectType',
                                                          ),
                                                          child: DropdownButtonFormField<String>(
                                                            key: const ValueKey(
                                                              'projectBriefProjectType',
                                                            ),
                                                            initialValue:
                                                                _projectType,
                                                            isExpanded: true,
                                                            decoration:
                                                                const InputDecoration(
                                                                  labelText: 'Rodzaj projektu *',
                                                                ),
                                                            items: [
                                                              for (final entry
                                                                  in _projectTypes
                                                                      .entries)
                                                                DropdownMenuItem(
                                                                  value:
                                                                      entry.key,
                                                                  child: Text(
                                                                    entry.value,
                                                                  ),
                                                                ),
                                                            ],
                                                            onChanged: _readOnly
                                                                ? null
                                                                : (
                                                                    value,
                                                                  ) => setState(() {
                                                                    _projectType =
                                                                        value;
                                                                    _fieldErrors
                                                                        .remove(
                                                                          'projectType',
                                                                        );
                                                                  }),
                                                            validator: (value) =>
                                                                _fieldErrors['projectType'] ??
                                                                (value == null
                                                                    ? 'Wybierz rodzaj projektu.'
                                                                    : null),
                                                          ),
                                                        ),
                                                        if (_projectType !=
                                                                null &&
                                                            _currentSpecialistQuestions
                                                                .isNotEmpty) ...[
                                                          const SizedBox(
                                                            height: 12,
                                                          ),
                                                          Text(
                                                            'Pytania dopasowane do rodzaju projektu',
                                                            style:
                                                                Theme.of(
                                                                      context,
                                                                    )
                                                                    .textTheme
                                                                    .titleSmall,
                                                          ),
                                                          const SizedBox(
                                                            height: 8,
                                                          ),
                                                          for (final question
                                                              in _currentSpecialistQuestions)
                                                            _specialistQuestionField(
                                                              question,
                                                            ),
                                                        ],
                                                        if (_projectType ==
                                                            'other')
                                                          _textField(
                                                            _customProjectType,
                                                            'Własny rodzaj projektu *',
                                                            maximum: 500,
                                                            minimum: 2,
                                                          ),
                                                      ],
                                                      if (_step == 2 &&
                                                          _questionnairePath ==
                                                              'edit' &&
                                                          _existingProjectScope ==
                                                              'single')
                                                        _editModulesStep(),
                                                      if (_step == 2 &&
                                                          !(_questionnairePath ==
                                                                  'edit' &&
                                                              _existingProjectScope ==
                                                                  'single')) ...[
                                                        const Text(
                                                          'Etap 3 · Platforma, użytkownicy, cel i główne założenia',
                                                        ),
                                                        const SizedBox(
                                                          height: 12,
                                                        ),
                                                        _checks(
                                                          'Platformy docelowe * (od 1 do 8)',
                                                          _platforms,
                                                          _selectedPlatforms,
                                                          maximum: 8,
                                                        ),
                                                        if (_selectedPlatforms
                                                            .contains('other'))
                                                          _textField(
                                                            _customPlatforms,
                                                            'Inne platformy *',
                                                            maximum: 1000,
                                                            minimum: 2,
                                                          ),
                                                        _textField(
                                                          _audience,
                                                          'Docelowi użytkownicy *',
                                                          maximum: 4000,
                                                          minimum: 3,
                                                          lines: 3,
                                                          hint: 'Kim są użytkownicy, jakie mają potrzeby i kontekst użycia?',
                                                        ),
                                                        _textField(
                                                          _objective,
                                                          'Główny cel projektu *',
                                                          maximum: 5000,
                                                          minimum: 10,
                                                          lines: 4,
                                                          hint: 'Jaki problem ma rozwiązać projekt i po czym poznamy sukces?',
                                                        ),
                                                        _textField(
                                                          _description,
                                                          'Opis pomysłu *',
                                                          maximum: 8000,
                                                          minimum: 20,
                                                          lines: 5,
                                                        ),
                                                        _featureField(),
                                                        _textField(
                                                          _design,
                                                          'Kierunek wizualny i UX',
                                                          maximum: 5000,
                                                          lines: 4,
                                                          hint: 'Styl, klimat, przykłady produktów, zachowanie interfejsu i preferencje',
                                                        ),
                                                        _checks(
                                                          'Języki *',
                                                          _languages,
                                                          _selectedLanguages,
                                                        ),
                                                        if (_selectedLanguages
                                                            .contains('other'))
                                                          _textField(
                                                            _customLanguage,
                                                            'Inny język *',
                                                            maximum: 500,
                                                            minimum: 2,
                                                          ),
                                                      ],
                                                      if (_step == 3 &&
                                                          !(_questionnairePath ==
                                                                  'edit' &&
                                                              _existingProjectScope ==
                                                                  'single')) ...[
                                                        const Text(
                                                          'Etap 4 · Pozostałe wymagania, zdjęcia i limit kosztu',
                                                        ),
                                                        const SizedBox(
                                                          height: 12,
                                                        ),
                                                        DropdownButtonFormField<
                                                          String
                                                        >(
                                                          initialValue:
                                                              _monetizationChoice,
                                                          isExpanded: true,
                                                          decoration:
                                                              const InputDecoration(
                                                                labelText: 'Model finansowania',
                                                              ),
                                                          items: [
                                                            for (final entry
                                                                in _monetization
                                                                    .entries)
                                                              DropdownMenuItem(
                                                                value:
                                                                    entry.key,
                                                                child: Text(
                                                                  entry.value,
                                                                ),
                                                              ),
                                                          ],
                                                          onChanged: _readOnly
                                                              ? null
                                                              : (
                                                                  value,
                                                                ) => setState(
                                                                  () => _monetizationChoice =
                                                                      value ??
                                                                      'free',
                                                                ),
                                                        ),
                                                        if (_monetizationChoice ==
                                                            'other')
                                                          _textField(
                                                            _customMonetization,
                                                            'Własny model finansowania *',
                                                            maximum: 1000,
                                                            minimum: 2,
                                                          ),
                                                        _textField(
                                                          _integrations,
                                                          'Integracje i usługi zewnętrzne',
                                                          maximum: 5000,
                                                          lines: 3,
                                                        ),
                                                        _textField(
                                                          _security,
                                                          'Wymagania bezpieczeństwa i prywatności',
                                                          maximum: 5000,
                                                          lines: 3,
                                                        ),
                                                        _textField(
                                                          _accessibility,
                                                          'Dostępność',
                                                          maximum: 5000,
                                                          lines: 3,
                                                        ),
                                                        _textField(
                                                          _performance,
                                                          'Wydajność i skala',
                                                          maximum: 5000,
                                                          lines: 3,
                                                        ),
                                                        _textField(
                                                          _technology,
                                                          'Preferencje technologiczne',
                                                          maximum: 5000,
                                                          lines: 3,
                                                        ),
                                                        _textField(
                                                          _metrics,
                                                          'Mierniki sukcesu',
                                                          maximum: 5000,
                                                          lines: 3,
                                                        ),
                                                        _textField(
                                                          _constraints,
                                                          'Ograniczenia i dodatkowe wymagania',
                                                          maximum: 8000,
                                                          lines: 4,
                                                        ),
                                                        _targetDateField(),
                                                        _textField(
                                                          _budget,
                                                          'Orientacyjny budżet (opcjonalnie)',
                                                          maximum: 1000,
                                                          hint: 'Np. 10 000 PLN lub do ustalenia',
                                                        ),
                                                        const SizedBox(
                                                          height: 8,
                                                        ),
                                                        Text(
                                                          'Zdjęcia referencyjne (${_referenceImages.length})',
                                                        ),
                                                        const Text(
                                                          'Dodaj obrazy, które pomogą AI dopasować kierunek wizualny i concept arty. PNG/JPEG do 50 MB.',
                                                        ),
                                                        Wrap(
                                                          spacing: 8,
                                                          runSpacing: 8,
                                                          children: [
                                                            for (final image
                                                                in _referenceImages)
                                                              _referenceImagePreview(
                                                                image,
                                                              ),
                                                          ],
                                                        ),
                                                        OutlinedButton.icon(
                                                          onPressed:
                                                              _readOnly ||
                                                                  _referenceImages
                                                                          .length >=
                                                                      3
                                                              ? null
                                                              : _pickReferenceImages,
                                                          icon: const Icon(
                                                            Icons
                                                                .add_photo_alternate_outlined,
                                                          ),
                                                          label: const Text(
                                                            'Dodaj zdjęcia referencyjne',
                                                          ),
                                                        ),
                                                        const Text(
                                                          'Kliknięcie „Analizuj ankietę” oznacza zgodę na zużycie tokenów z salda na analizę. '
                                                          'AI poda wycenę dokumentacji po analizie. Po zatwierdzeniu pytamy ponownie tylko przed przekroczeniem puli. '
                                                          'Zatrzymanie lub brak tokenów zachowuje zapisany postęp.',
                                                        ),
                                                        if (_availableTokens !=
                                                            null)
                                                          Text(
                                                            'Dostępne saldo: ${_availableTokens!.ceil()} tokenów',
                                                          ),
                                                      ],
                                                    ],
                                                    if (_step == 5 &&
                                                        _questionnairePath ==
                                                            'edit' &&
                                                        _existingProjectScope ==
                                                            'whole')
                                                      _editModulesStep(),
                                                    if (_step == 4 &&
                                                        _questionnairePath ==
                                                            'edit' &&
                                                        _existingProjectScope ==
                                                            'whole') ...[
                                                      Text(
                                                        'Mapa Interface',
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .titleLarge,
                                                      ),
                                                      const SizedBox(height: 8),
                                                      _uiMapStep(),
                                                    ],
                                                    if (_step == 4 &&
                                                        _questionnairePath ==
                                                            'new') ...[
                                                      Padding(
                                                        padding:
                                                            const EdgeInsets.only(
                                                              bottom: 12,
                                                            ),
                                                        child: Text(
                                                          'Ankieta AI',
                                                          style:
                                                              Theme.of(context)
                                                                  .textTheme
                                                                  .titleLarge,
                                                        ),
                                                      ),
                                                      if (!_readOnly)
                                                        _surveyAiPromptPanel(),
                                                      _adaptiveQuestionsSection(),
                                                    ],
                                                    if (_step ==
                                                            _lastQuestionnaireStep &&
                                                        _questionnairePath !=
                                                            'new' &&
                                                        !_showProjectModeChoice &&
                                                        !_showExistingProjectScopeChoice)
                                                      _adaptiveQuestionsSection(),
                                                    if (_activeAnalysisId !=
                                                            null &&
                                                        _activeGenerationStage !=
                                                            null) ...[
                                                      if (_activeGenerationStage ==
                                                          'generate')
                                                        TextButton.icon(
                                                          onPressed: () =>
                                                              _controlGeneration(
                                                                'pause',
                                                              ),
                                                          icon: const Icon(
                                                            Icons.pause,
                                                          ),
                                                          label: const Text(
                                                            'Wstrzymaj po zapisaniu etapu',
                                                          ),
                                                        ),
                                                      TextButton.icon(
                                                        onPressed: () =>
                                                            _controlGeneration(
                                                              'cancel',
                                                            ),
                                                        icon: const Icon(
                                                          Icons.cancel_outlined,
                                                        ),
                                                        label: const Text(
                                                          'Anuluj generowanie',
                                                        ),
                                                      ),
                                                    ],
                                                    if (_error != null) ...[
                                                      const SizedBox(height: 8),
                                                      Text(
                                                        _error!,
                                                        style: TextStyle(
                                                          color: Theme.of(
                                                            context,
                                                          ).colorScheme.error,
                                                        ),
                                                      ),
                                                      if (_failedAnalysisId !=
                                                          null)
                                                        FilledButton.icon(
                                                          onPressed: _busy
                                                              ? null
                                                              : _resume,
                                                          icon: const Icon(
                                                            Icons.restart_alt,
                                                          ),
                                                          label: const Text(
                                                            'Wznów od zapisanego etapu',
                                                          ),
                                                        ),
                                                    ],
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                bottomNavigationBar: _showGeneration
                    ? null
                    : SafeArea(
                        top: false,
                        child: Center(
                          heightFactor: 1,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1000),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                              child: _navigation(),
                            ),
                          ),
                        ),
                      ),
              ),
              if (!_canOpenGenerationChat && !_completed)
                Positioned.fill(
                  child: WorkspacePlanningAssistant(
                    api: widget.api,
                    teams: const [],
                    conversation: _generationConversation,
                    onChanged: widget.onChanged,
                  ),
                ),
            ],
          ),
        );
}
