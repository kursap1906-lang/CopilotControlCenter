import assert from 'node:assert/strict';
import test, { after } from 'node:test';
import PDFDocument from 'pdfkit';
import { z } from 'zod';
import { visualDevices, visualSkins } from './project-brief-profile.ts';
import type { VisualSkin } from './project-brief-profile.ts';
import { chartColors, createPdfFonts } from './project-brief-theme.ts';
import { skinSpecs } from './project-brief-skins.ts';
import { mockupSchema, normalizeProjectBriefVisuals, projectBriefVisualsSchema, visualTableSchema } from './project-brief-visual-schemas.ts';
import type { ChartSpec, DiagramSpec, MockupElement, MockupSpec, ProjectBriefVisuals } from './project-brief-visual-schemas.ts';
import { renderChart, renderDiagram, renderMockup, renderMockupRow, setVisualStrictMode } from './project-brief-visuals.ts';
import type { RenderedVisual, VisualBounds, VisualRenderContext } from './project-brief-visuals.ts';

// A paint operation that fails must fail the test instead of being skipped silently.
setVisualStrictMode(true);

const measureDoc = new PDFDocument({ size: 'A4', margin: 0, bufferPages: true });
const ctx: VisualRenderContext = { doc: measureDoc, fonts: createPdfFonts() };
after(() => {
  measureDoc.end();
});

const WIDE: VisualBounds = { width: 485, maxHeight: 330 };
const TALL: VisualBounds = { width: 465, maxHeight: 470 };
const HALF: VisualBounds = { width: 237, maxHeight: 250 };
// The sizes the document engine really asks for: full-width charts, framed diagrams and mockups, half-width charts.
const DIAGRAM_BOUNDS = [WIDE, TALL];
const MOCKUP_BOUNDS = [WIDE, TALL];
const CHART_BOUNDS = [WIDE, HALF, { width: 485, maxHeight: 280 }];

type PdfInternals = { _ctm: number[]; _ctmStack: unknown[]; _fontSize: number };

async function finishDocument(doc: PDFKit.PDFDocument, chunks: Buffer[]) {
  const finished = new Promise<void>((resolve) => doc.once('end', () => resolve()));
  const pages = doc.bufferedPageRange().count;
  doc.end();
  await finished;
  return { pdf: Buffer.concat(chunks), pages };
}

function newDocument(compress = true) {
  const doc = new PDFDocument({ size: 'A4', margin: 0, bufferPages: true, compress });
  const chunks: Buffer[] = [];
  doc.on('data', (chunk: Buffer) => chunks.push(chunk));
  return { doc, chunks };
}

type DrawnText = {
  text: string;
  options: { lineBreak?: boolean; width?: number } | undefined;
  size: number; // effective font size in pt, i.e. after the figure scale
  box: { left: number; right: number; top: number; bottom: number }; // page coordinates, y grows downward
};

// Records every string a figure draws together with its pdfkit options, effective size and bounding box on the page.
function spyOnText(doc: PDFKit.PDFDocument): DrawnText[] {
  const drawn: DrawnText[] = [];
  const original = doc.text.bind(doc) as (...args: unknown[]) => PDFKit.PDFDocument;
  const internals = doc as unknown as PdfInternals;
  doc.text = ((text: string, x: number, y: number, options?: DrawnText['options']) => {
    const [a = 1, b = 0, c = 0, d = 1, tx = 0, ty = 0] = internals._ctm;
    const width = doc.widthOfString(text);
    const corners = [[0, 0], [width, 0], [0, internals._fontSize], [width, internals._fontSize]].map(([dx = 0, dy = 0]) => ({
      x: a * (x + dx) + c * (y + dy) + tx,
      y: doc.page.height - (b * (x + dx) + d * (y + dy) + ty),
    }));
    drawn.push({
      text,
      options,
      size: internals._fontSize * Math.hypot(a, b),
      box: {
        left: Math.min(...corners.map((corner) => corner.x)), right: Math.max(...corners.map((corner) => corner.x)),
        top: Math.min(...corners.map((corner) => corner.y)), bottom: Math.max(...corners.map((corner) => corner.y)),
      },
    });
    return original(text, x, y, options);
  }) as typeof doc.text;
  return drawn;
}

// Registering fonts is by far the slowest part of a draw, so most figures share one drawing document.
// It is a different document than the measuring one, which also covers the per-document font registration.
const shared = newDocument();
const drawnText = spyOnText(shared.doc);
const FIGURE_X = 55;
const FIGURE_Y = 60;
const TOLERANCE = 1.5;
const MISSING_GLYPHS = /[✓✔✗★☆➜▶]/u;

function assertTextIsSafe(item: DrawnText, visual: RenderedVisual, label: string): void {
  const { left, right, top, bottom } = item.box;
  assert.equal(item.options?.lineBreak, false, `${label}: «${item.text}» must be drawn as a single line`);
  assert.equal(item.options?.width, undefined, `${label}: «${item.text}» must not use the width option (pdfkit would paginate)`);
  assert.ok(!/[\r\n]/.test(item.text) && !MISSING_GLYPHS.test(item.text), `${label}: «${item.text}» has line breaks or glyphs missing from the fonts`);
  assert.ok(
    left >= FIGURE_X - TOLERANCE && right <= FIGURE_X + visual.width + TOLERANCE && top >= FIGURE_Y - TOLERANCE && bottom <= FIGURE_Y + visual.height + TOLERANCE,
    `${label}: «${item.text}» sticks out of the figure: x ${left.toFixed(1)}..${right.toFixed(1)}, y ${top.toFixed(1)}..${bottom.toFixed(1)} `
      + `vs figure x ${FIGURE_X}..${(FIGURE_X + visual.width).toFixed(1)}, y ${FIGURE_Y}..${(FIGURE_Y + visual.height).toFixed(1)}`,
  );
}

// Draws on the shared document and returns what was drawn.
function paint(visual: RenderedVisual, label: string): DrawnText[] {
  const pagesBefore = shared.doc.bufferedPageRange().count;
  const start = drawnText.length;
  visual.draw(shared.doc, FIGURE_X, FIGURE_Y);
  assert.equal(shared.doc.bufferedPageRange().count, pagesBefore, `${label}: drawing must not add pages`);
  const drawn = drawnText.slice(start);
  for (const item of drawn) assertTextIsSafe(item, visual, label);
  return drawn;
}

function verify(visual: RenderedVisual, bounds: VisualBounds, label: string): DrawnText[] {
  assert.ok(Number.isFinite(visual.width) && Number.isFinite(visual.height), `${label}: size must be finite`);
  assert.ok(visual.width > 0 && visual.width <= bounds.width + 1e-6, `${label}: width ${visual.width} must fit ${bounds.width}`);
  assert.ok(visual.height > 0 && visual.height <= bounds.maxHeight + 1e-6, `${label}: height ${visual.height} must fit ${bounds.maxHeight}`);
  assert.ok(visual.description.trim().length > 0, `${label}: description must not be empty`);
  return paint(visual, label);
}

// ---- builders ----------------------------------------------------------------------------------

type DiagramNodeSpec = DiagramSpec['nodes'][number];
type DiagramEdgeSpec = DiagramSpec['edges'][number];

const n = (id: string, label: string, extra: Partial<DiagramNodeSpec> = {}): DiagramNodeSpec =>
  ({ id, label, detail: '', shape: 'box', tone: 'neutral', group: '', ...extra });
const e = (from: string, to: string, label = '', style: DiagramEdgeSpec['style'] = 'solid'): DiagramEdgeSpec => ({ from, to, label, style });
const diagram = (
  kind: DiagramSpec['kind'], title: string, nodes: DiagramNodeSpec[], edges: DiagramEdgeSpec[], direction: DiagramSpec['direction'] = 'TB',
): DiagramSpec => ({ id: 'diagram-testowy', kind, title, caption: 'Opis diagramu testowego: zażółć gęślą jaźń.', direction, nodes, edges });

const el = (type: MockupElement['type'], label = '', extra: Partial<MockupElement> = {}): MockupElement =>
  ({ type, label, value: '', items: [], variant: '', ...extra });
