import type { Config } from '@react-router/dev/config';

// React Router framework mode: storefront pages are rendered on the server (search engines and
// link previews get real HTML), then hydrate in the browser. See src/routes.ts.
export default {
    appDirectory: 'src',
    ssr: true,
    future: {
        // In development, Vite pre-bundles the dependencies of the client entry and every route
        // module at startup. Without it Vite finds them only as a page asks for them, rebuilds,
        // and the first page after a cold start never hydrates (504 "Outdated Optimize Dep").
        unstable_optimizeDeps: true,
    },
} satisfies Config;
