import { createHash } from 'node:crypto';
import type { Prisma } from '../generated/prisma/client.ts';
import { encryptSecret } from '../security/secrets.ts';
import type { BriefDocumentInput } from './project-brief-document.ts';
import { artworkChapterIndex } from './project-brief-document.ts';
import { DocumentKit } from './project-brief-kit.ts';
import { buildBlockMap, contentWidth, renderFlow, type BlockMapPayload } from './project-brief-layout.ts';
import type { ProjectBriefLayout } from './project-brief-edits.ts';
import { palette, textStyles } from './project-brief-theme.ts';
import { drawImageFit, openImageOnce } from './project-brief-widgets.ts';
import { z } from 'zod';
import { emptyProjectBriefLayout, isEmptyProjectBriefLayout, projectBriefLayoutSchema } from './project-brief-edits.ts';

type Chapter = { title: string; paragraphs: string[] };
type DeveloperDocument = { title: string; suffix: DeveloperDocumentSuffix; chapters: Chapter[] };
export const developerDocumentSuffixes = [
  'gdd-gameplay', 'architektura-techniczna', 'ui-input-dostepnosc', 'qa-build-release',
] as const;
export const developerDocumentSuffixSchema = z.string().regex(/^(?:gdd-gameplay|architektura-techniczna|ui-input-dostepnosc|qa-build-release|extra-[a-z0-9]+(?:-[a-z0-9]+)*)$/).max(80);
export type DeveloperDocumentSuffix = string;
export const developerDocumentImageSchema = z.object({
  fileId: z.string().cuid(),
  after: z.string().regex(/^(title|chapter-(0|[1-9]\d*)(-(0|[1-9]\d*))?)$/),
  name: z.string().min(1).max(200),
}).strict();
export const developerDocumentSnapshotSchema = z.object({
  projectName: z.string().min(1).max(200),
  title: z.string().min(1).max(200),
  suffix: developerDocumentSuffixSchema,
  chapters: z.array(z.object({
    title: z.string(),
    paragraphs: z.array(z.string()),
  }).strict()),
  artworks: z.array(z.object({
    index: z.number().int().nonnegative(),
    chapterIndices: z.array(z.number().int().nonnegative()),
    title: z.string(),
    description: z.string(),
    fileId: z.string().min(1).optional(),
  }).strict()),
  images: z.array(developerDocumentImageSchema).max(100).default([])
    .refine((images) => new Set(images.map((image) => image.fileId)).size === images.length, {
      message: 'Obraz nie może występować dwukrotnie w tym dokumencie.',
    }),
  layout: projectBriefLayoutSchema,
}).strict();
export const persistedDeveloperDocumentSnapshotSchema = developerDocumentSnapshotSchema.extend({
  artworks: z.array(developerDocumentSnapshotSchema.shape.artworks.element.extend({
    fileId: z.string().min(1),
  })),
});
export type DeveloperDocumentSnapshot = z.infer<typeof developerDocumentSnapshotSchema>;
export type DeveloperPdf = {
  title: string;
  suffix: string;
  filename: string;
  pdf: Buffer;
  pageCount: number;
  extractedText: string;
  blocks: BlockMapPayload;
  snapshot: DeveloperDocumentSnapshot;
};

export function developerDocumentText(snapshot: DeveloperDocumentSnapshot, id: string): string | undefined {
  const match = /^chapter-(0|[1-9]\d*)(?:-(0|[1-9]\d*))?$/.exec(id);
  if (!match || snapshot.layout.hidden.includes(id)) return undefined;
  const chapter = snapshot.chapters[Number(match[1])];
  if (!chapter) return undefined;
  const original = match[2] === undefined
    ? chapter.title
    : chapter.paragraphs.filter((text) => text.trim())[Number(match[2])];
  if (original === undefined) return undefined;
  const text = Object.hasOwn(snapshot.layout.text, id) ? snapshot.layout.text[id] : original;
  return text?.trim() ? text : undefined;
}

export function projectBriefFilenameSlug(name: string): string {
  return name.normalize('NFD').replace(/\p{Diacritic}/gu, '').toLowerCase()
    .replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 90) || 'projekt';
}

type DeveloperDocumentInput = BriefDocumentInput & {
  surveyMetadata?: { technologyPreferences: string; gameModes?: string };
  partial?: boolean;
};

