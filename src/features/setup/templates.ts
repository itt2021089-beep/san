import { ALL_ON, type Features } from '@/lib/features'

/**
 * The industry template cards on the wizard's third step. The lists themselves live in SQL
 * (`_template()` in supabase/migrations/20261205070000_industry_templates.sql, docs/SCHEMA.md);
 * this is only what the cards say about them.
 */
export type TemplateKey = 'office' | 'school' | 'clinic' | 'retail' | 'hospitality' | 'blank'

export const TEMPLATES: { key: TemplateKey; title: string; examples: string }[] = [
  {
    key: 'office',
    title: 'Office or BPO',
    examples: 'Laptops, desktops, monitors, headsets, network gear, phones, air conditioners',
  },
  {
    key: 'school',
    title: 'School',
    examples: 'Projectors, smart boards, tablets, Chromebooks, lab equipment',
  },
  {
    key: 'clinic',
    title: 'Clinic',
    examples: 'Medical devices with calibration dates, tablets, label printers',
  },
  {
    key: 'retail',
    title: 'Retail shop',
    examples: 'POS terminals, barcode scanners, receipt printers, cash drawers, CCTV',
  },
  {
    key: 'hospitality',
    title: 'Restaurant or hotel',
    examples: 'POS terminals, kitchen displays, receipt printers, refrigeration',
  },
  { key: 'blank', title: 'Something else', examples: 'Start with no lists and add your own' },
]

/**
 * Which optional parts each kind of place starts with (phase 4 decision 5). Changeable on the
 * wizard step and in Settings → Features.
 */
export const TEMPLATE_FEATURES: Record<TemplateKey, Features> = {
  office: ALL_ON,
  school: ALL_ON,
  clinic: ALL_ON,
  retail: { ...ALL_ON, service: false },
  hospitality: ALL_ON,
  blank: {
    faults: true,
    qr_reports: false,
    service: false,
    stock: false,
    handover: false,
    photos: true,
  },
}

/** The steps of the setup wizard, in order. */
export const SETUP_STEPS = [
  'Your company',
  'Where you are',
  'What kind of place',
  'What you need',
  'Your lists',
  'Bring your data in',
  'Done',
] as const

/** Set for this browser tab when the admin presses "Finish later", so Home stops sending them back. */
export const setupLaterKey = (orgId: number) => `san.setup-later.${orgId}`
