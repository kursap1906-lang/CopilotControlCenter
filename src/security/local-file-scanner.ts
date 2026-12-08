import { createConnection } from 'node:net';
import { ApiError } from '../http/errors.ts';

const CHUNK_BYTES = 64 * 1024;
const MAX_FILE_BYTES = 50 * 1024 * 1024;
const MAX_RESPONSE_BYTES = 4096;

/**
 * Scan bytes over clamd's INSTREAM protocol. Only an explicit OK response is
 * accepted: size limits, truncated scans, timeouts and daemon errors fail closed.
 */
export class LocalFileScanner {
  private readonly options: { host: string; port: number; timeoutMs?: number };

  constructor(options: { host: string; port: number; timeoutMs?: number }) {
    if (!options.host || !Number.isInteger(options.port) ||
        options.port < 1 || options.port > 65535 ||
        (options.timeoutMs !== undefined &&
          (!Number.isInteger(options.timeoutMs) || options.timeoutMs < 1))) {
      throw new RangeError('Invalid local antivirus configuration.');
    }
    this.options = options;
  }

  async scan(content: Uint8Array): Promise<void> {
    if (content.byteLength === 0 || content.byteLength > MAX_FILE_BYTES) {
      throw new ApiError(413, 'ANTIVIRUS_FILE_SIZE_INVALID', 'Plik jest pusty lub przekracza limit skanowania 50 MB.');
    }

    return new Promise<void>((resolve, reject) => {
      const socket = createConnection({ host: this.options.host, port: this.options.port });
      let completed = false;
      let sent = false;
      let response = Buffer.alloc(0);
      let timer: NodeJS.Timeout;
      const finish = (error?: ApiError) => {
        if (completed) return;
        completed = true;
        clearTimeout(timer);
        socket.destroy();
        if (error) reject(error);
        else resolve();
      };
      const unavailable = () => finish(new ApiError(
        503, 'ANTIVIRUS_UNAVAILABLE', 'Lokalny skaner jest niedostępny lub nie ukończył analizy. Spróbuj ponownie później.',
      ));
      timer = setTimeout(unavailable, this.options.timeoutMs ?? 120_000);
      socket.on('error', unavailable);
      socket.on('close', () => { if (!completed) unavailable(); });
      socket.on('data', chunk => {
        response = Buffer.concat([response, chunk]);
        if (response.length > MAX_RESPONSE_BYTES) return unavailable();
        const terminator = response.indexOf(0);
        if (terminator < 0) return;
        const result = response.subarray(0, terminator).toString('utf8');
        if (result === 'stream: OK' && sent) return finish();
        if (/^stream: .+ FOUND$/.test(result)) {
          return finish(new ApiError(422, 'ANTIVIRUS_MALICIOUS', 'Wykryto zagrożenie w pliku. Przesłanie zostało zablokowane.'));
        }
        return unavailable();
      });

      const write = (value: Uint8Array) => new Promise<void>((done, fail) => {
        if (completed || socket.destroyed) return fail(new Error('Scanner connection closed.'));
        socket.write(value, error => error ? fail(error) : done());
      });
      socket.once('connect', () => {
        void (async () => {
          try {
            await write(Buffer.from('zINSTREAM\0'));
            for (let offset = 0; offset < content.byteLength; offset += CHUNK_BYTES) {
              const chunk = content.subarray(offset, Math.min(offset + CHUNK_BYTES, content.byteLength));
              const length = Buffer.alloc(4);
              length.writeUInt32BE(chunk.byteLength);
              await write(length);
              await write(chunk);
            }
            sent = true;
            await write(Buffer.alloc(4));
          } catch {
            unavailable();
          }
        })();
      });
    });
  }
}
