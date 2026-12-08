import { DocumentKit } from './project-brief-kit.ts';
import type { TableCellSpec } from './project-brief-kit.ts';
import {
  buildBlockMap, contentWidth, lineHeightFor, pageGeometry, planTableColumns, renderFlow,
} from './project-brief-layout.ts';
import type { BlockMapPayload, BlockMeta, CustomItem, DrawEnv, Rect } from './project-brief-layout.ts';
import { palette, textStyles, tones } from './project-brief-theme.ts';
import type { PdfFonts, TextStyle, ToneName } from './project-brief-theme.ts';
import type { ProjectBriefLayout } from './project-brief-edits.ts';
import type {
  ChartSpec, DiagramSpec, MockupSpec, ProjectBriefVisuals,
} from './project-brief-visual-schemas.ts';
import { renderChart, renderDiagram, renderMockup, renderMockupRow } from './project-brief-visuals.ts';
import type { RenderedVisual, VisualRenderContext } from './project-brief-visuals.ts';
import { deviceForProfile } from './project-brief-profile.ts';
import type { VisualProfile } from './project-brief-profile.ts';
import { inferVisualSkin } from './project-brief-profile.ts';
import { skinSpecs } from './project-brief-skins.ts';
import type { VisualSkin } from './project-brief-profile.ts';
import {
  chipWidth, drawChip, drawDottedLeader, drawImageCover, drawImageFit, drawKpiTiles, drawMeasured, drawSingleLine,
  drawSoftShadow, drawSwatch, fitLine, isLightColor, measureText, normalizeHex, openImageOnce, toneLook,
} from './project-brief-widgets.ts';
import type { KpiTile, OpenedImage } from './project-brief-widgets.ts';

type Doc = PDFKit.PDFDocument;

export type BriefDocumentSection = {
  name: string;
  purpose: string;
  userExperience: string;
  interfaceDescription: string;
  components: { name: string; description: string }[];
  steps: { title: string; details: string }[];
  risks: string[];
  tests: string[];
};

export type BriefDocumentArtwork = {
  kind: string;
  title: string;
  description: string;
  bytes: Buffer;
};

export type BriefDocumentPlan = {
  sections: { id: string; name: string; scope: string; dependencies: string[] }[];
  additionalDocuments?: { suffix: string; title: string; purpose: string; sectionIds: string[] }[];
  assumptions: string[];
  decisions: { decision: string; rationale: string; source: 'user' | 'ai' }[];
  technicalOverview?: {
    platforms: string;
    engine: string;
    client: string;
    backend: string;
    database: string;
    hosting: string;
    decisionStatus: 'confirmed' | 'recommended' | 'undecided';
    rationale: string;
  };
};

export type BriefDocumentQuality = {
  status: 'passed' | 'needs_review';
  findings: string[];
  unresolvedRisks: string[];
  reviewers?: {
    role: 'critic' | 'consistency' | 'scenario' | 'technical';
    status: 'passed' | 'needs_review';
    findings: string[];
    unresolvedRisks: string[];
  }[];
  repairs?: { sectionId: string; sectionName: string }[];
};

export type BriefDocumentSource = { title: string; url: string; attribution: string; excerpt: string };

export type BriefDocumentInput = {
  projectName: string;
  repository: string | null;
  summary: string;
  designSystem: string;
  sections: BriefDocumentSection[];
  artworks: BriefDocumentArtwork[];
  citations: { title: string; url: string }[];
  researchEvidence?: BriefDocumentSource[];
  specification?: BriefDocumentPlan | null;
  quality?: BriefDocumentQuality | null;
  mode?: { label: string; targetPages: number | null } | null;
  generatedAt?: Date;
  visuals?: (ProjectBriefVisuals | null | undefined)[] | null;
  // Skin and allowed devices of the UI references; absent for documents created before the profile existed.
  visualProfile?: VisualProfile | null;
  layout?: ProjectBriefLayout | null;
};

export type RenderedBriefDocument = { pdf: Buffer; pageCount: number; blocks: BlockMapPayload };

type Ctx = {
  doc: Doc;
  fonts: PdfFonts;
  kit: DocumentKit;
  input: BriefDocumentInput;
  render: VisualRenderContext;
  images: (OpenedImage | null)[];
  stats: Stats;
  planned: BriefDocumentPlan['sections'] | null;
};

type ChapterStats = { components: number; steps: number; risks: number; tests: number; words: number };
type Stats = { chapters: ChapterStats[]; components: number; steps: number; risks: number; tests: number };

const PAGE_W = pageGeometry.width;
const PAGE_H = pageGeometry.height;
const MARGIN = pageGeometry.left;
const leadStyle: TextStyle = { ...textStyles.body, size: 10.5 };
const leftBody: TextStyle = { ...textStyles.body, align: 'left' };
const coverTagline: TextStyle = { font: 'sans', size: 13, bold: false, italic: false, color: '#dbeafe', align: 'left' };
const toneCycle: ToneName[] = ['primary', 'secondary', 'accent', 'success', 'warning', 'danger'];

const countWords = (text: string): number => text.trim().split(/\s+/).filter(Boolean).length;
const pad2 = (value: number): string => String(value).padStart(2, '0');
const plural = (count: number, one: string, few: string, many: string): string => {
  if (count === 1) return `${count} ${one}`;
  const tail = count % 10;
  const hundreds = count % 100;
  return `${count} ${tail >= 2 && tail <= 4 && !(hundreds >= 12 && hundreds <= 14) ? few : many}`;
};

function shorten(text: string, max: number): string {
  const clean = text.replace(/\s+/g, ' ').trim();
  if (clean.length <= max) return clean;
  const cut = clean.slice(0, max);
  const space = cut.lastIndexOf(' ');
  return `${cut.slice(0, space > max * 0.5 ? space : max).replace(/[\s,;:.\-–—]+$/, '')}…`;
}

function firstSentences(text: string, max: number): string {
  const clean = text.replace(/\s+/g, ' ').trim();
  if (clean.length <= max) return clean;
  const cut = clean.slice(0, max);
  const stop = Math.max(cut.lastIndexOf('. '), cut.lastIndexOf('! '), cut.lastIndexOf('? '));
  return stop > max * 0.45 ? cut.slice(0, stop + 1) : shorten(clean, max);
}

// Step titles come from the model as "1. Title"; the card already shows the number.
const stripNumbering = (title: string): string => title.replace(/^\s*\d{1,2}\s*[.):]\s+/, '').trim() || title;

function computeStats(sections: BriefDocumentSection[]): Stats {
  const chapters = sections.map((section) => ({
    components: section.components.length,
    steps: section.steps.length,
    risks: section.risks.length,
    tests: section.tests.length,
    words: countWords([
      section.purpose, section.userExperience, section.interfaceDescription,
      ...section.components.map((item) => `${item.name} ${item.description}`),
      ...section.steps.map((item) => `${item.title} ${item.details}`),
      ...section.risks, ...section.tests,
    ].join(' ')),
  }));
  const total = (pick: (item: ChapterStats) => number) => chapters.reduce((sum, item) => sum + pick(item), 0);
  return {
    chapters, components: total((item) => item.components), steps: total((item) => item.steps),
    risks: total((item) => item.risks), tests: total((item) => item.tests),
  };
}

function figureCaption(title: string, caption: string): string {
  const head = title.replace(/[.:\s]+$/, '');
  return `${head} — ${caption}`;
}

function composeRow(parts: RenderedVisual[], gap: number): RenderedVisual {
  const width = parts.reduce((sum, part) => sum + part.width, 0) + gap * (parts.length - 1);
  const height = Math.max(...parts.map((part) => part.height));
  return {
    width, height, description: parts.map((part) => part.description).join(' · '),
    draw(doc, x, y) {
      let cursor = x;
      for (const part of parts) {
        part.draw(doc, cursor, y + (height - part.height) / 2);
        cursor += part.width + gap;
      }
    },
  };
}

// Visuals are drawn lazily so that figures hidden in the editor cost nothing.
function addFigure(
  c: Ctx, spec: { id: string; label: string; caption: string; floatable?: boolean; framed?: boolean; padding?: number; keepWithNext?: boolean },
  make: () => RenderedVisual | null,
): void {
  const { kit } = c;
  const captionSpec = spec.caption ? { id: `${spec.id}.caption`, text: spec.caption } : undefined;
  if (kit.isHidden(spec.id)) {
    kit.figure({ id: spec.id, label: spec.label, visual: { width: 1, height: 1, draw: () => undefined }, caption: captionSpec });
    return;
  }
  let visual: RenderedVisual | null = null;
  try {
    visual = make();
  } catch {
    kit.warn('Nie udało się narysować jednego z diagramów lub wykresów.');
  }
  if (!visual || visual.width <= 0 || visual.height <= 0) {
    kit.insertsAfter(spec.id);
    return;
  }
  kit.figure({
    id: spec.id, label: spec.label, visual, caption: captionSpec, floatable: spec.floatable ?? true, framed: spec.framed,
    padding: spec.padding, keepWithNext: spec.keepWithNext,
  });
}

function subheading(c: Ctx, id: string, text: string, label = 'Podtytuł sekcji'): void {
  c.kit.paragraph(
    { id, kind: 'subheading', text, style: textStyles.subheading, label, lineHeight: 16 },
    {
      spaceBefore: 14, spaceAfter: 6, keepWithNext: true,
      heading: { title: text, level: 3, outline: false, decor: 'rule', accent: palette.line },
    },
  );
}

function topHeading(c: Ctx, id: string, text: string, dest: string, label: string, soft = false): void {
  const { kit } = c;
  kit.push(soft ? { type: 'pageBreak', unlessRoom: CHAPTER_ROOM } : { type: 'pageBreak' });
  const title = kit.effectiveText(id, text);
  kit.paragraph(
    { id, kind: 'heading', text, style: textStyles.chapterTitle, label, lineHeight: 26, removable: false },
    {
      spaceBefore: 0, spaceAfter: 12, keepWithNext: true,
      heading: { title, level: 1, dest, outline: true, running: title, decor: 'bar', accent: palette.blue },
    },
  );
}

