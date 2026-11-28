import { resolve } from 'node:path';
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

// Deux points d'entrée : le site vitrine (/) et l'application (/app/)
export default defineConfig({
  plugins: [react()],
  build: {
    sourcemap: false,
    target: 'es2020',
    rollupOptions: {
      input: {
        site: resolve(__dirname, 'index.html'),
        app: resolve(__dirname, 'app/index.html'),
        merci: resolve(__dirname, 'merci.html'),
        mentions: resolve(__dirname, 'mentions.html'),
      },
    },
  },
});
