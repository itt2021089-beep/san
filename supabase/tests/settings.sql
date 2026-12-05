-- The database follows the company settings (phase 1 step 4): tags from the company code, the
-- code locked after the first asset, the staff ID checked by the company's ID type, and
-- org_today() in the company's timezone.
--
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/settings.sql
--
-- One transaction, rolled back. Fake people and fake IDs only.

begin;

create function pg_temp.act_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
  if p_user is null then set local role anon; else set local role authenticated; end if;
end $$;

create function pg_temp.check(p_ok boolean, p_label text) returns void language plpgsql as $$
begin
  if p_ok is not true then raise exception 'FAIL: %', p_label; end if;
end $$;

create function pg_temp.expect_error(p_sql text, p_like text, p_label text) returns void language plpgsql as $$
declare
  msg text;
begin
  begin
    execute p_sql;
  exception when others then
    msg := sqlerrm;
  end;
  if msg is null then raise exception 'FAIL: % -- no error', p_label; end if;
  if msg not like p_like then
    raise exception 'FAIL: % -- expected an error like "%", got "%"', p_label, p_like, msg;
  end if;
end $$;

grant execute on function pg_temp.act_as(uuid), pg_temp.check(boolean, text),
  pg_temp.expect_error(text, text, text) to anon, authenticated;

insert into auth.users (id, email) values
  ('e0000000-0000-0000-0000-000000000001', 'admin@example.test'),
  ('e0000000-0000-0000-0000-000000000002', 'viewer@example.test');
insert into public.profiles (id, full_name, role) values
  ('e0000000-0000-0000-0000-000000000001', 'Test Admin', 'admin'),
  ('e0000000-0000-0000-0000-000000000002', 'Test Viewer', 'viewer');

do $$
declare
  admin_id  uuid := 'e0000000-0000-0000-0000-000000000001';
  viewer_id uuid := 'e0000000-0000-0000-0000-000000000002';
  lap smallint := (select id from categories where tag_prefix = 'LAP');
  tags text[];
  e1 uuid;
  -- 23:30 UTC on 28/11/2026: still the 28th in London, already the 29th in Colombo (+05:30).
  late timestamptz := '2026-11-28 23:30:00+00';
