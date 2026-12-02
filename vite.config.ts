import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
export default defineConfig({
  plugins: [react(), {
    name: 'webkit-local-classic-script',
    transformIndexHtml: { order: 'post', handler: html => html.replace('type="module" crossorigin', 'defer').replaceAll(' crossorigin', '') },
  }],
  base: './',
  build: { outDir: 'dist/web', emptyOutDir: true, rollupOptions: { output: { format: 'iife', inlineDynamicImports: true } } },
});
