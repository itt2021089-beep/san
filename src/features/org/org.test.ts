import { describe, expect, it } from 'vitest'

import { textOn } from './brand'
import { companyLine, fileNamePart } from './useOrg'

describe('company helpers', () => {
  it('prints the company line, or the name in capitals', () => {
    expect(companyLine({ name: 'Acme Trading', handover_company_line: null })).toBe('ACME TRADING')
    expect(companyLine({ name: 'Acme', handover_company_line: 'Acme (Pvt) Ltd' })).toBe(
      'Acme (Pvt) Ltd',
    )
  })
  it('makes a file-name-safe short name', () => {
    expect(fileNamePart('Acme Ltd.')).toBe('Acme_Ltd')
    expect(fileNamePart('Bluegate')).toBe('Bluegate')
    expect(fileNamePart('***')).toBe('Company')
  })
  it('picks readable text on the main colour', () => {
    expect(textOn('#2563eb')).toBe('#ffffff')
    expect(textOn('#facc15')).toBe('#111827')
  })
})
