-- Phase 5: the public demo's sandbox companies.
--
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/demo.sql
--
-- With the demo off (every self-hosted copy) start_demo refuses. With it on, each anonymous
-- visitor gets one sandbox company of their own, as its admin, and sees nothing of another
-- sandbox or of a real company, nor they of it. A sandbox can't turn photos on, set a logo,
-- upload, or stop being a sandbox; the ceilings hold; and the cleanup removes only expired
-- sandboxes.
--
-- One transaction, rolled back. Fake people only.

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

-- Rows of company p_org the caller can see, across every table of `public`.
create function pg_temp.seen(p_org integer) returns bigint language plpgsql as $$
declare
  t text; n bigint; total bigint := 0;
begin
  for t in select c.relname from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' loop
    execute format('select count(*) from public.%I where %I = $1', t,
                   case when t = 'organizations' then 'id' else 'organization_id' end) into n using p_org;
    total := total + n;
  end loop;
  return total;
end $$;

grant execute on function pg_temp.act_as(uuid), pg_temp.expect_error(text, text, text),
  pg_temp.check(boolean, text), pg_temp.seen(integer) to anon, authenticated;

create temp table ids (k text primary key, v text);
grant all on ids to anon, authenticated;

-- Three anonymous visitors, and the real company's admin.
insert into auth.users (id, email, is_anonymous) values
  ('d0000000-0000-0000-0000-000000000001', null, true),
  ('d0000000-0000-0000-0000-000000000002', null, true),
  ('d0000000-0000-0000-0000-000000000003', null, true),
  ('a0000000-0000-0000-0000-00000000000a', 'admin-a@example.test', false);
insert into profiles (id, full_name, role, organization_id)
values ('a0000000-0000-0000-0000-00000000000a', 'Admin A', 'admin', (select min(id) from organizations));
insert into ids values ('a_org', (select min(id) from organizations));

-- ---------------------------------------------------------------------------
-- Off by default.
-- ---------------------------------------------------------------------------
do $$ begin
  perform pg_temp.check(not (select demo_enabled from private.instance_settings), 'the demo is off by default');
  perform pg_temp.check(not has_table_privilege('authenticated', 'private.instance_settings', 'select')
    and not has_table_privilege('anon', 'private.instance_settings', 'select'), 'nobody reads instance settings through the API');
  perform pg_temp.check(not has_function_privilege('authenticated', 'public._load_example_data()', 'execute')
    and not has_function_privilege('anon', 'public.start_demo(text)', 'execute'),
    'the example loader is internal; start_demo needs a signed-in visitor');
  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000001');
  perform pg_temp.expect_error($q$select start_demo('filled')$q$, '%demo is off%', 'start_demo refuses while the demo is off');
  reset role;
end $$;

update private.instance_settings set demo_enabled = true;

-- ---------------------------------------------------------------------------
-- Who may start one.
-- ---------------------------------------------------------------------------
do $$ begin
  perform pg_temp.act_as('a0000000-0000-0000-0000-00000000000a');
  perform pg_temp.expect_error($q$select start_demo('filled')$q$, '%Only a demo visitor%', 'a real account can''t start a demo');
  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000001');
  perform pg_temp.expect_error($q$select start_demo('full')$q$, '%Pick filled or empty%', 'only filled or empty');
  reset role;
end $$;

-- ---------------------------------------------------------------------------
-- Two sandboxes: one filled, one empty.
-- ---------------------------------------------------------------------------
do $$
declare
  o1 integer; o2 integer;
begin
  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000001');
  o1 := start_demo('filled');
  perform pg_temp.expect_error($q$select start_demo('empty')$q$, '%already%', 'one sandbox per visitor');
  perform pg_temp.check(current_org_id() = o1 and is_admin(), 'the visitor is the admin of their sandbox');
  perform pg_temp.check((select count(*) from assets) = 40 and (select count(*) from employees) = 15
    and (select count(*) from change_log) > 40, 'filled: the example company, with its Change Log');
  perform pg_temp.check((select setup_completed_at is not null and is_sandbox and not feature_photos
                                and company_code ~ '^DM[A-Z]{3}$' and name = 'Demo company'
                                and expires_at between now() + interval '23 hours' and now() + interval '25 hours'
                         from organizations where id = o1), 'a sandbox: DM code, photos off, 24 hours, setup done');
  perform pg_temp.check((select count(*) from get_public_asset((select min(asset_tag) from assets))) = 1,
    'a sandbox asset''s QR page works');

  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000002');
  o2 := start_demo('empty');
  perform pg_temp.check(o2 <> o1 and (select count(*) from assets) = 0
    and (select setup_completed_at is null from organizations where id = o2), 'empty: no assets, the setup wizard next');
  insert into departments (name) values ('Sandbox only');
  reset role;
  insert into ids values ('o1', o1), ('o2', o2);
