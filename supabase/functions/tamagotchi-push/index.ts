// POST { action: 'key' }                                   -> { key }       public VAPID key (base64url, 65 bytes)
// POST { action: 'subscribe', endpoint, p256dh, auth }     -> { ok: true }  registers this browser for the caller
// POST { action: 'unsubscribe', endpoint }                 -> { ok: true }  removes it (own ones only, repeatable)
// Web Push for Pixelpet (tables tamagotchi_push_*). Confirmed accounts only; removing works for every login. The VAPID
// key pair is made here on the first call and stored in the database (insert-if-absent), so nobody has to set it up.
import { generateVapidKeys, normalizeEndpoint, normalizeKeys } from '../_shared/webpush.ts';
import { check, HttpError, serve } from '../_server/http.ts';

serve(async ({ userId, user, body, db }) => {
  if (body.action === 'unsubscribe') {
    const endpoint = normalizeEndpoint(body.endpoint);
    if (!endpoint) throw new HttpError(400, 'invalid');
    check(await db.rpc('tamagotchi_push_unsubscribe', { p_user: userId, p_endpoint: endpoint }));
    return { ok: true };
  }

  const meta = (user.app_metadata ?? {}) as { email_verified?: unknown };
  if (user.is_anonymous || meta.email_verified !== true) {
    throw new HttpError(403, 'not_active', 'Online-Funktionen gibt es nur für bestätigte Konten.');
  }

  if (body.action === 'key') {
    // the cron job calls the sender under this address: only ever from the environment, never from the request
    const base = { p_base_url: new URL(Deno.env.get('SUPABASE_URL')!).origin };
    let key = check(await db.rpc('tamagotchi_push_setup', base)) as string | null;
    if (!key) {
      const fresh = await generateVapidKeys();
      key = check(
        await db.rpc('tamagotchi_push_setup', { ...base, p_public: fresh.publicKey, p_private: fresh.privateJwk }),
      ) as string;
    }
    return { key };
  }

  if (body.action === 'subscribe') {
    const endpoint = normalizeEndpoint(body.endpoint);
    if (!endpoint) throw new HttpError(400, 'invalid_endpoint', 'Dieser Browser wird für Benachrichtigungen nicht unterstützt.');
    const keys = await normalizeKeys(body.p256dh, body.auth);
    if (!keys) throw new HttpError(400, 'invalid');
    check(
      await db.rpc('tamagotchi_push_subscribe', {
        p_user: userId,
        p_endpoint: endpoint,
        p_p256dh: keys.p256dh,
        p_auth: keys.auth,
      }),
    );
    return { ok: true };
  }
  throw new HttpError(400, 'invalid');
});