function developerDocuments(input: DeveloperDocumentInput): DeveloperDocument[] {
  const technical = input.specification?.technicalOverview;
  const modules = input.sections.map((section, index) => ({
    section, directory: `module-${String(index + 1).padStart(2, '0')}`,
  }));
  const decisions = input.specification;
  const references = [
    `Dokumenty tego pakietu: GDD i gameplay; architektura techniczna; UI, sterowanie i dostępność; QA, build i utrzymanie${decisions?.additionalDocuments?.map((document) => `; ${document.title}`).join('') ?? ''}. Pełna specyfikacja pozostaje osobnym PDF-em w edytorze.`,
    'Status: plan implementacji, nie raport z działającego produktu. Propozycje wymagają zatwierdzenia; kryteria testów nie oznaczają wykonanych testów.',
  ];
  return [
    {
      title: 'GDD — projekt rozgrywki', suffix: 'gdd-gameplay',
      chapters: [
        { title: 'Wizja i zakres', paragraphs: [input.summary, ...references,
          ...(input.surveyMetadata?.gameModes !== undefined
            ? [`Tryby gry i multiplayer: ${input.surveyMetadata.gameModes || 'Nie określono w ankiecie.'}`]
            : []),
        ] },
        ...(decisions ? [{
          title: 'Założenia i decyzje projektowe',
          paragraphs: [
            ...decisions.assumptions,
            ...decisions.decisions.map((item) => `${item.source === 'user' ? 'Decyzja użytkownika' : 'Propozycja AI'}: ${item.decision}\nUzasadnienie: ${item.rationale}`),
          ],
        }] : []),
        ...input.sections.map((section) => ({
          title: section.name,
          paragraphs: [`Cel i reguły:\n${section.purpose}`, `Przebieg doświadczenia gracza / użytkownika:\n${section.userExperience}`],
        })),
      ],
    },
    {
      title: 'Architektura techniczna i struktura repozytorium', suffix: 'architektura-techniczna',
      chapters: [
        { title: 'Zakres techniczny', paragraphs: [input.summary, ...references] },
        {
          title: 'Stos i granice systemu',
          paragraphs: technical ? [
            `Status decyzji: ${technical.decisionStatus}`,
            `Platformy: ${technical.platforms}\nSilnik: ${technical.engine}\nKlient: ${technical.client}\nBackend: ${technical.backend}\nDane: ${technical.database}\nHosting: ${technical.hosting}`,
            technical.rationale,
          ] : ['Silnik i stos techniczny nie zostały zapisane w specyfikacji. Wymagają decyzji przed implementacją; poniższy podział jest logiczną propozycją, nie wykrytym drzewem plików.'],
        },
        {
          title: 'Język programowania i preferencje technologiczne',
          paragraphs: [input.surveyMetadata?.technologyPreferences
            ? `Preferencje z ankiety (w tym język programowania, jeśli wskazany): ${input.surveyMetadata.technologyPreferences}`
            : 'Język programowania i preferencje technologiczne nie zostały określone w ankiecie; wymagają decyzji.'],
        },
        {
          title: 'Proponowane drzewo plików i odpowiedzialności',
          paragraphs: [
            `Repozytorium: ${input.repository ?? 'jeszcze nie przypisano'}. To proponowany podział logiczny; rozszerzenia plików i katalogi silnika należy dopasować do zatwierdzonego stosu. Nie opisuje istniejącego kodu.`,
            [
              'src/',
              '  input/ — mapowanie wejścia na akcje',
              '  ui/ — widoki i prezentacja stanu',
              ...modules.map(({ section, directory }) => `  ${directory}/ — ${section.name}`),
              'data/ — definicje i parametry, bez sekretów',
              'assets/ — zasoby wizualne i dźwiękowe',
              'tests/ — scenariusze z planu QA',
              'docs/ — dokumentacja i decyzje',
              'scripts/ — zatwierdzone polecenia build i release',
            ].join('\n'),
          ],
        },
        {
          title: 'Proponowany przepływ danych',
          paragraphs: [
            'Wejście użytkownika → mapowanie akcji → walidacja warunków modułu → zmiana stanu → aktualizacja UI. Zapis trwały i komunikację z backendem włączać tylko tam, gdzie wymaga tego zatwierdzona specyfikacja. Błąd walidacji nie może częściowo zmienić stanu.',
            ...(decisions?.sections.map((section) => `${section.name}: ${section.scope}\nZależności: ${section.dependencies.map((id) => decisions.sections.find((item) => item.id === id)?.name ?? id).join(', ') || 'brak zadeklarowanych'}`) ?? []),
          ],
        },
        ...modules.map(({ section, directory }) => ({
          title: `${section.name} — ${directory}`,
          paragraphs: [
            ...section.components.map((item) => `${item.name}: ${item.description}`),
            ...section.steps.map((item) => `${item.title}: ${item.details}`),
          ],
        })),
      ],
    },
    {
      title: 'UI, sterowanie i dostępność', suffix: 'ui-input-dostepnosc',
      chapters: [
        { title: 'Kierunek interfejsu', paragraphs: [input.designSystem, ...references] },
        ...input.sections.map((section) => ({
          title: section.name,
          paragraphs: [section.interfaceDescription, `Kontekst działania:\n${section.userExperience}`],
        })),
        {
          title: 'Proponowany kontrakt wejścia i dostępności',
          paragraphs: [
            'Dla każdej akcji ustalić obsługiwane urządzenia, mapowanie wejścia, warunki dostępności i efekt widoczny w UI. Dopasować do platform ze specyfikacji; nie zakładać obsługi klawiatury lub dotyku na każdej platformie.',
            'Zweryfikować czytelny fokus i nawigację bez myszy tam, gdzie platforma je obsługuje, skalowanie tekstu, kontrast, etykiety kontrolek oraz komunikaty błędów. Nie przekazywać ważnej informacji tylko kolorem lub dźwiękiem.',
            'Sprawdzić zmianę rozmiaru widoku, pauzę lub utratę fokusu, powtarzane wejście i anulowanie akcji. Ograniczenie animacji i alternatywne sterowanie traktować jako propozycje do zatwierdzenia, nie ukończone funkcje.',
          ],
        },
      ],
    },
    {
      title: 'QA, build, release i utrzymanie', suffix: 'qa-build-release',
      chapters: [
        { title: 'Strategia weryfikacji', paragraphs: [input.summary, ...references, 'Każdy przypadek poniżej wymaga przygotowania danych, wskazania oczekiwanego wyniku oraz zapisania wyniku faktycznego i dowodu. Brak wykonania oznacza „niezweryfikowane”.'] },
        ...input.sections.map((section, sectionIndex) => ({
          title: section.name,
          paragraphs: [
            ...section.tests.map((test, index) => `TC-${sectionIndex + 1}-${index + 1}: ${test}`),
            ...section.risks.map((risk) => `Ryzyko do weryfikacji: ${risk}`),
          ],
        })),
        {
          title: 'Proponowane bramki build i release',
          paragraphs: [
            'Build: pobrać wskazaną rewizję, odtworzyć zależności zatwierdzonym narzędziem, uruchomić analizę statyczną i testy jednostkowe, zbudować artefakt dla docelowych platform. Dokładne polecenia i wersje zapisać po wyborze stosu; nie ma tutaj deklaracji wykonania builda.',
            'Release: przeprowadzić testy integracyjne i smoke test artefaktu, sprawdzić sterowanie i dostępność na docelowym urządzeniu, zablokować wydanie przy błędach krytycznych. Zapisać rewizję, konfigurację, znane ograniczenia, licencje zasobów i instrukcję uruchomienia.',
            'Utrzymanie: określić właściciela wydania, sposób zbierania błędów i odtwarzania scenariuszy. Utrzymać poprzedni artefakt na potrzeby rollbacku; jeśli są dane trwałe, zweryfikować kopię i odtworzenie przed zmianą formatu. Aktualizować dokumenty i testy przy zmianie reguł.',
          ],
        },
        ...(input.quality ? [{
          title: 'Wynik przeglądu dokumentacji — nie testów produktu',
          paragraphs: [input.quality.status, ...input.quality.findings, ...input.quality.unresolvedRisks],
        }] : []),
      ],
    },
    ...(decisions?.additionalDocuments ?? []).map((document): DeveloperDocument => ({
      title: document.title,
      suffix: document.suffix,
      chapters: [
        { title: 'Zakres dokumentu', paragraphs: [document.purpose, ...references] },
        ...document.sectionIds.flatMap((id) => {
          const index = decisions!.sections.findIndex((section) => section.id === id);
          const outline = decisions!.sections[index];
          const section = input.sections[index];
          if (!outline || !section || section.name !== outline.name) {
            if (input.partial) return [];
            throw new Error(`Brakuje rozdziału ${id} dokumentu ${document.title}.`);
          }
          return [{
            title: section.name,
            paragraphs: [
              section.purpose, section.userExperience, section.interfaceDescription,
              ...section.components.map((item) => `${item.name}: ${item.description}`),
              ...section.steps.map((item) => `${item.title}: ${item.details}`),
              ...section.risks.map((item) => `Ryzyko: ${item}`),
              ...section.tests.map((item) => `Kryterium odbioru: ${item}`),
            ],
          }];
        }),
      ],
    })),
  ];
}

