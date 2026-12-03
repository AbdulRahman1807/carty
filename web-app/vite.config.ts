import { defineConfig } from 'vite';
import { reactRouter } from '@react-router/dev/vite';

// In docker compose the API is the `backend` service, not this container's localhost.
const apiTarget = process.env.VITE_PROXY_TARGET || 'http://127.0.0.1:3000';

export default defineConfig({
  plugins: [reactRouter()],
  server: {
    // The same paths nginx forwards to Rails in production.
    proxy: {
      '/api': { target: apiTarget, changeOrigin: true },
      '/rails': { target: apiTarget, changeOrigin: true },
      '/sitemap.xml': { target: apiTarget, changeOrigin: true },
      '/robots.txt': { target: apiTarget, changeOrigin: true },
    },
  },
  optimizeDeps: {
    exclude: ['lucide-react'],
    // Loaded only on some pages (admin drag-and-drop, the product photo viewer, the sanitizer for
    // product descriptions), so Vite wouldn't
    // see them at startup: it would bundle them on first use and reload its dependencies
    // mid-session, leaving two copies of React in the page ("Invalid hook call"). Development
    // only; production bundles everything up front.
    include: [
      '@dnd-kit/core',
      '@dnd-kit/sortable',
      '@dnd-kit/utilities',
      'isomorphic-dompurify',
      'yet-another-react-lightbox',
      'yet-another-react-lightbox/plugins/zoom',
    ],
  },
});
