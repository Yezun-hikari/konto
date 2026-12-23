import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: { include: ['sdk/test/**/*.test.ts', 'app/test/**/*.test.ts', 'supabase/functions/_shared/**/*.test.ts'], environment: 'node' },
});
