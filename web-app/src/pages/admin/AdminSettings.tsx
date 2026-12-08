import { useState } from 'react';
import { useSearchParams } from 'react-router';
import TeamSettings from '../../components/admin/TeamSettings';
import ActivityLog from '../../components/admin/ActivityLog';
import LegalTab from '../../components/admin/settings/LegalTab';
import PaymentsTab from '../../components/admin/settings/PaymentsTab';
import SaveBar from '../../components/admin/settings/SaveBar';
import SettingsHeader from '../../components/admin/settings/SettingsHeader';
import SettingsTabs from '../../components/admin/settings/SettingsTabs';
import ShippingTab from '../../components/admin/settings/ShippingTab';
import StoreDetailsTab from '../../components/admin/settings/StoreDetailsTab';
import StoreStatusTab from '../../components/admin/settings/StoreStatusTab';
import UnpublishDialog from '../../components/admin/settings/UnpublishDialog';
import { useAuth } from '../../contexts/useAuth';
import { useStoreSettings } from '../../hooks/useStoreSettings';
import { EDITABLE_TABS, tabFromParam, type SettingsTab } from '../../lib/storeSettings';

/**
 * Store settings for the client. The visual theme (colours, fonts, layout) isn't here on purpose:
 * it's maintained by the store's developer in config/themes and applied with store:apply_theme.
 * The open tab is in the address (?tab=); the forms and what saving and publishing do are in
 * useStoreSettings, and each tab is a component in components/admin/settings.
 */
export default function AdminSettings() {
  const { user } = useAuth();
  const [searchParams, setSearchParams] = useSearchParams();

  const activeTab = tabFromParam(searchParams.get('tab'));
  const setActiveTab = (tab: SettingsTab) => setSearchParams(tab === 'store' ? {} : { tab }, { replace: true });

  const settings = useStoreSettings({ emailVerified: Boolean(user?.emailVerified), showTab: setActiveTab });
  const [showUnpublishModal, setShowUnpublishModal] = useState(false);

  const handleUnpublish = () => {
    setShowUnpublishModal(false);
    settings.unpublish();
  };

  if (settings.loading) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[500px]">
        <div className="w-10 h-10 border-4 border-primary-600/30 border-t-primary-600 rounded-full animate-spin mb-4" />
        <p className="text-neutral-500 text-sm">Loading settings...</p>
      </div>
    );
  }

  const isEditableTab = EDITABLE_TABS.includes(activeTab);

  return (
    <div className="max-w-6xl mx-auto space-y-8">
      <SettingsHeader isPublished={settings.isPublished} isEditableTab={isEditableTab} saving={settings.saving} onSave={settings.save} />
      <SettingsTabs activeTab={activeTab} onSelect={setActiveTab} />

      {activeTab === 'store' && <StoreDetailsTab settings={settings} />}
      {activeTab === 'legal' && <LegalTab settings={settings} />}
      {activeTab === 'shipping' && <ShippingTab settings={settings} />}
      {activeTab === 'payments' && <PaymentsTab settings={settings} />}
      {activeTab === 'team' && <TeamSettings />}
      {activeTab === 'activity' && <ActivityLog />}
      {activeTab === 'status' && (
        <StoreStatusTab
          isPublished={settings.isPublished}
          isEmailVerified={Boolean(user?.emailVerified)}
          publishing={settings.publishing}
          onPublish={settings.publish}
          onRequestUnpublish={() => setShowUnpublishModal(true)}
        />
      )}

      {isEditableTab && <SaveBar saving={settings.saving} onSave={settings.save} />}
      {showUnpublishModal && <UnpublishDialog onCancel={() => setShowUnpublishModal(false)} onConfirm={handleUnpublish} />}
    </div>
  );
}
