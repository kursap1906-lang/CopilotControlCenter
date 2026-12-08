import PDFDocument from 'pdfkit';
import {
  createPdfFonts, palette, softSegments, textStyles, wrapText,
  type PdfFonts, type TextAlign, type TextStyle, type WrappedLine,
} from './project-brief-theme.ts';

export const pageGeometry = {
  width: 595.28,
  height: 841.89,
  left: 55,
  right: 55,
  top: 72,
  bottom: 68,
} as const;
export const contentWidth = pageGeometry.width - pageGeometry.left - pageGeometry.right;
export const contentTop: number = pageGeometry.top;
export const contentBottom = pageGeometry.height - pageGeometry.bottom;
export const contentHeight = contentBottom - contentTop;

export type Rect = { x: number; y: number; w: number; h: number };
export type PageRect = Rect & { page: number };

export type BlockKind =
  | 'title' | 'heading' | 'subheading' | 'paragraph' | 'listItem' | 'tableCell' | 'caption' | 'callout'
  | 'figure' | 'pagebreak';

export type BlockMeta = {
  id: string;
  kind: BlockKind;
  editable: boolean;
  removable: boolean;
  inserted: boolean;
  aiTarget: boolean;
  anchor: string;
  baseText: string;
  text: string;
  style: TextStyle;
  defaultStyle: TextStyle;
  label: string;
  lineHeight?: number;
};

export type LaidOutBlock = BlockMeta & { rects: PageRect[] };

export type Marker = {
  kind: 'bullet' | 'number' | 'check' | 'warning' | 'info' | 'none';
  label?: string;
  color?: string;
};

export type TextBlock = {
  meta?: BlockMeta;
  text: string;
  style: TextStyle;
  lineHeight: number;
  gapAfter?: number;
};

export type HeadingInfo = {
  title: string;
  level: 1 | 2 | 3;
  dest?: string;
  outline?: boolean;
  running?: string;
};

export type DrawEnv = {
  fonts: PdfFonts;
  page: number;
  totalPages: number;
  pageOf(dest: string): number | undefined;
  outline(level: 1 | 2 | 3, title: string): void;
};

export type ParagraphItem = {
  type: 'paragraph';
  block: TextBlock;
  spaceBefore: number;
  spaceAfter: number;
  indent?: number;
  marker?: Marker;
  heading?: HeadingInfo & { decor?: 'bar' | 'rule' | 'none'; accent?: string };
  keepWithNext?: boolean;
  keepTogether?: boolean;
  minLines?: number;
};

export type CardItem = {
  type: 'card';
  meta?: BlockMeta;
  blocks: TextBlock[];
  marker?: Marker;
  fill: string;
  stroke: string;
  accent?: string;
  radius?: number;
  paddingX?: number;
  paddingY?: number;
  connect?: { prev: boolean; next: boolean };
  spaceBefore: number;
  spaceAfter: number;
  keepWithNext?: boolean;
};

export type TableColumn = { header: string; width: number; align?: TextAlign; bold?: boolean };
export type TableItem = {
  type: 'table';
  meta?: BlockMeta;
  columns: TableColumn[];
  rows: TextBlock[][];
  caption?: CaptionSpec;
  headerFill?: string;
  spaceBefore: number;
  spaceAfter: number;
  keepWithNext?: boolean;
};

export type CaptionSpec = { label: string; block: TextBlock };

export type FigureItem = {
  type: 'figure';
  meta?: BlockMeta;
  width: number;
  height: number;
  draw: (doc: PDFKit.PDFDocument, x: number, y: number) => void;
  caption?: CaptionSpec;
  floatable: boolean;
  minScale: number;
  framed: boolean;
  padding: number;
  spaceBefore: number;
  spaceAfter: number;
  keepWithNext?: boolean;
};

export type CustomItem = {
  type: 'custom';
  height: number;
  draw: (doc: PDFKit.PDFDocument, x: number, y: number, width: number, env: DrawEnv) => void;
  blocks?: { meta: BlockMeta; rect: Rect }[];
  heading?: HeadingInfo;
  fullPage?: boolean;
  spaceBefore: number;
  spaceAfter: number;
  keepWithNext?: boolean;
};

export type FlowItem =
  | ParagraphItem | CardItem | TableItem | FigureItem | CustomItem
  | { type: 'spacer'; height: number }
  | { type: 'pageBreak'; meta?: BlockMeta; unlessRoom?: number }
  | { type: 'flush' }
  | { type: 'running'; title: string };

export type HeadingRecord = { dest?: string; title: string; level: 1 | 2 | 3; page: number; y: number; outline: boolean };

type DrawOp = (doc: PDFKit.PDFDocument, env: DrawEnv) => void;
type LaidOutPage = { ops: DrawOp[]; running?: string; carry?: string };

export type LaidOutDocument = {
  pages: LaidOutPage[];
  blocks: LaidOutBlock[];
  dests: Map<string, number>;
  headings: HeadingRecord[];
  warnings: string[];
};

type MeasuredBlock = { block: TextBlock; lines: WrappedLine[]; height: number };
type ParagraphMeasure = { kind: 'paragraph'; main: MeasuredBlock; indent: number; width: number };
type CardMeasure = {
  kind: 'card'; parts: MeasuredBlock[]; height: number; textX: number; textWidth: number;
  paddingX: number; paddingY: number; markerSize: number; clamped: boolean;
};
type TableRowMeasure = { cells: MeasuredBlock[]; height: number };
type TableMeasure = {
  kind: 'table'; colWidths: number[]; headerLines: WrappedLine[][]; headerHeight: number;
  rows: TableRowMeasure[]; caption?: { lines: WrappedLine[]; labelWidth: number; height: number }; clamped: boolean;
};
type FigureMeasure = {
  kind: 'figure'; caption?: { lines: WrappedLine[]; labelWidth: number; height: number };
  fixed: number; visualHeight: number;
};
type Measure = ParagraphMeasure | CardMeasure | TableMeasure | FigureMeasure;

const captionLabelStyle = (style: TextStyle): TextStyle => ({ ...style, bold: true, italic: false, color: palette.blue });
const cellPadX = 7;
const cellPadY = 5;
const tableLineHeight = 11.6;
const captionGap = 7;
const headerLineHeight = 12;
const maxStackHeight = contentHeight - 24;
const tableHeaderStyle: TextStyle = {
  font: 'sans', size: 8.5, bold: true, italic: false, color: palette.white, align: 'left',
};

export function lineHeightFor(size: number, ratio = 1.4): number {
  return Math.round(size * ratio * 10) / 10;
}

