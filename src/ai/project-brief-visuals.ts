import { chartColors, createPdfFonts, palette, tones, wrapText } from './project-brief-theme.ts';
import type { FontFamily, FontStyle, PdfFonts, ToneName } from './project-brief-theme.ts';
import type { VisualSkin } from './project-brief-profile.ts';
import { skinSpecs } from './project-brief-skins.ts';
import type { SkinSpec, SkinUi } from './project-brief-skins.ts';
import type { ChartSpec, DiagramSpec, MockupElement, MockupSpec } from './project-brief-visual-schemas.ts';

type Doc = PDFKit.PDFDocument;

// skin only restyles interface mock-ups; without it (or with "clean") the original look is rendered.
export type VisualRenderContext = { doc: Doc; fonts: PdfFonts; skin?: VisualSkin };
// width = available width in pt; maxHeight = maximum figure height in pt.
export type VisualBounds = { width: number; maxHeight: number };
export type RenderedVisual = {
  width: number;
  height: number;
  draw(doc: Doc, x: number, y: number): void;
  description: string;
};

type Op = (doc: Doc, fonts: PdfFonts) => void;
type Align = 'left' | 'center' | 'right';
type Pt = { x: number; y: number };
type Rect = { x: number; y: number; w: number; h: number };

// ───────────────────────────── shared primitives ─────────────────────────────

const TAU = Math.PI * 2;
const KAPPA = 0.5523;
const clamp = (value: number, lo: number, hi: number) => (value < lo ? lo : value > hi ? hi : value);
const finite = (value: unknown, fallback = 0): number => (typeof value === 'number' && Number.isFinite(value) ? value : fallback);
const fs = (size: number, bold = false, italic = false, font: FontFamily = 'sans'): FontStyle => ({ font, size, bold, italic });

let strictDraw = false;
// Tests switch this on so that a failing paint operation is reported instead of being skipped.
export function setVisualStrictMode(enabled: boolean): void {
  strictDraw = enabled;
}

function hexRgb(hex: string): [number, number, number] {
  const raw = hex.replace('#', '');
  const value = Number.parseInt(raw.length === 3 ? raw.split('').map((char) => char + char).join('') : raw, 16);
  return [(value >> 16) & 255, (value >> 8) & 255, value & 255];
}

function mix(a: string, b: string, t: number): string {
  const [ar, ag, ab] = hexRgb(a);
  const [br, bg, bb] = hexRgb(b);
  const part = (x: number, y: number) => Math.round(x + (y - x) * t).toString(16).padStart(2, '0');
  return `#${part(ar, br)}${part(ag, bg)}${part(ab, bb)}`;
}

const tint = (color: string, amount: number) => mix(color, '#ffffff', amount);
const shade = (color: string, amount: number) => mix(color, '#0f172a', amount);

function toneOf(name: string): (typeof tones)[ToneName] {
  return (tones as Record<string, (typeof tones)[ToneName]>)[name] ?? tones.neutral;
}

type Paint = { fill?: string; stroke?: string; lw?: number; fo?: number; so?: number; dash?: [number, number]; round?: boolean };

function paint(doc: Doc, style: Paint, build: () => void): void {
  doc.save();
  if (style.fill) doc.fillColor(style.fill, style.fo);
  if (style.stroke) {
    doc.strokeColor(style.stroke, style.so).lineWidth(style.lw ?? 1);
    if (style.round) doc.lineJoin('round').lineCap('round');
  }
  if (style.dash) doc.dash(style.dash[0], { space: style.dash[1] });
  build();
  if (style.fill && style.stroke) doc.fillAndStroke();
  else if (style.fill) doc.fill();
  else if (style.stroke) doc.stroke();
  doc.restore();
}

const rectP = (doc: Doc, x: number, y: number, w: number, h: number, style: Paint) =>
  paint(doc, style, () => doc.rect(x, y, w, h));
const rrect = (doc: Doc, x: number, y: number, w: number, h: number, r: number, style: Paint) => {
  if (w > 0 && h > 0) paint(doc, style, () => doc.roundedRect(x, y, w, h, Math.min(r, w / 2, h / 2)));
};
const circle = (doc: Doc, cx: number, cy: number, r: number, style: Paint) =>
  paint(doc, style, () => doc.circle(cx, cy, Math.max(0.01, r)));
const segment = (doc: Doc, x1: number, y1: number, x2: number, y2: number, color: string, lw = 1, dash?: [number, number], opacity?: number) =>
  paint(doc, { stroke: color, lw, dash, so: opacity, round: true }, () => doc.moveTo(x1, y1).lineTo(x2, y2));
const polygon = (doc: Doc, points: Pt[], style: Paint) => {
  if (points.length > 1) paint(doc, { ...style, round: true }, () => doc.polygon(...points.map((p) => [p.x, p.y] as [number, number])));
};
const polyline = (doc: Doc, points: Pt[], style: Paint) => {
  if (points.length > 1) {
    paint(doc, { ...style, round: true }, () => {
      doc.moveTo(points[0]!.x, points[0]!.y);
      for (const p of points.slice(1)) doc.lineTo(p.x, p.y);
    });
  }
};

// Rectangle with an individual radius per corner (top-left, top-right, bottom-right, bottom-left).
function cornerRect(doc: Doc, x: number, y: number, w: number, h: number, radii: [number, number, number, number], style: Paint): void {
  if (w <= 0 || h <= 0) return;
  const limit = Math.min(w, h) / 2;
  const [tl, tr, br, bl] = radii.map((r) => Math.min(r, limit)) as [number, number, number, number];
  const k = 1 - KAPPA;
  paint(doc, style, () => {
    doc.moveTo(x + tl, y).lineTo(x + w - tr, y);
    if (tr) doc.bezierCurveTo(x + w - tr * k, y, x + w, y + tr * k, x + w, y + tr);
    doc.lineTo(x + w, y + h - br);
    if (br) doc.bezierCurveTo(x + w, y + h - br * k, x + w - br * k, y + h, x + w - br, y + h);
    doc.lineTo(x + bl, y + h);
    if (bl) doc.bezierCurveTo(x + bl * k, y + h, x, y + h - bl * k, x, y + h - bl);
    doc.lineTo(x, y + tl);
    if (tl) doc.bezierCurveTo(x, y + tl * k, x + tl * k, y, x + tl, y);
    doc.closePath();
  });
}

// Appends a circular arc (angles in radians, clockwise on screen) to the current path; the caller positions the pen first.
function arcTo(doc: Doc, cx: number, cy: number, r: number, from: number, to: number): void {
  const sweep = to - from;
  const parts = Math.max(1, Math.ceil(Math.abs(sweep) / (Math.PI / 2)));
  const step = sweep / parts;
  const k = (4 / 3) * Math.tan(step / 4);
  for (let i = 0; i < parts; i += 1) {
    const a = from + step * i;
    const b = a + step;
    doc.bezierCurveTo(
      cx + r * (Math.cos(a) - k * Math.sin(a)), cy + r * (Math.sin(a) + k * Math.cos(a)),
      cx + r * (Math.cos(b) + k * Math.sin(b)), cy + r * (Math.sin(b) - k * Math.cos(b)),
      cx + r * Math.cos(b), cy + r * Math.sin(b),
    );
  }
}

// Polyline whose corners are replaced by smooth fillets.
function roundedPath(doc: Doc, points: Pt[], radius: number): void {
  const first = points[0];
  if (!first) return;
  doc.moveTo(first.x, first.y);
  for (let i = 1; i < points.length - 1; i += 1) {
    const prev = points[i - 1]!;
    const cur = points[i]!;
    const next = points[i + 1]!;
    const d1 = Math.hypot(cur.x - prev.x, cur.y - prev.y);
    const d2 = Math.hypot(next.x - cur.x, next.y - cur.y);
    const r = Math.min(radius, d1 / 2, d2 / 2);
    const straight = Math.abs((cur.x - prev.x) * (next.y - cur.y) - (cur.y - prev.y) * (next.x - cur.x)) < 1e-6;
    if (r < 0.5 || straight) {
      doc.lineTo(cur.x, cur.y);
      continue;
    }
    const ax = cur.x + ((prev.x - cur.x) / d1) * r;
    const ay = cur.y + ((prev.y - cur.y) / d1) * r;
    const bx = cur.x + ((next.x - cur.x) / d2) * r;
    const by = cur.y + ((next.y - cur.y) / d2) * r;
    doc.lineTo(ax, ay);
    doc.bezierCurveTo(ax + (cur.x - ax) * KAPPA, ay + (cur.y - ay) * KAPPA, bx + (cur.x - bx) * KAPPA, by + (cur.y - by) * KAPPA, bx, by);
  }
  const last = points[points.length - 1]!;
  if (points.length > 1) doc.lineTo(last.x, last.y);
}

function arrowHead(doc: Doc, tipX: number, tipY: number, angle: number, color: string, size = 6.4, opacity?: number): void {
  const ca = Math.cos(angle);
  const sa = Math.sin(angle);
  const bx = tipX - ca * size;
  const by = tipY - sa * size;
  const half = size * 0.46;
  paint(doc, { fill: color, fo: opacity, stroke: color, so: opacity, lw: 0.5, round: true }, () =>
    doc.polygon([tipX, tipY], [bx - sa * half, by + ca * half], [bx + sa * half, by - ca * half]));
}

// Soft drop shadow built from a few translucent offset rectangles.
function shadow(doc: Doc, x: number, y: number, w: number, h: number, r: number, strength = 1, color = '#0f172a'): void {
  doc.save();
  const layers: [number, number, number][] = [[0, 1, 0.05], [0.9, 1.7, 0.035], [1.9, 2.8, 0.022]];
  for (const [grow, dy, opacity] of layers) {
    doc.fillColor(color, opacity * strength);
    doc.roundedRect(x - grow, y + dy - grow * 0.5, w + grow * 2, h + grow * 2, Math.min(r + grow, (w + grow * 2) / 2, (h + grow * 2) / 2)).fill();
  }
  doc.restore();
}

function drawText(
  doc: Doc, fonts: PdfFonts, text: string, x: number, cy: number, style: FontStyle, color: string,
  align: Align = 'left', opacity?: number,
): void {
  if (!text) return;
  fonts.use(doc, style);
  let left = x;
  if (align !== 'left') {
    const width = doc.widthOfString(text);
    left = align === 'center' ? x - width / 2 : x - width;
  }
  const font = (doc as unknown as { _font?: { ascender?: number; capHeight?: number } })._font;
  const ascender = font?.ascender || 905;
  const cap = font?.capHeight || 688;
  doc.save();
  doc.fillColor(color, opacity);
  doc.text(text, left, cy - ((ascender - cap / 2) * style.size) / 1000, { lineBreak: false });
  doc.restore();
}

// Text rotated around its anchor (the end of the string sits on the anchor).
function drawRotatedText(
  doc: Doc, fonts: PdfFonts, text: string, ax: number, ay: number, degrees: number, style: FontStyle, color: string,
  align: Align = 'right',
): void {
  doc.save();
  doc.translate(ax, ay);
  doc.rotate(degrees);
  drawText(doc, fonts, text, 0, 0, style, color, align);
  doc.restore();
}

function clipRounded(doc: Doc, x: number, y: number, w: number, h: number, r: number): void {
  doc.roundedRect(x, y, w, h, Math.min(r, w / 2, h / 2)).clip();
}

// ───────────────────────────── text measurement ─────────────────────────────

type Measure = {
  clean(text: string, style: FontStyle): string;
  raw(text: string, style: FontStyle): string;
  width(text: string, style: FontStyle): number;
  fit(text: string, style: FontStyle, maxWidth: number): string;
  wrap(text: string, style: FontStyle, maxWidth: number, maxLines?: number): string[];
  shrink(text: string, style: FontStyle, maxWidth: number, maxLines: number, minSize: number): { lines: string[]; style: FontStyle };
};

type MeasureCaches = { widths: Map<string, number>; wraps: Map<string, string[]> };

// Text metrics are deterministic per measuring document, so figures laid out one after another share one cache.
const measureCaches = new WeakMap<Doc, MeasureCaches>();
const MAX_CACHED_ENTRIES = 60_000;

function cachesFor(doc: Doc): MeasureCaches {
  let caches = measureCaches.get(doc);
  if (!caches) {
    caches = { widths: new Map(), wraps: new Map() };
    measureCaches.set(doc, caches);
  }
  if (caches.widths.size > MAX_CACHED_ENTRIES) caches.widths.clear();
  if (caches.wraps.size > MAX_CACHED_ENTRIES) caches.wraps.clear();
  return caches;
}

function createMeasure(ctx: VisualRenderContext): Measure {
  const { doc, fonts } = ctx;
  const { widths: cache, wraps } = cachesFor(doc);
  const key = (style: FontStyle) => `${style.font}${style.bold ? 'b' : ''}${style.italic ? 'i' : ''}${style.size}`;
  const clean = (text: string, style: FontStyle) =>
    fonts.clean(doc, String(text ?? ''), style).replace(/[\s\u00a0]+/g, ' ').trim();
  const raw = (text: string, style: FontStyle) => fonts.clean(doc, String(text ?? ''), style).replace(/\t/g, '  ').replace(/\r/g, '');
  const width = (text: string, style: FontStyle) => {
    const id = `${key(style)}|${text}`;
    let value = cache.get(id);
    if (value === undefined) {
      fonts.use(doc, style);
      value = doc.widthOfString(text);
      cache.set(id, value);
    }
    return value;
  };
  const wrapLines = (text: string, style: FontStyle, max: number): string[] => {
    const id = `${key(style)}|${max}|${text}`;
    let lines = wraps.get(id);
    if (!lines) {
      lines = wrapText(doc, fonts, text, style, Math.max(1, max)).map((line) => line.text);
      wraps.set(id, lines);
    }
    return [...lines];
  };
  const fit = (text: string, style: FontStyle, max: number): string => {
    if (max <= 0) return '';
    if (width(text, style) <= max) return text;
    const ellipsis = fonts.clean(doc, '…', style);
    const chars = Array.from(text);
    let lo = 0;
    let hi = chars.length - 1;
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1;
      if (width(chars.slice(0, mid).join('').trimEnd() + ellipsis, style) <= max) lo = mid;
      else hi = mid - 1;
    }
    if (lo > 0) return chars.slice(0, lo).join('').trimEnd() + ellipsis;
    return width(ellipsis, style) <= max ? ellipsis : '';
  };
  const wrap = (text: string, style: FontStyle, max: number, maxLines = 99): string[] => {
    const lines = wrapLines(text, style, max);
    if (lines.length <= maxLines) return lines;
    const head = lines.slice(0, maxLines - 1);
    head.push(fit(lines.slice(maxLines - 1).join(' '), style, max));
    return head;
  };
  const shrink = (text: string, style: FontStyle, max: number, maxLines: number, minSize: number) => {
    const words = text.split(' ');
    for (let size = style.size; size >= minSize - 0.01; size -= 0.5) {
      const current = { ...style, size };
      const lines = wrapLines(text, current, max);
      const wordsFit = words.every((word) => width(word, current) <= max);
      if (lines.length <= maxLines && wordsFit) return { lines, style: current };
    }
    const smallest = { ...style, size: minSize };
    return { lines: wrap(text, smallest, max, maxLines), style: smallest };
  };
  return { clean, raw, width, fit, wrap, shrink };
}

// PdfFonts registers fonts once per instance, so a document other than the measuring one needs a registry of its own.
const documentFonts = new WeakMap<Doc, PdfFonts>();

function fontsFor(ctx: VisualRenderContext, doc: Doc): PdfFonts {
  if (doc === ctx.doc) return ctx.fonts;
  let fonts = documentFonts.get(doc);
  if (!fonts) {
    fonts = createPdfFonts();
    documentFonts.set(doc, fonts);
  }
  return fonts;
}

function makeVisual(ctx: VisualRenderContext, width: number, height: number, scale: number, ops: Op[], description: string): RenderedVisual {
  return {
    width,
    height,
    description,
    draw(doc, x, y) {
      const fonts = fontsFor(ctx, doc);
      const textX = doc.x;
      const textY = doc.y;
      doc.save();
      doc.translate(x, y);
      if (scale !== 1) doc.scale(scale);
      for (const op of ops) {
        doc.save();
        try {
          op(doc, fonts);
        } catch (error) {
          if (strictDraw) throw error;
        } finally {
          doc.restore();
        }
      }
      doc.restore();
      doc.x = textX;
      doc.y = textY;
    },
  };
}

function boundsOf(bounds: VisualBounds): { W: number; maxH: number } {
  return { W: Math.max(40, finite(bounds.width, 485)), maxH: Math.max(30, finite(bounds.maxHeight, 330)) };
}

function placeholderVisual(ctx: VisualRenderContext, bounds: VisualBounds, message: string, description: string): RenderedVisual {
  const { W, maxH } = boundsOf(bounds);
  const m = createMeasure(ctx);
  const style = fs(8.5);
  const text = m.fit(m.clean(message, style), style, W - 24);
  const width = Math.min(W, Math.max(120, m.width(text, style) + 40));
  const height = Math.min(maxH, 46);
  const ops: Op[] = [
    (doc) => rrect(doc, 0.5, 0.5, width - 1, height - 1, 8, { fill: palette.panel, stroke: palette.line, lw: 1, dash: [3, 3] }),
    (doc, fonts) => drawText(doc, fonts, text, width / 2, height / 2, style, palette.muted, 'center'),
  ];
  return makeVisual(ctx, width, height, 1, ops, description);
}

// A renderer must never throw for malformed specs; unexpected failures degrade to a placeholder.
function guarded(ctx: VisualRenderContext, bounds: VisualBounds, description: string, build: () => RenderedVisual): RenderedVisual {
  try {
    const visual = build();
    const { W, maxH } = boundsOf(bounds);
    if (visual.width > 0 && visual.height > 0 && visual.width <= W + 0.01 && visual.height <= maxH + 0.01) return visual;
  } catch (error) {
    if (strictDraw) throw error;
  }
  return placeholderVisual(ctx, bounds, 'Nie udało się narysować tego elementu graficznego', description);
}

const cleanTitle = (title: unknown, fallback: string) =>
  (typeof title === 'string' ? title.replace(/\s+/g, ' ').trim() : '') || fallback;

// ───────────────────────────── number formatting ─────────────────────────────

function groupDigits(integer: string): string {
  return integer.replace(/\B(?=(\d{3})+(?!\d))/g, ' ');
}

function formatFixed(value: number, decimals: number): string {
  const text = Math.abs(value).toFixed(clamp(decimals, 0, 6));
  const [integer = '0', fraction] = text.split('.');
  const sign = value < 0 && Number(text) !== 0 ? '−' : '';
  return `${sign}${groupDigits(integer)}${fraction ? `,${fraction}` : ''}`;
}

// Very small magnitudes would collapse to "0" in fixed notation, so they use a compact "2,5e−9" form.
function formatScientific(value: number): string {
  if (!Number.isFinite(value) || value === 0) return '0';
  const [mantissa = '0', exponent = '0'] = value.toExponential(1).split('e');
  const digits = mantissa.replace(/\.0$/, '').replace('.', ',').replace('-', '−');
  return `${digits}e${exponent.replace('+', '').replace('-', '−')}`;
}

function formatValue(value: number, maxDecimals = 2): string {
  if (!Number.isFinite(value)) return '0';
  const abs = Math.abs(value);
  if (abs >= 1e12) return `${formatValue(value / 1e12, 1)} bln`;
  if (abs >= 1e9) return `${formatValue(value / 1e9, 1)} mld`;
  if (abs >= 1e6) return `${formatValue(value / 1e6, 1)} mln`;
  if (maxDecimals > 0 && abs > 0 && abs < 1e-4) return formatScientific(value);
  let decimals = abs >= 1000 ? 0 : abs >= 100 ? Math.min(maxDecimals, 1) : maxDecimals;
  // Keep two significant digits for fractions such as 0,0123.
  if (maxDecimals > 0 && abs > 0 && abs < 1) decimals = Math.max(decimals, Math.min(4, 1 - Math.floor(Math.log10(abs))));
  const text = formatFixed(value, decimals);
  return text.includes(',') ? text.replace(/,?0+$/, '') : text;
}

type Scale = { min: number; max: number; step: number; ticks: number[]; decimals: number };

const cleanFloat = (value: number) => Number(value.toPrecision(12));

function niceNumber(range: number, round: boolean): number {
  const exponent = Math.floor(Math.log10(range));
  const fraction = range / 10 ** exponent;
  const nice = round ? (fraction < 1.5 ? 1 : fraction < 3 ? 2 : fraction < 7 ? 5 : 10) : fraction <= 1 ? 1 : fraction <= 2 ? 2 : fraction <= 5 ? 5 : 10;
  return nice * 10 ** exponent;
}

function niceScale(lo: number, hi: number, tickCount = 5): Scale {
  let min = finite(lo);
  let max = finite(hi);
  if (!(max > min)) max = min === 0 ? 4 : min + Math.abs(min) * 0.5;
  const step = niceNumber(niceNumber(max - min, false) / Math.max(1, tickCount - 1), true);
  if (!(step > 0) || !Number.isFinite(step)) return niceScale(0, 4, tickCount);
  min = cleanFloat(Math.floor(min / step + 1e-9) * step);
  max = cleanFloat(Math.ceil(max / step - 1e-9) * step);
  const decimals = Math.max(0, Math.min(8, -Math.floor(Math.log10(step) + 1e-9)));
  const ticks: number[] = [];
  const count = Math.min(40, Math.round((max - min) / step));
  for (let i = 0; i <= count; i += 1) ticks.push(cleanFloat(min + i * step));
  return { min, max, step, ticks, decimals };
}

function tickLabel(value: number, scale: Scale): string {
  if (Math.abs(value) >= 1e6) return formatValue(value, 1);
  return scale.decimals > 4 ? formatScientific(value) : formatFixed(value, scale.decimals);
}

// ───────────────────────────── charts ─────────────────────────────

type Series = { name: string; values: number[]; color: string };
type ChartData = { kind: ChartSpec['kind']; labels: string[]; series: Series[]; unit: string; illustrative: boolean; colors: readonly string[] };
// `deficit` is the extra height (in pt) a chart would have needed to honour its minimum plot size.
type ChartEnv = { m: Measure; W: number; H: number; ops: Op[]; data: ChartData; deficit: number };
type Plot = { x: number; y: number; w: number; h: number };

const AXIS = fs(7.5);
const AXIS_BOLD = fs(7.5, true);
const PAD = 14;
const GRID = '#e6ebf2';

const chartKindNames: Record<string, string> = {
  bar: 'Wykres słupkowy', hbar: 'Wykres słupkowy poziomy', line: 'Wykres liniowy', pie: 'Wykres kołowy',
  donut: 'Wykres pierścieniowy', radar: 'Wykres radarowy', stacked: 'Wykres słupkowy skumulowany', gantt: 'Harmonogram (wykres Gantta)',
};

function normalizeChart(spec: ChartSpec, m: Measure, colors: readonly string[] = chartColors): ChartData {
  const kinds = Object.keys(chartKindNames);
  const kind = (kinds.includes(spec?.kind) ? spec.kind : 'bar') as ChartSpec['kind'];
  const rawSeries = (Array.isArray(spec?.series) ? spec.series : []).slice(0, 8);
  const rawLabels = (Array.isArray(spec?.labels) ? spec.labels : []).slice(0, 60);
  const count = Math.max(rawLabels.length, ...rawSeries.map((series) => (Array.isArray(series?.values) ? series.values.length : 0)), 0);
  const labels = Array.from({ length: Math.min(count, 60) }, (_, i) => m.clean(String(rawLabels[i] ?? ''), AXIS) || String(i + 1));
  const series = rawSeries.map((item, index) => ({
    name: m.clean(String(item?.name ?? ''), AXIS) || `Seria ${index + 1}`,
    color: colors[index % colors.length]!,
    values: labels.map((_, i) => {
      const value = clamp(finite(item?.values?.[i]), -1e15, 1e15);
      return Math.abs(value) < 1e-100 ? 0 : value;
    }),
  }));
  return { kind, labels, series, unit: m.clean(String(spec?.unit ?? ''), AXIS), illustrative: Boolean(spec?.illustrative), colors };
}

const withUnit = (text: string, unit: string) =>
  !unit ? text : unit === '%' ? `${text}%` : unit.length <= 3 ? `${text} ${unit}` : text;

type LegendItem = { name: string; color: string; extra?: string };

function legendRows(m: Measure, items: LegendItem[], maxWidth: number): { rows: { item: LegendItem; x: number; text: string }[][]; width: number } {
  const style = fs(7.5);
  const rows: { item: LegendItem; x: number; text: string }[][] = [];
  let current: { item: LegendItem; x: number; text: string }[] = [];
  let cursor = 0;
  let widest = 0;
  for (const item of items) {
    const text = m.fit(item.name, style, Math.max(30, maxWidth - 16));
    const width = 12 + m.width(text, style);
    if (current.length > 0 && cursor + width > maxWidth) {
      rows.push(current);
      current = [];
      cursor = 0;
    }
    current.push({ item, x: cursor, text });
    cursor += width + 12;
    widest = Math.max(widest, cursor - 12);
  }
  if (current.length) rows.push(current);
  return { rows, width: widest };
}

// Draws the unit caption and the legend above the plot; returns the height it uses.
function addChartHeader(env: ChartEnv, left: number, right: number, top: number, showLegend: boolean): number {
  const { m, data } = env;
  const unit = data.unit ? m.fit(data.unit, fs(7.5, false, true), (right - left) * 0.4) : '';
  const unitWidth = unit ? m.width(unit, fs(7.5, false, true)) : 0;
  const items = showLegend ? data.series.map((series) => ({ name: series.name, color: series.color })) : [];
  const legend = legendRows(m, items, Math.max(40, right - left - (unit && items.length ? unitWidth + 14 : 0)));
  const rowCount = Math.max(legend.rows.length, unit ? 1 : 0);
  if (rowCount === 0) return 0;
  env.ops.push((doc, fonts) => {
    legend.rows.forEach((row, index) => {
      const cy = top + 6 + index * 14;
      for (const entry of row) {
        rrect(doc, left + entry.x, cy - 3.5, 7, 7, 2, { fill: entry.item.color });
        drawText(doc, fonts, entry.text, left + entry.x + 11, cy, AXIS, palette.body);
      }
    });
    if (unit) {
      if (items.length) drawText(doc, fonts, unit, right, top + 6, fs(7.5, false, true), palette.muted, 'right');
      else drawText(doc, fonts, unit, left, top + 6, fs(7.5, false, true), palette.muted);
    }
  });
  return rowCount * 14 + 6;
}

type CategoryLabels = { mode: 'flat' | 'rotated'; lines: string[][]; style: FontStyle; height: number };

const ROTATION = 40;
const ROTATION_COS = Math.cos((ROTATION * Math.PI) / 180);

function layoutCategoryLabels(m: Measure, labels: string[], slot: number, plotLeft: number): CategoryLabels {
  const flat = (size: number): CategoryLabels & { complete: boolean } => {
    const style = fs(size);
    const lines = labels.map((label) => m.wrap(label, style, Math.max(8, slot - 5), 2));
    const wordsFit = labels.every((label) => label.split(' ').every((word) => m.width(word, style) <= slot - 5));
    const complete = wordsFit && labels.every((label, i) => lines[i]!.length <= 2 && !lines[i]!.some((line) => line.endsWith('…') && !label.includes('…')));
    return { mode: 'flat', lines, style, complete, height: Math.max(...lines.map((l) => l.length), 1) * (size + 2.5) + 8 };
  };
  if (slot >= 20) {
    const normal = flat(7.5);
    if (normal.complete) return normal;
    const small = flat(7);
    if (small.complete || slot >= 56) return small;
  }
  const style = fs(7);
  // A rotated label grows to the left of its anchor, so the first ones must not cross the chart edge.
  const cut = labels.map((label, i) => {
    const anchor = plotLeft + slot * (i + 0.5) + 3;
    return [m.fit(label, style, clamp((anchor - 8) / ROTATION_COS, 24, 86))];
  });
  const widest = Math.max(...cut.map((l) => m.width(l[0] ?? '', style)), 0);
  return { mode: 'rotated', lines: cut, style, height: widest * 0.66 + 12 };
}

function drawCategoryLabels(doc: Doc, fonts: PdfFonts, layout: CategoryLabels, centers: number[], y: number): void {
  layout.lines.forEach((lines, i) => {
    const cx = centers[i]!;
    if (layout.mode === 'flat') {
      lines.forEach((line, row) => drawText(doc, fonts, line, cx, y + 8 + row * (layout.style.size + 2.5), layout.style, palette.muted, 'center'));
    } else {
      drawRotatedText(doc, fonts, lines[0] ?? '', cx + 3, y + 6, -ROTATION, layout.style, palette.muted, 'right');
    }
  });
}

type CartesianLayout = { plot: Plot; scale: Scale; yOf(value: number): number; labels: CategoryLabels; slot: number };

function layoutCartesian(env: ChartEnv, lo: number, hi: number, showLegend: boolean): CartesianLayout {
  const { m, data, W, H } = env;
  const scale = niceScale(lo, hi, H < 200 ? 4 : 5);
  const tickWidth = Math.max(...scale.ticks.map((tick) => m.width(tickLabel(tick, scale), AXIS)), 8);
  const left = PAD + tickWidth + 8;
  const right = W - PAD - 4;
  const top = PAD - 2 + addChartHeader(env, PAD, W - PAD, PAD - 4, showLegend);
  const slot = (right - left) / Math.max(1, data.labels.length);
  const labels = layoutCategoryLabels(m, data.labels, slot, left);
  const footer = data.illustrative ? 12 : 0;
  const bottom = H - PAD + 2 - labels.height - footer;
  env.deficit = Math.max(env.deficit, 38 - (bottom - top));
  const plot = { x: left, y: top + 8, w: Math.max(20, right - left), h: Math.max(30, bottom - top - 8) };
  const yOf = (value: number) => plot.y + plot.h - ((value - scale.min) / (scale.max - scale.min)) * plot.h;
  env.ops.push((doc, fonts) => {
    for (const tick of scale.ticks) {
      const y = yOf(tick);
      segment(doc, plot.x, y, plot.x + plot.w, y, tick === 0 && scale.min < 0 ? palette.lineStrong : GRID, tick === 0 ? 0.9 : 0.6);
      drawText(doc, fonts, tickLabel(tick, scale), plot.x - 6, y, AXIS, palette.muted, 'right');
    }
    if (scale.min >= 0) segment(doc, plot.x, plot.y + plot.h, plot.x + plot.w, plot.y + plot.h, palette.lineStrong, 0.9);
  });
  return { plot, scale, yOf, labels, slot };
}

function addIllustrativeNote(env: ChartEnv): void {
  if (!env.data.illustrative) return;
  const { W, H } = env;
  env.ops.push((doc, fonts) => drawText(doc, fonts, 'Dane ilustracyjne', W - PAD, H - 10, fs(7.5, false, true), palette.faint, 'right'));
}

function drawVerticalBars(env: ChartEnv, stacked: boolean): void {
  const { m, data } = env;
  const k = data.series.length;
  const n = data.labels.length;
  let lo = 0;
  let hi = 0;
  const totals: number[] = [];
  for (let i = 0; i < n; i += 1) {
    const values = data.series.map((series) => series.values[i] ?? 0);
    if (stacked) {
      const sum = values.reduce((acc, value) => acc + Math.max(0, value), 0);
      totals.push(sum);
      hi = Math.max(hi, sum);
    } else {
      for (const value of values) {
        hi = Math.max(hi, value);
        lo = Math.min(lo, value);
      }
    }
  }
  const layout = layoutCartesian(env, lo, hi, k > 1);
  const { plot, yOf, slot, scale } = layout;
  const centers = data.labels.map((_, i) => plot.x + slot * (i + 0.5));
  const barWidth = stacked ? Math.min(slot * 0.58, 46) : Math.min((slot * 0.76 - (k - 1) * 2) / k, k === 1 ? 44 : 30);
  const valueStyle = fs(7.5, true);
  const valueText = (value: number) => withUnit(formatValue(value, stacked ? 1 : 2), data.unit);
  // Value labels appear above every bar or above none, and never wider than the room the neighbouring bars leave.
  const widestValue = Math.max(...(stacked ? totals : data.series.flatMap((series) => series.values)).map((value) => m.width(valueText(value), valueStyle)), 0);
  const valueRoom = stacked || k === 1 ? Math.min(slot - 4, barWidth + slot * 0.48) : barWidth - 0.5;
  const showValues = widestValue <= valueRoom;
  const zero = yOf(Math.max(scale.min, 0));
  env.ops.push((doc, fonts) => {
    drawCategoryLabels(doc, fonts, layout.labels, centers, plot.y + plot.h);
    for (let i = 0; i < n; i += 1) {
      if (stacked) {
        let base = zero;
        const visible = data.series.map((series, s) => ({ s, value: Math.max(0, series.values[i] ?? 0) })).filter((entry) => entry.value > 0);
        visible.forEach((entry, order) => {
          const height = (entry.value / (scale.max - scale.min)) * plot.h;
          const top = base - height;
          const isTop = order === visible.length - 1;
          const color = data.series[entry.s]!.color;
          cornerRect(doc, centers[i]! - barWidth / 2, top, barWidth, Math.max(0, height - (isTop ? 0 : 0.8)), isTop ? [4, 4, 0, 0] : [0, 0, 0, 0], { fill: color });
          const label = formatValue(entry.value, 1);
          if (height >= 11 && m.width(label, fs(7, true)) <= barWidth - 4) drawText(doc, fonts, label, centers[i]!, top + height / 2, fs(7, true), palette.white, 'center');
          base = top;
        });
        if (visible.length && showValues) drawText(doc, fonts, valueText(totals[i]!), centers[i]!, base - 7, valueStyle, palette.ink, 'center');
      } else {
        data.series.forEach((series, s) => {
          const value = series.values[i] ?? 0;
          const x = centers[i]! - (k * barWidth + (k - 1) * 2) / 2 + s * (barWidth + 2);
          const y = yOf(value);
          const height = Math.abs(y - zero);
          const radii: [number, number, number, number] = value >= 0 ? [4, 4, 0, 0] : [0, 0, 4, 4];
          if (height < 0.4) rectP(doc, x, zero - 0.5, barWidth, 1, { fill: series.color, fo: 0.5 });
          else cornerRect(doc, x, Math.min(y, zero), barWidth, height, radii, { fill: series.color });
          if (showValues) drawText(doc, fonts, valueText(value), x + barWidth / 2, value >= 0 ? y - 7 : y + 8, valueStyle, palette.ink, 'center');
        });
      }
    }
  });
}

function drawHorizontalBars(env: ChartEnv): void {
  const { m, data, W, H } = env;
  const k = data.series.length;
  const n = data.labels.length;
  let lo = 0;
  let hi = 0;
  for (const series of data.series) for (const value of series.values) {
    hi = Math.max(hi, value);
    lo = Math.min(lo, value);
  }
  const scale = niceScale(lo, hi, 5);
  const labelStyle = fs(8);
  const labelWidth = Math.min(W * 0.36, Math.max(...data.labels.map((label) => m.width(label, labelStyle)), 20) + 4);
  const left = PAD + labelWidth + 8;
  const right = W - PAD - 10;
  const top = PAD - 2 + addChartHeader(env, PAD, W - PAD, PAD - 4, k > 1);
  const footer = 16 + (data.illustrative ? 12 : 0);
  const room = H - PAD - footer - top - 2;
  env.deficit = Math.max(env.deficit, 30 - room);
  const plot: Plot = { x: left, y: top + 2, w: Math.max(20, right - left), h: Math.max(30, room) };
  const xOf = (value: number) => plot.x + ((value - scale.min) / (scale.max - scale.min)) * plot.w;
  const rowH = plot.h / Math.max(1, n);
  const barH = Math.min((rowH * 0.74 - (k - 1) * 2) / k, k === 1 ? 20 : 14);
  const valueStyle = fs(7.5, true);
  const rows = data.labels.map((label) => m.wrap(label, labelStyle, labelWidth, rowH >= 22 ? 2 : 1));
  env.ops.push((doc, fonts) => {
    for (const tick of scale.ticks) {
      const x = xOf(tick);
      segment(doc, x, plot.y, x, plot.y + plot.h, tick === 0 ? palette.lineStrong : GRID, tick === 0 ? 0.9 : 0.6);
      drawText(doc, fonts, tickLabel(tick, scale), x, plot.y + plot.h + 9, AXIS, palette.muted, 'center');
    }
    for (let i = 0; i < n; i += 1) {
      const cy = plot.y + rowH * (i + 0.5);
      const lines = rows[i]!;
      lines.forEach((line, row) => drawText(doc, fonts, line, plot.x - 8, cy + (row - (lines.length - 1) / 2) * 9.5, labelStyle, palette.body, 'right'));
      data.series.forEach((series, s) => {
        const value = series.values[i] ?? 0;
        const y = cy - (k * barH + (k - 1) * 2) / 2 + s * (barH + 2);
        const x0 = xOf(Math.max(scale.min, 0));
        const x1 = xOf(value);
        const radii: [number, number, number, number] = value >= 0 ? [0, 4, 4, 0] : [4, 0, 0, 4];
        if (Math.abs(x1 - x0) < 0.4) rectP(doc, x0 - 0.5, y, 1, barH, { fill: series.color, fo: 0.5 });
        else cornerRect(doc, Math.min(x0, x1), y, Math.abs(x1 - x0), barH, radii, { fill: series.color });
        const label = withUnit(formatValue(value), data.unit);
        const labelW = m.width(label, valueStyle);
        const fitsOutside = value >= 0 ? x1 + 4 + labelW <= plot.x + plot.w + 8 : x1 - 4 - labelW >= plot.x - 4;
        if (fitsOutside) drawText(doc, fonts, label, value >= 0 ? x1 + 4 : x1 - 4, y + barH / 2, valueStyle, palette.ink, value >= 0 ? 'left' : 'right');
        else if (Math.abs(x1 - x0) > labelW + 8) drawText(doc, fonts, label, value >= 0 ? x1 - 4 : x1 + 4, y + barH / 2, valueStyle, palette.white, value >= 0 ? 'right' : 'left');
      });
    }
  });
}

