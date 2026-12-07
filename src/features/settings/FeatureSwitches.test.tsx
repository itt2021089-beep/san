import { render, screen } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'

import { ALL_ON } from '@/lib/features'

import { FeatureSwitches } from './FeatureSwitches'

describe('FeatureSwitches', () => {
  it('locks photos off in a demo sandbox', () => {
    render(<FeatureSwitches value={ALL_ON} onChange={vi.fn()} sandbox />)
    const photos = screen.getByRole('checkbox', { name: /Photos/ })
    expect(photos).not.toBeChecked()
    expect(photos).toBeDisabled()
    expect(screen.getByText(/Off in the demo/)).toBeInTheDocument()
    expect(screen.getByRole('checkbox', { name: /Stock/ })).toBeEnabled()
  })

  it('leaves photos alone in a real company', () => {
    render(<FeatureSwitches value={ALL_ON} onChange={vi.fn()} />)
    expect(screen.getByRole('checkbox', { name: /Photos/ })).toBeChecked()
    expect(screen.queryByText(/Off in the demo/)).toBeNull()
  })
})