function bullets(
  c: Ctx, idPrefix: string, label: string, items: string[], marker: 'bullet' | 'check', color: string, aiTarget = false,
): void {
  items.forEach((text, index) => {
    c.kit.paragraph(
      { id: `${idPrefix}.${index}`, kind: 'listItem', text, style: leftBody, label: `${label} ${index + 1}`, aiTarget },
      { spaceAfter: 5, indent: 18, marker: { kind: marker, color } },
    );
  });
}

// ---- cover -------------------------------------------------------------------------------------

function documentSkin(input: BriefDocumentInput): VisualSkin {
  return input.visualProfile?.skin ?? inferVisualSkin([input.projectName, input.summary, input.designSystem]);
}

function drawCoverHero(doc: Doc, heroHeight: number, skin: VisualSkin, art: OpenedImage | null): void {
  const themed = skin !== 'clean';
  const ui = skinSpecs[skin].ui;
  doc.save();
  doc.rect(0, 0, PAGE_W, heroHeight).clip();
  const gradient = doc.linearGradient(0, 0, PAGE_W, heroHeight);
  gradient.stop(0, themed ? ui.dark : '#172554')
    .stop(0.55, themed ? ui.chrome : palette.blueDark)
    .stop(1, themed ? ui.primary : '#2563eb');
  doc.rect(0, 0, PAGE_W, heroHeight).fill(gradient);
  if (themed && art) {
    drawImageCover(doc, art, 0, 0, PAGE_W, heroHeight, 0);
    doc.fillOpacity(0.76).rect(0, 0, PAGE_W, heroHeight).fill(ui.dark);
    doc.fillOpacity(1);
  }
  doc.fillOpacity(0.07).circle(PAGE_W - 40, 40, 190).fill(palette.white);
  doc.fillOpacity(0.06).circle(PAGE_W + 30, heroHeight - 90, 130).fill(palette.white);
  doc.fillOpacity(0.05).circle(-30, heroHeight * 0.55, 120).fill(palette.white);
  doc.fillOpacity(0.28);
  for (let row = 0; row < 6; row += 1) {
    for (let column = 0; column < 11; column += 1) {
      doc.circle(PAGE_W - 190 + column * 15, 38 + row * 15, 1.15).fill(palette.white);
    }
  }
  if (skin === 'parchment' || skin === 'dark_fantasy' || skin === 'steampunk') {
    doc.fillOpacity(0.3);
    const base = heroHeight - 4;
    for (const [x, width, height] of [[315, 66, 94], [389, 54, 140], [451, 72, 108], [531, 48, 165]]) {
      const top = base - height;
      doc.rect(x, top, width, height).fill(ui.accent);
      for (let tooth = x; tooth < x + width; tooth += 16) {
        doc.rect(tooth, top - 10, 9, 12).fill(ui.accent);
      }
      doc.moveTo(x - 5, top - 13).lineTo(x + width / 2, top - 43)
        .lineTo(x + width + 5, top - 13).closePath().fill(ui.accent);
    }
    doc.rect(300, base - 52, PAGE_W - 300, 52).fill(ui.accent);
    doc.fillOpacity(0.7);
    for (let x = 330; x < PAGE_W - 15; x += 38) {
      doc.roundedRect(x, base - 38, 9, 20, 4).fill(ui.dark);
    }
  } else if (skin === 'sci_fi' || skin === 'neon' || skin === 'corporate') {
    doc.fillOpacity(0.2);
    for (let index = 0; index < 8; index += 1) {
      const x = 300 + index * 42;
      const height = 50 + (index % 3) * 32;
      doc.rect(x, heroHeight - height, 28, height).fill(ui.accent);
    }
    doc.lineWidth(0.6).strokeColor(ui.accent);
    for (let y = heroHeight * 0.6; y < heroHeight; y += 18) {
      doc.moveTo(290, y).lineTo(PAGE_W, y).stroke();
    }
  } else if (skin === 'nature') {
    doc.fillOpacity(0.25);
    for (let index = 0; index < 7; index += 1) {
      const x = 300 + index * 45;
      const top = heroHeight - 75 - (index % 3) * 24;
      doc.moveTo(x, top).lineTo(x - 26, heroHeight - 8).lineTo(x + 26, heroHeight - 8)
        .closePath().fill(ui.accent);
    }
  }
  doc.restore();
  doc.save().rect(0, heroHeight - 4, PAGE_W, 4).fill(themed ? ui.accent : palette.teal).restore();
}

function drawSpaced(doc: Doc, fonts: PdfFonts, text: string, x: number, y: number, style: TextStyle, spacing: number): number {
  fonts.use(doc, style);
  const cleaned = fonts.clean(doc, text, style);
  doc.fillColor(style.color).text(cleaned, x, y, { characterSpacing: spacing, lineBreak: false });
  return doc.widthOfString(cleaned) + spacing * cleaned.length;
}

function addCover(c: Ctx): void {
  const { doc, fonts, kit, input, stats } = c;
  const skin = documentSkin(input);
  const theme = skinSpecs[skin];
  const themed = skin !== 'clean';
  const left = MARGIN;
  const textWidth = 430;
  const title = kit.text({
    id: 'cover.title', kind: 'title', text: input.projectName,
    style: themed ? { ...textStyles.title, font: theme.display, color: '#fff5e0' } : textStyles.title,
    label: 'Tytuł okładki', lineHeight: 41,
    removable: false, anchor: 'cover.tagline',
  })!;
  const tagline = kit.text({
    id: 'cover.tagline', kind: 'paragraph', text: firstSentences(input.summary, 330),
    style: themed ? { ...coverTagline, color: '#f5ead5' } : coverTagline,
    label: 'Opis na okładce', lineHeight: 19.5,
  });
  const titleY = 118;
  const titleM = measureText(doc, fonts, title.text, title.style, textWidth, title.lineHeight, 5);
  const taglineY = titleY + titleM.height + 18;
  const taglineM = tagline ? measureText(doc, fonts, tagline.text, tagline.style, textWidth, tagline.lineHeight, 7) : null;
  const textBottom = taglineM ? taglineY + taglineM.height : titleY + titleM.height;
  const art = c.images[0] ?? null;
  const cardTop = Math.max(textBottom + 44, 330);
  const cardHeight = Math.min(226, 624 - cardTop);
  const hasCard = art !== null && cardHeight >= 110;
  const heroHeight = hasCard ? cardTop + cardHeight / 2 : Math.max(textBottom + 70, 290);
  const afterCard = hasCard ? cardTop + cardHeight : heroHeight;
  const kpiY = Math.min(afterCard + 22, PAGE_H - 260);
  const metaY = kpiY + 56 + 18;
  const blocks: { meta: BlockMeta; rect: Rect }[] = [
    { meta: title.meta!, rect: { x: left, y: titleY, w: textWidth, h: titleM.height } },
  ];
  if (tagline && taglineM) blocks.push({ meta: tagline.meta!, rect: { x: left, y: taglineY, w: textWidth, h: taglineM.height } });
  const tiles: KpiTile[] = [
    { value: String(input.sections.length), label: 'Rozdziałów', tone: 'primary' },
    { value: String(stats.components), label: 'Komponentów', tone: 'secondary' },
    { value: String(stats.steps), label: 'Kroków realizacji', tone: 'accent' },
    { value: String(stats.tests), label: 'Testów akceptacyjnych', tone: 'success' },
  ];
  if (themed) {
    for (const tile of tiles) {
      tile.look = { fill: '#f5ead5', stroke: theme.ui.border, text: theme.ui.dark, solid: theme.ui.primary };
    }
  }
  const date = (input.generatedAt ?? new Date()).toISOString().slice(0, 10);
  const scope = input.mode
    ? `${input.mode.label} · ${plural(input.sections.length, 'rozdział', 'rozdziały', 'rozdziałów')}`
    : plural(input.sections.length, 'rozdział', 'rozdziały', 'rozdziałów');
  const metaColumns = [
    { label: 'WYGENEROWANO', value: date },
    { label: 'ZAKRES DOKUMENTACJI', value: scope },
    { label: 'REPOZYTORIUM', value: input.repository ?? 'nie podłączono' },
  ];
  const technicalOverview = input.specification?.technicalOverview;
  const technologyValue = technicalOverview
    ? [technicalOverview.client, technicalOverview.backend, technicalOverview.database, technicalOverview.hosting]
      .filter(Boolean).join(' · ')
    : 'Do ustalenia';
  const technicalColumns = [
    { label: 'PLATFORMY', value: technicalOverview?.platforms ?? 'Do potwierdzenia' },
    { label: 'SILNIK', value: technicalOverview?.engine ?? 'Do ustalenia' },
    { label: 'TECHNOLOGIE', value: technologyValue },
    {
      label: 'STATUS STOSU',
      value: technicalOverview?.decisionStatus === 'confirmed' ? 'Wskazane przez użytkownika'
        : technicalOverview?.decisionStatus === 'recommended' ? 'Rekomendacja AI · do akceptacji'
          : 'Do decyzji',
    },
  ];
  const item: CustomItem = {
    type: 'custom', fullPage: true, height: PAGE_H, spaceBefore: 0, spaceAfter: 0, blocks,
    draw: (d, _x, _y, _width, env: DrawEnv) => {
      drawCoverHero(d, heroHeight, skin, art);
      const eyebrow: TextStyle = { font: 'sans', size: 8, bold: true, italic: false, color: themed ? '#f5ead5' : '#bfdbfe', align: 'left' };
      const label = 'SPECYFIKACJA PROJEKTU';
      fonts.use(d, eyebrow);
      const labelWidth = d.widthOfString(label) + 1.6 * label.length + 22;
      d.save().roundedRect(left, 62, labelWidth, 20, 10).fillOpacity(0.16).fill(palette.white).restore();
      d.save().circle(left + 11, 72, 2.6).fill(themed ? theme.ui.accent : '#5eead4').restore();
      drawSpaced(d, fonts, label, left + 19, 68, eyebrow, 1.6);
      drawMeasured(d, fonts, titleM, left, titleY, textWidth, title.style, title.lineHeight);
      if (tagline && taglineM) drawMeasured(d, fonts, taglineM, left, taglineY, textWidth, tagline.style, tagline.lineHeight);
      if (hasCard && art) {
        drawSoftShadow(d, left, cardTop, contentWidth, cardHeight, 14);
        d.save().roundedRect(left, cardTop, contentWidth, cardHeight, 14).fill(palette.white).restore();
        drawImageCover(d, art, left + 5, cardTop + 5, contentWidth - 10, cardHeight - 10, 10);
      }
      drawKpiTiles(d, fonts, left, kpiY, contentWidth, tiles, 56, 9);
      const columnWidth = contentWidth / metaColumns.length;
      metaColumns.forEach((column, index) => {
        const x = left + index * columnWidth;
        const labelStyle: TextStyle = { font: 'sans', size: 7, bold: true, italic: false, color: palette.faint, align: 'left' };
        drawSpaced(d, fonts, column.label, x, metaY, labelStyle, 1.1);
        const valueStyle: TextStyle = { font: 'sans', size: 10, bold: true, italic: false, color: palette.ink, align: 'left' };
        drawSingleLine(d, fonts, column.value, x, metaY + 13, columnWidth - 12, valueStyle, 14);
      });
      const technicalColumnWidth = contentWidth / technicalColumns.length;
      technicalColumns.forEach((column, index) => {
        const x = left + index * technicalColumnWidth;
        const labelStyle: TextStyle = { font: 'sans', size: 7, bold: true, italic: false, color: palette.faint, align: 'left' };
        drawSpaced(d, fonts, column.label, x, metaY + 36, labelStyle, 0.8);
        const valueStyle: TextStyle = { font: 'sans', size: 8.3, bold: true, italic: false, color: palette.ink, align: 'left' };
        drawSingleLine(d, fonts, column.value, x, metaY + 48, technicalColumnWidth - 8, valueStyle, 11);
      });
      d.save().lineWidth(0.7).strokeColor(palette.line).moveTo(left, PAGE_H - 62).lineTo(left + contentWidth, PAGE_H - 62).stroke().restore();
      const footer: TextStyle = { font: 'sans', size: 8.5, bold: true, italic: false, color: palette.muted, align: 'left' };
      drawSingleLine(d, fonts, 'Copilot Control Center', left, PAGE_H - 48, contentWidth * 0.6, footer, 12);
      drawSingleLine(
        d, fonts, `Liczba stron: ${env.totalPages}`, left + contentWidth * 0.6, PAGE_H - 48, contentWidth * 0.4,
        { ...footer, bold: false }, 12, 'right',
      );
    },
  };
  kit.push(item);
  kit.insertsAfter('cover.tagline');
}

