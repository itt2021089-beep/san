import { ASSET_STATUS_LABELS, CONDITION_LABELS, FAULT_STATUS_LABELS, labelOf } from './constants'
import type { AssetStatus, Condition, FaultStatus } from './db'
import { orgSettings } from './format'

/**
 * The company's own words (Settings → Wording, organizations.labels). SAN's defaults live in
 * constants.ts; this merges the company's renames over them, the way format.ts does dates and
 * money. Screens read the words from here, never from the *_LABELS maps (labels.test.ts checks).
 * The database only ever stores codes.
 */
export type LabelList = 'status' | 'condition' | 'fault_status'
export type CompanyLabels = Partial<Record<LabelList, Record<string, string>>>

export const DEFAULT_LABELS = {
  status: ASSET_STATUS_LABELS,
  condition: CONDITION_LABELS,
  fault_status: FAULT_STATUS_LABELS,
} as const

/** The stored jsonb, read defensively: anything that isn't a word for a known code is ignored. */
export function readLabels(raw: unknown): CompanyLabels {
  const out: CompanyLabels = {}
  if (!raw || typeof raw !== 'object') return out
  for (const list of Object.keys(DEFAULT_LABELS) as LabelList[]) {
    const words = (raw as Record<string, unknown>)[list]
    if (!words || typeof words !== 'object') continue
    const known = DEFAULT_LABELS[list] as Record<string, string>
    const kept = Object.entries(words as Record<string, unknown>).filter(
      ([code, w]) => code in known && typeof w === 'string' && w.trim() !== '',
    ) as [string, string][]
    if (kept.length) out[list] = Object.fromEntries(kept)
  }
  return out
}

function merged<K extends string>(list: LabelList, defaults: Record<K, string>): Record<K, string> {
  return { ...defaults, ...(orgSettings().labels[list] ?? {}) } as Record<K, string>
}

/** Every status with the company's word, in SAN's order. */
export const statusLabels = () => merged<AssetStatus>('status', ASSET_STATUS_LABELS)
export const conditionLabels = () => merged<Condition>('condition', CONDITION_LABELS)
export const faultStatusLabels = () => merged<FaultStatus>('fault_status', FAULT_STATUS_LABELS)

export const statusLabel = (code: string | null | undefined) => labelOf(statusLabels(), code)
export const conditionLabel = (code: string | null | undefined) => labelOf(conditionLabels(), code)
export const faultStatusLabel = (code: string | null | undefined) =>
  labelOf(faultStatusLabels(), code)

/** "Department" or the company's word for it (Class, Ward, Branch). */
export const departmentWord = () => orgSettings().departmentWord
export const departmentWordPlural = () => orgSettings().departmentWordPlural

/** Pick-list options for a list, in the company's words. */
export function labelOptions<K extends string>(labels: Record<K, string>) {
  return (Object.entries(labels) as [K, string][]).map(([value, label]) => ({ value, label }))
}

/**
 * A word typed in a spreadsheet back to its code: the company's word or SAN's default, case and
 * spacing ignored. Null when it is neither.
 */
export function codeFor(list: LabelList, word: string): string | null {
  const w = word.trim().toLowerCase().replace(/\s+/g, ' ')
  if (!w) return null
  const company = orgSettings().labels[list] ?? {}
  for (const [code, label] of Object.entries(company)) if (label.toLowerCase() === w) return code
  for (const [code, label] of Object.entries(DEFAULT_LABELS[list] as Record<string, string>))
    if (label.toLowerCase() === w) return code
  return null
}

/** The statuses in SAN's order (In Use first), for sorting. */
export const STATUS_ORDER: string[] = Object.keys(ASSET_STATUS_LABELS)
