import assert from 'node:assert/strict';
import test from 'node:test';
import {
  applyTextOverrides,
  createLayoutResolver,
  emptyProjectBriefLayout,
  foldLayoutIntoDocument,
  isEmptyProjectBriefLayout,
  mergeTextStyle,
  normalizeProjectBriefLayout,
  parseDocumentPath,
  projectBriefInsertSchema,
  projectBriefLayoutLimits,
  projectBriefLayoutSchema,
  projectBriefStyleOverrideSchema,
  readDocumentText,
  rebaseLayoutAfterDocumentChange,
} from './project-brief-edits.ts';
import type { BriefDocumentShape, ProjectBriefInsert, ProjectBriefLayout } from './project-brief-edits.ts';
import type { TextStyle } from './project-brief-theme.ts';

type Schema = { safeParse(value: unknown): { success: boolean } };
const accepts = (schema: Schema, value: unknown): boolean => schema.safeParse(value).success;

function layoutOf(parts: Partial<ProjectBriefLayout>): ProjectBriefLayout {
  return { ...emptyProjectBriefLayout(), ...parts };
}

function insertOf(id: string, after: string, extra: Partial<ProjectBriefInsert> = {}): ProjectBriefInsert {
  return { id, after, kind: 'paragraph', text: `Tekst ${id}`, ...extra };
}

// Inputs are frozen so that any accidental mutation throws (ES modules are strict).
function deepFreeze<T>(value: T): T {
  if (value !== null && typeof value === 'object' && !Object.isFrozen(value)) {
    Object.freeze(value);
    for (const child of Object.values(value)) deepFreeze(child);
  }
  return value;
}

const baseStyle: TextStyle = { font: 'sans', size: 10, bold: false, italic: false, color: '#334155', align: 'justify' };

type FixtureDocument = BriefDocumentShape & { projectName: string; extra: { keep: string[] } };

function documentFixture(): FixtureDocument {
  return {
    projectName: 'Panel logistyczny',
    extra: { keep: ['x', 'y'] },
    summary: 'Streszczenie całego projektu.',
    designSystem: 'Paleta #0f172a oraz #2563eb, font Inter.',
    sections: [
      {
        name: 'Rozdział A',
        purpose: 'Cel rozdziału A',
        userExperience: 'Doświadczenie użytkownika A',
        interfaceDescription: 'Opis interfejsu A',
        components: [
          { name: 'Komponent A0', description: 'Opis komponentu A0' },
          { name: 'Komponent A1', description: 'Opis komponentu A1' },
        ],
        steps: [
          { title: 'Krok A0', details: 'Szczegóły kroku A0' },
          { title: 'Krok A1', details: 'Szczegóły kroku A1' },
        ],
        risks: ['Ryzyko A0', 'Ryzyko A1'],
        tests: ['Test A0', 'Test A1'],
      },
      {
        name: 'Rozdział B',
        purpose: 'Cel rozdziału B',
        userExperience: 'Doświadczenie użytkownika B',
        interfaceDescription: 'Opis interfejsu B',
        components: [{ name: 'Komponent B0', description: 'Opis komponentu B0' }],
        steps: [{ title: 'Krok B0', details: 'Szczegóły kroku B0' }],
        risks: ['Ryzyko B0'],
        tests: ['Test B0'],
      },
    ],
  };
}

// ---- schemas ----------------------------------------------------------------------------------------

test('layout schema: an empty object parses to the empty layout', () => {
  const parsed = projectBriefLayoutSchema.parse({});
  assert.deepEqual(parsed, { text: {}, style: {}, hidden: [], inserts: [] });
  assert.deepEqual(parsed, emptyProjectBriefLayout());
  assert.ok(isEmptyProjectBriefLayout(parsed));
});

test('hyperlinks accept web URLs and explicit removal, rejecting non-web schemes', () => {
  for (const link of ['https://example.test/guide?q=map#orders', 'http://example.test', '']) {
    const style = projectBriefStyleOverrideSchema.parse({ link, underline: true });
    assert.deepEqual(normalizeProjectBriefLayout(layoutOf({ style: { summary: style } })).style.summary, style);
    assert.equal(mergeTextStyle({ ...baseStyle, link: 'https://old.test', underline: true }, {
      link, underline: false,
    }).link, link);
  }
  for (const link of ['javascript:alert(1)', 'data:text/html,test', 'file:///tmp/test', '/guide', 'not a URL']) {
    assert.equal(accepts(projectBriefStyleOverrideSchema, { link }), false, link);
  }
});

test('layout schema: unknown keys are rejected on every level', () => {
  assert.equal(accepts(projectBriefLayoutSchema, { extra: 1 }), false);
  assert.equal(accepts(projectBriefLayoutSchema, { style: { a: { unknownStyle: true } } }), false);
  assert.equal(accepts(projectBriefStyleOverrideSchema, { unknownStyle: true }), false);
  assert.equal(accepts(projectBriefInsertSchema, { ...insertOf('ins-abcdefgh', 'summary'), extra: 1 }), false);
  assert.equal(accepts(projectBriefLayoutSchema, { inserts: [{ ...insertOf('ins-abcdefgh', 'summary'), extra: 1 }] }), false);
  assert.equal(accepts(projectBriefLayoutSchema, { text: null }), false);
});

test('layout schema: the documented limits are exposed unchanged', () => {
  assert.deepEqual({ ...projectBriefLayoutLimits }, {
    textOverrides: 400,
    textLength: 6000,
    styleOverrides: 800,
    hidden: 400,
    inserts: 200,
  });
});

