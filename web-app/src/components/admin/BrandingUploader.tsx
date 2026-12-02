import { useRef, useState } from 'react';
import { ImageUp, Trash2 } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../ui/Button';
import ResponsiveImage from '../ui/ResponsiveImage';
import { storefrontApi } from '../../api/storefront';
import { apiErrorMessage } from '../../utils/apiError';
import type { BrandingAsset, StoreBranding } from '../../types/storefront';

const COPY: Record<BrandingAsset, { label: string; hint: string }> = {
  logo: {
    label: 'Logo',
    hint: 'Shown in the store header. A PNG with a transparent background, at least 320 pixels wide, works best.',
  },
  favicon: {
    label: 'Favicon',
    hint: 'The icon in browser tabs and on phone home screens. Use a square image, ideally 512 × 512 PNG.',
  },
};

const ACCEPT = 'image/png,image/jpeg,image/webp,image/gif,image/avif';

interface BrandingUploaderProps {
  asset: BrandingAsset;
  branding: StoreBranding;
  onChange: (branding: StoreBranding) => void;
}

/**
 * Upload, replace or remove the store's logo or favicon (Settings › Store details). The server
 * checks the file, strips its metadata and makes the sizes the storefront needs.
 */
export default function BrandingUploader({ asset, branding, onChange }: BrandingUploaderProps) {
  const inputRef = useRef<HTMLInputElement>(null);
  const [busy, setBusy] = useState(false);
  const current = branding[asset];
  const { label, hint } = COPY[asset];

  const run = async (action: () => Promise<{ message: string; branding: StoreBranding }>, failure: string) => {
    setBusy(true);
    try {
      const result = await action();
      onChange(result.branding);
      toast.success(result.message);
    } catch (error) {
      toast.error(apiErrorMessage(error, failure));
    } finally {
      setBusy(false);
      if (inputRef.current) inputRef.current.value = '';
    }
  };

  const handleFile = (file: File | undefined) => {
    if (!file) return;
    run(() => storefrontApi.uploadBranding(asset, file), `Couldn't upload the ${asset}`);
  };

  return (
    <div className="space-y-2">
      <p className="block text-sm font-medium text-neutral-700">{label}</p>
      <div className="flex items-center gap-4 rounded-xl border border-neutral-200 p-3">
        <div
          className={`shrink-0 flex items-center justify-center rounded-lg bg-neutral-50 border border-neutral-200 overflow-hidden ${
            asset === 'logo' ? 'w-40 h-16' : 'w-16 h-16'
          }`}
        >
          {current ? (
            asset === 'logo' && branding.logo ? (
              <ResponsiveImage image={branding.logo} alt="Store logo" sizes="160px" className="max-h-14 max-w-[9.5rem] w-auto h-auto object-contain" />
            ) : (
              <img src={current.url} alt="Favicon" className="w-12 h-12 object-cover rounded" />
            )
          ) : (
            <span className="text-xs text-neutral-400">None</span>
          )}
        </div>
        <div className="min-w-0 flex-1">
          <p className="text-sm text-neutral-800 truncate">{current ? current.filename : `No ${asset} uploaded`}</p>
          <p className="text-xs text-neutral-500 mt-0.5">{hint}</p>
        </div>
        <div className="flex shrink-0 gap-2">
          <input
            ref={inputRef}
            type="file"
            accept={ACCEPT}
            className="hidden"
            aria-label={`Upload ${asset}`}
            onChange={(e) => handleFile(e.target.files?.[0])}
          />
          <Button
            size="sm"
            variant="outline"
            onClick={() => inputRef.current?.click()}
            disabled={busy}
            isLoading={busy}
            leftIcon={<ImageUp className="w-3.5 h-3.5" />}
          >
            {current ? 'Replace' : 'Upload'}
          </Button>
          {current && (
            <Button
              size="sm"
              variant="ghost"
              onClick={() => run(() => storefrontApi.removeBranding(asset), `Couldn't remove the ${asset}`)}
              disabled={busy}
              leftIcon={<Trash2 className="w-3.5 h-3.5" />}
              className="text-red-600 hover:bg-red-50"
            >
              Remove
            </Button>
          )}
        </div>
      </div>
    </div>
  );
}
