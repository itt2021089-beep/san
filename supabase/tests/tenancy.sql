-- Phase 2: many companies in one database, each walled off from the others.
--
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/tenancy.sql
--
-- Two fictional companies: A (the example company from seed.sql) and B (made here with
-- create_organization). Each gets an admin, a viewer, a department called Sales, a person with
-- the same staff ID, laptops with the same serial, an issue with a handover form, a fault, a
-- service job, stock and photos. Then B's admin and viewer try to read, add, change and link
-- to A's rows through every table, view, RPC and storage path, and must get nothing, or the
-- same "Unknown ..." an id that does not exist gets. A catalogue check makes sure a table added
-- later cannot forget its organization_id or its RLS.
--
-- One transaction, rolled back. Fake people and fake IDs only.

begin;

set local storage.allow_delete_query = 'true';

create function pg_temp.act_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
  perform set_config('request.jwt.claims', case when p_user is null then '' else
    json_build_object('sub', p_user, 'role', 'authenticated')::text end, true);
  if p_user is null then set local role anon; else set local role authenticated; end if;
end $$;

create function pg_temp.expect_error(p_sql text, p_like text, p_label text) returns void
language plpgsql as $$
begin
  execute p_sql;
  raise exception 'FAIL: % -- expected an error like "%", got none', p_label, p_like;
exception when others then
  if sqlerrm like 'FAIL:%' then raise; end if;
  if sqlerrm not ilike p_like then
    raise exception 'FAIL: % -- expected an error like "%", got "%"', p_label, p_like, sqlerrm;
  end if;
end $$;

create function pg_temp.check(p_ok boolean, p_label text) returns void language plpgsql as $$
begin
  if p_ok is not true then raise exception 'FAIL: %', p_label; end if;
end $$;

-- Rows of company p_org that the current caller can see, per table of `public`.
create function pg_temp.visible(p_org integer) returns table (tbl text, n bigint)
language plpgsql as $$
declare
  t text;
begin
  for t in select c.relname from pg_class c
           where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' order by 1 loop
    tbl := t;
    execute format('select count(*) from public.%I where %I = $1', t,
                   case when t = 'organizations' then 'id' else 'organization_id' end)
      into n using p_org;
    return next;
  end loop;
end $$;

grant execute on function pg_temp.act_as(uuid), pg_temp.expect_error(text, text, text),
  pg_temp.check(boolean, text), pg_temp.visible(integer) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Two companies and their people. B is made the way phase 3 and 5 will make companies.
-- ---------------------------------------------------------------------------
insert into auth.users (id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'admin-a@example.test'),
  ('a0000000-0000-0000-0000-00000000000b', 'viewer-a@example.test'),
  ('b0000000-0000-0000-0000-00000000000a', 'admin-b@example.test'),
  ('b0000000-0000-0000-0000-00000000000b', 'viewer-b@example.test');

create temp table ids (k text primary key, v text);
grant all on ids to anon, authenticated;

do $$
declare
  a_org integer := (select min(id) from organizations);
  b_org integer := create_organization('Tenancy B Ltd', 'Tenancy B', 'tnb');
begin
  perform pg_temp.check(b_org is not null and b_org <> a_org, 'create_organization returns a new id');
  perform pg_temp.check((select company_code from organizations where id = b_org) = 'TNB',
    'the code is tidied to capitals');
  perform pg_temp.check((select count(*) from categories where organization_id = b_org) = 21
    and (select count(*) from accessory_types where organization_id = b_org) = 5
    and (select count(*) from org_counters where organization_id = b_org) = 5,
    'a new company gets the standard categories, accessory types and counters');
  perform pg_temp.expect_error(format('select create_organization(%L, %L, %L)', 'Copy', 'Copy',
      (select company_code from organizations where id = a_org)),
    'Another company already uses the code%', 'company codes are unique across the database');
  perform pg_temp.expect_error($q$select create_organization('Bad', 'Bad', 'toolong')$q$,
    '%2 to 5 capital letters%', 'a bad code is refused');

  insert into profiles (id, full_name, role, organization_id) values
    ('a0000000-0000-0000-0000-00000000000a', 'Admin A', 'admin', a_org),
    ('a0000000-0000-0000-0000-00000000000b', 'Viewer A', 'viewer', a_org),
    ('b0000000-0000-0000-0000-00000000000a', 'Admin B', 'admin', b_org),
    ('b0000000-0000-0000-0000-00000000000b', 'Viewer B', 'viewer', b_org);
  insert into ids values ('a_org', a_org), ('b_org', b_org);

  -- With two companies, a profile must name its company (nothing guesses it).
  insert into auth.users (id, email) values ('c0000000-0000-0000-0000-00000000000a', 'who@example.test');
  perform pg_temp.expect_error($q$insert into profiles (id, full_name, role) values ('c0000000-0000-0000-0000-00000000000a', 'Who', 'admin')$q$,
    '%organization_id%not-null%', 'with two companies a profile must name its company');

  -- The sign-in page shows SAN's own branding now: there is more than one company.
  perform pg_temp.check((select count(*) from get_branding()) = 0,
    'get_branding returns nothing when the database holds two companies');
