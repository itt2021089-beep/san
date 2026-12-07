import { zodResolver } from '@hookform/resolvers/zod'
import { type ReactNode, useEffect, useMemo, useState } from 'react'
import { useForm, useWatch } from 'react-hook-form'

import { Field } from '@/components/Field'
import { QueryState } from '@/components/QueryState'
import { Alert, AlertDescription } from '@/components/ui/alert'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { NativeSelect } from '@/components/ui/native-select'
import { Textarea } from '@/components/ui/textarea'
import { DATE_FORMAT_LABELS, STAFF_ID_TYPE_LABELS } from '@/lib/constants'
import type { Organization } from '@/lib/db'
import { errorMessage } from '@/lib/errors'
import { supabase } from '@/lib/supabase'
import { useFeatures } from '@/features/org/useOrg'
import { suggestCompanyCode, suggestShortName } from '@/features/setup/guess'

import {
  checkLogoFile,
  companySchema,
  type CompanyOutput,
  type CompanyValues,
  currencyLabel,
  currencyOptions,
  DEFAULT_ACKNOWLEDGEMENT,
  DEFAULT_CLEARANCE_ACKNOWLEDGEMENT,
  LOGO_MAX_BYTES,
  LOGO_MAX_SIDE_PX,
  logoPath,
  timezoneOptions,
  toCompanyForm,
} from './companyForm'
import { useCompanyCodeLocked, useOrganization, useSaveOrganization } from './useOrganization'

/** Shrinks the picture to at most 512 px a side, keeping its type (PNG keeps transparency). */
async function compressLogo(file: File): Promise<Blob> {
  const problem = checkLogoFile(file)
  if (problem) throw new Error(problem)
  const { default: imageCompression } = await import('browser-image-compression')
  const out = await imageCompression(file, {
    maxSizeMB: 0.3,
    maxWidthOrHeight: LOGO_MAX_SIDE_PX,
    useWebWorker: false,
    fileType: file.type,
  })
  if (out.size > LOGO_MAX_BYTES)
    throw new Error('That picture is still over 512 KB after shrinking it.')
  return out
}

/** Uploads under a new random name and returns its path. Old logos are never overwritten. */
async function uploadLogo(orgId: number, file: File): Promise<string> {
  const blob = await compressLogo(file)
  const path = logoPath(orgId, file.type)
  const { error } = await supabase.storage
    .from('branding')
    .upload(path, blob, { contentType: file.type, upsert: false })
  if (error) throw error
  return path
}

const logoUrl = (path: string) =>
  supabase.storage.from('branding').getPublicUrl(path).data.publicUrl

/** Settings -> Company: the one company's name, logo, tags, money, dates, staff IDs and handover wording. */
export function CompanyEditor({ canEdit }: { canEdit: boolean }) {
  const org = useOrganization()
  const [saved, setSaved] = useState(false)
  if (!org.data) return <QueryState isLoading={org.isLoading} error={org.error} />
  // Keyed on what is stored, so a save refreshes the form.
  return (
    <CompanyForm
      key={org.data.updated_at ?? 'new'}
      org={org.data}
      canEdit={canEdit}
      saved={saved}
      setSaved={setSaved}
    />
  )
}

export type CompanySection = 'company' | 'region' | 'handover'

/**
 * The company form. Settings shows every section; the setup wizard shows one or two at a time
 * (`sections`), always saves on its button (`wizard`), may start from guessed values
 * (`guesses`, applied as edits so they are saved) and suggests the company code from the name
 * until the admin types one (`suggestCode`).
 */