const mockup = (device: MockupSpec['device'], screenTitle: string, elements: MockupElement[]): MockupSpec =>
  ({ id: 'makieta-testowa', title: `Makieta: ${screenTitle}`, caption: 'Opis makiety testowej: zażółć gęślą jaźń.', device, screenTitle, elements });

const chart = (
  kind: ChartSpec['kind'], labels: string[], series: Array<[string, number[]]>, extra: Partial<ChartSpec> = {},
): ChartSpec => ({
  id: 'wykres-testowy', kind, title: 'Wykres testowy', caption: 'Opis wykresu testowego: zażółć gęślą jaźń.', unit: '', labels,
  series: series.map(([name, values]) => ({ name, values })), illustrative: false, ...extra,
});

// ---- diagram specs -----------------------------------------------------------------------------

const loginFlow = diagram('flow', 'Proces logowania użytkownika', [
  n('start', 'Start', { shape: 'start', tone: 'success', group: 'Użytkownik' }),
  n('form', 'Formularz logowania', { group: 'Użytkownik', tone: 'primary', detail: 'e-mail i hasło' }),
  n('valid', 'Dane poprawne?', { shape: 'diamond', tone: 'warning', group: 'Aplikacja' }),
  n('check', 'Weryfikacja w API', { group: 'Serwer', tone: 'secondary' }),
  n('db', 'Baza użytkowników', { shape: 'database', group: 'Serwer', tone: 'accent' }),
  n('token', 'Wydanie tokenu JWT', { group: 'Serwer', tone: 'success' }),
  n('err', 'Komunikat o błędzie', { group: 'Aplikacja', tone: 'danger' }),
  n('home', 'Ekran główny', { shape: 'round', group: 'Aplikacja', tone: 'success' }),
  n('end', 'Koniec', { shape: 'end', group: 'Aplikacja' }),
], [
  e('start', 'form'), e('form', 'valid', 'wysłanie'), e('valid', 'check', 'tak'), e('valid', 'err', 'nie'), e('check', 'db', 'zapytanie'),
  e('db', 'token', 'dane użytkownika'), e('token', 'home', 'sesja'), e('err', 'form', 'ponów', 'dashed'), e('home', 'end'),
]);

const wideChain = diagram('flow', 'Onboarding klienta', [
  'Rejestracja', 'Weryfikacja e-mail', 'Uzupełnienie profilu', 'Wybór planu', 'Płatność', 'Konfiguracja konta', 'Szkolenie wstępne', 'Start pracy',
].map((label, index) => n(`krok-${index}`, label, { tone: index % 2 ? 'primary' : 'secondary' })),
Array.from({ length: 7 }, (_, index) => e(`krok-${index}`, `krok-${index + 1}`)), 'LR');

const orderStates = diagram('state', 'Cykl życia zamówienia', [
  n('s0', 'Start', { shape: 'start' }), n('nowe', 'Nowe', { shape: 'round', tone: 'primary' }), n('oplacone', 'Opłacone', { shape: 'round', tone: 'secondary' }),
  n('wysylka', 'W wysyłce', { shape: 'round', tone: 'accent' }), n('dostarczone', 'Dostarczone', { shape: 'round', tone: 'success' }),
  n('anulowane', 'Anulowane', { shape: 'round', tone: 'danger' }), n('koniec', 'Koniec', { shape: 'end' }),
], [
  e('s0', 'nowe'), e('nowe', 'oplacone', 'płatność przyjęta'), e('oplacone', 'wysylka', 'kompletacja'), e('wysylka', 'dostarczone', 'doręczenie'),
  e('nowe', 'anulowane', 'rezygnacja'), e('oplacone', 'anulowane', 'zwrot środków', 'dashed'), e('dostarczone', 'koniec'), e('anulowane', 'koniec'),
], 'LR');

const shopEntities = diagram('er', 'Model danych sklepu', [
  n('klient', 'Klient', { detail: 'PK id; imię i nazwisko; e-mail; telefon', tone: 'primary' }),
  n('zamowienie', 'Zamówienie', { detail: '# id | data złożenia | status | kwota brutto | FK klient_id', tone: 'secondary' }),
  n('pozycja', 'Pozycja zamówienia', { detail: 'PK id\nilość\ncena jednostkowa\nFK produkt_id', tone: 'accent' }),
  n('produkt', 'Produkt', { detail: 'PK id; nazwa; opis; stan magazynowy; cena; kategoria; zdjęcie; waga', tone: 'success' }),
], [
  e('klient', 'zamowienie', '1 : N'), e('zamowienie', 'pozycja', '1 : N'), e('produkt', 'pozycja', '1 : N'), e('klient', 'produkt', 'ulubione N : M', 'dashed'),
]);

const layeredArchitecture = diagram('architecture', 'Architektura systemu rezerwacji', [
  n('web', 'Aplikacja webowa', { group: 'Klient', tone: 'primary', detail: 'React SPA' }),
  n('mobile', 'Aplikacja mobilna', { group: 'Klient', tone: 'primary', detail: 'iOS / Android' }),
  n('admin', 'Panel administratora', { group: 'Klient', tone: 'primary' }),
  n('gateway', 'Brama API', { group: 'API', tone: 'secondary', detail: 'REST + WebSocket' }),
  n('booking', 'Silnik rezerwacji', { group: 'API', tone: 'secondary' }),
  n('auth', 'Usługa uwierzytelniania', { group: 'API', tone: 'secondary' }),
  n('pg', 'PostgreSQL', { group: 'Dane', shape: 'database', tone: 'accent', detail: 'dane główne' }),
  n('redis', 'Redis', { group: 'Dane', shape: 'database', tone: 'accent', detail: 'cache sesji' }),
  n('pay', 'Bramka płatności', { group: 'Integracje', shape: 'cloud', tone: 'warning' }),
  n('mail', 'Serwer poczty', { group: 'Integracje', shape: 'cloud', tone: 'warning' }),
], [
  e('web', 'gateway', 'HTTPS'), e('mobile', 'gateway', 'HTTPS'), e('admin', 'gateway', 'HTTPS'), e('gateway', 'booking', 'gRPC'), e('gateway', 'auth', 'JWT'),
  e('booking', 'pg', 'SQL'), e('auth', 'redis', 'sesje'), e('booking', 'pay', 'płatność'), e('booking', 'mail', 'SMTP', 'dashed'),
]);

const moduleDependencies = diagram('architecture', 'Mapa modułów i zależności', [
  ['01 Fundament projektu i środowisko', 'Repozytorium, potok CI/CD, konfiguracja środowisk'],
  ['02 Model danych i migracje', 'Schemat bazy PostgreSQL, indeksy i skrypty migracji'],
  ['03 Uwierzytelnianie i autoryzacja', 'Logowanie, role, tokeny JWT oraz odświeżanie sesji'],
  ['04 Interfejs API aplikacji', 'Punkty końcowe REST, walidacja i dokumentacja OpenAPI'],
  ['05 Panel administracyjny', 'Zarządzanie użytkownikami, uprawnieniami i słownikami'],
  ['06 Aplikacja mobilna', 'Ekrany logowania, mapy i profilu gracza'],
  ['07 Powiadomienia i integracje', 'E-mail, powiadomienia push oraz webhooki partnerów'],
  ['08 Raporty i analityka', 'Zestawienia, eksport do PDF i wskaźniki użycia'],
  ['09 Testy i wdrożenie produkcyjne', 'Testy end-to-end, monitoring, kopie zapasowe'],
].map(([label, detail], index) => n(`m0${index + 1}`, label!, { detail: detail!, tone: (['primary', 'secondary', 'accent', 'success', 'warning', 'danger'] as const)[index % 6]! })), [
  ['m01', 'm02'], ['m01', 'm03'], ['m02', 'm03'], ['m03', 'm04'], ['m04', 'm05'], ['m04', 'm06'], ['m04', 'm07'], ['m02', 'm08'], ['m05', 'm08'],
  ['m05', 'm09'], ['m06', 'm09'], ['m07', 'm09'], ['m08', 'm09'],
].map(([from, to]) => e(from!, to!)), 'LR');

