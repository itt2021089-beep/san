-- Phase 2 step 7: files per company (docs/BUILD_PLAN.md, phase 2 decision 9).
--
-- Bucket `photos` (private):
--   - new files go under the company's folder: <organization_id>/assets/<asset_id>/...,
--     and the same for changes/, faults/, handover/ and service/;
--   - reading a file is allowed when a photos row OF YOUR COMPANY points at it, not by its path.
--     Files uploaded before phase 2 (assets/<id>/..., no company folder) keep working, and
--     nothing has to be moved;
--   - QR report uploads from a logged-out phone stay reports/<uuid>.jpg (the phone doesn't know
--     the company); submit_fault_report attaches the photo row to the asset's company, so from
--     then on only that company can read it. Until then nobody can.
-- Bucket `branding` (public, for logos shown before sign-in): the admin uploads only into
-- <organization_id>/logo/<uuid>.png|jpg|webp, and a company's logo_path may only name a file
-- in its own folder (or the old logo/ path it already had).

-- ---------------------------------------------------------------------------
-- photos
-- ---------------------------------------------------------------------------

-- The path may start with the row's own company folder (new files) or not (files from before
-- phase 2, and QR report photos in reports/).
alter table public.photos drop constraint photos_path_matches;
alter table public.photos add constraint photos_path_matches check (
  storage_path ~ ('^(' || organization_id || '/)?' || case entity_type
                           when 'asset'         then 'assets/[^/]+'
                           when 'change_log'    then 'changes/[^/]+'
                           when 'fault'         then '(faults/[^/]+|reports)'
                           when 'handover_form' then 'handover/[^/]+'
                           when 'service_job'   then 'service/[^/]+'
                         end || '/.+')
  -- No empty, "." or ".." parts, and it names a file rather than a folder.
  and storage_path !~ '(^|/)\.{0,2}(/|$)');

-- A photo row the app adds names a file in the admin's own company folder. (A QR report's row
-- is added by submit_fault_report, which checks its own path.)
alter policy photos_admin_insert on public.photos
  with check (organization_id = public.current_org_id()
              and public.is_admin()
              and split_part(storage_path, '/', 1) = public.current_org_id()::text);

drop policy photos_bucket_read on storage.objects;
create policy photos_bucket_read on storage.objects for select to authenticated
  using (
    bucket_id = 'photos'
    and exists (select 1 from public.photos p
                where p.storage_path = name and p.organization_id = public.current_org_id())
  );

drop policy photos_bucket_admin_insert on storage.objects;
create policy photos_bucket_admin_insert on storage.objects for insert to authenticated
  with check (
    bucket_id = 'photos'
    and public.is_admin()
    and (storage.foldername(name))[1] = public.current_org_id()::text
    and (storage.foldername(name))[2] in ('assets', 'changes', 'faults', 'handover', 'service')
  );

-- ---------------------------------------------------------------------------
-- branding
-- ---------------------------------------------------------------------------
alter table public.organizations drop constraint organizations_logo_path_check;
alter table public.organizations add constraint organizations_logo_path_check check (
  logo_path ~ '^([0-9]+/)?logo/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg|webp)$');

drop policy branding_bucket_admin_insert on storage.objects;
create policy branding_bucket_admin_insert on storage.objects for insert to authenticated
  with check (
    bucket_id = 'branding'
    and public.is_admin()
    and name ~ ('^' || public.current_org_id()::text
                || '/logo/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg|webp)$')
  );

-- A new logo must be uploaded already, and into this company's own folder.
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
  if new.logo_path ~ '^[0-9]+/logo/[0-9a-f-]{36}\.(png|jpg|webp)$'
     and new.logo_path is distinct from (case when tg_op = 'UPDATE' then old.logo_path end) then
    if new.logo_path not like new.id || '/logo/%'
       or not exists (select 1 from storage.objects
                      where bucket_id = 'branding' and name = new.logo_path) then
      raise exception 'Upload the logo first.' using errcode = '22023';
    end if;
  end if;

  if tg_op = 'UPDATE' then
    new.created_at := old.created_at;
    new.updated_at := now();
  end if;
  return new;
end;
$$;
