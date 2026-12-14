import type { Dispatch, SetStateAction } from "react";
import { ChevronLeft, ChevronRight, Image, Plus, Trash2 } from "lucide-react";
import type { ImageItem } from "../productForm";

interface Props {
  images: ImageItem[];
  name: string;
  activeImg: number;
  setActiveImg: Dispatch<SetStateAction<number>>;
  isEdit: boolean;
  onDelete: (index: number) => void;
  onUpload: (e: React.ChangeEvent<HTMLInputElement>) => void;
}

/** The product form's photos: the selected one large, the rest as thumbnails. */
export default function ImagePanel({ images, name, activeImg, setActiveImg, isEdit, onDelete, onUpload }: Props) {
  const heroSrc = images[activeImg]?.url ?? null;

  return (
    <div className="flex w-64 shrink-0 flex-col gap-3 overflow-y-auto border-r border-slate-100 bg-slate-50/60 p-4">
      {/* Hero */}
      <div
        className="group relative overflow-hidden rounded-xl border border-slate-200 bg-white"
        style={{ aspectRatio: "1" }}
      >
        {heroSrc ? (
          <img
            src={heroSrc}
            alt={name}
            className="h-full w-full object-cover transition-transform duration-300 group-hover:scale-[1.03]"
          />
        ) : (
          <div className="flex h-full w-full flex-col items-center justify-center gap-2 bg-slate-50">
            <Image className="h-10 w-10 text-slate-200" />
            <span className="text-xs text-slate-300">No images</span>
          </div>
        )}

        {images.length > 1 && (
          <>
            <button aria-label="Previous image"
              onClick={() => setActiveImg((i) => Math.max(0, i - 1))}
              disabled={activeImg === 0}
              className="absolute left-2 top-1/2 -translate-y-1/2 flex h-7 w-7 items-center justify-center rounded-full bg-white/90 text-slate-700 opacity-0 shadow-xs transition group-hover:opacity-100 disabled:opacity-0! hover:bg-white"
            >
              <ChevronLeft className="h-3.5 w-3.5" />
            </button>
            <button aria-label="Next image"
              onClick={() => setActiveImg((i) => Math.min(images.length - 1, i + 1))}
              disabled={activeImg === images.length - 1}
              className="absolute right-2 top-1/2 -translate-y-1/2 flex h-7 w-7 items-center justify-center rounded-full bg-white/90 text-slate-700 opacity-0 shadow-xs transition group-hover:opacity-100 disabled:opacity-0! hover:bg-white"
            >
              <ChevronRight className="h-3.5 w-3.5" />
            </button>
          </>
        )}

        {isEdit && heroSrc && (
          <button aria-label="Remove image"
            onClick={() => onDelete(activeImg)}
            className="absolute right-2 top-2 flex h-7 w-7 items-center justify-center rounded-lg bg-white/90 text-slate-400 opacity-0 shadow-xs transition group-hover:opacity-100 hover:bg-red-50 hover:text-red-500"
          >
            <Trash2 className="h-3 w-3" />
          </button>
        )}

        {images.length > 0 && (
          <div className="absolute bottom-2 right-2 rounded-full bg-black/40 px-2 py-0.5 text-[10px] font-medium text-white">
            {activeImg + 1}/{images.length}
          </div>
        )}
      </div>

      {/* Thumbnails */}
      <div className="flex flex-wrap gap-2">
        {images.map((_, i) => (
          <button
            key={i}
            onClick={() => setActiveImg(i)}
            className={`relative h-12 w-12 shrink-0 overflow-hidden rounded-lg border-2 transition-all ${activeImg === i
              ? "border-slate-900 shadow-xs"
              : "border-transparent hover:border-slate-300"
              }`}
          >
            <img src={images[i]?.thumbnail_url ?? images[i]?.url} alt="" loading="lazy" className="h-full w-full object-cover" />
          </button>
        ))}
        {isEdit && (
            <button className="flex items-center justify-center w-12 h-12 rounded-lg border-2 border-dashed border-slate-300 text-slate-400 hover:text-primary-500 hover:border-primary-300 hover:bg-primary-50/50 transition-all duration-300 shrink-0 relative overflow-hidden group shadow-xs bg-white">
              <Plus className="w-4 h-4 group-hover:scale-125 transition-transform duration-300" />
              <input
                type="file"
                multiple
                accept="image/*"
                className="absolute inset-0 opacity-0 cursor-pointer"
                onChange={onUpload}
              />
            </button>
        )}
      </div>

      {isEdit && images.length > 1 && (
        <p className="text-center text-[10px] text-slate-400">Click to select · trash to remove</p>
      )}
    </div>
  );
}
