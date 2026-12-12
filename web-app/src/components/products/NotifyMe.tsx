import { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Link, useLocation } from 'react-router';
import { Bell } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import { stockAlertsApi, type StockAlert } from '../../api/stockAlerts';
import { ROUTES } from '../../config/routes.constants';
import { useAuth } from '../../contexts/useAuth';
import { apiErrorMessage } from '../../utils/apiError';

interface NotifyMeProps {
    productId: number | string;
    /** The sold-out size the shopper is looking at. */
    variantId: number | string;
}

/** "Email me when it's back" for a sold-out size, for signed-in customers; one email, then it's done. */
export default function NotifyMe({ productId, variantId }: NotifyMeProps) {
    const { isAuthenticated } = useAuth();
    const location = useLocation();
    const [busy, setBusy] = useState(false);
    const queryClient = useQueryClient();
    const alertsKey = ['account', 'stock-alerts', String(productId)];
    // This shopper's alerts on this product; none known if they can't be read.
    const { data: alerts = null } = useQuery({
        queryKey: alertsKey,
        queryFn: () => stockAlertsApi.forProduct(productId).catch((): StockAlert[] => []),
        enabled: isAuthenticated,
    });
    const setAlerts = (update: (current: StockAlert[]) => StockAlert[]) =>
        queryClient.setQueryData<StockAlert[]>(alertsKey, (current) => update(current ?? []));

    if (!isAuthenticated) {
        return (
            <p className="text-sm text-gray-600">
                <Link to={ROUTES.LOGIN} state={{ from: { pathname: location.pathname } }} className="font-semibold text-indigo-600 hover:underline">Sign in</Link>
                {' '}to get an email when this is back in stock.
            </p>
        );
    }

    const following = alerts?.find((alert) => alert.product_variant_id === Number(variantId));

    const toggle = async () => {
        setBusy(true);
        try {
            if (following) {
                await stockAlertsApi.remove(following.id);
                setAlerts((current) => current.filter((alert) => alert.id !== following.id));
            } else {
                const created = await stockAlertsApi.create(variantId);
                setAlerts((current) => [...current.filter((alert) => alert.product_variant_id !== Number(variantId)), created]);
                toast.success("We'll email you once, when it's back.");
            }
        } catch (err: unknown) {
            toast.error(apiErrorMessage(err, "Couldn't update your alert"));
        } finally {
            setBusy(false);
        }
    };

    return (
        <div className="flex flex-wrap items-center gap-3">
            <button
                type="button"
                onClick={toggle}
                disabled={busy || alerts === null}
                className="inline-flex h-11 items-center gap-2 rounded-2xl border border-indigo-200 bg-white px-5 text-sm font-bold text-indigo-700 hover:bg-indigo-50 disabled:opacity-50"
            >
                <Bell className="h-4 w-4" />
                {following ? "Don't email me" : "Email me when it's back"}
            </button>
            {following && <span className="text-sm text-gray-600">We'll email you once when it's back.</span>}
        </div>
    );
}
