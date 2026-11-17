import type { Config } from '@react-router/dev/config';

// React Router framework mode: storefront pages are rendered on the server (search engines and
// link previews get real HTML), then hydrate in the browser. See src/routes.ts.
export default {
    appDirectory: 'src',
    ssr: true,
} satisfies Config;
