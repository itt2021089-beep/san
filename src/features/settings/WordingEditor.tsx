import { useMutation, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'

import { Field } from '@/components/Field'
import { Alert, AlertDescription } from '@/components/ui/alert'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { orgKeys, useCompany, useFeatures } from '@/features/org/useOrg'
import { errorMessage } from '@/lib/errors'
import { DEFAULT_LABELS, type LabelList, readLabels } from '@/lib/labels'
import { supabase } from '@/lib/supabase'

import {
  departmentWordError,
  type Drafts,
  LABEL_LISTS,
  toDrafts,
  toLabelsJson,
  wordErrors,
} from './wordingForm'

/**
 * Settings → Wording: the company's own words for statuses, conditions, fault statuses and
 * departments. Only what's shown changes; the database keeps its codes, and Change Log types
 * keep SAN's words (they're history).
 */
export function WordingEditor({ canEdit }: { canEdit: boolean }) {
  const company = useCompany()
  const faultsOn = useFeatures().faults
  const qc = useQueryClient()
  const [drafts, setDrafts] = useState<Drafts>(() => toDrafts(readLabels(company.labels)))
  const [dept, setDept] = useState(company.department_word)
  const [deptPlural, setDeptPlural] = useState(company.department_word_plural)
  const [saved, setSaved] = useState(false)

  const errors = Object.fromEntries(
    LABEL_LISTS.map(({ list }) => [list, wordErrors(drafts[list])]),
  ) as Record<LabelList, Record<string, string>>
  const deptError = departmentWordError(dept)
  const deptPluralError = departmentWordError(deptPlural)
  const invalid =
    Object.values(errors).some((e) => Object.keys(e).length > 0) || !!deptError || !!deptPluralError

  const save = useMutation({
    mutationFn: async () => {
      const { error } = await supabase
        .from('organizations')
        .update({
          labels: toLabelsJson(drafts),
          department_word: dept.trim(),
          department_word_plural: deptPlural.trim(),
        })
        .eq('id', company.id)
      if (error) throw error
    },
    onSuccess: () => {
      setSaved(true)
      void qc.invalidateQueries({ queryKey: orgKeys.all })
    },
  })

  const setWord = (list: LabelList, code: string, word: string) => {
    setSaved(false)
    setDrafts({ ...drafts, [list]: { ...drafts[list], [code]: word } })
  }

  return (
    <form
      className="grid gap-6"
      onSubmit={(e) => {
        e.preventDefault()
        setSaved(false)
        save.mutate()
      }}
    >
      <p className="text-sm text-muted-foreground">
        Use the words your people already use. They change on every screen, printout and Excel file;
        what&apos;s already recorded stays as it is. Change Log types keep SAN&apos;s words, because
        they are history.
      </p>

      <section className="grid gap-3">
        <h2 className="text-sm font-semibold">Department</h2>
        <p className="-mt-2 text-xs text-muted-foreground">
          Who an item serves: a school might say Class, a clinic Ward, a shop Branch. Items with
          none show as Common.
        </p>
        <div className="grid gap-3 sm:grid-cols-2">
          <Field
            label="One"
            htmlFor="dept-word"
            error={canEdit ? (deptError ?? undefined) : undefined}
          >
            <Input
              id="dept-word"
              value={dept}
              maxLength={30}
              disabled={!canEdit}
              onChange={(e) => {
                setSaved(false)
                setDept(e.target.value)
              }}
            />
          </Field>
          <Field
            label="More than one"
            htmlFor="dept-word-plural"
            error={canEdit ? (deptPluralError ?? undefined) : undefined}
          >
            <Input
              id="dept-word-plural"
              value={deptPlural}
              maxLength={30}
              disabled={!canEdit}
              onChange={(e) => {
                setSaved(false)
                setDeptPlural(e.target.value)
              }}
            />
          </Field>
        </div>
      </section>

      {LABEL_LISTS.filter(({ list }) => list !== 'fault_status' || faultsOn).map(
        ({ list, title, hint }) => (
          <section key={list} className="grid gap-3">
            <h2 className="text-sm font-semibold">{title}</h2>
            <p className="-mt-2 text-xs text-muted-foreground">{hint}</p>
            <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
              {Object.entries(DEFAULT_LABELS[list] as Record<string, string>).map(
                ([code, sanWord]) => {
                  const id = `word-${list}-${code}`
                  const value = drafts[list][code]
                  return (
                    <Field
                      key={code}
                      label={sanWord}
                      htmlFor={id}
                      error={canEdit ? errors[list][code] : undefined}
                    >
                      <div className="flex gap-2">
                        <Input
                          id={id}
                          value={value}
                          maxLength={30}
                          disabled={!canEdit}
                          onChange={(e) => setWord(list, code, e.target.value)}
                        />
                        {canEdit && value !== sanWord && (
                          <Button
                            type="button"
                            variant="ghost"
                            size="sm"
                            onClick={() => setWord(list, code, sanWord)}
                          >
                            Reset
                          </Button>
                        )}
                      </div>
                    </Field>
                  )
                },
              )}
            </div>
          </section>
        ),
      )}

      <p className="rounded-lg border bg-muted/40 p-3 text-sm" aria-label="Preview">
        <span className="text-muted-foreground">Reads as: </span>
        &ldquo;{company.company_code}-LAP-001 is {drafts.status.in_use.trim() || '…'}, with Ann
        Example in the Finance {dept.trim().toLowerCase() || '…'}. Condition:{' '}
        {drafts.condition.good.trim() || '…'}. Spares are {drafts.status.spare.trim() || '…'}
        .&rdquo;
      </p>

      {save.error && (
        <Alert variant="destructive">
          <AlertDescription>{errorMessage(save.error)}</AlertDescription>
        </Alert>
      )}
      {canEdit && (
        <div className="flex items-center gap-3">
          <Button type="submit" disabled={invalid || save.isPending}>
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
