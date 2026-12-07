import { readdirSync, readFileSync, statSync } from 'node:fs'
import { join, relative } from 'node:path'

import { afterEach, describe, expect, it } from 'vitest'

import { orgSettings, setOrgSettings } from './format'
import {
  codeFor,
  conditionLabel,
  departmentWord,
  faultStatusLabel,
  readLabels,
  statusLabel,
  statusLabels,
} from './labels'

const before = orgSettings()
afterEach(() => setOrgSettings(before))

describe('the company words', () => {
  it('are SAN words until the company renames one', () => {
    expect(statusLabel('in_use')).toBe('In Use')
    expect(departmentWord()).toBe('Department')
  })

  it('follow the company, and keep SAN words for the rest', () => {
    setOrgSettings({
      ...before,
      labels: { status: { in_use: 'Issued' }, condition: { damaged: 'Broken' } },
      departmentWord: 'Class',
    })
    expect(statusLabel('in_use')).toBe('Issued')
    expect(statusLabel('spare')).toBe('Spare')
    expect(Object.keys(statusLabels())[0]).toBe('in_use')
    expect(conditionLabel('damaged')).toBe('Broken')
    expect(faultStatusLabel('open')).toBe('Open')
    expect(departmentWord()).toBe('Class')
  })

  it('read the stored jsonb defensively', () => {
    expect(readLabels(null)).toEqual({})
    expect(
      readLabels({ status: { in_use: 'Issued', nope: 'X', spare: 3, faulty: ' ' }, colour: {} }),
    ).toEqual({
      status: { in_use: 'Issued' },
    })
  })

  it("turn a typed word back into its code: the company's word or SAN's", () => {
    setOrgSettings({ ...before, labels: { status: { in_use: 'Issued' } } })
    expect(codeFor('status', ' issued ')).toBe('in_use')
    expect(codeFor('status', 'In Use')).toBe('in_use')
    expect(codeFor('status', 'lost /  stolen')).toBe('lost_stolen')
    expect(codeFor('status', 'Borrowed')).toBeNull()
  })
})

// Screens must take the words from labels.ts, or a renamed status would still show SAN's word.
describe('no screen reads the raw label maps', () => {
  const RAW = /\b(ASSET_STATUS_LABELS|CONDITION_LABELS|FAULT_STATUS_LABELS)\b/
  const ALLOWED = new Set([
    'src/lib/constants.ts',
    'src/lib/labels.ts',
    'src/lib/labels.test.ts',
    // Excel import and the blank workbook move over in phase 4 step 7.
    'src/features/import-export/blankWorkbook.ts',
    'src/features/import-export/matching.ts',
    'src/features/import-export/MatchingImport.tsx',
    'src/features/import-export/parseWorkbook.ts',
  ])
  const root = join(__dirname, '..')
  const files: string[] = []
  const walk = (dir: string) => {
    for (const name of readdirSync(dir)) {
      const p = join(dir, name)
      if (statSync(p).isDirectory()) walk(p)
      else if (/\.tsx?$/.test(name)) files.push(p)
    }
  }
  walk(root)

  it('outside constants.ts and labels.ts', () => {
    const offenders = files
      .map((f) => relative(join(root, '..'), f).replace(/\\/g, '/'))
      .filter((f) => !ALLOWED.has(f))
      .filter((f) => RAW.test(readFileSync(join(root, '..', f), 'utf8')))
    expect(offenders).toEqual([])
  })
})
