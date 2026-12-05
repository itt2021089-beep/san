import { Link, Navigate } from 'react-router'

import { Alert, AlertDescription } from '@/components/ui/alert'
import { Button } from '@/components/ui/button'
import { useAuth } from '@/features/auth/useAuth'
import { useCompany } from '@/features/org/useOrg'

import { setupLaterKey } from './templates'

/**
 * On Home while setup isn't finished: an admin who hasn't chosen "Finish later" in this tab is
 * sent to the wizard; afterwards a banner leads back to it. Viewers get one line explaining why
 * the lists may be empty.
 */
export function SetupBanner() {
  const { profile } = useAuth()
  const org = useCompany()
  if (org.setup_completed_at) return null

  if (profile?.role !== 'admin') {
    return (
      <Alert>
        <AlertDescription>IT is still setting SAN up, so some lists may be empty.</AlertDescription>
      </Alert>
    )
  }
  if (sessionStorage.getItem(setupLaterKey(org.id)) !== '1') return <Navigate to="/setup" replace />
  return (
    <Alert>
      <AlertDescription className="flex flex-wrap items-center justify-between gap-3">
        <span>Setup isn&apos;t finished yet.</span>
        <Button asChild size="sm">
          <Link to="/setup">Continue setup</Link>
        </Button>
      </AlertDescription>
    </Alert>
  )
}