// ---- table of contents -------------------------------------------------------------------------

type TocRow = { kind: 'group'; title: string } | { kind: 'entry'; number?: string; title: string; dest: string };

function addToc(c: Ctx, rows: TocRow[]): void {
  const { fonts, kit } = c;
  topHeading(c, 'doc.toc.title', 'Spis treści', 'toc', 'Nagłówek spisu treści');
  const chunkSize = 12;
  for (let start = 0; start < rows.length; start += chunkSize) {
    const chunk = rows.slice(start, start + chunkSize);
    const heights = chunk.map((row) => (row.kind === 'group' ? 26 : 21));
    const height = heights.reduce((sum, value) => sum + value, 0);
    kit.push({
      type: 'custom', height, spaceBefore: 0, spaceAfter: 0,
      draw: (d, x, y, width, env) => {
        let cursor = y;
        chunk.forEach((row, index) => {
          const rowHeight = heights[index]!;
          if (row.kind === 'group') {
            const style: TextStyle = { font: 'sans', size: 7.6, bold: true, italic: false, color: palette.blue, align: 'left' };
            const used = drawSpaced(d, fonts, row.title.toUpperCase(), x, cursor + 11, style, 1.3);
            d.save().lineWidth(0.6).strokeColor(palette.line).moveTo(x + used + 8, cursor + 15).lineTo(x + width, cursor + 15).stroke().restore();
            cursor += rowHeight;
            return;
          }
          const page = env.pageOf(row.dest);
          let textX = x;
          if (row.number) {
            d.save().roundedRect(x, cursor + 2, 24, 15, 5).fill(palette.blueSoft).restore();
            drawSingleLine(d, fonts, row.number, x, cursor + 2, 24, { font: 'sans', size: 8, bold: true, italic: false, color: palette.blueDark, align: 'center' }, 15, 'center');
            textX = x + 33;
          }
          const pageLabel = page ? String(page) : '';
          const pageStyle: TextStyle = { font: 'sans', size: 9.5, bold: true, italic: false, color: palette.ink, align: 'right' };
          const pageWidth = pageLabel ? fonts.width(d, pageLabel, pageStyle) : 0;
          const titleStyle: TextStyle = { font: 'sans', size: 10, bold: !row.number, italic: false, color: palette.ink, align: 'left' };
          const titleMax = width - (textX - x) - pageWidth - 34;
          const shown = fitLine(d, fonts, row.title, titleStyle, titleMax);
          drawSingleLine(d, fonts, shown, textX, cursor + 2, titleMax + 4, titleStyle, 15);
          const used = fonts.width(d, shown, titleStyle);
          if (pageLabel) {
            drawDottedLeader(d, textX + used + 8, x + width - pageWidth - 8, cursor + 12);
            drawSingleLine(d, fonts, pageLabel, x + width - pageWidth - 1, cursor + 2, pageWidth + 2, pageStyle, 15, 'right');
            d.goTo(x, cursor, width, rowHeight, row.dest);
          }
          cursor += rowHeight;
        });
      },
    });
  }
}

// ---- about the document ------------------------------------------------------------------------

function addAbout(c: Ctx): void {
  const { kit, input, stats } = c;
  topHeading(c, 'doc.about.title', 'Opis projektu', 'about', 'Nagłówek opisu projektu');
  kit.paragraph({
    id: 'summary', kind: 'paragraph', text: input.summary, style: leadStyle, label: 'Opis projektu', aiTarget: true,
    lineHeight: 15.5,
  }, { spaceAfter: 12 });
  const tiles: KpiTile[] = [
    { value: String(input.sections.length), label: 'Rozdziałów', tone: 'primary' },
    { value: String(stats.components), label: 'Komponentów', tone: 'secondary' },
    { value: String(stats.steps), label: 'Kroków realizacji', tone: 'accent' },
    { value: String(stats.tests), label: 'Testów akceptacyjnych', tone: 'success' },
  ];
  kit.push({
    type: 'custom', height: 56, spaceBefore: 4, spaceAfter: 12,
    draw: (d, x, y, width) => drawKpiTiles(d, c.fonts, x, y, width, tiles, 56, 9),
  });
  const scope = input.mode
    ? `Zakres dokumentacji: ${input.mode.label} · ${plural(input.sections.length, 'rozdział', 'rozdziały', 'rozdziałów')}`
    : '';
  kit.card([
    {
      id: 'doc.about.note', kind: 'callout',
      text: 'Dokument zawiera propozycję architektury i plan prac przygotowane z użyciem aktualnego researchu internetowego. Wymagania należy potwierdzić przed implementacją.',
      style: { ...textStyles.body, align: 'left', color: palette.blueDark }, label: 'Uwaga do dokumentu',
    },
    ...(scope ? [{
      id: 'doc.about.scope', kind: 'callout' as const, text: scope, style: { ...textStyles.small, align: 'left' as const },
      label: 'Zakres dokumentacji',
    }] : []),
  ], { anchor: 'doc.about.note', marker: { kind: 'info', color: palette.blue }, fill: palette.blueSoft, stroke: palette.blueLine, accent: palette.blue, spaceAfter: 8 });
  const plan = input.specification;
  if (plan?.technicalOverview) {
    const technology = plan.technicalOverview;
    const status = technology.decisionStatus === 'confirmed' ? 'Wskazane przez użytkownika'
      : technology.decisionStatus === 'recommended' ? 'Rekomendacja AI — wymaga akceptacji'
        : 'Nierozstrzygnięte';
    subheading(c, 'doc.about.h.technology', 'Platformy i stos technologiczny');
    kit.table({
      id: 'specification.technicalOverview', label: 'Tabela platform i technologii',
      caption: { id: 'specification.technicalOverview.caption', text: `Status zestawu: ${status}.` },
      columns: [
        { header: 'Obszar', width: 0.2 }, { header: 'Propozycja', width: 0.4 }, { header: 'Uzasadnienie', width: 0.4 },
      ],
      rows: [
        ['Platformy', technology.platforms],
        ['Silnik', technology.engine],
        ['Klient', technology.client],
        ['Backend', technology.backend],
        ['Baza danych', technology.database],
        ['Hosting', technology.hosting],
      ].map(([area, value]): TableCellSpec[] => [
        { text: area!, style: { bold: true, color: palette.ink } },
        { text: value! },
        { text: technology.rationale },
      ]),
    });
  }
  if (plan?.assumptions.length) {
    subheading(c, 'doc.about.h.assumptions', 'Założenia wymagające potwierdzenia');
    plan.assumptions.forEach((text, index) => {
      kit.card([{
        id: `specification.assumptions.${index}`, kind: 'callout', text, style: { ...leftBody, color: palette.body },
        label: `Założenie ${index + 1}`,
      }], {
        anchor: `specification.assumptions.${index}`, marker: { kind: 'info', color: palette.amber }, fill: palette.amberSoft,
        stroke: palette.amberLine, accent: palette.amber, spaceBefore: 3, spaceAfter: 3,
      });
    });
  }
  if (plan?.decisions.length) {
    subheading(c, 'doc.about.h.decisions', 'Decyzje projektowe');
    kit.table({
      id: 'specification.decisions', label: 'Tabela decyzji projektowych',
      caption: { id: 'specification.decisions.caption', text: 'Decyzje przyjęte w specyfikacji wraz z uzasadnieniem i źródłem.' },
      columns: [
        { header: 'Decyzja', width: 0.32 }, { header: 'Uzasadnienie', width: 0.5 }, { header: 'Źródło', width: 0.18 },
      ],
      rows: plan.decisions.map((item, index): TableCellSpec[] => [
        { text: item.decision, id: `specification.decisions.${index}.decision`, label: `Decyzja ${index + 1}`, style: { bold: true, color: palette.ink } },
        { text: item.rationale, id: `specification.decisions.${index}.rationale`, label: `Uzasadnienie decyzji ${index + 1}` },
        { text: item.source === 'user' ? 'użytkownik' : 'propozycja AI' },
      ]),
    });
  }
}