const loginSequence = diagram('sequence', 'Logowanie z weryfikacją dwuskładnikową', [
  n('user', 'Użytkownik', { shape: 'actor' }), n('app', 'Aplikacja mobilna', { tone: 'primary', detail: 'iOS / Android' }), n('api', 'Brama API', { tone: 'secondary' }),
  n('auth', 'Usługa uwierzytelniania', { tone: 'accent' }), n('db', 'Baza użytkowników', { shape: 'database', tone: 'warning' }),
], [
  e('user', 'app', 'Podaje e-mail i hasło'), e('app', 'api', 'POST /login'), e('api', 'auth', 'Zweryfikuj dane'), e('auth', 'db', 'Pobierz konto'),
  e('db', 'auth', 'Dane konta', 'dashed'), e('auth', 'auth', 'Sprawdź hash hasła'), e('auth', 'api', 'Token JWT', 'dashed'),
  e('api', 'app', 'Odpowiedź 200 + token', 'dashed'), e('app', 'user', 'Ekran główny', 'dashed'),
]);

function denseGraph(kind: DiagramSpec['kind']): DiagramSpec {
  const names = ['Autoryzacja', 'Katalog', 'Koszyk', 'Płatności', 'Magazyn', 'Wysyłka', 'Powiadomienia', 'Raporty', 'Wyszukiwarka', 'Panel', 'Rekomendacje', 'Zwroty'];
  const nodes = names.map((name, index) => n(`modul-${index}`, name, {
    tone: (['primary', 'secondary', 'accent', 'success', 'warning', 'danger'] as const)[index % 6]!,
    group: kind === 'architecture' ? `Warstwa ${(index % 3) + 1}` : '',
  }));
  const edges: DiagramEdgeSpec[] = [];
  let seed = 11;
  const next = () => {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed / 0x7fffffff;
  };
  while (edges.length < 40) {
    const from = Math.floor(next() * names.length);
    const to = Math.floor(next() * names.length);
    if (from !== to) edges.push(e(`modul-${from}`, `modul-${to}`, edges.length % 6 === 0 ? 'używa' : '', edges.length % 7 === 0 ? 'dashed' : 'solid'));
  }
  return diagram(kind, 'Zależności między modułami', nodes, edges, 'LR');
}

const shapes: DiagramNodeSpec['shape'][] = ['box', 'round', 'diamond', 'database', 'actor', 'cloud', 'document', 'start', 'end'];
const everyShape = (kind: DiagramSpec['kind']) => diagram(
  kind, 'Wszystkie kształty',
  shapes.map((shape, index) => n(`kszt-${index}`, `Kształt ${shape} żółć`, { shape, tone: index % 2 ? 'primary' : 'danger', detail: index % 3 ? 'opis węzła' : '' })),
  shapes.slice(1).map((_shape, index) => e(`kszt-${index}`, `kszt-${index + 1}`, index % 2 ? 'dalej' : '')),
);

const garbageEdges = diagram('flow', 'Błędne dane', [n('a', 'Alfa'), n('a', 'Alfa (duplikat)'), n('b', ''), n('c', '   ')], [
  e('a', 'b', 'dobra'), e('a', 'nie-ma', 'wisząca'), e('nic', 'b', 'wisząca 2'), e('b', 'a'), e('a', 'a', 'pętla'), e('c', 'a', ''), e('a', 'b', 'dobra'),
]);

const longLabels = diagram('flow', 'Długie etykiety', [
  n('a', 'Bardzo długa nazwa węzła, która z pewnością nie zmieści się w jednej linii, a nawet w trzech liniach zwykłego pola tekstowego', {
    detail: 'Jeszcze dłuższy opis szczegółowy, który także powinien zostać skrócony wielokropkiem zamiast wychodzić poza ramkę węzła diagramu',
  }),
  n('b', 'Nadzwyczajnienierozdzielnesłowowielkiejdługościbezspacji'.repeat(3), { shape: 'diamond' }),
  n('c', 'Ż'.repeat(200), { shape: 'database', detail: 'ą'.repeat(120) }),
  n('d', 'Krótki'),
], [e('a', 'b', 'Równie długa etykieta krawędzi, która musi zostać zawinięta lub skrócona'), e('b', 'c', 'x'.repeat(90)), e('c', 'd'), e('d', 'a', 'z powrotem')]);

const cycle = diagram('flow', 'Cykl', [n('a', 'A'), n('b', 'B'), n('c', 'C'), n('d', 'D')],
  [e('a', 'b'), e('b', 'c'), e('c', 'a'), e('c', 'd'), e('d', 'b'), e('d', 'd')]);

const bigChain = diagram('flow', 'Sześćdziesiąt węzłów', Array.from({ length: 60 }, (_, index) => n(`w${index}`, `Etap ${index + 1} żółć`)),
  Array.from({ length: 59 }, (_, index) => e(`w${index}`, `w${index + 1}`)));

const diagramCases: Array<[string, DiagramSpec]> = [
  ['flow z torami i decyzją', loginFlow],
  ['długi łańcuch LR', wideChain],
  ['maszyna stanów', orderStates],
  ['ER z atrybutami', shopEntities],
  ['architektura warstwowa', layeredArchitecture],
  ['architektura bez grup (mapa modułów)', moduleDependencies],
  ['sekwencja (5 uczestników, 9 komunikatów)', loginSequence],
  ['gęsty graf 12 węzłów / 40 krawędzi (flow)', denseGraph('flow')],
  ['gęsty graf 12 węzłów / 40 krawędzi (architektura)', denseGraph('architecture')],
  ['wszystkie kształty (flow)', everyShape('flow')],
  ['wszystkie kształty (architektura)', everyShape('architecture')],
  ['wszystkie kształty (stany)', everyShape('state')],
  ['wszystkie kształty (er)', everyShape('er')],
  ['wszystkie kształty (sekwencja)', everyShape('sequence')],
  ['jeden węzeł', diagram('flow', 'Jeden węzeł', [n('a', 'Jedyny')], [])],
  ['dwa węzły bez krawędzi', diagram('architecture', 'Bez krawędzi', [n('a', 'A', { group: 'Warstwa 1' }), n('b', 'B', { group: 'Warstwa 2' })], [])],
  ['duplikaty, wiszące krawędzie, puste etykiety', garbageEdges],
  ['cykle i pętle', cycle],
  ['bardzo długie etykiety', longLabels],
  ['60 węzłów', bigChain],
  ['bez węzłów', diagram('flow', 'Pusty', [], [])],
  ['sekwencja bez komunikatów', diagram('sequence', 'Bez komunikatów', [n('a', 'Klient'), n('b', 'Serwer')], [])],
  ['sekwencja z samymi pętlami', diagram('sequence', 'Same pętle', [n('a', 'Serwer')], [e('a', 'a', 'Walidacja żądania'), e('a', 'a', 'Zapis w dzienniku zdarzeń')])],
  ['sekwencja z 30 komunikatami', diagram('sequence', 'Trzydzieści komunikatów', [n('u', 'Klient', { shape: 'actor' }), n('s', 'Serwer'), n('d', 'Baza', { shape: 'database' })],
    Array.from({ length: 30 }, (_, index) => e(['u', 's', 'd'][index % 3]!, ['s', 'd', 'u'][index % 3]!, `Krok ${index + 1}: zażółć gęślą jaźń`, index % 2 ? 'dashed' : 'solid')))],
  ['architektura z jedną grupą', diagram('architecture', 'Jedna grupa',
    [n('a', 'A', { group: 'Rdzeń' }), n('b', 'B', { group: 'Rdzeń' }), n('c', 'C', { group: 'Rdzeń' })], [e('a', 'b'), e('b', 'c')])],
  ['pionowy flow z jedną gałęzią', diagram('flow', 'Prosty', [n('a', 'Start', { shape: 'start' }), n('b', 'Krok'), n('c', 'Koniec', { shape: 'end' })], [e('a', 'b'), e('b', 'c')])],
];

// ---- mockup specs ------------------------------------------------------------------------------

