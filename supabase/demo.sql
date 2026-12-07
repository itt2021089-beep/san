-- Demo data for two fictional companies in one database, so the screens look lived-in for
-- screenshots and for trying the app out, and so you can see each company walled off from the
-- other (phase 2). Everything here is made up: the companies, the people, their designations
-- and their IDs (199900000001..15 and HBR-001..6, obviously fake).
--   1. "Bluegate Example Ltd" (seed.sql): LKR, Colombo time, NIC numbers.
--   2. "Harbourline Example Co", made here with create_organization: USD, London time,
--      employee numbers. It has a department called Sales, CHG-0001 and FLT-0001 too, without
--      clashing with Bluegate's.
--
-- Run it on the LOCAL database only, after `npx supabase db reset` and after making the local
-- admin account (README, "Run it on your computer"):
--
--   docker exec -i supabase_db_san psql -U postgres -d postgres -v ON_ERROR_STOP=1 -q < supabase/demo.sql
--
-- It goes through the same SQL functions as the app (add_assets, issue_assets, ...), acting as
-- the first admin in profiles, so the Change Log matches the assets exactly as in real use.
-- It refuses to run when any asset already exists; reset the database to run it again.
--
-- The admin account signs in to Bluegate. To look at Harbourline, make a second user in the
-- Studio (Authentication -> Add user) and give it a profile there:
--
--   insert into public.profiles (id, full_name, role, organization_id)
--   values ('<the user id>', 'Harbourline Admin', 'admin',
--           (select id from public.organizations where company_code = 'HBR'));

begin;

do $$
declare
  admin_id uuid := (select id from public.profiles where role = 'admin' order by created_at limit 1);
begin
  if admin_id is null then
    raise exception 'Make the local admin account first (README, "Run it on your computer")';
  end if;
  if exists (select 1 from public.assets) then
    raise exception 'There are assets already. Run npx supabase db reset first, then this script';
  end if;

  -- Act as the admin, as the app would. The example itself is public._load_example_data(), the
  -- same data a demo visitor gets with "Explore a filled-in company".
  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);
  perform public._load_example_data();
end $$;
-- ---------------------------------------------------------------------------
-- The second company. The admin's profile points at it for the length of this block only, so
-- every row goes in through the same functions, inside Harbourline; then it points back.
-- ---------------------------------------------------------------------------
do $$
declare
  admin_id uuid := (select id from public.profiles where role = 'admin' order by created_at limit 1);
  home     integer := (select organization_id from public.profiles where id = admin_id);
  org      integer := public.create_organization('Harbourline Example Co', 'Harbourline', 'HBR');
  today    date;
  d_sales integer; d_support integer; d_store integer;
  lap integer; mon integer; phn integer; charger integer; headset_stock bigint;
  v_it bigint;
  people uuid[] := '{}';
  e uuid;
  laps text[]; mons text[]; phns text[];
  f_id bigint;
  i int;
begin
  update public.organizations set
    currency_code = 'USD', timezone = 'Europe/London', date_format = 'DD/MM/YYYY',
    staff_id_type = 'employee_number', main_colour = '#0f766e'
  where id = org;
  update public.profiles set organization_id = org where id = admin_id;
  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);
  today := public.org_today();

  -- The template made some of these already.
  insert into public.departments (organization_id, name)
  select org, n from unnest(array['Sales', 'Support', 'Warehouse']) n
  on conflict (organization_id, name) do nothing;
  select id into d_sales   from public.departments where organization_id = org and name = 'Sales';
  select id into d_support from public.departments where organization_id = org and name = 'Support';
  select id into d_store   from public.departments where organization_id = org and name = 'Warehouse';
  select id into lap from public.categories where organization_id = org and tag_prefix = 'LAP';
  select id into mon from public.categories where organization_id = org and tag_prefix = 'MON';
  select id into phn from public.categories where organization_id = org and tag_prefix = 'PHN';
  select id into charger from public.accessory_types where organization_id = org and name = 'Charger';

  insert into public.vendors (organization_id, name, kind, contact_person)
  values (org, 'Quayside Computers', 'both', 'Help desk') returning id into v_it;
  insert into public.stock_items (organization_id, name, reorder_level)
  values (org, 'USB headset', 4) returning id into headset_stock;
  insert into public.stock_movements (organization_id, stock_item_id, movement_date, movement_type, qty_change, vendor_id, reference)
  values (org, headset_stock, today - 60, 'received', 6, v_it, 'QC-0412');

  for e in
    insert into public.employees (organization_id, full_name, staff_id, department_id, designation, joined_on)
    select org, p.name, 'HBR-' || lpad(p.n::text, 3, '0'), p.dep, p.role, today - (p.n * 61)
    from (values
      (1, 'Jordan Ellis',  d_sales,   'Sales Manager'),
      (2, 'Nadia Karim',   d_sales,   'Account Executive'),
      (3, 'Felix Wagner',  d_support, 'Support Lead'),
      (4, 'Grace Owusu',   d_support, 'Support Agent'),
      (5, 'Mateo Silva',   d_store,   'Warehouse Supervisor'),
      (6, 'Yuki Tanaka',   d_support, 'Support Agent')
    ) as p(n, name, dep, role)
    order by p.n
    returning id
  loop
    people := people || e;
  end loop;

  laps := public.add_assets(lap, 5, jsonb_build_object(
    'make', 'Apple', 'model', 'MacBook Air M2', 'purchase_date', today - 250, 'received_date', today - 248,
    'purchase_price', 1099, 'supplier_id', v_it, 'invoice_no', 'QC-0388', 'warranty_until', today + 115));
  mons := public.add_assets(mon, 3, jsonb_build_object(
    'make', 'LG', 'model', '27UL500', 'purchase_date', today - 250, 'received_date', today - 248,
    'purchase_price', 249, 'supplier_id', v_it));
  phns := public.add_assets(phn, 2, jsonb_build_object(
    'make', 'Yealink', 'model', 'T54W', 'received_date', today - 400, 'department_id', d_support,
    'notes', 'Support desk'));

  for i in 1..4 loop
    perform public.issue_assets(
      people[i],
      jsonb_build_array(jsonb_build_object(
        'asset_id', (select id from public.assets where asset_tag = laps[i]), 'condition', 'good',
        'accessory_type_ids', jsonb_build_array(charger))),
      today - (120 - i * 10), null, i = 1);
  end loop;
  perform public.issue_assets(people[3], jsonb_build_array(jsonb_build_object(
    'asset_id', (select id from public.assets where asset_tag = mons[1]), 'condition', 'good')), today - 100);

  insert into public.fault_log (organization_id, asset_id, description, reported_by_employee_id, date_reported)
  values (org, (select id from public.assets where asset_tag = laps[2]), 'Battery drains within two hours',
          people[2], today - 3)
  returning id into f_id;
  perform public.record_service_job(
    jsonb_build_object('vendor_id', v_it, 'job_type', 'repair', 'service_date', today - 1,
                       'invoice_no', 'QC-0455', 'invoice_total', 129),
    jsonb_build_array(jsonb_build_object(
      'asset_id', (select id from public.assets where asset_tag = laps[2]),
      'work_done', 'Battery replaced', 'cost', 129, 'fault_id', f_id)));

  -- Back to the admin's own company.
  update public.profiles set organization_id = home where id = admin_id;
end $$;

commit;