function clampLines(lines: WrappedLine[], maxLines: number): { lines: WrappedLine[]; clamped: boolean } {
  if (lines.length <= maxLines) return { lines, clamped: false };
  const kept = lines.slice(0, Math.max(1, maxLines));
  const last = kept[kept.length - 1]!;
  kept[kept.length - 1] = { text: `${last.text.replace(/[\s.,;:]+$/, '')}…`, paragraphEnd: true };
  return { lines: kept, clamped: true };
}

// A table never starts a page with a lone row, so the first fragment must hold the caption, the header and two rows.
const tableLeadRows = 2;

function leadRowsHeight(measure: TableMeasure, from: number): number {
  return measure.rows.slice(from, from + tableLeadRows).reduce((sum, row) => sum + row.height, 0);
}

// ---- table column planning ---------------------------------------------------------------------

const minColumnWidth = 34;
// A column whose longest value is this narrow (in points) keeps every value on one line.
const compactColumn = 78;
const numberStart = /^[+\-\u2212\u2013~\u2248<>\p{Sc}]?\s*\d/u;
const unitWord = /^[\p{L}.%\/]{1,6}$/u;
const joinerToken = /^[+\-\u2212\u2013\/:~\u2248<>]$/u;

// Digits with separators and short units only: "1 200", "12,5 %", "45 s", "2 h 30 min", "5-10", "120/80/15".
function isNumericCell(text: string): boolean {
  const value = text.trim();
  if (value.length === 0 || value.length > 24 || !numberStart.test(value)) return false;
  return value.split(/\s+/).every((token) => /\d/.test(token) || unitWord.test(token) || joinerToken.test(token));
}

// Numbers read best flush right, short labels centred; names and prose stay left-aligned.
function inferColumnAlign(index: number, cells: string[]): TextAlign {
  if (cells.length < 2) return 'left';
  const share = (test: (cell: string) => boolean): number => cells.filter(test).length / cells.length;
  if (share(isNumericCell) >= 0.8) return 'right';
  if (index > 0 && share((cell) => cell.length <= 14 && !cell.includes('\n')) >= 0.9) return 'center';
  return 'left';
}

// Shares `total` between columns in proportion to `weight`, keeping every column between its bounds.
function shareWidths(total: number, lower: number[], upper: number[], weight: number[]): number[] {
  const widths = lower.slice();
  const open = new Set(lower.keys());
  let room = total;
  while (open.size > 0) {
    const weightSum = [...open].reduce((sum, index) => sum + weight[index]!, 0) || open.size;
    const shares = new Map([...open].map((index) => [index, (room * (weight[index]! || 1)) / weightSum]));
    const violating = [...open].filter((index) => shares.get(index)! < lower[index]! || shares.get(index)! > upper[index]!);
    if (violating.length === 0) {
      for (const [index, share] of shares) widths[index] = share;
      break;
    }
    for (const index of violating) {
      widths[index] = Math.min(Math.max(shares.get(index)!, lower[index]!), upper[index]!);
      room -= widths[index]!;
      open.delete(index);
    }
  }
  return widths;
}

// Column widths and alignment from the content: no word is cut when the page allows it, short columns (numbers,
// durations, levels) stay on one line and the remaining width goes to the columns that hold prose.
export function planTableColumns(
  doc: PDFKit.PDFDocument, fonts: PdfFonts, headers: readonly string[], rows: readonly (readonly string[])[],
): TableColumn[] {
  // One point of slack keeps text that exactly fills its column from wrapping on rounding differences.
  const padding = cellPadX * 2 + 1;
  const longestWord = (text: string, style: TextStyle): number => {
    let widest = 0;
    for (const word of text.split(/\s+/)) {
      for (const segment of softSegments(word)) widest = Math.max(widest, fonts.width(doc, segment, style));
    }
    return widest;
  };
  const columns = headers.map((header, index) => {
    const style: TextStyle = index === 0 ? { ...textStyles.tableCell, bold: true } : textStyles.tableCell;
    const head = fonts.clean(doc, header, tableHeaderStyle);
    const cells = rows.map((row) => fonts.clean(doc, row[index] ?? '', style).trim()).filter((cell) => cell.length > 0);
    const lines = cells.map((cell) => Math.min(
      contentWidth * 3, Math.max(...cell.split('\n').map((line) => fonts.width(doc, line.trim(), style))),
    ));
    const widest = Math.max(0, ...lines);
    const average = lines.length > 0 ? lines.reduce((sum, value) => sum + value, 0) / lines.length : 0;
    const word = Math.max(longestWord(head, tableHeaderStyle), ...cells.map((cell) => longestWord(cell, style)));
    const floor = Math.min(Math.max(minColumnWidth, word + padding), contentWidth * 0.34);
    return {
      align: inferColumnAlign(index, cells),
      floor,
      compact: widest > 0 && widest + padding <= compactColumn ? widest + padding : 0,
      ceiling: widest + padding,
      demand: Math.max(average + padding, floor),
    };
  });
  let lower = columns.map((column) => Math.max(column.floor, column.compact));
  if (lower.reduce((sum, value) => sum + value, 0) > contentWidth) lower = columns.map((column) => column.floor);
  const upper = columns.map((column, index) => Math.max(lower[index]!, column.ceiling));
  const widths = shareWidths(contentWidth, lower, upper, columns.map((column) => column.demand));
  return headers.map((header, index) => ({ header, width: widths[index]!, align: columns[index]!.align }));
}

export class Paginator {
  private readonly pages: LaidOutPage[] = [];
  private readonly blockMap = new Map<string, LaidOutBlock>();
  private readonly destMap = new Map<string, number>();
  private readonly headingList: HeadingRecord[] = [];
  private readonly warningList: string[] = [];
  private readonly measures = new WeakMap<object, Measure>();
  private floats: FigureItem[] = [];
  private y = contentTop;
  private gap = 0;
  private readonly doc: PDFKit.PDFDocument;
  private readonly fonts: PdfFonts;

  constructor(doc: PDFKit.PDFDocument, fonts: PdfFonts) {
    this.doc = doc;
    this.fonts = fonts;
    this.pages.push({ ops: [] });
  }

  get pageNumber(): number {
    return this.pages.length;
  }

  private get atTop(): boolean {
    return this.y <= contentTop + 0.5;
  }

  private get remaining(): number {
    return contentBottom - this.y;
  }

  private addOp(op: DrawOp): void {
    this.pages[this.pages.length - 1]!.ops.push(op);
  }

  private record(meta: BlockMeta | undefined, rect: Rect): void {
    if (!meta) return;
    const existing = this.blockMap.get(meta.id);
    const pageRect: PageRect = { page: this.pageNumber, ...rect };
    if (existing) existing.rects.push(pageRect);
    else this.blockMap.set(meta.id, { ...meta, rects: [pageRect] });
  }