end $$;

-- ---------------------------------------------------------------------------
-- The walls.
-- ---------------------------------------------------------------------------
do $$
declare
  a integer := (select v from ids where k = 'a_org');
  o1 integer := (select v from ids where k = 'o1');
  o2 integer := (select v from ids where k = 'o2');
begin
  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000002');
  perform pg_temp.check(pg_temp.seen(o1) = 0 and pg_temp.seen(a) = 0, 'a sandbox sees nothing of another sandbox or the real company');
  perform pg_temp.check(pg_temp.seen(o2) > 0, 'but sees its own');
  update assets set notes = 'x' where organization_id = o1;
  update departments set name = 'Taken' where organization_id in (a, o1);
  perform pg_temp.check(not exists (select 1 from departments where name = 'Taken'), 'and changes none of theirs');
  perform pg_temp.expect_error(format('select change_asset_status(%L, %L, %L)',
      (select id from public.assets where organization_id = o1 limit 1), 'faulty', 'x'), '%Unknown%',
    'another sandbox''s asset is unknown to its RPCs');

  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000001');
  perform pg_temp.check(pg_temp.seen(a) = 0 and pg_temp.seen(o2) = 0, 'the filled sandbox is walled off too');

  perform pg_temp.act_as('a0000000-0000-0000-0000-00000000000a');
  perform pg_temp.check(pg_temp.seen(o1) = 0 and pg_temp.seen(o2) = 0, 'the real company sees no sandbox');
  reset role;
end $$;

-- ---------------------------------------------------------------------------
-- Locks: a sandbox stays a sandbox, without photos, logo or uploads.
-- ---------------------------------------------------------------------------
do $$
declare
  a integer := (select v from ids where k = 'a_org');
  o1 integer := (select v from ids where k = 'o1');
begin
  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000001');
  perform pg_temp.expect_error(format('update organizations set is_sandbox = false, expires_at = null where id = %s', o1),
    '%permission denied%', 'a sandbox can''t stop being one');
  perform pg_temp.expect_error(format('update organizations set expires_at = now() + interval ''1 year'' where id = %s', o1),
    '%permission denied%', 'nor move its expiry');
  perform pg_temp.expect_error(format('update organizations set feature_photos = true where id = %s', o1),
    '%Photos are off in the demo%', 'photos stay off');
  perform pg_temp.expect_error(format('update organizations set logo_path = %L where id = %s', o1 || '/logo/x.png', o1),
    '%logo%', 'no logo');
  perform pg_temp.expect_error(format($q$insert into storage.objects (bucket_id, name) values ('photos', '%s/assets/x/p.jpg')$q$, o1),
    '%row-level security%', 'no photo uploads');
  perform pg_temp.expect_error(format($q$insert into storage.objects (bucket_id, name) values ('branding', '%s/logo/0a0a0a0a-1111-4222-8333-444444444444.png')$q$, o1),
    '%row-level security%', 'no logo uploads');
  update organizations set main_colour = '#0f766e' where id = o1;
  perform pg_temp.check((select main_colour from organizations where id = o1) = '#0f766e', 'other settings still change');

  perform pg_temp.act_as('a0000000-0000-0000-0000-00000000000a');
  perform pg_temp.expect_error(format('update organizations set is_sandbox = true, expires_at = now() where id = %s', a),
    '%permission denied%', 'a real company can''t be made a sandbox from the app');
  reset role;
end $$;

-- ---------------------------------------------------------------------------
-- View as a manager.
-- ---------------------------------------------------------------------------
do $$ begin
  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000001');
  perform set_demo_role('viewer');
  perform pg_temp.check(not is_admin() and is_viewer_or_admin() and (select count(*) from assets) = 40,
    'as a manager: reads everything');
  perform pg_temp.expect_error($q$insert into departments (name) values ('No')$q$, '%row-level security%', 'and writes nothing');
  perform pg_temp.expect_error($q$select set_demo_role('owner')$q$, '%admin or viewer%', 'only admin or viewer');
  perform set_demo_role('admin');
  perform pg_temp.check(is_admin(), 'and back to admin');

  perform pg_temp.act_as('a0000000-0000-0000-0000-00000000000a');
  perform pg_temp.expect_error($q$select set_demo_role('viewer')$q$, '%Only in a demo company%', 'a real account can''t use it');
  reset role;
