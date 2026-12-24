import { afterEach, describe, expect, it, vi } from 'vitest';
import { dropPixelpetPush } from '../src/pixelpet-push.ts';

const browser = (reg: unknown) => {
  const getRegistration = vi.fn(async () => reg);
  vi.stubGlobal('navigator', { serviceWorker: { getRegistration } });
  return getRegistration;
};
afterEach(() => vi.unstubAllGlobals());

describe('dropPixelpetPush', () => {
  it('ends the push subscription of Pixelpet', async () => {
    const unsubscribe = vi.fn(async () => true);
    const get = browser({ scope: 'https://yezun.de/pixelpet/', pushManager: { getSubscription: async () => ({ unsubscribe }) } });
    await dropPixelpetPush();
    expect(get).toHaveBeenCalledWith('/pixelpet/');
    expect(unsubscribe).toHaveBeenCalledOnce();
  });

  it('leaves the service worker of another site alone', async () => {
    const getSubscription = vi.fn();
    browser({ scope: 'https://yezun.de/', pushManager: { getSubscription } });
    await dropPixelpetPush();
    expect(getSubscription).not.toHaveBeenCalled();
  });

  it('never fails: nothing registered, no push, refused, no service workers', async () => {
    for (const reg of [
      undefined,
      { scope: 'https://yezun.de/pixelpet/' },
      { scope: 'https://yezun.de/pixelpet/', pushManager: { getSubscription: async () => null } },
      { scope: 'https://yezun.de/pixelpet/', pushManager: { getSubscription: () => Promise.reject(new Error('no')) } },
    ]) {
      browser(reg);
      await expect(dropPixelpetPush()).resolves.toBeUndefined();
    }
    vi.stubGlobal('navigator', {});
    await expect(dropPixelpetPush()).resolves.toBeUndefined();
  });
});
