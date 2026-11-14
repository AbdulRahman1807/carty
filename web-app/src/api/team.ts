import { apiClient } from './apiService';
import type { UserRole } from '../types';

export type TeamRole = Extract<UserRole, 'owner' | 'staff'>;

export interface TeamMember {
    id: number;
    name: string | null;
    email_address: string;
    role: TeamRole;
    /** invited: link sent, not used yet; invitation_expired: the 7-day link ran out. */
    status: 'active' | 'invited' | 'invitation_expired';
    invited_at: string | null;
    invitation_accepted_at: string | null;
    created_at: string;
    is_current_user: boolean;
}

export interface TeamInvitation {
    email_address: string;
    name: string | null;
    role: TeamRole;
    store_name: string | null;
}

type Envelope<T> = { success: boolean; message?: string; data: T };

/** The store team (owners only), plus the public half of accepting an invitation. */
export const teamApi = {
    async list(): Promise<TeamMember[]> {
        const response = await apiClient.get<Envelope<{ data: TeamMember[] }>>('/admin/team_members');
        return response.data.data.data;
    },

    async invite(payload: { email_address: string; name?: string; role: TeamRole }): Promise<Envelope<TeamMember>> {
        const response = await apiClient.post<Envelope<TeamMember>>('/admin/team_members', { team_member: payload });
        return response.data;
    },

    async changeRole(id: number, role: TeamRole): Promise<Envelope<TeamMember>> {
        const response = await apiClient.patch<Envelope<TeamMember>>(`/admin/team_members/${id}`, { team_member: { role } });
        return response.data;
    },

    async remove(id: number): Promise<Envelope<null>> {
        const response = await apiClient.delete<Envelope<null>>(`/admin/team_members/${id}`);
        return response.data;
    },

    async resendInvitation(id: number): Promise<Envelope<TeamMember>> {
        const response = await apiClient.post<Envelope<TeamMember>>(`/admin/team_members/${id}/resend_invitation`);
        return response.data;
    },

    async getInvitation(token: string): Promise<TeamInvitation> {
        const response = await apiClient.get<Envelope<TeamInvitation>>(`/team_invitations/${encodeURIComponent(token)}`);
        return response.data.data;
    },

    async acceptInvitation(token: string, payload: { name?: string; password: string; password_confirmation: string }): Promise<Envelope<{ email_address: string }>> {
        const response = await apiClient.patch<Envelope<{ email_address: string }>>(`/team_invitations/${encodeURIComponent(token)}`, payload);
        return response.data;
    },
};
