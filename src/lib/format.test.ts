import { describe, expect, it } from 'vitest'

import {
  DEFAULT_ORG_SETTINGS,
  formatDate,
  formatDateTime,
  formatMoney,
  formatMoneyOrZero,
  moneyLabel,
  stripMoney,
  todayInOrg,
  type OrgSettings,
} from './format'

const colombo: OrgSettings = {
  ...DEFAULT_ORG_SETTINGS,
  currency: 'LKR',
  timeZone: 'Asia/Colombo',
  dateFormat: 'DD/MM/YYYY',
}
const london: OrgSettings = {
  ...DEFAULT_ORG_SETTINGS,
  currency: 'USD',
  timeZone: 'Europe/London',
  dateFormat: 'MM/DD/YYYY',
}
const iso: OrgSettings = { ...colombo, dateFormat: 'YYYY-MM-DD' }

describe('formatDate', () => {
  it('writes a business date in the company format without shifting the day', () => {
    expect(formatDate('2026-10-01', colombo)).toBe('01/10/2026')
    expect(formatDate('2026-10-01', london)).toBe('10/01/2026')
    expect(formatDate('2026-10-01', iso)).toBe('2026-10-01')
    expect(formatDate(null, colombo)).toBe('')
  })
})

describe('formatDateTime', () => {
  it('uses the company timezone and date format', () => {
    expect(formatDateTime('2026-10-13T20:00:00Z', colombo)).toBe('14/10/2026 01:30')
    // London is on summer time (UTC+1) in October, GMT in December.
    expect(formatDateTime('2026-10-13T20:00:00Z', london)).toBe('10/13/2026 21:00')
    expect(formatDateTime('2026-12-13T20:00:00Z', london)).toBe('12/13/2026 20:00')
  })
})

describe('todayInOrg', () => {
  it('uses the company date, near midnight too', () => {
    const t = new Date('2026-10-13T20:00:00Z')
    expect(todayInOrg(t, colombo)).toBe('2026-10-14')
    expect(todayInOrg(t, london)).toBe('2026-10-13')
    expect(todayInOrg(new Date('2026-10-13T23:30:00Z'), london)).toBe('2026-10-14')
  })
})

describe('formatMoney', () => {
  it('LKR: the code, thousands separators, cents only when there are some', () => {
    expect(formatMoney(12500, colombo)).toBe('LKR 12,500')
    expect(formatMoney('12500.50', colombo)).toBe('LKR 12,500.50')
    expect(formatMoney(0, colombo)).toBe('LKR 0')
    expect(formatMoney(null, colombo)).toBe('')
    expect(formatMoney('abc', colombo)).toBe('')
  })
  it('USD and others: the usual symbol and decimals', () => {
    expect(formatMoney(12500, london)).toBe('$12,500.00')
    expect(formatMoney(-5, london)).toBe('-$5.00')
    expect(formatMoney(12500, { ...london, currency: 'GBP' })).toBe('£12,500.00')
    expect(formatMoney(12500, { ...london, currency: 'JPY' })).toBe('¥12,500')
  })
  it('formatMoneyOrZero shows zero instead of blank', () => {
    expect(formatMoneyOrZero(null, colombo)).toBe('LKR 0')
    expect(formatMoneyOrZero(undefined, london)).toBe('$0.00')
  })
})

describe('money labels and parsing', () => {
  it('labels carry the currency code', () => {
    expect(moneyLabel('Price', colombo)).toBe('Price (LKR)')
    expect(moneyLabel('Cost', london)).toBe('Cost (USD)')
  })
  it('strips the code, symbols, separators and spaces', () => {
    expect(stripMoney('LKR 12,500', colombo)).toBe('12500')
    expect(stripMoney('$12,500.00', london)).toBe('12500.00')
    expect(stripMoney('USD 7', london)).toBe('7')
    expect(stripMoney('Rs. 300', colombo)).toBe('300')
  })
})
