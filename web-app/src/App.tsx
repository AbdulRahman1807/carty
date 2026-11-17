import { BrowserRouter as Router, Routes, Route, Navigate } from 'react-router-dom';
import MainLayout from './layout/MainLayout';
import AdminLayout from './layout/AdminLayout';
import Home from './pages/Home';
import Products from './pages/Products';
import ProductDetail from './pages/ProductDetail';
import Cart from './pages/Cart';
import Checkout from './pages/Checkout';
import OrderConfirmation from './pages/OrderConfirmation';
import Login from './pages/Auth/Login';
import Register from './pages/Auth/Register';
import ForgotPassword from './pages/Auth/ForgotPassword';
import ResetPassword from './pages/Auth/ResetPassword';
import AcceptInvite from './pages/Auth/AcceptInvite';
import EmailVerification from './pages/Auth/EmailVerification';
import Profile from './pages/Profile';
import Dashboard from './pages/admin/Dashboard';
import AdminSettings from './pages/admin/AdminSettings';
import AdminProducts from './pages/admin/AdminProducts';
import AdminOrders from './pages/admin/AdminOrders';
import AdminCustomers from './pages/admin/AdminCustomers';
import AdminCollections from './pages/admin/AdminCollections';
import AdminOnlineStore from './pages/admin/AdminOnlineStore';
import CollectionPage from './pages/CollectionPage';
import { ROUTES } from './config/routes.constants';
import ToastProvider from './components/ToastProvider';
import { AuthProvider } from './contexts/AuthContext';
import { CartProvider } from './contexts/CartContext';
import { ChatProvider } from './contexts/ChatContext';
import ProtectedRoute from './components/auth/ProtectedRoute';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import AdminCategories from './pages/admin/AdminCategories';
import ErrorBoundary from './components/common/ErrorBoundary';
import { StorefrontProvider } from './contexts/StorefrontContext';
import NotFound from './pages/NotFound';
import TermsOfService from './pages/legal/TermsOfService';
import PrivacyPolicy from './pages/legal/PrivacyPolicy';
import RefundPolicy from './pages/legal/RefundPolicy';
import ShippingPolicy from './pages/legal/ShippingPolicy';
import ContactUs from './pages/legal/ContactUs';

const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      retry: 1,
      refetchOnWindowFocus: false,
    },
  },
});

