/**
 * Start and end times for banners and announcements. The admin types them in their own local
 * time (<input type="datetime-local">); the API stores and returns UTC ISO timestamps.
 */

/** "2026-11-20T10:00:00Z" → "2026-11-20T15:30" in the browser's time zone, for the input. */
export const toLocalInput = (iso: string | null | undefined): string => {
    if (!iso) return '';
    const date = new Date(iso);
    if (Number.isNaN(date.getTime())) return '';
    const local = new Date(date.getTime() - date.getTimezoneOffset() * 60_000);
    return local.toISOString().slice(0, 16);
};

/** The input's local time → an ISO timestamp, or null when empty. */
export const fromLocalInput = (value: string): string | null => {
    if (!value) return null;
    const date = new Date(value);
    return Number.isNaN(date.getTime()) ? null : date.toISOString();
};

const formatWhen = (iso: string) =>
    new Date(iso).toLocaleString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit' });

/** "From 20 Nov 2026, 10:00 am until 25 Nov 2026, 11:59 pm", "Always on", … */
export const describeSchedule = (startsAt: string | null, endsAt: string | null): string => {
    if (startsAt && endsAt) return `${formatWhen(startsAt)} – ${formatWhen(endsAt)}`;
    if (startsAt) return `From ${formatWhen(startsAt)}`;
    if (endsAt) return `Until ${formatWhen(endsAt)}`;
    return 'Always on';
};

export const STATUS_LABELS: Record<'live' | 'scheduled' | 'ended' | 'off', { label: string; className: string }> = {
    live: { label: 'Live', className: 'bg-emerald-50 text-emerald-700' },
    scheduled: { label: 'Scheduled', className: 'bg-sky-50 text-sky-700' },
    ended: { label: 'Ended', className: 'bg-neutral-100 text-neutral-500' },
    off: { label: 'Off', className: 'bg-neutral-100 text-neutral-500' },
};
