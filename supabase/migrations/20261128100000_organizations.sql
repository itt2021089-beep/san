-- Company settings (docs/BUILD_PLAN.md, phase 1 step 3; decisions 3 to 9).
--
-- Everything that used to be Phoenix's (name, logo, tag code, currency, timezone, date format,
-- staff ID type, handover wording) becomes a column of the one row in `organizations`. Phase 1
-- has one company per database, so a unique index allows exactly one row; phase 2 drops it and
-- adds organization_id to the other tables.
--
-- This step only STORES the settings. Tags, the staff-ID check and org_today() follow them in
-- step 4; the screens in step 5.
--
-- Rules:
--   - RLS: admin and viewers read; only the admin updates. Nobody inserts or deletes through
--     the API (never-delete rule): the row is created here and lives forever.
--   - get_branding() is the one public window: name, short name, logo path and colour, for
--     the login page and the QR report page before anyone signs in.
--   - The logo lives in the small PUBLIC bucket `branding`: only the admin uploads, PNG, JPEG
--     or WebP (no SVG: it can carry script), at most 512 KB.

create table public.organizations (
  id                        smallint generated always as identity primary key,
  name                      text not null
                            check (name = btrim(name) and length(name) between 1 and 100),
  short_name                text not null
                            check (short_name = btrim(short_name) and length(short_name) between 1 and 30),
  -- The first part of every asset tag (ACM-LAP-001). Step 4 uses it and locks it after the
  -- first asset.
  company_code              text not null check (company_code ~ '^[A-Z]{2,5}$'),
  -- A path in the public bucket `branding`, e.g. logo/<uuid>.png. Null = SAN's own logo.
  logo_path                 text
                            check (logo_path ~ '^logo/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg|webp)$'),
  main_colour               text not null default '#2563eb'
                            check (main_colour ~ '^#[0-9a-f]{6}$'),
  -- ISO 4217. The shape is checked here; the app offers a pick-list of real codes.
  currency_code             text not null default 'USD' check (currency_code ~ '^[A-Z]{3}$'),
  -- An IANA name (Europe/London). Checked against pg_timezone_names by the trigger below.
  timezone                  text not null default 'UTC',
  date_format               text not null default 'DD/MM/YYYY'
                            check (date_format in ('DD/MM/YYYY', 'MM/DD/YYYY', 'YYYY-MM-DD')),
  staff_id_type             text not null default 'free_text'
                            check (staff_id_type in ('sri_lanka_nic', 'employee_number', 'passport', 'free_text')),
  -- Handover form wording. A null company line prints the company name in capitals.
  handover_title            text not null default 'IT Equipment Handover Form'
                            check (handover_title = btrim(handover_title) and length(handover_title) between 1 and 100),
  handover_company_line     text
                            check (handover_company_line = btrim(handover_company_line)
                                   and length(handover_company_line) between 1 and 150),
  handover_acknowledgement  text[] not null default array[
    'I have received the items listed above in the condition stated, and I have checked that they work.',
    'I will use them for company work only, keep them secure, and not lend them to anyone.',
    'I will not install unapproved software, remove asset labels, or open or modify the hardware.',
    'I will report any fault, damage, loss or theft to IT on the same day.',
    'I will return every item and accessory when I leave the company, change role, or when IT asks for it.'
  ]::text[]
                            check (cardinality(handover_acknowledgement) between 1 and 12),
  created_at                timestamptz not null default now(),
  updated_at                timestamptz
);

comment on table public.organizations is
  'The company''s settings. Exactly one row in phase 1 (organizations_one_row).';

-- One row only, for now. Phase 2 drops this index.
create unique index organizations_one_row on public.organizations ((true));

-- What a CHECK cannot do (it may not read another table): a real timezone, sentences that are
-- not blank, and a logo that was actually uploaded. Plain-word errors, no data in them.
-- security definer so it can look in storage.objects, which the admin cannot read directly.
create or replace function public.organizations_validate()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from pg_timezone_names where name = new.timezone) then
    raise exception 'That is not a known timezone.' using errcode = '22023';
  end if;

  if exists (select 1 from unnest(new.handover_acknowledgement) s
             where s is null or length(btrim(s)) = 0 or length(s) > 300) then
    raise exception 'Each handover sentence must have some words, and at most 300 characters.'
      using errcode = '22023';
  end if;

  -- A badly shaped path is left for organizations_logo_path_check to refuse.
  if new.logo_path ~ '^logo/[0-9a-f-]{36}\.(png|jpg|webp)$'
     and new.logo_path is distinct from (case when tg_op = 'UPDATE' then old.logo_path end)
     and not exists (select 1 from storage.objects
                     where bucket_id = 'branding' and name = new.logo_path) then
    raise exception 'Upload the logo first.' using errcode = '22023';
  end if;

  if tg_op = 'UPDATE' then
    new.created_at := old.created_at;
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create trigger organizations_validate before insert or update on public.organizations
  for each row execute function public.organizations_validate();

create trigger organizations_audit after insert or update or delete on public.organizations
  for each row execute function public.write_audit_log();

-- The one row: neutral values that any company replaces in Settings -> Company.
-- supabase/seed.sql sets the fictional example company's values for local work.
insert into public.organizations (name, short_name, company_code)
values ('My company', 'My company', 'ORG');

-- ===========================================================================
-- RLS: viewers and admin read, admin updates the settings columns only.
-- No insert or delete grant at all, so even the admin cannot add or remove the row.
-- ===========================================================================
revoke all on table public.organizations from anon, authenticated;
grant select on table public.organizations to authenticated;
grant update (name, short_name, company_code, logo_path, main_colour, currency_code, timezone,
              date_format, staff_id_type, handover_title, handover_company_line,
              handover_acknowledgement)
  on table public.organizations to authenticated;
alter table public.organizations enable row level security;
create policy organizations_read on public.organizations for select to authenticated
  using (public.is_viewer_or_admin());
create policy organizations_admin_update on public.organizations for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

revoke all on function public.organizations_validate() from public, anon, authenticated;

-- ===========================================================================
-- get_branding: the fourth public function, next to get_public_asset, submit_fault_report and
-- ping. The login page and the QR report page call it before anyone signs in. It returns only
-- the four things a stranger may see, and takes no input.
-- ===========================================================================
create or replace function public.get_branding()
returns table (name text, short_name text, logo_path text, main_colour text)
language sql
stable
security definer
set search_path = public
as $$
  select o.name, o.short_name, o.logo_path, o.main_colour
  from public.organizations o
  order by o.id
  limit 1
$$;

comment on function public.get_branding() is
  'Public: the company name, short name, logo path (in bucket branding) and main colour.';

revoke all on function public.get_branding() from public;
grant execute on function public.get_branding() to anon, authenticated;

-- ===========================================================================
-- Storage: the public bucket `branding`, for the logo
--
-- Public, because the logo shows before sign-in; a logo is not private. Only the admin uploads,
-- into logo/ under a random name (so nothing is ever overwritten). No update or delete policy:
-- an old logo simply stops being used. Nobody can list the bucket through the API.
-- ===========================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('branding', 'branding', true, 512 * 1024, array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create policy branding_bucket_admin_insert on storage.objects for insert to authenticated
  with check (
    bucket_id = 'branding'
    and public.is_admin()
    and name ~ '^logo/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg|webp)$'
  );
