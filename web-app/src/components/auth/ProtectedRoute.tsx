import { useMemo } from 'react';
import { Navigate, useLocation } from 'react-router';
import { useAuth } from '../../contexts/AuthContext';
import { ROUTES } from '../../config/routes.constants';

interface ProtectedRouteProps {
    children: React.ReactNode;
    /** Owner or staff (the admin panel). */
    requireStoreTeam?: boolean;
    /** Owner only (settings, team, activity log). */
    requireOwner?: boolean;
}

export default function ProtectedRoute({ children, requireStoreTeam = false, requireOwner = false }: ProtectedRouteProps) {
    const { isAuthenticated, isStoreTeam, isOwner, isLoading } = useAuth();
    const location = useLocation();
    // <Navigate> navigates again whenever its `state` changes identity. Navigations are
    // asynchronous (the next page's code and data load first), so a new object on every render
    // would restart the redirect forever; it only changes when the location does.
    const redirectState = useMemo(() => ({ from: location }), [location]);

    if (isLoading) {
        return (
            <div className="min-h-screen flex items-center justify-center">
                <div className="animate-spin rounded-full h-12 w-12 border-b-2 border-primary-600"></div>
            </div>
        );
    }

    if (!isAuthenticated) {
        // Redirect to login, preserving the intended destination
        return <Navigate to={ROUTES.LOGIN} state={redirectState} replace />;
    }

    if ((requireStoreTeam || requireOwner) && !isStoreTeam) {
        return <Navigate to={ROUTES.HOME} replace />;
    }

    if (requireOwner && !isOwner) {
        // Staff who follow a link to an owner-only page land on the dashboard instead
        return <Navigate to={ROUTES.ADMIN_DASHBOARD} replace />;
    }

    return <>{children}</>;
}
