import { apiService } from "./apiService";
import type { UserRole } from "../types";

/** A customer account, as the admin Customers page sees it. */
export interface User {
    id: number;
    org_id: number;
    name: string;
    email_address: string;
    phone_number?: string | null;
    role: UserRole;
    email_verified?: boolean;
    created_at: string;
    updated_at: string;
}

/**
 * What the store team may change on a customer's account. Email, password and role are never
 * changed for someone else (the team itself is managed under Settings › Team).
 */
export interface UserPayload {
    name: string;
    phone_number?: string | null;
}

const BASE_PATH = "/users";

const UserAPI = {
    /**
     * GET /api/v1/users?page=&per_page=&role=&q= (q searches name, email and phone)
     */
    list(params?: { page?: number; per_page?: number; role?: UserRole; q?: string }) {
        return apiService.get<{
            data: User[];
            meta: {
                current_page: number;
                per_page: number;
                total_pages: number;
                total_count: number;
            };
        }>(BASE_PATH, params);
    },

    get(id: number) {
        return apiService.get<User>(`${BASE_PATH}/${id}`);
    },

    update(id: number, payload: Partial<UserPayload>) {
        return apiService.patch<User>(`${BASE_PATH}/${id}`, { user: payload });
    },

    delete(id: number) {
        return apiService.delete<void>(`${BASE_PATH}/${id}`);
    },
};

export default UserAPI;