  private newPage(): void {
    this.pages.push({ ops: [] });
    this.y = contentTop;
    this.gap = 0;
    this.placeFloatsAtTop();
  }

  private gapBefore(spaceBefore: number): number {
    return this.atTop ? 0 : Math.max(this.gap, spaceBefore);
  }

  private commit(height: number, spaceAfter: number, gap: number): void {
    this.y += gap + height;
    this.gap = spaceAfter;
  }

  private registerHeading(info: HeadingInfo & { outline?: boolean }, y: number): void {
    if (info.dest) this.destMap.set(info.dest, this.pageNumber);
    this.headingList.push({
      dest: info.dest, title: info.title, level: info.level, page: this.pageNumber, y, outline: info.outline !== false,
    });
    const page = this.pages[this.pages.length - 1]!;
    if (info.running) {
      if (y <= contentTop + 90 && !page.running) page.running = info.running;
      else page.carry = info.running;
    }
    if (info.dest || info.outline !== false) {
      this.addOp((doc, env) => {
        if (info.dest) doc.addNamedDestination(info.dest, 'XYZ', pageGeometry.left, Math.max(0, y - 6), null);
        if (info.outline !== false && info.level <= 2) env.outline(info.level, info.title);
      });
    }
  }

  // ---- measuring -----------------------------------------------------------------------------

  private measureBlock(block: TextBlock, width: number, maxLines = Number.POSITIVE_INFINITY): MeasuredBlock & { clamped: boolean } {
    const cleaned = this.fonts.clean(this.doc, block.text, block.style);
    const wrapped = wrapText(this.doc, this.fonts, cleaned, block.style, Math.max(8, width));
    const { lines, clamped } = clampLines(wrapped, maxLines);
    return { block, lines, height: lines.length * block.lineHeight, clamped };
  }

  private measureCaption(caption: CaptionSpec, width: number) {
    const labelStyle = captionLabelStyle(caption.block.style);
    this.fonts.use(this.doc, labelStyle);
    const labelText = this.fonts.clean(this.doc, caption.label, labelStyle);
    const labelWidth = this.doc.widthOfString(`${labelText}  `);
    const measured = this.measureBlock(caption.block, width - labelWidth, 6);
    return { lines: measured.lines, labelWidth, height: measured.height };
  }

  private measureOf(item: ParagraphItem | CardItem | TableItem | FigureItem): Measure {
    const cached = this.measures.get(item);
    if (cached) return cached;
    let measure: Measure;
    if (item.type === 'paragraph') {
      const indent = item.indent ?? 0;
      // Paragraphs split across pages in placeParagraph, so they are never shortened.
      measure = {
        kind: 'paragraph', indent, width: contentWidth - indent,
        main: this.measureBlock(item.block, contentWidth - indent),
      };
    } else if (item.type === 'card') {
      measure = this.measureCard(item);
    } else if (item.type === 'table') {
      measure = this.measureTable(item);
    } else {
      const caption = item.caption ? this.measureCaption(item.caption, contentWidth) : undefined;
      const pad = item.framed ? item.padding * 2 : 0;
      measure = {
        kind: 'figure', caption, visualHeight: item.height,
        fixed: pad + (caption ? captionGap + caption.height : 0),
      };
    }
    this.measures.set(item, measure);
    return measure;
  }

  private measureCard(item: CardItem): CardMeasure {
    const paddingX = item.paddingX ?? 12;
    const paddingY = item.paddingY ?? 9;
    const markerSize = item.marker && item.marker.kind !== 'none' ? 22 : 0;
    const textX = paddingX + (item.accent ? 3 : 0) + markerSize;
    const textWidth = contentWidth - textX - paddingX;
    let clamped = false;
    let budget = maxStackHeight - paddingY * 2;
    const parts = item.blocks.map((block, index) => {
      const maxLines = Math.max(1, Math.floor(budget / block.lineHeight));
      const measured = this.measureBlock(block, textWidth, maxLines);
      clamped ||= measured.clamped;
      budget -= measured.height + (index < item.blocks.length - 1 ? block.gapAfter ?? 2 : 0);
      return { block, lines: measured.lines, height: measured.height };
    });
    let height = paddingY * 2;
    parts.forEach((part, index) => {
      height += part.height + (index < parts.length - 1 ? part.block.gapAfter ?? 2 : 0);
    });
    height = Math.max(height, markerSize > 0 ? markerSize + paddingY * 2 - 4 : 0);
    return { kind: 'card', parts, height, textX, textWidth, paddingX, paddingY, markerSize, clamped };
  }

  private measureTable(item: TableItem): TableMeasure {
    const total = item.columns.reduce((sum, column) => sum + column.width, 0) || 1;
    const colWidths = item.columns.map((column) => (column.width / total) * contentWidth);
    const headerLines = item.columns.map((column, index) => {
      const text = this.fonts.clean(this.doc, column.header, tableHeaderStyle);
      return wrapText(this.doc, this.fonts, text, tableHeaderStyle, colWidths[index]! - cellPadX * 2);
    });
    const headerHeight = Math.max(...headerLines.map((lines) => lines.length), 1) * headerLineHeight + cellPadY * 2 - 1;
    const maxRowLines = Math.floor((maxStackHeight - headerHeight - 40) / tableLineHeight);
    let clamped = false;
    const rows = item.rows.map((row) => {
      const cells = row.map((block, index) => {
        const measured = this.measureBlock(block, (colWidths[index] ?? 80) - cellPadX * 2, maxRowLines);
        clamped ||= measured.clamped;
        return { block, lines: measured.lines, height: measured.height };
      });
      const height = Math.max(...cells.map((cell) => cell.height), tableLineHeight) + cellPadY * 2;
      return { cells, height };
    });
    const caption = item.caption ? this.measureCaption(item.caption, contentWidth) : undefined;
    return { kind: 'table', colWidths, headerLines, headerHeight, rows, caption, clamped };
  }

  // ---- placement -----------------------------------------------------------------------------

  place(items: FlowItem[]): void {
    for (let index = 0; index < items.length; index += 1) {
      const item = items[index]!;
      this.ensureChain(items, index);
      switch (item.type) {
        case 'paragraph': this.placeParagraph(item); break;
        case 'card': this.placeCard(item); break;
        case 'table': this.placeTable(item); break;
        case 'figure': this.placeFigure(item); break;
        case 'custom': this.placeCustom(item); break;
        case 'spacer':
          if (!this.atTop && this.y + item.height < contentBottom) this.y += item.height;
          break;
        case 'pageBreak': this.placePageBreak(item); break;
        case 'flush': this.flushFloats(); break;
        case 'running': {
          const page = this.pages[this.pages.length - 1]!;
          if (this.atTop && !page.running) page.running = item.title;
          else page.carry = item.title;
          break;
        }
      }
    }
    this.flushFloats();
  }

