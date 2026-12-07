import { data, useLoaderData } from 'react-router';
import type { Route } from './+types/faq';
import type { PublicStorePages } from '../lib/storePages';
import { apiGet } from '../lib/api.server';
import { pageMeta } from '../lib/seo';
import { siteFromMatches } from '../lib/site';
import StorePageLayout from '../components/StorePageLayout';

/** /faq: the store's own questions and answers; there is no page until the team writes some. */
export async function loader({ request }: Route.LoaderArgs) {
    const pages = await apiGet<PublicStorePages>(request, '/store_pages');
    if (pages.faq.length === 0) throw data('Not found', { status: 404 });
    return { faq: pages.faq };
}

export const meta: Route.MetaFunction = ({ matches }) => {
    const site = siteFromMatches(matches);
    return pageMeta(site, { title: 'Frequently asked questions', description: `Answers to common questions about shopping at ${site.storeName}.`, path: '/faq' });
};

export { default as ErrorBoundary } from '../components/RouteErrorBoundary';

export default function FaqRoute() {
    const { faq } = useLoaderData<typeof loader>();
    return (
        <StorePageLayout title="Frequently asked questions">
            <div className="divide-y divide-neutral-200">
                {faq.map((entry) => (
                    <details key={entry.question} className="group py-4">
                        <summary className="cursor-pointer list-none text-base font-semibold text-neutral-900 group-open:text-primary-700">{entry.question}</summary>
                        <p className="mt-2 whitespace-pre-line text-neutral-700 leading-relaxed">{entry.answer}</p>
                    </details>
                ))}
            </div>
        </StorePageLayout>
    );
}