begin
  -- ---- Nothing left of Phoenix's fixed values -----------------------------------------------
  perform pg_temp.check(not exists (
      select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.prosrc ~ 'Asia/Colombo|PBS-'),
    'no function in public has an Asia/Colombo or PBS- literal');
  perform pg_temp.check(not exists (
      select 1 from pg_views where schemaname = 'public' and definition ~ 'Asia/Colombo|PBS-'),
    'no view in public has an Asia/Colombo or PBS- literal');
  perform pg_temp.check(not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and column_default ~ 'Asia/Colombo'),
    'no column default has an Asia/Colombo literal');
  perform pg_temp.check(not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'employees' and column_name = 'nid'),
    'employees.nid is now staff_id');

  -- ---- Timezone ---------------------------------------------------------------------------
  update organizations set timezone = 'Europe/London';
  perform pg_temp.check(org_today(late) = date '2026-11-28', 'org_today in Europe/London near midnight');
  update organizations set timezone = 'Asia/Colombo';
  perform pg_temp.check(org_today(late) = date '2026-11-29', 'org_today in Asia/Colombo near midnight');
  perform pg_temp.check(org_today() = (now() at time zone 'Asia/Colombo')::date, 'org_today() with no argument is now');

  -- ---- Staff ID types (no employees yet, so every type change is allowed) ---------------
  perform pg_temp.act_as(admin_id);

  update organizations set staff_id_type = 'sri_lanka_nic';
  insert into employees (full_name, staff_id) values ('Test Nic New', ' nic 2000 1234 5678 ') returning id into e1;
  perform pg_temp.check((select staff_id from employees where id = e1) = '200012345678', 'NIC: prefix and spaces removed');
  insert into employees (full_name, staff_id) values ('Test Nic Old', '901234567v') returning id into e1;
  perform pg_temp.check((select staff_id from employees where id = e1) = '901234567V', 'NIC: old format, uppercased');
  perform pg_temp.expect_error($q$insert into employees (full_name, staff_id) values ('Bad', '12345')$q$,
    'The staff ID must be an NIC number%', 'NIC: too short is refused');
  perform pg_temp.expect_error($q$insert into employees (full_name, staff_id) values ('Bad', '90123456Z7')$q$,
    'The staff ID must be an NIC number%', 'NIC: a letter in the wrong place is refused');
  perform pg_temp.expect_error($q$insert into employees (full_name, staff_id) values ('Bad', '12345')$q$,
    '%The staff ID must be%', 'the message names the rule');
  perform pg_temp.expect_error(format($q$update employees set staff_id = 'oops' where id = %L$q$, e1),
    'The staff ID must be an NIC number%', 'NIC: a bad change is refused too');

  -- The two NICs both fit "free text" and "employee number", but not "passport" (12 digits).
  perform pg_temp.expect_error($q$update organizations set staff_id_type = 'passport'$q$,
    'The ID type can''t change%', 'a type the existing IDs don''t fit is refused');
  update organizations set staff_id_type = 'employee_number';
  insert into employees (full_name, staff_id) values ('Test Emp', ' EMP-0042 ') returning id into e1;
  perform pg_temp.check((select staff_id from employees where id = e1) = 'EMP-0042', 'employee number: trimmed');
  perform pg_temp.expect_error($q$insert into employees (full_name, staff_id) values ('Bad', 'EMP 42')$q$,
    'The staff ID must be an employee number%', 'employee number: a space is refused');
  perform pg_temp.expect_error($q$insert into employees (full_name, staff_id) values ('Bad', 'A123456789012345678901')$q$,
    'The staff ID must be an employee number%', 'employee number: over 20 is refused');
  perform pg_temp.expect_error($q$update organizations set staff_id_type = 'sri_lanka_nic'$q$,
    'The ID type can''t change%', 'back to NIC is refused once EMP-0042 exists');

  update organizations set staff_id_type = 'free_text';
  insert into employees (full_name, staff_id) values ('Test Free', '  Driver licence B1234567  ') returning id into e1;
  perform pg_temp.check((select staff_id from employees where id = e1) = 'Driver licence B1234567', 'free text: trimmed');
  perform pg_temp.expect_error($q$insert into employees (full_name, staff_id) values ('Bad', '   ')$q$,
    'The staff ID must be some text%', 'free text: blank is refused');
  perform pg_temp.expect_error(format($q$insert into employees (full_name, staff_id) values ('Bad', %L)$q$, repeat('x', 41)),
    'The staff ID must be some text%', 'free text: over 40 is refused');
  perform pg_temp.expect_error($q$update organizations set staff_id_type = 'employee_number'$q$,
    'The ID type can''t change%', 'a free-text ID with spaces does not fit employee numbers');

  -- Passport: start with nobody (as postgres; the whole suite is rolled back).
  reset role;
  delete from employees;
  update organizations set staff_id_type = 'passport';
  perform pg_temp.act_as(admin_id);
  insert into employees (full_name, staff_id) values ('Test Pass', ' n1234567 ') returning id into e1;
  perform pg_temp.check((select staff_id from employees where id = e1) = 'N1234567', 'passport: trimmed and uppercased');
  perform pg_temp.expect_error($q$insert into employees (full_name, staff_id) values ('Bad', 'N12')$q$,
    'The staff ID must be a passport number%', 'passport: too short is refused');
  perform pg_temp.expect_error($q$insert into employees (full_name, staff_id) values ('Bad', 'N1234-567')$q$,
    'The staff ID must be a passport number%', 'passport: a dash is refused');
  perform pg_temp.expect_error($q$insert into employees (full_name, staff_id) values ('Bad', 'N1234567')$q$,
    '%employees_organization_id_staff_id_key%', 'passport: still unique');
  -- The message never contains the ID itself.
  perform pg_temp.expect_error($q$insert into employees (full_name, staff_id) values ('Bad', 'SECRET-ID-99')$q$,
    'The staff ID must be a passport number: 6 to 9 letters and digits.', 'the message has no ID in it');

  -- ---- Tags and the company-code lock -----------------------------------------------------
  reset role;
  perform pg_temp.check(not exists (select 1 from assets), 'no assets yet (the suite needs an empty database)');
  perform pg_temp.act_as(viewer_id);
  perform pg_temp.check(company_code_locked() = false, 'viewer: code not locked with no assets');
  perform pg_temp.act_as(admin_id);
  update organizations set company_code = 'BGE';
  update organizations set company_code = 'ACM';
  perform pg_temp.check((select company_code from organizations) = 'ACM', 'the code can change while there are no assets');
  tags := add_assets(lap, 2, '{}');
  perform pg_temp.check(tags = array['ACM-LAP-001', 'ACM-LAP-002'], 'tags use the company code');
  perform pg_temp.check(company_code_locked(), 'code locked after the first asset');
  perform pg_temp.expect_error($q$update organizations set company_code = 'XYZ'$q$,
    'The company code can''t change%', 'the code is locked after the first asset');
  update organizations set name = 'Acme Test Ltd';
  perform pg_temp.check((select name from organizations) = 'Acme Test Ltd', 'other settings still change');
  reset role;
  perform pg_temp.expect_error($q$update organizations set company_code = 'XYZ'$q$,
    'The company code can''t change%', 'locked even for postgres');
  perform pg_temp.act_as(null);
  perform pg_temp.expect_error($q$select company_code_locked()$q$, '%permission denied%', 'anon cannot ask');
  reset role;

  -- The tag check takes 2 to 5 letters.
  perform pg_temp.check(exists (select 1 from pg_constraint where conname = 'assets_asset_tag_check'
                                and pg_get_constraintdef(oid) like '%[A-Z]{2,5}-[A-Z]{3}-[0-9]{3,}%'),
    'the tag check allows 2 to 5 letters of company code');

  raise notice 'Settings: all checks passed.';
end $$;

rollback;
