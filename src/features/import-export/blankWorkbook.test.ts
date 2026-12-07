import { afterEach, describe, expect, it } from 'vitest'

import { orgSettings, setOrgSettings } from '@/lib/format'

import {
  blankAssetColumns,
  blankPeopleColumns,
  buildBlankWorkbook,
  CHOICES_SHEET,
} from './blankWorkbook'
import { buildPayload, guessMatching, type Known } from './matching'
import { readWorkbook } from './readWorkbook'

const known: Known = {
  categories: [
    { name: 'Laptop', tag_prefix: 'LAP' },
    { name: 'Monitor', tag_prefix: 'MON' },
  ],
  departments: ['Finance', 'IT'],
  accessoryTypes: ['Mouse'],
  people: [],
}

describe('blank workbook', () => {
  it('every column is recognised by itself, whatever the staff ID is called', () => {
    for (const label of ['NIC', 'Employee no', 'Passport no', 'Staff ID']) {
      const s = { Assets: [Object.fromEntries(blankAssetColumns(label).map((h) => [h, 'x']))] }
      const m = guessMatching(s, known)
      expect(Object.values(m.assetColumns).every(Boolean)).toBe(true)
      const p = {
        Assets: s.Assets,
        People: [Object.fromEntries(blankPeopleColumns(label).map((h) => [h, 'x']))],
      }
      expect(Object.values(guessMatching(p, known).personColumns).every(Boolean)).toBe(true)
    }
  }, 20_000)

  it('round-trips: fill it in, read it back, import without changing a choice', async () => {
    const { default: ExcelJS } = await import('exceljs')
    const wb = new ExcelJS.Workbook()
    await wb.xlsx.load(
      await buildBlankWorkbook({
        categories: ['Laptop', 'Monitor'],
        departments: ['Finance', 'IT'],
        staffIdLabel: 'Employee no',
      }),
    )
    const assets = wb.getWorksheet('Assets')!
    expect(assets.getCell('B2').dataValidation).toMatchObject({ type: 'list' })
    expect(wb.getWorksheet(CHOICES_SHEET)!.state).toBe('veryHidden')

    const at = (h: string) => blankAssetColumns('Employee no').indexOf(h) + 1
    const fill = (row: number, values: Record<string, string>) => {
      for (const [h, v] of Object.entries(values)) assets.getCell(row, at(h)).value = v
    }
    fill(2, {
      Category: 'Laptop',
      Make: 'Dell',
      Status: 'In Use',
      Condition: 'Good',
      'Assigned to': 'Ann Example',
      'Employee no': 'E-001',
      Department: 'Finance',
      'Purchase date': '2026-01-10',
      Price: '1200',
    })
    fill(3, { Category: 'Monitor', Make: 'LG', Status: 'Spare', Condition: 'New' })
    const people = wb.getWorksheet('People')!
    // Row 2, as someone typing would; addRow() would go below the 500 dropdown rows.
    people.getRow(2).values = ['Ann Example', 'E-001', 'Finance', 'Clerk']

    const sheets = await readWorkbook((await wb.xlsx.writeBuffer()) as ArrayBuffer)
    expect(Object.keys(sheets)).toEqual(['Assets', 'People'])

    const m = guessMatching(sheets, known)
    expect([m.assetsSheet, m.peopleSheet]).toEqual(['Assets', 'People'])
    const r = buildPayload(sheets, m, {
      companyCode: 'ACM',
      dateFormat: 'DD/MM/YYYY',
      staffIdType: 'employee_number',
      known,
      typedIds: {},
    })
    expect(r.warnings.filter((w) => w.level === 'warning')).toEqual([])
    expect(r.counts).toMatchObject({ assets: 2, people: 1, newCategories: 0, newDepartments: 0 })
    expect(r.payload.assets[0]).toMatchObject({
      asset_tag: null,
      category: 'Laptop',
      status: 'in_use',
      condition: 'good',
      staff_id: 'E-001',
      department: 'Finance',
      purchase_date: '2026-01-10',
      purchase_price: 1200,
    })
    expect(r.payload.assets[1]).toMatchObject({ category: 'Monitor', status: 'spare' })
  }, 20_000)

  describe("in the company's own words", () => {
    const before = orgSettings()
    afterEach(() => setOrgSettings(before))

    it("offers the renamed words, and reads both them and SAN's back", async () => {
      setOrgSettings({ ...before, labels: { status: { in_use: 'Issued', spare: 'In store' } } })
      const { default: ExcelJS } = await import('exceljs')
      const wb = new ExcelJS.Workbook()
      await wb.xlsx.load(
        await buildBlankWorkbook({
          categories: ['Laptop'],
          departments: ['IT'],
          staffIdLabel: 'NIC',
        }),
      )
      const statusColumn = (wb.getWorksheet(CHOICES_SHEET)!.getColumn(2).values as unknown[]).slice(
        2,
      )
      expect(statusColumn).toContain('Issued')
      expect(statusColumn).not.toContain('In Use')

      const assets = wb.getWorksheet('Assets')!
      const at = (h: string) => blankAssetColumns('NIC').indexOf(h) + 1
      assets.getCell(2, at('Category')).value = 'Laptop'
      assets.getCell(2, at('Status')).value = 'In store'
      // A file exported before the rename still says SAN's word.
      assets.getCell(3, at('Category')).value = 'Laptop'
      assets.getCell(3, at('Status')).value = 'In Use'
      const sheets = await readWorkbook((await wb.xlsx.writeBuffer()) as ArrayBuffer)
      const r = buildPayload(sheets, guessMatching(sheets, known), {
        companyCode: 'ACM',
        dateFormat: 'DD/MM/YYYY',
        staffIdType: 'free_text',
        known,
        typedIds: {},
      })
      expect(r.payload.assets.map((a) => a.status)).toEqual(['spare', 'in_use'])
    }, 20_000)
  })
})