  finish(): LaidOutDocument {
    const emptyTail = this.pages.length > 1 && this.pages[this.pages.length - 1]!.ops.length === 0;
    if (emptyTail) this.pages.pop();
    return {
      pages: this.pages,
      blocks: [...this.blockMap.values()],
      dests: this.destMap,
      headings: this.headingList,
      warnings: this.warningList,
    };
  }

  // `gap` is the space left by the previous item; the larger of it and the item's own spaceBefore is used.
  private chainMinimum(item: FlowItem, gap: number): number {
    switch (item.type) {
      case 'paragraph': {
        const measure = this.measureOf(item) as ParagraphMeasure;
        const lines = item.keepWithNext || item.keepTogether
          ? measure.main.lines.length
          : Math.min(measure.main.lines.length, item.minLines ?? 2);
        return Math.max(item.spaceBefore, gap) + lines * item.block.lineHeight;
      }
      case 'card': return Math.max(item.spaceBefore, gap) + (this.measureOf(item) as CardMeasure).height;
      case 'custom': return Math.max(item.spaceBefore, gap) + item.height;
      case 'figure': {
        const measure = this.measureOf(item) as FigureMeasure;
        return Math.max(item.spaceBefore, gap) + measure.fixed + measure.visualHeight * item.minScale;
      }
      case 'table': {
        const measure = this.measureOf(item) as TableMeasure;
        return Math.max(item.spaceBefore, gap) + (measure.caption ? measure.caption.height + captionGap : 0)
          + measure.headerHeight + leadRowsHeight(measure, 0);
      }
      default: return 0;
    }
  }

  private chainHasFloat(items: FlowItem[], start: number): boolean {
    for (let index = start; index < items.length; index += 1) {
      const item = items[index]!;
      if (item.type === 'figure' && item.floatable) return true;
      if (!('keepWithNext' in item) || !item.keepWithNext) return false;
    }
    return false;
  }

  private ensureChain(items: FlowItem[], start: number): void {
    const head = items[start]!;
    if (!('keepWithNext' in head) || !head.keepWithNext || this.atTop) return;
    // A floatable figure queues behind pending floats, which would leave the heading above it stranded.
    if (this.floats.length > 0 && this.chainHasFloat(items, start)) this.flushFloats();
    if (this.atTop) return;
    let need = 0;
    let gap = this.gap;
    for (let index = start; index < items.length; index += 1) {
      const item = items[index]!;
      need += this.chainMinimum(item, gap);
      if (!('keepWithNext' in item) || !item.keepWithNext) break;
      if (need > contentHeight) return;
      gap = 'spaceAfter' in item ? item.spaceAfter : 0;
    }
    // New pages may immediately receive floating figures, so re-check until the chain really fits.
    for (let guard = 0; guard < 4 && !this.atTop && need > this.remaining + 0.01; guard += 1) this.newPage();
  }

  // `unlessRoom` makes the break soft: the next block continues on this page when enough space is left,
  // so chapters do not leave a nearly blank page behind them.
  private placePageBreak(item: { meta?: BlockMeta; unlessRoom?: number }): void {
    this.flushFloats();
    const y = Math.min(this.y, contentBottom - 10);
    this.record(item.meta, { x: pageGeometry.left, y: Math.max(contentTop, y - 2), w: contentWidth, h: 10 });
    if (this.atTop) return;
    if (item.unlessRoom !== undefined && this.remaining >= item.unlessRoom) return;
    this.newPage();
  }

  private placeParagraph(item: ParagraphItem): void {
    const measure = this.measureOf(item) as ParagraphMeasure;
    const lines = measure.main.lines;
    const lh = item.block.lineHeight;
    const minLines = item.minLines ?? 2;
    let start = 0;
    let first = true;
    while (start < lines.length) {
      const gap = first ? this.gapBefore(item.spaceBefore) : 0;
      const fit = Math.floor((contentBottom - this.y - gap + 0.01) / lh);
      const total = lines.length - start;
      let take = Math.min(total, fit);
      if (take < total) {
        if (item.keepTogether && !this.atTop) take = 0;
        else if (first && take < Math.min(minLines, total)) take = 0;
        else if (total - take < minLines) take = Math.max(0, total - minLines);
        if (first && take > 0 && take < Math.min(minLines, total)) take = 0;
      }
      if (take <= 0) {
        if (!this.atTop) {
          this.newPage();
          continue;
        }
        take = Math.max(1, Math.min(total, fit));
      }
      const top = this.y + gap;
      this.drawParagraphFragment(item, measure, lines.slice(start, start + take), top, first);
      this.y = top + take * lh;
      start += take;
      first = false;
      if (start < lines.length) this.newPage();
    }
    this.gap = item.spaceAfter;
  }

  private drawParagraphFragment(
    item: ParagraphItem, measure: ParagraphMeasure, lines: WrappedLine[], top: number, first: boolean,
  ): void {
    const x = pageGeometry.left + measure.indent;
    const width = measure.width;
    const lh = item.block.lineHeight;
    const style = item.block.style;
    const height = lines.length * lh;
    this.record(item.block.meta, { x, y: top, w: width, h: height });
    if (first && item.heading) {
      this.registerHeading(item.heading, top);
    }
    const heading = item.heading;
    const marker = first ? item.marker : undefined;
    this.addOp((doc, env) => {
      if (heading && heading.decor === 'bar') {
        doc.save().roundedRect(pageGeometry.left - 10, top + 1, 3.2, height - 2, 1.6).fill(heading.accent ?? palette.blue).restore();
      } else if (heading && heading.decor === 'rule') {
        doc.save().lineWidth(0.8).strokeColor(heading.accent ?? palette.lineStrong)
          .moveTo(pageGeometry.left, top + height + 3).lineTo(pageGeometry.left + contentWidth, top + height + 3)
          .stroke().restore();
      }
      if (marker && marker.kind !== 'none') drawMarker(doc, env.fonts, marker, pageGeometry.left, top, lh, measure.indent, style);
      drawTextLines(doc, env.fonts, lines, x, top, width, style, lh, style.align);
    });
  }