// ---- generated visuals (programmatic, no AI tokens) -------------------------------------------

const FRAME_PAD = 10;
const framedWidth = contentWidth - FRAME_PAD * 2;
// A chapter starts on a fresh page only when less than this much room is left on the current one.
const CHAPTER_ROOM = 260;

function mixHex(from: string, to: string, amount: number): string {
  const read = (hex: string): number[] => [1, 3, 5].map((offset) => Number.parseInt(hex.slice(offset, offset + 2), 16));
  const a = read(from);
  const b = read(to);
  return `#${a.map((value, index) => Math.round(value + (b[index]! - value) * amount).toString(16).padStart(2, '0')).join('')}`;
}

function layerDepths(plan: BriefDocumentPlan['sections']): number[] {
  const position = new Map(plan.map((item, index) => [item.id, index]));
  const depth: number[] = [];
  plan.forEach((item, index) => {
    let value = 0;
    for (const dependency of item.dependencies) {
      const at = position.get(dependency);
      if (at !== undefined && at < index) value = Math.max(value, depth[at]! + 1);
    }
    depth[index] = value;
  });
  return depth;
}

function dependencyIndexes(plan: BriefDocumentPlan['sections'], index: number): number[] {
  const position = new Map(plan.map((item, at) => [item.id, at]));
  const result = new Set<number>();
  for (const dependency of plan[index]!.dependencies) {
    const at = position.get(dependency);
    if (at !== undefined && at < index) result.add(at);
  }
  return [...result].sort((a, b) => a - b);
}

// Edges implied by another dependency are dropped so that dense plans still produce a readable graph.
function reducedDependencyIndexes(plan: BriefDocumentPlan['sections']): number[][] {
  const direct = plan.map((_item, index) => dependencyIndexes(plan, index));
  const ancestors: Set<number>[] = [];
  direct.forEach((dependencies, index) => {
    const all = new Set<number>();
    for (const at of dependencies) {
      all.add(at);
      for (const inherited of ancestors[at]!) all.add(inherited);
    }
    ancestors[index] = all;
  });
  return direct.map((dependencies) => dependencies.filter(
    (at) => !dependencies.some((other) => other !== at && ancestors[other]!.has(at)),
  ));
}

function moduleGraph(c: Ctx, plan: BriefDocumentPlan['sections']): DiagramSpec | null {
  const edges: DiagramSpec['edges'] = [];
  reducedDependencyIndexes(plan).forEach((dependencies, index) => {
    for (const from of dependencies) {
      edges.push({ from: `m${pad2(from + 1)}`, to: `m${pad2(index + 1)}`, label: '', style: 'solid' });
    }
  });
  if (edges.length === 0) return null;
  const depth = layerDepths(plan);
  const layers = Math.max(...depth) + 1;
  const layerSizes = new Array<number>(layers).fill(0);
  depth.forEach((value) => { layerSizes[value] = layerSizes[value]! + 1; });
  const widest = Math.max(...layerSizes);
  return {
    id: 'moduly', kind: 'architecture', title: 'Mapa modułów i zależności',
    caption: 'Kolejność wdrożenia modułów — strzałki prowadzą od modułu, na którym opiera się dany rozdział.',
    direction: widest <= 4 ? 'TB' : 'LR',
    nodes: plan.map((item, index) => ({
      id: `m${pad2(index + 1)}`,
      label: shorten(`${pad2(index + 1)} ${c.kit.effectiveText(`sections.${index}.name`, c.input.sections[index]!.name)}`, 44),
      detail: shorten(item.scope, 90), shape: 'box' as const, tone: toneCycle[depth[index]! % toneCycle.length]!, group: '',
    })),
    edges,
  };
}

function ganttSpec(c: Ctx, plan: BriefDocumentPlan['sections']): ChartSpec {
  const start: number[] = [];
  const length: number[] = [];
  const position = new Map(plan.map((item, index) => [item.id, index]));
  plan.forEach((item, index) => {
    length[index] = Math.max(1, c.input.sections[index]!.steps.length);
    let from = 0;
    for (const dependency of item.dependencies) {
      const at = position.get(dependency);
      if (at !== undefined && at < index) from = Math.max(from, start[at]! + length[at]!);
    }
    start[index] = from;
  });
  return {
    id: 'harmonogram', kind: 'gantt', title: 'Orientacyjna kolejność prac',
    caption: 'Rozdziały ułożone według zależności; długość słupka odpowiada liczbie kroków realizacji.',
    unit: 'kroków',
    labels: plan.map((_item, index) => shorten(`${pad2(index + 1)} ${c.kit.effectiveText(`sections.${index}.name`, c.input.sections[index]!.name)}`, 34)),
    series: [{ name: 'Start', values: start }, { name: 'Czas trwania', values: length }],
    illustrative: true,
  };
}

function chapterLabel(c: Ctx, index: number, max: number): string {
  return shorten(`${pad2(index + 1)} ${c.kit.effectiveText(`sections.${index}.name`, c.input.sections[index]!.name)}`, max);
}

function componentMap(c: Ctx, index: number, hubName: string, names: string[]): RenderedVisual | null {
  const count = names.length;
  if (count < 2) return null;
  const { doc, fonts } = c;
  const both = count > 3;
  const width = framedWidth;
  const hubWidth = 128;
  const gap = 40;
  const cardWidth = both ? (width - hubWidth - gap * 2) / 2 : width - hubWidth - gap;
  const cardHeight = 36;
  const rowGap = 8;
  const leftCount = both ? Math.ceil(count / 2) : 0;
  const rightCount = count - leftCount;
  const rows = Math.max(leftCount, rightCount);
  const columnsHeight = rows * cardHeight + (rows - 1) * rowGap;
  const height = Math.max(columnsHeight, 92);
  const hubX = both ? cardWidth + gap : 0;
  const hubHeight = Math.min(height, 92);
  const hubY = (height - hubHeight) / 2;
  const nameStyle: TextStyle = { font: 'sans', size: 8.4, bold: true, italic: false, color: palette.ink, align: 'left' };
  const nameLine = 10.4;
  const hubStyle: TextStyle = { font: 'sans', size: 9.6, bold: true, italic: false, color: palette.white, align: 'center' };
  const hubText = measureText(doc, fonts, hubName, hubStyle, hubWidth - 20, 11.8, 3);
  const cards = names.map((name, at) => {
    const onLeft = at < leftCount;
    const row = onLeft ? at : at - leftCount;
    const sideCount = onLeft ? leftCount : rightCount;
    const sideHeight = sideCount * cardHeight + (sideCount - 1) * rowGap;
    return {
      onLeft, number: at + 1, tone: toneCycle[at % toneCycle.length]!,
      x: onLeft ? 0 : both ? hubX + hubWidth + gap : hubWidth + gap,
      y: (height - sideHeight) / 2 + row * (cardHeight + rowGap),
      text: measureText(doc, fonts, name, nameStyle, cardWidth - 38, nameLine, 2),
    };
  });
  return {
    width, height, description: `Mapa komponentów: ${hubName}`,
    draw(d, x, y) {
      const hubMidY = y + hubY + hubHeight / 2;
      for (const card of cards) {
        const look = tones[card.tone];
        const fromX = card.onLeft ? x + hubX : x + hubX + hubWidth;
        const toX = card.onLeft ? x + card.x + cardWidth : x + card.x;
        const toY = y + card.y + cardHeight / 2;
        const bend = (toX - fromX) / 2;
        d.save().lineWidth(1.2).strokeColor(look.solid).strokeOpacity(0.55)
          .moveTo(fromX, hubMidY).bezierCurveTo(fromX + bend, hubMidY, toX - bend, toY, toX, toY).stroke().restore();
        d.save().circle(toX, toY, 2.2).fill(look.solid).restore();
      }
      const gradient = d.linearGradient(x + hubX, y + hubY, x + hubX + hubWidth, y + hubY + hubHeight);
      const skin = documentSkin(c.input);
      const ui = skinSpecs[skin].ui;
      gradient.stop(0, skin === 'clean' ? palette.blueDark : ui.dark)
        .stop(1, skin === 'clean' ? palette.blue : ui.primary);
      d.save().roundedRect(x + hubX, y + hubY, hubWidth, hubHeight, 12).fill(gradient).restore();
      const eyebrow: TextStyle = { font: 'sans', size: 6.8, bold: true, italic: false, color: '#bfdbfe', align: 'center' };
      fonts.use(d, eyebrow);
      const label = `MODUŁ ${pad2(index + 1)}`;
      const labelWidth = d.widthOfString(label) + 1.2 * label.length;
      d.fillColor('#bfdbfe').text(label, x + hubX + (hubWidth - labelWidth) / 2, y + hubY + 10, { characterSpacing: 1.2, lineBreak: false });
      const hubTop = y + hubY + 10 + 11 + (hubHeight - 10 - 11 - 10 - hubText.height) / 2;
      drawMeasured(d, fonts, hubText, x + hubX + 10, hubTop, hubWidth - 20, hubStyle, 11.8, 'center');
      for (const card of cards) {
        const look = tones[card.tone];
        const left = x + card.x;
        const top = y + card.y;
        d.save().roundedRect(left, top, cardWidth, cardHeight, 8).lineWidth(0.8).fillAndStroke(palette.white, look.stroke).restore();
        d.save().roundedRect(left, top, cardWidth, cardHeight, 8).clip();
        d.rect(left, top, 3.2, cardHeight).fill(look.solid);
        d.restore();
        d.save().circle(left + 17, top + cardHeight / 2, 8).fill(look.fill).restore();
        drawSingleLine(d, fonts, String(card.number), left + 9, top + (cardHeight - 11) / 2, 16, { font: 'sans', size: 7.8, bold: true, italic: false, color: look.text, align: 'center' }, 11, 'center');
        drawMeasured(d, fonts, card.text, left + 31, top + (cardHeight - card.text.height) / 2, cardWidth - 38, nameStyle, nameLine);
      }
    },
  };
}

