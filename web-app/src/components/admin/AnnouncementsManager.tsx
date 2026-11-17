import { useCallback, useEffect, useState } from 'react';
import { Megaphone, Pencil, Plus, Trash2 } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../ui/Button';
import Input from '../ui/Input';
import Modal from '../ui/Modal';
import ConfirmDialog from '../ui/ConfirmDialog';
import { adminContentApi, AdminAnnouncement } from '../../api/content';
import { apiErrorMessage } from '../../utils/apiError';
import { describeSchedule, fromLocalInput, STATUS_LABELS, toLocalInput } from '../../utils/schedule';

function AnnouncementForm({ announcement, onSaved, onCancel }: { announcement: AdminAnnouncement | null; onSaved: () => void; onCancel: () => void }) {
    const [message, setMessage] = useState(announcement?.message ?? '');
    const [linkLabel, setLinkLabel] = useState(announcement?.link_label ?? '');
    const [linkUrl, setLinkUrl] = useState(announcement?.link_url ?? '');
    const [startsAt, setStartsAt] = useState(toLocalInput(announcement?.starts_at));
    const [endsAt, setEndsAt] = useState(toLocalInput(announcement?.ends_at));
    const [isActive, setIsActive] = useState(announcement?.is_active ?? true);
    const [saving, setSaving] = useState(false);

    const save = async (e: React.FormEvent) => {
        e.preventDefault();
        setSaving(true);
        try {
            await adminContentApi.saveAnnouncement(announcement?.id ?? null, {
                message: message.trim(),
                link_label: linkLabel.trim(),
                link_url: linkUrl.trim(),
                starts_at: fromLocalInput(startsAt),
                ends_at: fromLocalInput(endsAt),
                is_active: isActive,
            });
            toast.success(announcement ? 'Announcement saved' : 'Announcement added');
            onSaved();
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't save the announcement"));
        } finally {
            setSaving(false);
        }
    };

    return (
        <form onSubmit={save} className="space-y-4">
            <Input label="Message" required value={message} onChange={(e) => setMessage(e.target.value)} maxLength={160} placeholder="Free shipping on orders over ₹999" />
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
                <Input label="Link text (optional)" value={linkLabel} onChange={(e) => setLinkLabel(e.target.value)} maxLength={30} placeholder="Shop now" />
                <Input label="Link (optional)" value={linkUrl} onChange={(e) => setLinkUrl(e.target.value)} placeholder="/collections/sale or https://…" />
                <Input label="Starts (optional)" type="datetime-local" value={startsAt} onChange={(e) => setStartsAt(e.target.value)} />
                <Input label="Ends (optional)" type="datetime-local" value={endsAt} onChange={(e) => setEndsAt(e.target.value)} />
            </div>
            <p className="text-xs text-neutral-500">Times are in your local time zone. Leave both empty to show it until you switch it off.</p>
            <label className="flex items-center gap-2 text-sm text-neutral-800">
                <input type="checkbox" checked={isActive} onChange={(e) => setIsActive(e.target.checked)} />
                Switched on
            </label>
            <div className="flex justify-end gap-3 pt-2 border-t border-neutral-100">
                <Button variant="outline" type="button" onClick={onCancel} disabled={saving}>Cancel</Button>
                <Button type="submit" isLoading={saving} disabled={saving}>Save</Button>
            </div>
        </form>
    );
}

/**
 * The announcement bar above the store header. Several can be scheduled; the storefront shows
 * one at a time (a scheduled one wins over an always-on one).
 */
