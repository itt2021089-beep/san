import { Download, Upload } from 'lucide-react'
import { Link } from 'react-router'

import { PageHeader } from '@/components/PageHeader'
import { Alert, AlertDescription } from '@/components/ui/alert'
import { Button } from '@/components/ui/button'
import { Card, CardContent } from '@/components/ui/card'
import { useAuth } from '@/features/auth/useAuth'
import { useFeatures } from '@/features/org/useOrg'
import { errorMessage } from '@/lib/errors'

import {
  CHANGE_LOG_COLUMNS,
  CONSUMABLES_COLUMNS,
  DASHBOARD_COLUMNS,
  faultLogColumns,
  serviceLogColumns,
} from './exportWorkbook'
import { useExportWorkbook } from './useExport'

// A function: the money headers follow the company's currency, read after sign-in.
const tabs = (): [string, readonly string[], string?][] => [
  ['Asset Register', [], ''],
  ['Change Log', CHANGE_LOG_COLUMNS],
  ['Fault Log', faultLogColumns()],
  ['Service Log', serviceLogColumns()],
  ['Consumables', CONSUMABLES_COLUMNS],
  ['Dashboard', DASHBOARD_COLUMNS],
]

export function ExportPage() {
  const features = useFeatures()
  const off = new Set([
    !features.faults && 'Fault Log',
    !features.service && 'Service Log',
    !features.stock && 'Consumables',
  ])
  const exporter = useExportWorkbook()
  const { profile } = useAuth()

  return (
    <div className="mx-auto max-w-3xl">
      <PageHeader
        title="Export to Excel"
        description="The whole thing as one workbook, with the same tabs as the file this replaced."
        actions={
          profile?.role === 'admin' && (
            <Button variant="outline" asChild>
              <Link to="/import">
                <Upload /> Import from Excel
              </Link>
            </Button>
          )
        }
      />
      <Card className="mb-4">
        <CardContent className="space-y-4">
          <ul className="grid gap-1 text-sm sm:grid-cols-2">
            {tabs()
              .filter(([name]) => !off.has(name))
              .map(([name, , note]) => (
                <li key={name} className="flex items-center gap-2">
                  <span className="font-medium">{name}</span>
                  {note && <span className="text-xs text-muted-foreground">({note})</span>}
                </li>
              ))}
          </ul>
          <p className="text-sm text-muted-foreground">
            Values only, no formulas. The header row is bold and frozen, with filters switched on.
          </p>
          {exporter.error && (
            <Alert variant="destructive">
              <AlertDescription>{errorMessage(exporter.error)}</AlertDescription>
            </Alert>
          )}
          <Button size="lg" disabled={exporter.isPending} onClick={() => exporter.mutate()}>
            <Download />
            {exporter.isPending ? 'Building the workbook...' : 'Download the workbook'}
          </Button>
        </CardContent>
      </Card>
    </div>
  )
}
