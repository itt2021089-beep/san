-- Phase 4: features on or off, and the company's own wording.
--
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/features.sql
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
  ('f4000000-0000-0000-0000-000000000001', 'admin@example.test'),
  ('f4000000-0000-0000-0000-000000000002', 'viewer@example.test');
insert into public.profiles (id, full_name, role) values
  ('f4000000-0000-0000-0000-000000000001', 'Test Admin', 'admin'),
  ('f4000000-0000-0000-0000-000000000002', 'Test Viewer', 'viewer');

do $$
declare
  admin_id  uuid := 'f4000000-0000-0000-0000-000000000001';
  viewer_id uuid := 'f4000000-0000-0000-0000-000000000002';
  o organizations;
  n integer;
  lap   smallint := (select id from categories where tag_prefix = 'LAP');
  mouse smallint := (select id from accessory_types where name = 'Mouse');
  stock bigint;
  e1    uuid;
  tags  text[];
  l1    uuid;
  l2    uuid;
  form  text;
  r     record;
begin
  -- ---- Defaults: everything on, SAN's words -------------------------------------------------
  perform pg_temp.act_as(admin_id);
  select * into o from organizations where id = current_org_id();
  perform pg_temp.check(o.feature_faults and o.feature_qr_reports and o.feature_service
                        and o.feature_stock and o.feature_handover and o.feature_photos,
    'every feature starts on');
  perform pg_temp.check(o.labels = '{}'::jsonb and o.department_word = 'Department'
                        and o.department_word_plural = 'Departments', 'SAN''s words by default');
  perform pg_temp.check(o.label_line = 'Scan to report a problem', 'default label line');
  perform pg_temp.check(cardinality(o.clearance_acknowledgement) = 1, 'default clearance sentence');

  -- ---- Switches -----------------------------------------------------------------------------
  update organizations set feature_service = false, feature_stock = false where id = current_org_id();
  perform pg_temp.check((select not feature_service and not feature_stock from organizations
                         where id = current_org_id()), 'the admin turns features off');
  perform pg_temp.expect_error(
    'update organizations set feature_faults = false where id = current_org_id()',
    '%organizations_qr_needs_faults%', 'faults off while QR reports are on is refused');
  update organizations set feature_faults = false, feature_qr_reports = false
    where id = current_org_id();
  perform pg_temp.expect_error(
    'update organizations set feature_qr_reports = true where id = current_org_id()',
    '%organizations_qr_needs_faults%', 'QR reports need faults');

  -- ---- Labels -------------------------------------------------------------------------------
  update organizations set labels = '{"status": {"in_use": "Issued", "spare": "In store"},
                                      "condition": {"damaged": "Broken"}}'
    where id = current_org_id();
  perform pg_temp.check((select labels #>> '{status,in_use}' from organizations
                         where id = current_org_id()) = 'Issued', 'a status is renamed');
  perform pg_temp.expect_error(
    $q$update organizations set labels = '{"colour": {"red": "Red"}}' where id = current_org_id()$q$,
    'Unknown list of labels%', 'only status, condition and fault_status');
  perform pg_temp.expect_error(
    $q$update organizations set labels = '{"status": {"broken": "Broken"}}' where id = current_org_id()$q$,
    'Unknown status code%', 'only real codes');
  perform pg_temp.expect_error(
    $q$update organizations set labels = '{"status": {"spare": ""}}' where id = current_org_id()$q$,
    'Each label needs 1 to 30%', 'no empty label');
  perform pg_temp.expect_error(
    $q$update organizations set labels = '{"status": {"spare": " Spare"}}' where id = current_org_id()$q$,
    'Each label needs 1 to 30%', 'no spaces at either end');
  perform pg_temp.expect_error(
    $q$update organizations set labels = '{"status": {"spare": 3}}' where id = current_org_id()$q$,
    'Each label needs 1 to 30%', 'labels are text');
  perform pg_temp.expect_error(
    $q$update organizations set labels = '{"status": {"spare": "in use"}}' where id = current_org_id()$q$,
    'Two status labels are the same word%', 'a rename can''t clash with a default word');
  perform pg_temp.expect_error(
    $q$update organizations set labels = '{"fault_status": {"open": "New", "closed": "new"}}' where id = current_org_id()$q$,
    'Two fault status labels are the same word%', 'two renames can''t clash');
  -- Swapping two words is fine: only the result counts.
  update organizations set labels = '{"condition": {"new": "Good", "good": "New"}}'
    where id = current_org_id();

  -- ---- Words --------------------------------------------------------------------------------
  update organizations set department_word = 'Class', department_word_plural = 'Classes',
    label_line = 'Property of the school', report_thanks = 'Thank you.',
    clearance_title = 'Leaving checklist', clearance_acknowledgement = array['All returned.']
    where id = current_org_id();
  perform pg_temp.expect_error(
    $q$update organizations set department_word = '' where id = current_org_id()$q$,
    '%department_word_check%', 'the department word can''t be empty');
  perform pg_temp.expect_error(
    $q$update organizations set label_line = repeat('x', 41) where id = current_org_id()$q$,
    '%label_line_check%', 'the label line fits under a QR code');
  perform pg_temp.expect_error(
    $q$update organizations set clearance_acknowledgement = array[' '] where id = current_org_id()$q$,
    'Each clearance sentence%', 'no blank clearance sentence');
  perform pg_temp.expect_error(
    $q$update organizations set clearance_acknowledgement = '{}' where id = current_org_id()$q$,
    '%clearance_acknowledgement_check%', 'at least one clearance sentence');

  -- ---- Rules follow the switches (step 2) ---------------------------------------------------
  update organizations set feature_faults = true, feature_qr_reports = true, feature_service = true,
    feature_stock = true, feature_handover = true, feature_photos = true, labels = '{}'
    where id = current_org_id();
  insert into stock_items (name) values ('Feature test mouse') returning id into stock;
  insert into stock_movements (stock_item_id, movement_type, qty_change, reference)
    values (stock, 'received', 5, 'Test');
  update accessory_types set stock_item_id = stock where id = mouse;
  insert into employees (full_name, staff_id) values ('Feature Person', '200099911111')
    returning id into e1;
  tags := add_assets(lap, 2, '{}');
  l1 := (select id from assets where asset_tag = tags[1]);
  l2 := (select id from assets where asset_tag = tags[2]);

  -- Stock off: the mouse goes with the laptop, and no stock moves either way.
  update organizations set feature_stock = false where id = current_org_id();
  perform issue_assets(e1, jsonb_build_array(jsonb_build_object('asset_id', l1, 'accessory_type_ids', jsonb_build_array(mouse))));
  perform pg_temp.check((select qty_on_hand from stock_items where id = stock) = 5, 'stock off: issuing moves no stock');
  perform pg_temp.check(exists (select 1 from asset_accessories where asset_id = l1 and accessory_type_id = mouse),
    'stock off: the accessory is still recorded');
  perform return_assets(jsonb_build_array(jsonb_build_object('asset_id', l1, 'accessories_returned', jsonb_build_array(mouse))));
  perform pg_temp.check((select qty_on_hand from stock_items where id = stock) = 5, 'stock off: returning moves no stock');
  perform pg_temp.check((select stock_item_id from accessory_types where id = mouse) = stock,
    'stock off: the link is kept for later');
  perform pg_temp.expect_error(format($q$insert into stock_movements (stock_item_id, movement_type, qty_change) values (%s, 'received', 1)$q$, stock),
    'Turn on Stock in Settings%', 'stock off: receiving stock is refused');
  update organizations set feature_stock = true where id = current_org_id();
  perform issue_assets(e1, jsonb_build_array(jsonb_build_object('asset_id', l1, 'accessory_type_ids', jsonb_build_array(mouse))));
  perform pg_temp.check((select qty_on_hand from stock_items where id = stock) = 4, 'stock back on: issuing moves stock again');

  -- Handover forms off: asking for one is refused, and nothing moves.
  update organizations set feature_handover = false where id = current_org_id();
  perform pg_temp.expect_error(format($q$select issue_assets(%L, jsonb_build_array(jsonb_build_object('asset_id', %L)), null, null, true)$q$, e1, l2),
    'Turn on Handover forms in Settings%', 'handover off: no form at issue');
  perform pg_temp.check((select status from assets where id = l2) = 'spare', 'handover off: the refused issue moved nothing');
  form := issue_assets(e1, jsonb_build_array(jsonb_build_object('asset_id', l2)));
  perform pg_temp.check(form is null, 'handover off: issuing without a form still works');
  update organizations set feature_handover = true where id = current_org_id();

  -- Faults off: a fault, typed or at return, is refused; QR reports go with it.
  update organizations set feature_qr_reports = false, feature_faults = false where id = current_org_id();
  perform pg_temp.expect_error(format($q$insert into fault_log (asset_id, description) values (%L, 'Broken screen')$q$, l1),
    'Turn on Faults in Settings%', 'faults off: logging a fault is refused');
  perform pg_temp.expect_error(format($q$select return_assets(jsonb_build_array(jsonb_build_object('asset_id', %L, 'fault_description', 'Broken screen')))$q$, l2),
    'Turn on Faults in Settings%', 'faults off: no fault at return');

  -- Service off.
  update organizations set feature_service = false where id = current_org_id();
  perform pg_temp.expect_error(format($q$select record_service_job('{}', jsonb_build_array(jsonb_build_object('asset_id', %L, 'work_done', 'Cleaned')))$q$, l1),
    'Turn on Service jobs in Settings%', 'service off: a service job is refused');

  -- Photos off.
  update organizations set feature_photos = false where id = current_org_id();
  perform pg_temp.expect_error(format($q$insert into photos (entity_type, entity_id, kind, storage_path) values ('asset', %L, 'asset', current_org_id() || '/assets/x/front.jpg')$q$, l1),
    'Turn on Photos in Settings%', 'photos off: a photo is refused');

  -- Off means hidden: nothing was deleted.
  perform pg_temp.check((select count(*) from stock_movements where stock_item_id = stock) = 2,
    'turning features off deleted nothing');

  -- The public page: QR reports off, so it says so and a report is refused.
  perform pg_temp.act_as(null);
  select * into r from get_public_asset(tags[1]);
  perform pg_temp.check(r.qr_reports = false and r.photos = false and r.report_thanks is not null,
    'the public page learns the switches');
  perform pg_temp.expect_error(format($q$select submit_fault_report(%L, 'Test Reporter', 'Screen flickers')$q$, tags[1]),
    'Problems with this item are reported to IT directly%', 'QR reports off: a report is refused');
  perform pg_temp.act_as(admin_id);
  update organizations set feature_faults = true, feature_qr_reports = true where id = current_org_id();
  perform pg_temp.act_as(null);
  perform pg_temp.check(submit_fault_report(tags[1], 'Test Reporter', 'Screen flickers') like 'FLT-%',
    'QR reports on: a report goes in');
  perform pg_temp.act_as(admin_id);

  -- New Change Log text uses the company's word for a status.
  update organizations set labels = '{"status": {"spare": "In store", "faulty": "Broken"}}'
    where id = current_org_id();
  perform return_assets(jsonb_build_array(jsonb_build_object('asset_id', l2)));
  perform change_asset_status(l2, 'faulty', 'Test: dropped');
  perform pg_temp.check((select from_text || ' > ' || to_text from change_log
                         where asset_id = l2 order by id desc limit 1) = 'In store > Broken',
'Status Changed text uses the company''s words');
  update organizations set labels = '{}', feature_service = true, feature_photos = true
    where id = current_org_id();

  -- ---- Only the admin changes them ----------------------------------------------------------
  perform pg_temp.act_as(viewer_id);
  update organizations set feature_photos = false, department_word = 'Ward'
    where id = current_org_id();
  get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'a viewer changes nothing');
  perform pg_temp.act_as(null);
  perform pg_temp.expect_error(
    'update organizations set feature_photos = false', 'permission denied%',
    'a visitor changes nothing');
  reset role;
  perform pg_temp.check((select feature_photos and department_word = 'Class' from organizations
                         where id = (select organization_id from profiles where id = admin_id)),
    'the viewer''s and visitor''s changes didn''t land');

  -- ---- Another company's switches don't matter here -----------------------------------------
  update organizations set feature_faults = false, feature_qr_reports = false, feature_photos = false
    where id = create_organization('Other Example Ltd', 'Other', 'OTX');
  perform pg_temp.act_as(admin_id);
  insert into fault_log (asset_id, description) values (l1, 'Fan noise');
  perform pg_temp.check(found, 'another company''s switches don''t affect this one');
  reset role;

  raise notice 'Features: all checks passed.';
end $$;

rollback;
