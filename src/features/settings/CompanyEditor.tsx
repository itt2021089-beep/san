import { zodResolver } from '@hookform/resolvers/zod'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useMemo, useState } from 'react'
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

import {
  checkLogoFile,
  companySchema,
  type CompanyOutput,
  type CompanyValues,
  currencyLabel,
  currencyOptions,
  DEFAULT_ACKNOWLEDGEMENT,
  LOGO_MAX_BYTES,
  LOGO_MAX_SIDE_PX,
  logoPath,
  timezoneOptions,
  toCompanyForm,
  toCompanyUpdate,
} from './companyForm'

const organizationKeys = { all: ['organization'] as const }

function useOrganization() {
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
function useCompanyCodeLocked() {
  return useQuery({
    queryKey: [...organizationKeys.all, 'code-locked'],
    queryFn: async () => {
      const { data, error } = await supabase.rpc('company_code_locked')
      if (error) throw error
      return data
    },
  })
}

function useSaveOrganization() {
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

function CompanyForm({
  org,
  canEdit,
  saved,
  setSaved,
}: {
  org: Organization
  canEdit: boolean
  saved: boolean
  setSaved: (saved: boolean) => void
}) {
  const save = useSaveOrganization()
  const codeLocked = useCompanyCodeLocked().data === true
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
        save.mutate({ id: org.id, values }, { onSuccess: () => setSaved(true) }),
      )}
    >
      <fieldset disabled={!canEdit} className="grid gap-6">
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
            <Input id="org-short" {...register('short_name')} />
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
              {...register('company_code')}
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
            hint="PNG, JPEG or WebP. It is shrunk to 512 px and shows on the sign-in and QR report pages too."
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
              {canEdit && (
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
                  {uploading && <span className="text-sm text-muted-foreground">Uploading...</span>}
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
      </fieldset>

      {save.error && (
        <Alert variant="destructive" className="mt-4">
          <AlertDescription>{errorMessage(save.error)}</AlertDescription>
        </Alert>
      )}
      {canEdit && (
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
