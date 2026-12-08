import assert from 'node:assert/strict';
import test from 'node:test';
import { deflateSync } from 'node:zlib';
import { PDFArray, PDFDict, PDFDocument, PDFHexString, PDFName, PDFNumber, PDFString } from 'pdf-lib';
import PDFKitDocument from 'pdfkit';
import { renderProjectBriefDocument, renderProjectBriefPdfBuffer } from './project-brief-document.ts';
import { developerDocumentSnapshotSchema, renderProjectBriefDeveloperPdfs, renderProjectBriefDeveloperSnapshot, saveProjectBriefDeveloperPdfs } from './project-brief-developer-documents.ts';
import type { Prisma } from '../generated/prisma/client.ts';
import type { BriefDocumentInput, BriefDocumentSection } from './project-brief-document.ts';
import { emptyProjectBriefLayout, projectBriefLayoutSchema, readDocumentText } from './project-brief-edits.ts';
import type { ProjectBriefInsert, ProjectBriefLayout } from './project-brief-edits.ts';
import { contentBottom, contentTop, pageGeometry } from './project-brief-layout.ts';
import type { BlockMapPayload } from './project-brief-layout.ts';
import type { ChartSpec, DiagramSpec, MockupSpec, ProjectBriefVisuals, VisualTableSpec } from './project-brief-visual-schemas.ts';

const pageWidth = pageGeometry.width;
const pageHeight = pageGeometry.height;
const contentRight = pageWidth - pageGeometry.right;
const orphanWarning = /dodanych elementów/;
const drawFailureWarning = 'Nie udało się narysować jednego z diagramów lub wykresów.';

test('developer PDFs retain survey decisions and return versioned project document identifiers', async () => {
  const documents = await renderProjectBriefDeveloperPdfs({
    ...buildInput(),
    surveyMetadata: { technologyPreferences: 'Godot i GDScript', gameModes: 'Kooperacja online dla dwóch graczy' },
  });

  assert.deepEqual(documents.map((item) => item.suffix), [
    'gdd-gameplay', 'architektura-techniczna', 'ui-input-dostepnosc', 'qa-build-release',
  ]);
  assert.match(documents[0]!.extractedText, /Kooperacja online dla dwóch graczy/);
  assert.match(documents[1]!.extractedText, /Silnik: Godot 4/);
  assert.match(documents[1]!.extractedText, /GDScript/);
  const selected = await renderProjectBriefDeveloperPdfs({
    ...buildInput(),
    surveyMetadata: { technologyPreferences: 'Godot i GDScript' },
  }, 'architektura-techniczna');
  assert.equal(selected.length, 1);
  assert.equal(selected[0]!.suffix, 'architektura-techniczna');
  assert.match(selected[0]!.extractedText, /GDScript/);
  const created: unknown[] = [];
  const createdFiles: unknown[] = [];
  const tx = {
    workspaceFile: { create: async ({ data }: any) => { createdFiles.push(data); return { id: `file-${createdFiles.length}`, filename: data.filename, sizeBytes: data.sizeBytes }; } },
    document: { create: async ({ data }: any) => { created.push(data); return { id: `document-${created.length}` }; } },
  } as unknown as Pick<Prisma.TransactionClient, 'workspaceFile' | 'document'>;
  const saved = await saveProjectBriefDeveloperPdfs(tx, { userId: 'user', projectId: 'project', teamId: null, projectBriefApprovalPending: true }, documents, Buffer.alloc(32, 7).toString('base64url'), buildInput().artworks.map((_, index) => ({ id: `art-${index}` })));
  assert.deepEqual(saved.map((item) => item.documentId), ['document-1', 'document-2', 'document-3', 'document-4']);
  assert.deepEqual(saved.map((item) => item.version), [1, 1, 1, 1]);
  assert.equal((created[0] as any).versions.create.version, 1);
  assert.equal((created[0] as any).projectBriefApprovalPending, true);
  assert.ok(createdFiles.every((file) => (file as any).projectBriefApprovalPending === true));
  assert.equal(saved[0]!.title, 'GDD — projekt rozgrywki');
  assert.ok(saved[0]!.snapshot.artworks.every((art) => art.fileId === `art-${art.index}`));
  const unspecified = await renderProjectBriefDeveloperPdfs({ ...buildInput(), surveyMetadata: { technologyPreferences: '', gameModes: '' } });
  assert.match(unspecified[0]!.extractedText, /Tryby gry i multiplayer: Nie określono/);
  assert.match(unspecified[1]!.extractedText, /Język programowania i preferencje technologiczne nie zostały określone/);
});

test('developer snapshots retain content independently and require their original artwork', async () => {
  const input = buildInput();
  const [original] = await renderProjectBriefDeveloperPdfs(input, 'gdd-gameplay');
  assert.ok(original);
  const snapshot = developerDocumentSnapshotSchema.parse(JSON.parse(JSON.stringify(original.snapshot)));
  input.sections[0]!.purpose = 'Zmieniona wspólna specyfikacja';
  const bytes = new Map(input.artworks.map((art, index) => [index, art.bytes]));
  const restored = await renderProjectBriefDeveloperSnapshot(snapshot, bytes);
  assert.equal(restored.extractedText, original.extractedText);
  assert.deepEqual(restored.blocks.blocks, original.blocks.blocks);
  assert.ok(snapshot.artworks.length > 0);
  await assert.rejects(renderProjectBriefDeveloperSnapshot(snapshot, new Map()), /Brakuje ilustracji PDF/);
});

test('planned additional PDFs contain their generated chapters and remain editable', async () => {
  const input = buildInput();
  assert.ok(input.specification);
  const plan = {
    ...input.specification,
    sections: input.sections.map((item, index) => ({
      id: `chapter-${index}`, name: item.name, scope: item.purpose, dependencies: [],
    })),
    additionalDocuments: [{
      suffix: 'extra-scenariusz', title: 'Scenariusz', purpose: 'Sceny i zakończenia.',
      sectionIds: ['chapter-1'],
    }],
  };
  const [document] = await renderProjectBriefDeveloperPdfs({ ...input, specification: plan }, 'extra-scenariusz');
  assert.ok(document);
  assert.match(document.filename, /extra-scenariusz\.pdf$/);
  assert.match(document.extractedText, /Kolejka rezerwacji/);
  assert.doesNotMatch(document.extractedText, /Wyszukiwarka pełnotekstowa/);
  assert.equal(developerDocumentSnapshotSchema.parse(document.snapshot).suffix, 'extra-scenariusz');
  const reopened = await renderProjectBriefDeveloperSnapshot(document.snapshot, new Map());
  assert.equal(reopened.extractedText, document.extractedText);
  await assert.rejects(renderProjectBriefDeveloperPdfs({
    ...input, sections: [], specification: plan,
  }, 'extra-scenariusz'), /Brakuje rozdziału/);
});

test('developer image follows its anchor, can be hidden and survives snapshot reload', async () => {
  const input = buildInput();
  const [original] = await renderProjectBriefDeveloperPdfs(input, 'architektura-techniczna');
  assert.ok(original);
  const target = original.blocks.blocks.find((block) => block.kind === 'paragraph');
  assert.ok(target);
  const image = solidPng(8, [30, 70, 120]);
  const added = {
    ...original.snapshot,
    images: [{ fileId: 'c123456789012345678901234', after: target.id, name: 'obraz.png' }],
  };
  const bytes = new Map([[added.images[0]!.fileId, image]]);
  const rendered = await renderProjectBriefDeveloperSnapshot(added, new Map(), undefined, bytes);
  const anchorIndex = rendered.blocks.blocks.findIndex((block) => block.id === target.id);
  assert.equal(rendered.blocks.blocks[anchorIndex + 1]?.id, `image-${added.images[0]!.fileId}`);
  assert.equal(rendered.blocks.blocks[anchorIndex + 1]?.removable, true);
  assert.ok(rendered.pdf.includes(Buffer.from('/Subtype /Image')));
  const restored = developerDocumentSnapshotSchema.parse(JSON.parse(JSON.stringify(added)));
  assert.deepEqual(restored.images, added.images);
  const hidden = await renderProjectBriefDeveloperSnapshot({
    ...restored, layout: { ...restored.layout, hidden: [`image-${added.images[0]!.fileId}`] },
  }, new Map(), undefined, bytes);
  assert.ok(hidden.blocks.hidden.some((block) => block.id === `image-${added.images[0]!.fileId}`));
  assert.ok(!hidden.blocks.blocks.some((block) => block.id === `image-${added.images[0]!.fileId}`));
  await assert.rejects(renderProjectBriefDeveloperSnapshot(restored, new Map()), /Brakuje zdjęcia PDF/);
});

test('developer PDF layout overrides and block maps are isolated per document', async () => {
  const input = buildInput();
  const baseline = await renderProjectBriefDeveloperPdfs(input);
  const target = baseline[0]!.blocks.blocks.find((block) =>
    block.kind === 'paragraph' && block.text.trim().length > 0,
  );
  assert.ok(target);
  assert.ok(target.aiTarget);
  const revised = await renderProjectBriefDeveloperPdfs(input, undefined, {
    'gdd-gameplay': {
      text: { [target.id]: 'Niezależna poprawka dokumentu GDD.' },
      style: { [target.id]: { bold: true } },
      hidden: [],
      inserts: [],
    },
  });
  const changed = revised[0]!.blocks.blocks.find((block) => block.id === target.id);
  assert.equal(changed?.text, 'Niezależna poprawka dokumentu GDD.');
  assert.equal(changed?.style.bold, true);
  assert.match(revised[0]!.extractedText, /Niezależna poprawka dokumentu GDD/);
  assert.deepEqual(revised.slice(1).map((document) => document.extractedText),
    baseline.slice(1).map((document) => document.extractedText));
});

test('developer PDFs embed the appropriate concept arts in their assigned sections', async () => {
  const input = buildInput();
  input.artworks = [
    { kind: 'building', title: 'Biblioteka', description: `Rozdział: ${input.sections[0]!.name}. Budynek.`, bytes: solidPng(8, [30, 70, 120]) },
    { kind: 'interface', title: 'Ekran rezerwacji', description: `Rozdział: ${input.sections[1]!.name}. Ekran.`, bytes: solidPng(8, [120, 70, 30]) },
  ];
  const [gdd] = await renderProjectBriefDeveloperPdfs(input, 'gdd-gameplay');
  const [ui] = await renderProjectBriefDeveloperPdfs(input, 'ui-input-dostepnosc');
  assert.ok(gdd && ui);
  assert.match(gdd.pdf.toString('latin1'), /\/Subtype \/Image/);
  assert.match(ui.pdf.toString('latin1'), /\/Subtype \/Image/);
  assert.match(gdd.extractedText, /Biblioteka/);
  assert.doesNotMatch(gdd.extractedText, /Ekran rezerwacji/);
  assert.match(ui.extractedText, /Ekran rezerwacji/);
});

type Block = BlockMapPayload['blocks'][number];

// ---- fixture -----------------------------------------------------------------------------------

const crcTable = Array.from({ length: 256 }, (_unused, n) => {
  let value = n;
  for (let bit = 0; bit < 8; bit += 1) value = value & 1 ? 0xedb88320 ^ (value >>> 1) : value >>> 1;
  return value >>> 0;
});

function crc32(data: Buffer): number {
  let crc = 0xffffffff;
  for (const byte of data) crc = crcTable[(crc ^ byte) & 0xff] ^ (crc >>> 8);
  return (crc ^ 0xffffffff) >>> 0;
}

// A plain-colour truecolour PNG, built by hand so the artworks need no image tooling.
function solidPng(size: number, [red, green, blue]: [number, number, number]): Buffer {
  const chunk = (type: string, data: Buffer): Buffer => {
    const head = Buffer.alloc(8);
    head.writeUInt32BE(data.length, 0);
    head.write(type, 4, 'ascii');
    const crc = Buffer.alloc(4);
    crc.writeUInt32BE(crc32(Buffer.concat([head.subarray(4), data])), 0);
    return Buffer.concat([head, data, crc]);
  };
  const header = Buffer.alloc(13);
  header.writeUInt32BE(size, 0);
  header.writeUInt32BE(size, 4);
  header[8] = 8;
  header[9] = 2;
  const row = Buffer.alloc(1 + size * 3);
  for (let x = 0; x < size; x += 1) {
    row[1 + x * 3] = red;
    row[2 + x * 3] = green;
    row[3 + x * 3] = blue;
  }
  const raw = Buffer.concat(Array.from({ length: size }, () => row));
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', header), chunk('IDAT', deflateSync(raw)), chunk('IEND', Buffer.alloc(0)),
  ]);
}