function stepRoadmap(c: Ctx, titles: string[]): RenderedVisual | null {
  const count = titles.length;
  if (count < 3) return null;
  const { doc, fonts } = c;
  const width = framedWidth;
  const alternate = count >= 4;
  // Labels are centred under their markers and never leave the frame: the first and last marker are inset by half a label.
  const nominal = (width + 8) / ((alternate ? 2 : 1) + count - 1);
  const labelWidth = Math.max(56, Math.min(150, (alternate ? 2 : 1) * nominal - 8));
  const spacing = (width - labelWidth) / (count - 1);
  const inset = labelWidth / 2;
  const labelStyle: TextStyle = { font: 'sans', size: 8, bold: false, italic: false, color: palette.ink, align: 'center' };
  const labels = titles.map((title) => measureText(doc, fonts, title, labelStyle, labelWidth, 10, 3));
  const radius = 11;
  const labelGap = 8;
  const above = alternate ? Math.max(...labels.filter((_l, at) => at % 2 === 0).map((l) => l.height)) + labelGap : 0;
  const below = Math.max(...labels.filter((_l, at) => !alternate || at % 2 === 1).map((l) => l.height), 0) + labelGap;
  const lineY = above + radius + 2;
  const height = lineY + radius + 2 + below;
  return {
    width, height, description: `Ścieżka realizacji: ${titles.join(' → ')}`,
    draw(d, x, y) {
      const first = x + inset;
      const last = x + inset + spacing * (count - 1);
      const gradient = d.linearGradient(first, 0, last, 0);
      gradient.stop(0, palette.blueLine).stop(1, palette.tealLine);
      d.save().lineWidth(3).lineCap('round').strokeColor(gradient).moveTo(first, y + lineY).lineTo(last + 8, y + lineY).stroke().restore();
      d.save().fillColor(palette.tealLine).moveTo(last + 14, y + lineY).lineTo(last + 6, y + lineY - 4.5).lineTo(last + 6, y + lineY + 4.5).fill().restore();
      for (let at = 0; at < count; at += 1) {
        const cx = x + inset + spacing * at;
        const color = mixHex(palette.blue, palette.teal, count === 1 ? 0 : at / (count - 1));
        d.save().circle(cx, y + lineY, radius + 2).fill(palette.white).restore();
        d.save().circle(cx, y + lineY, radius).fill(color).restore();
        drawSingleLine(d, fonts, String(at + 1), cx - radius, y + lineY - 6.5, radius * 2, { font: 'sans', size: 9, bold: true, italic: false, color: palette.white, align: 'center' }, 13, 'center');
        const label = labels[at]!;
        const onTop = alternate && at % 2 === 0;
        const top = onTop ? y + lineY - radius - 2 - labelGap + 2 - label.height : y + lineY + radius + 2 + labelGap - 2;
        drawMeasured(d, fonts, label, cx - labelWidth / 2, top, labelWidth, labelStyle, 10, 'center');
      }
    },
  };
}

// ---- overview ----------------------------------------------------------------------------------

function addOverview(c: Ctx): void {
  const { kit, input, stats } = c;
  const plan = c.planned;
  topHeading(c, 'doc.overview.title', 'Przegląd projektu', 'overview', 'Nagłówek przeglądu projektu', true);
  kit.paragraph({
    id: 'doc.overview.intro', kind: 'paragraph', label: 'Wstęp do przeglądu', style: leadStyle, lineHeight: 15.5,
    text: plan
      ? 'Zestawienie pokazuje, jak rozdziały składają się na całość: zależności między modułami, orientacyjną kolejność prac oraz proporcje treści w dokumentacji.'
      : 'Zestawienie pokazuje, z jakich rozdziałów składa się dokumentacja oraz jak rozkłada się jej treść: komponenty, kroki realizacji, ryzyka i testy.',
  }, { spaceAfter: 6 });

  if (plan) {
    const graph = moduleGraph(c, plan);
    if (graph) {
      addFigure(c, {
        id: 'doc.overview.graph', label: 'Diagram zależności modułów', caption: figureCaption(graph.title, graph.caption),
        framed: true, padding: FRAME_PAD,
      }, () => renderDiagram(c.render, graph, { width: framedWidth, maxHeight: 470 }));
    }
  }

  const rows: TableCellSpec[][] = input.sections.map((section, index) => {
    const name = kit.effectiveText(`sections.${index}.name`, section.name);
    if (plan) {
      const deps = dependencyIndexes(plan, index).map((at) => pad2(at + 1)).join(', ');
      return [
        { text: pad2(index + 1), style: { bold: true, color: palette.blueDark } },
        { text: name, style: { bold: true, color: palette.ink } },
        { text: plan[index]!.scope },
        { text: deps || 'moduł bazowy' },
      ];
    }
    const chapter = stats.chapters[index]!;
    return [
      { text: pad2(index + 1), style: { bold: true, color: palette.blueDark } },
      { text: name, style: { bold: true, color: palette.ink } },
      { text: firstSentences(section.purpose, 150) },
      { text: `${chapter.components} komp. · ${chapter.steps} kroków · ${chapter.tests} testów` },
    ];
  });
  kit.table({
    id: 'doc.overview.modules', label: 'Tabela modułów',
    caption: { id: 'doc.overview.modules.caption', text: 'Zestawienie rozdziałów dokumentacji wraz z zakresem.' },
    columns: [
      { header: '#', width: 0.07 }, { header: plan ? 'Moduł' : 'Rozdział', width: 0.25 }, { header: 'Zakres', width: 0.46 },
      { header: plan ? 'Zależności' : 'Zawartość', width: 0.22 },
    ],
    rows,
  });

  if (plan) {
    const gantt = ganttSpec(c, plan);
    addFigure(c, {
      id: 'doc.overview.gantt', label: 'Wykres kolejności prac', caption: figureCaption(gantt.title, gantt.caption), framed: false,
    }, () => renderChart(c.render, gantt, { width: contentWidth, maxHeight: 380 }));
  }

  const parts: ChartSpec[] = [];
  const labels = input.sections.map((_section, index) => pad2(index + 1));
  parts.push({
    id: 'zakres', kind: 'stacked', title: 'Zakres treści rozdziałów',
    caption: 'Liczba komponentów, kroków, ryzyk i testów w poszczególnych rozdziałach.', unit: '', labels,
    series: [
      { name: 'Komponenty', values: stats.chapters.map((item) => item.components) },
      { name: 'Kroki', values: stats.chapters.map((item) => item.steps) },
      { name: 'Ryzyka', values: stats.chapters.map((item) => item.risks) },
      { name: 'Testy', values: stats.chapters.map((item) => item.tests) },
    ],
    illustrative: false,
  });
  parts.push({
    id: 'struktura', kind: 'donut', title: 'Struktura dokumentacji', caption: 'Udział elementów w całej dokumentacji.', unit: '',
    labels: ['Komponenty', 'Kroki realizacji', 'Ryzyka', 'Testy'],
    series: [{ name: 'Elementy', values: [stats.components, stats.steps, stats.risks, stats.tests] }], illustrative: false,
  });
  const halfWidth = (contentWidth - 10) / 2;
  addFigure(c, {
    id: 'doc.overview.charts', label: 'Wykresy struktury dokumentacji',
    caption: 'Zakres treści rozdziałów oraz struktura dokumentacji.', framed: false,
  }, () => composeRow(parts.map((spec) => renderChart(c.render, spec, { width: halfWidth, maxHeight: 250 })), 10));

  const order = input.sections.map((_section, index) => index);
  const volume = stats.chapters.map((item) => item.words);
  const picked = (input.sections.length > 12 ? [...order].sort((a, b) => volume[b]! - volume[a]!).slice(0, 12).sort((a, b) => a - b) : order);
  const words: ChartSpec = {
    id: 'objetosc', kind: 'hbar', title: 'Objętość rozdziałów',
    caption: input.sections.length > 12 ? 'Liczba słów w dwunastu najobszerniejszych rozdziałach.' : 'Liczba słów w poszczególnych rozdziałach.',
    unit: 'słów', labels: picked.map((index) => chapterLabel(c, index, 36)),
    series: [{ name: 'Słowa', values: picked.map((index) => volume[index]!) }], illustrative: false,
  };
  addFigure(c, {
    id: 'doc.overview.volume', label: 'Wykres objętości rozdziałów', caption: figureCaption(words.title, words.caption), framed: false,
  }, () => renderChart(c.render, words, { width: contentWidth, maxHeight: 330 }));
}

// ---- chapters ----------------------------------------------------------------------------------

type Slot = 'purpose' | 'ux' | 'interface' | 'components';

const diagramSlot = (kind: DiagramSpec['kind']): Slot => (kind === 'architecture' || kind === 'er' ? 'purpose' : 'ux');

// The profile keeps the frames to the devices the project really runs on, so a web app never gets a phone reference.
function groupMockups(specs: MockupSpec[], profile?: VisualProfile | null): MockupSpec[][] {
  const rows: MockupSpec[][] = [];
  for (const original of specs) {
    const spec = profile ? withDevice(original, deviceForProfile(original.device, profile.devices)) : original;
    const last = rows[rows.length - 1];
    if (spec.device === 'phone' && last && last[0]!.device === 'phone' && last.length < 3) last.push(spec);
    else rows.push([spec]);
  }
  return rows;
}

function withDevice(spec: MockupSpec, device: MockupSpec['device']): MockupSpec {
  if (spec.device === device) return spec;
  try {
    return { ...spec, device };
  } catch {
    // An unreadable spec fails later, inside the guarded render of its own figure.
    return spec;
  }
}

// A malformed visual is skipped with a warning instead of failing the whole document.
function guarded(c: Ctx, action: () => void): void {
  try {
    action();
  } catch {
    c.kit.warn('Nie udało się dodać jednego z diagramów, makiet, wykresów lub tabel.');
  }
}

