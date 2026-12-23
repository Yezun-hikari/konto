// The screens against a mocked SDK (its own behaviour is tested in sdk/test).
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { AuthFailure } from '../../sdk/src/errors.ts';
import type { Screen } from '../src/router.ts';
import { FakeElement, installDom } from './fake-dom.ts';

const sdk = vi.hoisted(() => ({
  currentUser: vi.fn(),
  confirmPasswordReset: vi.fn(),
  login: vi.fn(),
  register: vi.fn(),
  verifyRecoveryEmail: vi.fn(),
  getRecoveryEmailStatus: vi.fn(),
  refreshUser: vi.fn(),
  resendVerification: vi.fn(),
  changePassword: vi.fn(),
  handleOAuthReturn: vi.fn(),
  onAuthChange: vi.fn(),
}));
vi.mock('../../sdk/src/index.ts', async (importOriginal) => ({
  ...(await importOriginal<typeof import('../../sdk/src/index.ts')>()),
  ready: Promise.resolve(),
  isConfigured: () => true,
  ...sdk,
}));

const guest = { id: 'g', isGuest: true, username: null, status: 'guest', provider: 'anonymous' };
const alice = { id: 'a', isGuest: false, username: 'alice', status: 'active', provider: 'password' };
const used = () => new AuthFailure('Der Link ist ungültig, abgelaufen oder wurde schon verwendet.', { code: 'invalid_token' });

let address: { hash: string };
let root: FakeElement;
const tick = () => new Promise((r) => setTimeout(r));

async function mount(screen: Screen, hash: string): Promise<void> {
  address = installDom(hash);
  root = new FakeElement('main');
  screen.mount(root as unknown as HTMLElement, new URLSearchParams(hash.split('?')[1] ?? ''));
  await tick();
}
const formWith = (label: string) => root.all('form').find((f) => f.all('button').some((b) => b.textContent === label))!;

beforeEach(() => {
  vi.unstubAllGlobals();
  for (const fn of Object.values(sdk)) fn.mockReset();
  sdk.currentUser.mockReturnValue(null);
  sdk.onAuthChange.mockImplementation((cb: (u: unknown) => void) => (cb(sdk.currentUser()), () => {}));
});

describe('#/reset', async () => {
  const { resetScreen } = await import('../src/screens/reset.ts');
  const pw = { p: 'password1', p2: 'password1' };

  it('removes the token from the address bar at once and still works after an error', async () => {
    await mount(resetScreen, '#/reset?token=T');
    expect(address.hash).toBe('#/reset');
    sdk.confirmPasswordReset.mockRejectedValueOnce(new AuthFailure('Keine Verbindung zum Server.'));
    await formWith('Passwort speichern').submit(pw);
    expect(root.textContent).toContain('Keine Verbindung zum Server.');
    sdk.confirmPasswordReset.mockResolvedValueOnce({ username: 'alice' });
    await formWith('Passwort speichern').submit(pw);
    expect(sdk.confirmPasswordReset).toHaveBeenLastCalledWith('T', 'password1');
  });

  it.each([
    ['nobody', null, true],
    ['the same account', alice, true],
    ['a guest', guest, false],
    ['another account', { ...alice, id: 'b', username: 'bob' }, false],
  ])('signed in as %s: signs in with the new password = %s', async (_who, user, signsIn) => {
    sdk.currentUser.mockReturnValue(user);
    sdk.confirmPasswordReset.mockResolvedValue({ username: 'alice' });
    await mount(resetScreen, '#/reset?token=T');
    await formWith('Passwort speichern').submit(pw);
    expect(sdk.login).toHaveBeenCalledTimes(signsIn ? 1 : 0);
    if (!signsIn) {
      expect(root.textContent).toContain('Passwort geändert');
      expect(root.querySelector('h2')!.focused).toBe(true);
    }
  });
});

