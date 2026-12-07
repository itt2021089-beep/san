import { describe, expect, it } from 'vitest'

import { departmentWordError, toDrafts, toLabelsJson, wordErrors } from './wordingForm'

describe('wording form', () => {
  it("starts from the company's words, with SAN's for the rest", () => {
    const d = toDrafts({ status: { in_use: 'Issued' } })
    expect(d.status.in_use).toBe('Issued')
    expect(d.status.spare).toBe('Spare')
    expect(d.condition.new).toBe('New')
  })

  it('stores only the words that differ from SAN, trimmed', () => {
    const d = toDrafts({})
    d.status.in_use = ' Issued '
    d.condition.good = 'Good'
    expect(toLabelsJson(d)).toEqual({ status: { in_use: 'Issued' } })
    expect(toLabelsJson(toDrafts({}))).toEqual({})
  })

  it('refuses an empty, long or repeated word, as the database does', () => {
    const d = toDrafts({}).status
    expect(wordErrors(d)).toEqual({})
    expect(wordErrors({ ...d, spare: ' ' }).spare).toMatch(/Type a word/)
    expect(wordErrors({ ...d, spare: 'x'.repeat(31) }).spare).toMatch(/30/)
    expect(wordErrors({ ...d, spare: 'in use' }).spare).toBe('Same as In Use.')
    // Swapping two words is fine.
    expect(wordErrors({ ...d, in_use: 'Spare', spare: 'In Use' })).toEqual({})
  })

  it('needs a department word', () => {
    expect(departmentWordError('Class')).toBeNull()
    expect(departmentWordError('  ')).toMatch(/Type/)
  })
})
