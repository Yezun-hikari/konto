/**
 * Signing out here signs out of Pixelpet (same origin) as well. Its notifications (Web Push) belong to the account that
 * leaves, so this browser's push address is given up at once instead of the next time Pixelpet is opened. The player's
 * choice in Pixelpet stays: signed in again, it registers a new address. Never fails and never has to be waited for.
 */
export async function dropPixelpetPush(): Promise<void> {
  try {
    const reg = await navigator.serviceWorker?.getRegistration('/pixelpet/');
    // (without a service worker of its own the answer could be one of a wider scope)
    if (!reg || new URL(reg.scope).pathname !== '/pixelpet/') return;
    await (await reg.pushManager?.getSubscription())?.unsubscribe();
  } catch {
    /* not supported or refused: Pixelpet does it on its next start */
  }
}
