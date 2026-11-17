import { SHOP_NAME, SHOP_ADDRESS, SHOP_PHONE, SHOP_EMAIL, BRAND_TAGLINE, LOGO_PATH, LOGO_ALT } from '../constants';

/**
 * UI Configuration
 * Centralized configuration for all UI text and images
 * Based on the established design system
 */

// ==================== BRAND ====================
export const BRAND = {
    name: SHOP_NAME,
    tagline: BRAND_TAGLINE,
    logo: LOGO_PATH,
    logoAlt: LOGO_ALT,
} as const;

// ==================== CONTACT ====================
export const CONTACT = {
    email: SHOP_EMAIL,
    phone: SHOP_PHONE,
    address: SHOP_ADDRESS,
} as const;

// ==================== NAVBAR ====================
export const NAVBAR = {
    searchPlaceholder: 'Search products...',
    login: 'Login',
    menu: {
        myProfile: 'My Profile',
        myWishlist: 'My Wishlist',
        myOrders: 'My Orders',
        adminDashboard: 'Admin Dashboard',
        signOut: 'Sign Out',
    },
    nav: {
        home: 'Home',
        products: 'Products',
        cart: 'Cart',
    },
} as const;

// ==================== FOOTER ====================
export const FOOTER = {
    sections: {
        quickLinks: {
            title: 'Quick Links',
            home: 'Home',
            products: 'Products',
            cart: 'Shopping Cart',
        },
        customerService: {
            title: 'Customer Service',
            contact: 'Contact Us',
            shipping: 'Shipping Info',
            returns: 'Returns',
            faq: 'FAQ',
        },
        contactUs: {
            title: 'Contact Us',
        },
    },

    legal: {
        privacyPolicy: 'Privacy Policy',
        termsOfService: 'Terms of Service',
        cookiePolicy: 'Cookie Policy',
    },

    copyright: (year: number) => `© ${year} ${BRAND.name}. All rights reserved.`,
} as const;

// ==================== AUTH ====================
export const AUTH = {
    login: {
        title: 'Welcome Back',
        subtitle: 'Sign in to your account to continue shopping',
        submitButton: 'Sign In',
        identifierLabel: 'Email Address or Phone Number',
        identifierPlaceholder: 'Enter your email or phone',
        forgotPassword: 'Forgot password?',
        noAccount: "Don't have an account?",
        createAccount: 'Create account',
        rememberMe: 'Remember me',
        orContinueWith: 'Or continue with',
    },

    register: {
        title: 'Create Account',
        subtitle: 'Join us to start your shopping journey',
        submitButton: 'Create Account',
        haveAccount: 'Already have an account?',
        signIn: 'Sign in',
        orSignUpWith: 'Or sign up with',
        agreeToTerms: 'I agree to the',
        termsOfService: 'Terms of Service',
        and: 'and',
        privacyPolicy: 'Privacy Policy',

        fields: {
            fullName: {
                label: 'Full Name',
                placeholder: 'Name',
            },
            email: {
                label: 'Email Address',
                placeholder: 'Email',
            },
            phone: {
                label: 'Phone Number (Optional)',
                placeholder: 'Mobile number',
            },
            password: {
                label: 'Password',
                placeholder: '••••••••',
            },
            confirmPassword: {
                label: 'Confirm Password',
                placeholder: '••••••••',
            },
        },
    },

    forgotPassword: {
        title: 'Forgot Password',
        subtitle: 'Enter your email to reset your password',
        submitButton: 'Send Reset Link',
        backToLogin: 'Back to login',
    },
} as const;

// ==================== PRODUCTS ====================
export const PRODUCTS = {
    filters: {
        title: 'Filters',
        clear: 'Clear all',
        apply: 'Apply',
        priceRange: 'Price Range',
        category: 'Category',
        brand: 'Brand',
        rating: 'Rating',
    },

    sort: {
        label: 'Sort by',
        options: {
            popular: 'Most Popular',
            newest: 'Newest',
            priceLowToHigh: 'Price: Low to High',
            priceHighToLow: 'Price: High to Low',
            rating: 'Highest Rated',
        },
    },

    card: {
        addToCart: 'Add to Cart',
        viewDetails: 'View Details',
        outOfStock: 'Out of Stock',
    },
} as const;

// ==================== CART ====================
export const CART = {
    title: 'Shopping Cart',

    empty: {
        title: 'Your cart is empty',
        subtitle: 'Add items to get started',
        cta: 'Continue Shopping',
    },

    summary: {
        title: 'Order Summary',
        subtotal: 'Subtotal',
        shipping: 'Shipping',
        tax: 'Tax',
        total: 'Total',
        checkout: 'Proceed to Checkout',
    },

    remove: 'Remove',
    updateQuantity: 'Update quantity',
} as const;

// ==================== MESSAGES ====================
export const MESSAGES = {
    success: {
        loginSuccess: 'Welcome back!',
        registerSuccess: 'Account created successfully!',
        addedToCart: 'Added to cart',
        orderPlaced: 'Order placed successfully!',
    },

    error: {
        loginFailed: 'Invalid credentials',
        registerFailed: 'Registration failed',
        genericError: 'Something went wrong. Please try again.',
        networkError: 'Network error. Please check your connection.',
    },

    validation: {
        requiredField: 'This field is required',
        invalidEmail: 'Please enter a valid email address',
        invalidPhone: 'Please enter a valid phone number',
        passwordTooShort: 'Password must be at least 8 characters',
        passwordsDoNotMatch: 'Passwords do not match',
    },
} as const;

// ==================== IMAGES ====================
export const IMAGES = {
    auth: {
        loginBackground: 'https://images.unsplash.com/photo-1483985988355-763728e1935b?q=80&w=2070',
        registerBackground: 'https://images.unsplash.com/photo-1483985988355-763728e1935b?q=80&w=2070',
    },
    home: {
        hero: 'https://images.unsplash.com/photo-1441986300917-64674bd600d8?q=80&w=2070',
    },
    placeholders: {
        product: 'https://via.placeholder.com/400x400?text=Product',
        avatar: 'https://via.placeholder.com/150x150?text=User',
    },
    socialIcons: {
        google: 'https://www.svgrepo.com/show/475656/google-color.svg',
        github: 'https://www.svgrepo.com/show/448224/github.svg',
    },
} as const;

// ==================== COMBINED EXPORT ====================
export const UI_CONFIG = {
    brand: BRAND,
    contact: CONTACT,
    navbar: NAVBAR,
    footer: FOOTER,
    auth: AUTH,
    products: PRODUCTS,
    cart: CART,
    messages: MESSAGES,
    images: IMAGES,
} as const;

// Type exports for TypeScript autocomplete
export type UIConfig = typeof UI_CONFIG;
export type BrandConfig = typeof BRAND;
export type ContactConfig = typeof CONTACT;
export type NavbarConfig = typeof NAVBAR;
export type FooterConfig = typeof FOOTER;
export type AuthConfig = typeof AUTH;
export type ProductsConfig = typeof PRODUCTS;
export type CartConfig = typeof CART;
export type MessagesConfig = typeof MESSAGES;
export type ImagesConfig = typeof IMAGES;
