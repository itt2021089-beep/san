import { z } from 'zod'

import { CLEARANCE_ACKNOWLEDGEMENT } from '@/features/print/clearance'
import { ACKNOWLEDGEMENT } from '@/features/print/handoverForm'
import { DATE_FORMAT_LABELS, STAFF_ID_TYPE_LABELS } from '@/lib/constants'
import type { DateFormat, Organization, StaffIdType } from '@/lib/db'

/**
 * Settings -> Company. The same limits as the organizations table's checks and its validate
 * trigger (supabase/migrations/20261128100000_organizations.sql), so a value the form accepts
 * is one the database accepts.
 */

/** The database's default wording: the sentences the handover form has always printed. */
export const DEFAULT_ACKNOWLEDGEMENT: readonly string[] = ACKNOWLEDGEMENT

export const DEFAULT_CLEARANCE_ACKNOWLEDGEMENT: readonly string[] = CLEARANCE_ACKNOWLEDGEMENT

export const MAX_SENTENCES = 12
export const MAX_SENTENCE_LENGTH = 300

/** Common ISO 4217 codes, offered first. A stored code that is not here is still shown. */
export const COMMON_CURRENCIES = [
  'LKR',
  'USD',
  'EUR',
  'GBP',
  'INR',
  'AUD',
  'CAD',
  'NZD',
  'SGD',
  'MYR',
  'AED',
  'SAR',
  'QAR',
  'PKR',
  'BDT',
  'NPR',
  'MVR',
  'PHP',
  'THB',
  'IDR',
  'VND',
  'HKD',
  'CNY',
  'JPY',
  'KRW',
  'CHF',
  'SEK',
  'NOK',
  'DKK',
  'ZAR',
  'KES',
  'NGN',
  'BRL',
  'MXN',
] as const

const STAFF_ID_TYPES = Object.keys(STAFF_ID_TYPE_LABELS) as [StaffIdType, ...StaffIdType[]]
const DATE_FORMATS = Object.keys(DATE_FORMAT_LABELS) as [DateFormat, ...DateFormat[]]

/** Every IANA timezone the browser knows, A to Z, with UTC (some browsers leave it out). */
export function timezoneOptions(): string[] {
  let zones: string[]
  try {
    zones = Intl.supportedValuesOf('timeZone')
  } catch {
    zones = []
  }
  return [...new Set(['UTC', ...zones])].sort((a, b) => a.localeCompare(b))
}

/** "LKR: Sri Lankan Rupee". Falls back to the bare code where the browser has no name. */
export function currencyLabel(code: string): string {
  try {
    const name = new Intl.DisplayNames(['en'], { type: 'currency' }).of(code)
    return name && name !== code ? `${code}: ${name}` : code
  } catch {
    return code
  }
}

/** The pick-list: the common codes, plus the stored one if it is something else. */
export function currencyOptions(current?: string): string[] {
  const list: string[] = [...COMMON_CURRENCIES]
  if (current && !list.includes(current)) list.unshift(current)
  return list
}

/** One sentence per line; blank lines dropped. */
export function splitSentences(text: string): string[] {
  return text
    .split(/\r?\n/)
    .map((s) => s.trim())
    .filter(Boolean)
}

const requiredText = (label: string, max: number) =>
  z
    .string()
    .trim()
    .min(1, `Enter the ${label}.`)
    .max(max, `Keep the ${label} to ${max} characters.`)

/** One sentence per line: 1 to 12, each at most 300 characters, as the database checks. */
const sentences = () =>
  z
    .string()
    .transform(splitSentences)
    .refine((s) => s.length >= 1, 'Write at least one sentence.')
    .refine((s) => s.length <= MAX_SENTENCES, `At most ${MAX_SENTENCES} sentences.`)
    .refine(
      (s) => s.every((line) => line.length <= MAX_SENTENCE_LENGTH),
      `Keep each sentence to ${MAX_SENTENCE_LENGTH} characters.`,
    )

export function companySchema(timezones: readonly string[] = timezoneOptions()) {
  return z.object({
    name: requiredText('company name', 100),
    short_name: requiredText('short name', 30),
    company_code: z
      .string()
      .trim()
      .toUpperCase()
      .regex(/^[A-Z]{2,5}$/, 'Use 2 to 5 letters, like ACM.'),
    logo_path: z.string().nullable(),
    main_colour: z
      .string()
      .trim()
      .toLowerCase()
      .regex(/^#[0-9a-f]{6}$/, 'Pick a colour.'),
    currency_code: z
      .string()
      .trim()
      .toUpperCase()
      .regex(/^[A-Z]{3}$/, 'Pick a currency.'),
    timezone: z
      .string()
      .trim()
      .refine((v) => timezones.includes(v), 'Pick a timezone from the list.'),
    date_format: z.enum(DATE_FORMATS, 'Pick a date format.'),
    staff_id_type: z.enum(STAFF_ID_TYPES, 'Pick how staff are identified.'),
    handover_title: requiredText('form title', 100),
    handover_company_line: z.string().trim().max(150, 'Keep the company line to 150 characters.'),
    handover_acknowledgement: sentences(),
    clearance_title: requiredText('sheet title', 100),
    clearance_acknowledgement: sentences(),
    label_line: requiredText('label line', 40),
    report_thanks: requiredText('thank-you line', 200),
  })
}

export type CompanyValues = z.input<ReturnType<typeof companySchema>>
export type CompanyOutput = z.output<ReturnType<typeof companySchema>>

/** The stored row as form values (every input is a string; sentences one per line). */
export function toCompanyForm(o: Organization): CompanyValues {
  return {
    name: o.name,
    short_name: o.short_name,
    company_code: o.company_code,
    logo_path: o.logo_path,
    main_colour: o.main_colour,
    currency_code: o.currency_code,
    timezone: o.timezone,
    date_format: o.date_format as DateFormat,
    staff_id_type: o.staff_id_type as StaffIdType,
    handover_title: o.handover_title,
    handover_company_line: o.handover_company_line ?? '',
    handover_acknowledgement: o.handover_acknowledgement.join('\n'),
    clearance_title: o.clearance_title,
    clearance_acknowledgement: o.clearance_acknowledgement.join('\n'),
    label_line: o.label_line,
    report_thanks: o.report_thanks,
  }
}

/** The parsed form as an update of the organizations row. An empty company line means "use the name". */
export function toCompanyUpdate(v: CompanyOutput) {
  return { ...v, handover_company_line: v.handover_company_line || null }
}

// ---------------------------------------------------------------------------
// The logo: PNG, JPEG or WebP (never SVG, which can carry script), at most 512 KB, in the public
// bucket `branding` under <company id>/logo/<random>.<ext>.
// ---------------------------------------------------------------------------
export const LOGO_MAX_BYTES = 512 * 1024
export const LOGO_MAX_SIDE_PX = 512
export const LOGO_TYPES: Record<string, 'png' | 'jpg' | 'webp'> = {
  'image/png': 'png',
  'image/jpeg': 'jpg',
  'image/webp': 'webp',
}

/** Why a chosen file cannot be the logo, in plain words, or null when it can. */
export function checkLogoFile(file: { type: string; name?: string }): string | null {
  if (!(file.type in LOGO_TYPES)) {
    return `${file.name ?? 'That file'} is not a PNG, JPEG or WebP picture.`
  }
  return null
}

export function logoPath(
  orgId: number,
  type: string,
  random: string = crypto.randomUUID(),
): string {
  const ext = LOGO_TYPES[type]
  if (!ext) throw new Error('Not a PNG, JPEG or WebP picture.')
  return `${orgId}/logo/${random}.${ext}`
}