test('block ids accept the documented alphabet and length only', () => {
  const valid = ['a', 'summary', 'sections.0.name', 'visual.artwork.2.caption', 'a:b-c_d.e', 'X'.repeat(160)];
  const invalid = ['', 'x'.repeat(161), 'with space', 'a/b', 'zażółć', 'new\nline', 'trailing\n', 'a,b', '#a'];
  for (const id of valid) {
    assert.ok(accepts(projectBriefLayoutSchema, { hidden: [id] }), `hidden: ${id}`);
    assert.ok(accepts(projectBriefLayoutSchema, { text: { [id]: 'x' } }), `text: ${id}`);
    assert.ok(accepts(projectBriefLayoutSchema, { style: { [id]: { bold: true } } }), `style: ${id}`);
    assert.ok(accepts(projectBriefInsertSchema, insertOf('ins-abcdefgh', id)), `after: ${id}`);
  }
  for (const id of invalid) {
    assert.equal(accepts(projectBriefLayoutSchema, { hidden: [id] }), false, `hidden: ${JSON.stringify(id)}`);
    assert.equal(accepts(projectBriefLayoutSchema, { text: { [id]: 'x' } }), false, `text: ${JSON.stringify(id)}`);
    assert.equal(accepts(projectBriefLayoutSchema, { style: { [id]: { bold: true } } }), false, `style: ${JSON.stringify(id)}`);
    assert.equal(accepts(projectBriefInsertSchema, insertOf('ins-abcdefgh', id)), false, `after: ${JSON.stringify(id)}`);
  }
});

test('style override: size must be a finite number within 6..72', () => {
  const size = (value: unknown) => accepts(projectBriefStyleOverrideSchema, { size: value });
  assert.ok(size(6));
  assert.ok(size(10.5));
  assert.ok(size(72));
  for (const value of [5.99, 72.01, 0, -10, Number.NaN, Number.POSITIVE_INFINITY, Number.NEGATIVE_INFINITY, '10', null]) {
    assert.equal(size(value), false, `size ${String(value)}`);
  }
});

test('style override: colour must be a 6-digit #RRGGBB value', () => {
  const color = (value: unknown) => accepts(projectBriefStyleOverrideSchema, { color: value });
  assert.ok(color('#112233'));
  assert.ok(color('#abCDef'));
  for (const value of ['#123', '112233', '#12345g', '#1234567', '#11223344', 'red', '', 0x112233]) {
    assert.equal(color(value), false, `colour ${String(value)}`);
  }
});

test('style override: enums and flags are validated and everything is optional', () => {
  assert.ok(accepts(projectBriefStyleOverrideSchema, {}));
  for (const font of ['sans', 'serif', 'mono']) assert.ok(accepts(projectBriefStyleOverrideSchema, { font }), font);
  for (const align of ['left', 'center', 'right', 'justify']) assert.ok(accepts(projectBriefStyleOverrideSchema, { align }), align);
  assert.equal(accepts(projectBriefStyleOverrideSchema, { font: 'comic' }), false);
  assert.equal(accepts(projectBriefStyleOverrideSchema, { align: 'start' }), false);
  assert.equal(accepts(projectBriefStyleOverrideSchema, { bold: 'true' }), false);
  assert.equal(accepts(projectBriefStyleOverrideSchema, { italic: 1 }), false);
  assert.ok(accepts(projectBriefStyleOverrideSchema, { font: 'mono', size: 12, bold: true, italic: true, color: '#000000', align: 'right' }));
});

test('insert schema: ids need the ins- prefix and 8..64 characters of [A-Za-z0-9-]', () => {
  const withId = (id: string) => accepts(projectBriefInsertSchema, insertOf(id, 'summary'));
  assert.ok(withId(`ins-${'a'.repeat(8)}`));
  assert.ok(withId(`ins-${'a'.repeat(64)}`));
  assert.ok(withId('ins-3f2c9a1e-7b64-4d0a-8c11-aa55bb66cc77'));
  assert.equal(withId(`ins-${'a'.repeat(7)}`), false);
  assert.equal(withId(`ins-${'a'.repeat(65)}`), false);
  assert.equal(withId('ins-abcdefg_'), false);
  assert.equal(withId('ins-abcdefg.'), false);
  assert.equal(withId('abcdefghij'), false);
  assert.equal(withId('INS-abcdefgh'), false);
});

test('insert schema: kinds are restricted, text is required and capped at 4000 characters', () => {
  const kind = (value: string) => accepts(projectBriefInsertSchema, insertOf('ins-abcdefgh', 'summary', { kind: value as 'paragraph' }));
  for (const value of ['paragraph', 'heading', 'bullet', 'pagebreak']) assert.ok(kind(value), value);
  assert.equal(kind('image'), false);
  assert.equal(kind('Paragraph'), false);
  const base = insertOf('ins-abcdefgh', 'summary');
  assert.ok(accepts(projectBriefInsertSchema, { ...base, text: 'x'.repeat(4000) }));
  assert.equal(accepts(projectBriefInsertSchema, { ...base, text: 'x'.repeat(4001) }), false);
  assert.ok(accepts(projectBriefInsertSchema, { ...base, kind: 'pagebreak', text: '' }));
  const { text: _omitted, ...withoutText } = base;
  assert.equal(accepts(projectBriefInsertSchema, withoutText), false);
  assert.ok(accepts(projectBriefInsertSchema, { ...base, style: { bold: true, color: '#ff0000' } }));
  assert.equal(accepts(projectBriefInsertSchema, { ...base, style: { color: 'red' } }), false);
});

