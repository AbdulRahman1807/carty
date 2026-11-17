import { data } from 'react-router';
import type { Route } from './+types/not-found';
import NotFound from '../pages/NotFound';
import { privatePageMeta } from '../lib/seo';
import { siteFromMatches } from '../lib/site';

/** Any address that isn't a page: a real 404 status, so search engines drop it. */
export function loader() {
    return data(null, { status: 404 });
}

export const meta: Route.MetaFunction = ({ matches }) => privatePageMeta(siteFromMatches(matches).storeName, 'Page not found');

export default function NotFoundRoute() {
    return <NotFound />;
}
