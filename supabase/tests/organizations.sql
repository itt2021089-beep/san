-- Tests for the company settings (phase 1 step 3): the one `organizations` row, its RLS and
-- checks, the public get_branding() function and the public `branding` logo bucket.
--
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/organizations.sql
--
-- One transaction, rolled back. Fake people only.

begin;

set local storage.allow_delete_query = 'true';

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
  ('a0000000-0000-0000-0000-000000000002', 'viewer@example.test'),
  ('a0000000-0000-0000-0000-000000000003', 'nobody@example.test');
insert into public.profiles (id, full_name, role) values
  ('a0000000-0000-0000-0000-000000000001', 'Test Admin', 'admin'),
  ('a0000000-0000-0000-0000-000000000002', 'Test Viewer', 'viewer');

do $$
declare
  admin_id  uuid := 'a0000000-0000-0000-0000-000000000001';
  viewer_id uuid := 'a0000000-0000-0000-0000-000000000002';
  nobody_id uuid := 'a0000000-0000-0000-0000-000000000003';
  org  integer := (select min(id) from organizations);
  logo text := (select min(id) from organizations) || '/logo/0b6c1f2e-3a4d-4e5f-8a9b-0c1d2e3f4a5b.png';
  o record; b record; n int; cols text[];
begin
  -- The example company's row exists. Phase 2: more companies may be added by the database
  -- owner, but never with a company code another company has (tags are unique across them).
  perform pg_temp.check((select count(*) from organizations) = 1, 'the seed has one company');
  perform pg_temp.expect_error(format($q$insert into organizations (name, short_name, company_code) values ('Two', 'Two', %L)$q$,
      (select company_code from organizations where id = org)),
    '%organizations_company_code_key%', 'a second company with the same code is refused');

  -- The default acknowledgement is the five sentences the handover form has always printed.
  select * into o from organizations;
  perform pg_temp.check(cardinality(o.handover_acknowledgement) = 5
    and o.handover_acknowledgement[1] like 'I have received the items listed above%'
    and o.handover_acknowledgement[5] like 'I will return every item and accessory%',
    'the default acknowledgement is the five handover sentences');

  -- ---------------------------------------------------------------------------
  -- Logged out: reads nothing from the table, changes nothing, but get_branding() works and
  -- returns only the four public fields.
  -- ---------------------------------------------------------------------------
  perform pg_temp.act_as(null);
  perform pg_temp.expect_error('select * from organizations', '%permission denied%',
    'a logged-out visitor cannot read organizations');
  perform pg_temp.expect_error($q$update organizations set name = 'Hacked'$q$, '%permission denied%',
    'a logged-out visitor cannot update organizations');
  select count(*) into n from get_branding();
  perform pg_temp.check(n = 1, 'a logged-out visitor gets one branding row');
  reset role;

  select array_agg(a.attname::text order by a.ord) into cols
  from pg_proc p, unnest(p.proargnames, p.proargmodes) with ordinality as a(attname, mode, ord)
  where p.proname = 'get_branding' and p.pronamespace = 'public'::regnamespace and a.mode = 't';
  perform pg_temp.check(cols = array['name', 'short_name', 'logo_path', 'main_colour'],
    format('get_branding() returns only name, short name, logo path and colour (got %s)', cols));
  perform pg_temp.check(pg_get_function_identity_arguments('public.get_branding'::regproc) = '',
    'get_branding() takes no input');

  -- ---------------------------------------------------------------------------
  -- Signed in with no profile: sees nothing.
  -- ---------------------------------------------------------------------------
  perform pg_temp.act_as(nobody_id);
  perform pg_temp.check((select count(*) from organizations) = 0, 'a user with no profile reads no company row');
  update organizations set name = 'Hacked';
  get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'a user with no profile cannot update the company');
  reset role;

  -- ---------------------------------------------------------------------------
  -- Viewer: reads the row, cannot change, add or delete it.
  -- ---------------------------------------------------------------------------
  perform pg_temp.act_as(viewer_id);
  perform pg_temp.check((select count(*) from organizations) = 1, 'a viewer reads the company row');
  update organizations set name = 'Viewer Was Here';
  get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'a viewer cannot update the company');
  perform pg_temp.expect_error($q$insert into organizations (name, short_name, company_code) values ('V', 'V', 'VV')$q$,
    '%permission denied%', 'a viewer cannot insert a company');
  perform pg_temp.expect_error('delete from organizations', '%permission denied%',
    'a viewer cannot delete the company');
  reset role;

  -- ---------------------------------------------------------------------------
  -- Admin: updates the settings; cannot insert or delete; checks refuse bad values.
  -- ---------------------------------------------------------------------------
  perform pg_temp.act_as(admin_id);
  update organizations set
    name = 'Acme Ltd', short_name = 'Acme', company_code = 'ACM', main_colour = '#ff6600',
    currency_code = 'USD', timezone = 'Europe/London', date_format = 'MM/DD/YYYY',
    staff_id_type = 'employee_number', handover_title = 'Equipment Receipt',
    handover_company_line = 'ACME LTD, LONDON',
    handover_acknowledgement = array['I have the items.', 'I will look after them.'];
  get diagnostics n = row_count;
  perform pg_temp.check(n = 1, 'the admin updates the company settings');
  select * into o from organizations;
  perform pg_temp.check(o.company_code = 'ACM' and o.timezone = 'Europe/London'
    and cardinality(o.handover_acknowledgement) = 2 and o.updated_at is not null,
    'the new settings are stored and updated_at is set');

  perform pg_temp.expect_error($q$insert into organizations (name, short_name, company_code) values ('A2', 'A2', 'AA')$q$,
    '%permission denied%', 'the admin cannot insert a second company through the API');
  perform pg_temp.expect_error('delete from organizations', '%permission denied%',
    'the admin cannot delete the company (never-delete rule)');
  perform pg_temp.expect_error($q$update organizations set created_at = now() - interval '1 year'$q$,
    '%permission denied%', 'the admin cannot change created_at');

  -- Company code: 2 to 5 capital letters.
  perform pg_temp.expect_error($q$update organizations set company_code = 'A'$q$, '%company_code_check%', 'a one-letter code is refused');
  perform pg_temp.expect_error($q$update organizations set company_code = 'ABCDEF'$q$, '%company_code_check%', 'a six-letter code is refused');
  perform pg_temp.expect_error($q$update organizations set company_code = 'acm'$q$, '%company_code_check%', 'a lower-case code is refused');
  perform pg_temp.expect_error($q$update organizations set company_code = 'AC1'$q$, '%company_code_check%', 'a code with a digit is refused');
  -- Timezone: a real IANA name.
  perform pg_temp.expect_error($q$update organizations set timezone = 'Mars/Olympus'$q$, '%not a known timezone%', 'an unknown timezone is refused');
  perform pg_temp.expect_error($q$update organizations set timezone = ''$q$, '%not a known timezone%', 'an empty timezone is refused');
  -- Colour: #rrggbb, lower case.
  perform pg_temp.expect_error($q$update organizations set main_colour = 'red'$q$, '%main_colour_check%', 'a colour name is refused');
  perform pg_temp.expect_error($q$update organizations set main_colour = '#fff'$q$, '%main_colour_check%', 'a short hex colour is refused');
  perform pg_temp.expect_error($q$update organizations set main_colour = '#12345g'$q$, '%main_colour_check%', 'a non-hex colour is refused');
  -- The rest.
  perform pg_temp.expect_error($q$update organizations set currency_code = 'usd'$q$, '%currency_code_check%', 'a lower-case currency is refused');
  perform pg_temp.expect_error($q$update organizations set date_format = 'D/M/Y'$q$, '%date_format_check%', 'an unknown date format is refused');
  perform pg_temp.expect_error($q$update organizations set staff_id_type = 'ssn'$q$, '%staff_id_type_check%', 'an unknown staff ID type is refused');
  perform pg_temp.expect_error($q$update organizations set name = '  '$q$, '%name_check%', 'a blank name is refused');
  perform pg_temp.expect_error($q$update organizations set handover_acknowledgement = '{}'$q$, '%handover_acknowledgement_check%', 'no sentences at all is refused');
  perform pg_temp.expect_error($q$update organizations set handover_acknowledgement = array['Fine.', ' ']$q$, '%handover sentence%', 'a blank sentence is refused');

  -- Logo: only a path in logo/ with a random name, and only once the file is uploaded.
  perform pg_temp.expect_error($q$update organizations set logo_path = '1/logo/x.svg'$q$, '%logo_path_check%', 'an SVG or badly named logo path is refused');
  perform pg_temp.expect_error(format('update organizations set logo_path = %L', logo), '%upload the logo first%',
    'a logo that was never uploaded is refused');
  insert into storage.objects (bucket_id, name) values ('branding', logo);
  update organizations set logo_path = logo;
  perform pg_temp.check((select logo_path from organizations) = logo, 'the admin sets an uploaded logo');
  reset role;

  -- get_branding() follows the settings.
  perform pg_temp.act_as(null);
  select * into o from get_branding();
  perform pg_temp.check(o.name = 'Acme Ltd' and o.short_name = 'Acme' and o.logo_path = logo
    and o.main_colour = '#ff6600', 'get_branding() returns the current name, short name, logo and colour');
  reset role;

  -- ---------------------------------------------------------------------------
  -- The `branding` bucket: public, small, images only (no SVG), admin-only uploads.
  -- ---------------------------------------------------------------------------
  select * into b from storage.buckets where id = 'branding';
  perform pg_temp.check(found and b.public = true, 'bucket branding exists and is public');
  perform pg_temp.check(b.file_size_limit = 524288
    and b.allowed_mime_types = array['image/png', 'image/jpeg', 'image/webp'],
    'bucket branding takes PNG, JPEG or WebP up to 512 KB (no SVG)');

  perform pg_temp.act_as(admin_id);
  perform pg_temp.expect_error($q$insert into storage.objects (bucket_id, name) values ('branding', 'other/x.png')$q$,
    '%row-level security%', 'the admin uploads only into <company>/logo/');
  perform pg_temp.expect_error($q$insert into storage.objects (bucket_id, name) values ('branding', 'logo/3b6c1f2e-3a4d-4e5f-8a9b-0c1d2e3f4a5b.png')$q$,
    '%row-level security%', 'the old logo/ folder takes no new uploads');
  perform pg_temp.expect_error($q$insert into storage.objects (bucket_id, name) values ('branding', 'logo/x.svg')$q$,
    '%row-level security%', 'an SVG name is refused');
  update storage.objects set name = org || '/logo/0b6c1f2e-3a4d-4e5f-8a9b-0c1d2e3f4a5c.png' where bucket_id = 'branding';
  get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'the admin cannot rename or overwrite a logo');
  delete from storage.objects where bucket_id = 'branding';
  get diagnostics n = row_count;
  perform pg_temp.check(n = 0, 'the admin cannot delete a logo');
  reset role;

  perform pg_temp.act_as(viewer_id);
  perform pg_temp.expect_error($q$insert into storage.objects (bucket_id, name) values ('branding', '1/logo/1b6c1f2e-3a4d-4e5f-8a9b-0c1d2e3f4a5b.png')$q$,
    '%row-level security%', 'a viewer cannot upload a logo');
  reset role;

  perform pg_temp.act_as(null);
  perform pg_temp.expect_error($q$insert into storage.objects (bucket_id, name) values ('branding', '1/logo/2b6c1f2e-3a4d-4e5f-8a9b-0c1d2e3f4a5b.png')$q$,
    '%row-level security%', 'a logged-out visitor cannot upload a logo');
  perform pg_temp.check((select count(*) from storage.objects where bucket_id = 'branding') = 0,
    'a logged-out visitor cannot list the branding bucket');
  reset role;

  -- Every change to the company row is in the audit log.
  perform pg_temp.check(exists (select 1 from audit_log where table_name = 'organizations' and action = 'update'),
    'company changes are written to the audit log');

  raise notice 'organizations: all checks passed';
end;
$$;

rollback;
