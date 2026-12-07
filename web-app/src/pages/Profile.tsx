import { useState, useEffect } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router';
import ChangePasswordForm from '../components/auth/ChangePasswordForm';
import {
  User, Package, Heart, ChevronDown, ChevronUp, Mail, Pencil, Check, X, Image as ImageIcon, CreditCard, MapPin,
  Trash2, Plus, Undo2
} from 'lucide-react';

import { useAuth } from '../contexts/useAuth';
import { useStorefront } from '../contexts/useStorefront';
import { useCart } from '../contexts/useCart';
import { cartService } from '../services/cartService';
import { ROUTES, getOrderConfirmationRoute } from '../config/routes.constants';
import { toast } from 'react-toastify/unstyled';
import { orderService } from '../services/orderService';
import { OrderRowSkeleton } from '../components/ui/Skeleton';
import { wishlistApi } from '../api/wishlist';
import ProductCard from '../components/ProductCard';
import type { Product } from '../types/product';
import { addWishlistListener, getWishlist } from '../utils/wishlist';
import ConfirmDialog from '../components/ui/ConfirmDialog';
import Input from '../components/ui/Input';
import UserAPI from '../api/users';
import PaymentAPI, { loadRazorpayScript } from '../api/payment';
import { addressService, Address, AddressPayload } from '../services/addressService';
import AddressFormModal from '../components/address/AddressFormModal';
import { getFlagEmoji } from '../utils/flags';
import { includedGstNote, isTaxInclusive } from '../utils/tax';
import ReturnRequestModal from '../components/orders/ReturnRequestModal';
import OrderReturnSummary from '../components/orders/OrderReturnSummary';
import { formatMoney, toPaise } from '../lib/money';
import type { RazorpaySuccessResponse } from '../types/razorpay';
import type { Order, OrderItem } from '../api/order';
import { apiErrorMessage } from '../utils/apiError';
import { firstImage, thumbnailUrl } from '../utils/images';

type Tab = 'profile' | 'orders' | 'wishlist' | 'addresses';

const TAB_META: Record<Tab, { icon: typeof User; label: string }> = {
  profile: { icon: User, label: 'Profile' },
  orders: { icon: Package, label: 'Orders' },
  wishlist: { icon: Heart, label: 'Wishlist' },
  addresses: { icon: MapPin, label: 'Addresses' },
};

const ORDER_STATUS_COLORS: Record<string, string> = {
  pending: 'bg-amber-50 text-amber-700 border-amber-200',
  processing: 'bg-primary-50 text-primary-700 border-primary-200',
  shipped: 'bg-blue-50 text-blue-700 border-blue-200',
  delivered: 'bg-emerald-50 text-emerald-700 border-emerald-200',
  cancelled: 'bg-red-50 text-red-700 border-red-200',
  return_requested: 'bg-amber-50 text-amber-700 border-amber-200',
  return_approved: 'bg-blue-50 text-blue-700 border-blue-200',
  returned: 'bg-neutral-50 text-neutral-600 border-neutral-200',
};

/** Order statuses as customers read them ("return_requested" → "Return requested"). */
const orderStatusLabel = (status: string) => {
  const text = (status || '').replace(/_/g, ' ');
  return text.charAt(0).toUpperCase() + text.slice(1);
};

const getOrderItemImage = (item: OrderItem) => thumbnailUrl(firstImage(item.product?.images)) ?? null;

/** The account tab named in the URL (?tab=orders), or the profile. */
const tabFromSearchParams = (searchParams: URLSearchParams): Tab => {
  const tab = searchParams.get('tab');
  return tab && tab in TAB_META ? (tab as Tab) : 'profile';
};