function addSlot(c: Ctx, index: number, slot: Slot): void {
  const visuals = c.input.visuals?.[index];
  if (!visuals) return;
  const prefix = `sections.${index}.visual`;
  const { kit } = c;
  if (slot === 'purpose' || slot === 'ux') {
    for (const spec of (visuals.diagrams ?? []).filter((item) => item && diagramSlot(item.kind) === slot)) {
      guarded(c, () => addFigure(c, {
        id: `${prefix}.diagram.${spec.id}`, label: `Diagram: ${spec.title}`, caption: figureCaption(spec.title, spec.caption),
        framed: true, padding: FRAME_PAD,
      }, () => renderDiagram(c.render, spec, { width: framedWidth, maxHeight: 440 })));
    }
  }
  if (slot === 'interface') {
    let rows: MockupSpec[][] = [];
    guarded(c, () => { rows = groupMockups((visuals.mockups ?? []).filter(Boolean), c.input.visualProfile); });
    for (const row of rows) {
      guarded(c, () => {
        const first = row[0]!;
        const caption = row.length === 1
          ? figureCaption(first.title, first.caption)
          : `${row.map((item) => item.title).join(' · ')} — ${shorten(row.map((item) => item.caption).join(' '), 360)}`;
        addFigure(c, {
          id: `${prefix}.mockup.${first.id}`, label: `Makieta: ${row.map((item) => item.title).join(', ')}`, caption,
          framed: true, padding: FRAME_PAD,
        }, () => (row.length === 1
          ? renderMockup(c.render, first, { width: framedWidth, maxHeight: 450 })
          : renderMockupRow(c.render, row, { width: framedWidth, maxHeight: 450 })));
      });
    }
  }
  if (slot === 'components') {
    for (const spec of (visuals.charts ?? []).filter(Boolean)) {
      guarded(c, () => addFigure(c, {
        id: `${prefix}.chart.${spec.id}`, label: `Wykres: ${spec.title}`, caption: figureCaption(spec.title, spec.caption), framed: false,
      }, () => renderChart(c.render, spec, { width: contentWidth, maxHeight: 330 })));
    }
    for (const spec of (visuals.tables ?? []).filter(Boolean)) {
      guarded(c, () => {
        kit.table({
          id: `${prefix}.table.${spec.id}`, label: `Tabela: ${spec.title}`,
          caption: { id: `${prefix}.table.${spec.id}.caption`, text: figureCaption(spec.title, spec.caption) },
          columns: planTableColumns(c.doc, c.fonts, spec.columns, spec.rows),
          rows: spec.rows.map((row) => row.map((text, column): TableCellSpec => ({
            text, style: column === 0 ? { bold: true, color: palette.ink } : undefined,
          }))),
        });
      });
    }
  }
}

function addRibbon(c: Ctx, index: number): void {
  const { doc, fonts, kit, input } = c;
  const section = input.sections[index]!;
  const prefix = `sections.${index}`;
  const name = kit.text({
    id: `${prefix}.name`, kind: 'heading', text: section.name, style: textStyles.chapterTitle, label: 'Tytuł rozdziału',
    lineHeight: 24, aiTarget: true, removable: false,
  })!;
  const number = pad2(index + 1);
  const left = 68;
  const textWidth = contentWidth - left;
  const nameTop = 15;
  const nameM = measureText(doc, fonts, name.text, name.style, textWidth, name.lineHeight, 4);
  const stats = c.stats.chapters[index]!;
  const chips: { text: string; tone: ToneName }[] = [
    { text: plural(stats.components, 'komponent', 'komponenty', 'komponentów'), tone: 'primary' },
    { text: plural(stats.steps, 'krok', 'kroki', 'kroków'), tone: 'secondary' },
    { text: plural(stats.risks, 'ryzyko', 'ryzyka', 'ryzyk'), tone: 'warning' },
    { text: plural(stats.tests, 'test', 'testy', 'testów'), tone: 'success' },
  ];
  const chipsTop = nameTop + nameM.height + 7;
  let relation: ReturnType<typeof measureText> | null = null;
  const relationStyle: TextStyle = { font: 'sans', size: 8, bold: false, italic: false, color: palette.muted, align: 'left' };
  if (c.planned) {
    const plan = c.planned;
    const needs = dependencyIndexes(plan, index);
    const unlocks = plan.map((_item, at) => at).filter((at) => at > index && dependencyIndexes(plan, at).includes(index));
    const label = (at: number) => chapterLabel(c, at, 26);
    const parts = [
      needs.length > 0 ? `Zależy od: ${needs.map(label).join(', ')}` : 'Moduł bazowy — nie zależy od innych rozdziałów',
      ...(unlocks.length > 0 ? [`Odblokowuje: ${unlocks.map((at) => pad2(at + 1)).join(', ')}`] : []),
    ];
    relation = measureText(doc, fonts, parts.join('   ·   '), relationStyle, textWidth, 11, 2);
  }
  const relationTop = chipsTop + 16 + 7;
  const height = Math.max(62, (relation ? relationTop + relation.height : chipsTop + 16) + 10);
  kit.push({
    type: 'custom', height, spaceBefore: 30, spaceAfter: 12, keepWithNext: true,
    heading: {
      title: `${number} · ${name.text}`, level: 1, dest: `module-${index + 1}`, outline: true, running: `${number} · ${name.text}`,
    },
    blocks: [{ meta: name.meta!, rect: { x: left, y: nameTop, w: textWidth, h: nameM.height } }],
    draw: (d, x, y, width) => {
      const skin = documentSkin(c.input);
      const ui = skinSpecs[skin].ui;
      const gradient = d.linearGradient(x, y, x + 54, y + 54);
      gradient.stop(0, skin === 'clean' ? palette.blueDark : ui.dark)
        .stop(1, skin === 'clean' ? palette.blue : ui.primary);
      d.save().roundedRect(x, y, 54, 54, 13).fill(gradient).restore();
      d.save().roundedRect(x + 4, y + 4, 46, 46, 10).lineWidth(0.6).strokeOpacity(0.35).stroke(palette.white).restore();
      drawSingleLine(d, fonts, number, x, y + 14, 54, { font: 'sans', size: 22, bold: true, italic: false, color: palette.white, align: 'center' }, 28, 'center');
      const eyebrow: TextStyle = { font: 'sans', size: 7.6, bold: true, italic: false,
        color: skin === 'clean' ? palette.blue : ui.primary, align: 'left' };
      drawSpaced(d, fonts, `ROZDZIAŁ ${number}`, x + left, y, eyebrow, 1.4);
      drawMeasured(d, fonts, nameM, x + left, y + nameTop, textWidth, name.style, name.lineHeight);
      let cursor = x + left;
      for (const chip of chips) cursor += drawChip(d, fonts, chip.text, cursor, y + chipsTop, toneLook(chip.tone), { size: 7.6, height: 16 }) + 6;
      if (relation) drawMeasured(d, fonts, relation, x + left, y + relationTop, textWidth, relationStyle, 11);
      d.save().lineWidth(0.8).strokeColor(palette.line).moveTo(x, y + height - 3).lineTo(x + width, y + height - 3).stroke().restore();
    },
  });
  kit.insertsAfter(`${prefix}.name`);
}

function addChapter(c: Ctx, index: number): void {
  const { kit, input } = c;
  const section = input.sections[index]!;
  const prefix = `sections.${index}`;
  const name = kit.effectiveText(`${prefix}.name`, section.name);
  kit.push({ type: 'pageBreak', unlessRoom: CHAPTER_ROOM });
  addRibbon(c, index);

  const prose = (field: 'purpose' | 'userExperience' | 'interfaceDescription', key: string, title: string, label: string): void => {
    subheading(c, `${prefix}.h.${key}`, title);
    kit.paragraph({
      id: `${prefix}.${field}`, kind: 'paragraph', text: section[field], style: textStyles.body, label, aiTarget: true,
    }, { spaceAfter: 8 });
  };

  prose('purpose', 'purpose', 'Cel i zakres', 'Cel i zakres rozdziału');
  addSlot(c, index, 'purpose');
  prose('userExperience', 'ux', 'Doświadczenie użytkownika i przepływ', 'Doświadczenie użytkownika');
  addSlot(c, index, 'ux');
  prose('interfaceDescription', 'interface', 'Widoki i zachowanie interfejsu', 'Opis interfejsu');
  addSlot(c, index, 'interface');

  const chapterArtworks = c.input.artworks
    .map((art, artworkIndex) => ({
      art,
      artworkIndex,
      chapterIndex: artworkChapterIndex(c.input.sections, art, artworkIndex),
    }))
    .filter((item) => item.chapterIndex === index);
  if (chapterArtworks.length > 0) {
    subheading(c, `${prefix}.h.artworks`, 'Concept arty i materiały referencyjne');
    chapterArtworks.forEach(({ art, artworkIndex }) => {
      const image = c.images[artworkIndex];
      const kindLabel = artworkKindLabels[art.kind] ?? art.kind;
      const id = `${prefix}.artwork.${artworkIndex}`;
      if (image) {
        const ratio = image.width / image.height;
        let width = framedWidth;
        let height = width / ratio;
        if (height > 250) {
          height = 250;
          width = height * ratio;
        }
        addFigure(c, {
          id,
          label: `Concept art: ${art.title}`,
          caption: `${art.title} · ${kindLabel}`,
          framed: true,
          padding: FRAME_PAD,
          floatable: false,
          keepWithNext: true,
        }, () => ({
          width,
          height,
          description: art.title,
          draw: (d, x, y) => drawImageCover(d, image, x, y, width, height, 6),
        }));
      }
      kit.paragraph({
        id: `${id}.description`,
        kind: 'paragraph',
        text: art.description,
        style: leftBody,
        label: 'Opis concept artu',
      }, { spaceAfter: 12 });
    });
  }

  subheading(c, `${prefix}.h.components`, 'Komponenty systemu');
  const map = componentMap(
    c, index, name, section.components.map((item, at) => kit.effectiveText(`${prefix}.components.${at}.name`, item.name)),
  );
  if (map) {
    addFigure(c, {
      id: `${prefix}.visual.map`, label: 'Mapa komponentów', caption: `Mapa komponentów modułu „${shorten(name, 70)}”.`,
      framed: true, padding: FRAME_PAD,
    }, () => map);
  }
  kit.table({
    id: `${prefix}.components`, label: 'Tabela komponentów',
    columns: [{ header: '#', width: 0.07 }, { header: 'Komponent', width: 0.27 }, { header: 'Opis', width: 0.66 }],
    rows: section.components.map((item, at): TableCellSpec[] => [
      { text: String(at + 1), style: { bold: true, color: palette.blueDark } },
      { text: item.name, id: `${prefix}.components.${at}.name`, label: `Komponent ${at + 1}`, aiTarget: true, style: { bold: true, color: palette.ink } },
      { text: item.description, id: `${prefix}.components.${at}.description`, label: `Opis komponentu ${at + 1}`, aiTarget: true },
    ]),
    spaceBefore: 6,
  });
  addSlot(c, index, 'components');

  subheading(c, `${prefix}.h.steps`, 'Kroki realizacji');
  const roadmap = stepRoadmap(c, section.steps.map((step, at) => stripNumbering(kit.effectiveText(`${prefix}.steps.${at}.title`, step.title))));
  if (roadmap) {
    addFigure(c, {
      id: `${prefix}.visual.roadmap`, label: 'Ścieżka realizacji', caption: `Ścieżka realizacji modułu „${shorten(name, 70)}”.`,
      framed: true, padding: FRAME_PAD,
    }, () => roadmap);
  }
  const stepVisible = section.steps.map((_step, at) => !(
    kit.isHidden(`${prefix}.steps.${at}.title`) && kit.isHidden(`${prefix}.steps.${at}.details`)
  ));
  section.steps.forEach((step, at) => {
    const connect = {
      prev: stepVisible.slice(0, at).some(Boolean), next: stepVisible.slice(at + 1).some(Boolean),
    };
    kit.card([
      {
        id: `${prefix}.steps.${at}.title`, kind: 'callout', text: stripNumbering(step.title), aiTarget: true,
        style: { ...textStyles.body, bold: true, align: 'left', color: palette.ink }, label: `Krok ${at + 1}`, gapAfter: 3,
      },
      { id: `${prefix}.steps.${at}.details`, kind: 'callout', text: step.details, aiTarget: true, style: leftBody, label: `Szczegóły kroku ${at + 1}` },
    ], {
      anchor: `${prefix}.steps.${at}.title`, marker: { kind: 'number', label: String(at + 1), color: palette.blue },
      fill: palette.white, stroke: palette.line, accent: palette.blue, connect, spaceBefore: 3, spaceAfter: 3,
    });
  });

  subheading(c, `${prefix}.h.risks`, 'Ryzyka i zabezpieczenia');
  section.risks.forEach((risk, at) => {
    kit.card([{
      id: `${prefix}.risks.${at}`, kind: 'callout', text: risk, aiTarget: true, style: leftBody, label: `Ryzyko ${at + 1}`,
    }], {
      anchor: `${prefix}.risks.${at}`, marker: { kind: 'warning', color: palette.amber }, fill: palette.amberSoft,
      stroke: palette.amberLine, accent: palette.amber, spaceBefore: 3, spaceAfter: 3,
    });
  });

  subheading(c, `${prefix}.h.tests`, 'Testy i kryteria akceptacji');
  bullets(c, `${prefix}.tests`, 'Test akceptacyjny', section.tests, 'check', palette.green, true);
  kit.push({ type: 'flush' });
}

