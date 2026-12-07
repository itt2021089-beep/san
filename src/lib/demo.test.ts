import { describe, expect, it } from 'vitest'

import { demoBuild, DEMO_CHOICES, sandboxFeatures } from './demo'
import { ALL_ON } from './features'

describe('demo', () => {
  it('is on only when the build says exactly true', () => {
    expect(demoBuild({ VITE_DEMO: 'true' })).toBe(true)
    expect(demoBuild({ VITE_DEMO: 'false' })).toBe(false)
    expect(demoBuild({ VITE_DEMO: '1' })).toBe(false)
    expect(demoBuild({})).toBe(false)
  })

  it('offers a filled and an empty company', () => {
    expect(DEMO_CHOICES.map((c) => c.kind)).toEqual(['filled', 'empty'])
  })

  it('keeps photos off in a sandbox and changes nothing elsewhere', () => {
    expect(sandboxFeatures(ALL_ON, true)).toEqual({ ...ALL_ON, photos: false })
    expect(sandboxFeatures(ALL_ON, false)).toBe(ALL_ON)
  })
})