const loginScreen = mockup('phone', 'Logowanie', [
  el('heading', 'Zaloguj się', { value: 'Witaj ponownie w aplikacji' }),
  el('input', 'E-mail', { value: 'jan.kowalski@przyklad.pl' }),
  el('password', 'Hasło', { value: '••••••••' }),
  el('checkbox', 'Zapamiętaj mnie', { variant: 'on' }),
  el('button', 'Zaloguj się', { variant: 'primary' }),
  el('divider', 'lub'),
  el('button', 'Kontynuuj przez Google', { variant: 'secondary' }),
  el('link', 'Nie pamiętasz hasła?'),
]);

const gameScreen = mockup('phone', 'Mapa świata', [
  el('search', '', { value: 'Szukaj wioski lub gracza…' }),
  el('tabs', '', { items: ['Mapa', 'Wioski', 'Raporty'], value: 'Mapa' }),
  el('map', 'Okolica wioski Żółwiowo (512|487)'),
  el('chips', '', { items: ['Wszystko', 'Sojusznicy', 'Wrogowie', 'Barbarzyńcy'], value: 'Wszystko' }),
  el('stat', 'Drewno', { value: '12 480' }),
  el('stat', 'Glina', { value: '9 215' }),
  el('cards', '', { items: ['Koszary|Szkolenie jednostek', 'Mur obronny|Poziom 7', 'Rynek|Handel surowcami', 'Kuźnia|Ulepszenia'] }),
  el('progress', 'Budowa ratusza', { value: '65%' }),
  el('nav', '', { items: ['Mapa', 'Wioska', 'Raporty', 'Profil'], value: 'Mapa' }),
]);

const dashboard = mockup('desktop', 'Panel administratora', [
  el('nav', '', { items: ['Pulpit', 'Użytkownicy', 'Zamówienia', 'Raporty', 'Ustawienia'], value: 'Pulpit' }),
  el('stat', 'Aktywni użytkownicy', { value: '12 480' }), el('stat', 'Przychód', { value: '58 300 zł' }),
  el('stat', 'Zamówienia', { value: '1 204' }), el('stat', 'Konwersja', { value: '4,8%' }),
  el('chart', 'Sprzedaż tygodniowa', { items: ['Pon|120', 'Wt|180', 'Śr|150', 'Czw|210', 'Pt|260', 'Sob|90', 'Nd|60'] }),
  el('table', '', { items: ['Klient|Zamówienie|Kwota|Status', 'Zażółć Gęślą|#10234|249,00 zł|Opłacone', 'Łukasz Ćwiek|#10235|89,90 zł|W drodze', 'Ńina Świątek|#10236|1 299,00 zł|Nowe'] }),
  el('banner', 'Dwa zamówienia czekają na weryfikację płatności.', { variant: 'warning' }),
  el('cards', '', { items: ['Raport miesięczny|Pobierz PDF', 'Eksport CSV|Wszystkie zamówienia', 'Kopie zapasowe|Ostatnia: dziś 03:00'] }),
]);

const settingsScreen = mockup('tablet', 'Ustawienia konta', [
  el('avatar', 'Jan Żurawski', { value: 'Administrator' }),
  el('input', 'Adres e-mail', { value: 'jan.zurawski@przyklad.pl' }),
  el('select', 'Język interfejsu', { value: 'Polski' }),
  el('switch', 'Powiadomienia push', { variant: 'on' }),
  el('switch', 'Tryb ciemny', { variant: 'off' }),
  el('radio', 'Plan miesięczny', { variant: 'on' }),
  el('checkbox', 'Zgoda na przetwarzanie danych', { variant: 'on' }),
  el('list', '', { items: ['Bezpieczeństwo|Hasło i 2FA', 'Prywatność|Widoczność profilu', 'Płatności|Karty i faktury'], value: 'Bezpieczeństwo' }),
  el('button', 'Zapisz zmiany', { variant: 'primary' }),
  el('button', 'Usuń konto', { variant: 'danger' }),
  el('nav', '', { items: ['Start', 'Profil', 'Ustawienia'], value: 'Ustawienia' }),
]);

const terminalScreen = mockup('terminal', 'Terminal — wdrożenie', [
  el('code', '$ npm run build\n> kompilacja zakończona w 4,2 s\n$ docker compose up -d\n✓ kontener „api” uruchomiony\nBłąd: nie można połączyć z bazą (żółć)'),
]);

const profileScreen = mockup('phone', 'Profil gracza', [
  el('avatar', 'Zofia Łękawska', { value: 'Poziom 24' }),
  el('image', 'Zdjęcie profilowe'),
  el('toolbar', '', { items: ['Edytuj', 'Udostępnij', 'Zablokuj', 'Więcej'] }),
  el('banner', 'Konto zostało zweryfikowane.', { variant: 'success' }),
  el('list', '', { items: ['Osiągnięcia|12 z 40', 'Sojusz|Żółte Smoki', 'Historia gier|Ostatnia: wczoraj'] }),
  el('text', 'Gracz od 2021 roku, specjalista od obrony i handlu surowcami pomiędzy sąsiednimi wioskami.'),
  el('button', 'Wyloguj', { variant: 'danger' }),
]);

const everyElement = mockup('desktop', 'Wszystkie elementy', (
  ['heading', 'text', 'input', 'password', 'button', 'link', 'checkbox', 'switch', 'radio', 'select', 'tabs', 'list', 'cards', 'image', 'chart', 'nav', 'chips',
    'divider', 'stat', 'code', 'progress', 'table', 'avatar', 'search', 'banner', 'map', 'toolbar'] as const
).map((type) => el(type, `Element ${type} żółć`, { value: 'wartość', items: ['Pierwszy|Opis pierwszego', 'Drugi|Opis drugiego', 'Trzeci|50'] })));

const mockupCases: Array<[string, MockupSpec]> = [
  ['telefon: logowanie', loginScreen],
  ['telefon: ekran mapy gry', gameScreen],
  ['telefon: profil', profileScreen],
  ['desktop: panel administratora', dashboard],
  ['tablet: ustawienia', settingsScreen],
  ['terminal', terminalScreen],
  ['desktop: wszystkie typy elementów', everyElement],
  ['telefon: wszystkie typy elementów', { ...everyElement, device: 'phone' }],
  ['tablet: wszystkie typy elementów', { ...everyElement, device: 'tablet' }],
  ['terminal: wszystkie typy elementów', { ...everyElement, device: 'terminal' }],
  ['telefon: 22 elementy z długimi tekstami', mockup('phone', 'Bardzo długi tytuł ekranu, który nie zmieści się w pasku', Array.from({ length: 22 }, (_, index) =>
    el(index % 2 ? 'text' : 'input', `Bardzo długa etykieta numer ${index + 1}, która musi zostać zawinięta albo skrócona wielokropkiem`, { value: 'x'.repeat(120) })))],
  ['telefon: pusty ekran', mockup('phone', '', [])],
  ['desktop: puste teksty', mockup('desktop', ' ', [el('heading'), el('input'), el('button'), el('list'), el('table'), el('chart'), el('nav'), el('tabs'), el('cards')])],
  ['telefon: nieznany typ i puste items', mockup('phone', 'Ekran', [
    { type: 'nieznany', label: 'Dziwny', value: '', items: [], variant: '' } as unknown as MockupElement, el('stat'), el('chips'),
  ])],
  ['telefon: ogromne liczby', mockup('phone', 'Statystyki', [
    el('stat', 'Przychód', { value: '123456789012345678901234567890' }), el('stat', 'Błąd', { value: '-0,0000001' }),
    el('progress', 'Postęp', { value: '250%' }), el('progress', 'Ujemny', { value: '-40' }),
    el('chart', 'Seria', { items: ['A|1e12', 'B|-5', 'C|abc', 'D|0'] }),
  ])],
];

// ---- chart specs -------------------------------------------------------------------------------

const months = ['Sty', 'Lut', 'Mar', 'Kwi', 'Maj', 'Cze'];
const areas = ['Frontend', 'Backend', 'Testy', 'Dokumentacja', 'DevOps'];

