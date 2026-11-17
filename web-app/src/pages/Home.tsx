import { useStorefront } from '../contexts/StorefrontContext';
import type { StorefrontHome } from '../api/content';
import { BRAND } from '../config/ui.config';
import HeroBanners from '../components/home/HeroBanners';
import HomeSectionView from '../components/home/HomeSections';

interface HomeProps {
  /** Loaded on the server by routes/home.tsx; empty while a draft store is closed to the public. */
  home: StorefrontHome;
}

/**
 * The storefront homepage, as the store team arranges it in Admin › Online store: banners at
 * the top, then the homepage sections in order. Nothing on it is hardcoded marketing copy.
 */
export default function Home({ home }: HomeProps) {
  const { config: storefront } = useStorefront();
  const storeName = storefront?.store_name || BRAND.name;

  return (
    <div className="min-h-screen bg-gray-50">
      <HeroBanners banners={home.banners} storeName={storeName} tagline={storefront?.tagline} />
      {home.sections.map((section, index) => (
        <HomeSectionView key={section.id ?? `default-${index}`} section={section} />
      ))}
    </div>
  );
}
