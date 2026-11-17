import { useEffect, useState } from 'react';
import { X } from 'lucide-react';
import { useStorefront } from '../contexts/StorefrontContext';
import StoreLink from './ui/StoreLink';

const DISMISSED_KEY = 'carty_dismissed_announcement';

const readDismissed = (): string | null => {
    try {
        return sessionStorage.getItem(DISMISSED_KEY);
    } catch {
        return null;
    }
};

/**
 * The store's current announcement (Admin › Online store › Announcements), above the header on
 * every page. Closing it hides that message for the rest of the visit; a new one shows again.
 */
export default function AnnouncementBar() {
    const { config } = useStorefront();
    const announcement = config?.announcement;
    // Read after mount (session storage is browser-only), so server and first client render agree.
    const [dismissed, setDismissed] = useState<string | null>(null);
    useEffect(() => setDismissed(readDismissed()), []);

    if (!announcement) return null;
    // Keyed by id and text, so editing the message shows it again.
    const key = `${announcement.id}:${announcement.message}`;
    if (dismissed === key) return null;

    const dismiss = () => {
        setDismissed(key);
        try {
            sessionStorage.setItem(DISMISSED_KEY, key);
        } catch {
            // Storage unavailable: it stays hidden until the page reloads.
        }
    };

    return (
        <div className="relative bg-neutral-900 text-white text-sm" role="region" aria-label="Announcement">
            <div className="max-w-[1400px] mx-auto px-10 py-2 text-center">
                <span>{announcement.message}</span>
                {announcement.link_url && (
                    <StoreLink href={announcement.link_url} className="ml-2 font-semibold underline underline-offset-2 hover:text-primary-200">
                        {announcement.link_label || 'Learn more'}
                    </StoreLink>
                )}
            </div>
            <button
                type="button"
                onClick={dismiss}
                className="absolute right-2 top-1/2 -translate-y-1/2 p-1.5 rounded hover:bg-white/10"
                aria-label="Close announcement"
            >
                <X className="w-4 h-4" />
            </button>
        </div>
    );
}
