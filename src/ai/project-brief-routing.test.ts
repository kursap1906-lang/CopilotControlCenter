import assert from 'node:assert/strict';
import test, { afterEach } from 'node:test';
import {
  advancedAnalysisModel, analysisModel, economyAnalysisModel, premiumAnalysisModel,
} from './models.ts';
import { markModelUnavailable, resetUnavailableModels } from './model-router.ts';
import {
  constrainVisualsToProfile, heuristicChapterComplexity, heuristicTriage, normalizeTriage, parseStoredTriage,
  projectBriefChapterContextInstructions, projectBriefContextInstructions, projectBriefSpecificationRoute,
  projectBriefStoredTriageSchema,
  projectBriefTriageJsonSchema, projectBriefTriageRequest, projectBriefTriageSchema, reviewRoute, stageComplexity,
  stageRoute, triageMatchesPlan, typicalStageModels,
  type ProjectBriefTriage, type RoutingPlan, type RoutingSection, type RoutingSurvey,
} from './project-brief-routing.ts';
import {
  projectBriefVisualsSchema, projectBriefVisualsSchemaForCounts,
} from './project-brief-visual-schemas.ts';

afterEach(() => resetUnavailableModels());

const survey = (overrides: Partial<RoutingSurvey> = {}): RoutingSurvey => ({
  projectType: 'web_app',
  applicationType: null,
  customProjectType: '',
  platforms: ['web'],
  customPlatforms: '',
  audience: 'Gracze strategii przeglądarkowych',
  objective: 'Zbudować grę ekonomiczną',
  shortDescription: 'Gra przeglądarkowa o rozwoju miasta.',
  designDirection: 'Nowoczesny interfejs',
  keyFeatures: ['Budowa budynków'],
  specialistDetails: {},
  ...overrides,
});

const section = (id: string, scope = 'Krótki zakres modułu.', dependencies: string[] = []): RoutingSection => ({
  id, name: `Moduł ${id}`, scope, dependencies,
});
const visualCounts = (overrides: Partial<{
  diagrams: number; mockups: number; charts: number; tables: number;
}> = {}) => ({ diagrams: 0, mockups: 0, charts: 0, tables: 0, ...overrides });

const plan = (sections: RoutingSection[] = [section('login'), section('ratusz'), section('ekonomia')]): RoutingPlan => ({
  summary: 'Opis projektu', designSystem: 'System projektowy', sections,
});

test('the triage response schema is strict enough for OpenAI structured outputs', () => {
  const visit = (node: unknown, path: string): void => {
    if (!node || typeof node !== 'object') return;
    const schema = node as Record<string, unknown>;
    if (schema.type === 'object') {
      const properties = Object.keys((schema.properties ?? {}) as Record<string, unknown>);
      assert.equal(schema.additionalProperties, false, `${path} must forbid extra properties`);
      assert.deepEqual([...(schema.required as string[] ?? [])].sort(), [...properties].sort(), `${path} must require every property`);
    }
    for (const [key, value] of Object.entries(schema)) {
      if (Array.isArray(value)) value.forEach((item, index) => visit(item, `${path}.${key}[${index}]`));
      else visit(value, `${path}.${key}`);
    }
  };
  visit(projectBriefTriageJsonSchema, 'triage');
  assert.equal(projectBriefTriageSchema.safeParse({
    skin: 'parchment', devices: ['browser'], chapters: [{
      id: 'login', complexity: 2, tableHints: [], visualCounts: visualCounts(),
    }],
  }).success, true);
  assert.equal(projectBriefTriageSchema.safeParse({
    skin: 'wooden', devices: ['browser'], chapters: [{
      id: 'login', complexity: 2, tableHints: [], visualCounts: visualCounts(),
    }],
  }).success, false);
  assert.equal(projectBriefTriageSchema.safeParse({
    skin: 'clean', devices: ['browser'], chapters: [{
      id: 'login', complexity: 7, tableHints: [], visualCounts: visualCounts(),
    }],
  }).success, false);
});

test('without a paid assessment the profile and chapter complexity come from local rules', () => {
  const medieval = heuristicTriage(survey({
    designDirection: 'Średniowieczne królestwo, rycerze i zamki', shortDescription: 'Gra o średniowiecznym królestwie.',
  }), plan());
  assert.equal(medieval.source, 'heuristic');
  assert.equal(medieval.profile.skin, 'parchment');
  assert.deepEqual(medieval.profile.devices, ['browser']);
  assert.equal(heuristicTriage(survey(), plan()).profile.skin, 'clean');

  const long = 'Szczegółowy opis systemu, jego reguł, zależności oraz danych. '.repeat(12);
  const triage = heuristicTriage(survey(), plan([section('prosty'), section('zlozony', long, ['a', 'b', 'c'])]));
  assert.equal(triage.chapters[0]!.complexity, 1);
  assert.ok(triage.chapters[1]!.complexity >= 4);
  assert.ok(heuristicChapterComplexity(section('x', long, ['a'])) <= 5);
  assert.deepEqual(triage.chapters.map((chapter) => chapter.tableHints), [[], []]);
});

