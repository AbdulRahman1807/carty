import { useCallback, useEffect } from 'react';
import { useSearchParams } from 'react-router';
import { tabFromSearchParams, type AccountTab } from '../lib/account';

/** The open tab of the account page: ?tab= in the address, which choosing a tab changes. */
export function useAccountTab() {
  const [searchParams, setSearchParams] = useSearchParams();
  const activeTab = tabFromSearchParams(searchParams);
  const setActiveTab = useCallback((tab: AccountTab) => setSearchParams({ tab }), [setSearchParams]);

  // An unknown or missing tab shows the profile, and the address says so.
  const named = searchParams.get('tab');
  useEffect(() => {
    if (named !== activeTab) setSearchParams({ tab: activeTab }, { replace: true });
  }, [named, activeTab, setSearchParams]);

  return { activeTab, setActiveTab };
}
