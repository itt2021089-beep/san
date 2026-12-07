import { useQuery } from '@tanstack/react-query'

import type { DateFormat, Organization, StaffIdType } from '@/lib/db'
import { featuresOf, type Features } from '@/lib/features'
import { readLabels } from '@/lib/labels'
import type { OrgSettings } from '@/lib/format'
import { supabase } from '@/lib/supabase'

export const orgKeys = { all: ['organization'] as const, branding: ['branding'] as const }

/** The company's settings row, read once per sign-in and cached (signed-in screens). */
export function useOrg() {
  return useQuery({
    queryKey: orgKeys.all,
    queryFn: async (): Promise<Organization> => {
      const { data, error } = await supabase.from('organizations').select('*').single()
      if (error) throw error
      return data
    },
    staleTime: Infinity,
  })
}

export type Branding = {
  name: string
  shortName: string
  logoPath: string | null
  mainColour: string
}

/** Name, short name, logo and colour, readable before sign-in (login and QR report pages). */
export function useBranding() {
  return useQuery({
    queryKey: orgKeys.branding,
    queryFn: async (): Promise<Branding | null> => {
      const { data, error } = await supabase.rpc('get_branding')
      if (error) throw error
      const b = data?.[0]
      if (!b) return null
      return {
        name: b.name,
        shortName: b.short_name,
        logoPath: b.logo_path ?? null,
        mainColour: b.main_colour,
      }
    },
    staleTime: Infinity,
  })
}

export function toOrgSettings(o: Organization): OrgSettings {
  return {
    name: o.name,
    shortName: o.short_name,
    currency: o.currency_code,
    dateFormat: o.date_format as DateFormat,
    timeZone: o.timezone,
    staffIdType: o.staff_id_type as StaffIdType,
    labels: readLabels(o.labels),
    departmentWord: o.department_word,
    departmentWordPlural: o.department_word_plural,
  }
}

/**
 * The settings row on a screen inside OrgGate, where it has always loaded already.
 * Screens outside the gate (login, the QR report page) use useBranding instead.
 */
export function useCompany(): Organization {
  const { data } = useOrg()
  if (!data) throw new Error('useCompany is only for screens inside OrgGate.')
  return data
}

/** The company line on printed forms: the handover setting, or the name in capitals. */
export function companyLine(o: Pick<Organization, 'name' | 'handover_company_line'>): string {
  return o.handover_company_line ?? o.name.toUpperCase()
}

/** A file-name-safe version of the short name: "Acme Ltd." -> "Acme_Ltd". */
export function fileNamePart(shortName: string): string {
  return shortName.replace(/[^A-Za-z0-9]+/g, '_').replace(/^_+|_+$/g, '') || 'Company'
}

/** Which optional parts this company uses (Settings → Features). Inside OrgGate only. */
export function useFeatures(): Features {
  return featuresOf(useCompany())
}
