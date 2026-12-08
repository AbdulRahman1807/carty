import { useEffect, useState } from 'react';
import { useSearchParams } from 'react-router';
import { tabFromSearchParams, type AccountTab } from '../lib/account';

/** The open tab of the account page, kept in step with ?tab= in the address in both directions. */
export function useAccountTab() {
  const [searchParams, setSearchParams] = useSearchParams();
  const [activeTab, setActiveTab] = useState<AccountTab>(() => tabFromSearchParams(searchParams));

  useEffect(() => {
    setSearchParams({ tab: activeTab });
  }, [activeTab, setSearchParams]);

  useEffect(() => {
    const nextTab = tabFromSearchParams(searchParams);
    setActiveTab((current) => (current === nextTab ? current : nextTab));
  }, [searchParams]);

  return { activeTab, setActiveTab };
}
