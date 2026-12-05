-- Behaviour tests for import_workbook (docs/BUILD_PLAN.md -> Spec: workbook import).
--
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/import.sql
--
-- One transaction, rolled back at the end. Fake people and NIDs only.

begin;

-- The company this suite was written for: BGE- tags, NIC numbers, Colombo time.
update public.organizations set company_code = 'BGE', staff_id_type = 'sri_lanka_nic', timezone = 'Asia/Colombo';

create function pg_temp.check(p_ok boolean, p_label text) returns void language plpgsql as $$
begin
  if p_ok is not true then raise exception 'FAIL: %', p_label; end if;
end $$;

create function pg_temp.expect_error(p_sql text, p_like text, p_label text) returns void
language plpgsql as $$
begin
  execute p_sql;
  raise exception 'FAIL: % -- expected an error like "%", got none', p_label, p_like;
exception when others then
  if sqlerrm like 'FAIL:%' then raise; end if;
  if sqlerrm not ilike p_like then
    raise exception 'FAIL: % -- expected "%", got "%"', p_label, p_like, sqlerrm;
  end if;
end $$;

grant execute on function pg_temp.check(boolean, text), pg_temp.expect_error(text, text, text)
  to anon, authenticated;

insert into auth.users (id, email) values
  ('a0000000-0000-0000-0000-000000000001', 'admin@example.test'),
  ('a0000000-0000-0000-0000-000000000002', 'viewer@example.test');
insert into public.profiles (id, full_name, role) values
  ('a0000000-0000-0000-0000-000000000001', 'Test Admin', 'admin'),
  ('a0000000-0000-0000-0000-000000000002', 'Test Viewer', 'viewer');

-- What the company already has before importing. The suite makes its own, so it does not
-- depend on what supabase/seed.sql holds.
insert into public.departments (name) values ('Test Travel');
insert into public.stock_items (name) values ('Test mouse');

do $$
declare
  admin_id  uuid := 'a0000000-0000-0000-0000-000000000001';
  viewer_id uuid := 'a0000000-0000-0000-0000-000000000002';
  payload   jsonb := $j$
  {
    "categories": [{"name": "Laptop", "tag_prefix": "LAP"}, {"name": "Headset", "tag_prefix": "HST"}],
    "employees": [
      {"full_name": "Test Person One", "staff_id": "200012345678", "department": "Test Travel"}
    ],
    "assets": [
      {"asset_tag": "BGE-LAP-007", "category": "Laptop", "make": "Dell", "model": "Latitude 5400",
       "serial_number": "SN-AAA", "status": "in_use", "condition": "good", "staff_id": "200012345678",
       "department": "Test Travel", "date_assigned": "2026-10-01",
       "specification": "i7 / 8GB", "accessories_note": null, "notes": null,
       "accessories": ["Charger", "Mouse"]},
      {"asset_tag": "BGE-HST-001", "category": "Headset", "make": "Jabra", "model": null,
       "serial_number": null, "status": "spare", "condition": "new", "staff_id": null,
       "department": null, "date_assigned": null, "specification": null,
       "accessories_note": null, "notes": "model to confirm", "accessories": []}
    ],
    "change_log": [
      {"change_no": "CHG-0009", "change_date": "2026-10-01", "asset_tag": "BGE-LAP-007",
       "change_type": "issued", "to_staff_id": "200012345678",
       "from_text": null, "to_text": null, "reason": "recorded during inventory setup"},
      {"change_no": "CHG-0004", "change_date": "2026-09-15", "asset_tag": "BGE-HST-001",
       "change_type": "location_changed", "to_staff_id": null,
       "from_text": "Store room", "to_text": "Training room", "reason": "from an older workbook"}
    ],
    "faults": [
      {"fault_no": "FLT-0001", "asset_tag": "BGE-LAP-007", "date_reported": "2026-10-01",
       "reported_by_staff_id": null, "reported_by_name": "Front Desk Visitor",
       "description": "nuts are on loose", "action_taken": "fix by supplier (test supplier)",
       "vendor": "Test Supplier", "cost": 0, "status": "closed", "date_closed": "2026-10-01",
       "under_warranty": false, "remarks": null},
      {"fault_no": "FLT-0003", "asset_tag": "BGE-HST-001", "date_reported": "2026-10-02",
       "reported_by_staff_id": "200012345678", "reported_by_name": null,
       "description": "Mic crackles", "action_taken": null, "vendor": null, "cost": 0,
       "status": "open", "date_closed": null, "under_warranty": false,
       "remarks": "check cable"}
    ],
    "stock": [
      {"name": "test mouse", "reorder_level": 10, "qty_received": 30, "qty_issued": 22}
    ]
  }
  $j$;
  r record;
  res jsonb;
