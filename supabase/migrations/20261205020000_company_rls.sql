-- Phase 2 step 4: RLS walls off each company (docs/BUILD_PLAN.md, phase 2 decisions 2, 3, 13).
--
-- Every policy on a company table gains `organization_id = current_org_id()` in front of what it
-- already said, so is_admin() and is_viewer_or_admin() now mean "admin / viewer of this row's
-- company". A person sees and changes only their own company's rows; with no profile,
-- current_org_id() is null and they see nothing, as before. No super-admin (decision 13).
--
-- The audit log records the company of each row it copies.

do $$
declare
  p     record;
  guard text := '(organization_id = public.current_org_id())';
begin
  for p in
    select policyname, tablename, cmd, qual, with_check
    from pg_policies
    where schemaname = 'public'
      and tablename in (
        'departments', 'categories', 'vendors', 'stock_items', 'accessory_types', 'employees',
        'assets', 'asset_accessories', 'handover_forms', 'change_log', 'stock_movements',
        'service_jobs', 'service_lines', 'fault_log', 'photos', 'audit_log')
  loop
    if p.cmd = 'INSERT' then
      execute format('alter policy %I on public.%I with check (%s and (%s))',
                     p.policyname, p.tablename, guard, p.with_check);
    elsif p.with_check is not null then
      execute format('alter policy %I on public.%I using (%s and (%s)) with check (%s and (%s))',
                     p.policyname, p.tablename, guard, p.qual, guard, p.with_check);
    else
      execute format('alter policy %I on public.%I using (%s and (%s))',
                     p.policyname, p.tablename, guard, p.qual);
    end if;
  end loop;
end;
$$;

-- The company row itself: your own only.
alter policy organizations_read on public.organizations
  using (id = public.current_org_id() and public.is_viewer_or_admin());
alter policy organizations_admin_update on public.organizations
  using (id = public.current_org_id() and public.is_admin())
  with check (id = public.current_org_id() and public.is_admin());

-- Profiles: your own row always (so the app can tell "no access" from "viewer"); the rest of
-- your company's people when you are admin or viewer. Never another company's.
alter policy profiles_select_all on public.profiles
  using (organization_id = public.current_org_id() and public.is_viewer_or_admin());

-- The audit log copies each row with its company. Written outside a session too (a QR report
-- from a logged-out phone), so the company comes from the row, never from the caller.
create or replace function public.write_audit_log()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  row_data jsonb := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
begin
  insert into public.audit_log (organization_id, table_name, record_id, action, old_data, new_data)
  values (
    case when tg_table_name = 'organizations' then (row_data ->> 'id')::integer
         else (row_data ->> 'organization_id')::integer end,
    tg_table_name,
    coalesce(row_data ->> 'id', row_data ->> 'key',
             (row_data ->> 'asset_id') || ':' || (row_data ->> 'accessory_type_id')),
    lower(tg_op),
    case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end,
    case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end
  );
  return null;
end;
$$;
