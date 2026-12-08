import { AlertTriangle } from 'lucide-react';
import type { PinStateCheck } from '../../services/addressMetadataService';

/** Tells the customer when India Post lists their PIN under a different state than the one they chose. */
export default function PinStateNotice({ check, selectedState }: { check: PinStateCheck | null; selectedState: string }) {
  if (check?.status !== 'mismatch') return null;

  return (
    <div
      role="status"
      data-testid="pin-state-notice"
      className="mt-3 flex items-start gap-2 rounded-lg border border-amber-200 bg-amber-50 px-3 py-2 text-xs text-amber-900"
    >
      <AlertTriangle className="mt-0.5 h-3.5 w-3.5 shrink-0 text-amber-600" />
      <span>
        India Post lists PIN {check.pin} under {check.expected_states.join(' / ')}, but you selected{' '}
        {check.selected_state || selectedState}. Please check your state: it decides the GST shown on
        your invoice. If it&apos;s correct, you can continue.
      </span>
    </div>
  );
}