function drawLines(env: ChartEnv): void {
  const { m, data } = env;
  const n = data.labels.length;
  const all = data.series.flatMap((series) => series.values);
  let lo = Math.min(0, ...all);
  const hi = Math.max(0, ...all);
  if (lo >= 0 && n > 1 && Math.min(...all) > hi * 0.55 && hi > 0) lo = Math.min(...all) - (hi - Math.min(...all)) * 0.35;
  const layout = layoutCartesian(env, lo, hi, data.series.length > 1);
  const { plot, yOf, slot } = layout;
  const xs = data.labels.map((_, i) => plot.x + slot * (i + 0.5));
  const single = data.series.length === 1;
  const baseline = plot.y + plot.h;
  const dots = n <= 30;
  const valueStyle = fs(7.5, true);
  env.ops.push((doc, fonts) => {
    drawCategoryLabels(doc, fonts, layout.labels, xs, plot.y + plot.h);
    data.series.forEach((series) => {
      const pts = xs.map((x, i) => ({ x, y: yOf(series.values[i] ?? 0) }));
      if (single && pts.length > 1) {
        doc.save();
        const gradient = doc.linearGradient(0, plot.y, 0, baseline);
        gradient.stop(0, series.color, 0.26).stop(1, series.color, 0.02);
        doc.moveTo(pts[0]!.x, baseline);
        for (const p of pts) doc.lineTo(p.x, p.y);
        doc.lineTo(pts[pts.length - 1]!.x, baseline).closePath().fill(gradient);
        doc.restore();
      }
      polyline(doc, pts, { stroke: series.color, lw: 1.8 });
      if (dots) for (const p of pts) circle(doc, p.x, p.y, 2.6, { fill: palette.white, stroke: series.color, lw: 1.6 });
      if (single && n <= 14) {
        pts.forEach((p, i) => {
          const label = withUnit(formatValue(series.values[i] ?? 0), data.unit);
          const labelW = m.width(label, valueStyle);
          if (labelW > slot + 8) return;
          rrect(doc, p.x - labelW / 2 - 2.5, p.y - 15, labelW + 5, 11, 3, { fill: palette.white, fo: 0.85 });
          drawText(doc, fonts, label, p.x, p.y - 9.5, valueStyle, palette.ink, 'center');
        });
      }
    });
  });
}

type PieLayout = { cx: number; cy: number; radius: number; legendX: number; legendW: number; legendTop: number; rowH: number };

const PIE_STACK_ROW = 14.5;
// Half-width figures stack the pie legend underneath and use a taller aspect ratio.
const NARROW_CHART_W = 330;

// Wide figures put the legend beside the pie; narrow (half-width) ones stack it underneath.
function layoutPie(env: ChartEnv): PieLayout {
  const { data, W, H } = env;
  const rows = Math.max(1, data.labels.length);
  const footer = data.illustrative ? 12 : 0;
  if (W >= NARROW_CHART_W) {
    // The legend keeps at least 150pt, whatever the pie radius.
    const radius = Math.max(20, Math.min((H - 2 * PAD) / 2, W * 0.24, (W - 226) / 2));
    const cx = PAD + 8 + radius;
    const rowH = clamp((H - 2 * PAD) / rows, 13, 22);
    env.deficit = Math.max(env.deficit, rows * 13 + 2 * PAD - H);
    const legendX = cx + radius + 40;
    return { cx, cy: H / 2 - footer / 3, radius, legendX, legendW: W - PAD - legendX, legendTop: H / 2 - (rowH * rows) / 2, rowH };
  }
  const legendH = rows * PIE_STACK_ROW;
  const room = H - 2 * PAD - footer - 18 - legendH;
  env.deficit = Math.max(env.deficit, 40 - room);
  const radius = clamp(room / 2, 20, Math.min(62, (W - 2 * PAD) / 2 - 6));
  const cy = PAD + 2 + radius;
  return { cx: W / 2, cy, radius, legendX: PAD, legendW: W - 2 * PAD, legendTop: cy + radius + 14, rowH: PIE_STACK_ROW };
}

function drawPie(env: ChartEnv, donut: boolean): void {
  const { m, data, W } = env;
  const values = data.labels.map((_, i) => Math.max(0, data.series[0]?.values[i] ?? 0));
  const total = values.reduce((acc, value) => acc + value, 0);
  const { cx, cy, radius, legendX, legendW, legendTop, rowH } = layoutPie(env);
  const hole = donut ? radius * 0.6 : 0;
  const colorAt = (i: number) => data.colors[i % data.colors.length]!;
  const slices: { a0: number; a1: number; color: string; index: number }[] = [];
  let angle = -Math.PI / 2;
  values.forEach((value, i) => {
    if (value <= 0 || total <= 0) return;
    const sweep = (value / total) * TAU;
    slices.push({ a0: angle, a1: angle + sweep, color: colorAt(i), index: i });
    angle += sweep;
  });
  const valueStyle = fs(8, true);
  const nameStyle = fs(8.5);
  const entries = data.labels.map((label, i) => {
    const percent = total > 0 ? (values[i]! / total) * 100 : 0;
    const percentText = `${formatFixed(percent, 1)}%`;
    const valueText = withUnit(formatValue(data.series[0]?.values[i] ?? 0), data.unit);
    const reserve = m.width(valueText, valueStyle) + m.width(percentText, AXIS_BOLD) + 24;
    return { text: m.fit(label, nameStyle, Math.max(30, legendW - reserve - 14)), percentText, valueText };
  });
  // The total in the donut hole shrinks until it fits; a hole too small for it stays empty.
  const totalText = donut && total > 0 ? formatValue(total, 1) : '';
  let totalSize = 13;
  while (totalText && totalSize > 7 && m.width(totalText, fs(totalSize, true)) > hole * 2 - 8) totalSize -= 0.5;
  const showTotal = Boolean(totalText) && m.width(totalText, fs(totalSize, true)) <= hole * 2 - 6;
  const showCaption = showTotal && hole * 2 >= 46;
  env.ops.push((doc, fonts) => {
    if (total <= 0) {
      circle(doc, cx, cy, radius, { fill: palette.panelStrong });
      if (donut) circle(doc, cx, cy, hole, { fill: palette.white });
      drawText(doc, fonts, 'Brak danych', cx, cy, AXIS, palette.muted, 'center');
    } else if (slices.length === 1) {
      circle(doc, cx, cy, radius, { fill: slices[0]!.color });
      if (donut) circle(doc, cx, cy, hole, { fill: palette.white });
    } else {
      for (const slice of slices) {
        paint(doc, { fill: slice.color, stroke: palette.white, lw: 1.6, round: true }, () => {
          doc.moveTo(cx + Math.cos(slice.a0) * (donut ? hole : 0), cy + Math.sin(slice.a0) * (donut ? hole : 0));
          doc.lineTo(cx + Math.cos(slice.a0) * radius, cy + Math.sin(slice.a0) * radius);
          arcTo(doc, cx, cy, radius, slice.a0, slice.a1);
          if (donut) {
            doc.lineTo(cx + Math.cos(slice.a1) * hole, cy + Math.sin(slice.a1) * hole);
            arcTo(doc, cx, cy, hole, slice.a1, slice.a0);
          }
          doc.closePath();
        });
      }
      for (const slice of slices) {
        if (slice.a1 - slice.a0 < 0.42) continue;
        const mid = (slice.a0 + slice.a1) / 2;
        const rr = donut ? (radius + hole) / 2 : radius * 0.66;
        const pct = `${formatValue(((slice.a1 - slice.a0) / TAU) * 100, 0)}%`;
        drawText(doc, fonts, pct, cx + Math.cos(mid) * rr, cy + Math.sin(mid) * rr, AXIS_BOLD, palette.white, 'center');
      }
    }
    if (showTotal) {
      drawText(doc, fonts, totalText, cx, showCaption ? cy - 3 : cy, fs(totalSize, true), palette.ink, 'center');
      if (showCaption) drawText(doc, fonts, data.unit && data.unit.length <= 8 ? data.unit : 'Razem', cx, cy + 3 + totalSize * 0.55, fs(7.5), palette.muted, 'center');
    }
    entries.forEach((entry, i) => {
      const y = legendTop + rowH * (i + 0.5);
      if (i > 0) segment(doc, legendX, y - rowH / 2, W - PAD, y - rowH / 2, GRID, 0.6);
      rrect(doc, legendX, y - 4, 8, 8, 2.5, { fill: colorAt(i) });
      drawText(doc, fonts, entry.text, legendX + 15, y, nameStyle, palette.body);
      drawText(doc, fonts, entry.percentText, W - PAD, y, AXIS_BOLD, palette.muted, 'right');
      drawText(doc, fonts, entry.valueText, W - PAD - m.width(entry.percentText, AXIS_BOLD) - 10, y, valueStyle, palette.ink, 'right');
    });
  });
}

function drawRadar(env: ChartEnv): void {
  const { m, data, W, H } = env;
  const n = data.labels.length;
  const top = PAD - 2 + addChartHeader(env, PAD, W - PAD, PAD - 4, data.series.length > 1);
  const footer = data.illustrative ? 12 : 0;
  const labelStyle = fs(8);
  // Side labels must fit between the figure edge and the smallest web (radius 24).
  const wrapWidth = Math.min(100, Math.max(30, W / 2 - PAD - 36));
  const widest = Math.min(wrapWidth, Math.max(...data.labels.map((label) => m.width(label, labelStyle)), 20));
  const cx = W / 2;
  const cy = top + (H - top - footer - PAD + 4) / 2;
  const roomY = (H - top - footer - PAD) / 2 - 16;
  env.deficit = Math.max(env.deficit, (24 - roomY) * 2);
  const radius = Math.max(24, Math.min(cx - PAD - widest - 6, roomY));
  const max = niceScale(0, Math.max(0, ...data.series.flatMap((series) => series.values)), 4);
  const rings = max.ticks.filter((tick) => tick > 0);
  const point = (index: number, value: number): Pt => {
    const a = -Math.PI / 2 + (index / n) * TAU;
    const r = (clamp(value, 0, max.max) / max.max) * radius;
    return { x: cx + Math.cos(a) * r, y: cy + Math.sin(a) * r };
  };
  const labelPlacements = data.labels.map((label, i) => {
    const a = -Math.PI / 2 + (i / n) * TAU;
    const align: Align = Math.cos(a) > 0.35 ? 'left' : Math.cos(a) < -0.35 ? 'right' : 'center';
    const lines = m.wrap(label, labelStyle, wrapWidth, 2);
    return { lines, align, x: cx + Math.cos(a) * (radius + 9), y: cy + Math.sin(a) * (radius + 9), sin: Math.sin(a) };
  });
  env.ops.push((doc, fonts) => {
    rings.forEach((tick, ringIndex) => {
      const pts = Array.from({ length: n }, (_, i) => point(i, tick));
      polygon(doc, pts, { stroke: GRID, lw: ringIndex === rings.length - 1 ? 0.9 : 0.6, fill: ringIndex === rings.length - 1 ? palette.panel : undefined });
    });
    for (let i = 0; i < n; i += 1) {
      const end = point(i, max.max);
      segment(doc, cx, cy, end.x, end.y, GRID, 0.6);
    }
    data.series.forEach((series) => {
      const pts = series.values.map((value, i) => point(i, value));
      polygon(doc, pts, { fill: series.color, fo: 0.16, stroke: series.color, lw: 1.7 });
      for (const p of pts) circle(doc, p.x, p.y, 2.3, { fill: palette.white, stroke: series.color, lw: 1.4 });
    });
    rings.forEach((tick) => {
      const p = point(0, tick);
      const text = tickLabel(tick, max);
      const textW = m.width(text, fs(6.5));
      rrect(doc, p.x + 2, p.y - 4, textW + 4, 8, 2.5, { fill: palette.white, fo: 0.85 });
      drawText(doc, fonts, text, p.x + 4, p.y, fs(6.5), palette.muted, 'left');
    });
    for (const place of labelPlacements) {
      const lineH = 9.5;
      const yShift = place.sin > 0.35 ? lineH * 0.6 : place.sin < -0.35 ? -lineH * 0.6 : 0;
      place.lines.forEach((line, row) => {
        const cyLine = place.y + yShift + (row - (place.lines.length - 1) / 2) * lineH;
        drawText(doc, fonts, line, place.x, cyLine, labelStyle, palette.body, place.align);
      });
    }
  });
}

function niceTimeScale(max: number, width: number): Scale {
  return niceScale(0, Math.max(max, 1), clamp(Math.floor(width / 48), 3, 12));
}

function drawGantt(env: ChartEnv): void {
  const { m, data, W, H } = env;
  const n = data.labels.length;
  const startSeries = data.series.length >= 2 ? data.series[0]!.values : null;
  const durations = (data.series.length >= 2 ? data.series[1]! : data.series[0]!).values.map((value) => Math.max(0, value));
  const starts: number[] = [];
  let cursor = 0;
  for (let i = 0; i < n; i += 1) {
    const start = startSeries ? Math.max(0, startSeries[i] ?? 0) : cursor;
    starts.push(start);
    cursor = start + (durations[i] ?? 0);
  }
  const end = Math.max(1, ...starts.map((start, i) => start + (durations[i] ?? 0)));
  const labelStyle = fs(8);
  const labelWidth = Math.min(W * 0.3, Math.max(...data.labels.map((label) => m.width(label, labelStyle)), 24) + 2);
  const left = PAD + labelWidth + 10;
  const right = W - PAD - 6;
  const scale = niceTimeScale(end, right - left);
  const top = PAD + 16;
  const footer = data.illustrative ? 14 : 4;
  env.deficit = Math.max(env.deficit, 30 - (H - PAD - footer - top));
  const plot: Plot = { x: left, y: top, w: right - left, h: Math.max(30, H - PAD - footer - top) };
  const xOf = (value: number) => plot.x + ((value - scale.min) / (scale.max - scale.min)) * plot.w;
  const rowH = plot.h / Math.max(1, n);
  const barH = Math.min(rowH * 0.58, 16);
  const rows = data.labels.map((label) => m.wrap(label, labelStyle, labelWidth, rowH >= 24 ? 2 : 1));
  const unitText = data.unit ? m.fit(data.unit, fs(7.5, false, true), labelWidth + 10) : '';
  env.ops.push((doc, fonts) => {
    for (let i = 0; i < n; i += 1) {
      if (i % 2 === 0) rrect(doc, PAD - 4, plot.y + rowH * i, W - 2 * PAD + 8, rowH, 4, { fill: palette.panel });
    }
    for (const tick of scale.ticks) {
      const x = xOf(tick);
      segment(doc, x, plot.y - 4, x, plot.y + plot.h, GRID, 0.7, tick === 0 ? undefined : [2, 2]);
      drawText(doc, fonts, tickLabel(tick, scale), x, plot.y - 10, AXIS, palette.muted, 'center');
    }
    if (unitText) drawText(doc, fonts, unitText, PAD, plot.y - 10, fs(7.5, false, true), palette.muted);
    for (let i = 0; i < n; i += 1) {
      const cy = plot.y + rowH * (i + 0.5);
      const lines = rows[i]!;
      lines.forEach((line, row) => drawText(doc, fonts, line, PAD, cy + (row - (lines.length - 1) / 2) * 9.5, labelStyle, palette.body));
      const color = data.colors[i % data.colors.length]!;
      const x0 = xOf(starts[i] ?? 0);
      const x1 = xOf((starts[i] ?? 0) + (durations[i] ?? 0));
      if ((durations[i] ?? 0) <= 0) {
        const size = 5;
        polygon(doc, [{ x: x0, y: cy - size }, { x: x0 + size, y: cy }, { x: x0, y: cy + size }, { x: x0 - size, y: cy }], { fill: color });
        continue;
      }
      const width = Math.max(3, x1 - x0);
      rrect(doc, x0, cy - barH / 2, width, barH, 4, { fill: color });
      const label = `${formatValue(durations[i] ?? 0)}${data.unit && data.unit.length <= 6 ? ` ${data.unit}` : ''}`;
      const labelW = m.width(label, fs(7, true));
      if (labelW + 8 <= width) drawText(doc, fonts, label, x0 + width / 2, cy, fs(7, true), palette.white, 'center');
      else if (x1 + 4 + labelW <= W - PAD) drawText(doc, fonts, label, x1 + 4, cy, fs(7, true), palette.muted);
    }
  });
}

// Charts are laid out at no less than this design size; smaller bounds shrink the finished chart uniformly.
const MIN_CHART_W = 220;
const MIN_CHART_H = 140;

function layoutChart(m: Measure, data: ChartData, W: number, H: number): ChartEnv {
  const env: ChartEnv = { m, W, H, ops: [], data, deficit: 0 };
  env.ops.push((doc) => rrect(doc, 0.5, 0.5, W - 1, H - 1, 10, { fill: palette.white, stroke: palette.line, lw: 1 }));
  switch (data.kind) {
    case 'hbar': drawHorizontalBars(env); break;
    case 'line': drawLines(env); break;
    case 'pie': drawPie(env, false); break;
    case 'donut': drawPie(env, true); break;
    case 'radar': if (data.labels.length >= 3) drawRadar(env); else drawVerticalBars(env, false); break;
    case 'stacked': drawVerticalBars(env, true); break;
    case 'gantt': drawGantt(env); break;
    default: drawVerticalBars(env, false);
  }
  addIllustrativeNote(env);
  return env;
}

function preferredChartHeight(data: ChartData, W: number): number {
  const rows = data.labels.length;
  const k = data.series.length;
  const narrow = W < NARROW_CHART_W;
  switch (data.kind) {
    case 'hbar': return clamp(58 + rows * (k * 14 + 9), W * 0.34, W * 0.66);
    case 'pie':
    case 'donut':
      return narrow
        ? 2 * PAD + 18 + 2 * 56 + rows * PIE_STACK_ROW + (data.illustrative ? 12 : 0)
        : Math.max(W * 0.5, 34 + rows * 17);
    case 'radar': return W * 0.66;
    case 'gantt': return clamp(66 + rows * 25, W * 0.34, W * 0.7);
    case 'stacked': return W * (narrow ? 0.76 : 0.6);
    default: return W * (narrow ? 0.74 : 0.58);
  }
}

export function renderChart(ctx: VisualRenderContext, spec: ChartSpec, bounds: VisualBounds): RenderedVisual {
  const kindName = chartKindNames[spec?.kind] ?? 'Wykres';
  const description = `${kindName}: ${cleanTitle(spec?.title, 'dane liczbowe')}`;
  return guarded(ctx, bounds, description, () => {
    const m = createMeasure(ctx);
    const ui = ctx.skin && ctx.skin !== 'clean' ? skinSpecs[ctx.skin].ui : undefined;
    const colors = ui ? [ui.primary, ui.accent, ui.success, ui.warning, ui.muted, ui.borderStrong] : chartColors;
    const data = normalizeChart(spec, m, colors);
    const avail = boundsOf(bounds);
    if (data.labels.length === 0 || data.series.length === 0) return placeholderVisual(ctx, bounds, 'Brak danych do wyświetlenia na wykresie', description);
    const W = Math.max(avail.W, MIN_CHART_W);
    let H = Math.max(80, Math.min(preferredChartHeight(data, W), Math.max(avail.maxH, MIN_CHART_H)));
    let env = layoutChart(m, data, W, H);
    for (let pass = 0; pass < 2 && env.deficit > 0.5; pass += 1) {
      H += env.deficit + 1;
      env = layoutChart(m, data, W, H);
    }
    const fit = Math.min(1, avail.W / W, avail.maxH / H);
    return makeVisual(ctx, W * fit, H * fit, fit, env.ops, description);
  });
}

// ───────────────────────────── mockups: tokens, icons, helpers ─────────────────────────────

type DeviceKind = 'phone' | 'tablet' | 'desktop' | 'browser' | 'terminal' | 'tv';
type El = { type: MockupElement['type']; label: string; value: string; items: string[]; variant: string };
type Hot = { x: number; y: number; name: string };
type Block = { h: number; w?: number; paint(doc: Doc, fonts: PdfFonts, x: number, y: number): void; hots?: Hot[] };
// compact = wide layouts (desktop window, browser, TV) where buttons shrink to their text and elements sit side by side.
type BuildEnv = { m: Measure; device: DeviceKind; compact: boolean; k: Kit; focus?: El };
type Placed = { block: Block; x: number; y: number };

function safely(doc: Doc, fn: () => void): void {
  doc.save();
  try {
    fn();
  } catch (error) {
    if (strictDraw) throw error;
  } finally {
    doc.restore();
  }
}