export default function Profile() {
  const { user, updateUser } = useAuth();
  const { config: storefront } = useStorefront();
  const [searchParams, setSearchParams] = useSearchParams();
  const navigate = useNavigate();
  const { refreshCart } = useCart();
  const [reorderingId, setReorderingId] = useState<number | null>(null);

  const initialTab = tabFromSearchParams(searchParams);
  const [activeTab, setActiveTab] = useState<Tab>(initialTab);

  const [orders, setOrders] = useState<Order[]>([]);
  const [ordersLoading, setOrdersLoading] = useState(false);
  const [wishlistProducts, setWishlistProducts] = useState<Product[]>([]);
  const [wishlistLoading, setWishlistLoading] = useState(false);
  const [expandedOrders, setExpandedOrders] = useState<number[]>([]);

  const [cancellingId, setCancellingId] = useState<number | null>(null);
  const [payingOrderId, setPayingOrderId] = useState<number | null>(null);
  const [isConfirmModalOpen, setIsConfirmModalOpen] = useState(false);
  const [orderToCancel, setOrderToCancel] = useState<number | null>(null);
  const [returnOrder, setReturnOrder] = useState<Order | null>(null);
  const [isEditingProfile, setIsEditingProfile] = useState(false);
  const [isSavingProfile, setIsSavingProfile] = useState(false);
  const [profileForm, setProfileForm] = useState({ name: '', email: '' });
  const [profileErrors, setProfileErrors] = useState<{ name?: string; email?: string }>({});

  const [addresses, setAddresses] = useState<Address[]>([]);
  const [addressesLoading, setAddressesLoading] = useState(false);
  const [isAddressModalOpen, setIsAddressModalOpen] = useState(false);
  const [editingAddress, setEditingAddress] = useState<Address | null>(null);
  const [deletingAddressId, setDeletingAddressId] = useState<number | null>(null);

  useEffect(() => {
    setSearchParams({ tab: activeTab });
  }, [activeTab, setSearchParams]);

  useEffect(() => {
    const nextTab = tabFromSearchParams(searchParams);
    setActiveTab((current) => (current === nextTab ? current : nextTab));
  }, [searchParams]);

  const fetchOrders = async () => {
    setOrdersLoading(true);

    try {
      const res = await orderService.getOrders();

      if (res.success) {
        setOrders(res.data?.data || []);
      }

    } catch {
      toast.error("Failed to load orders");

    } finally {
      setOrdersLoading(false);
    }
  };

  const fetchAddresses = async () => {
    setAddressesLoading(true);
    try {
      const res = await addressService.getAddresses();
      if (res.success && res.data) {
        setAddresses(res.data);
      }
    } catch {
      toast.error("Failed to load saved addresses");
    } finally {
      setAddressesLoading(false);
    }
  };

  useEffect(() => {
    if (activeTab === "orders") {
      fetchOrders();
    }
    if (activeTab === "wishlist") {
      fetchWishlist();
    }
    if (activeTab === "addresses") {
      fetchAddresses();
    }
  }, [activeTab]);

  const handleSaveAddress = async (payload: AddressPayload) => {
    try {
      if (editingAddress) {
        const res = await addressService.updateAddress(editingAddress.id, payload);
        if (res.success) {
          toast.success("Address updated successfully");
          fetchAddresses();
          return true;
        }
      } else {
        const res = await addressService.createAddress(payload);
        if (res.success) {
          toast.success("Address added successfully");
          fetchAddresses();
          return true;
        }
      }
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, "Failed to save address"));
      return false;
    }
  };

  const handleSetDefaultAddress = async (id: number) => {
    try {
      const res = await addressService.setDefaultAddress(id);
      if (res.success) {
        toast.success("Default address updated");
        fetchAddresses();
      }
    } catch {
      toast.error("Failed to set default address");
    }
  };

  const handleDeleteAddress = async (id: number) => {
    if (!window.confirm("Are you sure you want to delete this address?")) return;
    setDeletingAddressId(id);
    try {
      const res = await addressService.deleteAddress(id);
      if (res.success) {
        toast.success("Address deleted");
        fetchAddresses();
      }
    } catch {
      toast.error("Failed to delete address");
    } finally {
      setDeletingAddressId(null);
    }
  };

  const fetchWishlist = async () => {
    setWishlistLoading(true);
    try {
      const { data } = await wishlistApi.list();
      setWishlistProducts(data ?? []);
    } catch {
      toast.error("Failed to load wishlist");
    } finally {
      setWishlistLoading(false);
    }
  };

  const handleBuyAgain = async (order: Order) => {
    setReorderingId(order.id);
    try {
      const res = await cartService.reorder(order.id);
      const { added = [], skipped = [] } = res.data ?? {};
      await refreshCart();
      if (added.length === 0) {
        toast.error(skipped.length ? `Nothing could be added: ${skipped.map((line) => `${line.product_name} (${line.reason})`).join('; ')}` : 'Nothing could be added.');
        return;
      }
      if (skipped.length) {
        toast.warning(`Added what we could. ${skipped.map((line) => `${line.product_name}${line.variant_name ? ` (${line.variant_name})` : ''}: ${line.reason}`).join('; ')}`);
      } else {
        toast.success('Added to your cart');
      }
      navigate(ROUTES.CART);
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, "Couldn't add this order to your cart"));
    } finally {
      setReorderingId(null);
    }
  };

  const handleResumePayment = async (orderToPay: Order) => {
    if (!orderToPay || payingOrderId === orderToPay.id) return;
    setPayingOrderId(orderToPay.id);

    try {
      const paymentRes = await PaymentAPI.createOrder(orderToPay.id);
      if (!paymentRes.success || !paymentRes.data) {
        toast.error(paymentRes.message || "Failed to initialize payment gateway. Please try again.");
        fetchOrders();
        return;
      }

      const paymentData = paymentRes.data;

      const isLoaded = await loadRazorpayScript();
      if (!isLoaded || !window.Razorpay) {
        toast.error("Unable to load payment gateway script. Please check your connection.");
        return;
      }

      const rzp = new window.Razorpay({
        key: paymentData.key_id,
        amount: paymentData.amount,
        currency: paymentData.currency,
        name: storefront?.store_name || "Carty Store",
        description: `Order #${paymentData.order_number}`,
        order_id: paymentData.razorpay_order_id,
        prefill: {
          name: orderToPay.shipping_address?.full_name || user?.name || "",
          email: orderToPay.shipping_address?.email || user?.email || "",
          contact: orderToPay.shipping_address?.phone || "",
        },
        theme: {
          color: storefront?.colors?.primary || "#4f46e5",
        },
        handler: async (response: RazorpaySuccessResponse) => {
          try {
            const verifyRes = await PaymentAPI.verify({
              order_id: paymentData.order_id,
              razorpay_order_id: response.razorpay_order_id,
              razorpay_payment_id: response.razorpay_payment_id,
              razorpay_signature: response.razorpay_signature,
            });

            if (verifyRes.success) {
              toast.success("🎉 Payment verified successfully and order confirmed!");
            } else {
              toast.warning("Payment is being reviewed by the merchant.");
            }
            await fetchOrders();
          } catch {
            toast.error("Payment verification failed. Please refresh order status.");
            await fetchOrders();
          }
        },
        modal: {
          ondismiss: () => {
            toast.info("Payment window was dismissed.");
          },
        },
      });

      rzp.open();
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, "Could not initiate payment."));
    } finally {
      setPayingOrderId(null);
    }
  };

  useEffect(() => {
    if (activeTab !== "wishlist") return;
    // A product un-hearted here leaves the grid at once; the list is read from the server only
    // when the tab opens.
    return addWishlistListener(() => {
      const saved = getWishlist();
      setWishlistProducts((current) => current.filter((product) => saved.has(String(product.id))));
    });
  }, [activeTab]);

  useEffect(() => {
    if (!user) return;
    setProfileForm({
      name: user.name || '',
      email: user.email || '',
    });
    setProfileErrors({});
  }, [user]);

  if (!user) return null;

  const validateProfileForm = () => {
    const nextErrors: { name?: string; email?: string } = {};

    if (!profileForm.name.trim()) {
      nextErrors.name = 'Name is required';
    }

    setProfileErrors(nextErrors);
    return Object.keys(nextErrors).length === 0;
  };

  const resetProfileEdit = () => {
    setProfileForm({
      name: user.name || '',
      email: user.email || '',
    });
    setProfileErrors({});
    setIsEditingProfile(false);
  };

  const handleProfileSave = async () => {
    if (!validateProfileForm()) return;

    setIsSavingProfile(true);
    try {
      const response = await UserAPI.update(Number(user.id), {
        name: profileForm.name.trim(),
      });

      if (!response.success || !response.data) {
        toast.error(response.message || 'Failed to update profile');
        return;
      }

      updateUser({
        ...user,
        name: response.data.name || profileForm.name.trim(),
        email: response.data.email_address || user.email,
        phone: response.data.phone_number || user.phone,
        role: response.data.role || user.role,
        createdAt: response.data.created_at || user.createdAt,
      });
      setIsEditingProfile(false);
      setProfileErrors({});
      toast.success('Profile updated successfully');
    } catch (error: unknown) {
      toast.error(apiErrorMessage(error, 'Failed to update profile'));
    } finally {
      setIsSavingProfile(false);
    }
  };

  const handleCancelOrder = (orderId: number) => {
    setOrderToCancel(orderId);
    setIsConfirmModalOpen(true);
  };

  const confirmCancelOrder = async () => {
    if (!orderToCancel) return;

    setCancellingId(orderToCancel);

    try {
      const res = await orderService.cancelOrder(orderToCancel);

      if (res.success) {
        toast.success("Order cancelled successfully");
        setIsConfirmModalOpen(false);
        fetchOrders();
      } else {
        toast.error(res.message || "Failed to cancel order");
        setIsConfirmModalOpen(false);
      }

    } catch (error: unknown) {
      toast.error(apiErrorMessage(error, "Failed to cancel order"));

    } finally {
      setCancellingId(null);
      setOrderToCancel(null);
    }
  };

  const toggleOrderDetails = (orderId: number) => {
    setExpandedOrders((current) =>
      current.includes(orderId)
        ? current.filter((id) => id !== orderId)
        : [...current, orderId]
    );
  };

  return (
    <div className="min-h-screen bg-gray-50 pb-20">

      {/* ── Hero / Header ── */}
      <div className="relative overflow-hidden bg-gradient-to-br from-neutral-900 via-primary-950 to-neutral-900 text-white shadow-md">
        <div className="absolute -top-16 -right-16 w-80 h-80 bg-primary-600/20 rounded-full blur-3xl pointer-events-none" />
        <div className="absolute bottom-0 left-1/4 w-64 h-64 bg-accent-500/10 rounded-full blur-2xl pointer-events-none" />
        <div className="relative max-w-[1400px] mx-auto px-6 lg:px-8 py-10 sm:py-14">
          <div className="flex items-center gap-4 sm:gap-6">
            <div className="w-14 h-14 sm:w-20 sm:h-20 bg-white/10 backdrop-blur-md border border-white/10 rounded-2xl sm:rounded-3xl flex items-center justify-center text-2xl sm:text-4xl font-display font-bold text-white shadow-inner">
              {user.name?.charAt(0)?.toUpperCase() || 'U'}
            </div>
            <div>
              <h1 className="text-3xl sm:text-5xl font-display font-bold tracking-tight text-white mb-1">
                My Account
              </h1>
              <p className="text-primary-100/80 text-sm sm:text-lg font-medium">{user.email}</p>
            </div>
          </div>
        </div>
      </div>

      {/* ── Tabs Navigation ── */}
      <div className="bg-white border-b border-neutral-200 sticky top-16 z-40 shadow-sm overflow-x-auto hide-scrollbar">
        <div className="max-w-[1400px] mx-auto px-4 sm:px-6 lg:px-8">
          <div className="flex gap-6 sm:gap-10 min-w-max">
            {(Object.keys(TAB_META) as Tab[]).map((tabKey) => {
              const { icon: TabIcon, label } = TAB_META[tabKey];
              const isActive = activeTab === tabKey;
              return (
                <button
                  key={tabKey}
                  onClick={() => setActiveTab(tabKey)}
                  className={`flex items-center gap-2 py-4 border-b-2 font-bold text-sm transition-all whitespace-nowrap ${isActive
                    ? 'border-primary-600 text-primary-700'
                    : 'border-transparent text-neutral-500 hover:text-neutral-900 hover:border-neutral-300'
                    }`}
                >
                  <TabIcon className={`w-4 h-4 sm:w-5 sm:h-5 ${isActive ? 'text-primary-600' : 'text-neutral-400'}`} />
                  {label}
                </button>
              );
            })}
          </div>
        </div>
      </div>

      <div className="max-w-[1400px] mx-auto px-4 sm:px-6 lg:px-8 py-8 lg:py-12">
        <div className="max-w-7xl mx-auto">
          <div className="min-w-0">
            {activeTab === "profile" && (
              <div className="bg-white border border-neutral-100 rounded-3xl shadow-lg shadow-neutral-200/40 overflow-hidden animate-fade-in">
                <div className="px-6 sm:px-8 py-8 border-b border-neutral-100 bg-neutral-50/50 flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
                  <div>
                    <h2 className="text-2xl font-display font-bold text-neutral-900">Personal Information</h2>
                    <p className="text-sm text-neutral-500 mt-1">
                      Manage your account details and profile information.
                    </p>
                  </div>
                  <div className="flex items-center gap-3">
                    {isEditingProfile ? (
                      <>
                        <button
                          type="button"
                          onClick={resetProfileEdit}
                          disabled={isSavingProfile}
                          className="inline-flex items-center justify-center gap-2 rounded-xl border border-neutral-200 bg-white px-4 py-2.5 text-sm font-bold text-neutral-700 transition-colors hover:bg-neutral-50 disabled:cursor-not-allowed disabled:opacity-60"
                        >
                          <X className="w-4 h-4" />
                          Cancel
                        </button>
                        <button
                          type="button"
                          onClick={handleProfileSave}
                          disabled={isSavingProfile}
                          className="inline-flex items-center justify-center gap-2 rounded-xl bg-gradient-to-r from-primary-600 to-accent-600 px-4 py-2.5 text-sm font-bold text-white shadow-md transition-all hover:from-primary-500 hover:to-accent-500 disabled:cursor-not-allowed disabled:opacity-60"
                        >
                          <Check className="w-4 h-4" />
                          {isSavingProfile ? 'Saving...' : 'Save changes'}
                        </button>
                      </>
                    ) : (
                      <button
                        type="button"
                        onClick={() => setIsEditingProfile(true)}
                        className="inline-flex items-center justify-center gap-2 rounded-xl border border-primary-200 bg-white px-4 py-2.5 text-sm font-bold text-primary-700 transition-colors hover:bg-primary-50"
                      >
                        <Pencil className="w-4 h-4" />
                        Edit profile
                      </button>
                    )}
                  </div>
                </div>

                <div className="px-6 sm:px-8 py-8 grid grid-cols-1 md:grid-cols-2 gap-6">
                  <div className="rounded-2xl border border-neutral-100 bg-white shadow-sm px-6 py-5 hover:border-primary-200 transition-colors">
                    <p className="text-xs font-bold uppercase tracking-widest text-primary-600/60 mb-1 flex items-center gap-2">
                      <User className="w-4 h-4" /> Full Name
                    </p>
                    {isEditingProfile ? (
                      <Input
                        value={profileForm.name}
                        onChange={(e) => {
                          setProfileForm((current) => ({ ...current, name: e.target.value }));
                          setProfileErrors((current) => ({ ...current, name: undefined }));
                        }}
                        error={profileErrors.name}
                        placeholder="Enter your full name"
                        leftIcon={<User className="w-4 h-4" />}
                        className="mt-2 h-12 rounded-xl border-neutral-200 bg-neutral-50/60 font-medium text-neutral-900"
                      />
                    ) : (
                      <p className="text-lg font-bold text-neutral-900">{user.name || 'Not provided'}</p>
                    )}
                  </div>
                  <div className={`rounded-2xl border border-neutral-100 bg-white shadow-sm px-6 py-5 transition-colors ${isEditingProfile ? 'opacity-80 bg-neutral-50/50' : 'hover:border-primary-200'}`}>
                    <p className="text-xs font-bold uppercase tracking-widest text-primary-600/60 mb-1">
                      Email Address {isEditingProfile && <span className="text-neutral-400 capitalize normal-case text-[10px] ml-1">(Read-only)</span>}
                    </p>
                    <p className="text-lg font-bold text-neutral-900 flex items-center gap-2">
                      <Mail className="w-4 h-4 text-neutral-400" />
                      {user.email || 'Not provided'}
                    </p>
                  </div>
                  <div className="rounded-2xl border border-neutral-100 bg-white shadow-sm px-6 py-5 hover:border-primary-200 transition-colors">
                    <p className="text-xs font-bold uppercase tracking-widest text-primary-600/60 mb-1">Phone Number</p>
                    <p className="text-lg font-bold text-neutral-900">{user.phone || 'Not provided'}</p>
                  </div>
                  <div className="rounded-2xl border border-neutral-100 bg-white shadow-sm px-6 py-5 hover:border-primary-200 transition-colors">
                    <p className="text-xs font-bold uppercase tracking-widest text-primary-600/60 mb-1">Account Role</p>
                    <p className="text-lg font-bold text-neutral-900 capitalize">{user.role}</p>
                  </div>
                  <div className="rounded-2xl border border-neutral-100 bg-neutral-900 px-6 py-5 md:col-span-2">
                    <p className="text-xs font-bold uppercase tracking-widest text-neutral-400 mb-1">Member Since</p>
                    <p className="text-xl font-display font-bold text-white">
                      {new Date(user.createdAt).toLocaleDateString("en-IN", {
                        day: "numeric",
                        month: "long",
                        year: "numeric",
                      })}
                    </p>
                  </div>
                </div>
              </div>
            )}

            {activeTab === "profile" && (
              <div className="mt-6 bg-white border border-neutral-100 rounded-3xl shadow-lg shadow-neutral-200/40 px-6 sm:px-8 py-8 animate-fade-in">
                <h2 className="text-2xl font-display font-bold text-neutral-900">Password</h2>
                <p className="text-sm text-neutral-500 mt-1 mb-6">
                  Change your password. You'll stay signed in here and be signed out everywhere else.
                </p>
                <ChangePasswordForm user={user} />
              </div>
            )}

            {activeTab === "orders" && (
              <div className="space-y-4 animate-fade-in">

                <div className="bg-white border border-neutral-100 rounded-3xl shadow-lg shadow-neutral-200/40 overflow-hidden">
                  <div className="px-4 sm:px-6 lg:px-8 py-6">

                    {ordersLoading ? (
                      <div className="space-y-4">
                        {[0, 1, 2].map(i => (
                          <OrderRowSkeleton key={i} />
                        ))}
                      </div>
                    ) : orders.length === 0 ? (
                      <div className="text-center py-20 px-4">
                        <div className="w-20 h-20 bg-primary-50 rounded-full flex items-center justify-center mx-auto mb-6">
                          <Package className="w-10 h-10 text-primary-400" />
                        </div>
                        <h4 className="text-2xl font-display font-bold text-neutral-900 mb-3">
                          No orders yet
                        </h4>
                        <p className="text-neutral-500 mb-8 max-w-sm mx-auto">
                          When you place an order, it will appear here so you can track its progress securely.
                        </p>
                        <Link to={ROUTES.PRODUCTS}>
                          <button className="px-8 py-3.5 bg-gradient-to-r from-primary-600 to-accent-600 hover:from-primary-500 hover:to-accent-500 text-white rounded-2xl font-bold transition-all shadow-md">
                            Start Shopping
                          </button>
                        </Link>
                      </div>
                    ) : (
                      <div className="space-y-6">
                        {orders.map((order) => {
                          const statusClass =
                            ORDER_STATUS_COLORS[order.status?.toLowerCase?.()] ??
                            "bg-neutral-50 text-neutral-600 border-neutral-200";
                          const isExpanded = expandedOrders.includes(order.id);
                          const firstItem = order.order_items?.[0];
                          const previewImage = getOrderItemImage(firstItem);

                          return (
                            <div
                              key={order.id}
                              className={`border rounded-3xl p-5 sm:p-6 transition-all duration-300 ${isExpanded ? 'border-primary-200 shadow-md bg-white' : 'border-neutral-100 bg-white hover:border-primary-100 hover:shadow-sm'}`}
                            >

                              <div className="flex flex-col sm:flex-row sm:items-start justify-between gap-4 mb-4">
                                <button
                                  type="button"
                                  onClick={() => toggleOrderDetails(order.id)}
                                  className="flex flex-1 items-start gap-4 text-left sm:pr-4"
                                >
                                  <div className="w-16 h-16 sm:w-20 sm:h-20 rounded-2xl overflow-hidden border border-neutral-200 bg-neutral-50 shadow-sm flex items-center justify-center shrink-0">
                                    {previewImage ? (
                                      <img
                                        src={previewImage}
                                        alt={firstItem?.product_name || 'Ordered product'}
                                        className="w-full h-full object-cover"
                                      />
                                    ) : (
                                      <ImageIcon className="w-7 h-7 text-neutral-300" />
                                    )}
                                  </div>
                                  <div className="min-w-0">
                                    <p className="font-display font-bold text-lg text-neutral-900 break-words">
                                      Order #{order.order_number}
                                    </p>
                                    {firstItem?.product_name && (
                                      <p className="mt-1 text-sm font-medium text-neutral-500 truncate">
                                        {firstItem.product_name}
                                        {order.order_items?.length > 1 ? ` +${order.order_items.length - 1} more item${order.order_items.length - 1 > 1 ? 's' : ''}` : ''}
                                      </p>
                                    )}
                                    <p className="mt-2 flex items-center gap-1.5 text-xs text-primary-600 font-bold bg-primary-50 w-fit px-2.5 py-1 rounded-lg">
                                      {isExpanded ? <ChevronUp className="w-3.5 h-3.5" /> : <ChevronDown className="w-3.5 h-3.5" />}
                                      {isExpanded ? 'Hide items' : 'View structured items'}
                                    </p>
                                  </div>
                                </button>

                                <div className="flex items-center gap-3 self-start sm:self-auto">
                                  <span className={`inline-flex items-center px-3 py-1 text-xs font-bold rounded-xl border uppercase tracking-wider ${statusClass}`}>
                                    {orderStatusLabel(order.status)}
                                  </span>
                                </div>
                              </div>

                              <div className="flex items-center justify-between border-t border-neutral-100 pt-4 mt-2">
                                <div className="flex flex-col sm:flex-row sm:items-center gap-1 sm:gap-4 text-xs font-medium text-neutral-500">
                                  <span className="text-base text-neutral-900">
                                    Total: <span className="font-bold text-xl ml-1">{formatMoney(order.total)}</span>
                                  </span>
                                  {toPaise(order.amount_due_on_delivery) > 0 && (
                                    <span className="sm:border-l sm:border-neutral-200 sm:pl-4 text-emerald-700 font-semibold">
                                      Cash on delivery: pay {formatMoney(order.amount_due_on_delivery)} when it arrives
                                    </span>
                                  )}
                                  {order.created_at && (
                                    <span className="sm:border-l sm:border-neutral-200 sm:pl-4">
                                      {new Date(order.created_at).toLocaleDateString("en-IN", {
                                        day: "numeric",
                                        month: "long",
                                        year: "numeric"
                                      })}
                                    </span>
                                  )}
                                </div>

                                <div className="flex items-center gap-2">
                                  {/* The order's own page: its summary, tracking and invoice. */}
                                  <Link
                                    to={getOrderConfirmationRoute(order.order_number)}
                                    className="inline-flex items-center gap-1.5 text-xs font-bold text-neutral-700 bg-neutral-100 hover:bg-neutral-200 px-4 py-2 rounded-xl transition-colors"
                                  >
                                    View order
                                  </Link>
                                  {/* Payment Resumption Button: strictly for non-expired pending & unpaid orders */}
                                  {(() => {
                                    const isExpired = Boolean(
                                      order.is_expired ||
                                      (order.expires_at && new Date(order.expires_at) <= new Date())
                                    );
                                    if (order.status === "pending" && order.payment_status === "unpaid") {
                                      if (isExpired) {
                                        return (
                                          <span className="inline-flex items-center text-xs font-semibold text-neutral-500 bg-neutral-100 px-3 py-1.5 rounded-xl">
                                            Expired
                                          </span>
                                        );
                                      }
                                      return (
                                        <button
                                          type="button"
                                          disabled={payingOrderId === order.id}
                                          onClick={() => handleResumePayment(order)}
                                          className="inline-flex items-center gap-1.5 text-xs font-bold text-white bg-indigo-600 hover:bg-indigo-500 px-4 py-2 rounded-xl transition-colors shadow-sm disabled:opacity-50"
                                        >
                                          <CreditCard className="w-3.5 h-3.5" />
                                          {payingOrderId === order.id ? "Launching..." : "Complete Payment Now"}
                                        </button>
                                      );
                                    }
                                    return null;
                                  })()}

                                  {order.status === "delivered" && (
                                    <button
                                      type="button"
                                      disabled={reorderingId === order.id}
                                      onClick={() => handleBuyAgain(order)}
                                      className="inline-flex items-center gap-1.5 text-xs font-bold text-neutral-800 bg-neutral-100 hover:bg-neutral-200 px-4 py-2 rounded-xl transition-colors disabled:opacity-50"
                                    >
                                      {reorderingId === order.id ? "Adding..." : "Buy again"}
                                    </button>
                                  )}
                                  {order.return_options?.eligible && (
                                    <button
                                      type="button"
                                      onClick={() => setReturnOrder(order)}
                                      className="inline-flex items-center gap-1.5 text-xs font-bold text-primary-700 bg-primary-50 hover:bg-primary-100 px-4 py-2 rounded-xl transition-colors"
                                    >
                                      <Undo2 className="w-3.5 h-3.5" />
                                      Request return
                                    </button>
                                  )}
                                  {order.status === "delivered" && !order.return_options?.eligible && order.return_options?.deadline && new Date(order.return_options.deadline) < new Date() && (
                                    <span className="text-xs text-neutral-500">
                                      Returns closed {new Date(order.return_options.deadline).toLocaleDateString("en-IN", { day: "numeric", month: "short" })}
                                    </span>
                                  )}

                                  {/* An unpaid online checkout, or a cash-on-delivery order not yet shipped, can be cancelled. */}
                                  {((order.status === "pending" && !(order.is_expired || (order.expires_at && new Date(order.expires_at) <= new Date()))) ||
                                    (order.payment_method === "cash_on_delivery" && ["confirmed", "processing"].includes(order.status))) && (
                                    <button
                                      disabled={cancellingId === order.id}
                                      onClick={() => handleCancelOrder(order.id)}
                                      className="text-xs font-bold text-red-600 hover:text-red-700 bg-red-50 hover:bg-red-100 px-4 py-2 rounded-xl transition-colors disabled:opacity-50"
                                    >
                                      {cancellingId === order.id
                                        ? "Cancelling..."
                                        : "Cancel Order"}
                                    </button>
                                  )}
                                </div>
                              </div>

                              {isExpanded && (
                                <div className="mt-5 border-t border-neutral-100 pt-5 space-y-4 animate-fade-in">
                                  {order.shipping_address && (
                                    <div className="bg-neutral-50 rounded-2xl p-4 border border-neutral-100 text-xs text-neutral-600">
                                      <p className="font-bold text-neutral-900 flex items-center gap-1.5 mb-1">
                                        <MapPin className="w-3.5 h-3.5 text-primary-600" /> Delivery Address
                                      </p>
                                      <p className="font-semibold text-neutral-800">{order.shipping_address.full_name}</p>
                                      {order.shipping_address.phone && <p>📞 {order.shipping_address.phone}</p>}
                                      <p>{order.shipping_address.address}</p>
                                      <p>{[order.shipping_address.city, order.shipping_address.state].filter(Boolean).join(", ")} - {order.shipping_address.zip_code}</p>
                                    </div>
                                  )}

                                  <div>
                                    <p className="text-xs font-bold uppercase tracking-widest text-neutral-400 mb-3 px-1">
                                      Ordered Items
                                    </p>
                                    <div className="space-y-2.5">
                                      {(order.order_items || []).map((item) => (
                                        <div
                                          key={item.id}
                                          className="flex items-center justify-between gap-4 rounded-2xl bg-neutral-50 border border-neutral-100 px-5 py-3.5"
                                        >
                                          <div className="min-w-0">
                                            <p className="text-sm font-bold text-neutral-900">
                                              {item.product_name}
                                            </p>
                                            {item.variant_name && (
                                              <p className="text-xs text-neutral-500 font-normal">
                                                Variant: {item.variant_name}
                                              </p>
                                            )}
                                            <p className="text-xs font-medium text-neutral-500 mt-0.5">
                                              Qty: {item.quantity} · Rate: {formatMoney(item.price)}
                                            </p>
                                          </div>
                                          <p className="text-base font-bold text-neutral-900 whitespace-nowrap">
                                            {formatMoney(item.total)}
                                          </p>
                                        </div>
                                      ))}
                                    </div>
                                  </div>

                                  <OrderReturnSummary returns={order.order_returns || []} />

                                  {/* Itemized Pricing Breakdown */}
                                  <div className="bg-neutral-50 rounded-2xl p-4 border border-neutral-100 text-xs space-y-1.5">
                                    <div className="flex justify-between text-neutral-600">
                                      <span>Subtotal</span>
                                      <span className="font-semibold text-neutral-800">{formatMoney(order.subtotal)}</span>
                                    </div>
                                    {toPaise(order.shipping_fee) > 0 && (
                                      <div className="flex justify-between text-neutral-600">
                                        <span>Shipping Fee</span>
                                        <span className="font-semibold text-neutral-800">{formatMoney(order.shipping_fee)}</span>
                                      </div>
                                    )}
                                    {toPaise(order.discount) > 0 && (
                                      <div className="flex justify-between text-emerald-600 font-medium">
                                        <span>Discount {order.coupon_code ? `(${order.coupon_code})` : ""}</span>
                                        <span>-{formatMoney(order.discount)}</span>
                                      </div>
                                    )}
                                    {toPaise(order.tax) > 0 && !isTaxInclusive(order) && (
                                      <div className="flex justify-between text-neutral-600">
                                        <span>GST</span>
                                        <span className="font-semibold text-neutral-800">{formatMoney(order.tax)}</span>
                                      </div>
                                    )}
                                    <div className="flex justify-between text-sm font-bold text-neutral-900 pt-1.5 border-t border-neutral-200">
                                      <span>Total</span>
                                      <span className="text-primary-600">{formatMoney(order.total)}</span>
                                    </div>
                                    {toPaise(order.tax) > 0 && isTaxInclusive(order) && (
                                      <p className="text-right text-xs text-neutral-500">{includedGstNote(order.tax)}</p>
                                    )}
                                  </div>
                                </div>
                              )}

                            </div>

                          );
                        })}
                      </div>
                    )}

                  </div>
                </div>
              </div>
            )}

            {activeTab === "wishlist" && (
              <div className="bg-white border border-neutral-100 rounded-3xl shadow-lg shadow-neutral-200/40 overflow-hidden animate-fade-in">
                <div className="px-6 sm:px-8 py-8">
                  {wishlistLoading ? (
                    <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-6">
                      {[0, 1, 2, 3].map((i) => (
                        <OrderRowSkeleton key={i} />
                      ))}
                    </div>
                  ) : wishlistProducts.length === 0 ? (
                    <div className="text-center py-20 px-4">
                      <div className="w-20 h-20 bg-pink-50 rounded-full flex items-center justify-center mx-auto mb-6 shadow-inner">
                        <Heart className="w-10 h-10 text-pink-400" />
                      </div>
                      <h4 className="text-2xl font-display font-bold text-neutral-900 mb-3">
                        No favorites yet
                      </h4>
                      <p className="text-neutral-500 mb-8 max-w-sm mx-auto font-medium">
                        Your wishlist is empty. Discover items you love and add them here to save for later.
                      </p>
                      <Link to={ROUTES.PRODUCTS}>
                        <button className="px-8 py-3.5 bg-gradient-to-r from-primary-600 to-accent-600 hover:from-primary-500 hover:to-accent-500 text-white font-bold rounded-2xl shadow-md transition-all">
                          Explore Products
                        </button>
                      </Link>
                    </div>
                  ) : (
                    <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-6">
                      {wishlistProducts.map((product) => (
                        <ProductCard key={String(product.id)} product={product} />
                      ))}
                    </div>
                  )}
                </div>
              </div>
            )}

            {activeTab === "addresses" && (
              <div className="bg-white border border-neutral-100 rounded-3xl shadow-lg shadow-neutral-200/40 overflow-hidden animate-fade-in">
                <div className="px-6 sm:px-8 py-8 border-b border-neutral-100 bg-neutral-50/50 flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
                  <div>
                    <h2 className="text-2xl font-display font-bold text-neutral-900">Saved Addresses</h2>
                    <p className="text-sm text-neutral-500 mt-1">
                      Manage your domestic and international delivery addresses
                    </p>
                  </div>
                  <button
                    type="button"
                    onClick={() => {
                      setEditingAddress(null);
                      setIsAddressModalOpen(true);
                    }}
                    className="inline-flex items-center gap-2 px-5 py-2.5 bg-indigo-600 hover:bg-indigo-500 text-white text-sm font-bold rounded-2xl transition-all shadow-sm shadow-indigo-200"
                  >
                    <Plus className="w-4 h-4" /> Add New Address
                  </button>
                </div>

                <div className="p-6 sm:p-8">
                  {addressesLoading ? (
                    <div className="grid sm:grid-cols-2 gap-6">
                      {[1, 2].map((i) => (
                        <div key={i} className="h-44 bg-neutral-100 rounded-2xl animate-pulse" />
                      ))}
                    </div>
                  ) : addresses.length === 0 ? (
                    <div className="text-center py-12">
                      <div className="w-16 h-16 bg-neutral-100 text-neutral-400 rounded-3xl flex items-center justify-center mx-auto mb-4">
                        <MapPin className="w-8 h-8" />
                      </div>
                      <h3 className="text-lg font-bold text-neutral-900 mb-1">No Saved Addresses</h3>
                      <p className="text-sm text-neutral-500 max-w-sm mx-auto mb-6">
                        You have not saved any delivery addresses yet. Add an address to speed up future checkout!
                      </p>
                      <button
                        type="button"
                        onClick={() => {
                          setEditingAddress(null);
                          setIsAddressModalOpen(true);
                        }}
                        className="inline-flex items-center gap-2 px-5 py-2.5 bg-indigo-600 hover:bg-indigo-500 text-white text-sm font-bold rounded-2xl transition-all shadow-sm shadow-indigo-200"
                      >
                        <Plus className="w-4 h-4" /> Add Address
                      </button>
                    </div>
                  ) : (
                    <div className="grid sm:grid-cols-2 gap-6">
                      {addresses.map((addr) => {
                        const isIndia = (addr.country || 'IN').toUpperCase() === 'IN';
                        return (
                          <div
                            key={addr.id}
                            className={`rounded-2xl border p-5 flex flex-col justify-between transition-all ${
                              addr.is_default
                                ? 'border-indigo-600 bg-indigo-50/20 shadow-sm'
                                : 'border-neutral-200 hover:border-neutral-300 bg-white'
                            }`}
                          >
                            <div>
                              <div className="flex items-start justify-between gap-2 mb-2">
                                <div className="flex items-center gap-2">
                                  <span className="text-lg" role="img" aria-label={addr.country}>
                                    {getFlagEmoji(addr.country)}
                                  </span>
                                  <h4 className="font-bold text-base text-neutral-900">{addr.full_name}</h4>
                                </div>
                                {addr.is_default && (
                                  <span className="px-2.5 py-0.5 rounded-full text-xs font-bold uppercase tracking-wider bg-indigo-100 text-indigo-700">
                                    Default
                                  </span>
                                )}
                              </div>

                              <div className="space-y-1 text-xs text-neutral-600 mt-2">
                                <p className="font-medium text-neutral-800">{addr.address_line_1}</p>
                                {addr.address_line_2 && <p>{addr.address_line_2}</p>}
                                <p>
                                  {[addr.city, addr.state].filter(Boolean).join(', ')}{' '}
                                  <span className="font-mono">{addr.postal_code}</span>
                                </p>
                                <p className="font-medium text-neutral-700">
                                  {addr.country} {isIndia ? '· Domestic' : '· International'}
                                </p>
                                <p className="text-neutral-500 font-mono pt-1">📞 {addr.phone_number}</p>
                              </div>
                            </div>

                            <div className="pt-4 mt-4 border-t border-neutral-100 flex items-center justify-between gap-2">
                              <div>
                                {!addr.is_default && (
                                  <button
                                    type="button"
                                    onClick={() => handleSetDefaultAddress(addr.id)}
                                    className="text-xs font-semibold text-indigo-600 hover:text-indigo-700 transition-colors"
                                  >
                                    Set as default
                                  </button>
                                )}
                              </div>
                              <div className="flex items-center gap-2">
                                <button
                                  type="button"
                                  onClick={() => {
                                    setEditingAddress(addr);
                                    setIsAddressModalOpen(true);
                                  }}
                                  className="p-1.5 text-neutral-500 hover:text-indigo-600 rounded-lg hover:bg-neutral-100 transition-colors"
                                  title="Edit address"
                                >
                                  <Pencil className="w-4 h-4" />
                                </button>
                                <button
                                  type="button"
                                  disabled={deletingAddressId === addr.id}
                                  onClick={() => handleDeleteAddress(addr.id)}
                                  className="p-1.5 text-neutral-500 hover:text-red-600 rounded-lg hover:bg-neutral-100 transition-colors disabled:opacity-50"
                                  title="Delete address"
                                >
                                  <Trash2 className="w-4 h-4" />
                                </button>
                              </div>
                            </div>
                          </div>
                        );
                      })}
                    </div>
                  )}
                </div>
              </div>
            )}

          </div>

        </div>

      </div>

      <AddressFormModal
        isOpen={isAddressModalOpen}
        onClose={() => {
          setIsAddressModalOpen(false);
          setEditingAddress(null);
        }}
        onSave={handleSaveAddress}
        initialAddress={editingAddress}
      />

      {returnOrder?.return_options && (
        <ReturnRequestModal
          key={returnOrder.id}
          isOpen
          order={{ ...returnOrder, return_options: returnOrder.return_options }}
          onClose={() => setReturnOrder(null)}
          onRequested={fetchOrders}
        />
      )}

      <ConfirmDialog
        isOpen={isConfirmModalOpen}
        onClose={() => {
          setIsConfirmModalOpen(false);
          setOrderToCancel(null);
        }}
        onConfirm={confirmCancelOrder}
        title="Cancel Order"
        message="Are you sure you want to cancel this order? This action cannot be undone."
        confirmText="Cancel Order"
        cancelText="Keep Order"
        variant="danger"
        isLoading={cancellingId !== null}
      />
    </div>
  );
}