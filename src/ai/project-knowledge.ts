export type ProjectKnowledgeDocument = {
  id: string;
  filename: string;
  version: number;
  extractedText: string;
};

export type RetrievedProjectEvidence = {
  documentId: string;
  filename: string;
  version: number;
  page: number | null;
  startOffset: number;
  endOffset: number;
  excerpt: string;
};

type KnowledgeChunk = RetrievedProjectEvidence & {
  terms: string[];
  termCounts: Map<string, number>;
};

const chunkLength = 1200;
const chunkOverlap = 160;
const maximumResults = 6;
const maximumResultsPerDocument = 2;
const stopWords = new Set([
  'a', 'about', 'after', 'and', 'are', 'as', 'at', 'be', 'by', 'for', 'from', 'in',
  'is', 'it', 'of', 'on', 'or', 'that', 'the', 'this', 'to', 'with',
  'aby', 'albo', 'bez', 'co', 'czy', 'dla', 'do', 'i', 'jak', 'jest', 'lub', 'na',
  'oraz', 'po', 'pod', 'przez', 'się', 'tak', 'ten', 'to', 'w', 'we', 'z', 'za',
]);
const polishSuffixes = [
  'owaniami', 'owaniom', 'owanie', 'owania', 'owaniu', 'owego', 'owych', 'owymi',
  'owej', 'owym', 'aniem', 'ania', 'anie', 'eniu', 'enie', 'acjami', 'acjach',
  'acji', 'ację', 'acja', 'acje', 'ami', 'ach', 'iego', 'ego', 'owa', 'owe', 'owy',
  'ów', 'om', 'owi', 'ej', 'ie', 'a', 'e', 'y', 'u', 'ą', 'ę',
];

function stemPolishTerm(term: string): string {
  for (const suffix of polishSuffixes) {
    if (term.length - suffix.length >= 3 && term.endsWith(suffix)) {
      return term.slice(0, -suffix.length);
    }
  }
  return term;
}

function tokenize(value: string): string[] {
  return (value.normalize('NFKC').toLocaleLowerCase('und').match(/[\p{L}\p{N}]{2,}/gu) ?? [])
    .filter(term => !stopWords.has(term))
    .map(stemPolishTerm);
}

function splitPage(text: string): { startOffset: number; endOffset: number; excerpt: string }[] {
  const chunks: { startOffset: number; endOffset: number; excerpt: string }[] = [];
  let start = 0;
  while (start < text.length) {
    let end = Math.min(start + chunkLength, text.length);
    if (end < text.length) {
      const paragraphBoundary = text.lastIndexOf('\n', end);
      if (paragraphBoundary >= start + Math.floor(chunkLength * 0.6)) end = paragraphBoundary;
    }
    if (end > start && /[\uD800-\uDBFF]/.test(text[end - 1] ?? '')) end -= 1;
    const raw = text.slice(start, end);
    const excerpt = raw.trim();
    const leadingWhitespace = raw.length - raw.trimStart().length;
    if (excerpt) {
      chunks.push({
        startOffset: start + leadingWhitespace,
        endOffset: start + leadingWhitespace + excerpt.length,
        excerpt,
      });
    }
    if (end >= text.length) break;
    start = Math.max(start + 1, end - chunkOverlap);
    if (/[\uDC00-\uDFFF]/.test(text[start] ?? '')) start += 1;
  }
  return chunks;
}

function chunkDocuments(documents: readonly ProjectKnowledgeDocument[]): KnowledgeChunk[] {
  const chunks: KnowledgeChunk[] = [];
  for (const document of documents) {
    const pages = document.extractedText.split('\f');
    const paginated = pages.length > 1;
    pages.forEach((pageText, pageIndex) => {
      for (const piece of splitPage(pageText)) {
        const terms = tokenize(piece.excerpt);
        if (!terms.length) continue;
        const termCounts = new Map<string, number>();
        for (const term of terms) termCounts.set(term, (termCounts.get(term) ?? 0) + 1);
        chunks.push({
          documentId: document.id,
          filename: document.filename,
          version: document.version,
          page: paginated ? pageIndex + 1 : null,
          ...piece,
          terms,
          termCounts,
        });
      }
    });
  }
  return chunks;
}

export function retrieveProjectKnowledge(
  query: string,
  documents: readonly ProjectKnowledgeDocument[],
  limit = maximumResults,
): RetrievedProjectEvidence[] {
  const queryTerms = [...new Set(tokenize(query))].slice(0, 40);
  if (!queryTerms.length || !documents.length || limit <= 0) return [];

  const chunks = chunkDocuments(documents);
  if (!chunks.length) return [];
  const documentFrequency = new Map<string, number>();
  for (const chunk of chunks) {
    for (const term of new Set(chunk.terms)) {
      documentFrequency.set(term, (documentFrequency.get(term) ?? 0) + 1);
    }
  }
  const averageLength = chunks.reduce((sum, chunk) => sum + chunk.terms.length, 0) / chunks.length;
  const scored = chunks.map(chunk => {
    let score = 0;
    for (const term of queryTerms) {
      const frequency = chunk.termCounts.get(term) ?? 0;
      if (!frequency) continue;
      const frequencyAcrossChunks = documentFrequency.get(term) ?? 0;
      const inverseFrequency = Math.log(1 + (chunks.length - frequencyAcrossChunks + 0.5) / (frequencyAcrossChunks + 0.5));
      const normalization = frequency + 1.2 * (0.25 + 0.75 * chunk.terms.length / averageLength);
      score += inverseFrequency * frequency * 2.2 / normalization;
    }
    return { chunk, score };
  }).filter(result => result.score > 0)
    .sort((left, right) => right.score - left.score ||
      left.chunk.documentId.localeCompare(right.chunk.documentId) ||
      (left.chunk.page ?? 0) - (right.chunk.page ?? 0) ||
      left.chunk.startOffset - right.chunk.startOffset);

  const selected: RetrievedProjectEvidence[] = [];
  const perDocument = new Map<string, number>();
  for (const { chunk } of scored) {
    const count = perDocument.get(chunk.documentId) ?? 0;
    if (count >= maximumResultsPerDocument) continue;
    selected.push({
      documentId: chunk.documentId,
      filename: chunk.filename,
      version: chunk.version,
      page: chunk.page,
      startOffset: chunk.startOffset,
      endOffset: chunk.endOffset,
      excerpt: chunk.excerpt,
    });
    perDocument.set(chunk.documentId, count + 1);
    if (selected.length >= Math.min(limit, maximumResults)) break;
  }
  return selected;
}
