import { useMutation, useQueryClient } from '@tanstack/react-query'
import { Check } from 'lucide-react'
import { useEffect, useMemo, useRef, useState } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router'

import { BrandMark } from '@/components/BrandMark'
import { QueryState } from '@/components/QueryState'
import { Alert, AlertDescription } from '@/components/ui/alert'
import { Button } from '@/components/ui/button'
import { BlankWorkbookButton } from '@/features/import-export/BlankWorkbookButton'
import { lookupKeys } from '@/features/lookups/useLookups'
import { orgKeys } from '@/features/org/useOrg'
import { CompanyForm } from '@/features/settings/CompanyEditor'
import { FeatureSwitches } from '@/features/settings/FeatureSwitches'
import { useOrganization } from '@/features/settings/useOrganization'
import { timezoneOptions } from '@/features/settings/companyForm'
import type { Organization } from '@/lib/db'
import { errorMessage } from '@/lib/errors'
import { DemoBanner } from '@/features/demo/DemoBanner'
import { sandboxFeatures } from '@/lib/demo'
import { featuresOf, type Features, toFeatureColumns } from '@/lib/features'
import { supabase } from '@/lib/supabase'
import { cn } from '@/lib/utils'

import { guessRegion, regionUntouched } from './guess'
import { SetupLists } from './SetupLists'
import {
  SETUP_STEPS,
  setupLaterKey,
  TEMPLATE_FEATURES,
  TEMPLATES,
  type TemplateKey,
} from './templates'

/**
 * The setup wizard (docs/BUILD_PLAN.md, phase 3 decisions 1 to 3). One screen per step, each
 * saved when the admin presses Next, so leaving half-way loses nothing. Everything here stays
 * editable in Settings afterwards.
 */
export function SetupPage() {
  const org = useOrganization()
  const [params, setParams] = useSearchParams()
  const navigate = useNavigate()
  const step = Math.min(Math.max(Number(params.get('step')) || 1, 1), SETUP_STEPS.length)
  const go = (n: number, extra: Record<string, string> = {}) => {
    setParams({ step: String(n), ...extra })
    window.scrollTo({ top: 0 })
  }

  if (!org.data) return <QueryState isLoading={org.isLoading} error={org.error} />

  const later = () => {
    sessionStorage.setItem(setupLaterKey(org.data.id), '1')
    void navigate('/')
  }

  return (
    <>
      <DemoBanner />
      <div className="mx-auto min-h-dvh max-w-2xl px-4 py-6 sm:py-10">
        <header className="mb-6 flex items-center justify-between gap-3">
          <div className="flex items-center gap-2">
            <BrandMark className="size-8" />
            <span className="font-semibold">Set up SAN</span>
          </div>
          <Button variant="ghost" size="sm" onClick={later}>
            Finish later
          </Button>
        </header>

        <ol className="mb-6 flex gap-1" aria-label="Steps">
          {SETUP_STEPS.map((title, i) => (
            <li
              key={title}
              title={title}
              aria-current={i + 1 === step ? 'step' : undefined}
              className={cn('h-1.5 flex-1 rounded-full', i + 1 <= step ? 'bg-primary' : 'bg-muted')}
            >
              <span className="sr-only">{title}</span>
            </li>
          ))}
        </ol>
        <p className="text-sm text-muted-foreground">
          Step {step} of {SETUP_STEPS.length}
        </p>
        <h1 className="mb-4 text-xl font-semibold">{SETUP_STEPS[step - 1]}</h1>

        {step === 1 && <CompanyStep org={org.data} next={() => go(2)} />}
        {step === 2 && <RegionStep org={org.data} back={() => go(1)} next={() => go(3)} />}
        {step === 3 && (
          <TemplateStep
            back={() => go(2)}
            next={(template) => go(4, template ? { template } : {})}
          />
        )}
        {step === 4 && (
          <FeaturesStep
            org={org.data}
            template={TEMPLATES.find((t) => t.key === params.get('template'))?.key ?? null}
            back={() => go(3)}
            next={() => go(5)}
          />
        )}
        {step === 5 && (
          <>
            <SetupLists />
            <StepButtons back={() => go(4)} next={() => go(6)} />
          </>
        )}
        {step === 6 && <DataStep back={() => go(5)} next={() => go(7)} />}
        {step === 7 && <DoneStep org={org.data} back={() => go(6)} />}
      </div>
    </>
  )
}