const section = (
  name: string, purpose: string, userExperience: string, interfaceDescription: string,
  components: [string, string][], steps: [string, string][], risks: string[], tests: string[],
): BriefDocumentSection => ({
  name, purpose, userExperience, interfaceDescription,
  components: components.map(([componentName, description]) => ({ name: componentName, description })),
  steps: steps.map(([title, details]) => ({ title, details })),
  risks, tests,
});

function buildInput(): BriefDocumentInput {
  const sections = [
    section(
      'Katalog książek i wyszukiwarka',
      'Rozdział opisuje katalog zbiorów biblioteki oraz wyszukiwarkę, dzięki której czytelnik w kilka sekund znajduje książkę po tytule, autorze lub temacie i widzi, czy egzemplarz jest dostępny.',
      'Czytelnik otwiera aplikację i od razu widzi pole wyszukiwania oraz listę nowości. Po wpisaniu kilku liter pojawiają się podpowiedzi, a wyniki można zawęzić filtrami: gatunek, język i dostępność. Karta książki pokazuje okładkę, opis, liczbę egzemplarzy i przycisk rezerwacji.',
      'Ekran główny zawiera wyszukiwarkę na górze, poziomą listę nowości oraz kategorie w formie kafelków. Lista wyników używa kart z okładką, tytułem i znacznikiem dostępności, a filtry otwierają się w dolnym arkuszu. Karta książki ma stały przycisk rezerwacji w dolnej części ekranu.',
      [
        ['Wyszukiwarka pełnotekstowa', 'Indeks tytułów, autorów i słów kluczowych z tolerancją na literówki oraz podpowiedziami w czasie pisania.'],
        ['Karta książki', 'Widok szczegółów z okładką, opisem, dostępnością egzemplarzy i akcją rezerwacji.'],
        ['Filtry katalogu', 'Zestaw filtrów gatunku, języka i dostępności zapamiętywany między sesjami.'],
      ],
      [
        ['Model danych katalogu', 'Zaprojektować tabele książek, egzemplarzy, autorów i kategorii oraz zaimportować istniejący spis zbiorów z arkusza CSV.'],
        ['Wyszukiwarka i filtry', 'Zbudować indeks wyszukiwania, endpoint zapytań z paginacją oraz filtry; dodać obsługę polskich znaków diakrytycznych.'],
        ['Ekrany katalogu', 'Zaimplementować listę wyników, kartę książki i stany pustych wyników zgodnie z systemem wizualnym.'],
      ],
      [
        'Niepełne lub zduplikowane rekordy w importowanym spisie zbiorów mogą pogorszyć jakość wyszukiwania.',
        'Wolne zapytania przy kilkudziesięciu tysiącach rekordów na tanim hostingu.',
      ],
      [
        'Wyszukanie książki po fragmencie tytułu z literówką zwraca właściwą pozycję w pierwszej piątce wyników.',
        'Filtr dostępności ukrywa pozycje, których wszystkie egzemplarze są wypożyczone.',
      ],
    ),
    section(
      'Rezerwacje i wypożyczenia',
      'Rozdział obejmuje rezerwowanie książek, odbiór w bibliotece, rejestrację wypożyczeń oraz przedłużanie terminów, tak aby czytelnik zawsze znał termin zwrotu.',
      'Czytelnik rezerwuje dostępny egzemplarz jednym dotknięciem i dostaje potwierdzenie z terminem odbioru. W zakładce Moje książki widzi aktualne wypożyczenia z licznikiem dni do zwrotu oraz może jednorazowo przedłużyć termin, o ile nikt inny nie czeka w kolejce.',
      'Zakładka Moje książki dzieli się na trzy listy: rezerwacje, wypożyczone i historia. Każda pozycja ma kolorowy znacznik terminu, a przycisk przedłużenia jest nieaktywny z krótkim wyjaśnieniem, gdy kolejka nie pozwala na wydłużenie.',
      [
        ['Kolejka rezerwacji', 'Mechanizm porządkujący oczekujących czytelników i przydzielający zwrócone egzemplarze według kolejności zgłoszeń.'],
        ['Rejestr wypożyczeń', 'Zapis wypożyczeń i zwrotów z terminami oraz historią zmian dostępny dla bibliotekarza.'],
      ],
      [
        ['Reguły rezerwacji', 'Opisać limity egzemplarzy na czytelnika, czas ważności rezerwacji i zasady przedłużania terminów zwrotu.'],
        ['Obsługa kolejki', 'Zaimplementować przydział zwróconych egzemplarzy oraz automatyczne wygasanie nieodebranych rezerwacji.'],
        ['Widok Moje książki', 'Zbudować trzy listy z licznikami dni oraz akcję przedłużenia wraz z komunikatami o przyczynach odmowy.'],
      ],
      ['Równoległe rezerwacje ostatniego egzemplarza mogą doprowadzić do podwójnego przydziału.'],
      [
        'Dwie jednoczesne rezerwacje ostatniego egzemplarza kończą się przydziałem tylko jednemu czytelnikowi.',
        'Nieodebrana rezerwacja wygasa po trzech dniach i egzemplarz trafia do następnej osoby w kolejce.',
      ],
    ),
    section(
      'Konta czytelników i powiadomienia',
      'Rozdział opisuje rejestrację czytelników, logowanie oraz powiadomienia o terminach zwrotu, dostępności zarezerwowanych książek i zmianach w regulaminie.',
      'Nowy czytelnik zakłada konto numerem karty bibliotecznej i adresem e-mail, a potwierdza je linkiem. W ustawieniach wybiera kanały powiadomień i godzinę wysyłki, a przed terminem zwrotu dostaje przypomnienie z przyciskiem przedłużenia.',
      'Formularz rejestracji ma trzy pola i jasne komunikaty błędów pod każdym z nich. Ekran ustawień powiadomień zawiera przełączniki kanałów, wybór godziny oraz podgląd przykładowej wiadomości, aby czytelnik wiedział, co otrzyma.',
      [
        ['Rejestracja i logowanie', 'Formularze z walidacją numeru karty, potwierdzeniem adresu e-mail i odzyskiwaniem hasła.'],
        ['Centrum powiadomień', 'Kolejka wiadomości e-mail i push z szablonami, harmonogramem wysyłki i ponawianiem po błędzie.'],
      ],
      [
        ['Konta i uwierzytelnianie', 'Wdrożyć rejestrację, logowanie z ograniczeniem prób oraz bezpieczne przechowywanie haseł.'],
        ['Szablony wiadomości', 'Przygotować polskie szablony przypomnień i potwierdzeń z poprawną odmianą liczebników dni.'],
        ['Harmonogram wysyłki', 'Dodać zadania cykliczne wysyłające przypomnienia o wybranej godzinie z uwzględnieniem strefy czasowej.'],
      ],
      ['Zbyt częste przypomnienia mogą zniechęcić czytelników do włączenia powiadomień.'],
      [
        'Czytelnik bez potwierdzonego adresu e-mail nie otrzymuje powiadomień, a aplikacja pokazuje prośbę o potwierdzenie.',
        'Zmiana godziny wysyłki w ustawieniach obowiązuje od następnego dnia roboczego.',
      ],
    ),
    section(
      'Panel bibliotekarza i raporty',
      'Rozdział opisuje panel WWW dla bibliotekarzy: obsługę wypożyczeń przy ladzie, zarządzanie zbiorami oraz raporty o czytelnictwie i zaległościach.',
      'Bibliotekarz skanuje kartę czytelnika i kody książek, a system od razu pokazuje stan konta oraz ostrzega o zaległościach. Raporty miesięczne generują się jednym kliknięciem i można je pobrać jako arkusz lub dokument PDF.',
      'Panel ma układ z bocznym menu i trzema widokami: Lada, Zbiory i Raporty. Widok Lada jest zoptymalizowany pod skaner kodów kreskowych i działa bez myszy, a raporty prezentują wykresy z możliwością eksportu.',
      [
        ['Widok Lada', 'Szybka rejestracja wypożyczeń i zwrotów z obsługą skanera kodów kreskowych i skrótów klawiaturowych.'],
        ['Generator raportów', 'Zestawienia czytelnictwa, zaległości i najpopularniejszych tytułów z eksportem do arkusza i PDF.'],
      ],
      [
        ['Widok Lada', 'Zaimplementować rejestrację wypożyczeń i zwrotów ze skanera, z potwierdzeniem dźwiękowym i obsługą błędów.'],
        ['Zarządzanie zbiorami', 'Dodać edycję kart książek, egzemplarzy i kategorii wraz z historią zmian.'],
        ['Raporty miesięczne', 'Przygotować zapytania agregujące, wykresy oraz eksport raportów do arkusza i dokumentu PDF.'],
      ],
      ['Zbyt szerokie uprawnienia bibliotekarzy mogą umożliwić przypadkową edycję cudzych kont.'],
      [
        'Skan karty czytelnika z zaległościami wyświetla ostrzeżenie przed rejestracją nowego wypożyczenia.',
        'Raport miesięczny zawiera te same sumy co zestawienie w rejestrze wypożyczeń.',
      ],
    ),
  ];
  return {
    projectName: 'Biblioteka Osiedlowa — „Czytelnia”',
    repository: 'osiedle/biblioteka',
    summary: 'Aplikacja dla małej biblioteki osiedlowej, która pozwala czytelnikom przeglądać katalog, rezerwować książki i śledzić terminy zwrotów, a bibliotekarzom prowadzić wypożyczenia oraz raporty bez papierowych kart.',
    designSystem: 'Interfejs w ciepłej, spokojnej palecie: granat #1E3A8A jako kolor główny, szałwiowa zieleń #5F8F6B dla potwierdzeń, bursztyn #F59E0B dla ostrzeżeń oraz jasne tło #F8FAFC. Nagłówki w kroju szeryfowym, treść w bezszeryfowym o wysokim kontraście, zaokrąglone karty z delikatnym cieniem i duże pola dotykowe.',
    sections,
    artworks: [
      { kind: 'interface', title: 'Ekran katalogu', description: 'Makieta ekranu głównego z wyszukiwarką, nowościami i kafelkami kategorii.', bytes: solidPng(64, [30, 58, 138]) },
      { kind: 'object', title: 'Karta biblioteczna', description: 'Plastikowa karta czytelnika z kodem kreskowym i logo biblioteki osiedlowej.', bytes: solidPng(64, [95, 143, 107]) },
      { kind: 'environment', title: 'Czytelnia', description: 'Jasne wnętrze osiedlowej czytelni z regałami, miękkimi fotelami i stołami do nauki.', bytes: solidPng(64, [245, 158, 11]) },
    ],
    citations: [
      { title: 'Standardy dostępności cyfrowej', url: 'https://www.gov.pl/web/dostepnosc-cyfrowa' },
      { title: 'Wytyczne WCAG 2.2', url: 'https://www.w3.org/TR/WCAG22/' },
      { title: 'Biblioteka Narodowa — opisy bibliograficzne', url: 'https://www.bn.org.pl/' },
    ],
    researchEvidence: [{
      title: 'Dobre praktyki projektowania aplikacji bibliotecznych',
      url: 'https://example.org/praktyki-bibliotek',
      attribution: 'Autor: Jan Kowalski, licencja CC BY 4.0',
      excerpt: 'Czytelnicy najczęściej porzucają wyszukiwanie, gdy pierwsza strona wyników nie zawiera właściwej pozycji.',
    }],
    specification: {
      sections: [
        { id: 'm01', name: sections[0].name, scope: 'Katalog zbiorów i wyszukiwarka.', dependencies: [] },
        { id: 'm02', name: sections[1].name, scope: 'Rezerwacje, kolejka i wypożyczenia.', dependencies: ['m01'] },
        { id: 'm03', name: sections[2].name, scope: 'Konta czytelników i powiadomienia.', dependencies: ['m01'] },
        { id: 'm04', name: sections[3].name, scope: 'Panel bibliotekarza i raporty.', dependencies: ['m02', 'm03'] },
      ],
      assumptions: [
        'Biblioteka ma do dwudziestu tysięcy pozycji i jednego bibliotekarza przy ladzie.',
        'Czytelnicy korzystają głównie z telefonów z Androidem i iOS.',
      ],
      decisions: [
        { decision: 'Rezerwacje obsługujemy w kolejce według kolejności zgłoszeń.', rationale: 'To najprostsza i najbardziej przejrzysta zasada dla czytelników.', source: 'user' },
        { decision: 'Powiadomienia wysyłamy w e-mailu i jako push.', rationale: 'Dwa kanały zwiększają szansę, że czytelnik zwróci książkę na czas.', source: 'ai' },
      ],
      technicalOverview: {
        platforms: 'Web',
        engine: 'Godot 4',
        client: 'TypeScript',
        backend: 'Node.js',
        database: 'PostgreSQL',
        hosting: 'Kontenery w chmurze',
        decisionStatus: 'recommended',
        rationale: 'Zestaw do potwierdzenia po prototypie i próbach obciążeniowych.',
      },
    },
    quality: {
      status: 'needs_review',
      findings: ['Brakuje opisu importu istniejącego spisu zbiorów w rozdziale o katalogu.', 'Rozdział o powiadomieniach nie opisuje wyciszania wiadomości w nocy.'],
      unresolvedRisks: ['Nie ustalono, kto ponosi odpowiedzialność za dane osobowe czytelników.'],
      reviewers: [
        { role: 'critic', status: 'needs_review', findings: ['Zakres panelu bibliotekarza jest szerszy niż budżet.'], unresolvedRisks: [] },
        { role: 'consistency', status: 'passed', findings: [], unresolvedRisks: [] },
        { role: 'scenario', status: 'needs_review', findings: ['Brakuje scenariusza zwrotu książki po terminie.'], unresolvedRisks: ['Opłaty za przetrzymanie nie są opisane.'] },
        { role: 'technical', status: 'passed', findings: [], unresolvedRisks: [] },
      ],
      repairs: [{ sectionId: 'm02', sectionName: sections[1].name }],
    },
    mode: { label: 'Rozszerzona', targetPages: 30 },
    generatedAt: new Date('2025-03-04T05:06:07.000Z'),
  };
}

