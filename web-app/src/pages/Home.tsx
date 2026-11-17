import { useQuery } from '@tanstack/react-query';
import { useStorefront } from '../contexts/StorefrontContext';
import { storefrontContentApi } from '../api/content';
import { BRAND } from '../config/ui.config';
import HeroBanners from '../components/home/HeroBanners';
import HomeSectionView from '../components/home/HomeSections';

/**
 * The storefront homepage, as the store team arranges it in Admin › Online store: banners at
 * the top, then the homepage sections in order. Nothing on it is hardcoded marketing copy.
 */
export default function Home() {
  const { config: storefront } = useStorefront();
  const { data, isLoading, isError } = useQuery({
    queryKey: ['storefront-home'],
    queryFn: storefrontContentApi.getHome,
    staleTime: 60_000,
  });

  const storeName = storefront?.store_name || BRAND.name;

  if (isLoading) {
    return (
      <div className="min-h-screen bg-gray-50" aria-busy="true">
        <div className="h-[420px] md:h-[520px] bg-neutral-200 animate-pulse" />
        <div className="max-w-[1400px] mx-auto px-4 lg:px-8 py-14 grid grid-cols-2 xl:grid-cols-4 gap-6">
          {[...Array(4)].map((_, i) => (
            <div key={i} className="aspect-square rounded-2xl bg-neutral-200 animate-pulse" />
          ))}
        </div>
      </div>
    );
  }

  return (
    <div className="min-h-screen bg-gray-50">
      <HeroBanners banners={isError ? [] : data?.banners ?? []} storeName={storeName} tagline={storefront?.tagline} />
      {(data?.sections ?? []).map((section, index) => (
        <HomeSectionView key={section.id ?? `default-${index}`} section={section} />
      ))}
    </div>
  );
}