end $$;

-- ---------------------------------------------------------------------------
-- Cleanup: only expired sandboxes go, with everything in them and their visitors.
-- ---------------------------------------------------------------------------
insert into auth.users (id, is_anonymous, created_at) values
  ('d0000000-0000-0000-0000-0000000000f1', true, now() - interval '2 days'),
  ('d0000000-0000-0000-0000-0000000000f2', true, now());

do $$
declare
  a  integer := (select v from ids where k = 'a_org');
  o1 integer := (select v from ids where k = 'o1');
  o2 integer := (select v from ids where k = 'o2');
  a_rows bigint := pg_temp.seen(a);
  o2_rows bigint := pg_temp.seen(o2);
begin
  perform pg_temp.check(not has_function_privilege('authenticated', 'public.purge_demo_sandboxes()', 'execute')
    and not has_function_privilege('anon', 'public.purge_demo_sandboxes()', 'execute')
    and not has_function_privilege('authenticated', 'private.set_demo(boolean)', 'execute'),
    'nobody purges or switches the demo through the API');
  update private.instance_settings set demo_enabled = false;
  perform pg_temp.expect_error('select purge_demo_sandboxes()', '%demo is off%', 'the purge refuses while the demo is off');

  perform private.set_demo(true);
  perform pg_temp.check(exists (select 1 from cron.job where jobname = 'san-purge-demo' and command like '%purge_demo_sandboxes%'),
    'turning the demo on schedules the hourly purge');
  -- A table added later must be added to the purge too.
  perform pg_temp.check(not exists (
      select 1 from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
        and (select prosrc from pg_proc where oid = 'public.purge_demo_sandboxes()'::regprocedure)
            !~ ('delete from public[.]' || c.relname || '[[:space:]]')),
    'the purge names every table');
  perform pg_temp.check(purge_demo_sandboxes() = 0 and pg_temp.seen(o1) > 0, 'nothing has expired yet: nothing goes');

  update organizations set expires_at = now() - interval '1 minute' where id = o1;
  perform pg_temp.check(purge_demo_sandboxes() = 1, 'one expired sandbox removed');
  perform pg_temp.check(pg_temp.seen(o1) = 0, 'every row of it, in every table');
  perform pg_temp.check(pg_temp.seen(o2) = o2_rows and pg_temp.seen(a) = a_rows,
    'the other sandbox and the real company are untouched');
  perform pg_temp.check(not exists (select 1 from auth.users where id in ('d0000000-0000-0000-0000-000000000001',
                                                                          'd0000000-0000-0000-0000-0000000000f1'))
    and (select count(*) from auth.users where id in ('d0000000-0000-0000-0000-000000000002',
         'd0000000-0000-0000-0000-0000000000f2', 'a0000000-0000-0000-0000-00000000000a')) = 3,
    'its visitor and old unused anonymous accounts go; others and real accounts stay');
  perform pg_temp.check(not private.purging(a) and not private.purging(o2) and not private.purging(o1),
    'outside the purge, the append-only and audit rules apply to every company again');

  -- A real company is never purged, even with an old expiry somehow set.
  perform pg_temp.check(not (select is_sandbox from organizations where id = a), 'the real company is not a sandbox');

  perform private.set_demo(false);
  perform pg_temp.check(not exists (select 1 from cron.job where jobname = 'san-purge-demo'),
    'turning it off removes the schedule');
  update private.instance_settings set demo_enabled = true;
end $$;

-- ---------------------------------------------------------------------------
-- Ceilings.
-- ---------------------------------------------------------------------------
update private.instance_settings set demo_hourly_limit = 1;
do $$ begin
  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000003');
  perform pg_temp.expect_error($q$select start_demo('empty')$q$, '%busy%', 'no more than the hourly ceiling');
  reset role;
end $$;
update private.instance_settings set demo_hourly_limit = 60, demo_max_sandboxes = 1;
do $$ begin
  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000003');
  perform pg_temp.expect_error($q$select start_demo('empty')$q$, '%busy%', 'no more than the ceiling at once');
  reset role;
end $$;
update private.instance_settings set demo_max_sandboxes = 300, demo_enabled = false;
do $$ begin
  perform pg_temp.act_as('d0000000-0000-0000-0000-000000000003');
  perform pg_temp.expect_error($q$select start_demo('empty')$q$, '%demo is off%', 'turned off again, it refuses');
  reset role;
end $$;

do $$ begin raise notice 'Demo: all checks passed (sandboxes walled off, locked and capped).'; end $$;

rollback;
