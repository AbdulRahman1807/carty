import { type RouteConfig, index, layout, route } from '@react-router/dev/routes';

/**
 * Every page of the app. Storefront pages are rendered on the server with their data and search
 * metadata (routes/*.tsx). Pages that are personal (cart, checkout, account, sign-in) or for the
 * store team (admin) render in the browser only and are kept out of search engines.
 */
export default [
    layout('routes/layouts/storefront.tsx', [
        index('routes/home.tsx'),
        route('products', 'routes/products.tsx'),
        route('products/:slug', 'routes/product.tsx'),
        route('product/:id', 'routes/legacy-product.tsx'),
        route('categories/:slug', 'routes/category.tsx'),
        route('collections/:slug', 'routes/collection.tsx'),

        // Policy pages: content comes from the store's settings (root loader).
        route('terms', 'pages/legal/TermsOfService.tsx', { id: 'terms' }),
        route('privacy', 'pages/legal/PrivacyPolicy.tsx', { id: 'privacy' }),
        route('refund-policy', 'pages/legal/RefundPolicy.tsx', { id: 'refund-policy' }),
        route('shipping-policy', 'pages/legal/ShippingPolicy.tsx', { id: 'shipping-policy' }),
        route('contact', 'pages/legal/ContactUs.tsx', { id: 'contact' }),

        // The store's own pages, written in Admin › Online store; a 404 until they have content.
        route('about', 'routes/about.tsx'),
        route('faq', 'routes/faq.tsx'),

        layout('routes/layouts/client-only.tsx', [
            route('cart', 'pages/Cart.tsx', { id: 'cart' }),
            route('checkout', 'pages/Checkout.tsx', { id: 'checkout' }),
            route('order-confirmation/:orderNumber', 'pages/OrderConfirmation.tsx', { id: 'order-confirmation' }),
            route('track-order', 'pages/TrackOrder.tsx', { id: 'track-order' }),
            route('review-order/:token', 'pages/ReviewOrder.tsx', { id: 'review-order' }),
            route('profile', 'pages/Profile.tsx', { id: 'profile' }),
            route('login', 'pages/Auth/Login.tsx', { id: 'login' }),
            route('register', 'pages/Auth/Register.tsx', { id: 'register' }),
            route('forgot-password', 'pages/Auth/ForgotPassword.tsx', { id: 'forgot-password' }),
            route('reset-password/:token', 'pages/Auth/ResetPassword.tsx', { id: 'reset-password' }),
            route('accept-invite/:token', 'pages/Auth/AcceptInvite.tsx', { id: 'accept-invite' }),
            route('verify-email/:token', 'pages/Auth/EmailVerification.tsx', { id: 'verify-email' }),
        ]),

        route('merchant/signup', 'routes/redirect.tsx', { id: 'redirect-merchant-signup' }),
        route('*', 'routes/not-found.tsx'),
    ]),

    route('admin', 'routes/redirect.tsx', { id: 'redirect-admin' }),
    route('admin/storefront', 'routes/redirect.tsx', { id: 'redirect-admin-storefront' }),
    route('admin/payments', 'routes/redirect.tsx', { id: 'redirect-admin-payments' }),
    route('admin/users', 'routes/redirect.tsx', { id: 'redirect-admin-users' }),
    layout('routes/layouts/admin.tsx', [
        route('admin/dashboard', 'pages/admin/Dashboard.tsx', { id: 'admin-dashboard' }),
        route('admin/settings', 'pages/admin/AdminSettings.tsx', { id: 'admin-settings' }),
        route('admin/category', 'pages/admin/AdminCategories.tsx', { id: 'admin-categories' }),
        route('admin/product-fields', 'pages/admin/AdminProductFields.tsx', { id: 'admin-product-fields' }),
        route('admin/products', 'pages/admin/AdminProducts.tsx', { id: 'admin-products' }),
        route('admin/collections', 'pages/admin/AdminCollections.tsx', { id: 'admin-collections' }),
        route('admin/coupons', 'pages/admin/AdminCoupons.tsx', { id: 'admin-coupons' }),
        route('admin/attention', 'pages/admin/AdminAttention.tsx', { id: 'admin-attention' }),
        route('admin/online-store', 'pages/admin/AdminOnlineStore.tsx', { id: 'admin-online-store' }),
        route('admin/orders', 'pages/admin/AdminOrders.tsx', { id: 'admin-orders' }),
        route('admin/reviews', 'pages/admin/AdminReviews.tsx', { id: 'admin-reviews' }),
        route('admin/customers', 'pages/admin/AdminCustomers.tsx', { id: 'admin-customers' }),
    ]),

    // Liveness check for the container healthcheck (no page, no backend call).
    route('healthz', 'routes/healthz.ts'),
] satisfies RouteConfig;
