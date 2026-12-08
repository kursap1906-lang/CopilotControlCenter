import { lookup } from 'node:dns/promises';
import { createHash, createHmac } from 'node:crypto';
import { isIP } from 'node:net';
import { request as httpsRequest } from 'node:https';
import { connect as tlsConnect } from 'node:tls';
import { z } from 'zod';

const publicHostname = z.string().trim().min(1).max(253).refine(value => {
  const host = value.replace(/^\[|\]$/g, '').toLowerCase();
  if (isIP(host)) return isPublicAddress(host);
  return !host.endsWith('.') && !host.includes('..') &&
    !['localhost', 'metadata.google.internal'].includes(host) &&
    !host.endsWith('.localhost') && !host.endsWith('.local') &&
    host.split('.').every(label =>
      /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i.test(label),
    );
}, 'Use a public DNS name or public IP address.');

const httpsEndpoint = z.url().refine(value => {
  try {
    const url = new URL(value);
    return url.protocol === 'https:' && !url.username && !url.password &&
      !url.search && !url.hash && url.pathname.split('/').every(segment => {
        try {
          decodeURIComponent(segment);
          return true;
        } catch {
          return false;
        }
      }) && publicHostname.safeParse(url.hostname.replace(/^\[|\]$/g, '')).success;
  } catch {
    return false;
  }
}, 'Endpoint must be public HTTPS.');

const redisConfigSchema = z.object({
  host: publicHostname,
  port: z.number().int().min(1).max(65535),
  username: z.string().trim().min(1).max(128).optional(),
  password: z.string().min(1).max(1024),
  tls: z.literal(true),
}).strict();

const storageConfigSchema = z.object({
  endpoint: httpsEndpoint,
  bucket: z.string().min(3).max(63).regex(/^[a-z0-9][a-z0-9.-]*[a-z0-9]$/)
    .refine(value => !value.includes('..') && !value.includes('.-') && !value.includes('-.')),
  region: z.string().trim().min(1).max(64).regex(/^[a-z0-9-]+$/),
  accessKeyId: z.string().trim().min(1).max(128),
  secretAccessKey: z.string().min(1).max(256),
  prefix: z.string().max(512).default(''),
}).strict();

const figmaConfigSchema = z.object({
  accessToken: z.string().trim().min(1).max(2048),
  fileKey: z.string().trim().min(1).max(256).regex(/^[A-Za-z0-9:_-]+$/),
}).strict();

const context7ConfigSchema = z.object({
  apiKey: z.string().trim().min(1).max(2048),
  libraryId: z.string().trim().min(3).max(256).regex(/^\/[A-Za-z0-9._-]+\/[A-Za-z0-9._/-]+$/),
}).strict();

const githubmcpConfigSchema = z.object({
  token: z.string().trim().min(1).max(2048),
  owner: z.string().trim().min(1).max(100).regex(/^[A-Za-z0-9-]+$/),
  repo: z.string().trim().min(1).max(100).regex(/^[A-Za-z0-9_.-]+$/),
}).strict();

const sentryConfigSchema = z.object({
  authToken: z.string().trim().min(1).max(2048),
  organization: z.string().trim().min(1).max(128).regex(/^[A-Za-z0-9._-]+$/),
  project: z.string().trim().min(1).max(128).regex(/^[A-Za-z0-9._-]+$/),
}).strict();

const cloudflareConfigSchema = z.object({
  apiToken: z.string().trim().min(1).max(2048),
  accountId: z.string().trim().min(32).max(32).regex(/^[a-f0-9]+$/i),
}).strict();

export const serviceAdapterProviders = [
  'redis', 'storage', 'figma', 'context7', 'githubmcp', 'sentry', 'cloudflare',
] as const;
export type ServiceAdapterProvider = typeof serviceAdapterProviders[number];

export const serviceAdapterConfigSchemas = {
  redis: redisConfigSchema,
  storage: storageConfigSchema,
  figma: figmaConfigSchema,
  context7: context7ConfigSchema,
  githubmcp: githubmcpConfigSchema,
  sentry: sentryConfigSchema,
  cloudflare: cloudflareConfigSchema,
} satisfies Record<ServiceAdapterProvider, z.ZodType>;

export type ServiceAdapterConfigs = {
  [Provider in ServiceAdapterProvider]: z.infer<typeof serviceAdapterConfigSchemas[Provider]>
};

export type ServiceAdapterFieldMetadata = {
  name: string;
  label: string;
  type: 'text' | 'password' | 'number' | 'url' | 'boolean';
  required: boolean;
  description?: string;
};

