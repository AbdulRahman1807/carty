import { data, useLoaderData } from 'react-router';
import type { Route } from './+types/about';
import type { PublicStorePages } from '../lib/storePages';
import { apiGet } from '../lib/api.server';
import { pageMeta, plainText } from '../lib/seo';
import { siteFromMatches } from '../lib/site';
import StorePageLayout from '../components/StorePageLayout';

/** /about: the store's own About page; there is none until the team writes it. */
export async function loader({ request }: Route.LoaderArgs) {
    const pages = await apiGet<PublicStorePages>(request, '/store_pages');
    if (!pages.about) throw data('Not found', { status: 404 });
    return { about: pages.about };
}

export const meta: Route.MetaFunction = ({ data: loaderData, matches }) => {
    const site = siteFromMatches(matches);
    return pageMeta(site, { title: 'About us', description: plainText(loaderData?.about), path: '/about' });
};

export { default as ErrorBoundary } from '../components/RouteErrorBoundary';

export default function AboutRoute() {
    const { about } = useLoaderData<typeof loader>();
    return (
        <StorePageLayout title="About us">
            <p className="whitespace-pre-line text-neutral-700 leading-relaxed">{about}</p>
        </StorePageLayout>
    );
}
