import { useQuery } from '@tanstack/react-query';
import { productFieldsApi } from '../api/productFields';

/** The fields a product in this category has. Asked for afresh each time the form opens. */
export const useApplicableFields = (categoryId: number | null, enabled: boolean) =>
    useQuery({
        queryKey: ['admin', 'product-fields', 'applicable', categoryId],
        queryFn: () => productFieldsApi.applicable(categoryId),
        enabled,
        staleTime: 0,
    });