test('the assessment may choose the style and complexity but not the devices of a project', () => {
  const sections = plan();
  const response = projectBriefTriageSchema.parse({
    skin: 'dark_fantasy',
    devices: ['phone', 'tv'],
    chapters: [
      { id: 'login', complexity: 1, tableHints: [], visualCounts: visualCounts({ mockups: 2 }) },
      {
        id: 'ratusz', complexity: 5,
        tableHints: ['Budynki: nazwa, koszt, wymagania, czas budowy'],
        visualCounts: visualCounts({ diagrams: 2, tables: 3 }),
      },
      { id: 'obcy-rozdzial', complexity: 5, tableHints: [], visualCounts: visualCounts() },
    ],
  });
  const normalized = normalizeTriage(response, survey({ designDirection: 'Nowoczesny interfejs' }), sections);
  assert.equal(normalized.source, 'ai');
  assert.equal(normalized.profile.skin, 'dark_fantasy');
  assert.deepEqual(normalized.profile.devices, ['browser']);
  assert.deepEqual(normalized.chapters.map((chapter) => [chapter.id, chapter.complexity]), [
    ['login', 1], ['ratusz', 5], ['ekonomia', 1],
  ]);
  assert.deepEqual(normalized.chapters[1]!.tableHints, ['Budynki: nazwa, koszt, wymagania, czas budowy']);
  assert.deepEqual(normalized.chapters[1]!.visualCounts, visualCounts({ diagrams: 2, tables: 3 }));

  const custom = normalizeTriage(response, survey({ platforms: ['web', 'other'], customPlatforms: 'Tizen' }), sections);
  assert.deepEqual(custom.profile.devices, ['browser', 'phone', 'tv']);
});

test('triage preserves all planned chapters and table hints without fixed count limits', () => {
  const sections = Array.from({ length: 50 }, (_, index) => section(`module-${index}`));
  const request = projectBriefTriageRequest({
    projectName: 'Projekt', projectTypeLabel: 'Aplikacja', platformNames: ['browser'],
    survey: survey(), plan: plan(sections),
  });
  assert.equal(request.outputTokenLimit, 5400);
  assert.equal(request.estimatedOutputTokens, 5400);
  const assessed = projectBriefTriageSchema.parse({
    skin: 'clean', devices: ['browser'],
    chapters: sections.map((item) => ({
      id: item.id, complexity: 3, tableHints: Array.from({ length: 5 }, (_, index) => `Tabela ${index + 1} dla ${item.name}`),
      visualCounts: visualCounts({ tables: 5 }),
    })),
  });
  const normalized = normalizeTriage(assessed, survey(), plan(sections));
  assert.equal(normalized.chapters.length, 50);
  assert.equal(normalized.chapters[49]!.tableHints.length, 5);
  assert.deepEqual(normalized.chapters[49]!.visualCounts, visualCounts({ tables: 5 }));
});

test('visual output schema requires the exact planned count for every visual type', () => {
  const noVisuals = { diagrams: [], mockups: [], charts: [], tables: [] };
  assert.equal(projectBriefVisualsSchemaForCounts(visualCounts()).safeParse(noVisuals).success, true);
  assert.equal(
    projectBriefVisualsSchemaForCounts(visualCounts({ diagrams: 1 })).safeParse(noVisuals).success,
    false,
  );
  const table = (id: string) => ({
    id,
    title: `Tabela ${id}`,
    caption: 'Zestawienie przykładowych danych dla rozdziału.',
    columns: ['Nazwa', 'Wartość'],
    rows: [['Element', 'Dane'], ['Drugi', 'Dane']],
  });
  const fiveTables = Array.from({ length: 5 }, (_, index) => table(`table-${index}`));
  const fiveTableSchema = projectBriefVisualsSchemaForCounts(visualCounts({ tables: 5 }));
  assert.equal(fiveTableSchema.safeParse({ ...noVisuals, tables: fiveTables }).success, true);
  assert.equal(fiveTableSchema.safeParse({ ...noVisuals, tables: fiveTables.slice(0, 4) }).success, false);
});

