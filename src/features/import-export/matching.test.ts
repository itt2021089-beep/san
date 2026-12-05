import { describe, expect, it } from 'vitest'

import {
  ASSET_FIELDS,
  buildPayload,
  type BuildContext,
  distinctValues,
  guessColumns,
  guessCondition,
  guessMatching,
  guessName,
  guessSheets,
  guessStatus,
  headerSignature,
  isSanTag,
  type Known,
  normaliseHeader,
  PERSON_FIELDS,
  readDate,
  refreshValues,
} from './matching'
import { isSanWorkbook, type Sheets } from './parseWorkbook'

// A fictional company's own spreadsheet, in its own words. No real names or IDs.
const row = (o: Record<string, string>, headers: string[]) =>
  Object.fromEntries(headers.map((h) => [h, o[h] ?? '']))
const EQUIP = [
  'S/N',
  'Item type',
  'Brand',
  'Model No.',
  'Given to',
  'Emp No',
  'Dept',
  'Working?',
  'Bought on',
  'Cost',
  'Sticker',
  'Room',
]
const STAFF = ['Full name', 'Employee number', 'Department', 'Job title', 'Mobile']

const sheets = (): Sheets => ({
  'Equipment list': [
    row(
      {
        'S/N': 'SN-A1',
        'Item type': 'Laptops',
        Brand: 'Dell',
        'Model No.': 'Latitude',
        'Given to': 'ann example',
        'Emp No': 'E-001',
        Dept: 'Front desk',
        'Working?': 'Working',
        'Bought on': '10/01/2026',
        Cost: '1,200.50',
        Sticker: 'LT-01',
        Room: 'Lobby',
      },
      EQUIP,
    ),
    row(
      {
        'S/N': 'SN-A2',
        'Item type': 'Notebook',
        Brand: 'HP',
        'Given to': 'Ben Sample',
        Dept: 'Stores',
        'Working?': 'Available',
        Sticker: 'LT-02',
      },
      EQUIP,
    ),
    row(
      { 'S/N': 'SN-A1', 'Item type': 'Kiosk', 'Working?': 'Broken', Sticker: 'K-1', Cost: 'free' },
      EQUIP,
    ),
    row({ 'Item type': 'Mouse', 'Emp No': 'E-001' }, EQUIP),
    row({ 'Item type': 'Screen', Brand: 'LG', 'Working?': 'Sold', Sticker: 'ACM-MON-004' }, EQUIP),
    row({}, EQUIP),
  ],
  Staff: [
    row(
      {
        'Full name': 'Ann Example',
        'Employee number': 'E-001',
        Department: 'front desk',
        'Job title': 'Clerk',
        Mobile: '0700000000',
      },
      STAFF,
    ),
    row({ 'Full name': 'Cara Nobody', 'Employee number': '', Department: 'Stores' }, STAFF),
  ],
  Notes: [{ Text: 'not a data sheet' }],
})

const known: Known = {
  categories: [
    { name: 'Laptop', tag_prefix: 'LAP' },
    { name: 'Monitor', tag_prefix: 'MON' },
    { name: 'Other', tag_prefix: 'OTH' },
  ],
  departments: ['Stores'],
  accessoryTypes: ['Charger', 'Mouse'],
  people: [],
}

const ctx = (extra?: Partial<BuildContext>): BuildContext => ({
  companyCode: 'ACM',
  dateFormat: 'DD/MM/YYYY',
  staffIdType: 'employee_number',
  known,
  typedIds: {},
  ...extra,
})

describe('headers', () => {
  it('normalises case, dots and brackets', () => {
    expect(normaliseHeader(' Model No. ')).toBe('model no')
    expect(normaliseHeader('Cost (LKR)')).toBe('cost')
    expect(normaliseHeader('S/N')).toBe('s/n')
  })

  it('gives the same signature whatever the column order', () => {
    expect(headerSignature(['B', 'a', 'A'])).toBe(headerSignature(['a', 'b']))
  })

  it('matches columns by their synonyms, each column once', () => {
    const cols = guessColumns(EQUIP, ASSET_FIELDS)
    expect(cols).toMatchObject({
      serial_number: 'S/N',
      category: 'Item type',
      make: 'Brand',
      model: 'Model No.',
      holder_name: 'Given to',
      holder_staff_id: 'Emp No',
      department: 'Dept',
      purchase_date: 'Bought on',
      purchase_price: 'Cost',
      asset_tag: 'Sticker',
    })
    expect(cols.status).toBeNull() // "Working?" is a question, not a known header
    expect(guessColumns(STAFF, PERSON_FIELDS)).toMatchObject({
      full_name: 'Full name',
      staff_id: 'Employee number',
      department: 'Department',
      designation: 'Job title',
      contact_no: 'Mobile',
    })
  })

  it('finds the assets sheet and the people sheet', () => {
    expect(guessSheets(sheets())).toEqual({ assets: 'Equipment list', people: 'Staff' })
  })
})

