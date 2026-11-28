import { Outlet } from 'react-router'

import { Button } from '@/components/ui/button'
import { setOrgSettings } from '@/lib/format'

import { applyMainColour } from './brand'
import { toOrgSettings, useOrg } from './useOrg'

/**
 * Loads the company settings before any signed-in screen renders, so every formatter and
 * label (money, dates, staff ID) follows them from the first paint. After Settings -> Company
 * saves, the row is read again and the screens below re-render with the new values.
 */
export function OrgGate() {
  const org = useOrg()

  if (org.isPending) {
    return (
      <div
        role="status"
        aria-live="polite"
        className="flex min-h-dvh items-center justify-center text-muted-foreground"
      >
        Loading...
      </div>
    )
  }
  if (org.isError) {
    return (
      <div className="flex min-h-dvh flex-col items-center justify-center gap-3 p-4 text-center">
        <p>Could not load the company settings. Check the connection and try again.</p>
        <Button onClick={() => void org.refetch()}>Try again</Button>
      </div>
    )
  }

  setOrgSettings(toOrgSettings(org.data))
  applyMainColour(org.data.main_colour)
  // A new key when the row changes, so screens that read the settings once render afresh.
  return <Outlet key={org.dataUpdatedAt} />
}
