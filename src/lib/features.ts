import type { Organization } from './db'

/**
 * The optional parts of SAN, each turned on or off per company in Settings → Features
 * (organizations.feature_*). Off means hidden, never deleted; SQL refuses new rows in a part
 * that's off (docs/SCHEMA.md, Feature switches).
 */
export const FEATURES = ['faults', 'qr_reports', 'service', 'stock', 'handover', 'photos'] as const
export type Feature = (typeof FEATURES)[number]
export type Features = Record<Feature, boolean>

export const ALL_ON: Features = {
  faults: true,
  qr_reports: true,
  service: true,
  stock: true,
  handover: true,
  photos: true,
}

export type FeatureInfo = {
  label: string
  /** What it is, for Settings → Features and the setup wizard. */
  description: string
  /** Shown when it's off and someone opens one of its pages. */
  offLine: string
  /** Another feature it can't work without. */
  needs?: Feature
}

export const FEATURE_INFO: Record<Feature, FeatureInfo> = {
  faults: {
    label: 'Faults',
    description: 'Log problems with an item and follow them until they are fixed.',
    offLine: 'Faults are turned off.',
  },
  qr_reports: {
    label: 'QR fault reports',
    description: 'Staff scan the label on an item to report a problem, with no login.',
    offLine: 'QR fault reports are turned off.',
    needs: 'faults',
  },
  service: {
    label: 'Service jobs',
    description:
      'Record work done on items (cleaning, repairs), with vendor, cost and next due date.',
    offLine: 'Service jobs are turned off.',
  },
  stock: {
    label: 'Stock',
    description: 'Count consumables such as mice and cables; accessories given out come off stock.',
    offLine: 'Stock is turned off.',
  },
  handover: {
    label: 'Handover forms',
    description: 'A printable form to sign when items are issued, returned or transferred.',
    offLine: 'Handover forms are turned off.',
  },
  photos: {
    label: 'Photos',
    description: 'Photos of items, and with QR fault reports.',
    offLine: 'Photos are turned off.',
  },
}

type FeatureColumns = Pick<
  Organization,
  | 'feature_faults'
  | 'feature_qr_reports'
  | 'feature_service'
  | 'feature_stock'
  | 'feature_handover'
  | 'feature_photos'
>

export function featuresOf(o: FeatureColumns): Features {
  return {
    faults: o.feature_faults,
    // The database keeps QR reports off while faults are off; read it the same way anyway.
    qr_reports: o.feature_faults && o.feature_qr_reports,
    service: o.feature_service,
    stock: o.feature_stock,
    handover: o.feature_handover,
    photos: o.feature_photos,
  }
}

/** The columns to save. Turning faults off turns QR reports off with it. */
export function toFeatureColumns(f: Features): FeatureColumns {
  return {
    feature_faults: f.faults,
    feature_qr_reports: f.faults && f.qr_reports,
    feature_service: f.service,
    feature_stock: f.stock,
    feature_handover: f.handover,
    feature_photos: f.photos,
  }
}

/** Flips one switch, keeping the rule that QR reports need faults. */
export function toggleFeature(f: Features, key: Feature, on: boolean): Features {
  const next = { ...f, [key]: on }
  if (key === 'faults' && !on) next.qr_reports = false
  if (key === 'qr_reports' && on) next.faults = true
  return next
}
