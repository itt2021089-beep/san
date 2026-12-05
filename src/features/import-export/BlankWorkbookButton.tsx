import { useMutation } from '@tanstack/react-query'
import { Download } from 'lucide-react'

import { Button } from '@/components/ui/button'
import { useCategories, useDepartments } from '@/features/lookups/useLookups'
import { fileNamePart, useCompany } from '@/features/org/useOrg'
import { errorMessage } from '@/lib/errors'
import { downloadXlsx } from '@/lib/excel'
import { staffIdLabel } from '@/lib/staffId'
import type { StaffIdType } from '@/lib/db'

/** Downloads an empty workbook with this company's lists as dropdowns (blankWorkbook.ts). */
export function BlankWorkbookButton({ variant = 'outline' }: { variant?: 'outline' | 'default' }) {
  const org = useCompany()
  const categories = useCategories()
  const departments = useDepartments()
  const ready = Boolean(categories.data && departments.data)

  const make = useMutation({
    mutationFn: async () => {
      const { buildBlankWorkbook } = await import('./blankWorkbook')
      const buffer = await buildBlankWorkbook({
        categories: (categories.data ?? []).filter((c) => c.is_active).map((c) => c.name),
        departments: (departments.data ?? []).filter((d) => d.is_active).map((d) => d.name),
        staffIdLabel: staffIdLabel(org.staff_id_type as StaffIdType),
      })
      downloadXlsx(`Blank_inventory_${fileNamePart(org.short_name ?? org.name)}.xlsx`, buffer)
    },
  })

  return (
    <div className="grid justify-items-start gap-1">
      <Button
        type="button"
        variant={variant}
        disabled={!ready || make.isPending}
        onClick={() => make.mutate()}
      >
        <Download />
        {make.isPending ? 'Making it...' : 'Download a blank workbook'}
      </Button>
      {make.error && <p className="text-sm text-destructive">{errorMessage(make.error)}</p>}
    </div>
  )
}