export const serviceAdapterConfigMetadata: Record<ServiceAdapterProvider, readonly ServiceAdapterFieldMetadata[]> = {
  redis: [
    { name: 'host', label: 'Host', type: 'text', required: true },
    { name: 'port', label: 'Port', type: 'number', required: true },
    { name: 'username', label: 'Username', type: 'text', required: false },
    { name: 'password', label: 'Password', type: 'password', required: true },
    { name: 'tls', label: 'TLS', type: 'boolean', required: true, description: 'TLS is required.' },
  ],
  storage: [
    { name: 'endpoint', label: 'S3 endpoint', type: 'url', required: true },
    { name: 'bucket', label: 'Bucket', type: 'text', required: true },
    { name: 'region', label: 'Region', type: 'text', required: true },
    { name: 'accessKeyId', label: 'Access key ID', type: 'password', required: true },
    { name: 'secretAccessKey', label: 'Secret access key', type: 'password', required: true },
    { name: 'prefix', label: 'Allowed prefix', type: 'text', required: false },
  ],
  figma: [
    { name: 'accessToken', label: 'Personal access token', type: 'password', required: true },
    { name: 'fileKey', label: 'File key', type: 'text', required: true },
  ],
  context7: [
    { name: 'apiKey', label: 'API key', type: 'password', required: true },
    { name: 'libraryId', label: 'Library ID', type: 'text', required: true },
  ],
  githubmcp: [
    { name: 'token', label: 'Fine-grained read-only token', type: 'password', required: true },
    { name: 'owner', label: 'Owner', type: 'text', required: true },
    { name: 'repo', label: 'Repository', type: 'text', required: true },
  ],
  sentry: [
    { name: 'authToken', label: 'Read-only auth token', type: 'password', required: true },
    { name: 'organization', label: 'Organization slug', type: 'text', required: true },
    { name: 'project', label: 'Project slug', type: 'text', required: true },
  ],
  cloudflare: [
    { name: 'apiToken', label: 'Read-only API token', type: 'password', required: true },
    { name: 'accountId', label: 'Account ID', type: 'text', required: true },
  ],
};

export class ServiceAdapterError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'ServiceAdapterError';
  }
}

export function parseServiceAdapterConfig<P extends ServiceAdapterProvider>(
  provider: P,
  raw: unknown,
): ServiceAdapterConfigs[P] {
  try {
    return serviceAdapterConfigSchemas[provider].parse(raw) as ServiceAdapterConfigs[P];
  } catch {
    throw new ServiceAdapterError('Invalid service adapter configuration.');
  }
}

function parseOperationInput<T>(schema: z.ZodType<T>, input: unknown): T {
  try {
    return schema.parse(input);
  } catch {
    throw new ServiceAdapterError('Invalid service adapter operation input.');
  }
}

type RequestInitSafe = {
  method?: string;
  headers?: Record<string, string>;
  body?: string;
  redirect?: 'error';
  signal?: AbortSignal;
};

export type ServiceAdapterFetcher = typeof fetch & {
  redisPing?: (config: ServiceAdapterConfigs['redis']) => Promise<void>;
};

function isPublicAddress(address: string): boolean {
  const family = isIP(address);
  if (family === 4) {
    const [a, b] = address.split('.').map(Number);
    return a !== 0 && a !== 10 && a !== 127 &&
      !(a === 169 && b === 254) &&
      !(a === 172 && b! >= 16 && b! <= 31) &&
      !(a === 192 && b === 168) &&
      !(a === 192 && b === 0) &&
      !(a === 192 && b === 88) &&
      !(a === 198 && b === 51) &&
      !(a === 100 && b! >= 64 && b! <= 127) &&
      !(a === 198 && (b === 18 || b === 19)) &&
      !(a === 203 && b === 0 && address.split('.')[2] === '113') &&
      a! < 224;
  }
  if (family === 6) {
    const groups = address.toLowerCase().split('::');
    const left = groups[0] ? groups[0].split(':') : [];
    const right = groups[1] ? groups[1].split(':') : [];
    const expanded = [...left, ...Array(Math.max(0, 8 - left.length - right.length)).fill('0'), ...right];
    if (expanded.length !== 8 || expanded.some(group => !/^[0-9a-f]{1,4}$/.test(group))) return false;
    const first = Number.parseInt(expanded[0]!, 16);
    const second = Number.parseInt(expanded[1]!, 16);
    return first >= 0x2000 && first <= 0x3fff &&
      first !== 0x2002 && first !== 0x3fff &&
      !(first === 0x2001 && (second <= 0x01ff || second === 0x0010 || second === 0x0020 || second === 0x0db8));
  }
  return false;
}

