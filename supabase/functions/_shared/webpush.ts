// Web Push with WebCrypto only: VAPID (RFC 8292), payload encryption aes128gcm (RFC 8188, RFC 8291), and the checks
// of what a browser sends as its subscription. Pure TS without Deno APIs (vitest runs it in Node).
import { base64url } from './konto.ts';

type Bytes = Uint8Array<ArrayBuffer>;

/** Contact for the push services in the VAPID token. */
export const VAPID_SUBJECT = 'https://yezun.de/';
/** The push service keeps an undelivered message this long (seconds). */
export const PUSH_TTL = 4 * 3600;
const JWT_LIFETIME = 12 * 3600; // RFC 8292: at most 24 h
/** A token is used this long, then it is still valid for 6 h. Apple refuses tokens renewed more than once an hour. */
const JWT_RENEW_MS = 6 * 3600_000;
const RECORD_SIZE = 4096;
/** One record minus the header (16 + 4 + 1 + 65), the tag (16) and the delimiter (1). */
export const MAX_PAYLOAD = RECORD_SIZE - 86 - 16 - 1;
const MAX_ENDPOINT = 2048;

const P256: EcKeyImportParams = { name: 'ECDH', namedCurve: 'P-256' };
const ES256: EcKeyImportParams = { name: 'ECDSA', namedCurve: 'P-256' };

export interface VapidKeys {
  /** 65-byte uncompressed point, base64url (applicationServerKey of the browser). */
  publicKey: string;
  privateJwk: JsonWebKey;
}
export interface PushTarget {
  endpoint: string;
  p256dh: string;
  auth: string;
}

const utf8 = (s: string): Bytes => new TextEncoder().encode(s) as Bytes;

export function concat(...parts: Uint8Array[]): Bytes {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.length;
  }
  return out;
}

/** Decodes base64url (padding optional); null for anything else. */
export function fromBase64url(s: unknown): Bytes | null {
  if (typeof s !== 'string' || !/^[A-Za-z0-9_-]+={0,2}$/.test(s)) return null;
  const plain = s.replace(/=+$/, '');
  if (plain.length % 4 === 1) return null;
  return Uint8Array.from(atob(plain.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));
}

const HOSTS = new Set([
  'fcm.googleapis.com',
  'jmt17.google.com',
  'web.push.apple.com',
  'updates.push.services.mozilla.com',
]);
const HOST_SUFFIXES = ['.push.apple.com', '.push.services.mozilla.com', '.notify.windows.com'];

/**
 * The normalised push address, or null. Only https on the default port of the known push services, so nobody can make
 * the server send requests anywhere else.
 */
export function normalizeEndpoint(input: unknown): string | null {
  if (typeof input !== 'string' || input.length > MAX_ENDPOINT || !/^https:\/\/[!-~]+$/i.test(input)) return null;
  let u: URL;
  try {
    u = new URL(input);
  } catch {
    return null;
  }
  if (u.protocol !== 'https:' || u.username || u.password || u.port || u.hash) return null;
  if (!HOSTS.has(u.hostname) && !HOST_SUFFIXES.some((s) => u.hostname.endsWith(s))) return null;
  return u.href.length <= MAX_ENDPOINT ? u.href : null;
}

/** Name of the push service for the log (never the address itself). */
export function pushService(endpoint: string): string {
  const host = new URL(endpoint).hostname;
  if (host.endsWith('.apple.com')) return 'apple';
  if (host.endsWith('.mozilla.com')) return 'mozilla';
  if (host.endsWith('.windows.com')) return 'microsoft';
  return 'google';
}

/** Both keys of a subscription as unpadded base64url, or null (wrong length, not a point on the curve). */
export async function normalizeKeys(p256dh: unknown, auth: unknown): Promise<{ p256dh: string; auth: string } | null> {
  const point = fromBase64url(p256dh);
  const secret = fromBase64url(auth);
  if (!point || point.length !== 65 || point[0] !== 4 || !secret || secret.length !== 16) return null;
  try {
    await crypto.subtle.importKey('raw', point, P256, false, []);
  } catch {
    return null;
  }
  return { p256dh: base64url(point), auth: base64url(secret) };
}

export async function generateVapidKeys(): Promise<VapidKeys> {
  const pair = (await crypto.subtle.generateKey(ES256, true, ['sign', 'verify'])) as CryptoKeyPair;
  const { kty, crv, x, y, d } = await crypto.subtle.exportKey('jwk', pair.privateKey);
  return {
    publicKey: base64url(new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey))),
    privateJwk: { kty, crv, x, y, d },
  };
}

export type VapidSigner = (endpoint: string, now?: number) => Promise<string>;