const chartCases: Array<[string, ChartSpec]> = [
  ['słupkowy', chart('bar', months, [['Przychód', [120, 150, 135, 180, 210, 240]]], { unit: 'tys. zł' })],
  ['słupkowy, dwie serie', chart('bar', months, [['Plan', [100, 140, 140, 170, 200, 220]], ['Wykonanie', [120, 150, 135, 180, 210, 240]]], { unit: 'tys. zł', illustrative: true })],
  ['poziomy słupkowy', chart('hbar', ['Wydajność', 'Bezpieczeństwo', 'Użyteczność', 'Dostępność', 'Utrzymanie'], [['Ocena', [78, 92, 64, 85, 70]]], { unit: '%' })],
  ['liniowy', chart('line', months, [['Użytkownicy', [1200, 1850, 2300, 2900, 3800, 4600]], ['Sesje', [3000, 4100, 5200, 6100, 7900, 9400]]], { unit: 'szt.' })],
  ['liniowy, jedna seria', chart('line', months, [['Błędy', [12, 9, 14, 6, 4, 3]]])],
  ['kołowy', chart('pie', areas, [['Udział', [30, 35, 15, 10, 10]]], { unit: '%' })],
  ['pierścieniowy', chart('donut', areas, [['Udział', [30, 35, 15, 10, 10]]], { unit: '%', illustrative: true })],
  ['radarowy', chart('radar', ['Szybkość', 'Jakość', 'Koszt', 'Ryzyko', 'Zakres'], [['Wariant A', [8, 6, 5, 7, 9]], ['Wariant B', [6, 9, 8, 5, 6]]])],
  ['skumulowany', chart('stacked', ['I kw.', 'II kw.', 'III kw.', 'IV kw.'],
    [['Subskrypcje', [40, 55, 60, 80]], ['Licencje', [25, 20, 30, 35]], ['Usługi', [10, 15, 12, 20]]], { unit: 'tys. zł' })],
  ['gantt', chart('gantt', ['01 Fundament projektu', '02 Model danych', '03 Uwierzytelnianie', '04 Interfejs API', '05 Panel administracyjny', '06 Testy i wdrożenie'],
    [['Start', [0, 2, 4, 6, 9, 12]], ['Czas trwania', [2, 2, 2, 3, 3, 2]]], { unit: 'kroków', illustrative: true })],
  ['gantt, jedna seria', chart('gantt', ['Analiza', 'Projekt', 'Implementacja'], [['Czas', [2, 3, 5]]])],
  ['gantt, ujemne i brakujące wartości', chart('gantt', ['A', 'B', 'C'], [['Start', [-3, 2]], ['Czas', [-1, 0, 4, 9]]])],
  ['same zera', chart('bar', months, [['Zero', [0, 0, 0, 0, 0, 0]]])],
  ['pie z zerami', chart('pie', areas, [['Udział', [0, 0, 0, 0, 0]]])],
  ['donut z jedną wartością', chart('donut', areas, [['Udział', [0, 0, 7, 0, 0]]])],
  ['radar z zerami', chart('radar', areas, [['A', [0, 0, 0, 0, 0]]])],
  ['stacked z zerami', chart('stacked', months, [['A', [0, 0, 0, 0, 0, 0]], ['B', [0, 0, 0, 0, 0, 0]]])],
  ['wartości ujemne', chart('bar', months, [['Saldo', [-50, 20, -10, 60, -30, 10]]], { unit: 'zł' })],
  ['wartości ujemne (liniowy)', chart('line', months, [['Saldo', [-50, 20, -10, 60, -30, 10]]])],
  ['wartości ujemne (stacked, radar, pie)', chart('stacked', months, [['A', [-5, 3, 4, -2, 1, 2]], ['B', [2, -3, 4, 8, 1, 2]]])],
  ['ogromne liczby', chart('bar', months, [['Wielkie', [1e12, 2.5e12, 9e11, 3e12, 1e11, 7e12]]], { unit: 'zł' })],
  ['malutkie liczby', chart('line', months, [['Małe', [1e-9, 2e-9, 5e-10, 3e-9, 1e-10, 7e-9]]])],
  ['niedopasowane długości (za krótkie wartości)', chart('bar', months, [['A', [1, 2]], ['B', [5]]])],
  ['niedopasowane długości (za długie wartości)', chart('line', ['A', 'B'], [['A', [1, 2, 3, 4, 5, 6, 7, 8, 9]]])],
  ['jedna etykieta', chart('bar', ['Jedyna'], [['A', [5]]])],
  ['pusta lista etykiet', chart('bar', [], [['A', [1, 2, 3]]])],
  ['pusta lista serii', chart('line', months, [])],
  ['NaN i Infinity', chart('bar', months, [['A', [Number.NaN, Number.POSITIVE_INFINITY, 3, Number.NEGATIVE_INFINITY, 5, 6]]])],
  ['długie etykiety, 12 pozycji', chart('bar', Array.from({ length: 12 }, (_, index) => `Bardzo długa etykieta kategorii numer ${index + 1}`),
    [['A', Array.from({ length: 12 }, (_, index) => (index + 1) * 7)]])],
  ['długie etykiety (hbar, pie, gantt)', chart('hbar', ['Zażółć gęślą jaźń — pełna nazwa pierwszej kategorii', 'Druga kategoria o równie długiej nazwie', 'Trzecia'], [['A', [10, 20, 5]]])],
  ['4 serie × 12 etykiet', chart('line', Array.from({ length: 12 }, (_, index) => `M${index + 1}`), ['A', 'B', 'C', 'D'].map((name, offset): [string, number[]] =>
    [`Seria ${name}`, Array.from({ length: 12 }, (_, index) => 10 + ((index * (offset + 3)) % 17))]))],
  ['4 serie (stacked)', chart('stacked', ['I', 'II', 'III'], ['A', 'B', 'C', 'D'].map((name, offset): [string, number[]] => [`Seria ${name}`, [5 + offset, 8, 3 + offset * 2]]))],
  ['długa nazwa serii w legendzie', chart('bar', ['A', 'B'], [
    ['Bardzo długa nazwa serii, która nie zmieści się w legendzie wykresu', [3, 4]], ['Druga równie długa nazwa serii danych', [4, 5]],
  ])],
  ['pusta nazwa jednostki i serii', chart('bar', ['A', 'B'], [['', [3, 4]]], { unit: '' })],
];

// ---- tests -------------------------------------------------------------------------------------

test('every diagram spec renders within every bounds and draws without adding pages', () => {
  for (const [name, spec] of diagramCases) {
    for (const bounds of DIAGRAM_BOUNDS) {
      verify(renderDiagram(ctx, spec, bounds), bounds, `diagram «${name}» @${bounds.width}x${bounds.maxHeight}`);
    }
  }
});

test('every mockup spec renders within every bounds and draws without adding pages', () => {
  for (const [name, spec] of mockupCases) {
    for (const bounds of MOCKUP_BOUNDS) {
      verify(renderMockup(ctx, spec, bounds), bounds, `mockup «${name}» @${bounds.width}x${bounds.maxHeight}`);
    }
  }
});

test('every chart spec renders within every bounds and draws without adding pages', () => {
  for (const [name, spec] of chartCases) {
    for (const bounds of CHART_BOUNDS) {
      verify(renderChart(ctx, spec, bounds), bounds, `chart «${name}» @${bounds.width}x${bounds.maxHeight}`);
    }
  }
});

test('every chart kind renders for a realistic spec', () => {
  const kinds = new Set(chartCases.map(([, spec]) => spec.kind));
  assert.deepEqual([...kinds].sort(), ['bar', 'donut', 'gantt', 'hbar', 'line', 'pie', 'radar', 'stacked']);
  for (const kind of kinds) {
    const [, spec] = chartCases.find(([, item]) => item.kind === kind)!;
    const visual = renderChart(ctx, spec, WIDE);
    assert.ok(visual.width > 200, `${kind}: chart should use most of the width`);
    assert.ok(visual.height > 100, `${kind}: chart should have a reasonable height`);
  }
});

