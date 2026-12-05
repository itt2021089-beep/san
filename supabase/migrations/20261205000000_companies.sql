-- Phase 2 step 2: companies and members (docs/BUILD_PLAN.md, phase 2 decisions 1, 2, 5, 8).
--
-- Until now the database held one company: one `organizations` row, kept to one by a unique
-- index. From here it can hold any number, and each signed-in person belongs to exactly one.
--
--   - organizations_one_row goes; company_code becomes unique across the database, so an asset
--     tag (ACM-LAP-001) still names one asset and the QR URL stays /a/<tag> (decision 5).
--   - organizations.id widens to integer (it is about to be on every row of every table).
--   - The three numeric settings (reminder window and the two QR limits) become columns of the
--     company (decision 8). The key/value `settings` table is dropped by the functions step
--     (20261205040000), once nothing reads it any more.
--   - profiles.organization_id: the person's company (decision 1). When the database holds just
--     one company (every self-hosted copy), it fills itself in, so adding a profile by hand in
--     the dashboard works exactly as before.
--   - current_org_id(): the signed-in person's company, read from their profile (decision 2).
--   - _default_org_id(): the default for organization_id on every table (step 3): the caller's
--     company, or, when nobody is signed in (the database owner in the SQL editor, a seed file),
--     the only company if there is exactly one. With two or more companies a row written
--     outside a session must name its company.

drop index public.organizations_one_row;

alter table public.organizations alter column id type integer;

alter table public.organizations
  add constraint organizations_company_code_key unique (company_code);

comment on table public.organizations is
  'One row per company. Every other table''s organization_id points here.';

-- ---------------------------------------------------------------------------
-- The settings that were key/value rows become columns of the company.
-- ---------------------------------------------------------------------------
alter table public.organizations
  add column reminder_window_days    integer not null default 30
    check (reminder_window_days between 1 and 365),
  add column report_rate_limit       integer not null default 3
    check (report_rate_limit between 1 and 1000),
  add column report_rate_limit_total integer not null default 20
    check (report_rate_limit_total between 1 and 10000);

comment on column public.organizations.reminder_window_days is
  'Warranties and services due within this many days show on the dashboard.';
comment on column public.organizations.report_rate_limit is
  'Most QR fault reports per asset per hour.';
comment on column public.organizations.report_rate_limit_total is
  'Most QR fault reports per hour across all of this company''s assets.';

-- Carry the one company's values across. settings_validate kept them in range; the clamp is
-- only there so a hand-edited value cannot stop the migration.
update public.organizations o set
  reminder_window_days = coalesce(
    (select least(greatest((s.value #>> '{}')::numeric::int, 1), 365)
     from public.settings s where s.key = 'reminder_window_days' and jsonb_typeof(s.value) = 'number'),
    30),
  report_rate_limit = coalesce(
    (select least(greatest((s.value #>> '{}')::numeric::int, 1), 1000)
     from public.settings s where s.key = 'report_rate_limit' and jsonb_typeof(s.value) = 'number'),
    3),
  report_rate_limit_total = coalesce(
    (select least(greatest((s.value #>> '{}')::numeric::int, 1), 10000)
     from public.settings s where s.key = 'report_rate_limit_total' and jsonb_typeof(s.value) = 'number'),
    20);

-- The admin edits them in Settings -> Reminders & limits, like the other company columns.
grant update (reminder_window_days, report_rate_limit, report_rate_limit_total)
  on table public.organizations to authenticated;

-- ---------------------------------------------------------------------------
-- Which company: the only one, the caller's, or the default for new rows.
-- ---------------------------------------------------------------------------

-- The id of the company when the database holds exactly one, else null.
create or replace function public._only_org_id()
returns integer
language sql
stable
security definer
set search_path = public
as $$
  select case when count(*) = 1 then min(o.id) end from public.organizations o
$$;

comment on function public._only_org_id() is
  'The company id when the database holds exactly one company, otherwise null.';

alter table public.profiles add column organization_id integer references public.organizations (id);
update public.profiles set organization_id = (select min(id) from public.organizations);
alter table public.profiles
  alter column organization_id set not null,
  alter column organization_id set default public._only_org_id();
create index profiles_organization on public.profiles (organization_id);

comment on column public.profiles.organization_id is
  'The company this person signs in to. Fills itself in when the database has one company.';

-- The signed-in person's company. security definer (like is_admin) so it reads profiles
-- whatever the caller's policies, which keeps policies on profiles from recursing.
create or replace function public.current_org_id()
returns integer
language sql
stable
security definer
set search_path = public
as $$
  select p.organization_id from public.profiles p where p.id = auth.uid()
$$;

comment on function public.current_org_id() is
  'The signed-in person''s company (profiles.organization_id), or null with no profile.';

-- The default for organization_id on every company table (step 3).
create or replace function public._default_org_id()
returns integer
language sql
stable
security definer
set search_path = public
as $$
  select case
    when auth.uid() is not null then public.current_org_id()
    else public._only_org_id()
  end
$$;

comment on function public._default_org_id() is
  'Default organization_id: the caller''s company; outside a session, the only company if there is one.';

-- Policies and column defaults run as the caller, so `authenticated` executes all three.
revoke all on function public._only_org_id(), public.current_org_id(), public._default_org_id()
  from public, anon;
grant execute on function public._only_org_id(), public.current_org_id(), public._default_org_id()
  to authenticated;