  private placeCard(item: CardItem): void {
    const measure = this.measureOf(item) as CardMeasure;
    if (measure.clamped) this.warningList.push('Jeden z elementów został skrócony, bo nie mieści się na stronie.');
    const height = Math.min(measure.height, contentHeight);
    let gap = this.gapBefore(item.spaceBefore);
    if (gap + height > this.remaining + 0.01 && !this.atTop) {
      this.newPage();
      gap = 0;
    }
    const top = this.y + gap;
    this.record(item.meta, { x: pageGeometry.left, y: top, w: contentWidth, h: height });
    let cursor = top + measure.paddingY;
    measure.parts.forEach((part, index) => {
      this.record(part.block.meta, {
        x: pageGeometry.left + measure.textX, y: cursor, w: measure.textWidth, h: part.height,
      });
      cursor += part.height + (index < measure.parts.length - 1 ? part.block.gapAfter ?? 2 : 0);
    });
    const spaceAfter = item.spaceAfter;
    this.addOp((doc, env) => drawCard(doc, env.fonts, item, measure, pageGeometry.left, top, height, spaceAfter));
    this.commit(height, item.spaceAfter, gap);
  }

  private placeCustom(item: CustomItem): void {
    if (item.fullPage) {
      if (!this.atTop) this.newPage();
      this.recordCustomBlocks(item, 0, 0);
      if (item.heading) this.registerHeading(item.heading, 0);
      this.addOp((doc, env) => item.draw(doc, 0, 0, pageGeometry.width, env));
      this.y = contentBottom;
      this.gap = 0;
      return;
    }
    const height = Math.min(item.height, contentHeight);
    let gap = this.gapBefore(item.spaceBefore);
    if (gap + height > this.remaining + 0.01 && !this.atTop) {
      this.newPage();
      gap = 0;
    }
    const top = this.y + gap;
    this.recordCustomBlocks(item, pageGeometry.left, top);
    if (item.heading) this.registerHeading(item.heading, top);
    this.addOp((doc, env) => item.draw(doc, pageGeometry.left, top, contentWidth, env));
    this.commit(height, item.spaceAfter, gap);
  }

  private recordCustomBlocks(item: CustomItem, originX: number, originY: number): void {
    for (const block of item.blocks ?? []) {
      this.record(block.meta, {
        x: originX + block.rect.x, y: originY + block.rect.y, w: block.rect.w, h: block.rect.h,
      });
    }
  }

  private placeTable(item: TableItem): void {
    const measure = this.measureOf(item) as TableMeasure;
    if (measure.clamped) this.warningList.push('Jeden z elementów został skrócony, bo nie mieści się na stronie.');
    let index = 0;
    let firstFragment = true;
    let relocated = false;
    while (index < measure.rows.length || (firstFragment && measure.rows.length === 0)) {
      const captionHeight = firstFragment && measure.caption ? measure.caption.height + captionGap : 0;
      const gap = firstFragment ? this.gapBefore(item.spaceBefore) : 0;
      const need = gap + captionHeight + measure.headerHeight + leadRowsHeight(measure, index);
      if (need > this.remaining + 0.01 && !this.atTop) {
        this.newPage();
        continue;
      }
      const top = this.y + gap;
      let cursor = top + captionHeight + measure.headerHeight;
      const rows: { row: TableRowMeasure; y: number }[] = [];
      const start = index;
      while (index < measure.rows.length) {
        const row = measure.rows[index]!;
        if (cursor + row.height > contentBottom + 0.01 && rows.length > 0) break;
        rows.push({ row, y: cursor });
        cursor += row.height;
        index += 1;
      }
      if (measure.rows.length - index === 1) {
        if (rows.length > tableLeadRows) {
          // The last row must not travel alone to the next page.
          const moved = rows.pop()!;
          cursor = moved.y;
          index -= 1;
        } else if (firstFragment && !relocated && !this.atTop) {
          // A short table that would end up as two rows here and one there stays together on the next page.
          relocated = true;
          index = start;
          this.newPage();
          continue;
        }
      }
      const fragmentCaption = firstFragment ? measure.caption : undefined;
      // Evaluated now: the draw op below runs after `firstFragment` has been reset.
      const fragmentSpec = firstFragment ? item.caption : undefined;
      this.record(item.meta, {
        x: pageGeometry.left, y: top, w: contentWidth, h: captionHeight + measure.headerHeight,
      });
      if (fragmentSpec && fragmentCaption) {
        this.record(fragmentSpec.block.meta, {
          x: pageGeometry.left + fragmentCaption.labelWidth, y: top,
          w: contentWidth - fragmentCaption.labelWidth, h: fragmentCaption.height,
        });
      }
      for (const { row, y } of rows) {
        let cellX = pageGeometry.left;
        row.cells.forEach((cell, column) => {
          this.record(cell.block.meta, {
            x: cellX + cellPadX, y: y + cellPadY, w: measure.colWidths[column]! - cellPadX * 2, h: cell.height,
          });
          cellX += measure.colWidths[column]!;
        });
      }
      const headerTop = top + captionHeight;
      this.addOp((doc, env) => drawTableFragment(
        doc, env.fonts, item, measure, top, headerTop, rows, fragmentCaption, fragmentSpec,
      ));
      this.y = cursor;
      this.gap = 0;
      firstFragment = false;
      if (index < measure.rows.length) this.newPage();
      else if (measure.rows.length === 0) break;
    }
    this.gap = item.spaceAfter;
  }

  private figureTotal(item: FigureItem, scale: number): number {
    const measure = this.measureOf(item) as FigureMeasure;
    return measure.fixed + measure.visualHeight * scale;
  }

  private tryPlaceFigure(item: FigureItem, force: boolean): 'placed' | 'later' | 'impossible' {
    const measure = this.measureOf(item) as FigureMeasure;
    const gap = this.gapBefore(item.spaceBefore);
    const available = this.remaining - gap;
    let scale = 1;
    if (this.figureTotal(item, 1) > available + 0.01) {
      scale = (available - measure.fixed) / measure.visualHeight;
      // On an empty page there is nowhere better to go, so the figure may shrink down to the absolute floor.
      const mustPlace = force || this.atTop;
      if (scale < 0.25 || (scale < item.minScale && !mustPlace)) return this.atTop ? 'impossible' : 'later';
    }
    scale = Math.min(1, scale);
    const top = this.y + gap;
    const total = this.figureTotal(item, scale);
    this.drawFigure(item, measure, scale, top, total);
    this.commit(total, item.spaceAfter, gap);
    return 'placed';
  }

