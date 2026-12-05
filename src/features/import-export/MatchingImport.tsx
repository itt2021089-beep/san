import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { AlertTriangle, Info, Upload } from 'lucide-react'
import { useMemo, useState } from 'react'

import { QueryState } from '@/components/QueryState'
import { Alert, AlertDescription, AlertTitle } from '@/components/ui/alert'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Input } from '@/components/ui/input'
import { NativeSelect } from '@/components/ui/native-select'
import { useAccessoryTypes, useCategories, useDepartments } from '@/features/lookups/useLookups'
import { useCompany } from '@/features/org/useOrg'
import { ASSET_STATUS_LABELS, CONDITION_LABELS } from '@/lib/constants'
import type { Json } from '@/lib/database.types'
import type { AssetStatus, Condition, DateFormat, StaffIdType } from '@/lib/db'
import { errorMessage } from '@/lib/errors'
import { staffIdLabel } from '@/lib/staffId'
import { supabase } from '@/lib/supabase'

import {
  ASSET_FIELDS,
  type AssetField,
  buildPayload,
  type CategoryChoice,
  type DepartmentChoice,
  distinctValues,
  type FieldDef,
  guessColumns,
  guessMatching,
  headersOf,
  headerSignature,
  type Known,
  type Matching,
  PERSON_FIELDS,
  type PersonField,
  refreshValues,
} from './matching'
import type { Sheets } from './parseWorkbook'
import { type ImportCounts, runImport } from './runImport'

const keyOf = (v: string) => v.trim().toLowerCase().replace(/\s+/g, ' ')

/** What SAN already holds, for guessing and for finding holders by name. */
function useKnown() {
  const categories = useCategories()
  const departments = useDepartments()
  const accessories = useAccessoryTypes()
  const people = useQuery({
    queryKey: ['import', 'people'],
    queryFn: async () => {
      const { data, error } = await supabase.from('employees').select('full_name, staff_id')
      if (error) throw error
      return data
    },
  })
  const all = [categories, departments, accessories, people]
  const known: Known | null =
    categories.data && departments.data && accessories.data && people.data
      ? {
          categories: categories.data.map((c) => ({ name: c.name, tag_prefix: c.tag_prefix })),
          departments: departments.data.map((d) => d.name),
          accessoryTypes: accessories.data.map((a) => a.name),
          people: people.data,
        }
      : null
  return {
    known,
    isLoading: all.some((q) => q.isLoading),
    error: all.find((q) => q.error)?.error ?? null,
  }
}

type Saved = { id: number; name: string; mapping: Json }

/** A matching saved for the same headers, if there is one (phase 3 decision 12). */
function useSavedMatching(signature: string) {
  return useQuery({
    queryKey: ['import', 'mappings', signature],
    queryFn: async (): Promise<Saved | null> => {
      const { data, error } = await supabase
        .from('import_mappings')
        .select('id, name, mapping')
        .eq('header_signature', signature)
        .order('updated_at', { ascending: false, nullsFirst: false })
        .limit(1)
      if (error) throw error
      return data[0] ?? null
    },
  })
}

/** A kind or department "to create" last time that SAN now has is simply that one. */
function settle(m: Matching, known: Known): Matching {
  const category = { ...m.category }
  for (const [k, c] of Object.entries(category)) {
    if (c.kind !== 'create') continue
    const have = known.categories.find((x) => keyOf(x.name) === keyOf(c.name))
    if (have) category[k] = { kind: 'existing', name: have.name }
  }
  const department = { ...m.department }
  for (const [k, d] of Object.entries(department)) {
    if (d.kind !== 'create') continue
    const have = known.departments.find((x) => keyOf(x) === keyOf(d.name))
    if (have) department[k] = { kind: 'existing', name: have }
  }
  return { ...m, category, department }
}

/** The headers of the chosen sheets: the same layout gives the same signature. */
function signatureOf(sheets: Sheets, m: Pick<Matching, 'assetsSheet' | 'peopleSheet'>): string {
  const headers = [
    ...(m.assetsSheet ? headersOf(sheets[m.assetsSheet] ?? []) : []),
    ...(m.peopleSheet ? headersOf(sheets[m.peopleSheet] ?? []).map((h) => `people:${h}`) : []),
  ]
  return headerSignature(headers) || 'empty'
}

/**
 * Import any spreadsheet: check the guessed sheets, columns and values on one screen, type any
 * missing staff IDs, then import. Nothing leaves the computer until Import is pressed.
 */
