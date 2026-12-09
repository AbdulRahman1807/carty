import { useEffect, useState } from 'react';
import { ArrowDown, ArrowUp, Eye, EyeOff, LayoutTemplate, Plus, Trash2 } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../ui/Button';
import Input from '../ui/Input';
import { useNumberDraft } from '../../hooks/useNumberDraft';
import { adminContentApi, AdminHomepage, FeatureItem, HomepageSectionKind, HomepageSectionSettings } from '../../api/content';
import { apiErrorMessage } from '../../utils/apiError';

interface DraftSection {
    key: string;
    kind: HomepageSectionKind;
    title: string;
    subtitle: string;
    settings: HomepageSectionSettings;
    is_active: boolean;
}

const ICON_LABELS: Record<string, string> = {
    truck: 'Delivery',
    shield: 'Secure',
    rotate: 'Returns',
    headset: 'Support',
    sparkles: 'Quality',
    badge: 'Verified',
    gift: 'Gift',
    leaf: 'Sustainable',
};

let nextKey = 0;
const newKey = () => `s${(nextKey += 1)}`;

const blankSection = (kind: HomepageSectionKind, labels: Record<HomepageSectionKind, string>): DraftSection => ({
    key: newKey(),
    kind,
    title: kind === 'features' ? '' : labels[kind],
    subtitle: '',
    settings:
        kind === 'features' ? { items: [{ icon: 'truck', title: '', text: '' }] }
            : kind === 'collection' || kind === 'new_arrivals' ? { limit: 8 }
                : {},
    is_active: true,
});

function SectionFields({ section, homepage, onChange }: {
    section: DraftSection;
    homepage: AdminHomepage;
    onChange: (patch: Partial<DraftSection>) => void;
}) {
    const setSettings = (patch: HomepageSectionSettings) => onChange({ settings: { ...section.settings, ...patch } });
    const limit = useNumberDraft(section.settings.limit ?? 8, (value) => setSettings({ limit: value }),
        { min: homepage.product_limits.min, max: homepage.product_limits.max, integer: true });
    const items = section.settings.items ?? [];
    const setItem = (index: number, patch: Partial<FeatureItem>) =>
        setSettings({ items: items.map((item, i) => (i === index ? { ...item, ...patch } : item)) });

    return (
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            {section.kind !== 'features' && (
                <>
                    <Input label={section.kind === 'promo' ? 'Heading' : 'Heading (optional)'} value={section.title} maxLength={80}
                        onChange={(e) => onChange({ title: e.target.value })} required={section.kind === 'promo'} />
                    <Input label="Text under the heading (optional)" value={section.subtitle} maxLength={200} onChange={(e) => onChange({ subtitle: e.target.value })} />
                </>
            )}

            {section.kind === 'collection' && (
                <div className="space-y-1.5">
                    <label className="block text-sm font-medium text-neutral-700" htmlFor={`${section.key}-collection`}>Collection</label>
                    <select id={`${section.key}-collection`} value={section.settings.collection_id ?? ''}
                        onChange={(e) => setSettings({ collection_id: e.target.value ? Number(e.target.value) : undefined })}
                        className="w-full rounded-lg border border-neutral-300 bg-white px-3 py-2.5 text-sm">
                        <option value="">Choose a collection…</option>
                        {homepage.collections.map((c) => (
                            <option key={c.id} value={c.id}>{c.name}{c.is_active ? '' : ' (hidden)'}</option>
                        ))}
                    </select>
                    {homepage.collections.length === 0 && <p className="text-xs text-amber-700">Create a collection first (Admin › Collections).</p>}
                </div>
            )}

            {(section.kind === 'collection' || section.kind === 'new_arrivals') && (
                <Input label="Products to show" type="number" min={homepage.product_limits.min} max={homepage.product_limits.max}
                    {...limit} />
            )}

            {section.kind === 'promo' && (
                <>
                    <Input label="Button text (optional)" value={section.settings.button_label ?? ''} maxLength={30} onChange={(e) => setSettings({ button_label: e.target.value })} />
                    <Input label="Button link" value={section.settings.link_url ?? ''} onChange={(e) => setSettings({ link_url: e.target.value })} placeholder="/collections/sale or https://…" />
                </>
            )}

            {section.kind === 'features' && (
                <div className="md:col-span-2 space-y-3">
                    <p className="text-xs text-neutral-500">Short, true statements about your store, like how fast you dispatch or your return window.</p>
                    {items.map((item, index) => (
                        <div key={index} className="grid grid-cols-1 sm:grid-cols-[9rem_1fr_1fr_auto] gap-2 items-end">
                            <div className="space-y-1.5">
                                <label className="block text-sm font-medium text-neutral-700" htmlFor={`${section.key}-icon-${index}`}>Icon</label>
                                <select id={`${section.key}-icon-${index}`} value={item.icon} onChange={(e) => setItem(index, { icon: e.target.value })}
                                    className="w-full rounded-lg border border-neutral-300 bg-white px-3 py-2.5 text-sm">
                                    {homepage.feature_icons.map((icon) => <option key={icon} value={icon}>{ICON_LABELS[icon] ?? icon}</option>)}
                                </select>
                            </div>
                            <Input label="Title" value={item.title} maxLength={40} onChange={(e) => setItem(index, { title: e.target.value })} placeholder="Ships in 24 hours" />
                            <Input label="Detail (optional)" value={item.text ?? ''} maxLength={80} onChange={(e) => setItem(index, { text: e.target.value })} placeholder="From our Pune studio" />
                            <button type="button" aria-label="Remove this highlight" disabled={items.length === 1}
                                onClick={() => setSettings({ items: items.filter((_, i) => i !== index) })}
                                className="p-2.5 rounded-lg hover:bg-red-50 text-red-600 disabled:opacity-30"><Trash2 className="w-4 h-4" /></button>
                        </div>
                    ))}
                    {items.length < 4 && (
                        <Button size="sm" variant="outline" type="button" onClick={() => setSettings({ items: [...items, { icon: 'shield', title: '', text: '' }] })}
                            leftIcon={<Plus className="w-3.5 h-3.5" />}>Add highlight</Button>
                    )}
                </div>
            )}

            {section.kind === 'categories' && <p className="text-sm text-neutral-500 md:col-span-2">Shows your active top-level categories, with their images.</p>}
            {section.kind === 'new_arrivals' && <p className="text-sm text-neutral-500 self-end pb-2">Your newest active products.</p>}
        </div>
    );
}