begin
  -- A viewer cannot import.
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', viewer_id::text, true);
  perform pg_temp.expect_error(format('select import_workbook(%L::jsonb)', payload),
    'not allowed', 'viewer cannot import');
  reset role;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', admin_id::text, true);

  res := import_workbook(payload);
  perform pg_temp.check((res ->> 'assets')::int = 2, 'two assets imported');
  perform pg_temp.check((res ->> 'employees')::int = 1, 'one person imported');
  perform pg_temp.check((res ->> 'faults')::int = 2 and (res ->> 'stock_items')::int = 1,
    'faults and opening stock counted');

  -- The asset is In Use with its person, which a direct insert could never do.
  select * into r from assets where asset_tag = 'BGE-LAP-007';
  perform pg_temp.check(r.status = 'in_use', 'imported as In Use');
  perform pg_temp.check(r.assigned_employee_id = (select id from employees where staff_id = '200012345678'),
    'holder set from the NID');
  perform pg_temp.check(r.date_assigned = '2026-10-01', 'date kept');
  perform pg_temp.check(r.department_id = (select id from departments where name = 'Test Travel'),
    'department matched by name');
  perform pg_temp.check(
    (select count(*) from asset_accessories where asset_id = r.id) = 2, 'accessories ticked');

  -- The workbook's own change number and date are kept, with no extra rows invented.
  perform pg_temp.check((select count(*) from change_log) = 2, 'only the workbook rows');
  select * into r from change_log where change_no = 'CHG-0009';
  perform pg_temp.check(r.change_date = '2026-10-01', 'change date kept');
  perform pg_temp.check(r.to_employee_id is not null, 'To resolved to the real holder');
  select * into r from change_log where change_no = 'CHG-0004';
  perform pg_temp.check(r.change_type = 'location_changed' and r.from_text = 'Store room'
    and r.to_text = 'Training room', 'an old Location Changed row comes in as text');

  -- Faults keep their FLT numbers; the supplier in the row becomes a vendor.
  select * into r from fault_log where fault_no = 'FLT-0001';
  perform pg_temp.check(r.vendor_id = (select id from vendors where name = 'Test Supplier'), 'vendor linked');
  perform pg_temp.check(r.status = 'closed' and r.date_closed = '2026-10-01' and r.cost = 0
    and r.under_warranty = false, 'FLT-0001 closed, cost 0, not under warranty');
  perform pg_temp.check(r.action_taken = 'fix by supplier (test supplier)', 'action text kept');
  perform pg_temp.check(r.reported_by_name = 'Front Desk Visitor' and r.reported_by_employee_id is null,
    'an unknown reporter keeps the typed name');
  perform pg_temp.check(r.holder_employee_id = (select id from employees where staff_id = '200012345678'),
    'holder filled in from the asset');
  select * into r from fault_log where fault_no = 'FLT-0003';
  perform pg_temp.check(r.reported_by_employee_id = (select id from employees where staff_id = '200012345678')
    and r.status = 'open' and r.date_closed is null and r.holder_employee_id is null, 'FLT-0003 open, reporter matched');

  -- Consumables: the stock item, its reorder level, and the opening balance as two movements.
  select * into r from stock_items where lower(name) = 'test mouse';
  perform pg_temp.check(r.qty_on_hand = 8 and r.reorder_level = 10, 'opening stock 30 - 22 = 8, reorder at 10');
  perform pg_temp.check((select count(*) from stock_items where lower(name) = 'test mouse') = 1,
    'matched the existing item by name');
  perform pg_temp.check((select array_agg(qty_change order by id) from stock_movements
                         where reference = 'Opening balance from Excel') = array[30, -22],
    'received 30 then issued 22');

  -- The tag counter and the CHG sequence move past what was imported.
  perform pg_temp.check((select next_tag_number from categories where tag_prefix = 'LAP') = 8,
    'next laptop tag is 008');
  perform pg_temp.check((select next_tag_number from categories where tag_prefix = 'HST') = 2,
    'next headset tag is 002');
  -- The app never touches the sequence itself (authenticated has no rights on it), so read it
  -- as the owner.
  reset role;
  -- Sequences never roll back, so assert "past the workbook", not an exact number.
  perform pg_temp.check((select next_no from org_counters where kind = 'change' and organization_id = (select min(id) from organizations)) > 9, 'the next change number is past CHG-0009');
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', admin_id::text, true);

  -- A vendor set in the app survives a re-run whose row leaves it blank.
  update fault_log set vendor_id = (select id from vendors where name = 'Test Supplier')
  where fault_no = 'FLT-0003';

  -- Running it again changes nothing and duplicates nothing.
  res := import_workbook(payload);
  perform pg_temp.check((select count(*) from fault_log) = 2, 'no duplicate faults');
  perform pg_temp.check((select count(*) from vendors where name = 'Test Supplier') = 1, 'no duplicate vendor');
  perform pg_temp.check((select vendor_id from fault_log where fault_no = 'FLT-0003')
    = (select id from vendors where name = 'Test Supplier'), 'a vendor set in the app is kept');
  perform pg_temp.check((res ->> 'stock_items')::int = 0
    and (select count(*) from stock_movements) = 2
    and (select qty_on_hand from stock_items where lower(name) = 'test mouse') = 8,
    'opening stock is written once');
  perform pg_temp.check((select count(*) from assets) = 2, 'no duplicate assets');
  perform pg_temp.check((select count(*) from employees) = 1, 'no duplicate people');
  perform pg_temp.check((select count(*) from change_log) = 2, 'no duplicate change rows');
  perform pg_temp.check((select next_tag_number from categories where tag_prefix = 'LAP') = 8,
    'the tag counter does not jump on a re-run');
  perform pg_temp.check(
    (select count(*) from asset_accessories where asset_id =
       (select id from assets where asset_tag = 'BGE-LAP-007')) = 2, 'accessories not duplicated');

  -- After the import the ordinary rules are back: no direct movement changes.
  perform pg_temp.expect_error(
    $q$update assets set status = 'spare' where asset_tag = 'BGE-LAP-007'$q$,
    '%only through the Issue%', 'the guard is back on after importing');

  -- And the app's own actions carry on from the imported numbers.
  perform return_assets(jsonb_build_array(jsonb_build_object(
    'asset_id', (select id from assets where asset_tag = 'BGE-LAP-007'))));
  perform pg_temp.check(
    (select regexp_replace(change_no, '\D', '', 'g')::int from change_log order by id desc limit 1) > 9,
    'the next real change number does not clash with the workbook');
  insert into fault_log (asset_id, description)
  values ((select id from assets where asset_tag = 'BGE-HST-001'), 'New fault after import');
  perform pg_temp.check(
    (select regexp_replace(fault_no, '\D', '', 'g')::int from fault_log order by id desc limit 1) > 3,
    'the next fault number does not clash with the workbook');

  reset role;
  raise notice 'import_workbook: all checks passed.';
end;
$$;

rollback;