export function MatchingImport({
  sheets,
  fileName,
  onDone,
}: {
  sheets: Sheets
  fileName: string
  onDone: (counts: ImportCounts) => void
}) {
  const { known, isLoading, error } = useKnown()
  const first = useMemo(() => (known ? guessMatching(sheets, known) : null), [known, sheets])
  const saved = useSavedMatching(first ? signatureOf(sheets, first) : 'pending')

  if (!known || !first || saved.isLoading) {
    return <QueryState isLoading={isLoading || saved.isLoading} error={error ?? saved.error} />
  }
  // A saved matching for these headers is used as it was left, with any new values guessed.
  const start = saved.data
    ? refreshValues(
        settle({ ...first, ...(saved.data.mapping as unknown as Matching) }, known),
        sheets,
        known,
      )
    : first
  return (
    <MatchingForm
      key={saved.data?.id ?? 'new'}
      sheets={sheets}
      known={known}
      start={start}
      savedName={saved.data?.name ?? fileName.replace(/\.xlsx$/i, '').slice(0, 60)}
      reused={Boolean(saved.data)}
      onDone={onDone}
    />
  )
}

function MatchingForm({
  sheets,
  known,
  start,
  savedName,
  reused,
  onDone,
}: {
  sheets: Sheets
  known: Known
  start: Matching
  savedName: string
  reused: boolean
  onDone: (counts: ImportCounts) => void
}) {
  const org = useCompany()
  const qc = useQueryClient()
  const [m, setM] = useState<Matching>(start)
  const [typedIds, setTypedIds] = useState<Record<string, string>>({})
  const [name, setName] = useState(savedName)
  const update = (next: Matching) => setM(refreshValues(next, sheets, known))

  const sheetNames = Object.keys(sheets).filter((n) => sheets[n].length > 0)
  const aRows = m.assetsSheet ? (sheets[m.assetsSheet] ?? []) : []
  const pRows = m.peopleSheet ? (sheets[m.peopleSheet] ?? []) : []
  const label = staffIdLabel(org.staff_id_type as StaffIdType)

  const result = useMemo(
    () =>
      buildPayload(sheets, m, {
        companyCode: org.company_code,
        dateFormat: org.date_format as DateFormat,
        staffIdType: org.staff_id_type as StaffIdType,
        known,
        typedIds,
      }),
    [sheets, m, org, known, typedIds],
  )

  const go = useMutation({
    mutationFn: async () => {
      const counts = await runImport(result.payload)
      // Then the choices (never row data or staff IDs), so the next file with the same headers
      // is matched by itself. Failing to remember them doesn't undo a good import.
      await supabase.from('import_mappings').upsert(
        {
          name: name.trim() || 'Spreadsheet',
          header_signature: signatureOf(sheets, m),
          mapping: m as unknown as { [key: string]: Json },
        },
        { onConflict: 'organization_id,name' },
      )
      return counts
    },
    onSuccess: (counts) => {
      void qc.invalidateQueries({ queryKey: ['import'] })
      onDone(counts)
    },
  })

  const problems = result.warnings.filter((w) => w.level === 'warning')
  const notes = result.warnings.filter((w) => w.level === 'info')
  const extraHeaders = headersOf(aRows).filter((h) => !Object.values(m.assetColumns).includes(h))

  return (
    <div className="grid gap-4">
      {reused && (
        <Alert>
          <Info />
          <AlertDescription>
            This layout was matched before (&ldquo;{savedName}&rdquo;), so those choices are filled
            in. Check them, then import.
          </AlertDescription>
        </Alert>
      )}

      <Card>
        <CardHeader>
          <CardTitle>1. Which sheet is which</CardTitle>
        </CardHeader>
        <CardContent className="grid gap-4 sm:grid-cols-2">
          <SheetSelect
            label="Assets are on"
            value={m.assetsSheet}
            options={sheetNames}
            onChange={(v) => update({ ...m, ...rematch(sheets, v, 'assets'), assetsSheet: v })}
          />
          <SheetSelect
            label="People are on"
            value={m.peopleSheet}
            options={sheetNames}
            onChange={(v) => update({ ...m, ...rematch(sheets, v, 'people'), peopleSheet: v })}
          />
        </CardContent>
      </Card>

      {m.assetsSheet && (
        <ColumnsCard
          title="2. Asset columns"
          fields={ASSET_FIELDS}
          rows={aRows}
          columns={m.assetColumns}
          onChange={(field, header) =>
            update({ ...m, assetColumns: { ...m.assetColumns, [field]: header } })
          }
        >
          {!m.assetColumns.category && (
            <FieldRow label="Every row is a">
              <NativeSelect
                value={m.defaultCategory ?? ''}
                onChange={(e) => update({ ...m, defaultCategory: e.target.value || null })}
              >
                <option value="">Pick the kind of equipment</option>
                {known.categories.map((c) => (
                  <option key={c.name}>{c.name}</option>
                ))}
              </NativeSelect>
            </FieldRow>
          )}
          {extraHeaders.length > 0 && (
            <div className="grid gap-2 border-t pt-3">
              <p className="text-sm text-muted-foreground">
                Other columns go into each asset&apos;s Notes, as &ldquo;Column: value&rdquo;.
                Untick any you don&apos;t want.
              </p>
              <div className="flex flex-wrap gap-x-4 gap-y-1">
                {extraHeaders.map((h) => (
                  <label key={h} className="flex items-center gap-2 text-sm">
                    <input
                      type="checkbox"
                      className="size-4"
                      checked={!m.ignore.includes(h)}
                      onChange={(e) =>
                        update({
                          ...m,
                          ignore: e.target.checked
                            ? m.ignore.filter((x) => x !== h)
                            : [...m.ignore, h],
                        })
                      }
                    />
                    {h}
                  </label>
                ))}
              </div>
            </div>
          )}
        </ColumnsCard>
      )}

      {m.peopleSheet && (
        <ColumnsCard
          title="People columns"
          fields={PERSON_FIELDS.map((f) => (f.key === 'staff_id' ? { ...f, label } : f))}
          rows={pRows}
          columns={m.personColumns}
          onChange={(field, header) =>
            update({ ...m, personColumns: { ...m.personColumns, [field]: header } })
          }
        />
      )}

      <ValuesCard m={m} aRows={aRows} pRows={pRows} known={known} update={update} />

      {result.missingIds.length > 0 && (
        <Card>
          <CardHeader>
            <CardTitle>People with no {label}</CardTitle>
          </CardHeader>
          <CardContent className="grid gap-3">
            <p className="text-sm text-muted-foreground">
              SAN tells people apart by their {label}, so it never makes one up. Type it, or leave
              it blank: that person is left out and their items come in held by nobody.
            </p>
            {result.missingIds.map((p) => (
              <FieldRow key={p.name} label={p.name}>
                <Input
                  aria-label={`${label} for ${p.name}`}
                  value={typedIds[p.name] ?? ''}
                  onChange={(e) => setTypedIds({ ...typedIds, [p.name]: e.target.value })}
                  className="max-w-48"
                  autoComplete="off"
                />
              </FieldRow>
            ))}
          </CardContent>
        </Card>
      )}

      <Card>
        <CardHeader>
          <CardTitle>What this will bring in</CardTitle>
        </CardHeader>
        <CardContent className="grid gap-2 text-sm">
          <p>
            {result.counts.assets} asset{result.counts.assets === 1 ? '' : 's'} and{' '}
            {result.counts.people} {result.counts.people === 1 ? 'person' : 'people'}.
            {result.counts.newTags > 0 &&
              ` ${result.counts.newTags} have no ${org.company_code} tag: each gets one, unless SAN already has an asset with that old tag. The old tag is kept and can be searched.`}
            {result.counts.newCategories > 0 &&
              ` ${result.counts.newCategories} new kind${result.counts.newCategories === 1 ? '' : 's'} of equipment.`}
            {result.counts.newDepartments > 0 &&
              ` ${result.counts.newDepartments} new department${result.counts.newDepartments === 1 ? '' : 's'}.`}
          </p>
          <p className="text-muted-foreground">
            Each new asset gets a Received row in the Change Log, and an Issued row when someone
            holds it.
          </p>
        </CardContent>
      </Card>

      {problems.length > 0 && (
        <Alert variant="destructive">
          <AlertTriangle />
          <AlertTitle>
            {problems.length} thing{problems.length === 1 ? '' : 's'} to look at
          </AlertTitle>
          <AlertDescription>
            <ul className="list-disc space-y-1 pl-4">
              {problems.map((w) => (
                <li key={w.message}>{w.message}</li>
              ))}
            </ul>
          </AlertDescription>
        </Alert>
      )}
      {notes.length > 0 && (
        <Alert>
          <Info />
          <AlertDescription>
            <ul className="list-disc space-y-1 pl-4">
              {notes.map((w) => (
                <li key={w.message}>{w.message}</li>
              ))}
            </ul>
          </AlertDescription>
        </Alert>
      )}
      {go.error && (
        <Alert variant="destructive">
          <AlertDescription>{errorMessage(go.error)}</AlertDescription>
        </Alert>
      )}

      <div className="flex flex-wrap items-end gap-3">
        <FieldRow label="Remember these choices as">
          <Input
            value={name}
            maxLength={60}
            onChange={(e) => setName(e.target.value)}
            className="max-w-64"
          />
        </FieldRow>
        <Button
          size="lg"
          disabled={go.isPending || result.counts.assets + result.counts.people === 0}
          onClick={() => go.mutate()}
        >
          <Upload />
          {go.isPending ? 'Importing...' : 'Import'}
        </Button>
      </div>
    </div>
  )
}