  private drawFigure(item: FigureItem, measure: FigureMeasure, scale: number, top: number, total: number): void {
    const frameHeight = total - (measure.caption ? captionGap + measure.caption.height : 0);
    this.record(item.meta, { x: pageGeometry.left, y: top, w: contentWidth, h: frameHeight });
    const caption = item.caption;
    const captionTop = top + frameHeight + captionGap;
    if (caption && measure.caption) {
      this.record(caption.block.meta, {
        x: pageGeometry.left + measure.caption.labelWidth, y: captionTop,
        w: contentWidth - measure.caption.labelWidth, h: measure.caption.height,
      });
    }
    this.addOp((doc, env) => {
      const pad = item.framed ? item.padding : 0;
      if (item.framed) {
        doc.save().roundedRect(pageGeometry.left, top, contentWidth, frameHeight, 8)
          .fillAndStroke(palette.white, palette.line).restore();
      }
      const drawnWidth = item.width * scale;
      const x = pageGeometry.left + (contentWidth - drawnWidth) / 2;
      const y = top + pad + (frameHeight - pad * 2 - item.height * scale) / 2;
      doc.save();
      doc.translate(x, y);
      if (scale < 0.999) doc.scale(scale);
      item.draw(doc, 0, 0);
      doc.restore();
      if (caption && measure.caption) {
        drawCaption(doc, env.fonts, caption, measure.caption, pageGeometry.left, captionTop);
      }
    });
  }

  private placeFigure(item: FigureItem): void {
    if (item.floatable && this.floats.length > 0) {
      this.floats.push(item);
      return;
    }
    let result = this.tryPlaceFigure(item, false);
    if (result === 'later' && item.floatable) {
      this.floats.push(item);
      return;
    }
    if (result === 'later') {
      this.newPage();
      result = this.tryPlaceFigure(item, true);
    }
    if (result === 'impossible') this.warningList.push('Jeden z rysunków jest za duży i nie został umieszczony w dokumencie.');
  }

  private placeFloatsAtTop(): void {
    if (this.floats.length === 0) return;
    const pending = this.floats;
    this.floats = [];
    let placedAny = false;
    for (let index = 0; index < pending.length; index += 1) {
      const figure = pending[index]!;
      const result = this.tryPlaceFigure(figure, !placedAny);
      if (result === 'placed') {
        placedAny = true;
      } else if (result === 'later') {
        // Figures keep their reading order, so none may overtake one that has to wait for the next page.
        this.floats.push(...pending.slice(index));
        return;
      } else {
        this.warningList.push('Jeden z rysunków jest za duży i nie został umieszczony w dokumencie.');
      }
    }
  }

  private flushFloats(): void {
    while (this.floats.length > 0) {
      const next = this.floats[0]!;
      const result = this.tryPlaceFigure(next, false);
      if (result === 'later') {
        const pending = this.floats.length;
        this.newPage();
        if (this.floats.length === pending && this.floats[0] === next) {
          throw new Error('PDF layout made no progress while placing a pending figure.');
        }
        continue;
      }
      if (result === 'impossible') this.warningList.push('Jeden z rysunków jest za duży i nie został umieszczony w dokumencie.');
      this.floats.shift();
    }
  }
}

// ---- drawing ---------------------------------------------------------------------------------

function countSpaces(text: string): number {
  let count = 0;
  for (const char of text) if (char === ' ') count += 1;
  return count;
}

export function drawTextLines(
  doc: PDFKit.PDFDocument, fonts: PdfFonts, lines: WrappedLine[], x: number, y: number, width: number,
  style: TextStyle, lineHeight: number, align: TextAlign,
): void {
  fonts.use(doc, style);
  doc.fillColor(style.color);
  const offset = (lineHeight - doc.currentLineHeight(false)) / 2;
  lines.forEach((line, index) => {
    if (!line.text) return;
    const lineWidth = doc.widthOfString(line.text);
    let left = x;
    let spacing = 0;
    if (align === 'center') left = x + (width - lineWidth) / 2;
    else if (align === 'right') left = x + width - lineWidth;
    else if (align === 'justify' && !line.paragraphEnd) {
      const gaps = countSpaces(line.text);
      if (gaps > 0 && lineWidth < width) spacing = (width - lineWidth) / gaps;
    }
    const top = y + index * lineHeight + offset;
    doc.text(line.text, left, top, {
      lineBreak: false, ...(spacing > 0 ? { wordSpacing: spacing } : {}),
    });
    // PDFKit's text link/underline options require wrapping metrics absent with lineBreak:false.
    const drawnWidth = lineWidth + spacing * countSpaces(line.text);
    if (style.link) doc.link(left, top, drawnWidth, doc.currentLineHeight(false), style.link);
    if (style.underline) {
      const underlineY = top + doc.currentLineHeight(false) * 0.9;
      doc.save().strokeColor(style.color).lineWidth(Math.max(0.5, style.size / 18))
        .moveTo(left, underlineY).lineTo(left + drawnWidth, underlineY).stroke().restore();
    }
  });
}

export function drawCheck(doc: PDFKit.PDFDocument, cx: number, cy: number, size: number, color: string): void {
  doc.save().lineWidth(Math.max(1.1, size * 0.16)).lineCap('round').lineJoin('round').strokeColor(color)
    .moveTo(cx - size * 0.3, cy + size * 0.02).lineTo(cx - size * 0.08, cy + size * 0.26)
    .lineTo(cx + size * 0.32, cy - size * 0.22).stroke().restore();
}

function drawWarningIcon(doc: PDFKit.PDFDocument, cx: number, cy: number, size: number, color: string): void {
  const h = size * 0.92;
  const w = size;
  doc.save().lineJoin('round').lineWidth(1.2).fillColor(color).strokeColor(color)
    .moveTo(cx, cy - h / 2).lineTo(cx + w / 2, cy + h / 2).lineTo(cx - w / 2, cy + h / 2).closePath().fillAndStroke();
  doc.lineWidth(1.3).lineCap('round').strokeColor(palette.white)
    .moveTo(cx, cy - h * 0.12).lineTo(cx, cy + h * 0.16).stroke();
  doc.circle(cx, cy + h * 0.33, 0.8).fill(palette.white);
  doc.restore();
}

function drawInfoIcon(doc: PDFKit.PDFDocument, cx: number, cy: number, size: number, color: string): void {
  doc.save().circle(cx, cy, size / 2).fill(color);
  doc.lineWidth(1.4).lineCap('round').strokeColor(palette.white)
    .moveTo(cx, cy - size * 0.02).lineTo(cx, cy + size * 0.24).stroke();
  doc.circle(cx, cy - size * 0.2, 0.9).fill(palette.white);
  doc.restore();
}

