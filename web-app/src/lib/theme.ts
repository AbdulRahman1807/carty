import type { StorefrontConfig } from '../types/storefront';

const HEX_COLOR = /^#(?:[0-9a-f]{3}){1,2}$/i;

/** The fonts a store may choose (StorefrontConfigValidator), with the weights each one has. */
const FONT_WEIGHTS: Record<string, string> = {
    'Inter': '300;400;500;600;700;800',
    'Outfit': '400;500;600;700;800;900',
    'Roboto': '300;400;500;600;700;800',
    'Poppins': '300;400;500;600;700;800',
    'Playfair Display': '400;500;600;700;800;900',
};

/**
 * The store's colours and fonts as CSS custom properties (index.css mixes its colour scales from
 * the --brand-* ones). Rendered on the <html> element by the server (so the first paint already has
 * the store's theme) and re-applied in the browser when the theme changes.
 */
export function themeVariables(config: Pick<StorefrontConfig, 'colors' | 'typography'>): Record<string, string> {
    const vars: Record<string, string> = {};
    (['primary', 'accent', 'secondary', 'neutral'] as const).forEach((name) => {
        const value = config.colors?.[name]?.trim();
        if (value && HEX_COLOR.test(value)) vars[`--brand-${name}`] = value;
    });
    const font = (name: string, value: string | undefined) => {
        if (value && value in FONT_WEIGHTS) vars[name] = `'${value}', sans-serif`;
    };
    font('--brand-font', config.typography?.font_family);
    font('--brand-heading-font', config.typography?.heading_font);
    return vars;
}

/** The Google Fonts stylesheet for the store's two fonts (Inter and Outfit unless it chose others). */
export function fontStylesheetUrl(typography: StorefrontConfig['typography']): string {
    const chosen = (value: string | undefined, fallback: string) => (value && value in FONT_WEIGHTS ? value : fallback);
    const families = new Set([chosen(typography?.font_family, 'Inter'), chosen(typography?.heading_font, 'Outfit')]);
    const query = [...families].map((name) => `family=${name.replace(/ /g, '+')}:wght@${FONT_WEIGHTS[name]}`).join('&');
    return `https://fonts.googleapis.com/css2?${query}&display=swap`;
}
