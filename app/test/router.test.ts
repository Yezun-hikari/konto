import { beforeEach, describe, expect, it, vi } from 'vitest';
import { FakeElement, installDom } from './fake-dom.ts';

/** Router with the screens login, verify-email and bestaetigen; the guard blocks login while `state.blocked`. */
async function setup(hash: string) {
  vi.resetModules();
  const address = installDom(hash);
  const router = await import('../src/router.ts');
  const state = { blocked: false };
  const mounted: string[] = [];
  for (const id of ['konto', 'login', 'verify-email', 'bestaetigen']) {
    router.registerScreen(id, {
      title: id,
      mount(_root, params) {
        mounted.push(params.get('token') ? `${id} with token` : id);
        if (id === 'verify-email') router.scrubParams(id);
      },
    });
  }
  router.setGuard((id) => (state.blocked && id !== 'verify-email' ? 'bestaetigen' : null));
  router.startRouter(new FakeElement('main') as unknown as HTMLElement);
  return { router, state, mounted, address };
}

beforeEach(() => vi.unstubAllGlobals());

describe('refreshRoute', () => {
  it('leaves a screen alone that the guard does not replace (verify-email has already removed its token)', async () => {
    const { router, state, mounted, address } = await setup('#/verify-email?token=T');
    expect(address.hash).toBe('#/verify-email');
    state.blocked = true; // the stored session has been loaded: unverified account
    router.refreshRoute();
    state.blocked = false; // confirmed
    router.refreshRoute();
    expect(mounted).toEqual(['verify-email with token']);
  });

  it('switches when the guard decides otherwise', async () => {
    const { router, state, mounted } = await setup('#/login');
    state.blocked = true;
    router.refreshRoute();
    router.refreshRoute();
    state.blocked = false;
    router.refreshRoute();
    expect(mounted).toEqual(['login', 'bestaetigen', 'login']);
  });

  it('waits while a task holds the route, also after a failure', async () => {
    const { router, state, mounted } = await setup('#/login');
    const task = router.holdRoute(async () => {
      state.blocked = true;
      router.refreshRoute();
      expect(mounted).toEqual(['login']);
      throw new Error('x');
    });
    await expect(task).rejects.toThrow('x');
    router.refreshRoute();
    expect(mounted).toEqual(['login', 'bestaetigen']);
  });
});
