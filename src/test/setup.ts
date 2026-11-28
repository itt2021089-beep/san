import '@testing-library/jest-dom/vitest'

// Unit tests run as the example company (seed.sql's Bluegate): LKR, Asia/Colombo, DD/MM/YYYY
// and Sri Lankan NICs. Tests for other settings pass them explicitly.
import { setOrgSettings } from '@/lib/format'

setOrgSettings({
  name: 'Bluegate Example Ltd',
  shortName: 'Bluegate',
  currency: 'LKR',
  dateFormat: 'DD/MM/YYYY',
  timeZone: 'Asia/Colombo',
  staffIdType: 'sri_lanka_nic',
})
