-- Phase 2 step 3: organization_id on every table (docs/BUILD_PLAN.md, phase 2 decisions 3, 4, 7).
--
--   - Every company table, child tables included, gets organization_id, filled with the one
--     existing company's id. New rows get it by default (_default_org_id(): the caller's
--     company); nobody types it.
--   - A row never moves to another company (trigger <table>_organization_fixed).
--   - Links can't cross companies: every foreign key between company tables becomes a
--     two-column key (organization_id, x_id) -> (organization_id, id). The database then refuses
--     an asset of company A in a category of company B, or A's laptop issued to B's person,
--     even from inside a security definer function.
--   - Names and numbers are unique per company, not across the database: department,
--     category, tag prefix, vendor, stock item and its code, accessory type, staff ID, serial
--     number, and the CHG / FLT / HO / SRV numbers. Two companies can both have "Sales", LAP
--     and FLT-0001. Asset tags stay unique across the database (company codes are, step 2),
--     and so do photo paths.
--
-- RLS follows in the next migration; until then the policies are the phase 1 ones.

do $$
declare
  org integer := (select min(id) from public.organizations);
  t   text;
begin
  if org is null then
    raise exception 'No company row: 20261128100000_organizations.sql makes one';
  end if;

  foreach t in array array[
    'departments', 'categories', 'vendors', 'stock_items', 'accessory_types', 'employees',
    'assets', 'asset_accessories', 'handover_forms', 'change_log', 'stock_movements',
    'service_jobs', 'service_lines', 'fault_log', 'photos', 'audit_log']
  loop
    -- A constant default fills the existing rows without rewriting them or firing any trigger
    -- (no updated_at, audit or append-only trigger runs). Then the real default takes over.
    execute format('alter table public.%I add column organization_id integer not null default %s', t, org);
    execute format('alter table public.%I alter column organization_id set default public._default_org_id()', t);
    execute format('alter table public.%I add constraint %I foreign key (organization_id) '
                   'references public.organizations (id)', t, t || '_organization_id_fkey');
    execute format('comment on column public.%I.organization_id is %L', t,
                   'The company this row belongs to. Set by default; never changes.');
  end loop;
end;
$$;

-- A row never moves to another company.
create or replace function public._organization_fixed()
returns trigger
language plpgsql
as $$
begin
  if new.organization_id is distinct from old.organization_id then
    raise exception 'A row never moves to another company' using errcode = '42501';
  end if;
  return new;
end;
$$;

do $$
declare
  t text;
begin
  foreach t in array array[
    'departments', 'categories', 'vendors', 'stock_items', 'accessory_types', 'employees',
    'assets', 'asset_accessories', 'handover_forms', 'change_log', 'service_jobs',
    'service_lines', 'fault_log', 'photos']
  loop
    execute format('create trigger %I before update of organization_id on public.%I '
                   'for each row execute function public._organization_fixed()',
                   t || '_organization_fixed', t);
  end loop;
end;
$$;
-- (stock_movements and audit_log are never updated at all.)

-- ---------------------------------------------------------------------------
-- Two-column keys. Each table that others point at gets unique (organization_id, id), and
-- each single-column foreign key between company tables is replaced by a two-column one with
-- the same name and the same on delete rule.
-- ---------------------------------------------------------------------------
do $$
declare
  t text;
  r record;
  company_tables regclass[] := array[
    'public.departments', 'public.categories', 'public.vendors', 'public.stock_items',
    'public.accessory_types', 'public.employees', 'public.assets', 'public.asset_accessories',
    'public.handover_forms', 'public.change_log', 'public.stock_movements',
    'public.service_jobs', 'public.service_lines', 'public.fault_log', 'public.photos',
    'public.audit_log', 'public.profiles']::regclass[];
begin
  foreach t in array array[
    'departments', 'categories', 'vendors', 'stock_items', 'accessory_types', 'employees',
    'assets', 'handover_forms', 'change_log', 'service_jobs', 'service_lines']
  loop
    execute format('alter table public.%I add constraint %I unique (organization_id, id)',
                   t, t || '_organization_id_id_key');
  end loop;

  for r in
    select c.conname, c.conrelid::regclass as tbl, c.confrelid::regclass as ref,
           a.attname as col, c.confdeltype
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    where c.contype = 'f'
      and cardinality(c.conkey) = 1
      and c.conrelid = any (company_tables)
      and c.confrelid = any (company_tables)
    order by 2, 1
  loop
    execute format('alter table %s drop constraint %I', r.tbl, r.conname);
    execute format('alter table %s add constraint %I foreign key (organization_id, %I) '
                   'references %s (organization_id, id)%s',
                   r.tbl, r.conname, r.col, r.ref,
                   case r.confdeltype when 'c' then ' on delete cascade' else '' end);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------
-- Unique per company (decisions 6 and 7). Every single-column unique constraint on a company
-- table becomes (organization_id, column), except the asset tag and the photo path, which
-- stay unique across the database.
-- ---------------------------------------------------------------------------
do $$
declare
  r record;
begin
  for r in
    select c.conname, c.conrelid::regclass as tbl, a.attname as col
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    where c.contype = 'u'
      and cardinality(c.conkey) = 1
      and c.conrelid = any (array[
        'public.departments', 'public.categories', 'public.vendors', 'public.stock_items',
        'public.accessory_types', 'public.employees', 'public.handover_forms',
        'public.change_log', 'public.service_jobs', 'public.fault_log']::regclass[])
    order by 2, 1
  loop
    execute format('alter table %s drop constraint %I', r.tbl, r.conname);
    execute format('alter table %s add constraint %I unique (organization_id, %I)',
                   r.tbl, replace(r.tbl::text, 'public.', '') || '_organization_id_' || r.col || '_key',
                   r.col);
  end loop;
end;
$$;

-- Serial numbers: unique per company, ignoring case.
drop index public.assets_serial_ci;
create unique index assets_serial_ci on public.assets (organization_id, upper(serial_number))
  where serial_number is not null;

-- Child tables with no index that starts with organization_id.
create index asset_accessories_organization on public.asset_accessories (organization_id);
create index stock_movements_organization on public.stock_movements (organization_id);
create index photos_organization on public.photos (organization_id);
create index audit_log_organization on public.audit_log (organization_id, id desc);
