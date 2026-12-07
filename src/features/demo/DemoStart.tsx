import { useState } from 'react'

import { Alert, AlertDescription } from '@/components/ui/alert'
import { Button } from '@/components/ui/button'
import { useAuth } from '@/features/auth/useAuth'
import { DEMO_CHOICES, type DemoKind } from '@/lib/demo'
import { errorMessage } from '@/lib/errors'

/**
 * The two demo buttons (demo build only). Each makes a sandbox company and opens it, signed
 * in, with no email or password. `onBusy` lets the sign-in page hold its redirect until the
 * company exists.
 */
export function DemoStart({
  onBusy,
  onStarted,
}: {
  onBusy: (busy: boolean) => void
  onStarted: () => void
}) {
  const { startDemo } = useAuth()
  const [busy, setBusy] = useState<DemoKind | null>(null)
  const [error, setError] = useState<string | null>(null)

  async function start(kind: DemoKind) {
    setError(null)
    setBusy(kind)
    onBusy(true)
    try {
      await startDemo(kind)
      onStarted()
    } catch (e) {
      setError(errorMessage(e))
    } finally {
      setBusy(null)
      onBusy(false)
    }
  }

  return (
    <div className="grid gap-3">
      <p className="text-sm text-muted-foreground">
        Try SAN with a company of your own: no email, password or card. It is removed after 24
        hours.
      </p>
      {DEMO_CHOICES.map((c) => (
        <div key={c.kind} className="grid gap-1">
          <Button
            type="button"
            variant={c.kind === 'filled' ? 'default' : 'outline'}
            disabled={busy !== null}
            onClick={() => void start(c.kind)}
          >
            {busy === c.kind ? 'Making your company...' : c.label}
          </Button>
          <p className="text-xs text-muted-foreground">{c.hint}</p>
        </div>
      ))}
      {error && (
        <Alert variant="destructive">
          <AlertDescription>{error}</AlertDescription>
        </Alert>
      )}
    </div>
  )
}