function StepButtons({
  back,
  next,
  nextLabel = 'Next',
  busy,
}: {
  back?: () => void
  next: () => void
  nextLabel?: string
  busy?: boolean
}) {
  return (
    <div className="mt-6 flex flex-wrap items-center gap-3">
      {back && <BackButton onClick={back} />}
      <Button onClick={next} disabled={busy}>
        {nextLabel}
      </Button>
    </div>
  )
}

function BackButton({ onClick }: { onClick: () => void }) {
  return (
    <Button type="button" variant="outline" onClick={onClick}>
      Back
    </Button>
  )
}

function CompanyStep({ org, next }: { org: Organization; next: () => void }) {
  const [saved, setSaved] = useState(false)
  return (
    <>
      <p className="mb-4 text-sm text-muted-foreground">
        The name and logo show on every screen, the QR labels and the handover form. The company
        code starts every asset tag, so pick it with care: it can&apos;t change once the first asset
        is added.
      </p>
      <CompanyForm
        org={org}
        canEdit
        saved={saved}
        setSaved={setSaved}
        sections={['company']}
        wizard={{ submitLabel: 'Next', onSaved: next, suggestCode: org.company_code === 'ORG' }}
      />
    </>
  )
}

function RegionStep({
  org,
  back,
  next,
}: {
  org: Organization
  back: () => void
  next: () => void
}) {
  const [saved, setSaved] = useState(false)
  // Guessed from this computer only while the company still has the neutral starting values.
  const guesses = useMemo(
    () =>
      regionUntouched(org)
        ? guessRegion(
            Intl.DateTimeFormat().resolvedOptions().timeZone,
            navigator.language,
            timezoneOptions(),
          )
        : undefined,
    [org],
  )
  return (
    <>
      <p className="mb-4 text-sm text-muted-foreground">
        {guesses
          ? 'Filled in from this computer. Change anything that is not right.'
          : 'How money, dates and staff are shown.'}
      </p>
      <CompanyForm
        org={org}
        canEdit
        saved={saved}
        setSaved={setSaved}
        sections={['region']}
        wizard={{
          submitLabel: 'Next',
          onSaved: next,
          guesses,
          extraActions: <BackButton onClick={back} />,
        }}
      />
    </>
  )
}

function TemplateStep({
  back,
  next,
}: {
  back: () => void
  next: (template?: TemplateKey) => void
}) {
  const qc = useQueryClient()
  const [key, setKey] = useState<TemplateKey | null>(null)
  const apply = useMutation({
    mutationFn: async (k: TemplateKey) => {
      const { error } = await supabase.rpc('apply_template', { p_key: k })
      if (error) throw error
    },
    onSuccess: (_data, k) => {
      void qc.invalidateQueries({ queryKey: lookupKeys.all })
      next(k)
    },
  })
  return (
    <>
      <p className="mb-4 text-sm text-muted-foreground">
        Picks the kinds of equipment, departments and accessories to start from. You can untick what
        you don&apos;t have on the next screen, and add more any time in Settings.
      </p>
      <div className="grid gap-3 sm:grid-cols-2" role="radiogroup" aria-label="Kind of place">
        {TEMPLATES.map((t) => (
          <button
            key={t.key}
            type="button"
            role="radio"
            aria-checked={key === t.key}
            onClick={() => setKey(t.key)}
            className={cn(
              'flex flex-col items-start gap-1 rounded-lg border p-4 text-left transition-colors hover:bg-accent',
              key === t.key && 'border-primary ring-1 ring-primary',
            )}
          >
            <span className="flex w-full items-center justify-between font-medium">
              {t.title}
              {key === t.key && <Check className="size-4 text-primary" aria-hidden />}
            </span>
            <span className="text-sm text-muted-foreground">{t.examples}</span>
          </button>
        ))}
      </div>
      {apply.error && (
        <Alert variant="destructive" className="mt-4">
          <AlertDescription>{errorMessage(apply.error)}</AlertDescription>
        </Alert>
      )}
      <div className="mt-6 flex flex-wrap items-center gap-3">
        <BackButton onClick={back} />
        <Button disabled={!key || apply.isPending} onClick={() => key && apply.mutate(key)}>
          {apply.isPending ? 'Adding...' : 'Next'}
        </Button>
        <Button variant="ghost" onClick={() => next()}>
          Skip
        </Button>
      </div>
    </>
  )
}

/**
 * Which optional parts this company uses. Starts from the kind of place picked on the step
 * before, or from what is saved when the admin comes back to it.
 */
