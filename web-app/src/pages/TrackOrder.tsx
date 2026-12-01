import { useState } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router';
import { Hash, PackageSearch, AtSign } from 'lucide-react';
import { ROUTES, getOrderConfirmationRoute } from '../config/routes.constants';
import Button from '../components/ui/Button';
import Input from '../components/ui/Input';
import { orderService } from '../services/orderService';
import { apiErrorMessage } from '../utils/apiError';
import type { ApiError } from '../api/apiService';

/**
 * Track your order, for guests: the order number and the email or phone used at checkout open
 * the order (status, tracking, invoice) in any browser. Order emails link here with the number
 * filled in. Signed-in shoppers find their orders in their account.
 */
export default function TrackOrder() {
    const [searchParams] = useSearchParams();
    const navigate = useNavigate();
    const [orderNumber, setOrderNumber] = useState(searchParams.get('order') ?? '');
    const [contact, setContact] = useState('');
    const [error, setError] = useState<{ message: string; signIn: boolean } | null>(null);
    const [searching, setSearching] = useState(false);

    const submit = async (e: React.FormEvent) => {
        e.preventDefault();
        setError(null);
        setSearching(true);
        try {
            const { order_number: number, guest_token: guestToken } = await orderService.lookupOrder(orderNumber.trim(), contact.trim());
            navigate(getOrderConfirmationRoute(number), { state: { guestToken, orderNumber: number } });
        } catch (err: unknown) {
            const signIn = (err as ApiError)?.status === 403;
            setError({ message: apiErrorMessage(err, "We couldn't look up that order. Please try again."), signIn });
        } finally {
            setSearching(false);
        }
    };

    return (
        <div className="min-h-[70vh] bg-neutral-50 flex items-center justify-center px-4 py-12">
            <div className="w-full max-w-md bg-white rounded-2xl shadow-xl p-8">
                <div className="text-center mb-8">
                    <div className="w-14 h-14 bg-primary-50 rounded-full flex items-center justify-center mx-auto mb-4">
                        <PackageSearch className="w-7 h-7 text-primary-600" />
                    </div>
                    <h1 className="text-2xl font-bold text-neutral-900 mb-2">Track your order</h1>
                    <p className="text-neutral-600 text-sm">
                        Enter your order number (from your order email) and the email or phone number you used at checkout.
                    </p>
                </div>

                <form onSubmit={submit} className="space-y-5">
                    <Input
                        label="Order number"
                        placeholder="ORD-…"
                        value={orderNumber}
                        onChange={(e) => setOrderNumber(e.target.value)}
                        leftIcon={<Hash className="w-5 h-5" />}
                        autoComplete="off"
                        required
                    />
                    <Input
                        label="Email or phone number"
                        placeholder="you@example.com or 98765 43210"
                        value={contact}
                        onChange={(e) => setContact(e.target.value)}
                        leftIcon={<AtSign className="w-5 h-5" />}
                        autoComplete="email"
                        required
                    />

                    {error && (
                        <div role="alert" className="rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-800">
                            {error.message}
                            {error.signIn && (
                                <Link to={ROUTES.LOGIN} className="ml-1 font-semibold underline">Sign in</Link>
                            )}
                        </div>
                    )}

                    <Button type="submit" fullWidth isLoading={searching} size="lg">
                        Find my order
                    </Button>
                </form>

                <p className="mt-6 text-center text-sm text-neutral-600">
                    Have an account?{' '}
                    <Link to={ROUTES.LOGIN} className="font-semibold text-primary-600 hover:underline">Sign in</Link> to see all your orders.
                </p>
            </div>
        </div>
    );
}
