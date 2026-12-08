import { palette, textStyles } from './project-brief-theme.ts';
import type { TextStyle } from './project-brief-theme.ts';
import { lineHeightFor } from './project-brief-layout.ts';
import type {
  BlockKind, BlockMeta, CardItem, FlowItem, HiddenBlockInfo, Marker, ParagraphItem, TableColumn, TextBlock,
} from './project-brief-layout.ts';
import { createLayoutResolver, mergeTextStyle } from './project-brief-edits.ts';
import type { ProjectBriefInsert, ProjectBriefLayout } from './project-brief-edits.ts';

export type TextSpec = {
  id: string;
  kind: BlockKind;
  text: string;
  style: TextStyle;
  label: string;
  // Baseline distance of the default style; scaled when the user changes the font size.
  lineHeight?: number;
  anchor?: string;
  aiTarget?: boolean;
  removable?: boolean;
  editable?: boolean;
  gapAfter?: number;
};

export type ParagraphOptions = {
  spaceBefore?: number;
  spaceAfter?: number;
  indent?: number;
  marker?: Marker;
  keepWithNext?: boolean;
  keepTogether?: boolean;
  heading?: ParagraphItem['heading'];
  minLines?: number;
};

export type CardOptions = {
  anchor: string;
  marker?: Marker;
  fill: string;
  stroke: string;
  accent?: string;
  connect?: CardItem['connect'];
  spaceBefore?: number;
  spaceAfter?: number;
  keepWithNext?: boolean;
};

export type TableCellSpec = {
  text: string;
  id?: string;
  label?: string;
  aiTarget?: boolean;
  style?: Partial<TextStyle>;
};

export type VisualLike = {
  width: number;
  height: number;
  draw: (doc: PDFKit.PDFDocument, x: number, y: number) => void;
};

export type DocumentAccent = {
  color: string;
  dark: string;
  soft: string;
  line: string;
  headingFont: TextStyle['font'];
};

const defaultCaption: TextStyle = textStyles.caption;
const maxInsertPasses = 400;

export class DocumentKit {
  readonly items: FlowItem[] = [];
  readonly hidden: HiddenBlockInfo[] = [];
  readonly warnings: string[] = [];
  private readonly resolver: ReturnType<typeof createLayoutResolver>;
  private readonly hiddenSeen = new Set<string>();
  private figureCount = 0;
  private tableCount = 0;
  private readonly accent?: DocumentAccent;

  constructor(layout: ProjectBriefLayout | null | undefined, accent?: DocumentAccent) {
    this.resolver = createLayoutResolver(layout);
    this.accent = accent;
  }

  private color(color: string | undefined): string | undefined {
    if (!this.accent || !color) return color;
    return ({
      [palette.blue]: this.accent.color,
      [palette.blueDark]: this.accent.dark,
      [palette.blueSoft]: this.accent.soft,
      [palette.blueLine]: this.accent.line,
    } as Record<string, string>)[color] ?? color;
  }

  private style(style: TextStyle, heading = false): TextStyle {
    if (!this.accent) return style;
    return { ...style, color: this.color(style.color)!,
      ...(heading ? { font: this.accent.headingFont } : {}) };
  }

  push(...items: FlowItem[]): void {
    this.items.push(...items);
  }

  isHidden(id: string): boolean {
    return this.resolver.isHidden(id);
  }

  // Effective text for places that show a block's text without being that block (contents, running header).
  effectiveText(id: string, base: string): string {
    return this.resolver.text(id, base);
  }

  warn(message: string): void {
    if (!this.warnings.includes(message)) this.warnings.push(message);
  }

  private noteHidden(spec: Pick<TextSpec, 'id' | 'kind' | 'text' | 'label'>): void {
    if (this.hiddenSeen.has(spec.id)) return;
    this.hiddenSeen.add(spec.id);
    this.hidden.push({ id: spec.id, kind: spec.kind, text: spec.text, label: spec.label });
  }

  // Builds a text block honouring the layout (hidden, overridden text, overridden style); undefined when removed.
  text(spec: TextSpec): TextBlock | undefined {
    const removable = spec.removable !== false;
    if (removable && this.resolver.isHidden(spec.id)) {
      this.noteHidden(spec);
      return undefined;
    }
    const editable = spec.editable !== false;
    const text = editable ? this.resolver.text(spec.id, spec.text) : spec.text;
    const defaultStyle = this.style(spec.style, ['title', 'heading', 'subheading'].includes(spec.kind));
    const style = editable ? this.resolver.style(spec.id, defaultStyle) : defaultStyle;
    const baseLine = spec.lineHeight ?? lineHeightFor(defaultStyle.size);
    const lineHeight = Math.round((baseLine / defaultStyle.size) * style.size * 10) / 10;
    const meta: BlockMeta = {
      id: spec.id, kind: spec.kind, editable, removable, inserted: false, aiTarget: spec.aiTarget === true,
      anchor: spec.anchor ?? spec.id, baseText: spec.text, text, style, defaultStyle, label: spec.label,
      lineHeight,
    };
    return { meta, text, style, lineHeight, gapAfter: spec.gapAfter };
  }

