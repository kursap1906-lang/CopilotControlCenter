import { palette, tones, wrapText } from './project-brief-theme.ts';
import type { PdfFonts, TextAlign, TextStyle, ToneName, WrappedLine } from './project-brief-theme.ts';
import { drawTextLines } from './project-brief-layout.ts';

type Doc = PDFKit.PDFDocument;

export type MeasuredText = { text: string; lines: WrappedLine[]; height: number };

// Wraps text for custom-drawn items (cover, ribbons, tables of contents) with the same rules as flowing blocks.
export function measureText(
  doc: Doc, fonts: PdfFonts, text: string, style: TextStyle, width: number, lineHeight: number, maxLines = 1000,
): MeasuredText {
  const cleaned = fonts.clean(doc, text, style);
  let lines = wrapText(doc, fonts, cleaned, style, Math.max(8, width));
  if (lines.length > maxLines) {
    const kept = lines.slice(0, Math.max(1, maxLines));
    const last = kept[kept.length - 1]!;
    kept[kept.length - 1] = { text: `${last.text.replace(/[\s.,;:]+$/, '')}…`, paragraphEnd: true };
    lines = kept;
  }
  return { text: cleaned, lines, height: lines.length * lineHeight };
}

export function drawMeasured(
  doc: Doc, fonts: PdfFonts, measured: MeasuredText, x: number, y: number, width: number, style: TextStyle,
  lineHeight: number, align: TextAlign = style.align,
): void {
  drawTextLines(doc, fonts, measured.lines, x, y, width, style, lineHeight, align);
}

// Single line that never exceeds `maxWidth`; the end is replaced by an ellipsis when needed.
export function fitLine(doc: Doc, fonts: PdfFonts, text: string, style: TextStyle, maxWidth: number): string {
  const cleaned = fonts.clean(doc, text, style).replace(/\s+/g, ' ').trim();
  if (fonts.width(doc, cleaned, style) <= maxWidth) return cleaned;
  let value = cleaned;
  while (value.length > 1 && fonts.width(doc, `${value}…`, style) > maxWidth) value = value.slice(0, -1);
  return `${value.trimEnd()}…`;
}

export function drawSingleLine(
  doc: Doc, fonts: PdfFonts, text: string, x: number, y: number, width: number, style: TextStyle, lineHeight: number,
  align: TextAlign = 'left',
): void {
  drawTextLines(doc, fonts, [{ text: fitLine(doc, fonts, text, style, width), paragraphEnd: true }], x, y, width, style, lineHeight, align);
}

export const chipStyle = (color: string, size = 7.8, bold = true): TextStyle => ({
  font: 'sans', size, bold, italic: false, color, align: 'left',
});

export function chipWidth(doc: Doc, fonts: PdfFonts, text: string, size = 7.8, padX = 8): number {
  return Math.ceil(fonts.width(doc, fonts.clean(doc, text, chipStyle(palette.ink, size)), chipStyle(palette.ink, size))) + padX * 2;
}

export type ChipLook = { fill: string; stroke: string; color: string };

export function toneLook(tone: ToneName): ChipLook {
  const look = tones[tone];
  return { fill: look.fill, stroke: look.stroke, color: look.text };
}

export function drawChip(
  doc: Doc, fonts: PdfFonts, text: string, x: number, y: number, look: ChipLook, options: { size?: number; height?: number; padX?: number } = {},
): number {
  const size = options.size ?? 7.8;
  const height = options.height ?? 16;
  const padX = options.padX ?? 8;
  const width = chipWidth(doc, fonts, text, size, padX);
  doc.save().roundedRect(x, y, width, height, height / 2).lineWidth(0.6).fillAndStroke(look.fill, look.stroke).restore();
  drawTextLines(
    doc, fonts, [{ text: fonts.clean(doc, text, chipStyle(look.color, size)), paragraphEnd: true }], x + padX, y, width - padX * 2,
    chipStyle(look.color, size), height, 'left',
  );
  return width;
}

export type KpiTile = { value: string; label: string; tone: ToneName; look?: typeof tones[ToneName] };

