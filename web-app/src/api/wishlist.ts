import { apiService } from './apiService';
import type { Product } from '../types/product';

/** The signed-in customer's saved products. Adding and removing can be repeated safely. */
export const wishlistApi = {
    /** The products on sale that are saved, the most recently saved first. */
    list: () => apiService.get<Product[]>('/wishlist'),
    add: (productId: string) => apiService.put(`/wishlist/${encodeURIComponent(productId)}`),
    remove: (productId: string) => apiService.delete(`/wishlist/${encodeURIComponent(productId)}`),
};
