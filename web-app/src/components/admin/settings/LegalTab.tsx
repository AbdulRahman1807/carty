import GstInvoicingCard from './GstInvoicingCard';
import LegalDisclosuresCard from './LegalDisclosuresCard';
import type { StoreSettingsState } from '../../../hooks/useStoreSettings';

interface Props {
  settings: Pick<StoreSettingsState, 'legal' | 'setLegal' | 'contact' | 'businessSettings' | 'setBusinessSettings' | 'taxRegistration'>;
}

/** Legal & tax: the legal disclosures, then GST and invoicing. */
export default function LegalTab({ settings }: Props) {
  return (
    <>
      <LegalDisclosuresCard legal={settings.legal} setLegal={settings.setLegal} contact={settings.contact} />
      <GstInvoicingCard settings={settings} />
    </>
  );
}
