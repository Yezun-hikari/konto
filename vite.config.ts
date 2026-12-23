import { fileURLToPath } from 'node:url';
import { defineConfig, loadEnv, type Plugin } from 'vite';
import { addCsp } from './app/csp.ts';

const here = (p: string) => fileURLToPath(new URL(p, import.meta.url));
const envDir = here('./'); // .env / .env.local in the repo root, not in app/

/** Only in the build: the dev server needs inline styles, inline scripts and its own websocket. */
const csp = (supabaseUrl: string | undefined): Plugin => ({
  name: 'konto-csp',
  apply: 'build',
  transformIndexHtml: { order: 'post', handler: (html) => addCsp(html, supabaseUrl) },
});

// Account page: source in app/, served by GitHub Pages under https://yezun.de/konto/
export default defineConfig(({ mode }) => ({
  root: here('./app'),
  base: '/konto/',
  envDir,
  build: { outDir: here('./dist'), emptyOutDir: true },
  plugins: [csp(loadEnv(mode, envDir).VITE_SUPABASE_URL)],
}));