// One chapter, no optional parts; the project name carries control characters on purpose.
function minimalInput(): BriefDocumentInput {
  const full = buildInput();
  const [first] = full.sections;
  return {
    ...full,
    projectName: 'Mała\tbiblioteka\u0007 „Czytelnia”\n',
    repository: null,
    sections: [{ ...first, steps: [{ ...first.steps[0], title: '1. Model danych katalogu' }, ...first.steps.slice(1)] }],
    artworks: [],
    citations: [],
    researchEvidence: [],
    specification: null,
    quality: null,
    mode: null,
    visuals: [null],
  };
}

function mockup(id: string, device: MockupSpec['device'], title: string): MockupSpec {
  return {
    id, title, device, screenTitle: 'Czytelnia',
    caption: 'Makieta ekranu głównego pokazująca wyszukiwarkę i listę nowości.',
    elements: [
      { type: 'search', label: 'Szukaj książek', value: '', items: [], variant: '' },
      { type: 'heading', label: 'Nowości', value: '', items: [], variant: '' },
      { type: 'cards', label: '', value: '', items: ['Lalka', 'Quo vadis', 'Pan Tadeusz'], variant: '' },
      { type: 'button', label: 'Zarezerwuj', value: '', items: [], variant: 'primary' },
    ],
  };
}

function chart(id: string, kind: ChartSpec['kind'], overrides: Partial<ChartSpec> = {}): ChartSpec {
  return {
    id, kind, title: 'Wypożyczenia w ostatnich miesiącach', unit: 'szt.', illustrative: true,
    caption: 'Liczba wypożyczeń w kolejnych miesiącach (dane poglądowe).',
    labels: ['Sty', 'Lut', 'Mar', 'Kwi'],
    series: [{ name: 'Wypożyczenia', values: [120, 150, 170, 210] }],
    ...overrides,
  };
}

function visualTable(id: string, overrides: Partial<VisualTableSpec> = {}): VisualTableSpec {
  return {
    id, title: 'Zakres wyszukiwania', caption: 'Pola przeszukiwane przez wyszukiwarkę oraz ich waga.',
    columns: ['Pole', 'Waga', 'Uwagi'],
    rows: [['Tytuł', '3', 'Z tolerancją literówek'], ['Autor', '2', 'Nazwisko i imię'], ['Temat', '1', 'Słowa kluczowe']],
    ...overrides,
  };
}

const mockupBlockId = (id: string): string => `sections.0.visual.mockup.${id}`;
const chartBlockId = (id: string): string => `sections.0.visual.chart.${id}`;
const tableBlockId = (id: string): string => `sections.0.visual.table.${id}`;

function visualsInput(): BriefDocumentInput {
  const broken = mockup('ekran-zepsuty', 'desktop', 'Makieta ze zepsutym polem');
  Object.defineProperty(broken, 'screenTitle', {
    get(): string {
      throw new Error('screenTitle cannot be read');
    },
  });
  const visuals: ProjectBriefVisuals = {
    diagrams: [],
    mockups: [mockup('ekran-glowny', 'phone', 'Ekran główny aplikacji'), mockup('ekran-tablet', 'tablet', 'Ekran na tablecie'), broken],
    charts: [
      chart('wypozyczenia', 'bar'),
      chart('dane-nieregularne', 'line', {
        title: 'Dane nieregularne',
        series: [{ name: 'A', values: [Number.NaN, Number.POSITIVE_INFINITY, 3, 4, 5, 6, 7] }, { name: 'B', values: [1] }],
      }),
    ],
    tables: [
      visualTable('pola-wyszukiwania'),
      visualTable('tabela-nieregularna', { title: 'Tabela nieregularna', rows: [['Tytuł'], [], ['W'.repeat(2000), 'x', 'y']] }),
    ],
  };
  return {
    ...minimalInput(),
    projectName: 'Biblioteka Osiedlowa',
    visuals: [visuals],
    layout: {
      ...emptyProjectBriefLayout(),
      hidden: [mockupBlockId('ekran-tablet')],
      inserts: [{ id: 'ins-after-table-1', after: tableBlockId('pola-wyszukiwania'), kind: 'paragraph', text: 'Akapit po tabeli.' }],
    },
  };
}

// Each entry: the anchor an insert is attached to and the block that must directly precede the inserted block.
const sweepAnchors: [string, string][] = [
  ['cover.tagline', 'cover.tagline'],
  ['doc.toc.title', 'doc.toc.title'],
  ['doc.about.title', 'doc.about.title'],
  ['summary', 'summary'],
  ['doc.about.h.assumptions', 'doc.about.h.assumptions'],
  ['sections.0.name', 'sections.0.name'],
  ['sections.0.h.purpose', 'sections.0.h.purpose'],
  ['sections.0.components', 'sections.0.components.2.description'],
  ['sections.0.steps.0.title', 'sections.0.steps.0.details'],
  ['sections.0.risks.0', 'sections.0.risks.0'],
  ['designSystem', 'designSystem'],
  ['quality.status', 'quality.status'],
  ['research.intro', 'research.intro'],
  ['quality.reviewers', 'quality.reviewers.caption'],
  ['sections.0.h.artworks', 'sections.0.h.artworks'],
];
const sweepInsertId = (index: number): string => `ins-sweep-${String(index + 1).padStart(6, '0')}`;
const editedChapterName = 'Katalog zbiorów';
const editedPurpose = 'Rozdział opisuje rezerwacje oraz wypożyczenia książek w bibliotece osiedlowej i pilnuje terminów zwrotu.';

function editedLayout(): ProjectBriefLayout {
  const paragraph = (id: string, after: string, text: string): ProjectBriefInsert => ({ id, after, kind: 'paragraph', text });
  return {
    text: {
      'sections.0.name': editedChapterName,
      'sections.1.purpose': editedPurpose,
      'sections.2.risks.0': '  \n ',
      'doc.about.title': '   ',
      'sections.9.nope.text': 'Tekst bez miejsca w dokumencie.',
    },
    style: {
      summary: { size: 14, bold: true, color: '#AA0000', align: 'center' },
      'sections.9.nope.style': { bold: true },
    },
    hidden: ['sections.3.risks.0', 'sections.3.name', 'sections.9.nope.hidden'],
    inserts: [
      { ...paragraph('ins-paragraph-01', 'sections.1.purpose', 'Dodatkowy akapit po celu rozdziału o rezerwacjach.'), style: { italic: true, color: '#0F766E' } },
      paragraph('ins-chain-000001', 'ins-paragraph-01', 'Akapit zakotwiczony przy poprzedniej wstawce.'),
      { id: 'ins-heading-0001', after: 'sections.1.userExperience', kind: 'heading', text: 'Dodatkowy nagłówek ścieżki' },
      { id: 'ins-bullet-00001', after: 'sections.1.tests.0', kind: 'bullet', text: 'Dodatkowy test: rezerwacja bez konta jest odrzucana.' },
      { id: 'ins-pagebreak-01', after: 'sections.0.purpose', kind: 'pagebreak', text: '' },
      paragraph('ins-hidden-anch1', 'sections.3.risks.0', 'Wstawka po ukrytym ryzyku.'),
      paragraph('ins-orphan-00001', 'sections.9.nope', 'Wstawka bez miejsca zakotwiczenia.'),
      ...sweepAnchors.map(([after], index) => paragraph(sweepInsertId(index), after, `Wstawka testowa ${index + 1}`)),
    ],
  };
}

// ---- helpers -----------------------------------------------------------------------------------

function memo<T>(factory: () => Promise<T>): () => Promise<T> {
  let cached: Promise<T> | undefined;
  return () => (cached ??= factory());
}

function near(actual: number, expected: number, label: string, tolerance = 0.01): void {
  assert.ok(Math.abs(actual - expected) <= tolerance, `${label}: expected ${expected}, got ${actual}`);
}

const hasBlock = (map: BlockMapPayload, id: string): boolean => map.blocks.some((block) => block.id === id);

function blockOf(map: BlockMapPayload, id: string): Block {
  const block = map.blocks.find((candidate) => candidate.id === id);
  assert.ok(block, `block ${id} is missing from the block map`);
  return block;
}

function indexOfBlock(map: BlockMapPayload, id: string): number {
  const index = map.blocks.findIndex((block) => block.id === id);
  assert.ok(index >= 0, `block ${id} is missing from the block map`);
  return index;
}

const pageOf = (map: BlockMapPayload, id: string): number => blockOf(map, id).rects[0].page;

// Closest blocks around `id` in reading order, skipping user-inserted ones.
function neighbours(map: BlockMapPayload, id: string): { before: Block | undefined; after: Block | undefined } {
  const at = indexOfBlock(map, id);
  let before = at - 1;
  while (before >= 0 && map.blocks[before].inserted) before -= 1;
  let after = at + 1;
  while (after < map.blocks.length && map.blocks[after].inserted) after += 1;
  return { before: map.blocks[before], after: map.blocks[after] };
}

function assertInOrder(map: BlockMapPayload, ids: string[], label: string): void {
  const positions = ids.map((id) => indexOfBlock(map, id));
  positions.forEach((position, index) => {
    if (index > 0) assert.ok(position > positions[index - 1], `${label}: ${ids[index]} must come after ${ids[index - 1]}`);
  });
}

function assertBlockMapSound(map: BlockMapPayload, label: string): void {
  const seen = new Set<string>();
  for (const block of map.blocks) {
    assert.ok(!seen.has(block.id), `${label}: duplicate block id ${block.id}`);
    seen.add(block.id);
    assert.ok(block.rects.length > 0, `${label}: ${block.id} has no rect`);
    for (const rect of block.rects) {
      assert.ok(Number.isInteger(rect.page) && rect.page >= 1 && rect.page <= map.pages.length, `${label}: ${block.id} is on page ${rect.page}`);
      for (const value of [rect.x, rect.y, rect.w, rect.h]) {
        assert.ok(value >= 0 && value <= 1, `${label}: ${block.id} has a rect value outside 0..1 (${value})`);
      }
      assert.ok(rect.w > 0 && rect.h > 0, `${label}: ${block.id} has an empty rect`);
      assert.ok(rect.x + rect.w <= 1.0001 && rect.y + rect.h <= 1.0001, `${label}: ${block.id} sticks out of its page`);
    }
  }
  map.blocks.forEach((block, index) => {
    if (index === 0) return;
    const previous = map.blocks[index - 1].rects[0];
    const current = block.rects[0];
    assert.ok(
      current.page > previous.page || (current.page === previous.page && current.y >= previous.y),
      `${label}: ${block.id} is out of reading order`,
    );
  });
}

