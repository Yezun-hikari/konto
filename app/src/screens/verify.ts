import { AuthFailure, currentUser, getRecoveryEmailStatus, ready, refreshUser, verifyRecoveryEmail, type RecoveryEmailStatus } from '../../../sdk/src/index.ts';
import { announce } from '../announce.ts';
import { section, el, form, linkBtn, note, panel, returnTarget, shortUrl } from '../dom.ts';
import { href, scrubParams, type Screen } from '../router.ts';
import { notConfigured } from './common.ts';

/**
 * After "link invalid or used": the state of the signed-in account if it has a confirmed address, else null. Also
 * reloads the session, which may not know yet that the link was opened on another device.
 */
async function confirmedStatus(): Promise<RecoveryEmailStatus | null> {
  try {
    await ready;
    const s = await getRecoveryEmailStatus();
    if (!s.verified) return null;
    if (currentUser()?.status === 'unverified') await refreshUser();
    return s;
  } catch {
    return null; // not signed in or offline
  }
}

/**
 * #/verify-email?token=… – confirms the recovery email (link from the confirmation email). Needs a click: mail
 * scanners that open links must not confirm an address.
 */
export const verifyScreen: Screen = {
  title: 'E-Mail bestätigen',
  mount(root, params) {
    if (notConfigured(root, 'E-Mail bestätigen')) return;
    const token = params.get('token') ?? '';
    const ret = returnTarget(params);
    const body = el('div', { className: 'stack' });
    panel(root, 'E-Mail bestätigen', body);
    const show = (title: string, text: string, kind: 'ok' | 'warn') => {
      const next = kind === 'ok' && ret ? linkBtn(`Weiter zu ${shortUrl(ret)}`, ret, true) : linkBtn('Zum Konto', href('konto', { return: ret }), true);
      body.replaceChildren(section(title, note(text, kind), next));
      announce(text);
    };
    if (!token) return show('Link unvollständig', 'Dieser Link enthält keinen gültigen Code. Öffne den Link aus der E-Mail noch einmal vollständig.', 'warn');
    let alive = true;
    scrubParams('verify-email', { return: ret }); // token is kept in memory only; keep it out of the history
    body.append(
      section(
        'Noch ein Klick',
        note('Bestätige, dass diese E-Mail-Adresse dir gehört.'),
        form([], 'E-Mail-Adresse bestätigen', async () => {
          try {
            await verifyRecoveryEmail(token);
          } catch (e) {
            if (!(e instanceof AuthFailure && e.code === 'invalid_token')) throw e; // e.g. offline: try again
            const s = await confirmedStatus();
            if (!alive) return;
            if (s?.pendingEmail) {
              show('Nicht bestätigt', `${e.message} Die neue Adresse ${s.pendingEmail} wartet noch auf Bestätigung; bis dahin gilt ${s.email} weiter.`, 'warn');
            } else if (s) {
              show('Bereits bestätigt', `Dieser Link wurde schon verwendet oder ist abgelaufen. Für dein Konto ist ${s.email} bestätigt.`, 'ok');
            } else {
              show('Nicht bestätigt', `${e.message} Hast du ihn schon einmal geöffnet, ist deine Adresse wahrscheinlich bereits bestätigt.`, 'warn');
            }
            return;
          }
          // the SDK has refreshed the session: the account is usable now
          if (!alive) return;
          show('Bestätigt', 'Deine E-Mail-Adresse ist bestätigt. Dein Konto ist bereit, und du kannst bei Bedarf dein Passwort zurücksetzen.', 'ok');
          if (ret && currentUser()?.status === 'active') setTimeout(() => alive && location.assign(ret), 1500);
        }),
      ),
    );
    return () => {
      alive = false;
    };
  },
};