function App() {
  return (
    <ErrorBoundary>
      <QueryClientProvider client={queryClient}>
        <Router>
          <StorefrontProvider>
            <AuthProvider>
              <CartProvider>
                <ChatProvider>
                  <ToastProvider />
                  <Routes>
                  {/* Customer Routes */}
                  <Route path="/" element={<MainLayout><Home /></MainLayout>} />
                  <Route path={ROUTES.PRODUCTS} element={<MainLayout><Products /></MainLayout>} />
                  <Route path={ROUTES.PRODUCT_DETAIL} element={<MainLayout><ProductDetail /></MainLayout>} />
                  <Route path={ROUTES.COLLECTION} element={<MainLayout><CollectionPage /></MainLayout>} />
                  <Route path={ROUTES.CART} element={<MainLayout><Cart /></MainLayout>} />

                  {/* Legal & Consumer Policy Routes */}
                  <Route path={ROUTES.TERMS} element={<MainLayout><TermsOfService /></MainLayout>} />
                  <Route path={ROUTES.PRIVACY} element={<MainLayout><PrivacyPolicy /></MainLayout>} />
                  <Route path={ROUTES.REFUND_POLICY} element={<MainLayout><RefundPolicy /></MainLayout>} />
                  <Route path={ROUTES.SHIPPING_POLICY} element={<MainLayout><ShippingPolicy /></MainLayout>} />
                  <Route path={ROUTES.CONTACT_US} element={<MainLayout><ContactUs /></MainLayout>} />

                  {/* Auth Routes */}
                  <Route path={ROUTES.LOGIN} element={<MainLayout><Login /></MainLayout>} />
                  <Route path={ROUTES.REGISTER} element={<MainLayout><Register /></MainLayout>} />
                  <Route path="/merchant/signup" element={<Navigate to={ROUTES.LOGIN} replace />} />
                  <Route path={ROUTES.FORGOT_PASSWORD} element={<MainLayout><ForgotPassword /></MainLayout>} />
                  <Route path={ROUTES.RESET_PASSWORD} element={<MainLayout><ResetPassword /></MainLayout>} />
                  <Route path={ROUTES.ACCEPT_INVITE} element={<MainLayout><AcceptInvite /></MainLayout>} />
                  <Route path={ROUTES.VERIFY_EMAIL} element={<MainLayout><EmailVerification /></MainLayout>} />

                  {/* Customer Checkout & Confirmation Routes */}
                  <Route path={ROUTES.CHECKOUT} element={<MainLayout><Checkout /></MainLayout>} />
                  <Route path={ROUTES.ORDER_CONFIRMATION} element={<MainLayout><OrderConfirmation /></MainLayout>} />
                  <Route path={ROUTES.PROFILE} element={
                    <ProtectedRoute>
                      <MainLayout><Profile /></MainLayout>
                    </ProtectedRoute>
                  } />

                  {/* Admin Routes */}
                  <Route path={ROUTES.ADMIN} element={<Navigate to={ROUTES.ADMIN_DASHBOARD} replace />} />
                  <Route path={ROUTES.ADMIN_DASHBOARD} element={
                    <ProtectedRoute requireStoreTeam>
                      <AdminLayout><Dashboard /></AdminLayout>
                    </ProtectedRoute>
                  } />
                  <Route path={ROUTES.ADMIN_SETTINGS} element={
                    <ProtectedRoute requireOwner>
                      <AdminLayout><AdminSettings /></AdminLayout>
                    </ProtectedRoute>
                  } />
                  <Route path={ROUTES.ADMIN_STOREFRONT} element={<Navigate to={ROUTES.ADMIN_SETTINGS} replace />} />
                  <Route path={ROUTES.ADMIN_PAYMENTS} element={<Navigate to={`${ROUTES.ADMIN_SETTINGS}?tab=payments`} replace />} />
                  <Route path={ROUTES.ADMIN_PRODUCTS} element={
                    <ProtectedRoute requireStoreTeam>
                      <AdminLayout><AdminProducts /></AdminLayout>
                    </ProtectedRoute>
                  } />
                  <Route path={ROUTES.ADMIN_ORDERS} element={
                    <ProtectedRoute requireStoreTeam>
                      <AdminLayout><AdminOrders /></AdminLayout>
                    </ProtectedRoute>
                  } />
                  <Route path={ROUTES.ADMIN_COLLECTIONS} element={
                    <ProtectedRoute requireStoreTeam>
                      <AdminLayout><AdminCollections /></AdminLayout>
                    </ProtectedRoute>
                  } />
                  <Route path={ROUTES.ADMIN_ONLINE_STORE} element={
                    <ProtectedRoute requireStoreTeam>
                      <AdminLayout><AdminOnlineStore /></AdminLayout>
                    </ProtectedRoute>
                  } />
                  <Route path={ROUTES.ADMIN_USERS} element={<Navigate to={ROUTES.ADMIN_CUSTOMERS} replace />} />
                  <Route path={ROUTES.ADMIN_CUSTOMERS} element={
                    <ProtectedRoute requireStoreTeam>
                      <AdminLayout><AdminCustomers /></AdminLayout>
                    </ProtectedRoute>
                  } />
                  <Route path={ROUTES.ADMIN_CATEGORY} element={
                    <ProtectedRoute requireStoreTeam>
                      <AdminLayout><AdminCategories /></AdminLayout>
                    </ProtectedRoute>
                  } />

                  {/* Catch-all 404 Route */}
                  <Route path="*" element={<MainLayout><NotFound /></MainLayout>} />
                </Routes>
                </ChatProvider>
              </CartProvider>
            </AuthProvider>
          </StorefrontProvider>
        </Router>
      </QueryClientProvider>
    </ErrorBoundary>
  );
}

export default App;


