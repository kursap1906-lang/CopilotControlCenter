import { lookup } from 'node:dns';
import { isIP, type LookupFunction } from 'node:net';
import type { IncomingMessage } from 'node:http';
import { request as httpsRequest } from 'node:https';

export type ResearchLicenseStatus =
  | 'VERIFIED'
  | 'UNSUPPORTED'
  | 'NOT_FOUND'
  | 'FETCH_FAILED'
  | 'UNSAFE_URL'
  | 'NOT_CHECKED';

export type ResearchLicenseVerification = {
  status: ResearchLicenseStatus;
  licenseId: string | null;
  licenseUrl: string | null;
  retentionAllowed: boolean;
  checkedAt: Date | null;
  errorCode: string | null;
  sourceTextExcerpt: string | null;
  sourceAuthor: string | null;
};

export type ResearchLicenseFetcher = (url: string) => Promise<string>;
export type ResearchLicenseVerifier = (sourceUrl: string) => Promise<ResearchLicenseVerification>;

const allowedLicenses = new Map([
  ['https://creativecommons.org/publicdomain/zero/1.0/', 'CC0-1.0'],
  ['https://creativecommons.org/licenses/by/4.0/', 'CC-BY-4.0'],
]);
const maximumHtmlBytes = 512 * 1024;
export const maximumResearchExcerptCharacters = 1200;
const requestTimeoutMs = 2500;
const maximumRedirects = 2;

function ipv6Words(address: string): number[] | null {
  const value = address.toLowerCase().split('%')[0] ?? '';
  if (value.includes('.')) return null;
  const halves = value.split('::');
  if (halves.length > 2) return null;
  const left = halves[0] ? halves[0].split(':') : [];
  const right = halves.length === 2 && halves[1] ? halves[1].split(':') : [];
  const zeros = 8 - left.length - right.length;
  if (zeros < (halves.length === 2 ? 1 : 0) || (halves.length === 1 && zeros !== 0)) return null;
  const words = [...left, ...Array.from({ length: zeros }, () => '0'), ...right]
    .map(word => /^[0-9a-f]{1,4}$/.test(word) ? Number.parseInt(word, 16) : Number.NaN);
  return words.length === 8 && words.every(Number.isInteger) ? words : null;
}

export function isPublicResearchAddress(address: string): boolean {
  const family = isIP(address);
  if (family === 4) {
    const octets = address.split('.').map(Number);
    const [a, b, c] = octets;
    if (octets.length !== 4 || octets.some(value => !Number.isInteger(value) || value < 0 || value > 255)) return false;
    return !(
      a === 0 || a === 10 || a === 127 || a! >= 224 ||
      (a === 100 && b! >= 64 && b! <= 127) ||
      (a === 169 && b === 254) ||
      (a === 172 && b! >= 16 && b! <= 31) ||
      (a === 192 && (b === 0 || b === 168)) ||
      (a === 192 && b === 88 && c === 99) ||
      (a === 198 && (b === 18 || b === 19 || b === 51)) ||
      (a === 203 && b === 0 && c === 113)
    );
  }
  if (family !== 6) return false;
  const words = ipv6Words(address);
  if (!words) return false;
  const [first, second, third] = words;
  if (first === 0x2001 && (
    second === 0 || second === 0x0db8 ||
    (second === 2 && third === 0) ||
    (second !== undefined && second >= 0x10 && second <= 0x2f)
  )) return false;
  if (first === 0x2002 || (first === 0x3fff && second !== undefined && second <= 0x0fff)) return false;
  return first! >= 0x2000 && first! <= 0x3fff;
}

function safeHttpsUrl(value: string): URL | null {
  let url: URL;
  try {
    url = new URL(value);
  } catch (error) {
    if (error instanceof TypeError) return null;
    throw error;
  }
  if (
    url.protocol !== 'https:' || url.username || url.password ||
    (url.port && url.port !== '443') || !url.hostname ||
    url.hostname === 'localhost' || url.hostname.endsWith('.localhost') ||
    isIP(url.hostname)
  ) return null;
  return url;
}

function readResponse(response: IncomingMessage): Promise<string> {
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = [];
    let size = 0;
    response.on('data', (chunk: Buffer | string) => {
      const bytes = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
      size += bytes.length;
      if (size > maximumHtmlBytes) {
        response.destroy(new Error('RESEARCH_SOURCE_TOO_LARGE'));
        return;
      }
      chunks.push(bytes);
    });
    response.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    response.on('error', reject);
  });
}

