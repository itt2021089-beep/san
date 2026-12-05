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
  today    date;
  d_admin smallint; d_fin smallint; d_ops smallint; d_sales smallint; d_it smallint;
  lap smallint; hst smallint; mon smallint; dsk smallint; acu smallint; prn smallint;
  charger smallint; mouse smallint; bag smallint;
  v_it bigint; v_air bigint;
  people uuid[] := '{}';
  e uuid;
  laps text[]; hsts text[]; mons text[]; dsks text[]; acs text[]; prns text[];
  t text;
  f_id bigint;
  i int;
begin
  if admin_id is null then
    raise exception 'Make the local admin account first (README, "Run it on your computer")';
  end if;
  if exists (select 1 from public.assets) then
    raise exception 'There are assets already. Run npx supabase db reset first, then this script';
  end if;

  -- Act as the admin, as the app would.
  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'role', 'authenticated')::text, true);
  today := public.org_today();

  select id into d_admin from public.departments where name = 'Admin';
  select id into d_fin   from public.departments where name = 'Finance';
  select id into d_ops   from public.departments where name = 'Operations';
  select id into d_sales from public.departments where name = 'Sales';
  select id into d_it    from public.departments where name = 'IT';

  select id into lap from public.categories where tag_prefix = 'LAP';
  select id into hst from public.categories where tag_prefix = 'HST';
  select id into mon from public.categories where tag_prefix = 'MON';
  select id into dsk from public.categories where tag_prefix = 'DSK';
  select id into acu from public.categories where tag_prefix = 'ACU';
  select id into prn from public.categories where tag_prefix = 'PRN';
  select id into charger from public.accessory_types where name = 'Charger';
  select id into mouse   from public.accessory_types where name = 'Mouse';
  select id into bag     from public.accessory_types where name = 'Bag';

  -- Spares the dashboard should warn about.
  update public.categories set min_spares = 3 where id = lap;
  update public.categories set min_spares = 2 where id = hst;
  update public.categories set min_spares = 1 where id = mon;

  insert into public.vendors (name, kind, contact_person, phone)
  values ('Northwind IT Services', 'both', 'Service desk', '011 000 0001') returning id into v_it;
  insert into public.vendors (name, kind, contact_person, phone)
  values ('Clearflow Air Conditioning', 'service', 'Bookings', '011 000 0002') returning id into v_air;

  -- Mice in stock (the seed's stock item).
  insert into public.stock_movements (stock_item_id, movement_date, movement_type, qty_change, vendor_id, reference)
  select id, today - 400, 'received', 24, v_it, 'NW-2291' from public.stock_items where name = 'Optical mouse';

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
  d_sales smallint; d_support smallint; d_store smallint;
  lap smallint; mon smallint; phn smallint; charger smallint; headset_stock bigint;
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

  insert into public.departments (organization_id, name) values (org, 'Sales') returning id into d_sales;
  insert into public.departments (organization_id, name) values (org, 'Support') returning id into d_support;
  insert into public.departments (organization_id, name) values (org, 'Warehouse') returning id into d_store;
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