function hashString(text: string): number {
  let h = 2166136261;
  for (let i = 0; i < text.length; i += 1) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

function hash2(x: number, y: number, seed: number): number {
  let h = (Math.imul(x | 0, 374761393) + Math.imul(y | 0, 668265263) + Math.imul(seed | 0, 1442695041)) | 0;
  h = Math.imul(h ^ (h >>> 13), 1274126177);
  return ((h ^ (h >>> 16)) >>> 0) / 4294967296;
}

function valueNoise(x: number, y: number, seed: number): number {
  const x0 = Math.floor(x);
  const y0 = Math.floor(y);
  const fx = x - x0;
  const fy = y - y0;
  const sx = fx * fx * (3 - 2 * fx);
  const sy = fy * fy * (3 - 2 * fy);
  const a = hash2(x0, y0, seed);
  const b = hash2(x0 + 1, y0, seed);
  const c = hash2(x0, y0 + 1, seed);
  const d = hash2(x0 + 1, y0 + 1, seed);
  return a + (b - a) * sx + (c - a) * sy + (a - b - c + d) * sx * sy;
}

const accentAt = (text: string) => chartColors[hashString(text) % chartColors.length]!;
const initialsOf = (text: string) => {
  const words = text.split(' ').filter(Boolean);
  const letters = words.length > 1 ? `${words[0]![0]}${words[1]![0]}` : (words[0] ?? '?').slice(0, 2);
  return letters.toLocaleUpperCase('pl');
};

// ───────────────────────────── mockups: skins ─────────────────────────────

// Serif faces run narrower and the mono face wider than the sans face, so every family gets its own size correction.
const FAMILY_SCALE: Record<FontFamily, number> = { sans: 1, serif: 1.07, mono: 0.93 };

type StatusKind = 'info' | 'success' | 'warning' | 'danger';
type StatusTone = { fill: string; line: string; text: string; solid: string; on: string };
type ButtonVariant = 'primary' | 'danger' | 'secondary';
type TypeScale = Record<'xs' | 'xsBold' | 'sm' | 'smBold' | 'field' | 'md' | 'mdBold' | 'title' | 'heading' | 'big' | 'mono', FontStyle>;

type Kit = {
  skin: VisualSkin;
  spec: SkinSpec;
  // The "clean" kit keeps the original drawing paths, so documents without a visual profile look exactly as before.
  plain: boolean;
  UI: SkinUi;
  T: TypeScale;
  tones: Record<StatusKind, StatusTone>;
  fs(size: number, bold?: boolean, italic?: boolean, font?: FontFamily): FontStyle;
  display(size: number, bold?: boolean): FontStyle;
  caps(text: string): string;
  onSolid(color: string): string;
  rrect(doc: Doc, x: number, y: number, w: number, h: number, r: number, style: Paint): void;
  shadow(doc: Doc, x: number, y: number, w: number, h: number, r: number, strength?: number): void;
  panel(doc: Doc, x: number, y: number, w: number, h: number, r: number, style: Paint): void;
  // Paints the button body and returns the colour of its label.
  button(doc: Doc, x: number, y: number, w: number, h: number, variant: ButtonVariant): string;
  rule(doc: Doc, x1: number, x2: number, cy: number): void;
  seal(doc: Doc, cx: number, cy: number, r: number, color: string): void;
  backdrop(doc: Doc, x: number, y: number, w: number, h: number): void;
  frame(doc: Doc, x: number, y: number, w: number, h: number): void;
  // Padding that the decorative frame takes from the content area.
  inset: number;
  // Colours cycled through icon tiles, avatars and cards (the plain kit keeps the chart palette).
  colors: readonly string[];
  accentAt(text: string): string;
  // Pale background for a coloured icon tile.
  soft(color: string, amount?: number): string;
  // Maps a fixed illustration colour (map tiles, image placeholders) into the skin's lightness range.
  tone(color: string): string;
  clip(doc: Doc, x: number, y: number, w: number, h: number, r: number): void;
};

function luminance(hex: string): number {
  const [r, g, b] = hexRgb(hex).map((value) => {
    const c = value / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  }) as [number, number, number];
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrastOf(a: string, b: string): number {
  const la = luminance(a);
  const lb = luminance(b);
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}

const readableOn = (bg: string, light: string, dark: string) => (contrastOf(bg, light) >= contrastOf(bg, dark) ? light : dark);

function skinTones(spec: SkinSpec): Record<StatusKind, StatusTone> {
  const { ui } = spec;
  const make = (solid: string): StatusTone => ({
    solid,
    fill: mix(ui.surface, solid, spec.dark ? 0.2 : 0.14),
    line: mix(ui.surface, solid, spec.dark ? 0.55 : 0.45),
    text: spec.dark ? mix(solid, '#ffffff', 0.4) : mix(solid, ui.ink, 0.55),
    on: readableOn(solid, '#ffffff', ui.dark),
  });
  return { info: make(ui.accent), success: make(ui.success), warning: make(ui.warning), danger: make(ui.danger) };
}

const plainTones: Record<StatusKind, StatusTone> = {
  info: { fill: palette.blueSoft, line: palette.blueLine, text: palette.blueDark, solid: palette.blue, on: palette.white },
  success: { fill: palette.greenSoft, line: palette.greenLine, text: '#166534', solid: palette.green, on: palette.white },
  warning: { fill: palette.amberSoft, line: palette.amberLine, text: '#92400e', solid: palette.amber, on: palette.white },
  danger: { fill: palette.roseSoft, line: palette.roseLine, text: '#9f1239', solid: palette.rose, on: palette.white },
};

const diamond = (doc: Doc, cx: number, cy: number, r: number, style: Paint) =>
  polygon(doc, [{ x: cx, y: cy - r }, { x: cx + r, y: cy }, { x: cx, y: cy + r }, { x: cx - r, y: cy }], style);

// Leaf pointing along `degrees` from its base (x, y).
function leafShape(doc: Doc, x: number, y: number, len: number, degrees: number, style: Paint): void {
  doc.save();
  doc.translate(x, y);
  doc.rotate(degrees);
  paint(doc, style, () => {
    doc.moveTo(0, 0)
      .bezierCurveTo(len * 0.3, -len * 0.46, len * 0.75, -len * 0.4, len, 0)
      .bezierCurveTo(len * 0.75, len * 0.4, len * 0.3, len * 0.46, 0, 0)
      .closePath();
  });
  doc.restore();
}

function gearShape(doc: Doc, cx: number, cy: number, r: number, teeth: number, style: Paint): void {
  const points: Pt[] = [];
  const step = TAU / (teeth * 2);
  for (let i = 0; i < teeth * 2; i += 1) {
    const radius = i % 2 === 0 ? r : r * 0.8;
    for (const angle of [i * step - step * 0.2, i * step + step * 0.2]) points.push({ x: cx + Math.cos(angle) * radius, y: cy + Math.sin(angle) * radius });
  }
  polygon(doc, points, style);
  circle(doc, cx, cy, r * 0.34, { stroke: style.fill, lw: 1.2, so: style.fo });
}

function cornerPath(doc: Doc, x: number, y: number, w: number, h: number, tl: number, tr: number, br: number, bl: number): void {
  const k = 1 - KAPPA;
  doc.moveTo(x + tl, y).lineTo(x + w - tr, y);
  if (tr) doc.bezierCurveTo(x + w - tr * k, y, x + w, y + tr * k, x + w, y + tr);
  doc.lineTo(x + w, y + h - br);
  if (br) doc.bezierCurveTo(x + w, y + h - br * k, x + w - br * k, y + h, x + w - br, y + h);
  doc.lineTo(x + bl, y + h);
  if (bl) doc.bezierCurveTo(x + bl * k, y + h, x, y + h - bl * k, x, y + h - bl);
  doc.lineTo(x, y + tl);
  if (tl) doc.bezierCurveTo(x, y + tl * k, x + tl * k, y, x + tl, y);
  doc.closePath();
}

// Outline of a skin-shaped box; `rad` is the nominal corner radius.
function shapePath(doc: Doc, shape: SkinSpec['shape'], x: number, y: number, w: number, h: number, rad: number): void {
  const limit = Math.min(w, h) / 2;
  const r = Math.min(rad, limit);
  if (shape === 'round') {
    doc.roundedRect(x, y, w, h, r);
  } else if (shape === 'square' || r < 1.2) {
    doc.rect(x, y, w, h);
  } else if (shape === 'chamfer' || shape === 'notch') {
    const c = Math.min(r * 0.9, w / 3, h / 3);
    const pts: [number, number][] = shape === 'chamfer'
      ? [[x + c, y], [x + w - c, y], [x + w, y + c], [x + w, y + h - c], [x + w - c, y + h], [x + c, y + h], [x, y + h - c], [x, y + c]]
      : [[x + c, y], [x + w, y], [x + w, y + h - c], [x + w - c, y + h], [x, y + h], [x, y + c]];
    doc.polygon(...pts);
  } else if (shape === 'leaf') {
    const big = Math.min(r * 1.7, limit);
    cornerPath(doc, x, y, w, h, big, big * 0.22, big, big * 0.22);
  } else {
    const s = Math.min(1.7, limit / 3);
    if (limit < 5) {
      doc.rect(x, y, w, h);
      return;
    }
    const X = x + w;
    const Y = y + h;
    const pts: [number, number][] = [
      [x, y + 2 * s], [x + s, y + 2 * s], [x + s, y + s], [x + 2 * s, y + s], [x + 2 * s, y],
      [X - 2 * s, y], [X - 2 * s, y + s], [X - s, y + s], [X - s, y + 2 * s], [X, y + 2 * s],
      [X, Y - 2 * s], [X - s, Y - 2 * s], [X - s, Y - s], [X - 2 * s, Y - s], [X - 2 * s, Y],
      [x + 2 * s, Y], [x + 2 * s, Y - s], [x + s, Y - s], [x + s, Y - 2 * s], [x, Y - 2 * s],
    ];
    doc.polygon(...pts);
  }
}

type GradientStop = [number, string, number];

function gradientFill(doc: Doc, gradient: PDFKit.PDFGradient, stops: GradientStop[], area: Rect): void {
  for (const [at, color, opacity] of stops) gradient.stop(at, color, opacity);
  doc.save();
  doc.rect(area.x, area.y, area.w, area.h).fill(gradient);
  doc.restore();
}

// Background of a mock-up screen: flat colour plus a texture that tells the setting of the project.
function paintBackdrop(doc: Doc, skin: VisualSkin, spec: SkinSpec, x: number, y: number, w: number, h: number): void {
  const { ui } = spec;
  rectP(doc, x, y, w, h, { fill: ui.bg });
  if (skin === 'clean' || spec.backdrop === 'plain' || w < 8 || h < 8) return;
  const seed = hashString(skin);
  const rnd = (i: number, salt: number) => hash2(i, salt, seed);
  const cx = x + w / 2;
  const whole: Rect = { x, y, w, h };
  const reach = Math.max(w, h);
  doc.save();
  doc.rect(x, y, w, h).clip();
  switch (spec.backdrop) {
    case 'parchment': {
      gradientFill(doc, doc.radialGradient(cx, y + h * 0.42, 0, cx, y + h * 0.42, reach * 0.78), [[0, '#f5e8c2', 1], [0.6, ui.bg, 1], [1, '#c8a86a', 1]], whole);
      for (let i = 0; i < 14; i += 1) {
        const sx = x + rnd(i, 1) * w;
        const sy = y + rnd(i, 2) * h;
        const sr = 7 + rnd(i, 3) * 20;
        for (const [scale, opacity] of [[1, 0.022], [0.7, 0.03], [0.4, 0.04]] as const) circle(doc, sx, sy, sr * scale, { fill: '#8a5a24', fo: opacity });
      }
      for (let i = 0; i < 46; i += 1) {
        const fx = x + rnd(i, 4) * w;
        const fy = y + rnd(i, 5) * h;
        const angle = rnd(i, 6) * Math.PI;
        const len = 4 + rnd(i, 7) * 11;
        segment(doc, fx, fy, fx + Math.cos(angle) * len, fy + Math.sin(angle) * len, '#7a5230', 0.4, undefined, 0.09);
      }
      const edge = 13;
      const burn = (x1: number, y1: number, x2: number, y2: number, area: Rect) =>
        gradientFill(doc, doc.linearGradient(x1, y1, x2, y2), [[0, '#6b3e12', 0.34], [1, '#6b3e12', 0]], area);
      burn(x, y, x + edge, y, { x, y, w: edge, h });
      burn(x + w, y, x + w - edge, y, { x: x + w - edge, y, w: edge, h });
      burn(x, y, x, y + edge, { x, y, w, h: edge });
      burn(x, y + h, x, y + h - edge, { x, y: y + h - edge, w, h: edge });
      break;
    }
    case 'vignette':
      gradientFill(doc, doc.radialGradient(cx, y + h * 0.4, 0, cx, y + h * 0.4, reach * 0.8), [[0, '#241a1f', 1], [1, '#050305', 1]], whole);
      gradientFill(doc, doc.linearGradient(cx, y + h, cx, y + h * 0.62), [[0, '#7a1018', 0.34], [1, '#7a1018', 0]], { x, y: y + h * 0.62, w, h: h * 0.38 });
      break;
    case 'hud': {
      gradientFill(doc, doc.radialGradient(cx, y, 0, cx, y, reach * 0.9), [[0, '#19c8dc', 0.2], [1, '#19c8dc', 0]], whole);
      for (let gx = x + 16; gx < x + w; gx += 16) segment(doc, gx, y, gx, y + h, '#2a8db0', 0.35, undefined, 0.22);
      for (let gy = y + 16; gy < y + h; gy += 16) segment(doc, x, gy, x + w, gy, '#2a8db0', 0.35, undefined, 0.22);
      break;
    }
    case 'neon': {
      const horizon = y + h * 0.74;
      gradientFill(doc, doc.radialGradient(cx, horizon, 0, cx, horizon, w * 0.85), [[0, '#ff3fd8', 0.34], [1, '#ff3fd8', 0]], whole);
      gradientFill(doc, doc.radialGradient(x + w, y, 0, x + w, y, w * 0.9), [[0, '#22e6ff', 0.18], [1, '#22e6ff', 0]], whole);
      segment(doc, x, horizon, x + w, horizon, '#ff3fd8', 0.9, undefined, 0.7);
      for (let i = -8; i <= 8; i += 1) segment(doc, cx, horizon, cx + i * w * 0.32, y + h, '#ff3fd8', 0.4, undefined, 0.32);
      for (let k = 1; k <= 7; k += 1) {
        const gy = horizon + (y + h - horizon) * (k / 7) ** 2;
        segment(doc, x, gy, x + w, gy, '#ff3fd8', 0.4, undefined, 0.3);
      }
      break;
    }
    case 'confetti': {
      const colors = [ui.primary, ui.accent, '#38bdf8', '#34d399', '#a78bfa'];
      for (let i = 0; i < 26; i += 1) {
        const px = x + rnd(i, 1) * w;
        const py = y + rnd(i, 2) * h;
        const color = colors[i % colors.length]!;
        if (i % 3 === 0) {
          circle(doc, px, py, 1.8 + rnd(i, 3) * 2.2, { fill: color, fo: 0.38 });
        } else if (i % 3 === 1) {
          doc.save();
          doc.translate(px, py);
          doc.rotate(rnd(i, 4) * 180);
          rrect(doc, -3.5, -1.1, 7, 2.2, 1.1, { fill: color, fo: 0.38 });
          doc.restore();
        } else {
          polygon(doc, [{ x: px, y: py - 3 }, { x: px + 3, y: py + 2.4 }, { x: px - 3, y: py + 2.4 }], { fill: color, fo: 0.38 });
        }
      }
      break;
    }
    case 'dither': {
      const line = mix(ui.bg, ui.ink, 0.09);
      for (let gy = y + 2; gy < y + h; gy += 3) segment(doc, x, gy, x + w, gy, line, 0.6);
      break;
    }
    case 'leaves': {
      const corners: [number, number, number][] = [[x, y, 45], [x + w, y, 135], [x, y + h, -45], [x + w, y + h, -135]];
      for (const [ox, oy, base] of corners) {
        for (let i = 0; i < 4; i += 1) leafShape(doc, ox, oy, 20 + i * 5, base + (i - 1.5) * 26, { fill: ui.primary, fo: 0.1 });
      }
      for (let i = 0; i < 12; i += 1) circle(doc, x + rnd(i, 1) * w, y + rnd(i, 2) * h, 0.9, { fill: ui.accent, fo: 0.22 });
      break;
    }
    case 'leather': {
      for (let d = -h; d < w; d += 7) segment(doc, x + d, y, x + d + h, y + h, '#ffffff', 0.4, undefined, 0.04);
      gearShape(doc, x + w * 0.9, y + h * 0.08, 24, 10, { fill: '#c9a03c', fo: 0.08 });
      gearShape(doc, x + w * 0.08, y + h * 0.93, 18, 8, { fill: '#c9a03c', fo: 0.08 });
      break;
    }
    case 'luxe': {
      gradientFill(doc, doc.radialGradient(cx, y, 0, cx, y, reach * 0.85), [[0, '#c8a95b', 0.16], [1, '#c8a95b', 0]], whole);
      for (let i = 0; i < 18; i += 1) circle(doc, x + rnd(i, 1) * w, y + rnd(i, 2) * h, 0.5 + rnd(i, 3) * 0.7, { fill: '#c8a95b', fo: 0.35 });
      break;
    }
    default:
      break;
  }
  doc.restore();
}

const frameInsets: Record<SkinSpec['frame'], number> = {
  none: 0, ornate: 9, brackets: 6, neon: 8, soft: 9, pixel: 8, vine: 8, rivets: 9, hairline: 9,
};

// Decorative border drawn inside the given rectangle; content keeps `frameInsets` away from the edge.
function paintFrame(doc: Doc, spec: SkinSpec, x: number, y: number, w: number, h: number): void {
  const { ui } = spec;
  if (w < 36 || h < 36) return;
  const corners: [number, number, number, number][] = [[x, y, 1, 1], [x + w, y, -1, 1], [x + w, y + h, -1, -1], [x, y + h, 1, -1]];
  switch (spec.frame) {
    case 'ornate': {
      const ox = x + 2.5;
      const oy = y + 2.5;
      const ow = w - 5;
      const oh = h - 5;
      const cr = 6;
      paint(doc, { stroke: ui.borderStrong, lw: 1.8, round: true }, () => {
        doc.moveTo(ox + cr, oy).lineTo(ox + ow - cr, oy);
        arcTo(doc, ox + ow, oy, cr, Math.PI, Math.PI / 2);
        doc.lineTo(ox + ow, oy + oh - cr);
        arcTo(doc, ox + ow, oy + oh, cr, -Math.PI / 2, -Math.PI);
        doc.lineTo(ox + cr, oy + oh);
        arcTo(doc, ox, oy + oh, cr, 0, -Math.PI / 2);
        doc.lineTo(ox, oy + cr);
        arcTo(doc, ox, oy, cr, Math.PI / 2, 0);
        doc.closePath();
      });
      rectP(doc, x + 6, y + 6, w - 12, h - 12, { stroke: ui.accent, lw: 0.6 });
      for (const [cx, cy, dx, dy] of corners) diamond(doc, cx + dx * 6, cy + dy * 6, 2.3, { fill: ui.accent });
      for (const dx of [0.25, 0.5, 0.75]) circle(doc, x + w * dx, y + 2.5, 0.9, { fill: ui.accent });
      break;
    }
    case 'brackets': {
      rectP(doc, x + 2.5, y + 2.5, w - 5, h - 5, { stroke: ui.border, lw: 0.5 });
      for (const [lw, opacity] of [[4.5, 0.1], [2.4, 0.2], [1.4, 1]] as const) {
        for (const [cx, cy, dx, dy] of corners) {
          polyline(doc, [{ x: cx + dx * 3 + dx * 14, y: cy + dy * 3 }, { x: cx + dx * 3, y: cy + dy * 3 }, { x: cx + dx * 3, y: cy + dy * 3 + dy * 14 }], { stroke: ui.primary, lw, so: opacity });
        }
      }
      break;
    }
    case 'neon': {
      for (const [lw, opacity] of [[6, 0.06], [3.4, 0.12], [1.4, 1]] as const) {
        rrect(doc, x + 2.5, y + 2.5, w - 5, h - 5, 9, { stroke: ui.primary, lw, so: opacity });
      }
      for (const [lw, opacity] of [[3, 0.12], [0.7, 0.9]] as const) rrect(doc, x + 6, y + 6, w - 12, h - 12, 6, { stroke: ui.accent, lw, so: opacity });
      break;
    }
    case 'soft': {
      rrect(doc, x + 2, y + 2, w - 4, h - 4, 14, { stroke: ui.borderStrong, lw: 3 });
      rrect(doc, x + 7, y + 7, w - 14, h - 14, 9, { stroke: ui.primaryLine, lw: 1.5, dash: [0.1, 3.3], round: true });
      break;
    }
    case 'pixel': {
      doc.save();
      shapePath(doc, 'pixel', x + 1.5, y + 1.5, w - 3, h - 3, 6);
      doc.lineWidth(2).strokeColor(ui.ink).stroke();
      doc.restore();
      rectP(doc, x + 5.5, y + 5.5, w - 11, h - 11, { stroke: ui.ink, lw: 0.8 });
      for (const [cx, cy, dx, dy] of corners) rectP(doc, cx + dx * 5.5 - 1.5, cy + dy * 5.5 - 1.5, 3, 3, { fill: ui.accent, stroke: ui.ink, lw: 0.6 });
      break;
    }
    case 'vine': {
      paint(doc, { stroke: ui.borderStrong, lw: 1.2, round: true }, () => cornerPath(doc, x + 3, y + 3, w - 6, h - 6, 16, 5, 16, 5));
      const leafColor = mix(ui.primary, ui.surface, 0.2);
      for (const [cx, cy, dx, dy] of corners) {
        const base = Math.atan2(dy, dx) * (180 / Math.PI);
        for (const turn of [-38, 0, 38]) leafShape(doc, cx + dx * 4, cy + dy * 4, 11, base + turn, { fill: leafColor, fo: 0.95 });
      }
      for (const dx of [0.3, 0.5, 0.7]) {
        leafShape(doc, x + w * dx, y + 3, 6, 130, { fill: leafColor, fo: 0.9 });
        leafShape(doc, x + w * dx, y + h - 3, 6, -50, { fill: leafColor, fo: 0.9 });
      }
      break;
    }
    case 'rivets': {
      doc.save();
      shapePath(doc, 'chamfer', x + 2, y + 2, w - 4, h - 4, 7);
      doc.lineWidth(2.6).strokeColor(ui.borderStrong).lineJoin('round').stroke();
      doc.restore();
      doc.save();
      shapePath(doc, 'chamfer', x + 4.6, y + 4.6, w - 9.2, h - 9.2, 5);
      doc.lineWidth(0.8).strokeColor(ui.dark, 0.7).stroke();
      doc.restore();
      const rivet = (px: number, py: number, r: number) => {
        circle(doc, px, py, r, { fill: ui.accent, stroke: ui.dark, lw: 0.4, so: 0.6 });
        circle(doc, px - r * 0.3, py - r * 0.3, r * 0.35, { fill: '#ffffff', fo: 0.5 });
      };
      for (const [cx, cy, dx, dy] of corners) rivet(cx + dx * 7.5, cy + dy * 7.5, 1.9);
      for (let px = x + 30; px < x + w - 26; px += 30) {
        rivet(px, y + 3.3, 1.2);
        rivet(px, y + h - 3.3, 1.2);
      }
      break;
    }
    case 'hairline': {
      rectP(doc, x + 3, y + 3, w - 6, h - 6, { stroke: ui.accent, lw: 0.8 });
      rectP(doc, x + 6, y + 6, w - 12, h - 12, { stroke: ui.borderStrong, lw: 0.4 });
      for (const [cx, cy, dx, dy] of corners) diamond(doc, cx + dx * 3, cy + dy * 3, 2.2, { fill: ui.accent });
      break;
    }
    default:
      break;
  }
}

const kits = new Map<VisualSkin, Kit>();

function kitFor(skin: VisualSkin | undefined): Kit {
  const key: VisualSkin = skin && Object.hasOwn(skinSpecs, skin) ? skin : 'clean';
  let kit = kits.get(key);
  if (!kit) {
    kit = createKit(key);
    kits.set(key, kit);
  }
  return kit;
}

function createKit(skin: VisualSkin): Kit {
  const spec = skinSpecs[skin];
  const UI = spec.ui;
  const plain = skin === 'clean';
  const kitFs = (size: number, bold = false, italic = false, font?: FontFamily): FontStyle =>
    font ? fs(size, bold, italic, font) : fs(size * FAMILY_SCALE[spec.body], bold, italic, spec.body);
  const display = (size: number, bold = false): FontStyle => fs(size * FAMILY_SCALE[spec.display], bold, false, spec.display);
  const T: TypeScale = {
    xs: kitFs(9.3), xsBold: kitFs(9.3, true), sm: kitFs(9.9), smBold: kitFs(9.9, true), field: kitFs(10.2), md: kitFs(10.6), mdBold: kitFs(10.6, true),
    title: display(12.4, true), heading: display(15, true), big: display(18, true), mono: fs(9.2, false, false, 'mono'),
  };
  const caps = (text: string) => (spec.caps ? text.toLocaleUpperCase('pl') : text);
  const onSolid = (color: string) => (plain ? UI.onPrimary : readableOn(color, UI.onPrimary, UI.dark));
  const glowColors = new Set([UI.primary, UI.accent, UI.borderStrong, UI.primaryLine, UI.link]);

  const skinRect = (doc: Doc, x: number, y: number, w: number, h: number, r: number, style: Paint): void => {
    if (plain) {
      rrect(doc, x, y, w, h, r, style);
      return;
    }
    if (w <= 0 || h <= 0) return;
    const pill = r >= Math.min(w, h) / 2 - 0.01;
    const rad = pill && spec.shape === 'round' && spec.radius >= 0.9 ? Math.min(w, h) / 2 : r * spec.radius;
    const styled = style.stroke ? { ...style, lw: (style.lw ?? 1) * spec.line } : style;
    const trace = () => shapePath(doc, spec.shape, x, y, w, h, rad);
    if (spec.glow && style.stroke && glowColors.has(style.stroke)) {
      for (const [grow, opacity] of [[5, 0.05], [2.8, 0.1]] as const) {
        paint(doc, { stroke: style.stroke, lw: (styled.lw ?? 1) + grow, so: opacity, round: true }, trace);
      }
    }
    paint(doc, styled, trace);
  };

  const skinShadow = (doc: Doc, x: number, y: number, w: number, h: number, r: number, strength = 1): void => {
    if (plain) {
      shadow(doc, x, y, w, h, r, strength);
    } else if (spec.shadow === 'hard') {
      skinRect(doc, x + 2.2, y + 2.2, w, h, r, { fill: UI.ink });
    } else if (spec.shadow === 'soft') {
      shadow(doc, x, y, w, h, r * spec.radius, strength, UI.dark);
    }
  };

  // A box with the skin's border plus small ornaments in its corners.
  const panel = (doc: Doc, x: number, y: number, w: number, h: number, r: number, style: Paint): void => {
    skinRect(doc, x, y, w, h, r, style);
    if (plain || w < 30 || h < 20) return;
    if (spec.frame === 'ornate') {
      rectP(doc, x + 2.6, y + 2.6, w - 5.2, h - 5.2, { stroke: UI.accent, lw: 0.45, so: 0.8 });
    } else if (spec.frame === 'hairline') {
      rectP(doc, x + 2.4, y + 2.4, w - 4.8, h - 4.8, { stroke: UI.accent, lw: 0.4, so: 0.5 });
    } else if (spec.frame === 'rivets') {
      for (const [px, py] of [[3.6, 3.6], [w - 3.6, 3.6], [w - 3.6, h - 3.6], [3.6, h - 3.6]] as const) circle(doc, x + px, y + py, 1, { fill: UI.accent, stroke: UI.dark, lw: 0.3, so: 0.6 });
    } else if (spec.frame === 'brackets') {
      for (const [cx, cy, dx, dy] of [[x, y, 1, 1], [x + w, y, -1, 1], [x + w, y + h, -1, -1], [x, y + h, 1, -1]] as const) {
        polyline(doc, [{ x: cx + dx * 7, y: cy }, { x: cx, y: cy }, { x: cx, y: cy + dy * 7 }], { stroke: UI.primary, lw: 1.2 });
      }
    }
  };

  const button = (doc: Doc, x: number, y: number, w: number, h: number, variant: ButtonVariant): string => {
    const filled = variant !== 'secondary';
    const solid = variant === 'danger' ? UI.danger : UI.primary;
    let ink = filled ? onSolid(solid) : UI.link;
    const cy = y + h / 2;
    if (plain) {
      if (filled) {
        rrect(doc, x, y + 2.2, w, h, 8, { fill: solid, fo: 0.22 });
        rrect(doc, x, y, w, h, 8, { fill: solid });
      } else {
        rrect(doc, x + 0.6, y + 0.6, w - 1.2, h - 1.2, 7.6, { fill: UI.surface, stroke: UI.primary, lw: 1.3 });
      }
      return ink;
    }
    switch (spec.button) {
      case 'plaque': {
        if (filled) {
          const notch = Math.min(7, w * 0.08);
          const ribbon = (inset: number, dy = 0): Pt[] => [
            { x: x + inset, y: y + inset + dy }, { x: x + w - inset, y: y + inset + dy }, { x: x + w - inset - notch, y: cy + dy },
            { x: x + w - inset, y: y + h - inset + dy }, { x: x + inset, y: y + h - inset + dy }, { x: x + inset + notch, y: cy + dy },
          ];
          polygon(doc, ribbon(0, 2), { fill: UI.dark, fo: 0.28 });
          polygon(doc, ribbon(0), { fill: solid, stroke: shade(solid, 0.45), lw: 1 });
          polygon(doc, ribbon(2.4), { stroke: UI.accent, lw: 0.7 });
          circle(doc, x + notch + 6, cy, 1.4, { fill: UI.accent });
          circle(doc, x + w - notch - 6, cy, 1.4, { fill: UI.accent });
        } else {
          skinRect(doc, x, y, w, h, 4, { fill: UI.surfaceAlt, stroke: UI.borderStrong, lw: 1.2 });
          for (const [nx, ny] of [[3.4, 3.4], [w - 3.4, 3.4], [3.4, h - 3.4], [w - 3.4, h - 3.4]] as const) circle(doc, x + nx, y + ny, 1, { fill: UI.borderStrong });
        }
        break;
      }
      case 'gothic': {
        const p = Math.min(h * 0.42, w / 4);
        const outline = (inset: number): Pt[] => [
          { x: x + p, y: y + inset }, { x: x + w - p, y: y + inset }, { x: x + w - inset, y: cy }, { x: x + w - p, y: y + h - inset },
          { x: x + p, y: y + h - inset }, { x: x + inset, y: cy },
        ];
        if (filled) {
          polygon(doc, outline(0), { fill: solid, stroke: UI.accent, lw: 1.3 });
          polygon(doc, outline(2.6), { stroke: mix(solid, '#000000', 0.45), lw: 0.7 });
          diamond(doc, x + p * 0.85, cy, 1.8, { fill: UI.accent });
          diamond(doc, x + w - p * 0.85, cy, 1.8, { fill: UI.accent });
        } else {
          polygon(doc, outline(0.6), { fill: UI.surface, stroke: UI.accent, lw: 1.1 });
        }
        break;
      }
      case 'chamfer':
        if (filled) skinRect(doc, x, y, w, h, 8, { fill: solid, stroke: UI.accent, lw: 0.9 });
        else skinRect(doc, x, y, w, h, 8, { fill: mix(UI.bg, UI.primary, 0.1), stroke: UI.primary, lw: 1.2 });
        break;
      case 'neon': {
        const color = filled ? solid : UI.accent;
        for (const [grow, opacity] of [[5, 0.06], [2.6, 0.12]] as const) skinRect(doc, x, y, w, h, 8, { stroke: color, lw: grow, so: opacity, round: true });
        skinRect(doc, x, y, w, h, 8, { fill: mix(UI.bg, color, filled ? 0.2 : 0.06), stroke: color, lw: 1.2 });
        ink = filled ? UI.ink : UI.accent;
        break;
      }
      case 'pill': {
        const r = h / 2;
        if (filled) {
          skinRect(doc, x, y + 2.4, w, h, r, { fill: shade(solid, 0.28) });
          skinRect(doc, x, y, w, h, r, { fill: solid });
          skinRect(doc, x + r, y + 2.4, w - r * 2, h * 0.17, h * 0.085, { fill: '#ffffff', fo: 0.24 });
        } else {
          skinRect(doc, x, y + 2, w, h - 1, r, { fill: UI.primaryLine });
          skinRect(doc, x, y, w, h - 1, r, { fill: UI.surface, stroke: UI.primary, lw: 1 });
        }
        break;
      }
      case 'pixel':
        skinRect(doc, x + 2.4, y + 2.4, w, h, 8, { fill: UI.ink });
        skinRect(doc, x, y, w, h, 8, { fill: filled ? solid : UI.surface, stroke: UI.ink, lw: 1 });
        break;
      case 'leaf':
        if (filled) {
          skinRect(doc, x, y + 1.6, w, h, 8, { fill: shade(solid, 0.3) });
          skinRect(doc, x, y, w, h, 8, { fill: solid });
          skinRect(doc, x + 4, y + 2.2, w - 8, 3, 1.5, { fill: '#ffffff', fo: 0.18 });
        } else {
          skinRect(doc, x, y, w, h, 8, { fill: UI.surface, stroke: UI.primary, lw: 1.1 });
        }
        break;
      case 'brass': {
        const rivet = (px: number, color: string) => circle(doc, px, cy, 1.4, { fill: color, stroke: UI.dark, lw: 0.3, so: 0.6 });
        if (filled) {
          const base = variant === 'danger' ? UI.danger : UI.borderStrong;
          const gradient = doc.linearGradient(x, y, x, y + h);
          for (const [at, color] of [[0, mix(base, '#ffffff', 0.38)], [0.5, base], [1, mix(base, '#000000', 0.38)]] as const) gradient.stop(at, color, 1);
          doc.save();
          shapePath(doc, spec.shape, x, y, w, h, 8 * spec.radius);
          doc.fill(gradient);
          doc.restore();
          skinRect(doc, x, y, w, h, 8, { stroke: UI.dark, lw: 0.7 });
          rivet(x + 6, mix(base, '#000000', 0.45));
          rivet(x + w - 6, mix(base, '#000000', 0.45));
          ink = readableOn(base, '#ffffff', UI.dark);
        } else {
          skinRect(doc, x, y, w, h, 8, { fill: UI.surface, stroke: UI.borderStrong, lw: 1.1 });
          rivet(x + 6, UI.borderStrong);
          rivet(x + w - 6, UI.borderStrong);
        }
        break;
      }
      case 'gold':
        if (filled) {
          skinRect(doc, x, y, w, h, 8, { fill: solid });
          skinRect(doc, x + 2.4, y + 2.4, w - 4.8, h - 4.8, 8, { stroke: ink, lw: 0.6, so: 0.55 });
        } else {
          skinRect(doc, x, y, w, h, 8, { fill: UI.surface, stroke: UI.primary, lw: 1.1 });
        }
        break;
      default:
        if (filled) {
          skinRect(doc, x, y + 2.2, w, h, 8, { fill: solid, fo: 0.22 });
          skinRect(doc, x, y, w, h, 8, { fill: solid });
        } else {
          skinRect(doc, x + 0.6, y + 0.6, w - 1.2, h - 1.2, 7.6, { fill: UI.surface, stroke: UI.primary, lw: 1.3 });
        }
        break;
    }
    return ink;
  };

  const rule = (doc: Doc, x1: number, x2: number, cy: number): void => {
    const mid = (x1 + x2) / 2;
    switch (spec.rule) {
      case 'flourish':
        segment(doc, x1 + 3, cy, mid - 8, cy, UI.borderStrong, 0.8);
        segment(doc, mid + 8, cy, x2 - 3, cy, UI.borderStrong, 0.8);
        diamond(doc, mid, cy, 3.4, { fill: UI.accent });
        for (const side of [-1, 1]) {
          circle(doc, mid + side * 11.5, cy, 1.1, { fill: UI.accent });
          circle(doc, side < 0 ? x1 + 1.5 : x2 - 1.5, cy, 1.5, { fill: UI.borderStrong });
        }
        break;
      case 'diamond':
        segment(doc, x1, cy, mid - 7, cy, UI.borderStrong, 0.6);
        segment(doc, mid + 7, cy, x2, cy, UI.borderStrong, 0.6);
        diamond(doc, mid, cy, 2.6, { fill: UI.accent });
        break;
      case 'tech':
        segment(doc, x1, cy, x2, cy, UI.border, 0.7);
        segment(doc, x1, cy, Math.min(x2, x1 + 26), cy, UI.primary, 1.6);
        rectP(doc, x2 - 5, cy - 2, 5, 4, { fill: UI.primary });
        break;
      case 'neon':
        for (const [lw, opacity] of [[5, 0.07], [2.8, 0.14]] as const) segment(doc, x1, cy, x2, cy, UI.primary, lw, undefined, opacity);
        segment(doc, x1, cy, x2, cy, UI.ink, 0.9);
        break;
      case 'dots': {
        const colors = [UI.primary, UI.accent, UI.primaryLine];
        const count = Math.max(3, Math.floor((x2 - x1) / 12));
        for (let i = 0; i < count; i += 1) circle(doc, x1 + 4 + (i * (x2 - x1 - 8)) / Math.max(1, count - 1), cy, 1.7, { fill: colors[i % colors.length]! });
        break;
      }
      case 'dash':
        segment(doc, x1, cy, x2, cy, UI.ink, 1.6, [5, 3]);
        break;
      case 'vine': {
        const wave = (px: number) => cy + Math.sin((px - x1) / 5) * 1.5;
        const pts: Pt[] = [];
        for (let px = x1; px <= x2; px += 3) pts.push({ x: px, y: wave(px) });
        polyline(doc, pts, { stroke: UI.borderStrong, lw: 0.9 });
        for (let px = x1 + 10; px < x2 - 12; px += 22) {
          leafShape(doc, px, wave(px), 6, -45, { fill: UI.primary, fo: 0.85 });
          leafShape(doc, px + 9, wave(px + 9), 6, 45, { fill: UI.primary, fo: 0.85 });
        }
        break;
      }
      case 'rivets':
        segment(doc, x1, cy, x2, cy, UI.borderStrong, 1.8);
        segment(doc, x1, cy + 1.5, x2, cy + 1.5, UI.dark, 0.6, undefined, 0.6);
        for (let px = x1 + 6; px < x2; px += 14) circle(doc, px, cy, 1.1, { fill: UI.accent, stroke: UI.dark, lw: 0.3, so: 0.6 });
        break;
      default:
        segment(doc, x1, cy, x2, cy, UI.border, 0.8);
        break;
    }
  };

  // Wax seal: scalloped disc with an engraved ring; the caller puts initials on top.
  const seal = (doc: Doc, cx: number, cy: number, r: number, color: string): void => {
    for (let i = 0; i < 10; i += 1) {
      const angle = (i / 10) * TAU;
      circle(doc, cx + Math.cos(angle) * r * 0.8, cy + Math.sin(angle) * r * 0.8, r * 0.24, { fill: color });
    }
    circle(doc, cx, cy, r * 0.88, { fill: color });
    circle(doc, cx, cy, r * 0.62, { stroke: mix(color, '#000000', 0.28), lw: 0.7 });
  };

  const colors: readonly string[] = plain ? chartColors : [UI.primary, UI.accent, UI.success, UI.danger, UI.link];
  const accentFor = (text: string) => colors[hashString(text) % colors.length]!;
  const soft = (color: string, amount = 0.86) => (plain ? tint(color, amount) : mix(UI.surface, color, spec.dark ? 0.28 : 0.16));
  const tone = (color: string) => (plain ? color : spec.dark ? mix(color, UI.bg, 0.72) : mix(color, UI.surfaceAlt, 0.4));
  const clip = (doc: Doc, x: number, y: number, w: number, h: number, r: number): void => {
    if (plain) {
      clipRounded(doc, x, y, w, h, r);
      return;
    }
    shapePath(doc, spec.shape, x, y, w, h, Math.min(r * spec.radius, w / 2, h / 2));
    doc.clip();
  };

  return {
    skin, spec, plain, UI, T, tones: plain ? plainTones : skinTones(spec), fs: kitFs, display, caps, onSolid,
    rrect: skinRect, shadow: skinShadow, panel, button, rule, seal,
    backdrop: (doc, x, y, w, h) => paintBackdrop(doc, skin, spec, x, y, w, h),
    frame: (doc, x, y, w, h) => paintFrame(doc, spec, x, y, w, h),
    inset: plain ? 0 : frameInsets[spec.frame],
    colors, accentAt: accentFor, soft, tone, clip,
  };
}

type IconKind =
  | 'home' | 'map' | 'list' | 'bell' | 'user' | 'cog' | 'grid' | 'search' | 'plus' | 'edit' | 'trash' | 'share' | 'filter'
  | 'refresh' | 'chart' | 'building' | 'mail' | 'people' | 'star' | 'heart' | 'check' | 'chevR' | 'chevL' | 'chevD' | 'eye'
  | 'lock' | 'menu' | 'more' | 'close' | 'info' | 'bolt' | 'shield';

// Glyph-free pictograms drawn in a [-1, 1] box around (cx, cy).
function drawIcon(doc: Doc, kind: IconKind, cx: number, cy: number, size: number, color: string, lw = 1.25): void {
  const r = size / 2;
  const X = (u: number) => cx + u * r;
  const Y = (v: number) => cy + v * r;
  const trace = (pts: [number, number][], close = false) => {
    doc.moveTo(X(pts[0]![0]), Y(pts[0]![1]));
    for (const [u, v] of pts.slice(1)) doc.lineTo(X(u), Y(v));
    if (close) doc.closePath();
  };
  const stroke = (pts: [number, number][], close = false) => {
    trace(pts, close);
    doc.stroke();
  };
  const dot = (u: number, v: number, radius: number) => {
    doc.circle(X(u), Y(v), radius * r).fill();
  };
  doc.save();
  doc.strokeColor(color).fillColor(color).lineWidth(lw).lineCap('round').lineJoin('round');
  switch (kind) {
    case 'home':
      stroke([[-1, -0.05], [0, -0.92], [1, -0.05]]);
      stroke([[-0.68, -0.28], [-0.68, 0.88], [0.68, 0.88], [0.68, -0.28]]);
      stroke([[-0.2, 0.88], [-0.2, 0.3], [0.2, 0.3], [0.2, 0.88]]);
      break;
    case 'map':
      doc.circle(X(0), Y(-0.3), 0.58 * r).stroke();
      stroke([[-0.5, 0.12], [0, 0.95], [0.5, 0.12]]);
      dot(0, -0.3, 0.2);
      break;
    case 'list':
      for (const v of [-0.6, 0, 0.6]) {
        stroke([[-0.22, v], [0.95, v]]);
        dot(-0.85, v, 0.14);
      }
      break;
    case 'bell':
      doc.moveTo(X(-0.72), Y(0.52)).lineTo(X(-0.72), Y(0.15)).bezierCurveTo(X(-0.72), Y(-1), X(0.72), Y(-1), X(0.72), Y(0.15)).lineTo(X(0.72), Y(0.52)).closePath().stroke();
      stroke([[-0.26, 0.86], [0.26, 0.86]]);
      break;
    case 'user':
      doc.circle(X(0), Y(-0.42), 0.36 * r).stroke();
      doc.moveTo(X(-0.85), Y(0.92)).bezierCurveTo(X(-0.85), Y(0.12), X(0.85), Y(0.12), X(0.85), Y(0.92)).stroke();
      break;
    case 'cog':
      doc.circle(X(0), Y(0), 0.3 * r).stroke();
      doc.circle(X(0), Y(0), 0.62 * r).stroke();
      for (let i = 0; i < 8; i += 1) {
        const a = (i * Math.PI) / 4;
        stroke([[Math.cos(a) * 0.68, Math.sin(a) * 0.68], [Math.cos(a) * 0.98, Math.sin(a) * 0.98]]);
      }
      break;
    case 'grid':
      for (const [u, v] of [[-0.92, -0.92], [0.08, -0.92], [-0.92, 0.08], [0.08, 0.08]] as [number, number][]) {
        doc.roundedRect(X(u), Y(v), 0.84 * r, 0.84 * r, 0.18 * r).stroke();
      }
      break;
    case 'search':
      doc.circle(X(-0.15), Y(-0.15), 0.62 * r).stroke();
      stroke([[0.3, 0.3], [0.95, 0.95]]);
      break;
    case 'plus':
      stroke([[-0.8, 0], [0.8, 0]]);
      stroke([[0, -0.8], [0, 0.8]]);
      break;
    case 'edit':
      stroke([[-0.82, 0.82], [-0.7, 0.28], [0.4, -0.82], [0.82, -0.4], [-0.28, 0.7]], true);
      stroke([[0.14, -0.56], [0.56, -0.14]]);
      break;
    case 'trash':
      stroke([[-0.88, -0.5], [0.88, -0.5]]);
      stroke([[-0.28, -0.5], [-0.28, -0.88], [0.28, -0.88], [0.28, -0.5]]);
      stroke([[-0.62, -0.5], [-0.52, 0.92], [0.52, 0.92], [0.62, -0.5]]);
      stroke([[-0.2, -0.12], [-0.2, 0.6]]);
      stroke([[0.2, -0.12], [0.2, 0.6]]);
      break;
    case 'share':
      stroke([[0.6, -0.62], [-0.6, 0], [0.6, 0.62]]);
      for (const [u, v] of [[0.6, -0.62], [-0.6, 0], [0.6, 0.62]] as [number, number][]) dot(u, v, 0.3);
      break;
    case 'filter':
      stroke([[-0.92, -0.72], [0.92, -0.72], [0.16, 0.12], [0.16, 0.86], [-0.16, 0.62], [-0.16, 0.12]], true);
      break;
    case 'refresh': {
      const a0 = -0.3 * Math.PI;
      const a1 = a0 + 1.5 * Math.PI;
      const rad = 0.7 * r;
      doc.moveTo(cx + Math.cos(a0) * rad, cy + Math.sin(a0) * rad);
      arcTo(doc, cx, cy, rad, a0, a1);
      doc.stroke();
      arrowHead(doc, cx + Math.cos(a1) * rad + Math.cos(a1 + Math.PI / 2) * r * 0.32, cy + Math.sin(a1) * rad + Math.sin(a1 + Math.PI / 2) * r * 0.32, a1 + Math.PI / 2, color, r * 0.75);
      break;
    }
    case 'chart':
      for (const [u, top] of [[-0.88, 0.1], [-0.2, -0.45], [0.48, -0.92]] as [number, number][]) doc.roundedRect(X(u), Y(top), 0.42 * r, (0.92 - top) * r, 0.1 * r).fill();
      break;
    case 'building':
      doc.roundedRect(X(-0.62), Y(-0.92), 1.24 * r, 1.84 * r, 0.12 * r).stroke();
      for (const [u, v] of [[-0.34, -0.64], [0.08, -0.64], [-0.34, -0.2], [0.08, -0.2]] as [number, number][]) doc.rect(X(u), Y(v), 0.26 * r, 0.22 * r).fill();
      doc.rect(X(-0.14), Y(0.4), 0.28 * r, 0.52 * r).fill();
      break;
    case 'mail':
      doc.roundedRect(X(-0.95), Y(-0.66), 1.9 * r, 1.32 * r, 0.2 * r).stroke();
      stroke([[-0.88, -0.5], [0, 0.16], [0.88, -0.5]]);
      break;
    case 'people':
      doc.circle(X(-0.34), Y(-0.4), 0.3 * r).stroke();
      doc.circle(X(0.52), Y(-0.3), 0.25 * r).stroke();
      doc.moveTo(X(-0.95), Y(0.88)).bezierCurveTo(X(-0.95), Y(0.08), X(0.27), Y(0.08), X(0.27), Y(0.88)).stroke();
      doc.moveTo(X(0.4), Y(0.18)).bezierCurveTo(X(0.8), Y(0.02), X(1), Y(0.4), X(1), Y(0.88)).stroke();
      break;
    case 'star': {
      for (let i = 0; i < 10; i += 1) {
        const a = -Math.PI / 2 + (i * Math.PI) / 5;
        const rad = i % 2 === 0 ? 0.98 : 0.42;
        if (i === 0) doc.moveTo(X(Math.cos(a) * rad), Y(Math.sin(a) * rad));
        else doc.lineTo(X(Math.cos(a) * rad), Y(Math.sin(a) * rad));
      }
      doc.closePath().fill();
      break;
    }
    case 'heart':
      doc.moveTo(X(0), Y(0.88)).bezierCurveTo(X(-1.15), Y(0.05), X(-0.75), Y(-0.9), X(0), Y(-0.3)).bezierCurveTo(X(0.75), Y(-0.9), X(1.15), Y(0.05), X(0), Y(0.88)).fill();
      break;
    case 'check':
      stroke([[-0.75, 0.05], [-0.22, 0.6], [0.78, -0.55]]);
      break;
    case 'chevR':
      stroke([[-0.3, -0.75], [0.45, 0], [-0.3, 0.75]]);
      break;
    case 'chevL':
      stroke([[0.3, -0.75], [-0.45, 0], [0.3, 0.75]]);
      break;
    case 'chevD':
      stroke([[-0.75, -0.3], [0, 0.45], [0.75, -0.3]]);
      break;
    case 'eye':
      doc.moveTo(X(-1), Y(0)).bezierCurveTo(X(-0.45), Y(-0.85), X(0.45), Y(-0.85), X(1), Y(0)).bezierCurveTo(X(0.45), Y(0.85), X(-0.45), Y(0.85), X(-1), Y(0)).stroke();
      dot(0, 0, 0.3);
      break;
    case 'lock':
      doc.roundedRect(X(-0.7), Y(-0.1), 1.4 * r, 1.0 * r, 0.2 * r).stroke();
      doc.moveTo(X(-0.42), Y(-0.1)).lineTo(X(-0.42), Y(-0.45)).bezierCurveTo(X(-0.42), Y(-1.02), X(0.42), Y(-1.02), X(0.42), Y(-0.45)).lineTo(X(0.42), Y(-0.1)).stroke();
      break;
    case 'menu':
      for (const v of [-0.6, 0, 0.6]) stroke([[-0.85, v], [0.85, v]]);
      break;
    case 'more':
      dot(0, -0.62, 0.17);
      dot(0, 0, 0.17);
      dot(0, 0.62, 0.17);
      break;
    case 'close':
      stroke([[-0.62, -0.62], [0.62, 0.62]]);
      stroke([[0.62, -0.62], [-0.62, 0.62]]);
      break;
    case 'info':
      doc.circle(X(0), Y(0), 0.92 * r).stroke();
      stroke([[0, -0.02], [0, 0.46]]);
      dot(0, -0.4, 0.13);
      break;
    case 'bolt':
      doc.moveTo(X(0.2), Y(-0.95)).lineTo(X(-0.62), Y(0.14)).lineTo(X(-0.06), Y(0.14)).lineTo(X(-0.2), Y(0.95)).lineTo(X(0.62), Y(-0.2)).lineTo(X(0.06), Y(-0.2)).closePath().fill();
      break;
    case 'shield':
      doc.moveTo(X(0), Y(-0.95)).lineTo(X(0.82), Y(-0.6))
        .bezierCurveTo(X(0.82), Y(0.3), X(0.5), Y(0.7), X(0), Y(0.98))
        .bezierCurveTo(X(-0.5), Y(0.7), X(-0.82), Y(0.3), X(-0.82), Y(-0.6))
        .closePath().stroke();
      break;
  }
  doc.restore();
}

const iconRules: [RegExp, IconKind][] = [
  [/start|główn|dom\b|home|pulpit|przegl/i, 'home'],
  [/map|świat|teren|okolic/i, 'map'],
  [/wiosk|budyn|buduj|miast|zamek|baz/i, 'building'],
  [/raport|wiadom|poczt|mail|czat|chat|skrzyn/i, 'mail'],
  [/powiad|dzwon|alert|przypom/i, 'bell'],
  [/sojusz|plemi|zesp|grup|ludzie|gracz|klan|znajom/i, 'people'],
  [/profil|konto|użytk|osob|ja\b/i, 'user'],
  [/ustaw|konfig|opcj|więcej|wiecej/i, 'cog'],
  [/ranking|statyst|wykres|analit|wynik|punkt/i, 'chart'],
  [/szuk|znajd/i, 'search'],
  [/doda|nowy|nowa|nowe|utwórz|plus/i, 'plus'],
  [/edyt|zmie/i, 'edit'],
  [/usu|kosz/i, 'trash'],
  [/udost|wyślij|wyslij/i, 'share'],
  [/filtr|sortuj/i, 'filter'],
  [/odśw|odsw|synch|powtórz/i, 'refresh'],
  [/list|zadan|lista|kolejk/i, 'list'],
  [/ulubion|obserw/i, 'star'],
  [/bezpiecz|ochron|zabezp/i, 'shield'],
  [/atak|bitw|walk|szybk|energi/i, 'bolt'],
];
const iconFallback: IconKind[] = ['home', 'grid', 'bell', 'user', 'cog', 'list'];

function iconFor(text: string, index: number): IconKind {
  for (const [pattern, icon] of iconRules) if (pattern.test(text)) return icon;
  return iconFallback[index % iconFallback.length]!;
}

function drawStatusGlyph(doc: Doc, k: Kit, kind: StatusKind, cx: number, cy: number, r: number): void {
  const { solid, on } = k.tones[kind];
  circle(doc, cx, cy, r, { fill: solid });
  doc.save();
  doc.strokeColor(on).fillColor(on).lineWidth(r * 0.2).lineCap('round').lineJoin('round');
  if (kind === 'info') {
    doc.moveTo(cx, cy - r * 0.05).lineTo(cx, cy + r * 0.5).stroke();
    doc.circle(cx, cy - r * 0.45, r * 0.14).fill();
  } else if (kind === 'warning') {
    doc.moveTo(cx, cy - r * 0.5).lineTo(cx, cy + r * 0.1).stroke();
    doc.circle(cx, cy + r * 0.48, r * 0.14).fill();
  } else if (kind === 'success') {
    doc.moveTo(cx - r * 0.42, cy + r * 0.02).lineTo(cx - r * 0.1, cy + r * 0.36).lineTo(cx + r * 0.46, cy - r * 0.32).stroke();
  } else {
    doc.moveTo(cx - r * 0.34, cy - r * 0.34).lineTo(cx + r * 0.34, cy + r * 0.34).stroke();
    doc.moveTo(cx + r * 0.34, cy - r * 0.34).lineTo(cx - r * 0.34, cy + r * 0.34).stroke();
  }
  doc.restore();
}

function hotName(el: El): string {
  const label = el.label || el.value;
  const list = (separator: string) => el.items.filter(Boolean).slice(0, 5).join(separator);
  switch (el.type) {
    case 'input': return label ? `Pole: ${label}` : 'Pole tekstowe';
    case 'password': return el.label || 'Hasło';
    case 'search': return el.label ? `Wyszukiwarka: ${el.label}` : 'Wyszukiwarka';
    case 'button': return label ? `Przycisk: ${label}` : 'Przycisk';
    case 'link': return label ? `Link: ${label}` : 'Link';
    case 'select': return label ? `Lista wyboru: ${el.label || el.value}` : 'Lista wyboru';
    case 'checkbox': return label ? `Pole wyboru: ${label}` : 'Pole wyboru';
    case 'switch': return label ? `Przełącznik: ${label}` : 'Przełącznik';
    case 'radio': return label ? `Opcja: ${label}` : 'Opcja';
    case 'tabs': return `Zakładki: ${list(' / ') || label}`;
    case 'chips': return `Filtry: ${list(', ') || label}`;
    case 'nav': return `Nawigacja: ${list(' / ') || label}`;
    default: return label || el.type;
  }
}

const hotTypes = new Set<string>(['input', 'password', 'search', 'button', 'link', 'select', 'checkbox', 'switch', 'radio', 'tabs', 'chips', 'nav']);

function normalizeElements(raw: unknown, m: Measure, k: Kit): El[] {
  const { T } = k;
  const known = new Set<string>([
    'heading', 'text', 'input', 'password', 'button', 'link', 'checkbox', 'switch', 'radio', 'select', 'tabs', 'list', 'cards', 'image', 'chart', 'nav',
    'chips', 'divider', 'stat', 'code', 'progress', 'table', 'avatar', 'search', 'banner', 'map', 'toolbar',
  ]);
  const list = Array.isArray(raw) ? raw : [];
  const result: El[] = [];
  for (const item of list.slice(0, 40)) {
    if (!item || typeof item !== 'object') continue;
    const source = item as Record<string, unknown>;
    const type = (known.has(String(source.type)) ? source.type : 'text') as El['type'];
    const clean = (value: unknown) => m.clean(String(value ?? ''), T.sm);
    result.push({
      type,
      label: type === 'code' ? m.raw(String(source.label ?? ''), T.mono) : clean(source.label),
      value: clean(source.value),
      items: (Array.isArray(source.items) ? source.items : []).slice(0, 12).map((entry) => (type === 'code' ? m.raw(String(entry ?? ''), T.mono) : clean(entry))),
      variant: typeof source.variant === 'string' ? source.variant : '',
    });
  }
  return result;
}

const splitCells = (text: string): string[] => text.split('|').map((part) => part.trim());

// ───────────────────────────── mockups: element blocks ─────────────────────────────

function buildHeading(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, T } = k;
  const style = env.compact ? k.display(16, true) : T.heading;
  const title = m.wrap(k.caps(el.label || el.value), style, w, 2);
  const sub = el.label && el.value ? m.wrap(el.value, T.sm, w, 2) : [];
  const lineH = style.size * 1.2;
  const ruled = !k.plain && k.spec.rule !== 'line';
  const h = title.length * lineH + (sub.length ? 3 + sub.length * 12.8 : 0) + 1 + (ruled ? 8 : 0);
  return {
    h,
    paint(doc, fonts, x, y) {
      title.forEach((line, i) => drawText(doc, fonts, line, x, y + lineH / 2 + i * lineH, style, UI.ink));
      sub.forEach((line, i) => drawText(doc, fonts, line, x, y + title.length * lineH + 3 + 6.4 + i * 12.8, T.sm, UI.muted));
      if (ruled) k.rule(doc, x, x + w, y + h - 3.5);
    },
  };
}

function buildParagraph(el: El, w: number, env: BuildEnv): Block {
  const { UI, T } = env.k;
  const lines = env.m.wrap(el.label || el.value, T.sm, w, 3);
  return {
    h: lines.length * 13 + 1,
    paint(doc, fonts, x, y) {
      lines.forEach((line, i) => drawText(doc, fonts, line, x, y + 6.5 + i * 13, T.sm, UI.text));
    },
  };
}

type FieldKind = 'input' | 'password' | 'select' | 'search';

function buildField(el: El, w: number, env: BuildEnv, kind: FieldKind): Block {
  const { m, k } = env;
  const { UI, T, rrect } = k;
  const label = kind === 'search' ? '' : m.fit(el.label, T.xsBold, w);
  const labelH = label ? 14.5 : 0;
  const fh = kind === 'search' ? 28 : 30;
  const left = kind === 'search' ? 27 : 10;
  const right = kind === 'password' ? 28 : kind === 'select' ? 24 : 10;
  const source = kind === 'search' ? el.value || el.label || 'Szukaj…' : el.value;
  const text = m.fit(source, T.field, Math.max(10, w - left - right));
  const dots = Math.max(0, Math.min(el.value.length || 8, 12, Math.floor((w - left - right) / 6.2)));
  return {
    h: labelH + fh,
    hots: hotTypes.has(el.type) ? [{ x: w - 4, y: labelH + 1.5, name: hotName(el) }] : undefined,
    paint(doc, fonts, x, y) {
      if (label) drawText(doc, fonts, label, x, y + 5.5, T.xsBold, UI.text);
      const fy = y + labelH;
      rrect(doc, x, fy, w, fh, kind === 'search' ? fh / 2 : 7, { fill: UI.surface, stroke: UI.borderStrong, lw: 1 });
      const cy = fy + fh / 2;
      if (kind === 'search') drawIcon(doc, 'search', x + 14, cy, 10.5, UI.faint, 1.3);
      if (kind === 'password') {
        for (let i = 0; i < dots; i += 1) circle(doc, x + left + 2 + i * 6.2, cy, 1.9, { fill: UI.text });
        drawIcon(doc, 'eye', x + w - 15, cy, 12.5, UI.faint, 1.2);
      } else if (kind === 'select') {
        drawText(doc, fonts, text, x + left, cy, T.field, UI.ink);
        drawIcon(doc, 'chevD', x + w - 14, cy, 8, UI.muted, 1.4);
      } else {
        drawText(doc, fonts, text, x + left, cy, T.field, UI.faint);
      }
    },
  };
}

function buildButton(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, fs } = k;
  const ghost = el.variant === 'ghost';
  const tv = env.device === 'tv';
  const h = ghost ? 24 : tv ? 36 : 32;
  const style = fs(tv ? 11.4 : 10.6, true);
  const text = m.fit(k.caps(el.label || el.value || 'Przycisk'), style, w - 20);
  const bw = env.compact ? Math.min(w, m.width(text, style) + 36) : w;
  const variant = (['secondary', 'danger', 'ghost'].includes(el.variant) ? el.variant : 'primary') as ButtonVariant | 'ghost';
  const focused = env.focus === el;
  return {
    h,
    w: bw,
    hots: [{ x: ghost ? bw / 2 + m.width(text, style) / 2 + 9 : bw - 4, y: ghost ? 1 : 1.5, name: hotName(el) }],
    paint(doc, fonts, x, y) {
      const bx = env.compact ? x : x + (w - bw) / 2;
      const cx = bx + bw / 2;
      if (focused) {
        // The focus ring of a console / TV interface: a halo and a thin outline around the selected action.
        const ring = k.plain ? UI.primary : UI.accent;
        k.rrect(doc, bx - 6, y - 6, bw + 12, h + 12, 13, { stroke: ring, lw: 4, so: 0.18 });
        k.rrect(doc, bx - 3.2, y - 3.2, bw + 6.4, h + 6.4, 10, { stroke: ring, lw: 1.5 });
      }
      const ink = variant === 'ghost' ? UI.link : k.button(doc, bx, y, bw, h, variant);
      drawText(doc, fonts, text, cx, y + h / 2, style, ink, 'center');
    },
  };
}

