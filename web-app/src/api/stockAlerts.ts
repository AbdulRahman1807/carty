import { apiService } from './apiService';

/** A signed-in customer's request to be emailed once when a sold-out size is back. */
export interface StockAlert {
    id: number;
    product_id: number;
    product_variant_id: number;
}

export const stockAlertsApi = {
    /** The sizes of a product the customer is following. */
    async forProduct(productId: number | string): Promise<StockAlert[]> {
        const res = await apiService.get<StockAlert[]>('/stock_alerts', { product_id: productId });
        return res.data ?? [];
    },
    async create(variantId: number | string): Promise<StockAlert> {
        const res = await apiService.post<StockAlert>('/stock_alerts', { product_variant_id: variantId });
        if (!res.data) throw new Error('The alert came back empty');
        return res.data;
    },
    async remove(id: number): Promise<void> {
        await apiService.delete(`/stock_alerts/${id}`);
    },
};
