import type { StorefrontConfig } from '../types/storefront';

/** #RRGGBB or #RGB → "R G B", the format the Tailwind colour variables use. */
export function hexToRgbValues(hex: string): string | null {
    if (!hex || typeof hex !== 'string') return null;
    let cleanHex = hex.trim().replace(/^#/, '');
    if (cleanHex.length === 3) cleanHex = cleanHex.split('').map((c) => c + c).join('');
    if (!/^[0-9a-fA-F]{6}$/.test(cleanHex)) return null;
    const r = parseInt(cleanHex.substring(0, 2), 16);
    const g = parseInt(cleanHex.substring(2, 4), 16);
    const b = parseInt(cleanHex.substring(4, 6), 16);
    return `${r} ${g} ${b}`;
}

/**
 * The store's colours and fonts as CSS custom properties. Rendered on the <html> element by the
 * server (so the first paint already has the store's theme) and re-applied in the browser when
 * the theme changes.
 */
export function themeVariables(config: Pick<StorefrontConfig, 'colors' | 'typography'>): Record<string, string> {
    const vars: Record<string, string> = {};
    const color = (name: string, value: string | undefined, rgbVar?: string) => {
        if (!value) return;
        vars[`--brand-${name}`] = value;
        const rgb = rgbVar ? hexToRgbValues(value) : null;
        if (rgbVar && rgb) vars[rgbVar] = rgb;
    };
    color('primary', config.colors?.primary, '--color-primary-500');
    color('accent', config.colors?.accent, '--color-accent-500');
    color('secondary', config.colors?.secondary, '--color-secondary-500');
    color('neutral', config.colors?.neutral);
    if (config.typography?.font_family) vars['--brand-font'] = `'${config.typography.font_family}', sans-serif`;
    if (config.typography?.heading_font) vars['--brand-heading-font'] = `'${config.typography.heading_font}', sans-serif`;
    return vars;
}