function buildLink(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, T } = k;
  const text = m.fit(el.label || el.value || 'Link', T.sm, w - 16);
  const tw = m.width(text, T.sm);
  return {
    h: 16,
    w: env.compact ? tw : w,
    hots: [{ x: Math.min(w - 4, (env.compact ? tw : w / 2 + tw / 2) + 9), y: 1, name: hotName(el) }],
    paint(doc, fonts, x, y) {
      const left = env.compact ? x : x + (w - tw) / 2;
      drawText(doc, fonts, text, left, y + 8, T.sm, UI.link);
      segment(doc, left, y + 13.4, left + tw, y + 13.4, UI.link, 0.7);
    },
  };
}

function buildChoice(el: El, w: number, env: BuildEnv, kind: 'checkbox' | 'radio'): Block {
  const { m, k } = env;
  const { UI, T, rrect } = k;
  const on = el.variant === 'on';
  const label = m.fit(el.label || el.value, T.sm, w - 24 - 16);
  const sub = el.label && el.value ? m.fit(el.value, T.xs, w - 24) : '';
  const tw = m.width(label, T.sm);
  return {
    h: sub ? 31 : 20,
    hots: [{ x: Math.min(w - 4, 24 + tw + 11), y: 10, name: hotName(el) }],
    paint(doc, fonts, x, y) {
      const cy = y + 10;
      if (kind === 'checkbox') {
        rrect(doc, x, cy - 7, 14, 14, 4, on ? { fill: UI.primary } : { fill: UI.surface, stroke: UI.borderStrong, lw: 1.2 });
        if (on) polyline(doc, [{ x: x + 3.4, y: cy + 0.2 }, { x: x + 6, y: cy + 2.9 }, { x: x + 10.8, y: cy - 2.6 }], { stroke: UI.onPrimary, lw: 1.7 });
      } else {
        circle(doc, x + 7, cy, on ? 6.2 : 6.4, { fill: UI.surface, stroke: on ? UI.primary : UI.borderStrong, lw: on ? 1.6 : 1.2 });
        if (on) {
          if (k.spec.seal) k.seal(doc, x + 7, cy, 3.9, UI.primary);
          else circle(doc, x + 7, cy, 3.4, { fill: UI.primary });
        }
      }
      drawText(doc, fonts, label, x + 22, cy, T.sm, UI.ink);
      if (sub) drawText(doc, fonts, sub, x + 22, cy + 11.5, T.xs, UI.muted);
    },
  };
}

function buildSwitchGroup(group: El[], w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, T, rrect } = k;
  const rows = group.map((el) => {
    const label = m.fit(el.label || el.value, T.sm, w - 20 - 28 - 30);
    const sub = el.label && el.value ? m.fit(el.value, T.xs, w - 20 - 28 - 16) : '';
    return { el, label, sub, h: sub ? 38 : 30, on: el.variant === 'on' };
  });
  const total = rows.reduce((acc, row) => acc + row.h, 0);
  const hots: Hot[] = [];
  let offset = 0;
  for (const row of rows) {
    hots.push({ x: w - 10 - 28 - 12, y: offset + row.h / 2 - (row.sub ? 5 : 0), name: hotName(row.el) });
    offset += row.h;
  }
  return {
    h: total,
    hots,
    paint(doc, fonts, x, y) {
      k.panel(doc, x, y, w, total, 8, { fill: UI.surface, stroke: UI.border, lw: 1 });
      let top = y;
      rows.forEach((row, i) => {
        const cy = top + row.h / 2;
        if (i > 0) segment(doc, x + 10, top, x + w - 10, top, UI.border, 0.8);
        drawText(doc, fonts, row.label, x + 10, row.sub ? cy - 5.5 : cy, T.sm, UI.ink);
        if (row.sub) drawText(doc, fonts, row.sub, x + 10, cy + 6.5, T.xs, UI.muted);
        const tx = x + w - 10 - 28;
        rrect(doc, tx, cy - 8, 28, 16, 8, { fill: row.on ? UI.primary : UI.borderStrong });
        const knobX = row.on ? tx + 28 - 8 : tx + 8;
        if (k.plain || k.spec.radius >= 0.9) circle(doc, knobX, cy, 6.2, { fill: UI.knob });
        else rrect(doc, knobX - 6.2, cy - 6.2, 12.4, 12.4, 6.2, { fill: UI.knob });
        top += row.h;
      });
    },
  };
}

function buildTabs(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, T, rrect } = k;
  const items = el.items.filter(Boolean).slice(0, 5);
  if (!items.length) items.push(el.label || 'Zakładka');
  const activeIndex = Math.max(0, items.findIndex((item) => item.toLowerCase() === el.value.toLowerCase()));
  const cell = (w - 6) / items.length;
  const labels = items.map((item, i) => m.fit(k.caps(item), i === activeIndex ? T.smBold : T.sm, cell - 8));
  return {
    h: 28,
    hots: [{ x: w - 3, y: 1.5, name: hotName({ ...el, items }) }],
    paint(doc, fonts, x, y) {
      rrect(doc, x, y, w, 28, 8, { fill: UI.track });
      items.forEach((_, i) => {
        const cx = x + 3 + cell * i;
        if (i === activeIndex) {
          rrect(doc, cx, y + 4.1, cell, 22, 6, { fill: UI.dark, fo: 0.08 });
          rrect(doc, cx, y + 3, cell, 22, 6, { fill: UI.surface });
          if (!k.plain) rectP(doc, cx + 5, y + 22, cell - 10, 1.8, { fill: UI.primary });
        }
        drawText(doc, fonts, labels[i]!, cx + cell / 2, y + 14, i === activeIndex ? T.smBold : T.sm, i === activeIndex ? UI.ink : UI.muted, 'center');
      });
    },
  };
}

function buildChips(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, T, rrect } = k;
  const items = el.items.filter(Boolean).slice(0, 10);
  if (!items.length) items.push(el.label || 'Filtr');
  const explicit = items.findIndex((item) => item.toLowerCase() === el.value.toLowerCase());
  const activeIndex = explicit >= 0 ? explicit : 0;
  const rows: { x: number; w: number; text: string; index: number }[][] = [[]];
  let cursor = 0;
  items.forEach((item, index) => {
    const style = index === activeIndex ? T.smBold : T.sm;
    const text = m.fit(k.caps(item), style, w - 16);
    const cw = m.width(text, style) + 18;
    if (cursor > 0 && cursor + cw > w) {
      rows.push([]);
      cursor = 0;
    }
    rows[rows.length - 1]!.push({ x: cursor, w: cw, text, index });
    cursor += cw + 6;
  });
  const visible = rows.slice(0, 3);
  const widest = Math.max(...visible[0]!.map((chip) => chip.x + chip.w));
  return {
    h: visible.length * 24 - 4,
    hots: [{ x: Math.min(w - 3, widest - 2), y: 1, name: hotName({ ...el, items }) }],
    paint(doc, fonts, x, y) {
      visible.forEach((row, r) => {
        for (const chip of row) {
          const active = chip.index === activeIndex;
          const top = y + r * 24;
          rrect(doc, x + chip.x, top, chip.w, 20, 10, active ? { fill: UI.primary } : { fill: UI.surface, stroke: UI.borderStrong, lw: 1 });
          drawText(doc, fonts, chip.text, x + chip.x + chip.w / 2, top + 10, active ? T.smBold : T.sm, active ? UI.onPrimary : UI.text, 'center');
        }
      });
    },
  };
}

function buildProgress(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, T, rrect } = k;
  const parsed = Number.parseFloat(el.value.replace(',', '.').replace(/[^\d.\-]/g, ''));
  const percent = clamp(Number.isFinite(parsed) ? parsed : 0, 0, 100);
  const pct = `${Math.round(percent)}%`;
  const label = m.fit(el.label, T.sm, w - m.width(pct, T.smBold) - 10);
  return {
    h: 26,
    paint(doc, fonts, x, y) {
      drawText(doc, fonts, label, x, y + 6, T.sm, UI.text);
      drawText(doc, fonts, pct, x + w, y + 6, T.smBold, UI.ink, 'right');
      rrect(doc, x, y + 16.5, w, 7, 3.5, { fill: UI.track });
      if (percent > 0) {
        const fillW = Math.max(7, (w * percent) / 100);
        rrect(doc, x, y + 16.5, fillW, 7, 3.5, { fill: percent >= 100 ? UI.success : UI.primary });
      }
    },
  };
}

function buildDivider(el: El, w: number, env: BuildEnv): Block {
  const { k } = env;
  const { UI, T } = k;
  const text = env.m.fit(k.caps(el.label), T.xs, w - 40);
  const tw = text ? env.m.width(text, T.xs) + 14 : 0;
  const ornate = !k.plain && k.spec.rule !== 'line';
  return {
    h: ornate ? 16 : 14,
    paint(doc, fonts, x, y) {
      const cy = y + (ornate ? 8 : 7);
      if (!text) {
        if (ornate) k.rule(doc, x, x + w, cy);
        else segment(doc, x, cy, x + w, cy, UI.border, 1);
        return;
      }
      segment(doc, x, cy, x + (w - tw) / 2, cy, UI.border, 1);
      segment(doc, x + (w + tw) / 2, cy, x + w, cy, UI.border, 1);
      drawText(doc, fonts, text, x + w / 2, cy, T.xs, UI.faint, 'center');
    },
  };
}

function buildAvatar(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, T, fs } = k;
  const name = m.fit(el.label || el.value, T.mdBold, w - 44);
  const role = el.label && el.value ? m.fit(el.value, T.xs, w - 44) : '';
  const color = k.accentAt(el.label || el.value);
  return {
    h: 36,
    paint(doc, fonts, x, y) {
      if (k.spec.seal) k.seal(doc, x + 15, y + 18, 15, color);
      else circle(doc, x + 15, y + 18, 15, { fill: color });
      drawText(doc, fonts, initialsOf(el.label || el.value), x + 15, y + 18, fs(10.4, true), k.plain ? UI.onPrimary : k.onSolid(color), 'center');
      drawText(doc, fonts, name, x + 38, role ? y + 12.5 : y + 18, T.mdBold, UI.ink);
      if (role) drawText(doc, fonts, role, x + 38, y + 25, T.xs, UI.muted);
    },
  };
}

function buildBanner(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { fs, rrect } = k;
  const kind: StatusKind = el.variant === 'success' || el.variant === 'warning' || el.variant === 'danger' ? el.variant : 'info';
  const tone = k.tones[kind];
  const style = fs(9.6);
  const lines = m.wrap([el.label, el.value].filter(Boolean).join(' — ') || 'Informacja', style, w - 44, 3);
  const h = Math.max(32, lines.length * 12.6 + 17);
  return {
    h,
    paint(doc, fonts, x, y) {
      rrect(doc, x, y, w, h, 8, { fill: tone.fill, stroke: tone.line, lw: 1 });
      drawStatusGlyph(doc, k, kind, x + 18, y + h / 2, 7.6);
      const top = y + h / 2 - ((lines.length - 1) * 12.6) / 2;
      lines.forEach((line, i) => drawText(doc, fonts, line, x + 32, top + i * 12.6, style, tone.text));
    },
  };
}

function buildToolbar(el: El, w: number, env: BuildEnv): Block {
  const { UI, rrect } = env.k;
  const items = el.items.filter(Boolean).slice(0, 8);
  if (!items.length) items.push(el.label || 'Edytuj');
  const gap = 6;
  const capacity = Math.max(1, Math.floor((w + gap) / (24 + gap)));
  const shown = items.length > capacity ? items.slice(0, capacity - 1) : items;
  const overflow = items.length > capacity;
  const count = shown.length + (overflow ? 1 : 0);
  const size = clamp((w - gap * (count - 1)) / count, 20, 28);
  return {
    h: size,
    paint(doc, fonts, x, y) {
      for (let i = 0; i < count; i += 1) {
        const bx = x + i * (size + gap);
        rrect(doc, bx, y, size, size, 7, { fill: UI.surface, stroke: UI.border, lw: 1 });
        const cx = bx + size / 2;
        const cy = y + size / 2;
        if (overflow && i === count - 1) drawIcon(doc, 'more', cx, cy, size * 0.5, UI.muted, 1.2);
        else drawIcon(doc, iconFor(shown[i]!, i + 3), cx, cy, size * 0.5, UI.text, 1.25);
      }
    },
  };
}

function buildList(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, T, fs, rrect } = k;
  const rows = el.items.filter(Boolean).slice(0, 8).map((item) => {
    const [title = '', sub = ''] = splitCells(item);
    return { title, sub };
  });
  if (!rows.length) rows.push({ title: el.label || 'Pozycja', sub: '' });
  const header = el.label && el.items.length ? m.fit(el.label, T.smBold, w) : '';
  const headerH = header ? 18 : 0;
  const rowH = rows.some((row) => row.sub) ? 38 : 30;
  const textW = w - 44 - 24;
  const laid = rows.map((row) => ({
    title: m.fit(row.title, T.smBold, textW),
    sub: row.sub ? m.fit(row.sub, T.xs, textW) : '',
    color: k.accentAt(row.title),
    initial: initialsOf(row.title).slice(0, 1),
    active: Boolean(el.value) && row.title.toLowerCase() === el.value.toLowerCase(),
  }));
  const total = rowH * laid.length;
  return {
    h: headerH + total,
    paint(doc, fonts, x, y) {
      if (header) drawText(doc, fonts, header, x, y + 7, T.smBold, UI.ink);
      const top = y + headerH;
      rrect(doc, x, top, w, total, 9, { fill: UI.surface });
      safely(doc, () => {
        k.clip(doc, x, top, w, total, 9);
        laid.forEach((row, i) => {
          if (row.active) rectP(doc, x, top + i * rowH, w, rowH, { fill: UI.primarySoft });
        });
      });
      k.panel(doc, x + 0.5, top + 0.5, w - 1, total - 1, 9, { stroke: UI.border, lw: 1 });
      laid.forEach((row, i) => {
        const ry = top + i * rowH;
        const cy = ry + rowH / 2;
        if (i > 0) segment(doc, x + 44, ry, x + w - 10, ry, UI.border, 0.8);
        circle(doc, x + 22, cy, 10.5, { fill: row.active ? UI.primary : k.soft(row.color) });
        drawText(doc, fonts, row.initial, x + 22, cy, fs(10, true), row.active ? UI.onPrimary : row.color, 'center');
        drawText(doc, fonts, row.title, x + 40, row.sub ? cy - 6.3 : cy, T.smBold, row.active ? (k.plain ? palette.blueDark : UI.link) : UI.ink);
        if (row.sub) drawText(doc, fonts, row.sub, x + 40, cy + 6.8, T.xs, UI.muted);
        drawIcon(doc, 'chevR', x + w - 13, cy, 7.5, UI.faint, 1.3);
      });
    },
  };
}

function buildCards(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, T, rrect } = k;
  const cols = env.device === 'phone' || env.device === 'tv' ? 2 : 3;
  const gap = 8;
  const raw = el.items.filter(Boolean).slice(0, 9);
  if (!raw.length) raw.push(el.label || 'Karta');
  const cw = (w - gap * (cols - 1)) / cols;
  const innerW = cw - 18;
  const cards = raw.map((item, i) => {
    const [title = '', desc = ''] = splitCells(item);
    const titleLines = m.wrap(k.caps(title), T.smBold, innerW, 2);
    const descLines = desc ? m.wrap(desc, T.xs, innerW, 3) : [];
    return {
      titleLines, descLines, color: k.colors[i % k.colors.length]!, icon: iconFor(title, i),
      h: 9 + 22 + 7 + titleLines.length * 12.2 + (descLines.length ? 3 + descLines.length * 11.4 : 0) + 9,
    };
  });
  const headerH = el.label ? 19 : 0;
  const header = el.label ? m.fit(el.label, T.smBold, w) : '';
  const rowsCount = Math.ceil(cards.length / cols);
  const rowHeights = Array.from({ length: rowsCount }, (_, r) => Math.max(...cards.slice(r * cols, r * cols + cols).map((card) => card.h)));
  const total = headerH + rowHeights.reduce((acc, value) => acc + value, 0) + gap * (rowsCount - 1);
  return {
    h: total,
    paint(doc, fonts, x, y) {
      if (header) drawText(doc, fonts, header, x, y + 7, T.smBold, UI.ink);
      let top = y + headerH;
      for (let r = 0; r < rowsCount; r += 1) {
        cards.slice(r * cols, r * cols + cols).forEach((card, c) => {
          const cx = x + c * (cw + gap);
          const ch = rowHeights[r]!;
          k.panel(doc, cx, top, cw, ch, 9, { fill: UI.surface, stroke: UI.border, lw: 1 });
          rrect(doc, cx + 9, top + 9, 22, 22, 7, { fill: k.soft(card.color, 0.87) });
          drawIcon(doc, card.icon, cx + 20, top + 20, 12, card.color, 1.3);
          let ty = top + 9 + 22 + 7;
          card.titleLines.forEach((line) => {
            drawText(doc, fonts, line, cx + 9, ty + 6, T.smBold, UI.ink);
            ty += 12.2;
          });
          ty += 3;
          card.descLines.forEach((line) => {
            drawText(doc, fonts, line, cx + 9, ty + 5.7, T.xs, UI.muted);
            ty += 11.4;
          });
        });
        top += rowHeights[r]! + gap;
      }
    },
  };
}

function buildImage(el: El, w: number, env: BuildEnv): Block {
  const { k } = env;
  const { UI, T } = k;
  const ih = clamp(w * 0.5, 56, env.compact ? 150 : 126);
  const caption = el.label ? env.m.fit(el.label, T.xs, w) : '';
  return {
    h: ih + (caption ? 15 : 0),
    paint(doc, fonts, x, y) {
      safely(doc, () => {
        k.clip(doc, x, y, w, ih, 9);
        const gradient = doc.linearGradient(x, y, x + w, y + ih);
        gradient.stop(0, k.tone('#dbeafe')).stop(1, k.tone('#ede9fe'));
        doc.rect(x, y, w, ih).fill(gradient);
        circle(doc, x + w * 0.74, y + ih * 0.3, ih * 0.11, { fill: k.plain ? '#fde68a' : UI.accent });
        polygon(doc, [{ x: x + w * 0.04, y: y + ih }, { x: x + w * 0.34, y: y + ih * 0.34 }, { x: x + w * 0.64, y: y + ih }], { fill: k.tone('#93c5fd') });
        polygon(doc, [{ x: x + w * 0.4, y: y + ih }, { x: x + w * 0.67, y: y + ih * 0.52 }, { x: x + w * 0.98, y: y + ih }], { fill: k.tone('#818cf8'), fo: 0.8 });
        rectP(doc, x, y + ih * 0.9, w, ih * 0.1, { fill: k.tone('#c7d2fe'), fo: 0.6 });
      });
      k.rrect(doc, x + 0.5, y + 0.5, w - 1, ih - 1, 9, { stroke: UI.border, lw: 1 });
      if (caption) drawText(doc, fonts, caption, x + w / 2, y + ih + 9, T.xs, UI.muted, 'center');
    },
  };
}

function drawPin(doc: Doc, cx: number, tipY: number, r: number, color: string): void {
  const centerY = tipY - 2 * r;
  paint(doc, { fill: color, stroke: palette.white, lw: 0.9, round: true }, () => {
    doc.moveTo(cx, tipY);
    doc.lineTo(cx + Math.cos((5 * Math.PI) / 6) * r, centerY + Math.sin((5 * Math.PI) / 6) * r);
    arcTo(doc, cx, centerY, r, (5 * Math.PI) / 6, (13 * Math.PI) / 6);
    doc.closePath();
  });
  circle(doc, cx, centerY, r * 0.38, { fill: palette.white });
}

function drawHouse(doc: Doc, cx: number, cy: number, size: number, roof: string): void {
  rectP(doc, cx - size * 0.45, cy - size * 0.05, size * 0.9, size * 0.6, { fill: palette.white, stroke: shade(roof, 0.25), lw: 0.6 });
  polygon(doc, [{ x: cx - size * 0.6, y: cy - size * 0.05 }, { x: cx, y: cy - size * 0.62 }, { x: cx + size * 0.6, y: cy - size * 0.05 }], { fill: roof, stroke: shade(roof, 0.25), lw: 0.6 });
}

function buildMap(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, T, fs } = k;
  const mh = clamp(w * 0.66, 84, env.compact ? 170 : 150);
  const caption = el.label ? m.fit(el.label, T.xs, w) : '';
  const seed = hashString(`${el.label}|${el.value}|map`);
  const tile = Math.max(13, w / Math.round(w / 14));
  const cols = Math.ceil(w / tile);
  const rows = Math.ceil(mh / tile);
  const water = ['#bfdbfe', '#b2d2fb'].map(k.tone);
  const grass = ['#c3f0cf', '#b5ebc3', '#cdf3d4'].map(k.tone);
  const forest = ['#8fdfa8', '#7ad69a'].map(k.tone);
  const rock = ['#e0cfb2', '#d4bf9d'].map(k.tone);
  const sand = [k.tone('#f1e4bd')];
  const tiles: string[] = [];
  for (let j = 0; j < rows; j += 1) {
    for (let i = 0; i < cols; i += 1) {
      const level = valueNoise(i * 0.3, j * 0.3, seed) * 0.72 + valueNoise(i * 0.8, j * 0.8, seed + 7) * 0.28;
      const pick = hash2(i, j, seed + 3);
      const pool = level < 0.37 ? water : level < 0.42 ? sand : level < 0.63 ? grass : level < 0.77 ? forest : rock;
      tiles.push(pool[Math.floor(pick * pool.length) % pool.length]!);
    }
  }
  const spot = (index: number): Pt => ({ x: 0.14 + 0.72 * hash2(index, 11, seed), y: 0.2 + 0.6 * hash2(index, 23, seed) });
  const houses = [spot(1), spot(2), spot(3), spot(4)];
  const pins = [spot(5), spot(6)];
  const coords = /\d/.test(el.value) ? m.fit(el.value, fs(8.6, false, false, 'mono'), w - 20) : `${400 + (seed % 200)}|${400 + ((seed >> 9) % 200)}`;
  const chipStyle = fs(8.6, false, false, 'mono');
  const chipW = m.width(coords, chipStyle) + 12;
  return {
    h: mh + (caption ? 15 : 0),
    paint(doc, fonts, x, y) {
      safely(doc, () => {
        k.clip(doc, x, y, w, mh, 9);
        rectP(doc, x, y, w, mh, { fill: grass[0]! });
        tiles.forEach((color, index) => {
          const i = index % cols;
          const j = Math.floor(index / cols);
          rectP(doc, x + i * tile, y + j * tile, tile + 0.3, tile + 0.3, { fill: color });
        });
        for (let i = 1; i < cols; i += 1) segment(doc, x + i * tile, y, x + i * tile, y + mh, UI.white, 0.4, undefined, 0.35);
        for (let j = 1; j < rows; j += 1) segment(doc, x, y + j * tile, x + w, y + j * tile, UI.white, 0.4, undefined, 0.35);
        const [h1, h2, h3, h4] = houses as [Pt, Pt, Pt, Pt];
        polyline(doc, [h1, h2, h3].map((p) => ({ x: x + p.x * w, y: y + p.y * mh + 4 })), { stroke: k.plain ? '#fff7e0' : UI.accent, lw: 1.6, so: 0.85 });
        for (const p of [h1, h2, h3, h4]) drawHouse(doc, x + p.x * w, y + p.y * mh, 8.5, UI.danger);
        drawPin(doc, x + pins[0]!.x * w, y + pins[0]!.y * mh + 4, 4.2, UI.primary);
        drawPin(doc, x + pins[1]!.x * w, y + pins[1]!.y * mh + 4, 4.2, UI.warning);
        k.rrect(doc, x + w - chipW - 7, y + mh - 17, chipW, 12.5, 6, { fill: UI.surface, fo: 0.92 });
        drawText(doc, fonts, coords, x + w - chipW / 2 - 7, y + mh - 10.8, chipStyle, UI.text, 'center');
      });
      k.rrect(doc, x + 0.5, y + 0.5, w - 1, mh - 1, 9, { stroke: UI.border, lw: 1 });
      if (caption) drawText(doc, fonts, caption, x + w / 2, y + mh + 9, T.xs, UI.muted, 'center');
    },
  };
}

function buildMiniChart(el: El, w: number, env: BuildEnv, forcedH?: number): Block {
  const { m, k } = env;
  const { UI, T, fs } = k;
  const parsed = el.items.filter(Boolean).slice(0, 12).map((item) => {
    const [name = '', raw = ''] = splitCells(item);
    const value = Number.parseFloat(raw.replace(',', '.').replace(/[^\d.\-]/g, ''));
    return { name, value: Number.isFinite(value) ? Math.max(0, value) : 0 };
  });
  const data = parsed.length ? parsed : [3, 5, 4, 7, 6].map((value, i) => ({ name: `${i + 1}`, value }));
  const ch = forcedH ?? (env.compact ? 132 : 116);
  const title = el.label ? m.fit(el.label, T.smBold, w - 20) : '';
  const labelStyle = fs(8.8);
  const maxValue = Math.max(...data.map((item) => item.value), 1);
  const slot = (w - 24) / data.length;
  const showEvery = slot >= 24 ? 1 : slot >= 14 ? 2 : 3;
  const showValues = slot >= 20;
  const names = data.map((item) => m.fit(item.name, labelStyle, slot * showEvery - 2));
  const valueTexts = data.map((item) => formatValue(item.value, 1));
  const dim = k.plain ? tint(UI.primary, 0.35) : mix(UI.surface, UI.primary, 0.55);
  const corner = k.plain ? 3 : 3 * k.spec.radius;
  return {
    h: ch,
    paint(doc, fonts, x, y) {
      k.panel(doc, x, y, w, ch, 9, { fill: UI.surface, stroke: UI.border, lw: 1 });
      if (title) drawText(doc, fonts, title, x + 11, y + 13, T.smBold, UI.ink);
      const top = y + (title ? 30 : 14);
      const base = y + ch - 20;
      const plotH = Math.max(10, base - top - (showValues ? 9 : 0));
      for (const frac of [0.5, 1]) segment(doc, x + 11, base - plotH * frac, x + w - 11, base - plotH * frac, UI.border, 0.6, [2, 2]);
      segment(doc, x + 11, base, x + w - 11, base, UI.borderStrong, 0.8);
      const bw = Math.min(slot * 0.58, 22);
      data.forEach((item, i) => {
        const cx = x + 12 + slot * (i + 0.5);
        const bh = Math.max(1.5, (item.value / maxValue) * plotH);
        cornerRect(doc, cx - bw / 2, base - bh, bw, bh, [corner, corner, 0, 0], { fill: item.value === maxValue ? UI.primary : dim });
        if (showValues) drawText(doc, fonts, valueTexts[i]!, cx, base - bh - 6, fs(8.6, true), UI.text, 'center');
        if (i % showEvery === 0) drawText(doc, fonts, names[i]!, cx, base + 9, labelStyle, UI.muted, 'center');
      });
    },
  };
}

function buildStatRow(group: El[], w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, T, fs } = k;
  const cols = env.compact ? 4 : env.device === 'tablet' ? 3 : 2;
  const gap = env.compact ? 10 : 8;
  const perRow = Math.ceil(group.length / Math.ceil(group.length / cols));
  const tw = (w - gap * (perRow - 1)) / perRow;
  const th = 50;
  const labelOf = (el: El) => (el.value ? el.label : '');
  const labelFits = (el: El, avail: number) => !labelOf(el) || m.width(m.clean(labelOf(el), fs(8.4)), fs(8.4)) <= avail;
  const withIcon = tw >= 104 && group.every((el) => labelFits(el, tw - 20 - 24));
  const tiles = group.map((el) => {
    const valueText = el.value || el.label;
    const labelText = labelOf(el);
    let size = 18;
    while (size > 12 && m.width(valueText, k.display(size, true)) > tw - 20) size -= 1;
    const style = k.display(size, true);
    const avail = tw - 20 - (withIcon ? 24 : 0);
    const labelStyle = m.shrink(labelText, T.xs, avail, 1, 8.4).style;
    return {
      value: m.fit(valueText, style, tw - 20), style,
      label: labelText ? m.fit(labelText, labelStyle, avail) : '', labelStyle,
      color: k.accentAt(el.label || el.value), icon: iconFor(el.label, 3),
    };
  });
  const rows = Math.ceil(tiles.length / perRow);
  return {
    h: rows * th + (rows - 1) * gap,
    paint(doc, fonts, x, y) {
      tiles.forEach((tile, i) => {
        const tx = x + (i % perRow) * (tw + gap);
        const ty = y + Math.floor(i / perRow) * (th + gap);
        k.panel(doc, tx, ty, tw, th, 9, { fill: UI.surface, stroke: UI.border, lw: 1 });
        if (tile.label) drawText(doc, fonts, tile.label, tx + 10, ty + 13, tile.labelStyle, UI.muted);
        drawText(doc, fonts, tile.value, tx + 10, ty + (tile.label ? 33 : 25), tile.style, UI.ink);
        if (withIcon) {
          k.rrect(doc, tx + tw - 10 - 18, ty + 8, 18, 18, 6, { fill: k.soft(tile.color, 0.88) });
          drawIcon(doc, tile.icon, tx + tw - 19, ty + 17, 10, tile.color, 1.2);
        }
      });
    },
  };
}

const statusWords: [RegExp, StatusKind][] = [
  [/^(aktywn|ok$|zakończ|gotow|opłacon|dostarcz|online)/i, 'success'],
  [/^(oczeku|w toku|w trakcie|wstrzym|szkic)/i, 'warning'],
  [/^(błąd|odrzuc|anulow|nieudan|offline|zablok)/i, 'danger'],
  [/^(now[aeyi]|nadchodz)/i, 'info'],
];