test('series, pie slices and gantt bars use the document skin without changing later clean charts', async () => {
  for (const kind of ['bar', 'pie', 'gantt'] as const) {
    const spec = chartCases.find(([, item]) => item.kind === kind)![1];
    for (const skin of ['parchment', 'clean'] as const) {
      const { doc, chunks } = newDocument();
      const colors: Parameters<typeof doc.fillColor>[0][] = [];
      const original = doc.fillColor.bind(doc);
      doc.fillColor = (color, opacity) => {
        colors.push(color);
        return original(color, opacity);
      };
      const visual = renderChart({ ...ctx, skin }, spec, WIDE);
      visual.draw(doc, FIGURE_X, FIGURE_Y);
      await finishDocument(doc, chunks);
      const expected = skin === 'clean' ? chartColors[0]! : skinSpecs[skin].ui.primary;
      assert.ok(colors.includes(expected), `${kind}: ${skin} uses its own primary color`);
      if (skin === 'clean') {
        assert.ok(!colors.includes(skinSpecs.parchment.ui.primary), `${kind}: themed renders never mutate the shared palette`);
      }
    }
  }
});

test('mockup rows lay out one to three phones and degrade for other devices', () => {
  const phones = [loginScreen, gameScreen, profileScreen];
  const rows = [1, 2, 3].map((count) => renderMockupRow(ctx, phones.slice(0, count), TALL));
  rows.forEach((visual, index) => verify(visual, TALL, `row of ${index + 1}`));
  assert.ok(rows[2]!.width > rows[0]!.width, 'three phones are wider than one');
  assert.ok(rows.every((visual) => visual.height > 100), 'phones keep a sensible height');
  for (const specs of [[], [dashboard], [settingsScreen, terminalScreen], [loginScreen, dashboard, terminalScreen], [...phones, loginScreen, gameScreen]]) {
    for (const bounds of [WIDE, TALL, HALF]) verify(renderMockupRow(ctx, specs, bounds), bounds, `row of ${specs.length} mixed @${bounds.width}`);
  }
});

test('a single phone fills the available width with its legend, desktop mockups use the width too', () => {
  const phone = renderMockup(ctx, loginScreen, WIDE);
  assert.ok(phone.width > 300, `phone with legend should be wide, got ${phone.width}`);
  const desktop = renderMockup(ctx, dashboard, WIDE);
  assert.ok(desktop.width > 250, `desktop mockup should be wide, got ${desktop.width}`);
  assert.match(phone.description, /Logowanie/);
});

test('descriptions are Polish alt texts that mention the title', () => {
  assert.match(renderDiagram(ctx, loginFlow, WIDE).description, /^Diagram przepływu: Proces logowania użytkownika/);
  assert.match(renderDiagram(ctx, layeredArchitecture, WIDE).description, /^Diagram architektury: /);
  assert.match(renderDiagram(ctx, loginSequence, WIDE).description, /^Diagram sekwencji: /);
  assert.match(renderDiagram(ctx, orderStates, WIDE).description, /^Diagram stanów: /);
  assert.match(renderDiagram(ctx, shopEntities, WIDE).description, /^Diagram związków encji: /);
  assert.match(renderChart(ctx, chartCases[0]![1], WIDE).description, /Wykres/);
});

test('rendering is deterministic', () => {
  const specs: Array<() => RenderedVisual> = [
    () => renderDiagram(ctx, loginFlow, WIDE), () => renderDiagram(ctx, layeredArchitecture, TALL), () => renderDiagram(ctx, loginSequence, WIDE),
    () => renderDiagram(ctx, denseGraph('flow'), TALL), () => renderDiagram(ctx, shopEntities, WIDE),
    () => renderMockup(ctx, gameScreen, WIDE), () => renderMockup(ctx, dashboard, WIDE), () => renderMockupRow(ctx, [loginScreen, gameScreen], WIDE),
    ...chartCases.map(([, spec]) => () => renderChart(ctx, spec, WIDE)),
  ];
  for (const make of specs) {
    const first = make();
    const second = make();
    assert.equal(first.width, second.width);
    assert.equal(first.height, second.height);
    assert.equal(first.description, second.description);
  }
});

test('drawing on the measuring document leaves its state clean and keeps the text cursor', () => {
  const doc = measureDoc;
  const visuals = [renderDiagram(ctx, loginFlow, WIDE), renderDiagram(ctx, loginSequence, WIDE), renderMockup(ctx, gameScreen, WIDE), renderChart(ctx, chartCases[3]![1], WIDE)];
  doc.x = 77;
  doc.y = 123;
  const internals = doc as unknown as PdfInternals;
  const before = { ctm: [...internals._ctm], depth: internals._ctmStack.length };
  visuals.forEach((visual, index) => visual.draw(doc, 40 + index * 3, 50 + index * 20));
  assert.deepEqual(internals._ctm, before.ctm, 'transform must be restored');
  assert.equal(internals._ctmStack.length, before.depth, 'save/restore must be balanced');
  assert.equal(doc.x, 77);
  assert.equal(doc.y, 123);
  assert.equal(doc.bufferedPageRange().count, 1);
});

// The embedded font programs are uncompressed binary data and can contain a lone "q" or "Q" line by chance, so the
// graphics-state operators are counted in the page content stream only.
function pageContent(pdfText: string): string {
  const reference = /\/Contents (\d+) 0 R/.exec(pdfText);
  assert.ok(reference, 'the page references its content stream');
  const header = new RegExp(`\\n${reference[1]} 0 obj\\n<<\\n/Length (\\d+)\\n>>\\nstream\\n`).exec(pdfText);
  assert.ok(header, 'the content stream is stored uncompressed');
  const start = header.index + header[0].length;
  return pdfText.slice(start, start + Number(header[1]));
}

test('a fresh document gets the fonts, balanced graphics states and a single page', async () => {
  const { doc, chunks } = newDocument(false);
  const visuals = [
    renderDiagram(ctx, loginFlow, WIDE), renderDiagram(ctx, loginSequence, WIDE), renderMockup(ctx, gameScreen, WIDE), renderChart(ctx, chartCases[1]![1], WIDE),
  ];
  visuals.forEach((visual, index) => visual.draw(doc, 55, 40 + index * 10));
  const { pdf, pages } = await finishDocument(doc, chunks);
  const text = pdf.toString('latin1');
  assert.equal(pages, 1);
  assert.equal(text.slice(0, 5), '%PDF-');
  assert.match(text, /\/BaseFont \/[A-Z]{6}\+(Liberation|DejaVu)/, 'the fonts used for the labels are embedded');
  const content = pageContent(text);
  const saves = (content.match(/^q$/gm) ?? []).length;
  const restores = (content.match(/^Q$/gm) ?? []).length;
  assert.ok(saves > 50, 'figures are drawn with nested graphics states');
  assert.equal(saves, restores);
});

test('garbage input never throws', () => {
  const garbage = [undefined, null, {}, { nodes: 'x', edges: 5 }, { kind: 'nieznany', nodes: [null, 1, { id: 5 }], edges: [null, { from: 1 }] }] as unknown[];
  for (const item of garbage) {
    verify(renderDiagram(ctx, item as DiagramSpec, WIDE), WIDE, 'garbage diagram');
    verify(renderMockup(ctx, item as MockupSpec, WIDE), WIDE, 'garbage mockup');
    verify(renderChart(ctx, item as ChartSpec, WIDE), WIDE, 'garbage chart');
  }
  verify(renderMockupRow(ctx, undefined as unknown as MockupSpec[], WIDE), WIDE, 'garbage row');
  verify(renderDiagram(ctx, loginFlow, { width: Number.NaN, maxHeight: Number.POSITIVE_INFINITY }), { width: 485, maxHeight: 330 }, 'garbage bounds');
});

test('tiny bounds still produce a figure that fits', () => {
  const tiny: VisualBounds = { width: 120, maxHeight: 90 };
  verify(renderDiagram(ctx, loginFlow, tiny), tiny, 'tiny diagram');
  verify(renderDiagram(ctx, loginSequence, tiny), tiny, 'tiny sequence');
  verify(renderMockup(ctx, gameScreen, tiny), tiny, 'tiny mockup');
  verify(renderChart(ctx, chartCases[0]![1], tiny), tiny, 'tiny chart');
});