export async function renderProjectBriefDeveloperPdfs(
  input: DeveloperDocumentInput,
  suffix?: DeveloperDocumentSuffix,
  layouts: Partial<Record<DeveloperDocumentSuffix, ProjectBriefLayout>> = {},
): Promise<DeveloperPdf[]> {
  const outputs: DeveloperPdf[] = [];
  for (const document of developerDocuments(input)) {
    if (suffix && document.suffix !== suffix) continue;
    const sourceChapters = input.citations.length ? [...document.chapters, {
      title: 'Źródła specyfikacji',
      paragraphs: input.citations.map((citation) => `${citation.title}\n${citation.url}`),
    }] : document.chapters;
    const includedArtworks = input.artworks.flatMap((art, artworkIndex) => {
      if (document.suffix === 'gdd-gameplay' && art.kind !== 'interface' ||
          document.suffix === 'ui-input-dostepnosc' && art.kind === 'interface') {
        const sectionIndex = artworkChapterIndex(input.sections, art, artworkIndex);
        const chapterIndices = sourceChapters.flatMap((chapter, chapterIndex) =>
          input.sections.findIndex((section) => section.name === chapter.title) === sectionIndex
            ? [chapterIndex] : [],
        );
        return [{ art, artworkIndex, chapterIndices }];
      }
      return [];
    });
    const snapshot: DeveloperDocumentSnapshot = {
      projectName: input.projectName, title: document.title, suffix: document.suffix,
      chapters: sourceChapters,
      artworks: includedArtworks.map(({ art, artworkIndex, chapterIndices }) => ({
        index: artworkIndex, chapterIndices, title: art.title, description: art.description,
      })),
      images: [],
      layout: layouts[document.suffix] ?? emptyProjectBriefLayout(),
    };
    const bytes = new Map(includedArtworks.map(({ art, artworkIndex }) => [artworkIndex, art.bytes]));
    outputs.push(await renderProjectBriefDeveloperSnapshot(snapshot, bytes, input.generatedAt));
  }
  return outputs;
}

