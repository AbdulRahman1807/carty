import Lightbox from 'yet-another-react-lightbox';
import Zoom from 'yet-another-react-lightbox/plugins/zoom';
import 'yet-another-react-lightbox/styles.css';
import type { ZoomSlide } from '../../utils/images';

interface ImageZoomProps {
    slides: ZoomSlide[];
    index: number;
    onClose: () => void;
    /** Keeps the page's gallery on the photo the shopper ended on. */
    onIndexChange: (index: number) => void;
}

/**
 * The product photos full screen, at the largest size: zoom with pinch, the scroll wheel or a
 * double tap/click, swipe or arrow keys between photos, Esc to close. Loaded only when a shopper
 * opens it (ProductDetail), so the product page's own download stays small.
 */
export default function ImageZoom({ slides, index, onClose, onIndexChange }: ImageZoomProps) {
    return (
        <Lightbox
            open
            close={onClose}
            index={index}
            slides={slides}
            plugins={[Zoom]}
            zoom={{ maxZoomPixelRatio: 2, scrollToZoom: true }}
            carousel={{ finite: slides.length <= 1 }}
            render={slides.length <= 1 ? { buttonPrev: () => null, buttonNext: () => null } : undefined}
            on={{ view: ({ index: current }) => onIndexChange(current) }}
            controller={{ closeOnBackdropClick: true }}
        />
    );
}