/** Choosing another sheet guesses its columns afresh. */
function rematch(sheets: Sheets, name: string | null, kind: 'assets' | 'people') {
  const headers = name ? headersOf(sheets[name] ?? []) : []
  return kind === 'assets'
    ? { assetColumns: guessColumns(headers, ASSET_FIELDS) }
    : { personColumns: guessColumns(headers, PERSON_FIELDS) }
}

function FieldRow({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <label className="grid gap-1 text-sm sm:grid-cols-[12rem_1fr] sm:items-center">
      <span className="font-medium">{label}</span>
      {children}
    </label>
  )
}

function SheetSelect({
  label,
  value,
  options,
  onChange,
}: {
  label: string
  value: string | null
  options: string[]
  onChange: (v: string | null) => void
}) {
  return (
    <label className="grid gap-1 text-sm">
      <span className="font-medium">{label}</span>
      <NativeSelect value={value ?? ''} onChange={(e) => onChange(e.target.value || null)}>
        <option value="">No sheet</option>
        {options.map((o) => (
          <option key={o}>{o}</option>
        ))}
      </NativeSelect>
    </label>
  )
}

function ColumnsCard<F extends AssetField | PersonField>({
  title,
  fields,
  rows,
  columns,
  onChange,
  children,
}: {
  title: string
  fields: FieldDef<F>[]
  rows: Sheets[string]
  columns: Record<F, string | null>
  onChange: (field: F, header: string | null) => void
  children?: React.ReactNode
}) {
  const headers = headersOf(rows)
  return (
    <Card>
      <CardHeader>
        <CardTitle>{title}</CardTitle>
      </CardHeader>
      <CardContent className="grid gap-3">
        {fields.map((f) => {
          const h = columns[f.key]
          const sample = h ? distinctValues(rows.slice(0, 20), h).slice(0, 3).join(', ') : ''
          return (
            <FieldRow key={f.key} label={f.label}>
              <div className="grid gap-1">
                <NativeSelect
                  value={h ?? ''}
                  onChange={(e) => onChange(f.key, e.target.value || null)}
                >
                  <option value="">Not on the sheet</option>
                  {headers.map((x) => (
                    <option key={x}>{x}</option>
                  ))}
                </NativeSelect>
                {sample && <span className="truncate text-xs text-muted-foreground">{sample}</span>}
              </div>
            </FieldRow>
          )
        })}
        {children}
      </CardContent>
    </Card>
  )
}

