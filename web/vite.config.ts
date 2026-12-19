import { defineConfig, loadEnv } from 'vite';
import react from '@vitejs/plugin-react';

// Puts the configured API origin into the CSP connect-src (see index.html).
export default defineConfig(({ mode }) => {
  const api = loadEnv(mode, process.cwd(), 'VITE_').VITE_API_URL || 'http://localhost:3200';
  const origin = new URL(api).origin;
  return {
    plugins: [react(), { name: 'csp-api-origin', transformIndexHtml: (h: string) => h.replace('%API_ORIGIN%', origin) }],
  };
});
