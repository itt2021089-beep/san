import { describe, expect, it } from 'vitest'

import { normaliseStaffId, staffIdLabel, staffIdProblem } from './staffId'

// Fake IDs only.
describe('normaliseStaffId: Sri Lankan NIC', () => {
  it('strips a NIC prefix and spaces, uppercases, and checks both formats', () => {
    expect(normaliseStaffId('NIC200012345678', 'sri_lanka_nic')).toBe('200012345678')
    expect(normaliseStaffId('nic 2000 1234 5678', 'sri_lanka_nic')).toBe('200012345678')
    expect(normaliseStaffId(' 901234567x ', 'sri_lanka_nic')).toBe('901234567X')
    expect(normaliseStaffId('20001234567', 'sri_lanka_nic')).toBeNull()
    expect(normaliseStaffId('90123456AV', 'sri_lanka_nic')).toBeNull()
  })
})

describe('normaliseStaffId: other types', () => {
  it('employee numbers: letters, digits and dashes, up to 20', () => {
    expect(normaliseStaffId(' E-0042 ', 'employee_number')).toBe('E-0042')
    expect(normaliseStaffId('E 42', 'employee_number')).toBeNull()
    expect(normaliseStaffId('x'.repeat(21), 'employee_number')).toBeNull()
  })
  it('passports: 6 to 9 letters and digits, uppercased', () => {
    expect(normaliseStaffId('n1234567', 'passport')).toBe('N1234567')
    expect(normaliseStaffId('N12', 'passport')).toBeNull()
  })
  it('free text: 1 to 40 characters, trimmed', () => {
    expect(normaliseStaffId('  Anything 1 ', 'free_text')).toBe('Anything 1')
    expect(normaliseStaffId('   ', 'free_text')).toBeNull()
    expect(normaliseStaffId('x'.repeat(41), 'free_text')).toBeNull()
  })
})

describe('labels and messages', () => {
  it('labels follow the type', () => {
    expect(staffIdLabel('sri_lanka_nic')).toBe('NIC')
    expect(staffIdLabel('employee_number')).toBe('Employee no')
    expect(staffIdLabel('passport')).toBe('Passport no')
    expect(staffIdLabel('free_text')).toBe('Staff ID')
  })
  it('explains what is wrong without repeating the ID', () => {
    expect(staffIdProblem('NIC 2000 1234 5678', 'sri_lanka_nic')).toBeNull()
    expect(staffIdProblem('', 'sri_lanka_nic')).toBe('Enter the NIC.')
    expect(staffIdProblem('901234567', 'sri_lanka_nic')).toBe(
      'Old-format NICs end in V or X (9 digits + V).',
    )
    const msg = staffIdProblem('12 345', 'employee_number')!
    expect(msg).toContain('Employee no')
    expect(msg).not.toContain('12 345')
  })
})
