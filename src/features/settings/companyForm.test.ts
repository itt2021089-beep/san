import { describe, expect, it } from 'vitest'

import type { Organization } from '@/lib/db'

import {
  checkLogoFile,
  companySchema,
  type CompanyValues,
  currencyLabel,
  currencyOptions,
  DEFAULT_ACKNOWLEDGEMENT,
  logoPath,
  splitSentences,
  timezoneOptions,
  toCompanyForm,
  toCompanyUpdate,
} from './companyForm'

// A fictional company. No real names or IDs in tests.
const row: Organization = {
  id: 1,
  name: 'Acme Ltd',
  short_name: 'Acme',
  company_code: 'ACM',
  logo_path: null,
  main_colour: '#ff6600',
  currency_code: 'USD',
  timezone: 'Europe/London',
  date_format: 'DD/MM/YYYY',
  staff_id_type: 'employee_number',
  handover_title: 'IT Equipment Handover Form',
  handover_company_line: null,
  handover_acknowledgement: ['I have the items.', 'I will look after them.'],
  reminder_window_days: 30,
  report_rate_limit: 3,
  report_rate_limit_total: 20,
  setup_completed_at: '2026-11-28T00:00:00Z',
  feature_faults: true,
  feature_qr_reports: true,
  feature_service: true,
  feature_stock: true,
  feature_handover: true,
  feature_photos: true,
  labels: {},
  department_word: 'Department',
  department_word_plural: 'Departments',
  clearance_title: 'IT Clearance: leaving the company',
  clearance_acknowledgement: ['Tick Returned.'],
  label_line: 'Scan to report a problem',
  report_thanks: 'Thank you. IT has been told.',
  created_at: '2026-11-28T00:00:00Z',
  updated_at: null,
  is_sandbox: false,
  expires_at: null,
}

const schema = companySchema(['UTC', 'Europe/London', 'Asia/Colombo'])
const valid = (): CompanyValues => toCompanyForm(row)
const errorsOf = (v: CompanyValues) => {
  const r = schema.safeParse(v)
  return r.success ? {} : Object.fromEntries(r.error.issues.map((i) => [i.path[0], i.message]))
}

describe('companySchema', () => {
  it('accepts the stored row as it is', () => {
    expect(schema.safeParse(valid()).success).toBe(true)
  })

  it('trims, upper-cases the codes and lower-cases the colour', () => {
    const out = schema.parse({
      ...valid(),
      name: '  Acme Ltd ',
      company_code: ' acm ',
      currency_code: 'usd',
      main_colour: '#FF6600',
    })
    expect(out.name).toBe('Acme Ltd')
    expect(out.company_code).toBe('ACM')
    expect(out.currency_code).toBe('USD')
    expect(out.main_colour).toBe('#ff6600')
  })

  it.each(['A', 'ABCDEF', 'AC1', 'A-C', ''])('refuses the company code %j', (code) => {
    expect(errorsOf({ ...valid(), company_code: code }).company_code).toMatch(/2 to 5 letters/)
  })

  it.each(['AC', 'ACME', 'BLUEG'])('accepts the company code %j', (code) => {
    expect(errorsOf({ ...valid(), company_code: code }).company_code).toBeUndefined()
  })

  it.each(['red', '#fff', '#12345g', 'ff6600'])('refuses the colour %j', (c) => {
    expect(errorsOf({ ...valid(), main_colour: c }).main_colour).toBe('Pick a colour.')
  })

  it('refuses a timezone that is not in the list', () => {
    expect(errorsOf({ ...valid(), timezone: 'Mars/Olympus' }).timezone).toMatch(/from the list/)
    expect(errorsOf({ ...valid(), timezone: 'Asia/Colombo' }).timezone).toBeUndefined()
  })

  it('refuses an unknown date format or staff ID type', () => {
    const bad = {
      ...valid(),
      date_format: 'D/M/Y',
      staff_id_type: 'ssn',
    } as unknown as CompanyValues
    const e = errorsOf(bad)
    expect(e.date_format).toBe('Pick a date format.')
    expect(e.staff_id_type).toBe('Pick how staff are identified.')
  })

  it('needs a name, short name and form title', () => {
    const e = errorsOf({ ...valid(), name: ' ', short_name: '', handover_title: '' })
    expect(e.name).toBe('Enter the company name.')
    expect(e.short_name).toBe('Enter the short name.')
    expect(e.handover_title).toBe('Enter the form title.')
  })

  it('splits the acknowledgement into sentences, one per line, dropping blanks', () => {
    const out = schema.parse({ ...valid(), handover_acknowledgement: ' One.\r\n\n Two. \n' })
    expect(out.handover_acknowledgement).toEqual(['One.', 'Two.'])
  })

  it('needs 1 to 12 sentences of at most 300 characters', () => {
    expect(
      errorsOf({ ...valid(), handover_acknowledgement: '\n \n' }).handover_acknowledgement,
    ).toBe('Write at least one sentence.')
    const thirteen = Array.from({ length: 13 }, (_, i) => `Line ${i}.`).join('\n')
    expect(
      errorsOf({ ...valid(), handover_acknowledgement: thirteen }).handover_acknowledgement,
    ).toMatch(/At most 12/)
    expect(
      errorsOf({ ...valid(), handover_acknowledgement: 'x'.repeat(301) }).handover_acknowledgement,
    ).toMatch(/300 characters/)
  })
})