function drawMarker(
  doc: PDFKit.PDFDocument, fonts: PdfFonts, marker: Marker, left: number, top: number, lineHeight: number,
  indent: number, style: TextStyle,
): void {
  const color = marker.color ?? palette.blue;
  const cy = top + lineHeight / 2;
  if (marker.kind === 'bullet') {
    doc.save().circle(left + Math.min(indent, 14) / 2 - 1, cy, 2.1).fill(color).restore();
  } else if (marker.kind === 'number' && marker.label) {
    const labelStyle: TextStyle = { ...style, bold: true, color, align: 'left' };
    drawTextLines(doc, fonts, [{ text: marker.label, paragraphEnd: true }], left, top, indent, labelStyle, lineHeight, 'left');
  } else if (marker.kind === 'check') {
    doc.save().roundedRect(left, cy - 5.5, 11, 11, 2.5).lineWidth(1).strokeColor(color).stroke().restore();
    drawCheck(doc, left + 5.5, cy, 11, color);
  }
}

function drawCard(
  doc: PDFKit.PDFDocument, fonts: PdfFonts, item: CardItem, measure: CardMeasure, x: number, y: number, height: number,
  spaceAfter: number,
): void {
  const radius = item.radius ?? 7;
  doc.save();
  if (item.connect && measure.markerSize > 0) {
    const mx = x + measure.paddingX + (item.accent ? 3 : 0) + measure.markerSize / 2 - 2;
    doc.lineWidth(1.4).strokeColor(palette.lineStrong);
    if (item.connect.prev) doc.moveTo(mx, y - 8).lineTo(mx, y + measure.paddingY + 2).stroke();
    if (item.connect.next) doc.moveTo(mx, y + measure.paddingY + measure.markerSize - 4).lineTo(mx, y + height + spaceAfter).stroke();
  }
  doc.roundedRect(x, y, contentWidth, height, radius).lineWidth(0.7).fillAndStroke(item.fill, item.stroke);
  if (item.accent) {
    doc.save().roundedRect(x, y, contentWidth, height, radius).clip();
    doc.rect(x, y, 3.4, height).fill(item.accent);
    doc.restore();
  }
  doc.restore();
  const marker = item.marker;
  if (marker && marker.kind !== 'none') {
    const mx = x + measure.paddingX + (item.accent ? 3 : 0) + 9;
    const my = y + measure.paddingY + 7;
    const color = marker.color ?? palette.blue;
    if (marker.kind === 'number') {
      doc.save().circle(mx, my + 1, 9).fill(color).restore();
      const labelStyle: TextStyle = { font: 'sans', size: 9, bold: true, italic: false, color: palette.white, align: 'center' };
      const label = marker.label ?? '';
      drawTextLines(doc, fonts, [{ text: label, paragraphEnd: true }], mx - 9, my - 8, 18, labelStyle, 18, 'center');
    } else if (marker.kind === 'warning') drawWarningIcon(doc, mx, my + 1, 17, color);
    else if (marker.kind === 'info') drawInfoIcon(doc, mx, my + 1, 17, color);
    else if (marker.kind === 'check') {
      doc.save().roundedRect(mx - 8, my - 7, 16, 16, 4).fillAndStroke(palette.white, color).restore();
      drawCheck(doc, mx, my + 1, 16, color);
    } else if (marker.kind === 'bullet') {
      doc.save().circle(mx, my + 1, 3).fill(color).restore();
    }
  }
  let cursor = y + measure.paddingY;
  measure.parts.forEach((part, index) => {
    drawTextLines(
      doc, fonts, part.lines, x + measure.textX, cursor, measure.textWidth, part.block.style, part.block.lineHeight,
      part.block.style.align,
    );
    cursor += part.height + (index < measure.parts.length - 1 ? part.block.gapAfter ?? 2 : 0);
  });
}

function drawCaption(
  doc: PDFKit.PDFDocument, fonts: PdfFonts, caption: CaptionSpec,
  measured: { lines: WrappedLine[]; labelWidth: number; height: number }, x: number, y: number,
): void {
  const labelStyle = captionLabelStyle(caption.block.style);
  const labelLine = fonts.clean(doc, caption.label, labelStyle);
  drawTextLines(
    doc, fonts, [{ text: labelLine, paragraphEnd: true }], x, y, measured.labelWidth, labelStyle,
    caption.block.lineHeight, 'left',
  );
  drawTextLines(
    doc, fonts, measured.lines, x + measured.labelWidth, y, contentWidth - measured.labelWidth, caption.block.style,
    caption.block.lineHeight, 'left',
  );
}

function drawTableFragment(
  doc: PDFKit.PDFDocument, fonts: PdfFonts, item: TableItem, measure: TableMeasure, top: number, headerTop: number,
  rows: { row: TableRowMeasure; y: number }[], captionMeasure: TableMeasure['caption'] | undefined,
  caption: CaptionSpec | undefined,
): void {
  if (caption && captionMeasure) {
    drawCaption(doc, fonts, caption, captionMeasure, pageGeometry.left, top);
  }
  const left = pageGeometry.left;
  const lastRow = rows[rows.length - 1];
  const bottom = lastRow ? lastRow.y + lastRow.row.height : headerTop + measure.headerHeight;
  doc.save();
  doc.roundedRect(left, headerTop, contentWidth, bottom - headerTop, 6).clip();
  doc.rect(left, headerTop, contentWidth, measure.headerHeight).fill(item.headerFill ?? palette.blueDark);
  rows.forEach(({ row, y }, index) => {
    doc.rect(left, y, contentWidth, row.height).fill(index % 2 === 0 ? palette.white : palette.panel);
    if (index > 0) {
      doc.moveTo(left, y).lineTo(left + contentWidth, y).lineWidth(0.5).strokeColor(palette.line).stroke();
    }
  });
  doc.restore();
  doc.save().roundedRect(left, headerTop, contentWidth, bottom - headerTop, 6).lineWidth(0.7)
    .strokeColor(palette.lineStrong).stroke().restore();
  let cellX = left;
  item.columns.forEach((column, index) => {
    const width = measure.colWidths[index]!;
    drawTextLines(
      doc, fonts, measure.headerLines[index]!, cellX + cellPadX, headerTop + cellPadY, width - cellPadX * 2, tableHeaderStyle,
      headerLineHeight, column.align ?? 'left',
    );
    cellX += width;
  });
  for (const { row, y } of rows) {
    let x = left;
    row.cells.forEach((cell, index) => {
      const width = measure.colWidths[index]!;
      const column = item.columns[index];
      const style = column?.bold && !cell.block.style.bold ? { ...cell.block.style, bold: true } : cell.block.style;
      drawTextLines(
        doc, fonts, cell.lines, x + cellPadX, y + cellPadY, width - cellPadX * 2, style, cell.block.lineHeight,
        column?.align ?? style.align,
      );
      x += width;
    });
  }
}

// ---- document-level drawing --------------------------------------------------------------------

