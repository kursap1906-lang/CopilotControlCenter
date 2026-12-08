import { createDecipheriv } from 'node:crypto';

// Explicit app/worker wire protocol: v1.<iv>.<tag>.<ciphertext>, base64url,
// AES-256-GCM with the shared 32-byte APP_ENCRYPTION_KEY.
export function decryptTaskCredential(encrypted: string, keyValue: string): string {
  const key = Buffer.from(keyValue, 'base64url');
  const [version, iv, tag, ciphertext, ...rest] = encrypted.split('.');
  if (key.length !== 32 || version !== 'v1' || !iv || !tag || !ciphertext || rest.length ||
      Buffer.from(iv, 'base64url').length !== 12 || Buffer.from(tag, 'base64url').length !== 16) {
    throw new Error('Invalid encrypted worker credential.');
  }
  const decipher = createDecipheriv('aes-256-gcm', key, Buffer.from(iv, 'base64url'));
  decipher.setAuthTag(Buffer.from(tag, 'base64url'));
  const token = Buffer.concat([decipher.update(Buffer.from(ciphertext, 'base64url')), decipher.final()]).toString('utf8');
  if (token.length < 20 || token.length > 1024 || /[\r\n]/.test(token)) throw new Error('Invalid worker credential.');
  return token;
}