// Normalised rects are rounded to four decimals, hence the small tolerance (in points).
function assertInsideContentArea(map: BlockMapPayload, label: string, fromPage = 2, tolerance = 0.1): void {
  for (const block of map.blocks) {
    for (const rect of block.rects) {
      if (rect.page < fromPage) continue;
      const where = `${label}: ${block.id} on page ${rect.page}`;
      assert.ok(rect.x * pageWidth >= pageGeometry.left - tolerance, `${where}: left edge`);
      assert.ok((rect.x + rect.w) * pageWidth <= contentRight + tolerance, `${where}: right edge`);
      assert.ok(rect.y * pageHeight >= contentTop - tolerance, `${where}: top edge`);
      assert.ok((rect.y + rect.h) * pageHeight <= contentBottom + tolerance, `${where}: bottom edge (the footer zone)`);
    }
  }
}

// The lowest block of every page but the last: a heading there is cut off from the content it introduces.
// The table of contents is exempt because its rows are drawn by a block-less custom item.
function strandedHeadings(map: BlockMapPayload): string[] {
  const lowest = new Map<number, { block: Block; bottom: number }>();
  for (const block of map.blocks) {
    for (const rect of block.rects) {
      const current = lowest.get(rect.page);
      if (!current || rect.y + rect.h > current.bottom) lowest.set(rect.page, { block, bottom: rect.y + rect.h });
    }
  }
  return [...lowest]
    .filter(([page, { block }]) => (
      page < map.pages.length && (block.kind === 'heading' || block.kind === 'subheading') && block.id !== 'doc.toc.title'
    ))
    .map(([page, { block }]) => `${block.id}@${page}`);
}

// ---- recording of drawn text -------------------------------------------------------------------

type TextCall = { text: string; page: number };
type PatchablePrototype = {
  switchToPage(this: unknown, index: number): unknown;
  text(this: unknown, text: unknown, ...rest: unknown[]): unknown;
};

// The document renderer owns its pdfkit instance, so every text line really drawn (with its 1-based page)
// is recorded by wrapping the prototype for the duration of a single render.
async function withTextSpy<T>(run: () => Promise<T>): Promise<{ result: T; calls: TextCall[] }> {
  const prototype = PDFKitDocument.prototype as unknown as PatchablePrototype;
  const { switchToPage, text } = prototype;
  const calls: TextCall[] = [];
  let page = 0;
  prototype.switchToPage = function (this: unknown, index: number) {
    page = index;
    return switchToPage.call(this, index);
  };
  prototype.text = function (this: unknown, value: unknown, ...rest: unknown[]) {
    calls.push({ text: String(value), page: page + 1 });
    return text.call(this, value, ...rest);
  };
  try {
    return { result: await run(), calls };
  } finally {
    prototype.switchToPage = switchToPage;
    prototype.text = text;
  }
}

// Lines drawn on pages `firstPage`..`lastPage` (1-based), grouped by page and in drawing order.
const textsOnPage = (calls: TextCall[], firstPage: number, lastPage = firstPage): string[] => calls
  .filter((call) => call.page >= firstPage && call.page <= lastPage)
  .sort((left, right) => left.page - right.page)
  .map((call) => call.text);

// The overview ends where the first chapter begins; its module table may in principle continue on a following page.
const overviewModuleTexts = (calls: TextCall[], map: BlockMapPayload): string[] => textsOnPage(
  calls, pageOf(map, 'doc.overview.modules'), pageOf(map, 'sections.0.name') - 1,
);

function assertLabelled(texts: string[], label: string, value: string | RegExp): void {
  const at = texts.indexOf(label);
  assert.ok(at >= 0, `label ${label} was not drawn`);
  const around = [texts[at - 1], texts[at + 1]].filter((text): text is string => typeof text === 'string');
  const matches = (text: string): boolean => (typeof value === 'string' ? text === value : value.test(text));
  assert.ok(around.some(matches), `${label} is not drawn next to ${String(value)}: ${JSON.stringify(around)}`);
}

// ---- PDF structure helpers (pdf-lib) -----------------------------------------------------------

const loadPdf = (pdf: Buffer): Promise<PDFDocument> => PDFDocument.load(pdf, { updateMetadata: false });

function decodeText(value: unknown): string {
  return value instanceof PDFHexString || value instanceof PDFString ? value.decodeText() : String(value);
}

type OutlineNode = { title: string; page: number; children: OutlineNode[] };

function readOutline(pdf: PDFDocument): OutlineNode[] {
  const pages = pdf.getPages();
  const root = pdf.catalog.lookupMaybe(PDFName.of('Outlines'), PDFDict);
  const walk = (parent: PDFDict): OutlineNode[] => {
    const nodes: OutlineNode[] = [];
    let item = parent.lookupMaybe(PDFName.of('First'), PDFDict);
    while (item) {
      const destination = item.lookup(PDFName.of('Dest'));
      const target = destination instanceof PDFArray ? String(destination.get(0)) : '';
      nodes.push({
        title: decodeText(item.lookup(PDFName.of('Title'))),
        page: pages.findIndex((page) => String(page.ref) === target) + 1,
        children: walk(item),
      });
      item = item.lookupMaybe(PDFName.of('Next'), PDFDict);
    }
    return nodes;
  };
  return root ? walk(root) : [];
}

const flattenOutline = (nodes: OutlineNode[]): OutlineNode[] => nodes.flatMap((node) => [node, ...flattenOutline(node.children)]);

function readNamedDestinations(pdf: PDFDocument): Map<string, number> {
  const entries: [string, PDFArray][] = [];
  const collect = (node: PDFDict): void => {
    const names = node.lookupMaybe(PDFName.of('Names'), PDFArray);
    for (let index = 0; names && index + 1 < names.size(); index += 2) {
      entries.push([decodeText(names.lookup(index)), names.lookup(index + 1, PDFArray)]);
    }
    const kids = node.lookupMaybe(PDFName.of('Kids'), PDFArray);
    for (let index = 0; kids && index < kids.size(); index += 1) collect(kids.lookup(index, PDFDict));
  };
  const dests = pdf.catalog.lookupMaybe(PDFName.of('Names'), PDFDict)?.lookupMaybe(PDFName.of('Dests'), PDFDict);
  if (dests) collect(dests);
  const pages = pdf.getPages();
  const result = new Map<string, number>();
  for (const [name, dest] of entries) {
    assert.ok(dest.lookup(2, PDFNumber).asNumber() >= 0, `destination ${name} has no left coordinate`);
    result.set(name, pages.findIndex((page) => String(page.ref) === String(dest.get(0))) + 1);
  }
  return result;
}

// Named destinations the link annotations of one page jump to.
function readLinkTargets(pdf: PDFDocument, pageNumber: number): string[] {
  const annotations = pdf.getPages()[pageNumber - 1].node.lookupMaybe(PDFName.of('Annots'), PDFArray);
  const targets: string[] = [];
  for (let index = 0; annotations && index < annotations.size(); index += 1) {
    const action = annotations.lookup(index, PDFDict).lookupMaybe(PDFName.of('A'), PDFDict);
    const destination = action?.lookup(PDFName.of('D'));
    if (destination instanceof PDFString || destination instanceof PDFHexString) targets.push(decodeText(destination));
  }
  return targets;
}

test('edited text renders real PDF URI annotations and removing its link removes the annotation', async () => {
  const uri = 'https://example.test/project/map?mode=orders#guide';
  const input = minimalInput();
  for (const link of [uri, '']) {
    const result = await renderProjectBriefDocument({
      ...input,
      layout: { ...emptyProjectBriefLayout(), style: { summary: { link, underline: true } } },
    });
    const pdf = await PDFDocument.load(result.pdf);
    const links: string[] = [];
    for (const page of pdf.getPages()) {
      const annotations = page.node.lookupMaybe(PDFName.of('Annots'), PDFArray);
      for (let index = 0; annotations && index < annotations.size(); index += 1) {
        const action = annotations.lookup(index, PDFDict).lookupMaybe(PDFName.of('A'), PDFDict);
        const target = action?.lookup(PDFName.of('URI'));
        if (target instanceof PDFString || target instanceof PDFHexString) links.push(target.decodeText());
      }
    }
    assert.equal(links.includes(uri), link === uri);
    assert.equal(result.blocks.blocks.find(block => block.id === 'summary')?.style.link, link);
  }
});

function tocEntries(chapterNames: string[]): [string, string][] {
  return [
    ['Opis projektu', 'doc.about.title'],
    ['Przegląd projektu', 'doc.overview.title'],
    ...chapterNames.map((name, index): [string, string] => [name, `sections.${index}.name`]),
    ['Kierunek wizualny', 'visual.title'],
    ['Kontrola jakości', 'quality.title'],
    ['Research i źródła', 'research.title'],
  ];
}

// Every entry of the table of contents is followed by the page number the block really landed on.
function assertTocPages(calls: TextCall[], map: BlockMapPayload, entries: [string, string][]): void {
  const tocPage = pageOf(map, 'doc.toc.title');
  const texts = textsOnPage(calls, tocPage);
  for (const [label, id] of entries) {
    const at = texts.indexOf(label);
    assert.ok(at >= 0, `table of contents entry ${label} was not drawn on page ${tocPage}`);
    assert.equal(texts[at + 1], String(pageOf(map, id)), `page number next to ${label}`);
  }
}

// ---- the renders (each one takes a couple of seconds, so every input is rendered once) ----------

const baseRender = memo(() => withTextSpy(() => renderProjectBriefDocument(buildInput())));
const repeatRender = memo(() => renderProjectBriefDocument({ ...buildInput(), layout: emptyProjectBriefLayout() }));
const editedRender = memo(async () => {
  const input: BriefDocumentInput = { ...buildInput(), layout: editedLayout() };
  const { result, calls } = await withTextSpy(() => renderProjectBriefDocument(input));
  return { input, result, calls };
});
const minimalRender = memo(() => withTextSpy(() => renderProjectBriefDocument(minimalInput())));
const breaksRender = memo(() => {
  const pagebreak = (id: string, after: string): ProjectBriefInsert => ({ id, after, kind: 'pagebreak', text: '' });
  return renderProjectBriefPdfBuffer({
    ...minimalInput(),
    layout: {
      ...emptyProjectBriefLayout(),
      inserts: [
        pagebreak('ins-pagebreak-aa01', 'summary'), pagebreak('ins-pagebreak-aa02', 'doc.about.note'),
        pagebreak('ins-pagebreak-aa03', 'doc.overview.intro'),
      ],
    },
  });
});
const visualsRender = memo(() => renderProjectBriefDocument(visualsInput()));

// ---- full document ------------------------------------------------------------------------------

test('renders a valid A4 PDF whose page count matches the block map', async () => {
  const { result } = await baseRender();
  const { pdf, pageCount, blocks } = result;
  assert.ok(Buffer.isBuffer(pdf));
  assert.equal(pdf.subarray(0, 5).toString('latin1'), '%PDF-');
  assert.match(pdf.subarray(-16).toString('latin1'), /%%EOF\s*$/);
  const loaded = await loadPdf(pdf);
  assert.equal(loaded.getPageCount(), pageCount);
  assert.equal(blocks.pages.length, pageCount);
  assert.ok(pageCount >= 10, `a four-chapter specification with appendices needs several pages, got ${pageCount}`);
  blocks.pages.forEach((page, index) => assert.deepEqual(page, { page: index + 1, width: pageWidth, height: pageHeight }));
  for (const page of loaded.getPages()) {
    near(page.getWidth(), 595.28, 'page width');
    near(page.getHeight(), 841.89, 'page height');
  }
  assert.deepEqual(blocks.warnings, []);
  assert.deepEqual(blocks.hidden, []);
});

test('cover and project overview expose platform, engine, stack and its approval status', async () => {
  const { result, calls } = await baseRender();
  const { blocks } = result;
  const coverText = textsOnPage(calls, pageOf(blocks, 'cover.title'));
  assert.ok(coverText.includes('PLATFORMY'));
  assert.ok(coverText.includes('Web'));
  assert.ok(coverText.includes('SILNIK'));
  assert.ok(coverText.includes('Godot 4'));
  assert.ok(coverText.some(text => text.includes('Node.js')));
  assert.ok(coverText.some(text => text.includes('Rekomendacja AI')));
  assert.equal(blockOf(blocks, 'specification.technicalOverview').kind, 'figure');
  assert.ok(blockOf(blocks, 'specification.technicalOverview.caption').text.includes('wymaga akceptacji'));
});

