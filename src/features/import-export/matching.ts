/**
 * Excel column matching (docs/BUILD_PLAN.md, phase 3 decisions 7 to 14).
 *
 * Any reasonable spreadsheet of assets and people becomes the payload import_workbook() takes:
 *   1. guessSheets / guessColumns: which sheet holds what, and which column is which field,
 *      from the header names and a list of common synonyms;
 *   2. guessValues: what each distinct status, condition, category and department written on
 *      the sheet means in SAN;
 *   3. buildPayload: the rows, read through those choices. Nothing is silently dropped: every
 *      column not matched to a field goes into Notes as "Header: value", unless ignored.
 *
 * Pure functions over plain rows (readWorkbook gives them), so every rule is unit-tested. The
 * file never leaves the browser. Privacy: a warning never contains a staff ID.
 */
import { codeFor } from '@/lib/labels'
import type { AssetStatus, Condition, DateFormat, StaffIdType } from '@/lib/db'
import { tidyName } from '@/lib/names'
import { normaliseStaffId, staffIdLabel, staffIdRule } from '@/lib/staffId'

import { suggestPrefix } from '@/features/setup/guess'

import type { ImportPayload, Row, Sheets, Warning } from './parseWorkbook'
import { toAmount } from './parseWorkbook'

// ---------------------------------------------------------------------------
// Fields
// ---------------------------------------------------------------------------
export type AssetField =
  | 'asset_tag'
  | 'category'
  | 'make'
  | 'model'
  | 'serial_number'
  | 'status'
  | 'condition'
  | 'holder_name'
  | 'holder_staff_id'
  | 'department'
  | 'date_assigned'
  | 'specification'
  | 'purchase_date'
  | 'purchase_price'
  | 'supplier'
  | 'invoice_no'
  | 'warranty_until'
  | 'notes'

export type PersonField = 'full_name' | 'staff_id' | 'department' | 'designation' | 'contact_no'

export type FieldDef<F extends string> = { key: F; label: string; synonyms: string[] }

/** Synonyms are compared after normaliseHeader(), so case, spaces and dots don't matter. */
export const ASSET_FIELDS: FieldDef<AssetField>[] = [
  {
    key: 'asset_tag',
    label: 'Asset tag',
    synonyms: [
      'asset tag',
      'tag',
      'asset no',
      'asset number',
      'asset id',
      'tag no',
      'tag number',
      'inventory no',
      'inventory number',
      'item code',
      'asset code',
      'label',
      'sticker',
    ],
  },
  {
    key: 'category',
    label: 'Kind of equipment',
    synonyms: [
      'category',
      'type',
      'item type',
      'asset type',
      'equipment type',
      'device type',
      'item',
      'equipment',
      'device',
      'kind',
      'class',
      'asset class',
    ],
  },
  { key: 'make', label: 'Make', synonyms: ['make', 'brand', 'manufacturer', 'vendor brand'] },
  { key: 'model', label: 'Model', synonyms: ['model', 'model no', 'model number', 'model name'] },
  {
    key: 'serial_number',
    label: 'Serial number',
    synonyms: ['serial number', 'serial', 'serial no', 's/n', 'sn', 'service tag', 'imei'],
  },
  { key: 'status', label: 'Status', synonyms: ['status', 'state', 'asset status', 'availability'] },
  { key: 'condition', label: 'Condition', synonyms: ['condition', 'physical condition', 'health'] },
  {
    key: 'holder_name',
    label: 'Held by (name)',
    synonyms: [
      'assigned to',
      'given to',
      'issued to',
      'user',
      'holder',
      'employee',
      'employee name',
      'staff name',
      'name',
      'owner',
      'custodian',
      'used by',
      'allocated to',
    ],
  },
  {
    key: 'holder_staff_id',
    label: 'Held by (staff ID)',
    synonyms: [
      'staff id',
      'employee id',
      'employee no',
      'employee number',
      'emp no',
      'emp id',
      'nic',
      'nic no',
      'nid',
      'nid no',
      'id no',
      'id number',
      'passport',
      'passport no',
    ],
  },
  {
    key: 'department',
    label: 'Department',
    synonyms: [
      'department',
      'dept',
      'division',
      'section',
      'team',
      'unit',
      'cost centre',
      'cost center',
    ],
  },
  {
    key: 'date_assigned',
    label: 'Date given',
    synonyms: [
      'date assigned',
      'date issued',
      'issue date',
      'issued on',
      'assigned on',
      'date given',
      'handover date',
      'allocation date',
    ],
  },
  {
    key: 'specification',
    label: 'Specification',
    synonyms: ['specification', 'specs', 'spec', 'configuration', 'config', 'description'],
  },
  {
    key: 'purchase_date',
    label: 'Purchase date',
    synonyms: [
      'purchase date',
      'date of purchase',
      'bought on',
      'date purchased',
      'acquired',
      'acquisition date',
      'invoice date',
    ],
  },
  {
    key: 'purchase_price',
    label: 'Price',
    synonyms: ['purchase price', 'price', 'cost', 'value', 'amount', 'unit price', 'purchase cost'],
  },
  {
    key: 'supplier',
    label: 'Supplier',
    synonyms: ['supplier', 'vendor', 'bought from', 'purchased from', 'seller', 'dealer'],
  },
  {
    key: 'invoice_no',
    label: 'Invoice no',
    synonyms: ['invoice no', 'invoice number', 'invoice', 'bill no', 'po no'],
  },
  {
    key: 'warranty_until',
    label: 'Warranty until',
    synonyms: [
      'warranty until',
      'warranty',
      'warranty end',
      'warranty expiry',
      'warranty expires',
      'warranty date',
      'end of warranty',
    ],
  },
  { key: 'notes', label: 'Notes', synonyms: ['notes', 'note', 'remarks', 'comments', 'comment'] },
]

