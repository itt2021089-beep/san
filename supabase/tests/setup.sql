-- Phase 3: the setup wizard's flag, the old tag kept on import, remembered import matchings,
-- and the industry templates.
--
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/setup.sql
--
-- One transaction, rolled back. Fictional companies and people only.

begin;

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

grant execute on function pg_temp.act_as(uuid), pg_temp.expect_error(text, text, text),
  pg_temp.check(boolean, text) to anon, authenticated;

create temp table ids (k text primary key, v text);
grant all on ids to anon, authenticated;

-- Company A is the example company from seed.sql; B is a new one. Each has an admin and a viewer.
insert into auth.users (id, email) values
  ('a0000000-0000-0000-0000-00000000000a', 'setup-admin-a@example.test'),
  ('a0000000-0000-0000-0000-00000000000b', 'setup-viewer-a@example.test'),
  ('b0000000-0000-0000-0000-00000000000a', 'setup-admin-b@example.test');

do $$
declare
  a_org integer := (select min(id) from organizations);
  b_org integer := create_organization('Setup B Ltd', 'Setup B', 'stb');
begin
  insert into profiles (id, full_name, role, organization_id) values
    ('a0000000-0000-0000-0000-00000000000a', 'Admin A', 'admin', a_org),
    ('a0000000-0000-0000-0000-00000000000b', 'Viewer A', 'viewer', a_org),
    ('b0000000-0000-0000-0000-00000000000a', 'Admin B', 'admin', b_org);
  insert into ids values ('a_org', a_org), ('b_org', b_org);
  update organizations set setup_completed_at = null;  -- whatever the local data

  perform pg_temp.check((select setup_completed_at from organizations where id = b_org) is null,
    'a new company has not finished setup');
end $$;

-- ---------------------------------------------------------------------------
-- 1. The setup flag: the admin sets it, a viewer cannot.
-- ---------------------------------------------------------------------------
select pg_temp.act_as('a0000000-0000-0000-0000-00000000000b');
update organizations set setup_completed_at = now();
reset role;
select pg_temp.check(
  (select setup_completed_at from organizations where id = (select v::int from ids where k = 'a_org'))
    is null, 'a viewer cannot finish setup');

select pg_temp.act_as('a0000000-0000-0000-0000-00000000000a');
update organizations set setup_completed_at = now();
reset role;
select pg_temp.check(
  (select setup_completed_at from organizations where id = (select v::int from ids where k = 'a_org'))
    is not null, 'the admin finishes setup');
select pg_temp.check(
  (select setup_completed_at from organizations where id = (select v::int from ids where k = 'b_org'))
    is null, 'finishing setup in A leaves B alone');

-- ---------------------------------------------------------------------------
-- 2. assets.old_tag: tidy, at most 40 characters, not unique, found by its upper-case index.
-- ---------------------------------------------------------------------------
do $$
declare
  lap smallint := (select id from categories
                   where organization_id = (select v::int from ids where k = 'a_org') and tag_prefix = 'LAP');
  tags text[];
begin
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-0000-0000-00000000000a', true);
  tags := add_assets(lap, 2, '{}'::jsonb, null);
  update assets set old_tag = 'LT-01' where asset_tag = any (tags);
  perform pg_temp.check((select count(*) from assets where old_tag = 'LT-01') = 2,
    'two assets may share an old tag');
  perform pg_temp.expect_error(format('update assets set old_tag = %L where asset_tag = %L', ' LT-02', tags[1]),
    '%assets_old_tag_check%', 'an old tag is stored trimmed');
  perform pg_temp.expect_error(format('update assets set old_tag = %L where asset_tag = %L', repeat('X', 41), tags[1]),
    '%assets_old_tag_check%', 'an old tag has at most 40 characters');
  perform set_config('request.jwt.claim.sub', '', true);
end $$;

-- ---------------------------------------------------------------------------
-- 3. import_mappings: the company's admin only.
-- ---------------------------------------------------------------------------
select pg_temp.act_as('a0000000-0000-0000-0000-00000000000a');
insert into import_mappings (name, header_signature, mapping)
values ('Our old sheet', 'tag|item|s/n', '{"columns": {"asset_tag": "Tag"}}');
select pg_temp.check((select count(*) from import_mappings) = 1, 'the admin saves and reads a matching');
select pg_temp.check((select organization_id from import_mappings) = (select v::int from ids where k = 'a_org'),
  'a matching belongs to the admin''s company without saying so');