test('sets the PDF document information from the input', async () => {
  const { result } = await baseRender();
  const input = buildInput();
  const loaded = await loadPdf(result.pdf);
  assert.equal(loaded.getTitle(), input.projectName);
  assert.equal(loaded.getAuthor(), 'Copilot Control Center');
  assert.equal(loaded.getSubject(), `Specyfikacja projektu ${input.projectName}`);
  assert.equal(loaded.getKeywords(), 'specyfikacja, projekt, dokumentacja');
  assert.equal(loaded.getCreationDate()?.toISOString(), '2025-03-04T05:06:07.000Z');
});

test('every chapter is made of stable, individually addressable blocks', async () => {
  const { result } = await baseRender();
  const { blocks } = result;
  buildInput().sections.forEach((chapter, index) => {
    const prefix = `sections.${index}`;
    const name = blockOf(blocks, `${prefix}.name`);
    assert.ok(name.kind === 'heading' || name.kind === 'title', `${prefix}.name is a ${name.kind}`);
    assert.equal(name.text, chapter.name);
    assert.equal(name.removable, false, 'a chapter title cannot be removed');
    assert.equal(name.aiTarget, true);
    for (const field of ['purpose', 'userExperience', 'interfaceDescription'] as const) {
      const block = blockOf(blocks, `${prefix}.${field}`);
      assert.equal(block.kind, 'paragraph', `${prefix}.${field}`);
      assert.equal(block.text, chapter[field]);
      assert.equal(block.aiTarget, true);
      assert.equal(block.editable, true);
      assert.equal(block.removable, true);
    }
    const table = blockOf(blocks, `${prefix}.components`);
    assert.equal(table.kind, 'figure', 'a table is hidden as a whole');
    assert.equal(table.editable, false);
    chapter.components.forEach((component, componentIndex) => {
      for (const field of ['name', 'description'] as const) {
        const cell = blockOf(blocks, `${prefix}.components.${componentIndex}.${field}`);
        assert.equal(cell.kind, 'tableCell');
        assert.equal(cell.text, component[field]);
        assert.equal(cell.anchor, `${prefix}.components`, 'cells are anchored at their table');
      }
    });
    chapter.steps.forEach((step, stepIndex) => {
      assert.equal(blockOf(blocks, `${prefix}.steps.${stepIndex}.title`).kind, 'callout');
      assert.equal(blockOf(blocks, `${prefix}.steps.${stepIndex}.title`).text, step.title);
      assert.equal(blockOf(blocks, `${prefix}.steps.${stepIndex}.details`).text, step.details);
    });
    chapter.risks.forEach((risk, riskIndex) => {
      const block = blockOf(blocks, `${prefix}.risks.${riskIndex}`);
      assert.equal(block.kind, 'callout');
      assert.equal(block.text, risk);
    });
    chapter.tests.forEach((testCase, testIndex) => {
      const block = blockOf(blocks, `${prefix}.tests.${testIndex}`);
      assert.equal(block.kind, 'listItem');
      assert.equal(block.text, testCase);
    });
  });
});

test('block flags agree with the document model and the layout contract', async () => {
  const { result } = await baseRender();
  const { blocks } = result;
  const input = buildInput();
  assertBlockMapSound(blocks, 'full document');
  const ids = new Set(blocks.blocks.map((block) => block.id));
  for (const block of blocks.blocks) {
    const owned = readDocumentText(input, block.id);
    assert.equal(block.aiTarget, owned !== undefined, `${block.id}: aiTarget must mark exactly the document-owned ids`);
    if (owned !== undefined) assert.equal(block.baseText, owned, `${block.id}: baseText mirrors the document`);
    assert.equal(block.inserted, false);
    assert.equal(block.text, block.baseText, `${block.id}: no layout, so no text override`);
    assert.deepEqual(block.style, block.defaultStyle, `${block.id}: no layout, so no style override`);
    assert.equal(block.editable, block.kind !== 'figure' && block.kind !== 'pagebreak', `${block.id}: only figures are not editable`);
    assert.ok(ids.has(block.anchor), `${block.id}: anchor ${block.anchor} must be the id of a block`);
    assert.ok(typeof block.label === 'string' && block.label.length > 0, `${block.id}: label`);
  }
  assert.deepEqual(
    blocks.blocks.filter((block) => !block.removable).map((block) => block.id).sort(),
    [
      'cover.title', 'doc.about.title', 'doc.overview.title', 'doc.toc.title', 'quality.title', 'research.title',
      'sections.0.name', 'sections.1.name', 'sections.2.name', 'sections.3.name', 'visual.title',
    ],
    'only the titles of the document parts are protected',
  );
});

test('every block of the full document stays inside the content area of its page', async () => {
  const { result } = await baseRender();
  assertInsideContentArea(result.blocks, 'full document');
  const cover = result.blocks.blocks.filter((block) => block.rects[0].page === 1).map((block) => block.id);
  assert.deepEqual(cover, ['cover.title', 'cover.tagline'], 'the cover carries only its title and tagline');
});

test('document parts and the sections of every chapter come in reading order', async () => {
  const { result } = await baseRender();
  const { blocks } = result;
  assertInOrder(blocks, [
    'cover.title', 'cover.tagline', 'doc.toc.title', 'doc.about.title', 'summary', 'doc.overview.title',
    'sections.0.name', 'sections.1.name', 'sections.2.name', 'sections.3.name',
    'visual.title', 'designSystem', 'quality.title', 'research.title',
  ], 'document');
  for (let index = 0; index < 4; index += 1) {
    assertInOrder(blocks, [
      'name', 'h.purpose', 'purpose', 'h.ux', 'userExperience', 'h.interface', 'interfaceDescription', 'h.components',
      'components', 'h.steps', 'steps.0.title', 'steps.0.details', 'h.risks', 'risks.0', 'h.tests', 'tests.0',
    ].map((part) => `sections.${index}.${part}`), `chapter ${index}`);
  }
});

test('a heading is never the last thing on a page', async () => {
  const { result } = await baseRender();
  assert.deepEqual(strandedHeadings(result.blocks), []);
});

test('the table of contents lists every part with the page it really starts on', async () => {
  const { result, calls } = await baseRender();
  const input = buildInput();
  assertTocPages(calls, result.blocks, tocEntries(input.sections.map((chapter) => chapter.name)));
  const loaded = await loadPdf(result.pdf);
  assert.deepEqual(
    readLinkTargets(loaded, pageOf(result.blocks, 'doc.toc.title')),
    ['about', 'overview', 'module-1', 'module-2', 'module-3', 'module-4', 'visual', 'quality', 'research'],
    'each entry is a clickable link',
  );
});

test('PDF bookmarks and named destinations point at the real pages', async () => {
  const { result } = await baseRender();
  const input = buildInput();
  const loaded = await loadPdf(result.pdf);
  const expected: [string, string][] = [
    ['Spis treści', 'doc.toc.title'],
    ['Opis projektu', 'doc.about.title'],
    ['Przegląd projektu', 'doc.overview.title'],
    ...input.sections.map((chapter, index): [string, string] => [`${String(index + 1).padStart(2, '0')} · ${chapter.name}`, `sections.${index}.name`]),
    ['Kierunek wizualny', 'visual.title'],
    ['Kontrola jakości', 'quality.title'],
    ['Research i źródła', 'research.title'],
  ];
  const outline = flattenOutline(readOutline(loaded));
  assert.deepEqual(outline.map((node) => node.title), expected.map(([title]) => title));
  expected.forEach(([title, id], index) => assert.equal(outline[index].page, pageOf(result.blocks, id), `bookmark ${title}`));

  const destinations = readNamedDestinations(loaded);
  const named: [string, string][] = [
    ['toc', 'doc.toc.title'], ['about', 'doc.about.title'], ['overview', 'doc.overview.title'],
    ...input.sections.map((_chapter, index): [string, string] => [`module-${index + 1}`, `sections.${index}.name`]),
    ['visual', 'visual.title'], ['quality', 'quality.title'], ['research', 'research.title'],
  ];
  for (const [name, id] of named) assert.equal(destinations.get(name), pageOf(result.blocks, id), `destination ${name}`);
});

test('the cover shows the title, key figures, generation date, scope and repository', async () => {
  const { result, calls } = await baseRender();
  const input = buildInput();
  const cover = textsOnPage(calls, 1);
  const joined = cover.join(' ');
  assert.ok(cover.includes('SPECYFIKACJA PROJEKTU'));
  assert.ok(joined.includes('Biblioteka') && joined.includes('Czytelnia'), 'the project name is drawn');
  const total = (pick: (chapter: BriefDocumentSection) => number): number => input.sections.reduce((sum, chapter) => sum + pick(chapter), 0);
  assertLabelled(cover, 'Rozdziałów', String(input.sections.length));
  assertLabelled(cover, 'Komponentów', String(total((chapter) => chapter.components.length)));
  assertLabelled(cover, 'Kroków realizacji', String(total((chapter) => chapter.steps.length)));
  assertLabelled(cover, 'Testów akceptacyjnych', String(total((chapter) => chapter.tests.length)));
  assertLabelled(cover, 'WYGENEROWANO', '2025-03-04');
  assertLabelled(cover, 'ZAKRES DOKUMENTACJI', /^Rozszerzona · 4 rozdzia/);
  assertLabelled(cover, 'REPOZYTORIUM', 'osiedle/biblioteka');
  assert.ok(cover.includes('Copilot Control Center'));
  assert.ok(cover.includes(`Liczba stron: ${result.pageCount}`), 'the cover reports the real page count');
});

test('every page but the cover has the running header and "page n of m" footer', async () => {
  const { result, calls } = await baseRender();
  const input = buildInput();
  assert.deepEqual(textsOnPage(calls, 1).filter((text) => /^Strona \d+ z \d+$/.test(text)), [], 'no footer on the cover');
  for (let page = 2; page <= result.pageCount; page += 1) {
    const texts = textsOnPage(calls, page);
    assert.deepEqual(texts.filter((text) => /^Strona \d+ z \d+$/.test(text)), [`Strona ${page} z ${result.pageCount}`], `footer of page ${page}`);
    assert.ok(texts.includes(input.projectName), `header of page ${page}`);
    assert.ok(texts.includes('Copilot Control Center · Specyfikacja projektu'), `footer label of page ${page}`);
  }
});

test('inventory artwork is placed in its explicitly assigned chapter', async () => {
  const input = buildInput();
  const target = input.sections[1]!;
  input.artworks = [{
    kind: 'interface', title: input.sections[0]!.name,
    description: `Rozdział: ${target.name}. Ekran przypisany do drugiego rozdziału.`,
    bytes: solidPng(8, [40, 100, 160]),
  }];
  const result = await renderProjectBriefDocument(input);
  assert.ok(result.blocks.blocks.some((block) => block.id === 'sections.1.artwork.0'));
  assert.ok(!result.blocks.blocks.some((block) => block.id === 'sections.0.artwork.0'));
});

test('concept arts become figures with captions and are embedded as images', async () => {
  const { result, calls } = await baseRender();
  const { blocks } = result;
  const input = buildInput();
  input.artworks.forEach((art, index) => {
    const figure = blocks.blocks.find((block) =>
      block.id.endsWith(`.artwork.${index}`),
    );
    assert.ok(figure, `concept art ${index} is embedded in a chapter`);
    const sectionIndex = Number(figure.id.match(/^sections\.(\d+)\.artwork\./)?.[1]);
    assert.ok(Number.isInteger(sectionIndex) && sectionIndex >= 0);
    if (index === 0) assert.equal(sectionIndex, 0, 'catalog art belongs to the catalog chapter');
    const chapterFigure = blockOf(blocks, figure.id);
    assert.equal(chapterFigure.kind, 'figure');
    assert.equal(chapterFigure.editable, false);
    const caption = blockOf(blocks, `${figure.id}.caption`);
    assert.equal(caption.kind, 'caption');
    assert.ok(caption.text.startsWith(art.title), `caption of ${art.title}: ${caption.text}`);
    assert.equal(caption.anchor, chapterFigure.id, 'a caption is anchored at its figure');
    assert.equal(
      blockOf(blocks, `${figure.id}.description`).text,
      art.description,
    );
    assert.ok(
      pageOf(blocks, figure.id) <
        pageOf(blocks, 'visual.title'),
      'artwork appears before the visual-direction appendix',
    );
  });
  assert.equal(blocks.blocks.some((block) => block.id.startsWith('visual.artwork.')), false);
  assert.ok((result.pdf.toString('latin1').match(/\/Subtype \/Image/g) ?? []).length >= 3, 'the three PNGs are embedded');
  const visualPage = textsOnPage(calls, pageOf(blocks, 'visual.title'));
  assert.ok(visualPage.includes('Kierunek wizualny'));
});