export function CompanyForm({
  org,
  canEdit,
  saved,
  setSaved,
  sections = ['company', 'region', 'handover'],
  wizard,
}: {
  org: Organization
  canEdit: boolean
  saved: boolean
  setSaved: (saved: boolean) => void
  sections?: CompanySection[]
  wizard?: {
    submitLabel: string
    onSaved: () => void
    guesses?: Partial<CompanyValues>
    suggestCode?: boolean
    extraActions?: ReactNode
  }
}) {
  const save = useSaveOrganization()
  const codeLocked = useCompanyCodeLocked().data === true
  const features = useFeatures()
  const timezones = useMemo(() => timezoneOptions(), [])
  const schema = useMemo(() => companySchema(timezones), [timezones])
  const currencies = currencyOptions(org.currency_code)
  const [logoError, setLogoError] = useState<string | null>(null)
  const [uploading, setUploading] = useState(false)

  const {
    register,
    handleSubmit,
    setValue,
    control,
    formState: { errors, isDirty },
  } = useForm<CompanyValues, unknown, CompanyOutput>({
    resolver: zodResolver(schema),
    defaultValues: toCompanyForm(org),
  })
  const [logo, name, colour] = useWatch({ control, name: ['logo_path', 'name', 'main_colour'] })

  // Guessed values count as edits, so the wizard saves them.
  const guesses = wizard?.guesses
  useEffect(() => {
    for (const [k, v] of Object.entries(guesses ?? {})) {
      setValue(k as keyof CompanyValues, v as never, { shouldDirty: true })
    }
  }, [guesses, setValue])

  // The code follows the name until the admin types a code themselves.
  const [codeTyped, setCodeTyped] = useState(false)
  const suggestCode = wizard?.suggestCode === true && !codeLocked
  useEffect(() => {
    if (!suggestCode || codeTyped) return
    const code = suggestCompanyCode(name ?? '')
    if (code) setValue('company_code', code, { shouldDirty: true, shouldValidate: false })
  }, [name, suggestCode, codeTyped, setValue])
  // The short name follows the name the same way.
  const [shortTyped, setShortTyped] = useState(false)
  useEffect(() => {
    if (!suggestCode || shortTyped) return
    const short = suggestShortName(name ?? '')
    if (short) setValue('short_name', short, { shouldDirty: true, shouldValidate: false })
  }, [name, suggestCode, shortTyped, setValue])
  const show = (s: CompanySection) => sections.includes(s)

  async function onLogoChosen(file: File | undefined) {
    if (!file) return
    setLogoError(null)
    setUploading(true)
    try {
      const path = await uploadLogo(org.id, file)
      setValue('logo_path', path, { shouldDirty: true })
      setSaved(false)
    } catch (e) {
      setLogoError(errorMessage(e))
    } finally {
      setUploading(false)
    }
  }

  return (
    <form
      noValidate
      onChange={() => setSaved(false)}
      onSubmit={handleSubmit((values) =>
        save.mutate(
          { id: org.id, values },
          {
            onSuccess: () => {
              setSaved(true)
              wizard?.onSaved()
            },
          },
        ),
      )}
    >
      <fieldset disabled={!canEdit} className="grid gap-6">
        {show('company') && (
          <section className="grid gap-4 sm:grid-cols-2">
            <h2 className="font-medium sm:col-span-2">Company</h2>
            <Field label="Company name" htmlFor="org-name" error={errors.name?.message}>
              <Input id="org-name" autoComplete="organization" {...register('name')} />
            </Field>
            <Field
              label="Short name"
              htmlFor="org-short"
              error={errors.short_name?.message}
              hint="On QR labels and narrow screens."
            >
              <Input
                id="org-short"
                {...register('short_name', { onChange: () => setShortTyped(true) })}
              />
            </Field>
            <Field
              label="Company code"
              htmlFor="org-code"
              error={errors.company_code?.message}
              hint={
                codeLocked
                  ? 'Locked: assets already have tags that start with it, and those tags are printed on labels.'
                  : '2 to 5 letters. Starts every asset tag, like ACM-LAP-001. Set it before adding assets: it locks once the first asset is added.'
              }
            >
              <Input
                id="org-code"
                readOnly={codeLocked}
                aria-readonly={codeLocked}
                className="max-w-28 font-mono uppercase read-only:bg-muted read-only:text-muted-foreground"
                maxLength={5}
                autoCapitalize="characters"
                {...register('company_code', {
                  onChange: () => setCodeTyped(true),
                })}
              />
            </Field>
            <Field label="Main colour" htmlFor="org-colour" error={errors.main_colour?.message}>
              <div className="flex items-center gap-2">
                <input
                  id="org-colour"
                  type="color"
                  className="h-9 w-14 cursor-pointer rounded-md border bg-transparent p-1 disabled:cursor-not-allowed"
                  // Controlled: a registered colour input can come up black instead of the stored
                  // colour, and saving would then store black.
                  value={colour}
                  onChange={(e) =>
                    setValue('main_colour', e.target.value, {
                      shouldDirty: true,
                      shouldValidate: true,
                    })
                  }
                />
                <span className="font-mono text-sm text-muted-foreground">{colour}</span>
              </div>
            </Field>
            <Field
              label="Logo"
              htmlFor="org-logo"
              error={logoError ?? undefined}
              hint={
                org.is_sandbox
                  ? 'Logos are off in the demo.'
                  : 'PNG, JPEG or WebP. It is shrunk to 512 px and shows on the sign-in and QR report pages too.'
              }
              className="sm:col-span-2"
            >
              <div className="flex flex-wrap items-center gap-3">
                {logo ? (
                  <img
                    src={logoUrl(logo)}
                    alt={`${name} logo`}
                    className="size-16 rounded-md border object-contain"
                  />
                ) : (
                  <span className="text-sm text-muted-foreground">
                    No logo: SAN&apos;s own shows.
                  </span>
                )}
                {canEdit && !org.is_sandbox && (
                  <>
                    <Input
                      id="org-logo"
                      type="file"
                      accept="image/png,image/jpeg,image/webp"
                      className="max-w-64"
                      disabled={uploading}
                      onChange={(e) => {
                        void onLogoChosen(e.target.files?.[0])
                        e.target.value = ''
                      }}
                    />
                    {uploading && (
                      <span className="text-sm text-muted-foreground">Uploading...</span>
                    )}
                    {logo && (
                      <Button
                        type="button"
                        variant="outline"
                        size="sm"
                        onClick={() => {
                          setValue('logo_path', null, { shouldDirty: true })
                          setSaved(false)
                        }}
                      >
                        Remove logo
                      </Button>
                    )}
                  </>
                )}
              </div>
            </Field>
          </section>
        )}

        {show('region') && (
          <section className="grid gap-4 sm:grid-cols-2">
            <h2 className="font-medium sm:col-span-2">Money, dates and staff IDs</h2>
            <Field label="Currency" htmlFor="org-currency" error={errors.currency_code?.message}>
              <NativeSelect id="org-currency" {...register('currency_code')}>
                {currencies.map((c) => (
                  <option key={c} value={c}>
                    {currencyLabel(c)}
                  </option>
                ))}
              </NativeSelect>
            </Field>
            <Field
              label="Timezone"
              htmlFor="org-timezone"
              error={errors.timezone?.message}
              hint="Start typing a city, like London or Colombo. Decides what 'today' is."
            >
              <Input
                id="org-timezone"
                list="org-timezones"
                autoComplete="off"
                spellCheck={false}
                {...register('timezone')}
              />
              <datalist id="org-timezones">
                {timezones.map((z) => (
                  <option key={z} value={z} />
                ))}
              </datalist>
            </Field>
            <Field label="Date format" htmlFor="org-date" error={errors.date_format?.message}>
              <NativeSelect id="org-date" {...register('date_format')}>
                {Object.entries(DATE_FORMAT_LABELS).map(([value, label]) => (
                  <option key={value} value={value}>
                    {label}
                  </option>
                ))}
              </NativeSelect>
            </Field>
            <Field
              label="Staff are identified by"
              htmlFor="org-staff-id"
              error={errors.staff_id_type?.message}
            >
              <NativeSelect id="org-staff-id" {...register('staff_id_type')}>
                {Object.entries(STAFF_ID_TYPE_LABELS).map(([value, label]) => (
                  <option key={value} value={value}>
                    {label}
                  </option>
                ))}
              </NativeSelect>
            </Field>
          </section>
        )}

        {show('handover') && features.handover && (
          <section className="grid gap-4 sm:grid-cols-2">
            <h2 className="font-medium sm:col-span-2">Handover form</h2>
            <Field label="Form title" htmlFor="org-ho-title" error={errors.handover_title?.message}>
              <Input id="org-ho-title" {...register('handover_title')} />
            </Field>
            <Field
              label="Company line"
              htmlFor="org-ho-line"
              error={errors.handover_company_line?.message}
              hint="Leave empty to print the company name in capitals."
            >
              <Input
                id="org-ho-line"
                placeholder={name?.toUpperCase()}
                {...register('handover_company_line')}
              />
            </Field>
            <Field
              label="Employee acknowledgement"
              htmlFor="org-ho-ack"
              error={errors.handover_acknowledgement?.message}
              hint="One sentence per line. Each is printed as a bullet the employee signs under."
              className="sm:col-span-2"
            >
              <Textarea id="org-ho-ack" rows={7} {...register('handover_acknowledgement')} />
              {canEdit && (
                <div>
                  <Button
                    type="button"
                    variant="outline"
                    size="sm"
                    onClick={() => {
                      setValue('handover_acknowledgement', DEFAULT_ACKNOWLEDGEMENT.join('\n'), {
                        shouldDirty: true,
                      })
                      setSaved(false)
                    }}
                  >
                    Use the standard wording
                  </Button>
                </div>
              )}
            </Field>
          </section>
        )}

        {show('handover') && (
          <section className="grid gap-4 sm:grid-cols-2">
            <h2 className="font-medium sm:col-span-2">Leaver clearance sheet</h2>
            <Field
              label="Sheet title"
              htmlFor="org-cl-title"
              error={errors.clearance_title?.message}
              className="sm:col-span-2"
            >
              <Input id="org-cl-title" {...register('clearance_title')} />
            </Field>
            <Field
              label="Instructions"
              htmlFor="org-cl-ack"
              error={errors.clearance_acknowledgement?.message}
              hint="One sentence per line, printed under the list of items."
              className="sm:col-span-2"
            >
              <Textarea id="org-cl-ack" rows={3} {...register('clearance_acknowledgement')} />
              {canEdit && (
                <div>
                  <Button
                    type="button"
                    variant="outline"
                    size="sm"
                    onClick={() => {
                      setValue(
                        'clearance_acknowledgement',
                        DEFAULT_CLEARANCE_ACKNOWLEDGEMENT.join('\n'),
                        { shouldDirty: true },
                      )
                      setSaved(false)
                    }}
                  >
                    Use the standard wording
                  </Button>
                </div>
              )}
            </Field>
          </section>
        )}

        {show('handover') && features.qr_reports && (
          <section className="grid gap-4 sm:grid-cols-2">
            <h2 className="font-medium sm:col-span-2">QR labels and fault reports</h2>
            <Field
              label="Line under the QR code"
              htmlFor="org-label-line"
              error={errors.label_line?.message}
              hint="Printed on every label. At most 40 characters."
            >
              <Input id="org-label-line" maxLength={40} {...register('label_line')} />
            </Field>
            <Field
              label="After a report is sent"
              htmlFor="org-report-thanks"
              error={errors.report_thanks?.message}
              hint="What staff see once their report is in."
            >
              <Input id="org-report-thanks" {...register('report_thanks')} />
            </Field>
          </section>
        )}
      </fieldset>

      {save.error && (
        <Alert variant="destructive" className="mt-4">
          <AlertDescription>{errorMessage(save.error)}</AlertDescription>
        </Alert>
      )}
      {wizard && (
        <div className="mt-6 flex flex-wrap items-center gap-3">
          {wizard.extraActions}
          <Button type="submit" disabled={save.isPending || uploading}>
            {save.isPending ? 'Saving...' : wizard.submitLabel}
          </Button>
        </div>
      )}
      {canEdit && !wizard && (
        <div className="mt-6 flex items-center gap-3">
          <Button type="submit" disabled={!isDirty || save.isPending || uploading}>
            {save.isPending ? 'Saving...' : 'Save'}
          </Button>
          {saved && (
            <span role="status" className="text-sm text-muted-foreground">
              Saved.
            </span>
          )}
        </div>
      )}
    </form>
  )
}
