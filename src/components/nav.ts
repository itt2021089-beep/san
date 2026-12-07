import {
  ArrowLeftRight,
  BarChart3,
  Boxes,
  ClipboardList,
  FileSpreadsheet,
  LayoutDashboard,
  Package,
  Settings,
  Users,
  Wrench,
  type LucideIcon,
} from 'lucide-react'

import type { UserRole } from '@/lib/db'
import { ALL_ON, type Feature, type Features } from '@/lib/features'

export type NavItem = {
  to: string
  label: string
  /** Shorter label for the phone's bottom bar. */
  short?: string
  icon: LucideIcon
  adminOnly?: boolean
  /** Hidden while this feature is off (Settings → Features). */
  feature?: Feature
  /** Shows the open-fault count next to it. */
  badge?: 'openFaults'
}

export type NavGroup = { title: string | null; items: NavItem[] }

/**
 * The whole menu, in the order it is shown. Grouped so the daily jobs sit together and the
 * once-a-month pages (reports, export, settings) are out of the way.
 */
export const NAV_GROUPS: NavGroup[] = [
  { title: null, items: [{ to: '/', label: 'Home', icon: LayoutDashboard }] },
  {
    title: 'Daily work',
    items: [
      {
        to: '/issue',
        label: 'Issue / Return',
        short: 'Issue',
        icon: ArrowLeftRight,
        adminOnly: true,
      },
      {
        to: '/faults',
        label: 'Faults',
        icon: Wrench,
        badge: 'openFaults',
        feature: 'faults',
      },
      { to: '/service', label: 'Service jobs', icon: ClipboardList, feature: 'service' },
    ],
  },
  {
    title: 'Records',
    items: [
      { to: '/assets', label: 'Assets', icon: Boxes },
      { to: '/people', label: 'People', icon: Users },
      { to: '/stock', label: 'Stock', icon: Package, feature: 'stock' },
    ],
  },
  {
    title: 'Office',
    items: [
      { to: '/reports', label: 'Reports', icon: BarChart3 },
      { to: '/export', label: 'Export to Excel', icon: FileSpreadsheet },
      { to: '/settings', label: 'Settings', icon: Settings },
    ],
  },
]

/**
 * The menu as this person sees it: admin-only pages left out for a viewer, and the pages of a
 * feature the company turned off left out for everyone.
 */
export function navFor(role: UserRole | undefined, features: Features = ALL_ON): NavGroup[] {
  return NAV_GROUPS.map((g) => ({
    ...g,
    items: g.items.filter(
      (i) => (!i.adminOnly || role === 'admin') && (!i.feature || features[i.feature]),
    ),
  })).filter((g) => g.items.length > 0)
}

/**
 * The phone's bottom bar: four pages plus "More". The admin gets Issue; a viewer, who cannot
 * issue, gets People in that place.
 */
export function phoneBarFor(role: UserRole | undefined, features: Features = ALL_ON): string[] {
  // With faults off, its place goes to People (admin) or Reports (viewer).
  const last = features.faults ? '/faults' : role === 'admin' ? '/people' : '/reports'
  return role === 'admin' ? ['/', '/assets', '/issue', last] : ['/', '/assets', '/people', last]
}

/**
 * Issue, Return and Transfer are one area; a page's own sub-pages keep its item lit. The hidden
 * /import page (kept only to load the workbook into PROD at go-live) lights Export.
 */
export function isNavActive(to: string, pathname: string): boolean {
  if (to === '/') return pathname === '/'
  if (to === '/issue') return /^\/(issue|return|transfer)(\/|$)/.test(pathname)
  if (to === '/export') return /^\/(export|import)(\/|$)/.test(pathname)
  return pathname === to || pathname.startsWith(`${to}/`)
}
