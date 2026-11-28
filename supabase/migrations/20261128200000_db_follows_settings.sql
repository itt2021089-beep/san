-- The database follows the company settings (docs/BUILD_PLAN.md, phase 1 step 4; decisions 4–6).
--
--   1. Tags: next_asset_tag builds <company code>-<prefix>-<NNN> from the organizations row, and
--      the company code is locked once any asset exists (tags are printed on labels).
--   2. Staff ID: employees.nid becomes staff_id. A trigger checks and tidies it by the company's
--      ID type instead of the fixed NIC check, and the ID type can't change to one the existing
--      IDs don't fit.
--   3. Timezone: org_today() is "today" in the company's timezone. It replaces every
--      Asia/Colombo date in the column defaults, the views and the functions.
--
-- Error messages never contain the staff ID itself (privacy rules in CLAUDE.md).

-- ===========================================================================
-- 3a. org_timezone() and org_today()
--
-- security definer so a column default works for whoever inserts (the logged-out QR report
-- runs inside submit_fault_report, which is definer too). They return only a timezone name and
-- a date. The organizations row always exists (never deleted), so the 'UTC' fallback matches
-- that column's own default and is only there for safety.
-- p_at exists so tests can ask about a fixed moment (near midnight).
-- ===========================================================================
create or replace function public.org_timezone()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select o.timezone from public.organizations o order by o.id limit 1), 'UTC')
$$;

create or replace function public.org_today(p_at timestamptz default now())
returns date
language sql
stable
security definer
set search_path = public
as $$
  select (p_at at time zone public.org_timezone())::date
$$;

comment on function public.org_today(timestamptz) is
  'Today''s date (or the date at p_at) in the company''s timezone (organizations.timezone).';

revoke all on function public.org_timezone() from public, anon;
revoke all on function public.org_today(timestamptz) from public, anon;
grant execute on function public.org_timezone() to authenticated;
grant execute on function public.org_today(timestamptz) to authenticated;

-- The five business-date defaults.
alter table public.handover_forms  alter column form_date     set default public.org_today();
alter table public.change_log      alter column change_date   set default public.org_today();
alter table public.stock_movements alter column movement_date set default public.org_today();
alter table public.service_jobs    alter column service_date  set default public.org_today();
alter table public.fault_log       alter column date_reported set default public.org_today();

-- ===========================================================================
-- 2. Staff ID
-- ===========================================================================
alter table public.employees rename column nid to staff_id;
alter table public.employees drop constraint employees_nid_check;
alter table public.employees rename constraint employees_nid_key to employees_staff_id_key;

comment on column public.employees.staff_id is
  'The person''s ID, of the company''s staff_id_type. Admin and viewers only; never in URLs, QR codes, logs or the public page.';

-- The tidied form of p_value for ID type p_type, or null when it doesn't fit.
--   sri_lanka_nic:    no "NIC" prefix, no spaces, uppercase; 12 digits, or 9 digits + V/X
--   employee_number:  trimmed; letters, digits and dashes, 1–20 characters
--   passport:         trimmed, uppercase; 6–9 letters and digits
--   free_text:        trimmed; 1–40 characters
create or replace function public.normalise_staff_id(p_type text, p_value text)
returns text
language plpgsql
immutable
set search_path = public
as $$
declare
  v text;
begin
  if p_value is null then
    return null;
  end if;
  case p_type
    when 'sri_lanka_nic' then
      v := upper(regexp_replace(p_value, '\s', '', 'g'));
      v := regexp_replace(v, '^NIC', '');
      return case when v ~ '^([0-9]{12}|[0-9]{9}[VX])$' then v end;
    when 'employee_number' then
      v := btrim(p_value);
      return case when v ~ '^[A-Za-z0-9-]{1,20}$' then v end;
    when 'passport' then
      v := upper(btrim(p_value));
      return case when v ~ '^[A-Z0-9]{6,9}$' then v end;
    when 'free_text' then
      v := btrim(p_value);
      return case when length(v) between 1 and 40 then v end;
    else
      return null;
  end case;
end;
$$;

-- The message for an ID that doesn't fit. Plain words, never the value.
create or replace function public.staff_id_rule(p_type text)
returns text
language sql
immutable
set search_path = public
as $$
  select case p_type
    when 'sri_lanka_nic'   then 'an NIC number: 12 digits, or 9 digits and V or X'
    when 'employee_number' then 'an employee number: letters, digits and dashes, at most 20'
    when 'passport'        then 'a passport number: 6 to 9 letters and digits'
    else 'some text, at most 40 characters'
  end
$$;

create or replace function public.employees_staff_id_check()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  id_type text := (select o.staff_id_type from public.organizations o order by o.id limit 1);
  tidy    text := public.normalise_staff_id(id_type, new.staff_id);
begin
  if tidy is null then
    raise exception 'The staff ID must be %.', public.staff_id_rule(id_type)
      using errcode = '23514';
  end if;
  new.staff_id := tidy;
  return new;
end;
$$;

create trigger employees_staff_id_check before insert or update of staff_id on public.employees
  for each row execute function public.employees_staff_id_check();

revoke all on function public.employees_staff_id_check() from public, anon, authenticated;
grant execute on function public.normalise_staff_id(text, text), public.staff_id_rule(text)
  to authenticated;
