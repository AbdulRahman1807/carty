/**
 * Application Routes Constants
 * Type-safe route definitions
 */

export const ROUTES = {
    // Customer Routes
    HOME: '/',
    PRODUCTS: '/products',
    PRODUCT_DETAIL: '/products/:slug',
    CATEGORY: '/categories/:slug',
    COLLECTION: '/collections/:slug',
    CART: '/cart',
    CHECKOUT: '/checkout',
    LOGIN: '/login',
    REGISTER: '/register',
    ORDERS: '/profile?tab=orders',
    FORGOT_PASSWORD: '/forgot-password',
    RESET_PASSWORD: '/reset-password/:token',
    VERIFY_EMAIL: '/verify-email/:token',
    ORDER_CONFIRMATION: '/order-confirmation/:orderNumber',
    TRACK_ORDER: '/track-order',
    PROFILE: '/profile',

    // Legal & Consumer Policy Routes
    TERMS: '/terms',
    PRIVACY: '/privacy',
    REFUND_POLICY: '/refund-policy',
    SHIPPING_POLICY: '/shipping-policy',
    CONTACT_US: '/contact',
    ABOUT: '/about',
    FAQ: '/faq',

    // Admin Routes
    ADMIN: '/admin',
    ADMIN_DASHBOARD: '/admin/dashboard',
    ADMIN_SETTINGS: '/admin/settings',
    // Old addresses, redirected to Settings
    ADMIN_STOREFRONT: '/admin/storefront',
    ADMIN_PAYMENTS: '/admin/payments',
    ADMIN_CATEGORY: '/admin/category',
    ADMIN_PRODUCT_FIELDS: '/admin/product-fields',
    ADMIN_COLLECTIONS: '/admin/collections',
    ADMIN_COUPONS: '/admin/coupons',
    ADMIN_ATTENTION: '/admin/attention',
    ADMIN_REVIEWS: '/admin/reviews',
    ADMIN_ONLINE_STORE: '/admin/online-store',
    ADMIN_PRODUCTS: '/admin/products',
    ADMIN_ORDERS: '/admin/orders',
    ADMIN_CUSTOMERS: '/admin/customers',
    // Old address, redirected to Customers
    ADMIN_USERS: '/admin/users',
    ACCEPT_INVITE: '/accept-invite/:token',
} as const;

// A product's page (/products/linen-shirt). Old /product/<id> links redirect here.
export const getProductRoute = (slug: string) => `/products/${encodeURIComponent(slug)}`;

// A category's page (/categories/shirts).
export const getCategoryRoute = (slug: string) => `/categories/${encodeURIComponent(slug)}`;

// Helper function to generate order confirmation route
export const getOrderConfirmationRoute = (orderNumber: string) => `/order-confirmation/${encodeURIComponent(orderNumber)}`;

// Admin navigation items. ownerOnly items are hidden from staff (the API refuses them too).
export const ADMIN_NAV_ITEMS = [
    {
        label: 'Dashboard',
        path: ROUTES.ADMIN_DASHBOARD,
        icon: 'LayoutDashboard',
        ownerOnly: false,
    },
    {
        label: 'Settings',
        path: ROUTES.ADMIN_SETTINGS,
        icon: 'Settings',
        ownerOnly: true,
    },
    {
        label: 'Categories',
        path: ROUTES.ADMIN_CATEGORY,
        icon: 'Tags',
        ownerOnly: false,
    },
    {
        label: 'Product fields',
        path: ROUTES.ADMIN_PRODUCT_FIELDS,
        icon: 'ListChecks',
        ownerOnly: false,
    },
    {
        label: 'Products',
        path: ROUTES.ADMIN_PRODUCTS,
        icon: 'Package',
        ownerOnly: false,
    },
    {
        label: 'Collections',
        path: ROUTES.ADMIN_COLLECTIONS,
        icon: 'Layers',
        ownerOnly: false,
    },
    {
        label: 'Coupons',
        path: ROUTES.ADMIN_COUPONS,
        icon: 'TicketPercent',
        ownerOnly: true,
    },
    {
        label: 'Online store',
        path: ROUTES.ADMIN_ONLINE_STORE,
        icon: 'Store',
        ownerOnly: false,
    },
    {
        label: 'Orders',
        path: ROUTES.ADMIN_ORDERS,
        icon: 'ShoppingBag',
        ownerOnly: false,
    },
    {
        label: 'Reviews',
        path: ROUTES.ADMIN_REVIEWS,
        icon: 'Star',
        ownerOnly: false,
    },
    {
        label: 'Customers',
        path: ROUTES.ADMIN_CUSTOMERS,
        icon: 'Users',
        ownerOnly: false,
    },
    {
        label: 'Needs attention',
        path: ROUTES.ADMIN_ATTENTION,
        icon: 'AlertTriangle',
        ownerOnly: true,
    },
] as const;