test('large diagrams stay fast', () => {
  const started = Date.now();
  renderDiagram(ctx, denseGraph('flow'), TALL);
  renderDiagram(ctx, bigChain, TALL);
  renderDiagram(ctx, loginSequence, WIDE);
  assert.ok(Date.now() - started < 4000, 'layout of large graphs should take a few seconds at most');
});

// ---- skins and device frames -------------------------------------------------------------------

const skinLogin = (device: MockupSpec['device']): MockupSpec => mockup(device, 'Logowanie do królestwa', [
  el('heading', 'Zaloguj się', { value: 'Witaj ponownie w grze' }),
  el('input', 'E-mail', { value: 'jan.kowalski@przyklad.pl' }),
  el('password', 'Hasło', { value: '••••••••' }),
  el('button', 'Zaloguj się', { variant: 'primary' }),
  el('link', 'Nie pamiętasz hasła?'),
  el('checkbox', 'Zapamiętaj mnie', { variant: 'on' }),
]);

const skinDashboard = (device: MockupSpec['device']): MockupSpec => mockup(device, 'Panel zarządzania', [
  el('nav', '', { items: ['Pulpit', 'Budynki', 'Raporty', 'Ustawienia'], value: 'Pulpit' }),
  el('cards', '', { items: ['Ratusz|Poziom 4', 'Kuźnia|Poziom 2', 'Targ|Poziom 3'] }),
  el('tabs', '', { items: ['Przegląd', 'Surowce', 'Historia'], value: 'Przegląd' }),
  el('table', '', { items: ['Budynek|Koszt|Czas', 'Ratusz|120 / 80 / 40|4 godz.', 'Kuźnia|60 / 140 / 50|3 godz.'] }),
  el('chart', 'Produkcja drewna', { items: ['Pon|120', 'Wt|180', 'Śr|150', 'Czw|210'] }),
  el('list', '', { items: ['Tartak|Poziom 3', 'Młyn|Poziom 1', 'Kopalnia|Poziom 2'], value: 'Tartak' }),
]);

test('every skin renders a login and a dashboard mockup in every device frame within the bounds', () => {
  assert.equal(visualSkins.length, 11);
  assert.equal(visualDevices.length, 6);
  for (const skin of visualSkins) {
    for (const device of visualDevices) {
      for (const [name, build] of [['logowanie', skinLogin], ['panel', skinDashboard]] as const) {
        for (const bounds of MOCKUP_BOUNDS) {
          const label = `${skin}/${device}/${name} @${bounds.width}x${bounds.maxHeight}`;
          const visual = renderMockup({ ...ctx, skin }, build(device), bounds);
          verify(visual, bounds, label);
          assert.match(visual.description, /Logowanie|Panel/, label);
        }
      }
    }
  }
});

test('every skin lays out rows of phones and survives crowded screens', () => {
  for (const skin of visualSkins) {
    const skinCtx = { ...ctx, skin };
    for (const count of [1, 2, 3]) {
      verify(renderMockupRow(skinCtx, [loginScreen, gameScreen, profileScreen].slice(0, count), TALL), TALL, `${skin}: row of ${count}`);
    }
    for (const device of visualDevices) {
      verify(renderMockup(skinCtx, { ...everyElement, device }, WIDE), WIDE, `${skin}/${device}: every element`);
      verify(renderMockup(skinCtx, { ...everyElement, device }, HALF), HALF, `${skin}/${device}: every element in half width`);
      verify(renderMockup(skinCtx, mockup(device, '', []), WIDE), WIDE, `${skin}/${device}: empty screen`);
    }
  }
});

// The content stream of a fresh single-page document that received the given figures.
async function drawnContent(figures: Array<() => RenderedVisual>): Promise<string> {
  const { doc, chunks } = newDocument(false);
  figures.forEach((make, index) => make().draw(doc, 55, 40 + index * 3));
  const { pdf } = await finishDocument(doc, chunks);
  return pageContent(pdf.toString('latin1'));
}

test('a mockup without a skin, or with an unknown one, is drawn exactly like the clean skin', async () => {
  const figures = (context: VisualRenderContext): Array<() => RenderedVisual> => [
    ...mockupCases.flatMap(([, spec]) => MOCKUP_BOUNDS.map((bounds) => () => renderMockup(context, spec, bounds))),
    () => renderMockupRow(context, [loginScreen, gameScreen, profileScreen], TALL),
    () => renderMockupRow(context, [loginScreen, gameScreen], WIDE),
  ];
  const plain = await drawnContent(figures(ctx));
  assert.ok(plain.length > 50_000, 'the figures really were drawn');
  assert.equal(await drawnContent(figures({ ...ctx, skin: 'clean' })), plain, 'skin: clean');
  assert.equal(await drawnContent(figures({ ...ctx, skin: 'nieznany' as VisualSkin })), plain, 'unknown skin');
  assert.equal(await drawnContent(figures({ ...ctx, skin: undefined })), plain, 'skin: undefined');
});

test('every skin draws its own look', async () => {
  const contents = new Map<string, string>();
  for (const skin of visualSkins) {
    contents.set(skin, await drawnContent([() => renderMockup({ ...ctx, skin }, skinLogin('phone'), TALL)]));
  }
  assert.equal(new Set(contents.values()).size, visualSkins.length, 'no two skins produce the same drawing');
  const clean = contents.get('clean')!;
  for (const [skin, content] of contents) {
    if (skin !== 'clean') assert.ok(content.length > clean.length * 0.8, `${skin} is not a stripped-down copy of the clean look`);
  }
});

test('the browser frame shows a neutral address and the TV frame a gamepad hint bar', () => {
  const browser = verify(renderMockup(ctx, skinLogin('browser'), WIDE), WIDE, 'browser frame').map((item) => item.text);
  assert.ok(browser.includes('app.example.com'), 'a neutral address, never a real brand');
  assert.ok(browser.includes('/logowanie-do-krolestwa'), 'the path is the slug of the screen title');
  assert.ok(browser.includes('Logowanie do królestwa'), 'the tab shows the page title');
  const tv = verify(renderMockup(ctx, skinLogin('tv'), WIDE), WIDE, 'tv frame').map((item) => item.text);
  assert.ok(tv.some((text) => text.includes('Wybierz')) && tv.some((text) => text.includes('Wstecz')), `hint bar: ${tv.join(' | ')}`);
  const phone = verify(renderMockup(ctx, skinLogin('phone'), WIDE), WIDE, 'phone frame').map((item) => item.text);
  assert.ok(!phone.includes('app.example.com') && !phone.some((text) => text.includes('Wybierz')), 'other frames stay free of browser and TV chrome');
});

test('browser and TV frames also take the width of a half column and a tall bound', () => {
  for (const device of ['browser', 'tv'] as const) {
    const wide = renderMockup(ctx, skinDashboard(device), WIDE);
    const half = renderMockup(ctx, skinDashboard(device), HALF);
    assert.ok(wide.width > 250, `${device}: wide frame is ${wide.width}`);
    assert.ok(half.width <= HALF.width && half.height <= HALF.maxHeight, `${device}: half frame is ${half.width}x${half.height}`);
  }
});

test('an unknown device is drawn as a desktop window, never as a phone', async () => {
  const unknown = { ...skinDashboard('desktop'), device: 'hologram' } as unknown as MockupSpec;
  const missing = { ...skinDashboard('desktop'), device: undefined } as unknown as MockupSpec;
  const desktop = await drawnContent([() => renderMockup(ctx, skinDashboard('desktop'), WIDE)]);
  assert.equal(await drawnContent([() => renderMockup(ctx, unknown, WIDE)]), desktop, 'unknown device string');
  assert.equal(await drawnContent([() => renderMockup(ctx, missing, WIDE)]), desktop, 'missing device');
  assert.notEqual(await drawnContent([() => renderMockup(ctx, skinDashboard('phone'), WIDE)]), desktop);
  assert.equal(renderMockup(ctx, unknown, WIDE).width, renderMockup(ctx, skinDashboard('desktop'), WIDE).width);
});

test('the device frames differ from each other', async () => {
  const contents = new Set<string>();
  for (const device of visualDevices) contents.add(await drawnContent([() => renderMockup(ctx, skinDashboard(device), WIDE)]));
  assert.equal(contents.size, visualDevices.length);
});

