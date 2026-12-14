import { ChevronLeft, ChevronRight, Heart, ZoomIn } from 'lucide-react';
import ResponsiveImage from '../ui/ResponsiveImage';
import { ResponsiveImageData, thumbnailUrl } from '../../utils/images';

const NO_IMAGE = 'https://placehold.co/600x600?text=No+Image';

interface ProductGalleryProps {
  productName: string;
  /** The product's photos; [null] when it has none, which shows the placeholder. */
  images: (ResponsiveImageData | null)[];
  index: number;
  onIndexChange: (index: number) => void;
  onZoom: () => void;
  isWishlisted: boolean;
  onToggleWishlist: () => void;
}

/** The product page's photos: the one shown (opens the zoom), arrows and thumbnails, and the wishlist heart. */
export default function ProductGallery({
  productName, images, index, onIndexChange, onZoom, isWishlisted, onToggleWishlist,
}: ProductGalleryProps) {
  const goNext = () => onIndexChange(index === images.length - 1 ? 0 : index + 1);
  const goPrev = () => onIndexChange(index === 0 ? images.length - 1 : index - 1);

  return (
    <div className="lg:col-span-7 flex flex-col lg:pr-4">
      <div className="relative aspect-square bg-white rounded-2xl overflow-hidden border border-gray-100 shadow-xs mb-4 group">
        <button
          onClick={onToggleWishlist}
          className={`absolute top-4 right-4 z-10 w-12 h-12 rounded-xl border-2 flex items-center justify-center backdrop-blur-xs shadow-xs transition-all active:scale-90 ${isWishlisted
            ? 'border-red-300 bg-red-50/95 text-red-500'
            : 'border-white/80 bg-white/90 text-gray-400 hover:text-indigo-500 hover:border-indigo-200'
            }`}
          aria-label="Toggle wishlist"
        >
          <Heart
            className={`w-5 h-5 transition-all duration-200 ${isWishlisted ? 'fill-red-500 text-red-500 scale-110' : ''
              }`}
          />
        </button>

        {images[index] ? (
          <button
            type="button"
            onClick={onZoom}
            className="block w-full h-full cursor-zoom-in focus:outline-hidden focus-visible:ring-4 focus-visible:ring-indigo-300"
            aria-label={`Zoom in on ${productName}${images.length > 1 ? `, image ${index + 1} of ${images.length}` : ''}`}
          >
            <ResponsiveImage
              key={index}
              image={images[index]}
              alt={productName}
              sizes="(min-width: 1024px) 58vw, 100vw"
              priority={index === 0}
              placeholder={NO_IMAGE}
              className="w-full h-full object-cover transition-all duration-300"
            />
            <span aria-hidden="true" className="absolute bottom-3 left-3 flex items-center gap-1.5 px-2.5 py-1 bg-black/50 backdrop-blur-xs rounded-full text-white text-xs font-medium">
              <ZoomIn className="w-3.5 h-3.5" /> Zoom
            </span>
          </button>
        ) : (
          <ResponsiveImage
            image={null}
            alt={productName}
            sizes="(min-width: 1024px) 58vw, 100vw"
            placeholder={NO_IMAGE}
            className="w-full h-full object-cover"
          />
        )}

        {images.length > 1 && (
          <>
            <button aria-label="Previous image"
              onClick={goPrev}
              className="absolute left-3 top-1/2 -translate-y-1/2 bg-white/90 backdrop-blur-xs hover:bg-white rounded-full w-10 h-10 flex items-center justify-center shadow-md opacity-0 group-hover:opacity-100 transition-all border border-gray-100"
            >
              <ChevronLeft className="w-5 h-5 text-gray-700" />
            </button>
            <button aria-label="Next image"
              onClick={goNext}
              className="absolute right-3 top-1/2 -translate-y-1/2 bg-white/90 backdrop-blur-xs hover:bg-white rounded-full w-10 h-10 flex items-center justify-center shadow-md opacity-0 group-hover:opacity-100 transition-all border border-gray-100"
            >
              <ChevronRight className="w-5 h-5 text-gray-700" />
            </button>
          </>
        )}

        {/* Image counter */}
        {images.length > 1 && (
          <div className="absolute bottom-3 right-3 px-2.5 py-1 bg-black/50 backdrop-blur-xs rounded-full text-white text-xs font-medium">
            {index + 1} / {images.length}
          </div>
        )}
      </div>

      {/* Thumbnails */}
      {images.length > 1 && (
        <div className="flex gap-2 overflow-x-auto pb-1">
          {images.map((img, position) => (
            <button
              key={img?.id ?? img?.url ?? position}
              onClick={() => onIndexChange(position)}
              className={`shrink-0 w-16 h-16 rounded-xl overflow-hidden border-2 transition-all ${index === position
                ? 'border-indigo-500 shadow-md shadow-indigo-100'
                : 'border-gray-200 hover:border-indigo-300'
                }`}
            >
              <img
                src={thumbnailUrl(img) ?? NO_IMAGE}
                alt={`${productName}, image ${position + 1}`}
                loading="lazy"
                decoding="async"
                className="w-full h-full object-cover"
              />
            </button>
          ))}
        </div>
      )}
    </div>
  );
}