async function resolvePublic(hostname: string): Promise<Array<{ address: string; family: number }>> {
  const host = hostname.replace(/^\[|\]$/g, '');
  const family = isIP(host);
  if (family) {
    if (!isPublicAddress(host)) throw new ServiceAdapterError('The destination address is not public.');
    return [{ address: host, family }];
  }
  let addresses: Array<{ address: string; family: number }>;
  try {
    addresses = await lookup(host, { all: true, verbatim: true });
  } catch {
    throw new ServiceAdapterError('The service hostname could not be resolved.');
  }
  if (!addresses.length || addresses.some(({ address }) => !isPublicAddress(address))) {
    throw new ServiceAdapterError('The service hostname does not resolve exclusively to public addresses.');
  }
  return addresses;
}

async function secureFetch(input: string | URL | Request, init: RequestInit = {}): Promise<Response> {
  const target = new URL(input instanceof Request ? input.url : input.toString());
  if (target.protocol !== 'https:' || init.redirect === 'follow' || init.redirect === 'manual') {
    throw new ServiceAdapterError('Only HTTPS requests without redirects are allowed.');
  }
  const addresses = await resolvePublic(target.hostname);
  const pinnedAddress = addresses[0]!;
  const headers: Record<string, string> = {};
  new Headers(init.headers).forEach((value, key) => { headers[key] = value; });
  const method = init.method ?? (input instanceof Request ? input.method : 'GET');
  const body = typeof init.body === 'string' ? init.body : undefined;
  return await new Promise<Response>((resolve, reject) => {
    const req = httpsRequest({
      hostname: target.hostname.replace(/^\[|\]$/g, ''),
      port: target.port || 443,
      path: `${target.pathname}${target.search}`,
      method,
      headers,
      servername: target.hostname.replace(/^\[|\]$/g, ''),
      lookup: (_host, _options, callback) =>
        callback(null, pinnedAddress.address, pinnedAddress.family),
      timeout: 10_000,
    }, response => {
      const chunks: Buffer[] = [];
      let size = 0;
      response.on('data', chunk => {
        size += Buffer.byteLength(chunk);
        if (size > 1_000_000) {
          req.destroy(new ServiceAdapterError('The service response exceeded the size limit.'));
          return;
        }
        chunks.push(Buffer.from(chunk));
      });
      response.once('end', () => {
        const headers = new Headers();
        for (const [name, value] of Object.entries(response.headers)) {
          if (value !== undefined) headers.set(name, Array.isArray(value) ? value.join(', ') : value);
        }
        const status = response.statusCode ?? 502;
        resolve(new Response(status === 204 || status === 304 ? null : Buffer.concat(chunks), {
          status,
          headers,
        }));
      });
    });
    const timeout = setTimeout(
      () => req.destroy(new ServiceAdapterError('The service request timed out.')),
      10_000,
    );
    req.once('close', () => clearTimeout(timeout));
    req.once('error', error => reject(error instanceof ServiceAdapterError
      ? error
      : new ServiceAdapterError('The service request failed.')));
    if (init.signal?.aborted) {
      req.destroy(new ServiceAdapterError('The service request was cancelled.'));
      return;
    }
    init.signal?.addEventListener('abort', () => req.destroy(
      new ServiceAdapterError('The service request was cancelled.'),
    ), { once: true });
    if (body !== undefined) req.write(body);
    req.end();
  });
}

const defaultFetcher = secureFetch as ServiceAdapterFetcher;

async function responseJson(fetcher: ServiceAdapterFetcher, url: string, init: RequestInitSafe = {}): Promise<unknown> {
  let response: Response;
  try {
    response = await fetcher(url, {
      ...init,
      redirect: 'error',
      signal: AbortSignal.timeout(10_000),
    });
  } catch {
    throw new ServiceAdapterError('Could not connect to the external service.');
  }
  if (!response.ok) throw new ServiceAdapterError('The external service rejected the request.');
  let body: string;
  try {
    body = await response.text();
    if (Buffer.byteLength(body) > 1_000_000) throw new Error();
    return JSON.parse(body) as unknown;
  } catch {
    throw new ServiceAdapterError('The external service returned an invalid response.');
  }
}

async function responseText(fetcher: ServiceAdapterFetcher, url: string, init: RequestInitSafe = {}): Promise<string> {
  let response: Response;
  try {
    response = await fetcher(url, {
      ...init,
      redirect: 'error',
      signal: AbortSignal.timeout(10_000),
    });
  } catch {
    throw new ServiceAdapterError('Could not connect to the external service.');
  }
  if (!response.ok) throw new ServiceAdapterError('The external service rejected the request.');
  try {
    const body = await response.text();
    if (Buffer.byteLength(body) > 1_000_000) throw new Error();
    if (!body.trim()) throw new Error();
    return body;
  } catch {
    throw new ServiceAdapterError('The external service returned an invalid response.');
  }
}

