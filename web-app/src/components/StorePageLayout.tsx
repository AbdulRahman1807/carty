import { Link } from 'react-router';
import { ArrowLeft } from 'lucide-react';
import { ROUTES } from '../config/routes.constants';

/** The frame for the store's own pages (About, FAQ): a heading and the text, in the style of the policy pages. */
export default function StorePageLayout({ title, children }: { title: string; children: React.ReactNode }) {
    return (
        <div className="min-h-screen bg-neutral-50 py-12 px-4 sm:px-6 lg:px-8">
            <div className="max-w-3xl mx-auto">
                <Link to={ROUTES.HOME} className="mb-6 inline-flex items-center gap-2 text-sm font-medium text-neutral-600 hover:text-primary-600 transition-colors">
                    <ArrowLeft className="w-4 h-4" /> Back to Store
                </Link>
                <div className="rounded-3xl border border-neutral-200/80 bg-white p-8 shadow-sm sm:p-10">
                    <h1 className="mb-6 text-3xl font-extrabold tracking-tight text-neutral-900 sm:text-4xl">{title}</h1>
                    {children}
                </div>
            </div>
        </div>
    );
}