export async function renderProjectBriefDeveloperSnapshot(
  snapshot: DeveloperDocumentSnapshot,
  artworkBytes: ReadonlyMap<number, Buffer>,
  generatedAt?: Date,
  imageBytes: ReadonlyMap<string, Buffer> = new Map(),
): Promise<DeveloperPdf> {
    const slug = projectBriefFilenameSlug(snapshot.projectName);
    const holder: { kit?: DocumentKit } = {};
    const rendered = await renderFlow((doc) => {
      const kit = new DocumentKit(snapshot.layout);
      holder.kit = kit;
      const renderImagesAfter = (anchor: string) => {
        for (const inserted of snapshot.images.filter((image) => image.after === anchor)) {
          const bytes = imageBytes.get(inserted.fileId);
          if (!bytes) throw new Error(`Brakuje zdjęcia PDF: ${inserted.name}`);
          const image = openImageOnce(doc, bytes);
          if (!image) throw new Error(`Nie można odczytać zdjęcia PDF: ${inserted.name}`);
          const scale = Math.min(contentWidth / image.width, 250 / image.height);
          const width = image.width * scale;
          const height = image.height * scale;
          kit.figure({
            id: `image-${inserted.fileId}`,
            label: `Zdjęcie: ${inserted.name}`,
            visual: { width, height, draw: (page, x, y) => drawImageFit(page, image, x, y, width, height) },
            floatable: false,
          });
        }
      };
      kit.paragraph({
        id: 'title', kind: 'title', label: snapshot.title,
        text: `${snapshot.projectName}\n${snapshot.title}`, style: { ...textStyles.title, size: 24, color: palette.ink },
      }, { spaceAfter: 20, keepWithNext: true });
      renderImagesAfter('title');
      snapshot.chapters.forEach((chapter, index) => {
        kit.paragraph({
          id: `chapter-${index}`, kind: 'heading', label: chapter.title,
          text: chapter.title, style: textStyles.heading, aiTarget: true,
        }, { spaceBefore: 12, spaceAfter: 8, keepWithNext: true,
          heading: { title: kit.effectiveText(`chapter-${index}`, chapter.title), level: 1, dest: `chapter-${index}`, outline: true } });
        renderImagesAfter(`chapter-${index}`);
        chapter.paragraphs.filter((text) => text.trim()).forEach((text, paragraph) => {
          kit.paragraph({
            id: `chapter-${index}-${paragraph}`, kind: 'paragraph', label: chapter.title,
            text, style: { ...textStyles.body, align: 'left' }, aiTarget: true,
          }, { spaceAfter: 8 });
          renderImagesAfter(`chapter-${index}-${paragraph}`);
        });
        for (const art of snapshot.artworks.filter((item) => item.chapterIndices.includes(index))) {
          const bytes = artworkBytes.get(art.index);
          if (!bytes) throw new Error(`Brakuje ilustracji PDF: ${art.title}`);
          const image = openImageOnce(doc, bytes);
          if (!image) throw new Error(`Nie można odczytać ilustracji PDF: ${art.title}`);
          const scale = Math.min(contentWidth / image.width, 250 / image.height);
          const width = image.width * scale;
          const height = image.height * scale;
          kit.figure({
            id: `chapter-${index}-artwork-${art.index}`,
            label: `Concept art: ${art.title}`,
            visual: { width, height, draw: (page, x, y) => drawImageFit(page, image, x, y, width, height) },
            caption: { id: `chapter-${index}-artwork-${art.index}-caption`, text: art.title },
            floatable: false,
          });
        }
      });
      kit.finish();
      return kit.items;
    }, {
      title: `${snapshot.projectName} — ${snapshot.title}`, author: 'Copilot Control Center',
      subject: snapshot.title, createdAt: generatedAt,
      chrome: { headerLeft: snapshot.title, footerLeft: snapshot.projectName, coverPages: 0 },
    });
    const kit = holder.kit!;
    const blocks = buildBlockMap(rendered.laidOut, kit.hidden, kit.warnings);
    return {
      title: snapshot.title, suffix: snapshot.suffix,
      filename: `projekt-${slug}-${snapshot.suffix}.pdf`,
      pdf: rendered.pdf, pageCount: rendered.pageCount, blocks, snapshot,
      extractedText: isEmptyProjectBriefLayout(snapshot.layout)
        ? [snapshot.projectName, snapshot.title, ...snapshot.chapters.flatMap((chapter) => [chapter.title, ...chapter.paragraphs]),
          ...snapshot.artworks.flatMap((art) => [art.title, art.description])].join('\n\n')
        : [...blocks.blocks.map((block) => block.text), ...snapshot.artworks.map((art) => art.description)]
          .filter(Boolean).join('\n\n'),
    };
}