function ValuesCard({
  m,
  aRows,
  pRows,
  known,
  update,
}: {
  m: Matching
  aRows: Sheets[string]
  pRows: Sheets[string]
  known: Known
  update: (m: Matching) => void
}) {
  const statuses = distinctValues(aRows, m.assetColumns.status)
  const conditions = distinctValues(aRows, m.assetColumns.condition)
  const categories = distinctValues(aRows, m.assetColumns.category)
  const departments = [
    ...new Map(
      [
        ...distinctValues(aRows, m.assetColumns.department),
        ...distinctValues(pRows, m.personColumns.department),
      ].map((v) => [keyOf(v), v]),
    ).values(),
  ]
  if (!statuses.length && !conditions.length && !categories.length && !departments.length) {
    return null
  }
  return (
    <Card>
      <CardHeader>
        <CardTitle>3. What the sheet&apos;s words mean</CardTitle>
      </CardHeader>
      <CardContent className="grid gap-6">
        {categories.length > 0 && (
          <ValueGroup title="Kinds of equipment">
            {categories.map((v) => (
              <CategoryValue
                key={v}
                value={v}
                choice={m.category[keyOf(v)]}
                known={known}
                onChange={(c) => update({ ...m, category: { ...m.category, [keyOf(v)]: c } })}
              />
            ))}
          </ValueGroup>
        )}
        {statuses.length > 0 && (
          <ValueGroup title="Status">
            {statuses.map((v) => (
              <FieldRow key={v} label={v}>
                <NativeSelect
                  value={m.status[keyOf(v)] ?? 'spare'}
                  onChange={(e) =>
                    update({
                      ...m,
                      status: { ...m.status, [keyOf(v)]: e.target.value as AssetStatus },
                    })
                  }
                >
                  {Object.entries(ASSET_STATUS_LABELS).map(([code, l]) => (
                    <option key={code} value={code}>
                      {l}
                    </option>
                  ))}
                </NativeSelect>
              </FieldRow>
            ))}
          </ValueGroup>
        )}
        {conditions.length > 0 && (
          <ValueGroup title="Condition">
            {conditions.map((v) => (
              <FieldRow key={v} label={v}>
                <NativeSelect
                  value={m.condition[keyOf(v)] ?? 'good'}
                  onChange={(e) =>
                    update({
                      ...m,
                      condition: { ...m.condition, [keyOf(v)]: e.target.value as Condition },
                    })
                  }
                >
                  {Object.entries(CONDITION_LABELS).map(([code, l]) => (
                    <option key={code} value={code}>
                      {l}
                    </option>
                  ))}
                </NativeSelect>
              </FieldRow>
            ))}
          </ValueGroup>
        )}
        {departments.length > 0 && (
          <ValueGroup title="Departments">
            {departments.map((v) => (
              <DepartmentValue
                key={v}
                value={v}
                choice={m.department[keyOf(v)]}
                known={known}
                onChange={(c) => update({ ...m, department: { ...m.department, [keyOf(v)]: c } })}
              />
            ))}
          </ValueGroup>
        )}
      </CardContent>
    </Card>
  )
}

