import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'

import { supabase } from '@/lib/supabase'

import { type CompanyOutput, toCompanyUpdate } from './companyForm'

const organizationKeys = { all: ['organization'] as const }

export function useOrganization() {
  return useQuery({
    queryKey: organizationKeys.all,
    queryFn: async () => {
      const { data, error } = await supabase.from('organizations').select('*').single()
      if (error) throw error
      return data
    },
  })
}

/** True once any asset exists: the company code is then locked (tags are printed on labels). */
export function useCompanyCodeLocked() {
  return useQuery({
    queryKey: [...organizationKeys.all, 'code-locked'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('company_code_locked')
      if (error) throw error
      return data
    },
  })
}

export function useSaveOrganization() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: async ({ id, values }: { id: number; values: CompanyOutput }) => {
      const { data, error } = await supabase
        .from('organizations')
        .update(toCompanyUpdate(values))
        .eq('id', id)
        .select('id')
      if (error) throw error
      if (!data?.length) throw new Error('Only IT can change the company settings.')
    },
    onSuccess: () => void qc.invalidateQueries({ queryKey: organizationKeys.all }),
  })
}