function authHeader(token: string): Record<string, string> {
  return { authorization: `Bearer ${token}` };
}

function parseApiData<T>(schema: z.ZodType<T>, value: unknown): T {
  const parsed = schema.safeParse(value);
  if (!parsed.success) throw new ServiceAdapterError('The external service returned an invalid response.');
  return parsed.data;
}

const testResultSchema = z.object({
  ok: z.literal(true),
  provider: z.enum(serviceAdapterProviders),
  message: z.string().max(80),
}).strict();

const redisResultSchema = z.object({ status: z.literal('PONG') }).strict();
const storageResultSchema = z.object({
  objects: z.array(z.object({ key: z.string().max(1024), size: z.number().int().nonnegative() }).strict()).max(100),
  truncated: z.boolean(),
}).strict();
const figmaResultSchema = z.object({
  file: z.object({
    key: z.string().max(256),
    name: z.string().max(512),
    lastModified: z.string().max(64),
    version: z.string().max(128),
    pages: z.array(z.string().max(512)).max(100),
  }).strict(),
}).strict();
const context7ResultSchema = z.object({
  libraryId: z.string().max(256),
  query: z.string().max(300),
  content: z.string().max(12_000),
}).strict();
const githubSearchResultSchema = z.object({
  items: z.array(z.object({
    path: z.string().max(1024),
    url: z.string().max(2048),
  }).strict()).max(20),
  totalCount: z.number().int().nonnegative(),
}).strict();
const githubReadResultSchema = z.object({
  path: z.string().max(1024),
  content: z.string().max(12_000),
  truncated: z.boolean(),
}).strict();
const sentryResultSchema = z.object({
  issues: z.array(z.object({
    id: z.string().max(64),
    title: z.string().max(1000),
    culprit: z.string().max(1000),
    level: z.string().max(32),
    permalink: z.string().max(2048),
    firstSeen: z.string().max(64),
    lastSeen: z.string().max(64),
  }).strict()).max(50),
}).strict();
const cloudflareResultSchema = z.object({
  zones: z.array(z.object({
    id: z.string().max(64),
    name: z.string().max(253),
    status: z.string().max(32),
  }).strict()).max(50),
}).strict();

