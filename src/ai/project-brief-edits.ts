import { z } from 'zod';
import type { TextStyle } from './project-brief-theme.ts';

const blockIdPattern = /^[A-Za-z0-9_.:-]{1,160}$/;
const blockIdSchema = z.string().regex(blockIdPattern);

export const projectBriefStyleOverrideSchema = z.object({
  font: z.enum(['sans', 'serif', 'mono']).optional(),
  size: z.number().min(6).max(72).optional(),
  bold: z.boolean().optional(),
  italic: z.boolean().optional(),
  underline: z.boolean().optional(),
  link: z.union([z.literal(''), z.url({ protocol: /^https?$/ })]).optional(),
  color: z.string().regex(/^#[0-9a-fA-F]{6}$/).optional(),
  align: z.enum(['left', 'center', 'right', 'justify']).optional(),
}).strict();
export type ProjectBriefStyleOverride = z.infer<typeof projectBriefStyleOverrideSchema>;

export const projectBriefInsertSchema = z.object({
  id: z.string().regex(/^ins-[A-Za-z0-9-]{8,64}$/),
  after: blockIdSchema,
  kind: z.enum(['paragraph', 'heading', 'bullet', 'pagebreak']),
  text: z.string().max(4000),
  style: projectBriefStyleOverrideSchema.optional(),
}).strict();
export type ProjectBriefInsert = z.infer<typeof projectBriefInsertSchema>;

export const projectBriefLayoutLimits = {
  textOverrides: 400,
  textLength: 6000,
  styleOverrides: 800,
  hidden: 400,
  inserts: 200,
} as const;

export const projectBriefLayoutSchema = z.object({
  text: z.record(blockIdSchema, z.string().max(projectBriefLayoutLimits.textLength)).default({})
    .refine((value) => Object.keys(value).length <= projectBriefLayoutLimits.textOverrides, {
      message: 'Zbyt wiele zmienionych tekstów.',
    }),
  style: z.record(blockIdSchema, projectBriefStyleOverrideSchema).default({})
    .refine((value) => Object.keys(value).length <= projectBriefLayoutLimits.styleOverrides, {
      message: 'Zbyt wiele zmienionych stylów.',
    }),
  hidden: z.array(blockIdSchema).max(projectBriefLayoutLimits.hidden).default([]),
  inserts: z.array(projectBriefInsertSchema).max(projectBriefLayoutLimits.inserts).default([]),
}).strict();
export type ProjectBriefLayout = z.infer<typeof projectBriefLayoutSchema>;

export function emptyProjectBriefLayout(): ProjectBriefLayout {
  return { text: {}, style: {}, hidden: [], inserts: [] };
}

export function isEmptyProjectBriefLayout(layout: ProjectBriefLayout): boolean {
  return Object.keys(layout.text).length === 0 && Object.keys(layout.style).length === 0 &&
    layout.hidden.length === 0 && layout.inserts.length === 0;
}

// Empty text overrides mean "block removed"; duplicated ids and inserts are collapsed.
export function normalizeProjectBriefLayout(input: ProjectBriefLayout | null | undefined): ProjectBriefLayout {
  if (!input) return emptyProjectBriefLayout();
  const text: Record<string, string> = {};
  const hidden = new Set(input.hidden);
  for (const [id, value] of Object.entries(input.text)) {
    if (value.trim().length === 0) hidden.add(id);
    else text[id] = value;
  }
  const style: Record<string, ProjectBriefStyleOverride> = {};
  for (const [id, value] of Object.entries(input.style)) {
    if (Object.keys(value).length > 0) style[id] = value;
  }
  const seen = new Set<string>();
  const inserts = input.inserts.filter((insert) => {
    if (seen.has(insert.id)) return false;
    seen.add(insert.id);
    return true;
  });
  return { text, style, hidden: [...hidden], inserts };
}

export function mergeTextStyle(base: TextStyle, override: ProjectBriefStyleOverride | undefined): TextStyle {
  if (!override) return base;
  return {
    font: override.font ?? base.font,
    size: override.size ?? base.size,
    bold: override.bold ?? base.bold,
    italic: override.italic ?? base.italic,
    color: override.color?.toLowerCase() ?? base.color,
    align: override.align ?? base.align,
    ...(override.underline !== undefined || base.underline !== undefined
      ? { underline: override.underline ?? base.underline } : {}),
    ...(override.link !== undefined || base.link !== undefined
      ? { link: override.link ?? base.link } : {}),
  };
}

export type BlockLayoutResolver = {
  text(id: string, base: string): string;
  style(id: string, base: TextStyle): TextStyle;
  isHidden(id: string): boolean;
  insertsAfter(anchor: string): ProjectBriefInsert[];
};

export function createLayoutResolver(layout: ProjectBriefLayout | null | undefined): BlockLayoutResolver & {
  layout: ProjectBriefLayout;
  consumedInsertIds: Set<string>;
} {
  const normalized = normalizeProjectBriefLayout(layout);
  const hidden = new Set(normalized.hidden);
  const consumedInsertIds = new Set<string>();
  return {
    layout: normalized,
    consumedInsertIds,
    text: (id, base) => (Object.hasOwn(normalized.text, id) ? normalized.text[id]! : base),
    style: (id, base) => mergeTextStyle(base, Object.hasOwn(normalized.style, id) ? normalized.style[id] : undefined),
    isHidden: (id) => hidden.has(id),
    insertsAfter: (anchor) => {
      const found = normalized.inserts.filter((insert) => insert.after === anchor && !consumedInsertIds.has(insert.id));
      for (const insert of found) consumedInsertIds.add(insert.id);
      return found;
    },
  };
}

// ---- document-owned text (JSON paths used as block ids) ---------------------------------------------

export type BriefDocumentShape = {
  summary: string;
  designSystem: string;
  sections: {
    name: string;
    purpose: string;
    userExperience: string;
    interfaceDescription: string;
    components: { name: string; description: string }[];
    steps: { title: string; details: string }[];
    risks: string[];
    tests: string[];
  }[];
};

type DocumentPath =
  | { kind: 'root'; field: 'summary' | 'designSystem' }
  | { kind: 'section'; section: number; field: 'name' | 'purpose' | 'userExperience' | 'interfaceDescription' }
  | { kind: 'component'; section: number; index: number; field: 'name' | 'description' }
  | { kind: 'step'; section: number; index: number; field: 'title' | 'details' }
  | { kind: 'list'; section: number; index: number; list: 'risks' | 'tests' };

const index = '(0|[1-9]\\d{0,2})';
const sectionFieldPattern = new RegExp(`^sections\\.${index}\\.(name|purpose|userExperience|interfaceDescription)$`);
const componentPattern = new RegExp(`^sections\\.${index}\\.components\\.${index}\\.(name|description)$`);
const stepPattern = new RegExp(`^sections\\.${index}\\.steps\\.${index}\\.(title|details)$`);
const listPattern = new RegExp(`^sections\\.${index}\\.(risks|tests)\\.${index}$`);

export function parseDocumentPath(id: string): DocumentPath | undefined {
  if (id === 'summary' || id === 'designSystem') return { kind: 'root', field: id };
  let match = sectionFieldPattern.exec(id);
  if (match) return { kind: 'section', section: Number(match[1]), field: match[2] as 'name' };
  match = componentPattern.exec(id);
  if (match) return { kind: 'component', section: Number(match[1]), index: Number(match[2]), field: match[3] as 'name' };
  match = stepPattern.exec(id);
  if (match) return { kind: 'step', section: Number(match[1]), index: Number(match[2]), field: match[3] as 'title' };
  match = listPattern.exec(id);
  if (match) return { kind: 'list', section: Number(match[1]), index: Number(match[3]), list: match[2] as 'risks' };
  return undefined;
}

export function readDocumentText(document: BriefDocumentShape, id: string): string | undefined {
  const path = parseDocumentPath(id);
  if (!path) return undefined;
  if (path.kind === 'root') return document[path.field];
  const section = document.sections[path.section];
  if (!section) return undefined;
  switch (path.kind) {
    case 'section': return section[path.field];
    case 'component': return section.components[path.index]?.[path.field];
    case 'step': return section.steps[path.index]?.[path.field];
    case 'list': return section[path.list][path.index];
  }
}

function writeDocumentText(document: BriefDocumentShape, id: string, value: string): boolean {
  const path = parseDocumentPath(id);
  if (!path || readDocumentText(document, id) === undefined) return false;
  if (path.kind === 'root') {
    document[path.field] = value;
    return true;
  }
  const section = document.sections[path.section]!;
  switch (path.kind) {
    case 'section': section[path.field] = value; return true;
    case 'component': section.components[path.index]![path.field] = value; return true;
    case 'step': section.steps[path.index]![path.field] = value; return true;
    case 'list': section[path.list][path.index] = value; return true;
  }
}

// Returns a copy of the document in which every valid text override is applied (no schema validation).
export function applyTextOverrides<T extends BriefDocumentShape>(document: T, layout: ProjectBriefLayout): T {
  const copy = structuredClone(document);
  for (const [id, value] of Object.entries(layout.text)) {
    if (value.trim().length > 0) writeDocumentText(copy, id, value);
  }
  return copy;
}

// Moves text overrides of document-owned blocks into the document when the result still satisfies the schema.
export function foldLayoutIntoDocument<T extends BriefDocumentShape>(
  document: T, layout: ProjectBriefLayout, isValid: (candidate: T) => boolean,
): { document: T; layout: ProjectBriefLayout; folded: string[] } {
  const normalized = normalizeProjectBriefLayout(layout);
  const candidates = Object.entries(normalized.text)
    .filter(([id]) => readDocumentText(document, id) !== undefined);
  if (candidates.length === 0) return { document, layout: normalized, folded: [] };
  let result = structuredClone(document);
  const folded: string[] = [];
  const all = structuredClone(document);
  for (const [id, value] of candidates) writeDocumentText(all, id, value);
  if (isValid(all)) {
    result = all;
    folded.push(...candidates.map(([id]) => id));
  } else {
    for (const [id, value] of candidates) {
      const attempt = structuredClone(result);
      writeDocumentText(attempt, id, value);
      if (isValid(attempt)) {
        result = attempt;
        folded.push(id);
      }
    }
  }
  const text = { ...normalized.text };
  for (const id of folded) delete text[id];
  return { document: result, layout: { ...normalized, text }, folded };
}

// After the document text changed (for example an AI edit) overrides of the changed blocks are obsolete.
export function rebaseLayoutAfterDocumentChange(
  before: BriefDocumentShape, after: BriefDocumentShape, layout: ProjectBriefLayout,
): ProjectBriefLayout {
  const normalized = normalizeProjectBriefLayout(layout);
  const changed = (id: string): boolean => {
    if (!parseDocumentPath(id)) return false;
    return readDocumentText(before, id) !== readDocumentText(after, id);
  };
  const text = Object.fromEntries(Object.entries(normalized.text).filter(([id]) => !changed(id)));
  const style = Object.fromEntries(Object.entries(normalized.style).filter(([id]) => !changed(id)));
  const hidden = normalized.hidden.filter((id) => !changed(id));
  return { text, style, hidden, inserts: normalized.inserts };
}
