-- Phase 5 step 2: instance settings and demo sandboxes.
--
-- The demo is the same code as every self-hosted copy. It is on only when the database says so
-- (private.instance_settings.demo_enabled, set in the SQL editor, never from the app) and the
-- build says so (VITE_DEMO=true). Either alone does nothing.
--
-- A visitor signs in anonymously (Supabase Auth) and calls start_demo: a company of their own,
-- marked is_sandbox, removed 24 hours later (step 3), with the visitor as its admin. Photos and
-- the logo are locked off in a sandbox, so the free storage can't fill up.

-- ---------------------------------------------------------------------------
-- Instance settings: one row, in the private schema (not reachable through the API).
-- ---------------------------------------------------------------------------
create table private.instance_settings (
  id                  boolean primary key default true check (id),
  demo_enabled        boolean not null default false,
  demo_hourly_limit   integer not null default 60  check (demo_hourly_limit between 1 and 10000),
  demo_max_sandboxes  integer not null default 300 check (demo_max_sandboxes between 1 and 100000),
  demo_hours          integer not null default 24  check (demo_hours between 1 and 168)
);
insert into private.instance_settings default values;
revoke all on private.instance_settings from public, anon, authenticated;

create function private.demo_enabled() returns boolean
language sql stable security definer set search_path = public
as $$ select coalesce((select demo_enabled from private.instance_settings), false) $$;
revoke all on function private.demo_enabled() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Sandbox companies.
-- ---------------------------------------------------------------------------
alter table public.organizations
  add column is_sandbox boolean not null default false,
  add column expires_at timestamptz,
  add constraint organizations_sandbox_expiry check (is_sandbox = (expires_at is not null));

-- The app can't make a company a sandbox, or a sandbox a real company, or move its expiry; in a
-- sandbox photos stay off and no logo is set.
create function public.organizations_sandbox_guard() returns trigger
language plpgsql set search_path = public
as $$
begin
  if current_user in ('anon', 'authenticated')
     and (new.is_sandbox is distinct from old.is_sandbox or new.expires_at is distinct from old.expires_at) then
    raise exception 'Only the database owner can change that.' using errcode = '42501';
  end if;
  if new.is_sandbox then
    if new.feature_photos then
      raise exception 'Photos are off in the demo.' using errcode = '22023';
    end if;
    if new.logo_path is not null and new.logo_path is distinct from old.logo_path then
      raise exception 'A logo can''t be uploaded in the demo.' using errcode = '22023';
    end if;
  end if;
  return new;
end;
$$;
create trigger organizations_sandbox_guard before update on public.organizations
  for each row execute function public.organizations_sandbox_guard();

create function public._in_sandbox() returns boolean
language sql stable security definer set search_path = public
as $$ select coalesce((select is_sandbox from public.organizations where id = public.current_org_id()), false) $$;
revoke all on function public._in_sandbox() from public, anon;
grant execute on function public._in_sandbox() to authenticated;

-- No uploads from a sandbox: photos and logo.
drop policy photos_bucket_admin_insert on storage.objects;
create policy photos_bucket_admin_insert on storage.objects for insert to authenticated
with check (bucket_id = 'photos' and public.is_admin() and not public._in_sandbox()
  and (storage.foldername(name))[1] = public.current_org_id()::text
  and (storage.foldername(name))[2] = any (array['assets', 'changes', 'faults', 'handover', 'service']));
drop policy branding_bucket_admin_insert on storage.objects;
create policy branding_bucket_admin_insert on storage.objects for insert to authenticated
with check (bucket_id = 'branding' and public.is_admin() and not public._in_sandbox()
  and name ~ ('^' || public.current_org_id()::text
              || '/logo/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg|webp)$'));

