import { describe, expect, it } from 'vitest';
import { base64url, jwtClaims } from './konto.ts';
import {
  concat,
  eachLimited,
  encryptPayload,
  fromBase64url,
  generateVapidKeys,
  MAX_PAYLOAD,
  normalizeEndpoint,
  normalizeKeys,
  pushRequest,
  pushService,
  sameSecret,
  sharedVapidSigner,
  VAPID_SUBJECT,
  vapidSigner,
} from './webpush.ts';

const bytes = (s: string) => fromBase64url(s)!;
const text = (s: string) => new TextEncoder().encode(s);

// RFC 8291, appendix A
const RFC = {
  plaintext: 'When I grow up, I want to be a watermelon',
  auth: 'BTBZMqHH6r4Tts7J_aSIgg',
  uaPublic: 'BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4',
  uaPrivate: 'q1dXpw3UpT5VOmu_cf_v6ih07Aems3njxI-JWgLcM94',
  asPublic: 'BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8',
  asPrivate: 'yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw',
  salt: 'DGv6ra1nlYgDCS1FRnbzlw',
  body:
    'DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27ml' +
    'mlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPT' +
    'pK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN',
};

function jwk(pub: string, d?: string): JsonWebKey {
  const p = bytes(pub);
  return { kty: 'EC', crv: 'P-256', x: base64url(p.slice(1, 33)), y: base64url(p.slice(33)), ...(d ? { d } : {}) };
}
const ecdh = { name: 'ECDH', namedCurve: 'P-256' };

/** What a browser does with the body (RFC 8291, section 3.4). */
async function decrypt(body: Uint8Array<ArrayBuffer>, priv: CryptoKey, uaPublic: Uint8Array, auth: Uint8Array<ArrayBuffer>) {
  const salt = body.slice(0, 16);
  const asPublic = body.slice(21, 21 + body[20]!);
  const shared = await crypto.subtle.deriveBits(
    { name: 'ECDH', public: await crypto.subtle.importKey('raw', asPublic, ecdh, false, []) },
    priv,
    256,
  );
  const hkdf = async (ikm: ArrayBuffer, s: Uint8Array<ArrayBuffer>, info: Uint8Array<ArrayBuffer>, len: number) =>
    crypto.subtle.deriveBits(
      { name: 'HKDF', hash: 'SHA-256', salt: s, info },
      await crypto.subtle.importKey('raw', ikm, 'HKDF', false, ['deriveBits']),
      len * 8,
    );
  const ikm = await hkdf(shared, auth, concat(text('WebPush: info\0'), uaPublic, asPublic), 32);
  const cek = await hkdf(ikm, salt, concat(text('Content-Encoding: aes128gcm\0')), 16);
  const iv = await hkdf(ikm, salt, concat(text('Content-Encoding: nonce\0')), 12);
  const key = await crypto.subtle.importKey('raw', cek, 'AES-GCM', false, ['decrypt']);
  const plain = new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv }, key, body.slice(21 + body[20]!)));
  expect(plain.at(-1)).toBe(2);
  return new TextDecoder().decode(plain.slice(0, -1));
}

async function browser() {
  const pair = (await crypto.subtle.generateKey(ecdh, true, ['deriveBits'])) as CryptoKeyPair;
  const pub = new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey));
  const auth = crypto.getRandomValues(new Uint8Array(16));
  return { priv: pair.privateKey, pub, auth, p256dh: base64url(pub), authText: base64url(auth) };
}

describe('encryptPayload', () => {
  it('matches the example of RFC 8291', async () => {
    const keys = {
      privateKey: await crypto.subtle.importKey('jwk', jwk(RFC.asPublic, RFC.asPrivate), ecdh, false, ['deriveBits']),
      publicKey: await crypto.subtle.importKey('raw', bytes(RFC.asPublic), ecdh, true, []),
    };
    const body = await encryptPayload(RFC.plaintext, { p256dh: RFC.uaPublic, auth: RFC.auth }, { salt: bytes(RFC.salt), keys });
    expect(base64url(body)).toBe(RFC.body);
    const priv = await crypto.subtle.importKey('jwk', jwk(RFC.uaPublic, RFC.uaPrivate), ecdh, false, ['deriveBits']);
    expect(await decrypt(body, priv, bytes(RFC.uaPublic), bytes(RFC.auth))).toBe(RFC.plaintext);
  });
  it('can be read by the browser and differs every time', async () => {
    const b = await browser();
    const payload = JSON.stringify({ title: 'Pixelpet', body: 'Mochi hat Hunger! 🍙 äöü', tag: 'pixelpet' });
    const one = await encryptPayload(payload, { p256dh: b.p256dh, auth: b.authText });
    const two = await encryptPayload(payload, { p256dh: b.p256dh, auth: b.authText });
    expect(await decrypt(one, b.priv, b.pub, b.auth)).toBe(payload);
    expect(await decrypt(two, b.priv, b.pub, b.auth)).toBe(payload);
    expect(base64url(one.slice(0, 16))).not.toBe(base64url(two.slice(0, 16)));
    expect(base64url(one.slice(21, 86))).not.toBe(base64url(two.slice(21, 86)));
  });
  it('fills at most one record of 4096 bytes', async () => {
    const b = await browser();
    const target = { p256dh: b.p256dh, auth: b.authText };
    const full = await encryptPayload('x'.repeat(MAX_PAYLOAD), target);
    expect(full.length).toBe(4096);
    expect(await decrypt(full, b.priv, b.pub, b.auth)).toBe('x'.repeat(MAX_PAYLOAD));
    await expect(encryptPayload('x'.repeat(MAX_PAYLOAD + 1), target)).rejects.toThrow();
  });
});

