import { useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import Button from '../ui/Button';
import Input from '../ui/Input';
import { adminCouponsApi, type AdminCoupon, type CouponDiscountType } from '../../api/coupons';
import type { Category } from '../../api/category';
import { apiErrorMessage } from '../../utils/apiError';
import { fromLocalInput, toLocalInput } from '../../utils/schedule';

interface Props {
    coupon: AdminCoupon | null;
    categories: Category[];
    onSaved: () => void;
    onCancel: () => void;
}

/** "0.00" → "0" and "10.50" → "10.50": the amount as the owner would type it. */
const amountInput = (value: string | null | undefined) => (value ? value.replace(/\.00$/, '') : '');

/** Creates or edits a discount code. The server checks every rule and says what's wrong. */
export default function CouponEditor({ coupon, categories, onSaved, onCancel }: Props) {
    const [code, setCode] = useState(coupon?.code ?? '');
    const [description, setDescription] = useState(coupon?.description ?? '');
    const [discountType, setDiscountType] = useState<CouponDiscountType>(coupon?.discount_type ?? 'percentage');
    const [discountValue, setDiscountValue] = useState(amountInput(coupon?.discount_value));
    const [maxDiscount, setMaxDiscount] = useState(amountInput(coupon?.max_discount));
    const [minSubtotal, setMinSubtotal] = useState(amountInput(coupon?.min_subtotal));
    const [categoryId, setCategoryId] = useState(coupon?.category ? String(coupon.category.id) : '');
    const [startsAt, setStartsAt] = useState(toLocalInput(coupon?.starts_at));
    const [expiresAt, setExpiresAt] = useState(toLocalInput(coupon?.expires_at));
    const [maxRedemptions, setMaxRedemptions] = useState(coupon?.max_redemptions ? String(coupon.max_redemptions) : '');
    const [perCustomer, setPerCustomer] = useState(String(coupon?.max_redemptions_per_user ?? 1));
    const [isActive, setIsActive] = useState(coupon?.is_active ?? true);
    const [saving, setSaving] = useState(false);

    const percentage = discountType === 'percentage';

    const save = async (e: React.FormEvent) => {
        e.preventDefault();
        setSaving(true);
        const payload = {
            code: code.trim(),
            description: description.trim() || null,
            discount_type: discountType,
            discount_value: discountValue.trim(),
            max_discount: percentage ? maxDiscount.trim() || null : null,
            min_subtotal: minSubtotal.trim() || '0',
            category_id: categoryId ? Number(categoryId) : null,
            starts_at: fromLocalInput(startsAt),
            expires_at: fromLocalInput(expiresAt),
            max_redemptions: maxRedemptions.trim() ? Number(maxRedemptions) : null,
            max_redemptions_per_user: Number(perCustomer),
            is_active: isActive,
        };
        try {
            if (coupon) {
                await adminCouponsApi.update(coupon.id, payload);
            } else {
                await adminCouponsApi.create(payload);
            }
            toast.success(coupon ? 'Coupon saved' : 'Coupon created');
            onSaved();
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't save the coupon"));
        } finally {
            setSaving(false);
        }
    };

    return (
        <form onSubmit={save} className="space-y-4">
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
                <Input
                    label="Code"
                    required
                    value={code}
                    onChange={(e) => setCode(e.target.value.toUpperCase())}
                    maxLength={40}
                    pattern="[A-Za-z0-9_\-]+"
                    title="Letters, numbers, hyphens and underscores"
                    placeholder="DIWALI10"
                />
                <Input label="Description (optional)" value={description} onChange={(e) => setDescription(e.target.value)} maxLength={255} placeholder="Diwali newsletter offer" />
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
                <label className="block">
                    <span className="block text-xs sm:text-sm font-medium text-neutral-700 tracking-wide mb-1.5">Discount</span>
                    <select
                        value={discountType}
                        onChange={(e) => setDiscountType(e.target.value as CouponDiscountType)}
                        className="w-full rounded-lg border border-neutral-300 bg-white px-3 py-2.5 text-sm"
                    >
                        <option value="percentage">Percentage off</option>
                        <option value="fixed_amount">Fixed amount off (₹)</option>
                    </select>
                </label>
                <Input
                    label={percentage ? 'Percent off' : 'Amount off (₹)'}
                    required
                    type="number"
                    min="0.01"
                    max={percentage ? '100' : undefined}
                    step="0.01"
                    value={discountValue}
                    onChange={(e) => setDiscountValue(e.target.value)}
                />
                {percentage && (
                    <Input label="Up to (₹, optional)" type="number" min="1" step="0.01" value={maxDiscount} onChange={(e) => setMaxDiscount(e.target.value)} placeholder="No cap" />
                )}
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
                <Input label="Minimum order (₹)" type="number" min="0" step="0.01" value={minSubtotal} onChange={(e) => setMinSubtotal(e.target.value)} placeholder="0" />
                <label className="block">
                    <span className="block text-xs sm:text-sm font-medium text-neutral-700 tracking-wide mb-1.5">Applies to</span>
                    <select value={categoryId} onChange={(e) => setCategoryId(e.target.value)} className="w-full rounded-lg border border-neutral-300 bg-white px-3 py-2.5 text-sm">
                        <option value="">All products</option>
                        {categories.map((category) => (
                            <option key={category.id} value={category.id}>{category.name} (and its subcategories)</option>
                        ))}
                    </select>
                </label>
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
                <Input label="Starts (optional)" type="datetime-local" value={startsAt} onChange={(e) => setStartsAt(e.target.value)} />
                <Input label="Ends (optional)" type="datetime-local" value={expiresAt} onChange={(e) => setExpiresAt(e.target.value)} />
                <Input label="Total uses (optional)" type="number" min="1" step="1" value={maxRedemptions} onChange={(e) => setMaxRedemptions(e.target.value)} placeholder="No limit" />
                <Input label="Uses per customer" required type="number" min="1" step="1" value={perCustomer} onChange={(e) => setPerCustomer(e.target.value)} />
            </div>

            <p className="text-xs text-neutral-500">
                Times are in your local time zone. With a category, the minimum order counts only that category's items. Shoppers must be signed in to use a code.
            </p>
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