/** Makes the Authorization header per push service; a signed token is reused for JWT_RENEW_MS. */
export async function vapidSigner(keys: VapidKeys): Promise<VapidSigner> {
  const key = await crypto.subtle.importKey('jwk', keys.privateJwk, ES256, false, ['sign']);
  const cache = new Map<string, { at: number; header: Promise<string> }>();
  const sign = async (aud: string, now: number) => {
    const claims = { aud, exp: Math.floor(now / 1000) + JWT_LIFETIME, sub: VAPID_SUBJECT };
    const head = base64url(utf8(JSON.stringify({ typ: 'JWT', alg: 'ES256' })));
    const input = `${head}.${base64url(utf8(JSON.stringify(claims)))}`;
    const sig = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, utf8(input));
    return `vapid t=${input}.${base64url(new Uint8Array(sig))}, k=${keys.publicKey}`;
  };
  return (endpoint, now = Date.now()) => {
    const aud = new URL(endpoint).origin;
    let token = cache.get(aud);
    if (!token || Math.abs(now - token.at) >= JWT_RENEW_MS) cache.set(aud, (token = { at: now, header: sign(aud, now) }));
    return token.header;
  };
}

let shared: { publicKey: string; signer: VapidSigner } | undefined;

/** One signer for all requests this instance handles, so that its tokens are not made anew every minute. */
export async function sharedVapidSigner(keys: VapidKeys): Promise<VapidSigner> {
  if (shared?.publicKey !== keys.publicKey) {
    const signer = await vapidSigner(keys);
    // (another request may have been faster: keep the first one)
    if (shared?.publicKey !== keys.publicKey) shared = { publicKey: keys.publicKey, signer };
  }
  return shared.signer;
}

async function hkdf(secret: Bytes, salt: Bytes, info: Bytes, bytes: number): Promise<Bytes> {
  const key = await crypto.subtle.importKey('raw', secret, 'HKDF', false, ['deriveBits']);
  return new Uint8Array(await crypto.subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt, info }, key, bytes * 8));
}

/**
 * Encrypts `payload` for one browser: the whole request body in the coding aes128gcm, as a single record. `fixed`
 * (salt and sender key pair) is for the test vector only; both must be new for every message.
 */
export async function encryptPayload(
  payload: string,
  target: Pick<PushTarget, 'p256dh' | 'auth'>,
  fixed?: { salt: Bytes; keys: CryptoKeyPair },
): Promise<Bytes> {
  const plain = utf8(payload);
  if (plain.length > MAX_PAYLOAD) throw new Error('push payload too large');
  const uaPublic = fromBase64url(target.p256dh);
  const auth = fromBase64url(target.auth);
  if (!uaPublic || !auth) throw new Error('invalid push keys');

  const salt = fixed?.salt ?? crypto.getRandomValues(new Uint8Array(16));
  const keys = fixed?.keys ?? ((await crypto.subtle.generateKey(P256, true, ['deriveBits'])) as CryptoKeyPair);
  const asPublic = new Uint8Array(await crypto.subtle.exportKey('raw', keys.publicKey));
  const uaKey = await crypto.subtle.importKey('raw', uaPublic, P256, false, []);
  const shared = new Uint8Array(await crypto.subtle.deriveBits({ name: 'ECDH', public: uaKey }, keys.privateKey, 256));

  const ikm = await hkdf(shared, auth, concat(utf8('WebPush: info\0'), uaPublic, asPublic), 32);
  const cek = await hkdf(ikm, salt, utf8('Content-Encoding: aes128gcm\0'), 16);
  const nonce = await hkdf(ikm, salt, utf8('Content-Encoding: nonce\0'), 12);
  const aes = await crypto.subtle.importKey('raw', cek, 'AES-GCM', false, ['encrypt']);
  // 0x02: delimiter of the last (only) record
  const sealed = await crypto.subtle.encrypt({ name: 'AES-GCM', iv: nonce }, aes, concat(plain, new Uint8Array([2])));

  const head = new Uint8Array(5);
  new DataView(head.buffer).setUint32(0, RECORD_SIZE);
  head[4] = asPublic.length;
  return concat(salt, head, asPublic, new Uint8Array(sealed));
}

/**
 * The request for one message. `topic` (max. 32 base64url characters): a newer message replaces an undelivered one.
 * Redirects are not followed, the address was only checked for the known hosts.
 */
export async function pushRequest(
  target: PushTarget,
  payload: string,
  topic: string,
  authorization: string,
): Promise<RequestInit> {
  return {
    method: 'POST',
    redirect: 'manual',
    headers: {
      Authorization: authorization,
      'Content-Encoding': 'aes128gcm',
      'Content-Type': 'application/octet-stream',
      TTL: String(PUSH_TTL),
      Urgency: 'high',
      Topic: topic,
      // required by Microsoft's service (WNS)
      ...(pushService(target.endpoint) === 'microsoft' ? { 'X-WNS-Type': 'wns/raw' } : {}),
    },
    body: await encryptPayload(payload, target),
  };
}

/** Compares two strings without telling through the time where they differ. */
export async function sameSecret(a: string, b: string): Promise<boolean> {
  const [x, y] = await Promise.all([a, b].map(async (s) => new Uint8Array(await crypto.subtle.digest('SHA-256', utf8(s)))));
  let diff = 0;
  for (let i = 0; i < x!.length; i++) diff |= x![i]! ^ y![i]!;
  return diff === 0;
}

/** Runs `work` for every item, at most `limit` at a time. `work` must not throw. */
export async function eachLimited<T>(items: T[], limit: number, work: (item: T) => Promise<void>): Promise<void> {
  let next = 0;
  const worker = async () => {
    while (next < items.length) await work(items[next++]!);
  };
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, worker));
}
