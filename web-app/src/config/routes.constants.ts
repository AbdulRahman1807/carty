/**
 * Application Routes Constants
 * Type-safe route definitions
 */

export const ROUTES = {
    // Customer Routes
    HOME: '/',
    PRODUCTS: '/products',
    PRODUCT_DETAIL: '/product/:id',
    CART: '/cart',
    CHECKOUT: '/checkout',
    LOGIN: '/login',
    REGISTER: '/register',
    ORDERS: '/profile?tab=orders',
    FORGOT_PASSWORD: '/forgot-password',
    RESET_PASSWORD: '/reset-password/:token',
    VERIFY_EMAIL: '/verify-email/:token',
    ORDER_CONFIRMATION: '/order-confirmation/:orderNumber',
    PROFILE: '/profile',

    // Legal & Consumer Policy Routes
    TERMS: '/terms',
    PRIVACY: '/privacy',
    REFUND_POLICY: '/refund-policy',
    SHIPPING_POLICY: '/shipping-policy',
    CONTACT_US: '/contact',

    // Admin Routes
    ADMIN: '/admin',
    ADMIN_DASHBOARD: '/admin/dashboard',
    ADMIN_STOREFRONT: '/admin/storefront',
    ADMIN_PAYMENTS: '/admin/payments',
    ADMIN_CATEGORY: '/admin/category',
    ADMIN_PRODUCTS: '/admin/products',
    ADMIN_ORDERS: '/admin/orders',
    ADMIN_USERS: '/admin/users',
} as const;

// Helper function to generate product detail route
export const getProductRoute = (id: string) => `/product/${id}`;

// Helper function to generate order confirmation route
export const getOrderConfirmationRoute = (orderNumber: string) => `/order-confirmation/${encodeURIComponent(orderNumber)}`;

// Admin navigation items
export const ADMIN_NAV_ITEMS = [
    {
        label: 'Dashboard',
        path: ROUTES.ADMIN_DASHBOARD,
        icon: 'LayoutDashboard',
    },
    {
        label: 'Storefront',
        path: ROUTES.ADMIN_STOREFRONT,
        icon: 'Store',
    },
    {
        label: 'Payments',
        path: ROUTES.ADMIN_PAYMENTS,
        icon: 'CreditCard',
    },
    {
        label: 'Categories',
        path: ROUTES.ADMIN_CATEGORY,
        icon: 'Tags',
    },
    {
        label: 'Products',
        path: ROUTES.ADMIN_PRODUCTS,
        icon: 'Package',
    },
    {
        label: 'Orders',
        path: ROUTES.ADMIN_ORDERS,
        icon: 'ShoppingBag',
    },
    {
        label: 'Users',
        path: ROUTES.ADMIN_USERS,
        icon: 'Users',
    },
] as const;