function ValueGroup({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <section className="grid gap-2">
      <h3 className="text-sm font-semibold">{title}</h3>
      {children}
    </section>
  )
}

function CategoryValue({
  value,
  choice,
  known,
  onChange,
}: {
  value: string
  choice: CategoryChoice | undefined
  known: Known
  onChange: (c: CategoryChoice) => void
}) {
  const selected =
    !choice || choice.kind === 'create'
      ? 'create'
      : choice.kind === 'skip'
        ? 'skip'
        : `${choice.kind}:${choice.name}`
  return (
    <FieldRow label={value}>
      <div className="flex flex-wrap gap-2">
        <NativeSelect
          className="max-w-64"
          value={selected}
          onChange={(e) => {
            const v = e.target.value
            if (v === 'create')
              onChange({
                kind: 'create',
                name: value.trim(),
                prefix: choice?.kind === 'create' ? choice.prefix : '',
              })
            else if (v === 'skip') onChange({ kind: 'skip' })
            else {
              const [kind, ...rest] = v.split(':')
              onChange({ kind: kind as 'existing' | 'accessory', name: rest.join(':') })
            }
          }}
        >
          <option value="create">A new kind, called &ldquo;{value.trim()}&rdquo;</option>
          <optgroup label="Kinds you have">
            {known.categories.map((c) => (
              <option key={c.name} value={`existing:${c.name}`}>
                {c.name}
              </option>
            ))}
          </optgroup>
          <optgroup label="An accessory, ticked on the holder's laptop">
            {known.accessoryTypes.map((a) => (
              <option key={a} value={`accessory:${a}`}>
                {a}
              </option>
            ))}
          </optgroup>
          <option value="skip">Leave these rows out</option>
        </NativeSelect>
        {choice?.kind === 'create' && (
          <Input
            aria-label={`Tag prefix for ${value}`}
            title="Tag prefix: 3 letters"
            className="w-20 font-mono uppercase"
            maxLength={3}
            value={choice.prefix}
            onChange={(e) => onChange({ ...choice, prefix: e.target.value.toUpperCase() })}
          />
        )}
      </div>
    </FieldRow>
  )
}

function DepartmentValue({
  value,
  choice,
  known,
  onChange,
}: {
  value: string
  choice: DepartmentChoice | undefined
  known: Known
  onChange: (c: DepartmentChoice) => void
}) {
  const selected =
    !choice || choice.kind === 'create'
      ? 'create'
      : choice.kind === 'common'
        ? 'common'
        : `existing:${choice.name}`
  return (
    <FieldRow label={value}>
      <NativeSelect
        className="max-w-64"
        value={selected}
        onChange={(e) => {
          const v = e.target.value
          if (v === 'create') onChange({ kind: 'create', name: value.trim() })
          else if (v === 'common') onChange({ kind: 'common' })
          else onChange({ kind: 'existing', name: v.slice('existing:'.length) })
        }}
      >
        <option value="create">A new department, &ldquo;{value.trim()}&rdquo;</option>
        <optgroup label="Departments you have">
          {known.departments.map((d) => (
            <option key={d} value={`existing:${d}`}>
              {d}
            </option>
          ))}
        </optgroup>
        <option value="common">Common (no department)</option>
      </NativeSelect>
    </FieldRow>
  )
}
