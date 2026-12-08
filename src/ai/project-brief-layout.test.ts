import assert from 'node:assert/strict';
import test, { after } from 'node:test';
import { PDFArray, PDFDict, PDFDocument, PDFHexString, PDFName, PDFNumber, PDFString } from 'pdf-lib';
import PDFKitDocument from 'pdfkit';
import { DocumentKit } from './project-brief-kit.ts';
import type { ProjectBriefInsert, ProjectBriefLayout } from './project-brief-edits.ts';
import {
  buildBlockMap, contentBottom, contentHeight, contentTop, contentWidth, lineHeightFor, pageGeometry, Paginator, planTableColumns, renderFlow,
} from './project-brief-layout.ts';
import type {
  BlockKind, BlockMapPayload, BlockMeta, CaptionSpec, CardItem, CustomItem, DrawEnv, FigureItem, FlowItem, HeadingInfo,
  LaidOutBlock, LaidOutDocument, PageRect, ParagraphItem, Rect, TableColumn, TableItem,
} from './project-brief-layout.ts';
import { createPdfFonts, palette, textStyles } from './project-brief-theme.ts';
import type { TextStyle } from './project-brief-theme.ts';

const body: TextStyle = textStyles.body;
const bodyLine = lineHeightFor(body.size);
const pageWidth = pageGeometry.width;
const pageHeight = pageGeometry.height;
const contentRight = pageWidth - pageGeometry.right;
const fixedDate = new Date('2025-01-02T03:04:05.000Z');
const chrome = { headerLeft: 'Nagłówek żółć', footerLeft: 'Stopka gęślą', coverPages: 0 };
const renderOptions = { title: 'Projekt „Żółć” — raport', author: 'Autor testu', chrome, createdAt: fixedDate };

// Layout-only measuring document shared by every Paginator in this file (nothing is ever drawn on it).
const measureDoc = new PDFKitDocument({ size: 'A4', margin: 0, bufferPages: true });
const measureFonts = createPdfFonts();
after(() => {
  measureDoc.end();
});

// ---- builders ----------------------------------------------------------------------------------

function meta(id: string, kind: BlockKind, text: string, style: TextStyle, label = id): BlockMeta {
  return {
    id, kind, editable: true, removable: true, inserted: false, aiTarget: false, anchor: id, baseText: text, text, style,
    defaultStyle: style, label,
  };
}

function textBlock(id: string, kind: BlockKind, text: string, style: TextStyle, lineHeight = lineHeightFor(style.size)) {
  return { meta: meta(id, kind, text, style), text, style, lineHeight };
}

// Explicit short lines give an exact line count independent of font metrics.
function lines(count: number, prefix: string): string {
  return Array.from({ length: count }, (_, index) => `${prefix} ${index + 1}`).join('\n');
}

function para(id: string, lineCount: number, extra: Partial<ParagraphItem> = {}): ParagraphItem {
  return {
    type: 'paragraph', block: textBlock(id, 'paragraph', lines(lineCount, id), body), spaceBefore: 0, spaceAfter: 0, ...extra,
  };
}

function heading(
  id: string, title: string, level: 1 | 2 | 3, info: Partial<HeadingInfo> = {}, extra: Partial<ParagraphItem> = {},
): ParagraphItem {
  return {
    type: 'paragraph', block: textBlock(id, level === 1 ? 'heading' : 'subheading', title, level === 1 ? textStyles.heading : textStyles.subheading),
    spaceBefore: 14, spaceAfter: 6, keepWithNext: true, heading: { title, level, ...info }, ...extra,
  };
}

function card(id: string, lineCount: number, extra: Partial<CardItem> = {}): CardItem {
  return {
    type: 'card', blocks: [textBlock(id, 'callout', lines(lineCount, id), body)], fill: palette.white, stroke: palette.line,
    spaceBefore: 0, spaceAfter: 0, ...extra,
  };
}

const tableColumns: TableColumn[] = [{ header: 'Nazwa', width: 1 }, { header: 'Opis', width: 2 }];

function table(id: string, rowCount: number, extra: Partial<TableItem> = {}): TableItem {
  return {
    type: 'table', meta: meta(id, 'figure', '', textStyles.caption, 'Tabela'), columns: tableColumns,
    rows: Array.from({ length: rowCount }, (_, row) => [
      textBlock(`${id}.${row}.name`, 'tableCell', `Pozycja ${row + 1}`, textStyles.tableCell, 11.6),
      textBlock(`${id}.${row}.desc`, 'tableCell', `Opis pozycji ${row + 1}`, textStyles.tableCell, 11.6),
    ]),
    spaceBefore: 0, spaceAfter: 0, ...extra,
  };
}

function caption(id: string, text: string, label: string): CaptionSpec {
  return { label, block: textBlock(id, 'caption', text, textStyles.caption, 12) };
}

function figure(id: string, height: number, extra: Partial<FigureItem> = {}): FigureItem {
  return {
    type: 'figure', meta: meta(id, 'figure', '', textStyles.caption, 'Rysunek'), width: 300, height, draw: () => undefined,
    floatable: true, minScale: 0.8, framed: false, padding: 0, spaceBefore: 0, spaceAfter: 0, ...extra,
  };
}

function pageBreak(id?: string, unlessRoom?: number): FlowItem {
  return { type: 'pageBreak', meta: id ? meta(id, 'pagebreak', '', textStyles.caption, 'Nowa strona') : undefined, unlessRoom };
}

const spacer = (height: number): FlowItem => ({ type: 'spacer', height });
const flush: FlowItem = { type: 'flush' };

function filler(lineCount: number, id = 'fill'): ParagraphItem[] {
  const items: ParagraphItem[] = [];
  for (let left = lineCount, part = 0; left > 0; left -= 40, part += 1) items.push(para(`${id}${part}`, Math.min(40, left)));
  return items;
}

// ---- layout / render helpers -------------------------------------------------------------------

function paginate(items: FlowItem[]): { laid: LaidOutDocument; map: BlockMapPayload } {
  const paginator = new Paginator(measureDoc, measureFonts);
  paginator.place(items);
  const laid = paginator.finish();
  return { laid, map: buildBlockMap(laid, []) };
}

test('pagination finishes a finite queue of more than 200 full-page figures without dropping any', async () => {
  const count = 240;
  const result = await renderFlow(() => Array.from({ length: count }, (_, index) =>
    figure(`large-document.${index}`, contentHeight - 1)), renderOptions);
  const laid = result.laidOut;
  assert.equal(laid.pages.length, count);
  assert.equal(laid.blocks.length, count);
  assert.deepEqual(laid.warnings, []);
  assert.equal(laid.blocks.at(-1)?.rects[0]?.page, count);
  assert.equal((await PDFDocument.load(result.pdf)).getPageCount(), count);
});

function rectsOf(laid: LaidOutDocument, id: string): PageRect[] {
  const block = laid.blocks.find((candidate) => candidate.id === id);
  assert.ok(block, `block ${id} was not laid out`);
  return block.rects;
}

const firstRect = (laid: LaidOutDocument, id: string): PageRect => rectsOf(laid, id)[0]!;
const hasBlock = (laid: LaidOutDocument, id: string): boolean => laid.blocks.some((block) => block.id === id);

function near(actual: number, expected: number, label: string, tolerance = 0.01): void {
  assert.ok(Math.abs(actual - expected) <= tolerance, `${label}: expected ${expected}, got ${actual}`);
}

function insideContentArea(rect: Rect, label: string, tolerance = 0.01): void {
  assert.ok(rect.x >= pageGeometry.left - tolerance, `${label}: left edge ${rect.x}`);
  assert.ok(rect.x + rect.w <= contentRight + tolerance, `${label}: right edge ${rect.x + rect.w}`);
  assert.ok(rect.y >= contentTop - tolerance, `${label}: top edge ${rect.y}`);
  assert.ok(rect.y + rect.h <= contentBottom + tolerance, `${label}: bottom edge ${rect.y + rect.h}`);
}

function assertAllInsideContentArea(laid: LaidOutDocument, label: string): void {
  for (const block of laid.blocks) {
    for (const rect of block.rects) {
      assert.ok(rect.page >= 1 && rect.page <= laid.pages.length, `${label}: ${block.id} is on a missing page ${rect.page}`);
      insideContentArea(rect, `${label}: ${block.id}`);
    }
  }
}

// The lowest block of every page that is not the last one: a heading there is stranded from its content.
function strandedHeadings(laid: LaidOutDocument): string[] {
  const lowest = new Map<number, { block: LaidOutBlock; bottom: number }>();
  for (const block of laid.blocks) {
    for (const rect of block.rects) {
      const current = lowest.get(rect.page);
      if (!current || rect.y + rect.h > current.bottom) lowest.set(rect.page, { block, bottom: rect.y + rect.h });
    }
  }
  return [...lowest]
    .filter(([page, { block }]) => page < laid.pages.length && (block.kind === 'heading' || block.kind === 'subheading'))
    .map(([page, { block }]) => `${block.id}@${page}`);
}

type TextCall = { text: string; x: number; y: number; page: number };
type PatchableDocument = {
  switchToPage(index: number): unknown;
  text(text: string, x: number, y: number, options?: unknown): unknown;
};

