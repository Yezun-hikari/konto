// POST { password } -> { status: 'removed' } | error not_registered | not_password_account | wrong_password |
// rate_limited | auth_unavailable
// Password accounts only (Google accounts: 400 not_password_account, checked in verifyPassword). Verifies the
// password server-side, deletes the recovery address and invalidates all open confirmation and reset links. Idempotent
// (no address: also 'removed'). A confirmed address gets a notice.
import { usernameFromEmail } from '../_shared/konto.ts';
import { check, serve } from '../_server/http.ts';
import { confirmedEmail, sendNotice, verifyPassword } from '../_server/konto.ts';

serve(async ({ userId, user, body, db }) => {
  await verifyPassword(user, body.password, db);
  const old = await confirmedEmail(userId, db); // read before it is gone
  check(await db.rpc('konto_remove_recovery_email', { p_user_id: userId }));
  await sendNotice(old, usernameFromEmail(user.email), 'email_removed', db);
  return { status: 'removed' };
});