describe('#/verify-email', async () => {
  const { verifyScreen } = await import('../src/screens/verify.ts');
  const button = 'E-Mail-Adresse bestätigen';

  it('confirms only after a click', async () => {
    await mount(verifyScreen, '#/verify-email?token=T');
    expect(address.hash).toBe('#/verify-email');
    expect(sdk.verifyRecoveryEmail).not.toHaveBeenCalled();
    await formWith(button).submit();
    expect(sdk.verifyRecoveryEmail).toHaveBeenCalledWith('T');
    expect(root.textContent).toContain('Deine E-Mail-Adresse ist bestätigt.');
  });

  it('can be tried again after a network error', async () => {
    await mount(verifyScreen, '#/verify-email?token=T');
    sdk.verifyRecoveryEmail.mockRejectedValueOnce(new AuthFailure('Keine Verbindung zum Server.'));
    await formWith(button).submit();
    expect(root.textContent).toContain('Keine Verbindung zum Server.');
    await formWith(button).submit();
    expect(root.textContent).toContain('Deine E-Mail-Adresse ist bestätigt.');
  });

  it.each([
    [{ email: 'a***@x.de', verified: true, pendingEmail: null }, 'Bereits bestätigt'],
    [{ email: 'a***@x.de', verified: true, pendingEmail: 'b***@x.de' }, 'b***@x.de wartet noch auf Bestätigung'],
    [{ email: 'a***@x.de', verified: false, pendingEmail: null }, 'Nicht bestätigt'],
  ])('used link, status %o → %s', async (status, text) => {
    sdk.currentUser.mockReturnValue({ ...alice, status: 'unverified' });
    sdk.verifyRecoveryEmail.mockRejectedValue(used());
    sdk.getRecoveryEmailStatus.mockResolvedValue(status);
    await mount(verifyScreen, '#/verify-email?token=T');
    await formWith(button).submit();
    expect(root.textContent).toContain(text);
    expect(sdk.refreshUser).toHaveBeenCalledTimes(status.verified ? 1 : 0); // the link was opened elsewhere
  });
});

describe('#/login', async () => {
  const { loginScreen } = await import('../src/screens/login.ts');

  it('keeps the registration form until register() is done', async () => {
    let change = (_u: unknown) => {};
    sdk.onAuthChange.mockImplementation((cb: (u: unknown) => void) => ((change = cb), cb(guest), () => {}));
    sdk.currentUser.mockReturnValue(guest);
    await mount(loginScreen, '#/login?tab=register');
    sdk.register.mockImplementation(async () => {
      sdk.currentUser.mockReturnValue({ ...alice, status: 'unverified' });
      change(sdk.currentUser()); // signed in, email not stored yet
      await tick();
      expect(formWith('Konto erstellen')).toBeDefined();
    });
    await formWith('Konto erstellen').submit({ u: 'alice', email: 'a@x.de', p: 'password1', p2: 'password1' });
    expect(sdk.register).toHaveBeenCalledTimes(1);
    expect(root.textContent).not.toContain('Fehler');
    expect(address.hash).toBe('#/konto');
  });
});

describe('#/anmeldung', async () => {
  const { oauthReturnScreen } = await import('../src/screens/oauth.ts');

  it.each([
    [alice, 'Nicht abgeschlossen'],
    [guest, 'Nicht angemeldet'],
  ])('an error while signed in as %o is titled "%s"', async (user, title) => {
    sdk.currentUser.mockReturnValue(user);
    sdk.handleOAuthReturn.mockResolvedValue({ status: 'error', message: 'Abgebrochen.', returnTo: null });
    await mount(oauthReturnScreen, '#/anmeldung');
    expect(root.querySelector('h2')!.textContent).toBe(title);
  });
});

describe('#/konto', async () => {
  const { kontoScreen } = await import('../src/screens/konto.ts');

  it('shows a pending new address next to the confirmed one and resends its link', async () => {
    sdk.currentUser.mockReturnValue(alice);
    sdk.getRecoveryEmailStatus.mockResolvedValue({ email: 'a***@x.de', verified: true, pendingEmail: 'b***@x.de' });
    await mount(kontoScreen, '#/konto');
    expect(root.textContent).toMatch(/a\*\*\*@x\.de bestätigt .*b\*\*\*@x\.de +wartet auf Bestätigung/);
    await formWith('Link erneut senden').submit();
    expect(sdk.resendVerification).toHaveBeenCalledTimes(1);
  });

  it.each([[true], [false]])('password change, session still alive: %s', async (alive) => {
    sdk.currentUser.mockReturnValue(alice);
    sdk.getRecoveryEmailStatus.mockResolvedValue({ email: 'a***@x.de', verified: true, pendingEmail: null });
    await mount(kontoScreen, '#/konto');
    sdk.changePassword.mockImplementation(async () => void (alive || sdk.currentUser.mockReturnValue(null)));
    await formWith('Passwort ändern').submit({ old: 'x', p: 'password2', p2: 'password2' });
    const { takeFlash } = await import('../src/dom.ts');
    if (alive) {
      expect(root.textContent).toContain('Andere Geräte wurden abgemeldet.');
      expect(sdk.getRecoveryEmailStatus).toHaveBeenCalledTimes(2); // a pending new address is dropped: shown again
    } else expect(takeFlash()?.text).toContain('melde dich mit dem neuen Passwort wieder an');
  });
});