describe('vapidSigner', () => {
  it('signs a token for the origin of the push service', async () => {
    const keys = await generateVapidKeys();
    expect(bytes(keys.publicKey)).toHaveLength(65);
    const now = Date.UTC(2026, 11, 24);
    const authorize = await vapidSigner(keys);
    const header = await authorize('https://fcm.googleapis.com/fcm/send/abc', now);
    const [, token, k] = header.match(/^vapid t=([^,]+), k=(.+)$/)!;
    expect(k).toBe(keys.publicKey);
    const [head, claims, sig] = token!.split('.');
    expect(JSON.parse(new TextDecoder().decode(bytes(head!)))).toEqual({ typ: 'JWT', alg: 'ES256' });
    expect(jwtClaims(token!)).toEqual({ aud: 'https://fcm.googleapis.com', exp: now / 1000 + 12 * 3600, sub: VAPID_SUBJECT });
    const pub = await crypto.subtle.importKey('raw', bytes(k!), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify']);
    const valid = (s: string) =>
      crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, pub, bytes(sig!), text(s));
    expect(await valid(`${head}.${claims}`)).toBe(true);
    expect(await valid(`${head}.${claims}x`)).toBe(false);
    // reused per service, not across services
    expect(await authorize('https://fcm.googleapis.com/fcm/send/other', now)).toBe(header);
    expect(await authorize('https://web.push.apple.com/x', now)).not.toBe(header);
  });
  it('reuses a token for 6 h, it is always valid for 6 more', async () => {
    const authorize = await vapidSigner(await generateVapidKeys());
    const t0 = Date.UTC(2026, 11, 24);
    const h = 3600_000;
    const at = (ms: number) => authorize('https://web.push.apple.com/x', t0 + ms);
    const exp = (header: string) => (jwtClaims(header.slice('vapid t='.length).split(',')[0]!)!.exp as number) * 1000;
    const first = await at(0);
    expect(await at(6 * h - 1)).toBe(first);
    const second = await at(6 * h);
    expect(second).not.toBe(first);
    expect(await at(7 * h)).toBe(second);
    for (let m = 0; m < 48 * 60; m += 7) expect(exp(await at(m * 60_000)) - (t0 + m * 60_000)).toBeGreaterThan(6 * h - 1000);
  });
  it('is shared between requests until the key changes', async () => {
    const a = await generateVapidKeys();
    const b = await generateVapidKeys();
    const [one, two] = await Promise.all([sharedVapidSigner(a), sharedVapidSigner({ ...a })]);
    expect(two).toBe(one);
    const other = await sharedVapidSigner(b);
    expect(other).not.toBe(one);
    expect(await other('https://web.push.apple.com/x')).toContain(`k=${b.publicKey}`);
  });
});