// ---- visual direction --------------------------------------------------------------------------

const artworkKindLabels: Record<string, string> = {
  character: 'postać', environment: 'środowisko', building: 'budynek', interface: 'interfejs', object: 'obiekt',
};

export function artworkChapterIndex(
  sections: BriefDocumentSection[],
  artwork: BriefDocumentArtwork,
  artworkIndex: number,
): number {
  const explicitChapter = sections.findIndex((section) =>
    artwork.description.startsWith(`Rozdział: ${section.name}. `),
  );
  if (explicitChapter >= 0) return explicitChapter;
  const words = (value: string): string[] => value.toLocaleLowerCase('pl')
    .match(/[\p{L}\p{N}]+/gu)
    ?.filter((word) => word.length >= 4) ?? [];
  const titleWords = new Set(words(artwork.title));
  const descriptionWords = words(artwork.description);
  let bestIndex = 0;
  let bestScore = 0;
  sections.forEach((section, index) => {
    const nameWords = words(section.name);
    const contextWords = words(`${section.purpose} ${section.interfaceDescription}`);
    const score = (word: string, candidates: string[], weight: number): number =>
      candidates.some((candidate) =>
        candidate.startsWith(word.slice(0, 5)) || word.startsWith(candidate.slice(0, 5))
      ) ? weight : 0;
    const nameScore = [...titleWords].reduce(
      (sum, word) => sum + score(word, nameWords, 4), 0,
    );
    const contextScore = descriptionWords.reduce(
      (sum, word) => sum + score(word, nameWords, 2) + score(word, contextWords, 1), 0,
    );
    const total = nameScore + contextScore;
    if (total > bestScore) {
      bestScore = total;
      bestIndex = index;
    }
  });
  return bestScore > 0 ? bestIndex : artworkIndex % sections.length;
}