// Records every text line really drawn, with its (1-based) page, so rects can be compared with the PDF output.
function createTextSpy(): { calls: TextCall[]; attach(doc: PDFKit.PDFDocument): void } {
  const calls: TextCall[] = [];
  return {
    calls,
    attach(doc) {
      const target = doc as unknown as PatchableDocument;
      const switchToPage = target.switchToPage.bind(doc);
      const text = target.text.bind(doc);
      let page = 0;
      target.switchToPage = (index) => {
        page = index;
        return switchToPage(index);
      };
      target.text = (value, x, y, options) => {
        calls.push({ text: value, x, y, page: page + 1 });
        return text(value, x, y, options);
      };
    },
  };
}

async function render(items: FlowItem[], coverPages = 0) {
  const spy = createTextSpy();
  const result = await renderFlow((doc) => {
    spy.attach(doc);
    return items;
  }, { ...renderOptions, chrome: { ...chrome, coverPages } });
  return { ...result, spy, map: buildBlockMap(result.laidOut, []) };
}

function memo<T>(factory: () => Promise<T>): () => Promise<T> {
  let cached: Promise<T> | undefined;
  return () => (cached ??= factory());
}

const headerZone = (call: TextCall): boolean => call.y < 48;
const footerZone = (call: TextCall): boolean => call.y > pageHeight - 50;

// ---- PDF structure helpers (pdf-lib) -----------------------------------------------------------

function decodeText(value: unknown): string {
  return value instanceof PDFHexString || value instanceof PDFString ? value.decodeText() : String(value);
}

type OutlineNode = { title: string; children: OutlineNode[] };

function readOutline(pdf: PDFDocument): OutlineNode[] {
  const root = pdf.catalog.lookupMaybe(PDFName.of('Outlines'), PDFDict);
  const walk = (parent: PDFDict): OutlineNode[] => {
    const nodes: OutlineNode[] = [];
    let item = parent.lookupMaybe(PDFName.of('First'), PDFDict);
    while (item) {
      nodes.push({ title: decodeText(item.lookup(PDFName.of('Title'))), children: walk(item) });
      item = item.lookupMaybe(PDFName.of('Next'), PDFDict);
    }
    return nodes;
  };
  return root ? walk(root) : [];
}

type NamedDestination = { page: number; left: number; top: number };

function readNamedDestinations(pdf: PDFDocument): Map<string, NamedDestination> {
  const entries: [string, PDFArray][] = [];
  const collect = (node: PDFDict): void => {
    const names = node.lookupMaybe(PDFName.of('Names'), PDFArray);
    for (let index = 0; names && index + 1 < names.size(); index += 2) {
      entries.push([decodeText(names.lookup(index)), names.lookup(index + 1, PDFArray)]);
    }
    const kids = node.lookupMaybe(PDFName.of('Kids'), PDFArray);
    for (let index = 0; kids && index < kids.size(); index += 1) collect(kids.lookup(index, PDFDict));
  };
  const dests = pdf.catalog.lookupMaybe(PDFName.of('Names'), PDFDict)?.lookupMaybe(PDFName.of('Dests'), PDFDict);
  if (dests) collect(dests);
  const pages = pdf.getPages();
  const result = new Map<string, NamedDestination>();
  for (const [name, dest] of entries) {
    const ref = String(dest.get(0));
    result.set(name, {
      page: pages.findIndex((page) => String(page.ref) === ref) + 1,
      left: dest.lookup(2, PDFNumber).asNumber(),
      top: dest.lookup(3, PDFNumber).asNumber(),
    });
  }
  return result;
}

// ---- shared flows ------------------------------------------------------------------------------

function longFlow(): FlowItem[] {
  const items: FlowItem[] = [];
  for (let chapter = 0; chapter < 8; chapter += 1) {
    items.push(
      heading(`long.h${chapter}`, `Rozdział ${chapter + 1}`, 1, { dest: `long-${chapter}` }),
      para(`long.a${chapter}`, 30, { spaceAfter: 8 }),
      para(`long.b${chapter}`, 24, { spaceAfter: 8 }),
    );
  }
  return items;
}

function mixedFlow(): FlowItem[] {
  const note = meta('mix.custom.label', 'paragraph', 'Etykieta własna', textStyles.small, 'Etykieta');
  return [
    heading('mix.h1', 'Rozdział mieszany', 1, { dest: 'mix-1' }),
    para('mix.p1', 12, { spaceAfter: 8 }),
    card('mix.card1', 4, { spaceBefore: 6, spaceAfter: 6 }),
    heading('mix.h2', 'Podrozdział', 2, { dest: 'mix-2' }),
    table('mix.table', 24, { caption: caption('mix.table.caption', 'Tabela przykładowa.', 'Tab. 1'), spaceBefore: 10, spaceAfter: 12 }),
    figure('mix.fig1', 220, { framed: true, padding: 8, caption: caption('mix.fig1.caption', 'Rysunek przykładowy.', 'Rys. 1') }),
    para('mix.p2', 30, { spaceAfter: 8 }),
    {
      type: 'custom', height: 60, spaceBefore: 6, spaceAfter: 6, draw: () => undefined,
      blocks: [{ meta: note, rect: { x: 10, y: 5, w: 100, h: 20 } }],
    },
    figure('mix.fig2', 340),
    para('mix.p3', 40, { spaceAfter: 8 }),
    card('mix.card2', 12, { spaceBefore: 6, spaceAfter: 6 }),
    spacer(20),
    figure('mix.fig3', 300, { floatable: false }),
    para('mix.p4', 20),
  ];
}

const longRender = memo(() => render(longFlow()));

// ---- pagination --------------------------------------------------------------------------------

test('long content paginates onto several pages and every page carries blocks', () => {
  const { laid, map } = paginate(longFlow());
  assert.ok(laid.pages.length > 1, `expected several pages, got ${laid.pages.length}`);
  assert.equal(map.pages.length, laid.pages.length);
  map.pages.forEach((page, index) => {
    assert.equal(page.page, index + 1);
    assert.equal(page.width, pageWidth);
    assert.equal(page.height, pageHeight);
  });
  const pagesWithBlocks = [...new Set(map.blocks.flatMap((block) => block.rects.map((rect) => rect.page)))].sort((a, b) => a - b);
  assert.deepEqual(pagesWithBlocks, map.pages.map((page) => page.page));
  assert.deepEqual(laid.warnings, []);
  assertAllInsideContentArea(laid, 'long flow');
});

test('short content stays on a single page', () => {
  const { laid, map } = paginate([heading('s.h', 'Krótki dokument', 1), para('s.p', 5)]);
  assert.equal(laid.pages.length, 1);
  assert.equal(map.pages.length, 1);
  assert.deepEqual(map.blocks.map((block) => block.id), ['s.h', 's.p']);
  near(firstRect(laid, 's.h').y, contentTop, 'the first block starts at the top of the content area');
});

test('hard page breaks always start a new page and never leave a blank page behind', () => {
  const three = paginate([para('a', 3), pageBreak('pb1'), para('b', 3), pageBreak('pb2'), para('c', 3)]);
  assert.equal(three.laid.pages.length, 3);
  assert.deepEqual(['a', 'b', 'c'].map((id) => firstRect(three.laid, id).page), [1, 2, 3]);
  near(firstRect(three.laid, 'b').y, contentTop, 'b starts at the top of its page');
  near(firstRect(three.laid, 'c').y, contentTop, 'c starts at the top of its page');
  for (const [id, page] of [['pb1', 1], ['pb2', 2]] as const) {
    const marker = three.laid.blocks.find((block) => block.id === id);
    assert.equal(marker?.kind, 'pagebreak');
    assert.equal(marker?.rects.length, 1);
    assert.equal(marker?.rects[0]?.page, page, `${id} marks the end of the page it terminates`);
    insideContentArea(marker!.rects[0]!, id);
  }

  assert.equal(paginate([pageBreak(), para('a', 3)]).laid.pages.length, 1, 'a break at the top of the document');
  assert.equal(paginate([para('a', 3), pageBreak(), pageBreak(), para('b', 3)]).laid.pages.length, 2, 'consecutive breaks');
  assert.equal(paginate([para('a', 3), pageBreak()]).laid.pages.length, 1, 'a trailing break');
  assert.equal(paginate([para('a', 25), para('b', 25), pageBreak()]).laid.pages.length, 1, 'a break after an exactly full page');
  assert.equal(paginate([para('a', 25), para('b', 25), pageBreak(), para('c', 1)]).laid.pages.length, 2);
});

