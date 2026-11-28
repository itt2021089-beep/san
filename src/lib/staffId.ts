import type { StaffIdType } from './db'
import { orgSettings } from './format'

/**
 * Staff IDs, the only way staff are identified (CLAUDE.md). Each company picks an ID type
 * (organizations.staff_id_type). This is the same tidy-and-check as the database trigger
 * employees_staff_id_check (normalise_staff_id in 20261128200000_db_follows_settings.sql),
 * so the People form and the import can say what is wrong before saving. The database
 * still has the last word.
 *
 * Privacy, whatever the type: never in URLs, QR codes, logs, error messages or the public page.
 */

/** The short label on screens, forms and Excel headers: "NIC", "Employee no", ... */
export const STAFF_ID_SHORT_LABELS: Record<StaffIdType, string> = {
  sri_lanka_nic: 'NIC',
  employee_number: 'Employee no',
  passport: 'Passport no',
  free_text: 'Staff ID',
}

export function staffIdLabel(type: StaffIdType = orgSettings().staffIdType): string {
  return STAFF_ID_SHORT_LABELS[type] ?? 'Staff ID'
}

/** The tidied ID, or null when it doesn't fit the type. Matches normalise_staff_id(). */
export function normaliseStaffId(
  raw: string | null | undefined,
  type: StaffIdType = orgSettings().staffIdType,
): string | null {
  if (raw === null || raw === undefined) return null
  switch (type) {
    case 'sri_lanka_nic': {
      const v = raw.replace(/\s/g, '').toUpperCase().replace(/^NIC/, '')
      return /^([0-9]{12}|[0-9]{9}[VX])$/.test(v) ? v : null
    }
    case 'employee_number': {
      const v = raw.trim()
      return /^[A-Za-z0-9-]{1,20}$/.test(v) ? v : null
    }
    case 'passport': {
      const v = raw.trim().toUpperCase()
      return /^[A-Z0-9]{6,9}$/.test(v) ? v : null
    }
    default: {
      const v = raw.trim()
      return v.length >= 1 && v.length <= 40 ? v : null
    }
  }
}

/** The best tidy we can do for display or matching, even when it doesn't fit. */
export function tidyStaffId(raw: string, type: StaffIdType = orgSettings().staffIdType): string {
  return normaliseStaffId(raw, type) ?? raw.trim()
}

/** What the ID must look like, as in staff_id_rule(). Plain words, never the value. */
export function staffIdRule(type: StaffIdType = orgSettings().staffIdType): string {
  switch (type) {
    case 'sri_lanka_nic':
      return 'an NIC number: 12 digits, or 9 digits and V or X'
    case 'employee_number':
      return 'an employee number: letters, digits and dashes, at most 20'
    case 'passport':
      return 'a passport number: 6 to 9 letters and digits'
    default:
      return 'some text, at most 40 characters'
  }
}

/** A message for a typed ID, or null when it is fine. Never echoes the ID itself. */
export function staffIdProblem(
  raw: string,
  type: StaffIdType = orgSettings().staffIdType,
): string | null {
  if (!raw.trim()) return `Enter the ${staffIdLabel(type)}.`
  if (normaliseStaffId(raw, type)) return null
  if (type === 'sri_lanka_nic' && /^[0-9]{9}$/.test(raw.replace(/\s/g, '').replace(/^NIC/i, '')))
    return 'Old-format NICs end in V or X (9 digits + V).'
  return `The ${staffIdLabel(type)} must be ${staffIdRule(type)}.`
}
