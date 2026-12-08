import assert from 'node:assert/strict';
import { createServer, type Server } from 'node:net';
import test from 'node:test';
import { ApiError } from '../http/errors.ts';
import { LocalFileScanner } from './local-file-scanner.ts';

async function withDaemon(
  respond: (content: Buffer) => string | null,
  run: (port: number) => Promise<void>,
) {
  const server: Server = createServer(socket => {
    let data = Buffer.alloc(0);
    let command = false;
    let files: Buffer[] = [];
    socket.on('data', chunk => {
      data = Buffer.concat([data, chunk]);
      if (!command) {
        if (data.length < 10) return;
        assert.equal(data.subarray(0, 10).toString(), 'zINSTREAM\0');
        data = data.subarray(10);
        command = true;
      }
      while (data.length >= 4) {
        const size = data.readUInt32BE();
        if (data.length < 4 + size) return;
        files.push(data.subarray(4, 4 + size));
        data = data.subarray(4 + size);
        if (size === 0) {
          const result = respond(Buffer.concat(files));
          files = [];
          if (result !== null) socket.write(`${result}\0`);
          return;
        }
      }
    });
  });
  await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve));
  const address = server.address();
  assert.ok(address && typeof address !== 'string');
  try {
    await run(address.port);
  } finally {
    await new Promise<void>((resolve, reject) => server.close(error => error ? reject(error) : resolve()));
  }
}

function expectCode(code: string) {
  return (error: unknown) => error instanceof ApiError && error.code === code;
}

test('streams complete files in bounded chunks and accepts only clean verdicts', async () => {
  const input = Buffer.alloc(150_000, 42);
  await withDaemon(content => {
    assert.deepEqual(content, input);
    return 'stream: OK';
  }, async port => {
    await new LocalFileScanner({ host: '127.0.0.1', port }).scan(input);
  });
});

test('blocks malware and incomplete scans', async () => {
  for (const [result, code] of [
    ['stream: Eicar-Test-Signature FOUND', 'ANTIVIRUS_MALICIOUS'],
    ['INSTREAM size limit exceeded. ERROR', 'ANTIVIRUS_UNAVAILABLE'],
    ['stream: UNKNOWN', 'ANTIVIRUS_UNAVAILABLE'],
  ] as const) {
    await withDaemon(() => result, async port => {
      await assert.rejects(new LocalFileScanner({ host: '127.0.0.1', port }).scan(Buffer.from('test')), expectCode(code));
    });
  }
});

test('fails closed on timeout, missing daemon and excessive file size', async () => {
  await withDaemon(() => null, async port => {
    await assert.rejects(new LocalFileScanner({ host: '127.0.0.1', port, timeoutMs: 30 }).scan(Buffer.from('test')), expectCode('ANTIVIRUS_UNAVAILABLE'));
  });
  await assert.rejects(new LocalFileScanner({ host: '127.0.0.1', port: 1, timeoutMs: 200 }).scan(Buffer.from('test')), expectCode('ANTIVIRUS_UNAVAILABLE'));
  await assert.rejects(new LocalFileScanner({ host: '127.0.0.1', port: 1 }).scan(Buffer.alloc(50 * 1024 * 1024 + 1)), expectCode('ANTIVIRUS_FILE_SIZE_INVALID'));
});

test('rejects a clean response sent before the file has been transferred', async () => {
  const server = createServer(socket => {
    socket.write('stream: OK\0');
    socket.resume();
  });
  await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve));
  const address = server.address();
  assert.ok(address && typeof address !== 'string');
  try {
    await assert.rejects(
      new LocalFileScanner({ host: '127.0.0.1', port: address.port }).scan(Buffer.alloc(8 * 1024 * 1024, 42)),
      expectCode('ANTIVIRUS_UNAVAILABLE'),
    );
  } finally {
    await new Promise<void>((resolve, reject) => server.close(error => error ? reject(error) : resolve()));
  }
});
