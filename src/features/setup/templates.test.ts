import { describe, expect, it } from 'vitest'

import { featuresOf, toFeatureColumns } from '@/lib/features'

import { SETUP_STEPS, TEMPLATE_FEATURES, TEMPLATES } from './templates'

describe('template features', () => {
  it('every kind of place has switches the database accepts (QR reports need faults)', () => {
    for (const t of TEMPLATES) {
      const f = TEMPLATE_FEATURES[t.key]
      expect(!f.qr_reports || f.faults).toBe(true)
      expect(featuresOf(toFeatureColumns(f))).toEqual(f)
    }
  })

  it('starts a shop without service jobs and a blank company with faults and photos only', () => {
    expect(TEMPLATE_FEATURES.retail.service).toBe(false)
    expect(Object.values(TEMPLATE_FEATURES.hospitality).every(Boolean)).toBe(true)
    const blank = TEMPLATE_FEATURES.blank
    expect(Object.keys(blank).filter((k) => blank[k as keyof typeof blank])).toEqual([
      'faults',
      'photos',
    ])
  })

  it('asks what is needed straight after the kind of place', () => {
    expect(SETUP_STEPS.indexOf('What you need')).toBe(SETUP_STEPS.indexOf('What kind of place') + 1)
  })
})