end $$;

-- ---------------------------------------------------------------------------
-- Each admin fills their own company, with the same names, IDs and serials.
-- ---------------------------------------------------------------------------
create function pg_temp.fill(p_admin uuid, p_staff text, p_name text, p_make text) returns void
language plpgsql as $$
declare
  org integer;
  sales integer; lap integer; acu integer; charger integer; mouse integer;
  e1 uuid; e2 uuid; tags text[]; l1 uuid; l2 uuid; ac uuid; f bigint; v bigint; s bigint;
  pfx text;
begin
  perform pg_temp.act_as(p_admin);
  org := current_org_id();
  pfx := org::text;

  insert into departments (name) values ('Test Sales') returning id into sales;
  insert into stock_items (name) values ('Test mouse') returning id into s;
  insert into stock_movements (stock_item_id, movement_type, qty_change) values (s, 'received', 5);
  insert into import_mappings (name, header_signature, mapping) values ('Old sheet', 'tag|item', '{}');
  select id into charger from accessory_types where name = 'Charger';
  select id into mouse from accessory_types where name = 'Mouse';
  update accessory_types set stock_item_id = s where id = mouse;
  insert into vendors (name) values ('Cool Air Services') returning id into v;
  insert into employees (full_name, staff_id, department_id) values (p_name, p_staff, sales) returning id into e1;
  insert into employees (full_name, staff_id, department_id) values (p_name || ' Two', '199900000098', sales) returning id into e2;
  select id into lap from categories where tag_prefix = 'LAP';
  select id into acu from categories where tag_prefix = 'ACU';

  tags := add_assets(lap, 2, jsonb_build_object('make', p_make), array['SN-SAME-001']);
  select id into l1 from assets where asset_tag = tags[1];
  select id into l2 from assets where asset_tag = tags[2];
  tags := add_assets(acu, 1, jsonb_build_object('make', p_make, 'warranty_until', (org_today() + 5)::text)) || tags;
  select id into ac from assets where asset_tag = tags[1];
  tags := tags[2:3];

  perform issue_assets(e1, jsonb_build_array(jsonb_build_object('asset_id', l1, 'accessory_type_ids',
          jsonb_build_array(charger, mouse))), null, null, true);
  insert into fault_log (asset_id, description) values (l2, 'Hinge loose') returning id into f;
  perform record_service_job(jsonb_build_object('vendor_id', v, 'job_type', 'cleaning'),
          jsonb_build_array(jsonb_build_object('asset_id', ac, 'work_done', 'Cleaned', 'cost', 5000)));

  insert into storage.objects (bucket_id, name) values ('photos', pfx || '/assets/' || l1 || '/p.jpg');
  insert into photos (entity_type, entity_id, kind, storage_path)
  values ('asset', l1::text, 'asset', pfx || '/assets/' || l1 || '/p.jpg');
  reset role;

  insert into ids values
    ('org' || org, org), ('sales' || org, sales), ('lap' || org, lap), ('charger' || org, charger),
    ('e1_' || org, e1), ('e2_' || org, e2), ('l1_' || org, l1), ('l2_' || org, l2),
    ('ac' || org, ac), ('fault' || org, f), ('vendor' || org, v), ('stock' || org, s),
    ('tag' || org, tags[2]), ('photo' || org, pfx || '/assets/' || l1 || '/p.jpg');
end $$;

select pg_temp.fill('a0000000-0000-0000-0000-00000000000a', '200012345678', 'Tenancy A Person', 'AlphaMake');
select pg_temp.fill('b0000000-0000-0000-0000-00000000000a', '200012345678', 'Tenancy B Person', 'BravoMake');

-- A logged-out phone reports a fault on A's laptop, with a photo.
do $$
declare
  a_tag text := (select v from ids where k = 'tag' || (select v from ids where k = 'a_org'));
begin
  perform pg_temp.act_as(null);
  insert into storage.objects (bucket_id, name) values ('photos', 'reports/0a0a0a0a-1111-4222-8333-444444444444.jpg');
  perform submit_fault_report(a_tag, 'Kamal', 'Screen flickers', 'reports/0a0a0a0a-1111-4222-8333-444444444444.jpg');
  reset role;
end $$;