// ---- schemas -----------------------------------------------------------------------------------

const validMockup = (id: string, device: string = 'phone') => ({
  id, title: 'Ekran logowania', caption: 'Makieta ekranu logowania gracza.', device, screenTitle: 'Logowanie',
  elements: [el('heading', 'Zaloguj się'), el('button', 'Dalej', { variant: 'primary' })],
});
const validDiagram = (id: string) => ({
  id, kind: 'flow' as const, title: 'Proces logowania', caption: 'Przepływ logowania użytkownika do systemu.', direction: 'LR' as const,
  nodes: [n('start', 'Start'), n('koniec', 'Koniec')], edges: [e('start', 'koniec')],
});
const validChart = (id: string) => ({
  id, kind: 'bar' as const, title: 'Wypożyczenia', caption: 'Liczba wypożyczeń w kolejnych miesiącach.', unit: 'szt.',
  labels: ['Sty', 'Lut'], series: [{ name: 'Seria', values: [1, 2] }], illustrative: true,
});
const validTable = (id: string, columns = 3, rows = 3, cell = 'wartość') => ({
  id, title: 'Budynki miejskie', caption: 'Zestawienie budynków miejskich z kosztami.',
  columns: Array.from({ length: columns }, (_, index) => `Kolumna ${index + 1}`),
  rows: Array.from({ length: rows }, () => Array.from({ length: columns }, () => cell)),
});
const ids = (prefix: string, count: number): string[] => Array.from({ length: count }, (_, index) => `${prefix}-${index + 1}`);
const visualsOf = (counts: { diagrams: number; mockups: number; charts: number; tables: number }) => ({
  diagrams: ids('diagram', counts.diagrams).map(validDiagram),
  mockups: ids('makieta', counts.mockups).map((id) => validMockup(id)),
  charts: ids('wykres', counts.charts).map(validChart),
  tables: ids('tabela', counts.tables).map((id) => validTable(id, 8, 24)),
});

test('the mockup schema accepts every device frame, including the four used by documents saved before', () => {
  for (const device of visualDevices) assert.ok(mockupSchema.safeParse(validMockup('ekran-a', device)).success, device);
  for (const legacy of ['phone', 'tablet', 'desktop', 'terminal']) assert.ok(mockupSchema.safeParse(validMockup('ekran-a', legacy)).success, legacy);
  for (const added of ['browser', 'tv']) assert.ok((visualDevices as readonly string[]).includes(added), added);
  assert.ok(!mockupSchema.safeParse(validMockup('ekran-a', 'hologram')).success);
  assert.ok(!mockupSchema.safeParse(validMockup('ekran-a', '')).success);
});

test('a visuals document saved with the old limits and devices still parses', () => {
  const legacy = {
    diagrams: ids('diagram', 2).map(validDiagram),
    mockups: ['phone', 'tablet', 'desktop', 'terminal'].map((device) => validMockup(`makieta-${device}`, device)),
    charts: ids('wykres', 2).map(validChart),
    tables: ids('tabela', 3).map((id) => validTable(id, 6, 14)),
  };
  assert.ok(projectBriefVisualsSchema.safeParse(legacy).success);
  assert.ok(projectBriefVisualsSchema.safeParse({ diagrams: [], mockups: [], charts: [], tables: [] }).success);
});

test('visual counts, table columns and rows have no fixed output cap', () => {
  const many = visualsOf({ diagrams: 5, mockups: 7, charts: 4, tables: 6 });
  const parsed = projectBriefVisualsSchema.safeParse(many);
  assert.ok(parsed.success, parsed.success ? '' : JSON.stringify(parsed.error.issues.slice(0, 2)));
  assert.ok(visualTableSchema.safeParse(validTable('tabela-a', 9, 30)).success);
});

test('tables require at least two columns and rows without truncating long cell text', () => {
  const accepts = (table: unknown): boolean => visualTableSchema.safeParse(table).success;
  assert.ok(accepts(validTable('tabela-a', 9, 30)));
  assert.ok(accepts(validTable('tabela-a', 2, 2)));
  assert.ok(accepts(validTable('tabela-a', 9, 30, 'x'.repeat(1000))));
  assert.ok(!accepts(validTable('tabela-a', 1, 5)), '1 column');
  assert.ok(!accepts(validTable('tabela-a', 3, 1)), '1 row');
});

// Walks a JSON schema and checks what OpenAI strict structured outputs demand.
function assertStrictJsonSchema(node: unknown, path: string): void {
  if (Array.isArray(node)) {
    node.forEach((item, index) => assertStrictJsonSchema(item, `${path}[${index}]`));
    return;
  }
  if (typeof node !== 'object' || node === null) return;
  const schema = node as Record<string, unknown>;
  assert.ok(!('default' in schema), `${path}: no defaults`);
  assert.ok(!('$ref' in schema) && !('oneOf' in schema) && !('allOf' in schema), `${path}: no references or unions`);
  if (schema.type === 'object') {
    const properties = Object.keys((schema.properties ?? {}) as Record<string, unknown>).sort();
    assert.equal(schema.additionalProperties, false, `${path}: additionalProperties must be false`);
    assert.deepEqual([...((schema.required ?? []) as string[])].sort(), properties, `${path}: every property is required`);
  }
  for (const [key, value] of Object.entries(schema)) assertStrictJsonSchema(value, `${path}.${key}`);
}

type JsonBounds = { minItems?: number; maxItems?: number; maxLength?: number; items?: JsonBounds };

test('the visuals schema stays compatible with strict structured outputs without count caps', () => {
  const json = z.toJSONSchema(projectBriefVisualsSchema) as Record<string, unknown>;
  assertStrictJsonSchema(json, '$');
  const properties = json.properties as Record<string, { maxItems: number; items: { properties: Record<string, Record<string, unknown>> } }>;
  assert.ok(['diagrams', 'mockups', 'charts', 'tables'].every((key) => properties[key]!.maxItems === undefined));
  const mockupProps = properties.mockups!.items.properties;
  assert.deepEqual(mockupProps.device!.enum, [...visualDevices]);
  const tableProps = properties.tables!.items.properties as Record<string, JsonBounds>;
  assert.equal(tableProps.columns!.minItems, 2);
  assert.equal(tableProps.columns!.maxItems, undefined);
  assert.equal(tableProps.rows!.minItems, 2);
  assert.equal(tableProps.rows!.maxItems, undefined);
  assert.equal(tableProps.rows!.items!.minItems, 2);
  assert.equal(tableProps.rows!.items!.maxItems, undefined);
  assert.equal(tableProps.rows!.items!.items!.maxLength, undefined);
});

test('normalising keeps every row and full cell text, and pads short rows to the columns', () => {
  const table = validTable('tabela-a', 9, 30, 'x'.repeat(1000));
  const sloppy = {
    ...table,
    rows: table.rows.map((row, index) => (index === 0 ? row.slice(0, 5) : index === 1 ? [`  ${'y'.repeat(300)}  `, ...row.slice(1)] : row)),
  };
  const normalised = normalizeProjectBriefVisuals({ ...visualsOf({ diagrams: 0, mockups: 0, charts: 0, tables: 0 }), tables: [sloppy] } as ProjectBriefVisuals);
  const rows = normalised.tables[0]!.rows;
  assert.equal(rows.length, 30);
  assert.ok(rows.every((row) => row.length === 9), 'every row has one cell per column');
  assert.deepEqual(rows[0]!.slice(5), ['', '', '', ''], 'missing cells are empty');
  assert.equal(rows[1]![0], 'y'.repeat(300), 'long cells are preserved');
  assert.equal(rows[2]![0], 'x'.repeat(1000), 'full cell text is preserved');
});

// Must stay the last test: it finishes the document that received every figure painted above.
test('all figures painted above form one valid single-page PDF', async () => {
  const { pdf, pages } = await finishDocument(shared.doc, shared.chunks);
  assert.equal(pdf.subarray(0, 5).toString('latin1'), '%PDF-');
  assert.equal(pages, 1, 'no figure may trigger automatic pagination');
  assert.ok(pdf.length > 10_000);
});