async function fetchPublicHtml(value: string, redirects = 0): Promise<string> {
  const url = safeHttpsUrl(value);
  if (!url || url.hostname.length > 253) throw new Error('RESEARCH_SOURCE_URL_UNSAFE');
  const addresses = await new Promise<{ address: string; family: number }[]>((resolve, reject) => {
    lookup(url.hostname, { all: true, verbatim: true }, (error, records) => {
      if (error) reject(error);
      else resolve(records);
    });
  });
  if (!addresses.length || addresses.some(record => !isPublicResearchAddress(record.address))) {
    throw new Error('RESEARCH_SOURCE_ADDRESS_UNSAFE');
  }
  const selectedAddress = addresses[0]!;
  const pinnedLookup: LookupFunction = (_hostname, _options, callback) => {
    callback(null, selectedAddress.address, selectedAddress.family);
  };
  const response = await new Promise<IncomingMessage>((resolve, reject) => {
    const request = httpsRequest(url, {
      method: 'GET',
      headers: { accept: 'text/html,application/xhtml+xml,text/plain;q=0.9', 'user-agent': 'CopilotControlCenter-ResearchLicense/1.0' },
      lookup: pinnedLookup,
      maxHeaderSize: 16 * 1024,
      signal: AbortSignal.timeout(requestTimeoutMs),
    }, resolve);
    request.on('error', reject);
    request.end();
  });
  const status = response.statusCode ?? 0;
  if ([301, 302, 303, 307, 308].includes(status)) {
    response.resume();
    const location = response.headers.location;
    if (!location || redirects >= maximumRedirects) throw new Error('RESEARCH_SOURCE_REDIRECT_INVALID');
    let target: URL;
    try {
      target = new URL(location, url);
    } catch (error) {
      if (error instanceof TypeError) throw new Error('RESEARCH_SOURCE_REDIRECT_INVALID');
      throw error;
    }
    if (!safeHttpsUrl(target.href)) throw new Error('RESEARCH_SOURCE_REDIRECT_UNSAFE');
    return fetchPublicHtml(target.href, redirects + 1);
  }
  if (status < 200 || status >= 300) {
    response.resume();
    throw new Error(`RESEARCH_SOURCE_HTTP_${status}`);
  }
  const contentType = response.headers['content-type']?.toLowerCase() ?? '';
  if (!/^(?:text\/html|application\/xhtml\+xml|text\/plain)(?:\s*;|$)/.test(contentType)) {
    response.resume();
    throw new Error('RESEARCH_SOURCE_CONTENT_TYPE_INVALID');
  }
  return readResponse(response);
}

function decodeHtmlAttribute(value: string): string {
  return value.replace(/&(?:amp|nbsp|quot|apos|lt|gt);|&#(?:x[0-9a-f]+|\d+);/gi, entity => {
    const named: Record<string, string> = {
      '&amp;': '&', '&nbsp;': ' ', '&quot;': '"', '&apos;': "'", '&#39;': "'",
      '&lt;': '<', '&gt;': '>',
    };
    const decoded = named[entity.toLowerCase()];
    if (decoded !== undefined) return decoded;
    const numeric = entity.startsWith('&#x') || entity.startsWith('&#X')
      ? Number.parseInt(entity.slice(3, -1), 16)
      : Number.parseInt(entity.slice(2, -1), 10);
    return Number.isInteger(numeric) && numeric > 0 && numeric <= 0x10ffff &&
      !(numeric >= 0xd800 && numeric <= 0xdfff)
      ? String.fromCodePoint(numeric)
      : entity;
  });
}