test('layout schema: entry-count and text-length limits hold at the boundary', () => {
  const ids = (count: number) => Array.from({ length: count }, (_, index) => `block${index}`);
  const texts = (count: number) => Object.fromEntries(ids(count).map((id) => [id, 'x']));
  const styles = (count: number) => Object.fromEntries(ids(count).map((id) => [id, { bold: true }]));
  const inserts = (count: number) => Array.from({ length: count }, (_, index) => (
    insertOf(`ins-${String(index).padStart(8, '0')}`, 'summary')
  ));
  const { textOverrides, styleOverrides, hidden, inserts: insertLimit, textLength } = projectBriefLayoutLimits;

  assert.ok(accepts(projectBriefLayoutSchema, { text: texts(textOverrides) }));
  assert.equal(accepts(projectBriefLayoutSchema, { text: texts(textOverrides + 1) }), false);
  assert.ok(accepts(projectBriefLayoutSchema, { style: styles(styleOverrides) }));
  assert.equal(accepts(projectBriefLayoutSchema, { style: styles(styleOverrides + 1) }), false);
  assert.ok(accepts(projectBriefLayoutSchema, { hidden: ids(hidden) }));
  assert.equal(accepts(projectBriefLayoutSchema, { hidden: ids(hidden + 1) }), false);
  assert.ok(accepts(projectBriefLayoutSchema, { inserts: inserts(insertLimit) }));
  assert.equal(accepts(projectBriefLayoutSchema, { inserts: inserts(insertLimit + 1) }), false);

  assert.ok(accepts(projectBriefLayoutSchema, { text: { a: 'x'.repeat(textLength) } }));
  assert.equal(accepts(projectBriefLayoutSchema, { text: { a: 'x'.repeat(textLength + 1) } }), false);
  assert.ok(accepts(projectBriefLayoutSchema, { text: { a: '' } }), 'an empty override is legal on the wire (it means "removed")');
});

test('layout schema: duplicated hidden ids and duplicated insert ids are tolerated by the schema', () => {
  assert.ok(accepts(projectBriefLayoutSchema, { hidden: ['a', 'a'] }));
  const duplicate = insertOf('ins-abcdefgh', 'summary');
  assert.ok(accepts(projectBriefLayoutSchema, { inserts: [duplicate, duplicate] }));
});

test('layout schema: prototype keys never become own entries', () => {
  const parsed = projectBriefLayoutSchema.parse(JSON.parse('{"style":{"__proto__":{"bold":true}},"text":{"__proto__":"x","a":"b"}}'));
  assert.deepEqual(Object.keys(parsed.style), []);
  assert.deepEqual(Object.keys(parsed.text), ['a']);
  assert.equal(({} as { bold?: boolean }).bold, undefined);
});

// ---- normalisation ----------------------------------------------------------------------------------

test('normalize: null and undefined give a fresh empty layout every time', () => {
  const first = normalizeProjectBriefLayout(null);
  const mutable: ProjectBriefLayout = first;
  const second = normalizeProjectBriefLayout(undefined);
  assert.deepEqual(first, { text: {}, style: {}, hidden: [], inserts: [] });
  assert.deepEqual(second, first);
  mutable.hidden.push('x');
  mutable.text.a = 'b';
  assert.deepEqual(normalizeProjectBriefLayout(null), emptyProjectBriefLayout());
  assert.deepEqual(emptyProjectBriefLayout(), { text: {}, style: {}, hidden: [], inserts: [] });
});

test('normalize: whitespace-only text overrides become hidden blocks and non-empty text is kept verbatim', () => {
  const layout = layoutOf({
    text: { a: '   ', b: '\n\t ', c: '  keep me \n', d: '', e: 'Zażółć gęślą jaźń' },
    hidden: ['x'],
  });
  const normalized = normalizeProjectBriefLayout(layout);
  assert.deepEqual(normalized.text, { c: '  keep me \n', e: 'Zażółć gęślą jaźń' });
  assert.deepEqual(normalized.hidden, ['x', 'a', 'b', 'd']);
});

test('normalize: duplicated hidden ids collapse, also against whitespace overrides', () => {
  const normalized = normalizeProjectBriefLayout(layoutOf({ hidden: ['a', 'b', 'a', 'c', 'b'], text: { c: ' ', d: '' } }));
  assert.deepEqual(normalized.hidden, ['a', 'b', 'c', 'd']);
  assert.deepEqual(normalized.text, {});
});

test('normalize: empty style overrides are dropped and real ones are kept', () => {
  const normalized = normalizeProjectBriefLayout(layoutOf({
    style: { a: {}, b: { bold: true }, c: { bold: false }, d: { size: 12, color: '#AABBCC' } },
  }));
  assert.deepEqual(normalized.style, { b: { bold: true }, c: { bold: false }, d: { size: 12, color: '#AABBCC' } });
});

test('normalize: duplicated insert ids keep the first occurrence and the original order', () => {
  const first = insertOf('ins-aaaaaaaa', 'summary', { text: 'pierwszy' });
  const second = insertOf('ins-bbbbbbbb', 'summary', { text: 'drugi' });
  const duplicate = insertOf('ins-aaaaaaaa', 'designSystem', { text: 'duplikat' });
  const normalized = normalizeProjectBriefLayout(layoutOf({ inserts: [first, second, duplicate] }));
  assert.deepEqual(normalized.inserts.map((insert) => [insert.id, insert.after, insert.text]), [
    ['ins-aaaaaaaa', 'summary', 'pierwszy'],
    ['ins-bbbbbbbb', 'summary', 'drugi'],
  ]);
});

