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

  raise notice 'Features: all checks passed.';
end $$;

rollback;
