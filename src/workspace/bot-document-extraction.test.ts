import assert from 'node:assert/strict';
import test from 'node:test';
import { PDFDocument, StandardFonts } from 'pdf-lib';
import {
  BotDocumentExtractionError,
  extractBotDocumentText,
} from './bot-document-extraction.ts';

test('extracts UTF-8 text files and rejects unsupported, malformed, or oversized uploads', async () => {
  const data = Buffer.from('Wymagany test dokumentu.', 'utf8').toString('base64');
  assert.deepEqual(await extractBotDocumentText('checklist.txt', data), {
    name: 'checklist.txt',
    text: 'Wymagany test dokumentu.',
    sizeBytes: Buffer.byteLength('Wymagany test dokumentu.'),
  });
  await assert.rejects(
    extractBotDocumentText('payload.exe', data),
    (error: unknown) => error instanceof BotDocumentExtractionError && error.reason === 'unsupported',
  );
  await assert.rejects(
    extractBotDocumentText('broken.pdf', data),
    (error: unknown) => error instanceof BotDocumentExtractionError && error.reason === 'invalid',
  );
  await assert.rejects(
    extractBotDocumentText('invalid.txt', Buffer.from([0xff]).toString('base64')),
    (error: unknown) => error instanceof BotDocumentExtractionError && error.reason === 'invalid',
  );
  const oversized = Buffer.alloc(2 * 1024 * 1024 + 1, 0x61).toString('base64');
  await assert.rejects(
    extractBotDocumentText('oversized.txt', oversized),
    (error: unknown) => error instanceof BotDocumentExtractionError && error.reason === 'invalid',
  );
});

test('extracts searchable text from a valid PDF', async () => {
  const pdf = await PDFDocument.create();
  const page = pdf.addPage();
  const font = await pdf.embedFont(StandardFonts.Helvetica);
  page.drawText('PDF reference scale 1:1', { x: 24, y: 720, font });
  const encoded = Buffer.from(await pdf.save()).toString('base64');
  const result = await extractBotDocumentText('scale-reference.pdf', encoded);
  assert.match(result.text, /PDF reference scale 1:1/);
});
