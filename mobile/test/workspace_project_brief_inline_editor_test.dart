import 'dart:convert';

import 'package:copilot_control_center/src/features/workspace/workspace_project_brief_inline_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const String _contractSample = r'''
{
  "previewPdfBase64": "JVBERi0=",
  "blocks": {
    "pages": [ { "page": 1, "width": 595.28, "height": 841.89 }, { "page": 2, "width": 595.28, "height": 841.89 } ],
    "blocks": [
      { "id": "summary", "kind": "paragraph", "editable": true, "removable": true, "inserted": false, "aiTarget": true,
        "anchor": "summary", "baseText": "Przeglądarkowa gra strategiczna MMO.", "text": "Przeglądarkowa gra strategiczna MMO.",
        "style": { "font": "sans", "size": 10, "bold": false, "italic": false, "color": "#334155", "align": "justify" },
        "defaultStyle": { "font": "sans", "size": 10, "bold": false, "italic": false, "color": "#334155", "align": "justify" },
        "label": "Opis projektu", "rects": [ { "page": 1, "x": 0.09, "y": 0.30, "w": 0.82, "h": 0.05 } ] },
      { "id": "sections.0.visual.diagram.0", "kind": "figure", "editable": false, "removable": true, "inserted": false,
        "aiTarget": false, "anchor": "sections.0.visual.diagram.0", "baseText": "", "text": "",
        "style": { "font": "sans", "size": 8.5, "bold": false, "italic": true, "color": "#64748b", "align": "left" },
        "defaultStyle": { "font": "sans", "size": 8.5, "bold": false, "italic": true, "color": "#64748b", "align": "left" },
        "label": "Diagram", "rects": [ { "page": 2, "x": 0.09, "y": 0.12, "w": 0.82, "h": 0.30 } ] }
    ],
    "hidden": [ { "id": "sections.0.risks.1", "kind": "listItem", "text": "Ryzyko 2", "label": "Ryzyko" } ],
    "warnings": []
  }
}
''';

const double _pageWidth = 595.28;
const double _pageHeight = 841.89;
const String _summaryId = 'summary';
const String _figureId = 'sections.0.visual.diagram.0';
const String _riskId = 'sections.0.risks.1';
const ValueKey<String> _pageKey = ValueKey('test-page');
const ValueKey<String> _fieldKey = ValueKey('brief-inline-field');

Map<String, Object?> _sampleBlocks() {
  final response = jsonDecode(_contractSample) as Map<String, dynamic>;
  return Map<String, Object?>.from(response['blocks'] as Map);
}

PdfBlockMap _sampleMap() => PdfBlockMap.fromJson(_sampleBlocks());

const Map<String, Object?> _plainStyle = {
  'font': 'sans',
  'size': 10,
  'bold': false,
  'italic': false,
  'color': '#334155',
  'align': 'left',
};

Map<String, Object?> _blockJson(
  String id, {
  String kind = 'paragraph',
  bool editable = true,
  bool removable = true,
  bool inserted = false,
  bool aiTarget = true,
  String text = 'Tekst',
  String? baseText,
  Object? lineHeight,
  Map<String, Object?> style = _plainStyle,
  List<Object?>? rects,
}) {
  return {
    'id': id,
    'kind': kind,
    'editable': editable,
    'removable': removable,
    'inserted': inserted,
    'aiTarget': aiTarget,
    'anchor': id,
    'baseText': baseText ?? text,
    'text': text,
    'style': style,
    'defaultStyle': style,
    'label': 'Etykieta $id',
    'lineHeight': ?lineHeight,
    'rects':
        rects ??
        [
          {'page': 1, 'x': 0.1, 'y': 0.1, 'w': 0.5, 'h': 0.05},
        ],
  };
}

Map<String, Object?> _mapJson(
  List<Map<String, Object?>> blocks, {
  List<Object?> hidden = const [],
  List<Object?> warnings = const [],
}) {
  return {
    'pages': [
      {'page': 1, 'width': _pageWidth, 'height': _pageHeight},
      {'page': 2, 'width': _pageWidth, 'height': _pageHeight},
    ],
    'blocks': blocks,
    'hidden': hidden,
    'warnings': warnings,
  };
}

PdfBlock _doc(
  String id, {
  String text = 'Tekst',
  PdfBlockStyle style = const PdfBlockStyle(),
}) {
  return PdfBlock(
    id: id,
    kind: 'paragraph',
    rects: const [PdfBlockRect(page: 1, x: .1, y: .1, w: .5, h: .05)],
    editable: true,
    removable: true,
    aiTarget: true,
    baseText: text,
    style: style,
  );
}

PdfBlock _inserted(String id, {String text = 'Nowy akapit'}) {
  return PdfBlock(
    id: id,
    kind: 'paragraph',
    rects: const [PdfBlockRect(page: 1, x: .1, y: .2, w: .5, h: .05)],
    editable: true,
    removable: true,
    inserted: true,
    baseText: text,
  );
}

class _Events {
  final List<BriefLayout> layouts = [];
  final List<BriefLayout> before = [];
  final List<String?> selections = [];
  final List<String> errors = [];
  int editingEnded = 0;
}

BriefInlineEditorController _controller(
  _Events events, {
  PdfBlockMap? map,
  BriefLayout? layout,
}) {
  late final BriefInlineEditorController controller;
  controller = BriefInlineEditorController(
    onWillChangeLayout: () => events.before.add(controller.layout),
    onLayoutChanged: events.layouts.add,
    onSelectionChanged: (block) => events.selections.add(block?.id),
    onEditingEnded: () => events.editingEnded++,
    onError: events.errors.add,
  );
  controller.reset(layout: layout);
  controller.setBlocks(map ?? _sampleMap());
  events.selections.clear();
  return controller;
}

PdfBlockPlacement _placement(
  BriefInlineEditorController controller,
  String id,
) {
  return PdfBlockPlacement(
    controller.blockById(id)!,
    controller.blockById(id)!.firstRect,
    0,
  );
}

void main() {
  test(
    'links and underlining round-trip, including removal from linked defaults',
    () {
      const url = 'https://example.test/map?mode=orders#guide';
      const style = PdfBlockStyle(link: url, underline: true);
      expect(PdfBlockStyle.fromJson(style.toJson()), style);
      final block = _doc('linked', style: style);
      final layout = BriefLayout().withStyle(
        block,
        const PdfStylePatch(link: '', underline: false),
      );
      final restored = BriefLayout.fromJson(
        jsonDecode(jsonEncode(layout.toJson())),
      );
      expect(
        restored.style['linked'],
        const PdfStylePatch(link: '', underline: false),
      );
      expect(restored.style['linked']!.applyTo(style).link, '');
      expect(restored.validate(), isEmpty);
      expect(
        BriefLayout(
          style: const {'linked': PdfStylePatch(link: 'javascript:alert(1)')},
        ).validate(),
        isNotEmpty,
      );
    },
  );

  group('PdfBlockMap.fromJson', () {
    test('parses the contract sample', () {
      final map = _sampleMap();

      expect(map.pages.map((page) => page.page), [1, 2]);
      expect(map.pages.first.width, 595.28);
      expect(map.blocks.map((block) => block.id), [_summaryId, _figureId]);
      expect(map.hidden.single.id, _riskId);
      expect(map.hidden.single.text, 'Ryzyko 2');
      expect(map.warnings, isEmpty);

      final summary = map.byId[_summaryId]!;
      expect(summary.kind, 'paragraph');
      expect(summary.isTextBlock, isTrue);
      expect(summary.aiTarget, isTrue);
      expect(summary.inserted, isFalse);
      expect(summary.anchor, _summaryId);
      expect(summary.baseText, 'Przeglądarkowa gra strategiczna MMO.');
      expect(summary.style.align, PdfAlign.justify);
      expect(summary.style.color, '#334155');
      expect(summary.defaultStyle, summary.style);
      expect(summary.lineHeight, isNull);
      expect(
        summary.firstRect,
        const PdfBlockRect(page: 1, x: .09, y: .30, w: .82, h: .05),
      );

      final figure = map.byId[_figureId]!;
      expect(figure.isFigure, isTrue);
      expect(figure.isTextBlock, isFalse);
      expect(figure.isInteractive, isTrue);
      expect(figure.style.italic, isTrue);
      expect(figure.firstRect.page, 2);
    });

    test('toJson round-trips the parsed map', () {
      final map = _sampleMap();
      final again = PdfBlockMap.fromJson(jsonDecode(jsonEncode(map.toJson())));

      expect(
        again.blocks.map((block) => block.id),
        map.blocks.map((block) => block.id),
      );
      expect(again.byId[_summaryId]!.style, map.byId[_summaryId]!.style);
      expect(again.hidden.single.label, 'Ryzyko');
    });

    test('never throws on unexpected shapes', () {
      final shapes = <Object?>[
        null,
        42,
        'text',
        true,
        <Object?>[],
        {
          'blocks': 'x',
          'pages': 7,
          'hidden': <String, Object?>{},
          'warnings': 3,
        },
        {
          'blocks': [null, 1, 'x', <Object?>[], <String, Object?>{}],
        },
      ];
      for (final shape in shapes) {
        final map = PdfBlockMap.fromJson(shape);
        expect(map.blocks, isEmpty, reason: '$shape');
        expect(map.hitTest(1, Offset.zero, const Size(100, 100)), isNull);
      }
    });

    test('drops malformed blocks and keeps the valid ones', () {
      final map = PdfBlockMap.fromJson({
        'pages': [
          {'page': 1, 'width': 595.28, 'height': 841.89},
          {'page': 0, 'width': 10, 'height': 10},
          {'page': 2, 'width': 'wide', 'height': 10},
          {'page': 1, 'width': 1, 'height': 1},
          'x',
        ],
        'blocks': [
          _blockJson('ok'),
          _blockJson('bad id!'),
          _blockJson('no-rects', rects: const []),
          _blockJson(
            'bad-rect',
            rects: [
              {'page': 1, 'x': 'a'},
            ],
          ),
          _blockJson(
            'zero-rect',
            rects: [
              {'page': 1, 'x': .1, 'y': .1, 'w': 0, 'h': .1},
            ],
          ),
          _blockJson(
            'page-zero',
            rects: [
              {'page': 0, 'x': .1, 'y': .1, 'w': .1, 'h': .1},
            ],
          ),
          {..._blockJson('no-kind'), 'kind': null},
          {..._blockJson('rects-not-list'), 'rects': 'x'},
          _blockJson('ok', text: 'duplicate'),
          42,
        ],
        'hidden': [
          {'id': 'h1', 'kind': 'listItem', 'text': 'Ryzyko'},
          {'id': 'bad id'},
          {'kind': 'x'},
          'x',
        ],
        'warnings': ['  Pominięto  ', '', 5, null],
      });

      expect(map.pages.map((page) => page.page), [1]);
      expect(map.pages.single.width, 595.28);
      expect(map.blocks.map((block) => block.id), ['ok']);
      expect(map.byId['ok']!.text, 'Tekst');
      expect(map.hidden.map((item) => item.id), ['h1']);
      expect(map.warnings, ['Pominięto']);
    });

    test('clamps rects to the page and falls back for bad styles', () {
      final map = PdfBlockMap.fromJson(
        _mapJson([
          _blockJson(
            'clamped',
            style: const {
              'font': 'comic',
              'size': 'big',
              'bold': 'yes',
              'color': 'red',
              'align': 'diagonal',
            },
            rects: [
              {'page': 1, 'x': -0.2, 'y': 0.9, 'w': 0.5, 'h': 0.5},
            ],
          ),
        ]),
      );

      final block = map.byId['clamped']!;
      expect(block.firstRect.x, 0);
      expect(block.firstRect.w, 0.5);
      expect(block.firstRect.h, closeTo(0.1, 1e-9));
      expect(block.style, PdfBlockStyle.standard);
    });

    test(
      'keeps blocks of unknown kinds and tolerates a missing defaultStyle',
      () {
        final raw = _blockJson('odd', kind: 'sidebar');
        raw.remove('defaultStyle');
        final block = PdfBlockMap.fromJson(_mapJson([raw])).byId['odd']!;

        expect(block.kind, 'sidebar');
        expect(block.defaultStyle, block.style);
        expect(block.displayLabel, 'Etykieta odd');
      },
    );
  });

  group('lineHeight (addendum)', () {
    PdfBlock parse(Object? lineHeight, {num size = 10}) {
      return PdfBlock.tryParse(
        _blockJson(
          'b',
          lineHeight: lineHeight,
          style: {..._plainStyle, 'size': size},
        ),
      )!;
    }

    test('is kept within 0.8-4.0 x the font size', () {
      expect(parse(14).lineHeight, 14);
      expect(parse(14).lineHeightRatio, closeTo(1.4, 1e-9));
      expect(parse(8.5).lineHeight, 8.5);
      expect(parse(39.5).lineHeight, 39.5);
      expect(parse(24, size: 20).lineHeightRatio, closeTo(1.2, 1e-9));
    });

    test('is ignored when absent, not numeric or out of range', () {
      final values = <Object?>[
        null,
        'abc',
        true,
        7.9,
        40.5,
        0,
        -14,
        double.nan,
        double.infinity,
        [14],
      ];
      for (final value in values) {
        final block = parse(value);
        expect(block.lineHeight, isNull, reason: '$value');
        expect(block.lineHeightRatio, isNull, reason: '$value');
      }
    });

    test('drives the editor text style and strut', () {
      final block = parse(12);
      final style = briefTextStyle(
        block.style,
        scale: 2,
        lineHeightRatio: block.lineHeightRatio,
      );
      final strut = briefStrutStyle(
        block.style,
        scale: 2,
        lineHeightRatio: block.lineHeightRatio,
      );

      expect(style.fontSize, 20);
      expect(style.height, closeTo(1.2, 1e-9));
      expect(strut.height, closeTo(1.2, 1e-9));
      expect(strut.forceStrutHeight, isTrue);
      expect(briefTextStyle(block.style, scale: 1).height, 1.4);
      expect(briefLineHeightRatio(null), 1.4);
      expect(briefLineHeightRatio(0.5), 1.4);
      expect(briefLineHeightRatio(5), 1.4);
      expect(briefLineHeightRatio(double.nan), 1.4);
      expect(briefLineHeightRatio(1.15), 1.15);
    });

    test('maps style properties and alignment to Flutter values', () {
      const style = PdfBlockStyle(
        font: PdfFont.mono,
        size: 12,
        bold: true,
        italic: true,
        color: '#e11d48',
        align: PdfAlign.justify,
      );
      final textStyle = briefTextStyle(style, scale: 1.5);

      expect(textStyle.fontSize, 18);
      expect(textStyle.fontWeight, FontWeight.w700);
      expect(textStyle.fontStyle, FontStyle.italic);
      expect(textStyle.color, const Color(0xFFE11D48));
      expect(textStyle.fontFamilyFallback, contains('monospace'));
      expect(briefTextAlign(PdfAlign.justify), TextAlign.justify);
      expect(briefTextAlign(PdfAlign.center), TextAlign.center);
      final serif = briefTextStyle(
        const PdfBlockStyle(font: PdfFont.serif),
        scale: 1,
      );
      expect(serif.fontFamilyFallback, contains('serif'));
      final sans = briefTextStyle(const PdfBlockStyle(), scale: 1);
      expect(sans.fontFamilyFallback, contains('sans-serif'));
      expect(sans.fontWeight, FontWeight.w400);
    });
  });

  group('BriefLayout serialisation', () {
    test('null and non-maps give the empty layout', () {
      for (final raw in <Object?>[null, 3, 'x', <Object?>[]]) {
        expect(BriefLayout.fromJson(raw).isEmpty, isTrue);
      }
      expect(BriefLayout.empty.toJson(), {
        'text': <String, Object?>{},
        'style': <String, Object?>{},
        'hidden': <Object?>[],
        'inserts': <Object?>[],
      });
    });

    test('round-trips through JSON', () {
      final layout = BriefLayout(
        text: {'a': 'Nowy tekst\nz łamaniem'},
        style: {
          'a': const PdfStylePatch(
            font: PdfFont.mono,
            size: 12.5,
            bold: true,
            italic: true,
            color: '#112233',
            align: PdfAlign.center,
          ),
        },
        hidden: ['b'],
        inserts: [
          const BriefInsert(
            id: 'ins-1',
            after: 'a',
            kind: BriefInsertKind.bullet,
            text: 'Punkt',
            style: PdfStylePatch(bold: true),
          ),
        ],
      );

      final decoded = BriefLayout.fromJson(
        jsonDecode(jsonEncode(layout.toJson())),
      );

      expect(decoded, layout);
      expect(decoded.hashCode, layout.hashCode);
      expect(layout.toJson().keys, ['text', 'style', 'hidden', 'inserts']);
    });

    test('fromJson drops malformed entries', () {
      final layout = BriefLayout.fromJson({
        'text': {
          'ok': 'tekst',
          'bad id': 'x',
          'num': 5,
          'x' * 161: 'identyfikator jest za długi',
        },
        'style': {
          'ok': {'bold': true, 'unknown': 1, 'color': 'red', 'size': 500},
          'empty': <String, Object?>{},
          'bad id': {'bold': true},
          'str': 'x',
        },
        'hidden': ['h', 'h', 'bad id', 7],
        'inserts': [
          {'id': 'ins-1', 'after': 'a', 'kind': 'paragraph', 'text': 'x'},
          {
            'id': 'ins-1',
            'after': 'a',
            'kind': 'paragraph',
            'text': 'duplikat',
          },
          {'id': 'ins-2', 'after': 'a', 'kind': 'video', 'text': 'x'},
          {'id': 'ins-3', 'kind': 'paragraph'},
          'x',
        ],
        'extra': 1,
      });

      expect(layout.text, {'ok': 'tekst'});
      expect(layout.style.keys, ['ok']);
      expect(layout.style['ok'], const PdfStylePatch(bold: true));
      expect(layout.hidden, ['h']);
      expect(layout.inserts.map((insert) => insert.id), ['ins-1']);
      expect(layout.inserts.single.text, 'x');
      expect(layout.validate(), isEmpty);
    });

    test('copy() is independent of the original', () {
      final layout = BriefLayout(
        text: {'a': 'x'},
        hidden: ['b'],
        inserts: [
          const BriefInsert(
            id: 'ins-1',
            after: 'a',
            kind: BriefInsertKind.paragraph,
          ),
        ],
      );
      final copy = layout.copy();

      expect(copy, layout);
      expect(identical(copy.text, layout.text), isFalse);
      expect(identical(copy.hidden, layout.hidden), isFalse);
      expect(identical(copy.inserts, layout.inserts), isFalse);
      expect(() => copy.text['z'] = 'y', throwsUnsupportedError);

      final changed = copy.withHidden(_doc('c'));
      expect(layout.hidden, ['b']);
      expect(changed.hidden, ['b', 'c']);
      expect(changed, isNot(layout));
    });
  });

  group('BriefLayout.withText', () {
    test('stores an override that differs from the base text', () {
      final layout = BriefLayout.empty.withText(
        _doc('a', text: 'Stary'),
        'Nowy',
      );

      expect(layout.toJson()['text'], {'a': 'Nowy'});
      expect(layout.hidden, isEmpty);
    });

    test('drops the override when the text equals baseText', () {
      final layout = BriefLayout(text: {'a': 'Nowy'});

      expect(layout.withText(_doc('a', text: 'Stary'), 'Stary').text, isEmpty);
      expect(
        layout.withText(_doc('a', text: 'Stary'), 'Stary').isEmpty,
        isTrue,
      );
    });

    test('keeps hard line breaks and normalises line endings', () {
      final layout = BriefLayout.empty.withText(_doc('a'), 'x\r\ny\rz\nw');

      expect(layout.text['a'], 'x\ny\nz\nw');
    });

    test('hides the block instead of storing empty text', () {
      final layout = BriefLayout.empty.withText(_doc('a'), '  \n ');

      expect(layout.hidden, ['a']);
      expect(layout.text, isEmpty);
      expect(layout.validate(), isEmpty);
    });

    test(
      'removes an inserted block that became empty and re-anchors children',
      () {
        final layout = BriefLayout(
          inserts: [
            const BriefInsert(
              id: 'ins-1',
              after: 'a',
              kind: BriefInsertKind.paragraph,
              text: 'x',
            ),
            const BriefInsert(
              id: 'ins-2',
              after: 'ins-1',
              kind: BriefInsertKind.bullet,
              text: 'y',
            ),
          ],
        );

        final next = layout.withText(_inserted('ins-1'), '   ');

        expect(next.inserts.map((insert) => insert.id), ['ins-2']);
        expect(next.inserts.single.after, 'a');
        expect(next.hidden, isEmpty);
      },
    );

    test('updates the text of an inserted block in place', () {
      final layout = BriefLayout(
        inserts: [
          const BriefInsert(
            id: 'ins-1',
            after: 'a',
            kind: BriefInsertKind.paragraph,
            text: 'x',
          ),
        ],
      );

      final next = layout.withText(_inserted('ins-1'), 'Zmieniony');

      expect(next.inserts.single.text, 'Zmieniony');
      expect(next.text, isEmpty);
    });
  });

  group('BriefLayout.withStyle', () {
    const defaults = PdfBlockStyle(color: '#334155', align: PdfAlign.justify);
    final block = _doc('a', style: defaults);

    test('keeps only properties that differ from the default style', () {
      final layout = BriefLayout.empty.withStyle(
        block,
        const PdfStylePatch(
          font: PdfFont.sans,
          size: 10,
          bold: true,
          italic: false,
          color: '#334155',
          align: PdfAlign.justify,
        ),
      );

      expect(layout.toJson()['style'], {
        'a': {'bold': true},
      });
    });

    test('merges successive patches and drops entries back at the default', () {
      var layout = BriefLayout.empty.withStyle(
        block,
        const PdfStylePatch(bold: true),
      );
      layout = layout.withStyle(
        block,
        const PdfStylePatch(size: 14, color: '#E11D48'),
      );

      expect(layout.toJson()['style'], {
        'a': {'bold': true, 'size': 14, 'color': '#e11d48'},
      });

      layout = layout
          .withStyle(block, const PdfStylePatch(bold: false, size: 10))
          .withStyle(block, const PdfStylePatch(color: '#334155'));
      expect(layout.style, isEmpty);
    });

    test('resetStyle removes the entry', () {
      final layout = BriefLayout.empty
          .withStyle(block, const PdfStylePatch(italic: true))
          .resetStyle(block);

      expect(layout.style, isEmpty);
      expect(layout.resetStyle(block), layout);
    });

    test('stores the style of an inserted block inside the insert', () {
      final layout = BriefLayout(
        inserts: [
          const BriefInsert(
            id: 'ins-1',
            after: 'a',
            kind: BriefInsertKind.heading,
            text: 'x',
          ),
        ],
      );

      final next = layout.withStyle(
        _inserted('ins-1'),
        const PdfStylePatch(bold: true),
      );

      expect(next.style, isEmpty);
      expect(next.inserts.single.style, const PdfStylePatch(bold: true));
      expect(next.toJson()['inserts'], [
        {
          'id': 'ins-1',
          'after': 'a',
          'kind': 'heading',
          'text': 'x',
          'style': {'bold': true},
        },
      ]);
    });
  });

  group('BriefLayout hide, restore and insert', () {
    test('withHidden is idempotent and withRestored removes the id', () {
      final hidden = BriefLayout.empty.withHidden(_doc('a'));

      expect(hidden.hidden, ['a']);
      expect(identical(hidden.withHidden(_doc('a')), hidden), isTrue);
      expect(hidden.withRestored('a').hidden, isEmpty);
      expect(identical(hidden.withRestored('zzz'), hidden), isTrue);
    });

    test('hiding an inserted block removes the insert', () {
      final layout = BriefLayout(
        inserts: [
          const BriefInsert(
            id: 'ins-1',
            after: 'a',
            kind: BriefInsertKind.paragraph,
            text: 'x',
          ),
        ],
      );

      final next = layout.withHidden(_inserted('ins-1'));

      expect(next.inserts, isEmpty);
      expect(next.hidden, isEmpty);
    });

    test('withInsert generates ins-<uuid-v4> ids and placeholder text', () {
      final pattern = RegExp(
        r'^ins-[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      final ids = <String>{};
      var layout = BriefLayout.empty;
      for (final kind in BriefInsertKind.values) {
        final result = layout.withInsert(after: 'a', kind: kind);
        layout = result.layout;
        ids.add(result.id);
        expect(pattern.hasMatch(result.id), isTrue, reason: result.id);
        expect(isValidBriefBlockId(result.id), isTrue);
      }

      expect(ids, hasLength(BriefInsertKind.values.length));
      final byKind = {
        for (final insert in layout.inserts) insert.kind: insert.text,
      };
      expect(byKind[BriefInsertKind.paragraph], 'Nowy akapit');
      expect(byKind[BriefInsertKind.heading], 'Nowy nagłówek');
      expect(byKind[BriefInsertKind.bullet], 'Nowy punkt');
      expect(byKind[BriefInsertKind.pagebreak], '');
      expect(layout.validate(), isEmpty);
    });

    test('a new insert goes directly below the anchor', () {
      var layout = BriefLayout.empty;
      layout = layout
          .withInsert(after: 'a', kind: BriefInsertKind.paragraph, id: 'ins-1')
          .layout;
      layout = layout
          .withInsert(after: 'b', kind: BriefInsertKind.paragraph, id: 'ins-2')
          .layout;
      layout = layout
          .withInsert(after: 'a', kind: BriefInsertKind.bullet, id: 'ins-3')
          .layout;

      expect(layout.inserts.map((insert) => insert.id), [
        'ins-3',
        'ins-1',
        'ins-2',
      ]);
    });
  });

  group('BriefLayout.validate', () {
    test('accepts a valid layout', () {
      final layout = BriefLayout(
        text: {'a': 'x' * briefMaxTextLength},
        style: {'a': const PdfStylePatch(size: 6, color: '#abcdef')},
        hidden: ['b'],
        inserts: [
          BriefInsert(
            id: 'ins-1',
            after: 'a',
            kind: BriefInsertKind.paragraph,
            text: 'x' * briefMaxInsertTextLength,
            style: const PdfStylePatch(size: 72),
          ),
        ],
      );

      expect(layout.validate(), isEmpty);
    });

    test('reports exceeded limits in Polish', () {
      expect(
        BriefLayout(
          text: {for (var i = 0; i <= briefMaxTextOverrides; i++) 'b$i': 'x'},
        ).validate(),
        ['Zbyt wiele zmienionych tekstów (maks. 400 bloków).'],
      );
      expect(
        BriefLayout(text: {'a': 'x' * (briefMaxTextLength + 1)}).validate(),
        ['Tekst bloku jest za długi (maks. 6000 znaków).'],
      );
      expect(
        BriefLayout(
          style: {
            for (var i = 0; i <= briefMaxStyleEntries; i++)
              'b$i': const PdfStylePatch(bold: true),
          },
        ).validate(),
        ['Zbyt wiele zmian stylu (maks. 800 bloków).'],
      );
      expect(
        BriefLayout(
          hidden: [for (var i = 0; i <= briefMaxHiddenBlocks; i++) 'b$i'],
        ).validate(),
        ['Zbyt wiele usuniętych elementów (maks. 400).'],
      );
      expect(
        BriefLayout(
          inserts: [
            for (var i = 0; i <= briefMaxInserts; i++)
              BriefInsert(
                id: 'ins-$i',
                after: 'a',
                kind: BriefInsertKind.paragraph,
              ),
          ],
        ).validate(),
        ['Zbyt wiele dodanych bloków (maks. 200).'],
      );
      expect(
        BriefLayout(
          inserts: [
            BriefInsert(
              id: 'ins-1',
              after: 'a',
              kind: BriefInsertKind.paragraph,
              text: 'x' * (briefMaxInsertTextLength + 1),
            ),
          ],
        ).validate(),
        ['Tekst dodanego bloku jest za długi (maks. 4000 znaków).'],
      );
    });

    test('reports invalid ids, sizes and colours', () {
      const invalidId = 'Nieprawidłowy identyfikator bloku.';
      expect(BriefLayout(hidden: ['bad id']).validate(), [invalidId]);
      expect(BriefLayout(text: {'': 'x'}).validate(), [invalidId]);
      expect(
        BriefLayout(
          inserts: [
            const BriefInsert(
              id: 'ins-1',
              after: 'bad id',
              kind: BriefInsertKind.bullet,
            ),
          ],
        ).validate(),
        [invalidId],
      );

      const sizeError = 'Rozmiar czcionki musi mieścić się w zakresie 6–72.';
      for (final size in [5.9, 73.0, double.nan, double.infinity]) {
        expect(
          BriefLayout(style: {'a': PdfStylePatch(size: size)}).validate(),
          [sizeError],
          reason: '$size',
        );
      }

      const colorError = 'Kolor musi mieć format #RRGGBB.';
      for (final color in ['red', '#12345', '#12345g', '123456']) {
        expect(
          BriefLayout(style: {'a': PdfStylePatch(color: color)}).validate(),
          [colorError],
          reason: color,
        );
      }
    });
  });

  group('block hit testing', () {
    const page = Size(1000, 1000);
    final map = PdfBlockMap(
      blocks: [
        PdfBlock(
          id: 'card',
          kind: 'callout',
          editable: true,
          removable: true,
          rects: const [PdfBlockRect(page: 1, x: .1, y: .1, w: .8, h: .5)],
        ),
        PdfBlock(
          id: 'cell',
          kind: 'tableCell',
          editable: true,
          removable: true,
          rects: const [PdfBlockRect(page: 1, x: .2, y: .2, w: .3, h: .1)],
        ),
        PdfBlock(
          id: 'break',
          kind: pdfKindPageBreak,
          removable: true,
          rects: const [PdfBlockRect(page: 1, x: .1, y: .8, w: .8, h: .001)],
        ),
        PdfBlock(
          id: 'inert',
          kind: 'caption',
          rects: const [PdfBlockRect(page: 1, x: .1, y: .9, w: .8, h: .05)],
        ),
        PdfBlock(
          id: 'two-pages',
          kind: 'paragraph',
          editable: true,
          removable: true,
          rects: const [
            PdfBlockRect(page: 2, x: .1, y: .8, w: .8, h: .1),
            PdfBlockRect(page: 3, x: .1, y: .1, w: .8, h: .1),
          ],
        ),
      ],
    );

    test('the smallest block under the pointer wins', () {
      expect(map.hitTest(1, const Offset(300, 250), page)!.block.id, 'cell');
      expect(map.hitTest(1, const Offset(150, 150), page)!.block.id, 'card');
      expect(map.hitTest(1, const Offset(50, 50), page), isNull);
    });

    test('thin blocks such as page breaks stay tappable', () {
      expect(map.hitTest(1, const Offset(500, 806), page)!.block.id, 'break');
      expect(map.hitTest(1, const Offset(500, 760), page), isNull);
    });

    test('blocks that are neither editable nor removable are ignored', () {
      expect(map.hitTest(1, const Offset(500, 925), page), isNull);
    });

    test('hidden blocks can be excluded and rects know their fragment', () {
      expect(
        map
            .hitTest(
              1,
              const Offset(300, 250),
              page,
              accept: (block) => block.id != 'cell',
            )!
            .block
            .id,
        'card',
      );
      final second = map.hitTest(3, const Offset(500, 150), page)!;
      expect(second.block.id, 'two-pages');
      expect(second.rectIndex, 1);
      expect(second.isFirst, isFalse);
      expect(second.key, 'two-pages#1');
      expect(map.placementsOnPage(2).single.isFirst, isTrue);
    });
  });

  group('BriefInlineEditorController', () {
    test(
      'tapping a text block selects it and opens a session with its text',
      () {
        final events = _Events();
        final controller = _controller(events);
        addTearDown(controller.dispose);

        controller.tapBlock(
          _placement(controller, _summaryId),
          normalizedPoint: const Offset(.5, .3),
        );

        expect(controller.selectedId, _summaryId);
        expect(events.selections, [_summaryId]);
        expect(
          controller.session!.originalText,
          'Przeglądarkowa gra strategiczna MMO.',
        );
        expect(controller.session!.tapPoint, const Offset(.5, .3));
        expect(controller.isEditing, isTrue);
        expect(controller.hasPendingTextChange, isFalse);
      },
    );

    test(
      'commit stores the override, records history and marks the block stale',
      () async {
        final events = _Events();
        final controller = _controller(events);
        addTearDown(controller.dispose);
        controller.tapBlock(_placement(controller, _summaryId));
        final session = controller.session!;

        controller.updateEditingText(session, 'Nowy opis');
        expect(controller.hasPendingTextChange, isTrue);
        expect(events.layouts, isEmpty);

        controller.commitEdit();
        await pumpEventQueue();

        expect(controller.isEditing, isFalse);
        expect(controller.layout.toJson()['text'], {_summaryId: 'Nowy opis'});
        expect(events.layouts.single, controller.layout);
        expect(events.before.single.isEmpty, isTrue);
        expect(controller.staleBlockIds, {_summaryId});
        expect(
          controller.effectiveText(controller.blockById(_summaryId)!),
          'Nowy opis',
        );
        expect(events.editingEnded, 1);

        controller.setBlocks(_sampleMap(), renderedLayout: controller.layout);
        expect(controller.staleBlockIds, isEmpty);
      },
    );

    test('cancel keeps the previous text', () async {
      final events = _Events();
      final controller = _controller(events);
      addTearDown(controller.dispose);
      controller.tapBlock(_placement(controller, _summaryId));
      controller.updateEditingText(controller.session!, 'Zmiana');

      controller.cancelEdit();
      await pumpEventQueue();

      expect(controller.layout.isEmpty, isTrue);
      expect(events.layouts, isEmpty);
      expect(controller.selectedId, _summaryId);
      expect(events.editingEnded, 1);
    });

    test(
      'empty text hides the block and a text equal to baseText changes nothing',
      () {
        final events = _Events();
        final controller = _controller(events);
        addTearDown(controller.dispose);

        controller.tapBlock(_placement(controller, _summaryId));
        controller.updateEditingText(controller.session!, 'Zmiana');
        controller.updateEditingText(
          controller.session!,
          'Przeglądarkowa gra strategiczna MMO.',
        );
        controller.commitEdit();
        expect(controller.layout.isEmpty, isTrue);
        expect(events.layouts, isEmpty);

        controller.tapBlock(_placement(controller, _summaryId));
        controller.updateEditingText(controller.session!, '   ');
        controller.commitEdit();
        expect(controller.layout.hidden, [_summaryId]);
        expect(controller.selectedId, isNull);
        expect(events.selections, [_summaryId, null]);
      },
    );

    test('tapping another block commits the current edit', () {
      final events = _Events();
      final map = PdfBlockMap.fromJson(
        _mapJson([
          _blockJson('first', text: 'Pierwszy'),
          _blockJson(
            'second',
            text: 'Drugi',
            rects: [
              {'page': 1, 'x': .1, 'y': .3, 'w': .5, 'h': .05},
            ],
          ),
        ]),
      );
      final controller = _controller(events, map: map);
      addTearDown(controller.dispose);

      controller.tapBlock(_placement(controller, 'first'));
      controller.updateEditingText(controller.session!, 'Pierwszy zmieniony');
      controller.tapBlock(_placement(controller, 'second'));

      expect(controller.layout.text, {'first': 'Pierwszy zmieniony'});
      expect(controller.session!.blockId, 'second');
      expect(controller.selectedId, 'second');
      expect(events.layouts, hasLength(1));
    });

    test('tapping the block that is being edited keeps the session', () {
      final events = _Events();
      final controller = _controller(events);
      addTearDown(controller.dispose);
      controller.tapBlock(_placement(controller, _summaryId));
      final session = controller.session;

      controller.tapBlock(
        _placement(controller, _summaryId),
        normalizedPoint: const Offset(.2, .2),
      );

      expect(identical(controller.session, session), isTrue);
    });

    test('style changes apply to text blocks only and are undoable data', () {
      final events = _Events();
      final controller = _controller(events);
      addTearDown(controller.dispose);

      controller.applyStyle(const PdfStylePatch(bold: true));
      expect(controller.layout.isEmpty, isTrue, reason: 'nothing selected');

      controller.select(controller.blockById(_figureId));
      controller.applyStyle(const PdfStylePatch(bold: true));
      controller.toggleItalic();
      expect(
        controller.layout.isEmpty,
        isTrue,
        reason: 'figures have no text style',
      );

      controller.select(controller.blockById(_summaryId));
      controller.toggleBold();
      controller.applyStyle(const PdfStylePatch(size: 14));
      expect(controller.layout.toJson()['style'], {
        _summaryId: {'bold': true, 'size': 14},
      });
      expect(
        controller.hasStyleOverride(controller.blockById(_summaryId)!),
        isTrue,
      );
      expect(
        controller.effectiveStyle(controller.blockById(_summaryId)!).size,
        14,
      );
      expect(
        events.before.last.style[_summaryId],
        const PdfStylePatch(bold: true),
      );

      controller.resetStyle();
      expect(controller.layout.style, isEmpty);
      expect(
        controller.effectiveStyle(controller.blockById(_summaryId)!).bold,
        isFalse,
      );
    });

    test('deleteSelected hides the block, ends the session and clears the selection', () async {
      final events = _Events();
      final controller = _controller(events);
      addTearDown(controller.dispose);
      controller.tapBlock(_placement(controller, _summaryId));
      controller.updateEditingText(controller.session!, 'Do wyrzucenia');

      controller.deleteSelected();
      await pumpEventQueue();

      expect(controller.layout.hidden, [_summaryId]);
      expect(controller.layout.text, isEmpty);
      expect(controller.isEditing, isFalse);
      expect(controller.selectedId, isNull);
      expect(events.editingEnded, 1);
      expect(
        controller.hitTest(
          1,
          const Offset(300, 270),
          const Size(595.28, 841.89),
        ),
        isNull,
      );
    });

    test('insertBelow anchors to the block and opens the new block after the next map', () {
      final events = _Events();
      final controller = _controller(events);
      addTearDown(controller.dispose);
      controller.select(controller.blockById(_summaryId));

      controller.insertBelow(BriefInsertKind.paragraph);

      final insert = controller.layout.inserts.single;
      expect(insert.after, _summaryId);
      expect(insert.kind, BriefInsertKind.paragraph);
      expect(insert.text, 'Nowy akapit');
      expect(insert.id, startsWith('ins-'));
      expect(controller.session, isNull);

      final next = PdfBlockMap.fromJson(
        _mapJson([
          ..._sampleMap().blocks.map((block) => block.toJson()),
          _blockJson(
            insert.id,
            inserted: true,
            aiTarget: false,
            text: 'Nowy akapit',
            rects: [
              {'page': 1, 'x': .09, 'y': .36, 'w': .82, 'h': .05},
            ],
          ),
        ]),
      );
      controller.setBlocks(next, renderedLayout: controller.layout);

      expect(controller.selectedId, insert.id);
      expect(controller.session!.blockId, insert.id);
      expect(controller.session!.selectAll, isTrue);
      expect(controller.session!.originalText, 'Nowy akapit');

      controller.commitEdit();
      controller.insertBelow(BriefInsertKind.bullet);
      expect(controller.layout.inserts, hasLength(2));
      expect(controller.layout.inserts.first.after, _summaryId);
      expect(controller.layout.inserts.last.after, insert.id);
      expect(controller.layout.inserts.last.kind, BriefInsertKind.bullet);
    });

    test(
      'the selection is cleared when its block vanishes from a new map',
      () async {
        final events = _Events();
        final controller = _controller(events);
        addTearDown(controller.dispose);
        controller.tapBlock(_placement(controller, _summaryId));
        events.selections.clear();

        controller.setBlocks(
          PdfBlockMap.fromJson(_mapJson([_blockJson('other')])),
        );
        await pumpEventQueue();

        expect(controller.selectedId, isNull);
        expect(controller.session, isNull);
        expect(events.selections, [null]);
        expect(events.editingEnded, 1);
      },
    );

    test('a new map keeps an open session whose block still exists', () {
      final events = _Events();
      final controller = _controller(events);
      addTearDown(controller.dispose);
      controller.tapBlock(_placement(controller, _summaryId));
      controller.updateEditingText(controller.session!, 'W trakcie');
      final session = controller.session;

      controller.setBlocks(_sampleMap());

      expect(identical(controller.session, session), isTrue);
      expect(controller.session!.text, 'W trakcie');
      expect(controller.selectedId, _summaryId);
    });

    test('reset and setLayout are silent and drop selection and edits', () {
      final events = _Events();
      final controller = _controller(events);
      addTearDown(controller.dispose);
      controller.tapBlock(_placement(controller, _summaryId));
      events.selections.clear();

      controller.setLayout(BriefLayout(hidden: [_figureId]));
      expect(controller.session, isNull);
      expect(controller.selectedId, isNull);
      expect(controller.layout.hidden, [_figureId]);

      controller.reset(
        layout: BriefLayout.fromJson({
          'hidden': ['x'],
        }),
      );
      expect(controller.layout.hidden, ['x']);
      expect(controller.blocks.isEmpty, isTrue);
      expect(events.selections, isEmpty);
      expect(events.layouts, isEmpty);
      expect(events.before, isEmpty);
    });

    test(
      'a layout over the limits is rejected with a Polish message',
      () async {
        final events = _Events();
        final controller = _controller(
          events,
          layout: BriefLayout(
            text: {for (var i = 0; i < briefMaxTextOverrides; i++) 'b$i': 'x'},
          ),
        );
        addTearDown(controller.dispose);
        controller.tapBlock(_placement(controller, _summaryId));
        controller.updateEditingText(controller.session!, 'Kolejna zmiana');

        controller.commitEdit();
        await pumpEventQueue();

        expect(events.errors, [
          'Zbyt wiele zmienionych tekstów (maks. 400 bloków).',
        ]);
        expect(controller.layout.text, hasLength(briefMaxTextOverrides));
        expect(events.layouts, isEmpty);
        expect(controller.isEditing, isFalse);
      },
    );

    test(
      'hiddenItems lists removed blocks with a flattened 60 character preview',
      () {
        final events = _Events();
        final long = 'Bardzo długi\nopis ryzyka ${'x' * 80}';
        final map = PdfBlockMap.fromJson({
          ..._sampleBlocks(),
          'hidden': [
            {
              'id': _riskId,
              'kind': 'listItem',
              'text': long,
              'label': 'Ryzyko',
            },
            {'id': 'sections.1.risks.0', 'kind': 'listItem', 'text': 'Krótki'},
          ],
        });
        final controller = _controller(
          events,
          map: map,
          layout: BriefLayout(
            hidden: [_riskId, 'sections.1.risks.0', _figureId, 'unknown'],
          ),
        );
        addTearDown(controller.dispose);

        final items = controller.hiddenItems;

        expect(items.map((item) => item.id), [
          _riskId,
          'sections.1.risks.0',
          _figureId,
        ]);
        expect(items[0].label, 'Ryzyko');
        expect(items[0].preview, startsWith('Bardzo długi opis ryzyka x'));
        expect(items[0].preview.length, 61);
        expect(items[0].preview, endsWith('…'));
        expect(items[1].label, 'Punkt listy');
        expect(items[2].label, 'Diagram');

        controller.restore(_riskId);
        expect(controller.layout.hidden, isNot(contains(_riskId)));
        expect(events.layouts, hasLength(1));
      },
    );
  });

  group('inline editor widgets', () {
    void useLargeView(WidgetTester tester) {
      tester.view.physicalSize = const Size(1600, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }

    Widget app(
      BriefInlineEditorController controller, {
      int page = 1,
      double scale = 1,
      bool interactive = true,
      bool Function(Offset local)? onBackgroundTap,
    }) {
      final pageSize = Size(_pageWidth * scale, _pageHeight * scale);
      return MaterialApp(
        home: Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BriefHiddenBlocksButton(controller: controller),
              BriefFormatToolbar(controller: controller, docked: true),
              Expanded(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    key: _pageKey,
                    width: pageSize.width,
                    height: pageSize.height,
                    child: Stack(
                      children: [
                        const Positioned.fill(
                          child: ColoredBox(color: Colors.white),
                        ),
                        BriefBlockPageLayer(
                          controller: controller,
                          pageNumber: page,
                          pageSize: pageSize,
                          fallbackPageWidth: _pageWidth,
                          interactive: interactive,
                          tapRegionBuilder: (context, child, onTap) =>
                              GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onTapUp: (details) =>
                                    onTap(details.localPosition),
                                child: child,
                              ),
                          onBackgroundTap: onBackgroundTap ?? (_) => false,
                        ),
                        BriefBlockEditorField(
                          controller: controller,
                          pageNumber: page,
                          pageSize: pageSize,
                          fallbackPageWidth: _pageWidth,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    Offset at(WidgetTester tester, double nx, double ny, {double scale = 1}) {
      final origin = tester.getTopLeft(find.byKey(_pageKey));
      return origin + Offset(nx * _pageWidth * scale, ny * _pageHeight * scale);
    }

    Future<void> tapAt(WidgetTester tester, Offset position) async {
      await tester.tapAt(position);
      await tester.pump();
      await tester.pump();
    }

    TextField field(WidgetTester tester) =>
        tester.widget<TextField>(find.byKey(_fieldKey));

    Future<BriefInlineEditorController> openEditor(
      WidgetTester tester,
      _Events events, {
      PdfBlockMap? map,
      double scale = 1,
      BriefLayout? layout,
    }) async {
      useLargeView(tester);
      final controller = _controller(events, map: map, layout: layout);
      addTearDown(controller.dispose);
      await tester.pumpWidget(app(controller, scale: scale));
      return controller;
    }

    Future<void> tapToolbar(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pump();
    }

    testWidgets('docked toolbar shows every text option before selection', (
      tester,
    ) async {
      final controller = await openEditor(tester, _Events());

      expect(find.byKey(const ValueKey('brief-toolbar-hint')), findsOneWidget);
      expect(
        find.text('Zaznacz tekst w PDF, aby aktywować opcje formatowania.'),
        findsOneWidget,
      );
      for (final key in [
        'brief-toolbar-font-sans',
        'brief-toolbar-font-serif',
        'brief-toolbar-font-mono',
        'brief-toolbar-size-dec',
        'brief-toolbar-size-input',
        'brief-toolbar-size-inc',
        'brief-toolbar-bold',
        'brief-toolbar-italic',
        'brief-toolbar-underline',
        'brief-toolbar-link',
        'brief-toolbar-color-e11d48',
        'brief-toolbar-color-input',
        'brief-toolbar-align-left',
        'brief-toolbar-align-center',
        'brief-toolbar-align-right',
        'brief-toolbar-align-justify',
        'brief-toolbar-reset',
        'brief-toolbar-delete',
        'brief-insert-paragraph',
        'brief-insert-heading',
        'brief-insert-bullet',
        'brief-insert-pagebreak',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }

      controller.select(controller.blockById(_summaryId));
      await tester.pump();

      expect(find.byKey(const ValueKey('brief-toolbar-hint')), findsNothing);
      expect(find.text('Czcionka'), findsOneWidget);
      expect(find.text('Dodaj link'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('brief-toolbar-font-sans')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('brief-toolbar-link')), findsOneWidget);
    });

    testWidgets(
      'toolbar validates links and applies and removes real link styles',
      (tester) async {
        final controller = await openEditor(tester, _Events());
        controller.select(controller.blockById(_summaryId));
        await tester.pump();
        await tapToolbar(tester, 'brief-toolbar-underline');
        expect(controller.layout.style[_summaryId]?.underline, true);
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => call.method == 'Clipboard.getData'
              ? {'text': 'https://example.test/pasted'}
              : null,
        );
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        await tapToolbar(tester, 'brief-toolbar-link');
        await tester.pumpAndSettle();
        expect(find.byTooltip('Wklej link ze schowka'), findsOneWidget);
        await tester.tap(find.byTooltip('Wklej link ze schowka'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextFormField>(find.byType(TextFormField))
              .controller!
              .text,
          'https://example.test/pasted',
        );
        await tester.enterText(
          find.byType(TextFormField),
          'javascript:alert(1)',
        );
        await tester.tap(find.text('Zastosuj'));
        await tester.pump();
        expect(
          find.text('Podaj poprawny adres http:// lub https://.'),
          findsOneWidget,
        );
        await tester.enterText(
          find.byType(TextFormField),
          'https://example.test/map',
        );
        await tester.tap(find.text('Zastosuj'));
        await tester.pumpAndSettle();
        expect(
          controller.layout.style[_summaryId]?.link,
          'https://example.test/map',
        );
        await tapToolbar(tester, 'brief-toolbar-link');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Usuń link'));
        await tester.pumpAndSettle();
        expect(controller.layout.style[_summaryId]?.link, isNull);
      },
    );

    testWidgets(
      'tapping a text block opens the editor over its rect with its style',
      (tester) async {
        final events = _Events();
        final controller = await openEditor(tester, events);
        expect(find.byKey(_fieldKey), findsNothing);

        await tapAt(tester, at(tester, .5, .325));

        expect(controller.selectedId, _summaryId);
        expect(controller.isEditing, isTrue);
        final input = field(tester);
        expect(input.controller!.text, 'Przeglądarkowa gra strategiczna MMO.');
        expect(input.focusNode!.hasFocus, isTrue);
        expect(input.maxLines, isNull);
        expect(input.style!.fontSize, 10);
        expect(input.style!.fontWeight, FontWeight.w400);
        expect(input.style!.color, const Color(0xFF334155));
        expect(input.textAlign, TextAlign.justify);
        expect(input.decoration!.contentPadding, EdgeInsets.zero);
        expect(input.strutStyle!.forceStrutHeight, isTrue);
        expect(input.inputFormatters, isNotEmpty);

        final rect = tester.getRect(find.byKey(_fieldKey));
        final origin = tester.getTopLeft(find.byKey(_pageKey));
        expect(rect.left, closeTo(origin.dx + .09 * _pageWidth, .5));
        expect(rect.top, closeTo(origin.dy + .30 * _pageHeight, .5));
        expect(rect.width, closeTo(.82 * _pageWidth, .5));
        expect(rect.height, closeTo(3 * 14, 1));
        expect(events.layouts, isEmpty);
      },
    );

    testWidgets('the editor follows the zoom of the page', (tester) async {
      final events = _Events();
      final controller = await openEditor(tester, events, scale: 2);

      await tapAt(tester, at(tester, .5, .325, scale: 2));

      expect(controller.isEditing, isTrue);
      expect(field(tester).style!.fontSize, 20);
      final rect = tester.getRect(find.byKey(_fieldKey));
      final origin = tester.getTopLeft(find.byKey(_pageKey));
      expect(rect.left, closeTo(origin.dx + .09 * _pageWidth * 2, .5));
      expect(rect.width, closeTo(.82 * _pageWidth * 2, .5));
    });

    testWidgets(
      'the editor uses the lineHeight of the block and its justify alignment',
      (tester) async {
        final events = _Events();
        final map = PdfBlockMap.fromJson(
          _mapJson([
            _blockJson(
              'lh',
              text: 'Tekst',
              lineHeight: 12,
              style: {..._plainStyle, 'align': 'justify'},
              rects: [
                {'page': 1, 'x': .09, 'y': .30, 'w': .82, 'h': .05},
              ],
            ),
          ]),
        );
        await openEditor(tester, events, map: map);

        await tapAt(tester, at(tester, .5, .325));

        final input = field(tester);
        expect(input.style!.height, closeTo(1.2, 1e-9));
        expect(input.strutStyle!.height, closeTo(1.2, 1e-9));
        expect(input.strutStyle!.forceStrutHeight, isTrue);
        expect(input.textAlign, TextAlign.justify);
        expect(input.decoration!.isCollapsed, isTrue);
        expect(
          tester.getSize(find.byKey(_fieldKey)).height,
          closeTo(4 * 12, 1),
        );
      },
    );

    testWidgets('the caret is placed at the tap position', (tester) async {
      final events = _Events();
      await openEditor(tester, events);

      await tapAt(tester, at(tester, .09 + .002, .31));
      expect(field(tester).controller!.selection.isCollapsed, isTrue);
      expect(field(tester).controller!.selection.baseOffset, 0);

      await tester.tapAt(at(tester, .5, .6));
      await tester.pump();
      await tapAt(tester, at(tester, .9, .31));
      final text = field(tester).controller!.text;
      expect(field(tester).controller!.selection.baseOffset, text.length);
    });

    testWidgets(
      'typing changes nothing until tapping outside commits the edit',
      (tester) async {
        final events = _Events();
        final controller = await openEditor(tester, events);
        await tapAt(tester, at(tester, .5, .325));

        await tester.enterText(find.byKey(_fieldKey), 'Nowy opis projektu.');
        await tester.pump();

        expect(controller.session!.text, 'Nowy opis projektu.');
        expect(controller.hasPendingTextChange, isTrue);
        expect(events.layouts, isEmpty);
        expect(events.before, isEmpty);

        await tapAt(tester, at(tester, .5, .6));

        expect(find.byKey(_fieldKey), findsNothing);
        expect(controller.isEditing, isFalse);
        expect(controller.layout.toJson()['text'], {
          _summaryId: 'Nowy opis projektu.',
        });
        expect(events.layouts, hasLength(1));
        expect(events.before.single.isEmpty, isTrue);
        expect(events.editingEnded, 1);
        expect(controller.selectedId, _summaryId);
      },
    );

    testWidgets('losing focus and Ctrl+Enter commit the edit', (tester) async {
      final events = _Events();
      final controller = await openEditor(tester, events);
      await tapAt(tester, at(tester, .5, .325));
      await tester.enterText(find.byKey(_fieldKey), 'Pierwsza wersja');

      field(tester).focusNode!.unfocus();
      await tester.pump();
      await tester.pump();

      expect(controller.layout.text, {_summaryId: 'Pierwsza wersja'});
      expect(find.byKey(_fieldKey), findsNothing);

      await tapAt(tester, at(tester, .5, .325));
      await tester.enterText(find.byKey(_fieldKey), 'Druga wersja');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(controller.layout.text, {_summaryId: 'Druga wersja'});
      expect(events.layouts, hasLength(2));
    });

    testWidgets('Escape cancels the edit and restores the previous text', (
      tester,
    ) async {
      final events = _Events();
      final controller = await openEditor(tester, events);
      await tapAt(tester, at(tester, .5, .325));
      await tester.enterText(find.byKey(_fieldKey), 'Zmieniony tekst');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump();

      expect(find.byKey(_fieldKey), findsNothing);
      expect(controller.isEditing, isFalse);
      expect(controller.layout.isEmpty, isTrue);
      expect(events.layouts, isEmpty);
      expect(controller.selectedId, _summaryId);

      await tapAt(tester, at(tester, .5, .325));
      expect(
        field(tester).controller!.text,
        'Przeglądarkowa gra strategiczna MMO.',
      );
    });

    testWidgets('emptying the text hides the block', (tester) async {
      final events = _Events();
      final controller = await openEditor(tester, events);
      await tapAt(tester, at(tester, .5, .325));
      await tester.enterText(find.byKey(_fieldKey), '   ');

      await tapAt(tester, at(tester, .5, .6));

      expect(controller.layout.hidden, [_summaryId]);
      expect(controller.layout.text, isEmpty);
      expect(controller.selectedId, isNull);
      expect(find.byKey(const ValueKey('brief-toolbar-hint')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('brief-cover-$_summaryId#0')),
        findsOneWidget,
      );
    });

    testWidgets('the text length is limited like on the server', (
      tester,
    ) async {
      final events = _Events();
      final controller = await openEditor(tester, events);
      await tapAt(tester, at(tester, .5, .325));

      await tester.enterText(
        find.byKey(_fieldKey),
        'a' * (briefMaxTextLength + 500),
      );

      expect(controller.session!.text.length, briefMaxTextLength);
    });

    testWidgets(
      'bold from Ctrl+B and from the toolbar keeps the field and the typed text',
      (tester) async {
        final events = _Events();
        final controller = await openEditor(tester, events);
        await tapAt(tester, at(tester, .5, .325));
        await tester.enterText(find.byKey(_fieldKey), 'Piszę dalej');

        await tapToolbar(tester, 'brief-toolbar-bold');

        expect(controller.layout.toJson()['style'], {
          _summaryId: {'bold': true},
        });
        expect(field(tester).focusNode!.hasFocus, isTrue);
        expect(field(tester).controller!.text, 'Piszę dalej');
        expect(field(tester).style!.fontWeight, FontWeight.w700);
        expect(controller.session!.text, 'Piszę dalej');

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();

        expect(controller.layout.toJson()['style'], isEmpty);
        expect(field(tester).style!.fontWeight, FontWeight.w400);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();

        expect(controller.layout.toJson()['style'], {
          _summaryId: {'italic': true},
        });
        expect(field(tester).style!.fontStyle, FontStyle.italic);
        expect(events.layouts, hasLength(3));
        expect(controller.isEditing, isTrue);
      },
    );

    testWidgets(
      'the toolbar changes font, size, colour and alignment as partial maps',
      (tester) async {
        final events = _Events();
        final controller = await openEditor(tester, events);
        controller.select(controller.blockById(_summaryId));
        await tester.pump();

        await tapToolbar(tester, 'brief-toolbar-font-serif');
        expect(controller.layout.toJson()['style'], {
          _summaryId: {'font': 'serif'},
        });

        await tapToolbar(tester, 'brief-toolbar-size-inc');
        await tapToolbar(tester, 'brief-toolbar-size-inc');
        await tapToolbar(tester, 'brief-toolbar-size-dec');
        await tapToolbar(tester, 'brief-toolbar-color-e11d48');
        await tapToolbar(tester, 'brief-toolbar-align-center');
        expect(controller.layout.toJson()['style'], {
          _summaryId: {
            'font': 'serif',
            'size': 11,
            'color': '#e11d48',
            'align': 'center',
          },
        });

        await tester.enterText(
          find.byKey(const ValueKey('brief-toolbar-size-input')),
          '18',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('brief-toolbar-color-input')),
          '#ABCDEF',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(controller.layout.toJson()['style'], {
          _summaryId: {
            'font': 'serif',
            'size': 18,
            'color': '#abcdef',
            'align': 'center',
          },
        });
        expect(events.errors, isEmpty);

        await tester.enterText(
          find.byKey(const ValueKey('brief-toolbar-color-input')),
          '#12',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(events.errors, ['Kolor musi mieć format #RRGGBB.']);
        expect(controller.layout.style[_summaryId]!.color, '#abcdef');

        await tapToolbar(tester, 'brief-toolbar-align-justify');
        await tapToolbar(tester, 'brief-toolbar-font-sans');
        expect(controller.layout.style[_summaryId]!.align, isNull);
        expect(controller.layout.style[_summaryId]!.font, isNull);

        await tapToolbar(tester, 'brief-toolbar-reset');
        expect(controller.layout.style, isEmpty);
      },
    );

    testWidgets(
      'delete hides the block and can be restored from the hidden menu',
      (tester) async {
        final events = _Events();
        final controller = await openEditor(tester, events);
        await tapAt(tester, at(tester, .5, .325));
        expect(find.text('Usunięte elementy (0)'), findsOneWidget);

        await tapToolbar(tester, 'brief-toolbar-delete');

        expect(controller.layout.hidden, [_summaryId]);
        expect(controller.selectedId, isNull);
        expect(find.byKey(_fieldKey), findsNothing);
        expect(
          find.byKey(const ValueKey('brief-toolbar-hint')),
          findsOneWidget,
        );
        expect(find.text('Usunięte elementy (1)'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('brief-hidden-button')));
        await tester.pumpAndSettle();
        expect(find.text('Opis projektu'), findsOneWidget);
        expect(
          find.text('Przeglądarkowa gra strategiczna MMO.'),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('brief-restore-$_summaryId')),
        );
        await tester.pumpAndSettle();
        expect(controller.layout.hidden, isEmpty);
        expect(find.text('Brak usuniętych elementów.'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('brief-cover-$_summaryId#0')),
          findsNothing,
        );

        await tester.tap(find.text('Zamknij'));
        await tester.pumpAndSettle();
        expect(find.text('Usunięte elementy (0)'), findsOneWidget);
      },
    );

    testWidgets('the hidden menu lists blocks known only from the block map', (
      tester,
    ) async {
      final events = _Events();
      final controller = await openEditor(
        tester,
        events,
        layout: BriefLayout(hidden: [_riskId]),
      );

      await tester.tap(find.byKey(const ValueKey('brief-hidden-button')));
      await tester.pumpAndSettle();

      expect(find.text('Ryzyko'), findsOneWidget);
      expect(find.text('Ryzyko 2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('brief-restore-$_riskId')));
      await tester.pumpAndSettle();
      expect(controller.layout.hidden, isEmpty);
      expect(events.layouts, hasLength(1));
    });

    testWidgets('the hidden menu button is disabled while the host is busy', (
      tester,
    ) async {
      final controller = _controller(
        _Events(),
        layout: BriefLayout(hidden: [_riskId]),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BriefHiddenBlocksButton(
              controller: controller,
              enabled: false,
            ),
          ),
        ),
      );

      expect(find.text('Usunięte elementy (1)'), findsOneWidget);
      final button = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('brief-hidden-button')),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets(
      '"Dodaj pod spodem" adds an insert anchored to the selected block',
      (tester) async {
        final events = _Events();
        final controller = await openEditor(tester, events);
        await tapAt(tester, at(tester, .5, .325));

        expect(find.text('Akapit'), findsOneWidget);
        expect(find.text('Nagłówek'), findsOneWidget);
        expect(find.text('Punkt listy'), findsOneWidget);
        expect(find.text('Nowa strona'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('brief-insert-paragraph')));
        await tester.pumpAndSettle();

        final insert = controller.layout.inserts.single;
        expect(insert.after, _summaryId);
        expect(insert.kind, BriefInsertKind.paragraph);
        expect(insert.text, 'Nowy akapit');
        expect(insert.id, startsWith('ins-'));
        expect(events.layouts, hasLength(1));
        expect(controller.layout.toJson()['inserts'], [
          {
            'id': insert.id,
            'after': _summaryId,
            'kind': 'paragraph',
            'text': 'Nowy akapit',
            'style': <String, Object?>{},
          },
        ]);
      },
    );

    testWidgets('selecting a figure offers only removal', (tester) async {
      final events = _Events();
      useLargeView(tester);
      final controller = _controller(events);
      addTearDown(controller.dispose);
      await tester.pumpWidget(app(controller, page: 2));

      await tapAt(tester, at(tester, .5, .27));

      expect(controller.selectedId, _figureId);
      expect(controller.isEditing, isFalse);
      expect(find.byKey(_fieldKey), findsNothing);
      expect(find.byKey(const ValueKey('brief-toolbar-label')), findsOneWidget);
      expect(find.text('Diagram'), findsOneWidget);
      expect(find.byKey(const ValueKey('brief-toolbar-bold')), findsNothing);
      expect(
        find.byKey(const ValueKey('brief-insert-paragraph')),
        findsNothing,
      );

      await tapToolbar(tester, 'brief-toolbar-delete');
      expect(controller.layout.hidden, [_figureId]);
      expect(
        find.byKey(const ValueKey('brief-cover-$_figureId#0')),
        findsOneWidget,
      );

      controller.setBlocks(
        PdfBlockMap.fromJson(_mapJson([_blockJson('other')])),
        renderedLayout: controller.layout,
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('brief-cover-$_figureId#0')),
        findsNothing,
      );
    });

    testWidgets(
      'edits are previewed over the old PDF until the next block map arrives',
      (tester) async {
        final events = _Events();
        final controller = await openEditor(tester, events);
        await tapAt(tester, at(tester, .5, .325));
        await tester.enterText(find.byKey(_fieldKey), 'Nowy opis');
        controller.toggleBold();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('brief-preview-$_summaryId')),
          findsNothing,
        );

        await tapAt(tester, at(tester, .5, .6));

        final preview = find.byKey(const ValueKey('brief-preview-$_summaryId'));
        expect(preview, findsOneWidget);
        expect(
          find.descendant(of: preview, matching: find.text('Nowy opis')),
          findsOneWidget,
        );
        final text = tester.widget<Text>(
          find.descendant(of: preview, matching: find.text('Nowy opis')),
        );
        expect(text.style!.fontWeight, FontWeight.w700);

        controller.setBlocks(_sampleMap(), renderedLayout: controller.layout);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('brief-preview-$_summaryId')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'selecting another block commits the edit of the previous one',
      (tester) async {
        final events = _Events();
        final map = PdfBlockMap.fromJson(
          _mapJson([
            _blockJson(
              'first',
              text: 'Pierwszy',
              rects: [
                {'page': 1, 'x': .1, 'y': .1, 'w': .5, 'h': .04},
              ],
            ),
            _blockJson(
              'second',
              text: 'Drugi',
              rects: [
                {'page': 1, 'x': .1, 'y': .3, 'w': .5, 'h': .04},
              ],
            ),
          ]),
        );
        final controller = await openEditor(tester, events, map: map);
        await tapAt(tester, at(tester, .3, .12));
        await tester.enterText(find.byKey(_fieldKey), 'Pierwszy po zmianie');

        await tapAt(tester, at(tester, .3, .32));

        expect(controller.layout.text, {'first': 'Pierwszy po zmianie'});
        expect(controller.selectedId, 'second');
        expect(field(tester).controller!.text, 'Drugi');
      },
    );

    testWidgets(
      'a non-interactive page layer forwards taps to the background handler',
      (tester) async {
        final events = _Events();
        useLargeView(tester);
        final controller = _controller(events);
        addTearDown(controller.dispose);
        final taps = <Offset>[];
        await tester.pumpWidget(
          app(
            controller,
            interactive: false,
            onBackgroundTap: (local) {
              taps.add(local);
              return true;
            },
          ),
        );

        await tapAt(tester, at(tester, .5, .325));

        expect(taps, hasLength(1));
        expect(taps.single.dx, closeTo(.5 * _pageWidth, 1));
        expect(taps.single.dy, closeTo(.325 * _pageHeight, 1));
        expect(controller.selectedId, isNull);
        expect(controller.isEditing, isFalse);
        expect(find.byKey(_fieldKey), findsNothing);
      },
    );

    testWidgets('taps outside of blocks reach the background handler', (
      tester,
    ) async {
      final events = _Events();
      useLargeView(tester);
      final controller = _controller(events);
      addTearDown(controller.dispose);
      final taps = <Offset>[];
      await tester.pumpWidget(
        app(
          controller,
          onBackgroundTap: (local) {
            taps.add(local);
            return false;
          },
        ),
      );

      await tapAt(tester, at(tester, .5, .8));
      await tapAt(tester, at(tester, .5, .325));

      expect(taps, hasLength(1));
      expect(controller.selectedId, _summaryId);
    });

    testWidgets(
      'hovering highlights a block and a selection outline replaces the highlight',
      (tester) async {
        final events = _Events();
        final controller = await openEditor(tester, events);
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        const mark = ValueKey('brief-mark-$_summaryId#0');

        await gesture.moveTo(at(tester, .5, .325));
        await tester.pump();
        expect(find.byKey(mark), findsOneWidget);

        await gesture.moveTo(at(tester, .5, .8));
        await tester.pump();
        expect(find.byKey(mark), findsNothing);

        controller.select(controller.blockById(_summaryId));
        await tester.pump();
        expect(find.byKey(mark), findsOneWidget);

        await tapAt(tester, at(tester, .5, .325));
        expect(find.byKey(_fieldKey), findsOneWidget);
        expect(find.byKey(mark), findsNothing);
      },
    );

    testWidgets(
      'the floating toolbar sits above the block, or below when there is no room',
      (tester) async {
        final events = _Events();
        useLargeView(tester);
        final controller = _controller(events);
        addTearDown(controller.dispose);
        var pageRect = const Rect.fromLTWH(100, 200, _pageWidth, _pageHeight);
        late StateSetter update;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  update = setState;
                  return Stack(
                    children: [
                      BriefFloatingToolbar(
                        controller: controller,
                        pageRectFor: (page) => page == 1 ? pageRect : null,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
        expect(find.byKey(const ValueKey('brief-toolbar')), findsNothing);

        controller.select(controller.blockById(_summaryId));
        await tester.pump();

        final blockTop = 200 + .30 * _pageHeight;
        final above = tester.getRect(
          find.byKey(const ValueKey('brief-toolbar')),
        );
        expect(above.bottom, lessThanOrEqualTo(blockTop));
        expect(above.left, closeTo(100 + .09 * _pageWidth, 1));

        update(
          () => pageRect = const Rect.fromLTWH(
            100,
            -240,
            _pageWidth,
            _pageHeight,
          ),
        );
        await tester.pump();

        final blockBottom = -240 + .35 * _pageHeight;
        final below = tester.getRect(
          find.byKey(const ValueKey('brief-toolbar')),
        );
        expect(below.top, greaterThanOrEqualTo(blockBottom));

        controller.select(controller.blockById(_figureId));
        await tester.pump();
        expect(find.byKey(const ValueKey('brief-toolbar')), findsNothing);
      },
    );
  });
}
