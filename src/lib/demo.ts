import type { Features } from './features'

/**
 * The public demo (phase 5). On only when the build says so (VITE_DEMO=true) and the database
 * says so (private.instance_settings.demo_enabled); either alone does nothing.
 */
export function demoBuild(env: Record<string, unknown> = import.meta.env): boolean {
  return env.VITE_DEMO === 'true'
}

export type DemoKind = 'filled' | 'empty'

export const DEMO_CHOICES: { kind: DemoKind; label: string; hint: string }[] = [
  {
    kind: 'filled',
    label: 'Explore a filled-in company',
    hint: 'Made-up people and equipment, ready to click through.',
  },
  {
    kind: 'empty',
    label: 'Start empty and set it up',
    hint: 'Try the setup wizard and the Excel import yourself.',
  },
]

export const DEMO_BANNER =
  "Demo company: made-up data, removed after 24 hours. Don't enter real names or ID numbers."

/** In a sandbox photos stay off (the database refuses them); the switches follow. */
export function sandboxFeatures(f: Features, isSandbox: boolean): Features {
  return isSandbox ? { ...f, photos: false } : f
}
