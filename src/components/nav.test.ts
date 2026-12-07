import { describe, expect, it } from 'vitest'

import { ALL_ON } from '@/lib/features'

import { isNavActive, navFor, phoneBarFor } from './nav'

const paths = (role: 'admin' | 'viewer') => navFor(role).flatMap((g) => g.items.map((i) => i.to))

describe('navFor', () => {
  it('gives the admin every page, in groups', () => {
    expect(navFor('admin').map((g) => g.title)).toEqual([null, 'Daily work', 'Records', 'Office'])
    expect(paths('admin')).toContain('/issue')
    expect(paths('admin')).toContain('/export')
  })

  it('leaves Issue out for a viewer, and calls Excel what it does', () => {
    expect(paths('viewer')).not.toContain('/issue')
    const excel = navFor('viewer')
      .flatMap((g) => g.items)
      .find((i) => i.to === '/export')
    expect(excel?.label).toBe('Export to Excel')
  })

  it('puts Faults on the phone bar for both roles, and Issue only for the admin', () => {
    expect(phoneBarFor('admin')).toEqual(['/', '/assets', '/issue', '/faults'])
    expect(phoneBarFor('viewer')).toEqual(['/', '/assets', '/people', '/faults'])
  })
})

describe('features turned off', () => {
  const off = { ...ALL_ON, faults: false, qr_reports: false, service: false, stock: false }
  it('leaves their pages out of the menu for everyone', () => {
    for (const role of ['admin', 'viewer'] as const) {
      const all = navFor(role, off).flatMap((g) => g.items.map((i) => i.to))
      expect(all).not.toContain('/faults')
      expect(all).not.toContain('/service')
      expect(all).not.toContain('/stock')
      expect(all).toContain('/assets')
    }
  })

  it("gives Faults' place on the phone bar to a page that is still there", () => {
    expect(phoneBarFor('admin', off)).toEqual(['/', '/assets', '/issue', '/people'])
    expect(phoneBarFor('viewer', off)).toEqual(['/', '/assets', '/people', '/reports'])
  })
})

describe('isNavActive', () => {
  it('keeps Issue lit on Return and Transfer', () => {
    expect(isNavActive('/issue', '/return')).toBe(true)
    expect(isNavActive('/issue', '/transfer')).toBe(true)
  })

  it('lights a list for its own detail pages, and Home only on the home page', () => {
    expect(isNavActive('/assets', '/assets/BGE-LAP-001')).toBe(true)
    expect(isNavActive('/assets', '/assetsx')).toBe(false)
    expect(isNavActive('/', '/assets')).toBe(false)
    expect(isNavActive('/export', '/import')).toBe(true)
  })
})