function buildTable(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const { UI, T, fs, rrect } = k;
  const rows = el.items.filter(Boolean).slice(0, 9).map(splitCells);
  if (!rows.length) rows.push([el.label || 'Kolumna', 'Wartość'], ['—', '—']);
  const colCount = clamp(Math.max(...rows.map((row) => row.length)), 1, 6);
  const head = rows[0]!.map(k.caps);
  const body = rows.slice(1, 8);
  const headStyle = fs(9.3, true);
  const cellStyle = fs(9.5);
  const numeric = /^[\d\s.,%+−\-–/:]+\s?(zł|pln|szt\.?|h|min|kg|km|mln|tys\.?|%)?$/i;
  const natural = Array.from({ length: colCount }, (_, c) =>
    Math.max(m.width(head[c] ?? '', headStyle), ...body.map((row) => m.width(row[c] ?? '', cellStyle))) + 16);
  const sum = natural.reduce((acc, value) => acc + value, 0);
  const widths = natural.map((value) => (sum <= w ? value + ((w - sum) * value) / sum : Math.max(30, (value * w) / sum)));
  const scaleBack = widths.reduce((acc, value) => acc + value, 0);
  const colW = widths.map((value) => (value * w) / scaleBack);
  const right = Array.from({ length: colCount }, (_, c) => c > 0 && body.length > 0 && body.every((row) => !row[c] || numeric.test(row[c]!)));
  const title = el.label ? m.fit(el.label, T.smBold, w) : '';
  const titleH = title ? 18 : 0;
  const headH = 22;
  const rowH = 21;
  const total = headH + rowH * body.length;
  const cells = body.map((row) => colW.map((cw, c) => {
    const text = m.fit(row[c] ?? '', c === 0 ? fs(9.5, true) : cellStyle, cw - 16);
    const status = c > 0 && text === (row[c] ?? '') ? statusWords.find(([pattern]) => pattern.test(text))?.[1] : undefined;
    return { text, status };
  }));
  return {
    h: titleH + total,
    paint(doc, fonts, x, y) {
      if (title) drawText(doc, fonts, title, x, y + 7, T.smBold, UI.ink);
      const top = y + titleH;
      rrect(doc, x, top, w, total, 9, { fill: UI.surface });
      safely(doc, () => {
        k.clip(doc, x, top, w, total, 9);
        rectP(doc, x, top, w, headH, { fill: UI.surfaceAlt });
      });
      k.panel(doc, x + 0.5, top + 0.5, w - 1, total - 1, 9, { stroke: UI.border, lw: 1 });
      segment(doc, x, top + headH, x + w, top + headH, UI.border, 0.8);
      let cx = x;
      colW.forEach((cw, c) => {
        const text = m.fit(head[c] ?? '', headStyle, cw - 16);
        drawText(doc, fonts, text, right[c] ? cx + cw - 8 : cx + 8, top + headH / 2, headStyle, k.plain ? UI.muted : UI.text, right[c] ? 'right' : 'left');
        body.forEach((_, r) => {
          const cell = cells[r]![c]!;
          const cy = top + headH + r * rowH + rowH / 2;
          if (c === 0 && r > 0) segment(doc, x + 8, top + headH + r * rowH, x + w - 8, top + headH + r * rowH, UI.border, 0.7);
          if (cell.status) {
            const tone = k.tones[cell.status];
            const pw = m.width(cell.text, fs(8.8, true)) + 12;
            if (pw <= cw - 8) {
              rrect(doc, cx + 8, cy - 7, pw, 14, 7, { fill: tone.fill, stroke: tone.line, lw: 0.7 });
              drawText(doc, fonts, cell.text, cx + 8 + pw / 2, cy, fs(8.8, true), tone.text, 'center');
              return;
            }
          }
          drawText(doc, fonts, cell.text, right[c] ? cx + cw - 8 : cx + 8, cy, c === 0 ? fs(9.5, true) : cellStyle, c === 0 ? UI.ink : UI.text, right[c] ? 'right' : 'left');
        });
        cx += cw;
      });
    },
  };
}

type CodeSegment = { text: string; color: string; bold?: boolean };

