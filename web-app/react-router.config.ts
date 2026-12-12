import type { Config } from '@react-router/dev/config';

// React Router framework mode: storefront pages are rendered on the server (search engines and
// link previews get real HTML), then hydrate in the browser. See src/routes.ts.
export default {
    appDirectory: 'src',
    ssr: true,
    // React Router 8's behaviour, turned on ahead of the upgrade.
    future: {
        v8_middleware: true,
        v8_splitRouteModules: true,
        v8_viteEnvironmentApi: true,
        v8_passThroughRequests: true,
        v8_trailingSlashAwareDataRequests: true,
    },
} satisfies Config;