function extractResearchAuthor(html: string): string | null {
  for (const tag of html.matchAll(/<meta\b[^>]{0,4096}>/gi)) {
    const attributes = new Map<string, string>();
    for (const attribute of tag[0].matchAll(/([a-z][a-z0-9_-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))/gi)) {
      const name = attribute[1]?.toLowerCase();
      const value = attribute[2] ?? attribute[3] ?? attribute[4];
      if (name && value !== undefined) attributes.set(name, value);
    }
    const key = (attributes.get('name') ?? attributes.get('property') ?? '').toLowerCase();
    if (!['author', 'citation_author', 'dc.creator', 'parsely-author'].includes(key)) continue;
    const value = decodeHtmlAttribute(attributes.get('content') ?? '').replace(/\s+/g, ' ').trim();
    if (value && value.length <= 200 && !/^https?:\/\//i.test(value)) return value;
  }
  return null;
}

export function extractResearchExcerpt(html: string): string | null {
  const article = /<(?:article|main)\b[^>]{0,4096}>([\s\S]*?)<\/(?:article|main)\s*>/i.exec(html)?.[1];
  const body = article ?? /<body\b[^>]{0,4096}>([\s\S]*?)<\/body\s*>/i.exec(html)?.[1] ?? html;
  const paragraphs = body
    .replace(/<!--[\s\S]*?-->/g, ' ')
    .replace(/<(script|style|noscript|svg|template|nav|header|footer|aside)\b[^>]*>[\s\S]*?<\/\1\s*>/gi, ' ')
    .replace(/<(?:br|\/p|\/h[1-6]|\/li|\/blockquote)\b[^>]*>/gi, '\n')
    .replace(/<[^>]*>/g, ' ');
  const text = decodeHtmlAttribute(paragraphs)
    .replace(/[ \t\f\v]+/g, ' ')
    .replace(/\s*\n\s*/g, '\n')
    .replace(/\n{2,}/g, '\n')
    .trim();
  if (!text) return null;
  if (text.length <= maximumResearchExcerptCharacters) return text;
  const truncated = text.slice(0, maximumResearchExcerptCharacters);
  const boundary = truncated.lastIndexOf(' ');
  return (boundary >= Math.floor(maximumResearchExcerptCharacters * 0.75)
    ? truncated.slice(0, boundary)
    : truncated).trim();
}

export function extractLicenseLinks(html: string): string[] {
  const links = new Set<string>();
  for (const tag of html.matchAll(/<(?:a|link)\b[^>]{0,4096}>/gi)) {
    const attributes = new Map<string, string>();
    for (const attribute of tag[0].matchAll(/([a-z][a-z0-9_-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))/gi)) {
      const name = attribute[1]?.toLowerCase();
      const value = attribute[2] ?? attribute[3] ?? attribute[4];
      if (name && value !== undefined) attributes.set(name, value);
    }
    if (!(attributes.get('rel') ?? '').toLowerCase().split(/\s+/).includes('license')) continue;
    const href = attributes.get('href');
    if (href) links.add(decodeHtmlAttribute(href));
    if (links.size >= 10) break;
  }
  return [...links];
}

function normalizedLicenseUrl(value: string, sourceUrl: URL): { id: string; url: string } | null {
  let url: URL;
  try {
    url = new URL(value, sourceUrl);
  } catch (error) {
    if (error instanceof TypeError) return null;
    throw error;
  }
  if (url.protocol !== 'https:' || url.hostname !== 'creativecommons.org' || url.username || url.password || url.search || url.hash) return null;
  const canonical = `https://creativecommons.org${url.pathname.endsWith('/') ? url.pathname : `${url.pathname}/`}`;
  const id = allowedLicenses.get(canonical);
  return id ? { id, url: canonical } : null;
}

function confirmsLicense(html: string, licenseId: string): boolean {
  const text = html.replace(/<script\b[^>]*>[\s\S]*?<\/script\s*>/gi, ' ')
    .replace(/<style\b[^>]*>[\s\S]*?<\/style\s*>/gi, ' ')
    .replace(/<[^>]*>/g, ' ')
    .replace(/&nbsp;|&#160;/gi, ' ')
    .replace(/&amp;/gi, '&')
    .replace(/\s+/g, ' ')
    .toLowerCase();
  if (licenseId === 'CC-BY-4.0') {
    return text.includes('attribution 4.0 international') && text.includes('share') && text.includes('adapt');
  }
  return text.includes('cc0 1.0 universal') && text.includes('no copyright');
}

function result(
  status: ResearchLicenseStatus,
  licenseId: string | null = null,
  licenseUrl: string | null = null,
  errorCode: string | null = null,
): ResearchLicenseVerification {
  const retentionAllowed = status === 'VERIFIED';
  return {
    status, licenseId: retentionAllowed ? licenseId : null,
    licenseUrl: licenseUrl ?? null, retentionAllowed,
    checkedAt: status === 'NOT_CHECKED' ? null : new Date(),
    errorCode, sourceTextExcerpt: null, sourceAuthor: null,
  };
}

export async function verifyResearchSourceLicense(
  sourceUrl: string,
  fetchHtml: ResearchLicenseFetcher = fetchPublicHtml,
): Promise<ResearchLicenseVerification> {
  const url = safeHttpsUrl(sourceUrl);
  if (!url) return result('UNSAFE_URL', null, null, 'SOURCE_URL_UNSAFE');
  try {
    const page = await fetchHtml(url.href);
    const links = extractLicenseLinks(page);
    for (const link of links) {
      const license = normalizedLicenseUrl(link, url);
      if (!license) continue;
      const legalText = await fetchHtml(license.url);
      if (confirmsLicense(legalText, license.id)) {
        return {
          ...result('VERIFIED', license.id, license.url),
          sourceTextExcerpt: extractResearchExcerpt(page),
          sourceAuthor: extractResearchAuthor(page),
        };
      }
      return result('UNSUPPORTED', null, license.url, 'LICENSE_CONTENT_MISMATCH');
    }
    return result(links.length ? 'UNSUPPORTED' : 'NOT_FOUND', null, null,
      links.length ? 'LICENSE_NOT_ALLOWLISTED' : 'LICENSE_LINK_NOT_FOUND');
  } catch (error) {
    const errorCode = error instanceof Error && /^RESEARCH_SOURCE_[A-Z0-9_]+$/.test(error.message)
      ? error.message
      : 'RESEARCH_SOURCE_FETCH_FAILED';
    return result(errorCode === 'RESEARCH_SOURCE_URL_UNSAFE' || errorCode === 'RESEARCH_SOURCE_ADDRESS_UNSAFE'
      ? 'UNSAFE_URL' : 'FETCH_FAILED', null, null, errorCode);
  }
}

export async function uncheckedResearchLicense(): Promise<ResearchLicenseVerification> {
  return result('NOT_CHECKED', null, null, 'LICENSE_CHECK_DISABLED');
}