test('specification, quality and research sections carry the texts of the input', async () => {
  const { result, calls } = await baseRender();
  const { blocks } = result;
  const input = buildInput();
  const plan = input.specification!;
  const quality = input.quality!;
  plan.assumptions.forEach((assumption, index) => assert.equal(blockOf(blocks, `specification.assumptions.${index}`).text, assumption));
  plan.decisions.forEach((decision, index) => {
    assert.equal(blockOf(blocks, `specification.decisions.${index}.decision`).text, decision.decision);
    assert.equal(blockOf(blocks, `specification.decisions.${index}.rationale`).text, decision.rationale);
  });
  quality.findings.forEach((finding, index) => assert.equal(blockOf(blocks, `quality.findings.${index}`).text, finding));
  quality.unresolvedRisks.forEach((risk, index) => assert.equal(blockOf(blocks, `quality.risks.${index}`).text, risk));
  quality.repairs!.forEach((repair, index) => assert.equal(blockOf(blocks, `quality.repairs.${index}`).text, repair.sectionName));
  assert.match(blockOf(blocks, 'quality.status').text, /weryfikacji/, 'a needs_review result asks for verification');
  assert.equal(blockOf(blocks, 'quality.reviewers').kind, 'figure');
  assertInOrder(blocks, ['research.title', 'research.intro', 'research.h.evidence', 'research.evidence.note'], 'research');

  const researchTexts = calls.filter((call) => call.page >= pageOf(blocks, 'research.title')).map((call) => call.text).join(' ');
  for (const citation of input.citations) assert.ok(researchTexts.includes(citation.title), `citation ${citation.title}`);
  assert.ok(researchTexts.includes(input.researchEvidence![0].title), 'the evidence title');
});

test('the project overview lists the modules with their dependencies', async () => {
  const { result, calls } = await baseRender();
  const { blocks } = result;
  const overview = overviewModuleTexts(calls, blocks);
  const input = buildInput();
  // Long names wrap into several drawn lines, so the page text is compared as one string.
  const flat = overview.join(' ');
  for (const chapter of input.sections) assert.ok(flat.includes(chapter.name), `module ${chapter.name}`);
  // In the module table the dependency cell is drawn right after the scope cell; the graph above it repeats the scopes.
  for (const planned of input.specification!.sections) {
    const scopeAt = overview.lastIndexOf(planned.scope);
    assert.ok(scopeAt >= 0, `scope of ${planned.id}`);
    const expected = planned.dependencies.length > 0 ? planned.dependencies.map((id) => id.replace(/^m/, '')).join(', ') : 'moduł bazowy';
    assert.equal(overview[scopeAt + 1], expected, `dependencies of ${planned.id}`);
  }
  assertInOrder(blocks, ['doc.overview.title', 'doc.overview.intro', 'doc.overview.graph', 'doc.overview.modules'], 'overview');
});

test('rendering the same input twice, with or without an empty layout, is byte-for-byte deterministic', async () => {
  const first = (await baseRender()).result;
  const second = await repeatRender();
  assert.equal(second.pageCount, first.pageCount);
  assert.deepEqual(second.blocks, first.blocks, 'an empty layout changes nothing in the block map');
  assert.ok(second.pdf.equals(first.pdf), 'the PDF bytes are identical');
});

// ---- user layout --------------------------------------------------------------------------------

test('the edited layout used below is a valid layout', () => {
  const parsed = projectBriefLayoutSchema.safeParse(editedLayout());
  assert.ok(parsed.success, parsed.success ? '' : JSON.stringify(parsed.error.issues));
});

test('a kitchen-sink layout renders a valid, consistent document', async () => {
  const { input, result } = await editedRender();
  const loaded = await loadPdf(result.pdf);
  assert.equal(loaded.getPageCount(), result.pageCount);
  assert.equal(result.blocks.pages.length, result.pageCount);
  assertBlockMapSound(result.blocks, 'edited document');
  assertInsideContentArea(result.blocks, 'edited document');
  assert.deepEqual(strandedHeadings(result.blocks), []);
  const pristine = buildInput();
  assert.deepEqual(input.sections, pristine.sections, 'the input document is not mutated');
  assert.equal(input.summary, pristine.summary);
  assert.deepEqual(input.layout, editedLayout(), 'the layout is not mutated');
});

test('text overrides change the shown text, keep the base text and reach the table of contents and bookmarks', async () => {
  const { result, calls } = await editedRender();
  const { blocks } = result;
  const base = (await baseRender()).result.blocks;
  const input = buildInput();

  const name = blockOf(blocks, 'sections.0.name');
  assert.equal(name.text, editedChapterName);
  assert.equal(name.baseText, input.sections[0].name, 'baseText keeps the original');
  const purpose = blockOf(blocks, 'sections.1.purpose');
  assert.equal(purpose.text, editedPurpose);
  assert.equal(purpose.baseText, input.sections[1].purpose);
  assert.deepEqual(purpose.defaultStyle, blockOf(base, 'sections.1.purpose').defaultStyle);

  const drawn = calls.map((call) => call.text).join('\n');
  const drawnBefore = (await baseRender()).calls.map((call) => call.text).join('\n');
  assert.ok(drawn.includes('Rozdział opisuje rezerwacje oraz'), 'the override is drawn');
  assert.ok(!drawn.includes('Rozdział obejmuje rezerwowanie'), 'the original text is not drawn any more');
  assert.ok(drawnBefore.includes('Rozdział obejmuje rezerwowanie'), 'the original text is drawn without the layout');

  const names = input.sections.map((chapter) => chapter.name);
  names[0] = editedChapterName;
  assertTocPages(calls, blocks, tocEntries(names));
  const loaded = await loadPdf(result.pdf);
  const outline = readOutline(loaded);
  assert.ok(outline.some((node) => node.title === `01 · ${editedChapterName}`), 'the bookmark follows the new title');
  assert.ok(!outline.some((node) => node.title.includes(input.sections[0].name)));
  const overview = overviewModuleTexts(calls, blocks).join(' ');
  assert.ok(overview.includes(editedChapterName), 'the module table follows the new title');
});

test('a style override changes the effective style and leaves the default style alone', async () => {
  const { result } = await editedRender();
  const base = (await baseRender()).result.blocks;
  const summary = blockOf(result.blocks, 'summary');
  assert.equal(summary.style.size, 14);
  assert.equal(summary.style.bold, true);
  assert.equal(summary.style.color, '#aa0000', 'colours are normalised to lower case');
  assert.equal(summary.style.align, 'center');
  assert.equal(summary.style.font, blockOf(base, 'summary').style.font, 'properties that were not overridden stay');
  assert.equal(summary.style.italic, false);
  assert.deepEqual(summary.defaultStyle, blockOf(base, 'summary').defaultStyle);
  assert.equal(summary.text, summary.baseText);
});

test('hidden blocks leave the page and are listed with their original text; protected blocks cannot be hidden', async () => {
  const { result, calls } = await editedRender();
  const { blocks } = result;
  const input = buildInput();
  assert.deepEqual(blocks.hidden.map((item) => item.id).sort(), ['sections.2.risks.0', 'sections.3.risks.0']);
  assert.deepEqual(blocks.hidden.find((item) => item.id === 'sections.2.risks.0'), {
    id: 'sections.2.risks.0', kind: 'callout', label: 'Ryzyko 1', text: input.sections[2].risks[0],
  }, 'an empty text override removes a block');
  assert.equal(hasBlock(blocks, 'sections.2.risks.0'), false);
  assert.equal(hasBlock(blocks, 'sections.3.risks.0'), false);
  const drawn = calls.map((call) => call.text).join('\n');
  assert.ok((await baseRender()).calls.some((call) => call.text.includes('Zbyt częste przypomnienia')), 'the risk is drawn without the layout');
  assert.ok(!drawn.includes('Zbyt częste przypomnienia'));
  assert.ok(!drawn.includes('Zbyt szerokie uprawnienia'));

  assert.equal(blockOf(blocks, 'sections.3.name').text, input.sections[3].name, 'a chapter title ignores `hidden`');
  assert.equal(blockOf(blocks, 'doc.about.title').text, 'Opis projektu', 'a chapter title ignores an empty override');
  assert.ok(!blocks.hidden.some((item) => item.id === 'sections.3.name' || item.id === 'doc.about.title'));
});

test('inserted blocks are ordinary blocks flagged as inserted, rendered right after their anchor', async () => {
  const { result } = await editedRender();
  const { blocks } = result;

  const paragraph = blockOf(blocks, 'ins-paragraph-01');
  assert.equal(paragraph.kind, 'paragraph');
  assert.equal(paragraph.inserted, true);
  assert.equal(paragraph.editable, true);
  assert.equal(paragraph.removable, true);
  assert.equal(paragraph.aiTarget, false);
  assert.equal(paragraph.anchor, 'ins-paragraph-01', 'inserts are anchored at themselves');
  assert.equal(paragraph.baseText, 'Dodatkowy akapit po celu rozdziału o rezerwacjach.');
  assert.equal(paragraph.text, paragraph.baseText);
  assert.equal(paragraph.style.italic, true);
  assert.equal(paragraph.style.color, '#0f766e');
  assert.ok(paragraph.label.length > 0);

  const chained = blockOf(blocks, 'ins-chain-000001');
  assert.equal(chained.inserted, true);
  assert.equal(chained.style.italic, false);
  assert.notEqual(chained.style.color, paragraph.style.color, 'the style of an insert does not leak into the next one');
  const purposeAt = indexOfBlock(blocks, 'sections.1.purpose');
  assert.deepEqual(
    blocks.blocks.slice(purposeAt, purposeAt + 3).map((block) => block.id),
    ['sections.1.purpose', 'ins-paragraph-01', 'ins-chain-000001'],
    'an insert anchored at another insert follows it',
  );

  const heading = blockOf(blocks, 'ins-heading-0001');
  assert.equal(heading.kind, 'heading');
  assert.equal(heading.inserted, true);
  assert.equal(heading.text, 'Dodatkowy nagłówek ścieżki');
  assert.ok(heading.style.size > blockOf(blocks, 'sections.1.purpose').style.size && heading.style.bold, 'a heading looks like one');
  assert.equal(neighbours(blocks, 'ins-heading-0001').before?.id, 'sections.1.userExperience');
  assert.equal(neighbours(blocks, 'ins-heading-0001').after?.id, 'sections.1.h.interface');

  const bullet = blockOf(blocks, 'ins-bullet-00001');
  assert.equal(bullet.kind, 'listItem');
  assert.equal(bullet.inserted, true);
  assert.equal(neighbours(blocks, 'ins-bullet-00001').before?.id, 'sections.1.tests.0');
  assert.equal(neighbours(blocks, 'ins-bullet-00001').after?.id, 'sections.1.tests.1');
});

test('inserts after the anchor of any kind of block (heading, paragraph, table, card, callout, appendix) land right after it', async () => {
  const { result } = await editedRender();
  const { blocks } = result;
  sweepAnchors.forEach(([anchor, lastBlock], index) => {
    const id = sweepInsertId(index);
    assert.equal(blockOf(blocks, id).inserted, true);
    assert.equal(neighbours(blocks, id).before?.id, lastBlock, `insert after ${anchor}`);
    assert.equal(blockOf(blocks, id).text, `Wstawka testowa ${index + 1}`);
  });
  const coverInsert = sweepInsertId(0);
  assert.ok(indexOfBlock(blocks, coverInsert) < indexOfBlock(blocks, 'doc.toc.title'), 'an insert after the cover comes before the contents');
});