test('a stored assessment is reused only for the same chapters and is schema-checked', () => {
  const triage = heuristicTriage(survey(), plan());
  assert.equal(triageMatchesPlan(triage, plan()), true);
  assert.equal(triageMatchesPlan(triage, plan([section('login'), section('ratusz')])), false);
  assert.equal(triageMatchesPlan(triage, plan([section('login'), section('inny'), section('ekonomia')])), false);
  assert.equal(projectBriefStoredTriageSchema.safeParse(JSON.parse(JSON.stringify(triage))).success, true);
  assert.equal(projectBriefStoredTriageSchema.safeParse({ ...triage, extra: true }).success, false);
  assert.equal(projectBriefStoredTriageSchema.safeParse({ ...triage, profile: { skin: 'clean', devices: [] } }).success, false);
});

test('a saved assessment is restored for the approved plan and ignored for anything else', () => {
  const stored = JSON.parse(JSON.stringify(heuristicTriage(survey(), plan()))) as ProjectBriefTriage;
  assert.deepEqual(parseStoredTriage(stored, plan()), stored);
  const legacyStored = {
    ...stored,
    chapters: stored.chapters.map(({ visualCounts: _visualCounts, ...chapter }) => chapter),
  };
  const preservedVisuals = new Map([['login', visualCounts({ mockups: 2 })]]);
  assert.deepEqual(
    parseStoredTriage(legacyStored, plan(), preservedVisuals)?.chapters[0]?.visualCounts,
    visualCounts({ mockups: 2 }),
  );
  assert.equal(parseStoredTriage(stored, plan([section('login'), section('ratusz')])), null);
  assert.equal(parseStoredTriage({ ...stored, extra: true }, plan()), null);
  assert.equal(parseStoredTriage(null, plan()), null);
  assert.equal(parseStoredTriage('triage', plan()), null);
});

test('the specification model is derived from the survey and the mode alone', () => {
  assert.equal(projectBriefSpecificationRoute(survey(), 'basic').model, analysisModel);
  assert.equal(projectBriefSpecificationRoute(survey(), 'extended').model, advancedAnalysisModel);
  const huge = survey({ shortDescription: 'Bardzo długi opis. '.repeat(3_000) });
  assert.equal(projectBriefSpecificationRoute(huge, 'complete').model, premiumAnalysisModel);
  // Availability is handled by the worker's fallback, so a rejected model must not change the reservation.
  markModelUnavailable(advancedAnalysisModel);
  markModelUnavailable(premiumAnalysisModel);
  assert.equal(projectBriefSpecificationRoute(survey(), 'extended').model, advancedAnalysisModel);
  assert.equal(projectBriefSpecificationRoute(huge, 'complete').model, premiumAnalysisModel);
});

const triageOf = (complexities: Record<string, number>, hints: Record<string, string[]> = {}): ProjectBriefTriage => ({
  source: 'ai',
  profile: { skin: 'clean', devices: ['browser'] },
  chapters: Object.entries(complexities).map(([id, complexity]) => ({
    id, complexity: complexity as 1 | 2 | 3 | 4 | 5, tableHints: hints[id] ?? [], visualCounts: visualCounts(),
  })),
});

test('every chapter, repair and visuals request is routed by the complexity of its chapter', () => {
  const triage = triageOf({ prosty: 1, typowy: 3, trudny: 5, tabelaryczny: 3 }, { tabelaryczny: ['Budynki: koszt, czas'] });
  assert.equal(stageRoute('chapter', triage, 'prosty').model, economyAnalysisModel);
  assert.equal(stageRoute('chapter', triage, 'typowy').model, advancedAnalysisModel);
  assert.equal(stageRoute('chapter', triage, 'trudny').model, premiumAnalysisModel);
  assert.equal(stageRoute('chapter', triage, 'prosty', { escalate: 1 }).model, analysisModel);
  assert.equal(stageRoute('repair', triage, 'prosty').model, analysisModel);
  // A chapter with mandatory data tables is harder for the visuals stage than its text.
  assert.equal(stageComplexity('chapter', triage, 'tabelaryczny'), 3);
  assert.equal(stageComplexity('visuals', triage, 'tabelaryczny'), 4);
  assert.equal(stageComplexity('visuals', triage, 'typowy'), 3);
  // A chapter unknown to the assessment is treated as a typical one.
  assert.equal(stageComplexity('chapter', triage, 'nieznany'), 3);
  markModelUnavailable(premiumAnalysisModel);
  assert.equal(stageRoute('chapter', triage, 'trudny').model, advancedAnalysisModel);
  assert.equal(stageRoute('chapter', triage, 'trudny', { nominalOnly: true }).model, premiumAnalysisModel);
});