const sigV4Encode = (value: string): string =>
  encodeURIComponent(value).replace(/[!'()*]/g, character =>
    `%${character.charCodeAt(0).toString(16).toUpperCase()}`,
  );
function canonicalQueryString(entries: Iterable<[string, string]>): string {
  return [...entries]
    .map(([key, value]) => [sigV4Encode(key), sigV4Encode(value)] as const)
    .sort(([ak, av], [bk, bv]) => ak.localeCompare(bk) || av.localeCompare(bv))
    .map(([key, value]) => `${key}=${value}`).join('&');
}
const sha256 = (value: string): string => createHash('sha256').update(value).digest('hex');
const hmac = (key: Buffer | string, value: string): Buffer =>
  createHmac('sha256', key).update(value).digest();

function signS3Request(
  config: ServiceAdapterConfigs['storage'],
  method: 'HEAD' | 'GET',
  url: URL,
  date: Date,
): Record<string, string> {
  const amzDate = date.toISOString().replace(/[:-]|\.\d{3}/g, '');
  const day = amzDate.slice(0, 8);
  const payloadHash = sha256('');
  const host = url.host;
  const canonicalUri = url.pathname.split('/').map(segment =>
    segment ? sigV4Encode(decodeURIComponent(segment)) : '',
  ).join('/');
  const canonicalQuery = canonicalQueryString(url.searchParams.entries());
  const canonicalHeaders = `host:${host}\nx-amz-content-sha256:${payloadHash}\nx-amz-date:${amzDate}\n`;
  const signedHeaders = 'host;x-amz-content-sha256;x-amz-date';
  const canonicalRequest = [
    method, canonicalUri, canonicalQuery, canonicalHeaders, signedHeaders, payloadHash,
  ].join('\n');
  const scope = `${day}/${config.region}/s3/aws4_request`;
  const stringToSign = `AWS4-HMAC-SHA256\n${amzDate}\n${scope}\n${sha256(canonicalRequest)}`;
  const dateKey = hmac(`AWS4${config.secretAccessKey}`, day);
  const regionKey = hmac(dateKey, config.region);
  const serviceKey = hmac(regionKey, 's3');
  const signingKey = hmac(serviceKey, 'aws4_request');
  const signature = hmac(signingKey, stringToSign).toString('hex');
  return {
    'x-amz-date': amzDate,
    'x-amz-content-sha256': payloadHash,
    authorization: `AWS4-HMAC-SHA256 Credential=${config.accessKeyId}/${scope}, SignedHeaders=${signedHeaders}, Signature=${signature}`,
  };
}

async function s3Request(
  config: ServiceAdapterConfigs['storage'],
  method: 'HEAD' | 'GET',
  query: Record<string, string> = {},
  fetcher: ServiceAdapterFetcher = defaultFetcher,
): Promise<Response> {
  const endpoint = new URL(config.endpoint);
  const basePath = endpoint.pathname.replace(/\/+$/, '');
  const bucketPath = `${basePath}/${sigV4Encode(config.bucket)}`;
  endpoint.pathname = bucketPath;
  const canonicalQuery = canonicalQueryString(Object.entries(query));
  endpoint.search = canonicalQuery ? `?${canonicalQuery}` : '';
  let response: Response;
  try {
    response = await fetcher(endpoint, {
      method,
      headers: signS3Request(config, method, endpoint, new Date()),
      redirect: 'error',
      signal: AbortSignal.timeout(10_000),
    });
  } catch {
    throw new ServiceAdapterError('Could not connect to the S3-compatible service.');
  }
  if (!response.ok) throw new ServiceAdapterError('The S3-compatible service rejected the request.');
  return response;
}

function xmlDecode(value: string): string {
  return value.replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"').replace(/&apos;/g, "'");
}

function parseRedisFrame(data: string): void {
  if (data.startsWith('+PONG\r\n')) return;
  throw new ServiceAdapterError('Redis did not return PONG.');
}

async function redisPing(config: ServiceAdapterConfigs['redis']): Promise<void> {
  const addresses = await resolvePublic(config.host);
  const pinnedAddress = addresses[0]!;
  await new Promise<void>((resolve, reject) => {
    let response = '';
    let settled = false;
    const socket = tlsConnect({
      host: pinnedAddress.address,
      port: config.port,
      ...(isIP(config.host) ? {} : { servername: config.host }),
      rejectUnauthorized: true,
      timeout: 10_000,
    }, () => {
      const auth = config.username
        ? `*3\r\n$4\r\nAUTH\r\n$${Buffer.byteLength(config.username)}\r\n${config.username}\r\n$${Buffer.byteLength(config.password)}\r\n${config.password}\r\n`
        : `*2\r\n$4\r\nAUTH\r\n$${Buffer.byteLength(config.password)}\r\n${config.password}\r\n`;
      socket.write(auth);
      socket.once('data', data => {
        if (data.toString().startsWith('-')) {
          socket.destroy();
          reject(new ServiceAdapterError('Redis authentication failed.'));
          return;
        }
        socket.write('*1\r\n$4\r\nPING\r\n');
      });
    });
    const timeout = setTimeout(() => socket.destroy(new ServiceAdapterError('Redis request timed out.')), 10_000);
    socket.once('close', () => clearTimeout(timeout));
    socket.on('data', data => {
      response += data.toString();
      if (response.includes('+PONG\r\n') && !settled) {
        settled = true;
        parseRedisFrame(response.slice(response.indexOf('+PONG\r\n')));
        socket.end();
        resolve();
      }
    });
    socket.once('error', () => {
      if (settled) return;
      settled = true;
      reject(new ServiceAdapterError('Could not connect to Redis over TLS.'));
    });
  });
}

async function pingRedis(
  config: ServiceAdapterConfigs['redis'],
  fetcher: ServiceAdapterFetcher,
): Promise<void> {
  if (fetcher.redisPing) return fetcher.redisPing(config);
  return redisPing(config);
}

function scrub<T>(value: T, secrets: string[]): T {
  if (typeof value === 'string') {
    let result: string = value as string;
    for (const secret of secrets.filter(Boolean)) result = result.split(secret).join('[REDACTED]');
    return result as unknown as T;
  }
  if (Array.isArray(value)) return value.map(item => scrub(item, secrets)) as T;
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.entries(value).map(([key, item]) => [
      key, scrub(item, secrets),
    ])) as T;
  }
  return value;
}

function credentials(provider: ServiceAdapterProvider, rawConfig: unknown): string[] {
  if (provider === 'redis') {
    const config = rawConfig as ServiceAdapterConfigs['redis'];
    return [config.password, config.username ?? ''];
  }
  if (provider === 'storage') {
    const config = rawConfig as ServiceAdapterConfigs['storage'];
    return [config.accessKeyId, config.secretAccessKey];
  }
  if (provider === 'figma') return [(rawConfig as ServiceAdapterConfigs['figma']).accessToken];
  if (provider === 'context7') return [(rawConfig as ServiceAdapterConfigs['context7']).apiKey];
  if (provider === 'githubmcp') return [(rawConfig as ServiceAdapterConfigs['githubmcp']).token];
  if (provider === 'sentry') return [(rawConfig as ServiceAdapterConfigs['sentry']).authToken];
  return [(rawConfig as ServiceAdapterConfigs['cloudflare']).apiToken];
}

