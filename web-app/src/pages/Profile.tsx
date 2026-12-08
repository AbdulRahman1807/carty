import { useState } from 'react';
import type { Order } from '../api/order';
import AccountHeader from '../components/account/AccountHeader';
import AccountTabs from '../components/account/AccountTabs';
import AddressesTab from '../components/account/AddressesTab';
import OrdersTab from '../components/account/OrdersTab';
import ProfileTab from '../components/account/ProfileTab';
import WishlistTab from '../components/account/WishlistTab';
import AddressFormModal from '../components/address/AddressFormModal';
import ReturnRequestModal from '../components/orders/ReturnRequestModal';
import ConfirmDialog from '../components/ui/ConfirmDialog';
import { useAuth } from '../contexts/useAuth';
import { useAccountTab } from '../hooks/useAccountTab';
import { useAddressBook } from '../hooks/useAddressBook';
import { useBuyAgain } from '../hooks/useBuyAgain';
import { useCancelOrder } from '../hooks/useCancelOrder';
import { useCustomerOrders } from '../hooks/useCustomerOrders';
import { useProfileEdit } from '../hooks/useProfileEdit';
import { useResumePayment } from '../hooks/useResumePayment';
import { useWishlistProducts } from '../hooks/useWishlistProducts';

/**
 * The customer's account: their details, orders, wishlist and saved addresses, a tab each. This is
 * the page that holds the state (so what is open on a tab is still open when the customer comes
 * back to it); the tabs in components/account only show it.
 */
export default function Profile() {
  const { user, updateUser } = useAuth();
  const { activeTab, setActiveTab } = useAccountTab();

  const profile = useProfileEdit(user, updateUser);
  const orders = useCustomerOrders(activeTab === 'orders');
  const cancelOrder = useCancelOrder(orders.reload);
  const buyAgain = useBuyAgain();
  const payment = useResumePayment(orders.reload);
  const [returnOrder, setReturnOrder] = useState<Order | null>(null);
  const wishlist = useWishlistProducts(activeTab === 'wishlist');
  const addressBook = useAddressBook(activeTab === 'addresses');

  if (!user) return null;

  return (
    <div className="min-h-screen bg-gray-50 pb-20">

      <AccountHeader user={user} />
      <AccountTabs activeTab={activeTab} onChange={setActiveTab} />

      <div className="max-w-[1400px] mx-auto px-4 sm:px-6 lg:px-8 py-8 lg:py-12">
        <div className="max-w-7xl mx-auto">
          <div className="min-w-0">
            {activeTab === "profile" && <ProfileTab user={user} edit={profile} />}

            {activeTab === "orders" && (
              <OrdersTab
                orders={orders.orders}
                loading={orders.loading}
                expandedIds={orders.expandedIds}
                onToggle={orders.toggleExpanded}
                actions={{
                  payingOrderId: payment.payingOrderId,
                  onPay: payment.resumePayment,
                  reorderingId: buyAgain.reorderingId,
                  onBuyAgain: buyAgain.buyAgain,
                  cancellingId: cancelOrder.cancellingId,
                  onCancel: cancelOrder.ask,
                  onRequestReturn: setReturnOrder,
                }}
              />
            )}

            {activeTab === "wishlist" && <WishlistTab products={wishlist.products} loading={wishlist.loading} />}

            {activeTab === "addresses" && (
              <AddressesTab
                addresses={addressBook.addresses}
                loading={addressBook.loading}
                deletingId={addressBook.deletingId}
                onAdd={addressBook.startAdding}
                onEdit={addressBook.startEditing}
                onSetDefault={addressBook.setDefault}
                onDelete={addressBook.remove}
              />
            )}
          </div>
        </div>
      </div>

      <AddressFormModal
        isOpen={addressBook.isEditorOpen}
        onClose={addressBook.closeEditor}
        onSave={addressBook.save}
        initialAddress={addressBook.editing}
      />

      {returnOrder?.return_options && (
        <ReturnRequestModal
          key={returnOrder.id}
          isOpen
          order={{ ...returnOrder, return_options: returnOrder.return_options }}
          onClose={() => setReturnOrder(null)}
          onRequested={orders.reload}
        />
      )}

      <ConfirmDialog
        isOpen={cancelOrder.isQuestionOpen}
        onClose={cancelOrder.dismiss}
        onConfirm={cancelOrder.confirm}
        title="Cancel Order"
        message="Are you sure you want to cancel this order? This action cannot be undone."
        confirmText="Cancel Order"
        cancelText="Keep Order"
        variant="danger"
        isLoading={cancelOrder.cancellingId !== null}
      />
    </div>
  );
}
