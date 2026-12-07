import { useMutation, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'

import { Alert, AlertDescription } from '@/components/ui/alert'
import { Button } from '@/components/ui/button'
import { dashboardKeys } from '@/features/dashboard/useDashboard'
import { orgKeys, useCompany } from '@/features/org/useOrg'
import { errorMessage } from '@/lib/errors'
import { sandboxFeatures } from '@/lib/demo'
import { featuresOf, type Features, FEATURES, toFeatureColumns } from '@/lib/features'
import { supabase } from '@/lib/supabase'

import { FeatureSwitches } from './FeatureSwitches'

/** Settings → Features: which optional parts of SAN this company uses. */
export function FeaturesEditor({ canEdit }: { canEdit: boolean }) {
  const company = useCompany()
  const stored = featuresOf(company)
  // Kept here, not in the form: saving refreshes the stored values, which rebuilds the form.
  const [saved, setSaved] = useState(false)
  // Keyed on what is stored, so a save (or another tab's save) refreshes the boxes.
  return (
    <FeaturesForm
      key={JSON.stringify(stored)}
      orgId={company.id}
      sandbox={company.is_sandbox}
      stored={stored}
      canEdit={canEdit}
      saved={saved}
      setSaved={setSaved}
    />
  )
}

function FeaturesForm({
  orgId,
  sandbox,
  stored,
  canEdit,
  saved,
  setSaved,
}: {
  orgId: number
  sandbox: boolean
  stored: Features
  canEdit: boolean
  saved: boolean
  setSaved: (saved: boolean) => void
}) {
  const qc = useQueryClient()
  const [value, setValue] = useState(stored)
  const save = useMutation({
    mutationFn: async (f: Features) => {
      const { error } = await supabase
        .from('organizations')
        .update(toFeatureColumns(sandboxFeatures(f, sandbox)))
        .eq('id', orgId)
      if (error) throw error
    },
    onSuccess: () => {
      setSaved(true)
      void qc.invalidateQueries({ queryKey: orgKeys.all })
      void qc.invalidateQueries({ queryKey: dashboardKeys.all })
    },
  })
  const unchanged = FEATURES.every((k) => value[k] === stored[k])

  return (
    <form
      className="grid gap-4"
      onSubmit={(e) => {
        e.preventDefault()
        setSaved(false)
        save.mutate(value)
      }}
    >
      <p className="text-sm text-muted-foreground">
        Turn off the parts of SAN you don't use. They disappear from every screen; anything already
        recorded is kept, and comes back as it was when you turn them on again.
      </p>
      <FeatureSwitches
        value={value}
        sandbox={sandbox}
        disabled={!canEdit || save.isPending}
        onChange={(next) => {
          setSaved(false)
          setValue(next)
        }}
      />
      {save.error && (
        <Alert variant="destructive">
          <AlertDescription>{errorMessage(save.error)}</AlertDescription>
        </Alert>
      )}
      {canEdit && (
        <div className="flex items-center gap-3">
          <Button type="submit" disabled={unchanged || save.isPending}>
            {save.isPending ? 'Saving...' : 'Save'}
          </Button>
          {saved && (
            <span role="status" className="text-sm text-muted-foreground">
              Saved.
            </span>
          )}
        </div>
      )}
    </form>
  )
}