-- ---------------------------------------------------------------------------
-- Same names and numbers in both companies, without clashing.
-- ---------------------------------------------------------------------------
do $$
declare
  a_org integer := (select v from ids where k = 'a_org');
  b_org integer := (select v from ids where k = 'b_org');
  o integer;
begin
  foreach o in array array[a_org, b_org] loop
    perform pg_temp.check(exists (select 1 from change_log where organization_id = o and change_no = 'CHG-0001')
      and exists (select 1 from fault_log where organization_id = o and fault_no = 'FLT-0001')
      and exists (select 1 from handover_forms where organization_id = o and form_no = 'HO-0001')
      and exists (select 1 from service_jobs where organization_id = o and job_no = 'SRV-0001')
      and exists (select 1 from departments where organization_id = o and name = 'Test Sales')
      and exists (select 1 from categories where organization_id = o and tag_prefix = 'LAP')
      and exists (select 1 from employees where organization_id = o and staff_id = '200012345678')
      and exists (select 1 from assets where organization_id = o and serial_number = 'SN-SAME-001'),
      format('company %s has CHG-0001, FLT-0001, HO-0001, SRV-0001, Sales, LAP, the staff ID and the serial', o));
  end loop;
  -- A's first stock item came from seed.sql (CON-001), so its test mouse is CON-002; B's is CON-001.
  perform pg_temp.check(exists (select 1 from stock_items where organization_id = b_org and item_code = 'CON-001')
    and exists (select 1 from stock_items where organization_id = a_org and item_code = 'CON-001'),
    'both companies have CON-001');
  perform pg_temp.check((select fault_no from fault_log where organization_id = a_org and source = 'qr') = 'FLT-0002',
    'the QR report took A''s next number, not B''s');
  perform pg_temp.check((select count(*) from fault_log where organization_id = b_org and source = 'qr') = 0,
    'and nothing went to B');
  perform pg_temp.check(exists (select 1 from photos where organization_id = a_org and kind = 'report'),
    'the QR photo belongs to A');
  perform pg_temp.check((select company_name from get_public_asset((select v from ids where k = 'tag' || a_org))) =
    (select name from organizations where id = a_org), 'the QR page shows the asset''s own company');
  perform pg_temp.check((select company_name from get_public_asset((select v from ids where k = 'tag' || b_org))) = 'Tenancy B Ltd',
    'and B''s tag shows B');
  -- Tags differ by company code, so the QR URL /a/<tag> still names one asset.
  perform pg_temp.check((select count(distinct asset_tag) from assets) = (select count(*) from assets), 'tags are unique across companies');
end $$;

-- ---------------------------------------------------------------------------
-- Reading: B's admin and viewer see none of A's rows, in any table or view. A's own admin sees
-- A's rows in every table, so the sweep is not empty by accident.
-- ---------------------------------------------------------------------------
do $$
declare
  a_org integer := (select v from ids where k = 'a_org');
  b_org integer := (select v from ids where k = 'b_org');
  r record;
  u uuid;
  vw text;
  n bigint;
  hit boolean;
begin
  perform pg_temp.act_as('a0000000-0000-0000-0000-00000000000a');
  for r in select * from pg_temp.visible(a_org) loop
    perform pg_temp.check(r.n > 0, format('A''s admin sees A''s rows in %s (the sweep has something to find)', r.tbl));
  end loop;
  hit := false;
  for vw in select viewname from pg_views where schemaname = 'public' loop
    execute format('select count(*) from public.%I v where to_jsonb(v)::text ~ %L', vw, 'AlphaMake|Tenancy A') into n;
    hit := hit or n > 0;
  end loop;
  perform pg_temp.check(hit, 'A''s admin sees A''s data in the views (the view sweep has something to find)');
  reset role;

  foreach u in array array['b0000000-0000-0000-0000-00000000000a', 'b0000000-0000-0000-0000-00000000000b']::uuid[] loop
    perform pg_temp.act_as(u);
    for r in select * from pg_temp.visible(a_org) loop
      perform pg_temp.check(r.n = 0, format('%s of B sees none of A''s rows in %s (saw %s)',
        case when u::text like '%a' then 'the admin' else 'the viewer' end, r.tbl, r.n));
    end loop;
    for vw in select viewname from pg_views where schemaname = 'public' loop
      execute format('select count(*) from public.%I v where to_jsonb(v)::text ~ %L', vw, 'AlphaMake|Tenancy A|BGE-') into n;
      perform pg_temp.check(n = 0, format('B sees nothing of A in view %s', vw));
    end loop;
    perform pg_temp.check((select active_total from v_dashboard) = 3, 'B''s dashboard counts only B''s three assets');
    perform pg_temp.check((select count(*) from organizations) = 1 and (select id from organizations) = b_org,
      'B reads only its own company row');
    perform pg_temp.check((select count(*) from profiles where organization_id <> b_org) = 0, 'B lists only B''s users');
    perform pg_temp.check((select reminder_window_days from organizations) is not null, 'B reads its own settings');
    perform pg_temp.check((select count(*) from storage.objects where bucket_id = 'photos'
                            and name in ((select v from ids where k = 'photo' || a_org),
                                         'reports/0a0a0a0a-1111-4222-8333-444444444444.jpg')) = 0,
      'B cannot read A''s photo or A''s QR upload');
    perform pg_temp.check((select count(*) from storage.objects where bucket_id = 'photos') = 1,
      'B lists only its own photo');
    perform pg_temp.check(company_code_locked(), 'B''s code is locked by B''s own assets');
    reset role;
  end loop;

  -- A's viewer does see A's QR photo: it belongs to A once the report is in.
  perform pg_temp.act_as('a0000000-0000-0000-0000-00000000000b');
  perform pg_temp.check((select count(*) from storage.objects
                         where name = 'reports/0a0a0a0a-1111-4222-8333-444444444444.jpg') = 1,
    'A''s viewer sees A''s QR photo');
  reset role;
