import { useEffect } from 'react';
import { Link } from 'react-router';
import { ROUTES } from '../config/routes.constants';
import { useCart } from '../contexts/useCart';
import { useAuth } from '../contexts/useAuth';
import { useCartActions } from '../hooks/useCartActions';
import ConfirmDialog from '../components/ui/ConfirmDialog';
import { formatMoney } from '../lib/money';
import { checkoutBlockers, freeShippingStatus } from '../lib/cart';
import CartHero, { CartLoading } from '../components/cart/CartHero';
import EmptyCart from '../components/cart/EmptyCart';
import ErrorState from '../components/ui/ErrorState';
import MigrationNotice from '../components/cart/MigrationNotice';
import { FreeShippingBanner, PriceChangeNotice, SyncNotice, UnavailableNotice } from '../components/cart/CartNotices';
import CartLine from '../components/cart/CartLine';
import CartSummaryPanel from '../components/cart/CartSummaryPanel';

/*
 * The cart page. Every amount is the server's (CartSummary); the rules are in lib/cart, what the
 * shopper does to the lines in hooks/useCartActions, and the pieces in components/cart.
 */
export default function Cart() {
  const {
    items,
    summary,
    pricingFailed,
    retryPricing,
    cart,
    refreshCart,
    isLoading,
    migrationNotice,
    retryMigration,
    dismissMigrationNotice,
    clearRejectedGuestItems,
    isMigrationPending,
    loadError,
    syncFailed,
  } = useCart();

  const { isAuthenticated } = useAuth();
  const actions = useCartActions();

  const shipping = freeShippingStatus(summary);
  const { hasUnavailableItems, hasPriceChanges } = checkoutBlockers(cart, items);

  useEffect(() => {
    window.scrollTo({ top: 0, behavior: 'instant' });
    refreshCart();
  }, [refreshCart]);

  const migrationNoticeCard = migrationNotice && migrationNotice.rejectedItems.length > 0 && (
    <MigrationNotice
      notice={migrationNotice}
      onRetry={() => retryMigration()}
      onDiscard={clearRejectedGuestItems}
      onDismiss={dismissMigrationNotice}
    />
  );

  const syncNotice = isMigrationPending && (
    <SyncNotice failed={syncFailed} onRetry={() => retryMigration()} onDiscard={clearRejectedGuestItems} />
  );

  /* ───────── Loading ───────── */

  if (isLoading && items.length === 0) return <CartLoading />;

  /* ───────── Couldn't be read ───────── */

  if (items.length === 0 && loadError) {
    return (
      <div className="min-h-screen bg-neutral-50 flex flex-col items-center justify-center py-20 px-4">
        <ErrorState title="Your cart couldn’t be loaded" message={loadError} onRetry={() => refreshCart()} />
      </div>
    );
  }

  /* ───────── Empty Cart ───────── */

  if (items.length === 0) {
    return (
      <div className="min-h-screen bg-neutral-50 flex flex-col items-center justify-center py-20 px-4">
        {syncNotice && <div className="max-w-xl w-full mb-6">{syncNotice}</div>}
        {migrationNoticeCard && <div className="max-w-xl w-full mb-6">{migrationNoticeCard}</div>}
        <EmptyCart />
      </div>
    );
  }

  /* ───────── Main Cart ───────── */

  return (
    <div className="min-h-screen bg-gray-50 pb-20">

      {/* ── Hero Header ── */}
      <CartHero subtitle={`${items.length} items${summary ? ` · ${formatMoney(summary.subtotal)}` : ''}`} />

      {/* ── Content ── */}
      <div className="max-w-[1400px] mx-auto px-4 sm:px-6 lg:px-8 py-12 grid lg:grid-cols-12 gap-8 lg:gap-12 pl-safe pr-safe">

        {/* LEFT — Items */}
        <div className="lg:col-span-8 flex flex-col gap-6">

          {/* Cart Migration Pending Synchronization Notice */}
          {syncNotice}

          {/* Guest Cart Partial Migration Notice */}
          {migrationNoticeCard}

          {/* Price Change Notice */}
          {hasPriceChanges && (
            <PriceChangeNotice isAccepting={actions.isAcknowledgingPrices} onAccept={actions.handleAcknowledgePrices} />
          )}

          {/* Unavailable Items Notice */}
          {hasUnavailableItems && <UnavailableNotice onRemove={actions.handleRemoveUnavailable} />}

          {/* Free shipping */}
          <FreeShippingBanner summary={summary} status={shipping} />

          {/* Items List */}
          <div className="space-y-4">
            {items.map(item => (
              <CartLine
                key={item.id}
                item={item}
                isRemoving={actions.removingId === item.id}
                isUpdating={actions.updatingId === item.id}
                isBusy={isLoading || isMigrationPending}
                isMigrationPending={isMigrationPending}
                canMoveToWishlist={isAuthenticated}
                onRemove={() => actions.handleRemove(item.id, item.product_name)}
                onMoveToWishlist={() => actions.moveToWishlist(item.id, item.product_id)}
                onQuantityChange={(quantity) => actions.handleQtyUpdate(item.id, quantity)}
              />
            ))}
          </div>

          {/* Continue Shopping */}
          <div className="mt-4 hidden lg:block">
            <Link to={ROUTES.PRODUCTS} className="inline-flex px-6 py-3 border-2 border-neutral-200 hover:border-primary-500 hover:bg-primary-50 text-neutral-700 hover:text-primary-700 font-bold rounded-xl transition-all items-center gap-2">
              ← Continue Shopping
            </Link>
          </div>
          <div className="mt-2 block lg:hidden w-full">
            <Link to={ROUTES.PRODUCTS} className="block w-full px-6 py-3.5 border-2 border-neutral-200 hover:border-primary-500 hover:bg-primary-50 text-neutral-700 hover:text-primary-700 font-bold rounded-2xl transition-all text-center">
              Continue Shopping
            </Link>
          </div>

        </div>

        {/* RIGHT — Summary */}
        <div className="lg:col-span-4 block mt-8 lg:mt-0">
          <CartSummaryPanel
            summary={summary}
            pricingFailed={pricingFailed}
            onRetryPricing={retryPricing}
            itemCount={items.length}
            hasUnavailableItems={hasUnavailableItems}
            hasPriceChanges={hasPriceChanges}
          />
        </div>

      </div>

      <ConfirmDialog
        isOpen={actions.isConfirmModalOpen}
        onClose={actions.cancelRemove}
        onConfirm={actions.confirmRemove}
        title="Remove Item"
        message={`Remove "${actions.itemToRemove?.name}" from your cart?`}
        confirmText="Remove"
        variant="danger"
        isLoading={actions.removingId !== null}
      />
    </div>
  );
}