export default function AnnouncementsManager() {
    const [announcements, setAnnouncements] = useState<AdminAnnouncement[]>([]);
    const [currentId, setCurrentId] = useState<number | null>(null);
    const [loading, setLoading] = useState(true);
    const [editing, setEditing] = useState<AdminAnnouncement | 'new' | null>(null);
    const [deleting, setDeleting] = useState<AdminAnnouncement | null>(null);
    const [busy, setBusy] = useState(false);

    const load = useCallback(async () => {
        try {
            const result = await adminContentApi.listAnnouncements();
            setAnnouncements(result.data);
            setCurrentId(result.current_id);
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't load announcements"));
        } finally {
            setLoading(false);
        }
    }, []);

    useEffect(() => {
        load();
    }, [load]);

    const confirmDelete = async () => {
        if (!deleting) return;
        setBusy(true);
        try {
            await adminContentApi.deleteAnnouncement(deleting.id);
            toast.success('Announcement removed');
            setDeleting(null);
            load();
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't remove the announcement"));
        } finally {
            setBusy(false);
        }
    };

    return (
        <div className="bg-white rounded-2xl shadow-sm border border-neutral-200/80 overflow-hidden">
            <div className="p-6 sm:px-8 border-b border-neutral-100 flex flex-col sm:flex-row sm:items-center justify-between gap-3">
                <div>
                    <h2 className="text-lg font-bold text-neutral-900 flex items-center gap-2"><Megaphone className="w-5 h-5 text-primary-600" /> Announcement bar</h2>
                    <p className="text-sm text-neutral-500 mt-1">A short message above the header on every page. A scheduled one (like a sale) wins over an always-on one.</p>
                </div>
                <Button onClick={() => setEditing('new')} leftIcon={<Plus className="w-4 h-4" />}>Add announcement</Button>
            </div>
            {loading ? (
                <p className="p-6 sm:px-8 text-sm text-neutral-500">Loading…</p>
            ) : announcements.length === 0 ? (
                <p className="p-6 sm:px-8 text-sm text-neutral-500">No announcements. The bar is hidden.</p>
            ) : (
                <ul className="divide-y divide-neutral-100">
                    {announcements.map((a) => {
                        const status = STATUS_LABELS[a.status];
                        return (
                            <li key={a.id} className="p-4 sm:px-8 flex flex-col sm:flex-row sm:items-center gap-3 justify-between">
                                <div className="min-w-0">
                                    <p className="text-sm font-medium text-neutral-900">
                                        {a.message}
                                        {a.link_label && <span className="ml-2 text-primary-700 underline">{a.link_label}</span>}
                                    </p>
                                    <p className="text-xs text-neutral-500 mt-1 flex flex-wrap items-center gap-2">
                                        <span className={`px-2 py-0.5 rounded-full font-semibold ${status.className}`}>{status.label}</span>
                                        {a.id === currentId && <span className="px-2 py-0.5 rounded-full font-semibold bg-primary-50 text-primary-700">Showing now</span>}
                                        <span>{describeSchedule(a.starts_at, a.ends_at)}</span>
                                    </p>
                                </div>
                                <div className="flex gap-1 shrink-0">
                                    <button type="button" onClick={() => setEditing(a)} className="p-2 rounded-lg hover:bg-primary-50" aria-label={`Edit “${a.message}”`}><Pencil className="w-4 h-4 text-primary-600" /></button>
                                    <button type="button" onClick={() => setDeleting(a)} className="p-2 rounded-lg hover:bg-red-50" aria-label={`Remove “${a.message}”`}><Trash2 className="w-4 h-4 text-red-600" /></button>
                                </div>
                            </li>
                        );
                    })}
                </ul>
            )}

            <Modal isOpen={editing !== null} onClose={() => setEditing(null)} title={editing === 'new' ? 'Add announcement' : 'Edit announcement'} size="lg">
                {editing !== null && (
                    <AnnouncementForm announcement={editing === 'new' ? null : editing} onCancel={() => setEditing(null)} onSaved={() => { setEditing(null); load(); }} />
                )}
            </Modal>
            <ConfirmDialog isOpen={!!deleting} onClose={() => setDeleting(null)} onConfirm={confirmDelete} isLoading={busy} variant="danger"
                title="Remove announcement?" message={`“${deleting?.message}” will no longer show.`} confirmText="Remove" />
        </div>
    );
}