end $$;

-- ---------------------------------------------------------------------------
-- Writing: B's admin cannot add rows to A, change A's rows, move its own rows to A, or link
-- its rows to A's.
-- ---------------------------------------------------------------------------
do $$
declare
  a_org integer := (select v from ids where k = 'a_org');
  b_org integer := (select v from ids where k = 'b_org');
  a text; n int;
  before_a text;
begin
  select string_agg(format('%s=%s', v.tbl, v.n), ',' order by v.tbl) into before_a from pg_temp.visible(a_org) v;

  perform pg_temp.act_as('b0000000-0000-0000-0000-00000000000a');

  -- Rows aimed at A.
  perform pg_temp.expect_error(format($q$insert into departments (organization_id, name) values (%s, 'Sneaky')$q$, a_org), '%row-level security%', 'B cannot add a department to A');
  perform pg_temp.expect_error(format($q$insert into categories (organization_id, name, tag_prefix) values (%s, 'Sneaky', 'SNK')$q$, a_org), '%row-level security%', 'B cannot add a category to A');
  perform pg_temp.expect_error(format($q$insert into vendors (organization_id, name) values (%s, 'Sneaky')$q$, a_org), '%row-level security%', 'B cannot add a vendor to A');
  perform pg_temp.expect_error(format($q$insert into stock_items (organization_id, name) values (%s, 'Sneaky')$q$, a_org), '%row-level security%', 'B cannot add a stock item to A');
  perform pg_temp.expect_error(format($q$insert into accessory_types (organization_id, name) values (%s, 'Sneaky')$q$, a_org), '%row-level security%', 'B cannot add an accessory type to A');
  perform pg_temp.expect_error(format($q$insert into employees (organization_id, full_name, staff_id) values (%s, 'Sneaky', '199900000099')$q$, a_org), '%row-level security%', 'B cannot add a person to A');
  perform pg_temp.expect_error(format($q$insert into service_jobs (organization_id, job_type) values (%s, 'repair')$q$, a_org), '%row-level security%', 'B cannot add a service job to A');
  perform pg_temp.expect_error(format($q$insert into photos (organization_id, entity_type, entity_id, kind, storage_path) values (%s, 'asset', 'x', 'asset', '%s/assets/x/y.jpg')$q$, a_org, a_org), '%row-level security%', 'B cannot add a photo row to A');
  perform pg_temp.expect_error(format($q$insert into fault_log (organization_id, asset_id, description) values (%s, %L, 'Sneaky')$q$, a_org, (select v from ids where k = 'l1_' || a_org)), '%row-level security%', 'B cannot add a fault to A');
  perform pg_temp.expect_error(format($q$insert into stock_movements (organization_id, stock_item_id, movement_type, qty_change) values (%s, %s, 'received', 1)$q$, a_org, (select v from ids where k = 'stock' || a_org)), 'Unknown stock item%', 'B cannot move A''s stock (it does not exist for B)');
  perform pg_temp.expect_error(format($q$insert into service_lines (organization_id, job_id, asset_id, work_done) values (%s, 1, %L, 'x')$q$, a_org, (select v from ids where k = 'ac' || a_org)), '%row-level security%', 'B cannot add a service line to A');

  -- Changing A's rows: nothing matches.
  update departments set name = 'Hacked' where organization_id = a_org; get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'B cannot rename A''s departments');
  update employees set full_name = 'Hacked' where organization_id = a_org; get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'B cannot change A''s people');
  update assets set notes = 'Hacked' where organization_id = a_org; get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'B cannot change A''s assets');
  update fault_log set status = 'closed' where organization_id = a_org; get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'B cannot close A''s faults');
  update organizations set name = 'Hacked' where id = a_org; get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'B cannot change A''s settings');
  delete from vendors where organization_id = a_org; get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'B cannot delete A''s vendors');

  -- Moving its own rows to A.
  perform pg_temp.expect_error(format('update departments set organization_id = %s where organization_id = %s', a_org, b_org),
    '%never moves to another company%', 'a row never moves company');
  perform pg_temp.expect_error(format('update assets set organization_id = %s where organization_id = %s', a_org, b_org),
    '%never moves to another company%', 'an asset never moves company');

  -- Linking its own rows to A's: the two-column keys refuse it.
  perform pg_temp.expect_error(format($q$insert into employees (full_name, staff_id, department_id) values ('Link', 'LINK-1', %s)$q$, (select v from ids where k = 'sales' || a_org)),
    '%foreign key%', 'B''s person cannot be in A''s department');
  perform pg_temp.expect_error(format($q$insert into fault_log (asset_id, description) values (%L, 'Link')$q$, (select v from ids where k = 'l1_' || a_org)),
    '%foreign key%', 'B''s fault cannot be on A''s asset');
  perform pg_temp.expect_error(format($q$update fault_log set vendor_id = %s where organization_id = %s$q$, (select v from ids where k = 'vendor' || a_org), b_org),
    '%foreign key%', 'B''s fault cannot name A''s vendor');
  perform pg_temp.expect_error(format($q$update accessory_types set stock_item_id = %s where organization_id = %s$q$, (select v from ids where k = 'stock' || a_org), b_org),
    '%foreign key%', 'B''s accessory cannot take A''s stock');
  perform pg_temp.expect_error(format($q$update assets set supplier_id = %s where organization_id = %s$q$, (select v from ids where k = 'vendor' || a_org), b_org),
    '%foreign key%', 'B''s asset cannot name A''s supplier');
  perform pg_temp.expect_error(format($q$insert into stock_movements (stock_item_id, movement_type, qty_change) values (%s, 'received', 1)$q$, (select v from ids where k = 'stock' || a_org)),
    'Unknown stock item%', 'B cannot receive into A''s stock item');
  perform pg_temp.expect_error(format($q$insert into photos (entity_type, entity_id, kind, storage_path) values ('asset', 'x', 'asset', %L)$q$, (select v from ids where k = 'photo' || a_org)),
    '%row-level security%', 'B cannot point a photo row at A''s file');

  reset role;
  select string_agg(format('%s=%s', v.tbl, v.n), ',' order by v.tbl) into a from pg_temp.visible(a_org) v;
  perform pg_temp.check(a = before_a, 'A''s rows are exactly as they were');
