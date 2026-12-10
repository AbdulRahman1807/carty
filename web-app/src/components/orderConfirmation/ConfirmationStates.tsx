import { Link } from 'react-router';
import { Lock } from 'lucide-react';
import { ROUTES } from '../../config/routes.constants';
import Button from '../ui/Button';
import ErrorState from '../ui/ErrorState';
import { Skeleton } from '../ui/Skeleton';

/** The confirmation page while the order loads. */
export function ConfirmationLoading() {
  return (
    <div className="min-h-screen bg-neutral-50 py-10 px-4 sm:px-6 lg:px-8">
      <div className="max-w-4xl mx-auto space-y-6">
        <div className="bg-white rounded-2xl p-8 border border-neutral-200/80 shadow-sm space-y-4">
          <Skeleton className="h-8 w-48 mx-auto rounded-lg" />
          <Skeleton className="h-5 w-64 mx-auto rounded-md" />
          <div className="flex justify-center gap-3 pt-2">
            <Skeleton className="h-6 w-24 rounded-full" />
            <Skeleton className="h-6 w-20 rounded-full" />
          </div>
        </div>
        <div className="bg-white rounded-2xl p-6 border border-neutral-200/80 shadow-sm space-y-4">
          <Skeleton className="h-6 w-32 rounded-md" />
          <div className="space-y-3">
            <Skeleton className="h-16 w-full rounded-xl" />
            <Skeleton className="h-16 w-full rounded-xl" />
          </div>
        </div>
      </div>
    </div>
  );
}

interface ErrorProps {
  errorCode: number | null;
  errorMessage: string | null;
  orderNumber: string | undefined;
  onRetry: () => void;
}

/** The confirmation page when the order can't be shown: signed out, someone else's, or not found. */
export function ConfirmationError({ errorCode, errorMessage, orderNumber, onRetry }: ErrorProps) {
  if (errorCode === 401) {
    return (
      <div className="min-h-screen bg-neutral-50 flex items-center justify-center p-4">
        <div className="bg-white rounded-2xl p-8 max-w-md w-full border border-neutral-200 shadow-sm text-center">
          <div className="w-14 h-14 bg-amber-50 text-amber-600 rounded-2xl flex items-center justify-center mx-auto mb-4">
            <Lock className="w-7 h-7" />
          </div>
          <h2 className="text-xl font-bold text-neutral-900 font-['Outfit'] mb-2">Order Access Restricted</h2>
          <p className="text-sm text-neutral-600 leading-relaxed mb-6">
            To see a guest order in this browser, look it up with its order number and the email or phone you used.
            If you placed this order under an account, please log in to access it.
          </p>
          <div className="space-y-2.5">
            <Link to={`${ROUTES.TRACK_ORDER}${orderNumber ? `?order=${encodeURIComponent(orderNumber)}` : ''}`} className="block w-full">
              <Button variant="primary" size="md" className="w-full">
                Look up my order
              </Button>
            </Link>
            <Link to={ROUTES.LOGIN} className="block w-full">
              <Button variant="outline" size="md" className="w-full">
                Log In to View Orders
              </Button>
            </Link>
            <Link to={ROUTES.HOME} className="block w-full">
              <Button variant="outline" size="md" className="w-full">
                Return to Storefront
              </Button>
            </Link>
          </div>
        </div>
      </div>
    );
  }

  if (errorCode === 403) {
    return (
      <div className="min-h-screen bg-neutral-50 flex items-center justify-center p-4">
        <ErrorState
          title="Access Denied"
          message="You do not have permission to view this order. Please ensure you are logged into the correct customer account."
          action={
            <Link to={ROUTES.HOME}>
              <Button variant="primary" size="md">Return to Home</Button>
            </Link>
          }
        />
      </div>
    );
  }

  return (
    <div className="min-h-screen bg-neutral-50 flex items-center justify-center p-4">
      <ErrorState
        title="Order Not Found"
        message={errorMessage || 'We could not locate the requested order.'}
        onRetry={onRetry}
        retryLabel="Retry"
        action={
          <Link to={ROUTES.PRODUCTS}>
            <Button variant="outline" size="md">Browse Products</Button>
          </Link>
        }
      />
    </div>
  );
}
