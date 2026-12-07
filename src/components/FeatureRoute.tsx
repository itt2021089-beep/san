import { Link, Outlet } from 'react-router'

import { useAuth } from '@/features/auth/useAuth'
import { useFeatures } from '@/features/org/useOrg'
import { FEATURE_INFO, type Feature } from '@/lib/features'

import { PageHeader } from './PageHeader'

/**
 * The pages of one feature. When it's off they show one line instead of a 404, so an old
 * bookmark explains itself.
 */
export function FeatureRoute({ feature }: { feature: Feature }) {
  const on = useFeatures()[feature]
  const { profile } = useAuth()
  if (on) return <Outlet />
  const info = FEATURE_INFO[feature]
  return (
    <div>
      <PageHeader title={info.label} />
      <p className="text-sm text-muted-foreground">
        {info.offLine}{' '}
        {profile?.role === 'admin' ? (
          <>
            Turn this on in{' '}
            <Link to="/settings?tab=features" className="underline">
              Settings → Features
            </Link>
            .
          </>
        ) : (
          'IT can turn this on in Settings → Features.'
        )}
      </p>
    </div>
  )
}
