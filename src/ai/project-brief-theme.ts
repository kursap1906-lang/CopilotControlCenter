import { existsSync } from 'node:fs';
import { ApiError } from '../http/errors.ts';

export type FontFamily = 'sans' | 'serif' | 'mono';
export type TextAlign = 'left' | 'center' | 'right' | 'justify';
export type TextStyle = {
  font: FontFamily;
  size: number;
  bold: boolean;
  italic: boolean;
  color: string;
  align: TextAlign;
  underline?: boolean;
  link?: string;
};
export type FontStyle = Pick<TextStyle, 'font' | 'size' | 'bold' | 'italic'>;

export const palette = {
  ink: '#0f172a',
  body: '#334155',
  muted: '#64748b',
  faint: '#94a3b8',
  line: '#e2e8f0',
  lineStrong: '#cbd5e1',
  panel: '#f8fafc',
  panelStrong: '#f1f5f9',
  white: '#ffffff',
  blue: '#2563eb',
  blueDark: '#1e3a8a',
  blueSoft: '#eff6ff',
  blueLine: '#bfdbfe',
  teal: '#0d9488',
  tealSoft: '#f0fdfa',
  tealLine: '#99f6e4',
  amber: '#d97706',
  amberSoft: '#fffbeb',
  amberLine: '#fde68a',
  violet: '#7c3aed',
  violetSoft: '#f5f3ff',
  violetLine: '#ddd6fe',
  rose: '#e11d48',
  roseSoft: '#fff1f2',
  roseLine: '#fecdd3',
  green: '#16a34a',
  greenSoft: '#f0fdf4',
  greenLine: '#bbf7d0',
  slate: '#475569',
  slateSoft: '#f1f5f9',
  slateLine: '#cbd5e1',
} as const;

export const chartColors = [
  '#2563eb', '#0d9488', '#d97706', '#7c3aed', '#e11d48', '#16a34a', '#0891b2', '#db2777',
] as const;

export type ToneName = 'primary' | 'secondary' | 'accent' | 'success' | 'warning' | 'danger' | 'neutral';
export const tones: Record<ToneName, { fill: string; stroke: string; text: string; solid: string }> = {
  primary: { fill: palette.blueSoft, stroke: palette.blueLine, text: palette.blueDark, solid: palette.blue },
  secondary: { fill: palette.tealSoft, stroke: palette.tealLine, text: '#115e59', solid: palette.teal },
  accent: { fill: palette.violetSoft, stroke: palette.violetLine, text: '#5b21b6', solid: palette.violet },
  success: { fill: palette.greenSoft, stroke: palette.greenLine, text: '#166534', solid: palette.green },
  warning: { fill: palette.amberSoft, stroke: palette.amberLine, text: '#92400e', solid: palette.amber },
  danger: { fill: palette.roseSoft, stroke: palette.roseLine, text: '#9f1239', solid: palette.rose },
  neutral: { fill: palette.slateSoft, stroke: palette.slateLine, text: '#334155', solid: palette.slate },
};