test('an inserted heading is a bookmark nested below its chapter', async () => {
  const { result } = await editedRender();
  const outline = readOutline(await loadPdf(result.pdf));
  const chapter = outline.find((node) => node.title.startsWith('02 · '));
  assert.ok(chapter, 'the second chapter has a bookmark');
  assert.deepEqual(chapter.children.map((node) => node.title), ['Dodatkowy nagłówek ścieżki']);
  assert.equal(chapter.children[0].page, pageOf(result.blocks, 'ins-heading-0001'));
});

test('a page-break insert is a marker block after which the content continues at the top of a later page', async () => {
  const { result } = await editedRender();
  const { blocks } = result;
  const marker = blockOf(blocks, 'ins-pagebreak-01');
  assert.equal(marker.kind, 'pagebreak');
  assert.equal(marker.inserted, true);
  assert.equal(marker.editable, false);
  assert.equal(marker.removable, true);
  assert.equal(marker.text, '');
  assert.equal(marker.baseText, '');
  assert.equal(neighbours(blocks, 'ins-pagebreak-01').before?.id, 'sections.0.purpose');
  const next = neighbours(blocks, 'ins-pagebreak-01').after;
  assert.equal(next?.id, 'sections.0.h.ux');
  assert.ok(next.rects[0].page > marker.rects[0].page, 'the following block is on a later page');
  near(next.rects[0].y * pageHeight, contentTop, 'the following block starts at the top of its page', 1);
});

test('an insert after a hidden block stays in its place', async () => {
  const { result } = await editedRender();
  const { blocks } = result;
  assert.equal(hasBlock(blocks, 'sections.3.risks.0'), false);
  assert.equal(blockOf(blocks, 'ins-hidden-anch1').inserted, true);
  assert.equal(neighbours(blocks, 'ins-hidden-anch1').before?.id, 'sections.3.h.risks');
  assertInOrder(blocks, ['sections.3.h.risks', 'ins-hidden-anch1', 'sections.3.h.tests'], 'hidden anchor');
});

test('dangling entries are ignored and inserts that lost their anchor are moved to the end with one warning', async () => {
  const { result } = await editedRender();
  const { blocks } = result;
  assert.equal(blocks.warnings.length, 1, JSON.stringify(blocks.warnings));
  assert.match(blocks.warnings[0], orphanWarning);
  assert.equal(blocks.blocks.at(-1)?.id, 'ins-orphan-00001', 'the orphan is the last block');
  assert.equal(blockOf(blocks, 'ins-orphan-00001').inserted, true);
  assert.equal(neighbours(blocks, 'ins-orphan-00001').before?.id, 'research.evidence.note');
  for (const id of ['sections.9.nope.text', 'sections.9.nope.style', 'sections.9.nope.hidden', 'sections.9.nope']) {
    assert.equal(hasBlock(blocks, id), false, `${id} does not exist`);
  }
  assert.equal(blocks.hidden.some((item) => item.id.startsWith('sections.9.')), false);
});

// ---- minimal document ---------------------------------------------------------------------------

test('a document without plan, quality, research, artworks, repository and mode still renders completely', async () => {
  const { result, calls } = await minimalRender();
  const { blocks } = result;
  const loaded = await loadPdf(result.pdf);
  assert.equal(loaded.getPageCount(), result.pageCount);
  assert.equal(blocks.pages.length, result.pageCount);
  assert.deepEqual(blocks.warnings, []);
  assertBlockMapSound(blocks, 'minimal document');
  assertInsideContentArea(blocks, 'minimal document');
  assert.deepEqual(strandedHeadings(blocks), []);

  const ids = blocks.blocks.map((block) => block.id);
  for (const prefix of ['specification.', 'quality.', 'research.', 'visual.art', 'sections.1.']) {
    assert.deepEqual(ids.filter((id) => id.startsWith(prefix)), [], `no ${prefix} blocks without their data`);
  }
  for (const id of ['cover.title', 'doc.about.title', 'doc.overview.modules', 'sections.0.name', 'visual.title', 'designSystem']) {
    assert.ok(ids.includes(id), `${id} is always rendered`);
  }
  assert.deepEqual(
    flattenOutline(readOutline(loaded)).map((node) => node.title),
    ['Spis treści', 'Opis projektu', 'Przegląd projektu', '01 · Katalog książek i wyszukiwarka', 'Kierunek wizualny'],
  );
  const toc = textsOnPage(calls, pageOf(blocks, 'doc.toc.title'));
  assert.ok(!toc.includes('Kontrola jakości') && !toc.includes('Research i źródła'), 'the contents list only existing parts');

  const cover = textsOnPage(calls, 1);
  assertLabelled(cover, 'REPOZYTORIUM', 'nie podłączono');
  assertLabelled(cover, 'ZAKRES DOKUMENTACJI', /^1 rozdzia/);
  assert.ok(!cover.some((text) => text.includes('Rozszerzona')));
});

test('control characters are cleaned from the PDF metadata and numbering is stripped from step titles', async () => {
  const { result, calls } = await minimalRender();
  const loaded = await loadPdf(result.pdf);
  assert.equal(loaded.getTitle(), 'Mała biblioteka „Czytelnia”');
  assert.equal(loaded.getSubject(), 'Specyfikacja projektu Mała biblioteka „Czytelnia”');
  assert.ok(textsOnPage(calls, 2).includes('Mała biblioteka „Czytelnia”'), 'the running header is clean as well');
  const step = blockOf(result.blocks, 'sections.0.steps.0.title');
  assert.equal(step.text, 'Model danych katalogu');
  assert.equal(step.baseText, 'Model danych katalogu');
});

test('hard page-break inserts add pages, and the Buffer variant returns a valid PDF', async () => {
  const { result } = await minimalRender();
  const pdf = await breaksRender();
  assert.ok(Buffer.isBuffer(pdf));
  assert.equal(pdf.subarray(0, 5).toString('latin1'), '%PDF-');
  const loaded = await loadPdf(pdf);
  assert.ok(
    loaded.getPageCount() >= result.pageCount + 1,
    `three page breaks must add pages: ${result.pageCount} -> ${loaded.getPageCount()}`,
  );
});

// ---- visuals ------------------------------------------------------------------------------------

test('visuals become figure blocks with captions and stable ids', async () => {
  const { blocks } = await visualsRender();
  const phone = blockOf(blocks, mockupBlockId('ekran-glowny'));
  assert.equal(phone.kind, 'figure');
  assert.equal(phone.editable, false);
  assert.match(phone.label, /^Makieta/);
  const phoneCaption = blockOf(blocks, `${phone.id}.caption`);
  assert.equal(phoneCaption.kind, 'caption');
  assert.equal(phoneCaption.anchor, phone.id);
  assert.ok(phoneCaption.text.includes('Ekran główny aplikacji'), phoneCaption.text);

  const bar = blockOf(blocks, chartBlockId('wypozyczenia'));
  assert.equal(bar.kind, 'figure');
  assert.match(bar.label, /^Wykres/);
  assert.equal(blockOf(blocks, `${bar.id}.caption`).kind, 'caption');

  const table = blockOf(blocks, tableBlockId('pola-wyszukiwania'));
  assert.equal(table.kind, 'figure');
  assert.match(table.label, /^Tabela/);

  for (const id of [phone.id, bar.id, table.id]) assert.ok(pageOf(blocks, id) >= 2, `${id} is on a content page`);
  assertBlockMapSound(blocks, 'visuals document');
  assertInsideContentArea(blocks, 'visuals document');
});

test('a hidden visual is listed in blocks.hidden and not drawn', async () => {
  const { blocks } = await visualsRender();
  const id = mockupBlockId('ekran-tablet');
  const hidden = blocks.hidden.find((item) => item.id === id);
  assert.ok(hidden, 'the hidden mockup is listed');
  assert.equal(hidden.kind, 'figure');
  assert.match(hidden.label, /^Makieta/);
  assert.ok(hidden.text.includes('Ekran na tablecie'), hidden.text);
  assert.equal(hasBlock(blocks, id), false);
  assert.equal(hasBlock(blocks, `${id}.caption`), false);
});

test('odd or unrenderable visual specs never fail the whole render', async () => {
  const result = await visualsRender();
  const { blocks } = result;
  const loaded = await loadPdf(result.pdf);
  assert.equal(loaded.getPageCount(), result.pageCount);
  assert.equal(blocks.pages.length, result.pageCount);
  assert.ok(blocks.warnings.every((warning) => warning === drawFailureWarning), JSON.stringify(blocks.warnings));

  const odd = [mockupBlockId('ekran-zepsuty'), chartBlockId('dane-nieregularne'), tableBlockId('tabela-nieregularna')];
  if (odd.some((id) => !hasBlock(blocks, id))) {
    assert.ok(blocks.warnings.includes(drawFailureWarning), 'a figure that could not be drawn is reported');
  }
  for (const id of [mockupBlockId('ekran-glowny'), chartBlockId('wypozyczenia'), tableBlockId('pola-wyszukiwania'), 'sections.0.steps.0.title', 'visual.title']) {
    assert.ok(hasBlock(blocks, id), `${id} survives the broken siblings`);
  }

  const insert = blockOf(blocks, 'ins-after-table-1');
  assert.equal(insert.inserted, true);
  assert.equal(insert.text, 'Akapit po tabeli.');
  assert.ok(blocks.blocks.at(-1)?.id !== insert.id, 'an insert after a visual keeps its place');
  assert.ok(!blocks.warnings.some((warning) => orphanWarning.test(warning)));
});

// ---- visual profile: device frames, skins and big domain tables ---------------------------------

const hasText = (calls: TextCall[], text: string): boolean => calls.some((call) => call.text === text);

function profileInput(profile: BriefDocumentInput['visualProfile'], mockups: MockupSpec[]): BriefDocumentInput {
  return {
    ...minimalInput(),
    visuals: [{ diagrams: [], mockups, charts: [], tables: [] }],
    visualProfile: profile,
  };
}

test('medieval documents have a themed title, castle backdrop and paper even before artwork is ready', async () => {
  const original = PDFKitDocument.prototype.rect;
  const rectangles: number[][] = [];
  PDFKitDocument.prototype.rect = function (x: number, y: number, width: number, height: number) {
    rectangles.push([x, y, width, height]);
    return original.call(this, x, y, width, height);
  };
  try {
    const input = {
      ...minimalInput(), projectName: 'Plemionka',
      summary: 'Średniowieczna gra przeglądarkowa z zamkami i budową osady.',
      designSystem: 'Pergamin i średniowieczne królestwo.',
      artworks: [],
    };
    const result = await renderProjectBriefDocument(input);
    const title = result.blocks.blocks.find(block => block.id === 'cover.title');
    assert.equal(title?.style.font, 'serif');
    assert.equal(title?.style.color, '#fff5e0');
    assert.ok(rectangles.some(([x, , width, height]) => x === 315 && width === 66 && height === 94),
      'the castle silhouette is drawn without an AI image');
    assert.ok(rectangles.some(([x, , width]) => x === 0 && width === 5),
      'the themed accent continues on content pages');
    assert.deepEqual(result.blocks.warnings, []);
    assertBlockMapSound(result.blocks, 'themed medieval cover');
  } finally {
    PDFKitDocument.prototype.rect = original;
  }
});

test('a visual profile with a browser frame redraws a phone mockup as a browser window without warnings', async () => {
  const phone = mockup('ekran-glowny', 'phone', 'Ekran główny aplikacji');
  const styled = await withTextSpy(() => renderProjectBriefDocument(profileInput({ skin: 'parchment', devices: ['browser'] }, [phone])));
  assert.deepEqual(styled.result.blocks.warnings, []);
  assert.ok(hasBlock(styled.result.blocks, mockupBlockId('ekran-glowny')));
  assert.ok(hasText(styled.calls, 'app.example.com'), 'the address bar of the browser frame is drawn');
  assertBlockMapSound(styled.result.blocks, 'parchment browser document');
  assertInsideContentArea(styled.result.blocks, 'parchment browser document');
  assert.equal((await loadPdf(styled.result.pdf)).getPageCount(), styled.result.pageCount);

  const plain = await withTextSpy(() => renderProjectBriefDocument(profileInput(undefined, [phone])));
  assert.deepEqual(plain.result.blocks.warnings, []);
  assert.ok(!hasText(plain.calls, 'app.example.com'), 'without a profile the phone frame is kept');
  assert.notDeepEqual(styled.result.pdf, plain.result.pdf);
});