export const PERSON_FIELDS: FieldDef<PersonField>[] = [
  {
    key: 'full_name',
    label: 'Name',
    synonyms: ['name', 'full name', 'employee name', 'staff name', 'employee', 'person'],
  },
  {
    key: 'staff_id',
    label: 'Staff ID',
    synonyms: [
      'staff id',
      'employee id',
      'employee no',
      'employee number',
      'emp no',
      'emp id',
      'nic',
      'nic no',
      'nid',
      'nid no',
      'id no',
      'id number',
      'id',
      'passport',
      'passport no',
    ],
  },
  {
    key: 'department',
    label: 'Department',
    synonyms: ['department', 'dept', 'division', 'section', 'team', 'unit'],
  },
  {
    key: 'designation',
    label: 'Job title',
    synonyms: ['designation', 'job title', 'title', 'position', 'role'],
  },
  {
    key: 'contact_no',
    label: 'Phone',
    synonyms: ['contact no', 'contact number', 'phone', 'mobile', 'telephone', 'tel', 'contact'],
  },
]

/** "S/N.", " Serial  No " -> "s/n", "serial no". */
export function normaliseHeader(h: string): string {
  return h
    .toLowerCase()
    .replace(/\(.*?\)/g, ' ')
    .replace(/[._:#*]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
}

/** The headers of a sheet, in order. Every row carries every header (readWorkbook). */
export function headersOf(rows: Row[]): string[] {
  return rows.length ? Object.keys(rows[0]) : []
}

/** The same layout gives the same signature, whatever the order of the columns. */
export function headerSignature(headers: string[]): string {
  return [...new Set(headers.map(normaliseHeader).filter(Boolean))].sort().join('|').slice(0, 4000)
}

/**
 * Which column is which field. An exact synonym wins over a header that merely contains one,
 * and each column is used for one field only.
 */
export function guessColumns<F extends string>(
  headers: string[],
  fields: FieldDef<F>[],
): Record<F, string | null> {
  const out = Object.fromEntries(fields.map((f) => [f.key, null])) as Record<F, string | null>
  const used = new Set<string>()
  const norm = new Map(headers.map((h) => [h, normaliseHeader(h)]))
  const pass = (test: (header: string, synonym: string) => boolean) => {
    for (const f of fields) {
      if (out[f.key]) continue
      for (const syn of f.synonyms) {
        const h = headers.find((x) => !used.has(x) && test(norm.get(x) ?? '', syn))
        if (h) {
          out[f.key] = h
          used.add(h)
          break
        }
      }
    }
  }
  pass((h, s) => h === s)
  pass((h, s) => s.length >= 4 && (h.startsWith(s + ' ') || h.endsWith(' ' + s)))
  return out
}

/** Which sheet holds the assets and which the people, from their names and headers. */
export function guessSheets(sheets: Sheets): { assets: string | null; people: string | null } {
  const names = Object.keys(sheets).filter((n) => sheets[n].length > 0)
  const score = (name: string, fields: FieldDef<string>[], words: string[]) => {
    const cols = guessColumns(headersOf(sheets[name]), fields)
    const matched = Object.values(cols).filter(Boolean).length
    const named = words.some((w) => name.toLowerCase().includes(w)) ? 3 : 0
    return matched + named
  }
  const best = (fields: FieldDef<string>[], words: string[], not?: string | null) =>
    names
      .filter((n) => n !== not)
      .map((n) => ({ n, s: score(n, fields, words) }))
      .sort((a, b) => b.s - a.s)[0]
  const a = best(ASSET_FIELDS, ['asset', 'register', 'inventory', 'equipment', 'device'])
  // One sheet with data is the asset sheet, whatever it is called.
  const assets = a && (a.s >= 3 || (names.length === 1 && a.s > 0)) ? a.n : null
  const p = best(PERSON_FIELDS, ['people', 'staff', 'employee', 'user', 'person'], assets)
  // A people sheet needs both a name and an ID column, or it is probably something else.
  const pCols = p ? guessColumns(headersOf(sheets[p.n]), PERSON_FIELDS) : null
  const people = p && pCols?.full_name && pCols.staff_id && p.s >= 3 ? p.n : null
  return { assets, people }
}

// ---------------------------------------------------------------------------
// Values
// ---------------------------------------------------------------------------
const STATUS_WORDS: Record<AssetStatus, string[]> = {
  in_use: [
    'in use',
    'issued',
    'assigned',
    'allocated',
    'working',
    'active',
    'with user',
    'deployed',
    'in service',
    'used',
    'using',
    'occupied',
  ],
  spare: [
    'spare',
    'available',
    'in stock',
    'stock',
    'unused',
    'free',
    'not in use',
    'idle',
    'unassigned',
    'store',
    'in store',
    'ready',
  ],
  under_repair: [
    'under repair',
    'repair',
    'in repair',
    'at vendor',
    'sent for repair',
    'repairing',
    'with vendor',
    'service',
  ],
  faulty: [
    'faulty',
    'broken',
    'not working',
    'defective',
    'dead',
    'out of order',
    'damaged',
    'fault',
    'error',
    'needs repair',
  ],
  lost_stolen: ['lost', 'stolen', 'missing', 'lost / stolen', 'lost/stolen'],
  retired: ['retired', 'old', 'obsolete', 'decommissioned', 'end of life', 'eol'],
  disposed: [
    'disposed',
    'sold',
    'scrapped',
    'written off',
    'write off',
    'e-waste',
    'ewaste',
    'thrown',
  ],
}

const CONDITION_WORDS: Record<Condition, string[]> = {
  new: ['new', 'brand new', 'unused', 'boxed'],
  good: ['good', 'ok', 'okay', 'fine', 'excellent', 'very good', 'working'],
  fair: ['fair', 'average', 'used', 'satisfactory', 'normal'],
  poor: ['poor', 'bad', 'worn', 'old'],
  damaged: ['damaged', 'broken', 'cracked', 'faulty'],
}

/** Category words people use, to the SAN category names the templates use. */
const CATEGORY_WORDS: Record<string, string[]> = {
  laptop: ['notebook', 'macbook', 'ultrabook', 'laptop computer'],
  desktop: ['pc', 'computer', 'cpu', 'workstation', 'tower', 'desktop pc', 'system unit', 'imac'],
  monitor: ['screen', 'display', 'lcd', 'led', 'tft'],
  'mobile phone': ['phone', 'mobile', 'smartphone', 'cell phone', 'iphone', 'android'],
  'ip phone': ['desk phone', 'voip phone', 'telephone'],
  'air conditioner': ['ac', 'a/c', 'aircon', 'air con', 'air conditioning', 'split ac'],
  printer: ['laser printer', 'inkjet', 'mfp', 'photocopier', 'copier'],
  headset: ['headphones', 'headphone'],
  'access point': ['wifi', 'wi-fi', 'wap', 'ap'],
  'server / nas': ['server', 'nas'],
  'cctv / nvr': ['cctv', 'nvr', 'dvr', 'camera system'],
  tablet: ['ipad', 'tab'],
  router: ['modem'],
  ups: ['battery backup', 'inverter'],
}

const norm = (v: string) => v.trim().toLowerCase().replace(/\s+/g, ' ')
/** "Laptops" -> "laptop", "Switches" -> "switch". */
const singular = (v: string) =>
  v.replace(/(ches|shes|sses|xes)$/, (m) => m.slice(0, -2)).replace(/(?<!s)s$/, '')

export function guessStatus(value: string): AssetStatus | null {
  const v = norm(value)
  if (!v) return null
  // The company's word or SAN's (labels.ts), then the everyday synonyms.
  const known = codeFor('status', v)
  if (known) return known as AssetStatus
  for (const [code, words] of Object.entries(STATUS_WORDS) as [AssetStatus, string[]][]) {
    if (words.includes(v)) return code
  }
  return null
}

export function guessCondition(value: string): Condition | null {
  const v = norm(value)
  if (!v) return null
  const known = codeFor('condition', v)
  if (known) return known as Condition
  for (const [code, words] of Object.entries(CONDITION_WORDS) as [Condition, string[]][]) {
    if (words.includes(v)) return code
  }
  return null
}

/** The existing name (category, department, accessory) a value means, or null. */
export function guessName(
  value: string,
  names: string[],
  words?: Record<string, string[]>,
): string | null {
  const v = norm(value)
  if (!v) return null
  const byNorm = new Map(names.map((n) => [norm(n), n]))
  const direct = byNorm.get(v) ?? byNorm.get(singular(v))
  if (direct) return direct
  for (const [target, ws] of Object.entries(words ?? {})) {
    if ((ws.includes(v) || ws.includes(singular(v))) && byNorm.has(target))
      return byNorm.get(target)!
  }
  return null
}

/** What one distinct category value on the sheet becomes. */
export type CategoryChoice =
  | { kind: 'existing'; name: string }
  | { kind: 'create'; name: string; prefix: string }
  /** Mice and keyboards are accessories, never assets (domain rule 1). */
  | { kind: 'accessory'; name: string }
  | { kind: 'skip' }

/** What one distinct department value on the sheet becomes. */
export type DepartmentChoice =
  { kind: 'existing'; name: string } | { kind: 'create'; name: string } | { kind: 'common' }

export type Matching = {
  assetsSheet: string | null
  peopleSheet: string | null
  assetColumns: Record<AssetField, string | null>
  personColumns: Record<PersonField, string | null>
  /** Used when the sheet has no category column: every row is this category. */
  defaultCategory: string | null
  status: Record<string, AssetStatus>
  condition: Record<string, Condition>
  category: Record<string, CategoryChoice>
  department: Record<string, DepartmentChoice>
  /** Columns the admin chose to leave out rather than put in Notes. */
  ignore: string[]
}

/** What the company already has, for guessing and for checking. */
export type Known = {
  categories: { name: string; tag_prefix: string }[]
  departments: string[]
  accessoryTypes: string[]
  /** People already in SAN, to find a holder by name. */
  people: { full_name: string; staff_id: string }[]
}

/** The distinct non-empty values of one column, in the order first seen. */
export function distinctValues(rows: Row[], header: string | null): string[] {
  if (!header) return []
  const seen = new Map<string, string>()
  for (const r of rows) {
    const v = (r[header] ?? '').trim()
    if (v && !seen.has(norm(v))) seen.set(norm(v), v)
  }
  return [...seen.values()]
}

/** A first matching for these sheets: columns and values guessed, ready to check on screen. */
export function guessMatching(sheets: Sheets, known: Known): Matching {
  const { assets, people } = guessSheets(sheets)
  const aRows = assets ? sheets[assets] : []
  const pRows = people ? sheets[people] : []
  const assetColumns = guessColumns(headersOf(aRows), ASSET_FIELDS)
  const personColumns = guessColumns(headersOf(pRows), PERSON_FIELDS)
  return refreshValues(
    {
      assetsSheet: assets,
      peopleSheet: people,
      assetColumns,
      personColumns,
      defaultCategory: null,
      status: {},
      condition: {},
      category: {},
      department: {},
      ignore: [],
    },
    sheets,
    known,
  )
}

/**
 * Fills in a guess for every distinct value the chosen columns hold that has no choice yet,
 * keeping the choices already made. Call it again after a column changes.
 */
export function refreshValues(m: Matching, sheets: Sheets, known: Known): Matching {
  const aRows = m.assetsSheet ? (sheets[m.assetsSheet] ?? []) : []
  const pRows = m.peopleSheet ? (sheets[m.peopleSheet] ?? []) : []
  const status = { ...m.status }
  for (const v of distinctValues(aRows, m.assetColumns.status)) {
    status[norm(v)] ??= guessStatus(v) ?? 'spare'
  }
  const condition = { ...m.condition }
  for (const v of distinctValues(aRows, m.assetColumns.condition)) {
    condition[norm(v)] ??= guessCondition(v) ?? 'good'
  }
  const category = { ...m.category }
  const taken = new Set(known.categories.map((c) => c.tag_prefix))
  for (const c of Object.values(category)) if (c.kind === 'create') taken.add(c.prefix)
  const catNames = known.categories.map((c) => c.name)
  for (const v of distinctValues(aRows, m.assetColumns.category)) {
    if (category[norm(v)]) continue
    const accessory = guessName(v, known.accessoryTypes) ?? guessName(v, ['Mouse', 'Keyboard'])
    const existing = guessName(v, catNames, CATEGORY_WORDS)
    if (existing) category[norm(v)] = { kind: 'existing', name: existing }
    else if (accessory && /^(mouse|mice|keyboard)s?$/i.test(v.trim()))
      category[norm(v)] = { kind: 'accessory', name: accessory }
    else {
      const name = tidyName(v)
      const prefix = suggestPrefix(name, taken)
      taken.add(prefix)
      category[norm(v)] = { kind: 'create', name, prefix }
    }
  }
  const department = { ...m.department }
  const deptValues = [
    ...distinctValues(aRows, m.assetColumns.department),
    ...distinctValues(pRows, m.personColumns.department),
  ]
  for (const v of deptValues) {
    if (department[norm(v)]) continue
    if (/^(common|shared|none|n\/a|-)$/i.test(v.trim())) {
      department[norm(v)] = { kind: 'common' }
      continue
    }
    const existing = guessName(v, known.departments)
    department[norm(v)] = existing
      ? { kind: 'existing', name: existing }
      : { kind: 'create', name: v.trim() }
  }
  return { ...m, status, condition, category, department }
}

// ---------------------------------------------------------------------------
// Building the payload
// ---------------------------------------------------------------------------
/** A date in a cell, read in the company's order when it is written as text. YYYY-MM-DD. */
export function readDate(value: string | undefined, format: DateFormat): string | null {
  const text = (value ?? '').trim()
  if (!text) return null
  const iso = /^(\d{4})-(\d{1,2})-(\d{1,2})/.exec(text)
  if (iso) return check(+iso[1], +iso[2], +iso[3])
  const parts = /^(\d{1,2})[/.-](\d{1,2})[/.-](\d{2}|\d{4})$/.exec(text)
  if (parts) {
    const year = parts[3].length === 2 ? 2000 + +parts[3] : +parts[3]
    const [a, b] = [+parts[1], +parts[2]]
    return format === 'MM/DD/YYYY' ? check(year, a, b) : check(year, b, a)
  }
  const serial = Number(text)
  if (Number.isFinite(serial) && serial > 20000 && serial < 80000) {
    return new Date(Date.UTC(1899, 11, 30 + serial)).toISOString().slice(0, 10)
  }
  const parsed = Date.parse(text)
  if (!Number.isNaN(parsed) && /[a-z]/i.test(text)) {
    const d = new Date(parsed)
    return check(d.getFullYear(), d.getMonth() + 1, d.getDate())
  }
  return null

  function check(y: number, m: number, d: number): string | null {
    const dt = new Date(Date.UTC(y, m - 1, d))
    if (dt.getUTCFullYear() !== y || dt.getUTCMonth() !== m - 1 || dt.getUTCDate() !== d)
      return null
    return dt.toISOString().slice(0, 10)
  }
}

/** True when the sheet's tag is already a SAN tag of this company: it is kept as it is. */
export function isSanTag(tag: string, companyCode: string): boolean {
  return new RegExp(`^${companyCode}-[A-Z]{3}-[0-9]{3,}$`).test(tag.trim().toUpperCase())
}

export type BuildContext = {
  companyCode: string
  dateFormat: DateFormat
  staffIdType: StaffIdType
  known: Known
  /** IDs the admin typed on the preview for people the sheet gives no ID, by tidied name. */
  typedIds: Record<string, string>
}

export type MissingId = { name: string; rows: number[] }

export type BuildResult = {
  payload: ImportPayload
  warnings: Warning[]
  /** People named on the sheet with no usable staff ID: type one, or they are left out. */
  missingIds: MissingId[]
  counts: {
    assets: number
    people: number
    newCategories: number
    newDepartments: number
    newTags: number
  }
}

const cellOf = (r: Row, h: string | null) => (h ? (r[h] ?? '').trim() : '')

export function buildPayload(sheets: Sheets, m: Matching, ctx: BuildContext): BuildResult {
  const warnings: Warning[] = []
  const warn = (message: string) => warnings.push({ level: 'warning', message })
  const info = (message: string) => warnings.push({ level: 'info', message })
  const label = staffIdLabel(ctx.staffIdType)
  const idOf = (raw: string) => normaliseStaffId(raw, ctx.staffIdType)

  const aRows = m.assetsSheet ? (sheets[m.assetsSheet] ?? []) : []
  const pRows = m.peopleSheet ? (sheets[m.peopleSheet] ?? []) : []

  // --- Departments: the sheet's value, through the admin's choice.
  const newDepartments = new Set<string>()
  const deptOf = (value: string): string | null => {
    if (!value) return null
    const c = m.department[norm(value)]
    if (!c || c.kind === 'common') return null
    if (c.kind === 'create') newDepartments.add(c.name)
    return c.name
  }

  // --- People: the people sheet first, then anyone the asset sheet names.
  const people = new Map<string, ImportPayload['employees'][number]>()
  const idByName = new Map<string, string>()
  for (const p of ctx.known.people) idByName.set(norm(p.full_name), p.staff_id)
  const missing = new Map<string, number[]>()
  const needId = (name: string, line: number) => {
    const rows = missing.get(name) ?? []
    rows.push(line)
    missing.set(name, rows)
  }
  const typedId = (name: string) => {
    const t = ctx.typedIds[name]
    return t ? idOf(t) : null
  }

  for (const [i, r] of pRows.entries()) {
    const line = i + 2
    const name = tidyName(cellOf(r, m.personColumns.full_name))
    if (!name) continue
    const raw = cellOf(r, m.personColumns.staff_id)
    const id = (raw && idOf(raw)) || typedId(name)
    if (!id) {
      if (raw)
        warn(
          `People row ${line}: the ${label} must be ${staffIdRule(ctx.staffIdType)}; type it below or this person is left out.`,
        )
      needId(name, line)
      continue
    }
    idByName.set(norm(name), id)
    if (people.has(id)) {
      warn(
        `People row ${line}: ${name} has the same ${label} as someone above; only the first is imported.`,
      )
      continue
    }
    people.set(id, {
      full_name: name,
      staff_id: id,
      department: deptOf(cellOf(r, m.personColumns.department)),
      designation: cellOf(r, m.personColumns.designation) || null,
      contact_no: cellOf(r, m.personColumns.contact_no) || null,
    })
  }

  // --- Assets.
  const cols = m.assetColumns
  const matchedHeaders = new Set(Object.values(cols).filter(Boolean) as string[])
  const extraHeaders = headersOf(aRows).filter(
    (h) => !matchedHeaders.has(h) && !m.ignore.includes(h),
  )
  const newCategories = new Map<string, string>()
  const assets: ImportPayload['assets'] = []
  const seenTags = new Set<string>()
  const seenSerials = new Set<string>()
  const accessoryFor = new Map<string, string[]>()
  let newTags = 0

  type Pending = { line: number; holder: string | null; asset: ImportPayload['assets'][number] }
  const pending: Pending[] = []

  for (const [i, r] of aRows.entries()) {
    const line = i + 2
    if (Object.values(r).every((v) => !v.trim())) continue

    // Kind of equipment.
    const catValue = cellOf(r, cols.category)
    const choice: CategoryChoice | null = cols.category
      ? (m.category[norm(catValue)] ?? null)
      : m.defaultCategory
        ? { kind: 'existing', name: m.defaultCategory }
        : null
    if (!choice) {
      warn(`Row ${line}: no kind of equipment, so it is left out.`)
      continue
    }
    if (choice.kind === 'skip') continue

    // Who holds it: by staff ID, or by name through the people sheet, SAN, or a typed ID.
    const holderName = tidyName(cellOf(r, cols.holder_name))
    const holderRaw = cellOf(r, cols.holder_staff_id)
    let holder: string | null = holderRaw ? idOf(holderRaw) : null
    if (holderRaw && !holder) {
      warn(
        `Row ${line}: the ${label} must be ${staffIdRule(ctx.staffIdType)}, so the item is imported with nobody.`,
      )
    }
    if (!holder && !holderRaw && holderName) {
      holder = idByName.get(norm(holderName)) ?? typedId(holderName)
      if (!holder) needId(holderName, line)
    }
    if (holder && !people.has(holder) && !ctx.known.people.some((p) => p.staff_id === holder)) {
      people.set(holder, {
        full_name: holderName || 'Name not on the sheet',
        staff_id: holder,
        department: deptOf(cellOf(r, cols.department)),
        designation: null,
        contact_no: null,
      })
    }

    if (choice.kind === 'accessory') {
      if (!holder) {
        warn(
          `Row ${line}: a ${choice.name.toLowerCase()} held by nobody. It is not an asset, so it is left out.`,
        )
      } else {
        accessoryFor.set(holder, [...(accessoryFor.get(holder) ?? []), choice.name])
      }
      continue
    }

    const category = choice.name
    if (choice.kind === 'create') newCategories.set(choice.name, choice.prefix)

    // The tag: kept when it is already this company's SAN tag, otherwise a new one is given
    // and the sheet's own is kept as the old tag.
    const tagValue = cellOf(r, cols.asset_tag)
    let asset_tag: string | null = null
    let old_tag: string | null = null
    if (tagValue && isSanTag(tagValue, ctx.companyCode)) {
      asset_tag = tagValue.toUpperCase()
      if (seenTags.has(asset_tag)) {
        warn(
          `Row ${line}: the tag ${asset_tag} appears more than once; only the first is imported.`,
        )
        continue
      }
      seenTags.add(asset_tag)
    } else {
      old_tag = tagValue ? tagValue.slice(0, 40) : null
      newTags++
    }

    const serialValue = cellOf(r, cols.serial_number)
    let serial: string | null = serialValue || null
    if (serial) {
      if (seenSerials.has(serial.toUpperCase())) {
        warn(
          `Row ${line}: the serial number is on an earlier row too, so this one is imported without it.`,
        )
        serial = null
      } else seenSerials.add(serial.toUpperCase())
    }

    const statusValue = cellOf(r, cols.status)
    let status: AssetStatus = statusValue
      ? (m.status[norm(statusValue)] ?? 'spare')
      : holder
        ? 'in_use'
        : 'spare'
    // SAN's rules: Spare, Retired and Disposed are held by nobody.
    if (holder && ['spare', 'retired', 'disposed'].includes(status)) {
      if (status === 'spare') status = 'in_use'
      else holder = null
    }
    const conditionValue = cellOf(r, cols.condition)
    const condition: Condition = conditionValue
      ? (m.condition[norm(conditionValue)] ?? 'good')
      : 'good'

    const price = cellOf(r, cols.purchase_price)
    const amount = price ? toAmount(price) : null
    if (price && amount === null)
      info(`Row ${line}: the price "${price}" is not a number, so it is left in Notes.`)

    const notes = [
      cellOf(r, cols.notes),
      cols.invoice_no && cellOf(r, cols.invoice_no)
        ? `Invoice no: ${cellOf(r, cols.invoice_no)}`
        : '',
      price && amount === null ? `Price: ${price}` : '',
      ...extraHeaders.map((h) => (cellOf(r, h) ? `${h}: ${cellOf(r, h)}` : '')),
    ].filter(Boolean)

    const asset: ImportPayload['assets'][number] = {
      asset_tag,
      old_tag,
      category,
      make: cellOf(r, cols.make) || null,
      model: cellOf(r, cols.model) || null,
      serial_number: serial,
      status,
      condition,
      staff_id: holder,
      department: deptOf(cellOf(r, cols.department)),
      date_assigned: holder ? readDate(cellOf(r, cols.date_assigned), ctx.dateFormat) : null,
      specification: cellOf(r, cols.specification) || null,
      accessories_note: null,
      notes: notes.join(' · ') || null,
      accessories: [],
      purchase_date: readDate(cellOf(r, cols.purchase_date), ctx.dateFormat),
      purchase_price: amount,
      supplier: cellOf(r, cols.supplier) || null,
      warranty_until: readDate(cellOf(r, cols.warranty_until), ctx.dateFormat),
    }
    pending.push({ line, holder, asset })
  }

  // A held asset serves its holder's department (domain rule 3); a mouse or keyboard on the
  // sheet becomes a tick on that person's laptop or desktop (domain rule 1).
  for (const p of pending) {
    if (p.holder) p.asset.department = people.get(p.holder)?.department ?? p.asset.department
    assets.push(p.asset)
  }
  for (const [holder, names] of accessoryFor) {
    const host = assets.find((a) => a.staff_id === holder && /^(laptop|desktop)$/i.test(a.category))
    if (host) host.accessories = [...new Set([...host.accessories, ...names])].sort()
    else
      warn(
        `A ${names[0].toLowerCase()} whose holder has no laptop or desktop on the sheet is left out.`,
      )
  }

  const missingIds = [...missing.entries()]
    .filter(([name]) => !typedId(name) && !idByName.has(norm(name)))
    .map(([name, rows]) => ({ name, rows }))
  if (missingIds.length) {
    warn(
      `${missingIds.length} ${missingIds.length === 1 ? 'person has' : 'people have'} no ${label}. Type it below, or their items come in held by nobody.`,
    )
  }
  if (aRows.length && !cols.asset_tag) {
    info(
      'The sheet has no tag column, so importing the same sheet again would add its items twice.',
    )
  }

  return {
    payload: {
      record_received: true,
      departments: [...newDepartments],
      categories: [...newCategories].map(([name, tag_prefix]) => ({ name, tag_prefix })),
      employees: [...people.values()],
      assets,
      change_log: [],
      faults: [],
      stock: [],
    },
    warnings,
    missingIds,
    counts: {
      assets: assets.length,
      people: people.size,
      newCategories: newCategories.size,
      newDepartments: newDepartments.size,
      newTags,
    },
  }
}