end $$;

-- ---------------------------------------------------------------------------
-- The write RPCs: B's admin calling them with A's ids gets "Unknown ...", the same answer as an
-- id that does not exist. B's viewer gets "not allowed".
-- ---------------------------------------------------------------------------
do $$
declare
  a_org integer := (select v from ids where k = 'a_org');
  b_org integer := (select v from ids where k = 'b_org');
  a_l1 text := (select v from ids where k = 'l1_' || a_org);
  a_l2 text := (select v from ids where k = 'l2_' || a_org);
  a_ac text := (select v from ids where k = 'ac' || a_org);
  a_e1 text := (select v from ids where k = 'e1_' || a_org);
  a_e2 text := (select v from ids where k = 'e2_' || a_org);
  b_l2 text := (select v from ids where k = 'l2_' || b_org);
  b_ac text := (select v from ids where k = 'ac' || b_org);
  b_e1 text := (select v from ids where k = 'e1_' || b_org);
  b_e2 text := (select v from ids where k = 'e2_' || b_org);
  before_a text;
  after_a text;
begin
  select string_agg(format('%s=%s', v.tbl, v.n), ',' order by v.tbl) into before_a from pg_temp.visible(a_org) v;
  perform pg_temp.act_as('b0000000-0000-0000-0000-00000000000a');

  perform pg_temp.expect_error(format('select next_asset_tag(%s::integer)', (select v from ids where k = 'lap' || a_org)), 'Unknown category%', 'next_asset_tag on A''s category');
  perform pg_temp.expect_error(format('select add_assets(%s::integer, 1)', (select v from ids where k = 'lap' || a_org)), 'Unknown or inactive category%', 'add_assets in A''s category');
  perform pg_temp.expect_error(format($q$select add_assets(%s::integer, 1, '{"department_id": %s}')$q$, (select v from ids where k = 'lap' || b_org), (select v from ids where k = 'sales' || a_org)), 'Unknown department%', 'add_assets into A''s department');
  perform pg_temp.expect_error(format($q$select add_assets(%s::integer, 1, '{"supplier_id": %s}')$q$, (select v from ids where k = 'lap' || b_org), (select v from ids where k = 'vendor' || a_org)), 'Unknown supplier%', 'add_assets from A''s supplier');

  perform pg_temp.expect_error(format($q$select issue_assets(%L, '[{"asset_id": "%s"}]')$q$, a_e2, b_l2), 'Unknown employee%', 'issue to A''s person');
  perform pg_temp.expect_error(format($q$select issue_assets(%L, '[{"asset_id": "%s"}]')$q$, b_e2, a_l2), 'Unknown asset%', 'issue A''s laptop');
  perform pg_temp.expect_error(format($q$select issue_assets(%L, '[{"asset_id": "%s", "accessory_type_ids": [%s]}]')$q$, b_e2, b_l2, (select v from ids where k = 'charger' || a_org)), 'Unknown accessory%', 'issue with A''s accessory');
  perform pg_temp.expect_error(format($q$select return_assets('[{"asset_id": "%s"}]')$q$, a_l1), 'Unknown asset%', 'return A''s laptop');
  perform pg_temp.expect_error(format('select transfer_assets(%L, %L, array[%L]::uuid[])', a_e1, b_e2, a_l1), 'Unknown employee (from)%', 'transfer from A''s person');
  perform pg_temp.expect_error(format('select transfer_assets(%L, %L, array[%L]::uuid[])', b_e1, a_e2, a_l1), 'Unknown employee (to)%', 'transfer to A''s person');
  perform pg_temp.expect_error(format('select transfer_assets(%L, %L, array[%L]::uuid[])', b_e1, b_e2, a_l1), 'One or more assets were not found%', 'transfer A''s laptop');
  perform pg_temp.expect_error(format($q$select change_asset_status(%L, 'lost_stolen', 'x')$q$, a_l2), 'Unknown asset%', 'change A''s status');
  perform pg_temp.expect_error(format('select change_asset_department(%L, null)', a_ac), 'Unknown asset%', 'change A''s department');
  perform pg_temp.expect_error(format('select change_asset_department(%L, %s::integer)', b_ac, (select v from ids where k = 'sales' || a_org)), 'Unknown department%', 'move B''s AC into A''s department');
  perform pg_temp.expect_error(format($q$select set_asset_accessories(%L, '{}')$q$, a_l1), 'Unknown asset%', 'correct A''s accessories');
  perform pg_temp.expect_error(format($q$select set_asset_accessories(%L, array[%s]::integer[])$q$, b_l2, (select v from ids where k = 'charger' || a_org)), 'Unknown accessory%', 'give B''s laptop A''s accessory');
  perform pg_temp.expect_error(format($q$select retire_asset(%L, 'x')$q$, a_l2), 'Unknown asset%', 'retire A''s laptop');
  perform pg_temp.expect_error(format($q$select dispose_asset(%L, 'x')$q$, a_l2), 'Unknown asset%', 'dispose of A''s laptop');
  perform pg_temp.expect_error(format('select send_for_repair(%L)', a_l2), 'Unknown asset%', 'send A''s laptop for repair');
  perform pg_temp.expect_error(format('select send_for_repair(%L, null, %s)', b_l2, (select v from ids where k = 'vendor' || a_org)), 'Unknown vendor%', 'send to A''s vendor');
  perform pg_temp.expect_error(format('select send_for_repair(%L, %s)', b_l2, (select v from ids where k = 'fault' || a_org)), 'That fault is not an open fault%', 'send with A''s fault');
  perform pg_temp.expect_error(format($q$select back_from_repair(%L, 'good')$q$, a_l2), 'Unknown asset%', 'bring back A''s laptop');
  perform pg_temp.expect_error(format($q$select record_service_job('{"job_type": "repair"}', '[{"asset_id": "%s", "work_done": "x"}]')$q$, a_ac), 'Unknown asset%', 'service A''s AC');
  perform pg_temp.expect_error(format($q$select record_service_job('{"vendor_id": %s}', '[{"asset_id": "%s", "work_done": "x"}]')$q$, (select v from ids where k = 'vendor' || a_org), b_ac), 'Unknown vendor%', 'a job with A''s vendor');
  perform pg_temp.expect_error(format($q$select record_service_job('{}', '[{"asset_id": "%s", "work_done": "x", "fault_id": %s}]')$q$, b_ac, (select v from ids where k = 'fault' || a_org)), 'Fault % is not on%', 'close A''s fault in B''s job');
  perform pg_temp.expect_error(format($q$select import_workbook('{"assets": [{"asset_tag": "%s", "category": "Laptop"}]}')$q$, (select v from ids where k = 'tag' || a_org)),
    '%does not start with your company code%', 'an import cannot reach A''s tag');
  perform pg_temp.check((import_workbook(jsonb_build_object('employees', jsonb_build_array(
      jsonb_build_object('full_name', 'Imported', 'staff_id', '200012345678', 'department', 'Test Sales')))) ->> 'employees')::int = 1,
    'an import with A''s staff ID only touches B''s own person');
  perform pg_temp.check((select full_name from employees where staff_id = '200012345678') = 'Imported', 'B''s own person was updated');
  perform pg_temp.expect_error($q$select create_organization('Mine', 'Mine', 'MINE')$q$, '%permission denied%', 'an admin cannot make companies');
  reset role;

  perform pg_temp.act_as('b0000000-0000-0000-0000-00000000000b');
  perform pg_temp.expect_error(format($q$select retire_asset(%L, 'x')$q$, b_l2), '%not allowed%', 'B''s viewer cannot run actions');
  perform pg_temp.expect_error(format($q$select retire_asset(%L, 'x')$q$, a_l2), '%not allowed%', 'nor on A''s ids');
  reset role;

  select string_agg(format('%s=%s', v.tbl, v.n), ',' order by v.tbl) into after_a from pg_temp.visible(a_org) v;
  perform pg_temp.check(after_a = before_a, 'A''s rows are exactly as they were after B''s calls');
  perform pg_temp.check((select full_name from employees where organization_id = a_org and staff_id = '200012345678') = 'Tenancy A Person',
    'A''s person with the same staff ID is untouched');