test('reviews follow both the average and the hardest chapter', () => {
  assert.equal(reviewRoute(triageOf({ a: 1, b: 1, c: 1 })).model, analysisModel);
  // (average 2.33 + hardest 5) / 2 rounds to 4.
  assert.equal(reviewRoute(triageOf({ a: 1, b: 1, c: 5 })).complexity, 4);
  assert.equal(reviewRoute(triageOf({ a: 5, b: 5, c: 5 })).model, advancedAnalysisModel);
  assert.equal(reviewRoute(triageOf({ a: 2 }), { escalate: 1 }).model, advancedAnalysisModel);
  assert.deepEqual(typicalStageModels(), {
    triage: economyAnalysisModel, chapter: advancedAnalysisModel, review: analysisModel, visuals: advancedAnalysisModel,
  });
});

test('the triage request is the cheapest possible call and carries no tools', () => {
  const request = projectBriefTriageRequest({
    projectName: 'Gra', projectTypeLabel: 'Gra', platformNames: ['Przeglądarka / Web'], survey: survey(), plan: plan(),
  });
  assert.equal(request.model, economyAnalysisModel);
  assert.equal(request.text.format.name, 'project_brief_triage');
  assert.equal(request.tools, undefined);
  assert.deepEqual(request.reasoning, { effort: 'low' });
  assert.equal(request.outputTokenLimit, 3000);
  assert.equal(request.estimatedOutputTokens, 400 + 100 * 3);
  const sent = JSON.parse(String((request.input[0]!.content[0] as { text: string }).text)) as { modules: { id: string }[] };
  assert.deepEqual(sent.modules.map((module) => module.id), ['login', 'ratusz', 'ekonomia']);
  assert.match(request.instructions, /średniowiecz/);
  assert.match(request.instructions, /nigdy phone/);
});

test('prompt rules tie every reference to the platforms and the world of the project', () => {
  const single = projectBriefContextInstructions({ skin: 'parchment', devices: ['browser'] }, ['Przeglądarka / Web']).join('\n');
  assert.match(single, /Przeglądarka \/ Web/);
  assert.match(single, /spośród: browser/);
  assert.match(single, /jednej platformie/);
  assert.match(single, /średniowieczn/);
  const multi = projectBriefContextInstructions({ skin: 'clean', devices: ['browser', 'phone', 'desktop'] }, ['Web', 'iOS', 'Windows']).join('\n');
  assert.match(multi, /spośród: browser, phone, desktop/);
  assert.match(multi, /kilku platformach/);
  assert.match(multi, /każde z tych urządzeń wystąpiło co najmniej raz/);
});

test('chapter prose rules keep the interface on the project platforms, in its tone and with concrete data', () => {
  const browser = projectBriefChapterContextInstructions(
    { skin: 'parchment', devices: ['browser'] }, ['Przeglądarka / Web'], [],
  ).join('\n');
  assert.match(browser, /Przeglądarka \/ Web/);
  assert.match(browser, /nie gesty telefonu/);
  assert.match(browser, /średniowiecz/i);
  assert.match(browser, /budynki/);
  assert.match(browser, /czas/);
  assert.doesNotMatch(browser, /zostaną zestawione w tabelach/);
  const withTables = projectBriefChapterContextInstructions(
    { skin: 'clean', devices: ['browser'] }, ['Web'], ['Budynki: nazwa, koszt, czas budowy', 'Jednostki: nazwa, siła'],
  ).join('\n');
  assert.match(withTables, /zostaną zestawione w tabelach: Budynki: nazwa, koszt, czas budowy; Jednostki: nazwa, siła/);
});

const visualsWith = (devices: string[]) => projectBriefVisualsSchema.parse({
  diagrams: [],
  charts: [],
  tables: [],
  mockups: devices.map((device, index) => ({
    id: `ekran-${index}`,
    title: `Ekran ${index}`,
    caption: 'Ekran logowania do gry w klimacie projektu.',
    device,
    screenTitle: 'Logowanie',
    elements: [
      { type: 'heading', label: 'Wejdź do królestwa', value: '', items: [], variant: '' },
      { type: 'button', label: 'Wejdź', value: '', items: [], variant: 'primary' },
    ],
  })),
});

test('mockups are kept on devices the project really runs on', () => {
  const constrained = constrainVisualsToProfile(
    visualsWith(['phone', 'browser', 'tablet']), { skin: 'parchment', devices: ['browser'] },
  );
  assert.deepEqual(constrained.mockups.map((mockup) => mockup.device), ['browser', 'browser', 'browser']);
  const multi = constrainVisualsToProfile(
    visualsWith(['phone', 'browser']), { skin: 'clean', devices: ['browser', 'phone'] },
  );
  assert.deepEqual(multi.mockups.map((mockup) => mockup.device), ['phone', 'browser']);
});
