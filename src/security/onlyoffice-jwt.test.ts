import assert from 'node:assert/strict';
import test from 'node:test';
import { OnlyOfficeJwtError, signOnlyOfficeJwt, verifyOnlyOfficeJwt } from './onlyoffice-jwt.ts';

const secret = 'a-secret-that-is-long-enough-for-a-test';

test('ONLYOFFICE JWTs are signed with HS256 and enforce expiration', () => {
  const now = 1_800_000_000_000;
  const token = signOnlyOfficeJwt({ exp: Math.floor(now / 1000) + 60, document: { key: 'file-key' } }, secret);
  assert.deepEqual(verifyOnlyOfficeJwt(token, secret, now), {
    exp: Math.floor(now / 1000) + 60,
    document: { key: 'file-key' },
  });
  assert.throws(() => verifyOnlyOfficeJwt(token, secret, now + 61_000), OnlyOfficeJwtError);
  assert.throws(() => verifyOnlyOfficeJwt(`${token.slice(0, -1)}x`, secret, now), OnlyOfficeJwtError);
});

test('ONLYOFFICE JWT verification rejects unsigned or differently signed tokens', () => {
  const now = 1_800_000_000_000;
  const token = signOnlyOfficeJwt({ exp: Math.floor(now / 1000) + 60 }, secret);
  assert.throws(() => verifyOnlyOfficeJwt(token, `${secret}-wrong`, now), OnlyOfficeJwtError);
  const [header, payload] = token.split('.');
  const none = `${Buffer.from('{"alg":"none"}').toString('base64url')}.${payload}.`;
  assert.throws(() => verifyOnlyOfficeJwt(none, secret, now), OnlyOfficeJwtError);
  assert.deepEqual(verifyOnlyOfficeJwt(signOnlyOfficeJwt({
    operation: 'callback',
    payload: { key: 'file-key', status: 2 },
  }, secret), secret, now), {
    operation: 'callback',
    payload: { key: 'file-key', status: 2 },
  });
});