test('a soft page break (unlessRoom) is skipped when there is enough room and honoured when there is not', () => {
  const used = 30;
  const room = contentBottom - (contentTop + used * bodyLine);
  const flow = (unlessRoom?: number): LaidOutDocument => paginate([
    para('fill', used), pageBreak('pb', unlessRoom), para('next', 3),
  ]).laid;

  for (const [label, unlessRoom] of [['far below the free space', 100], ['just below the free space', room - 1], ['exactly the free space', room]] as const) {
    const laid = flow(unlessRoom);
    assert.equal(laid.pages.length, 1, `skipped: ${label}`);
    near(firstRect(laid, 'next').y, contentTop + used * bodyLine, `skipped: ${label}`);
  }
  for (const [label, unlessRoom] of [['just above the free space', room + 1], ['no threshold', undefined]] as const) {
    const laid = flow(unlessRoom);
    assert.equal(laid.pages.length, 2, `honoured: ${label}`);
    assert.equal(firstRect(laid, 'next').page, 2);
    near(firstRect(laid, 'next').y, contentTop, `honoured: ${label}`);
  }
  for (const unlessRoom of [100, room + 1]) {
    const marker = firstRect(flow(unlessRoom), 'pb');
    assert.equal(marker.page, 1, 'the marker always stays on the page it was placed on');
    insideContentArea(marker, 'pagebreak marker');
  }
});

test('every block rect is normalised and lies inside the content area', () => {
  const { laid, map } = paginate(mixedFlow());
  assert.ok(laid.pages.length >= 3, `expected the mixed flow to span several pages, got ${laid.pages.length}`);
  assert.deepEqual(laid.warnings, []);
  assertAllInsideContentArea(laid, 'mixed flow');
  assert.equal(new Set(map.blocks.map((block) => block.id)).size, map.blocks.length, 'block ids are unique');
  const tolerance = 0.1;
  for (const block of map.blocks) {
    assert.ok(block.rects.length > 0, `${block.id} has no rect`);
    for (const rect of block.rects) {
      for (const value of [rect.x, rect.y, rect.w, rect.h]) assert.ok(value >= 0 && value <= 1, `${block.id}: ${value} is outside 0..1`);
      assert.ok(rect.x + rect.w <= 1 + 1e-9 && rect.y + rect.h <= 1 + 1e-9, `${block.id} leaves the page`);
      insideContentArea({ x: rect.x * pageWidth, y: rect.y * pageHeight, w: rect.w * pageWidth, h: rect.h * pageHeight }, `${block.id} (normalised)`, tolerance);
    }
  }
  const label = firstRect(laid, 'mix.custom.label');
  near(label.x, pageGeometry.left + 10, 'custom block x is relative to the content box');
  near(label.w, 100, 'custom block width');
});

test('blocks are reported in reading order: page, then position on the page', () => {
  const { map } = paginate(mixedFlow());
  const starts = map.blocks.map((block) => block.rects[0]!);
  for (let index = 1; index < starts.length; index += 1) {
    const [before, after] = [starts[index - 1]!, starts[index]!];
    const ordered = before.page < after.page || (before.page === after.page && (before.y < after.y || (before.y === after.y && before.x <= after.x)));
    assert.ok(ordered, `${map.blocks[index - 1]!.id} must precede ${map.blocks[index]!.id}`);
  }

  const flowIds = ['ord.h1', 'ord.p1', 'ord.card', 'ord.h2', 'ord.table', 'ord.p2', 'ord.fig', 'ord.p3'];
  const ordered = paginate([
    heading('ord.h1', 'Pierwszy', 1), para('ord.p1', 18), card('ord.card', 5), heading('ord.h2', 'Drugi', 2),
    table('ord.table', 12), para('ord.p2', 25), figure('ord.fig', 200, { floatable: false }), para('ord.p3', 30),
  ]);
  assert.ok(ordered.laid.pages.length > 1);
  assert.deepEqual(ordered.map.blocks.map((block) => block.id).filter((id) => flowIds.includes(id)), flowIds);
});

test('no block ever reaches into the bottom margin, whatever the vertical offset', () => {
  const tail = (): FlowItem[] => [
    heading('tail.h', 'Nagłówek końcowy', 1),
    para('tail.p', 7, { spaceAfter: 8 }),
    card('tail.card', 3, { spaceBefore: 6, spaceAfter: 6 }),
    table('tail.table', 4, { caption: caption('tail.table.caption', 'Tabela końcowa.', 'Tab. 1'), spaceBefore: 10, spaceAfter: 12 }),
    figure('tail.float', 150, { spaceBefore: 10, spaceAfter: 12 }),
    figure('tail.fig', 120, { floatable: false, spaceBefore: 10, spaceAfter: 12 }),
    para('tail.last', 3),
  ];
  const expected = ['tail.h', 'tail.p', 'tail.card', 'tail.table', 'tail.table.0.name', 'tail.float', 'tail.fig', 'tail.last'];
  for (let used = 0; used <= 55; used += 1) {
    const { laid } = paginate([...filler(used), ...tail()]);
    const label = `${used} filler lines`;
    assert.deepEqual(laid.warnings, [], label);
    assertAllInsideContentArea(laid, label);
    for (const id of expected) assert.ok(hasBlock(laid, id), `${label}: ${id} is missing`);
  }
});

test('a keep-with-next heading is never stranded at the bottom of a page', () => {
  const followers: [string, () => FlowItem[]][] = [
    ['paragraph', () => [para('next', 6)]],
    ['table', () => [table('next', 5)]],
    ['figure', () => [figure('next', 120, { floatable: false })]],
    ['sub-heading chain', () => [heading('sub', 'Podpunkt', 2), para('next', 6)]],
  ];
  const sweep = (keepWithNext: boolean): { stranded: string[]; moved: number } => {
    const stranded: string[] = [];
    let moved = 0;
    for (const [name, follow] of followers) {
      for (let used = 20; used <= 52; used += 1) {
        const { laid } = paginate([...filler(used), heading('head', 'Nagłówek', 1, {}, { keepWithNext }), ...follow(), para('tail', 2)]);
        assert.ok(hasBlock(laid, 'next') && hasBlock(laid, 'tail'), `${name}, ${used}: content was lost`);
        stranded.push(...strandedHeadings(laid).map((entry) => `${name}/${used}/${entry}`));
        if (firstRect(laid, 'head').page > 1) moved += 1;
      }
    }
    return { stranded, moved };
  };
  const guarded = sweep(true);
  assert.deepEqual(guarded.stranded, []);
  assert.ok(guarded.moved > 0, 'the sweep must reach positions where the heading has to move to the next page');

  // Control: without keepWithNext the same sweep does strand headings, so the sweep above is not vacuous.
  assert.ok(sweep(false).stranded.length > 0, 'the control sweep should strand headings');
});

test('a keep-with-next chain holds at fractional offsets and while earlier floats are pending', () => {
  const followers: [string, () => FlowItem[]][] = [
    ['paragraph', () => [para('next', 6)]],
    ['card', () => [card('next', 3)]],
    ['figure', () => [figure('next', 120, { floatable: false })]],
    ['floating figure', () => [figure('next', 120)]],
  ];
  const stranded: string[] = [];
  for (const [name, follow] of followers) {
    for (let offset = 0; offset <= 141; offset += 0.5) {
      const { laid } = paginate([...filler(40), spacer(offset), heading('head', 'Nagłówek', 1), ...follow(), para('tail', 2)]);
      assert.ok(hasBlock(laid, 'next') && hasBlock(laid, 'tail'), `${name}, ${offset}: content was lost`);
      stranded.push(...strandedHeadings(laid).map((entry) => `${name}/${offset}/${entry}`));
    }
  }
  assert.deepEqual(stranded, []);

  // The floating figure before the heading is already waiting for the next page, so the chain must follow it there.
  const { laid } = paginate([...filler(40), figure('early', 300), heading('head', 'Podpunkt', 2), figure('late', 100)]);
  assert.equal(laid.pages.length, 2);
  assert.deepEqual(strandedHeadings(laid), []);
  assert.equal(firstRect(laid, 'head').page, firstRect(laid, 'late').page);
  assert.ok(firstRect(laid, 'early').page >= 2, 'the early figure was deferred, so the scenario exercises pending floats');
});

// ---- tables ------------------------------------------------------------------------------------

test('a table repeats its header on every continuation page and never splits a row', async () => {
  const rowCount = 90;
  const { laidOut, spy } = await render([
    para('lead', 4, { spaceAfter: 8 }),
    table('grid', rowCount, { caption: caption('grid.caption', 'Zestawienie pozycji.', 'Tab. 1'), spaceBefore: 10 }),
  ]);
  const pages = laidOut.pages.length;
  assert.ok(pages >= 3, `expected the table to span at least three pages, got ${pages}`);

  const fragments = rectsOf(laidOut, 'grid');
  assert.deepEqual(fragments.map((rect) => rect.page), Array.from({ length: pages }, (_, index) => index + 1));
  const continuation = fragments.slice(1);
  for (const rect of continuation) {
    near(rect.y, contentTop, 'continuation header is at the top of its page');
    near(rect.h, continuation[0]!.h, 'continuation header height');
  }
  assert.ok(fragments[0]!.h > continuation[0]!.h, 'the first fragment also holds the caption');

  for (const header of ['Nazwa', 'Opis']) {
    const drawn = spy.calls.filter((call) => call.text === header);
    assert.deepEqual(drawn.map((call) => call.page), fragments.map((rect) => rect.page), `${header} is drawn once per page`);
    drawn.forEach((call) => {
      const fragment = fragments.find((rect) => rect.page === call.page)!;
      assert.ok(call.y >= fragment.y && call.y <= fragment.y + fragment.h, `${header} is drawn inside its header band`);
    });
  }

  let previous: PageRect | undefined;
  for (let row = 0; row < rowCount; row += 1) {
    const cells = [`grid.${row}.name`, `grid.${row}.desc`].map((id) => rectsOf(laidOut, id));
    assert.deepEqual(cells.map((rects) => rects.length), [1, 1], `row ${row} must not be split`);
    const [name, desc] = [cells[0]![0]!, cells[1]![0]!];
    assert.equal(name.page, desc.page);
    near(name.y, desc.y, `row ${row} cells share a baseline`);
    const header = fragments.find((rect) => rect.page === name.page)!;
    assert.ok(name.y >= header.y + header.h - 0.01, `row ${row} lies below the header`);
    assert.ok(name.y + name.h <= contentBottom + 0.01, `row ${row} stays above the bottom margin`);
    if (previous) assert.ok(name.page > previous.page || name.y > previous.y, `row ${row} follows row ${row - 1}`);
    previous = name;
  }

  assert.equal(spy.calls.filter((call) => call.text.startsWith('Pozycja ')).length, rowCount, 'every row is drawn exactly once');
});

