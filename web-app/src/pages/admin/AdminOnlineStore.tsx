import { useSearchParams } from 'react-router';
import { ExternalLink, FileText, ImageIcon, LayoutTemplate, Megaphone } from 'lucide-react';
import HomepageEditor from '../../components/admin/HomepageEditor';
import BannersManager from '../../components/admin/BannersManager';
import AnnouncementsManager from '../../components/admin/AnnouncementsManager';
import StorePagesEditor from '../../components/admin/StorePagesEditor';

type Tab = 'homepage' | 'banners' | 'announcements' | 'pages';
const TABS: { id: Tab; label: string; icon: typeof LayoutTemplate }[] = [
    { id: 'homepage', label: 'Homepage', icon: LayoutTemplate },
    { id: 'banners', label: 'Banners', icon: ImageIcon },
    { id: 'announcements', label: 'Announcement bar', icon: Megaphone },
    { id: 'pages', label: 'About and FAQ', icon: FileText },
];

/** What shoppers see on the storefront (owners and staff). Changes are in the activity log. */
export default function AdminOnlineStore() {
    const [searchParams, setSearchParams] = useSearchParams();
    const requested = searchParams.get('tab') as Tab | null;
    const active: Tab = requested && TABS.some((t) => t.id === requested) ? requested : 'homepage';

    return (
        <div className="space-y-6">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
                <div>
                    <h1 className="text-3xl font-display font-bold text-neutral-900 tracking-tight">Online store</h1>
                    <p className="text-sm text-neutral-500 mt-1">The homepage, its banners, the announcement bar and your About and FAQ pages.</p>
                </div>
                <a href="/" target="_blank" rel="noreferrer" className="inline-flex items-center gap-2 text-sm font-semibold text-primary-700 hover:text-primary-800">
                    View store <ExternalLink className="w-4 h-4" />
                </a>
            </div>

            <div role="tablist" className="flex overflow-x-auto border-b border-neutral-200 gap-2 pb-px">
                {TABS.map((tab) => {
                    const Icon = tab.icon;
                    const selected = active === tab.id;
                    return (
                        <button key={tab.id} type="button" role="tab" aria-selected={selected}
                            onClick={() => setSearchParams(tab.id === 'homepage' ? {} : { tab: tab.id }, { replace: true })}
                            className={`flex items-center gap-2 px-4 py-2.5 text-sm font-medium border-b-2 -mb-px whitespace-nowrap ${selected ? 'border-primary-600 text-primary-700' : 'border-transparent text-neutral-500 hover:text-neutral-800'}`}>
                            <Icon className="w-4 h-4" /> {tab.label}
                        </button>
                    );
                })}
            </div>

            {active === 'homepage' && <HomepageEditor />}
            {active === 'banners' && <BannersManager />}
            {active === 'announcements' && <AnnouncementsManager />}
            {active === 'pages' && <StorePagesEditor />}
        </div>
    );
}