-- ---------------------------------------------------------------------------
-- The made-up example company, loaded into the caller's own (empty) company. supabase/demo.sql
-- and start_demo('filled') both use it. Everything goes through the same functions as the app,
-- so the Change Log matches the assets. Every person, ID and number here is made up.
-- ---------------------------------------------------------------------------
create function public._load_example_data() returns void
language plpgsql security definer set search_path = public
as $$
declare
  org      integer := public.current_org_id();
  today    date;
  d_admin integer; d_fin integer; d_ops integer; d_sales integer; d_it integer;
  lap integer; hst integer; mon integer; dsk integer; acu integer; prn integer;
  charger integer; mouse integer; bag integer;
  mice bigint;
  v_it bigint; v_air bigint;
  people uuid[] := '{}';
  e uuid;
  laps text[]; hsts text[]; mons text[]; dsks text[]; acs text[]; prns text[];
  f_id bigint;
  i int;
begin
  perform public._require_admin();
  if exists (select 1 from public.assets where organization_id = org) then
    raise exception 'This company has assets already.' using errcode = '22023';
  end if;
  today := public.org_today();

  insert into public.departments (organization_id, name)
  select org, n from unnest(array['Admin', 'Finance', 'Operations', 'Sales', 'IT']) n
  where not exists (select 1 from public.departments where organization_id = org and lower(name) = lower(n));
  select id into d_admin from public.departments where organization_id = org and name = 'Admin';
  select id into d_fin   from public.departments where organization_id = org and name = 'Finance';
  select id into d_ops   from public.departments where organization_id = org and name = 'Operations';
  select id into d_sales from public.departments where organization_id = org and name = 'Sales';
  select id into d_it    from public.departments where organization_id = org and name = 'IT';

  select id into lap from public.categories where organization_id = org and tag_prefix = 'LAP';
  select id into hst from public.categories where organization_id = org and tag_prefix = 'HST';
  select id into mon from public.categories where organization_id = org and tag_prefix = 'MON';
  select id into dsk from public.categories where organization_id = org and tag_prefix = 'DSK';
  select id into acu from public.categories where organization_id = org and tag_prefix = 'ACU';
  select id into prn from public.categories where organization_id = org and tag_prefix = 'PRN';
  select id into charger from public.accessory_types where organization_id = org and name = 'Charger';
  select id into mouse   from public.accessory_types where organization_id = org and name = 'Mouse';
  select id into bag     from public.accessory_types where organization_id = org and name = 'Bag';
  if lap is null or hst is null or mon is null or dsk is null or acu is null or prn is null
     or charger is null or mouse is null or bag is null then
    raise exception 'The example needs the office categories and accessories.' using errcode = '22023';
  end if;

  -- Mice in stock: ticking Mouse at issue takes one from here.
  select id into mice from public.stock_items where organization_id = org and name = 'Optical mouse';
  if mice is null then
    insert into public.stock_items (organization_id, name, reorder_level)
    values (org, 'Optical mouse', 5) returning id into mice;
  end if;
  update public.accessory_types set stock_item_id = mice
  where organization_id = org and id = mouse and stock_item_id is null;

  -- Spares the dashboard should warn about.
  update public.categories set min_spares = 3 where id = lap;
  update public.categories set min_spares = 2 where id = hst;
  update public.categories set min_spares = 1 where id = mon;

  insert into public.vendors (name, kind, contact_person, phone)
  values ('Northwind IT Services', 'both', 'Service desk', '011 000 0001') returning id into v_it;
  insert into public.vendors (name, kind, contact_person, phone)
  values ('Clearflow Air Conditioning', 'service', 'Bookings', '011 000 0002') returning id into v_air;
  insert into public.stock_movements (stock_item_id, movement_date, movement_type, qty_change, vendor_id, reference)
  values (mice, today - 400, 'received', 24, v_it, 'NW-2291');

  -- Fifteen fictional people.
  for e in
    insert into public.employees (full_name, staff_id, department_id, designation, contact_no, joined_on)
    select p.name, '1999000000' || lpad(p.n::text, 2, '0'), p.dep, p.role, '077 000 00' || lpad(p.n::text, 2, '0'),
           today - (p.n * 47)
    from (values
      (1,  'Alex Morgan',     d_ops,   'Operations Manager'),
      (2,  'Priya Nair',      d_ops,   'Team Lead'),
      (3,  'Daniel Brooks',   d_ops,   'Customer Support Agent'),
      (4,  'Mei Tan',         d_ops,   'Customer Support Agent'),
      (5,  'Omar Haddad',     d_ops,   'Customer Support Agent'),
      (6,  'Lena Fischer',    d_ops,   'Quality Analyst'),
      (7,  'Ravi Menon',      d_sales, 'Sales Executive'),
      (8,  'Sara Lindqvist',  d_sales, 'Sales Executive'),
      (9,  'Tom Okafor',      d_sales, 'Sales Manager'),
      (10, 'Hana Sato',       d_fin,   'Accountant'),
      (11, 'Leo Costa',       d_fin,   'Finance Manager'),
      (12, 'Ana Ruiz',        d_admin, 'HR Executive'),
      (13, 'Kofi Mensah',     d_admin, 'Office Administrator'),
      (14, 'Ines Duarte',     d_it,    'IT Support Officer'),
      (15, 'Sam Patel',       d_ops,   'Customer Support Agent')
    ) as p(n, name, dep, role)
    order by p.n
    returning id
  loop
    people := people || e;
  end loop;

  -- Assets, received as Spare with a Received (New) row each, as from the Add asset screen.
  laps := public.add_assets(lap, 8, jsonb_build_object(
    'make', 'Dell', 'model', 'Latitude 5440', 'specification', 'Core i5, 16 GB RAM, 512 GB SSD',
    'purchase_date', today - 400, 'received_date', today - 395, 'purchase_price', 285000,
    'supplier_id', v_it, 'invoice_no', 'NW-2291', 'warranty_until', today + 21));
  laps := laps || public.add_assets(lap, 5, jsonb_build_object(
    'make', 'Lenovo', 'model', 'ThinkPad E14 Gen 5', 'specification', 'Core i5, 16 GB RAM, 512 GB SSD',
    'purchase_date', today - 120, 'received_date', today - 118, 'purchase_price', 262500,
    'supplier_id', v_it, 'invoice_no', 'NW-2417', 'warranty_until', today + 610));
  hsts := public.add_assets(hst, 14, jsonb_build_object(
    'make', 'Jabra', 'model', 'Evolve2 30', 'purchase_date', today - 300, 'received_date', today - 298,
    'purchase_price', 18500, 'supplier_id', v_it, 'invoice_no', 'NW-2340'));
  mons := public.add_assets(mon, 7, jsonb_build_object(
    'make', 'Dell', 'model', 'P2422H', 'purchase_date', today - 400, 'received_date', today - 395,
    'purchase_price', 62000, 'supplier_id', v_it, 'invoice_no', 'NW-2291', 'warranty_until', today + 330));
  dsks := public.add_assets(dsk, 3, jsonb_build_object(
    'make', 'HP', 'model', 'ProDesk 400 G9', 'purchase_date', today - 700, 'received_date', today - 698,
    'purchase_price', 195000, 'supplier_id', v_it, 'warranty_until', today + 30));
  acs := public.add_assets(acu, 2, jsonb_build_object(
    'make', 'Daikin', 'model', 'FTKF18 inverter', 'condition', 'good', 'received_date', today - 900,
    'custom_values', jsonb_build_object('btu', 18000, 'inverter', true)));
  prns := public.add_assets(prn, 1, jsonb_build_object(
    'make', 'Brother', 'model', 'HL-L5100DN', 'condition', 'good', 'received_date', today - 500,
    'department_id', d_admin, 'notes', 'Next to the reception desk'));
  update public.assets set notes = 'Meeting room' where asset_tag = acs[1];
  update public.assets set notes = 'Operations floor' where asset_tag = acs[2];

  -- Laptops to eleven people, each with a charger, mouse and bag; the date varies.
  for i in 1..11 loop
    perform public.issue_assets(
      people[i],
      jsonb_build_array(jsonb_build_object(
        'asset_id', (select id from public.assets where asset_tag = laps[i]),
        'condition', case when i <= 8 then 'good' else 'new' end,
        'accessory_type_ids', jsonb_build_array(charger, mouse, bag))),
      today - (200 - i * 15), null, i in (9, 10, 11));
  end loop;

  -- Headsets to the support and sales people (twelve of fourteen).
  for i in 1..12 loop
    perform public.issue_assets(
      people[case when i <= 9 then i else i + 3 end],
      jsonb_build_array(jsonb_build_object(
        'asset_id', (select id from public.assets where asset_tag = hsts[i]), 'condition', 'good')),
      today - (180 - i * 10));
  end loop;

  -- Monitors to five desks; the desktops to finance and admin.
  for i in 1..5 loop
    perform public.issue_assets(
      people[(array[1, 2, 10, 11, 14])[i]],
      jsonb_build_array(jsonb_build_object(
        'asset_id', (select id from public.assets where asset_tag = mons[i]), 'condition', 'good')),
      today - 150);
  end loop;
  perform public.issue_assets(people[12], jsonb_build_array(jsonb_build_object(
    'asset_id', (select id from public.assets where asset_tag = dsks[1]), 'condition', 'good')), today - 90);
  perform public.issue_assets(people[13], jsonb_build_array(jsonb_build_object(
    'asset_id', (select id from public.assets where asset_tag = dsks[2]), 'condition', 'good')), today - 90);

  -- The ACs serve everyone (Common), the printer serves Admin.

  -- A laptop with a broken hinge: returned as Faulty (which opens the fault), then sent to the
  -- vendor.
  perform public.return_assets(
    jsonb_build_array(jsonb_build_object(
      'asset_id', (select id from public.assets where asset_tag = laps[5]),
      'condition', 'damaged', 'next_status', 'faulty',
      'fault_description', 'Screen hinge cracked, lid does not stay open',
      'accessories_returned', jsonb_build_array(charger, mouse, bag))),
    null, null, null, false, today - 5);
  select id into f_id from public.fault_log
  where asset_id = (select id from public.assets where asset_tag = laps[5]);
  perform public.send_for_repair((select id from public.assets where asset_tag = laps[5]), f_id, v_it,
                                 today - 4, 'Hinge replacement under warranty');

  -- Two open faults: one reported from a QR label, one the admin logged.
  insert into public.fault_log (asset_id, description, source, reported_by_name, date_reported)
  values ((select id from public.assets where asset_tag = hsts[3]),
          'Microphone cuts out during calls', 'qr', 'Daniel Brooks', today - 1);
  insert into public.fault_log (asset_id, description, reported_by_employee_id, status, date_reported)
  values ((select id from public.assets where asset_tag = mons[2]),
          'Flickers when the laptop wakes from sleep', people[2], 'in_progress', today - 9);

  -- A headset reported lost.
  perform public.change_asset_status((select id from public.assets where asset_tag = hsts[11]),
                                     'lost_stolen', 'Left on the bus, reported by the holder', today - 20);

  -- An old monitor retired.
  perform public.change_asset_status((select id from public.assets where asset_tag = mons[7]),
                                     'faulty', 'No signal on any input', today - 60);
  perform public.retire_asset((select id from public.assets where asset_tag = mons[7]),
                              'Not worth repairing', today - 40);

  -- One service job for both ACs: cleaned and regassed, next due in about three months; the
  -- meeting room one's earlier service fixed a water leak (its cost is on the service line).
  insert into public.fault_log (asset_id, description, reported_by_employee_id, date_reported)
  values ((select id from public.assets where asset_tag = acs[1]), 'Dripping water onto the floor',
          people[13], today - 80)
  returning id into f_id;
  perform public.record_service_job(
    jsonb_build_object('vendor_id', v_air, 'job_type', 'service', 'service_date', today - 75,
                       'invoice_no', 'CF-1187', 'invoice_total', 24000),
    jsonb_build_array(
      jsonb_build_object('asset_id', (select id from public.assets where asset_tag = acs[1]),
                         'work_done', 'Cleaned, drain pipe cleared', 'cost', 12000,
                         'fault_id', f_id, 'next_due_date', today + 15),
      jsonb_build_object('asset_id', (select id from public.assets where asset_tag = acs[2]),
                         'work_done', 'Cleaned filters and coils', 'cost', 12000,
                         'next_due_date', today - 3)));
