/**
 * Sensible first answers for the setup wizard, so the admin mostly checks rather than types
 * (docs/BUILD_PLAN.md, phase 3 decision 2). Pure functions: the browser's timezone and language
 * are passed in.
 */
import type { DateFormat, StaffIdType } from '@/lib/db'

/** Words that say what kind of company it is, not which: left out of the code. */
const FILLER = new Set([
  'the',
  'and',
  'of',
  'ltd',
  'limited',
  'pvt',
  'private',
  'plc',
  'llc',
  'llp',
  'inc',
  'incorporated',
  'co',
  'company',
  'corp',
  'corporation',
  'gmbh',
  'sa',
  'ag',
  'bv',
])

/**
 * A company code from the name: the initials of up to five words, or the first three letters
 * of a one-word name. "Harbour Line Logistics" -> "HLL", "Acme Ltd" -> "ACM". Always 2 to 5
 * capital letters, or '' when the name has too few letters to make one.
 */
export function suggestCompanyCode(name: string): string {
  const words = name
    .normalize('NFKD')
    .replace(/[^A-Za-z\s&-]/g, '')
    .split(/[\s&-]+/)
    .filter((w) => w && !FILLER.has(w.toLowerCase()))
  if (words.length === 0) return ''
  const code =
    words.length === 1
      ? words[0].slice(0, 3)
      : words
          .slice(0, 5)
          .map((w) => w[0])
          .join('')
  const up = code.toUpperCase()
  if (up.length >= 2) return up
  // One short word: pad from its own letters ("X Co" has nothing to pad with).
  return words[0].length >= 2 ? words[0].slice(0, 3).toUpperCase() : ''
}

/**
 * A short name from the full name: the legal words dropped ("Ltd", "(Pvt)", "PLC"...) and at
 * most two words kept, 30 characters at most. "Harbour Line Logistics (Pvt) Ltd" -> "Harbour Line".
 */
export function suggestShortName(name: string): string {
  const words = name
    .replace(/[()]/g, ' ')
    .split(/\s+/)
    .filter((w) => w && !FILLER.has(w.toLowerCase().replace(/[.,]/g, '')) && w !== '&')
  return words.slice(0, 2).join(' ').slice(0, 30).trim()
}

/**
 * A 3-letter tag prefix for a new category that no other category uses: its first three
 * letters, then first letter + two consonants, then any free combination of its letters.
 * "Smart Board" -> "SMA" (or "SMB" if taken...). '' if nothing free can be made.
 */
export function suggestPrefix(name: string, taken: Iterable<string>): string {
  const used = new Set([...taken].map((t) => t.toUpperCase()))
  const letters = name.toUpperCase().replace(/[^A-Z]/g, '')
  if (letters.length === 0) return ''
  const words = name
    .toUpperCase()
    .split(/[^A-Z]+/)
    .filter(Boolean)
  const candidates: string[] = []
  if (words.length >= 2) {
    candidates.push((words[0].slice(0, 2) + words[1][0]).padEnd(3, 'X'))
    if (words.length >= 3)
      candidates.push(
        words
          .slice(0, 3)
          .map((w) => w[0])
          .join(''),
      )
  }
  candidates.push(letters.slice(0, 3).padEnd(3, 'X'))
  const consonants = letters.slice(1).replace(/[AEIOU]/g, '')
  if (consonants.length >= 2) candidates.push(letters[0] + consonants.slice(0, 2))
  for (let i = 1; i < letters.length; i++) {
    for (let j = i + 1; j < letters.length; j++)
      candidates.push(letters[0] + letters[i] + letters[j])
  }
  return candidates.find((c) => /^[A-Z]{3}$/.test(c) && !used.has(c)) ?? ''
}

export type RegionGuess = {
  timezone: string
  currency_code: string
  date_format: DateFormat
  staff_id_type: StaffIdType
}