test('every skin and device of a visual profile renders a mockup document without warnings', async () => {
  const mockups = [mockup('ekran-glowny', 'phone', 'Ekran główny aplikacji'), mockup('pulpit', 'desktop', 'Pulpit bibliotekarza')];
  for (const [skin, devices] of [
    ['dark_fantasy', ['tv']], ['sci_fi', ['terminal']], ['neon', ['tablet', 'phone']], ['luxury', ['desktop']], ['playful', ['browser', 'phone']],
  ] as const) {
    const { blocks } = await renderProjectBriefDocument(profileInput({ skin, devices: [...devices] }, mockups));
    assert.deepEqual(blocks.warnings, [], `${skin}: ${devices.join(', ')}`);
    assert.ok(hasBlock(blocks, mockupBlockId('ekran-glowny')) && hasBlock(blocks, mockupBlockId('pulpit')), skin);
  }
});

test('frames outside the allowed devices are mapped and phones are grouped only when phones are allowed', async () => {
  const phones = ['ekran-a', 'ekran-b', 'ekran-c'].map((id) => mockup(id, 'phone', `Ekran ${id}`));
  const grouped = await renderProjectBriefDocument(profileInput({ skin: 'clean', devices: ['phone'] }, phones));
  assert.ok(hasBlock(grouped.blocks, mockupBlockId('ekran-a')) && !hasBlock(grouped.blocks, mockupBlockId('ekran-b')), 'three phones share one figure');
  const same = await renderProjectBriefDocument(profileInput(undefined, phones));
  assert.deepEqual(same.blocks.blocks.map((block) => block.id), grouped.blocks.blocks.map((block) => block.id), 'a phone-only profile changes nothing');

  const { result, calls } = await withTextSpy(() => renderProjectBriefDocument(profileInput({ skin: 'clean', devices: ['browser'] }, phones)));
  for (const id of ['ekran-a', 'ekran-b', 'ekran-c']) assert.ok(hasBlock(result.blocks, mockupBlockId(id)), `${id} has its own browser figure`);
  assert.equal(calls.filter((call) => call.text === 'app.example.com').length, 3);
  assert.deepEqual(result.blocks.warnings, []);
});

test('a profile does not break the handling of unreadable or unknown mockup devices', async () => {
  const broken = mockup('ekran-zepsuty', 'phone', 'Makieta ze zepsutym polem');
  Object.defineProperty(broken, 'screenTitle', { get(): string { throw new Error('screenTitle cannot be read'); } });
  const unknown = { ...mockup('ekran-obcy', 'desktop', 'Ekran na hologramie'), device: 'hologram' } as unknown as MockupSpec;
  const { blocks } = await renderProjectBriefDocument(profileInput(
    { skin: 'steampunk', devices: ['desktop'] }, [mockup('ekran-glowny', 'phone', 'Ekran główny aplikacji'), broken, unknown],
  ));
  assert.ok(hasBlock(blocks, mockupBlockId('ekran-glowny')));
  assert.ok(hasBlock(blocks, mockupBlockId('ekran-obcy')));
  assert.ok(blocks.warnings.every((warning) => warning === drawFailureWarning), JSON.stringify(blocks.warnings));
});

const townHallColumns = ['Nazwa budynku', 'Drewno', 'Kamień', 'Złoto', 'Czas budowy', 'Wymagania', 'Efekt', 'Poziom max'];
const townHallRows = (cellText = ''): string[][] => Array.from({ length: 24 }, (_unused, index) => {
  const id = `B${String(index + 1).padStart(2, '0')}`;
  return [
    id, String(40 + index * 5), String(20 + index * 7), String(10 + index * 3), `${1 + (index % 5)} godz. ${(index % 4) * 15} min`,
    cellText || `Ratusz poz. ${1 + (index % 6)}, Kuźnia poz. ${1 + (index % 3)}`,
    cellText || `Odblokowuje nowe budynki i zwiększa przychód osady o ${3 + index}% na godzinę`, String(1 + (index % 10)),
  ];
});

async function renderTownHall(rows: string[][], title = 'Budynki dostępne w Ratuszu') {
  const table = visualTable('ratusz-budynki', { title, columns: townHallColumns, rows });
  return withTextSpy(() => renderProjectBriefDocument({
    ...minimalInput(), visuals: [{ diagrams: [], mockups: [], charts: [], tables: [table] }], visualProfile: { skin: 'parchment', devices: ['browser'] },
  }));
}

test('a 24 x 8 table splits over pages with its header repeated and no row left alone', async () => {
  const { result, calls } = await renderTownHall(townHallRows());
  const { blocks } = result;
  assert.deepEqual(blocks.warnings, []);
  const table = blockOf(blocks, tableBlockId('ratusz-budynki'));
  const pages = table.rects.map((rect) => rect.page);
  assert.ok(pages.length >= 2, `the table spans ${pages.length} page(s)`);
  assert.deepEqual(pages, pages.map((_page, index) => pages[0]! + index), 'the fragments sit on consecutive pages');
  assert.equal(pageOf(blocks, `${table.id}.caption`), pages[0], 'the caption stays on the page where the table starts');
  assertInsideContentArea(blocks, 'town hall table');

  for (const page of pages) {
    for (const header of ['Wymagania', 'Efekt']) {
      assert.equal(calls.filter((call) => call.page === page && call.text === header).length, 1, `page ${page}: header «${header}» is drawn once`);
    }
  }
  const rowsPerPage = new Map<number, number>();
  const order: number[] = [];
  for (let index = 1; index <= 24; index += 1) {
    const label = `B${String(index).padStart(2, '0')}`;
    const drawn = calls.filter((call) => call.text === label);
    assert.equal(drawn.length, 1, `row ${label} is drawn exactly once`);
    rowsPerPage.set(drawn[0]!.page, (rowsPerPage.get(drawn[0]!.page) ?? 0) + 1);
    order.push(drawn[0]!.page);
  }
  assert.deepEqual(order, [...order].sort((left, right) => left - right), 'rows keep their order across pages');
  assert.deepEqual([...rowsPerPage.keys()].sort((left, right) => left - right), pages, 'rows are drawn on exactly the fragment pages');
  for (const [page, count] of rowsPerPage) assert.ok(count >= 2, `page ${page} holds a lone row`);
});

test('a 24 x 8 table with 240-character cells is drawn completely, without clipping warnings', async () => {
  const sentence = 'Budynek dostarcza surowce, zwiększa limity magazynów i odblokowuje kolejne ulepszenia miasta. ';
  const text = sentence.repeat(3).slice(0, 240).trim();
  const rows = townHallRows(text).map((row, index) => [`B${String(index + 1).padStart(2, '0')}`, ...row.slice(1)]);
  const { result, calls } = await renderTownHall(rows, 'Ogromna tabela budynków');
  assert.deepEqual(result.blocks.warnings, []);
  assert.ok(blockOf(result.blocks, tableBlockId('ratusz-budynki')).rects.length >= 4, 'a table with very tall rows needs many pages');
  for (let index = 1; index <= 24; index += 1) {
    assert.equal(calls.filter((call) => call.text === `B${String(index).padStart(2, '0')}`).length, 1, `row ${index} is drawn once`);
  }
  assertInsideContentArea(result.blocks, 'tall-cell table');
});

// ---- regressions: malformed visuals, plural forms and insert anchors -----------------------------

const malformedVisualWarning = 'Nie udało się dodać jednego z diagramów, makiet, wykresów lub tabel.';

function diagramSpec(id: string, kind: DiagramSpec['kind']): DiagramSpec {
  return {
    id, kind, title: 'Przepływ rezerwacji książki', direction: 'LR',
    caption: 'Droga rezerwacji od wyszukania pozycji do odbioru w bibliotece.',
    nodes: [
      { id: 'szukanie', label: 'Wyszukanie', detail: 'katalog', shape: 'start', tone: 'primary', group: '' },
      { id: 'rezerwacja', label: 'Rezerwacja', detail: 'termin odbioru', shape: 'box', tone: 'secondary', group: '' },
      { id: 'odbior', label: 'Odbiór', detail: 'bibliotekarz', shape: 'end', tone: 'success', group: '' },
    ],
    edges: [
      { from: 'szukanie', to: 'rezerwacja', label: 'wybór', style: 'solid' },
      { from: 'rezerwacja', to: 'odbior', label: 'potwierdzenie', style: 'solid' },
    ],
  };
}

test('a malformed visual is skipped with a warning while its siblings are still drawn', async () => {
  const visuals = {
    diagrams: [null, undefined],
    mockups: [mockup('ekran-glowny', 'phone', 'Ekran główny aplikacji')],
    charts: [chart('wypozyczenia', 'bar')],
    tables: [{ ...visualTable('tabela-bez-kolumn'), columns: undefined }, null, visualTable('pola-wyszukiwania')],
  } as unknown as ProjectBriefVisuals;
  const { blocks } = await renderProjectBriefDocument({ ...minimalInput(), visuals: [visuals] });
  assert.ok(blocks.warnings.includes(malformedVisualWarning), JSON.stringify(blocks.warnings));
  assert.equal(hasBlock(blocks, tableBlockId('tabela-bez-kolumn')), false);
  for (const id of [mockupBlockId('ekran-glowny'), chartBlockId('wypozyczenia'), tableBlockId('pola-wyszukiwania')]) {
    assert.ok(hasBlock(blocks, id), `${id} survives the malformed sibling`);
  }
});

test('visuals without any lists are treated as an empty set', async () => {
  const { blocks, pageCount } = await renderProjectBriefDocument({
    ...minimalInput(), visuals: [{} as unknown as ProjectBriefVisuals],
  });
  assert.deepEqual(blocks.warnings, []);
  assert.equal(blocks.pages.length, pageCount);
  assert.equal(blocks.blocks.some((block) => /^sections\.0\.visual\.(diagram|mockup|chart|table)\./.test(block.id)), false);
});

test('the scope line names the number of chapters in the correct Polish plural form', async () => {
  const input = buildInput();
  const scopeOf = async (count: number): Promise<string> => {
    const sections = Array.from({ length: count }, (_unused, index) => input.sections[index % input.sections.length]!);
    const { blocks } = await renderProjectBriefDocument({ ...input, sections });
    return blockOf(blocks, 'doc.about.scope').text;
  };
  assert.ok((await scopeOf(1)).endsWith('1 rozdział'));
  assert.ok((await scopeOf(3)).endsWith('3 rozdziały'));
  assert.ok((await scopeOf(5)).endsWith('5 rozdziałów'));
});

test('an insert anchored at any block of the document is placed right after it and never orphaned', async () => {
  const rich: ProjectBriefVisuals = {
    diagrams: [diagramSpec('przeplyw-rezerwacji', 'flow'), diagramSpec('uklad-systemu', 'architecture')],
    mockups: [mockup('ekran-glowny', 'phone', 'Ekran główny aplikacji'), mockup('pulpit', 'desktop', 'Pulpit bibliotekarza')],
    charts: [chart('wypozyczenia', 'bar')],
    tables: [visualTable('pola-wyszukiwania')],
  };
  const input: BriefDocumentInput = { ...buildInput(), visuals: [rich, null, null] };
  const base = await renderProjectBriefDocument(input);
  const anchors = [...new Set(base.blocks.blocks.filter((block) => !block.inserted).map((block) => block.anchor))];
  assert.ok(anchors.length > 60, `a realistic document has many anchors, got ${anchors.length}`);

  const chunkSize = 100;
  for (let start = 0; start < anchors.length; start += chunkSize) {
    const inserts = anchors.slice(start, start + chunkSize).map((after, offset): ProjectBriefInsert => ({
      id: `ins-anchor-${String(start + offset + 1).padStart(6, '0')}`, after, kind: 'paragraph', text: `Wstawka po ${after}`,
    }));
    const { blocks } = await renderProjectBriefDocument({ ...input, layout: { ...emptyProjectBriefLayout(), inserts } });
    assert.ok(!blocks.warnings.some((warning) => orphanWarning.test(warning)), JSON.stringify(blocks.warnings));
    for (const insert of inserts) {
      const placed = blockOf(blocks, insert.id);
      const anchor = blocks.blocks.find((block) => block.id === insert.after);
      if (!anchor) continue;
      const anchorPage = anchor.rects.at(-1)!.page;
      const insertPage = placed.rects[0]!.page;
      assert.ok(
        insertPage >= anchorPage && insertPage - anchorPage <= 1,
        `an insert after ${insert.after} (page ${anchorPage}) landed on page ${insertPage}`,
      );
    }
  }
});