test('a table moves to the next page when its header and first two rows do not fit', () => {
  const stays = paginate([...filler(45), table('tbl', 5)]).laid;
  assert.deepEqual(rectsOf(stays, 'tbl').map((rect) => rect.page), [1, 2], 'header plus two rows fit, the rest continues');
  assert.equal(firstRect(stays, 'tbl.1.name').page, 1);
  assert.equal(firstRect(stays, 'tbl.2.name').page, 2);

  // Header plus one row would still fit after 46 lines, but a single row is never left at the bottom of a page.
  for (const used of [46, 48]) {
    const moves = paginate([...filler(used), table('tbl', 5)]).laid;
    assert.deepEqual(rectsOf(moves, 'tbl').map((rect) => rect.page), [2], `${used} lines: neither header nor row is left behind`);
    near(firstRect(moves, 'tbl').y, contentTop, `${used} lines: the table starts at the top of the next page`);
    assert.equal(firstRect(moves, 'tbl.0.name').page, 2);
  }
});

test('a split table never leaves a lone row at the end of a page or carries one to the next page', () => {
  let split = 0;
  let rebalanced = 0;
  for (let used = 0; used <= 52; used += 1) {
    for (const rowCount of [2, 3, 4, 5, 6, 9, 40, 41]) {
      const label = `${used} filler lines, ${rowCount} rows`;
      const { laid } = paginate([...filler(used), table('tbl', rowCount, { caption: caption('tbl.caption', 'Podpis.', 'Tab. 1') })]);
      const perPage = new Map<number, number>();
      for (let row = 0; row < rowCount; row += 1) {
        const page = firstRect(laid, `tbl.${row}.name`).page;
        perPage.set(page, (perPage.get(page) ?? 0) + 1);
      }
      const counts = [...perPage.values()];
      if (counts.length > 1) split += 1;
      for (const count of counts) assert.ok(count >= Math.min(2, rowCount), `${label}: a page holds ${count} row(s) of the table`);
      if (counts.length > 1 && counts[counts.length - 1]! === 2 && counts[counts.length - 2]! > 2) rebalanced += 1;
      // The caption always travels with the header and the first rows.
      assert.equal(firstRect(laid, 'tbl.caption').page, firstRect(laid, 'tbl.0.name').page, label);
      assert.deepEqual(laid.warnings, [], label);
    }
  }
  assert.ok(split > 0, 'the sweep must produce split tables');
  assert.ok(rebalanced > 0, 'the sweep must reach positions where the last row is pulled to the next page');
});

// ---- figures -----------------------------------------------------------------------------------

test('non-floating figures are scaled within minScale or moved to the next page, never overflowing', () => {
  let scaled = 0;
  let moved = 0;
  for (const framed of [false, true]) {
    for (let used = 0; used <= 48; used += 1) {
      const label = `${framed ? 'framed with caption' : 'plain'}, ${used} filler lines`;
      const options: Partial<FigureItem> = framed
        ? { floatable: false, framed: true, padding: 8, caption: caption('fig.caption', 'Podpis rysunku.', 'Rys. 1') }
        : { floatable: false };
      const { laid } = paginate([...filler(used), figure('fig', 300, options), para('after', 2)]);
      assert.deepEqual(laid.warnings, [], label);
      const rects = rectsOf(laid, 'fig');
      assert.equal(rects.length, 1, label);
      const rect = rects[0]!;
      insideContentArea(rect, label);
      const scale = (rect.h - (framed ? 16 : 0)) / 300;
      assert.ok(scale <= 1 + 1e-9 && scale >= 0.8 - 1e-9, `${label}: scale ${scale} is outside 0.8..1`);
      if (rect.page === 1) {
        if (scale < 1 - 1e-9) scaled += 1;
      } else {
        moved += 1;
        near(rect.y, contentTop, `${label}: a moved figure starts at the top of its page`);
        near(scale, 1, `${label}: a moved figure keeps its natural size`);
      }
      if (framed) {
        const [caption] = rectsOf(laid, 'fig.caption');
        assert.equal(caption!.page, rect.page, `${label}: the caption stays with its figure`);
        assert.ok(caption!.y >= rect.y + rect.h - 0.01, `${label}: the caption is below the frame`);
      }
      const after = firstRect(laid, 'after');
      assert.ok(after.page > rect.page || after.y >= rect.y + rect.h - 0.01, `${label}: following content comes after the figure`);
    }
  }
  assert.ok(scaled > 0 && moved > 0, `the sweep must exercise both strategies (scaled ${scaled}, moved ${moved})`);
});

test('an oversized figure is shrunk to fit one page and an impossible one is dropped with a warning', () => {
  const shrunk = paginate([para('lead', 1), figure('big', 1000, { floatable: false })]);
  assert.deepEqual(shrunk.laid.warnings, []);
  const rect = firstRect(shrunk.laid, 'big');
  insideContentArea(rect, 'shrunk figure');
  assert.ok(rect.h < 1000 && rect.h <= contentHeight + 0.01);

  const absurd = paginate([para('lead', 1), figure('huge', 5000, { floatable: false }), para('after', 1)]);
  assert.equal(hasBlock(absurd.laid, 'huge'), false);
  assert.equal(absurd.laid.warnings.length, 1);
  assert.ok(hasBlock(absurd.laid, 'after'), 'content after a dropped figure is still laid out');
});

test('a floatable figure that does not fit moves to the top of the next page while the text flows on', () => {
  const inline = paginate([...filler(10), figure('float', 300)]).laid;
  assert.equal(firstRect(inline, 'float').page, 1, 'a floatable figure that fits stays where it is');
  near(firstRect(inline, 'float').y, contentTop + 10 * bodyLine, 'inline figure position');

  const { laid } = paginate([...filler(40), figure('float', 300), para('after', 3)]);
  assert.equal(laid.pages.length, 2);
  assert.deepEqual(laid.warnings, []);
  const rect = firstRect(laid, 'float');
  assert.equal(rect.page, 2);
  near(rect.y, contentTop, 'deferred figure position');
  near(rect.h, 300, 'deferred figure height');
  assert.equal(firstRect(laid, 'after').page, 1, 'the following paragraph uses the free space on the first page');
});

test('deferred floats are placed by a flush item or a page break and are never lost', () => {
  const flushed = paginate([...filler(40), figure('float', 300), para('before', 3), flush, para('next', 3)]).laid;
  assert.equal(firstRect(flushed, 'before').page, 1);
  assert.equal(firstRect(flushed, 'float').page, 2);
  near(firstRect(flushed, 'float').y, contentTop, 'flushed figure position');
  assert.equal(firstRect(flushed, 'next').page, 2);
  near(firstRect(flushed, 'next').y, contentTop + 300, 'text continues right below the flushed figure');

  const broken = paginate([...filler(40), figure('float', 300), pageBreak('pb'), para('next', 3)]).laid;
  assert.equal(broken.pages.length, 3);
  assert.equal(firstRect(broken, 'float').page, 2, 'a page break first flushes pending floats');
  assert.equal(firstRect(broken, 'next').page, 3);

  const crowded = paginate([...filler(40), figure('A', 300), figure('B', 520), figure('C', 100), para('after', 2)]).laid;
  assert.deepEqual(crowded.warnings, []);
  for (const id of ['A', 'B', 'C']) {
    assert.equal(rectsOf(crowded, id).length, 1, `${id} is placed exactly once`);
  }
  assertAllInsideContentArea(crowded, 'crowded floats');
});

test('consecutive floats keep their order and are each drawn exactly once', async () => {
  const drawn = new Map<string, number>();
  const counted = (id: string, height: number): FigureItem => figure(id, height, {
    draw: () => {
      drawn.set(id, (drawn.get(id) ?? 0) + 1);
    },
  });
  const { laidOut } = await render([...filler(40), counted('A', 300), counted('B', 450), counted('C', 100), para('after', 3)]);
  assert.equal(laidOut.pages.length, 3);
  assert.deepEqual(laidOut.warnings, []);
  const [a, b, c] = ['A', 'B', 'C'].map((id) => firstRect(laidOut, id));
  assert.deepEqual([a!.page, b!.page, c!.page], [2, 2, 3]);
  near(a!.y, contentTop, 'A is at the top of page 2');
  assert.ok(b!.y >= a!.y + a!.h - 0.01, 'B is below A');
  assert.ok(b!.h >= 450 * 0.8 - 0.01 && b!.h < 450, `B is scaled down to fit (${b!.h})`);
  near(c!.y, contentTop, 'C is at the top of page 3');
  assert.equal(firstRect(laidOut, 'after').page, 1);
  assertAllInsideContentArea(laidOut, 'floats');
  assert.deepEqual([...drawn].sort(), [['A', 1], ['B', 1], ['C', 1]]);
});

