// POST { password, newPassword } -> { status: 'changed', revokedSessions } | error not_registered |
// email_unverified | not_password_account | wrong_password | rate_limited | auth_unavailable | weak_password |
// same_password
// Password accounts with a confirmed email only (403 email_unverified otherwise). Verifies the CURRENT password
// server-side (verifyPassword: at most 5 wrong attempts per user in 15 minutes), then sets the new one through
// GoTrue's PUT /user with the CALLER's token: GoTrue ends all OTHER sessions and keeps the caller's, so the page stays
// signed in (the admin API would end every session, the caller's included). `current_password` is sent along, which
// the project setting "Require current password when changing password" needs and which is ignored without it.
// Other devices: refresh tokens die, already issued access tokens expire within jwt_expiry = 1 h.
// Afterwards open links and a pending new recovery address are dropped (konto_password_changed) and the confirmed
// recovery address gets a notice.
import { usernameFromEmail, validPassword } from '../_shared/konto.ts';
import { check, HttpError, serve } from '../_server/http.ts';
import {
  AUTH_UNAVAILABLE,
  confirmedEmail,
  RATE_LIMITED,
  requireVerified,
  sendNotice,
  sessionIdOf,
  verifyPassword,
  WEAK_PASSWORD,
  WRONG_PASSWORD,
} from '../_server/konto.ts';

const SAME = () => new HttpError(400, 'same_password', 'Das neue Passwort muss sich vom alten unterscheiden.');

serve(async ({ userId, user, token, body, db }) => {
  requireVerified(user);
  const { password, newPassword } = body;
  if (!validPassword(newPassword)) throw WEAK_PASSWORD(newPassword);
  await verifyPassword(user, password, db);
  if (newPassword === password) throw SAME();

  await updatePassword(token, password as string, newPassword);

  check(await db.rpc('konto_password_changed', { p_user_id: userId }));
  // safety net: GoTrue has already ended the other sessions, so this normally finds none (revokedSessions = 0)
  const revoked = check(
    await db.rpc('konto_revoke_other_sessions', { p_user_id: userId, p_keep_session: sessionIdOf(token) }),
  ) as number;
  await sendNotice(() => confirmedEmail(userId, db), usernameFromEmail(user.email), 'password_changed', db);
  return { status: 'changed', revokedSessions: revoked };
});

async function updatePassword(token: string, current: string, next: string): Promise<void> {
  let res: Response;
  try {
    res = await fetch(`${Deno.env.get('SUPABASE_URL')!}/auth/v1/user`, {
      method: 'PUT',
      headers: {
        apikey: Deno.env.get('SUPABASE_ANON_KEY')!,
        Authorization: `Bearer ${token}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ password: next, current_password: current }),
      signal: AbortSignal.timeout(10_000),
    });
  } catch (e) {
    console.error('password update failed', e instanceof Error ? e.name : e);
    throw AUTH_UNAVAILABLE();
  }
  const answer = (await res.json().catch(() => null)) as { error_code?: string } | null;
  if (res.ok) return;
  switch (answer?.error_code) {
    case 'weak_password':
    case 'validation_failed':
      throw WEAK_PASSWORD(next);
    case 'same_password':
      throw SAME();
    case 'current_password_invalid':
      throw WRONG_PASSWORD();
    case 'session_not_found':
      throw new HttpError(401, 'unauthorized');
  }
  if (res.status === 429) throw RATE_LIMITED();
  console.error('password update failed', res.status, answer?.error_code);
  throw AUTH_UNAVAILABLE();
}
