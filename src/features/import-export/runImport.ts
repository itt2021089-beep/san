import type { Json } from '@/lib/database.types'
import { supabase } from '@/lib/supabase'

import type { ImportPayload } from './parseWorkbook'

export type ImportCounts = {
  categories: number
  employees: number
  assets: number
  accessories: number
  changes: number
  faults: number
  /** Stock items with an opening balance written by this run (0 when re-run). */
  stock_items: number
  /** Departments created by an import from another layout. */
  departments?: number
  /** Assets that got a new tag (their old one is kept in old_tag). */
  new_tags?: number
}

const COUNT_KEYS: (keyof ImportCounts)[] = [
  'categories',
  'employees',
  'assets',
  'accessories',
  'changes',
  'faults',
  'stock_items',
]

/** The function returns plain JSON; this checks it really is the counts before they are shown. */
export function toImportCounts(value: Json | null): ImportCounts {
  if (value && typeof value === 'object' && !Array.isArray(value)) {
    const o = value as Record<string, Json | undefined>
    if (COUNT_KEYS.every((k) => typeof o[k] === 'number')) return o as unknown as ImportCounts
  }
  throw new Error(
    'The import answered with something unexpected. Check the assets list before trying again.',
  )
}

/** Calls import_workbook(): admin-only, one transaction, safe to repeat (docs/SCHEMA.md). */
export async function runImport(payload: ImportPayload): Promise<ImportCounts> {
  const { data, error } = await supabase.rpc('import_workbook', {
    p_payload: payload as unknown as Json,
  })
  if (error) throw error
  return toImportCounts(data)
}
