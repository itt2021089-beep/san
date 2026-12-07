import type { DateFormat, StaffIdType } from './db'
import type { CompanyLabels } from './labels'

/**
 * The company settings every formatter and label follows (organizations row, step 3).
 *
 * The signed-in screens load the row once (useOrg) and call setOrgSettings before any page
 * renders, so the plain functions below can be used anywhere, including module-level helpers
 * and Excel exports, without passing the company around. Tests pass settings explicitly.
 * Defaults match the neutral row a fresh database starts with.
 */
export type OrgSettings = {
  name: string
  shortName: string
  currency: string
  dateFormat: DateFormat
  timeZone: string
  staffIdType: StaffIdType
  /** The company's renamed labels (src/lib/labels.ts reads them). */
  labels: CompanyLabels
  departmentWord: string
  departmentWordPlural: string
}

export const DEFAULT_ORG_SETTINGS: OrgSettings = {
  name: 'My company',
  shortName: 'My company',
  currency: 'USD',
  dateFormat: 'DD/MM/YYYY',
  timeZone: 'UTC',
  staffIdType: 'free_text',
  labels: {},
  departmentWord: 'Department',
  departmentWordPlural: 'Departments',
}

let current: OrgSettings = DEFAULT_ORG_SETTINGS

export function setOrgSettings(s: Partial<OrgSettings>) {
  current = { ...DEFAULT_ORG_SETTINGS, ...s }
}

export function orgSettings(): OrgSettings {
  return current
}

function writeDate(y: string, m: string, d: string, f: DateFormat): string {
  if (f === 'MM/DD/YYYY') return `${m}/${d}/${y}`
  if (f === 'YYYY-MM-DD') return `${y}-${m}-${d}`
  return `${d}/${m}/${y}`
}

/** 'YYYY-MM-DD' (a business date from the database) -> the company's date format. No time zone involved. */
export function formatDate(isoDate: string | null | undefined, s: OrgSettings = current): string {
  if (!isoDate) return ''
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(isoDate)
  return m ? writeDate(m[1], m[2], m[3], s.dateFormat) : isoDate
}

/** A timestamp -> date and 'HH:mm' in the company's timezone and date format. */
export function formatDateTime(
  timestamp: string | null | undefined,
  s: OrgSettings = current,
): string {
  if (!timestamp) return ''
  const d = new Date(timestamp)
  if (Number.isNaN(d.getTime())) return timestamp
  const parts = new Intl.DateTimeFormat('en-GB', {
    timeZone: s.timeZone,
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  }).formatToParts(d)
  const get = (t: string) => parts.find((p) => p.type === t)?.value ?? ''
  return `${writeDate(get('year'), get('month'), get('day'), s.dateFormat)} ${get('hour')}:${get('minute')}`
}

/** Today in the company's timezone as 'YYYY-MM-DD', for date inputs and defaults (SQL: org_today()). */
export function todayInOrg(now: Date = new Date(), s: OrgSettings = current): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: s.timeZone }).format(now)
}

/**
 * Money in the company's currency through Intl.NumberFormat: 'LKR 12,500', '$12,500.00'.
 * Currencies whose symbol is just the code (LKR) drop the cents when there are none, as
 * Phoenix's Excel did; the rest keep the currency's usual decimals.
 */
export function formatMoney(
  amount: number | string | null | undefined,
  s: OrgSettings = current,
): string {
  if (amount === null || amount === undefined || amount === '') return ''
  const n = typeof amount === 'number' ? amount : Number(amount)
  if (!Number.isFinite(n)) return ''
  const base = new Intl.NumberFormat('en-US', { style: 'currency', currency: s.currency })
  const codeOnly = base
    .formatToParts(0)
    .some((p) => p.type === 'currency' && p.value === s.currency)
  if (!codeOnly) return base.format(n)
  const hasCents = Math.round(n * 100) % 100 !== 0
  return new Intl.NumberFormat('en-US', {
    style: 'currency',
    currency: s.currency,
    currencyDisplay: 'code',
    minimumFractionDigits: hasCents ? 2 : 0,
    maximumFractionDigits: 2,
  })
    .format(n)
    .replace(/^([A-Z]{3})\s*/, '$1 ')
}

/** formatMoney, but 0 instead of blank: 'LKR 0', '$0.00'. */
export function formatMoneyOrZero(
  amount: number | string | null | undefined,
  s: OrgSettings = current,
) {
  return formatMoney(amount, s) || formatMoney(0, s)
}

/** 'Price' -> 'Price (LKR)'. For labels and Excel headers. */
export function moneyLabel(label: string, s: OrgSettings = current): string {
  return `${label} (${s.currency})`
}

/** '12,500' / 'LKR 12500' / '$12,500.00' -> 12500 as text, for parsing typed or imported amounts. */
export function stripMoney(text: string, s: OrgSettings = current): string {
  return text.replace(new RegExp(`${s.currency}|LKR|Rs\\.?`, 'gi'), '').replace(/[$€£¥₹,\s]/g, '')
}