function safeResult(
  schema: z.ZodType,
  result: unknown,
  provider: ServiceAdapterProvider,
  config: unknown,
): unknown {
  return parseApiData(schema, scrub(result, credentials(provider, config)));
}

export async function testServiceAdapter<P extends ServiceAdapterProvider>(
  provider: P,
  rawConfig: ServiceAdapterConfigs[P],
  fetcher: ServiceAdapterFetcher = defaultFetcher,
): Promise<z.infer<typeof testResultSchema>> {
  const config = parseServiceAdapterConfig(provider, rawConfig) as ServiceAdapterConfigs[P];
  if (provider === 'redis') {
    await pingRedis(config as ServiceAdapterConfigs['redis'], fetcher);
  } else if (provider === 'storage') {
    await s3Request(config as ServiceAdapterConfigs['storage'], 'HEAD', {}, fetcher);
  } else if (provider === 'figma') {
    const cfg = config as ServiceAdapterConfigs['figma'];
    const json = await responseJson(fetcher, `https://api.figma.com/v1/files/${encodeURIComponent(cfg.fileKey)}/meta`, {
      headers: { 'x-figma-token': cfg.accessToken },
    });
    parseApiData(z.object({ name: z.string().max(512) }).passthrough(), json);
  } else if (provider === 'context7') {
    const cfg = config as ServiceAdapterConfigs['context7'];
    const path = `/api/v1${cfg.libraryId}?type=txt&tokens=1000&topic=${encodeURIComponent('overview')}`;
    await responseText(fetcher, `https://context7.com${path}`, {
      headers: authHeader(cfg.apiKey),
    });
  } else if (provider === 'githubmcp') {
    const cfg = config as ServiceAdapterConfigs['githubmcp'];
    const json = await responseJson(fetcher, `https://api.github.com/repos/${encodeURIComponent(cfg.owner)}/${encodeURIComponent(cfg.repo)}`, {
      headers: { ...authHeader(cfg.token), accept: 'application/vnd.github+json', 'x-github-api-version': '2022-11-28' },
    });
    parseApiData(z.object({ full_name: z.string().max(201) }).passthrough(), json);
  } else if (provider === 'sentry') {
    const cfg = config as ServiceAdapterConfigs['sentry'];
    const json = await responseJson(fetcher, `https://sentry.io/api/0/projects/${encodeURIComponent(cfg.organization)}/${encodeURIComponent(cfg.project)}/`, {
      headers: authHeader(cfg.authToken),
    });
    parseApiData(z.object({ slug: z.string().max(128) }).passthrough(), json);
  } else {
    const cfg = config as ServiceAdapterConfigs['cloudflare'];
    const json = await responseJson(fetcher, `https://api.cloudflare.com/client/v4/accounts/${encodeURIComponent(cfg.accountId)}`, {
      headers: authHeader(cfg.apiToken),
    });
    parseApiData(z.object({ success: z.literal(true), result: z.object({ id: z.string().max(64) }) }).passthrough(), json);
  }
  return { ok: true, provider, message: 'Connection verified.' };
}