describe('values', () => {
  it('reads statuses and conditions in everyday words', () => {
    expect(guessStatus('Working')).toBe('in_use')
    expect(guessStatus('in use')).toBe('in_use')
    expect(guessStatus('Available')).toBe('spare')
    expect(guessStatus('broken')).toBe('faulty')
    expect(guessStatus('Lost / Stolen')).toBe('lost_stolen')
    expect(guessStatus('Sold')).toBe('disposed')
    expect(guessStatus('???')).toBeNull()
    expect(guessCondition('OK')).toBe('good')
    expect(guessCondition('brand new')).toBe('new')
  })

  it('finds a category by name, plural or a common word for it', () => {
    const names = ['Laptop', 'Monitor', 'Air Conditioner']
    expect(guessName('laptops', names)).toBe('Laptop')
    expect(guessName('Notebook', names, { laptop: ['notebook'] })).toBe('Laptop')
    expect(guessName('Kiosk', names)).toBeNull()
  })

  it('lists each distinct value once', () => {
    expect(distinctValues([{ a: 'X' }, { a: 'x ' }, { a: '' }, { a: 'Y' }], 'a')).toEqual([
      'X',
      'Y',
    ])
  })

  it('guesses a whole matching: new kinds get a free prefix, mice become accessories', () => {
    const m = guessMatching(sheets(), known)
    expect(m.category['laptops']).toEqual({ kind: 'existing', name: 'Laptop' })
    expect(m.category['notebook']).toEqual({ kind: 'existing', name: 'Laptop' })
    expect(m.category['screen']).toEqual({ kind: 'existing', name: 'Monitor' })
    expect(m.category['kiosk']).toEqual({ kind: 'create', name: 'Kiosk', prefix: 'KIO' })
    expect(m.category['mouse']).toEqual({ kind: 'accessory', name: 'Mouse' })
    expect(m.department['front desk']).toEqual({ kind: 'create', name: 'Front desk' })
    expect(m.department['stores']).toEqual({ kind: 'existing', name: 'Stores' })
  })
})

describe('dates and tags', () => {
  it('reads dates in the company order', () => {
    expect(readDate('10/01/2026', 'DD/MM/YYYY')).toBe('2026-01-10')
    expect(readDate('10/01/2026', 'MM/DD/YYYY')).toBe('2026-10-01')
    expect(readDate('2026-03-04', 'MM/DD/YYYY')).toBe('2026-03-04')
    expect(readDate('31/02/2026', 'DD/MM/YYYY')).toBeNull()
    expect(readDate('46031', 'DD/MM/YYYY')).toBe('2026-01-09')
    expect(readDate('', 'DD/MM/YYYY')).toBeNull()
  })

  it("keeps only this company's SAN tags", () => {
    expect(isSanTag('acm-lap-001', 'ACM')).toBe(true)
    expect(isSanTag('OTH-LAP-001', 'ACM')).toBe(false)
    expect(isSanTag('LT-01', 'ACM')).toBe(false)
  })
})