test('normalize: does not mutate its input, returns new containers and is idempotent', () => {
  const input = deepFreeze(layoutOf({
    text: { a: ' ', b: 'text' },
    style: { c: {}, d: { bold: true } },
    hidden: ['x', 'x'],
    inserts: [insertOf('ins-aaaaaaaa', 'b'), insertOf('ins-aaaaaaaa', 'b')],
  }));
  const once = normalizeProjectBriefLayout(input);
  assert.notEqual(once.text, input.text);
  assert.notEqual(once.style, input.style);
  assert.notEqual(once.hidden, input.hidden);
  assert.notEqual(once.inserts, input.inserts);
  assert.deepEqual(once, {
    text: { b: 'text' },
    style: { d: { bold: true } },
    hidden: ['x', 'a'],
    inserts: [insertOf('ins-aaaaaaaa', 'b')],
  });
  assert.deepEqual(normalizeProjectBriefLayout(once), once);
});

test('isEmptyProjectBriefLayout reacts to every kind of content', () => {
  assert.ok(isEmptyProjectBriefLayout(emptyProjectBriefLayout()));
  assert.equal(isEmptyProjectBriefLayout(layoutOf({ text: { a: 'x' } })), false);
  assert.equal(isEmptyProjectBriefLayout(layoutOf({ style: { a: { bold: true } } })), false);
  assert.equal(isEmptyProjectBriefLayout(layoutOf({ hidden: ['a'] })), false);
  assert.equal(isEmptyProjectBriefLayout(layoutOf({ inserts: [insertOf('ins-aaaaaaaa', 'a')] })), false);
});

// ---- styles and resolver ----------------------------------------------------------------------------

test('mergeTextStyle: without an override the base style is returned as is', () => {
  assert.equal(mergeTextStyle(baseStyle, undefined), baseStyle);
});

test('mergeTextStyle: merges only the given fields, lowercases the colour and never mutates the base', () => {
  const frozen = deepFreeze({ ...baseStyle });
  assert.deepEqual(mergeTextStyle(frozen, { size: 14, color: '#AABBCC' }), {
    font: 'sans', size: 14, bold: false, italic: false, color: '#aabbcc', align: 'justify',
  });
  assert.deepEqual(mergeTextStyle(frozen, {}), frozen);
  assert.notEqual(mergeTextStyle(frozen, {}), frozen);
  assert.deepEqual(mergeTextStyle(frozen, { font: 'mono', bold: true, italic: true, align: 'center' }), {
    font: 'mono', size: 10, bold: true, italic: true, color: '#334155', align: 'center',
  });
});

test('mergeTextStyle: explicit false values override a truthy base', () => {
  const bold: TextStyle = { ...baseStyle, bold: true, italic: true };
  assert.deepEqual(mergeTextStyle(bold, { bold: false, italic: false }), { ...baseStyle, bold: false, italic: false });
});

test('layout resolver: text, style and hidden lookups fall back to the base values', () => {
  const resolver = createLayoutResolver(layoutOf({
    text: { a: 'Nowy tekst', blank: '   ' },
    style: { a: { bold: true, color: '#FF0000' }, empty: {} },
    hidden: ['h'],
  }));
  assert.equal(resolver.text('a', 'stary'), 'Nowy tekst');
  assert.equal(resolver.text('b', 'stary'), 'stary');
  assert.equal(resolver.text('blank', 'stary'), 'stary', 'a blank override is not text, it is a removal');
  assert.equal(resolver.isHidden('h'), true);
  assert.equal(resolver.isHidden('blank'), true);
  assert.equal(resolver.isHidden('a'), false);
  assert.deepEqual(resolver.style('a', baseStyle), { ...baseStyle, bold: true, color: '#ff0000' });
  assert.equal(resolver.style('b', baseStyle), baseStyle);
  assert.equal(resolver.style('empty', baseStyle), baseStyle);
});

test('layout resolver: exposes the normalised layout and does not touch its input', () => {
  const input = deepFreeze(layoutOf({ text: { a: ' ' }, hidden: ['a', 'a'] }));
  const resolver = createLayoutResolver(input);
  assert.deepEqual(resolver.layout, { text: {}, style: {}, hidden: ['a'], inserts: [] });
  assert.deepEqual(input.hidden, ['a', 'a']);
});

test('layout resolver: null and undefined layouts resolve to no-ops', () => {
  for (const layout of [null, undefined]) {
    const resolver = createLayoutResolver(layout);
    assert.equal(resolver.text('a', 'base'), 'base');
    assert.equal(resolver.style('a', baseStyle), baseStyle);
    assert.equal(resolver.isHidden('a'), false);
    assert.deepEqual(resolver.insertsAfter('a'), []);
    assert.equal(resolver.consumedInsertIds.size, 0);
  }
});

test('layout resolver: insertsAfter returns the inserts in order and records the consumed ids', () => {
  const one = insertOf('ins-11111111', 'a');
  const two = insertOf('ins-22222222', 'b');
  const three = insertOf('ins-33333333', 'a', { kind: 'heading' });
  const resolver = createLayoutResolver(layoutOf({ inserts: [one, two, three] }));
  assert.deepEqual(resolver.insertsAfter('unknown'), []);
  assert.equal(resolver.consumedInsertIds.size, 0);
  assert.deepEqual(resolver.insertsAfter('a').map((insert) => insert.id), ['ins-11111111', 'ins-33333333']);
  assert.deepEqual([...resolver.consumedInsertIds], ['ins-11111111', 'ins-33333333']);
  assert.deepEqual(resolver.insertsAfter('b').map((insert) => insert.id), ['ins-22222222']);
  assert.deepEqual([...resolver.consumedInsertIds].sort(), ['ins-11111111', 'ins-22222222', 'ins-33333333']);
});

