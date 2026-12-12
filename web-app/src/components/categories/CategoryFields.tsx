import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { ArrowDown, ArrowUp } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import { productFieldsApi, type CategoryFields as Fields } from '../../api/productFields';
import { moved } from '../../lib/productFields';
import { apiErrorMessage } from '../../utils/apiError';

/** A category's product fields, in the category editor: its own can be ordered (saved at once). */
export default function CategoryFields({ categoryId }: { categoryId: number }) {
    const queryClient = useQueryClient();
    const queryKey = ['admin', 'category-product-fields', categoryId];
    const { data, isPending } = useQuery({
        queryKey,
        queryFn: () => productFieldsApi.forCategory(categoryId),
        // Fields are changed on another page: read them again each time the editor opens.
        gcTime: 0,
        meta: { errorMessage: 'Failed to load product fields' },
    });
    const order = useMutation({
        mutationFn: (ids: number[]) => productFieldsApi.orderForCategory(categoryId, ids),
        onSuccess: (fields: Fields) => queryClient.setQueryData(queryKey, fields),
        onError: (error) => toast.error(apiErrorMessage(error, "Couldn't reorder the fields")),
    });

    if (isPending || !data) return <p className="text-sm text-slate-500">{isPending ? 'Loading…' : "Couldn't load the fields."}</p>;

    const { assigned, inherited } = data;
    const button = 'p-1.5 rounded-lg hover:bg-slate-100 disabled:opacity-30';

    return (
        <div className="space-y-3 text-sm text-slate-800">
            {assigned.length === 0 && inherited.length === 0 && (
                <p className="text-slate-500">None. Add fields to categories on the Product fields page.</p>
            )}
            {assigned.length > 0 && (
                <ol aria-label="This category's fields" className="space-y-1">
                    {assigned.map((field, index) => (
                        <li key={field.id} className="flex items-center justify-between rounded-xl bg-slate-50 px-4 py-2">
                            <span className="font-semibold">{field.label}</span>
                            <span className="flex gap-1">
                                <button type="button" className={button} aria-label={`Move ${field.label} up`} disabled={index === 0 || order.isPending}
                                    onClick={() => order.mutate(moved(assigned, index, -1).map((each) => each.id))}>
                                    <ArrowUp className="w-4 h-4" />
                                </button>
                                <button type="button" className={button} aria-label={`Move ${field.label} down`} disabled={index === assigned.length - 1 || order.isPending}
                                    onClick={() => order.mutate(moved(assigned, index, 1).map((each) => each.id))}>
                                    <ArrowDown className="w-4 h-4" />
                                </button>
                            </span>
                        </li>
                    ))}
                </ol>
            )}
            {inherited.length > 0 && (
                <p className="text-slate-500">Also from all products or parent categories: {inherited.map((field) => field.label).join(', ')}</p>
            )}
        </div>
    );
}
