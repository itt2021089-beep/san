import type { Json } from '@/lib/database.types'
import { DEFAULT_LABELS, type CompanyLabels, type LabelList } from '@/lib/labels'

export const LABEL_LISTS: { list: LabelList; title: string; hint: string }[] = [
  { list: 'status', title: 'Asset status', hint: 'On badges, filters, the asset page and Excel.' },
  { list: 'condition', title: 'Condition', hint: 'At issue and return, on forms and in Excel.' },
  { list: 'fault_status', title: 'Fault status', hint: 'On the Faults page and in Excel.' },
]

export type Drafts = Record<LabelList, Record<string, string>>

/** What the boxes start with: the company's word where it has one, else SAN's. */
export function toDrafts(labels: CompanyLabels): Drafts {
  const out = {} as Drafts
  for (const list of Object.keys(DEFAULT_LABELS) as LabelList[]) {
    out[list] = { ...(DEFAULT_LABELS[list] as Record<string, string>), ...(labels[list] ?? {}) }
  }
  return out
}

/** One message per code that can't be saved; the database checks the same (organizations_validate). */
export function wordErrors(words: Record<string, string>): Record<string, string> {
  const errors: Record<string, string> = {}
  const seen = new Map<string, string>()
  for (const [code, raw] of Object.entries(words)) {
    const w = raw.trim()
    if (!w) errors[code] = 'Type a word, or press Reset.'
    else if (w.length > 30) errors[code] = 'At most 30 characters.'
    else if (seen.has(w.toLowerCase())) errors[code] = `Same as ${seen.get(w.toLowerCase())}.`
    else seen.set(w.toLowerCase(), w)
  }
  return errors
}

/** The jsonb to store: only the words that differ from SAN's, trimmed. */
export function toLabelsJson(drafts: Drafts): { [key: string]: Json } {
  const out: { [key: string]: Json } = {}
  for (const list of Object.keys(drafts) as LabelList[]) {
    const defaults = DEFAULT_LABELS[list] as Record<string, string>
    const changed = Object.entries(drafts[list])
      .map(([code, w]) => [code, w.trim()] as const)
      .filter(([code, w]) => w !== defaults[code])
    if (changed.length) out[list] = Object.fromEntries(changed)
  }
  return out
}

export function departmentWordError(w: string): string | null {
  const t = w.trim()
  if (!t) return 'Type a word.'
  if (t.length > 30) return 'At most 30 characters.'
  return null
}
