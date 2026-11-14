import { Navigate, useLocation } from 'react-router-dom';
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

    if (isLoading) {
        return (
            <div className="min-h-screen flex items-center justify-center">
                <div className="animate-spin rounded-full h-12 w-12 border-b-2 border-primary-600"></div>
            </div>
        );
    }

    if (!isAuthenticated) {
        // Redirect to login, preserving the intended destination
        return <Navigate to={ROUTES.LOGIN} state={{ from: location }} replace />;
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
