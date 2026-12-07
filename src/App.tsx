import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { BrowserRouter, Navigate, Route, Routes, useParams } from 'react-router'

import { AppLayout } from '@/components/AppLayout'
import { FeatureRoute } from '@/components/FeatureRoute'
import { MorePage } from '@/components/MorePage'
import { NotFoundPage } from '@/components/NotFoundPage'
import { AddAssetPage } from '@/features/assets/AddAssetPage'
import { AssetPage } from '@/features/assets/AssetPage'
import { AssetsListPage } from '@/features/assets/AssetsListPage'
import { EditAssetPage } from '@/features/assets/EditAssetPage'
import { AboutPage } from '@/features/about/AboutPage'
import { AuthProvider } from '@/features/auth/AuthProvider'
import { LoginPage } from '@/features/auth/LoginPage'
import { NoAccessPage } from '@/features/auth/NoAccessPage'
import { RequireAdmin } from '@/features/auth/RequireAdmin'
import { RequireAuth } from '@/features/auth/RequireAuth'
import { DashboardPage } from '@/features/dashboard/DashboardPage'
import { FaultPage } from '@/features/faults/FaultPage'
import { FaultsListPage } from '@/features/faults/FaultsListPage'
import { IssuePage } from '@/features/issue/IssuePage'
import { ReturnPage } from '@/features/issue/ReturnPage'
import { TransferPage } from '@/features/issue/TransferPage'
import { ExportPage } from '@/features/import-export/ExportPage'
import { ImportPage } from '@/features/import-export/ImportPage'
import { NewServiceJobPage } from '@/features/service/NewServiceJobPage'
import { ServiceJobPage } from '@/features/service/ServiceJobPage'
import { ServiceListPage } from '@/features/service/ServiceListPage'
import { ReceiveStockPage } from '@/features/stock/ReceiveStockPage'
import { StockItemPage } from '@/features/stock/StockItemPage'
import { StockListPage } from '@/features/stock/StockListPage'
import { PeopleListPage } from '@/features/people/PeopleListPage'
import { PersonFormPage } from '@/features/people/PersonFormPage'
import { PersonPage } from '@/features/people/PersonPage'
import { ReportsPage } from '@/features/reports/ReportsPage'
import { LabelsPrintPage } from '@/features/labels/LabelsPrintPage'
import { LeaverClearancePrint } from '@/features/print/LeaverClearancePrint'
import { HandoverFormPrint } from '@/features/print/HandoverFormPrint'
import { SettingsPage } from '@/features/settings/SettingsPage'
import { OrgGate } from '@/features/org/OrgGate'
import { SetupPage } from '@/features/setup/SetupPage'

const queryClient = new QueryClient({
  defaultOptions: {
    // No retry here: the Supabase client already retries a failed read three times (about
    // 7 s). A second round would leave "Loading..." up for 15 s before saying it failed.
    queries: { staleTime: 30_000, retry: false, refetchOnWindowFocus: false },
  },
})

/** A logged-in person scanning a label goes to the asset itself, not the staff report form. */
function ScanToAsset() {
  const { tag } = useParams()
  return <Navigate to={`/assets/${encodeURIComponent(tag ?? '')}`} replace />
}

export default function App() {
  return (
    <QueryClientProvider client={queryClient}>
      <BrowserRouter>
        <AuthProvider>
          <Routes>
            <Route path="/login" element={<LoginPage />} />
            <Route path="/about" element={<AboutPage />} />
            <Route path="/no-access" element={<NoAccessPage />} />

            <Route element={<RequireAuth />}>
              <Route element={<OrgGate />}>
                {/* Print pages: A4, no app chrome. Viewers may print too. */}
                <Route element={<FeatureRoute feature="handover" />}>
                  <Route path="print/handover/:formNo" element={<HandoverFormPrint />} />
                </Route>
                <Route path="print/leaver/:id" element={<LeaverClearancePrint />} />
                <Route element={<RequireAdmin />}>
                  <Route path="print/labels" element={<LabelsPrintPage />} />
                  {/* The setup wizard: full screen, no menu. */}
                  <Route path="setup" element={<SetupPage />} />
                </Route>
                <Route path="a/:tag" element={<ScanToAsset />} />
                <Route element={<AppLayout />}>
                  <Route index element={<DashboardPage />} />
                  <Route path="more" element={<MorePage />} />
                  <Route path="assets" element={<AssetsListPage />} />
                  <Route path="assets/:tag" element={<AssetPage />} />
                  {/* Viewers can open Settings and see the lists; the edit controls are admin-only. */}
                  <Route path="settings" element={<SettingsPage />} />
                  <Route path="people" element={<PeopleListPage />} />
                  <Route path="people/:id" element={<PersonPage />} />
                  <Route path="export" element={<ExportPage />} />
                  <Route element={<RequireAdmin />}>
                    <Route path="assets/new" element={<AddAssetPage />} />
                    <Route path="assets/:tag/edit" element={<EditAssetPage />} />
                    <Route path="people/new" element={<PersonFormPage />} />
                    <Route path="people/:id/edit" element={<PersonFormPage />} />
                    {/* Reached from Export to Excel and from the setup wizard. */}
                    <Route path="import" element={<ImportPage />} />
                    <Route path="issue" element={<IssuePage />} />
                    <Route path="return" element={<ReturnPage />} />
                    <Route path="transfer" element={<TransferPage />} />
                  </Route>
                  {/* A feature turned off in Settings → Features shows one line on its pages. */}
                  <Route element={<FeatureRoute feature="faults" />}>
                    <Route path="faults" element={<FaultsListPage />} />
                    <Route path="faults/:no" element={<FaultPage />} />
                  </Route>
                  <Route element={<FeatureRoute feature="service" />}>
                    <Route path="service" element={<ServiceListPage />} />
                    <Route path="service/:no" element={<ServiceJobPage />} />
                    <Route element={<RequireAdmin />}>
                      <Route path="service/new" element={<NewServiceJobPage />} />
                    </Route>
                  </Route>
                  <Route element={<FeatureRoute feature="stock" />}>
                    <Route path="stock" element={<StockListPage />} />
                    <Route path="stock/:code" element={<StockItemPage />} />
                    <Route element={<RequireAdmin />}>
                      <Route path="stock/receive" element={<ReceiveStockPage />} />
                    </Route>
                  </Route>
                  <Route path="reports" element={<ReportsPage />} />
                  <Route path="*" element={<NotFoundPage />} />
                </Route>
              </Route>
            </Route>
          </Routes>
        </AuthProvider>
      </BrowserRouter>
    </QueryClientProvider>
  )
}
