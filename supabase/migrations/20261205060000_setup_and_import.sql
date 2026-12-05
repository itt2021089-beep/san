-- Phase 3 step 1: what the setup wizard and the column-matching import need
-- (docs/BUILD_PLAN.md, phase 3 decisions 1, 10 and 12).
--
--   - organizations.setup_completed_at: while it is null, the admin is taken through the setup
--     wizard. Every company that already has an asset or a person is marked done now, so an
--     existing copy never sees the wizard.
--   - assets.old_tag: the tag an asset had in the company's old spreadsheet, kept when SAN gives
--     it a new tag on import. Searchable, never unique (old sheets repeat tags).
--   - import_mappings: the column and value choices of an import, remembered per company so the
--     next file with the same headers is matched by itself. Holds no row data.

-- ---------------------------------------------------------------------------
-- organizations.setup_completed_at
-- ---------------------------------------------------------------------------
alter table public.organizations add column setup_completed_at timestamptz;

comment on column public.organizations.setup_completed_at is
  'When the admin finished (or skipped) the setup wizard. Null = show the wizard to the admin.';

update public.organizations o
set setup_completed_at = now()
where exists (select 1 from public.assets a where a.organization_id = o.id)
   or exists (select 1 from public.employees e where e.organization_id = o.id);

grant update (setup_completed_at) on table public.organizations to authenticated;

-- ---------------------------------------------------------------------------
-- assets.old_tag
-- ---------------------------------------------------------------------------
alter table public.assets add column old_tag text
  check (old_tag is null or (old_tag = btrim(old_tag) and length(old_tag) between 1 and 40));

comment on column public.assets.old_tag is
  'The tag on the old spreadsheet or sticker, when the import gave the asset a new SAN tag.';

create index assets_old_tag on public.assets (organization_id, upper(old_tag))
  where old_tag is not null;

-- ---------------------------------------------------------------------------
-- import_mappings
-- ---------------------------------------------------------------------------
create table public.import_mappings (
  id                bigint generated always as identity primary key,
  organization_id   integer not null default public._default_org_id()
                    references public.organizations (id),
  name              text not null check (name = btrim(name) and length(name) between 1 and 60),
  -- The sheet's headers, tidied and joined, so the same layout is recognised next time.
  header_signature  text not null check (length(header_signature) between 1 and 4000),
  -- { "sheet": ..., "columns": {field: header}, "values": {field: {sheet value: code}},
  --   "ignore": [header, ...] }. Choices only, never row data.
  mapping           jsonb not null check (jsonb_typeof(mapping) = 'object'
                                          and length(mapping::text) <= 20000),
  created_at        timestamptz not null default now(),
  created_by        uuid default auth.uid(),
  updated_at        timestamptz,
  unique (organization_id, name),
  unique (organization_id, id)
);

comment on table public.import_mappings is
  'Remembered column and value matchings for the Excel import, per company. No row data.';

create index import_mappings_signature on public.import_mappings (organization_id, header_signature);

create trigger import_mappings_organization_fixed before update of organization_id
  on public.import_mappings for each row execute function public._organization_fixed();
create trigger import_mappings_updated_at before update on public.import_mappings
  for each row execute function public.set_updated_at();

alter table public.import_mappings enable row level security;

revoke all on table public.import_mappings from anon, authenticated;
grant select, insert on table public.import_mappings to authenticated;
grant update (name, header_signature, mapping) on table public.import_mappings to authenticated;

-- Only the company's admin: a viewer imports nothing, so has no use for them. No delete: an
-- old matching is simply replaced by saving under the same name.
create policy import_mappings_admin_read on public.import_mappings for select to authenticated
  using (organization_id = public.current_org_id() and public.is_admin());
create policy import_mappings_admin_insert on public.import_mappings for insert to authenticated
  with check (organization_id = public.current_org_id() and public.is_admin());
create policy import_mappings_admin_update on public.import_mappings for update to authenticated
  using (organization_id = public.current_org_id() and public.is_admin())
  with check (organization_id = public.current_org_id() and public.is_admin());
