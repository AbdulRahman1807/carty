import { User, Package, Heart, MapPin, type LucideIcon } from 'lucide-react';
import { ACCOUNT_TABS, type AccountTab } from '../../lib/account';

const TAB_META: Record<AccountTab, { icon: LucideIcon; label: string }> = {
  profile: { icon: User, label: 'Profile' },
  orders: { icon: Package, label: 'Orders' },
  wishlist: { icon: Heart, label: 'Wishlist' },
  addresses: { icon: MapPin, label: 'Addresses' },
};

/** The account page's tab bar. */
export default function AccountTabs({ activeTab, onChange }: { activeTab: AccountTab; onChange: (tab: AccountTab) => void }) {
  return (
    <div className="bg-white border-b border-neutral-200 sticky top-16 z-40 shadow-sm overflow-x-auto hide-scrollbar">
      <div className="max-w-[1400px] mx-auto px-4 sm:px-6 lg:px-8">
        <div className="flex gap-6 sm:gap-10 min-w-max">
          {ACCOUNT_TABS.map((tabKey) => {
            const { icon: TabIcon, label } = TAB_META[tabKey];
            const isActive = activeTab === tabKey;
            return (
              <button
                key={tabKey}
                onClick={() => onChange(tabKey)}
                className={`flex items-center gap-2 py-4 border-b-2 font-bold text-sm transition-all whitespace-nowrap ${isActive
                  ? 'border-primary-600 text-primary-700'
                  : 'border-transparent text-neutral-500 hover:text-neutral-900 hover:border-neutral-300'
                  }`}
              >
                <TabIcon className={`w-4 h-4 sm:w-5 sm:h-5 ${isActive ? 'text-primary-600' : 'text-neutral-400'}`} />
                {label}
              </button>
            );
          })}
        </div>
      </div>
    </div>
  );
}
