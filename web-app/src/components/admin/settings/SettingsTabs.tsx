import { Store, Truck, Scale, CreditCard, Radio, Users, History, type LucideIcon } from 'lucide-react';
import { SETTINGS_TABS, type SettingsTab } from '../../../lib/storeSettings';

const ICONS: Record<SettingsTab, LucideIcon> = {
  store: Store,
  legal: Scale,
  shipping: Truck,
  payments: CreditCard,
  team: Users,
  activity: History,
  status: Radio,
};

interface Props {
  activeTab: SettingsTab;
  onSelect: (tab: SettingsTab) => void;
}

/** The row of tabs. */
export default function SettingsTabs({ activeTab, onSelect }: Props) {
  return (
    <div role="tablist" className="flex overflow-x-auto border-b border-neutral-200 gap-2 pb-px scrollbar-hide">
      {SETTINGS_TABS.map((tab) => {
        const Icon = ICONS[tab.id];
        const isActive = activeTab === tab.id;
        return (
          <button
            key={tab.id}
            role="tab"
            aria-selected={isActive}
            onClick={() => onSelect(tab.id)}
            className={`flex items-center gap-2 px-5 py-3 text-sm font-semibold rounded-t-xl transition-all whitespace-nowrap border-b-2 ${
              isActive
                ? 'border-primary-600 text-primary-600 bg-white shadow-sm'
                : 'border-transparent text-neutral-500 hover:text-neutral-900 hover:bg-neutral-50'
            }`}
          >
            <Icon className="w-4 h-4" />
            <span>{tab.label}</span>
          </button>
        );
      })}
    </div>
  );
}