test('layout resolver: ids that exist on every object are not treated as overrides', () => {
  const resolver = createLayoutResolver(layoutOf({ text: { own: 'Nowy' }, style: { own: { bold: true } } }));
  for (const id of ['constructor', 'toString', 'hasOwnProperty', '__proto__', 'valueOf']) {
    assert.equal(resolver.text(id, 'stary'), 'stary', `text(${id})`);
    assert.equal(resolver.style(id, baseStyle), baseStyle, `style(${id})`);
  }
  assert.equal(resolver.text('own', 'stary'), 'Nowy');
  assert.equal(resolver.style('own', baseStyle).bold, true);
});

test('layout resolver: an insert is handed out only once, even when it is anchored at itself', () => {
  const own = insertOf('ins-aaaaaaaa', 'ins-aaaaaaaa');
  const resolver = createLayoutResolver(layoutOf({ inserts: [own, insertOf('ins-bbbbbbbb', 'ins-aaaaaaaa')] }));
  assert.deepEqual(resolver.insertsAfter('ins-aaaaaaaa').map((insert) => insert.id), ['ins-aaaaaaaa', 'ins-bbbbbbbb']);
  assert.deepEqual(resolver.insertsAfter('ins-aaaaaaaa'), [], 'a second request finds nothing left');
  assert.deepEqual([...resolver.consumedInsertIds].sort(), ['ins-aaaaaaaa', 'ins-bbbbbbbb']);
});

// ---- document-owned paths ---------------------------------------------------------------------------

test('parseDocumentPath understands every document-owned id shape', () => {
  const cases: [string, ReturnType<typeof parseDocumentPath>][] = [
    ['summary', { kind: 'root', field: 'summary' }],
    ['designSystem', { kind: 'root', field: 'designSystem' }],
    ['sections.0.name', { kind: 'section', section: 0, field: 'name' }],
    ['sections.12.purpose', { kind: 'section', section: 12, field: 'purpose' }],
    ['sections.3.userExperience', { kind: 'section', section: 3, field: 'userExperience' }],
    ['sections.999.interfaceDescription', { kind: 'section', section: 999, field: 'interfaceDescription' }],
    ['sections.1.components.0.name', { kind: 'component', section: 1, index: 0, field: 'name' }],
    ['sections.1.components.10.description', { kind: 'component', section: 1, index: 10, field: 'description' }],
    ['sections.2.steps.3.title', { kind: 'step', section: 2, index: 3, field: 'title' }],
    ['sections.2.steps.7.details', { kind: 'step', section: 2, index: 7, field: 'details' }],
    ['sections.0.risks.4', { kind: 'list', section: 0, index: 4, list: 'risks' }],
    ['sections.9.tests.0', { kind: 'list', section: 9, index: 0, list: 'tests' }],
  ];
  for (const [id, expected] of cases) assert.deepEqual(parseDocumentPath(id), expected, id);
});

test('parseDocumentPath rejects ids that are not document-owned text', () => {
  const ids = [
    '', 'Summary', 'summary.0', 'cover.title', 'cover.tagline', 'doc.toc.title', 'doc.about.note',
    'specification.assumptions.0', 'specification.decisions.0.rationale', 'quality.findings.0',
    'visual.artwork.0', 'visual.artwork.0.description', 'artworks.0.title', 'research.intro',
    'sections', 'sections.0', 'sections.0.', 'sections.x.name', 'sections.0.unknown',
    'sections.0.name.extra', 'sections.0.h.purpose', 'sections.0.visual.map', 'sections.0.visual.map.caption',
    'sections.01.name', 'sections.1000.name', 'sections.-1.name', 'sections.0.name\n',
    'sections.0.components', 'sections.0.components.0', 'sections.0.components.0.other', 'sections.0.components.00.name',
    'sections.0.steps.0', 'sections.0.steps.0.name', 'sections.0.risks', 'sections.0.risks.01', 'sections.0.risks.x',
    'sections.0.risks.0.text', 'sections.0.tests.1000', 'sections.0.ins-aaaaaaaa',
  ];
  for (const id of ids) assert.equal(parseDocumentPath(id), undefined, JSON.stringify(id));
});

test('readDocumentText reads every supported id shape', () => {
  const doc = documentFixture();
  const expected: [string, string][] = [
    ['summary', 'Streszczenie całego projektu.'],
    ['designSystem', 'Paleta #0f172a oraz #2563eb, font Inter.'],
    ['sections.0.name', 'Rozdział A'],
    ['sections.0.purpose', 'Cel rozdziału A'],
    ['sections.0.userExperience', 'Doświadczenie użytkownika A'],
    ['sections.0.interfaceDescription', 'Opis interfejsu A'],
    ['sections.0.components.1.name', 'Komponent A1'],
    ['sections.0.components.0.description', 'Opis komponentu A0'],
    ['sections.0.steps.1.title', 'Krok A1'],
    ['sections.0.steps.0.details', 'Szczegóły kroku A0'],
    ['sections.0.risks.1', 'Ryzyko A1'],
    ['sections.0.tests.0', 'Test A0'],
    ['sections.1.name', 'Rozdział B'],
    ['sections.1.components.0.description', 'Opis komponentu B0'],
    ['sections.1.steps.0.title', 'Krok B0'],
    ['sections.1.risks.0', 'Ryzyko B0'],
    ['sections.1.tests.0', 'Test B0'],
  ];
  for (const [id, text] of expected) assert.equal(readDocumentText(doc, id), text, id);
});

