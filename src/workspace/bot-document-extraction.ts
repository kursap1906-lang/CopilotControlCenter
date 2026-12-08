import { spawn } from 'node:child_process';

export const customBotDocumentLimits = {
  count: 5,
  fileBytes: 2 * 1024 * 1024,
  totalBytes: 10 * 1024 * 1024,
  textBytes: 250 * 1024,
};

const textExtensions = new Set([
  'csv',
  'html',
  'json',
  'md',
  'txt',
  'xml',
]);

export class BotDocumentExtractionError extends Error {
  readonly reason:
    | 'invalid'
    | 'unsupported'
    | 'unavailable'
    | 'timeout'
    | 'too_large'
    | 'no_text';

  constructor(
    reason: BotDocumentExtractionError['reason'],
  ) {
    super(`Bot document extraction failed: ${reason}.`);
    this.reason = reason;
  }
}

export async function extractBotDocumentText(
  filename: string,
  encoded: string,
): Promise<{ name: string; text: string; sizeBytes: number }> {
  const extension = filename.split('.').at(-1)?.toLowerCase();
  if (!extension || (extension !== 'pdf' && !textExtensions.has(extension))) {
    throw new BotDocumentExtractionError('unsupported');
  }
  const bytes = Buffer.from(encoded, 'base64');
  if (
    bytes.length === 0 ||
    bytes.length > customBotDocumentLimits.fileBytes ||
    bytes.toString('base64') !== encoded
  ) {
    throw new BotDocumentExtractionError('invalid');
  }

  const text = extension === 'pdf'
    ? await extractPdfText(bytes)
    : decodeTextDocument(bytes);
  if (!text.trim()) throw new BotDocumentExtractionError('no_text');
  if (Buffer.byteLength(text) > customBotDocumentLimits.textBytes) {
    throw new BotDocumentExtractionError('too_large');
  }
  return { name: filename, text: text.trim(), sizeBytes: bytes.length };
}

function decodeTextDocument(bytes: Buffer): string {
  try {
    const text = new TextDecoder('utf-8', { fatal: true }).decode(bytes);
    if (/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(text)) {
      throw new BotDocumentExtractionError('invalid');
    }
    return text.replaceAll('\r\n', '\n');
  } catch (error) {
    if (error instanceof BotDocumentExtractionError) throw error;
    throw new BotDocumentExtractionError('invalid');
  }
}

function extractPdfText(pdf: Buffer): Promise<string> {
  if (pdf.subarray(0, 5).toString('ascii') !== '%PDF-') {
    throw new BotDocumentExtractionError('invalid');
  }
  return new Promise((resolve, reject) => {
    const child = spawn('pdftotext', ['-layout', '-enc', 'UTF-8', '-', '-'], {
      stdio: ['pipe', 'pipe', 'ignore'],
    });
    const chunks: Buffer[] = [];
    let outputBytes = 0;
    let settled = false;
    const timeout = setTimeout(() => fail('timeout'), 20_000);
    timeout.unref();

    function fail(reason: BotDocumentExtractionError['reason']): void {
      if (settled) return;
      settled = true;
      clearTimeout(timeout);
      child.kill();
      reject(new BotDocumentExtractionError(reason));
    }

    child.once('error', error => {
      fail('code' in error && error.code === 'ENOENT' ? 'unavailable' : 'invalid');
    });
    child.stdout.on('data', (chunk: Buffer) => {
      outputBytes += chunk.length;
      if (outputBytes > customBotDocumentLimits.textBytes) {
        fail('too_large');
        return;
      }
      chunks.push(chunk);
    });
    child.once('close', code => {
      if (settled) return;
      settled = true;
      clearTimeout(timeout);
      if (code !== 0) {
        reject(new BotDocumentExtractionError('invalid'));
        return;
      }
      const text = Buffer.concat(chunks).toString('utf8').trim();
      if (!text) {
        reject(new BotDocumentExtractionError('no_text'));
        return;
      }
      resolve(text);
    });
    child.stdin.once('error', () => fail('invalid'));
    child.stdin.end(pdf);
  });
}