/**
 * The homepage below the banners, as an ordered list of sections. Saving replaces the whole
 * list, so the storefront never shows a half-edited homepage.
 */
export default function HomepageEditor() {
    const [homepage, setHomepage] = useState<AdminHomepage | null>(null);
    const [sections, setSections] = useState<DraftSection[]>([]);
    const [adding, setAdding] = useState<HomepageSectionKind>('collection');
    const [dirty, setDirty] = useState(false);
    const [saving, setSaving] = useState(false);

    const apply = (data: AdminHomepage) => {
        setHomepage(data);
        setSections(data.sections.map((s) => ({
            key: newKey(),
            kind: s.kind,
            title: s.title ?? '',
            subtitle: s.subtitle ?? '',
            settings: s.settings ?? {},
            is_active: s.is_active,
        })));
        setDirty(false);
    };

    useEffect(() => {
        adminContentApi.getHomepage().then(apply).catch((error) => toast.error(apiErrorMessage(error, "Couldn't load the homepage")));
    }, []);

    const update = (key: string, patch: Partial<DraftSection>) => {
        setSections((list) => list.map((s) => (s.key === key ? { ...s, ...patch } : s)));
        setDirty(true);
    };

    const move = (index: number, step: number) => {
        setSections((list) => {
            const next = [...list];
            const [item] = next.splice(index, 1);
            next.splice(index + step, 0, item);
            return next;
        });
        setDirty(true);
    };

    const save = async () => {
        setSaving(true);
        try {
            const data = await adminContentApi.saveHomepage(sections.map((s) => ({
                kind: s.kind,
                title: s.title.trim() || null,
                subtitle: s.subtitle.trim() || null,
                settings: s.settings,
                is_active: s.is_active,
            })));
            apply(data);
            toast.success('Homepage saved');
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't save the homepage"));
        } finally {
            setSaving(false);
        }
    };

    if (!homepage) return <p className="text-sm text-neutral-500">Loading…</p>;

    return (
        <div className="space-y-4">
            <div className="bg-white rounded-2xl shadow-sm border border-neutral-200/80 p-6 sm:px-8 flex flex-col md:flex-row md:items-center justify-between gap-4">
                <div>
                    <h2 className="text-lg font-bold text-neutral-900 flex items-center gap-2"><LayoutTemplate className="w-5 h-5 text-primary-600" /> Homepage sections</h2>
                    <p className="text-sm text-neutral-500 mt-1">
                        {homepage.is_default ? 'You are seeing the default homepage. Change anything and save to make it yours. ' : ''}
                        Sections with nothing to show (like an empty collection) are skipped on the store.
                    </p>
                </div>
                <div className="flex gap-2 shrink-0">
                    <label className="sr-only" htmlFor="add-section-kind">Section type</label>
                    <select id="add-section-kind" value={adding} onChange={(e) => setAdding(e.target.value as HomepageSectionKind)}
                        className="rounded-lg border border-neutral-300 bg-white px-3 py-2 text-sm">
                        {Object.entries(homepage.kinds).map(([kind, label]) => <option key={kind} value={kind}>{label}</option>)}
                    </select>
                    <Button variant="outline" disabled={sections.length >= 12}
                        onClick={() => { setSections((list) => [...list, blankSection(adding, homepage.kinds)]); setDirty(true); }}
                        leftIcon={<Plus className="w-4 h-4" />}>Add</Button>
                </div>
            </div>

            {sections.length === 0 && <p className="text-sm text-neutral-500 px-2">No sections: the homepage shows only the banners.</p>}

            <ol className="space-y-3">
                {sections.map((section, index) => (
                    <li key={section.key} className={`bg-white rounded-2xl border p-5 sm:px-6 space-y-4 ${section.is_active ? 'border-neutral-200/80' : 'border-dashed border-neutral-300 opacity-75'}`}>
                        <div className="flex items-center justify-between gap-3">
                            <p className="text-sm font-semibold text-neutral-900">
                                {index + 1}. {homepage.kinds[section.kind]}
                                {!section.is_active && <span className="ml-2 text-xs font-normal text-neutral-500">Hidden</span>}
                            </p>
                            <div className="flex gap-1">
                                <button type="button" onClick={() => move(index, -1)} disabled={index === 0} aria-label={`Move section ${index + 1} up`} className="p-2 rounded-lg hover:bg-neutral-100 disabled:opacity-30"><ArrowUp className="w-4 h-4" /></button>
                                <button type="button" onClick={() => move(index, 1)} disabled={index === sections.length - 1} aria-label={`Move section ${index + 1} down`} className="p-2 rounded-lg hover:bg-neutral-100 disabled:opacity-30"><ArrowDown className="w-4 h-4" /></button>
                                <button type="button" onClick={() => update(section.key, { is_active: !section.is_active })}
                                    aria-label={section.is_active ? `Hide section ${index + 1}` : `Show section ${index + 1}`} className="p-2 rounded-lg hover:bg-neutral-100">
                                    {section.is_active ? <Eye className="w-4 h-4" /> : <EyeOff className="w-4 h-4" />}
                                </button>
                                <button type="button" onClick={() => { setSections((list) => list.filter((s) => s.key !== section.key)); setDirty(true); }}
                                    aria-label={`Remove section ${index + 1}`} className="p-2 rounded-lg hover:bg-red-50 text-red-600"><Trash2 className="w-4 h-4" /></button>
                            </div>
                        </div>
                        <SectionFields section={section} homepage={homepage} onChange={(patch) => update(section.key, patch)} />
                    </li>
                ))}
            </ol>

            <div className="sticky bottom-4 bg-white rounded-2xl shadow-md border border-neutral-200 p-4 flex items-center justify-between gap-4">
                <span className="text-sm text-neutral-500">{dirty ? 'You have unsaved changes.' : 'All changes saved.'}</span>
                <Button onClick={save} isLoading={saving} disabled={saving || (!dirty && !homepage.is_default)}>Save homepage</Button>
            </div>
        </div>
    );
}
