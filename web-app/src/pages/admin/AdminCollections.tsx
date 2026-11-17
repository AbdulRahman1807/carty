import { useCallback, useEffect, useState } from 'react';
import { ExternalLink, Layers, Pencil, Plus, Trash2 } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../../components/ui/Button';
import Modal from '../../components/ui/Modal';
import ConfirmDialog from '../../components/ui/ConfirmDialog';
import CollectionEditor from '../../components/admin/CollectionEditor';
import { adminContentApi, AdminCollection, CollectionSortOrder } from '../../api/content';
import { useCategories } from '../../hooks/useCategory';
import { apiErrorMessage } from '../../utils/apiError';

/**
 * Collections (owners and staff): hand-picked or rule-based groups of products, each with its
 * own page at /collections/<slug>, which the homepage can show.
 */
export default function AdminCollections() {
    const [collections, setCollections] = useState<AdminCollection[]>([]);
    const [sortOrders, setSortOrders] = useState<Record<CollectionSortOrder, string> | null>(null);
    const [loading, setLoading] = useState(true);
    const [editing, setEditing] = useState<AdminCollection | 'new' | null>(null);
    const [loadingEditor, setLoadingEditor] = useState(false);
    const [deleting, setDeleting] = useState<AdminCollection | null>(null);
    const [deletingBusy, setDeletingBusy] = useState(false);
    const { data: categoriesPage } = useCategories(1, 100);

    const load = useCallback(async () => {
        try {
            const result = await adminContentApi.listCollections();
            setCollections(result.data);
            setSortOrders(result.sort_orders);
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't load collections"));
        } finally {
            setLoading(false);
        }
    }, []);

    useEffect(() => {
        load();
    }, [load]);

    const openEditor = async (collection: AdminCollection) => {
        setLoadingEditor(true);
        try {
            setEditing(await adminContentApi.getCollection(collection.id));
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't open the collection"));
        } finally {
            setLoadingEditor(false);
        }
    };

    const confirmDelete = async () => {
        if (!deleting) return;
        setDeletingBusy(true);
        try {
            await adminContentApi.deleteCollection(deleting.id);
            toast.success('Collection deleted');
            setDeleting(null);
            load();
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't delete the collection"));
        } finally {
            setDeletingBusy(false);
        }
    };

    return (
        <div className="space-y-6">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
                <div>
                    <h1 className="text-3xl font-display font-bold text-neutral-900 tracking-tight">Collections</h1>
                    <p className="text-sm text-neutral-500 mt-1">Group products for promotions and the homepage. Each collection has its own page.</p>
                </div>
                <Button onClick={() => setEditing('new')} leftIcon={<Plus className="w-4 h-4" />} disabled={!sortOrders}>New collection</Button>
            </div>

            <div className="bg-white rounded-2xl shadow-sm border border-neutral-200/80 overflow-hidden">
                {loading ? (
                    <p className="p-6 text-sm text-neutral-500">Loading…</p>
                ) : collections.length === 0 ? (
                    <div className="p-10 text-center">
                        <Layers className="w-10 h-10 mx-auto text-neutral-300" />
                        <p className="mt-3 font-medium text-neutral-800">No collections yet</p>
                        <p className="text-sm text-neutral-500 mt-1">Create one like “Bestsellers” or “Festive picks”.</p>
                    </div>
                ) : (
                    <table className="w-full text-sm">
                        <thead className="bg-neutral-50 text-xs uppercase tracking-wide text-neutral-500">
                            <tr>
                                <th className="text-left font-semibold px-6 py-3">Collection</th>
                                <th className="text-left font-semibold px-6 py-3 hidden md:table-cell">Type</th>
                                <th className="text-left font-semibold px-6 py-3">Products</th>
                                <th className="text-left font-semibold px-6 py-3 hidden sm:table-cell">Status</th>
                                <th className="px-6 py-3"><span className="sr-only">Actions</span></th>
                            </tr>
                        </thead>
                        <tbody className="divide-y divide-neutral-100">
                            {collections.map((collection) => (
                                <tr key={collection.id}>
                                    <td className="px-6 py-4">
                                        <p className="font-semibold text-neutral-900">{collection.name}</p>
                                        <p className="text-xs text-neutral-500">/collections/{collection.slug}</p>
                                    </td>
                                    <td className="px-6 py-4 hidden md:table-cell text-neutral-700">{collection.kind === 'manual' ? 'Hand-picked' : 'Automatic'}</td>
                                    <td className="px-6 py-4 text-neutral-700">{collection.product_count}</td>
                                    <td className="px-6 py-4 hidden sm:table-cell">
                                        <span className={`px-2 py-0.5 rounded-full text-xs font-semibold ${collection.is_active ? 'bg-emerald-50 text-emerald-700' : 'bg-neutral-100 text-neutral-600'}`}>
                                            {collection.is_active ? 'Visible' : 'Hidden'}
                                        </span>
                                    </td>
                                    <td className="px-6 py-4">
                                        <div className="flex justify-end gap-1">
                                            {collection.is_active && (
                                                <a href={`/collections/${collection.slug}`} target="_blank" rel="noreferrer" className="p-2 rounded-lg hover:bg-neutral-100" aria-label={`View ${collection.name} in the store`}>
                                                    <ExternalLink className="w-4 h-4 text-neutral-600" />
                                                </a>
                                            )}
                                            <button type="button" onClick={() => openEditor(collection)} disabled={loadingEditor} className="p-2 rounded-lg hover:bg-primary-50" aria-label={`Edit ${collection.name}`}>
                                                <Pencil className="w-4 h-4 text-primary-600" />
                                            </button>
                                            <button type="button" onClick={() => setDeleting(collection)} className="p-2 rounded-lg hover:bg-red-50" aria-label={`Delete ${collection.name}`}>
                                                <Trash2 className="w-4 h-4 text-red-600" />
                                            </button>
                                        </div>
                                    </td>
                                </tr>
                            ))}
                        </tbody>
                    </table>
                )}
            </div>

            <Modal isOpen={editing !== null} onClose={() => setEditing(null)} title={editing === 'new' ? 'New collection' : 'Edit collection'} size="xl">
                {editing !== null && sortOrders && (
                    <CollectionEditor
                        collection={editing === 'new' ? null : editing}
                        categories={categoriesPage?.data ?? []}
                        sortOrders={sortOrders}
                        onCancel={() => setEditing(null)}
                        onSaved={() => {
                            setEditing(null);
                            load();
                        }}
                    />
                )}
            </Modal>

            <ConfirmDialog
                isOpen={!!deleting}
                onClose={() => setDeleting(null)}
                onConfirm={confirmDelete}
                isLoading={deletingBusy}
                variant="danger"
                title="Delete collection?"
                message={`“${deleting?.name}” and its page will be removed. The products themselves stay.`}
                confirmText="Delete"
            />
        </div>
    );
}