// ---- paragraphs, cards ---------------------------------------------------------------------------

test('a paragraph taller than the free space splits across pages with one rect per page', async () => {
  const used = 30;
  const total = 40;
  const { laidOut, spy } = await render([para('fill', used), para('split', total)]);
  assert.equal(laidOut.pages.length, 2);
  const rects = rectsOf(laidOut, 'split');
  assert.deepEqual(rects.map((rect) => rect.page), [1, 2]);
  near(rects[0]!.y, contentTop + used * bodyLine, 'the first fragment continues right after the previous block');
  near(rects[1]!.y, contentTop, 'the second fragment starts at the top of the next page');
  near(rects[0]!.h + rects[1]!.h, total * bodyLine, 'no line is lost or duplicated');
  assert.ok(rects[0]!.y + rects[0]!.h <= contentBottom + 0.01);
  assertAllInsideContentArea(laidOut, 'split paragraph');

  const drawn = spy.calls.filter((call) => call.text.startsWith('split '));
  assert.deepEqual(drawn.map((call) => call.text), Array.from({ length: total }, (_, index) => `split ${index + 1}`), 'every line is drawn once, in order');
  rects.forEach((rect) => {
    const onPage = drawn.filter((call) => call.page === rect.page);
    assert.equal(onPage.length * bodyLine, Math.round(rect.h), 'the rect covers exactly the lines drawn on its page');
    assert.ok(onPage[0]!.y >= rect.y - 0.5 && onPage[0]!.y <= rect.y + bodyLine / 2, 'the first line sits at the top of the rect');
    const last = onPage[onPage.length - 1]!;
    assert.ok(last.y >= rect.y + rect.h - bodyLine - 0.5 && last.y <= rect.y + rect.h - bodyLine / 2, 'the last line sits at the bottom of the rect');
  });
});

test('paragraph splitting honours widow and orphan control and keepTogether', () => {
  let splits = 0;
  let moved = 0;
  for (let used = 38; used <= 49; used += 1) {
    const { laid } = paginate([...filler(used), para('subject', 6)]);
    const rects = rectsOf(laid, 'subject');
    assert.ok(rects.length <= 2, `${used}: at most one split`);
    near(rects.reduce((sum, rect) => sum + rect.h, 0), 6 * bodyLine, `${used}: all lines are laid out`);
    if (rects.length === 2) {
      splits += 1;
      for (const rect of rects) assert.ok(rect.h >= 2 * bodyLine - 0.01, `${used}: a fragment of ${rect.h / bodyLine} line(s) is a widow/orphan`);
    } else if (rects[0]!.page === 2) {
      moved += 1;
      near(rects[0]!.y, contentTop, `${used}: a moved paragraph starts at the top`);
    }
  }
  assert.ok(splits > 0 && moved > 0, `the sweep must produce both splits (${splits}) and moves (${moved})`);

  const split = paginate([...filler(40), para('long', 20)]).laid;
  assert.deepEqual(rectsOf(split, 'long').map((rect) => rect.page), [1, 2]);
  const together = paginate([...filler(40), para('long', 20, { keepTogether: true })]).laid;
  assert.deepEqual(rectsOf(together, 'long').map((rect) => rect.page), [2], 'keepTogether moves the whole paragraph');
  near(firstRect(together, 'long').h, 20 * bodyLine, 'keepTogether keeps every line');
});

test('cards never split: they move whole to the next page and an oversized card is clamped with a warning', () => {
  const fits = paginate([...filler(40), card('fits', 8)]).laid;
  assert.equal(firstRect(fits, 'fits').page, 1);
  assert.equal(fits.pages.length, 1);

  const moves = paginate([...filler(40), card('moves', 10)]).laid;
  assert.equal(moves.pages.length, 2);
  assert.deepEqual(rectsOf(moves, 'moves').map((rect) => rect.page), [2], 'the card block is not split');
  near(firstRect(moves, 'moves').h, 10 * bodyLine, 'the whole card text is kept');
  assert.deepEqual(moves.warnings, []);

  const huge = paginate([card('huge', 60), para('after', 2)]).laid;
  assert.equal(huge.warnings.length, 1, 'clamping is reported');
  assert.deepEqual(rectsOf(huge, 'huge').map((rect) => rect.page), [1]);
  insideContentArea(firstRect(huge, 'huge'), 'clamped card');
  assert.ok(firstRect(huge, 'huge').h < 60 * bodyLine);
  assert.ok(hasBlock(huge, 'after'));
});

test('spacing collapses between blocks, vanishes at the top of a page and spacers never apply there', () => {
  const { laid } = paginate([
    para('a', 1, { spaceBefore: 30, spaceAfter: 8 }),
    para('b', 1, { spaceBefore: 14 }),
    para('c', 1, { spaceBefore: 4 }),
    spacer(30),
    para('d', 1),
    pageBreak(),
    spacer(30),
    para('e', 1, { spaceBefore: 25 }),
  ]);
  near(firstRect(laid, 'a').y, contentTop, 'spaceBefore is ignored at the top of the page');
  near(firstRect(laid, 'b').y, contentTop + bodyLine + 14, 'the larger of spaceAfter and spaceBefore wins instead of their sum');
  near(firstRect(laid, 'c').y, firstRect(laid, 'b').y + bodyLine + 4, 'a small spaceBefore is still honoured');
  near(firstRect(laid, 'd').y, firstRect(laid, 'c').y + bodyLine + 30, 'a spacer adds vertical space inside a page');
  assert.equal(firstRect(laid, 'e').page, 2);
  near(firstRect(laid, 'e').y, contentTop, 'neither a spacer nor spaceBefore moves the first block of a page');
});

// ---- custom items --------------------------------------------------------------------------------

test('custom items get the content box, forward page references and a page of their own when full-page', async () => {
  type Seen = { x: number; y: number; width: number; page: number; totalPages: number; later: number | undefined; missing: number | undefined };
  const seen: Seen[] = [];
  const record = (_doc: PDFKit.PDFDocument, x: number, y: number, width: number, env: DrawEnv): void => {
    seen.push({ x, y, width, page: env.page, totalPages: env.totalPages, later: env.pageOf('later'), missing: env.pageOf('does-not-exist') });
  };
  const inline: CustomItem = {
    type: 'custom', height: 40, spaceBefore: 0, spaceAfter: 6, draw: record,
    blocks: [{ meta: meta('probe.label', 'paragraph', 'Etykieta', body), rect: { x: 10, y: 5, w: 100, h: 20 } }],
  };
  const cover: CustomItem = { type: 'custom', height: 0, fullPage: true, spaceBefore: 0, spaceAfter: 0, draw: record };
  const { laidOut } = await render([
    inline, pageBreak(), para('second', 3), pageBreak(), heading('later.h', 'Później', 1, { dest: 'later' }), para('third', 3), cover, para('tail', 3),
  ]);
  assert.equal(laidOut.pages.length, 5);
  assert.deepEqual(seen.map((entry) => entry.page), [1, 4], 'both custom items were drawn exactly once');
  const [content, full] = seen;
  near(content!.x, pageGeometry.left, 'inline custom x');
  near(content!.y, contentTop, 'inline custom y');
  near(content!.width, contentWidth, 'inline custom width');
  assert.equal(content!.totalPages, 5);
  assert.equal(content!.later, 3, 'a custom item can resolve a destination that lies on a later page');
  assert.equal(content!.missing, undefined);
  near(full!.x, 0, 'full-page custom x');
  near(full!.y, 0, 'full-page custom y');
  near(full!.width, pageWidth, 'full-page custom width');
  assert.equal(firstRect(laidOut, 'tail').page, 5, 'the block after a full-page item starts a new page');
  const label = firstRect(laidOut, 'probe.label');
  assert.deepEqual([label.page, label.x, label.y, label.w, label.h], [1, pageGeometry.left + 10, contentTop + 5, 100, 20]);
});

// ---- PDF output ----------------------------------------------------------------------------------

test('renderFlow produces a valid multi-page A4 PDF whose page count matches the layout', async () => {
  const result = await longRender();
  assert.equal(result.pdf.subarray(0, 5).toString('latin1'), '%PDF-');
  assert.ok(result.pdf.subarray(-32).toString('latin1').includes('%%EOF'));
  assert.ok(result.pageCount > 1);
  assert.equal(result.laidOut.pages.length, result.pageCount);
  assert.equal(result.map.pages.length, result.pageCount);

  const loaded = await PDFDocument.load(result.pdf);
  assert.equal(loaded.getPageCount(), result.pageCount);
  for (const page of loaded.getPages()) {
    near(page.getSize().width, pageWidth, 'page width');
    near(page.getSize().height, pageHeight, 'page height');
  }
  assert.equal(loaded.getTitle(), renderOptions.title);
  assert.equal(loaded.getAuthor(), renderOptions.author);
  assert.equal(loaded.getCreationDate()?.getTime(), fixedDate.getTime());
});

