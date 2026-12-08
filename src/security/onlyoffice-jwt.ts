import { createHmac, timingSafeEqual } from 'node:crypto';

export class OnlyOfficeJwtError extends Error {
  constructor() {
    super('Invalid ONLYOFFICE JWT.');
    this.name = 'OnlyOfficeJwtError';
  }
}

function encode(value: unknown): string {
  return Buffer.from(JSON.stringify(value)).toString('base64url');
}

export function signOnlyOfficeJwt(payload: Record<string, unknown>, secret: string): string {
  const header = encode({ alg: 'HS256', typ: 'JWT' });
  const body = encode(payload);
  const input = `${header}.${body}`;
  const signature = createHmac('sha256', secret).update(input).digest('base64url');
  return `${input}.${signature}`;
}

export function verifyOnlyOfficeJwt(token: string, secret: string, now = Date.now()): Record<string, unknown> {
  const parts = token.split('.');
  if (parts.length !== 3 ||
      parts.some((part) => !/^[A-Za-z0-9_-]+$/.test(part))) {
    throw new OnlyOfficeJwtError();
  }
  const [encodedHeader, encodedPayload, encodedSignature] = parts;
  let header: unknown;
  let payload: unknown;
  try {
    header = JSON.parse(Buffer.from(encodedHeader, 'base64url').toString('utf8'));
    payload = JSON.parse(Buffer.from(encodedPayload, 'base64url').toString('utf8'));
  } catch {
    throw new OnlyOfficeJwtError();
  }
  if (!header || typeof header !== 'object' ||
      (header as Record<string, unknown>).alg !== 'HS256' ||
      !payload || typeof payload !== 'object' || Array.isArray(payload)) {
    throw new OnlyOfficeJwtError();
  }

  const expected = createHmac('sha256', secret)
    .update(`${encodedHeader}.${encodedPayload}`)
    .digest();
  const supplied = Buffer.from(encodedSignature, 'base64url');
  if (supplied.toString('base64url') !== encodedSignature ||
      supplied.length !== expected.length || !timingSafeEqual(supplied, expected)) {
    throw new OnlyOfficeJwtError();
  }

  const claims = payload as Record<string, unknown>;
  if ((claims.exp !== undefined && (typeof claims.exp !== 'number' || claims.exp <= Math.floor(now / 1000))) ||
      (typeof claims.iat === 'number' && claims.iat > Math.floor(now / 1000) + 60)) {
    throw new OnlyOfficeJwtError();
  }
  return claims;
}
