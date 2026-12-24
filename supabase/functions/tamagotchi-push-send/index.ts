// POST { secret } -> { ok, sent, gone, failed } (or { ok, pending: true } if it takes longer than RESPOND_MS)
// Sends the due Pixelpet notices as Web Push. Called by pg_cron through pg_net (tamagotchi_push_tick) when something is
// due; no login, but useless without the secret that only the database knows. tamagotchi_push_claim hands out every
// message at most once, so nothing is retried here: a failure is logged (service and status only) and forgotten.
import {
  eachLimited,
  pushRequest,
  pushService,
  type PushTarget,
  sameSecret,
  sharedVapidSigner,
  type VapidKeys,
} from '../_shared/webpush.ts';
import { check, HttpError, servePublic } from '../_server/http.ts';

/** Users per claim and kind; the next claim follows while there is time, the rest waits for the next minute. */
const BATCH = 15;
/** No new claim after this many messages: an Edge Function gets about 2 s of CPU, every message is encrypted. */
const MAX_MESSAGES = 300;
const CONCURRENCY = 20;
const FETCH_TIMEOUT_MS = 8_000;
/** No new claim after this time. */
const CLAIM_MS = 15_000;
/** pg_net waits 30 s (tamagotchi_push_tick). */
const RESPOND_MS = 25_000;

interface Message {
  tag: 'pixelpet' | 'pixelpet-social';
  body: string;
  subs: (PushTarget & { id: number })[];
}

servePublic(async ({ body, db }) => {
  const secret = body.secret;
  if (typeof secret !== 'string' || !/^[0-9a-f]{64}$/.test(secret)) throw new HttpError(403, 'forbidden');
  const [cfg] = check(await db.rpc('tamagotchi_push_sender')) as {
    cron_secret: string;
    vapid_public: string;
    vapid_private: VapidKeys['privateJwk'];
  }[];
  if (!cfg || !(await sameSecret(secret, cfg.cron_secret))) throw new HttpError(403, 'forbidden');
  const authorize = await sharedVapidSigner({ publicKey: cfg.vapid_public, privateJwk: cfg.vapid_private });

  const total = { sent: 0, gone: 0, failed: 0 };
  const started = Date.now();

  const send = async (m: Message, sub: Message['subs'][number]): Promise<'ok' | 'gone' | 'failed'> => {
    try {
      const payload = JSON.stringify({ title: 'Pixelpet', body: m.body, tag: m.tag });
      const init = await pushRequest(sub, payload, m.tag, await authorize(sub.endpoint));
      const res = await fetch(sub.endpoint, { ...init, signal: AbortSignal.timeout(FETCH_TIMEOUT_MS) });
      await res.body?.cancel().catch(() => {});
      if (res.ok) return 'ok';
      if (res.status === 404 || res.status === 410) return 'gone';
      console.error('push refused', pushService(sub.endpoint), res.status);
    } catch (e) {
      // name only: the message can contain the address
      console.error('push failed', e instanceof Error ? e.name : 'unknown');
    }
    return 'failed';
  };

  const run = async () => {
    while (Date.now() - started < CLAIM_MS && total.sent + total.gone + total.failed < MAX_MESSAGES) {
      const { taken, messages } = check(await db.rpc('tamagotchi_push_claim', { p_limit: BATCH })) as {
        taken: number;
        messages: Message[];
      };
      if (!taken) break;
      if (!messages.length) continue; // users without a browser for their notice
      const ids = { ok: [] as number[], gone: [] as number[], failed: [] as number[] };
      await eachLimited(
        messages.flatMap((m) => m.subs.map((sub) => ({ m, sub }))),
        CONCURRENCY,
        async ({ m, sub }) => {
          ids[await send(m, sub)].push(sub.id);
        },
      );
      total.sent += ids.ok.length;
      total.gone += ids.gone.length;
      total.failed += ids.failed.length;
      const { error } = await db.rpc('tamagotchi_push_report', { p_gone: ids.gone, p_failed: ids.failed, p_ok: ids.ok });
      if (error) console.error('push report failed', error.code);
    }
    return { ok: true, ...total };
  };

  const work = run();
  // slow push services: answer in time, the rest goes on in the background
  const rt = (globalThis as { EdgeRuntime?: { waitUntil(p: Promise<unknown>): void } }).EdgeRuntime;
  rt?.waitUntil(work.catch(() => {}));
  let timer: ReturnType<typeof setTimeout> | undefined;
  const late = new Promise<unknown>((resolve) => {
    timer = setTimeout(() => {
      work.catch((e) => console.error(e));
      resolve({ ok: true, pending: true });
    }, RESPOND_MS);
  });
  try {
    return await Promise.race([work, late]);
  } finally {
    clearTimeout(timer);
  }
});