test('readDocumentText returns undefined for out-of-range indexes and foreign ids', () => {
  const doc = documentFixture();
  for (const id of [
    'sections.2.name', 'sections.99.purpose', 'sections.0.components.2.name', 'sections.1.components.1.description',
    'sections.0.steps.2.title', 'sections.1.steps.1.details', 'sections.0.risks.2', 'sections.1.risks.1',
    'sections.0.tests.2', 'sections.1.tests.5', 'cover.title', 'sections.0.h.purpose', 'sections.0.name.extra', '',
  ]) {
    assert.equal(readDocumentText(doc, id), undefined, id);
  }
});

test('readDocumentText copes with empty lists and keeps empty strings distinct from missing ones', () => {
  const doc = documentFixture();
  doc.sections[1]!.components = [];
  doc.sections[1]!.risks = [];
  doc.summary = '';
  assert.equal(readDocumentText(doc, 'sections.1.components.0.name'), undefined);
  assert.equal(readDocumentText(doc, 'sections.1.risks.0'), undefined);
  assert.equal(readDocumentText(doc, 'summary'), '');
});

// ---- applyTextOverrides -----------------------------------------------------------------------------

test('applyTextOverrides: applies every document-owned id and leaves the input untouched', () => {
  const doc = deepFreeze(documentFixture());
  const layout = deepFreeze(layoutOf({
    text: {
      summary: 'Nowe streszczenie',
      designSystem: 'Nowy system #111111',
      'sections.0.name': 'Nowa nazwa A',
      'sections.0.purpose': 'Nowy cel A',
      'sections.0.userExperience': 'Nowe UX A',
      'sections.0.interfaceDescription': 'Nowy interfejs A',
      'sections.0.components.1.name': 'Nowy komponent A1',
      'sections.0.components.0.description': 'Nowy opis A0',
      'sections.1.steps.0.title': 'Nowy krok B0',
      'sections.0.steps.1.details': 'Nowe szczegóły A1',
      'sections.0.risks.0': 'Nowe ryzyko A0',
      'sections.1.tests.0': 'Nowy test B0',
    },
  }));
  const result = applyTextOverrides(doc, layout);
  assert.notEqual(result, doc);
  assert.equal(result.summary, 'Nowe streszczenie');
  assert.equal(result.designSystem, 'Nowy system #111111');
  assert.equal(result.sections[0]!.name, 'Nowa nazwa A');
  assert.equal(result.sections[0]!.purpose, 'Nowy cel A');
  assert.equal(result.sections[0]!.userExperience, 'Nowe UX A');
  assert.equal(result.sections[0]!.interfaceDescription, 'Nowy interfejs A');
  assert.equal(result.sections[0]!.components[1]!.name, 'Nowy komponent A1');
  assert.equal(result.sections[0]!.components[1]!.description, 'Opis komponentu A1');
  assert.equal(result.sections[0]!.components[0]!.description, 'Nowy opis A0');
  assert.equal(result.sections[0]!.components[0]!.name, 'Komponent A0');
  assert.equal(result.sections[1]!.steps[0]!.title, 'Nowy krok B0');
  assert.equal(result.sections[1]!.steps[0]!.details, 'Szczegóły kroku B0');
  assert.equal(result.sections[0]!.steps[1]!.details, 'Nowe szczegóły A1');
  assert.deepEqual(result.sections[0]!.risks, ['Nowe ryzyko A0', 'Ryzyko A1']);
  assert.deepEqual(result.sections[1]!.tests, ['Nowy test B0']);
  assert.deepEqual(doc, documentFixture(), 'the original document stays as it was');
});

test('applyTextOverrides: ignores foreign ids, out-of-range indexes and blank values', () => {
  const doc = documentFixture();
  const result = applyTextOverrides(doc, layoutOf({
    text: {
      'cover.title': 'Inny tytuł',
      'sections.0.h.purpose': 'Inny nagłówek',
      'visual.artwork.0.description': 'Inny opis',
      'sections.5.name': 'Brak takiego rozdziału',
      'sections.0.components.7.name': 'Brak takiego komponentu',
      'sections.0.risks.9': 'Brak takiego ryzyka',
      summary: '   ',
      designSystem: '',
      'sections.0.purpose': '\n\t',
      'sections.1.tests.0': 'Zmieniony test',
    },
  }));
  assert.deepEqual(result, { ...documentFixture(), sections: documentFixture().sections.map((section, index) => (
    index === 1 ? { ...section, tests: ['Zmieniony test'] } : section
  )) });
});

test('applyTextOverrides: returns an independent deep copy even without overrides', () => {
  const doc = documentFixture();
  const copy = applyTextOverrides(doc, emptyProjectBriefLayout());
  assert.deepEqual(copy, doc);
  assert.notEqual(copy, doc);
  assert.notEqual(copy.sections, doc.sections);
  assert.notEqual(copy.sections[0], doc.sections[0]);
  assert.notEqual(copy.sections[0]!.risks, doc.sections[0]!.risks);
  assert.notEqual(copy.extra, doc.extra);
  copy.sections[0]!.risks.push('mutacja');
  copy.extra.keep.push('z');
  assert.deepEqual(doc, documentFixture());
});

