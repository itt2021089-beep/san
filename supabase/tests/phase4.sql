-- Tests for the reminder, stock and open-fault views, the dashboard counts and the settings
-- checks.
--
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/phase4.sql
--
-- One transaction, rolled back at the end. Not for a database with real data. Fake people only.

begin;

-- The company this suite was written for: PBS- tags, NIC numbers, Colombo time.
update public.organizations set company_code = 'PBS', staff_id_type = 'sri_lanka_nic', timezone = 'Asia/Colombo';

create function pg_temp.act_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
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

grant execute on function pg_temp.act_as(uuid), pg_temp.expect_error(text, text, text),
  pg_temp.check(boolean, text) to anon, authenticated;

insert into auth.users (id, email) values
  ('a0000000-0000-0000-0000-000000000001', 'admin@example.test'),
  ('a0000000-0000-0000-0000-000000000002', 'viewer@example.test');
insert into public.profiles (id, full_name, role) values
  ('a0000000-0000-0000-0000-000000000001', 'Test Admin', 'admin'),
  ('a0000000-0000-0000-0000-000000000002', 'Test Viewer', 'viewer');

do $$
declare
  admin_id  uuid := 'a0000000-0000-0000-0000-000000000001';
  viewer_id uuid := 'a0000000-0000-0000-0000-000000000002';
  lap smallint := (select id from categories where tag_prefix = 'LAP');
  acu smallint := (select id from categories where tag_prefix = 'ACU');
  charger smallint := (select id from accessory_types where name = 'Charger');
  today date := (now() at time zone 'Asia/Colombo')::date;
  e1 uuid; travel smallint;
  l1 uuid; l2 uuid; ac1 uuid; ac2 uuid; ac3 uuid;
  job text; r record; fno text; n int;
