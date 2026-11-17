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
  },
});