test('an empty flow renders one blank valid page with the requested metadata', async () => {
  const result = await renderFlow(() => [], { ...renderOptions, subject: 'Temat „dokumentu”', keywords: 'projekt, żółć' });
  assert.equal(result.pageCount, 1);
  assert.equal(result.laidOut.blocks.length, 0);
  const loaded = await PDFDocument.load(result.pdf);
  assert.equal(loaded.getPageCount(), 1);
  assert.equal(loaded.getSubject(), 'Temat „dokumentu”');
  assert.equal(loaded.getKeywords(), 'projekt, żółć');
});

test('headings with a destination get PDF bookmarks and named destinations', async () => {
  const items: FlowItem[] = [
    {
      type: 'custom', height: 30, spaceBefore: 0, spaceAfter: 6, draw: () => undefined,
      heading: { title: 'Spis treści', level: 1, dest: 'toc' },
    },
    heading('h.ch1', 'Rozdział 1: Wprowadzenie', 1, { dest: 'ch1' }),
    para('p1', 30),
    heading('h.ch1-1', 'Podrozdział 1.1', 2, { dest: 'ch1-1' }),
    para('p2', 40),
    heading('h.ch2', 'Rozdział 2: Żółć gęślą jaźń', 1, { dest: 'ch2' }),
    para('p3', 20),
    heading('h.aux', 'Nagłówek trzeciego poziomu', 3, { dest: 'aux' }),
    heading('h.noout', 'Bez zakładki', 1, { dest: 'noout', outline: false }),
    para('p4', 30),
    para('p5', 30),
  ];
  const { pdf, laidOut } = await render(items);
  assert.ok(laidOut.pages.length >= 4);
  const loaded = await PDFDocument.load(pdf);

  assert.deepEqual(readOutline(loaded), [
    { title: 'Spis treści', children: [] },
    { title: 'Rozdział 1: Wprowadzenie', children: [{ title: 'Podrozdział 1.1', children: [] }] },
    { title: 'Rozdział 2: Żółć gęślą jaźń', children: [] },
  ]);

  const destinations = readNamedDestinations(loaded);
  assert.deepEqual([...destinations.keys()].sort(), ['aux', 'ch1', 'ch1-1', 'ch2', 'noout', 'toc']);
  for (const record of laidOut.headings) {
    const destination = destinations.get(record.dest!)!;
    assert.equal(destination.page, record.page, `${record.dest} points at the page of its heading`);
    assert.equal(destination.page, laidOut.dests.get(record.dest!), `${record.dest} matches the layout destination`);
    near(destination.left, pageGeometry.left, `${record.dest} left`);
    near(destination.top, pageHeight - Math.max(0, record.y - 6), `${record.dest} top`);
  }
  for (const [dest, id] of [['ch1', 'h.ch1'], ['ch1-1', 'h.ch1-1'], ['ch2', 'h.ch2'], ['noout', 'h.noout']] as const) {
    assert.equal(destinations.get(dest)!.page, firstRect(laidOut, id).page, `${dest} is on the page of ${id}`);
  }
  assert.ok(new Set([...destinations.values()].map((destination) => destination.page)).size > 1, 'destinations span several pages');

  const plain = await PDFDocument.load((await render([para('only', 3)])).pdf);
  assert.deepEqual(readOutline(plain), [], 'a document without headings has no bookmarks');
  assert.equal(readNamedDestinations(plain).size, 0);
});

test('rendering the same flow twice is deterministic when createdAt is fixed', async () => {
  const first = await longRender();
  const second = await render(longFlow());
  assert.deepEqual(second.map, first.map);
  assert.deepEqual(second.laidOut.headings, first.laidOut.headings);
  assert.deepEqual([...second.laidOut.dests], [...first.laidOut.dests]);
  assert.ok(second.pdf.equals(first.pdf), 'the PDF bytes are identical');
});

test('the footer counts pages, chrome is skipped on cover pages and the header text is drawn', async () => {
  const { spy, pageCount } = await render([para('cover', 3), pageBreak(), para('a', 3), pageBreak(), para('b', 3)], 1);
  assert.equal(pageCount, 3);
  const footers = spy.calls.filter(footerZone);
  const headers = spy.calls.filter(headerZone);
  assert.deepEqual(footers.filter((call) => call.text.startsWith('Strona ')).map((call) => [call.page, call.text]), [[2, 'Strona 2 z 3'], [3, 'Strona 3 z 3']]);
  assert.deepEqual(footers.filter((call) => call.text === chrome.footerLeft).map((call) => call.page), [2, 3]);
  assert.deepEqual(headers.filter((call) => call.text === chrome.headerLeft).map((call) => call.page), [2, 3]);
  assert.equal(footers.concat(headers).some((call) => call.page === 1), false, 'the cover page carries no header or footer');

  const everyPage = await render([para('a', 3), pageBreak(), para('b', 3)], 0);
  assert.deepEqual(everyPage.spy.calls.filter((call) => call.text.startsWith('Strona ')).map((call) => call.text), ['Strona 1 z 2', 'Strona 2 z 2']);
});

test('the running header follows items at the top of a page immediately and later ones from the next page', async () => {
  const { spy, pageCount } = await render([
    { type: 'running', title: 'Rozdział A' }, para('p1', 3), pageBreak(),
    para('p2', 3), { type: 'running', title: 'Rozdział B' }, pageBreak(),
    para('p3', 3), pageBreak(),
    heading('h4', 'Rozdział C', 1, { running: 'Rozdział C' }), para('p4', 3),
  ]);
  assert.equal(pageCount, 4);
  const running = [1, 2, 3, 4].map((page) => spy.calls.filter((call) => call.page === page && headerZone(call) && call.text !== chrome.headerLeft).map((call) => call.text));
  assert.deepEqual(running, [['Rozdział A'], ['Rozdział A'], ['Rozdział B'], ['Rozdział C']]);
});

test('text rects match where the lines are really drawn, including Polish characters', async () => {
  const polish = 'Zażółć gęślą jaźń';
  const { laidOut, spy } = await render([
    { type: 'paragraph', block: textBlock('pl', 'paragraph', polish, body), spaceBefore: 0, spaceAfter: 6 },
    para('x', 3),
  ]);
  const drawn = spy.calls.find((call) => call.text === polish);
  assert.ok(drawn, 'the Polish line is drawn unchanged');
  const rect = firstRect(laidOut, 'pl');
  assert.equal(drawn.page, rect.page);
  assert.ok(drawn.y >= rect.y - 0.5 && drawn.y <= rect.y + bodyLine / 2);
  assert.ok(drawn.x >= rect.x - 0.01 && drawn.x <= rect.x + rect.w);
});

test('drawn lines match their block rects and nothing is drawn in the margins around the content area', async () => {
  const { laidOut, spy } = await render(mixedFlow());
  assert.ok(laidOut.pages.length >= 3);

  for (const call of spy.calls) {
    const where = `page ${call.page}: "${call.text}" at y=${call.y.toFixed(1)}`;
    if (headerZone(call)) assert.equal(call.text, chrome.headerLeft, where);
    else if (footerZone(call)) assert.ok(call.text === chrome.footerLeft || /^Strona \d+ z \d+$/.test(call.text), where);
    else assert.ok(call.y >= contentTop - 1 && call.y < contentBottom, `${where} is outside the content area`);
  }

  for (const [id, count] of [['mix.p1', 12], ['mix.p2', 30], ['mix.p3', 40], ['mix.p4', 20]] as const) {
    const rects = rectsOf(laidOut, id);
    const first = spy.calls.find((call) => call.text === `${id} 1`);
    const last = spy.calls.find((call) => call.text === `${id} ${count}`);
    assert.ok(first && last, `${id}: the first and the last line are drawn`);
    assert.equal(spy.calls.filter((call) => call.text.startsWith(`${id} `)).length, count, `${id}: every line is drawn once`);
    assert.equal(first.page, rects[0]!.page, `${id}: first line page`);
    assert.ok(first.y >= rects[0]!.y - 0.5 && first.y <= rects[0]!.y + bodyLine / 2, `${id}: the first line sits at the top of its rect`);
    const end = rects[rects.length - 1]!;
    assert.equal(last.page, end.page, `${id}: last line page`);
    assert.ok(last.y >= end.y + end.h - bodyLine - 0.5 && last.y <= end.y + end.h - bodyLine / 2, `${id}: the last line sits at the bottom of its rect`);
  }

  const frame = firstRect(laidOut, 'mix.fig1');
  const captionRect = firstRect(laidOut, 'mix.fig1.caption');
  const label = spy.calls.filter((call) => call.text === 'Rys. 1');
  const captionText = spy.calls.filter((call) => call.text === 'Rysunek przykładowy.');
  assert.deepEqual([label.length, captionText.length], [1, 1], 'the figure caption is drawn once');
  assert.equal(captionRect.page, frame.page, 'the caption stays on the page of its figure');
  assert.ok(captionRect.y >= frame.y + frame.h - 0.01, 'the caption is below the figure frame');
  assert.equal(label[0]!.page, frame.page);
  assert.ok(label[0]!.y >= captionRect.y - 0.5 && label[0]!.y <= captionRect.y + captionRect.h, 'the caption label sits in the caption band');
  assert.ok(captionText[0]!.x >= captionRect.x - 0.5, 'the caption text starts after its label');
});