  // A text block that is part of a bigger visual element and cannot be selected on its own.
  plain(text: string, style: TextStyle, lineHeight?: number, gapAfter?: number): TextBlock {
    return { text, style: this.style(style), lineHeight: lineHeight ?? lineHeightFor(style.size), gapAfter };
  }

  paragraph(spec: TextSpec, options: ParagraphOptions = {}): boolean {
    const block = this.text(spec);
    const anchor = spec.anchor ?? spec.id;
    if (!block) {
      this.insertsAfter(anchor);
      return false;
    }
    this.items.push({
      type: 'paragraph', block, spaceBefore: options.spaceBefore ?? 0, spaceAfter: options.spaceAfter ?? 8,
      indent: options.indent,
      marker: options.marker ? { ...options.marker, color: this.color(options.marker.color) } : undefined,
      heading: options.heading ? { ...options.heading, accent: this.color(options.heading.accent) } : undefined,
      keepWithNext: options.keepWithNext, keepTogether: options.keepTogether, minLines: options.minLines,
    });
    this.insertsAfter(anchor);
    return true;
  }

  // Cards combine several text blocks; they disappear completely when all of their blocks were removed.
  // Every block of a card shares the card's anchor, so text inserted below any of them lands under the whole card.
  card(blocks: TextSpec[], options: CardOptions): boolean {
    const built = blocks.map((spec) => this.text({ ...spec, anchor: options.anchor }))
      .filter((block): block is TextBlock => block !== undefined);
    if (built.length === 0) {
      this.insertsAfter(options.anchor);
      return false;
    }
    this.items.push({
      type: 'card', blocks: built,
      marker: options.marker ? { ...options.marker, color: this.color(options.marker.color) } : undefined,
      fill: this.color(options.fill)!, stroke: this.color(options.stroke)!,
      accent: this.color(options.accent), connect: options.connect, spaceBefore: options.spaceBefore ?? 6,
      spaceAfter: options.spaceAfter ?? 6, keepWithNext: options.keepWithNext,
    });
    this.insertsAfter(options.anchor);
    return true;
  }

  table(spec: {
    id: string;
    label: string;
    caption?: { id: string; text: string };
    columns: TableColumn[];
    rows: TableCellSpec[][];
    spaceBefore?: number;
    spaceAfter?: number;
  }): boolean {
    if (this.resolver.isHidden(spec.id)) {
      this.noteHidden({ id: spec.id, kind: 'figure', text: spec.caption?.text ?? spec.label, label: spec.label });
      this.insertsAfter(spec.id);
      return false;
    }
    const rows = spec.rows.map((row) => row.map((cell) => {
      const style: TextStyle = { ...textStyles.tableCell, ...cell.style };
      if (!cell.id) return this.plain(cell.text, style, 11.6);
      const block = this.text({
        id: cell.id, kind: 'tableCell', text: cell.text, style, label: cell.label ?? spec.label,
        lineHeight: 11.6, anchor: spec.id, aiTarget: cell.aiTarget,
      });
      return block ?? this.plain('', style, 11.6);
    }));
    let caption: { label: string; block: TextBlock } | undefined;
    if (spec.caption) {
      const block = this.text({
        id: spec.caption.id, kind: 'caption', text: spec.caption.text, style: defaultCaption, label: 'Podpis tabeli',
        lineHeight: 12, anchor: spec.id,
      });
      if (block) {
        this.tableCount += 1;
        caption = { label: `Tab. ${this.tableCount}`, block };
      }
    }
    const meta: BlockMeta = {
      id: spec.id, kind: 'figure', editable: false, removable: true, inserted: false, aiTarget: false,
      anchor: spec.id, baseText: '', text: '', style: defaultCaption, defaultStyle: defaultCaption, label: spec.label,
    };
    this.items.push({
      type: 'table', meta, columns: spec.columns, rows, caption, headerFill: this.accent?.dark,
      spaceBefore: spec.spaceBefore ?? 10,
      spaceAfter: spec.spaceAfter ?? 12,
    });
    this.insertsAfter(spec.id);
    return true;
  }

