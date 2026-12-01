import { useCallback, useEffect, useState } from 'react';
import { Pencil, Plus, TicketPercent, Trash2 } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../../components/ui/Button';
import Modal from '../../components/ui/Modal';
import ConfirmDialog from '../../components/ui/ConfirmDialog';
import CouponEditor from '../../components/admin/CouponEditor';
import { adminCouponsApi, type AdminCoupon, type CouponState } from '../../api/coupons';
import { useCategories } from '../../hooks/useCategory';
import { formatMoney } from '../../lib/money';
import { apiErrorMessage } from '../../utils/apiError';
import { describeSchedule } from '../../utils/schedule';

const STATES: Record<CouponState, { label: string; className: string }> = {
    active: { label: 'Active', className: 'bg-emerald-50 text-emerald-700' },
    scheduled: { label: 'Scheduled', className: 'bg-sky-50 text-sky-700' },
    expired: { label: 'Expired', className: 'bg-neutral-100 text-neutral-500' },
    used_up: { label: 'Used up', className: 'bg-amber-50 text-amber-700' },
    off: { label: 'Off', className: 'bg-neutral-100 text-neutral-500' },
};

/** "10% off, up to ₹200 · orders over ₹999 · Clothing only" */
function describeDiscount(coupon: AdminCoupon): string {
    const amount = coupon.discount_type === 'percentage'
        ? `${coupon.discount_value.replace(/\.00$/, '')}% off${coupon.max_discount ? `, up to ${formatMoney(coupon.max_discount)}` : ''}`
        : `${formatMoney(coupon.discount_value)} off`;
    return [
        amount,
        Number(coupon.min_subtotal) > 0 && `orders from ${formatMoney(coupon.min_subtotal)}`,
        coupon.category && `${coupon.category.name} only`,
    ].filter(Boolean).join(' · ');
}

/** Discount codes shoppers enter at checkout (owner only). */
export default function AdminCoupons() {
    const [coupons, setCoupons] = useState<AdminCoupon[]>([]);
    const [loading, setLoading] = useState(true);
    const [editing, setEditing] = useState<AdminCoupon | 'new' | null>(null);
    const [deleting, setDeleting] = useState<AdminCoupon | null>(null);
    const [deletingBusy, setDeletingBusy] = useState(false);
    const { data: categoriesPage } = useCategories(1, 100);

    const load = useCallback(async () => {
        try {
            setCoupons(await adminCouponsApi.list());
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't load coupons"));
        } finally {
            setLoading(false);
        }
    }, []);

    useEffect(() => {
        load();
    }, [load]);

    const confirmDelete = async () => {
        if (!deleting) return;
        setDeletingBusy(true);
        try {
            await adminCouponsApi.remove(deleting.id);
            toast.success('Coupon deleted');
            setDeleting(null);
            load();
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't delete the coupon"));
        } finally {
            setDeletingBusy(false);
        }
    };

    return (
        <div className="space-y-6">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
                <div>
                    <h1 className="text-3xl font-display font-bold text-neutral-900 tracking-tight">Coupons</h1>
                    <p className="text-sm text-neutral-500 mt-1">Discount codes shoppers enter at checkout. Signed-in shoppers only.</p>
                </div>
                <Button onClick={() => setEditing('new')} leftIcon={<Plus className="w-4 h-4" />}>New coupon</Button>
            </div>

            <div className="bg-white rounded-2xl shadow-sm border border-neutral-200/80 overflow-hidden">
                {loading ? (
                    <p className="p-6 text-sm text-neutral-500">Loading…</p>
                ) : coupons.length === 0 ? (
                    <div className="p-10 text-center">
                        <TicketPercent className="w-10 h-10 mx-auto text-neutral-300" />
                        <p className="mt-3 font-medium text-neutral-800">No coupons yet</p>
                        <p className="text-sm text-neutral-500 mt-1">Create one like “WELCOME10” for 10% off a first order.</p>
                    </div>
                ) : (
                    <table className="w-full text-sm">
                        <thead className="bg-neutral-50 text-xs uppercase tracking-wide text-neutral-500">
                            <tr>
                                <th className="text-left font-semibold px-6 py-3">Code</th>
                                <th className="text-left font-semibold px-6 py-3 hidden md:table-cell">When</th>
                                <th className="text-left font-semibold px-6 py-3">Uses</th>
                                <th className="text-left font-semibold px-6 py-3 hidden sm:table-cell">Status</th>
                                <th className="px-6 py-3"><span className="sr-only">Actions</span></th>
                            </tr>
                        </thead>
                        <tbody className="divide-y divide-neutral-100">
                            {coupons.map((coupon) => (
                                <tr key={coupon.id}>
                                    <td className="px-6 py-4">
                                        <p className="font-mono font-semibold text-neutral-900">{coupon.code}</p>
                                        <p className="text-xs text-neutral-500">{describeDiscount(coupon)}</p>
                                        {coupon.description && <p className="text-xs text-neutral-400">{coupon.description}</p>}
                                    </td>
                                    <td className="px-6 py-4 hidden md:table-cell text-neutral-700">{describeSchedule(coupon.starts_at, coupon.expires_at)}</td>
                                    <td className="px-6 py-4 text-neutral-700">{coupon.uses}{coupon.max_redemptions ? ` / ${coupon.max_redemptions}` : ''}</td>
                                    <td className="px-6 py-4 hidden sm:table-cell">
                                        <span className={`px-2 py-0.5 rounded-full text-xs font-semibold ${STATES[coupon.state].className}`}>{STATES[coupon.state].label}</span>
                                    </td>
                                    <td className="px-6 py-4">
                                        <div className="flex justify-end gap-1">
                                            <button type="button" onClick={() => setEditing(coupon)} className="p-2 rounded-lg hover:bg-primary-50" aria-label={`Edit ${coupon.code}`}>
                                                <Pencil className="w-4 h-4 text-primary-600" />
                                            </button>
                                            <button type="button" onClick={() => setDeleting(coupon)} className="p-2 rounded-lg hover:bg-red-50" aria-label={`Delete ${coupon.code}`}>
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

            <Modal isOpen={editing !== null} onClose={() => setEditing(null)} title={editing === 'new' ? 'New coupon' : 'Edit coupon'} size="lg">
                {editing !== null && (
                    <CouponEditor
                        coupon={editing === 'new' ? null : editing}
                        categories={categoriesPage?.data ?? []}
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
                title="Delete coupon?"
                message={`“${deleting?.code}” will stop working. A code that has been used can't be deleted; switch it off instead.`}
                confirmText="Delete"
            />
        </div>
    );
}
