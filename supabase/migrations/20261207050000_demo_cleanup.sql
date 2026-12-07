-- Phase 5 step 3: expired demo sandboxes are removed, with everything in them.
--
-- This is the one place SAN deletes data, so it is fenced three ways:
--   * it only touches companies with is_sandbox = true and expires_at in the past (the app can't
--     set either column);
--   * it refuses unless the demo is on (private.instance_settings.demo_enabled);
--   * nobody can call it through the API: it runs from pg_cron, as the database owner.
-- The append-only and audit triggers step aside only for rows of an expired sandbox, and only
-- while the purge runs.

-- True while purge_demo_sandboxes runs and p_org is an expired sandbox.
create function private.purging(p_org integer) returns boolean
language sql stable security definer set search_path = public
as $$
  select current_setting('san.purging', true) = 'on'
     -- An expired sandbox, or one this purge has just removed (the audit trigger runs after).
     and not exists (select 1 from public.organizations
                     where id = p_org and not (is_sandbox and expires_at < now()))
$$;
revoke all on function private.purging(integer) from public, anon, authenticated;

create or replace function public.stock_movements_append_only()
returns trigger language plpgsql set search_path = public
as $$
begin
  if tg_op = 'DELETE' and private.purging(old.organization_id) then
    return old;
  end if;
  raise exception 'Stock movements are permanent. Fix a mistake with an Adjust.';
end;
$$;

create or replace function public.write_audit_log()
returns trigger language plpgsql security definer set search_path = public
as $$
declare
  row_data jsonb := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
  org integer := case when tg_table_name = 'organizations' then (row_data ->> 'id')::integer
                      else (row_data ->> 'organization_id')::integer end;
begin
  if tg_op = 'DELETE' and private.purging(org) then
    return null;
  end if;
  insert into public.audit_log (organization_id, table_name, record_id, action, old_data, new_data)
  values (
    org,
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

-- Removes every expired sandbox: its rows in every table, its visitors' anonymous accounts, and
-- anonymous accounts that never made a sandbox and are older than a sandbox's life. Returns the
-- number of sandboxes removed.
create function public.purge_demo_sandboxes() returns integer
language plpgsql security definer set search_path = public
as $$
declare
  orgs  integer[];
  hours integer;
begin
  if not private.demo_enabled() then
    raise exception 'The demo is off in this copy of SAN: nothing is removed.' using errcode = '42501';
  end if;
  select demo_hours into hours from private.instance_settings;
  select coalesce(array_agg(id), '{}') into orgs
  from public.organizations where is_sandbox and expires_at < now();

  perform set_config('san.purging', 'on', true);

  -- The visitors (their profiles go with them).
  delete from auth.users u
  where u.is_anonymous
    and (u.id in (select id from public.profiles where organization_id = any (orgs))
         or (not exists (select 1 from public.profiles p where p.id = u.id)
             and u.created_at < now() - make_interval(hours => hours)));
  delete from public.profiles where organization_id = any (orgs);

  -- Children first; the links between company tables have no cascade.
  delete from public.photos          where organization_id = any (orgs);
  delete from public.import_mappings where organization_id = any (orgs);
  delete from public.fault_log       where organization_id = any (orgs);
  delete from public.service_lines   where organization_id = any (orgs);
  delete from public.service_jobs    where organization_id = any (orgs);
  delete from public.stock_movements where organization_id = any (orgs);
  delete from public.change_log      where organization_id = any (orgs);
  delete from public.handover_forms  where organization_id = any (orgs);
  delete from public.asset_accessories where organization_id = any (orgs);
  delete from public.assets          where organization_id = any (orgs);
  delete from public.employees       where organization_id = any (orgs);
  delete from public.accessory_types where organization_id = any (orgs);
  delete from public.stock_items     where organization_id = any (orgs);
  delete from public.vendors         where organization_id = any (orgs);
  delete from public.categories      where organization_id = any (orgs);
  delete from public.departments     where organization_id = any (orgs);
  delete from public.audit_log       where organization_id = any (orgs);
  delete from public.org_counters    where organization_id = any (orgs);
  delete from public.organizations   where id = any (orgs) and is_sandbox and expires_at < now();

  perform set_config('san.purging', 'off', true);
  return cardinality(orgs);
end;
$$;
revoke all on function public.purge_demo_sandboxes() from public, anon, authenticated;

-- Turns the demo on or off, with its hourly clean-up. Run in the SQL editor:
--   select private.set_demo(true);
create function private.set_demo(p_on boolean) returns void
language plpgsql set search_path = public
as $$
begin
  update private.instance_settings set demo_enabled = p_on;
  if p_on then
    create extension if not exists pg_cron;
    perform cron.schedule('san-purge-demo', '7 * * * *', 'select public.purge_demo_sandboxes()');
  elsif exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'san-purge-demo';
  end if;
end;
$$;
revoke all on function private.set_demo(boolean) from public, anon, authenticated;
