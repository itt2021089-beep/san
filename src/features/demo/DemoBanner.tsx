import { useState } from 'react'
import { useNavigate } from 'react-router'

import { Button } from '@/components/ui/button'
import { useAuth } from '@/features/auth/useAuth'
import { useCompany } from '@/features/org/useOrg'
import { DEMO_BANNER } from '@/lib/demo'
import { errorMessage } from '@/lib/errors'

/** On every screen of a demo sandbox: what it is, "View as a manager" and "Start over". */
export function DemoBanner() {
  const company = useCompany()
  const { profile, isAnonymous, setDemoRole, signOut } = useAuth()
  const navigate = useNavigate()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  if (!company.is_sandbox) return null

  const asManager = profile?.role === 'viewer'

  async function run(fn: () => Promise<void>) {
    setError(null)
    setBusy(true)
    try {
      await fn()
    } catch (e) {
      setError(errorMessage(e))
    } finally {
      setBusy(false)
    }
  }

  return (
    <div
      role="note"
      className="flex flex-wrap items-center gap-x-4 gap-y-2 border-b bg-muted px-4 py-2 text-sm"
    >
      <p className="flex-1">{DEMO_BANNER}</p>
      {isAnonymous && (
        <Button
          size="sm"
          variant="outline"
          disabled={busy}
          onClick={() => void run(() => setDemoRole(asManager ? 'admin' : 'viewer'))}
        >
          {asManager ? 'Back to IT admin' : 'View as a manager'}
        </Button>
      )}
      <Button
        size="sm"
        variant="outline"
        disabled={busy}
        onClick={() =>
          void run(async () => {
            await signOut()
            void navigate('/login', { replace: true })
          })
        }
      >
        Start over
      </Button>
      {error && <p className="w-full text-destructive">{error}</p>}
    </div>
  )
}