test('renderFlow rejects with the original error when building or drawing fails', async () => {
  await assert.rejects(renderFlow(() => {
    throw new Error('build failed');
  }, renderOptions), /build failed/);
  const failing: CustomItem = {
    type: 'custom', height: 10, spaceBefore: 0, spaceAfter: 0, draw: () => {
      throw new Error('draw failed');
    },
  };
  await assert.rejects(renderFlow(() => [para('a', 2), failing], renderOptions), /draw failed/);
});

// ---- block map -----------------------------------------------------------------------------------

test('buildBlockMap keeps block metadata, rounds rects, forwards hidden blocks and de-duplicates warnings', () => {
  const custom: BlockMeta = {
    ...meta('meta.x', 'paragraph', 'Tekst', body, 'Etykieta'), editable: false, removable: false, aiTarget: true, anchor: 'inny',
    lineHeight: 15,
  };
  const { laid } = paginate([{
    type: 'paragraph', block: { meta: custom, text: 'Tekst', style: body, lineHeight: 15 }, spaceBefore: 0, spaceAfter: 0, indent: 20,
  }]);
  const hidden = [{ id: 'gone', kind: 'paragraph' as const, text: 'Ukryty', label: 'Akapit' }];
  const map = buildBlockMap(laid, hidden, ['Ostrzeżenie', 'Ostrzeżenie', 'Inne']);

  assert.deepEqual(map.pages, [{ page: 1, width: pageWidth, height: pageHeight }]);
  assert.deepEqual(map.hidden, hidden);
  assert.deepEqual(map.warnings, ['Ostrzeżenie', 'Inne']);
  assert.equal(map.blocks.length, 1);
  const { rects, ...rest } = map.blocks[0]!;
  assert.deepEqual(rest, custom);
  assert.deepEqual(rects, [{
    page: 1,
    x: Math.round(((pageGeometry.left + 20) / pageWidth) * 10000) / 10000,
    y: Math.round((contentTop / pageHeight) * 10000) / 10000,
    w: Math.round(((contentWidth - 20) / pageWidth) * 10000) / 10000,
    h: Math.round((15 / pageHeight) * 10000) / 10000,
  }]);
  assert.equal(buildBlockMap(laid, []).warnings.length, 0);
});

test('a flow built with DocumentKit lays out into the documented block map', () => {
  const kit = new DocumentKit(null);
  kit.paragraph({ id: 'kit.title', kind: 'heading', text: 'Tytuł rozdziału', style: textStyles.heading, label: 'Tytuł' }, {
    keepWithNext: true, spaceBefore: 14, heading: { title: 'Tytuł rozdziału', level: 1, dest: 'kit' },
  });
  kit.paragraph({ id: 'kit.body', kind: 'paragraph', text: lines(12, 'kit'), style: body, label: 'Treść', aiTarget: true });
  kit.card([
    { id: 'kit.card.a', kind: 'callout', text: 'Pierwszy blok karty', style: body, label: 'Karta A' },
    { id: 'kit.card.b', kind: 'callout', text: 'Drugi blok karty', style: body, label: 'Karta B' },
  ], { anchor: 'kit.card.a', fill: palette.white, stroke: palette.line });
  kit.table({
    id: 'kit.table', label: 'Tabela', caption: { id: 'kit.table.caption', text: 'Podpis tabeli.' }, columns: tableColumns,
    rows: [[{ text: 'A', id: 'kit.table.0.a' }, { text: 'Opis A', id: 'kit.table.0.b' }]],
  });
  kit.figure({
    id: 'kit.fig', label: 'Rysunek', visual: { width: 200, height: 100, draw: () => undefined },
    caption: { id: 'kit.fig.caption', text: 'Podpis rysunku.' },
  });

  const { laid, map } = paginate(kit.items);
  assert.deepEqual(kit.warnings, []);
  assert.deepEqual(laid.warnings, []);
  assert.equal(laid.pages.length, 1);
  assert.deepEqual(map.blocks.map((block) => block.id), [
    'kit.title', 'kit.body', 'kit.card.a', 'kit.card.b', 'kit.table', 'kit.table.caption', 'kit.table.0.a', 'kit.table.0.b',
    'kit.fig', 'kit.fig.caption',
  ]);
  const byId = new Map(map.blocks.map((block) => [block.id, block]));
  assert.equal(byId.get('kit.title')!.kind, 'heading');
  assert.equal(byId.get('kit.body')!.aiTarget, true);
  assert.equal(byId.get('kit.body')!.lineHeight, bodyLine);
  assert.equal(byId.get('kit.table')!.kind, 'figure');
  assert.equal(byId.get('kit.table')!.editable, false);
  assert.equal(byId.get('kit.table.caption')!.kind, 'caption');
  assert.equal(byId.get('kit.table.caption')!.anchor, 'kit.table');
  assert.equal(byId.get('kit.table.caption')!.editable, true);
  assert.equal(byId.get('kit.table.0.a')!.kind, 'tableCell');
  assert.equal(byId.get('kit.table.0.a')!.anchor, 'kit.table');
  assert.equal(byId.get('kit.fig.caption')!.anchor, 'kit.fig');
  assert.deepEqual(laid.dests.get('kit'), 1);
  const figureItem = kit.items.find((item): item is FigureItem => item.type === 'figure');
  assert.equal(figureItem?.caption?.label, 'Rys. 1');
  const tableItem = kit.items.find((item): item is TableItem => item.type === 'table');
  assert.equal(tableItem?.caption?.label, 'Tab. 1');
});

// ---- regressions: captions, figure order, long text and anchors -------------------------------------

test('a table caption is drawn above the header, registered as a block and not repeated on continuation pages', async () => {
  const { laidOut, spy } = await render([
    table('cap', 60, { caption: caption('cap.caption', 'Zestawienie pozycji.', 'Tab. 1'), spaceBefore: 10 }),
  ]);
  assert.ok(laidOut.pages.length >= 2, 'the table continues on a second page');
  const registered = rectsOf(laidOut, 'cap.caption');
  assert.equal(registered.length, 1, 'only the first fragment carries the caption');
  assert.equal(registered[0]!.page, 1);
  const label = spy.calls.filter((call) => call.text === 'Tab. 1');
  assert.equal(label.length, 1, 'the numbered label is drawn once');
  assert.ok(spy.calls.some((call) => call.page === 1 && call.text.includes('Zestawienie pozycji.')), 'the caption text is drawn');
  const header = spy.calls.find((call) => call.page === 1 && call.text === 'Nazwa')!;
  assert.ok(label[0]!.y < header.y, 'the caption sits above the header row');
  near(registered[0]!.y, firstRect(laidOut, 'cap').y, 'the caption starts where the table starts');
});

test('floating figures keep their reading order when an earlier one has to wait for the next page', () => {
  const { laid } = paginate([
    ...filler(40), figure('fl.one', 380), figure('fl.two', 420), figure('fl.three', 90), para('fl.tail', 3),
  ]);
  const spots = ['fl.one', 'fl.two', 'fl.three'].map((id) => firstRect(laid, id));
  for (let index = 1; index < spots.length; index += 1) {
    const before = spots[index - 1]!;
    const now = spots[index]!;
    assert.ok(
      now.page > before.page || (now.page === before.page && now.y > before.y),
      `figure ${index + 1} must not overtake figure ${index}`,
    );
  }
  assert.deepEqual(laid.warnings, []);
});

test('a figure larger than an empty page is shrunk to fit instead of being dropped', () => {
  const { laid } = paginate([figure('huge', 900, { minScale: 0.95 })]);
  assert.ok(hasBlock(laid, 'huge'));
  assert.deepEqual(laid.warnings, []);
  assertAllInsideContentArea(laid, 'huge figure');
});

test('a very long paragraph is split over pages without being shortened', async () => {
  const lineCount = 140;
  const { laidOut, spy } = await render([para('long', lineCount)]);
  assert.ok(rectsOf(laidOut, 'long').length >= 3, 'the paragraph spans at least three pages');
  assert.equal(spy.calls.filter((call) => call.text.startsWith('long ')).length, lineCount, 'no line was cut off');
  assert.deepEqual(laidOut.warnings, []);
});

test('a table cell taller than a page is shortened and the layout reports it', () => {
  const tall = table('tall', 0, {
    rows: [[textBlock('tall.0.name', 'tableCell', 'Pozycja', textStyles.tableCell, 11.6),
      textBlock('tall.0.desc', 'tableCell', lines(160, 'wiersz'), textStyles.tableCell, 11.6)]],
  });
  const { laid } = paginate([tall]);
  assert.deepEqual(laid.warnings, ['Jeden z elementów został skrócony, bo nie mieści się na stronie.']);
  assertAllInsideContentArea(laid, 'tall table');
  assert.deepEqual(paginate([table('fine', 5)]).laid.warnings, []);
});