describe('buildPayload', () => {
  const build = (
    extra?: Partial<BuildContext>,
    tweak?: (m: ReturnType<typeof guessMatching>) => void,
  ) => {
    const s = sheets()
    const m = guessMatching(s, known)
    // "Working?" was not recognised: the admin points the status at it, then the values.
    m.assetColumns.status = 'Working?'
    tweak?.(m)
    return buildPayload(s, refreshValues(m, s, known), ctx(extra))
  }

  it('reads every row through the choices', () => {
    const { payload, counts } = build()
    expect(counts).toMatchObject({ assets: 4, newCategories: 1, newDepartments: 1, newTags: 3 })
    expect(payload.record_received).toBe(true)
    expect(payload.departments).toEqual(['Front desk'])
    expect(payload.categories).toEqual([{ name: 'Kiosk', tag_prefix: 'KIO' }])

    const ann = payload.assets[0]
    expect(ann).toMatchObject({
      asset_tag: null,
      old_tag: 'LT-01',
      category: 'Laptop',
      make: 'Dell',
      serial_number: 'SN-A1',
      status: 'in_use',
      staff_id: 'E-001',
      department: 'Front desk',
      purchase_date: '2026-01-10',
      purchase_price: 1200.5,
      accessories: ['Mouse'],
    })
    expect(ann.notes).toBe('Room: Lobby')
  })

  it('people come from the people sheet, with their details', () => {
    const { payload } = build()
    expect(payload.employees).toContainEqual({
      full_name: 'Ann Example',
      staff_id: 'E-001',
      department: 'Front desk',
      designation: 'Clerk',
      contact_no: '0700000000',
    })
  })

  it('asks for the IDs it lacks, and never makes one up', () => {
    const r = build()
    expect(r.missingIds.map((x) => x.name).sort()).toEqual(['Ben Sample', 'Cara Nobody'])
    const ben = r.payload.assets[1]
    expect(ben.staff_id).toBeNull()
    expect(ben.status).toBe('spare')
    expect(r.payload.employees.some((e) => e.full_name === 'Cara Nobody')).toBe(false)

    const typed = build({ typedIds: { 'Ben Sample': 'E-002', 'Cara Nobody': 'E-003' } })
    expect(typed.missingIds).toEqual([])
    expect(typed.payload.assets[1]).toMatchObject({
      staff_id: 'E-002',
      status: 'in_use',
      department: 'Stores',
    })
    expect(typed.payload.employees.map((e) => e.staff_id).sort()).toEqual([
      'E-001',
      'E-002',
      'E-003',
    ])
  })

  it('keeps a SAN tag, drops a repeated serial, and keeps an unreadable price in Notes', () => {
    const { payload, warnings } = build()
    const kiosk = payload.assets.find((a) => a.category === 'Kiosk')!
    expect(kiosk.serial_number).toBeNull()
    expect(kiosk.status).toBe('faulty')
    expect(kiosk.notes).toContain('Price: free')
    const screen = payload.assets.find((a) => a.category === 'Monitor')!
    expect(screen).toMatchObject({ asset_tag: 'ACM-MON-004', old_tag: null, status: 'disposed' })
    expect(warnings.some((w) => /serial number is on an earlier row/.test(w.message))).toBe(true)
    // No staff ID is ever in a warning.
    expect(warnings.map((w) => w.message).join(' ')).not.toMatch(/E-00\d/)
  })

  it('an ignored column stays out of Notes', () => {
    const { payload } = build({}, (m) => m.ignore.push('Room'))
    expect(payload.assets[0].notes).toBeNull()
  })

  it('a skipped kind of equipment is left out', () => {
    const { payload } = build({}, (m) => {
      m.category['kiosk'] = { kind: 'skip' }
    })
    expect(payload.assets.some((a) => a.old_tag === 'K-1')).toBe(false)
    expect(payload.categories).toEqual([])
  })

  it('with no category column, every row is the chosen kind', () => {
    const s: Sheets = {
      Sheet1: [
        { Tag: 'X1', Brand: 'Acme' },
        { Tag: 'X2', Brand: 'Acme' },
      ],
    }
    const m = guessMatching(s, known)
    expect(m.assetsSheet).toBe('Sheet1')
    m.defaultCategory = 'Other'
    const r = buildPayload(s, m, ctx())
    expect(r.payload.assets.map((a) => [a.category, a.old_tag])).toEqual([
      ['Other', 'X1'],
      ['Other', 'X2'],
    ])
  })
})

describe('isSanWorkbook', () => {
  it('sends the SAN workbook to its own parser and anything else to matching', () => {
    expect(isSanWorkbook({ 'Asset Register': [], 'Change Log': [], Lists: [] })).toBe(true)
    expect(isSanWorkbook({ 'Asset Register': [], Lists: [] })).toBe(true)
    expect(isSanWorkbook(sheets())).toBe(false)
    expect(isSanWorkbook({ 'Asset Register': [] })).toBe(false)
  })
})