begin
  perform pg_temp.act_as(admin_id);
  -- The suite makes its own department and stock item, so it does not depend on seed.sql.
  insert into departments (name) values ('Test Travel') returning id into travel;
  insert into stock_items (name, reorder_level) values ('Test mouse', 10);
  insert into employees (full_name, staff_id, department_id)
  values ('Test Person One', '200012345678', travel) returning id into e1;

  update categories set min_spares = 2 where id = lap;
  update categories set service_interval_days = 90 where id = acu;

  perform add_assets(lap, 2, '{"make": "Dell", "model": "Latitude 5400"}');
  perform add_assets(acu, 3, jsonb_build_object('warranty_until', (today + 10)::text));
  select id into l1 from assets where asset_tag = 'PBS-LAP-001';
  select id into l2 from assets where asset_tag = 'PBS-LAP-002';
  select id into ac1 from assets where asset_tag = 'PBS-ACU-001';
  select id into ac2 from assets where asset_tag = 'PBS-ACU-002';
  select id into ac3 from assets where asset_tag = 'PBS-ACU-003';

  -- ---- Settings are checked ------------------------------------------------------------
  perform pg_temp.expect_error($q$update settings set value = '"half"' where key = 'report_rate_limit'$q$,
    '%must be a whole number from 1 to 1000%', 'a limit must be a number');
  perform pg_temp.expect_error($q$update settings set value = '0' where key = 'reminder_window_days'$q$,
    '%from 1 to 365%', 'a window of 0 days is refused');
  perform pg_temp.expect_error($q$update settings set value = '2.5' where key = 'report_rate_limit_total'$q$,
    '%whole number%', 'a fraction is refused');
  update settings set value = '"Test Company Ltd"' where key = 'company_name';
  perform pg_temp.check((select value #>> '{}' from settings where key = 'company_name') = 'Test Company Ltd',
    'a text setting is not checked as a number');

  -- ---- v_due_soon -------------------------------------------------------------------------
  -- Warranties of the three ACs end in 10 days: within the 30-day window.
  perform pg_temp.check((select count(*) from v_due_soon where kind = 'warranty') = 3, 'a warranty ending in 10 days is due soon');
  select * into r from v_due_soon where kind = 'warranty' and asset_id = ac1;
  perform pg_temp.check(r.days_left = 10 and not r.overdue and r.category = 'Air Conditioner', 'days left and not overdue');
  update assets set warranty_until = today + 31 where id = ac2;
  update assets set warranty_until = today - 5 where id = ac3;
  perform pg_temp.check((select count(*) from v_due_soon where kind = 'warranty') = 1,
    'beyond the window, or already ended, is not a reminder');
  update settings set value = '45' where key = 'reminder_window_days';
  perform pg_temp.check((select count(*) from v_due_soon where kind = 'warranty') = 2, 'the window is a setting');
  update settings set value = '30' where key = 'reminder_window_days';

  -- Services: next due = service date + the category interval; overdue in the past.
  job := record_service_job(jsonb_build_object('job_type', 'cleaning', 'service_date', (today - 100)::text),
    jsonb_build_array(jsonb_build_object('asset_id', ac2, 'work_done', 'Cleaned')));
  select * into r from v_due_soon where kind = 'service' and asset_id = ac2;
  perform pg_temp.check(r.due_date = today - 10 and r.overdue and r.days_left = -10 and r.detail = job,
    'a service 100 days ago with a 90-day interval is 10 days overdue');
  -- A newer service replaces the older one's due date.
  job := record_service_job(jsonb_build_object('job_type', 'cleaning', 'service_date', today::text),
    jsonb_build_array(jsonb_build_object('asset_id', ac2, 'work_done', 'Cleaned again')));
  perform pg_temp.check(not exists (select 1 from v_due_soon where kind = 'service' and asset_id = ac2),
    'the latest service line decides: done today, next due in 90 days, so not due soon');
  perform retire_asset(ac1, 'Test: removed');
  perform pg_temp.check(not exists (select 1 from v_due_soon where asset_id = ac1), 'a retired asset has no reminders');

  -- ---- v_stock_levels, v_open_faults, v_dashboard ----------------------------------------
  insert into stock_movements (stock_item_id, movement_type, qty_change)
  select id, 'received', 8 from stock_items where name = 'Test mouse';
  select * into r from v_stock_levels where name = 'Test mouse';
  perform pg_temp.check(r.qty_on_hand = 8 and r.reorder_level = 10 and r.needs_reorder, 'stock at or below the reorder level');
  update stock_items set reorder_level = 0 where name = 'Test mouse';
  perform pg_temp.check(not (select needs_reorder from v_stock_levels where name = 'Test mouse'), 'a reorder level of 0 never flags');
  update stock_items set reorder_level = 10 where name = 'Test mouse';

  -- LAP-002 goes to the person; a fault on it shows who holds it.
  insert into fault_log (asset_id, description, cost, status) values (l1, 'Fan', 8000, 'closed');
  perform issue_assets(e1, jsonb_build_array(jsonb_build_object('asset_id', l2, 'accessory_type_ids', jsonb_build_array(charger))));
  insert into fault_log (asset_id, source, description, reported_by_name)
  values (l2, 'qr', 'Keys stick', 'Kamal') returning fault_no into fno;
  select * into r from v_open_faults where fault_no = fno;
  perform pg_temp.check(r.asset_tag = 'PBS-LAP-002' and r.holder = 'Test Person One' and r.age_days = 0 and r.source = 'qr',
    'an open fault shows its asset, holder and age');
  perform pg_temp.check(not exists (select 1 from v_open_faults where fault_no = (select min(fault_no) from fault_log where status = 'closed')),
    'closed faults are not listed');

  select * into r from v_dashboard;
  perform pg_temp.check(r.open_faults = (select count(*) from v_open_faults)
    and r.open_qr_faults = 1
    and r.stock_to_reorder = (select count(*) from v_stock_levels where needs_reorder)
    and r.stock_to_reorder >= 1
    and r.due_soon = (select count(*) from v_due_soon) and r.overdue = 0
    and r.in_use = 1 and r.in_use_without_holder = 0,
    'the dashboard counts follow the views');
  perform pg_temp.check(r.active_total > 0 and r.categories_below_min is not null, 'the asset counts are there too');

  update assets set warranty_until = today + 3 where id = ac3;
  reset role;

  -- ---- A viewer reads the views and cannot change settings -------------------------------
  perform pg_temp.act_as(viewer_id);
  perform pg_temp.check((select count(*) from v_due_soon) > 0
    and (select count(*) from v_open_faults) > 0 and (select count(*) from v_stock_levels) > 0, 'a viewer reads the views');
  perform pg_temp.check((select open_faults from v_dashboard) > 0, 'and the dashboard counts');
  update settings set value = '99' where key = 'reminder_window_days';
  get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'a viewer cannot change a setting');
  reset role;

  -- Logged out and no profile: nothing (rls.sql sweeps every view; spot-check these).
  perform pg_temp.act_as(null);
  perform pg_temp.expect_error($q$select count(*) from v_due_soon$q$, '%permission denied%', 'anon reads no reminders');
  perform pg_temp.expect_error($q$select count(*) from v_dashboard$q$, '%permission denied%', 'anon reads no dashboard');
  reset role;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-0000-0000-000000000009', true);
  set local role authenticated;
  perform pg_temp.check((select count(*) from v_due_soon) = 0
    and (select count(*) from v_open_faults) = 0 and (select count(*) from v_stock_levels) = 0
    and (select count(*) from v_dashboard) = 0, 'a user with no profile sees nothing through any view');
  reset role;

  raise notice 'Phase 4: all checks passed.';
end;
$$;

rollback;
