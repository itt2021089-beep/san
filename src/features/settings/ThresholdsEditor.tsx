import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'

import { Field } from '@/components/Field'
import { QueryState } from '@/components/QueryState'
import { Alert, AlertDescription } from '@/components/ui/alert'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { dashboardKeys } from '@/features/dashboard/useDashboard'
import { orgKeys } from '@/features/org/useOrg'
import { errorMessage } from '@/lib/errors'
import { supabase } from '@/lib/supabase'

import { currentValues, type ThresholdKey, THRESHOLDS, validateThreshold } from './thresholds'

// Columns of the company's own row (organizations) since phase 2; RLS returns only that row.
function useThresholdRows() {
  return useQuery({
    queryKey: [...orgKeys.all, 'thresholds'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('organizations')
        .select('id, reminder_window_days, report_rate_limit, report_rate_limit_total')
        .single()
      if (error) throw error
      return {
        id: data.id,
        rows: THRESHOLDS.map((t) => ({ key: t.key, value: data[t.key] as unknown })),
      }
    },
  })
}

function useSaveThresholds(orgId: number) {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: async (values: Record<ThresholdKey, number>) => {
      const { error } = await supabase.from('organizations').update(values).eq('id', orgId)
      if (error) throw error
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: orgKeys.all })
      // The dashboard's flags, reminders and window all depend on these.
      void qc.invalidateQueries({ queryKey: dashboardKeys.all })
    },
  })
}

/** The thresholds for reminders, repair-vs-replace and QR reports. Only IT can change them. */
export function ThresholdsEditor({ canEdit }: { canEdit: boolean }) {
  const rows = useThresholdRows()
  // Kept here, not in the form: saving refreshes the stored values, which rebuilds the form.
  const [saved, setSaved] = useState(false)
  if (!rows.data) return <QueryState isLoading={rows.isLoading} error={rows.error} />
  // Keyed on what is stored, so a save (or another tab's save) refreshes the boxes.
  return (
    <ThresholdsForm
      key={JSON.stringify(rows.data)}
      orgId={rows.data.id}
      initial={currentValues(rows.data.rows)}
      canEdit={canEdit}
      saved={saved}
      setSaved={setSaved}
    />
  )
}

function ThresholdsForm({
  orgId,
  initial,
  canEdit,
  saved,
  setSaved,
}: {
  orgId: number
  initial: ReturnType<typeof currentValues>
  canEdit: boolean
  saved: boolean
  setSaved: (saved: boolean) => void
}) {
  const save = useSaveThresholds(orgId)
  const [text, setText] = useState(() =>
    Object.fromEntries(THRESHOLDS.map((t) => [t.key, String(initial[t.key])])),
  )
  const errors = Object.fromEntries(
    THRESHOLDS.map((t) => [t.key, validateThreshold(t, text[t.key])]),
  )
  const invalid = Object.values(errors).some(Boolean)
  const unchanged = THRESHOLDS.every((t) => Number(text[t.key]) === initial[t.key])

  return (
    <form
      className="grid gap-4 sm:grid-cols-2"
      onSubmit={(e) => {
        e.preventDefault()
        setSaved(false)
        const values = Object.fromEntries(
          THRESHOLDS.map((t) => [t.key, Number(text[t.key])]),
        ) as Record<ThresholdKey, number>
        save.mutate(values, {
          onSuccess: () => setSaved(true),
        })
      }}
    >
      {THRESHOLDS.map((t) => (
        <Field
          key={t.key}
          label={t.label}
          htmlFor={`threshold-${t.key}`}
          hint={t.hint}
          error={canEdit ? (errors[t.key] ?? undefined) : undefined}
        >
          <div className="flex items-center gap-2">
            <Input
              id={`threshold-${t.key}`}
              inputMode="numeric"
              className="max-w-28"
              value={text[t.key]}
              disabled={!canEdit}
              onChange={(e) => {
                setSaved(false)
                setText({ ...text, [t.key]: e.target.value })
              }}
            />
            {t.suffix && <span className="text-sm text-muted-foreground">{t.suffix}</span>}
          </div>
        </Field>
      ))}
      {save.error && (
        <Alert variant="destructive" className="sm:col-span-2">
          <AlertDescription>{errorMessage(save.error)}</AlertDescription>
        </Alert>
      )}
      {canEdit && (
        <div className="flex items-center gap-3 sm:col-span-2">
          <Button type="submit" disabled={invalid || unchanged || save.isPending}>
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