end $$;

-- ---------------------------------------------------------------------------
-- Storage: B cannot write into A's folder, or claim A's logo.
-- ---------------------------------------------------------------------------
do $$
declare
  a_org integer := (select v from ids where k = 'a_org');
  b_org integer := (select v from ids where k = 'b_org');
  n int;
begin
  insert into storage.objects (bucket_id, name) values ('branding', a_org || '/logo/0b6c1f2e-3a4d-4e5f-8a9b-0c1d2e3f4a5b.png');
  perform pg_temp.act_as('b0000000-0000-0000-0000-00000000000a');
  perform pg_temp.expect_error(format($q$insert into storage.objects (bucket_id, name) values ('photos', '%s/assets/x/y.jpg')$q$, a_org),
    '%row-level security%', 'B cannot upload into A''s photo folder');
  perform pg_temp.expect_error(format($q$insert into storage.objects (bucket_id, name) values ('branding', '%s/logo/1b6c1f2e-3a4d-4e5f-8a9b-0c1d2e3f4a5b.png')$q$, a_org),
    '%row-level security%', 'B cannot upload into A''s logo folder');
  perform pg_temp.expect_error(format($q$update organizations set logo_path = '%s/logo/0b6c1f2e-3a4d-4e5f-8a9b-0c1d2e3f4a5b.png'$q$, a_org),
    '%upload the logo first%', 'B cannot use A''s logo');
  insert into storage.objects (bucket_id, name) values ('branding', b_org || '/logo/2b6c1f2e-3a4d-4e5f-8a9b-0c1d2e3f4a5b.png');
  update organizations set logo_path = b_org || '/logo/2b6c1f2e-3a4d-4e5f-8a9b-0c1d2e3f4a5b.png';
  get diagnostics n = row_count;
  perform pg_temp.check(n = 1, 'B sets a logo from its own folder');
  update storage.objects set name = 'x.jpg' where bucket_id = 'photos'; get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'B cannot rename any file');
  delete from storage.objects where bucket_id = 'photos'; get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'B cannot delete any file');
  reset role;
