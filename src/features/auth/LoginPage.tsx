import { zodResolver } from '@hookform/resolvers/zod'
import { useEffect, useState } from 'react'
import { useForm } from 'react-hook-form'
import { Link, Navigate, useLocation } from 'react-router'
import { z } from 'zod'

import { BrandMark } from '@/components/BrandMark'
import { Alert, AlertDescription } from '@/components/ui/alert'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'

import { useAuth } from './useAuth'
import { useBranding } from '@/features/org/useOrg'
import { applyMainColour } from '@/features/org/brand'
import { DemoStart } from '@/features/demo/DemoStart'
import { demoBuild } from '@/lib/demo'

const DEMO = demoBuild()

const schema = z.object({
  email: z.email('Enter a valid email address'),
  password: z.string().min(1, 'Enter your password'),
})

type Values = z.infer<typeof schema>

export function LoginPage() {
  const branding = useBranding()
  const colour = branding.data?.mainColour
  useEffect(() => applyMainColour(colour), [colour])
  const { userId, loading, signIn } = useAuth()
  const location = useLocation()
  const [failed, setFailed] = useState<string | null>(null)
  // While a demo company is being made the visitor is signed in but has no profile yet.
  const [demoBusy, setDemoBusy] = useState(false)
  // A new demo company opens at Home (or the setup wizard), not where an old session was.
  const [demoStarted, setDemoStarted] = useState(false)

  const {
    register,
    handleSubmit,
    formState: { errors, isSubmitting },
  } = useForm<Values>({ resolver: zodResolver(schema), defaultValues: { email: '', password: '' } })

  if (!loading && userId && !demoBusy) {
    const from = (location.state as { from?: string } | null)?.from
    return <Navigate to={from && from !== '/login' && !demoStarted ? from : '/'} replace />
  }

  async function onSubmit(values: Values) {
    setFailed(null)
    try {
      await signIn(values.email, values.password)
    } catch {
      // Deliberately vague: never reveal whether the address has an account.
      setFailed('That email and password did not match. Please try again.')
    }
  }

  return (
    <div className="flex min-h-dvh items-center justify-center p-4">
      <Card className="w-full max-w-sm">
        <CardHeader>
          <BrandMark logoPath={branding.data?.logoPath} className="mb-1 size-14" />
          <CardTitle>{branding.data?.name ?? 'Sign in'}</CardTitle>
          <CardDescription>
            {DEMO ? 'Try the demo, or sign in.' : 'Sign in to continue.'}
          </CardDescription>
        </CardHeader>
        <CardContent className="grid gap-6">
          {DEMO && (
            <>
              <DemoStart onBusy={setDemoBusy} onStarted={() => setDemoStarted(true)} />
              <div className="border-t" />
            </>
          )}
          <form className="grid gap-4" onSubmit={handleSubmit(onSubmit)} noValidate>
            <div className="grid gap-2">
              <Label htmlFor="email">Email</Label>
              <Input
                id="email"
                type="email"
                autoComplete="username"
                aria-invalid={!!errors.email}
                {...register('email')}
              />
              {errors.email && <p className="text-sm text-destructive">{errors.email.message}</p>}
            </div>

            <div className="grid gap-2">
              <Label htmlFor="password">Password</Label>
              <Input
                id="password"
                type="password"
                autoComplete="current-password"
                aria-invalid={!!errors.password}
                {...register('password')}
              />
              {errors.password && (
                <p className="text-sm text-destructive">{errors.password.message}</p>
              )}
            </div>

            {failed && (
              <Alert variant="destructive">
                <AlertDescription>{failed}</AlertDescription>
              </Alert>
            )}

            <Button type="submit" disabled={isSubmitting}>
              {isSubmitting ? 'Signing in...' : 'Sign in'}
            </Button>

            <p className="text-sm text-muted-foreground">
              Forgotten your password? Ask your IT admin to reset it.
            </p>
          </form>
          <p className="text-sm text-muted-foreground">
            <Link to="/about" className="underline">
              About this app
            </Link>
          </p>
        </CardContent>
      </Card>
    </div>
  )
}
