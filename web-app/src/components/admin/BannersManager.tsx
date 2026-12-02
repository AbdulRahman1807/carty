import { useCallback, useEffect, useState } from 'react';
import { ArrowDown, ArrowUp, ImageIcon, Pencil, Plus, Trash2 } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../ui/Button';
import Input from '../ui/Input';
import Modal from '../ui/Modal';
import ConfirmDialog from '../ui/ConfirmDialog';
import { adminContentApi, AdminBanner } from '../../api/content';
import { apiErrorMessage } from '../../utils/apiError';
import { thumbnailUrl } from '../../utils/images';
import { describeSchedule, fromLocalInput, STATUS_LABELS, toLocalInput } from '../../utils/schedule';

const ACCEPT = 'image/png,image/jpeg,image/webp,image/gif,image/avif';

function BannerForm({ banner, onSaved, onCancel }: { banner: AdminBanner | null; onSaved: () => void; onCancel: () => void }) {
    const [title, setTitle] = useState(banner?.title ?? '');
    const [subtitle, setSubtitle] = useState(banner?.subtitle ?? '');
    const [buttonLabel, setButtonLabel] = useState(banner?.button_label ?? '');
    const [linkUrl, setLinkUrl] = useState(banner?.link_url ?? '');
    const [startsAt, setStartsAt] = useState(toLocalInput(banner?.starts_at));
    const [endsAt, setEndsAt] = useState(toLocalInput(banner?.ends_at));
    const [isActive, setIsActive] = useState(banner?.is_active ?? true);
    const [image, setImage] = useState<File | null>(null);
    const [mobileImage, setMobileImage] = useState<File | null>(null);
    const [removeMobile, setRemoveMobile] = useState(false);
    const [saving, setSaving] = useState(false);

    const save = async (e: React.FormEvent) => {
        e.preventDefault();
        if (!banner && !image) {
            toast.error('Choose a banner image');
            return;
        }
        setSaving(true);
        try {
            await adminContentApi.saveBanner(banner?.id ?? null, {
                title: title.trim(),
                subtitle: subtitle.trim(),
                button_label: buttonLabel.trim(),
                link_url: linkUrl.trim(),
                starts_at: fromLocalInput(startsAt),
                ends_at: fromLocalInput(endsAt),
                is_active: isActive,
                image: image ?? undefined,
                mobile_image: mobileImage ?? undefined,
                remove_mobile_image: removeMobile && !mobileImage ? true : undefined,
            });
            toast.success(banner ? 'Banner saved' : 'Banner added');
            onSaved();
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't save the banner"));
        } finally {
            setSaving(false);
        }
    };

    return (
        <form onSubmit={save} className="space-y-4">
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
                <Input label="Heading" required value={title} onChange={(e) => setTitle(e.target.value)} maxLength={80} placeholder="The monsoon edit" />
                <Input label="Text (optional)" value={subtitle} onChange={(e) => setSubtitle(e.target.value)} maxLength={160} placeholder="Light layers for wet days" />
                <Input label="Button text (optional)" value={buttonLabel} onChange={(e) => setButtonLabel(e.target.value)} maxLength={30} placeholder="Shop the edit" />
                <Input label="Button link" value={linkUrl} onChange={(e) => setLinkUrl(e.target.value)} placeholder="/collections/monsoon or https://…" />
                <div className="space-y-1.5">
                    <label htmlFor="banner-image" className="block text-sm font-medium text-neutral-700">Image{banner ? ' (replace)' : ''}</label>
                    <input id="banner-image" type="file" accept={ACCEPT} onChange={(e) => setImage(e.target.files?.[0] ?? null)} className="block w-full text-sm" />
                    <p className="text-xs text-neutral-500">Wide, at least 640 px; 2400 × 900 works best.</p>
                </div>
                <div className="space-y-1.5">
                    <label htmlFor="banner-mobile" className="block text-sm font-medium text-neutral-700">Phone image (optional)</label>
                    <input id="banner-mobile" type="file" accept={ACCEPT} onChange={(e) => { setMobileImage(e.target.files?.[0] ?? null); setRemoveMobile(false); }} className="block w-full text-sm" />
                    {banner?.mobile_image && !mobileImage ? (
                        <label className="flex items-center gap-2 text-xs text-neutral-600">
                            <input type="checkbox" checked={removeMobile} onChange={(e) => setRemoveMobile(e.target.checked)} />
                            Remove the phone image
                        </label>
                    ) : (
                        <p className="text-xs text-neutral-500">Portrait, used on small screens; 1080 × 1350 works best.</p>
                    )}
                </div>
                <Input label="Starts (optional)" type="datetime-local" value={startsAt} onChange={(e) => setStartsAt(e.target.value)} />
                <Input label="Ends (optional)" type="datetime-local" value={endsAt} onChange={(e) => setEndsAt(e.target.value)} />
            </div>
            <p className="text-xs text-neutral-500">Times are in your local time zone.</p>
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

/** Homepage hero banners: shown in this order while live; several rotate. */
export default function BannersManager() {
    const [banners, setBanners] = useState<AdminBanner[]>([]);
    const [loading, setLoading] = useState(true);
    const [editing, setEditing] = useState<AdminBanner | 'new' | null>(null);
    const [deleting, setDeleting] = useState<AdminBanner | null>(null);
    const [busy, setBusy] = useState(false);

    const load = useCallback(async () => {
        try {
            setBanners(await adminContentApi.listBanners());
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't load banners"));
        } finally {
            setLoading(false);
        }
    }, []);

    useEffect(() => {
        load();
    }, [load]);

    const move = async (index: number, step: number) => {
        const ids = banners.map((b) => b.id);
        const [id] = ids.splice(index, 1);
        ids.splice(index + step, 0, id);
        setBusy(true);
        try {
            setBanners(await adminContentApi.reorderBanners(ids));
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't reorder the banners"));
        } finally {
            setBusy(false);
        }
    };

    const confirmDelete = async () => {
        if (!deleting) return;
        setBusy(true);
        try {
            await adminContentApi.deleteBanner(deleting.id);
            toast.success('Banner removed');
            setDeleting(null);
            load();
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't remove the banner"));
        } finally {
            setBusy(false);
        }
    };

    return (
        <div className="bg-white rounded-2xl shadow-sm border border-neutral-200/80 overflow-hidden">
            <div className="p-6 sm:px-8 border-b border-neutral-100 flex flex-col sm:flex-row sm:items-center justify-between gap-3">
                <div>
                    <h2 className="text-lg font-bold text-neutral-900 flex items-center gap-2"><ImageIcon className="w-5 h-5 text-primary-600" /> Banners</h2>
                    <p className="text-sm text-neutral-500 mt-1">Large images at the top of the homepage, in this order. Live banners rotate; with none, shoppers see a plain welcome.</p>
                </div>
                <Button onClick={() => setEditing('new')} leftIcon={<Plus className="w-4 h-4" />}>Add banner</Button>
            </div>
            {loading ? (
                <p className="p-6 sm:px-8 text-sm text-neutral-500">Loading…</p>
            ) : banners.length === 0 ? (
                <p className="p-6 sm:px-8 text-sm text-neutral-500">No banners yet.</p>
            ) : (
                <ul className="divide-y divide-neutral-100">
                    {banners.map((banner, index) => {
                        const status = STATUS_LABELS[banner.status];
                        const thumb = thumbnailUrl(banner.image);
                        return (
                            <li key={banner.id} className="p-4 sm:px-8 flex items-center gap-4">
                                <div className="w-28 h-14 shrink-0 rounded-lg bg-neutral-100 overflow-hidden">
                                    {thumb && <img src={thumb} alt="" loading="lazy" className="w-full h-full object-cover" />}
                                </div>
                                <div className="min-w-0 flex-1">
                                    <p className="text-sm font-semibold text-neutral-900 truncate">{banner.title}</p>
                                    <p className="text-xs text-neutral-500 mt-1 flex flex-wrap items-center gap-2">
                                        <span className={`px-2 py-0.5 rounded-full font-semibold ${status.className}`}>{status.label}</span>
                                        <span>{describeSchedule(banner.starts_at, banner.ends_at)}</span>
                                        {banner.mobile_image && <span>· Phone image</span>}
                                    </p>
                                </div>
                                <div className="flex gap-1 shrink-0">
                                    <button type="button" disabled={busy || index === 0} onClick={() => move(index, -1)} className="p-2 rounded-lg hover:bg-neutral-100 disabled:opacity-30" aria-label={`Move ${banner.title} up`}><ArrowUp className="w-4 h-4" /></button>
                                    <button type="button" disabled={busy || index === banners.length - 1} onClick={() => move(index, 1)} className="p-2 rounded-lg hover:bg-neutral-100 disabled:opacity-30" aria-label={`Move ${banner.title} down`}><ArrowDown className="w-4 h-4" /></button>
                                    <button type="button" onClick={() => setEditing(banner)} className="p-2 rounded-lg hover:bg-primary-50" aria-label={`Edit ${banner.title}`}><Pencil className="w-4 h-4 text-primary-600" /></button>
                                    <button type="button" onClick={() => setDeleting(banner)} className="p-2 rounded-lg hover:bg-red-50" aria-label={`Remove ${banner.title}`}><Trash2 className="w-4 h-4 text-red-600" /></button>
                                </div>
                            </li>
                        );
                    })}
                </ul>
            )}

            <Modal isOpen={editing !== null} onClose={() => setEditing(null)} title={editing === 'new' ? 'Add banner' : 'Edit banner'} size="lg">
                {editing !== null && <BannerForm banner={editing === 'new' ? null : editing} onCancel={() => setEditing(null)} onSaved={() => { setEditing(null); load(); }} />}
            </Modal>
            <ConfirmDialog isOpen={!!deleting} onClose={() => setDeleting(null)} onConfirm={confirmDelete} isLoading={busy} variant="danger"
                title="Remove banner?" message={`“${deleting?.title}” will be removed from the homepage.`} confirmText="Remove" />
        </div>
    );
}