function extractColors(text: string): string[] {
  const seen = new Set<string>();
  for (const match of text.matchAll(/#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{3})\b/g)) {
    const hex = normalizeHex(match[0]);
    if (hex) seen.add(hex);
    if (seen.size >= 8) break;
  }
  return [...seen];
}

function addVisualDirection(c: Ctx): void {
  const { kit, input, fonts } = c;
  topHeading(c, 'visual.title', 'Kierunek wizualny', 'visual', 'Nagłówek kierunku wizualnego', true);
  subheading(c, 'visual.h.system', 'Spójny system wizualny');
  kit.paragraph({
    id: 'designSystem', kind: 'paragraph', text: input.designSystem, style: textStyles.body, label: 'System wizualny', aiTarget: true,
  }, { spaceAfter: 10 });
  const colors = extractColors(kit.effectiveText('designSystem', input.designSystem));
  if (colors.length >= 2) {
    const gap = 8;
    const swatchWidth = Math.min(66, (contentWidth - gap * (colors.length - 1)) / colors.length);
    kit.push({
      type: 'custom', height: 58, spaceBefore: 0, spaceAfter: 12,
      draw: (d, x, y) => {
        colors.forEach((color, index) => drawSwatch(d, fonts, color, color.toUpperCase(), x + index * (swatchWidth + gap), y, swatchWidth, 58));
      },
    });
  }
}

// ---- quality -----------------------------------------------------------------------------------

const reviewerLabels = {
  critic: 'Krytyk projektu', consistency: 'Spójność specyfikacji', scenario: 'Scenariusze użytkownika', technical: 'Audyt techniczny',
} as const;

function addQuality(c: Ctx, quality: BriefDocumentQuality): void {
  const { kit } = c;
  topHeading(c, 'quality.title', 'Kontrola jakości', 'quality', 'Nagłówek kontroli jakości', true);
  const passed = quality.status === 'passed';
  kit.card([{
    id: 'quality.status', kind: 'callout', label: 'Wynik kontroli jakości',
    text: passed ? 'Dokument przeszedł automatyczną kontrolę jakości.' : 'Dokument wymaga weryfikacji przed rozpoczęciem implementacji.',
    style: { ...textStyles.body, bold: true, align: 'left', color: passed ? '#166534' : '#92400e' },
  }], {
    anchor: 'quality.status', marker: { kind: passed ? 'check' : 'warning', color: passed ? palette.green : palette.amber },
    fill: passed ? palette.greenSoft : palette.amberSoft, stroke: passed ? palette.greenLine : palette.amberLine,
    accent: passed ? palette.green : palette.amber, spaceBefore: 2, spaceAfter: 10,
  });
  const reviewers = quality.reviewers ?? [];
  const passedReviews = reviewers.filter((item) => item.status === 'passed').length;
  const tiles: KpiTile[] = [
    { value: String(quality.findings.length), label: 'Ustalenia', tone: quality.findings.length > 0 ? 'primary' : 'success' },
    { value: String(quality.unresolvedRisks.length), label: 'Nierozstrzygnięte ryzyka', tone: quality.unresolvedRisks.length > 0 ? 'warning' : 'success' },
    { value: String(quality.repairs?.length ?? 0), label: 'Poprawione rozdziały', tone: 'secondary' },
    ...(reviewers.length > 0 ? [{ value: `${passedReviews}/${reviewers.length}`, label: 'Recenzje zaliczone', tone: (passedReviews === reviewers.length ? 'success' : 'warning') as ToneName }] : []),
  ];
  kit.push({
    type: 'custom', height: 56, spaceBefore: 0, spaceAfter: 12,
    draw: (d, x, y, width) => drawKpiTiles(d, c.fonts, x, y, width, tiles, 56, 9),
  });
  if (quality.findings.length > 0) {
    subheading(c, 'quality.h.findings', 'Ustalenia');
    quality.findings.forEach((text, index) => {
      kit.card([{ id: `quality.findings.${index}`, kind: 'callout', text, style: leftBody, label: `Ustalenie ${index + 1}` }], {
        anchor: `quality.findings.${index}`, marker: { kind: 'info', color: palette.blue }, fill: palette.blueSoft,
        stroke: palette.blueLine, accent: palette.blue, spaceBefore: 3, spaceAfter: 3,
      });
    });
  }
  if (quality.unresolvedRisks.length > 0) {
    subheading(c, 'quality.h.risks', 'Nierozstrzygnięte ryzyka');
    quality.unresolvedRisks.forEach((text, index) => {
      kit.card([{ id: `quality.risks.${index}`, kind: 'callout', text, style: leftBody, label: `Ryzyko ${index + 1}` }], {
        anchor: `quality.risks.${index}`, marker: { kind: 'warning', color: palette.amber }, fill: palette.amberSoft,
        stroke: palette.amberLine, accent: palette.amber, spaceBefore: 3, spaceAfter: 3,
      });
    });
  }
  if (quality.repairs?.length) {
    subheading(c, 'quality.h.repairs', 'Rozdziały poprawione po kontroli');
    bullets(c, 'quality.repairs', 'Poprawiony rozdział', quality.repairs.map((item) => item.sectionName), 'bullet', palette.blue);
  }
  if (reviewers.length > 0) {
    subheading(c, 'quality.h.reviewers', 'Wyniki recenzji specjalistycznych');
    kit.table({
      id: 'quality.reviewers', label: 'Tabela recenzji',
      caption: { id: 'quality.reviewers.caption', text: 'Wyniki czterech niezależnych recenzji specyfikacji.' },
      columns: [{ header: 'Recenzent', width: 0.38 }, { header: 'Wynik', width: 0.26 }, { header: 'Ustalenia', width: 0.18 }, { header: 'Ryzyka', width: 0.18 }],
      rows: reviewers.map((item): TableCellSpec[] => [
        { text: reviewerLabels[item.role], style: { bold: true, color: palette.ink } },
        { text: item.status === 'passed' ? 'zaliczona' : 'wymaga weryfikacji', style: { bold: true, color: item.status === 'passed' ? '#166534' : '#92400e' } },
        { text: String(item.findings.length) },
        { text: String(item.unresolvedRisks.length) },
      ]),
    });
    if (reviewers.some((item) => item.findings.length > 0 || item.unresolvedRisks.length > 0)) {
      const chart: ChartSpec = {
        id: 'recenzje', kind: 'bar', title: 'Ustalenia i ryzyka według recenzentów',
        caption: 'Liczba zgłoszonych ustaleń i nierozstrzygniętych ryzyk w każdej z recenzji.', unit: '',
        labels: reviewers.map((item) => reviewerLabels[item.role]),
        series: [
          { name: 'Ustalenia', values: reviewers.map((item) => item.findings.length) },
          { name: 'Ryzyka', values: reviewers.map((item) => item.unresolvedRisks.length) },
        ],
        illustrative: false,
      };
      addFigure(c, {
        id: 'quality.chart', label: 'Wykres recenzji', caption: figureCaption(chart.title, chart.caption), framed: false,
      }, () => renderChart(c.render, chart, { width: contentWidth, maxHeight: 280 }));
    }
  }
}

// ---- research ----------------------------------------------------------------------------------

type SourceCardSpec = { badge?: string; title: string; meta?: string; url: string; excerpt?: string; accent: string; fill: string; stroke: string };

function addSourceCard(c: Ctx, spec: SourceCardSpec): void {
  const { doc, fonts } = c;
  const padX = 12;
  const padY = 9;
  const textX = padX + (spec.badge ? 26 : 0);
  const textWidth = contentWidth - textX - padX;
  const titleStyle: TextStyle = { font: 'sans', size: 9.4, bold: true, italic: false, color: palette.ink, align: 'left' };
  const metaStyle: TextStyle = { font: 'sans', size: 8, bold: false, italic: false, color: palette.muted, align: 'left' };
  const urlStyle: TextStyle = { font: 'sans', size: 8, bold: false, italic: false, color: palette.blue, align: 'left' };
  const excerptStyle: TextStyle = { font: 'sans', size: 8.4, bold: false, italic: true, color: palette.body, align: 'left' };
  const title = measureText(doc, fonts, spec.title, titleStyle, textWidth, 12, 2);
  const meta = spec.meta ? measureText(doc, fonts, spec.meta, metaStyle, textWidth, 10.4, 3) : null;
  const excerpt = spec.excerpt ? measureText(doc, fonts, spec.excerpt, excerptStyle, textWidth, 11.2, 8) : null;
  const url = fitLine(doc, fonts, spec.url, urlStyle, textWidth);
  const height = padY * 2 + title.height + (meta ? meta.height + 2 : 0) + 3 + 11 + (excerpt ? excerpt.height + 5 : 0);
  c.kit.push({
    type: 'custom', height, spaceBefore: 0, spaceAfter: 7,
    draw: (d, x, y, width) => {
      d.save().roundedRect(x, y, width, height, 8).lineWidth(0.7).fillAndStroke(spec.fill, spec.stroke).restore();
      d.save().roundedRect(x, y, width, height, 8).clip();
      d.rect(x, y, 3.2, height).fill(spec.accent);
      d.restore();
      if (spec.badge) {
        d.save().circle(x + padX + 8, y + padY + 7, 8.5).fill(tones.primary.fill).restore();
        drawSingleLine(d, fonts, spec.badge, x + padX - 1, y + padY + 1.5, 18, { font: 'sans', size: 7.8, bold: true, italic: false, color: palette.blueDark, align: 'center' }, 11, 'center');
      }
      let cursor = y + padY;
      drawMeasured(d, fonts, title, x + textX, cursor, textWidth, titleStyle, 12);
      cursor += title.height;
      if (meta) {
        cursor += 2;
        drawMeasured(d, fonts, meta, x + textX, cursor, textWidth, metaStyle, 10.4);
        cursor += meta.height;
      }
      cursor += 3;
      drawSingleLine(d, fonts, url, x + textX, cursor, textWidth, urlStyle, 11);
      cursor += 11;
      if (excerpt) drawMeasured(d, fonts, excerpt, x + textX, cursor + 5, textWidth, excerptStyle, 11.2);
      d.link(x, y, width, height, spec.url);
    },
  });
}

function addResearch(c: Ctx): void {
  const { kit, input } = c;
  topHeading(c, 'research.title', 'Research i źródła', 'research', 'Nagłówek researchu i źródeł', true);
  kit.paragraph({
    id: 'research.intro', kind: 'paragraph', label: 'Wstęp do źródeł', style: textStyles.small, lineHeight: 12.4,
    text: 'Poniższe odnośniki pochodzą z cytowań zwróconych przez wyszukiwanie internetowe dla tej specyfikacji.',
  }, { spaceAfter: 8 });
  input.citations.forEach((citation, index) => {
    addSourceCard(c, {
      badge: String(index + 1), title: citation.title, url: citation.url, accent: palette.blue, fill: palette.white, stroke: palette.line,
    });
  });
  const evidence = input.researchEvidence ?? [];
  if (evidence.length > 0) {
    subheading(c, 'research.h.evidence', 'Wykorzystane fragmenty licencjonowanych źródeł');
    kit.paragraph({
      id: 'research.evidence.note', kind: 'paragraph', label: 'Opis fragmentów źródeł', style: textStyles.small, lineHeight: 12.4,
      text: 'Fragmenty poniżej zachowano zgodnie ze zweryfikowaną licencją i podano z wymaganą atrybucją.',
    }, { spaceAfter: 8 });
    for (const source of evidence) {
      addSourceCard(c, {
        title: source.title, meta: source.attribution, url: source.url, excerpt: source.excerpt, accent: palette.teal,
        fill: palette.panel, stroke: palette.line,
      });
    }
  }
}

// ---- entry point -------------------------------------------------------------------------------

function alignedPlan(input: BriefDocumentInput): BriefDocumentPlan['sections'] | null {
  const plan = input.specification?.sections;
  return plan && plan.length === input.sections.length && plan.length > 0 ? plan : null;
}

function buildToc(c: Ctx): TocRow[] {
  const { input, kit } = c;
  const rows: TocRow[] = [
    { kind: 'group', title: 'Wprowadzenie' },
    { kind: 'entry', title: kit.effectiveText('doc.about.title', 'Opis projektu'), dest: 'about' },
    { kind: 'entry', title: kit.effectiveText('doc.overview.title', 'Przegląd projektu'), dest: 'overview' },
    { kind: 'group', title: 'Rozdziały' },
  ];
  input.sections.forEach((section, index) => {
    rows.push({
      kind: 'entry', number: pad2(index + 1), dest: `module-${index + 1}`,
      title: kit.effectiveText(`sections.${index}.name`, section.name),
    });
  });
  rows.push({ kind: 'group', title: 'Załączniki' });
  rows.push({ kind: 'entry', title: kit.effectiveText('visual.title', 'Kierunek wizualny'), dest: 'visual' });
  if (input.quality) rows.push({ kind: 'entry', title: kit.effectiveText('quality.title', 'Kontrola jakości'), dest: 'quality' });
  if (input.citations.length > 0 || (input.researchEvidence?.length ?? 0) > 0) {
    rows.push({ kind: 'entry', title: kit.effectiveText('research.title', 'Research i źródła'), dest: 'research' });
  }
  return rows;
}

export async function renderProjectBriefDocument(input: BriefDocumentInput): Promise<RenderedBriefDocument> {
  const skin = documentSkin(input);
  const holder: { kit?: DocumentKit } = {};
  const safeTitle = input.projectName.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 200)
    || 'Specyfikacja projektu';
  const result = await renderFlow((doc, fonts) => {
    const ui = skinSpecs[skin].ui;
    const kit = new DocumentKit(input.layout, skin === 'clean' ? undefined : {
      color: skinSpecs[skin].dark ? ui.borderStrong : ui.primary,
      dark: ui.dark,
      soft: skinSpecs[skin].dark ? '#f5f3ef' : ui.primarySoft,
      line: ui.border,
      headingFont: skinSpecs[skin].display,
    });
    holder.kit = kit;
    const c: Ctx = {
      doc, fonts, kit, input, render: { doc, fonts, skin },
      images: input.artworks.map((art) => openImageOnce(doc, art.bytes)),
      stats: computeStats(input.sections), planned: alignedPlan(input),
    };
    addCover(c);
    addToc(c, buildToc(c));
    addAbout(c);
    addOverview(c);
    input.sections.forEach((_section, index) => addChapter(c, index));
    addVisualDirection(c);
    if (input.quality) addQuality(c, input.quality);
    if (input.citations.length > 0 || (input.researchEvidence?.length ?? 0) > 0) addResearch(c);
    kit.finish();
    return kit.items;
  }, {
    title: safeTitle, author: 'Copilot Control Center', subject: `Specyfikacja projektu ${safeTitle}`,
    keywords: 'specyfikacja, projekt, dokumentacja', createdAt: input.generatedAt,
    chrome: {
      headerLeft: safeTitle, footerLeft: 'Copilot Control Center · Specyfikacja projektu', coverPages: 1,
      ...(skin === 'clean' ? {} : {
        paperColor: skin === 'parchment' || skin === 'steampunk' ? '#fffaf0' : '#fafbfc',
        accentColor: skinSpecs[skin].ui.primary,
      }),
    },
  });
  const kit = holder.kit!;
  return { pdf: result.pdf, pageCount: result.pageCount, blocks: buildBlockMap(result.laidOut, kit.hidden, kit.warnings) };
}

export async function renderProjectBriefPdfBuffer(input: BriefDocumentInput): Promise<Buffer> {
  return (await renderProjectBriefDocument(input)).pdf;
}
