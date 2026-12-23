import { expect, it } from 'vitest';
import { addCsp } from '../csp.ts';

const page = '<head>\n<meta charset="UTF-8" /><script>alert(1)</script><script type="module" src="/a.js"></script></head>';

it('allows only the configured Supabase project and the inline script by hash', async () => {
  const csp = (await addCsp(page, 'https://p.supabase.co/')).match(/Content-Security-Policy" content="([^"]*)"/)![1];
  expect(csp).toContain('connect-src https://p.supabase.co wss://p.supabase.co;');
  expect(csp).toContain("script-src 'self' 'sha256-bhHHL3z2vDgxUt0W3dWQOrprscmda2Y5pLsLg4GF+pI=';");
  expect(csp).not.toContain('unsafe');
  expect(await addCsp(page, undefined)).toContain("connect-src 'none'");
});
it('fails when the policy cannot be inserted', async () => {
  await expect(addCsp('<head></head>', undefined)).rejects.toThrow('charset');
});