end;
$$;
revoke all on function public._load_example_data() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- start_demo: a sandbox company for an anonymous visitor, with the visitor as its admin.
-- 'filled' loads the example; 'empty' starts at the setup wizard.
-- ---------------------------------------------------------------------------
create function public.start_demo(p_kind text) returns integer
language plpgsql security definer set search_path = public
as $$
declare
  uid  uuid := auth.uid();
  s    private.instance_settings;
  org  integer;
  code text;
begin
  select * into s from private.instance_settings;
  if not coalesce(s.demo_enabled, false) then
    raise exception 'The demo is off in this copy of SAN.' using errcode = '42501';
  end if;
  if uid is null or not coalesce((select is_anonymous from auth.users where id = uid), false) then
    raise exception 'Only a demo visitor can start a demo company.' using errcode = '42501';
  end if;
  if exists (select 1 from public.profiles where id = uid) then
    raise exception 'You have a demo company already.' using errcode = '22023';
  end if;
  if p_kind is null or p_kind not in ('filled', 'empty') then
    raise exception 'Pick filled or empty.' using errcode = '22023';
  end if;

  -- One at a time, so the ceilings hold.
  perform pg_advisory_xact_lock(hashtext('san.start_demo'));
  if (select count(*) from public.organizations
      where is_sandbox and created_at > now() - interval '1 hour') >= s.demo_hourly_limit
     or (select count(*) from public.organizations where is_sandbox) >= s.demo_max_sandboxes then
    raise exception 'The demo is busy. Please try again in an hour.' using errcode = '53400';
  end if;

  loop
    code := 'DM' || chr(65 + floor(random() * 26)::int) || chr(65 + floor(random() * 26)::int)
                 || chr(65 + floor(random() * 26)::int);
    exit when not exists (select 1 from public.organizations where company_code = code);
  end loop;

  org := public.create_organization('Demo company', 'Demo', code, 'office');
  update public.organizations
  set is_sandbox = true, expires_at = now() + make_interval(hours => s.demo_hours), feature_photos = false
  where id = org;
  insert into public.profiles (id, full_name, role, organization_id)
  values (uid, 'Demo visitor', 'admin', org);

  if p_kind = 'filled' then
    perform public._load_example_data();
    update public.organizations set setup_completed_at = now() where id = org;
  end if;
  return org;
end;
$$;
revoke all on function public.start_demo(text) from public, anon;
grant execute on function public.start_demo(text) to authenticated;

-- ---------------------------------------------------------------------------
-- set_demo_role: a demo visitor switches between admin and viewer in their own sandbox, to see
-- what managers and HR see. Nowhere else.
-- ---------------------------------------------------------------------------
create function public.set_demo_role(p_role text) returns void
language plpgsql security definer set search_path = public
as $$
declare
  uid uuid := auth.uid();
begin
  if p_role is null or p_role not in ('admin', 'viewer') then
    raise exception 'Pick admin or viewer.' using errcode = '22023';
  end if;
  if uid is null or not coalesce((select is_anonymous from auth.users where id = uid), false)
     or not exists (select 1 from public.profiles p join public.organizations o on o.id = p.organization_id
                    where p.id = uid and o.is_sandbox) then
    raise exception 'Only in a demo company.' using errcode = '42501';
  end if;
  update public.profiles set role = p_role where id = uid;
end;
$$;
revoke all on function public.set_demo_role(text) from public, anon;
grant execute on function public.set_demo_role(text) to authenticated;
