import assert from 'node:assert/strict';
import test from 'node:test';
import { retrieveProjectKnowledge } from './project-knowledge.ts';

test('retrieval returns relevant, versioned excerpts with exact PDF page provenance', () => {
  const result = retrieveProjectKnowledge('wymagania bezpiecznego logowania i uwierzytelniania', [
    {
      id: 'doc-1', filename: 'wymagania.pdf', version: 3,
      extractedText: 'Opis produktu i zakres funkcji.\fLogowanie wymaga MFA oraz rotacji tokenów. Sesja wygasa po 15 minutach.',
    },
    {
      id: 'doc-2', filename: 'marketing.pdf', version: 1,
      extractedText: 'Opis kampanii. Publikacja materiałów w mediach społecznościowych.',
    },
  ]);
  assert.equal(result.length, 1);
  assert.equal(result[0]?.documentId, 'doc-1');
  assert.equal(result[0]?.filename, 'wymagania.pdf');
  assert.equal(result[0]?.version, 3);
  assert.equal(result[0]?.page, 2);
  assert.match(result[0]?.excerpt ?? '', /MFA/);
  assert.equal(result[0]?.startOffset, 0);
});

test('retrieval bounds result count and limits repeated excerpts from the same document', () => {
  const documents = Array.from({ length: 5 }, (_, index) => ({
    id: `doc-${index}`,
    filename: `requirements-${index}.pdf`,
    version: 1,
    extractedText: Array.from({ length: 5 }, (_, page) =>
      `\fAuthentication authorization token security requirement ${index} ${page}`).join(''),
  }));
  const result = retrieveProjectKnowledge('authentication authorization token security', documents, 100);
  assert.equal(result.length, 6);
  assert.ok(result.every(item => item.page !== null && item.excerpt.length <= 1200));
  assert.ok([...new Set(result.map(item => item.documentId))].length >= 3);
  for (const documentId of new Set(result.map(item => item.documentId))) {
    assert.ok(result.filter(item => item.documentId === documentId).length <= 2);
  }
});

test('retrieval returns no evidence for stop-word-only or unmatched queries', () => {
  const documents = [{
    id: 'doc-1', filename: 'brief.pdf', version: 1, extractedText: 'A project specification about account security.',
  }];
  assert.deepEqual(retrieveProjectKnowledge('and the to oraz dla', documents), []);
  assert.deepEqual(retrieveProjectKnowledge('kwantowy silnik teleportacji', documents), []);
});