export async function executeServiceAdapter<P extends ServiceAdapterProvider>(
  provider: P,
  rawConfig: ServiceAdapterConfigs[P],
  operation: string,
  input: unknown,
  fetcher: ServiceAdapterFetcher = defaultFetcher,
): Promise<unknown> {
  const config = parseServiceAdapterConfig(provider, rawConfig) as ServiceAdapterConfigs[P];
  let result: unknown;
  if (provider === 'redis') {
    if (operation !== 'ping') throw new ServiceAdapterError('Unsupported Redis operation.');
    await pingRedis(config as ServiceAdapterConfigs['redis'], fetcher);
    result = { status: 'PONG' };
    return safeResult(redisResultSchema, result, provider, config);
  }
  if (provider === 'storage') {
    if (operation !== 'list_prefix') throw new ServiceAdapterError('Unsupported storage operation.');
    const cfg = config as ServiceAdapterConfigs['storage'];
    const args = parseOperationInput(z.object({
      prefix: z.string().max(512).optional(),
      maxKeys: z.number().int().min(1).max(100).default(50),
    }).strict(), input);
    const prefix = args.prefix ?? cfg.prefix;
    if (cfg.prefix && !prefix.startsWith(cfg.prefix)) throw new ServiceAdapterError('Requested prefix is outside the configured prefix.');
    const response = await s3Request(cfg, 'GET', {
      'list-type': '2', 'max-keys': String(args.maxKeys), prefix,
    }, fetcher);
    const xml = await response.text();
    if (Buffer.byteLength(xml) > 1_000_000) throw new ServiceAdapterError('The S3-compatible service returned an oversized response.');
    if (!/<ListBucketResult(?:\s|>)/.test(xml)) {
      throw new ServiceAdapterError('The S3-compatible service returned an invalid object listing.');
    }
    const objects = [...xml.matchAll(/<Contents>([\s\S]*?)<\/Contents>/g)].slice(0, 100).map(match => {
      const key = match[1]?.match(/<Key>([\s\S]*?)<\/Key>/)?.[1];
      const size = match[1]?.match(/<Size>(\d+)<\/Size>/)?.[1];
      return { key: key ? xmlDecode(key) : '', size: size ? Number(size) : -1 };
    });
    const parsed = storageResultSchema.safeParse({
      objects,
      truncated: /<IsTruncated>true<\/IsTruncated>/.test(xml),
    });
    if (!parsed.success) throw new ServiceAdapterError('The S3-compatible service returned invalid object data.');
    result = parsed.data;
  } else if (provider === 'figma') {
    if (operation !== 'get_file') throw new ServiceAdapterError('Unsupported Figma operation.');
    parseOperationInput(z.object({}).strict(), input);
    const cfg = config as ServiceAdapterConfigs['figma'];
    const json = await responseJson(fetcher, `https://api.figma.com/v1/files/${encodeURIComponent(cfg.fileKey)}?depth=2`, {
      headers: { 'x-figma-token': cfg.accessToken },
    });
    const source = parseApiData(z.object({
      name: z.string().max(512),
      lastModified: z.string().max(64),
      version: z.string().max(128).optional().default(''),
      document: z.object({
        children: z.array(z.object({ name: z.string().max(512) }).passthrough()).max(500).optional().default([]),
      }).passthrough(),
    }).passthrough(), json);
    result = { file: {
      key: cfg.fileKey, name: source.name, lastModified: source.lastModified,
      version: source.version, pages: source.document.children.slice(0, 100).map(page => page.name),
    } };
  } else if (provider === 'context7') {
    if (operation !== 'query_docs') throw new ServiceAdapterError('Unsupported Context7 operation.');
    const args = parseOperationInput(z.object({ query: z.string().trim().min(1).max(300) }).strict(), input);
    const cfg = config as ServiceAdapterConfigs['context7'];
    const path = `/api/v1${cfg.libraryId}?type=txt&tokens=5000&topic=${encodeURIComponent(args.query)}`;
    const content = await responseText(fetcher, `https://context7.com${path}`, {
      headers: authHeader(cfg.apiKey),
    });
    result = { libraryId: cfg.libraryId, query: args.query, content: content.slice(0, 12_000) };
  } else if (provider === 'githubmcp') {
    const cfg = config as ServiceAdapterConfigs['githubmcp'];
    const headers = {
      ...authHeader(cfg.token), accept: 'application/vnd.github+json',
      'x-github-api-version': '2022-11-28',
    };
    if (operation === 'search_repository') {
      const args = parseOperationInput(z.object({ query: z.string().trim().min(1).max(256) }).strict(), input);
      const query = encodeURIComponent(`${args.query} repo:${cfg.owner}/${cfg.repo}`);
      const response = await responseJson(fetcher, `https://api.github.com/search/code?q=${query}&per_page=20`, { headers });
      const source = parseApiData(z.object({
        total_count: z.number().int().nonnegative(),
        items: z.array(z.object({ path: z.string().max(1024), html_url: z.string().max(2048) }).passthrough()).max(100),
      }).passthrough(), response);
      result = { totalCount: source.total_count, items: source.items.slice(0, 20).map(item => ({ path: item.path, url: item.html_url })) };
    } else if (operation === 'read_file') {
      const args = parseOperationInput(z.object({ path: z.string().min(1).max(1024).refine(value =>
        !value.startsWith('/') && !value.includes('\\') &&
        !/[\u0000-\u001f\u007f]/.test(value) &&
        !value.split('/').some(part => part === '..' || part === '.'),
      ) }).strict(), input);
      const path = args.path.split('/').map(encodeURIComponent).join('/');
      const response = await responseJson(fetcher, `https://api.github.com/repos/${encodeURIComponent(cfg.owner)}/${encodeURIComponent(cfg.repo)}/contents/${path}`, { headers });
      const source = parseApiData(z.object({
        path: z.string().max(1024),
        encoding: z.string(),
        content: z.string().max(100_000),
        size: z.number().int().nonnegative(),
      }).passthrough(), response);
      if (source.encoding !== 'base64') throw new ServiceAdapterError('GitHub returned an unsupported file encoding.');
      const content = Buffer.from(source.content.replace(/\s/g, ''), 'base64').toString('utf8');
      result = { path: source.path, content: content.slice(0, 12_000), truncated: source.size > Buffer.byteLength(content.slice(0, 12_000)) };
    } else {
      throw new ServiceAdapterError('Unsupported GitHub MCP operation.');
    }
  } else if (provider === 'sentry') {
    if (operation !== 'list_issues') throw new ServiceAdapterError('Unsupported Sentry operation.');
    const args = parseOperationInput(z.object({ limit: z.number().int().min(1).max(50).default(20) }).strict(), input);
    const cfg = config as ServiceAdapterConfigs['sentry'];
    const query = new URLSearchParams({ project: cfg.project, limit: String(args.limit), statsPeriod: '24h' });
    const response = await responseJson(fetcher, `https://sentry.io/api/0/organizations/${encodeURIComponent(cfg.organization)}/issues/?${query}`, {
      headers: authHeader(cfg.authToken),
    });
    const source = parseApiData(z.array(z.object({
      id: z.union([z.string(), z.number()]).transform(String).pipe(z.string().max(64)),
      title: z.string().max(1000),
      culprit: z.string().max(1000).default(''),
      level: z.string().max(32).default(''),
      permalink: z.string().max(2048),
      firstSeen: z.string().max(64),
      lastSeen: z.string().max(64),
    }).passthrough()).max(50), response);
    result = { issues: source.slice(0, args.limit) };
  } else {
    if (operation !== 'list_zones') throw new ServiceAdapterError('Unsupported Cloudflare operation.');
    const args = parseOperationInput(z.object({ limit: z.number().int().min(1).max(50).default(20) }).strict(), input);
    const cfg = config as ServiceAdapterConfigs['cloudflare'];
    const query = new URLSearchParams({ 'account.id': cfg.accountId, per_page: String(args.limit) });
    const response = await responseJson(fetcher, `https://api.cloudflare.com/client/v4/zones?${query}`, {
      headers: authHeader(cfg.apiToken),
    });
    const source = parseApiData(z.object({
      success: z.literal(true),
      result: z.array(z.object({
        id: z.string().max(64), name: z.string().max(253), status: z.string().max(32),
      }).passthrough()).max(100),
    }).passthrough(), response);
    result = { zones: source.result.slice(0, args.limit) };
  }
  return safeResult(
    provider === 'storage' ? storageResultSchema
      : provider === 'figma' ? figmaResultSchema
      : provider === 'context7' ? context7ResultSchema
      : provider === 'githubmcp'
        ? operation === 'read_file' ? githubReadResultSchema : githubSearchResultSchema
        : provider === 'sentry' ? sentryResultSchema
        : cloudflareResultSchema,
    result,
    provider,
    config,
  );
}