test('applyTextOverrides: keeps non-text fields of the document and does not trim override text', () => {
  const result = applyTextOverrides(documentFixture(), layoutOf({ text: { summary: '  Wcięty tekst\nz łamaniem  ' } }));
  assert.equal(result.summary, '  Wcięty tekst\nz łamaniem  ');
  assert.equal(result.projectName, 'Panel logistyczny');
  assert.deepEqual(result.extra, { keep: ['x', 'y'] });
});

// ---- foldLayoutIntoDocument -------------------------------------------------------------------------

test('fold: without document-owned text overrides nothing is folded and the layout is only normalised', () => {
  const doc = documentFixture();
  let calls = 0;
  const layout = layoutOf({
    text: { 'cover.title': 'Inny tytuł', 'sections.9.name': 'Nie istnieje', blank: ' ' },
    style: { summary: { bold: true }, empty: {} },
    hidden: ['h', 'h'],
    inserts: [insertOf('ins-aaaaaaaa', 'summary')],
  });
  const result = foldLayoutIntoDocument(doc, layout, () => { calls += 1; return true; });
  assert.deepEqual(result.folded, []);
  assert.equal(calls, 0);
  assert.deepEqual(result.document, doc);
  assert.deepEqual(result.layout, {
    text: { 'cover.title': 'Inny tytuł', 'sections.9.name': 'Nie istnieje' },
    style: { summary: { bold: true } },
    hidden: ['h', 'blank'],
    inserts: [insertOf('ins-aaaaaaaa', 'summary')],
  });
});

test('fold: a valid result moves all document-owned overrides into the document in one go', () => {
  const doc = deepFreeze(documentFixture());
  const layout = deepFreeze(layoutOf({
    text: {
      'sections.0.purpose': 'Nowy cel',
      summary: 'Nowe streszczenie',
      'cover.title': 'Tytuł okładki',
      'visual.artwork.1.description': 'Opis ilustracji',
      'sections.1.risks.0': 'Nowe ryzyko',
    },
    style: { summary: { size: 12 }, 'cover.title': { bold: false } },
    hidden: ['sections.0.risks.1'],
    inserts: [insertOf('ins-aaaaaaaa', 'sections.0.purpose', { kind: 'bullet' })],
  }));
  const seen: string[][] = [];
  const result = foldLayoutIntoDocument(doc, layout, (candidate) => {
    seen.push([candidate.summary, candidate.sections[0]!.purpose, candidate.sections[1]!.risks[0]!]);
    return true;
  });
  assert.deepEqual(seen, [['Nowe streszczenie', 'Nowy cel', 'Nowe ryzyko']], 'validated once, with everything applied');
  assert.deepEqual(result.folded, ['sections.0.purpose', 'summary', 'sections.1.risks.0']);
  assert.equal(result.document.summary, 'Nowe streszczenie');
  assert.equal(result.document.sections[0]!.purpose, 'Nowy cel');
  assert.equal(result.document.sections[1]!.risks[0], 'Nowe ryzyko');
  assert.equal(result.document.projectName, 'Panel logistyczny');
  assert.deepEqual(result.layout, {
    text: { 'cover.title': 'Tytuł okładki', 'visual.artwork.1.description': 'Opis ilustracji' },
    style: { summary: { size: 12 }, 'cover.title': { bold: false } },
    hidden: ['sections.0.risks.1'],
    inserts: [insertOf('ins-aaaaaaaa', 'sections.0.purpose', { kind: 'bullet' })],
  });
  assert.deepEqual(doc, documentFixture(), 'the input document is not modified');
});

test('fold: when the combined result is invalid every override is tried on its own', () => {
  const tooLong = 'x'.repeat(41);
  const doc = documentFixture();
  const layout = layoutOf({
    text: {
      'sections.0.purpose': tooLong,
      summary: 'Nowe streszczenie',
      'sections.1.steps.0.title': 'Nowy tytuł kroku',
      'sections.1.name': tooLong,
    },
  });
  const isValid = (candidate: FixtureDocument) => candidate.sections.every((section) => (
    section.purpose.length <= 40 && section.name.length <= 40
  ));
  const attempts: string[] = [];
  const result = foldLayoutIntoDocument(doc, layout, (candidate) => {
    attempts.push(`${candidate.summary}|${candidate.sections[0]!.purpose.length}|${candidate.sections[1]!.steps[0]!.title}`);
    return isValid(candidate);
  });
  assert.deepEqual(result.folded, ['summary', 'sections.1.steps.0.title']);
  assert.equal(result.document.summary, 'Nowe streszczenie');
  assert.equal(result.document.sections[1]!.steps[0]!.title, 'Nowy tytuł kroku');
  assert.equal(result.document.sections[0]!.purpose, 'Cel rozdziału A');
  assert.equal(result.document.sections[1]!.name, 'Rozdział B');
  assert.deepEqual(result.layout.text, { 'sections.0.purpose': tooLong, 'sections.1.name': tooLong });
  assert.equal(attempts.length, 5, 'one combined attempt followed by one attempt per override');
  assert.equal(attempts[0], 'Nowe streszczenie|41|Nowy tytuł kroku', 'the combined attempt contains all overrides');
  assert.equal(attempts[1], 'Streszczenie całego projektu.|41|Krok B0', 'single attempts start from the unmodified document');
  assert.equal(attempts[2], 'Nowe streszczenie|15|Krok B0');
  assert.equal(attempts[3], 'Nowe streszczenie|15|Nowy tytuł kroku', 'accepted overrides accumulate');
});