describe('toCompanyForm / toCompanyUpdate', () => {
  it('round-trips the row, with an empty company line stored as null', () => {
    const form = toCompanyForm(row)
    expect(form.handover_company_line).toBe('')
    expect(form.handover_acknowledgement).toBe('I have the items.\nI will look after them.')
    const update = toCompanyUpdate(schema.parse(form))
    expect(update.handover_company_line).toBeNull()
    expect(update.handover_acknowledgement).toEqual(row.handover_acknowledgement)
    expect(update).not.toHaveProperty('id')
    expect(update).not.toHaveProperty('created_at')
  })

  it('keeps a written company line', () => {
    const update = toCompanyUpdate(
      schema.parse({ ...toCompanyForm(row), handover_company_line: ' ACME LTD, LONDON ' }),
    )
    expect(update.handover_company_line).toBe('ACME LTD, LONDON')
  })
})

describe('pick-lists', () => {
  it('lists the browser timezones, A to Z, with UTC', () => {
    const zones = timezoneOptions()
    expect(zones).toContain('UTC')
    expect(zones).toContain('Europe/London')
    expect(zones).toContain('Asia/Colombo')
    expect([...zones].sort((a, b) => a.localeCompare(b))).toEqual(zones)
  })

  it('offers common currencies and keeps an unusual stored one', () => {
    expect(currencyOptions()).toContain('LKR')
    expect(currencyOptions()).toContain('USD')
    expect(currencyOptions('ISK')[0]).toBe('ISK')
    expect(currencyOptions('USD').filter((c) => c === 'USD')).toHaveLength(1)
  })

  it('names a currency', () => {
    expect(currencyLabel('USD')).toMatch(/^USD: .*Dollar/)
  })

  it('the standard wording is the five handover sentences', () => {
    expect(DEFAULT_ACKNOWLEDGEMENT).toHaveLength(5)
    expect(splitSentences(DEFAULT_ACKNOWLEDGEMENT.join('\n'))).toEqual([...DEFAULT_ACKNOWLEDGEMENT])
  })
})

describe('logo files', () => {
  it('takes PNG, JPEG and WebP only, never SVG', () => {
    expect(checkLogoFile({ type: 'image/png' })).toBeNull()
    expect(checkLogoFile({ type: 'image/jpeg' })).toBeNull()
    expect(checkLogoFile({ type: 'image/webp' })).toBeNull()
    expect(checkLogoFile({ type: 'image/svg+xml', name: 'logo.svg' })).toMatch(/logo.svg is not/)
    expect(checkLogoFile({ type: 'image/gif' })).not.toBeNull()
  })

  it('names the file <company>/logo/<random>.<ext>, the shape the bucket policy accepts', () => {
    const id = '0b6c1f2e-3a4d-4e5f-8a9b-0c1d2e3f4a5b'
    const shape =
      /^3\/logo\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg|webp)$/
    expect(logoPath(3, 'image/png', id)).toBe(`3/logo/${id}.png`)
    expect(logoPath(3, 'image/jpeg', id)).toBe(`3/logo/${id}.jpg`)
    expect(logoPath(3, 'image/webp')).toMatch(shape)
    expect(() => logoPath(3, 'image/svg+xml')).toThrow()
  })
})

describe('document wording (phase 4)', () => {
  it('keeps the clearance sheet, label line and thank-you line within the database limits', () => {
    expect(errorsOf(valid())).toEqual({})
    expect(errorsOf({ ...valid(), clearance_title: ' ' }).clearance_title).toMatch(/sheet title/)
    expect(
      errorsOf({ ...valid(), clearance_acknowledgement: '\n \n' }).clearance_acknowledgement,
    ).toMatch(/at least one/)
    expect(errorsOf({ ...valid(), label_line: 'x'.repeat(41) }).label_line).toMatch(/40/)
    expect(errorsOf({ ...valid(), report_thanks: '' }).report_thanks).toMatch(/thank-you/)
  })

  it('saves the clearance sentences one per line', () => {
    const out = schema.parse({
      ...valid(),
      clearance_acknowledgement: 'All back.\n\n Signed off. ',
    })
    expect(toCompanyUpdate(out).clearance_acknowledgement).toEqual(['All back.', 'Signed off.'])
  })
})