  figure(spec: {
    id: string;
    label: string;
    visual: VisualLike;
    caption?: { id: string; text: string };
    floatable?: boolean;
    framed?: boolean;
    padding?: number;
    minScale?: number;
    spaceBefore?: number;
    spaceAfter?: number;
    keepWithNext?: boolean;
  }): boolean {
    if (this.resolver.isHidden(spec.id)) {
      this.noteHidden({ id: spec.id, kind: 'figure', text: spec.caption?.text ?? spec.label, label: spec.label });
      this.insertsAfter(spec.id);
      return false;
    }
    let caption: { label: string; block: TextBlock } | undefined;
    if (spec.caption) {
      const block = this.text({
        id: spec.caption.id, kind: 'caption', text: spec.caption.text, style: defaultCaption,
        label: 'Podpis rysunku', lineHeight: 12, anchor: spec.id,
      });
      if (block) {
        this.figureCount += 1;
        caption = { label: `Rys. ${this.figureCount}`, block };
      }
    }
    const meta: BlockMeta = {
      id: spec.id, kind: 'figure', editable: false, removable: true, inserted: false, aiTarget: false,
      anchor: spec.id, baseText: '', text: '', style: defaultCaption, defaultStyle: defaultCaption, label: spec.label,
    };
    // A figure that floats to a later page would leave the text inserted below it above the figure, so it stays in place.
    const pinned = this.hasInsertsAfter(spec.id);
    this.items.push({
      type: 'figure', meta, width: spec.visual.width, height: spec.visual.height, draw: spec.visual.draw, caption,
      floatable: pinned ? false : spec.floatable ?? true, minScale: spec.minScale ?? 0.8, framed: spec.framed ?? false,
      padding: spec.padding ?? 8, spaceBefore: spec.spaceBefore ?? 10, spaceAfter: spec.spaceAfter ?? 12,
      keepWithNext: spec.keepWithNext,
    });
    this.insertsAfter(spec.id);
    return true;
  }

  private hasInsertsAfter(anchor: string): boolean {
    return this.resolver.layout.inserts.some((insert) => insert.after === anchor);
  }

  // Blocks inserted by the user below `anchor` (recursively: inserts can anchor to other inserts).
  // The resolver hands out every insert only once, so cycles and self-anchored inserts cannot repeat content.
  insertsAfter(anchor: string): void {
    for (const insert of this.resolver.insertsAfter(anchor)) {
      this.emitInsert(insert);
      this.insertsAfter(insert.id);
    }
  }

  private emitInsert(insert: ProjectBriefInsert): void {
    if (this.resolver.isHidden(insert.id)) return;
    const defaults: Record<ProjectBriefInsert['kind'], TextStyle> = {
      paragraph: textStyles.body,
      heading: textStyles.heading,
      bullet: textStyles.body,
      pagebreak: defaultCaption,
    };
    const base = mergeTextStyle(this.style(defaults[insert.kind]), insert.style);
    const text = this.resolver.text(insert.id, insert.text);
    const style = this.resolver.style(insert.id, base);
    if (insert.kind === 'pagebreak') {
      this.items.push({
        type: 'pageBreak',
        meta: {
          id: insert.id, kind: 'pagebreak', editable: false, removable: true, inserted: true, aiTarget: false,
          anchor: insert.id, baseText: '', text: '', style: defaultCaption, defaultStyle: defaultCaption,
          label: 'Nowa strona',
        },
      });
      return;
    }
    if (text.trim().length === 0) return;
    const label = insert.kind === 'heading' ? 'Nowy nagłówek' : insert.kind === 'bullet' ? 'Nowy punkt' : 'Nowy akapit';
    const kind: BlockKind = insert.kind === 'heading' ? 'heading' : insert.kind === 'bullet' ? 'listItem' : 'paragraph';
    const baseLine = lineHeightFor(defaults[insert.kind].size);
    const lineHeight = Math.round((baseLine / defaults[insert.kind].size) * style.size * 10) / 10;
    const meta: BlockMeta = {
      id: insert.id, kind, editable: true, removable: true, inserted: true, aiTarget: false, anchor: insert.id,
      baseText: insert.text, text, style, defaultStyle: base, label, lineHeight,
    };
    const block: TextBlock = { meta, text, style, lineHeight };
    if (insert.kind === 'heading') {
      this.items.push({
        type: 'paragraph', block, spaceBefore: 14, spaceAfter: 6, keepWithNext: true,
        heading: { title: text.split('\n')[0] ?? text, level: 2, outline: true },
      });
    } else if (insert.kind === 'bullet') {
      this.items.push({
        type: 'paragraph', block, spaceBefore: 0, spaceAfter: 4, indent: 14,
        marker: { kind: 'bullet', color: this.color(palette.blue) },
      });
    } else {
      this.items.push({ type: 'paragraph', block, spaceBefore: 0, spaceAfter: 8 });
    }
  }

  // Inserts whose anchor no longer exists are kept at the end of the document so user content is never lost.
  finish(): void {
    const consumed = this.resolver.consumedInsertIds;
    let orphaned = 0;
    for (let pass = 0; pass < maxInsertPasses; pass += 1) {
      const next = this.resolver.layout.inserts.find((insert) => !consumed.has(insert.id));
      if (!next) break;
      consumed.add(next.id);
      orphaned += 1;
      this.emitInsert(next);
      this.insertsAfter(next.id);
    }
    if (orphaned > 0) {
      this.warn('Część dodanych elementów utraciła swoje miejsce w dokumencie i została przeniesiona na koniec.');
    }
  }
}
