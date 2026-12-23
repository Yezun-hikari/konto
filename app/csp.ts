// Content-Security-Policy of the built page as <meta> (GitHub Pages cannot send headers). Used by vite.config.ts.

const sha256 = async (text: string): Promise<string> =>
  btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)))));

/**
 * Returns `html` with the policy right after the charset. Inline scripts of the page are allowed by hash, network
 * access only to the Supabase project (HTTP and Realtime websocket).
 */
export async function addCsp(html: string, supabaseUrl: string | undefined): Promise<string> {
  const inline = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map((m) => m[1]);
  const hashes = await Promise.all(inline.map(async (code) => `'sha256-${await sha256(code)}'`));
  const origin = supabaseUrl ? new URL(supabaseUrl).origin : null;
  const policy = [
    "default-src 'none'",
    ['script-src', "'self'", ...hashes].join(' '),
    "style-src 'self'",
    "font-src 'self'",
    "img-src 'self'",
    `connect-src ${origin ? `${origin} ${origin.replace(/^http/, 'ws')}` : "'none'"}`,
    "base-uri 'none'",
    "form-action 'none'", // forms are handled in JS; a native submit would put passwords into the URL
  ].join('; ');
  const charset = '<meta charset="UTF-8" />';
  if (!html.includes(charset)) throw new Error('csp: <meta charset> not found in index.html');
  return html.replace(charset, () => `${charset}\n    <meta http-equiv="Content-Security-Policy" content="${policy}" />`);
}
