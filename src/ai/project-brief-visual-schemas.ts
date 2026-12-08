import { z } from 'zod';
import { visualDevices, type VisualDevice } from './project-brief-profile.ts';

const slug = z.string().regex(/^[a-z][a-z0-9-]{1,39}$/);
const tone = z.enum(['primary', 'secondary', 'accent', 'success', 'warning', 'danger', 'neutral']);

export const diagramNodeSchema = z.object({
  id: slug,
  label: z.string().trim().min(1).max(60),
  detail: z.string().trim().max(90),
  shape: z.enum(['box', 'round', 'diamond', 'database', 'actor', 'cloud', 'document', 'start', 'end']),
  tone,
  group: z.string().trim().max(40),
}).strict();

export const diagramEdgeSchema = z.object({
  from: slug,
  to: slug,
  label: z.string().trim().max(40),
  style: z.enum(['solid', 'dashed']),
}).strict();

export const diagramSchema = z.object({
  id: slug,
  kind: z.enum(['flow', 'architecture', 'sequence', 'state', 'er']),
  title: z.string().trim().min(3).max(120),
  caption: z.string().trim().min(10).max(300),
  direction: z.enum(['TB', 'LR']),
  nodes: z.array(diagramNodeSchema).min(2),
  edges: z.array(diagramEdgeSchema).min(1),
}).strict();

export const mockupElementSchema = z.object({
  type: z.enum([
    'heading', 'text', 'input', 'password', 'button', 'link', 'checkbox', 'switch', 'radio', 'select',
    'tabs', 'list', 'cards', 'image', 'chart', 'nav', 'chips', 'divider', 'stat', 'code', 'progress',
    'table', 'avatar', 'search', 'banner', 'map', 'toolbar',
  ]),
  label: z.string().trim().max(120),
  value: z.string().trim().max(120),
  items: z.array(z.string().trim().max(80)),
  variant: z.enum(['', 'primary', 'secondary', 'danger', 'ghost', 'info', 'success', 'warning', 'on', 'off']),
}).strict();

export const mockupSchema = z.object({
  id: slug,
  title: z.string().trim().min(3).max(120),
  caption: z.string().trim().min(10).max(300),
  device: z.enum(visualDevices),
  screenTitle: z.string().trim().min(1).max(60),
  elements: z.array(mockupElementSchema).min(2),
}).strict();

export const chartSeriesSchema = z.object({
  name: z.string().trim().min(1).max(40),
  values: z.array(z.number()).min(2),
}).strict();

export const chartSchema = z.object({
  id: slug,
  kind: z.enum(['bar', 'hbar', 'line', 'pie', 'donut', 'radar', 'stacked', 'gantt']),
  title: z.string().trim().min(3).max(120),
  caption: z.string().trim().min(10).max(300),
  unit: z.string().trim().max(20),
  labels: z.array(z.string().trim().min(1).max(40)).min(2),
  series: z.array(chartSeriesSchema).min(1),
  illustrative: z.boolean(),
}).strict();

export const visualTableSchema = z.object({
  id: slug,
  title: z.string().trim().min(3).max(120),
  caption: z.string().trim().min(10).max(300),
  columns: z.array(z.string().trim().min(1).max(40)).min(2),
  rows: z.array(z.array(z.string().trim()).min(2)).min(2),
}).strict();

export const projectBriefVisualsSchema = z.object({
  diagrams: z.array(diagramSchema),
  mockups: z.array(mockupSchema),
  charts: z.array(chartSchema),
  tables: z.array(visualTableSchema),
}).strict();

export const projectBriefVisualCountsSchema = z.object({
  diagrams: z.number().int().nonnegative().safe(),
  mockups: z.number().int().nonnegative().safe(),
  charts: z.number().int().nonnegative().safe(),
  tables: z.number().int().nonnegative().safe(),
}).strict();

export type ProjectBriefVisualCounts = z.infer<typeof projectBriefVisualCountsSchema>;

export function projectBriefVisualsSchemaForCounts(
  counts: ProjectBriefVisualCounts,
  allowedDevices?: readonly VisualDevice[],
) {
  return z.object({
    diagrams: z.array(diagramSchema).length(counts.diagrams),
    mockups: z.array(allowedDevices?.length
      ? mockupSchema.extend({ device: z.enum(allowedDevices) })
      : mockupSchema).length(counts.mockups),
    charts: z.array(chartSchema).length(counts.charts),
    tables: z.array(visualTableSchema).length(counts.tables),
  }).strict();
}

export type DiagramNode = z.infer<typeof diagramNodeSchema>;
export type DiagramEdge = z.infer<typeof diagramEdgeSchema>;
export type DiagramSpec = z.infer<typeof diagramSchema>;
export type MockupElement = z.infer<typeof mockupElementSchema>;
export type MockupSpec = z.infer<typeof mockupSchema>;
export type ChartSpec = z.infer<typeof chartSchema>;
export type VisualTableSpec = z.infer<typeof visualTableSchema>;
export type ProjectBriefVisuals = z.infer<typeof projectBriefVisualsSchema>;

export const emptyProjectBriefVisuals: ProjectBriefVisuals = { diagrams: [], mockups: [], charts: [], tables: [] };

const cell = (value: string) => value.replace(/\s+/g, ' ').trim();

// Repairs structurally valid but semantically sloppy model output instead of discarding a paid response.
export function normalizeProjectBriefVisuals(input: ProjectBriefVisuals): ProjectBriefVisuals {
  const diagrams = input.diagrams.flatMap((diagram) => {
    const seen = new Set<string>();
    const nodes = diagram.nodes.filter((node) => !seen.has(node.id) && seen.add(node.id));
    const edges = diagram.edges.filter((edge) => seen.has(edge.from) && seen.has(edge.to) && edge.from !== edge.to);
    return nodes.length >= 2 && edges.length >= 1 ? [{ ...diagram, nodes, edges }] : [];
  });
  const charts = input.charts.flatMap((chart) => {
    const series = chart.series
      .map((item) => ({
        ...item,
        values: chart.labels.map((_, index) => {
          const value = item.values[index];
          return typeof value === 'number' && Number.isFinite(value) ? value : 0;
        }),
      }))
      .filter((item) => item.values.some((value) => value !== 0));
    return series.length ? [{ ...chart, series }] : [];
  });
  const tables = input.tables.map((table) => ({
    ...table,
    rows: table.rows.map((row) => table.columns.map((_, index) => cell(row[index] ?? ''))),
  }));
  const unique = <T extends { id: string }>(items: T[]) => {
    const used = new Set<string>();
    return items.map((item) => {
      let id = item.id;
      for (let counter = 2; used.has(id); counter += 1) id = `${item.id.slice(0, 36)}-${counter}`;
      used.add(id);
      return { ...item, id };
    });
  };
  return {
    diagrams: unique(diagrams),
    mockups: unique(input.mockups),
    charts: unique(charts),
    tables: unique(tables),
  };
}