type FontSet = Record<'regular' | 'bold' | 'italic' | 'boldItalic', string[]>;
const fontCandidates: Record<FontFamily, FontSet> = {
  sans: {
    regular: [
      '/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf',
      '/usr/share/fonts/truetype/liberation2/LiberationSans-Regular.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    ],
    bold: [
      '/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf',
      '/usr/share/fonts/truetype/liberation2/LiberationSans-Bold.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
    ],
    italic: [
      '/usr/share/fonts/truetype/liberation/LiberationSans-Italic.ttf',
      '/usr/share/fonts/truetype/liberation2/LiberationSans-Italic.ttf',
    ],
    boldItalic: [
      '/usr/share/fonts/truetype/liberation/LiberationSans-BoldItalic.ttf',
      '/usr/share/fonts/truetype/liberation2/LiberationSans-BoldItalic.ttf',
    ],
  },
  serif: {
    regular: [
      '/usr/share/fonts/truetype/liberation/LiberationSerif-Regular.ttf',
      '/usr/share/fonts/truetype/liberation2/LiberationSerif-Regular.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf',
    ],
    bold: [
      '/usr/share/fonts/truetype/liberation/LiberationSerif-Bold.ttf',
      '/usr/share/fonts/truetype/liberation2/LiberationSerif-Bold.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSerif-Bold.ttf',
    ],
    italic: [
      '/usr/share/fonts/truetype/liberation/LiberationSerif-Italic.ttf',
      '/usr/share/fonts/truetype/liberation2/LiberationSerif-Italic.ttf',
    ],
    boldItalic: [
      '/usr/share/fonts/truetype/liberation/LiberationSerif-BoldItalic.ttf',
      '/usr/share/fonts/truetype/liberation2/LiberationSerif-BoldItalic.ttf',
    ],
  },
  mono: {
    regular: [
      '/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf',
      '/usr/share/fonts/truetype/liberation2/LiberationMono-Regular.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    ],
    bold: [
      '/usr/share/fonts/truetype/liberation/LiberationMono-Bold.ttf',
      '/usr/share/fonts/truetype/liberation2/LiberationMono-Bold.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf',
    ],
    italic: [
      '/usr/share/fonts/truetype/liberation/LiberationMono-Italic.ttf',
      '/usr/share/fonts/truetype/liberation2/LiberationMono-Italic.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Oblique.ttf',
    ],
    boldItalic: [
      '/usr/share/fonts/truetype/liberation/LiberationMono-BoldItalic.ttf',
      '/usr/share/fonts/truetype/liberation2/LiberationMono-BoldItalic.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-BoldOblique.ttf',
    ],
  },
};

const resolvedFontFiles = new Map<string, string>();

function firstExisting(paths: string[]): string | undefined {
  return paths.find((path) => existsSync(path));
}

// Falls back from missing italic/bold faces to the closest face that exists.
export function resolveFontFile(font: FontFamily, bold: boolean, italic: boolean): string {
  const key = `${font}:${bold}:${italic}`;
  const cached = resolvedFontFiles.get(key);
  if (cached) return cached;
  const set = fontCandidates[font];
  const order: (keyof FontSet)[] = bold && italic
    ? ['boldItalic', 'bold', 'italic', 'regular']
    : bold ? ['bold', 'regular'] : italic ? ['italic', 'regular'] : ['regular'];
  for (const variant of order) {
    const found = firstExisting(set[variant]);
    if (found) {
      resolvedFontFiles.set(key, found);
      return found;
    }
  }
  const sans = firstExisting(fontCandidates.sans[bold ? 'bold' : 'regular']);
  if (!sans) {
    throw new ApiError(503, 'PDF_FONT_UNAVAILABLE', 'Brak czcionki wymaganej do wygenerowania czytelnego PDF-a.');
  }
  resolvedFontFiles.set(key, sans);
  return sans;
}

export const fontFamilies: FontFamily[] = ['sans', 'serif', 'mono'];

export const textStyles = {
  title: { font: 'sans', size: 34, bold: true, italic: false, color: palette.white, align: 'left' },
  chapterTitle: { font: 'sans', size: 19, bold: true, italic: false, color: palette.ink, align: 'left' },
  heading: { font: 'sans', size: 16, bold: true, italic: false, color: palette.ink, align: 'left' },
  subheading: { font: 'sans', size: 11, bold: true, italic: false, color: palette.blueDark, align: 'left' },
  body: { font: 'sans', size: 10, bold: false, italic: false, color: palette.body, align: 'justify' },
  small: { font: 'sans', size: 8.5, bold: false, italic: false, color: palette.muted, align: 'left' },
  caption: { font: 'sans', size: 8.5, bold: false, italic: true, color: palette.muted, align: 'left' },
  tableHeader: { font: 'sans', size: 8.5, bold: true, italic: false, color: palette.blueDark, align: 'left' },
  tableCell: { font: 'sans', size: 8.5, bold: false, italic: false, color: palette.body, align: 'left' },
} satisfies Record<string, TextStyle>;

export type PdfFonts = {
  use(doc: PDFKit.PDFDocument, style: FontStyle): void;
  width(doc: PDFKit.PDFDocument, text: string, style: FontStyle): number;
  clean(doc: PDFKit.PDFDocument, text: string, style: FontStyle): string;
};

type GlyphProbe = { _font?: { font?: { hasGlyphForCodePoint?: (codePoint: number) => boolean } } };

const glyphFallbacks: Record<string, string> = {
  '✓': '+', '✔': '+', '✗': '×', '✘': '×', '★': '*', '☆': '*', '➜': '→', '▶': '>', '►': '>',
  '→': '->', '←': '<-', '↔': '<->', '≤': '<=', '≥': '>=', '≠': '!=', '≈': '~', '×': 'x',
  '…': '...', '•': '-', '·': '-', '–': '-', '—': '-', '„': '"', '“': '"', '”': '"', '’': "'", '‘': "'",
  '\u00a0': ' ', '\u2009': ' ', '\u202f': ' ',
};

const unsupportedControl = /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f\u200b-\u200f\u2028\u2029\u202a-\u202e\u2060-\u2064\ufeff]/gu;
const emojiLike = /[\u{1f000}-\u{1faff}\ufe0f\u{200d}]/gu;

export function createPdfFonts(): PdfFonts {
  const registered = new Set<string>();
  const unsupported = new Map<string, Set<number>>();
  const nameFor = (style: FontStyle): { name: string; file: string } => {
    const file = resolveFontFile(style.font, style.bold, style.italic);
    return { name: `pb:${file}`, file };
  };
  const use = (doc: PDFKit.PDFDocument, style: FontStyle): void => {
    const { name, file } = nameFor(style);
    if (!registered.has(name)) {
      doc.registerFont(name, file);
      registered.add(name);
    }
    doc.font(name).fontSize(style.size);
  };
  return {
    use,
    width(doc, text, style) {
      use(doc, style);
      return doc.widthOfString(text);
    },
    clean(doc, text, style) {
      const base = text.replace(/\r\n?/g, '\n').replace(/\t/g, '    ').replace(unsupportedControl, '')
        .replace(emojiLike, '');
      use(doc, style);
      const { name } = nameFor(style);
      const probe = (doc as unknown as GlyphProbe)._font?.font?.hasGlyphForCodePoint;
      const font = (doc as unknown as GlyphProbe)._font?.font;
      if (!probe || !font) return base;
      let missing = unsupported.get(name);
      if (!missing) {
        missing = new Set();
        unsupported.set(name, missing);
      }
      let out = '';
      for (const char of base) {
        const codePoint = char.codePointAt(0)!;
        if (char === '\n' || codePoint < 0x80 || (!missing.has(codePoint) && probe.call(font, codePoint))) {
          out += char;
          continue;
        }
        missing.add(codePoint);
        out += glyphFallbacks[char] ?? '';
      }
      return out;
    },
  };
}

export type WrappedLine = { text: string; paragraphEnd: boolean };

// Where a token wider than a line may be cut before falling back to single characters: after a slash, dash or underscore.
export function softSegments(word: string): string[] {
  return word.split(/(?<=[/_\u2013\u2014-])(?=[^/_\u2013\u2014-])/u);
}

// Greedy word wrapper; hard line breaks are preserved and very long tokens are split at soft breaks or by characters.
export function wrapText(
  doc: PDFKit.PDFDocument, fonts: PdfFonts, text: string, style: FontStyle, width: number,
): WrappedLine[] {
  fonts.use(doc, style);
  const lines: WrappedLine[] = [];
  const measure = (value: string) => doc.widthOfString(value);
  for (const paragraph of text.split('\n')) {
    const words = paragraph.split(/ +/).filter((word) => word.length > 0);
    if (words.length === 0) {
      lines.push({ text: '', paragraphEnd: true });
      continue;
    }
    let current = '';
    const flush = (end: boolean) => {
      lines.push({ text: current, paragraphEnd: end });
      current = '';
    };
    for (const word of words) {
      const candidate = current ? `${current} ${word}` : word;
      if (measure(candidate) <= width) {
        current = candidate;
        continue;
      }
      if (current) flush(false);
      if (measure(word) <= width) {
        current = word;
        continue;
      }
      let piece = '';
      for (const segment of softSegments(word)) {
        if (piece && measure(piece + segment) <= width) {
          piece += segment;
          continue;
        }
        if (piece) {
          current = piece;
          flush(false);
          piece = '';
        }
        for (const char of segment) {
          if (piece && measure(piece + char) > width) {
            current = piece;
            flush(false);
            piece = '';
          }
          piece += char;
        }
      }
      current = piece;
    }
    flush(true);
  }
  return lines;
}