revoke all on function public.normalise_staff_id(text, text), public.staff_id_rule(text)
  from public, anon;

-- ===========================================================================
-- 1 and 2. What the organizations row may not change:
--   - the company code, once any asset exists;
--   - the ID type, to one that an existing staff ID doesn't fit as it is stored.
-- security definer: it counts rows of assets and employees whatever the caller can read.
-- ===========================================================================
create or replace function public.organizations_locks()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.company_code is distinct from old.company_code
     and exists (select 1 from public.assets) then
    raise exception 'The company code can''t change: assets already have tags that start with it, and those tags are printed on labels.'
      using errcode = '22023';
  end if;

  if new.staff_id_type is distinct from old.staff_id_type
     and exists (select 1 from public.employees e
                 where public.normalise_staff_id(new.staff_id_type, e.staff_id) is distinct from e.staff_id) then
    raise exception 'The ID type can''t change: some people''s staff IDs don''t fit it. Correct those IDs first.'
      using errcode = '22023';
  end if;
  return new;
end;
$$;

create trigger organizations_locks before update on public.organizations
  for each row execute function public.organizations_locks();

revoke all on function public.organizations_locks() from public, anon, authenticated;

-- For the Company page: is the code locked? (true once any asset exists). Admin and viewers.
create or replace function public.company_code_locked()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_viewer_or_admin() and exists (select 1 from public.assets)
$$;

revoke all on function public.company_code_locked() from public, anon;
grant execute on function public.company_code_locked() to authenticated;

-- ===========================================================================
-- 1. Tags
-- ===========================================================================
alter table public.assets drop constraint assets_asset_tag_check;
alter table public.assets add constraint assets_asset_tag_check
  check (asset_tag ~ '^[A-Z]{2,5}-[A-Z]{3}-[0-9]{3,}$');

-- next_asset_tag(category_id): <company code>-<prefix>-<NNN>, never reused.
create or replace function public.next_asset_tag(p_category_id smallint)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  c    record;
  code text;
begin
  perform public._require_admin();

  select o.company_code into code from public.organizations o order by o.id limit 1;

  select tag_prefix, next_tag_number into c
  from public.categories where id = p_category_id
  for update;
  if not found then
    raise exception 'Unknown category %', p_category_id;
  end if;

  update public.categories set next_tag_number = c.next_tag_number + 1 where id = p_category_id;
  return code || '-' || c.tag_prefix || '-' || lpad(c.next_tag_number::text, 3, '0');
end;
$$;

-- ===========================================================================
-- Rewrite the functions and views that still use Colombo time or nid.
--
-- Rather than copy about a dozen long functions here by hand, each one is re-created from its
-- own current definition with three mechanical changes:
--   - the `set timezone = 'Asia/Colombo'` line is removed;
--   - current_date becomes public.org_today();
--   - nid becomes staff_id (import_workbook: the column and its payload keys nid, to_nid and
--     reported_by_nid become staff_id, to_staff_id and reported_by_staff_id).
-- create or replace keeps each function's owner and grants. The views get
-- public.org_timezone() in place of the 'Asia/Colombo' literal. The checks at the end fail the
-- migration if anything is left.
-- ===========================================================================
do $$
declare
  f   record;
  def text;
begin
  for f in
    select p.oid
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and (array_to_string(p.proconfig, ',') ilike '%timezone=%' or p.prosrc ~ '\mnid\M|_nid\M')
  loop
    def := pg_get_functiondef(f.oid);
    def := regexp_replace(def, E'\\n\\s*SET "?timezone"? TO ''[^'']*''', '', 'gi');
    def := regexp_replace(def, '\mcurrent_date\M', 'public.org_today()', 'gi');
    def := regexp_replace(def, '_nid\M', '_staff_id', 'g');
    def := regexp_replace(def, '\mnid\M', 'staff_id', 'g');
    def := regexp_replace(def, '\mNID\M', 'staff ID', 'g');
    execute def;
  end loop;

  for f in
    select c.relname, pg_get_viewdef(c.oid) as body
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'v'
      and pg_get_viewdef(c.oid) like '%Asia/Colombo%'
  loop
    execute format('create or replace view public.%I with (security_invoker = true) as %s',
                   f.relname, replace(f.body, '''Asia/Colombo''::text', 'public.org_timezone()'));
  end loop;
end;
$$;

-- Nothing may be left of the old fixed values.
do $$
begin
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public'
               and (p.prosrc ~ 'Asia/Colombo|PBS-|\mcurrent_date\M|\mnid\M'
                    or array_to_string(p.proconfig, ',') ilike '%timezone=%')) then
    raise exception 'step 4: a function still uses Asia/Colombo, PBS-, current_date or nid';
  end if;
  if exists (select 1 from pg_views where schemaname = 'public'
             and definition ~ 'Asia/Colombo|PBS-') then
    raise exception 'step 4: a view still uses Asia/Colombo or PBS-';
  end if;
  if exists (select 1 from information_schema.columns where table_schema = 'public'
             and column_default ~* 'Asia/Colombo|current_date') then
    raise exception 'step 4: a column default still uses Asia/Colombo or current_date';
  end if;
end;
$$;