describe('normalizeEndpoint', () => {
  it('accepts the known push services', () => {
    for (const ok of [
      'https://fcm.googleapis.com/fcm/send/abc:DEF-_1',
      'https://jmt17.google.com/fcm/send/abc',
      'https://web.push.apple.com/QGuQ',
      'https://api.push.apple.com/3/device/x',
      'https://updates.push.services.mozilla.com/wpush/v2/gAAA',
      'https://eu.push.services.mozilla.com/wpush/v2/gAAA',
      'https://db5p.notify.windows.com/w/?token=BQYAAAB%2bx',
    ]) {
      expect(normalizeEndpoint(ok), ok).toBe(ok);
    }
    expect(normalizeEndpoint('https://FCM.googleapis.com:443/x')).toBe('https://fcm.googleapis.com/x');
  });
  it('rejects everything else', () => {
    for (const bad of [
      '', 'x', 'http://fcm.googleapis.com/x', 'https://fcm.googleapis.com:8443/x', 'https://user@fcm.googleapis.com/x',
      'https://u:p@fcm.googleapis.com/x', 'https://fcm.googleapis.com@evil.example/x', 'https://evil.example/fcm.googleapis.com',
      'https://fcm.googleapis.com.evil.example/x', 'https://evilpush.apple.com/x', 'https://push.apple.com/x',
      'https://notify.windows.com/x', 'https://fcm.googleapis.com./x', 'https://127.0.0.1/x', 'https://[::1]/x',
      'https://localhost/x', 'file:///etc/passwd', ' https://fcm.googleapis.com/x', 'https://fcm.googleapis.com/a b',
      'https://fcm.googleapis.com/x\n', 'https://fcm.googleapis.com/x#y', 'https:fcm.googleapis.com/x',
      `https://fcm.googleapis.com/${'a'.repeat(2048)}`, 'https://evil.example\\.push.apple.com/x', 42, null, {}, undefined,
    ]) {
      expect(normalizeEndpoint(bad), String(bad)).toBeNull();
    }
  });
  it('names the service without the address', () => {
    expect(pushService('https://fcm.googleapis.com/x')).toBe('google');
    expect(pushService('https://web.push.apple.com/x')).toBe('apple');
    expect(pushService('https://updates.push.services.mozilla.com/x')).toBe('mozilla');
    expect(pushService('https://db5p.notify.windows.com/x')).toBe('microsoft');
  });
});

describe('normalizeKeys', () => {
  it('accepts a point on the curve and 16 bytes, with or without padding', async () => {
    const want = { p256dh: RFC.uaPublic, auth: RFC.auth };
    expect(await normalizeKeys(RFC.uaPublic, RFC.auth)).toEqual(want);
    expect(await normalizeKeys(`${RFC.uaPublic}=`, `${RFC.auth}==`)).toEqual(want);
  });
  it('rejects wrong lengths, formats and points', async () => {
    const offCurve = bytes(RFC.uaPublic);
    offCurve[64]! ^= 1;
    const compressed = concat(new Uint8Array([2]), bytes(RFC.uaPublic).slice(1));
    for (const p of [base64url(offCurve), base64url(compressed), base64url(new Uint8Array(65)), RFC.auth, 'ä', '', 5, null]) {
      expect(await normalizeKeys(p, RFC.auth), String(p)).toBeNull();
    }
    for (const a of [base64url(new Uint8Array(15)), base64url(new Uint8Array(17)), '+/+/+/+/+/+/+/+/+/+/+A', '', null]) {
      expect(await normalizeKeys(RFC.uaPublic, a), String(a)).toBeNull();
    }
  });
});

describe('helpers', () => {
  it('pushRequest does not follow redirects and sets the push headers', async () => {
    const b = await browser();
    const target = { endpoint: 'https://fcm.googleapis.com/x', p256dh: b.p256dh, auth: b.authText };
    const init = await pushRequest(target, '{}', 'pixelpet-social', 'vapid t=a, k=b');
    expect(init.redirect).toBe('manual');
    expect(init.headers).not.toHaveProperty('X-WNS-Type');
    const wns = await pushRequest({ ...target, endpoint: 'https://db5p.notify.windows.com/w/?token=a' }, '{}', 'pixelpet', 'x');
    expect(wns.headers).toMatchObject({ 'X-WNS-Type': 'wns/raw', TTL: '14400' });
    expect(init.headers).toMatchObject({ TTL: '14400', Urgency: 'high', Topic: 'pixelpet-social', 'Content-Encoding': 'aes128gcm' });
    expect(await decrypt(init.body as Uint8Array<ArrayBuffer>, b.priv, b.pub, b.auth)).toBe('{}');
  });
  it('sameSecret', async () => {
    expect(await sameSecret('abc', 'abc')).toBe(true);
    expect(await sameSecret('abc', 'abd')).toBe(false);
    expect(await sameSecret('abc', 'abcd')).toBe(false);
  });
  it('eachLimited runs everything, never more than the limit at once', async () => {
    let running = 0;
    let most = 0;
    const seen: number[] = [];
    await eachLimited([...Array(25).keys()], 4, async (i) => {
      most = Math.max(most, ++running);
      await new Promise((r) => setTimeout(r, 1));
      seen.push(i);
      running--;
    });
    expect(seen.sort((a, b) => a - b)).toEqual([...Array(25).keys()]);
    expect(most).toBe(4);
    await eachLimited([], 4, async () => {});
  });
});