test('fold: when nothing validates the document content stays and every override remains in the layout', () => {
  const doc = documentFixture();
  const layout = layoutOf({ text: { summary: 'Nowe streszczenie', 'sections.0.name': 'Nowa nazwa' } });
  const result = foldLayoutIntoDocument(doc, layout, () => false);
  assert.deepEqual(result.folded, []);
  assert.deepEqual(result.document, doc);
  assert.deepEqual(result.layout.text, layout.text);
});

test('fold: whitespace-only overrides are never folded, they turn into hidden blocks', () => {
  const doc = documentFixture();
  const result = foldLayoutIntoDocument(doc, layoutOf({
    text: { summary: '  ', 'sections.0.name': 'Nowa nazwa' },
    hidden: ['sections.1.name'],
  }), () => true);
  assert.deepEqual(result.folded, ['sections.0.name']);
  assert.equal(result.document.summary, doc.summary);
  assert.equal(result.document.sections[0]!.name, 'Nowa nazwa');
  assert.deepEqual(result.layout.text, {});
  assert.deepEqual(result.layout.hidden, ['sections.1.name', 'summary']);
});

// ---- rebaseLayoutAfterDocumentChange ----------------------------------------------------------------

test('rebase: overrides of blocks whose document text changed are dropped, the others survive', () => {
  const before = documentFixture();
  const after = documentFixture();
  after.summary = 'Zmienione streszczenie';
  after.sections[0]!.purpose = 'Zmieniony cel';
  after.sections[1]!.components[0]!.name = 'Zmieniony komponent';
  const layout = deepFreeze(layoutOf({
    text: {
      summary: 'Moje streszczenie',
      'sections.0.purpose': 'Mój cel',
      'sections.0.userExperience': 'Moje UX',
      'sections.1.components.0.name': 'Mój komponent',
      'cover.title': 'Mój tytuł',
    },
    style: {
      summary: { bold: true },
      'sections.0.purpose': { italic: true },
      'sections.1.steps.0.title': { size: 14 },
      'sections.0.h.purpose': { size: 13 },
    },
    hidden: ['sections.0.purpose', 'sections.1.risks.0', 'sections.0.visual.map', 'sections.1.components.0.name'],
  }));
  const rebased = rebaseLayoutAfterDocumentChange(before, after, layout);
  assert.deepEqual(rebased.text, { 'sections.0.userExperience': 'Moje UX', 'cover.title': 'Mój tytuł' });
  assert.deepEqual(rebased.style, { 'sections.1.steps.0.title': { size: 14 }, 'sections.0.h.purpose': { size: 13 } });
  assert.deepEqual(rebased.hidden, ['sections.1.risks.0', 'sections.0.visual.map']);
});

test('rebase: entries survive when before and after are identical', () => {
  const doc = documentFixture();
  const layout = layoutOf({
    text: { summary: 'Moje streszczenie' },
    style: { 'sections.0.name': { bold: false } },
    hidden: ['sections.0.risks.1', 'doc.toc.title'],
    inserts: [insertOf('ins-aaaaaaaa', 'summary')],
  });
  assert.deepEqual(rebaseLayoutAfterDocumentChange(doc, structuredClone(doc), layout), layout);
});

test('rebase: blocks that disappeared or appeared count as changed and shifted list items are dropped', () => {
  const before = documentFixture();
  const after = documentFixture();
  after.sections[0]!.risks = ['Ryzyko A1'];
  after.sections[0]!.tests.push('Nowy test A2');
  after.sections.pop();
  const rebased = rebaseLayoutAfterDocumentChange(before, after, layoutOf({
    text: { 'sections.0.risks.0': 'Mój tekst', 'sections.0.risks.1': 'Inny tekst', 'sections.0.tests.0': 'Test zostaje' },
    style: { 'sections.1.name': { bold: true }, 'sections.0.name': { bold: true } },
    hidden: ['sections.0.tests.2', 'sections.0.tests.1', 'sections.7.name'],
  }));
  assert.deepEqual(rebased.text, { 'sections.0.tests.0': 'Test zostaje' });
  assert.deepEqual(rebased.style, { 'sections.0.name': { bold: true } });
  assert.deepEqual(rebased.hidden, ['sections.0.tests.1', 'sections.7.name'], 'an id missing from both documents is not a change');
});

test('rebase: inserts are user content and always survive untouched', () => {
  const before = documentFixture();
  const after = documentFixture();
  after.sections = [];
  const inserts = [
    insertOf('ins-aaaaaaaa', 'sections.0.purpose'),
    insertOf('ins-bbbbbbbb', 'ins-aaaaaaaa', { kind: 'pagebreak', text: '' }),
    insertOf('ins-cccccccc', 'no.such.block'),
  ];
  const rebased = rebaseLayoutAfterDocumentChange(before, after, layoutOf({ inserts }));
  assert.deepEqual(rebased.inserts, inserts);
});

test('rebase: normalises the layout first and does not mutate its inputs', () => {
  const before = deepFreeze(documentFixture());
  const after = deepFreeze(documentFixture());
  const layout = deepFreeze(layoutOf({
    text: { blank: '  ', keep: 'tekst' },
    style: { empty: {}, kept: { bold: true } },
    hidden: ['x', 'x'],
    inserts: [insertOf('ins-aaaaaaaa', 'keep'), insertOf('ins-aaaaaaaa', 'other')],
  }));
  const rebased = rebaseLayoutAfterDocumentChange(before, after, layout);
  assert.deepEqual(rebased, {
    text: { keep: 'tekst' },
    style: { kept: { bold: true } },
    hidden: ['x', 'blank'],
    inserts: [insertOf('ins-aaaaaaaa', 'keep')],
  });
});