/** Currency by timezone, for the places SAN is most likely used. */
const CURRENCY_BY_ZONE: Record<string, string> = {
  'Asia/Colombo': 'LKR',
  'Asia/Kolkata': 'INR',
  'Asia/Calcutta': 'INR',
  'Asia/Karachi': 'PKR',
  'Asia/Dhaka': 'BDT',
  'Asia/Kathmandu': 'NPR',
  'Asia/Dubai': 'AED',
  'Asia/Riyadh': 'SAR',
  'Asia/Singapore': 'SGD',
  'Asia/Kuala_Lumpur': 'MYR',
  'Asia/Manila': 'PHP',
  'Asia/Tokyo': 'JPY',
  'Europe/London': 'GBP',
  'Europe/Dublin': 'EUR',
  'Africa/Nairobi': 'KES',
  'Africa/Lagos': 'NGN',
  'Africa/Johannesburg': 'ZAR',
  'Pacific/Auckland': 'NZD',
  'America/Toronto': 'CAD',
  'America/Vancouver': 'CAD',
}

const EURO_ZONES = new Set([
  'Amsterdam',
  'Athens',
  'Berlin',
  'Brussels',
  'Helsinki',
  'Lisbon',
  'Luxembourg',
  'Madrid',
  'Paris',
  'Rome',
  'Vienna',
  'Bratislava',
  'Ljubljana',
  'Tallinn',
  'Riga',
  'Vilnius',
  'Zagreb',
])

const CURRENCY_BY_REGION: Record<string, string> = {
  LK: 'LKR',
  IN: 'INR',
  PK: 'PKR',
  BD: 'BDT',
  NP: 'NPR',
  AE: 'AED',
  SA: 'SAR',
  SG: 'SGD',
  MY: 'MYR',
  PH: 'PHP',
  JP: 'JPY',
  GB: 'GBP',
  KE: 'KES',
  NG: 'NGN',
  ZA: 'ZAR',
  NZ: 'NZD',
  CA: 'CAD',
  AU: 'AUD',
  US: 'USD',
}

/** The country of a browser language like "en-LK", or '' when it has none. */
function localeRegion(language: string): string {
  try {
    return new Intl.Locale(language).maximize().region ?? ''
  } catch {
    return ''
  }
}

/** US timezones write dates month first. */
function isUnitedStates(zone: string): boolean {
  return (
    /^America\/(New_York|Chicago|Denver|Los_Angeles|Phoenix|Anchorage|Detroit|Boise|Indiana\/.+|Kentucky\/.+)$/.test(
      zone,
    ) || zone === 'Pacific/Honolulu'
  )
}

/**
 * Currency, timezone, date format and staff ID type from the browser's timezone and language.
 * `zones` is the list the timezone must come from (the form refuses anything else).
 */
export function guessRegion(zone: string, language: string, zones: readonly string[]): RegionGuess {
  const timezone = zones.includes(zone) ? zone : 'UTC'
  const region = localeRegion(language)
  const city = timezone.split('/')[1] ?? ''
  const currency =
    CURRENCY_BY_ZONE[timezone] ??
    (timezone.startsWith('Europe/') && EURO_ZONES.has(city) ? 'EUR' : undefined) ??
    (timezone.startsWith('Australia/') ? 'AUD' : undefined) ??
    (isUnitedStates(timezone) ? 'USD' : undefined) ??
    CURRENCY_BY_REGION[region] ??
    'USD'
  return {
    timezone,
    currency_code: currency,
    date_format: isUnitedStates(timezone) ? 'MM/DD/YYYY' : 'DD/MM/YYYY',
    staff_id_type: timezone === 'Asia/Colombo' ? 'sri_lanka_nic' : 'employee_number',
  }
}

/** True while the company row still has the neutral values a new company starts with. */
export function regionUntouched(o: {
  timezone: string
  currency_code: string
  staff_id_type: string
}): boolean {
  return o.timezone === 'UTC' && o.currency_code === 'USD' && o.staff_id_type === 'free_text'
}