function codeSegments(line: string): CodeSegment[] {
  const trimmed = line.trimStart();
  const indent = line.slice(0, line.length - trimmed.length);
  const prompt = /^([$>])(\s?)(.*)$/.exec(trimmed);
  if (prompt) {
    const [, symbol = '$', space = '', rest = ''] = prompt;
    const [command = '', ...others] = rest.split(' ');
    const tail = others.length ? ` ${others.join(' ')}` : '';
    return [{ text: `${indent}${symbol}${space}`, color: '#4ade80', bold: true }, { text: command, color: '#f8fafc', bold: true }, { text: tail, color: '#cbd5e1' }].filter((part) => part.text);
  }
  if (/^(#|\/\/)/.test(trimmed)) return [{ text: line, color: '#64748b' }];
  if (/(error|błąd|fail|wyjątek|exception)/i.test(trimmed)) return [{ text: line, color: '#fb7185' }];
  if (/^(ok\b|\[ok\]|done|success|gotowe|sukces|\+)/i.test(trimmed)) return [{ text: line, color: '#86efac' }];
  return [{ text: line, color: '#cbd5e1' }];
}

function codeLines(m: Measure, source: string, maxChars: number, maxLines: number): string[] {
  const lines = source.split('\n').map((line) => line.replace(/\s+$/, ''));
  while (lines.length > 1 && !lines[lines.length - 1]) lines.pop();
  const visible = lines.slice(0, maxLines).map((line) => (Array.from(line).length > maxChars ? `${Array.from(line).slice(0, Math.max(1, maxChars - 1)).join('')}…` : line));
  if (lines.length > maxLines && visible.length) visible[visible.length - 1] = '…';
  return visible.length ? visible : [''];
}

function drawCodeLine(doc: Doc, fonts: PdfFonts, line: string, x: number, cy: number, charW: number): void {
  let cursor = x;
  for (const part of codeSegments(line)) {
    drawText(doc, fonts, part.text, cursor, cy, fs(9.2, Boolean(part.bold), false, 'mono'), part.color);
    cursor += part.text.length * charW;
  }
}

function buildCodeBlock(el: El, w: number, env: BuildEnv): Block {
  const { m, k } = env;
  const charW = m.width('0', k.T.mono);
  const lines = codeLines(m, el.label || el.value || el.items.join('\n'), Math.max(8, Math.floor((w - 20) / charW)), 9);
  const lineH = 12.8;
  const h = lines.length * lineH + 18;
  return {
    h,
    paint(doc, fonts, x, y) {
      k.rrect(doc, x, y, w, h, 8, { fill: k.UI.dark });
      lines.forEach((line, i) => drawCodeLine(doc, fonts, line, x + 10, y + 9 + lineH / 2 + i * lineH, charW));
    },
  };
}

function buildBlock(el: El, w: number, env: BuildEnv): Block {
  switch (el.type) {
    case 'heading': return buildHeading(el, w, env);
    case 'input': return buildField(el, w, env, 'input');
    case 'password': return buildField(el, w, env, 'password');
    case 'select': return buildField(el, w, env, 'select');
    case 'search': return buildField(el, w, env, 'search');
    case 'button': return buildButton(el, w, env);
    case 'link': return buildLink(el, w, env);
    case 'checkbox': return buildChoice(el, w, env, 'checkbox');
    case 'radio': return buildChoice(el, w, env, 'radio');
    case 'switch': return buildSwitchGroup([el], w, env);
    case 'tabs': return buildTabs(el, w, env);
    case 'chips': return buildChips(el, w, env);
    case 'list': return buildList(el, w, env);
    case 'cards': return buildCards(el, w, env);
    case 'image': return buildImage(el, w, env);
    case 'map': return buildMap(el, w, env);
    case 'chart': return buildMiniChart(el, w, env);
    case 'stat': return buildStatRow([el], w, env);
    case 'progress': return buildProgress(el, w, env);
    case 'table': return buildTable(el, w, env);
    case 'avatar': return buildAvatar(el, w, env);
    case 'banner': return buildBanner(el, w, env);
    case 'code': return buildCodeBlock(el, w, env);
    case 'divider': return buildDivider(el, w, env);
    case 'toolbar': return buildToolbar(el, w, env);
    default: return buildParagraph(el, w, env);
  }
}

// ───────────────────────────── mockups: layout ─────────────────────────────

function groupElements(list: El[]): El[][] {
  const groups: El[][] = [];
  for (const el of list) {
    const last = groups[groups.length - 1];
    if (last && last[0]!.type === el.type && (el.type === 'stat' || el.type === 'switch')) last.push(el);
    else groups.push([el]);
  }
  return groups;
}

function buildGroup(group: El[], w: number, env: BuildEnv): Block {
  const first = group[0]!;
  if (first.type === 'stat') return buildStatRow(group, w, env);
  if (first.type === 'switch') return buildSwitchGroup(group, w, env);
  return buildBlock(first, w, env);
}

function gapBetween(a: El, b: El): number {
  const choice = (el: El) => el.type === 'checkbox' || el.type === 'radio';
  if (a.type === 'heading') return 6;
  if (a.type === 'divider' || b.type === 'divider') return 9;
  if (choice(a) && choice(b)) return 8;
  if (a.type === 'text' && b.type === 'text') return 7;
  return 11;
}

type Layout = { items: Placed[]; h: number };

function stackLayout(body: El[], w: number, env: BuildEnv): Layout {
  const items: Placed[] = [];
  let y = 0;
  let prev: El | undefined;
  for (const group of groupElements(body)) {
    const block = buildGroup(group, w, env);
    if (prev) y += gapBetween(prev, group[0]!);
    items.push({ block, x: 0, y });
    y += block.h;
    prev = group[group.length - 1];
  }
  return { items, h: y };
}

const fieldTypes = new Set<string>(['input', 'password', 'select']);
const formTypes = new Set<string>(['input', 'password', 'select', 'checkbox', 'radio', 'button', 'link']);
const pairFirst = new Set<string>(['chart', 'map', 'image']);
const pairSecond = new Set<string>(['chart', 'list', 'map', 'image']);

// A desktop form: surface card, two columns when there are many fields, compact side-by-side buttons.
function buildFormCard(run: El[], w: number, env: BuildEnv): Block {
  const { k } = env;
  const fields = run.filter((el) => fieldTypes.has(el.type)).length;
  const twoCols = fields >= 4 && w >= 320;
  const cardW = twoCols ? w : Math.min(w, 360);
  const pad = 14;
  const innerW = cardW - pad * 2;
  const colW = (innerW - 12) / 2;
  type Cell = { block: Block; x: number };
  const rows: Cell[][] = [];
  for (let n = 0; n < run.length; n += 1) {
    const el = run[n]!;
    const next = run[n + 1];
    if (twoCols && fieldTypes.has(el.type) && next && fieldTypes.has(next.type)) {
      rows.push([{ block: buildBlock(el, colW, env), x: 0 }, { block: buildBlock(next, colW, env), x: colW + 12 }]);
      n += 1;
    } else if (el.type === 'button' || el.type === 'link') {
      const cells: Cell[] = [];
      let cursor = 0;
      while (run[n] && (run[n]!.type === 'button' || run[n]!.type === 'link')) {
        const block = buildBlock(run[n]!, innerW, env);
        cells.push({ block, x: cursor });
        cursor += (block.w ?? 80) + 10;
        n += 1;
      }
      n -= 1;
      rows.push(cells);
    } else {
      rows.push([{ block: buildBlock(el, innerW, env), x: 0 }]);
    }
  }
  const heights = rows.map((row) => Math.max(...row.map((cell) => cell.block.h)));
  const gaps: number[] = rows.map((row, i) => (i === 0 ? 0 : row.some((cell) => cell.block.w !== undefined) ? 14 : 11));
  const total = pad * 2 + heights.reduce((acc, h) => acc + h, 0) + gaps.reduce((acc, g) => acc + g, 0);
  return {
    h: total,
    w: cardW,
    paint(doc, fonts, x, y) {
      k.panel(doc, x, y, cardW, total, 10, { fill: k.UI.surface, stroke: k.UI.border, lw: 1 });
      let top = y + pad;
      rows.forEach((row, i) => {
        top += gaps[i]!;
        for (const cell of row) cell.block.paint(doc, fonts, x + pad + cell.x, top);
        top += heights[i]!;
      });
    },
  };
}

function layoutDesktop(body: El[], cw: number, env: BuildEnv): Layout {
  const items: Placed[] = [];
  let y = 0;
  const addRow = (row: { block: Block; x: number }[]) => {
    if (y > 0) y += 12;
    for (const cell of row) items.push({ block: cell.block, x: cell.x, y });
    y += Math.max(...row.map((cell) => cell.block.h));
  };
  const groups = groupElements(body);
  for (let i = 0; i < groups.length; i += 1) {
    const group = groups[i]!;
    const first = group[0]!;
    const next = groups[i + 1]?.[0];
    if (formTypes.has(first.type)) {
      const run = [...group];
      while (groups[i + 1] && formTypes.has(groups[i + 1]![0]!.type)) {
        i += 1;
        run.push(...groups[i]!);
      }
      addRow([{ block: buildFormCard(run, cw, env), x: 0 }]);
    } else if (group.length === 1 && next && groups[i + 1]!.length === 1 && pairFirst.has(first.type) && pairSecond.has(next.type)) {
      const wa = Math.round((cw - 12) * 0.58);
      const wb = cw - 12 - wa;
      const second = buildBlock(next, wb, env);
      let firstBlock = buildBlock(first, wa, env);
      if (first.type === 'chart') firstBlock = buildMiniChart(first, wa, env, Math.max(firstBlock.h, second.h));
      addRow([{ block: firstBlock, x: 0 }, { block: second, x: wa + 12 }]);
      i += 1;
    } else if (first.type === 'search') {
      addRow([{ block: buildBlock(first, Math.min(cw, 280), env), x: 0 }]);
    } else if (first.type === 'tabs') {
      addRow([{ block: buildTabs(first, Math.min(cw, Math.max(1, first.items.length) * 100 + 6), env), x: 0 }]);
    } else {
      addRow([{ block: buildGroup(group, cw, env), x: 0 }]);
    }
  }
  return { items, h: y };
}

// ───────────────────────────── mockups: device chrome ─────────────────────────────

type Plan = {
  width: number;
  height: number; // preferred height (never below the device minimum)
  needed: number; // height the content really needs
  fits?: boolean; // fixed-size screens (TV): false when the content had to be cut
  hots(height: number): Hot[];
  paint(doc: Doc, fonts: PdfFonts, height: number, badges: boolean): void;
};

// Numbered markers and the legend are annotations of the document, so they never follow the skin of the mock-up.
const noteUi = skinSpecs.clean.ui;

type Handheld = { w: number; bezel: number; radius: number; status: number; appbar: number; pad: number; nav: number; home: number; minH: number };
const handhelds: Record<'phone' | 'tablet', Handheld> = {
  phone: { w: 220, bezel: 6, radius: 30, status: 26, appbar: 38, pad: 12, nav: 54, home: 16, minH: 430 },
  tablet: { w: 360, bezel: 8, radius: 26, status: 22, appbar: 42, pad: 18, nav: 52, home: 16, minH: 450 },
};

function drawBadge(doc: Doc, fonts: PdfFonts, cx: number, cy: number, n: number, r: number): void {
  circle(doc, cx + 0.4, cy + 0.9, r, { fill: noteUi.dark, fo: 0.18 });
  circle(doc, cx, cy, r, { fill: noteUi.primary, stroke: noteUi.white, lw: 1.3 });
  drawText(doc, fonts, String(n), cx, cy, fs(n > 9 ? r * 1.08 : r * 1.22, true), noteUi.white, 'center');
}

function drawMoreDots(doc: Doc, k: Kit, cx: number, cy: number): void {
  for (const dx of [-6, 0, 6]) circle(doc, cx + dx, cy, 1.7, { fill: k.UI.faint });
}

function drawStatusIcons(doc: Doc, ink: string, x0: number, cy: number, signal: boolean): void {
  rrect(doc, x0 - 19, cy - 4.4, 18, 8.8, 2.4, { stroke: ink, lw: 0.9, so: 0.55 });
  rrect(doc, x0 - 17.6, cy - 3, 14.2, 5.6, 1.4, { fill: ink });
  rrect(doc, x0 - 0.1, cy - 1.5, 1.5, 3, 0.7, { fill: ink, fo: 0.55 });
  const wx = x0 - 30;
  paint(doc, { stroke: ink, lw: 1.15, round: true }, () => {
    for (const r of [3, 5.6, 8.2]) {
      doc.moveTo(wx + r * Math.cos(1.25 * Math.PI), cy + 4 + r * Math.sin(1.25 * Math.PI));
      arcTo(doc, wx, cy + 4, r, 1.25 * Math.PI, 1.75 * Math.PI);
    }
  });
  circle(doc, wx, cy + 3.6, 1.1, { fill: ink });
  if (!signal) return;
  for (let i = 0; i < 4; i += 1) rrect(doc, x0 - 53 + i * 3.7, cy + 4.4 - (3 + i * 2), 2.4, 3 + i * 2, 0.7, { fill: ink });
}

type NavItem = { label: string; icon: IconKind };

function navItemsOf(nav: El | undefined, m: Measure, k: Kit, totalW: number): { items: NavItem[]; active: number } {
  if (!nav) return { items: [], active: 0 };
  const raw = nav.items.filter(Boolean).slice(0, 5);
  if (!raw.length) raw.push(nav.label || 'Start');
  const found = raw.findIndex((item) => item.toLowerCase() === nav.value.toLowerCase());
  const cellW = totalW / raw.length;
  return { items: raw.map((label, i) => ({ label: m.fit(k.caps(label), k.fs(8.4, true), cellW - 4), icon: iconFor(label, i) })), active: Math.max(0, found) };
}

// Colours of text and icons that sit on the chrome (app bar, navigation, window bars) of a skin.
function chromeInk(k: Kit) {
  const { UI } = k;
  return {
    text: UI.chromeText,
    muted: UI.chromeMuted,
    // Pale shapes (placeholders, search pill) that sit on the chrome.
    ghost: k.plain ? '#e2e8f0' : mix(UI.chrome, UI.chromeText, 0.22),
    ghostSoft: k.plain ? '#eef1f6' : mix(UI.chrome, UI.chromeText, 0.14),
    pill: k.plain ? '#f1f5f9' : mix(UI.chrome, UI.chromeText, 0.12),
    active: k.plain ? UI.primarySoft : mix(UI.chrome, UI.primary, 0.5),
    line: k.plain ? UI.border : UI.borderStrong,
  };
}

function paintNavBar(doc: Doc, fonts: PdfFonts, k: Kit, nav: { items: NavItem[]; active: number }, x: number, y: number, w: number, h: number): void {
  const { UI } = k;
  const ink = chromeInk(k);
  rectP(doc, x, y, w, h, { fill: UI.chrome });
  segment(doc, x, y, x + w, y, ink.line, 0.9);
  const cell = w / nav.items.length;
  nav.items.forEach((item, i) => {
    const cx = x + cell * (i + 0.5);
    const on = i === nav.active;
    const color = k.plain ? (on ? UI.primary : UI.muted) : on ? ink.text : ink.muted;
    if (on) k.rrect(doc, cx - 15, y + 6, 30, 18, 9, { fill: ink.active });
    drawIcon(doc, item.icon, cx, y + 15, 12, color, 1.3);
    drawText(doc, fonts, item.label, cx, y + 32, k.fs(8.4, on), color, 'center');
  });
}

function planHandheld(device: 'phone' | 'tablet', title: string, body: El[], navEl: El | undefined, env: BuildEnv, dropped: boolean): Plan {
  const g = handhelds[device];
  const { m, k } = env;
  const { UI, T } = k;
  const ink = chromeInk(k);
  const { bezel: b, radius: R } = g;
  const sw = g.w - 2 * b;
  // A decorative frame needs a little more room around the content than the plain screen.
  const padX = Math.max(g.pad, k.inset + 4);
  const padY = Math.max(10, k.inset + 4);
  const left = b + padX;
  const stack = stackLayout(body, sw - 2 * padX, env);
  const bottom = navEl ? g.nav : g.home;
  const top = b + g.status + g.appbar;
  const needed = top + padY + stack.h + (dropped ? 20 : 0) + padY + bottom + b;
  const nav = navItemsOf(navEl, m, k, sw);
  const heading = m.fit(k.caps(title), T.title, sw - 2 * g.pad - 26);
  return {
    width: g.w,
    height: Math.max(g.minH, needed),
    needed,
    hots(height) {
      const hots: Hot[] = [];
      for (const placed of stack.items) {
        for (const hot of placed.block.hots ?? []) hots.push({ x: left + placed.x + hot.x, y: top + padY + placed.y + hot.y, name: hot.name });
      }
      if (navEl) hots.push({ x: g.w - b - 12, y: height - b - bottom + 4, name: hotName(navEl) });
      return hots;
    },
    paint(doc, fonts, height, badges) {
      const phone = device === 'phone';
      shadow(doc, 0, 0, g.w, height, R, 1.7);
      rrect(doc, 0, 0, g.w, height, R, { fill: k.spec.bezel });
      rrect(doc, 0.5, 0.5, g.w - 1, height - 1, R - 0.5, { stroke: k.spec.bezelLine, lw: k.plain ? 0.8 : 1.2, so: 0.75 });
      safely(doc, () => {
        clipRounded(doc, b, b, sw, height - 2 * b, R - b);
        rectP(doc, b, b, sw, height - 2 * b, { fill: UI.bg });
        const contentBottom = height - b - bottom;
        if (!k.plain) k.backdrop(doc, b, top, sw, contentBottom - top);
        safely(doc, () => {
          doc.rect(b, top, sw, Math.max(0, contentBottom - top)).clip();
          for (const placed of stack.items) placed.block.paint(doc, fonts, left + placed.x, top + padY + placed.y);
          if (dropped) drawMoreDots(doc, k, g.w / 2, contentBottom - 11);
        });
        if (!k.plain) k.frame(doc, b, top, sw, contentBottom - top);
        rectP(doc, b, b, sw, g.status + g.appbar, { fill: UI.chrome });
        segment(doc, b, top, b + sw, top, ink.line, 0.9);
        const statusY = b + g.status / 2 + (phone ? 1 : 0);
        drawText(doc, fonts, '9:41', b + (phone ? 20 : 18), statusY, k.fs(9.6, true), ink.text);
        drawStatusIcons(doc, ink.text, g.w - b - (phone ? 12 : 16), statusY, phone);
        const barY = b + g.status + g.appbar / 2;
        drawText(doc, fonts, heading, left, barY, T.title, ink.text);
        drawIcon(doc, 'more', g.w - b - g.pad - 5, barY, 13, ink.muted, 1.3);
        if (navEl) {
          paintNavBar(doc, fonts, k, nav, b, contentBottom, sw, bottom);
        }
        rrect(doc, g.w / 2 - 34, height - b - 8.5, 68, 3.4, 1.7, { fill: navEl ? ink.text : UI.ink, fo: 0.85 });
      });
      if (phone) rrect(doc, g.w / 2 - 27, b + 6.5, 54, 15, 7.5, { fill: k.spec.bezel });
      else circle(doc, g.w / 2, b / 2, 1.8, { fill: k.plain ? '#334155' : k.spec.bezelLine });
      if (badges) this.hots(height).forEach((hot, i) => drawBadge(doc, fonts, hot.x, hot.y, i + 1, 8));
    },
  };
}

function slugOf(text: string): string {
  const slug = text
    .toLocaleLowerCase('pl')
    .replace(/ł/g, 'l')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 28)
    .replace(/-+$/g, '');
  return slug || 'ekran';
}

const windowRadius = (k: Kit) => (k.plain || k.spec.shape === 'round' || k.spec.shape === 'leaf' ? 10 : 3);

type AddressBar = { tab: string; domain: string; path: string; domainW: number };

// Tab strip with window controls plus the address bar of a browser window; 56 pt tall.
function paintBrowserChrome(doc: Doc, fonts: PdfFonts, k: Kit, W: number, address: AddressBar): void {
  const { UI } = k;
  const ink = chromeInk(k);
  const strip = 28;
  const bar = 28;
  const stripFill = k.plain ? '#dde3ec' : mix(UI.chrome, UI.dark, 0.38);
  const dim = k.plain ? UI.faint : ink.muted;
  const ghost = k.plain ? '#c3cad6' : mix(stripFill, ink.text, 0.3);
  const mid = strip / 2 + 2.5;
  rectP(doc, 0, 0, W, strip, { fill: stripFill });
  rectP(doc, 0, strip, W, bar, { fill: UI.chrome });
  segment(doc, 0, strip + bar, W, strip + bar, k.plain ? UI.borderStrong : ink.line, 0.8);
  cornerRect(doc, 12, 5, 184, strip - 5, [7, 7, 0, 0], { fill: UI.chrome });
  rrect(doc, 21, mid - 4, 8, 8, 2.4, { fill: UI.primary });
  drawText(doc, fonts, address.tab, 35, mid, k.fs(8.8), ink.text);
  drawIcon(doc, 'close', 184, mid, 6.5, dim, 1);
  segment(doc, 204, mid - 6, 204, mid + 6, ghost, 0.8);
  circle(doc, 214, mid, 3.4, { fill: ghost });
  rrect(doc, 223, mid - 2.5, 58, 5, 2.5, { fill: ghost });
  drawIcon(doc, 'plus', 304, mid, 8, dim, 1.1);
  segment(doc, W - 74, mid, W - 66, mid, dim, 1);
  rectP(doc, W - 47.6, mid - 3.6, 7.2, 7.2, { stroke: dim, lw: 1 });
  drawIcon(doc, 'close', W - 18, mid, 7.5, dim, 1.1);
  const cy = strip + bar / 2;
  drawIcon(doc, 'chevL', 22, cy, 9, ink.muted, 1.3);
  drawIcon(doc, 'chevR', 44, cy, 9, dim, 1.3);
  drawIcon(doc, 'refresh', 66, cy, 9.5, ink.muted, 1.2);
  const pillX = 84;
  const pillW = W - pillX - 40;
  rrect(doc, pillX, cy - 8.5, pillW, 17, 8.5, k.plain ? { fill: ink.pill } : { fill: ink.pill, stroke: ink.line, lw: 0.6 });
  drawIcon(doc, 'lock', pillX + 13, cy, 7.5, dim, 1);
  drawText(doc, fonts, address.domain, pillX + 25, cy, k.fs(8.8), ink.text);
  drawText(doc, fonts, address.path, pillX + 25 + address.domainW, cy, k.fs(8.8), ink.muted);
  drawIcon(doc, 'more', W - 24, cy, 12, ink.muted, 1.3);
}

// A desktop application: native window ("desktop") or the same screen inside a browser ("browser").
function planWindow(title: string, body: El[], navEl: El | undefined, env: BuildEnv, dropped: boolean): Plan {
  const { m, k } = env;
  const { UI, T } = k;
  const ink = chromeInk(k);
  const browser = env.device === 'browser';
  const W = 560;
  const chromeH = browser ? 56 : 26;
  const appbar = 38;
  const side = navEl ? 132 : 0;
  const pad = Math.max(16, k.inset + 5);
  const R = windowRadius(k);
  const layout = layoutDesktop(body, W - side - 2 * pad, env);
  const top = chromeH + appbar;
  const needed = top + pad + layout.h + (dropped ? 24 : 0) + pad;
  const navFull = navEl ? navEl.items.filter(Boolean).slice(0, 8) : [];
  const activeRow = Math.max(0, navFull.findIndex((item) => item.toLowerCase() === (navEl?.value ?? '').toLowerCase()));
  const rowLabels = (navFull.length ? navFull : navEl ? [navEl.label || 'Start'] : []).map((label) => m.fit(k.caps(label), k.fs(9.6, true), side - 52));
  const heading = m.fit(k.caps(title), T.title, W - side - 2 * pad - 170);
  const windowTitle = m.fit(k.caps(title), k.fs(8.8), 170);
  const domain = 'app.example.com';
  const address: AddressBar = {
    tab: m.fit(title, k.fs(8.8), 184 - 35 - 24),
    domain,
    path: m.fit(`/${slugOf(title)}`, k.fs(8.8), W - 84 - 40 - 25 - 14 - m.width(domain, k.fs(8.8))),
    domainW: m.width(domain, k.fs(8.8)),
  };
  return {
    width: W,
    height: Math.max(330, needed),
    needed,
    hots: () => [],
    paint(doc, fonts, height) {
      shadow(doc, 0, 0, W, height, R, 1.7);
      rrect(doc, 0, 0, W, height, R, { fill: UI.bg });
      safely(doc, () => {
        clipRounded(doc, 0, 0, W, height, R);
        if (browser) {
          paintBrowserChrome(doc, fonts, k, W, address);
        } else {
          rectP(doc, 0, 0, W, chromeH, { fill: k.plain ? '#eaeef4' : UI.chrome });
          segment(doc, 0, chromeH, W, chromeH, UI.borderStrong, 0.8);
          (k.plain ? [palette.rose, palette.amber, palette.green] : [UI.danger, UI.warning, UI.success]).forEach((color, i) => circle(doc, 14 + i * 12.5, chromeH / 2, 4.2, { fill: color }));
          rrect(doc, W / 2 - 100, 5.5, 200, 15, 7.5, { fill: k.plain ? UI.white : ink.pill, stroke: ink.line, lw: 0.8 });
          drawIcon(doc, 'lock', W / 2 - 84, chromeH / 2, 7.5, k.plain ? UI.faint : ink.muted, 1);
          drawText(doc, fonts, windowTitle, W / 2 + 4, chromeH / 2, k.fs(8.8), k.plain ? UI.muted : ink.muted, 'center');
        }
        if (navEl) {
          rectP(doc, 0, chromeH, side, height - chromeH, { fill: UI.chrome });
          segment(doc, side, chromeH, side, height, ink.line, 0.9);
          k.rrect(doc, 14, chromeH + 12, 20, 20, 6, { fill: UI.primary });
          drawIcon(doc, 'bolt', 24, chromeH + 22, 11, UI.onPrimary, 1.2);
          k.rrect(doc, 42, chromeH + 19, 54, 6.5, 3.25, { fill: ink.ghost });
          rowLabels.forEach((label, i) => {
            const ry = chromeH + 50 + i * 27;
            const on = i === activeRow;
            if (on) k.rrect(doc, 8, ry, side - 16, 24, 7, { fill: ink.active });
            drawIcon(doc, iconFor(navFull[i] ?? label, i), 22, ry + 12, 11.5, k.plain ? (on ? UI.primary : UI.muted) : on ? ink.text : ink.muted, 1.25);
            drawText(doc, fonts, label, 38, ry + 12, k.fs(9.6, on), k.plain ? (on ? palette.blueDark : UI.text) : on ? ink.text : ink.muted);
          });
          circle(doc, 22, height - 24, 9, { fill: k.plain ? palette.violetSoft : ink.ghost });
          drawIcon(doc, 'user', 22, height - 24, 10, k.plain ? palette.violet : ink.text, 1.1);
          k.rrect(doc, 38, height - 28, 62, 5.5, 2.75, { fill: ink.ghost });
          k.rrect(doc, 38, height - 19, 40, 4.5, 2.25, { fill: ink.ghostSoft });
        }
        rectP(doc, side, chromeH, W - side, appbar, { fill: UI.chrome });
        segment(doc, side, top, W, top, ink.line, 0.9);
        drawText(doc, fonts, heading, side + pad, chromeH + appbar / 2, T.title, ink.text);
        const searchX = W - pad - 18 - 10 - 112;
        k.rrect(doc, searchX, chromeH + 9, 112, 20, 10, { fill: ink.pill });
        drawIcon(doc, 'search', searchX + 12, chromeH + 19, 9, k.plain ? UI.faint : ink.muted, 1.1);
        k.rrect(doc, searchX + 22, chromeH + 16.5, 46, 5, 2.5, { fill: k.plain ? '#dfe5ee' : ink.ghost });
        circle(doc, W - pad - 9, chromeH + 19, 9, k.plain ? { fill: palette.blueSoft, stroke: palette.blueLine, lw: 0.8 } : { fill: ink.active, stroke: UI.primaryLine, lw: 0.8 });
        drawIcon(doc, 'user', W - pad - 9, chromeH + 19, 10, k.plain ? UI.primary : ink.text, 1.1);
        safely(doc, () => {
          doc.rect(side, top, W - side, Math.max(0, height - top)).clip();
          if (!k.plain) k.backdrop(doc, side, top, W - side, height - top);
          for (const placed of layout.items) placed.block.paint(doc, fonts, side + pad + placed.x, top + pad + placed.y);
          if (dropped) drawMoreDots(doc, k, side + (W - side) / 2, height - 14);
          if (!k.plain) k.frame(doc, side, top, W - side, height - top);
        });
      });
      rrect(doc, 0.5, 0.5, W - 1, height - 1, R, { stroke: k.plain ? UI.borderStrong : k.spec.bezelLine, lw: k.plain ? 1 : 1.3 });
    },
  };
}

const tvGeometry = { W: 440, bezel: 9, topBar: 22, hintBar: 21, stand: 15 };

function drawGamepad(doc: Doc, cx: number, cy: number, w: number, color: string): void {
  const h = w * 0.58;
  paint(doc, { stroke: color, lw: 1, round: true }, () => {
    doc.moveTo(cx - w * 0.3, cy - h * 0.5)
      .lineTo(cx + w * 0.3, cy - h * 0.5)
      .bezierCurveTo(cx + w * 0.54, cy - h * 0.5, cx + w * 0.58, cy + h * 0.5, cx + w * 0.36, cy + h * 0.5)
      .bezierCurveTo(cx + w * 0.2, cy + h * 0.5, cx + w * 0.18, cy + h * 0.14, cx + w * 0.1, cy + h * 0.14)
      .lineTo(cx - w * 0.1, cy + h * 0.14)
      .bezierCurveTo(cx - w * 0.18, cy + h * 0.14, cx - w * 0.2, cy + h * 0.5, cx - w * 0.36, cy + h * 0.5)
      .bezierCurveTo(cx - w * 0.58, cy + h * 0.5, cx - w * 0.54, cy - h * 0.5, cx - w * 0.3, cy - h * 0.5)
      .closePath();
  });
  segment(doc, cx - w * 0.32, cy - h * 0.1, cx - w * 0.14, cy - h * 0.1, color, 1);
  segment(doc, cx - w * 0.23, cy - h * 0.28, cx - w * 0.23, cy + h * 0.08, color, 1);
  circle(doc, cx + w * 0.18, cy - h * 0.2, w * 0.045, { fill: color });
  circle(doc, cx + w * 0.3, cy - h * 0.02, w * 0.045, { fill: color });
}

type TvLayout = { items: Placed[]; h: number; fits: boolean; centred: boolean };

// A television screen is wide but short: content goes into one centred column or, when it does not fit, into two balanced ones.
function layoutTv(body: El[], cw: number, availH: number, env: BuildEnv): TvLayout {
  const single = Math.min(cw, 280);
  const one = stackLayout(body, single, env);
  const centred = (layout: Layout, width: number): Placed[] => layout.items.map((placed) => ({ ...placed, x: placed.x + (cw - width) / 2 }));
  if (one.h <= availH) return { items: centred(one, single), h: one.h, fits: true, centred: true };
  const groups = groupElements(body);
  if (groups.length < 2) return { items: centred(one, single), h: one.h, fits: false, centred: false };
  const gap = 14;
  const colW = (cw - gap) / 2;
  let best: { left: Layout; right: Layout; h: number } | undefined;
  for (let at = 1; at < groups.length; at += 1) {
    const left = stackLayout(groups.slice(0, at).flat(), colW, env);
    const right = stackLayout(groups.slice(at).flat(), colW, env);
    const h = Math.max(left.h, right.h);
    if (!best || h < best.h - 0.01) best = { left, right, h };
  }
  const { left, right, h } = best!;
  const items = [...left.items, ...right.items.map((placed) => ({ ...placed, x: placed.x + colW + gap }))];
  return { items, h, fits: h <= availH, centred: false };
}

function planTv(title: string, body: El[], navEl: El | undefined, env: BuildEnv, dropped: boolean): Plan {
  const { m, k } = env;
  const { UI } = k;
  const ink = chromeInk(k);
  const { W, bezel: b, topBar, hintBar, stand } = tvGeometry;
  const sw = W - 2 * b;
  const sh = Math.round((sw * 9) / 16);
  const bodyH = sh + 2 * b;
  const padX = Math.max(14, k.inset + 5);
  const padY = Math.max(10, k.inset + 5);
  const availH = sh - topBar - hintBar - 2 * padY;
  const layout = layoutTv(body, sw - 2 * padX, availH, env);
  const titleStyle = k.display(10.4, true);
  const tabStyle = (on: boolean) => k.fs(8.6, on);
  const tabs = (navEl?.items.filter(Boolean) ?? []).slice(0, 5);
  const active = Math.max(0, tabs.findIndex((item) => item.toLowerCase() === (navEl?.value ?? '').toLowerCase()));
  const heading = m.fit(k.caps(title), titleStyle, tabs.length ? 120 : 220);
  const hints = [{ key: 'A', label: 'Wybierz', primary: true }, { key: 'B', label: 'Wstecz', primary: false }, { key: 'Y', label: 'Opcje', primary: false }];
  return {
    width: W,
    height: bodyH + stand,
    needed: bodyH + stand,
    fits: layout.fits,
    hots: () => [],
    paint(doc, fonts) {
      const cx = W / 2;
      const foot = k.plain ? '#64748b' : mix(k.spec.bezel, k.spec.bezelLine, 0.55);
      shadow(doc, 0, 0, W, bodyH, 9, 1.7);
      polygon(doc, [{ x: cx - 30, y: bodyH - 2 }, { x: cx + 30, y: bodyH - 2 }, { x: cx + 18, y: bodyH + stand - 5 }, { x: cx - 18, y: bodyH + stand - 5 }], { fill: foot, fo: 0.8 });
      rrect(doc, cx - 70, bodyH + stand - 6, 140, 6, 3, { fill: foot });
      rrect(doc, 0, 0, W, bodyH, 9, { fill: k.spec.bezel });
      rrect(doc, 0.5, 0.5, W - 1, bodyH - 1, 8.5, { stroke: k.spec.bezelLine, lw: k.plain ? 0.8 : 1.2, so: 0.75 });
      circle(doc, cx, bodyH - b / 2, 1.1, { fill: k.spec.bezelLine, fo: 0.8 });
      safely(doc, () => {
        clipRounded(doc, b, b, sw, sh, 3);
        rectP(doc, b, b, sw, sh, { fill: UI.bg });
        const contentY = b + topBar;
        const contentH = sh - topBar - hintBar;
        if (!k.plain) k.backdrop(doc, b, contentY, sw, contentH);
        safely(doc, () => {
          doc.rect(b, contentY, sw, contentH).clip();
          const yOff = layout.centred ? Math.max(0, (availH - layout.h) / 2) : 0;
          for (const placed of layout.items) placed.block.paint(doc, fonts, b + padX + placed.x, contentY + padY + yOff + placed.y);
          if (dropped) drawMoreDots(doc, k, cx, contentY + contentH - 7);
        });
        if (!k.plain) k.frame(doc, b, contentY, sw, contentH);
        rectP(doc, b, b, sw, topBar, { fill: UI.chrome });
        segment(doc, b, contentY, b + sw, contentY, ink.line, 0.9);
        const ty = b + topBar / 2;
        k.rrect(doc, b + 10, ty - 6, 12, 12, 3, { fill: UI.primary });
        drawIcon(doc, 'bolt', b + 16, ty, 8, UI.onPrimary, 1);
        drawText(doc, fonts, heading, b + 29, ty, titleStyle, ink.text);
        let tx = b + 29 + m.width(heading, titleStyle) + 20;
        tabs.forEach((label, i) => {
          const text = m.fit(k.caps(label), tabStyle(i === active), 70);
          const tw = m.width(text, tabStyle(i === active));
          if (tx + tw > b + sw - 74) return;
          drawText(doc, fonts, text, tx, ty, tabStyle(i === active), i === active ? ink.text : ink.muted);
          if (i === active) segment(doc, tx, contentY - 1.6, tx + tw, contentY - 1.6, k.plain ? UI.primary : UI.accent, 1.8);
          tx += tw + 14;
        });
        drawGamepad(doc, b + sw - 54, ty, 15, ink.muted);
        drawText(doc, fonts, '21:07', b + sw - 12, ty, k.fs(8.6, true), ink.text, 'right');
        const hintY = b + sh - hintBar;
        rectP(doc, b, hintY, sw, hintBar, { fill: UI.chrome });
        segment(doc, b, hintY, b + sw, hintY, ink.line, 0.9);
        let hx = b + 14;
        for (const hint of hints) {
          const label = k.caps(hint.label);
          const style = k.fs(8.4, hint.primary);
          circle(doc, hx + 5.4, hintY + hintBar / 2, 5.4, hint.primary ? { fill: UI.primary } : { stroke: ink.muted, lw: 0.9 });
          drawText(doc, fonts, hint.key, hx + 5.4, hintY + hintBar / 2, k.fs(7, true), hint.primary ? UI.onPrimary : ink.text, 'center');
          drawText(doc, fonts, label, hx + 14, hintY + hintBar / 2, style, hint.primary ? ink.text : ink.muted);
          hx += 14 + m.width(label, style) + 16;
        }
      });
    },
  };
}

function terminalSource(elements: El[]): string {
  return elements.map((el) => {
    if (el.type === 'code') return [el.label, ...el.items].filter(Boolean).join('\n');
    if (el.type === 'heading') return `# ${el.label || el.value}`;
    return [el.label, el.value, ...el.items].filter(Boolean).join(' ');
  }).filter(Boolean).join('\n');
}

function planTerminal(title: string, lines: string[], keep: number, m: Measure, k: Kit): Plan {
  const W = 460;
  const barH = 24;
  const lineH = 13.4;
  const charW = m.width('0', k.T.mono);
  const shown = keep >= lines.length ? lines : [...lines.slice(0, Math.max(0, keep - 1)), '…'];
  const needed = barH + 12 + (shown.length + 1) * lineH + 12;
  const heading = m.fit(k.caps(title), k.fs(8.8), W - 160);
  const { UI, spec } = k;
  const R = k.plain || spec.shape === 'round' || spec.shape === 'leaf' ? 9 : 3;
  const bar = mix(UI.dark, UI.borderStrong, 0.22);
  const palettes = k.plain
    ? { body: '#0b1220', bar: '#141d33', line: '#233049', title: '#94a3b8', rim: '#1e293b', dots: [palette.rose, palette.amber, palette.green] }
    : { body: UI.dark, bar, line: mix(UI.dark, UI.borderStrong, 0.45), title: mix('#ffffff', bar, 0.3), rim: spec.bezelLine, dots: [UI.danger, UI.warning, UI.success] };
  return {
    width: W,
    height: Math.max(150, needed),
    needed,
    hots: () => [],
    paint(doc, fonts, height) {
      shadow(doc, 0, 0, W, height, R, 1.7);
      rrect(doc, 0, 0, W, height, R, { fill: palettes.body });
      safely(doc, () => {
        clipRounded(doc, 0, 0, W, height, R);
        rectP(doc, 0, 0, W, barH, { fill: palettes.bar });
        segment(doc, 0, barH, W, barH, palettes.line, 0.8);
        palettes.dots.forEach((color, i) => circle(doc, 14 + i * 12.5, barH / 2, 4.2, { fill: color }));
        drawText(doc, fonts, heading, W / 2, barH / 2, k.fs(8.8), palettes.title, 'center');
        doc.rect(0, barH, W, height - barH).clip();
        shown.forEach((line, i) => drawCodeLine(doc, fonts, line, 14, barH + 12 + lineH * (i + 0.5), charW));
        const cy = barH + 12 + lineH * (shown.length + 0.5);
        drawCodeLine(doc, fonts, '$', 14, cy, charW);
        rectP(doc, 14 + charW * 2, cy - 5, charW * 0.95, 10, { fill: '#e2e8f0', fo: 0.85 });
      });
      rrect(doc, 0.5, 0.5, W - 1, height - 1, R, { stroke: palettes.rim, lw: k.plain ? 1 : 1.2 });
    },
  };
}

// ───────────────────────────── mockups: fitting ─────────────────────────────

type Fitted = { plan: Plan; scale: number; height: number };

// Shrinks uniformly down to minScale, then drops trailing content; a lone oversized block is cropped instead.
function fitPlan(build: (keep: number) => Plan, count: number, nominal: number, minScale: number, maxW: number, maxH: number): Fitted {
  for (let keep = count; ; keep -= 1) {
    const plan = build(keep);
    const widthCap = Math.min(nominal, maxW / plan.width);
    const target = Math.min(minScale, widthCap);
    const scale = Math.min(widthCap, maxH / plan.needed);
    if (scale >= target - 1e-6) return { plan, scale, height: Math.min(plan.height, maxH / scale) };
    if (keep <= 1) return { plan, scale: target, height: Math.min(plan.height, maxH / target) };
  }
}

type Legend = { width: number; height: number; paint(doc: Doc, fonts: PdfFonts, x: number, y: number): void };

function buildLegend(m: Measure, hots: Hot[], maxW: number, maxH: number): Legend | undefined {
  if (!hots.length || maxW < 130 || maxH < 60) return undefined;
  const style = fs(8.6);
  const widest = Math.max(...hots.map((hot) => m.width(hot.name, style)));
  const width = clamp(widest + 54, 200, Math.min(300, maxW));
  const textW = width - 46;
  const lineH = 10.8;
  const rowGap = 8;
  const all = hots.map((hot, i) => ({ n: i + 1, lines: m.wrap(hot.name, style, textW, 2) }));
  const headH = 30;
  const heightOf = (rows: typeof all, more: number) => headH + rows.reduce((acc, row) => acc + row.lines.length * lineH + rowGap, 0) + (more ? 14 : 0) + 4;
  let rows = all;
  while (rows.length > 1 && heightOf(rows, all.length - rows.length) > maxH) rows = rows.slice(0, -1);
  const more = all.length - rows.length;
  const height = Math.min(maxH, heightOf(rows, more));
  return {
    width,
    height,
    paint(doc, fonts, x, y) {
      shadow(doc, x, y, width, height, 11, 1);
      rrect(doc, x, y, width, height, 11, { fill: noteUi.white, stroke: noteUi.border, lw: 1 });
      drawText(doc, fonts, 'Elementy interaktywne', x + 16, y + 15, fs(8.2, true), noteUi.muted);
      segment(doc, x + 14, y + 27, x + width - 14, y + 27, noteUi.border, 0.8);
      let cy = y + headH + 2;
      for (const row of rows) {
        drawBadge(doc, fonts, x + 22, cy + lineH / 2 + 1, row.n, 7.6);
        row.lines.forEach((line, i) => drawText(doc, fonts, line, x + 38, cy + lineH / 2 + 1 + i * lineH, style, noteUi.text));
        cy += row.lines.length * lineH + rowGap;
      }
      if (more) drawText(doc, fonts, `+${more} więcej`, x + 38, cy + 4, fs(8.2), noteUi.muted);
    },
  };
}

const deviceNames: Record<DeviceKind, string> = {
  phone: 'Makieta ekranu telefonu',
  tablet: 'Makieta ekranu tabletu',
  desktop: 'Makieta okna aplikacji',
  browser: 'Makieta aplikacji w przeglądarce',
  terminal: 'Makieta terminala',
  tv: 'Makieta ekranu telewizora',
};

// Unknown devices are drawn as a desktop window: a wide layout is the safest guess for anything that is not a handheld.
function deviceOf(value: unknown): DeviceKind {
  return (Object.keys(deviceNames) as DeviceKind[]).find((kind) => kind === value) ?? 'desktop';
}

type Prepared = { device: DeviceKind; title: string; body: El[]; nav: El | undefined; env: BuildEnv };

function prepareMockup(ctx: VisualRenderContext, spec: MockupSpec): Prepared {
  const k = kitFor(ctx.skin);
  const m = createMeasure(ctx);
  const device = deviceOf(spec?.device);
  const all = normalizeElements(spec?.elements, m, k);
  const title = m.clean(cleanTitle(spec?.screenTitle, cleanTitle(spec?.title, 'Ekran')), k.T.title);
  const nav = device === 'terminal' ? undefined : all.find((el) => el.type === 'nav');
  const body = all.filter((el) => el.type !== 'nav');
  // The focus highlight of a television goes to the first primary action of the screen.
  const focus = device === 'tv' ? (body.find((el) => el.type === 'button' && !['secondary', 'danger', 'ghost'].includes(el.variant)) ?? body.find((el) => el.type === 'button')) : undefined;
  return { device, title, body, nav, env: { m, device, compact: device === 'desktop' || device === 'browser', k, focus } };
}

function mockupDescription(prep: Prepared): string {
  return `${deviceNames[prep.device]}: ${prep.title}`;
}

function fitMockup(prep: Prepared, W: number, maxH: number): Fitted & { count: number } {
  const { device, title, body, nav, env } = prep;
  if (device === 'terminal') {
    const charW = env.m.width('0', env.k.T.mono);
    const lines = codeLines(env.m, terminalSource(body), Math.max(10, Math.floor((460 - 28) / charW)), 400);
    return { ...fitPlan((keep) => planTerminal(title, lines, keep, env.m, env.k), lines.length, 1, 0.7, W, maxH), count: lines.length };
  }
  if (device === 'desktop' || device === 'browser') {
    return { ...fitPlan((keep) => planWindow(title, body.slice(0, keep), nav, env, keep < body.length), body.length, 1, 0.7, W, maxH), count: body.length };
  }
  if (device === 'tv') {
    // The screen has a fixed 16:9 shape, so trailing elements are dropped until the rest fits inside it.
    let keep = body.length;
    let plan = planTv(title, body, nav, env, false);
    while (!plan.fits && keep > 1) {
      keep -= 1;
      plan = planTv(title, body.slice(0, keep), nav, env, true);
    }
    return { ...fitPlan(() => plan, 1, 1.12, 0.6, W, maxH), count: body.length };
  }
  return { ...fitPlan((keep) => planHandheld(device, title, body.slice(0, keep), nav, env, keep < body.length), body.length, 0.78, 0.7, W, maxH), count: body.length };
}

export function renderMockup(ctx: VisualRenderContext, spec: MockupSpec, bounds: VisualBounds): RenderedVisual {
  const description = `${deviceNames[deviceOf(spec?.device)]}: ${cleanTitle(spec?.screenTitle, cleanTitle(spec?.title, 'Ekran'))}`;
  return guarded(ctx, bounds, description, () => {
    const { W, maxH } = boundsOf(bounds);
    const prep = prepareMockup(ctx, spec);
    const { plan, scale, height } = fitMockup(prep, W, maxH);
    const deviceW = plan.width * scale;
    const deviceH = height * scale;
    const handheld = prep.device === 'phone' || prep.device === 'tablet';
    const hots = handheld ? plan.hots(height) : [];
    const legend = handheld ? buildLegend(prep.env.m, hots, W - deviceW - 24, deviceH) : undefined;
    const gap = 24;
    const totalW = deviceW + (legend ? gap + legend.width : 0);
    const totalH = Math.max(deviceH, legend?.height ?? 0);
    const dy = (totalH - deviceH) / 2;
    const ops: Op[] = [(doc, fonts) => {
      doc.translate(0, dy);
      doc.scale(scale);
      plan.paint(doc, fonts, height, Boolean(legend));
    }];
    if (legend) ops.push((doc, fonts) => legend.paint(doc, fonts, deviceW + gap, (totalH - legend.height) / 2));
    return makeVisual(ctx, Math.min(W, totalW), Math.min(maxH, totalH), 1, ops, mockupDescription(prep).replace(/^.*?:/, `${deviceNames[prep.device]}:`));
  });
}

export function renderMockupRow(ctx: VisualRenderContext, specs: MockupSpec[], bounds: VisualBounds): RenderedVisual {
  const list = (Array.isArray(specs) ? specs : []).filter((spec) => spec && typeof spec === 'object').slice(0, 3);
  if (!list.length) return placeholderVisual(ctx, bounds, 'Brak ekranów do wyświetlenia', 'Makiety ekranów: brak danych');
  if (list.some((spec) => deviceOf(spec.device) !== 'phone')) return renderMockup(ctx, list[0]!, bounds);
  const titles = list.map((spec) => cleanTitle(spec.screenTitle, cleanTitle(spec.title, 'Ekran')));
  return guarded(ctx, bounds, `Makiety ekranów telefonu: ${titles.join(', ')}`, () => {
    const { W, maxH } = boundsOf(bounds);
    const items = list.map((spec) => {
      const prep = prepareMockup(ctx, spec);
      return { prep, keep: prep.body.length };
    });
    const m = items[0]!.prep.env.m;
    const n = items.length;
    const gap = n === 3 ? 14 : 18;
    const g = handhelds.phone;
    const chipStyle = fs(8.2, true);
    const chipArea = 27;
    const nominal = Math.min(0.78, (W - gap * (n - 1)) / (n * g.w));
    const build = () => items.map((item) => planHandheld('phone', item.prep.title, item.prep.body.slice(0, item.keep), item.prep.nav, item.prep.env, item.keep < item.prep.body.length));
    const minScale = Math.min(0.7, nominal);
    let plans = build();
    let tallest = Math.max(...plans.map((plan) => plan.needed));
    while (Math.min(nominal, (maxH - chipArea) / tallest) < minScale - 1e-6) {
      const candidates = items.map((item, i) => ({ i, keep: item.keep, h: plans[i]!.needed })).filter((c) => c.keep > 1);
      if (!candidates.length) break;
      candidates.sort((a, b) => b.h - a.h);
      items[candidates[0]!.i]!.keep -= 1;
      plans = build();
      tallest = Math.max(...plans.map((plan) => plan.needed));
    }
    const scale = Math.min(nominal, Math.max(minScale, (maxH - chipArea) / tallest));
    const height = Math.min(Math.max(...plans.map((plan) => plan.height)), (maxH - chipArea) / scale);
    const phoneW = g.w * scale;
    const totalW = phoneW * n + gap * (n - 1);
    const ops: Op[] = plans.map((plan, i) => (doc: Doc, fonts: PdfFonts) => {
      doc.translate(i * (phoneW + gap), 0);
      doc.scale(scale);
      plan.paint(doc, fonts, height, false);
    });
    items.forEach((item, i) => {
      const label = m.fit(item.prep.title, chipStyle, phoneW + 8);
      const chipW = m.width(label, chipStyle) + 18;
      ops.push((doc, fonts) => {
        const cx = i * (phoneW + gap) + phoneW / 2;
        const cy = height * scale + 9 + 8.5;
        rrect(doc, cx - chipW / 2, cy - 8.5, chipW, 17, 8.5, { fill: noteUi.white, stroke: noteUi.border, lw: 0.9 });
        drawText(doc, fonts, label, cx, cy, chipStyle, noteUi.text, 'center');
      });
    });
    return makeVisual(ctx, Math.min(W, totalW), Math.min(maxH, height * scale + chipArea), 1, ops, `Makiety ekranów telefonu: ${titles.join(', ')}`);
  });
}

// ───────────────────────────── diagrams: model ─────────────────────────────

type DKind = DiagramSpec['kind'];
type DShape = 'box' | 'round' | 'diamond' | 'database' | 'actor' | 'cloud' | 'document' | 'start' | 'end';
type Orient = 'TB' | 'LR';
type DNode = { id: string; label: string; detail: string; shape: DShape; tone: ToneName; group: string };
type DEdge = { from: number; to: number; label: string; dashed: boolean };
type DModel = { kind: DKind; nodes: DNode[]; edges: DEdge[]; direction: Orient; dense: boolean };

const DIAGRAM_SHAPES: DShape[] = ['box', 'round', 'diamond', 'database', 'actor', 'cloud', 'document', 'start', 'end'];
const DIAGRAM_TONES: ToneName[] = ['primary', 'secondary', 'accent', 'success', 'warning', 'danger', 'neutral'];
const diagramNames: Record<DKind, string> = {
  flow: 'Diagram przepływu', architecture: 'Diagram architektury', sequence: 'Diagram sekwencji', state: 'Diagram stanów',
  er: 'Diagram związków encji',
};
const EDGE_INK = '#64748b';
const MAX_DIAGRAM_NODES = 60;
const MAX_DIAGRAM_EDGES = 160;

const asText = (value: unknown): string => (typeof value === 'string' ? value : typeof value === 'number' ? String(value) : '');

function normalizeDiagram(spec: DiagramSpec, m: Measure): DModel {
  const kind = (['flow', 'architecture', 'sequence', 'state', 'er'] as const).find((item) => item === spec?.kind) ?? 'flow';
  const labelStyle = fs(9.4, true);
  const detailStyle = fs(7.8);
  const nodes: DNode[] = [];
  const index = new Map<string, number>();
  for (const raw of (Array.isArray(spec?.nodes) ? spec.nodes : []).slice(0, MAX_DIAGRAM_NODES * 2)) {
    if (!raw || typeof raw !== 'object' || nodes.length >= MAX_DIAGRAM_NODES) continue;
    const id = asText(raw.id).trim() || `wezel-${nodes.length + 1}`;
    if (index.has(id)) continue;
    const detail = m.clean(asText(raw.detail), detailStyle);
    const label = m.clean(asText(raw.label), labelStyle) || m.clean(id.replace(/[-_]+/g, ' '), labelStyle) || `Element ${nodes.length + 1}`;
    index.set(id, nodes.length);
    nodes.push({
      id, label, detail,
      shape: DIAGRAM_SHAPES.find((shape) => shape === raw.shape) ?? 'box',
      tone: DIAGRAM_TONES.find((tone) => tone === raw.tone) ?? 'neutral',
      group: m.clean(asText(raw.group), detailStyle),
    });
  }
  const edges: DEdge[] = [];
  const seen = new Set<string>();
  for (const raw of (Array.isArray(spec?.edges) ? spec.edges : []).slice(0, MAX_DIAGRAM_EDGES * 2)) {
    if (!raw || typeof raw !== 'object' || edges.length >= MAX_DIAGRAM_EDGES) continue;
    const from = index.get(asText(raw.from).trim());
    const to = index.get(asText(raw.to).trim());
    if (from === undefined || to === undefined) continue;
    const label = m.clean(asText(raw.label), detailStyle);
    const dashed = raw.style === 'dashed';
    const key = `${from}>${to}|${label}|${dashed}`;
    if (seen.has(key) && kind !== 'sequence') continue;
    seen.add(key);
    edges.push({ from, to, label, dashed });
  }
  const dense = kind !== 'sequence' && (edges.length >= 20 || edges.length > nodes.length * 2);
  return { kind, nodes, edges, direction: spec?.direction === 'LR' ? 'LR' : 'TB', dense };
}

// ───────────────────────────── diagrams: density levels ─────────────────────────────

type Density = {
  label: FontStyle; detail: FontStyle; edge: FontStyle; attr: FontStyle; small: FontStyle;
  padX: number; padY: number; maxText: number; minW: number; minH: number;
  gapB: number; gapA: number; step: number; portStep: number; dummyGap: number;
};

const densities: Density[] = [
  {
    label: fs(9.4, true), detail: fs(7.8), edge: fs(7.8), attr: fs(7.8), small: fs(7.2, true),
    padX: 13, padY: 9, maxText: 132, minW: 66, minH: 34, gapB: 30, gapA: 36, step: 7.5, portStep: 11, dummyGap: 12,
  },
  {
    label: fs(9, true), detail: fs(7.5), edge: fs(7.5), attr: fs(7.5), small: fs(7, true),
    padX: 11, padY: 7.5, maxText: 116, minW: 58, minH: 30, gapB: 22, gapA: 28, step: 6.5, portStep: 9.5, dummyGap: 10,
  },
  {
    label: fs(8.5, true), detail: fs(7.2), edge: fs(7.2), attr: fs(7.2), small: fs(6.8, true),
    padX: 9, padY: 6.5, maxText: 100, minW: 52, minH: 27, gapB: 16, gapA: 22, step: 5.5, portStep: 8.5, dummyGap: 8,
  },
  {
    label: fs(8, true), detail: fs(6.9), edge: fs(6.9), attr: fs(6.9), small: fs(6.6, true),
    padX: 8, padY: 5.5, maxText: 92, minW: 46, minH: 24, gapB: 12, gapA: 17, step: 5, portStep: 8, dummyGap: 7,
  },
];

// ───────────────────────────── diagrams: node shapes ─────────────────────────────

type CoreKind = 'rect' | 'diamond' | 'ellipse' | 'pill';
// A node is a bounding box plus an "origin" (where edges aim) and a core outline around that origin.
type NodeBox = {
  shape: DShape;
  w: number; h: number;
  ox: number; oy: number;
  core: CoreKind;
  cw: number; ch: number;
  paint(doc: Doc, fonts: PdfFonts, x: number, y: number): void;
};

type TextBlock = { lines: string[]; dlines: string[]; w: number; h: number; lh: number; dh: number };

// Wraps text and then narrows the measure while the number of lines stays the same, which balances ragged lines.
function wrapBalanced(m: Measure, text: string, style: FontStyle, maxW: number, maxLines: number): string[] {
  let lines = m.wrap(text, style, maxW, maxLines).map((line) => m.fit(line, style, maxW));
  if (lines.length < 2) return lines;
  const count = lines.length;
  const widest = (items: string[]) => Math.max(...items.map((line) => m.width(line, style)));
  for (let w = widest(lines) - 3; w > maxW * 0.4; w -= 3) {
    const probe = m.wrap(text, style, w);
    if (probe.length !== count || widest(probe) > w + 0.5) break;
    lines = probe;
  }
  return lines;
}

function textBlock(m: Measure, label: string, detail: string, D: Density, maxW: number, labelLines = 3, detailLines = 2): TextBlock {
  const lines = wrapBalanced(m, label, D.label, maxW, labelLines);
  const dlines = detail ? wrapBalanced(m, detail, D.detail, maxW, detailLines) : [];
  const lh = D.label.size * 1.24;
  const dh = D.detail.size * 1.22;
  const w = Math.max(0, ...lines.map((line) => m.width(line, D.label)), ...dlines.map((line) => m.width(line, D.detail)));
  return { lines, dlines, w, h: lines.length * lh + (dlines.length ? 2.5 + dlines.length * dh : 0), lh, dh };
}

function paintTextBlock(
  doc: Doc, fonts: PdfFonts, tb: TextBlock, cx: number, cy: number, D: Density, color: string, detailColor: string, align: Align = 'center',
): void {
  let y = cy - tb.h / 2;
  for (const line of tb.lines) {
    drawText(doc, fonts, line, cx, y + tb.lh / 2, D.label, color, align);
    y += tb.lh;
  }
  y += 2.5;
  for (const line of tb.dlines) {
    drawText(doc, fonts, line, cx, y + tb.dh / 2, D.detail, detailColor, align);
    y += tb.dh;
  }
}

function closedRounded(doc: Doc, pts: Pt[], radius: number): void {
  const first = pts[0];
  const second = pts[1];
  if (!first || !second || pts.length < 3) return;
  const mid = { x: (first.x + second.x) / 2, y: (first.y + second.y) / 2 };
  roundedPath(doc, [mid, ...pts.slice(1), first, mid], radius);
  doc.closePath();
}

function cylinderPath(doc: Doc, x: number, y: number, w: number, h: number, ry: number): void {
  const rx = w / 2;
  const k = KAPPA;
  doc.moveTo(x, y + ry);
  doc.bezierCurveTo(x, y + ry * (1 - k), x + rx * (1 - k), y, x + rx, y);
  doc.bezierCurveTo(x + rx * (1 + k), y, x + w, y + ry * (1 - k), x + w, y + ry);
  doc.lineTo(x + w, y + h - ry);
  doc.bezierCurveTo(x + w, y + h - ry * (1 - k), x + rx * (1 + k), y + h, x + rx, y + h);
  doc.bezierCurveTo(x + rx * (1 - k), y + h, x, y + h - ry * (1 - k), x, y + h - ry);
  doc.closePath();
}

// Scalloped outline: bumps are cubic arcs bulging outwards between points on an inner ellipse.
function cloudPath(doc: Doc, x: number, y: number, w: number, h: number): void {
  const bumps = clamp(Math.round(((w + h) * 1.5) / 24), 7, 14);
  const chord = (Math.PI * (w + h) * 0.5) / bumps;
  const bulge = chord * 0.36;
  const rx = w / 2 - bulge * 0.85;
  const ry = h / 2 - bulge * 0.85;
  const cx = x + w / 2;
  const cy = y + h / 2;
  const pts = Array.from({ length: bumps }, (_, i) => {
    const angle = (TAU * i) / bumps - Math.PI / 2;
    return { x: cx + rx * Math.cos(angle), y: cy + ry * Math.sin(angle) };
  });
  doc.moveTo(pts[0]!.x, pts[0]!.y);
  for (let i = 0; i < bumps; i += 1) {
    const p = pts[i]!;
    const q = pts[(i + 1) % bumps]!;
    const dx = q.x - p.x;
    const dy = q.y - p.y;
    const len = Math.hypot(dx, dy) || 1;
    let nx = dy / len;
    let ny = -dx / len;
    if (nx * ((p.x + q.x) / 2 - cx) + ny * ((p.y + q.y) / 2 - cy) < 0) {
      nx = -nx;
      ny = -ny;
    }
    const lift = (4 / 3) * (len * 0.4);
    doc.bezierCurveTo(p.x + nx * lift, p.y + ny * lift, q.x + nx * lift, q.y + ny * lift, q.x, q.y);
  }
  doc.closePath();
}

function drawPerson(doc: Doc, cx: number, cy: number, size: number, color: string): void {
  doc.save();
  doc.fillColor(color);
  doc.circle(cx, cy - size * 0.2, size * 0.2).fill();
  doc.moveTo(cx - size * 0.36, cy + size * 0.42);
  arcTo(doc, cx, cy + size * 0.42, size * 0.36, Math.PI, TAU);
  doc.closePath().fill();
  doc.restore();
}

const nodeStroke = (tone: (typeof tones)[ToneName]) => mix(tone.stroke, tone.solid, 0.34);

function softShadow(doc: Doc, trace: () => void): void {
  for (const [dy, opacity] of [[1, 0.05], [2.2, 0.035]] as const) {
    doc.save();
    doc.translate(0, dy);
    doc.fillColor('#0f172a', opacity);
    trace();
    doc.fill();
    doc.restore();
  }
}

function buildNodeBox(m: Measure, node: DNode, D: Density, orient: Orient, minAcross: number, minAlong = 0): NodeBox {
  const tone = toneOf(node.tone);
  const stroke = nodeStroke(tone);
  const across = (w: number, h: number): [number, number] =>
    (orient === 'TB' ? [Math.max(w, minAcross), Math.max(h, minAlong)] : [Math.max(w, minAlong), Math.max(h, minAcross)]);
  switch (node.shape) {
    case 'diamond': {
      const tb = textBlock(m, node.label, node.detail, D, D.maxText * 0.74, 3, 2);
      const ratio = 1.7;
      const base = Math.max(D.minW + 16, tb.w + tb.h * ratio + 16);
      const [w, h] = across(base, Math.max(D.minH + 14, base / ratio, tb.h + 22));
      return {
        shape: 'diamond', w, h, ox: w / 2, oy: h / 2, core: 'diamond', cw: w, ch: h,
        paint(doc, fonts, x, y) {
          const pts = [{ x: x + w / 2, y }, { x: x + w, y: y + h / 2 }, { x: x + w / 2, y: y + h }, { x, y: y + h / 2 }];
          softShadow(doc, () => closedRounded(doc, pts, 4));
          paint(doc, { fill: tone.fill, stroke, lw: 1.1 }, () => closedRounded(doc, pts, 4));
          paintTextBlock(doc, fonts, tb, x + w / 2, y + h / 2, D, tone.text, EDGE_INK);
        },
      };
    }
    case 'database': {
      const tb = textBlock(m, node.label, node.detail, D, D.maxText);
      const ry = 6;
      const [w, h] = across(Math.max(D.minW, tb.w + 2 * D.padX), Math.max(D.minH + 10, tb.h + 2 * D.padY + 3 * ry));
      return {
        shape: 'database', w, h, ox: w / 2, oy: h / 2, core: 'rect', cw: w, ch: h,
        paint(doc, fonts, x, y) {
          softShadow(doc, () => cylinderPath(doc, x, y, w, h, ry));
          paint(doc, { fill: tone.fill, stroke, lw: 1.1 }, () => cylinderPath(doc, x, y, w, h, ry));
          paint(doc, { fill: tint(tone.fill, 0.55), stroke, lw: 1.1 }, () => doc.ellipse(x + w / 2, y + ry, w / 2, ry));
          paintTextBlock(doc, fonts, tb, x + w / 2, y + (h + ry) / 2, D, tone.text, EDGE_INK);
        },
      };
    }
    case 'cloud': {
      const tb = textBlock(m, node.label, node.detail, D, D.maxText * 0.8);
      const [w, h] = across(Math.max(D.minW + 22, tb.w / 0.72 + 14), Math.max(D.minH + 16, tb.h / 0.58 + 10));
      return {
        shape: 'cloud', w, h, ox: w / 2, oy: h / 2, core: 'ellipse', cw: w * 0.92, ch: h * 0.92,
        paint(doc, fonts, x, y) {
          softShadow(doc, () => cloudPath(doc, x, y, w, h));
          paint(doc, { fill: tone.fill, stroke, lw: 1.1, round: true }, () => cloudPath(doc, x, y, w, h));
          paintTextBlock(doc, fonts, tb, x + w / 2, y + h / 2, D, tone.text, EDGE_INK);
        },
      };
    }
    case 'document': {
      const tb = textBlock(m, node.label, node.detail, D, D.maxText);
      const fold = 9;
      const [w, h] = across(Math.max(D.minW, tb.w + 2 * D.padX), Math.max(D.minH + 4, tb.h + 2 * D.padY + 4));
      return {
        shape: 'document', w, h, ox: w / 2, oy: h / 2, core: 'rect', cw: w, ch: h,
        paint(doc, fonts, x, y) {
          const pts = [{ x, y }, { x: x + w - fold, y }, { x: x + w, y: y + fold }, { x: x + w, y: y + h }, { x, y: y + h }];
          softShadow(doc, () => closedRounded(doc, pts, 3));
          paint(doc, { fill: tone.fill, stroke, lw: 1.1 }, () => closedRounded(doc, pts, 3));
          paint(doc, { fill: tint(tone.stroke, 0.35), stroke, lw: 0.9, round: true }, () =>
            doc.polygon([x + w - fold, y], [x + w - fold, y + fold], [x + w, y + fold]));
          paintTextBlock(doc, fonts, tb, x + w / 2, y + h / 2 + 1.5, D, tone.text, EDGE_INK);
        },
      };
    }
    case 'actor': {
      const tb = textBlock(m, node.label, node.detail, D, 96, 2, 1);
      const icon = 30;
      const w = Math.max(icon, tb.w) + (orient === 'TB' ? 0 : 0);
      const h = icon + 5 + tb.h;
      return {
        shape: 'actor', w, h, ox: w / 2, oy: orient === 'TB' ? h / 2 : icon / 2,
        core: orient === 'TB' ? 'rect' : 'ellipse', cw: orient === 'TB' ? Math.max(w, minAcross) : icon, ch: orient === 'TB' ? h : icon,
        paint(doc, fonts, x, y) {
          const cx = x + w / 2;
          softShadow(doc, () => doc.circle(cx, y + icon / 2, icon / 2));
          paint(doc, { fill: tone.fill, stroke, lw: 1.1 }, () => doc.circle(cx, y + icon / 2, icon / 2));
          drawPerson(doc, cx, y + icon / 2 + 0.5, icon * 0.62, tone.solid);
          paintTextBlock(doc, fonts, tb, cx, y + icon + 5 + tb.h / 2, D, tone.text, EDGE_INK);
        },
      };
    }
    case 'start':
    case 'end': {
      const isEnd = node.shape === 'end';
      const r = isEnd ? 9.5 : 7.5;
      const tb = textBlock(m, node.label, '', D, 96, 2, 0);
      const horizontal = orient === 'TB';
      const w = horizontal ? 2 * r + 6 + tb.w : Math.max(2 * r, tb.w);
      const h = horizontal ? Math.max(2 * r, tb.h) : 2 * r + 4 + tb.h;
      const ox = horizontal ? r : w / 2;
      const oy = horizontal ? h / 2 : r;
      return {
        shape: node.shape, w, h, ox, oy, core: 'ellipse', cw: 2 * r, ch: 2 * r,
        paint(doc, fonts, x, y) {
          const cx = x + ox;
          const cy = y + oy;
          softShadow(doc, () => doc.circle(cx, cy, r));
          if (isEnd) {
            paint(doc, { fill: '#ffffff', stroke: tone.solid, lw: 1.3 }, () => doc.circle(cx, cy, r));
            paint(doc, { fill: tone.solid }, () => doc.circle(cx, cy, r - 3.6));
          } else {
            paint(doc, { fill: tone.solid, stroke: shade(tone.solid, 0.15), lw: 0.8 }, () => doc.circle(cx, cy, r));
          }
          if (horizontal) paintTextBlock(doc, fonts, tb, x + 2 * r + 6 + tb.w / 2, cy, D, tone.text, EDGE_INK, 'center');
          else paintTextBlock(doc, fonts, tb, cx, y + 2 * r + 4 + tb.h / 2, D, tone.text, EDGE_INK);
        },
      };
    }
    default: {
      const round = node.shape === 'round';
      const tb = textBlock(m, node.label, node.detail, D, D.maxText);
      const [w, h] = across(Math.max(D.minW, tb.w + 2 * D.padX + (round ? 8 : 0)), Math.max(D.minH, tb.h + 2 * D.padY));
      const radius = round ? h / 2 : Math.min(8, h / 2);
      return {
        shape: node.shape, w, h, ox: w / 2, oy: h / 2, core: round ? 'pill' : 'rect', cw: w, ch: h,
        paint(doc, fonts, x, y) {
          shadow(doc, x, y, w, h, radius);
          rrect(doc, x, y, w, h, radius, { fill: tone.fill, stroke, lw: 1.1 });
          paintTextBlock(doc, fonts, tb, x + w / 2, y + h / 2, D, tone.text, EDGE_INK);
        },
      };
    }
  }
}

// ER entity: header with the entity name and a list of attributes (the first key attribute gets a PK/FK tag).
type ErAttr = { key: '' | 'pk' | 'fk'; name: string; type: string };

function parseAttributes(detail: string): ErAttr[] {
  return detail.split(/[;|\n]/).map((part) => part.trim()).filter(Boolean).map((raw) => {
    let text = raw;
    let key: ErAttr['key'] = '';
    if (/^(?:PK\b|#)/i.test(text)) {
      key = 'pk';
      text = text.replace(/^(?:PK\b|#)\s*[:\-–]?\s*/i, '');
    } else if (/^FK\b/i.test(text)) {
      key = 'fk';
      text = text.replace(/^FK\b\s*[:\-–]?\s*/i, '');
    }
    const typed = text.match(/^(.*?)\s*:\s*(.+)$/);
    return { key, name: (typed ? typed[1]! : text) || raw, type: typed ? typed[2]! : '' };
  });
}

function buildEntityCard(m: Measure, node: DNode, D: Density, orient: Orient, minAcross: number): NodeBox {
  const tone = toneOf(node.tone);
  const stroke = nodeStroke(tone);
  const all = parseAttributes(node.detail);
  const attrs = all.length > 6 ? [...all.slice(0, 5), { key: '' as const, name: `… (+${all.length - 5})`, type: '' }] : all;
  const rowH = D.attr.size * 1.75;
  const headH = D.label.size * 1.24 + 2 * D.padY * 0.72 + 2;
  const tagW = m.width('PK', D.small) + 7;
  const title = wrapBalanced(m, node.label, D.label, D.maxText + 20, 2);
  const titleW = Math.max(...title.map((line) => m.width(line, D.label)));
  const rowWidths = attrs.map((attr) => 12 + (attr.key ? tagW + 4 : 0) + m.width(attr.name, D.attr) + (attr.type ? 14 + m.width(attr.type, D.attr) : 0));
  const naturalW = Math.max(D.minW + 26, titleW + 2 * D.padX, ...rowWidths);
  const w = Math.min(Math.max(naturalW, orient === 'TB' ? minAcross : 0), 220);
  const head = Math.max(headH, title.length * D.label.size * 1.24 + 2 * D.padY * 0.72);
  const bodyH = attrs.length ? attrs.length * rowH + 6 : 8;
  const h = Math.max(head + bodyH, orient === 'LR' ? minAcross : 0);
  return {
    shape: 'box', w, h, ox: w / 2, oy: h / 2, core: 'rect', cw: w, ch: h,
    paint(doc, fonts, x, y) {
      shadow(doc, x, y, w, h, 8, 1.1);
      rrect(doc, x, y, w, h, 8, { fill: '#ffffff', stroke, lw: 1.1 });
      cornerRect(doc, x, y, w, head, [8, 8, 0, 0], { fill: tone.solid });
      const lh = D.label.size * 1.24;
      title.forEach((line, i) => drawText(doc, fonts, line, x + w / 2, y + head / 2 - ((title.length - 1) * lh) / 2 + i * lh, D.label, '#ffffff', 'center'));
      attrs.forEach((attr, i) => {
        const cy = y + head + 3 + rowH * (i + 0.5);
        if (i > 0) segment(doc, x + 8, cy - rowH / 2, x + w - 8, cy - rowH / 2, '#edf1f6', 0.7);
        let tx = x + 9;
        if (attr.key) {
          const isPk = attr.key === 'pk';
          rrect(doc, tx, cy - 4.4, tagW, 8.8, 3, { fill: isPk ? palette.amberSoft : palette.violetSoft, stroke: isPk ? palette.amberLine : palette.violetLine, lw: 0.7 });
          drawText(doc, fonts, isPk ? 'PK' : 'FK', tx + tagW / 2, cy + 0.1, D.small, isPk ? palette.amber : palette.violet, 'center');
          tx += tagW + 4;
        }
        drawText(doc, fonts, attr.name, tx, cy, attr.key === 'pk' ? { ...D.attr, bold: true } : D.attr, '#1e293b');
        if (attr.type) drawText(doc, fonts, attr.type, x + w - 8, cy, D.attr, palette.faint, 'right');
      });
    },
  };
}

// ───────────────────────────── diagrams: layered layout ─────────────────────────────

type LabelBox = { lines: string[]; w: number; h: number };

// Element of the proper layered graph: a real node or a routing dummy (dummies carry long edges across layers).
type Elem = {
  real: number;            // model node index, -1 for a dummy
  layer: number;
  lane: number;
  bl: number; br: number;  // extents across the flow axis, before / after the origin
  ta: number;              // thickness along the flow axis
  ha: number; hb: number;  // half extents of the core outline (flow axis / cross axis)
  portR: number;           // how far from the origin edges may attach
  box: NodeBox | null;
  label: LabelBox | null;  // edge label pill centred on this dummy
  up: number[]; down: number[];
  b: number; a: number;    // origin: b across the flow axis, a along it
};

type Chain = { edge: number; rev: boolean; ids: number[] };
type LaneInfo = { lane: number[]; names: string[] };

type Graph = {
  orient: Orient; D: Density; model: DModel; m: Measure;
  elems: Elem[]; layers: number[][]; virtual: boolean[]; chains: Chain[];
  loops: Map<number, number[]>;
  laneNames: string[]; laneB: Array<[number, number]>;
  ob: number[][]; ib: number[][];     // per chain segment: port coordinate on the lower-layer end / upper-layer end
  jogLevel: Map<string, number>;      // `${chain}:${segment}` -> track index inside its gap
  gapTracks: number[]; gapSize: number[]; gapPad: Array<[number, number]>;
  layerA: number[]; layerT: number[];
  headA: number;
  fixedB: boolean;
};

const LANE_PAD = 12;
const LANE_GAP = 8;
const LOOP_OUT = 14;

function edgeLabelBox(m: Measure, text: string, D: Density): LabelBox | null {
  if (!text) return null;
  const lines = wrapBalanced(m, text, D.edge, 88, 2);
  const widest = Math.max(...lines.map((line) => m.width(line, D.edge)));
  return { lines, w: Math.max(18, widest + 10), h: lines.length * D.edge.size * 1.2 + 4.8 };
}

function groupNames(model: DModel): string[] {
  const names: string[] = [];
  for (const node of model.nodes) if (node.group && !names.includes(node.group)) names.push(node.group);
  return names;
}

// Nodes without a group join the group most of their neighbours belong to; -1 marks nodes that stay unresolved.
function voteGroups(model: DModel, names: string[]): number[] {
  const lane = model.nodes.map((node) => (node.group ? names.indexOf(node.group) : -1));
  for (let pass = 0; pass < 8; pass += 1) {
    let changed = false;
    model.nodes.forEach((_, i) => {
      if (lane[i]! >= 0) return;
      const votes = new Map<number, number>();
      for (const e of model.edges) {
        const other = e.from === i ? e.to : e.to === i ? e.from : -1;
        const l = other >= 0 ? lane[other]! : -1;
        if (l >= 0) votes.set(l, (votes.get(l) ?? 0) + 1);
      }
      let best = -1;
      for (const [l, count] of votes) if (best < 0 || count > votes.get(best)! || (count === votes.get(best)! && l < best)) best = l;
      if (best >= 0) {
        lane[i] = best;
        changed = true;
      }
    });
    if (!changed) break;
  }
  return lane;
}

function assignLanes(model: DModel): LaneInfo | null {
  const names = groupNames(model);
  if (names.length < 2) return null;
  return { lane: voteGroups(model, names).map((l) => Math.max(0, l)), names };
}

// Cycle breaking by DFS (back edges are reversed), longest-path layering and a pass that pulls sources next to their targets.
function computeLayers(model: DModel): number[] {
  const n = model.nodes.length;
  const outs: number[][] = Array.from({ length: n }, () => []);
  const indegree = new Array<number>(n).fill(0);
  model.edges.forEach((e, i) => {
    if (e.from === e.to) return;
    outs[e.from]!.push(i);
    indegree[e.to]! += 1;
  });
  const state = new Array<number>(n).fill(0);
  const back = new Set<number>();
  const visit = (u: number): void => {
    state[u] = 1;
    for (const ei of outs[u]!) {
      const v = model.edges[ei]!.to;
      if (state[v] === 1) back.add(ei);
      else if (state[v] === 0) visit(v);
    }
    state[u] = 2;
  };
  for (let u = 0; u < n; u += 1) if (indegree[u] === 0 && state[u] === 0) visit(u);
  for (let u = 0; u < n; u += 1) if (state[u] === 0) visit(u);

  const succ: number[][] = Array.from({ length: n }, () => []);
  const deg = new Array<number>(n).fill(0);
  model.edges.forEach((e, i) => {
    if (e.from === e.to) return;
    const [a, b] = back.has(i) ? [e.to, e.from] : [e.from, e.to];
    succ[a]!.push(b);
    deg[b]! += 1;
  });
  const sources = deg.map((d, i) => (d === 0 ? i : -1)).filter((i) => i >= 0);
  const layer = new Array<number>(n).fill(0);
  const queue = sources.slice();
  const remaining = deg.slice();
  for (let head = 0; head < queue.length; head += 1) {
    const u = queue[head]!;
    for (const v of succ[u]!) {
      layer[v] = Math.max(layer[v]!, layer[u]! + 1);
      remaining[v]! -= 1;
      if (remaining[v] === 0) queue.push(v);
    }
  }
  for (const u of sources) {
    const targets = succ[u]!;
    if (targets.length) layer[u] = Math.min(...targets.map((v) => layer[v]!)) - 1;
  }
  const lowest = Math.min(0, ...layer);
  return layer.map((l) => l - lowest);
}

// Nodes without any edge are spread over the layers so that they form a compact block instead of one very wide row.
function spreadIsolated(model: DModel, layer: number[]): void {
  const linked = new Set<number>();
  for (const e of model.edges) if (e.from !== e.to) { linked.add(e.from); linked.add(e.to); }
  const isolated = model.nodes.map((_, i) => i).filter((i) => !linked.has(i));
  if (!isolated.length) return;
  const used = linked.size ? Math.max(...[...linked].map((i) => layer[i]!)) + 1 : 0;
  const rows = Math.max(used, Math.ceil(Math.sqrt(isolated.length)));
  isolated.forEach((node, i) => {
    layer[node] = i % rows;
  });
}

function portLimit(shape: DShape, core: CoreKind, ha: number, hb: number): number {
  if (shape === 'actor' && core === 'rect') return 0;
  switch (core) {
    case 'diamond': return hb * 0.5;
    case 'ellipse': return hb * 0.6;
    case 'pill': {
      const r = Math.min(ha, hb);
      return Math.max(0, hb - r) + r * 0.45;
    }
    default: return shape === 'database' ? hb * 0.6 : Math.max(0, hb - 8);
  }
}

// Minimal size across the flow axis so that all ports of one side fit on the node.
function acrossFor(shape: DShape, ports: number, D: Density): number {
  if (ports <= 1) return 0;
  const need = ((ports - 1) * D.portStep) / 2;
  if (shape === 'diamond') return 4 * need + 16;
  if (shape === 'cloud' || shape === 'start' || shape === 'end') return (2 * need) / 0.6 + 10;
  if (shape === 'database') return (2 * need) / 0.6 + 6;
  return 2 * (need + 10);
}

// How far (along the flow axis, from the origin) the outline is at cross-axis offset `delta`.
function reachOf(core: CoreKind, ha: number, hb: number, delta: number): number {
  const d = Math.abs(delta);
  switch (core) {
    case 'diamond': return ha * Math.max(0, 1 - d / Math.max(hb, 1));
    case 'ellipse': return ha * Math.sqrt(Math.max(0, 1 - (d / Math.max(hb, 1)) ** 2));
    case 'pill': {
      const r = Math.min(ha, hb);
      const flat = hb - r;
      return d <= flat ? ha : ha - r + Math.sqrt(Math.max(0, r * r - (d - flat) ** 2));
    }
    default: return ha;
  }
}

type SizeFloor = { w: number; h: number };

function buildGraph(
  m: Measure, model: DModel, orient: Orient, D: Density, lanes: LaneInfo | null, fixed: number[] | null, floors: SizeFloor[] | null = null,
): Graph {
  const n = model.nodes.length;
  const tb = orient === 'TB';
  const layerOf = fixed ? fixed.slice() : computeLayers(model);
  if (!fixed) spreadIsolated(model, layerOf);
  const kindOf = (ei: number): 'loop' | 'lateral' | 'chain' => {
    const e = model.edges[ei]!;
    return e.from === e.to ? 'loop' : layerOf[e.from] === layerOf[e.to] ? 'lateral' : 'chain';
  };
  const labeledGap = new Set<number>();
  const upCount = new Array<number>(n).fill(0);
  const downCount = new Array<number>(n).fill(0);
  const loops = new Map<number, number[]>();
  model.edges.forEach((e, ei) => {
    const kind = kindOf(ei);
    if (kind === 'loop') {
      loops.set(e.from, [...(loops.get(e.from) ?? []), ei]);
      return;
    }
    if (kind !== 'chain') return;
    const lo = Math.min(layerOf[e.from]!, layerOf[e.to]!);
    const hi = Math.max(layerOf[e.from]!, layerOf[e.to]!);
    if (hi - lo === 1 && e.label) labeledGap.add(lo);
    const [low, high] = layerOf[e.from]! < layerOf[e.to]! ? [e.from, e.to] : [e.to, e.from];
    downCount[low]! += 1;
    upCount[high]! += 1;
  });
  const layerCount = Math.max(0, ...layerOf) + 1;
  const merged: number[] = [];
  let extra = 0;
  for (let l = 0; l < layerCount; l += 1) {
    merged.push(l + extra);
    if (labeledGap.has(l)) extra += 1;
  }
  const total = layerCount + extra;
  const virtual = new Array<boolean>(total).fill(false);
  for (const g of labeledGap) virtual[merged[g]! + 1] = true;

  const elems: Elem[] = model.nodes.map((node, i) => {
    const floor = floors?.[i];
    const across = Math.max(acrossFor(node.shape, Math.max(upCount[i]!, downCount[i]!), D), floor?.w ?? 0);
    const box = model.kind === 'er' ? buildEntityCard(m, node, D, orient, across) : buildNodeBox(m, node, D, orient, across, floor?.h ?? 0);
    const ha = (tb ? box.ch : box.cw) / 2;
    const hb = (tb ? box.cw : box.ch) / 2;
    let br = tb ? box.w - box.ox : box.h - box.oy;
    const own = loops.get(i);
    if (own?.length) {
      const label = edgeLabelBox(m, model.edges[own[0]!]!.label, D);
      br += tb ? LOOP_OUT + 7 + (label ? label.lines.reduce((w, line) => Math.max(w, m.width(line, D.edge)), 0) : 0) : LOOP_OUT + 5 + (label ? label.h : 0);
    }
    return {
      real: i, layer: merged[layerOf[i]!]!, lane: lanes?.lane[i] ?? 0,
      bl: tb ? box.ox : box.oy, br, ta: tb ? box.h : box.w, ha, hb,
      portR: portLimit(box.shape, box.core, ha, hb), box, label: null, up: [], down: [], b: 0, a: 0,
    };
  });

  const chains: Chain[] = [];
  model.edges.forEach((e, ei) => {
    if (kindOf(ei) !== 'chain') return;
    const rev = layerOf[e.from]! > layerOf[e.to]!;
    const lo = rev ? e.to : e.from;
    const hi = rev ? e.from : e.to;
    const first = merged[layerOf[lo]!]!;
    const last = merged[layerOf[hi]!]!;
    const ids = [lo];
    for (let k = first + 1; k < last; k += 1) {
      const lane = k - first <= (last - first) / 2 ? elems[lo]!.lane : elems[hi]!.lane;
      elems.push({
        real: -1, layer: k, lane, bl: 2, br: 2, ta: 0, ha: 0, hb: 0, portR: 0, box: null, label: null, up: [], down: [], b: 0, a: 0,
      });
      ids.push(elems.length - 1);
    }
    ids.push(hi);
    const label = e.label ? edgeLabelBox(m, e.label, D) : null;
    if (label && ids.length > 2) {
      const dummy = elems[ids[1]!]!;
      dummy.label = label;
      dummy.bl = dummy.br = (tb ? label.w : label.h) / 2 + 1.5;
      dummy.ta = (tb ? label.h : label.w) + 2;
    }
    for (let i = 0; i + 1 < ids.length; i += 1) {
      elems[ids[i]!]!.down.push(ids[i + 1]!);
      elems[ids[i + 1]!]!.up.push(ids[i]!);
    }
    chains.push({ edge: ei, rev, ids });
  });

  const layers: number[][] = Array.from({ length: total }, () => []);
  elems.forEach((elem, id) => layers[elem.layer]!.push(id));
  return {
    orient, D, model, m, elems, layers, virtual, chains, loops,
    laneNames: lanes?.names ?? [], laneB: [], ob: [], ib: [], jogLevel: new Map(),
    gapTracks: [], gapSize: [], gapPad: [], layerA: [], layerT: [], headA: 0, fixedB: false,
  };
}

// ───────────────────────────── diagrams: crossing reduction ─────────────────────────────

function countCrossings(G: Graph, pos: number[]): number {
  let crossings = 0;
  for (let k = 0; k + 1 < G.layers.length; k += 1) {
    const pairs: Array<[number, number]> = [];
    for (const id of G.layers[k]!) for (const next of G.elems[id]!.down) pairs.push([pos[id]!, pos[next]!]);
    for (let i = 0; i < pairs.length; i += 1) {
      for (let j = i + 1; j < pairs.length; j += 1) {
        const x = pairs[i]!;
        const y = pairs[j]!;
        if ((x[0] - y[0]) * (x[1] - y[1]) < 0) crossings += 1;
      }
    }
  }
  return crossings;
}

function orderLayers(G: Graph): void {
  const { elems, layers } = G;
  const rank = new Array<number>(elems.length).fill(-1);
  let counter = 0;
  const visit = (id: number): void => {
    if (rank[id]! >= 0) return;
    rank[id] = counter;
    counter += 1;
    for (const next of elems[id]!.down) visit(next);
  };
  elems.forEach((_, id) => visit(id));
  const pos = new Array<number>(elems.length).fill(0);
  const sortLayer = (ids: number[], key: (id: number) => number): void => {
    const keys = new Map(ids.map((id) => [id, key(id)] as const));
    ids.sort((x, y) => elems[x]!.lane - elems[y]!.lane || keys.get(x)! - keys.get(y)! || pos[x]! - pos[y]!);
    ids.forEach((id, i) => { pos[id] = i; });
  };
  for (const ids of layers) {
    ids.forEach((id, i) => { pos[id] = i; });
    sortLayer(ids, (id) => rank[id]!);
  }
  const bary = (id: number, dir: 'up' | 'down'): number => {
    const near = elems[id]![dir];
    return near.length ? near.reduce((sum, x) => sum + pos[x]!, 0) / near.length : pos[id]!;
  };
  let best = layers.map((ids) => ids.slice());
  let bestScore = countCrossings(G, pos);
  for (let iteration = 0; iteration < 14 && bestScore > 0; iteration += 1) {
    for (let k = 1; k < layers.length; k += 1) sortLayer(layers[k]!, (id) => bary(id, 'up'));
    for (let k = layers.length - 2; k >= 0; k -= 1) sortLayer(layers[k]!, (id) => bary(id, 'down'));
    const score = countCrossings(G, pos);
    if (score < bestScore) {
      bestScore = score;
      best = layers.map((ids) => ids.slice());
    }
  }
  best.forEach((ids, k) => {
    layers[k] = ids;
    ids.forEach((id, i) => { pos[id] = i; });
  });
  // Transpose: swap neighbours while that removes crossings.
  for (let pass = 0; pass < 4 && bestScore > 0; pass += 1) {
    let improved = false;
    for (const ids of layers) {
      for (let i = 0; i + 1 < ids.length; i += 1) {
        const x = ids[i]!;
        const y = ids[i + 1]!;
        if (elems[x]!.lane !== elems[y]!.lane) continue;
        ids[i] = y;
        ids[i + 1] = x;
        pos[y] = i;
        pos[x] = i + 1;
        const score = countCrossings(G, pos);
        if (score < bestScore) {
          bestScore = score;
          improved = true;
        } else {
          ids[i] = x;
          ids[i + 1] = y;
          pos[x] = i;
          pos[y] = i + 1;
        }
      }
    }
    if (!improved) break;
  }
}

// ───────────────────────────── diagrams: coordinates ─────────────────────────────

// Places items in order with minimal separations as close as possible (weighted least squares) to the desired positions.
function placeRun(desired: number[], weights: number[], seps: number[]): number[] {
  const n = desired.length;
  const offset = new Array<number>(n).fill(0);
  for (let i = 1; i < n; i += 1) offset[i] = offset[i - 1]! + seps[i - 1]!;
  type Block = { sum: number; w: number; start: number; count: number };
  const blocks: Block[] = [];
  for (let i = 0; i < n; i += 1) {
    const w = Math.max(1e-6, weights[i]!);
    blocks.push({ sum: (desired[i]! - offset[i]!) * w, w, start: i, count: 1 });
    while (blocks.length > 1) {
      const last = blocks[blocks.length - 1]!;
      const prev = blocks[blocks.length - 2]!;
      if (prev.sum / prev.w <= last.sum / last.w) break;
      prev.sum += last.sum;
      prev.w += last.w;
      prev.count += last.count;
      blocks.pop();
    }
  }
  const out = new Array<number>(n).fill(0);
  for (const block of blocks) {
    for (let i = block.start; i < block.start + block.count; i += 1) out[i] = block.sum / block.w + offset[i]!;
  }
  return out;
}

function minSep(G: Graph, x: number, y: number): number {
  const u = G.elems[x]!;
  const v = G.elems[y]!;
  const gap = u.real >= 0 && v.real >= 0 ? G.D.gapB : u.real >= 0 || v.real >= 0 ? G.D.dummyGap : 5;
  return u.br + v.bl + gap;
}

function laneRuns(G: Graph, layer: number[]): number[][] {
  const runs: number[][] = [];
  for (const id of layer) {
    const last = runs[runs.length - 1];
    if (last && G.elems[last[0]!]!.lane === G.elems[id]!.lane) last.push(id);
    else runs.push([id]);
  }
  return runs;
}

function runWidth(G: Graph, run: number[]): number {
  let width = G.elems[run[0]!]!.bl + G.elems[run[run.length - 1]!]!.br;
  for (let i = 1; i < run.length; i += 1) width += minSep(G, run[i - 1]!, run[i]!);
  return width;
}

const linkWeight = (u: Elem, v: Elem) => (u.real >= 0 && v.real >= 0 ? 1 : u.real >= 0 || v.real >= 0 ? 2 : 3);

// Cross-axis coordinates: iterative neighbour averaging solved exactly per layer (order preserved, separations kept).
function assignAcross(G: Graph): void {
  const { elems, layers } = G;
  const lanesOn = G.laneNames.length > 1;
  if (lanesOn) {
    const need = G.laneNames.map(() => 60);
    for (const layer of layers) for (const run of laneRuns(G, layer)) {
      const lane = elems[run[0]!]!.lane;
      need[lane] = Math.max(need[lane]!, runWidth(G, run));
    }
    let x = 0;
    G.laneB = need.map((w) => {
      const lo = x;
      x += w + 2 * LANE_PAD;
      const pair: [number, number] = [lo, x];
      x += LANE_GAP;
      return pair;
    });
  }
  for (const layer of layers) {
    for (const run of laneRuns(G, layer)) {
      const width = runWidth(G, run);
      const [lo, hi] = lanesOn ? G.laneB[elems[run[0]!]!.lane]! : [0, width];
      let b = (lo + hi) / 2 - width / 2 + elems[run[0]!]!.bl;
      run.forEach((id, i) => {
        if (i) b += minSep(G, run[i - 1]!, id);
        elems[id]!.b = b;
      });
    }
  }
  const relax = (layer: number[], mode: 'up' | 'down' | 'both'): void => {
    for (const run of laneRuns(G, layer)) {
      const desired: number[] = [];
      const weights: number[] = [];
      for (const id of run) {
        const e = elems[id]!;
        const near = mode === 'up' ? e.up : mode === 'down' ? e.down : [...e.up, ...e.down];
        let sum = 0;
        let w = 0;
        for (const other of near) {
          const k = linkWeight(e, elems[other]!);
          sum += k * elems[other]!.b;
          w += k;
        }
        desired.push(w ? sum / w : e.b);
        weights.push(w || 0.2);
      }
      const placed = placeRun(desired, weights, run.slice(1).map((id, i) => minSep(G, run[i]!, id)));
      let shift = 0;
      if (lanesOn) {
        const first = elems[run[0]!]!;
        const last = elems[run[run.length - 1]!]!;
        const [lo, hi] = G.laneB[first.lane]!;
        const left = placed[0]! - first.bl;
        const right = placed[placed.length - 1]! + last.br;
        if (left < lo + LANE_PAD) shift = lo + LANE_PAD - left;
        else if (right > hi - LANE_PAD) shift = hi - LANE_PAD - right;
      }
      run.forEach((id, i) => { elems[id]!.b = placed[i]! + shift; });
    }
  };
  for (let i = 0; i < 8; i += 1) {
    for (let k = 1; k < layers.length; k += 1) relax(layers[k]!, 'up');
    for (let k = layers.length - 2; k >= 0; k -= 1) relax(layers[k]!, 'down');
  }
  for (let i = 0; i < 3; i += 1) for (let k = 0; k < layers.length; k += 1) relax(layers[k]!, 'both');
  if (!lanesOn) {
    const left = Math.min(...elems.map((e) => e.b - e.bl));
    for (const e of elems) e.b -= left;
  }
}

const acrossExtent = (G: Graph): number =>
  G.laneNames.length > 1 ? G.laneB[G.laneB.length - 1]![1] : Math.max(...G.elems.map((e) => e.b + e.br));

// ───────────────────────────── diagrams: ports and tracks ─────────────────────────────

// Spreads the attachment points of every node side so that edges run straight where possible and never overlap.
function assignPorts(G: Graph): void {
  const { elems, chains, D } = G;
  G.ob = chains.map((chain) => chain.ids.slice(0, -1).map((id) => elems[id]!.b));
  G.ib = chains.map((chain) => chain.ids.slice(1).map((id) => elems[id]!.b));
  type Item = { c: number; k: number };
  const sides = new Map<string, Item[]>();
  const add = (key: string, item: Item) => sides.set(key, [...(sides.get(key) ?? []), item]);
  chains.forEach((chain, c) => chain.ids.forEach((id, i) => {
    if (elems[id]!.real < 0) return;
    if (i + 1 < chain.ids.length) add(`${id}:d`, { c, k: i });
    if (i > 0) add(`${id}:u`, { c, k: i - 1 });
  }));
  for (let iteration = 0; iteration < 4; iteration += 1) {
    for (const [key, items] of sides) {
      const id = Number.parseInt(key, 10);
      const down = key.endsWith(':d');
      const e = elems[id]!;
      const R = e.portR;
      const other = (it: Item) => elems[chains[it.c]!.ids[down ? it.k + 1 : it.k]!]!;
      const prefs = items.map((it) => {
        const o = other(it);
        let target = down ? G.ib[it.c]![it.k]! : G.ob[it.c]![it.k]!;
        if (o.real >= 0 && iteration === 0) {
          const lo = Math.max(e.b - R, o.b - o.portR);
          const hi = Math.min(e.b + R, o.b + o.portR);
          target = lo <= hi ? (lo + hi) / 2 : o.b;
        }
        return { it, pref: clamp(target, e.b - R, e.b + R), ob: o.b };
      });
      prefs.sort((x, y) => x.pref - y.pref || x.ob - y.ob || x.it.c - y.it.c);
      const spacing = prefs.length > 1 ? Math.min(D.portStep, (2 * R) / (prefs.length - 1)) : 0;
      const placed = placeRun(prefs.map((p) => p.pref), prefs.map(() => 1), prefs.slice(1).map(() => spacing));
      let shift = 0;
      if (placed[0]! < e.b - R) shift = e.b - R - placed[0]!;
      else if (placed[placed.length - 1]! > e.b + R) shift = e.b + R - placed[placed.length - 1]!;
      prefs.forEach((p, i) => {
        const value = placed[i]! + shift;
        if (down) G.ob[p.it.c]![p.it.k] = value;
        else G.ib[p.it.c]![p.it.k] = value;
      });
    }
  }
}

type Jog = { key: string; lo: number; hi: number; top: number[]; bot: number[] };

// Gives every horizontal jog of a gap its own track so that jogs cross each other (and each other's stubs) as little as possible.
function assignTracks(jogs: Jog[]): { level: Map<string, number>; count: number } {
  const n = jogs.length;
  const after: number[][] = Array.from({ length: n }, () => []);
  const inside = (v: number, jog: Jog) => v > jog.lo + 0.5 && v < jog.hi - 0.5;
  const cost = (upper: Jog, lower: Jog) =>
    lower.top.filter((v) => inside(v, upper)).length + upper.bot.filter((v) => inside(v, lower)).length;
  for (let i = 0; i < n; i += 1) {
    for (let j = i + 1; j < n; j += 1) {
      const x = jogs[i]!;
      const y = jogs[j]!;
      if (!(x.lo < y.hi + 1 && y.lo < x.hi + 1)) continue;
      if (cost(x, y) <= cost(y, x)) after[i]!.push(j);
      else after[j]!.push(i);
    }
  }
  const level = new Array<number>(n).fill(-1);
  const state = new Array<number>(n).fill(0);
  const before: number[][] = Array.from({ length: n }, () => []);
  after.forEach((list, i) => list.forEach((j) => before[j]!.push(i)));
  const solve = (i: number): void => {
    state[i] = 1;
    let lv = 0;
    for (const p of before[i]!) {
      if (state[p] === 1) continue;
      if (state[p] === 0) solve(p);
      lv = Math.max(lv, level[p]! + 1);
    }
    state[i] = 2;
    level[i] = lv;
  };
  for (let i = 0; i < n; i += 1) if (state[i] === 0) solve(i);
  return { level: new Map(jogs.map((jog, i) => [jog.key, level[i]!] as const)), count: n ? Math.max(...level) + 1 : 0 };
}

function planGaps(G: Graph, extraJogs: (gap: number) => Jog[] = () => [], bonus: (gap: number) => [number, number] = () => [0, 0]): void {
  const { elems, chains, D } = G;
  const gaps = G.layers.length - 1;
  G.jogLevel = new Map();
  for (let g = 0; g < gaps; g += 1) {
    const jogs: Jog[] = extraJogs(g);
    chains.forEach((chain, c) => chain.ids.forEach((id, k) => {
      if (k + 1 >= chain.ids.length || elems[id]!.layer !== g) return;
      const ob = G.ob[c]![k]!;
      const ib = G.ib[c]![k]!;
      if (Math.abs(ob - ib) > 0.5) jogs.push({ key: `${c}:${k}`, lo: Math.min(ob, ib), hi: Math.max(ob, ib), top: [ob], bot: [ib] });
    }));
    const { level, count } = assignTracks(jogs);
    for (const [key, value] of level) G.jogLevel.set(key, value);
    const toVirtual = G.virtual[g + 1];
    const fromVirtual = G.virtual[g];
    const [extraTop, extraBottom] = bonus(g);
    const pad: [number, number] = toVirtual ? [5, 5] : fromVirtual ? [5, 11] : [8, 11];
    pad[0] += extraTop;
    pad[1] += extraBottom;
    const base = (toVirtual ? (count ? 11 : 6) : fromVirtual ? (count ? 17 : 12) : D.gapA) + extraTop + extraBottom;
    G.gapTracks[g] = count;
    G.gapPad[g] = pad;
    G.gapSize[g] = Math.max(base, count ? pad[0] + pad[1] + (count - 1) * D.step : 0);
  }
}

// Position of a jog track (absolute along-axis coordinate) once the layers have been placed.
function trackA(G: Graph, gap: number, index: number): number {
  const [padTop, padBottom] = G.gapPad[gap]!;
  const count = Math.max(1, G.gapTracks[gap]!);
  const free = G.gapSize[gap]! - padTop - padBottom - (count - 1) * G.D.step;
  return G.layerA[gap]! + G.layerT[gap]! / 2 + padTop + free / 2 + index * G.D.step;
}

function assignAlong(G: Graph): number {
  const { elems, layers } = G;
  G.layerT = layers.map((ids) => Math.max(0, ...ids.map((id) => elems[id]!.ta)));
  G.layerA = [];
  let a = G.headA;
  layers.forEach((ids, k) => {
    a += G.layerT[k]! / 2;
    G.layerA[k] = a;
    for (const id of ids) elems[id]!.a = a;
    a += G.layerT[k]! / 2 + (G.gapSize[k] ?? 0);
  });
  return a;
}

// ───────────────────────────── diagrams: drawing ─────────────────────────────

type Candidate = { width: number; height: number; ops: Op[]; nominal: number; orient: Orient; cut?: number };
const DIAGRAM_MARGIN = 4;
const LABEL_INK = '#475569';

type EdgeLook = { color: string; lw: number; opacity: number | undefined; dash: [number, number] | undefined; head: number };

function edgeLook(G: Graph, edge: DEdge): EdgeLook {
  const dense = G.model.dense;
  const tone = toneOf(G.model.nodes[edge.from]!.tone);
  return {
    color: dense ? mix(tone.solid, EDGE_INK, 0.5) : EDGE_INK,
    lw: dense ? 0.85 : 1.15,
    opacity: dense ? 0.62 : undefined,
    dash: edge.dashed ? [4, 3] : undefined,
    head: dense ? 5 : 6.3,
  };
}

// Strokes a rounded polyline and finishes it with a filled arrowhead whose tip is the last point.
function strokeArrow(doc: Doc, pts: Pt[], look: EdgeLook): void {
  if (pts.length < 2) return;
  const last = pts[pts.length - 1]!;
  const prev = pts[pts.length - 2]!;
  const angle = Math.atan2(last.y - prev.y, last.x - prev.x);
  const cut = Math.min(look.head * 0.75, Math.hypot(last.x - prev.x, last.y - prev.y) * 0.9);
  const body = [...pts.slice(0, -1), { x: last.x - Math.cos(angle) * cut, y: last.y - Math.sin(angle) * cut }];
  paint(doc, { stroke: look.color, lw: look.lw, so: look.opacity, dash: look.dash, round: !look.dash }, () => roundedPath(doc, body, 7));
  arrowHead(doc, last.x, last.y, angle, look.color, look.head, look.opacity);
}

function drawPill(doc: Doc, fonts: PdfFonts, label: LabelBox, cx: number, cy: number, style: FontStyle): void {
  rrect(doc, cx - label.w / 2, cy - label.h / 2, label.w, label.h, Math.min(label.h / 2, 7), { fill: '#ffffff', stroke: '#d5deea', lw: 0.7 });
  const lh = style.size * 1.2;
  label.lines.forEach((line, i) => drawText(doc, fonts, line, cx, cy - ((label.lines.length - 1) * lh) / 2 + i * lh, style, LABEL_INK, 'center'));
}

const dedupePoints = (pts: Pt[]): Pt[] => pts.filter((p, i) => i === 0 || Math.hypot(p.x - pts[i - 1]!.x, p.y - pts[i - 1]!.y) > 0.05);

function chainPoints(G: Graph, c: number, at: (a: number, b: number) => Pt): Pt[] {
  const { elems } = G;
  const chain = G.chains[c]!;
  const raw: Pt[] = [];
  for (let k = 0; k + 1 < chain.ids.length; k += 1) {
    const x = elems[chain.ids[k]!]!;
    const y = elems[chain.ids[k + 1]!]!;
    const ob = G.ob[c]![k]!;
    const ib = G.ib[c]![k]!;
    const aOut = x.box ? x.a + reachOf(x.box.core, x.ha, x.hb, ob - x.b) : x.a + x.ta / 2;
    const aIn = y.box ? y.a - reachOf(y.box.core, y.ha, y.hb, ib - y.b) : y.a - y.ta / 2;
    raw.push(at(aOut, ob));
    if (Math.abs(ob - ib) > 0.5) {
      const level = trackA(G, x.layer, G.jogLevel.get(`${c}:${k}`) ?? 0);
      raw.push(at(level, ob), at(level, ib));
      raw.push(at(aIn, ib));
    } else {
      raw.push(at(aIn, ob));
    }
  }
  const pts = dedupePoints(raw);
  return chain.rev ? pts.reverse() : pts;
}

function laneColor(index: number): string {
  return chartColors[index % chartColors.length]!;
}

function laneOps(G: Graph, along: number, at: (a: number, b: number) => Pt): Op[] {
  const tb = G.orient === 'TB';
  const style = fs(8.2, true);
  return G.laneNames.map((name, k) => (doc, fonts) => {
    const [lo, hi] = G.laneB[k]!;
    const base = laneColor(k);
    const x = at(tb ? 0 : 0, lo);
    const label = fonts.clean(doc, name, style);
    if (tb) {
      const w = hi - lo;
      rrect(doc, x.x, x.y, w, along, 10, { fill: tint(base, 0.94), stroke: tint(base, 0.7), lw: 0.8 });
      cornerRect(doc, x.x, x.y, w, 20, [10, 10, 0, 0], { fill: tint(base, 0.84) });
      segment(doc, x.x, x.y + 20, x.x + w, x.y + 20, tint(base, 0.7), 0.7);
      drawText(doc, fonts, G.m.fit(label, style, w - 14), x.x + w / 2, x.y + 10, style, shade(base, 0.3), 'center');
    } else {
      const h = hi - lo;
      rrect(doc, x.x, x.y, along, h, 10, { fill: tint(base, 0.94), stroke: tint(base, 0.7), lw: 0.8 });
      cornerRect(doc, x.x, x.y, 20, h, [10, 0, 0, 10], { fill: tint(base, 0.84) });
      segment(doc, x.x + 20, x.y, x.x + 20, x.y + h, tint(base, 0.7), 0.7);
      drawRotatedText(doc, fonts, G.m.fit(label, style, h - 14), x.x + 10, x.y + h / 2, -90, style, shade(base, 0.3), 'center');
    }
  });
}

function loopOps(G: Graph, at: (a: number, b: number) => Pt): Op[] {
  const ops: Op[] = [];
  const tb = G.orient === 'TB';
  for (const [node, list] of G.loops) {
    const e = G.elems[node]!;
    const edge = G.model.edges[list[0]!]!;
    const look = edgeLook(G, edge);
    const label = edgeLabelBox(G.m, edge.label, G.D);
    ops.push((doc, fonts) => {
      const core = e.box!.core;
      const reach = reachOf(core, e.hb, e.ha, 5);
      const lh = G.D.edge.size * 1.2;
      if (tb) {
        const p = at(e.a, e.b + reach);
        strokeArrow(doc, [{ x: p.x - 0.5, y: p.y - 5 }, { x: p.x + LOOP_OUT, y: p.y - 5 }, { x: p.x + LOOP_OUT, y: p.y + 5 }, { x: p.x - 0.5, y: p.y + 5 }], look);
        label?.lines.forEach((line, i) => drawText(doc, fonts, line, p.x + LOOP_OUT + 5, p.y - ((label.lines.length - 1) * lh) / 2 + i * lh, G.D.edge, LABEL_INK));
      } else {
        const p = at(e.a, e.b + reach);
        strokeArrow(doc, [{ x: p.x - 5, y: p.y - 0.5 }, { x: p.x - 5, y: p.y + LOOP_OUT }, { x: p.x + 5, y: p.y + LOOP_OUT }, { x: p.x + 5, y: p.y - 0.5 }], look);
        label?.lines.forEach((line, i) => drawText(doc, fonts, line, p.x, p.y + LOOP_OUT + 5 + lh / 2 + i * lh, G.D.edge, LABEL_INK, 'center'));
      }
    });
  }
  return ops;
}

type EdgeHooks = { lines?: Op[]; pills?: Op[] };

// Nodes, self loops, routed edges and edge label pills of a placed graph (hooks insert extra edges below the node-to-node lines).
function graphOps(G: Graph, at: (a: number, b: number) => Pt, hooks: EdgeHooks = {}): Op[] {
  const ops: Op[] = [];
  for (const e of G.elems) {
    if (!e.box) continue;
    const box = e.box;
    ops.push((doc, fonts) => {
      const p = at(e.a, e.b);
      box.paint(doc, fonts, p.x - box.ox, p.y - box.oy);
    });
  }
  ops.push(...loopOps(G, at));
  ops.push(...(hooks.lines ?? []));
  G.chains.forEach((chain, c) => {
    const edge = G.model.edges[chain.edge]!;
    const look = edgeLook(G, edge);
    const pts = chainPoints(G, c, at);
    ops.push((doc) => strokeArrow(doc, pts, look));
  });
  for (const e of G.elems) {
    const label = e.label;
    if (!label) continue;
    ops.push((doc, fonts) => {
      const p = at(e.a, e.b);
      drawPill(doc, fonts, label, p.x, p.y, G.D.edge);
    });
  }
  ops.push(...(hooks.pills ?? []));
  return ops;
}

function finishLayout(G: Graph, along: number): Candidate {
  const tb = G.orient === 'TB';
  const M = DIAGRAM_MARGIN;
  const lanesOn = G.laneNames.length > 1;
  const alongTotal = along + (lanesOn ? 10 : 0);
  const across = acrossExtent(G);
  const at = (a: number, b: number): Pt => (tb ? { x: M + b, y: M + a } : { x: M + a, y: M + b });
  const ops: Op[] = [];
  if (lanesOn) ops.push(...laneOps(G, alongTotal, at));
  ops.push(...graphOps(G, at));
  return {
    width: (tb ? across : alongTotal) + 2 * M, height: (tb ? alongTotal : across) + 2 * M,
    ops, nominal: G.D.label.size, orient: G.orient,
  };
}

function layoutLayered(m: Measure, model: DModel, orient: Orient, D: Density, lanes: LaneInfo | null): Candidate {
  const G = buildGraph(m, model, orient, D, lanes, null);
  orderLayers(G);
  assignAcross(G);
  assignPorts(G);
  if (lanes) G.headA = 30;
  planGaps(G);
  return finishLayout(G, assignAlong(G));
}

// ───────────────────────────── diagrams: architecture (banded layers) ─────────────────────────────

const BAND_STRIP = 28;    // left strip that carries the rotated band title
const BAND_SIDE = 12;     // horizontal padding between the strip / panel edge and the nodes
const BAND_PAD = 10;      // vertical padding inside a band
const BAND_TITLE = fs(8, true);
const BAND_GAP_CAP = 60;  // widest gap between neighbouring nodes of one row
const ARC_BASE = 8;
const ARC_STEP = 11;
const UNIFORM_SHAPES: DShape[] = ['box', 'round', 'document', 'database'];

type BandInfo = { names: string[]; band: number[] };
type PairNeed = (a: number, b: number) => number;

// Distinct groups become bands (in order of appearance); nodes that cannot be tied to any group end up in "Inne".
function assignBands(model: DModel): BandInfo | null {
  const names = groupNames(model);
  if (!names.length) return null;
  let band = voteGroups(model, names);
  if (band.some((b) => b < 0)) {
    names.push('Inne');
    band = band.map((b) => (b < 0 ? names.length - 1 : b));
  }
  return names.length >= 2 ? { names, band } : null;
}

// Splits a band into rows of (almost) equal length.
function bandRows(nodes: number[], cap: number): number[][] {
  const count = Math.ceil(nodes.length / Math.max(1, cap));
  const base = Math.floor(nodes.length / count);
  const extra = nodes.length % count;
  const rows: number[][] = [];
  let at = 0;
  for (let r = 0; r < count; r += 1) {
    const size = base + (r < extra ? 1 : 0);
    rows.push(nodes.slice(at, at + size));
    at += size;
  }
  return rows;
}

function bandTitle(m: Measure, name: string): { lines: string[]; len: number } {
  const lines = m.wrap(name, BAND_TITLE, 86, 2).map((line) => m.fit(line, BAND_TITLE, 86));
  return { lines, len: Math.max(0, ...lines.map((line) => m.width(line, BAND_TITLE))) };
}

// Horizontal room that two neighbouring nodes need between them when an edge (and its label) runs between them.
function labelGapNeed(m: Measure, model: DModel, D: Density): PairNeed {
  const need = new Map<string, number>();
  const key = (a: number, b: number) => (a < b ? `${a}|${b}` : `${b}|${a}`);
  for (const e of model.edges) {
    if (e.from === e.to) continue;
    const label = e.label ? edgeLabelBox(m, e.label, D) : null;
    need.set(key(e.from, e.to), Math.max(need.get(key(e.from, e.to)) ?? 0, label ? label.w + 22 : 24));
  }
  return (a, b) => need.get(key(a, b)) ?? 0;
}

type BandSizing = { fixed: number[]; floors: SizeFloor[] };

// Decides the rows of every band and gives the nodes of a band one common size.
function sizeBands(m: Measure, model: DModel, info: BandInfo, D: Density, innerW: number, gapMin: number, pairNeed: PairNeed): BandSizing {
  const natural = model.nodes.map((node) => buildNodeBox(m, node, D, 'TB', 0));
  const uniform = (i: number) => UNIFORM_SHAPES.includes(model.nodes[i]!.shape);
  const floors: SizeFloor[] = model.nodes.map(() => ({ w: 0, h: 0 }));
  const fixed = new Array<number>(model.nodes.length).fill(0);
  const mean = (values: number[]) => (values.length ? values.reduce((a, b) => a + b, 0) / values.length : 0);
  let row = 0;
  info.names.forEach((name, b) => {
    const list = model.nodes.map((_, i) => i).filter((i) => info.band[i] === b);
    const boxes = list.filter(uniform);
    const widths = boxes.map((i) => natural[i]!.w);
    const heights = boxes.filter((i) => model.nodes[i]!.shape !== 'database').map((i) => natural[i]!.h);
    const floorW = Math.min(Math.max(0, ...widths), mean(widths) * 1.1);
    const floorH = Math.min(Math.max(0, ...heights), mean(heights) * 1.1);
    const slot = (i: number) => (uniform(i) ? Math.max(floorW, natural[i]!.w) : natural[i]!.w);
    const need = (items: number[]) =>
      items.reduce((sum, i, k) => sum + slot(i) + (k ? Math.max(gapMin, pairNeed(items[k - 1]!, i)) : 0), 0);
    let rows = bandRows(list, 1);
    for (let cap = list.length; cap >= 1; cap -= 1) {
      const attempt = bandRows(list, cap);
      if (attempt.every((items) => need(items) <= innerW)) {
        rows = attempt;
        break;
      }
    }
    // A single short row must still be tall enough for the rotated band title.
    const rowH = rows.length === 1 ? Math.max(floorH, bandTitle(m, name).len + 14 - 2 * BAND_PAD) : floorH;
    for (const i of boxes) floors[i] = { w: floorW, h: rowH };
    for (const items of rows) {
      for (const i of items) fixed[i] = row;
      row += 1;
    }
  });
  return { fixed, floors };
}

type RowPlan = { reals: number[]; between: number[][]; mins: number[]; sumW: number };

const elemWidth = (e: Elem) => e.bl + e.br;

// A row is a sequence of real nodes; routing dummies sit in the intervals between (or beside) them.
function planRow(G: Graph, ids: number[], gapMin: number, pairNeed: PairNeed): RowPlan {
  const reals: number[] = [];
  const between: number[][] = [[]];
  for (const id of ids) {
    if (G.elems[id]!.real >= 0) {
      reals.push(id);
      between.push([]);
    } else {
      between[between.length - 1]!.push(id);
    }
  }
  const mins = between.map((list, i) => {
    const interior = i > 0 && i < reals.length;
    let need = interior ? gapMin : 0;
    if (list.length) {
      const width = list.reduce((sum, id) => sum + elemWidth(G.elems[id]!), 0);
      need = Math.max(need, width + (list.length - 1) * 5 + 2 * G.D.dummyGap);
    } else if (interior) {
      need = Math.max(need, pairNeed(G.elems[reals[i - 1]!]!.real, G.elems[reals[i]!]!.real));
    }
    return need;
  });
  return { reals, between, mins, sumW: reals.reduce((sum, id) => sum + elemWidth(G.elems[id]!), 0) };
}

// Equal gaps ("space evenly") while they stay below the cap; the surplus of wider rows goes to the outer margins.
function spreadRow(avail: number, mins: number[], cap: number): number[] {
  let lo = 0;
  let hi = Math.max(avail, 1);
  for (let k = 0; k < 40; k += 1) {
    const g = (lo + hi) / 2;
    if (mins.reduce((sum, value) => sum + Math.max(value, g), 0) > avail) hi = g;
    else lo = g;
  }
  const last = mins.length - 1;
  if (last < 2 || lo <= cap) return mins.map((value) => Math.max(value, lo));
  const gaps = mins.map((value, i) => (i === 0 || i === last ? 0 : Math.max(value, cap)));
  const rest = Math.max(0, avail - gaps.reduce((a, b) => a + b, 0));
  gaps[0] = Math.max(mins[0]!, rest / 2);
  gaps[last] = Math.max(mins[last]!, rest / 2);
  return gaps;
}

// Places elements in order, as close as possible to the wanted positions, and keeps the whole run inside [lo, hi].
function placeWithin(G: Graph, ids: number[], desired: number[], lo: number, hi: number): void {
  if (!ids.length) return;
  const seps = ids.slice(1).map((id, i) => minSep(G, ids[i]!, id));
  const placed = placeRun(desired, ids.map(() => 1), seps);
  const offset: number[] = [0];
  seps.forEach((sep, i) => offset.push(offset[i]! + sep));
  const minStart = lo + G.elems[ids[0]!]!.bl;
  const maxStart = Math.max(minStart, hi - G.elems[ids[ids.length - 1]!]!.br - offset[offset.length - 1]!);
  ids.forEach((id, i) => { G.elems[id]!.b = clamp(placed[i]! - offset[i]!, minStart, maxStart) + offset[i]!; });
}

const wantUp = (G: Graph, id: number, fallback: number): number => {
  const up = G.elems[id]!.up[0];
  return up === undefined ? fallback : G.elems[up]!.b;
};

function placeRow(G: Graph, plan: RowPlan, left: number, avail: number): void {
  const gaps = spreadRow(avail - plan.sumW, plan.mins, BAND_GAP_CAP);
  const count = plan.reals.length;
  let x = left;
  plan.between.forEach((list, i) => {
    const gap = gaps[i]!;
    const lo = x + (i > 0 ? G.D.dummyGap : 2);
    const hi = x + gap - (i < count ? G.D.dummyGap : 2);
    placeWithin(G, list, list.map((id) => wantUp(G, id, x + gap / 2)), lo, hi);
    x += gap;
    const real = plan.reals[i];
    if (real !== undefined) {
      const e = G.elems[real]!;
      e.b = x + e.bl;
      x += elemWidth(e);
    }
  });
}

// Fills every row, then centres the label dummies of the in-between layers between the nodes they connect.
function placeArchitectureRows(G: Graph, gapMin: number, pairNeed: PairNeed, left: number, width: number): number {
  const plans = G.layers.map((ids, l) => (G.virtual[l] ? null : planRow(G, ids, gapMin, pairNeed)));
  const need = Math.max(0, ...plans.map((p) => (p ? p.sumW + p.mins.reduce((a, b) => a + b, 0) : 0)));
  const avail = Math.max(width, need);
  const hi = left + avail + BAND_SIDE - 4;
  G.layers.forEach((ids, l) => {
    const plan = plans[l];
    if (plan) placeRow(G, plan, left, avail);
    else placeWithin(G, ids, ids.map((id) => wantUp(G, id, left + avail / 2)), BAND_STRIP + 4, hi);
  });
  G.layers.forEach((ids, l) => {
    if (!G.virtual[l]) return;
    const wanted = ids.map((id) => {
      const e = G.elems[id]!;
      const near = [...e.up, ...e.down];
      return near.reduce((sum, other) => sum + G.elems[other]!.b, 0) / Math.max(1, near.length);
    });
    placeWithin(G, ids, wanted, BAND_STRIP + 4, hi);
  });
  return avail;
}

// Edges between two nodes of the same row are drawn by the architecture renderer itself.
function lateralEdges(model: DModel, fixed: number[]): number[] {
  return model.edges.map((e, i) => (e.from !== e.to && fixed[e.from] === fixed[e.to] ? i : -1)).filter((i) => i >= 0);
}

// Moves the partner of a lateral edge next to its source so that the edge becomes a short straight arrow.
function groupLateral(G: Graph, lateral: number[]): void {
  for (const ei of lateral) {
    const e = G.model.edges[ei]!;
    const ids = G.layers[G.elems[e.from]!.layer]!;
    const iu = ids.indexOf(e.from);
    const iv = ids.indexOf(e.to);
    if (Math.abs(iu - iv) === 1) continue;
    ids.splice(iv, 1);
    ids.splice(ids.indexOf(e.from) + (iv > iu ? 1 : 0), 0, e.to);
  }
}

type LateralPlan = { edge: number; kind: 'straight' | 'arc'; offset: number; level: number };

// Neighbours are joined by straight arrows (parallel ones side by side); other pairs get arcs above the row, nested by span.
function planLateral(G: Graph, lateral: number[]): { plans: LateralPlan[]; arcRoom: Map<number, number> } {
  const pos = new Map<number, number>();
  G.layers.forEach((ids) => ids.forEach((id, i) => pos.set(id, i)));
  const pairs = new Map<string, number[]>();
  const arcs: Array<{ edge: number; layer: number; lo: number; hi: number; level: number }> = [];
  for (const ei of lateral) {
    const e = G.model.edges[ei]!;
    const pu = pos.get(e.from)!;
    const pv = pos.get(e.to)!;
    if (Math.abs(pu - pv) === 1) {
      const key = `${Math.min(e.from, e.to)}|${Math.max(e.from, e.to)}`;
      pairs.set(key, [...(pairs.get(key) ?? []), ei]);
    } else {
      arcs.push({ edge: ei, layer: G.elems[e.from]!.layer, lo: Math.min(pu, pv), hi: Math.max(pu, pv), level: 0 });
    }
  }
  const plans: LateralPlan[] = [];
  for (const list of pairs.values()) {
    const first = G.model.edges[list[0]!]!;
    const limit = Math.max(0, Math.min(G.elems[first.from]!.ha, G.elems[first.to]!.ha) - 4);
    const labeled = list.some((ei) => G.model.edges[ei]!.label);
    const spacing = list.length > 1 ? Math.min(labeled ? 13 : 7, (2 * limit) / (list.length - 1)) : 0;
    list.forEach((ei, i) => plans.push({ edge: ei, kind: 'straight', offset: (i - (list.length - 1) / 2) * spacing, level: 0 }));
  }
  const arcRoom = new Map<number, number>();
  arcs.sort((x, y) => x.hi - x.lo - (y.hi - y.lo));
  const placed: typeof arcs = [];
  for (const arc of arcs) {
    for (const other of placed) {
      if (other.layer === arc.layer && other.lo < arc.hi && arc.lo < other.hi) arc.level = Math.max(arc.level, other.level + 1);
    }
    placed.push(arc);
    plans.push({ edge: arc.edge, kind: 'arc', offset: 0, level: arc.level });
    arcRoom.set(arc.layer, Math.max(arcRoom.get(arc.layer) ?? 0, ARC_BASE + 8 + arc.level * ARC_STEP));
  }
  return { plans, arcRoom };
}

// Arcs leave a node near the corners of its top edge, so ordinary ports keep clear of that zone.
function reserveArcPorts(G: Graph, plans: LateralPlan[]): void {
  const count = new Map<number, number>();
  for (const plan of plans) {
    if (plan.kind !== 'arc') continue;
    const edge = G.model.edges[plan.edge]!;
    for (const id of [edge.from, edge.to]) count.set(id, (count.get(id) ?? 0) + 1);
  }
  for (const [id, k] of count) {
    const e = G.elems[id]!;
    e.portR = Math.max(0, Math.min(e.portR, e.hb - 12 - 6 * k));
  }
}

function lateralOps(G: Graph, plans: LateralPlan[], at: (a: number, b: number) => Pt): { lines: Op[]; pills: Op[] } {
  const lines: Op[] = [];
  const pills: Op[] = [];
  const used = new Map<number, number>();
  for (const plan of plans) {
    const edge = G.model.edges[plan.edge]!;
    const u = G.elems[edge.from]!;
    const v = G.elems[edge.to]!;
    const look = edgeLook(G, edge);
    const label = edgeLabelBox(G.m, edge.label, G.D);
    const dir = v.b >= u.b ? 1 : -1;
    let pts: Pt[];
    let mid: Pt;
    if (plan.kind === 'straight') {
      const a = u.a + plan.offset;
      const from = u.b + dir * reachOf(u.box!.core, u.hb, u.ha, plan.offset);
      const to = v.b - dir * reachOf(v.box!.core, v.hb, v.ha, plan.offset);
      pts = [at(a, from), at(a, to)];
      mid = at(a, (from + to) / 2);
    } else {
      const y = u.a - G.layerT[u.layer]! / 2 - ARC_BASE - plan.level * ARC_STEP;
      const stub = (e: Elem, side: number): number => {
        const k = used.get(e.real) ?? 0;
        used.set(e.real, k + 1);
        return e.b + side * Math.max(0, e.hb - 12 - k * 6);
      };
      const bu = stub(u, dir);
      const bv = stub(v, -dir);
      pts = [
        at(u.a - reachOf(u.box!.core, u.ha, u.hb, bu - u.b), bu), at(y, bu), at(y, bv),
        at(v.a - reachOf(v.box!.core, v.ha, v.hb, bv - v.b), bv),
      ];
      mid = at(y, (bu + bv) / 2);
    }
    lines.push((doc) => strokeArrow(doc, dedupePoints(pts), look));
    if (label) pills.push((doc, fonts) => drawPill(doc, fonts, label, mid.x, mid.y, G.D.edge));
  }
  return { lines, pills };
}

type BandBox = { name: string; top: number; bottom: number; lines: string[] };

function bandOps(boxes: BandBox[], width: number, at: (a: number, b: number) => Pt): Op[] {
  return boxes.map((box, k) => (doc, fonts) => {
    const base = laneColor(k);
    const p = at(box.top, 0);
    const h = box.bottom - box.top;
    rrect(doc, p.x, p.y, width, h, 10, { fill: tint(base, 0.94) });
    cornerRect(doc, p.x, p.y, BAND_STRIP, h, [10, 0, 0, 10], { fill: tint(base, 0.84) });
    segment(doc, p.x + BAND_STRIP, p.y, p.x + BAND_STRIP, p.y + h, tint(base, 0.7), 0.7);
    rrect(doc, p.x, p.y, width, h, 10, { stroke: tint(base, 0.7), lw: 0.8 });
    const lh = BAND_TITLE.size * 1.2;
    box.lines.forEach((line, i) => {
      const cx = p.x + BAND_STRIP / 2 + (i - (box.lines.length - 1) / 2) * lh;
      drawRotatedText(doc, fonts, line, cx, p.y + h / 2, -90, BAND_TITLE, shade(base, 0.3), 'center');
    });
  });
}

function layoutArchitecture(m: Measure, model: DModel, info: BandInfo, D: Density, designW: number): Candidate {
  const M = DIAGRAM_MARGIN;
  const gapMin = Math.max(14, D.gapB * 0.7);
  const left = BAND_STRIP + BAND_SIDE;
  const pairNeed = labelGapNeed(m, model, D);
  const sizing = sizeBands(m, model, info, D, designW - left - BAND_SIDE, gapMin, pairNeed);
  const G = buildGraph(m, model, 'TB', D, null, sizing.fixed, sizing.floors);
  orderLayers(G);
  const lateral = lateralEdges(model, sizing.fixed);
  groupLateral(G, lateral);
  const lat = planLateral(G, lateral);
  reserveArcPorts(G, lat.plans);
  const innerW = placeArchitectureRows(G, gapMin, pairNeed, left, designW - left - BAND_SIDE);
  const total = left + innerW + BAND_SIDE;
  assignPorts(G);

  const layerBand = G.layers.map(() => -1);
  for (const e of G.elems) if (e.real >= 0) layerBand[e.layer] = info.band[e.real]!;
  const room = (l: number) => lat.arcRoom.get(l) ?? 0;
  const nearestReal = (from: number, step: number): number => {
    let l = from;
    while (G.virtual[l] && l + step >= 0 && l + step < G.layers.length) l += step;
    return l;
  };
  G.headA = BAND_PAD + room(0);
  planGaps(G, () => [], (g) => {
    const up = nearestReal(g, -1);
    const down = nearestReal(g + 1, 1);
    const border = layerBand[up] !== layerBand[down];
    return [border && up === g ? BAND_PAD : 0, (border && down === g + 1 ? BAND_PAD : 0) + room(g + 1)];
  });
  const along = assignAlong(G);

  const boxes: BandBox[] = [];
  info.names.forEach((name, b) => {
    const layers = G.layers.map((_, l) => l).filter((l) => layerBand[l] === b);
    if (!layers.length) return;
    const first = layers[0]!;
    const last = layers[layers.length - 1]!;
    const top = G.layerA[first]! - G.layerT[first]! / 2 - BAND_PAD - room(first);
    const bottom = G.layerA[last]! + G.layerT[last]! / 2 + BAND_PAD;
    boxes.push({ name, top, bottom, lines: bandTitle(m, name).lines.map((line) => m.fit(line, BAND_TITLE, bottom - top - 12)) });
  });
  const at = (a: number, b: number): Pt => ({ x: M + b, y: M + a });
  const bottom = boxes.length ? boxes[boxes.length - 1]!.bottom : along;
  const ops = [...bandOps(boxes, total, at), ...graphOps(G, at, lateralOps(G, lat.plans, at))];
  return { width: total + 2 * M, height: bottom + 2 * M, ops, nominal: D.label.size, orient: 'TB' };
}

function fitScale(cand: Candidate, W: number, maxH: number): number {
  return Math.min(1, W / cand.width, maxH / cand.height);
}

function renderArchitecture(ctx: VisualRenderContext, m: Measure, model: DModel, bounds: VisualBounds, description: string): RenderedVisual | null {
  const info = assignBands(model);
  if (!info) return null;
  const { W, maxH } = boundsOf(bounds);
  const levels = model.nodes.length > 36 ? densities.slice(1) : densities;
  let best: { cand: Candidate; scale: number; score: number } | null = null;
  for (const D of levels) {
    for (const s of [1, 0.88, 0.76, 0.66]) {
      const cand = layoutArchitecture(m, model, info, D, W / s - 2 * DIAGRAM_MARGIN);
      const scale = fitScale(cand, W, maxH);
      const score = D.label.size * scale;
      if (!best || score > best.score + 1e-9) best = { cand, scale, score };
    }
  }
  const { cand, scale } = best!;
  return makeVisual(ctx, cand.width * scale, cand.height * scale, scale, cand.ops, description);
}

// ───────────────────────────── diagrams: sequence ─────────────────────────────

const SEQ_PAD = 6;
const SEQ_BAR_W = 7;
const SEQ_BAR_SHIFT = 4;
const SEQ_SELF_W = 24;
const SEQ_SELF_H = 15;
const SEQ_BADGE_R = 5.6;
const SEQ_CALL = '#334155';
const SEQ_RETURN = '#64748b';
const SEQ_FLAT_SHAPES: DShape[] = ['diamond', 'start', 'end'];

type SeqMsg = {
  from: number; to: number; dashed: boolean; self: boolean;
  label: LabelBox | null;
  blockW: number; blockH: number;   // number badge + label text
  cut: boolean;                     // the label had to be ellipsized
  y: number;
};
type SeqBar = { p: number; y0: number; y1: number; level: number };

function seqMessages(m: Measure, model: DModel, style: FontStyle, cap: number): SeqMsg[] {
  return model.edges.map((edge) => {
    const lines = edge.label ? wrapBalanced(m, edge.label, style, cap, 2) : [];
    const w = lines.length ? Math.max(...lines.map((line) => m.width(line, style))) : 0;
    const h = lines.length * style.size * 1.2;
    return {
      from: edge.from, to: edge.to, dashed: edge.dashed, self: edge.from === edge.to,
      label: lines.length ? { lines, w, h } : null,
      blockW: SEQ_BADGE_R * 2 + (lines.length ? 4 + w : 0),
      blockH: Math.max(SEQ_BADGE_R * 2, h) + 3,
      cut: lines.length > 0 && lines[lines.length - 1]!.endsWith('…') && !edge.label.endsWith('…'),
      y: 0,
    };
  });
}

// Lifeline x positions: neighbours keep their headers apart, every message gets room for its label.
function seqColumns(boxes: NodeBox[], msgs: SeqMsg[], designW: number): { cx: number[]; width: number } {
  const count = boxes.length;
  const gap = boxes.slice(0, -1).map((box, i) => Math.max(52, box.w - box.ox + boxes[i + 1]!.ox + 14));
  let extraRight = 0;
  const need = (lo: number, hi: number, width: number) => {
    const have = gap.slice(lo, hi).reduce((a, b) => a + b, 0);
    if (have < width) for (let k = lo; k < hi; k += 1) gap[k] = gap[k]! + (width - have) / (hi - lo);
  };
  [...msgs].sort((a, b) => Math.abs(a.to - a.from) - Math.abs(b.to - b.from)).forEach((msg) => {
    if (!msg.self) {
      need(Math.min(msg.from, msg.to), Math.max(msg.from, msg.to), msg.blockW + 26);
      return;
    }
    const room = SEQ_SELF_W + 6 + msg.blockW;
    if (msg.from < count - 1) need(msg.from, msg.from + 1, room + 12);
    else extraRight = Math.max(extraRight, room + 2);
  });
  const left = SEQ_PAD + boxes[0]!.ox;
  const rightPad = Math.max(boxes[count - 1]!.w - boxes[count - 1]!.ox, extraRight) + SEQ_PAD;
  const total = gap.reduce((a, b) => a + b, 0);
  const spare = designW - (left + total + rightPad + 2 * DIAGRAM_MARGIN);
  if (spare > 0 && total > 0) {
    const grow = 1 + Math.min(spare, total * 0.5) / total;
    gap.forEach((g, i) => { gap[i] = Math.min(g * grow, Math.max(g, 210)); });
  }
  const cx = [left];
  gap.forEach((g) => cx.push(cx[cx.length - 1]! + g));
  return { cx, width: cx[count - 1]! + rightPad };
}

// Assigns the y of every message; returns where the last message block ends.
function seqRows(msgs: SeqMsg[], top: number, minPitch: number): number {
  let y = top;
  let below = 0;
  msgs.forEach((msg, i) => {
    const above = msg.self ? Math.max(6, msg.blockH / 2 - SEQ_SELF_H / 2 + 3) : msg.blockH + 3;
    y = i === 0 ? y + above : y + Math.max(minPitch, below + above);
    msg.y = y;
    below = msg.self ? SEQ_SELF_H + 8 : 8;
  });
  return (msgs.length ? msgs[msgs.length - 1]!.y : top) + below;
}

// A solid call activates its target until the matching return (or until the target has finished sending).
function seqBars(msgs: SeqMsg[]): SeqBar[] {
  const bars: SeqBar[] = [];
  msgs.forEach((msg, i) => {
    if (msg.self || msg.dashed) return;
    const back = msgs.findIndex((other, j) => j > i && other.dashed && other.from === msg.to && other.to === msg.from);
    let y1 = msg.y + 9;
    if (back >= 0) y1 = msgs[back]!.y + 3;
    else {
      let j = i;
      while (j + 1 < msgs.length && msgs[j + 1]!.from === msg.to) j += 1;
      y1 = Math.max(y1, msgs[j]!.y + (msgs[j]!.self ? SEQ_SELF_H : 0) + 4);
    }
    bars.push({ p: msg.to, y0: msg.y - 5, y1, level: 0 });
  });
  bars.sort((a, b) => a.y0 - b.y0);
  bars.forEach((bar, i) => {
    const taken = new Set(bars.slice(0, i).filter((other) => other.p === bar.p && other.y1 > bar.y0).map((other) => other.level));
    while (taken.has(bar.level)) bar.level += 1;
  });
  return bars;
}

function seqLabelOps(msg: SeqMsg, index: number, bx: number, by: number, style: FontStyle): { halo: Op; text: Op } {
  // The white halo keeps lifelines from running through the label; it is painted below the bars and arrows.
  return {
    halo: (doc) => rrect(doc, bx - 3, by, msg.blockW + 6, msg.blockH, 4, { fill: '#ffffff' }),
    text: (doc, fonts) => {
      const lines = msg.label?.lines ?? [];
      const lh = style.size * 1.2;
      const textH = lines.length * lh;
      const content = Math.max(SEQ_BADGE_R * 2, textH);
      const top = by + (msg.blockH - content) / 2;
      const badgeCy = textH > SEQ_BADGE_R * 2 ? top + lh / 2 : top + content / 2;
      drawBadge(doc, fonts, bx + SEQ_BADGE_R, badgeCy, index + 1, SEQ_BADGE_R);
      lines.forEach((line, i) => drawText(doc, fonts, line, bx + SEQ_BADGE_R * 2 + 4, top + (content - textH) / 2 + lh / 2 + i * lh, style, '#1e293b'));
    },
  };
}

// Participant headers of the plain kind share one height so that only icons and cylinders stand out.
function seqHeaders(m: Measure, model: DModel, D: Density): NodeBox[] {
  const nodes = model.nodes.map((node) => (SEQ_FLAT_SHAPES.includes(node.shape) ? { ...node, shape: 'box' as DShape } : node));
  const first = nodes.map((node) => buildNodeBox(m, node, D, 'TB', 74, D.minH));
  const plain = (box: NodeBox) => box.shape === 'box' || box.shape === 'round';
  const height = Math.max(D.minH, ...first.filter(plain).map((box) => box.h));
  return nodes.map((node, i) => (plain(first[i]!) ? buildNodeBox(m, node, D, 'TB', 74, height) : first[i]!));
}

function layoutSequence(m: Measure, model: DModel, D: Density, cap: number, designW: number): Candidate {
  const M = DIAGRAM_MARGIN;
  const style: FontStyle = { ...D.edge, size: D.edge.size + 0.7 };
  const boxes = seqHeaders(m, model, D);
  const msgs = seqMessages(m, model, style, cap);
  const { cx, width } = seqColumns(boxes, msgs, designW);
  const lifeTop = Math.max(...boxes.map((box) => box.h)) + 2;
  const rowsEnd = msgs.length ? seqRows(msgs, lifeTop + 6, Math.max(20, D.gapA * 0.8)) : lifeTop + 36;
  const lifeEnd = rowsEnd + 8;
  const bars = seqBars(msgs);
  const at = (x: number, y: number): Pt => ({ x: M + x, y: M + y });

  const edgeX = (p: number, y: number, side: number): number => {
    const cover = bars.filter((bar) => bar.p === p && y >= bar.y0 - 0.5 && y <= bar.y1 + 0.5);
    if (!cover.length) return cx[p]!;
    return cx[p]! + (side < 0
      ? Math.min(...cover.map((bar) => bar.level * SEQ_BAR_SHIFT - SEQ_BAR_W / 2))
      : Math.max(...cover.map((bar) => bar.level * SEQ_BAR_SHIFT + SEQ_BAR_W / 2)));
  };

  const ops: Op[] = [];
  boxes.forEach((box, i) => ops.push((doc, fonts) => {
    const p = at(cx[i]! - box.ox, lifeTop - box.h);
    box.paint(doc, fonts, p.x, p.y);
  }));
  cx.forEach((x) => ops.push((doc) => {
    const a = at(x, lifeTop);
    const b = at(x, lifeEnd);
    segment(doc, a.x, a.y, b.x, b.y, '#cbd5e1', 0.9, [3, 3]);
  }));
  const arrows: Op[] = [];
  const halos: Op[] = [];
  const texts: Op[] = [];
  msgs.forEach((msg, i) => {
    const look: EdgeLook = msg.dashed
      ? { color: SEQ_RETURN, lw: 1.1, opacity: undefined, dash: [4, 3], head: 6 }
      : { color: SEQ_CALL, lw: 1.25, opacity: undefined, dash: undefined, head: 6.3 };
    let pts: Pt[];
    let bx: number;
    let by: number;
    if (msg.self) {
      const x0 = edgeX(msg.from, msg.y, 1);
      pts = [at(x0, msg.y), at(x0 + SEQ_SELF_W, msg.y), at(x0 + SEQ_SELF_W, msg.y + SEQ_SELF_H), at(x0, msg.y + SEQ_SELF_H)];
      bx = x0 + SEQ_SELF_W + 6;
      by = msg.y + SEQ_SELF_H / 2 - msg.blockH / 2;
    } else {
      const dir = msg.to > msg.from ? 1 : -1;
      pts = [at(edgeX(msg.from, msg.y, dir), msg.y), at(edgeX(msg.to, msg.y, -dir), msg.y)];
      bx = (cx[msg.from]! + cx[msg.to]!) / 2 - msg.blockW / 2;
      by = msg.y - 3 - msg.blockH;
    }
    arrows.push((doc) => strokeArrow(doc, pts, look));
    const origin = at(bx, by);
    const label = seqLabelOps(msg, i, origin.x, origin.y, style);
    halos.push(label.halo);
    texts.push(label.text);
  });
  const barOps: Op[] = bars.map((bar) => (doc) => {
    const tone = toneOf(model.nodes[bar.p]!.tone);
    const p = at(cx[bar.p]! + bar.level * SEQ_BAR_SHIFT - SEQ_BAR_W / 2, bar.y0);
    rrect(doc, p.x, p.y, SEQ_BAR_W, bar.y1 - bar.y0, 1.8, { fill: mix(tone.fill, tone.stroke, 0.3), stroke: nodeStroke(tone), lw: 0.9 });
  });
  ops.push(...halos, ...barOps, ...arrows, ...texts);
  return { width: width + 2 * M, height: lifeEnd + 2 * M + 2, ops, nominal: D.label.size, orient: 'TB', cut: msgs.filter((msg) => msg.cut).length };
}

function renderSequence(ctx: VisualRenderContext, m: Measure, model: DModel, bounds: VisualBounds, description: string): RenderedVisual {
  const { W, maxH } = boundsOf(bounds);
  let best: { cand: Candidate; scale: number; score: number } | null = null;
  for (const D of densities) {
    for (const cap of [190, 130, 90]) {
      const cand = layoutSequence(m, model, D, cap, W);
      const scale = fitScale(cand, W, maxH);
      const score = D.label.size * scale * (cand.cut ? 0.8 : 1);
      if (!best || score > best.score + 1e-9) best = { cand, scale, score };
    }
  }
  const { cand, scale } = best!;
  return makeVisual(ctx, cand.width * scale, cand.height * scale, scale, cand.ops, description);
}

function renderLayered(ctx: VisualRenderContext, m: Measure, model: DModel, bounds: VisualBounds, description: string): RenderedVisual {
  const { W, maxH } = boundsOf(bounds);
  const lanes = assignLanes(model);
  const prefer = model.direction;
  const orients: Orient[] = [prefer, prefer === 'TB' ? 'LR' : 'TB'];
  const levels = model.nodes.length > 36 ? densities.slice(1) : densities;
  let best: { cand: Candidate; scale: number; score: number } | null = null;
  for (const orient of orients) {
    for (const D of levels) {
      for (const useLanes of lanes ? [true, false] : [false]) {
        const cand = layoutLayered(m, model, orient, D, useLanes ? lanes : null);
        const scale = fitScale(cand, W, maxH);
        const score = D.label.size * scale * (orient === prefer ? 1 : 0.88) * (useLanes ? 1.25 : 1);
        if (!best || score > best.score + 1e-9) best = { cand, scale, score };
      }
    }
  }
  const { cand, scale } = best!;
  return makeVisual(ctx, cand.width * scale, cand.height * scale, scale, cand.ops, description);
}

export function renderDiagram(ctx: VisualRenderContext, spec: DiagramSpec, bounds: VisualBounds): RenderedVisual {
  const title = cleanTitle(spec?.title, '');
  const kind = (['flow', 'architecture', 'sequence', 'state', 'er'] as const).find((item) => item === spec?.kind) ?? 'flow';
  const description = title ? `${diagramNames[kind]}: ${title}` : diagramNames[kind];
  return guarded(ctx, bounds, description, () => {
    const m = createMeasure(ctx);
    const model = normalizeDiagram(spec, m);
    if (!model.nodes.length) return placeholderVisual(ctx, bounds, 'Diagram bez elementów', description);
    if (model.kind === 'architecture') {
      const visual = renderArchitecture(ctx, m, model, bounds, description);
      if (visual) return visual;
    }
    if (model.kind === 'sequence') return renderSequence(ctx, m, model, bounds, description);
    return renderLayered(ctx, m, model, bounds, description);
  });
}
