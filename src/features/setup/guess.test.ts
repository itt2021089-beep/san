import { describe, expect, it } from 'vitest'

import {
  guessRegion,
  regionUntouched,
  suggestCompanyCode,
  suggestPrefix,
  suggestShortName,
} from './guess'

const ZONES = [
  'UTC',
  'Asia/Colombo',
  'Europe/London',
  'Europe/Paris',
  'America/New_York',
  'Australia/Sydney',
  'Asia/Tokyo',
  'Africa/Cairo',
]

describe('suggestCompanyCode', () => {
  it.each([
    ['Harbour Line Logistics', 'HLL'],
    ['Acme Ltd', 'ACM'],
    ['Bluegate Example Ltd', 'BE'],
    ['The Green Leaf Café (Pvt) Ltd', 'GLC'],
    ['Smith & Jones', 'SJ'],
    ['A B C D E F G', 'ABCDE'],
    ['Oak', 'OAK'],
    ['', ''],
    ['Ltd', ''],
    ['123 456', ''],
  ])('%j -> %j', (name, code) => {
    expect(suggestCompanyCode(name)).toBe(code)
  })

  it('always gives 2 to 5 capital letters or nothing', () => {
    for (const n of ['x', 'Xy', 'one two three four five six seven', 'Ünïcödé Shop']) {
      expect(suggestCompanyCode(n)).toMatch(/^([A-Z]{2,5})?$/)
    }
  })
})

describe('suggestShortName', () => {
  it.each([
    ['Harbour Line Logistics (Pvt) Ltd', 'Harbour Line'],
    ['Acme Ltd.', 'Acme'],
    ['The Green Leaf Café', 'Green Leaf'],
    ['Ltd', ''],
  ])('%j -> %j', (name, short) => {
    expect(suggestShortName(name)).toBe(short)
  })
})

describe('suggestPrefix', () => {
  it('takes the first letters when they are free', () => {
    expect(suggestPrefix('Tablet', [])).toBe('TAB')
    expect(suggestPrefix('Smart Board', [])).toBe('SMB')
  })

  it('finds another when the first is taken', () => {
    expect(suggestPrefix('Tablet', ['TAB'])).toBe('TBL')
    const p = suggestPrefix('Monitor arm', ['MOA', 'MON'])
    expect(p).toMatch(/^M[A-Z]{2}$/)
    expect(['MOA', 'MON']).not.toContain(p)
  })

  it('pads a short name and gives up when nothing is left', () => {
    expect(suggestPrefix('TV', [])).toBe('TVX')
    expect(suggestPrefix('', [])).toBe('')
    expect(suggestPrefix('Ab', ['ABX'])).toBe('')
  })
})

describe('guessRegion', () => {
  it('a laptop in Colombo gets rupees, day-first dates and NICs', () => {
    expect(guessRegion('Asia/Colombo', 'en-GB', ZONES)).toEqual({
      timezone: 'Asia/Colombo',
      currency_code: 'LKR',
      date_format: 'DD/MM/YYYY',
      staff_id_type: 'sri_lanka_nic',
    })
  })

  it('London gets pounds, Paris euros, Sydney Australian dollars', () => {
    expect(guessRegion('Europe/London', 'en-GB', ZONES).currency_code).toBe('GBP')
    expect(guessRegion('Europe/Paris', 'fr-FR', ZONES).currency_code).toBe('EUR')
    expect(guessRegion('Australia/Sydney', 'en-AU', ZONES).currency_code).toBe('AUD')
  })

  it('the United States writes the month first', () => {
    const g = guessRegion('America/New_York', 'en-US', ZONES)
    expect(g.currency_code).toBe('USD')
    expect(g.date_format).toBe('MM/DD/YYYY')
    expect(g.staff_id_type).toBe('employee_number')
  })

  it('falls back to the language, then to dollars', () => {
    expect(guessRegion('Africa/Cairo', 'en-JP', ZONES).currency_code).toBe('JPY')
    expect(guessRegion('Africa/Cairo', 'xx', ZONES).currency_code).toBe('USD')
  })

  it('a timezone not in the list becomes UTC', () => {
    expect(guessRegion('Mars/Olympus', 'en-GB', ZONES).timezone).toBe('UTC')
  })
})

describe('regionUntouched', () => {
  it('is true only for the neutral starting values', () => {
    expect(
      regionUntouched({ timezone: 'UTC', currency_code: 'USD', staff_id_type: 'free_text' }),
    ).toBe(true)
    expect(
      regionUntouched({ timezone: 'UTC', currency_code: 'LKR', staff_id_type: 'free_text' }),
    ).toBe(false)
  })
})