end $$;

-- ---------------------------------------------------------------------------
-- Logged out: the QR page and report touch only the asset's own company, and the limits are
-- counted per company.
-- ---------------------------------------------------------------------------
do $$
declare
  a_org integer := (select v from ids where k = 'a_org');
  b_org integer := (select v from ids where k = 'b_org');
  a_tag text := (select v from ids where k = 'tag' || a_org);
  b_tag text := (select v from ids where k = 'tag' || b_org);
  no text;
begin
  update organizations set report_rate_limit_total = 1 where id = a_org;  -- A already had one this hour
  perform pg_temp.act_as(null);
  perform pg_temp.expect_error(format($q$select submit_fault_report(%L, 'Nimal', 'Battery dies fast')$q$, a_tag),
    'Too many reports right now%', 'A''s hourly limit is reached');
  no := submit_fault_report(b_tag, 'Nimal', 'Battery dies fast');
  perform pg_temp.check(no = 'FLT-0002', 'B''s reports are counted on their own (A''s busy hour does not block B)');
  reset role;
  perform pg_temp.check((select organization_id from fault_log where source = 'qr' and fault_no = no and organization_id = b_org) = b_org,
    'the report went to B');
  perform pg_temp.check((select date_reported from fault_log where organization_id = b_org and fault_no = no) = _org_today(b_org),
    'dated in B''s own timezone');
  perform pg_temp.check((select count(*) from audit_log where table_name = 'fault_log' and organization_id = b_org
                          and new_data ->> 'fault_no' = no) = 1, 'the audit log records the report under B');