export type ChromeOptions = {
  headerLeft: string;
  footerLeft: string;
  coverPages: number;
  paperColor?: string;
  accentColor?: string;
};

const chromeStyle: TextStyle = {
  font: 'sans', size: 7.6, bold: false, italic: false, color: palette.faint, align: 'left',
};

export function drawLaidOutDocument(
  doc: PDFKit.PDFDocument, fonts: PdfFonts, laidOut: LaidOutDocument, chrome: ChromeOptions,
): void {
  const total = laidOut.pages.length;
  while (doc.bufferedPageRange().count < total) doc.addPage();
  type OutlineNode = ReturnType<PDFKit.PDFDocument['outline']['addItem']>;
  let lastTop: OutlineNode | undefined;
  const outline = (level: 1 | 2 | 3, title: string): void => {
    if (level === 1 || !lastTop) lastTop = doc.outline.addItem(title);
    else lastTop.addItem(title);
  };
  let running = '';
  laidOut.pages.forEach((page, index) => {
    doc.switchToPage(index);
    const env: DrawEnv = {
      fonts, page: index + 1, totalPages: total, pageOf: (dest) => laidOut.dests.get(dest), outline,
    };
    if (chrome.paperColor) {
      doc.save().rect(0, 0, pageGeometry.width, pageGeometry.height).fill(chrome.paperColor).restore();
    }
    if (page.running) running = page.running;
    for (const op of page.ops) op(doc, env);
    if (index >= chrome.coverPages) drawChrome(doc, fonts, chrome, running, index + 1, total);
    if (page.carry) running = page.carry;
  });
}

function drawChrome(
  doc: PDFKit.PDFDocument, fonts: PdfFonts, chrome: ChromeOptions, running: string, page: number, total: number,
): void {
  const left = pageGeometry.left;
  const width = contentWidth;
  if (chrome.accentColor) {
    doc.save().rect(0, 0, 5, pageGeometry.height).fill(chrome.accentColor).restore();
  }
  const headerLines = (text: string, maxWidth: number): WrappedLine[] => {
    const cleaned = fonts.clean(doc, text, chromeStyle);
    let value = cleaned;
    while (value.length > 1 && fonts.width(doc, value, chromeStyle) > maxWidth) value = value.slice(0, -2);
    return [{ text: value === cleaned ? value : `${value.trimEnd()}…`, paragraphEnd: true }];
  };
  doc.save().lineWidth(0.6).strokeColor(palette.line)
    .moveTo(left, 48).lineTo(left + width, 48).stroke()
    .moveTo(left, pageGeometry.height - 50).lineTo(left + width, pageGeometry.height - 50).stroke().restore();
  drawTextLines(doc, fonts, headerLines(chrome.headerLeft, width * 0.5), left, 34, width * 0.5, chromeStyle, 10, 'left');
  if (running) {
    drawTextLines(
      doc, fonts, headerLines(running, width * 0.46), left + width * 0.54, 34, width * 0.46,
      { ...chromeStyle, color: palette.muted }, 10, 'right',
    );
  }
  drawTextLines(doc, fonts, headerLines(chrome.footerLeft, width * 0.7), left, pageGeometry.height - 40, width * 0.7, chromeStyle, 10, 'left');
  drawTextLines(
    doc, fonts, [{ text: `Strona ${page} z ${total}`, paragraphEnd: true }], left + width * 0.7,
    pageGeometry.height - 40, width * 0.3, { ...chromeStyle, color: palette.muted }, 10, 'right',
  );
}

// ---- block map and PDF assembly ----------------------------------------------------------------

export type HiddenBlockInfo = { id: string; kind: BlockKind; text: string; label: string };

export type BlockMapPayload = {
  pages: { page: number; width: number; height: number }[];
  blocks: (Omit<LaidOutBlock, 'rects'> & { rects: PageRect[] })[];
  hidden: HiddenBlockInfo[];
  warnings: string[];
};

const roundUnit = (value: number): number => Math.round(Math.min(1, Math.max(0, value)) * 10000) / 10000;

export function buildBlockMap(
  laidOut: LaidOutDocument, hidden: HiddenBlockInfo[], extraWarnings: string[] = [],
): BlockMapPayload {
  const ordered = [...laidOut.blocks].sort((a, b) => {
    const first = a.rects[0];
    const second = b.rects[0];
    if (!first || !second) return 0;
    return first.page - second.page || first.y - second.y || first.x - second.x;
  });
  return {
    pages: laidOut.pages.map((_page, index) => ({
      page: index + 1, width: pageGeometry.width, height: pageGeometry.height,
    })),
    blocks: ordered.map((block) => ({
      ...block,
      rects: block.rects.map((rect) => ({
        page: rect.page,
        x: roundUnit(rect.x / pageGeometry.width),
        y: roundUnit(rect.y / pageGeometry.height),
        w: roundUnit(rect.w / pageGeometry.width),
        h: roundUnit(rect.h / pageGeometry.height),
      })),
    })),
    hidden,
    warnings: [...new Set([...laidOut.warnings, ...extraWarnings])],
  };
}

export type FlowRenderOptions = {
  title: string;
  author: string;
  subject?: string;
  keywords?: string;
  chrome: ChromeOptions;
  fonts?: PdfFonts;
  createdAt?: Date;
};

export type FlowRenderResult = {
  pdf: Buffer;
  laidOut: LaidOutDocument;
  pageCount: number;
};

export async function renderFlow(
  build: (doc: PDFKit.PDFDocument, fonts: PdfFonts) => FlowItem[], options: FlowRenderOptions,
): Promise<FlowRenderResult> {
  const fonts = options.fonts ?? createPdfFonts();
  const chunks: Buffer[] = [];
  const info: Record<string, string | Date> = {
    Title: options.title, Author: options.author, CreationDate: options.createdAt ?? new Date(),
  };
  if (options.subject) info.Subject = options.subject;
  if (options.keywords) info.Keywords = options.keywords;
  const doc = new PDFDocument({ size: 'A4', margin: 0, bufferPages: true, info });
  const finished = new Promise<Buffer>((resolve, reject) => {
    doc.on('data', (chunk: Buffer) => chunks.push(chunk));
    doc.once('error', reject);
    doc.once('end', () => resolve(Buffer.concat(chunks)));
  });
  try {
    const paginator = new Paginator(doc, fonts);
    paginator.place(build(doc, fonts));
    const laidOut = paginator.finish();
    drawLaidOutDocument(doc, fonts, laidOut, options.chrome);
    doc.end();
    const pdf = await finished;
    return { pdf, laidOut, pageCount: laidOut.pages.length };
  } catch (error) {
    doc.end();
    await finished.catch(() => undefined);
    throw error;
  }
}