export function drawKpiTiles(
  doc: Doc, fonts: PdfFonts, x: number, y: number, width: number, tiles: KpiTile[], height = 56, gap = 8,
): void {
  if (tiles.length === 0) return;
  const tileWidth = (width - gap * (tiles.length - 1)) / tiles.length;
  tiles.forEach((tile, index) => {
    const left = x + index * (tileWidth + gap);
    const look = tile.look ?? tones[tile.tone];
    doc.save().roundedRect(left, y, tileWidth, height, 8).lineWidth(0.7).fillAndStroke(look.fill, look.stroke).restore();
    doc.save().roundedRect(left, y, tileWidth, height, 8).clip();
    doc.rect(left, y, tileWidth, 3).fill(look.solid);
    doc.restore();
    const valueStyle: TextStyle = { font: 'sans', size: 20, bold: true, italic: false, color: look.text, align: 'left' };
    const labelStyle: TextStyle = { font: 'sans', size: 7.8, bold: false, italic: false, color: palette.muted, align: 'left' };
    drawSingleLine(doc, fonts, tile.value, left + 11, y + 9, tileWidth - 20, valueStyle, 26);
    drawSingleLine(doc, fonts, tile.label, left + 11, y + 36, tileWidth - 20, labelStyle, 11);
  });
}

export function drawDottedLeader(doc: Doc, x1: number, x2: number, y: number, color: string = palette.lineStrong): void {
  if (x2 - x1 < 6) return;
  doc.save().lineWidth(0.9).lineCap('round').dash(0.1, { space: 3.2 }).strokeColor(color)
    .moveTo(x1, y).lineTo(x2, y).stroke().undash().restore();
}

export function drawSwatch(
  doc: Doc, fonts: PdfFonts, color: string, label: string, x: number, y: number, width: number, height: number,
): void {
  doc.save().roundedRect(x, y, width, height, 7).lineWidth(0.7).fillAndStroke(palette.white, palette.lineStrong).restore();
  doc.save().roundedRect(x, y, width, height, 7).clip();
  doc.rect(x, y, width, height * 0.62).fill(color);
  doc.restore();
  const style: TextStyle = { font: 'mono', size: 7.6, bold: false, italic: false, color: palette.body, align: 'center' };
  drawSingleLine(doc, fonts, label, x + 2, y + height * 0.62 + (height * 0.38 - 10) / 2, width - 4, style, 10, 'center');
}

export function isLightColor(hex: string): boolean {
  const raw = hex.replace('#', '');
  const full = raw.length === 3 ? raw.split('').map((char) => char + char).join('') : raw;
  const value = Number.parseInt(full, 16);
  if (!Number.isFinite(value)) return false;
  const r = (value >> 16) & 255;
  const g = (value >> 8) & 255;
  const b = value & 255;
  return (0.299 * r + 0.587 * g + 0.114 * b) / 255 > 0.72;
}

export function normalizeHex(value: string): string | null {
  const match = /^#?([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$/.exec(value.trim());
  if (!match) return null;
  const raw = match[1]!.toLowerCase();
  return `#${raw.length === 3 ? raw.split('').map((char) => char + char).join('') : raw}`;
}

// Draws a soft drop shadow below a rounded rectangle without relying on blur support.
export function drawSoftShadow(doc: Doc, x: number, y: number, width: number, height: number, radius: number): void {
  doc.save();
  for (let step = 0; step < 4; step += 1) {
    doc.fillOpacity(0.035).roundedRect(x - step, y + 2 + step * 1.6, width + step * 2, height + step, radius + step).fill('#0f172a');
  }
  doc.restore();
}

// Opaque helper types for images opened through PDFKit so one embedded copy can be reused on several pages.
export type OpenedImage = { width: number; height: number };

export function openImageOnce(doc: Doc, bytes: Buffer): OpenedImage | null {
  try {
    const opener = (doc as unknown as { openImage?: (source: Buffer) => OpenedImage }).openImage;
    if (typeof opener !== 'function') return null;
    const image = opener.call(doc, bytes);
    return image && image.width > 0 && image.height > 0 ? image : null;
  } catch {
    return null;
  }
}

export function drawImageCover(
  doc: Doc, image: OpenedImage, x: number, y: number, width: number, height: number, radius: number,
): void {
  doc.save();
  doc.roundedRect(x, y, width, height, radius).clip();
  (doc as unknown as { image(source: unknown, x: number, y: number, options: unknown): void })
    .image(image, x, y, { cover: [width, height], align: 'center', valign: 'center' });
  doc.restore();
}

export function drawImageFit(doc: Doc, image: OpenedImage, x: number, y: number, width: number, height: number): void {
  (doc as unknown as { image(source: unknown, x: number, y: number, options: unknown): void })
    .image(image, x, y, { fit: [width, height], align: 'center', valign: 'center' });
}