end $$;

-- ---------------------------------------------------------------------------
-- Phase 5: two demo sandboxes beside A and B. Neither sees the other, A or B, nor they it.
-- ---------------------------------------------------------------------------
update private.instance_settings set demo_enabled = true;
insert into auth.users (id, is_anonymous) values
  ('d0000000-0000-0000-0000-000000000001', true), ('d0000000-0000-0000-0000-000000000002', true);

do $$
declare
  a_org integer := (select v::int from ids where k = 'a_org');
  b_org integer := (select v::int from ids where k = 'b_org');
  s1 integer; s2 integer; v record;
begin
  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000001');
  s1 := start_demo('filled');
  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000002');
  s2 := start_demo('empty');
  for v in select * from pg_temp.visible(a_org) union all select * from pg_temp.visible(b_org)
           union all select * from pg_temp.visible(s1) loop
    perform pg_temp.check(v.n = 0, format('sandbox 2 sees no %s of A, B or sandbox 1', v.tbl));
  end loop;
  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000001');
  for v in select * from pg_temp.visible(a_org) union all select * from pg_temp.visible(b_org)
           union all select * from pg_temp.visible(s2) loop
    perform pg_temp.check(v.n = 0, format('sandbox 1 sees no %s of A, B or sandbox 2', v.tbl));
  end loop;
  perform pg_temp.act_as('b0000000-0000-0000-0000-00000000000a');
  for v in select * from pg_temp.visible(s1) union all select * from pg_temp.visible(s2) loop
    perform pg_temp.check(v.n = 0, format('B sees no %s of either sandbox', v.tbl));
  end loop;
  perform pg_temp.act_as('a0000000-0000-0000-0000-00000000000a');
  for v in select * from pg_temp.visible(s1) union all select * from pg_temp.visible(s2) loop
    perform pg_temp.check(v.n = 0, format('A sees no %s of either sandbox', v.tbl));
  end loop;
  reset role;
end $$;

-- ---------------------------------------------------------------------------
-- Catalogue: every table in public carries a not-null organization_id (organizations is the
-- company itself) and has RLS on, every policy compares with current_org_id() (except "read
-- your own profile"), and every foreign key between company tables has two columns.
-- ---------------------------------------------------------------------------
do $$
declare
  r record;
begin
  for r in select c.oid, c.relname, c.relrowsecurity from pg_class c
           where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' loop
    perform pg_temp.check(r.relrowsecurity, format('%s has RLS enabled', r.relname));
    if r.relname <> 'organizations' then
      perform pg_temp.check(exists (select 1 from pg_attribute a where a.attrelid = r.oid
                                      and a.attname = 'organization_id' and a.attnotnull),
        format('%s has a not-null organization_id', r.relname));
    end if;
    perform pg_temp.check(exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = r.relname),
      format('%s has policies', r.relname));
  end loop;

  for r in select tablename, policyname, coalesce(qual, '') || coalesce(with_check, '') as expr
           from pg_policies where schemaname = 'public' loop
    perform pg_temp.check(r.expr like '%current_org_id()%' or r.policyname = 'profiles_select_own',
      format('policy %s on %s uses current_org_id()', r.policyname, r.tablename));
  end loop;

  for r in select conrelid::regclass as tbl, conname, cardinality(conkey) as cols, confrelid::regclass as ref
           from pg_constraint
           where contype = 'f' and connamespace = 'public'::regnamespace
             and confrelid in (select oid from pg_class where relnamespace = 'public'::regnamespace)
             and confrelid <> 'public.organizations'::regclass loop
    perform pg_temp.check(r.cols = 2, format('foreign key %s on %s -> %s has two columns', r.conname, r.tbl, r.ref));
  end loop;

  perform pg_temp.check(not has_function_privilege('authenticated', 'public.create_organization(text, text, text, text)', 'execute')
    and not has_function_privilege('anon', 'public.create_organization(text, text, text, text)', 'execute'),
    'only the database owner makes companies');
end $$;

do $$ begin raise notice 'Tenancy: all checks passed (two companies, walled off).'; end $$;

rollback;