update import_mappings set mapping = '{"columns": {"asset_tag": "Old tag"}}';
select pg_temp.check((select mapping #>> '{columns,asset_tag}' from import_mappings) = 'Old tag',
  'the admin changes a matching');
select pg_temp.expect_error($q$insert into import_mappings (name, header_signature, mapping) values ('Our old sheet', 'x', '{}')$q$,
  '%import_mappings_organization_id_name_key%', 'one name per matching in a company');
select pg_temp.expect_error($q$insert into import_mappings (name, header_signature, mapping) values ('List', 'x', '[]')$q$,
  '%import_mappings_mapping_check%', 'a matching is an object');
select pg_temp.expect_error($q$delete from import_mappings$q$,
  '%permission denied%', 'nobody deletes a matching');
select pg_temp.expect_error(format('update import_mappings set organization_id = %s', (select v from ids where k = 'b_org')),
  '%permission denied%', 'a matching never moves to another company');

select pg_temp.act_as('a0000000-0000-0000-0000-00000000000b');
select pg_temp.check((select count(*) from import_mappings) = 0, 'a viewer reads no matchings');
select pg_temp.expect_error($q$insert into import_mappings (name, header_signature, mapping) values ('V', 'x', '{}')$q$,
  '%row-level security%', 'a viewer saves no matchings');

select pg_temp.act_as('b0000000-0000-0000-0000-00000000000a');
select pg_temp.check((select count(*) from import_mappings) = 0, 'another company reads no matchings');
update import_mappings set name = 'Taken';
select pg_temp.expect_error(format($q$insert into import_mappings (organization_id, name, header_signature, mapping) values (%s, 'In A', 'x', '{}')$q$,
    (select v from ids where k = 'a_org')),
  '%row-level security%', 'B cannot save a matching into A');

select pg_temp.act_as(null);
select pg_temp.expect_error($q$select count(*) from import_mappings$q$, '%permission denied%',
  'logged out reads no matchings');
reset role;
select pg_temp.check((select name from import_mappings) = 'Our old sheet', 'B changed nothing in A');

-- ---------------------------------------------------------------------------
-- 4. Industry templates.
-- ---------------------------------------------------------------------------
do $$
declare
  k   text;
  org integer;
  n   int := 0;
begin
  -- Each template makes a company with its own lists, and only those.
  foreach k in array array['office', 'school', 'clinic', 'retail', 'hospitality', 'blank'] loop
    n := n + 1;
    org := create_organization('Template ' || k, 'Tpl', 'TPL' || chr(64 + n), k);
    perform pg_temp.check(
      (select count(*) from categories where organization_id = org)
        = jsonb_array_length(_template(k) -> 'categories')
      and (select count(*) from departments where organization_id = org)
        = jsonb_array_length(_template(k) -> 'departments')
      and (select count(*) from accessory_types where organization_id = org)
        = jsonb_array_length(_template(k) -> 'accessories')
      and (select count(*) from org_counters where organization_id = org) = 5,
      format('the %s template makes its lists', k));
    perform pg_temp.check((select count(distinct tag_prefix) from categories where organization_id = org)
        = (select count(*) from categories where organization_id = org),
      format('the %s template has no repeated prefix', k));
  end loop;

  perform pg_temp.check((select count(*) from categories c join organizations o on o.id = c.organization_id
                         where o.name = 'Template office') = 21,
    'office is the list SAN always had: 20 IT categories and the Air Conditioner');
  perform pg_temp.check(exists (select 1 from categories c join organizations o on o.id = c.organization_id
                                where o.name = 'Template clinic' and c.tag_prefix = 'MED'
                                  and c.service_interval_days = 365
                                  and jsonb_array_length(c.custom_fields) = 2),
    'the clinic template has medical devices with calibration dates');
  perform pg_temp.check((select string_agg(c.name, ',') from categories c join organizations o on o.id = c.organization_id
                         where o.name = 'Template blank') = 'Other',
    'blank starts with Other only');
  perform pg_temp.expect_error($q$select create_organization('X', 'X', 'XQZ', 'castle')$q$,
    'Pick one of the templates.', 'an unknown template is refused');
  perform pg_temp.check(not exists (select 1 from organizations where company_code = 'XQZ'),
    'a refused template makes no company');
end $$;

-- apply_template: the admin, into their own company, adding only what is missing.
select pg_temp.act_as('b0000000-0000-0000-0000-00000000000a');
do $$
declare
  r jsonb;
begin
  -- B was made from office; a used category keeps its row, an unticked one stays unticked.
  update categories set is_active = false where tag_prefix = 'FWL';
  r := apply_template('school');
  perform pg_temp.check(r = '{"categories": 4, "departments": 4, "accessory_types": 3}'::jsonb,
    format('school adds only what office lacks (got %s)', r));
  perform pg_temp.check((select count(*) from categories where name = 'Smart Board') = 1,
    'the new categories are there');
  perform pg_temp.check((select is_active from categories where tag_prefix = 'FWL') = false,
    'applying a template does not bring back an unticked category');
  r := apply_template('school');
  perform pg_temp.check(r = '{"categories": 0, "departments": 0, "accessory_types": 0}'::jsonb,
    'applying it again adds nothing');
  perform pg_temp.expect_error($q$select apply_template('castle')$q$, 'Pick one of the templates.',
    'an unknown template is refused');
end $$;
reset role;
select pg_temp.check((select count(*) from categories
                      where organization_id = (select v::int from ids where k = 'a_org') and name = 'Smart Board') = 0,
  'B''s template touched nothing in A');

-- A has its own LAB category under another name: Lab Equipment is skipped, the other three added.
select pg_temp.act_as('a0000000-0000-0000-0000-00000000000a');
insert into categories (name, tag_prefix) values ('Lab kit', 'LAB');
select pg_temp.check((apply_template('school') ->> 'categories')::int = 3,
  'a category whose prefix is taken is skipped, not doubled');
select pg_temp.check((select count(*) from categories where tag_prefix = 'LAB') = 1,
  'the existing LAB category is kept as it was');

select pg_temp.act_as('a0000000-0000-0000-0000-00000000000b');
select pg_temp.expect_error($q$select apply_template('school')$q$, '%not allowed%',
  'a viewer cannot apply a template');
select pg_temp.act_as(null);
select pg_temp.expect_error($q$select apply_template('school')$q$, '%permission denied%',
  'logged out cannot apply a template');
reset role;
select pg_temp.check(not has_function_privilege('authenticated', 'public._apply_template(integer, text)', 'execute')
  and not has_function_privilege('authenticated', 'public._template(text)', 'execute'),
  'the template helpers are not callable through the API');

-- ---------------------------------------------------------------------------
-- 5. The import takes any layout: new tags with the old one kept, departments made, purchase
--    details, and Received / Issued rows for a sheet with no Change Log.
-- ---------------------------------------------------------------------------
select pg_temp.act_as('a0000000-0000-0000-0000-00000000000a');
create temp table payload as select $j$
{
  "record_received": true,
  "departments": ["Front Desk"],
  "categories": [{"name": "Kiosk", "tag_prefix": "KSK"}],
  "employees": [{"full_name": "Ann Example", "staff_id": "200012345678", "department": "front desk",
                 "designation": "Clerk", "contact_no": null}],
  "assets": [
    {"asset_tag": null, "old_tag": "K-1", "category": "kiosk", "make": "Acme", "model": "K1",
     "serial_number": null, "status": "in_use", "condition": "good", "staff_id": "200012345678",
     "department": "Front Desk", "date_assigned": "2026-02-01", "specification": null,
     "accessories_note": null, "notes": "Room: Lobby", "accessories": [],
     "purchase_date": "2026-01-10", "purchase_price": 300, "supplier": "Example Supplies",
     "warranty_until": "2027-01-10"},
    {"asset_tag": "", "old_tag": "K-2", "category": "Kiosk", "make": null, "model": null,
     "serial_number": null, "status": "spare", "condition": "new", "staff_id": null,
     "department": null, "date_assigned": null, "specification": null, "accessories_note": null,
     "notes": null, "accessories": []}
  ],
  "change_log": [], "faults": [], "stock": []
}$j$::jsonb as p;
grant select on payload to authenticated;

do $$
declare
  r jsonb := import_workbook((select p from payload));
  code text := (select company_code from organizations where id = current_org_id());
begin
  perform pg_temp.check((r ->> 'new_tags')::int = 2 and (r ->> 'departments')::int = 1
                        and (r ->> 'assets')::int = 2 and (r ->> 'changes')::int = 3,
    format('the import made two tags, one department and three Change Log rows (got %s)', r));
  perform pg_temp.check((select asset_tag from assets where old_tag = 'K-1') = code || '-KSK-001'
                        and (select asset_tag from assets where old_tag = 'K-2') = code || '-KSK-002',
    'sheet tags that are not SAN tags get new ones, the old tag kept');
  perform pg_temp.check(exists (select 1 from assets a join vendors v on v.id = a.supplier_id
                                where a.old_tag = 'K-1' and v.name = 'Example Supplies' and v.kind = 'supplier'
                                  and a.purchase_price = 300 and a.purchase_date = '2026-01-10'
                                  and a.warranty_until = '2027-01-10'),
    'purchase details come in, and the supplier becomes a vendor');
  perform pg_temp.check((select d.name from employees e join departments d on d.id = e.department_id
                         where e.staff_id = '200012345678') = 'Front Desk'
                        and (select designation from employees where staff_id = '200012345678') = 'Clerk',
    'the person joins the department made by the same import, whatever its case');
  perform pg_temp.check((select string_agg(change_type, ',' order by change_type) from change_log c
                         join assets a on a.id = c.asset_id where a.old_tag = 'K-1') = 'issued,received_new'
                        and (select string_agg(change_type, ',') from change_log c
                             join assets a on a.id = c.asset_id where a.old_tag = 'K-2') = 'received_new',
    'a held asset gets Received and Issued rows; a spare one Received only');

  r := import_workbook((select p from payload));
  perform pg_temp.check((r ->> 'new_tags')::int = 0 and (r ->> 'changes')::int = 0
                        and (select count(*) from assets where old_tag in ('K-1', 'K-2')) = 2,
    format('importing the same sheet again finds the assets by their old tags (got %s)', r));
end $$;
reset role;

rollback;