const insertOf = (id: string, after: string, text = `Tekst ${id}`): ProjectBriefInsert => ({ id, after, kind: 'paragraph', text });
const layoutWith = (inserts: ProjectBriefInsert[]): ProjectBriefLayout => ({ text: {}, style: {}, hidden: [], inserts });
const kitText = (id: string, text: string) => ({ id, kind: 'paragraph' as const, text, style: body, label: id });

test('every block of a card shares the card anchor, so an insert lands below the whole card', () => {
  const kit = new DocumentKit(layoutWith([insertOf('ins-card-0001', 'kit.card.a')]));
  kit.card([
    { id: 'kit.card.a', kind: 'callout', text: 'Pierwszy blok karty', style: body, label: 'Karta A' },
    { id: 'kit.card.b', kind: 'callout', text: 'Drugi blok karty', style: body, label: 'Karta B' },
  ], { anchor: 'kit.card.a', fill: palette.white, stroke: palette.line });
  kit.paragraph(kitText('kit.next', 'Dalszy tekst'));
  kit.finish();
  assert.deepEqual(kit.warnings, []);
  const { map } = paginate(kit.items);
  assert.deepEqual(map.blocks.map((block) => block.id), ['kit.card.a', 'kit.card.b', 'ins-card-0001', 'kit.next']);
  assert.equal(map.blocks.find((block) => block.id === 'kit.card.b')!.anchor, 'kit.card.a');
});

test('a figure with text inserted below it stays in place instead of floating to a later page', () => {
  const visual = { width: 200, height: 380, draw: () => undefined };
  const build = (layout: ProjectBriefLayout | null) => {
    const kit = new DocumentKit(layout);
    kit.push(...filler(40));
    kit.figure({ id: 'kit.fig', label: 'Rysunek', visual, caption: { id: 'kit.fig.caption', text: 'Podpis rysunku.' } });
    kit.paragraph(kitText('kit.after', 'Tekst po rysunku'));
    kit.finish();
    return kit;
  };
  const floatableOf = (kit: DocumentKit): boolean | undefined => kit.items.find((item): item is FigureItem => item.type === 'figure')?.floatable;
  assert.equal(floatableOf(build(null)), true, 'a figure without inserts may float');

  const kit = build(layoutWith([insertOf('ins-fig-00001', 'kit.fig')]));
  assert.equal(floatableOf(kit), false);
  const { laid } = paginate(kit.items);
  const figureRect = firstRect(laid, 'kit.fig');
  const insertRect = firstRect(laid, 'ins-fig-00001');
  assert.ok(
    insertRect.page > figureRect.page || (insertRect.page === figureRect.page && insertRect.y > figureRect.y + figureRect.h),
    'the inserted text follows the figure',
  );
});

test('inserts anchored at themselves or in a cycle appear once, and a long chain of inserts is placed in full', () => {
  const chain = Array.from({ length: 60 }, (_, index) => insertOf(
    `ins-chain-${String(index).padStart(4, '0')}`,
    index === 0 ? 'kit.body' : `ins-chain-${String(index - 1).padStart(4, '0')}`,
  ));
  const kit = new DocumentKit(layoutWith([
    insertOf('ins-self-0001', 'ins-self-0001'),
    insertOf('ins-loop-a001', 'ins-loop-b001'),
    insertOf('ins-loop-b001', 'ins-loop-a001'),
    ...chain,
  ]));
  kit.paragraph(kitText('kit.body', 'Tekst bazowy'));
  kit.finish();
  const { map } = paginate(kit.items);
  const ids = map.blocks.map((block) => block.id);
  assert.equal(new Set(ids).size, ids.length, 'no insert is repeated');
  assert.deepEqual(ids.slice(0, 61), ['kit.body', ...chain.map((insert) => insert.id)], 'the chain follows its anchor in full');
  assert.deepEqual(
    ids.slice(61).sort(), ['ins-loop-a001', 'ins-loop-b001', 'ins-self-0001'],
    'unreachable inserts are moved to the end exactly once',
  );
  assert.equal(kit.warnings.length, 1);
});

// ---- table column planning ---------------------------------------------------------------------

const townHallHeaders = ['Nazwa budynku', 'Drewno', 'Kamień', 'Złoto', 'Czas budowy', 'Wymagania', 'Efekt', 'Poziom max'];
const townHallRows: string[][] = [
  ['Kamieniołom', '50', '20', '20', '2 godz.', 'Skała w promieniu 2 pól', 'Wydobycie kamienia, +12 kamienia na godzinę', '7'],
  ['Zamek', '400', '800', '600', '24 godz.', 'Ratusz poz. 10, Mury obronne poz. 8', 'Siedziba władcy, odblokowuje zakończenie kampanii', '3'],
  ['Alchemik', '50', '50', '180', '6 godz. 30 min', 'Biblioteka poz. 1', 'Mikstury i ulepszenia surowców', '4'],
  ['Wieża strażnicza', '30', '90', '25', '1 godz. 30 min', 'Mury obronne poz. 1', 'Wczesne ostrzeganie, zasięg widzenia +6 pól', '4'],
];

function widestLine(text: string, bold: boolean): number {
  return Math.max(...text.split('\n').map((line) => measureFonts.width(measureDoc, line.trim(), { ...textStyles.tableCell, bold })));
}

function widestWord(text: string, bold: boolean): number {
  return Math.max(...text.split(/\s+/).map((word) => measureFonts.width(measureDoc, word, { ...textStyles.tableCell, bold })));
}

test('planned table columns keep short columns on one line and give prose the remaining room', () => {
  const columns = planTableColumns(measureDoc, measureFonts, townHallHeaders, townHallRows);
  assert.deepEqual(columns.map((column) => column.header), townHallHeaders);
  near(columns.reduce((sum, column) => sum + column.width, 0), contentWidth, 'the widths add up to the content width');
  assert.deepEqual(columns.map((column) => column.align ?? 'left'), ['left', 'right', 'right', 'right', 'right', 'left', 'left', 'right']);

  townHallHeaders.forEach((header, index) => {
    const cells = townHallRows.map((row) => row[index]!);
    const inner = columns[index]!.width - 14;
    const bold = index === 0;
    for (const cell of cells) assert.ok(inner >= widestWord(cell, bold), `column «${header}» is wide enough for the word in «${cell}»`);
    assert.ok(inner >= widestWord(header, true), `column «${header}» is wide enough for its own header`);
  });
  for (const index of [1, 2, 3, 4, 7]) {
    const inner = columns[index]!.width - 14;
    for (const row of townHallRows) assert.ok(inner >= widestLine(row[index]!, false), `«${townHallHeaders[index]}» keeps «${row[index]}» on a single line`);
  }
  const widest = Math.max(...columns.map((column) => column.width));
  assert.equal(columns[6]!.width, widest, 'the prose column is the widest one');
});

test('numbers are right-aligned, short labels centred, narrow tables stay proportional and missing cells are tolerated', () => {
  const columns = planTableColumns(measureDoc, measureFonts, ['Kod', 'Poziom', 'Status', 'Opis'], [
    ['1', 'niski', 'aktywny', 'Pierwszy wiersz tabeli z dłuższym opisem, który wymaga zawijania do kilku linii'],
    ['2', 'średni', 'wstrzymany', 'Drugi wiersz tabeli z dłuższym opisem, który także wymaga zawijania do kilku linii'],
    ['3', 'wysoki', 'aktywny'],
  ]);
  assert.deepEqual(columns.map((column) => column.align ?? 'left'), ['right', 'center', 'center', 'left']);
  // Widths are only proportions: the table is stretched to the content width when it is laid out.
  assert.ok(columns.reduce((sum, column) => sum + column.width, 0) <= contentWidth + 0.01);
  assert.equal(columns[3]!.width, Math.max(...columns.map((column) => column.width)));

  const empty = planTableColumns(measureDoc, measureFonts, ['A', 'B', 'C'], []);
  assert.ok(empty.every((column) => Number.isFinite(column.width) && column.width > 0 && column.align === 'left'));
});

test('an unbreakable token wider than the page does not starve the other columns', () => {
  const token = 'identyfikatorzasobuwbardzodlugiejnazwiebezspacjiiodstepow'.repeat(3);
  const columns = planTableColumns(measureDoc, measureFonts, ['Identyfikator', 'Typ', 'Uwagi', 'Poziom', 'Koszt', 'Czas', 'Efekt', 'Max'], [
    [token, 'budynek', 'Opis uwagi do wiersza', 'niski', '10', '1 godz.', 'Efekt specjalny', '5'],
    ['b', 'budynek', 'Drugi opis uwagi', 'wysoki', '20', '2 godz.', 'Inny efekt', '6'],
  ]);
  near(columns.reduce((sum, column) => sum + column.width, 0), contentWidth, 'the widths add up to the content width');
  assert.ok(columns.every((column) => Number.isFinite(column.width) && column.width >= 34), 'every column keeps a readable minimum');
  assert.ok(columns[0]!.width < contentWidth * 0.5, `the long token takes less than half of the width (${columns[0]!.width})`);
});