// The caller owns the existing project lock, ownership check and transaction.
export async function saveProjectBriefDeveloperPdfs(
  tx: Pick<Prisma.TransactionClient, 'workspaceFile' | 'document'>,
  owner: {
    userId: string;
    projectId: string;
    teamId: string | null;
    projectBriefApprovalPending: boolean;
  },
  documents: readonly DeveloperPdf[],
  encryptionKey: string,
  artworkFiles: ReadonlyArray<{ id: string }>,
) {
  const files = [];
  for (const document of documents) {
    const contentHash = createHash('sha256').update(document.pdf).digest('hex');
    const encryptedContent = encryptSecret(document.pdf.toString('base64'), encryptionKey);
    const file = await tx.workspaceFile.create({
      data: {
        userId: owner.userId, projectId: owner.projectId, filename: document.filename,
        sizeBytes: document.pdf.length, contentHash, encryptedContent,
        projectBriefApprovalPending: owner.projectBriefApprovalPending,
      },
      select: { id: true, filename: true, sizeBytes: true },
    });
    const savedDocument = await tx.document.create({
      data: {
        projectId: owner.projectId, teamId: owner.teamId, filename: document.filename,
        projectBriefApprovalPending: owner.projectBriefApprovalPending,
        versions: {
          create: {
            uploadedById: owner.userId, version: 1, contentHash, encryptedContent,
            sizeBytes: document.pdf.length, pageCount: document.pageCount,
            extractedText: document.extractedText,
          },
        },
      },
      select: { id: true },
    });
    const snapshot = {
      ...document.snapshot,
      artworks: document.snapshot.artworks.map((art) => {
        const fileId = artworkFiles[art.index]?.id;
        if (!fileId) throw new Error(`Nie zapisano ilustracji dokumentu: ${art.title}`);
        return { ...art, fileId };
      }),
    };
    files.push({ ...file, documentId: savedDocument.id, version: 1, title: document.title, suffix: document.suffix, snapshot });
  }
  return files;
}