function FeaturesStep({
  org,
  template,
  back,
  next,
}: {
  org: Organization
  template: TemplateKey | null
  back: () => void
  next: () => void
}) {
  const qc = useQueryClient()
  const [value, setValue] = useState<Features>(() =>
    template ? TEMPLATE_FEATURES[template] : featuresOf(org),
  )
  const save = useMutation({
    mutationFn: async (f: Features) => {
      const { error } = await supabase
        .from('organizations')
        .update(toFeatureColumns(sandboxFeatures(f, org.is_sandbox)))
        .eq('id', org.id)
      if (error) throw error
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: orgKeys.all })
      next()
    },
  })
  return (
    <>
      <p className="mb-4 text-sm text-muted-foreground">
        Untick the parts you don&apos;t need; they disappear from every screen. You can turn any of
        them on later in Settings → Features.
      </p>
      <FeatureSwitches
        value={value}
        onChange={setValue}
        disabled={save.isPending}
        sandbox={org.is_sandbox}
      />
      {save.error && (
        <Alert variant="destructive" className="mt-4">
          <AlertDescription>{errorMessage(save.error)}</AlertDescription>
        </Alert>
      )}
      <StepButtons
        back={back}
        next={() => save.mutate(value)}
        nextLabel={save.isPending ? 'Saving...' : 'Next'}
        busy={save.isPending}
      />
    </>
  )
}

function DataStep({ back, next }: { back: () => void; next: () => void }) {
  return (
    <>
      <p className="mb-4 text-sm text-muted-foreground">
        If your equipment and staff are already in a spreadsheet, bring them in now instead of
        typing them again. You can also do this later, from Export to Excel.
      </p>
      <div className="grid gap-3">
        <Link
          to="/import?from=setup"
          className="rounded-lg border p-4 transition-colors hover:bg-accent"
        >
          <span className="block font-medium">Import a spreadsheet</span>
          <span className="text-sm text-muted-foreground">
            An Excel file (.xlsx) of your assets and people.
          </span>
        </Link>
        <div className="rounded-lg border p-4">
          <span className="block font-medium">No spreadsheet yet?</span>
          <span className="mb-3 block text-sm text-muted-foreground">
            Download a blank one with your own lists as dropdowns, fill it in, then import it.
          </span>
          <BlankWorkbookButton />
        </div>
        <button
          type="button"
          onClick={next}
          className="rounded-lg border p-4 text-left transition-colors hover:bg-accent"
        >
          <span className="block font-medium">Start empty</span>
          <span className="text-sm text-muted-foreground">
            Add assets and people in SAN as you go.
          </span>
        </button>
      </div>
      <div className="mt-6">
        <BackButton onClick={back} />
      </div>
    </>
  )
}

/** Reaching this step finishes setup, so the links on it don't lead back into the wizard. */
function DoneStep({ org, back }: { org: Organization; back: () => void }) {
  const qc = useQueryClient()
  const navigate = useNavigate()
  const started = useRef(false)
  const finish = useMutation({
    mutationFn: async () => {
      const { error } = await supabase
        .from('organizations')
        .update({ setup_completed_at: new Date().toISOString() })
        .eq('id', org.id)
      if (error) throw error
    },
    onSuccess: () => {
      sessionStorage.removeItem(setupLaterKey(org.id))
      void qc.invalidateQueries({ queryKey: orgKeys.all })
    },
  })
  const { mutate } = finish
  useEffect(() => {
    if (started.current || org.setup_completed_at) return
    started.current = true
    mutate()
  }, [mutate, org.setup_completed_at])
  return (
    <>
      <p className="mb-4 text-sm text-muted-foreground">SAN is ready. What usually comes next:</p>
      <ul className="grid gap-2 text-sm">
        <li>
          <Link to="/assets/new" className="text-primary hover:underline">
            Add assets
          </Link>{' '}
          (Duplicate on an asset&apos;s page saves typing for batches of the same model).
        </li>
        <li>
          <Link to="/people/new" className="text-primary hover:underline">
            Add people
          </Link>
          , then issue their equipment.
        </li>
        <li>
          <Link to="/print/labels" className="text-primary hover:underline">
            Print QR labels
          </Link>{' '}
          and stick them on, so staff can report a fault by scanning.
        </li>
        <li>
          Give managers and HR a viewer account: the user guide in the SAN repo (docs/USER_GUIDE.md)
          explains what they can do.
        </li>
      </ul>
      {finish.error && (
        <Alert variant="destructive" className="mt-4">
          <AlertDescription>{errorMessage(finish.error)}</AlertDescription>
        </Alert>
      )}
      <StepButtons
        back={back}
        next={() => (finish.isError ? finish.mutate() : void navigate('/'))}
        nextLabel={finish.isPending ? 'Saving...' : finish.isError ? 'Try again' : 'Go to Home'}
        busy={finish.isPending}
      />
    </>
  )
}
