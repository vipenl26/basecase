import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

export default defineConfig({
  plugins: [react()],
  // Public path the app is served from. "/" by default; the GitHub Pages workflow sets
  // BASE_PATH=/<repo>/ because Pages serves project sites from a sub-path.
  base: process.env.BASE_PATH || '/',
  server: { port: 5180, strictPort: false },
});
