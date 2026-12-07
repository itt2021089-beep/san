import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'

import { QueryState } from '@/components/QueryState'
import { Alert, AlertDescription } from '@/components/ui/alert'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import {
  lookupKeys,
  useAccessoryTypes,
  useCategories,
  useDepartments,
} from '@/features/lookups/useLookups'
import { errorMessage } from '@/lib/errors'
import { supabase } from '@/lib/supabase'
import { departmentWordPlural } from '@/lib/labels'

import { suggestPrefix } from './guess'

type Table = 'categories' | 'departments' | 'accessory_types'
type Item = { id: number; name: string; is_active: boolean; note?: string }

/** Which list rows something already points at: those can't be unticked here. */
function useInUse() {
  return useQuery({
    queryKey: [...lookupKeys.all, 'in-use'],
    queryFn: async () => {
      const [assets, people, accessories] = await Promise.all([
        supabase.from('assets').select('category_id, department_id'),
        supabase.from('employees').select('department_id'),
        supabase.from('asset_accessories').select('accessory_type_id'),
      ])
      for (const r of [assets, people, accessories]) if (r.error) throw r.error
      return {
        categories: new Set((assets.data ?? []).map((a) => a.category_id)),
        departments: new Set(
          [...(assets.data ?? []), ...(people.data ?? [])]
            .map((r) => r.department_id)
            .filter((d): d is number => d !== null),
        ),
        accessory_types: new Set((accessories.data ?? []).map((a) => a.accessory_type_id)),
      }
    },
  })
}

/**
 * The wizard's fourth step: the template's lists as tick-boxes, already ticked. Unticking sets
 * a row inactive (hidden from the pick-lists, never deleted), and only when nothing uses it
 * (phase 3 decision 6). Each tick saves at once.
 */
export function SetupLists() {
  const categories = useCategories()
  const departments = useDepartments()
  const accessories = useAccessoryTypes()
  const inUse = useInUse()

  if (!categories.data || !departments.data || !accessories.data || !inUse.data) {
    const pending = [categories, departments, accessories, inUse]
    return (
      <QueryState
        isLoading={pending.some((q) => q.isLoading)}
        error={pending.find((q) => q.error)?.error ?? null}
      />
    )
  }

  return (
    <div className="grid gap-8">
      <p className="text-sm text-muted-foreground">
        Untick what you don&apos;t have; add anything missing. Each change is saved straight away.
      </p>
      <ListSection
        title="Kinds of equipment"
        table="categories"
        items={categories.data.map((c) => ({
          id: c.id,
          name: c.name,
          is_active: c.is_active,
          note: c.tag_prefix,
        }))}
        used={inUse.data.categories}
        takenPrefixes={categories.data.map((c) => c.tag_prefix)}
      />
      <ListSection
        title={departmentWordPlural()}
        table="departments"
        items={departments.data}
        used={inUse.data.departments}
      />
      <ListSection
        title="Accessories given with a laptop or desktop"
        table="accessory_types"
        items={accessories.data}
        used={inUse.data.accessory_types}
      />
    </div>
  )
}

function ListSection({
  title,
  table,
  items,
  used,
  takenPrefixes,
}: {
  title: string
  table: Table
  items: Item[]
  used: Set<number>
  takenPrefixes?: string[]
}) {
  const qc = useQueryClient()
  const [name, setName] = useState('')
  const [prefix, setPrefix] = useState('')
  const [prefixTyped, setPrefixTyped] = useState(false)
  const shownPrefix = prefixTyped ? prefix : suggestPrefix(name, takenPrefixes ?? [])

  const toggle = useMutation({
    mutationFn: async ({ id, active }: { id: number; active: boolean }) => {
      const { error } = await supabase.from(table).update({ is_active: active }).eq('id', id)
      if (error) throw error
    },
    onSuccess: () => void qc.invalidateQueries({ queryKey: lookupKeys.all }),
  })
  const add = useMutation({
    mutationFn: async () => {
      const { error } =
        table === 'categories'
          ? await supabase
              .from('categories')
              .insert({ name: name.trim(), tag_prefix: shownPrefix.trim().toUpperCase() })
          : await supabase.from(table).insert({ name: name.trim() })
      if (error) throw error
    },
    onSuccess: () => {
      setName('')
      setPrefix('')
      setPrefixTyped(false)
      void qc.invalidateQueries({ queryKey: lookupKeys.all })
    },
  })
  const error = toggle.error ?? add.error
  const canAdd =
    name.trim().length > 0 && (table !== 'categories' || /^[A-Za-z]{3}$/.test(shownPrefix.trim()))

  return (
    <section className="grid gap-3">
      <h2 className="font-medium">{title}</h2>
      {items.length === 0 && <p className="text-sm text-muted-foreground">None yet.</p>}
      <div className="grid gap-x-4 gap-y-2 sm:grid-cols-2">
        {items.map((it) => {
          const locked = used.has(it.id) && it.is_active
          return (
            <label key={it.id} className="flex items-center gap-2 text-sm">
              <input
                type="checkbox"
                className="size-4"
                checked={it.is_active}
                disabled={locked || toggle.isPending}
                onChange={(e) => toggle.mutate({ id: it.id, active: e.target.checked })}
              />
              <span>{it.name}</span>
              {it.note && (
                <span className="font-mono text-xs text-muted-foreground">{it.note}</span>
              )}
              {locked && <span className="text-xs text-muted-foreground">(in use)</span>}
            </label>
          )
        })}
      </div>
      <form
        className="flex flex-wrap items-end gap-2"
        onSubmit={(e) => {
          e.preventDefault()
          if (canAdd) add.mutate()
        }}
      >
        <Input
          aria-label={`Add to ${title.toLowerCase()}`}
          placeholder="Add another..."
          className="max-w-64"
          value={name}
          onChange={(e) => setName(e.target.value)}
        />
        {table === 'categories' && (
          <Input
            aria-label="Tag prefix (3 letters)"
            title="Tag prefix: 3 letters, used in the asset tags"
            className="w-20 font-mono uppercase"
            maxLength={3}
            value={shownPrefix}
            onChange={(e) => {
              setPrefixTyped(true)
              setPrefix(e.target.value.toUpperCase())
            }}
          />
        )}
        <Button type="submit" variant="outline" disabled={!canAdd || add.isPending}>
          Add
        </Button>
      </form>
      {error && (
        <Alert variant="destructive">
          <AlertDescription>{errorMessage(error)}</AlertDescription>
        </Alert>
      )}
    </section>
  )
}