export const serviceAdapterOperations: Record<ServiceAdapterProvider, readonly string[]> = {
  redis: ['ping'],
  storage: ['list_prefix'],
  figma: ['get_file'],
  context7: ['query_docs'],
  githubmcp: ['search_repository', 'read_file'],
  sentry: ['list_issues'],
  cloudflare: ['list_zones'],
};

export async function executeConfiguredServiceAdapter(
  provider: string,
  rawConfig: Record<string, unknown>,
  operation: string,
  input: unknown,
  fetcher: typeof fetch,
): Promise<unknown> {
  const serviceFetcher: ServiceAdapterFetcher = fetcher;
  switch (provider) {
    case 'redis':
      return executeServiceAdapter('redis', parseServiceAdapterConfig('redis', rawConfig), operation, input, serviceFetcher);
    case 'storage':
      return executeServiceAdapter('storage', parseServiceAdapterConfig('storage', rawConfig), operation, input, serviceFetcher);
    case 'figma':
      return executeServiceAdapter('figma', parseServiceAdapterConfig('figma', rawConfig), operation, input, serviceFetcher);
    case 'context7':
      return executeServiceAdapter('context7', parseServiceAdapterConfig('context7', rawConfig), operation, input, serviceFetcher);
    case 'githubmcp':
      return executeServiceAdapter('githubmcp', parseServiceAdapterConfig('githubmcp', rawConfig), operation, input, serviceFetcher);
    case 'sentry':
      return executeServiceAdapter('sentry', parseServiceAdapterConfig('sentry', rawConfig), operation, input, serviceFetcher);
    case 'cloudflare':
      return executeServiceAdapter('cloudflare', parseServiceAdapterConfig('cloudflare', rawConfig), operation, input, serviceFetcher);
    default:
      throw new ServiceAdapterError('Unsupported service adapter.');
  }
}
