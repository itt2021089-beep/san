import { describe, expect, it } from 'vitest'

import {
  type AttentionInput,
  attentionItems,
  type DueRow,
  dueLabel,
  equipmentCards,
  forFeatures,
  sortDue,
} from './panels'
import { ALL_ON } from '@/lib/features'

describe('dueLabel', () => {
  it('says what is coming, in words', () => {
    expect(dueLabel({ kind: 'warranty', days_left: 10 })).toBe('Warranty ends in 10 days')
    expect(dueLabel({ kind: 'warranty', days_left: 1 })).toBe('Warranty ends in 1 day')
    expect(dueLabel({ kind: 'warranty', days_left: 0 })).toBe('Warranty ends today')
    expect(dueLabel({ kind: 'service', days_left: 5 })).toBe('Service due in 5 days')
    expect(dueLabel({ kind: 'service', days_left: 0 })).toBe('Service due today')
    expect(dueLabel({ kind: 'service', days_left: -10 })).toBe('Service overdue by 10 days')
    expect(dueLabel({ kind: 'service', days_left: -1 })).toBe('Service overdue by 1 day')
  })
})

describe('sorting', () => {
  it('puts the most overdue first, then the soonest', () => {
    expect(
      sortDue([{ days_left: 5 }, { days_left: -10 }, { days_left: 0 }]).map((r) => r.days_left),
    ).toEqual([-10, 0, 5])
  })
})

describe('attentionItems', () => {
  const due = (tag: string, kind: string, daysLeft: number, category = 'Laptop'): DueRow =>
    ({
      asset_id: tag,
      asset_tag: tag,
      category,
      kind,
      days_left: daysLeft,
      overdue: daysLeft < 0,
      due_date: '2026-11-02',
    }) as DueRow
  const empty: AttentionInput = {
    totals: null,
    due: [],
    categories: [],
    stockToReorder: [],
    openFaults: [],
  }

  it('leaves out the parts the company turned off', () => {
    const d: AttentionInput = {
      totals: { in_use_without_holder: 0, open_faults: 2, open_qr_faults: 1 },
      due: [due('BGE-LAP-001', 'warranty', 5), due('BGE-ACU-001', 'service', -3)],
      categories: [],
      stockToReorder: [
        { stock_item_id: 1, item_code: 'CON-001', name: 'Mouse', qty_on_hand: 0, reorder_level: 2 },
      ],
      openFaults: [{ status: 'open' }, { status: 'with_vendor' }],
    }
    expect(attentionItems(forFeatures(d, ALL_ON))).toHaveLength(4)
    const off = forFeatures(d, {
      ...ALL_ON,
      faults: false,
      qr_reports: false,
      service: false,
      stock: false,
    })
    expect(attentionItems(off).map((i) => i.text)).toEqual([
      'BGE-LAP-001: Warranty ends in 5 days (02/11/2026)',
    ])
  })

  it('is empty when nothing needs doing', () => {
    expect(attentionItems(empty)).toEqual([])
  })

  it('groups alike reminders into one line, and keeps a single one by its tag', () => {
    const items = attentionItems({
      ...empty,
      due: [
        due('BGE-LAP-001', 'warranty', 18),
        due('BGE-LAP-002', 'warranty', 18),
        due('BGE-LAP-003', 'warranty', 18),
        due('BGE-ACU-001', 'service', -5, 'Air Conditioner'),
      ],
    })
    expect(items.map((i) => i.text)).toEqual([
      'BGE-ACU-001: Service overdue by 5 days (02/11/2026)',
      '3 Laptop warranties end in 18 days (02/11/2026)',
    ])
    expect(items[0]).toMatchObject({ tone: 'danger', to: '/assets/BGE-ACU-001' })
    expect(items[1]).toMatchObject({ tone: 'warn', to: '#due-soon' })
  })

  it('says how many faults are open, new from QR and with a vendor, and puts red first', () => {
    const items = attentionItems({
      ...empty,
      totals: { open_faults: 3, open_qr_faults: 1, in_use_without_holder: 0 },
      openFaults: [{ status: 'open' }, { status: 'with_vendor' }, { status: 'open' }],
      stockToReorder: [
        {
          stock_item_id: 1,
          item_code: 'CON-001',
          name: 'Optical mouse',
          qty_on_hand: 6,
          reorder_level: 10,
        },
      ],
      categories: [
        { category: 'Laptop', category_id: 1, spare: 0, min_spares: 2, below_min: true },
        { category: 'Headset', category_id: 2, spare: 5, min_spares: 2, below_min: false },
      ],
    })
    expect(items.map((i) => [i.tone, i.text])).toEqual([
      ['danger', '3 open faults (1 new from QR, 1 with vendor)'],
      ['danger', 'Laptop spares: 0 left, minimum 2'],
      ['warn', 'Optical mouse: 6 left, reorder at 10'],
    ])
    expect(items[1].to).toBe('/assets?category=1&status=spare')
  })
})

describe('equipmentCards', () => {
  const row = (over: Record<string, unknown>) => ({
    category_id: 1,
    category: 'X',
    tag_prefix: 'XXX',
    in_use: 0,
    spare: 0,
    faulty: 0,
    under_repair: 0,
    lost_stolen: 0,
    active_total: 0,
    min_spares: 0,
    below_min: false,
    ...over,
  })

  it('puts the biggest categories first and adds faulty and under repair together', () => {
    const cards = equipmentCards([
      row({
        category_id: 4,
        category: 'Headset',
        tag_prefix: 'HST',
        in_use: 15,
        spare: 10,
        active_total: 25,
      }),
      row({
        category_id: 1,
        category: 'Laptop',
        tag_prefix: 'LAP',
        in_use: 17,
        spare: 5,
        faulty: 1,
        under_repair: 1,
        active_total: 24,
      }),
    ])
    expect(cards.map((c) => c.name)).toEqual(['Headset', 'Laptop'])
    expect(cards[1]).toMatchObject({ inUse: 17, spare: 5, repair: 2, prefix: 'LAP' })
  })

  it('totals what the company has: in use, spare and at repair, but not lost / stolen', () => {
    const [laptop] = equipmentCards([
      row({
        category: 'Laptop',
        in_use: 17,
        spare: 5,
        under_repair: 1,
        lost_stolen: 1,
        active_total: 24,
      }),
    ])
    expect(laptop).toMatchObject({ total: 23, inUse: 17, spare: 5, repair: 1, lost: 1 })
  })

  it('leaves out empty categories unless they have a minimum to warn about', () => {
    const cards = equipmentCards([
      row({ category_id: 3, category: 'Monitor' }),
      row({ category_id: 5, category: 'Webcam', min_spares: 2, below_min: true }),
    ])
    expect(cards.map((c) => [c.name, c.belowMin])).toEqual([['Webcam', true]])
  })
})
