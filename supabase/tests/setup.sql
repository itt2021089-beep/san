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

rollback;
