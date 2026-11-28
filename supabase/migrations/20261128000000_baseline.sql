-- SAN baseline: the whole schema in one file (docs/SCHEMA.md describes it).
--
-- SAN started from Phoenix Inventory, whose database grew through 19 migrations. SAN has no live
-- database to upgrade, so it starts from this tidy copy of where those 19 ended, without what
-- Phoenix keeps only for its history (docs/BUILD_PLAN.md, decision 2):
--   - the locations table and every location / desk column;
--   - the move_asset and swap_asset actions;
--   - the v_asset_costs and v_spend_monthly views, the repair-vs-replace settings and the
--     categories' typical replacement cost;
--   - the fault "finding" columns (cause, responsible_employee_id, finding_notes).
-- Every rule is unchanged:
--   - RLS on every table, denying by default; policies use is_admin() / is_viewer_or_admin();
--   - write RPCs are security definer, search_path = public, and call _require_admin() first;
--   - the Change Log and the asset never disagree: each action is one function, and the
--     assets guard trigger refuses any other change to status, holder or department;
--   - nothing is deleted: assets are Retired or Disposed, people are marked Left, and the logs
--     (change_log, stock_movements, audit_log) are append-only;
--   - the audit log is written by triggers only, and read by admin only;
--   - the public QR report is rate-limited, and so are its photo uploads.
-- Company data (departments, stock items, the company name) is not here: supabase/seed.sql holds
-- a fictional example company for local work. What is here is what any company starts with.
--
-- Business dates are Asia/Colombo for now (decision 6 makes that a company setting): the date
-- column defaults use it, and every function that falls back to current_date runs with
-- `set timezone = 'Asia/Colombo'` (supabase/tests/dates.sql checks this).

-- ===========================================================================
-- Default privileges
--
-- Hosted Supabase grants every new table, sequence and function in `public` to anon. Switch
-- that off: anything anon may use is granted explicitly below. Each table still revokes for
-- itself, so this is a second lock, not the only one.
-- ===========================================================================
alter default privileges for role postgres in schema public revoke all on tables    from anon;
alter default privileges for role postgres in schema public revoke all on sequences from anon;
alter default privileges for role postgres in schema public revoke execute on functions from anon;
-- Postgres also grants execute on every new function to PUBLIC (so to anon) as a built-in,
-- database-wide default. A schema-scoped `alter default privileges` cannot take that away;
-- only this global form can.
alter default privileges for role postgres revoke execute on functions from public;

-- ===========================================================================
-- Reference lists
-- ===========================================================================
create table public.departments (
  id         smallint generated always as identity primary key,
  name       text    not null unique,
  is_active  boolean not null default true
);

create table public.categories (
  id                     smallint generated always as identity primary key,
  name                   text    not null unique,
  category_group         text    not null default 'it'
                         check (category_group in ('it', 'facilities')),
  tag_prefix             text    not null unique check (tag_prefix ~ '^[A-Z]{3}$'),
  next_tag_number        int     not null default 1 check (next_tag_number >= 1),
  min_spares             int     not null default 0 check (min_spares >= 0),
  service_interval_days  int     check (service_interval_days > 0),
  custom_fields          jsonb   not null default '[]' check (jsonb_typeof(custom_fields) = 'array'),
  is_active              boolean not null default true
);

create table public.vendors (
  id              bigint generated always as identity primary key,
  name            text    not null unique,
  kind            text    not null default 'both' check (kind in ('supplier', 'service', 'both')),
  contact_person  text,
  phone           text,
  email           text,
  notes           text,
  is_active       boolean not null default true,
  created_at      timestamptz not null default now()
);

-- Consumables. qty_on_hand changes only through stock_movements (its trigger keeps them equal).
create sequence public.stock_code_seq;

create table public.stock_items (
  id             bigint generated always as identity primary key,
  item_code      text    not null unique
                 default 'CON-' || lpad(nextval('public.stock_code_seq')::text, 3, '0'),
  name           text    not null unique,
  unit           text    not null default 'pcs',
  qty_on_hand    int     not null default 0 check (qty_on_hand >= 0),
  reorder_level  int     not null default 0 check (reorder_level >= 0),
  notes          text,
  is_active      boolean not null default true
);

-- Mice and keyboards are accessories, not assets (CLAUDE.md, domain rule 1). One linked to a
-- stock item takes 1 from stock when ticked at issue, and puts 1 back when returned.
create table public.accessory_types (
  id             smallint generated always as identity primary key,
  name           text    not null unique,
  stock_item_id  bigint  references public.stock_items (id),
  is_active      boolean not null default true
);

create table public.settings (
  key    text  primary key,
  value  jsonb not null
);

-- ===========================================================================
-- People and app users
-- ===========================================================================
create table public.employees (
  id             uuid primary key default gen_random_uuid(),
  full_name      text not null check (btrim(full_name) <> ''),
  -- Normalised: no "NIC" prefix, no spaces, uppercase. Old format 9 digits + V/X, new 12 digits.
  nid            text not null unique check (nid ~ '^([0-9]{12}|[0-9]{9}[VX])$'),
  department_id  smallint references public.departments (id),
  designation    text,
  contact_no     text,
  status         text not null default 'active' check (status in ('active', 'left')),
  joined_on      date,
  left_on        date,
  notes          text,
  created_at     timestamptz not null default now(),
  created_by     uuid default auth.uid(),
  updated_at     timestamptz,
  constraint employees_left_needs_date check (status <> 'left' or left_on is not null)
);

-- Accounts are created by hand in the Supabase dashboard (Authentication -> Users -> Add user,
-- auto-confirm). A profiles row is what grants access: a logged-in user with no row reads
-- nothing, and the app shows them the "ask IT for access" screen.
create table public.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  full_name    text        not null,
  role         text        not null check (role in ('admin', 'viewer')),
  employee_id  uuid        references public.employees (id),
  created_at   timestamptz not null default now()
);

comment on table public.profiles is 'App users. No row means no access.';

-- ===========================================================================
-- Assets, the Change Log and handover forms
-- ===========================================================================
create table public.assets (
  id                    uuid primary key default gen_random_uuid(),
  asset_tag             text not null unique check (asset_tag ~ '^PBS-[A-Z]{3}-[0-9]{3,}$'),
  category_id           smallint not null references public.categories (id),
  make                  text,
  model                 text,
  serial_number         text,
  status                text not null default 'spare' check (status in
                        ('in_use', 'spare', 'under_repair', 'faulty', 'lost_stolen', 'retired', 'disposed')),
  condition             text not null default 'good' check (condition in
                        ('new', 'good', 'fair', 'poor', 'damaged')),
  assigned_employee_id  uuid references public.employees (id),
  department_id         smallint references public.departments (id),   -- null = Common
  date_assigned         date,
  specification         text,
  custom_values         jsonb not null default '{}' check (jsonb_typeof(custom_values) = 'object'),
  accessories_note      text,
  purchase_date         date,
  purchase_price        numeric(12,2) check (purchase_price >= 0),
  supplier_id           bigint references public.vendors (id),
  invoice_no            text,
  warranty_until        date,
  label_printed_at      timestamptz,
  notes                 text,
  created_at            timestamptz not null default now(),
  created_by            uuid default auth.uid(),
  updated_at            timestamptz,
  updated_by            uuid,
  constraint assets_spare_has_no_holder   check (status <> 'spare' or assigned_employee_id is null),
  constraint assets_inactive_has_no_holder check (status not in ('retired', 'disposed') or assigned_employee_id is null)
);

create unique index assets_serial_ci on public.assets (upper(serial_number)) where serial_number is not null;
create index assets_category on public.assets (category_id);
create index assets_holder on public.assets (assigned_employee_id);
create index assets_status on public.assets (status);

-- Accessories currently with an asset. Written only by the actions.
create table public.asset_accessories (
  asset_id           uuid     not null references public.assets (id),
  accessory_type_id  smallint not null references public.accessory_types (id),
  primary key (asset_id, accessory_type_id)
);

-- Display numbers come from sequences through column defaults, so the importer can insert the
-- workbook's numbers and then move a sequence past them with setval.
create sequence public.change_no_seq;
create sequence public.handover_no_seq;

create table public.handover_forms (
  id                bigint generated always as identity primary key,
  form_no           text not null unique
                    default 'HO-' || lpad(nextval('public.handover_no_seq')::text, 4, '0'),
  form_date         date not null default (now() at time zone 'Asia/Colombo')::date,
  purpose           text not null check (purpose in ('issue', 'return', 'transfer')),
  employee_id       uuid not null references public.employees (id),
  from_employee_id  uuid references public.employees (id),
  return_condition  text check (return_condition in ('good', 'damaged', 'items_missing')),
  data_backed_up    text check (data_backed_up in ('yes', 'not_needed')),
  remarks           text,
  signed_copy_path  text,
  created_at        timestamptz not null default now(),
  created_by        uuid default auth.uid(),
  constraint handover_transfer_has_from check ((purpose = 'transfer') = (from_employee_id is not null))
);

-- Append-only: written by the actions and triggers, never updated or deleted by anyone.
-- 'location_changed' stays a valid type for Change Log rows imported from an older workbook;
-- nothing in SAN writes one.
create table public.change_log (
  id                   bigint generated always as identity primary key,
  change_no            text not null unique
                       default 'CHG-' || lpad(nextval('public.change_no_seq')::text, 4, '0'),
  change_date          date not null default (now() at time zone 'Asia/Colombo')::date,
  asset_id             uuid not null references public.assets (id),
  change_type          text not null check (change_type in (
                       'received_new', 'issued', 'returned', 'reassigned', 'location_changed',
                       'sent_for_repair', 'back_from_repair', 'upgraded', 'part_replaced',
                       'os_reinstalled', 'retired', 'disposed', 'department_changed',
                       'status_changed', 'accessories_changed')),
  from_employee_id     uuid references public.employees (id),
  to_employee_id       uuid references public.employees (id),
  from_text            text,
  to_text              text,
  condition            text check (condition in ('new', 'good', 'fair', 'poor', 'damaged')),
  accessories          text[] not null default '{}',
  accessories_missing  text[] not null default '{}',
  reason               text,
  handover_form_id     bigint references public.handover_forms (id),
  created_at           timestamptz not null default now(),
  created_by           uuid default auth.uid()
);

create index change_log_asset on public.change_log (asset_id, change_date desc, id desc);
create index change_log_form on public.change_log (handover_form_id) where handover_form_id is not null;

-- ===========================================================================
-- Stock movements (consumables). Stock never goes below 0, and a movement is never edited or
-- deleted: a mistake gets a correcting Adjust.
-- ===========================================================================
create table public.stock_movements (
  id             bigint generated always as identity primary key,
  stock_item_id  bigint not null references public.stock_items (id),
  movement_date  date   not null default (now() at time zone 'Asia/Colombo')::date,
  movement_type  text   not null check (movement_type in
                 ('received', 'issued', 'returned', 'adjusted', 'written_off')),
  qty_change     int    not null check (qty_change <> 0),
  employee_id    uuid     references public.employees (id),
  department_id  smallint references public.departments (id),
  change_log_id  bigint   references public.change_log (id),
  vendor_id      bigint   references public.vendors (id),
  unit_cost      numeric(12,2) check (unit_cost >= 0),
  reference      text,
  notes          text,
  created_at     timestamptz not null default now(),
  created_by     uuid default auth.uid(),
  -- In comes positive, out comes negative; an adjustment can go either way.
  constraint stock_movements_sign check (
    (movement_type in ('received', 'returned') and qty_change > 0)
    or (movement_type in ('issued', 'written_off') and qty_change < 0)
    or movement_type = 'adjusted')
);

create index stock_movements_item on public.stock_movements (stock_item_id, movement_date desc, id desc);
create index stock_movements_change on public.stock_movements (change_log_id) where change_log_id is not null;

-- ===========================================================================
-- Service jobs and faults
--
-- Work on existing assets is a service job with one line per asset (CLAUDE.md, rule 6). Each
-- cost lives in one place (rule 7): a fault fixed inside a service job carries cost 0 and the
-- cost sits on the service line. A fault records who reported it and who held the asset then
-- (rule 8). Service lines come before fault_log so a fault can point at one.
-- ===========================================================================
create sequence public.fault_no_seq;
create sequence public.service_no_seq;

create table public.service_jobs (
  id             bigint generated always as identity primary key,
  job_no         text not null unique
                 default 'SRV-' || lpad(nextval('public.service_no_seq')::text, 4, '0'),
  vendor_id      bigint references public.vendors (id),
  job_type       text not null check (job_type in
                 ('cleaning', 'repair', 'service', 'inspection', 'installation')),
  service_date   date not null default (now() at time zone 'Asia/Colombo')::date,
  invoice_no     text,
  invoice_total  numeric(12,2) check (invoice_total >= 0),
  notes          text,
  created_at     timestamptz not null default now(),
  created_by     uuid default auth.uid()
);

create table public.service_lines (
  id             bigint generated always as identity primary key,
  job_id         bigint not null references public.service_jobs (id) on delete cascade,
  asset_id       uuid   not null references public.assets (id),
  work_done      text   not null check (btrim(work_done) <> ''),
  cost           numeric(12,2) not null default 0 check (cost >= 0),
  next_due_date  date,
  notes          text
);

create index service_lines_job on public.service_lines (job_id);
create index service_lines_asset on public.service_lines (asset_id);

create table public.fault_log (
  id                       bigint generated always as identity primary key,
  fault_no                 text not null unique
                           default 'FLT-' || lpad(nextval('public.fault_no_seq')::text, 4, '0'),
  asset_id                 uuid not null references public.assets (id),
  date_reported            date not null default (now() at time zone 'Asia/Colombo')::date,
  source                   text not null default 'admin' check (source in ('admin', 'qr')),
  reported_by_employee_id  uuid references public.employees (id),
  reported_by_name         text,
  holder_employee_id       uuid references public.employees (id),
  description              text not null check (btrim(description) <> ''),
  status                   text not null default 'open'
                           check (status in ('open', 'in_progress', 'with_vendor', 'closed')),
  action_taken             text,
  vendor_id                bigint references public.vendors (id),
  cost                     numeric(12,2) not null default 0 check (cost >= 0),
  under_warranty           boolean not null default false,
  service_line_id          bigint references public.service_lines (id),
  date_closed              date,
  remarks                  text,
  created_at               timestamptz not null default now(),
  created_by               uuid default auth.uid(),
  updated_at               timestamptz,
  constraint fault_closed_has_date check (status <> 'closed' or date_closed is not null),
  -- Rule 7: fixed inside a service job means the cost is on the service line, not here.
  constraint fault_service_line_costs_nothing check (service_line_id is null or cost = 0)
);

create index fault_log_asset on public.fault_log (asset_id, date_reported desc);
create index fault_log_open on public.fault_log (status) where status <> 'closed';

-- ===========================================================================
-- Photos. The files live in the private Storage bucket `photos` (bottom of this file); a row
-- says what each one is a photo of. Never deleted: no delete grant or policy anywhere.
-- ===========================================================================
create table public.photos (
  id            bigint generated always as identity primary key,
  entity_type   text not null check (entity_type in
                ('asset', 'change_log', 'fault', 'handover_form', 'service_job')),
  entity_id     text not null check (btrim(entity_id) <> ''),
  kind          text not null check (kind in
                ('issue', 'return', 'damage', 'signed_form', 'invoice', 'asset', 'report')),
  storage_path  text not null unique,
  created_at    timestamptz not null default now(),
  created_by    uuid default auth.uid(),
  -- The file sits in the folder for what it is a photo of (a QR report's photo in reports/).
  constraint photos_path_matches check (
    storage_path ~ ('^' || case entity_type
                             when 'asset'         then 'assets/[^/]+'
                             when 'change_log'    then 'changes/[^/]+'
                             when 'fault'         then '(faults/[^/]+|reports)'
                             when 'handover_form' then 'handover/[^/]+'
                             when 'service_job'   then 'service/[^/]+'
                           end || '/.+')
    -- No empty, "." or ".." parts, and it names a file rather than a folder.
    and storage_path !~ '(^|/)\.{0,2}(/|$)')
);

create index photos_entity on public.photos (entity_type, entity_id);

-- ===========================================================================
-- Audit log: before-and-after copies of every change to the main tables, written by a trigger
-- only. Admin reads it; nobody writes, changes or deletes it through the API.
-- ===========================================================================
create table public.audit_log (
  id          bigint generated always as identity primary key,
  table_name  text not null,
  record_id   text not null,
  action      text not null check (action in ('insert', 'update', 'delete')),
  old_data    jsonb,
  new_data    jsonb,
  user_id     uuid default auth.uid(),
  at          timestamptz not null default now()
);

create index audit_log_record on public.audit_log (table_name, record_id, at desc);
create index audit_log_user on public.audit_log (user_id, id desc);
create index audit_log_table on public.audit_log (table_name, id desc);

-- ===========================================================================
-- Role helpers
--
-- security definer so they can read profiles whatever the caller's own policies, which stops a
-- policy on profiles from recursing into itself. search_path is pinned so a caller cannot
-- shadow `profiles` with their own object.
-- ===========================================================================
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'admin'
  );
$$;

comment on function public.is_admin() is
  'True when the caller has a profiles row with role = admin.';

create or replace function public.is_viewer_or_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid()
  );
$$;

comment on function public.is_viewer_or_admin() is
  'True when the caller has any profiles row, i.e. admin or viewer.';

-- ===========================================================================
-- Internal helpers (callable only from the functions below; no grants)
-- ===========================================================================
create or replace function public._require_admin()
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'not allowed' using errcode = '42501';
  end if;
end;
$$;

-- set_config(..., true) lasts until the end of the TRANSACTION, not the function. So each action
-- switches the flag on, and puts back the previous value before it returns; otherwise a direct
-- update later in the same transaction (SQL editor, a future function) would slip past the
-- guard. On an error the whole transaction rolls back, flag included.
create or replace function public._allow_asset_moves()
returns text
language plpgsql
set search_path = public
as $$
declare
  previous text := coalesce(current_setting('app.via_rpc', true), '');
begin
  perform set_config('app.via_rpc', 'on', true);
  return previous;
end;
$$;

create or replace function public._restore_asset_moves(p_previous text)
returns void
language sql
set search_path = public
as $$
  select set_config('app.via_rpc', coalesce(p_previous, ''), true);
$$;

-- Names of accessory types, for the readable copy on a Change Log row.
create or replace function public._accessory_names(p_ids smallint[])
returns text[]
language sql
stable
set search_path = public
as $$
  select coalesce(array_agg(name order by name), '{}')
  from public.accessory_types where id = any (coalesce(p_ids, '{}'));
$$;

-- jsonb array of numbers -> smallint[]
create or replace function public._smallint_array(p jsonb)
returns smallint[]
language sql
immutable
as $$
  select coalesce(array_agg(value::smallint), '{}')
  from jsonb_array_elements_text(coalesce(p, '[]'));
$$;

-- The status labels used on screen (src/lib/constants.ts), for the Change Log's from / to text.
create or replace function public._status_label(p_status text)
returns text
language sql
immutable
as $$
  select case p_status
    when 'in_use' then 'In Use' when 'spare' then 'Spare' when 'under_repair' then 'Under Repair'
    when 'faulty' then 'Faulty' when 'lost_stolen' then 'Lost / Stolen'
    when 'retired' then 'Retired' when 'disposed' then 'Disposed' else p_status end
$$;

create or replace function public._department_name(p_id smallint)
returns text
language sql
stable
set search_path = public
as $$ select coalesce((select name from public.departments where id = p_id), 'Common') $$;

-- A tag as typed or scanned: trimmed and upper-cased, or null if it cannot be a tag.
create or replace function public._clean_tag(p_tag text)
returns text
language sql
immutable
as $$
  select case
    when p_tag is null or char_length(p_tag) > 40 then null
    else nullif(upper(btrim(p_tag)), '')
  end
$$;

-- A setting that holds a whole number, with a fallback if it is missing or not a number.
create or replace function public._int_setting(p_key text, p_default int)
returns int
language sql
stable
set search_path = public
as $$
  select coalesce(
    (select case when jsonb_typeof(value) = 'number' then (value #>> '{}')::int end
     from public.settings where key = p_key),
    p_default)
$$;

-- Takes one of an accessory's stock item for a change row. Refuses, by name, if there is none.
create or replace function public._accessory_stock_out(
  p_accessory_type_id smallint,
  p_change_log_id     bigint,
  p_employee_id       uuid,
  p_department_id     smallint,
  p_date              date,
  p_reference         text
)
returns void
language plpgsql
set search_path = public
as $$
declare
  acc  public.accessory_types;
  item public.stock_items;
begin
  select * into acc from public.accessory_types where id = p_accessory_type_id;
  if acc.stock_item_id is null then return; end if;
  select * into item from public.stock_items where id = acc.stock_item_id;
  if item.qty_on_hand < 1 then
    raise exception '% stock is %. Untick %, or receive stock first.', item.name, item.qty_on_hand, acc.name
      using errcode = 'check_violation';
  end if;
  insert into public.stock_movements (
    stock_item_id, movement_date, movement_type, qty_change, employee_id, department_id,
    change_log_id, reference)
  values (item.id, p_date, 'issued', -1, p_employee_id, p_department_id, p_change_log_id, p_reference);
end;
$$;

create or replace function public._accessory_stock_back(
  p_accessory_type_id smallint,
  p_change_log_id     bigint,
  p_employee_id       uuid,
  p_date              date,
  p_reference         text
)
returns void
language plpgsql
set search_path = public
as $$
declare
  stock_id bigint;
begin
  select stock_item_id into stock_id from public.accessory_types where id = p_accessory_type_id;
  if stock_id is null then return; end if;
  insert into public.stock_movements (
    stock_item_id, movement_date, movement_type, qty_change, employee_id, change_log_id, reference)
  values (stock_id, p_date, 'returned', 1, p_employee_id, p_change_log_id, p_reference);
end;
$$;

-- ===========================================================================
-- Trigger functions and triggers
-- ===========================================================================
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create trigger employees_updated_at before update on public.employees
  for each row execute function public.set_updated_at();

create or replace function public.assets_set_updated()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.updated_at := now();
  new.updated_by := auth.uid();
  return new;
end;
$$;

create trigger assets_updated before update on public.assets
  for each row execute function public.assets_set_updated();

-- The guard. Movement columns change only inside the actions, which set app.via_rpc = 'on' for
-- their own transaction (_allow_asset_moves). The tag never changes.
create or replace function public.assets_guard()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if tg_op = 'UPDATE' and new.asset_tag is distinct from old.asset_tag then
    raise exception 'An asset tag never changes (% -> %)', old.asset_tag, new.asset_tag;
  end if;

  if coalesce(current_setting('app.via_rpc', true), '') = 'on' then
    return new;
  end if;

  if tg_op = 'INSERT' then
    raise exception 'Add assets with add_assets(), so the Change Log gets its Received row';
  end if;

  if new.status               is distinct from old.status
  or new.assigned_employee_id is distinct from old.assigned_employee_id
  or new.department_id        is distinct from old.department_id then
    raise exception 'Status, holder and department change only through the Issue, Return, '
                    'Transfer, Change status, Change department, Retire and Dispose actions';
  end if;

  return new;
end;
$$;

create trigger assets_guard before insert or update on public.assets
  for each row execute function public.assets_guard();

-- "Mark as left" is blocked while the person still holds anything.
create or replace function public.employees_left_guard()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  held text;
begin
  if new.status = 'left' and old.status is distinct from 'left' then
    select string_agg(asset_tag, ', ' order by asset_tag) into held
    from public.assets where assigned_employee_id = new.id;
    if held is not null then
      raise exception 'Still holds: %. Return or transfer these first.', held;
    end if;
  end if;
  return new;
end;
$$;

create trigger employees_left_guard before update on public.employees
  for each row execute function public.employees_left_guard();

-- An asset someone holds serves that person's department, and follows it (CLAUDE.md, rule 3).
-- Only admin can update employees (RLS); this is security definer because nobody may write the
-- Change Log directly.
create or replace function public.employees_department_follow()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  moves_prev text;
begin
  if new.department_id is not distinct from old.department_id then
    return new;
  end if;
  moves_prev := public._allow_asset_moves();

  insert into public.change_log (asset_id, change_type, to_employee_id, from_text, to_text, reason)
  select a.id, 'department_changed', new.id, public._department_name(a.department_id),
         public._department_name(new.department_id),
         'Follows ' || new.full_name || ' to ' || public._department_name(new.department_id)
  from public.assets a
  where a.assigned_employee_id = new.id
    and a.department_id is distinct from new.department_id;

  update public.assets set department_id = new.department_id
  where assigned_employee_id = new.id and department_id is distinct from new.department_id;

  perform public._restore_asset_moves(moves_prev);
  return new;
end;
$$;

create trigger employees_department_follow after update of department_id on public.employees
  for each row execute function public.employees_department_follow();

-- Tag numbers are never reused. The Settings page edits categories, so the counter may only go
-- up, and the prefix is fixed once any asset carries it.
create or replace function public.categories_tag_guard()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.next_tag_number < old.next_tag_number then
    raise exception 'The next tag number can only go up (tag numbers are never reused)';
  end if;
  if new.tag_prefix is distinct from old.tag_prefix
     and exists (select 1 from public.assets where category_id = old.id) then
    raise exception 'The % prefix is already on asset tags, so it cannot change', old.tag_prefix;
  end if;
  return new;
end;
$$;

create trigger categories_tag_guard before update on public.categories
  for each row execute function public.categories_tag_guard();

-- Settings edited in the app must hold a sensible value.
create or replace function public.settings_validate()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  hi int;
begin
  hi := case new.key
    when 'reminder_window_days'    then 365
    when 'report_rate_limit'       then 1000
    when 'report_rate_limit_total' then 10000
  end;
  if hi is not null then
    if jsonb_typeof(new.value) <> 'number' or (new.value #>> '{}') !~ '^[0-9]+$'
       or (new.value #>> '{}')::numeric < 1 or (new.value #>> '{}')::numeric > hi then
      raise exception 'Setting % must be a whole number from 1 to %', new.key, hi;
    end if;
  end if;
  return new;
end;
$$;

create trigger settings_validate before insert or update on public.settings
  for each row execute function public.settings_validate();

-- qty_on_hand changes only through a movement.
create or replace function public.stock_items_qty_guard()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if coalesce(current_setting('app.stock_move', true), '') = 'on' then
    return new;
  end if;
  if tg_op = 'INSERT' and new.qty_on_hand <> 0 then
    raise exception 'A new stock item starts at 0. Record what you have with Receive.';
  end if;
  if tg_op = 'UPDATE' and new.qty_on_hand is distinct from old.qty_on_hand then
    raise exception 'Stock changes only through a movement: Receive, Issue, Adjust or Write off';
  end if;
  return new;
end;
$$;

create trigger stock_items_qty_guard before insert or update on public.stock_items
  for each row execute function public.stock_items_qty_guard();

-- Applies a movement to its item. Refuses anything that would leave less than 0.
create or replace function public.stock_movements_apply()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  item     public.stock_items;
  previous text := coalesce(current_setting('app.stock_move', true), '');
begin
  -- RLS checks the insert only after this trigger has run, so say no here first.
  if current_user in ('anon', 'authenticated') and not public.is_admin() then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select * into item from public.stock_items where id = new.stock_item_id for update;
  if not found then
    raise exception 'Unknown stock item %', new.stock_item_id;
  end if;
  if item.qty_on_hand + new.qty_change < 0 then
    raise exception '% stock is %, so % cannot be taken out', item.name, item.qty_on_hand, -new.qty_change
      using errcode = 'check_violation';
  end if;

  -- Same pattern as the asset guard: switch on for this update, put back what was there.
  perform set_config('app.stock_move', 'on', true);
  update public.stock_items set qty_on_hand = qty_on_hand + new.qty_change where id = item.id;
  perform set_config('app.stock_move', previous, true);
  return new;
end;
$$;

create trigger stock_movements_apply before insert on public.stock_movements
  for each row execute function public.stock_movements_apply();

create or replace function public.stock_movements_append_only()
returns trigger
language plpgsql
as $$
begin
  raise exception 'Stock movements are permanent. Fix a mistake with an Adjust.';
end;
$$;

create trigger stock_movements_append_only before update or delete on public.stock_movements
  for each row execute function public.stock_movements_append_only();

-- Next due date: service date + the category's interval, unless one was given.
create or replace function public.service_lines_next_due()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.next_due_date is null then
    select j.service_date + c.service_interval_days
    into new.next_due_date
    from public.service_jobs j, public.assets a
    join public.categories c on c.id = a.category_id
    where j.id = new.job_id and a.id = new.asset_id and c.service_interval_days is not null;
  end if;
  return new;
end;
$$;

create trigger service_lines_next_due before insert or update on public.service_lines
  for each row execute function public.service_lines_next_due();

create or replace function public.fault_log_fill()
returns trigger
language plpgsql
set search_path = public
set timezone = 'Asia/Colombo'
as $$
begin
  -- Who held it when it was reported: from the asset, unless the caller already knows.
  if tg_op = 'INSERT' and new.holder_employee_id is null then
    select assigned_employee_id into new.holder_employee_id
    from public.assets where id = new.asset_id;
  end if;
  -- Linking a fault to a service line forces its cost to 0 (the line carries the cost).
  if new.service_line_id is not null then
    new.cost := 0;
    if new.service_line_id is distinct from (case when tg_op = 'UPDATE' then old.service_line_id end)
       and not exists (select 1 from public.service_lines
                       where id = new.service_line_id and asset_id = new.asset_id) then
      raise exception 'That service line is for a different asset';
    end if;
  end if;
  -- Closing without a date means today.
  if new.status = 'closed' and new.date_closed is null then
    new.date_closed := current_date;
  end if;
  if tg_op = 'UPDATE' then
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create trigger fault_log_fill before insert or update on public.fault_log
  for each row execute function public.fault_log_fill();

-- security definer: it must write audit_log, which no API role can.
create or replace function public.write_audit_log()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  row_data jsonb := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
begin
  insert into public.audit_log (table_name, record_id, action, old_data, new_data)
  values (
    tg_table_name,
    coalesce(row_data ->> 'id', row_data ->> 'key',
             (row_data ->> 'asset_id') || ':' || (row_data ->> 'accessory_type_id')),
    lower(tg_op),
    case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end,
    case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end
  );
  return null;
end;
$$;

do $$
declare
  t text;
begin
  foreach t in array array['employees', 'assets', 'asset_accessories', 'categories',
                           'accessory_types', 'vendors', 'stock_items', 'profiles', 'settings',
                           'fault_log', 'service_jobs', 'service_lines']
  loop
    execute format('create trigger %I after insert or update or delete on public.%I '
                   'for each row execute function public.write_audit_log()', t || '_audit', t);
  end loop;
end;
$$;

-- ===========================================================================
-- The asset actions
--
-- Each one is security definer with search_path = public, calls _require_admin() first, runs as
-- one transaction (so the asset and its Change Log rows change together or not at all), and
-- switches on app.via_rpc for that transaction only, which is what lets it past the guard.
-- ===========================================================================

-- next_asset_tag(category_id): PBS-<prefix>-<NNN>, never reused.
create or replace function public.next_asset_tag(p_category_id smallint)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  c record;
begin
  perform public._require_admin();

  select tag_prefix, next_tag_number into c
  from public.categories where id = p_category_id
  for update;
  if not found then
    raise exception 'Unknown category %', p_category_id;
  end if;

  update public.categories set next_tag_number = c.next_tag_number + 1 where id = p_category_id;
  return 'PBS-' || c.tag_prefix || '-' || lpad(c.next_tag_number::text, 3, '0');
end;
$$;

-- add_assets(category, qty, fields, serials): bulk-create Spare assets, each with a Received
-- (New) row. Returns the new tags in order. Also used for "Duplicate this asset".
-- fields: make, model, condition, specification, custom_values, accessories_note,
--         purchase_date, purchase_price, supplier_id, invoice_no, warranty_until, notes,
--         department_id, received_date (default: today), reason
create or replace function public.add_assets(
  p_category_id smallint,
  p_qty         int,
  p_fields      jsonb default '{}',
  p_serials     text[] default '{}'
)
returns text[]
language plpgsql
security definer
set search_path = public
set timezone = 'Asia/Colombo'
as $$
declare
  moves_prev text;
  f        jsonb := coalesce(p_fields, '{}');
  serials  text[] := coalesce(p_serials, '{}');
  rdate    date := coalesce((f ->> 'received_date')::date, current_date);
  tags     text[] := '{}';
  tag      text;
  new_id   uuid;
  serial   text;
begin
  perform public._require_admin();

  if p_qty is null or p_qty < 1 or p_qty > 200 then
    raise exception 'Quantity must be between 1 and 200';
  end if;
  if cardinality(serials) > p_qty then
    raise exception 'More serial numbers (%) than assets (%)', cardinality(serials), p_qty;
  end if;
  if not exists (select 1 from public.categories where id = p_category_id and is_active) then
    raise exception 'Unknown or inactive category %', p_category_id;
  end if;

  moves_prev := public._allow_asset_moves();

  for i in 1 .. p_qty loop
    tag := public.next_asset_tag(p_category_id);
    serial := nullif(btrim(serials[i]), '');

    insert into public.assets (
      asset_tag, category_id, make, model, serial_number, status, condition,
      department_id, specification, custom_values, accessories_note,
      purchase_date, purchase_price, supplier_id, invoice_no, warranty_until, notes)
    values (
      tag, p_category_id, nullif(btrim(f ->> 'make'), ''), nullif(btrim(f ->> 'model'), ''),
      serial, 'spare', coalesce(f ->> 'condition', 'new'),
      (f ->> 'department_id')::smallint, nullif(btrim(f ->> 'specification'), ''),
      coalesce(f -> 'custom_values', '{}'), nullif(btrim(f ->> 'accessories_note'), ''),
      (f ->> 'purchase_date')::date, (f ->> 'purchase_price')::numeric,
      (f ->> 'supplier_id')::bigint, nullif(btrim(f ->> 'invoice_no'), ''),
      (f ->> 'warranty_until')::date, nullif(btrim(f ->> 'notes'), ''))
    returning id into new_id;

    insert into public.change_log (change_date, asset_id, change_type, condition, reason)
    values (rdate, new_id, 'received_new', coalesce(f ->> 'condition', 'new'),
            nullif(btrim(f ->> 'reason'), ''));

    tags := tags || tag;
  end loop;

  perform public._restore_asset_moves(moves_prev);
  return tags;
end;
$$;

-- issue_assets: Spare -> In Use with a person. items: [{asset_id, condition, accessory_type_ids}]
-- The department follows the person; the date defaults to today. Each ticked accessory linked to
-- a stock item takes 1 from stock, only when newly handed over. Returns the HO form number when
-- p_make_form, else null.
create or replace function public.issue_assets(
  p_employee_id uuid,
  p_items       jsonb,
  p_issue_date  date default null,
  p_reason      text default null,
  p_make_form   boolean default false
)
returns text
language plpgsql
security definer
set search_path = public
set timezone = 'Asia/Colombo'
as $$
declare
  moves_prev text;
  emp      public.employees;
  a        public.assets;
  item     jsonb;
  acc_ids  smallint[];
  had_ids  smallint[];
  acc      smallint;
  idate    date := coalesce(p_issue_date, current_date);
  form     public.handover_forms;
  chg_id   bigint;
begin
  perform public._require_admin();

  select * into emp from public.employees where id = p_employee_id;
  if not found then raise exception 'Unknown employee'; end if;
  if emp.status <> 'active' then raise exception '% has left', emp.full_name; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Pick at least one asset to issue';
  end if;

  if p_make_form then
    insert into public.handover_forms (form_date, purpose, employee_id, remarks)
    values (idate, 'issue', emp.id, nullif(btrim(p_reason), ''))
    returning * into form;
  end if;

  moves_prev := public._allow_asset_moves();

  for item in select * from jsonb_array_elements(p_items) loop
    select * into a from public.assets where id = (item ->> 'asset_id')::uuid for update;
    if not found then raise exception 'Unknown asset %', item ->> 'asset_id'; end if;
    if a.status <> 'spare' then
      raise exception '% is not Spare (it is %), so it cannot be issued', a.asset_tag, a.status;
    end if;

    acc_ids := public._smallint_array(item -> 'accessory_type_ids');
    select coalesce(array_agg(accessory_type_id), '{}') into had_ids
    from public.asset_accessories where asset_id = a.id;

    update public.assets set
      status = 'in_use',
      assigned_employee_id = emp.id,
      department_id = emp.department_id,
      date_assigned = idate,
      condition = coalesce(item ->> 'condition', a.condition)
    where id = a.id;

    delete from public.asset_accessories where asset_id = a.id;
    insert into public.asset_accessories (asset_id, accessory_type_id)
    select a.id, unnest(acc_ids) on conflict do nothing;

    insert into public.change_log (
      change_date, asset_id, change_type, to_employee_id, condition, accessories, reason,
      handover_form_id)
    values (
      idate, a.id, 'issued', emp.id,
      coalesce(item ->> 'condition', a.condition), public._accessory_names(acc_ids),
      nullif(btrim(p_reason), ''), form.id)
    returning id into chg_id;

    -- Stock: only what is newly handed over with this asset.
    foreach acc in array acc_ids loop
      if not acc = any (had_ids) then
        perform public._accessory_stock_out(acc, chg_id, emp.id, emp.department_id, idate,
                                            'Issued with ' || a.asset_tag);
      end if;
    end loop;
  end loop;

  perform public._restore_asset_moves(moves_prev);
  return form.form_no;
end;
$$;

-- return_assets: back to IT. All items must be held by the same person (or by nobody).
-- items: [{asset_id, condition, accessories_returned, accessories_missing,
--          next_status: 'spare'|'under_repair'|'faulty', fault_description?}]
-- Returned accessories linked to a stock item go back into stock, so they come off the asset;
-- other returned accessories (charger, bag) stay with it. Missing ones come off. The asset then
-- serves no department. A fault_description opens a fault (FLT-).
create or replace function public.return_assets(
  p_items             jsonb,
  p_return_condition  text default null,
  p_data_backed_up    text default null,
  p_remarks           text default null,
  p_make_form         boolean default false,
  p_return_date       date default null
)
returns text
language plpgsql
security definer
set search_path = public
set timezone = 'Asia/Colombo'
as $$
declare
  moves_prev  text;
  a           public.assets;
  item        jsonb;
  holder      uuid;
  first       boolean := true;
  returned    smallint[];
  missing     smallint[];
  current_acc smallint[];
  acc         smallint;
  nstatus     text;
  rdate       date := coalesce(p_return_date, current_date);
  reason      text;
  fault_text  text;
  fault_no    text;
  form        public.handover_forms;
  chg_id      bigint;
begin
  perform public._require_admin();

  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Pick at least one asset to return';
  end if;

  -- Lock every asset first, and check they share one holder.
  for item in select * from jsonb_array_elements(p_items) loop
    select * into a from public.assets where id = (item ->> 'asset_id')::uuid for update;
    if not found then raise exception 'Unknown asset %', item ->> 'asset_id'; end if;
    if a.status <> 'in_use' then
      raise exception '% is not In Use (it is %), so it cannot be returned', a.asset_tag, a.status;
    end if;
    if first then
      holder := a.assigned_employee_id; first := false;
    elsif holder is distinct from a.assigned_employee_id then
      raise exception 'Return one person''s items at a time (% is held by someone else)', a.asset_tag;
    end if;
  end loop;

  if p_make_form then
    if holder is null then
      raise exception 'A handover form needs a person; these items have no holder';
    end if;
    insert into public.handover_forms (form_date, purpose, employee_id, return_condition, data_backed_up, remarks)
    values (rdate, 'return', holder, p_return_condition, p_data_backed_up, nullif(btrim(p_remarks), ''))
    returning * into form;
  end if;

  moves_prev := public._allow_asset_moves();

  for item in select * from jsonb_array_elements(p_items) loop
    select * into a from public.assets where id = (item ->> 'asset_id')::uuid;
    nstatus := coalesce(item ->> 'next_status', 'spare');
    if nstatus not in ('spare', 'under_repair', 'faulty') then
      raise exception 'After a return the status must be Spare, Under Repair or Faulty, not %', nstatus;
    end if;

    returned := public._smallint_array(item -> 'accessories_returned');
    missing  := public._smallint_array(item -> 'accessories_missing');
    select coalesce(array_agg(accessory_type_id), '{}') into current_acc
    from public.asset_accessories where asset_id = a.id;
    if not (returned || missing) <@ current_acc then
      raise exception '% was not issued with all of those accessories', a.asset_tag;
    end if;

    -- A fault, opened while the asset still shows who held it.
    fault_text := nullif(btrim(item ->> 'fault_description'), '');
    fault_no := null;
    if fault_text is not null then
      insert into public.fault_log (
        asset_id, date_reported, reported_by_employee_id, holder_employee_id, description)
      values (a.id, rdate, a.assigned_employee_id, a.assigned_employee_id, fault_text)
      returning fault_log.fault_no into fault_no;
    end if;

    -- Stock-linked accessories go back to stock; missing ones are gone.
    delete from public.asset_accessories aa
    using public.accessory_types t
    where aa.asset_id = a.id and t.id = aa.accessory_type_id
      and (aa.accessory_type_id = any (missing)
           or (aa.accessory_type_id = any (returned) and t.stock_item_id is not null));

    update public.assets set
      status = nstatus,
      assigned_employee_id = null,
      department_id = null,
      date_assigned = null,
      condition = coalesce(item ->> 'condition', a.condition)
    where id = a.id;

    reason := nullif(concat_ws(' | ', nullif(btrim(p_remarks), ''),
                               case when fault_no is not null then fault_no || ': ' || fault_text end), '');

    insert into public.change_log (
      change_date, asset_id, change_type, from_employee_id, condition, accessories,
      accessories_missing, reason, handover_form_id)
    values (
      rdate, a.id, 'returned', a.assigned_employee_id,
      coalesce(item ->> 'condition', a.condition), public._accessory_names(returned),
      public._accessory_names(missing), reason, form.id)
    returning id into chg_id;

    foreach acc in array returned loop
      perform public._accessory_stock_back(acc, chg_id, a.assigned_employee_id, rdate,
                                           'Returned with ' || a.asset_tag);
    end loop;
  end loop;

  perform public._restore_asset_moves(moves_prev);
  return form.form_no;
end;
$$;

-- transfer_assets: from one person to another. The department follows the new person, and the
-- accessories go with the asset.
create or replace function public.transfer_assets(
  p_from_employee_id uuid,
  p_to_employee_id   uuid,
  p_asset_ids        uuid[],
  p_make_form        boolean default false,
  p_transfer_date    date default null,
  p_reason           text default null
)
returns text
language plpgsql
security definer
set search_path = public
set timezone = 'Asia/Colombo'
as $$
declare
  moves_prev text;
  src    public.employees;
  dst    public.employees;
  a      public.assets;
  tdate  date := coalesce(p_transfer_date, current_date);
  form   public.handover_forms;
begin
  perform public._require_admin();

  select * into src from public.employees where id = p_from_employee_id;
  if not found then raise exception 'Unknown employee (from)'; end if;
  select * into dst from public.employees where id = p_to_employee_id;
  if not found then raise exception 'Unknown employee (to)'; end if;
  if src.id = dst.id then raise exception 'Pick two different people'; end if;
  if dst.status <> 'active' then raise exception '% has left', dst.full_name; end if;
  if coalesce(cardinality(p_asset_ids), 0) = 0 then raise exception 'Pick at least one asset'; end if;

  if p_make_form then
    insert into public.handover_forms (form_date, purpose, employee_id, from_employee_id, remarks)
    values (tdate, 'transfer', dst.id, src.id, nullif(btrim(p_reason), ''))
    returning * into form;
  end if;

  moves_prev := public._allow_asset_moves();

  for a in select * from public.assets where id = any (p_asset_ids) order by asset_tag for update loop
    if a.status <> 'in_use' or a.assigned_employee_id is distinct from src.id then
      raise exception '% is not held by %', a.asset_tag, src.full_name;
    end if;

    update public.assets set
      assigned_employee_id = dst.id,
      department_id = dst.department_id,
      date_assigned = tdate
    where id = a.id;

    insert into public.change_log (
      change_date, asset_id, change_type, from_employee_id, to_employee_id, condition,
      accessories, reason, handover_form_id)
    values (
      tdate, a.id, 'reassigned', src.id, dst.id, a.condition,
      (select public._accessory_names(array_agg(accessory_type_id))
       from public.asset_accessories where asset_id = a.id),
      nullif(btrim(p_reason), ''), form.id);
  end loop;

  if (select count(*) from public.assets where id = any (p_asset_ids)) <> cardinality(p_asset_ids) then
    raise exception 'One or more assets were not found';
  end if;

  perform public._restore_asset_moves(moves_prev);
  return form.form_no;
end;
$$;

-- retire_asset / dispose_asset: end of life. Clears the person. Dispose works from any state
-- except Disposed; Retire from any active state.
create or replace function public._end_of_life(p_asset_id uuid, p_to text, p_reason text, p_date date)
returns void
language plpgsql
security definer
set search_path = public
set timezone = 'Asia/Colombo'
as $$
declare
  moves_prev text;
  a public.assets;
begin
  perform public._require_admin();

  select * into a from public.assets where id = p_asset_id for update;
  if not found then raise exception 'Unknown asset'; end if;
  if a.status = 'disposed' or (p_to = 'retired' and a.status = 'retired') then
    raise exception '% is already %', a.asset_tag, a.status;
  end if;
  if nullif(btrim(p_reason), '') is null then
    raise exception 'Give a reason';
  end if;

  moves_prev := public._allow_asset_moves();

  update public.assets set status = p_to, assigned_employee_id = null, date_assigned = null
  where id = a.id;

  insert into public.change_log (
    change_date, asset_id, change_type, from_employee_id, condition, reason)
  values (
    coalesce(p_date, current_date), a.id, p_to, a.assigned_employee_id, a.condition,
    btrim(p_reason));

  perform public._restore_asset_moves(moves_prev);
end;
$$;

create or replace function public.retire_asset(p_asset_id uuid, p_reason text, p_date date default null)
returns void
language sql
security definer
set search_path = public
as $$
  select public._end_of_life(p_asset_id, 'retired', p_reason, p_date);
$$;

create or replace function public.dispose_asset(p_asset_id uuid, p_reason text, p_date date default null)
returns void
language sql
security definer
set search_path = public
as $$
  select public._end_of_life(p_asset_id, 'disposed', p_reason, p_date);
$$;

-- change_asset_status: correct a status that no other action sets (Lost / Stolen) or that came
-- in wrong. A reason is required. Taking an item back from someone stays with Return, and a
-- Lost / Stolen item has no holder (the Change Log row keeps who had it).
create or replace function public.change_asset_status(
  p_asset_id uuid,
  p_status   text,
  p_reason   text,
  p_date     date default null
)
returns void
language plpgsql
security definer
set search_path = public
set timezone = 'Asia/Colombo'
as $$
declare
  moves_prev text;
  a public.assets;
  holder_name text;
begin
  perform public._require_admin();
  if p_status is null or p_status not in ('in_use', 'spare', 'faulty', 'under_repair', 'lost_stolen') then
    raise exception 'Use Retire or Dispose for that status';
  end if;
  if nullif(btrim(coalesce(p_reason, '')), '') is null then
    raise exception 'Say why the status is changing';
  end if;

  select * into a from public.assets where id = p_asset_id for update;
  if not found then raise exception 'Unknown asset'; end if;
  if a.status in ('retired', 'disposed') then
    raise exception '% is %, so its status cannot be changed', a.asset_tag, public._status_label(a.status);
  end if;
  if a.status = p_status then
    raise exception 'Nothing to change: % is already %', a.asset_tag, public._status_label(p_status);
  end if;
  if a.assigned_employee_id is not null and p_status in ('spare', 'faulty', 'under_repair') then
    select full_name into holder_name from public.employees where id = a.assigned_employee_id;
    raise exception '% is with %: use Return to take it back (Return can mark it Faulty or Under Repair)',
      a.asset_tag, holder_name;
  end if;

  moves_prev := public._allow_asset_moves();
  if p_status = 'lost_stolen' then
    -- Nobody holds a lost item; the Change Log row keeps who had it.
    update public.assets set status = p_status, assigned_employee_id = null, date_assigned = null
    where id = a.id;
  else
    update public.assets set status = p_status where id = a.id;
  end if;
  insert into public.change_log (change_date, asset_id, change_type, from_employee_id, from_text, to_text, reason)
  values (coalesce(p_date, current_date), a.id, 'status_changed',
          case when p_status = 'lost_stolen' then a.assigned_employee_id end,
          public._status_label(a.status), public._status_label(p_status), btrim(p_reason));
  perform public._restore_asset_moves(moves_prev);
end;
$$;

-- change_asset_department: for items nobody holds (a shared printer, an AC). An item someone
-- holds follows that person's department instead.
create or replace function public.change_asset_department(
  p_asset_id      uuid,
  p_department_id smallint,
  p_reason        text default null,
  p_date          date default null
)
returns void
language plpgsql
security definer
set search_path = public
set timezone = 'Asia/Colombo'
as $$
declare
  moves_prev text;
  a public.assets;
begin
  perform public._require_admin();
  select * into a from public.assets where id = p_asset_id for update;
  if not found then raise exception 'Unknown asset'; end if;
  if a.status in ('retired', 'disposed') then
    raise exception '% is %, so its department cannot be changed', a.asset_tag, public._status_label(a.status);
  end if;
  if a.assigned_employee_id is not null then
    raise exception '% follows its holder''s department: change the person''s department instead', a.asset_tag;
  end if;
  if p_department_id is not null and not exists (select 1 from public.departments where id = p_department_id) then
    raise exception 'Unknown department';
  end if;
  if a.department_id is not distinct from p_department_id then
    raise exception 'Nothing to change: % is already %', a.asset_tag, public._department_name(p_department_id);
  end if;

  moves_prev := public._allow_asset_moves();
  update public.assets set department_id = p_department_id where id = a.id;
  insert into public.change_log (change_date, asset_id, change_type, from_text, to_text, reason)
  values (coalesce(p_date, current_date), a.id, 'department_changed',
          public._department_name(a.department_id), public._department_name(p_department_id),
          nullif(btrim(coalesce(p_reason, '')), ''));
  perform public._restore_asset_moves(moves_prev);
end;
$$;

-- set_asset_accessories: correct which accessories are with an item. A correction, not a
-- hand-over: no stock moves. Writes an Accessories Changed row when anything changes.
create or replace function public.set_asset_accessories(
  p_asset_id           uuid,
  p_accessory_type_ids smallint[]
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.assets;
  wanted smallint[] := coalesce(p_accessory_type_ids, '{}');
  before text[];
  after text[];
begin
  perform public._require_admin();
  select * into a from public.assets where id = p_asset_id for update;
  if not found then raise exception 'Unknown asset'; end if;
  if a.status in ('retired', 'disposed') then
    raise exception '% is %, so its accessories cannot be changed', a.asset_tag, public._status_label(a.status);
  end if;
  if exists (select 1 from unnest(wanted) w where not exists (select 1 from public.accessory_types t where t.id = w)) then
    raise exception 'Unknown accessory';
  end if;

  before := array(select t.name from public.asset_accessories x
                  join public.accessory_types t on t.id = x.accessory_type_id
                  where x.asset_id = a.id order by t.name);
  delete from public.asset_accessories
  where asset_id = a.id and accessory_type_id <> all (wanted);
  insert into public.asset_accessories (asset_id, accessory_type_id)
  select a.id, w from unnest(wanted) w
  on conflict do nothing;
  after := array(select t.name from public.asset_accessories x
                 join public.accessory_types t on t.id = x.accessory_type_id
                 where x.asset_id = a.id order by t.name);

  if before is distinct from after then
    insert into public.change_log (asset_id, change_type, from_text, to_text, accessories, reason)
    values (a.id, 'accessories_changed', nullif(array_to_string(before, ', '), ''),
            nullif(array_to_string(after, ', '), ''), after, 'Corrected (no stock movement)');
  end if;
end;
$$;

-- ===========================================================================
-- Service and repair
-- ===========================================================================

-- record_service_job(header, lines): one job, one line per asset. Returns the SRV number.
-- header: {vendor_id, job_type, service_date, invoice_no, invoice_total, notes}
-- lines:  [{asset_id, work_done, cost, next_due_date?, notes?, fault_id?}]
-- A line with a fault_id links that fault to it, which sets the fault's cost to 0.
create or replace function public.record_service_job(p_header jsonb, p_lines jsonb)
returns text
language plpgsql
security definer
set search_path = public
set timezone = 'Asia/Colombo'
as $$
declare
  job   public.service_jobs;
  line  jsonb;
  a     public.assets;
  new_line_id bigint;
begin
  perform public._require_admin();

  if jsonb_typeof(p_lines) is distinct from 'array' or jsonb_array_length(p_lines) = 0 then
    raise exception 'Add at least one asset to the job';
  end if;

  insert into public.service_jobs (vendor_id, job_type, service_date, invoice_no, invoice_total, notes)
  values (
    (p_header ->> 'vendor_id')::bigint,
    coalesce(p_header ->> 'job_type', 'service'),
    coalesce((p_header ->> 'service_date')::date, current_date),
    nullif(btrim(p_header ->> 'invoice_no'), ''),
    (p_header ->> 'invoice_total')::numeric,
    nullif(btrim(p_header ->> 'notes'), ''))
  returning * into job;

  for line in select * from jsonb_array_elements(p_lines) loop
    select * into a from public.assets where id = (line ->> 'asset_id')::uuid;
    if not found then raise exception 'Unknown asset %', line ->> 'asset_id'; end if;
    if a.status in ('retired', 'disposed') then
      raise exception '% is %, so it cannot be serviced', a.asset_tag, a.status;
    end if;

    insert into public.service_lines (job_id, asset_id, work_done, cost, next_due_date, notes)
    values (
      job.id, a.id, line ->> 'work_done', coalesce((line ->> 'cost')::numeric, 0),
      (line ->> 'next_due_date')::date, nullif(btrim(line ->> 'notes'), ''))
    returning id into new_line_id;

    if line ? 'fault_id' and line ->> 'fault_id' is not null then
      update public.fault_log
      set service_line_id = new_line_id, status = 'closed',
          date_closed = coalesce(date_closed, job.service_date)
      where id = (line ->> 'fault_id')::bigint and asset_id = a.id;
      if not found then
        raise exception 'Fault % is not on %', line ->> 'fault_id', a.asset_tag;
      end if;
    end if;
  end loop;

  return job.job_no;
end;
$$;

-- send_for_repair: Faulty (or Spare) -> Under Repair, with the vendor; the fault goes With
-- Vendor. An item someone holds is returned first, so its person is recorded.
create or replace function public.send_for_repair(
  p_asset_id  uuid,
  p_fault_id  bigint default null,
  p_vendor_id bigint default null,
  p_date      date default null,
  p_reason    text default null
)
returns void
language plpgsql
security definer
set search_path = public
set timezone = 'Asia/Colombo'
as $$
declare
  a          public.assets;
  vendor     text;
  moves_prev text;
begin
  perform public._require_admin();

  select * into a from public.assets where id = p_asset_id for update;
  if not found then raise exception 'Unknown asset'; end if;
  if a.status = 'in_use' or a.assigned_employee_id is not null then
    raise exception '% is with someone. Return it first (as Faulty), then send it for repair', a.asset_tag;
  end if;
  if a.status not in ('faulty', 'spare') then
    raise exception '% is %, so it cannot be sent for repair', a.asset_tag, a.status;
  end if;
  select name into vendor from public.vendors where id = p_vendor_id;

  if p_fault_id is not null then
    update public.fault_log
    set status = 'with_vendor', vendor_id = coalesce(p_vendor_id, vendor_id)
    where id = p_fault_id and asset_id = a.id and status <> 'closed';
    if not found then raise exception 'That fault is not an open fault on %', a.asset_tag; end if;
  end if;

  moves_prev := public._allow_asset_moves();
  update public.assets set status = 'under_repair' where id = a.id;
  insert into public.change_log (change_date, asset_id, change_type, to_text, condition, reason)
  values (coalesce(p_date, current_date), a.id, 'sent_for_repair', vendor, a.condition,
          nullif(btrim(p_reason), ''));
  perform public._restore_asset_moves(moves_prev);
end;
$$;

-- back_from_repair: Under Repair -> Spare (fixed) or Faulty (not fixed). Fixed closes the faults
-- that were with the vendor; not fixed puts them back to Open. A Spare item has no holder.
create or replace function public.back_from_repair(
  p_asset_id    uuid,
  p_condition   text,
  p_next_status text default 'spare',
  p_date        date default null,
  p_reason      text default null
)
returns void
language plpgsql
security definer
set search_path = public
set timezone = 'Asia/Colombo'
as $$
declare
  a          public.assets;
  vendor     text;
  d          date := coalesce(p_date, current_date);
  moves_prev text;
begin
  perform public._require_admin();

  select * into a from public.assets where id = p_asset_id for update;
  if not found then raise exception 'Unknown asset'; end if;
  if a.status <> 'under_repair' then
    raise exception '% is not Under Repair (it is %)', a.asset_tag, a.status;
  end if;
  if p_next_status not in ('spare', 'faulty') then
    raise exception 'Back from repair goes to Spare (fixed) or Faulty (not fixed), not %', p_next_status;
  end if;

  select to_text into vendor from public.change_log
  where asset_id = a.id and change_type = 'sent_for_repair'
  order by change_date desc, id desc limit 1;

  if p_next_status = 'spare' then
    update public.fault_log set status = 'closed', date_closed = d
    where asset_id = a.id and status = 'with_vendor';
  else
    update public.fault_log set status = 'open'
    where asset_id = a.id and status = 'with_vendor';
  end if;

  moves_prev := public._allow_asset_moves();
  update public.assets set
    status = p_next_status,
    condition = coalesce(p_condition, condition),
    -- A Spare item has no holder (and so no holder's department).
    assigned_employee_id = case when p_next_status = 'spare' then null else assigned_employee_id end,
    department_id = case when p_next_status = 'spare' and assigned_employee_id is not null
                         then null else department_id end,
    date_assigned = case when p_next_status = 'spare' then null else date_assigned end
  where id = a.id;
  insert into public.change_log (change_date, asset_id, change_type, from_employee_id, from_text, condition, reason)
  values (d, a.id, 'back_from_repair',
          case when p_next_status = 'spare' then a.assigned_employee_id end,
          vendor, coalesce(p_condition, a.condition), nullif(btrim(p_reason), ''));
  perform public._restore_asset_moves(moves_prev);
end;
$$;

-- ===========================================================================
-- Workbook import
--
-- Its own function because the guard rightly refuses a direct insert into assets, and the
-- workbook's CHG and FLT numbers and dates must be kept, which the actions cannot do. Admin-only,
-- one transaction, and safe to run twice: everything is matched on its natural key (tag, NID,
-- change number, fault number, name). It writes no Change Log rows of its own.
--
-- The browser parses the workbook and sends this payload (names, not ids):
--   categories  [{name, tag_prefix}]
--   employees   [{full_name, nid, department}]
--   assets      [{asset_tag, category, make, model, serial_number, status, condition, nid,
--                 department, date_assigned, specification, accessories_note, notes,
--                 accessories[]}]
--   change_log  [{change_no, change_date, asset_tag, change_type, to_nid, from_text, to_text,
--                 reason}]
--   faults      [{fault_no, asset_tag, date_reported, reported_by_nid, reported_by_name,
--                 description, action_taken, vendor, cost, status, date_closed, under_warranty,
--                 remarks}]
--   stock       [{name, reorder_level, qty_received, qty_issued}]
-- ===========================================================================
create or replace function public.import_workbook(p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
set timezone = 'Asia/Colombo'
as $$
declare
  item        jsonb;
  moves_prev  text;
  v_asset_id  uuid;
  v_tag       text;
  v_prefix    text;
  v_number    int;
  result      jsonb := '{}';
  n_categories int := 0;
  n_employees  int := 0;
  n_assets     int := 0;
  n_changes    int := 0;
  n_accessories int := 0;
  max_change   int := 0;
  n_faults     int := 0;
  n_stock      int := 0;
  max_fault    int := 0;
  v_vendor_id  bigint;
  v_stock_id   bigint;
  v_qty        int;
begin
  perform public._require_admin();

  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Nothing to import';
  end if;

  -- 1. Categories. Existing ones keep their settings; only missing ones are created.
  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'categories', '[]')) loop
    insert into public.categories (name, tag_prefix)
    values (item ->> 'name', upper(item ->> 'tag_prefix'))
    on conflict (name) do nothing;
    if found then n_categories := n_categories + 1; end if;
  end loop;

  -- 2. People, matched on the normalised NID.
  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'employees', '[]')) loop
    insert into public.employees (full_name, nid, department_id)
    values (
      item ->> 'full_name',
      item ->> 'nid',
      (select id from public.departments where name = item ->> 'department')
    )
    on conflict (nid) do update set
      full_name = excluded.full_name,
      department_id = coalesce(excluded.department_id, public.employees.department_id);
    n_employees := n_employees + 1;
  end loop;

  -- 3. Assets, matched on the tag. The import sets movement columns directly, which is what
  -- the flag below allows; the Change Log rows for them come from the workbook in step 4.
  moves_prev := public._allow_asset_moves();

  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'assets', '[]')) loop
    insert into public.assets (
      asset_tag, category_id, make, model, serial_number, status, condition,
      assigned_employee_id, department_id, date_assigned, specification,
      accessories_note, notes)
    values (
      item ->> 'asset_tag',
      (select id from public.categories where name = item ->> 'category'),
      item ->> 'make',
      item ->> 'model',
      item ->> 'serial_number',
      coalesce(item ->> 'status', 'spare'),
      coalesce(item ->> 'condition', 'good'),
      (select id from public.employees where nid = item ->> 'nid'),
      (select id from public.departments where name = item ->> 'department'),
      (item ->> 'date_assigned')::date,
      item ->> 'specification',
      item ->> 'accessories_note',
      item ->> 'notes')
    on conflict (asset_tag) do update set
      category_id = excluded.category_id,
      make = excluded.make,
      model = excluded.model,
      serial_number = excluded.serial_number,
      status = excluded.status,
      condition = excluded.condition,
      assigned_employee_id = excluded.assigned_employee_id,
      department_id = excluded.department_id,
      date_assigned = excluded.date_assigned,
      specification = excluded.specification,
      accessories_note = excluded.accessories_note,
      notes = excluded.notes
    returning id into v_asset_id;
    n_assets := n_assets + 1;

    -- Accessories on the asset are replaced by what the workbook says.
    delete from public.asset_accessories where asset_id = v_asset_id;
    insert into public.asset_accessories (asset_id, accessory_type_id)
    select v_asset_id, t.id
    from jsonb_array_elements_text(coalesce(item -> 'accessories', '[]')) as a(name)
    join public.accessory_types t on lower(t.name) = lower(a.name);
    n_accessories := n_accessories + (select count(*) from public.asset_accessories where asset_id = v_asset_id);

    -- Each category's next tag number goes past the highest number imported for it.
    v_tag := item ->> 'asset_tag';
    v_prefix := split_part(v_tag, '-', 2);
    v_number := nullif(regexp_replace(split_part(v_tag, '-', 3), '\D', '', 'g'), '')::int;
    if v_number is not null then
      update public.categories
      set next_tag_number = greatest(next_tag_number, v_number + 1)
      where tag_prefix = v_prefix;
    end if;
  end loop;

  -- 4. The Change Log, keeping the workbook's numbers and dates.
  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'change_log', '[]')) loop
    insert into public.change_log (
      change_no, change_date, asset_id, change_type, to_employee_id, from_text, to_text, reason)
    values (
      item ->> 'change_no',
      coalesce((item ->> 'change_date')::date, current_date),
      (select id from public.assets where asset_tag = item ->> 'asset_tag'),
      item ->> 'change_type',
      (select id from public.employees where nid = item ->> 'to_nid'),
      item ->> 'from_text',
      item ->> 'to_text',
      item ->> 'reason')
    on conflict (change_no) do update set
      change_date = excluded.change_date,
      change_type = excluded.change_type,
      to_employee_id = excluded.to_employee_id,
      from_text = excluded.from_text,
      to_text = excluded.to_text,
      reason = excluded.reason;
    n_changes := n_changes + 1;

    max_change := greatest(
      max_change,
      coalesce(nullif(regexp_replace(item ->> 'change_no', '\D', '', 'g'), '')::int, 0));
  end loop;

  -- 5. Move the CHG sequence past the imported numbers, so the next change written by the app
  -- does not collide with one from the workbook.
  if max_change > 0 then
    perform setval('public.change_no_seq', greatest(max_change, (select last_value from public.change_no_seq)));
  end if;

  -- 6. Faults, keeping the workbook's FLT numbers. A supplier the row names becomes a vendor.
  -- A vendor already set in the app is kept when the workbook leaves it blank. The holder is
  -- filled in from the asset by fault_log_fill.
  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'faults', '[]')) loop
    select id into v_asset_id from public.assets where asset_tag = item ->> 'asset_tag';
    if v_asset_id is null then
      raise exception 'Fault %: the asset % is not in the register', item ->> 'fault_no', item ->> 'asset_tag';
    end if;

    v_vendor_id := null;
    if nullif(btrim(item ->> 'vendor'), '') is not null then
      select id into v_vendor_id from public.vendors where lower(name) = lower(btrim(item ->> 'vendor'));
      if v_vendor_id is null then
        insert into public.vendors (name) values (btrim(item ->> 'vendor')) returning id into v_vendor_id;
      end if;
    end if;

    insert into public.fault_log (
      fault_no, asset_id, date_reported, reported_by_employee_id, reported_by_name, description,
      status, action_taken, vendor_id, cost, under_warranty, date_closed, remarks)
    values (
      upper(item ->> 'fault_no'),
      v_asset_id,
      coalesce((item ->> 'date_reported')::date, current_date),
      (select id from public.employees where nid = item ->> 'reported_by_nid'),
      nullif(btrim(item ->> 'reported_by_name'), ''),
      item ->> 'description',
      coalesce(item ->> 'status', 'open'),
      item ->> 'action_taken',
      v_vendor_id,
      coalesce((item ->> 'cost')::numeric, 0),
      coalesce((item ->> 'under_warranty')::boolean, false),
      (item ->> 'date_closed')::date,
      item ->> 'remarks')
    on conflict (fault_no) do update set
      asset_id = excluded.asset_id,
      date_reported = excluded.date_reported,
      reported_by_employee_id = excluded.reported_by_employee_id,
      reported_by_name = excluded.reported_by_name,
      description = excluded.description,
      status = excluded.status,
      action_taken = excluded.action_taken,
      vendor_id = coalesce(excluded.vendor_id, public.fault_log.vendor_id),
      cost = excluded.cost,
      under_warranty = excluded.under_warranty,
      date_closed = excluded.date_closed,
      remarks = excluded.remarks;
    n_faults := n_faults + 1;

    max_fault := greatest(
      max_fault,
      coalesce(nullif(regexp_replace(item ->> 'fault_no', '\D', '', 'g'), '')::int, 0));
  end loop;

  if max_fault > 0 then
    perform setval('public.fault_no_seq', greatest(max_fault, (select last_value from public.fault_no_seq)));
  end if;

  -- 7. Consumables: matched on the name. The workbook's received and issued totals become two
  -- opening movements, written once only: a re-run finds them by their reference and skips.
  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'stock', '[]')) loop
    select id into v_stock_id from public.stock_items where lower(name) = lower(btrim(item ->> 'name'));
    if v_stock_id is null then
      insert into public.stock_items (name, reorder_level)
      values (btrim(item ->> 'name'), coalesce((item ->> 'reorder_level')::int, 0))
      returning id into v_stock_id;
    elsif item ->> 'reorder_level' is not null then
      update public.stock_items set reorder_level = (item ->> 'reorder_level')::int where id = v_stock_id;
    end if;

    if not exists (select 1 from public.stock_movements
                   where stock_item_id = v_stock_id and reference = 'Opening balance from Excel') then
      v_qty := coalesce((item ->> 'qty_received')::int, 0);
      if v_qty > 0 then
        insert into public.stock_movements (stock_item_id, movement_type, qty_change, reference)
        values (v_stock_id, 'received', v_qty, 'Opening balance from Excel');
      end if;
      v_qty := coalesce((item ->> 'qty_issued')::int, 0);
      if v_qty > 0 then
        insert into public.stock_movements (stock_item_id, movement_type, qty_change, reference)
        values (v_stock_id, 'issued', -v_qty, 'Opening balance from Excel');
      end if;
      n_stock := n_stock + 1;
    end if;
  end loop;

  perform public._restore_asset_moves(moves_prev);

  result := jsonb_build_object(
    'categories', n_categories,
    'employees', n_employees,
    'assets', n_assets,
    'accessories', n_accessories,
    'changes', n_changes,
    'faults', n_faults,
    'stock_items', n_stock);
  return result;
end;
$$;

comment on function public.import_workbook(jsonb) is
  'Admin-only. Imports the Excel workbook in one transaction. Safe to re-run: everything is '
  'matched on its natural key. Keeps the workbook''s CHG and FLT numbers and dates and moves '
  'the sequences past them. Opening stock is written once.';

-- ===========================================================================
-- What a logged-out phone may do after scanning a QR label
--
-- These three are the only functions anon may call. They run as security definer because anon
-- reads no table at all, so each one takes plain text in and checks every input itself, returns
-- as little as possible (never a name, an NID or a holder), and refuses in short plain words
-- that contain none of the data. submit_fault_report is rate-limited per asset
-- (report_rate_limit, 3 an hour) and across all assets (report_rate_limit_total, 20 an hour);
-- a refusal is HTTP 429 (SQLSTATE PT429).
-- ===========================================================================

-- get_public_asset: just enough for the report page to say "you are reporting this".
create or replace function public.get_public_asset(p_tag text)
returns table (asset_tag text, category text, make text, model text)
language sql
stable
security definer
set search_path = public
as $$
  select a.asset_tag, c.name, a.make, a.model
  from public.assets a
  join public.categories c on c.id = a.category_id
  where a.asset_tag = public._clean_tag(p_tag)
    and a.status not in ('retired', 'disposed')
$$;

-- submit_fault_report: a staff member's report from the QR page. Returns the FLT number.
create or replace function public.submit_fault_report(
  p_tag            text,
  p_reporter_name  text,
  p_description    text,
  p_photo_path     text default null
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_asset   uuid;
  who       text;
  what      text;
  photo     text := nullif(btrim(coalesce(p_photo_path, '')), '');
  fault     public.fault_log;
begin
  -- Control characters out (a description keeps its line breaks), spaces tidied.
  who := btrim(regexp_replace(regexp_replace(coalesce(p_reporter_name, ''), '[[:cntrl:]]', ' ', 'g'),
                              '\s+', ' ', 'g'));
  what := btrim(regexp_replace(coalesce(p_description, ''), '[\x01-\x09\x0B-\x1F\x7F]', ' ', 'g'));

  if char_length(who) < 1 or char_length(who) > 80 then
    raise exception 'Please enter your name (up to 80 characters).' using errcode = '22023';
  end if;
  if char_length(what) < 5 or char_length(what) > 1000 then
    raise exception 'Please say what is wrong in 5 to 1000 characters.' using errcode = '22023';
  end if;

  select a.id into v_asset
  from public.assets a
  where a.asset_tag = public._clean_tag(p_tag) and a.status not in ('retired', 'disposed');
  if v_asset is null then
    raise exception 'This label is not recognised. Please tell IT directly.' using errcode = '22023';
  end if;

  if photo is not null then
    if photo !~ '^reports/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
       or not exists (select 1 from storage.objects o where o.bucket_id = 'photos' and o.name = photo)
       or exists (select 1 from public.photos p where p.storage_path = photo)
    then
      raise exception 'The photo did not upload. Send the report without it, or try again.'
        using errcode = '22023';
    end if;
  end if;

  -- One report at a time, so two phones at once cannot both slip under the limits.
  perform pg_advisory_xact_lock(hashtext('public.submit_fault_report'));

  if (select count(*) from public.fault_log f
      where f.source = 'qr' and f.asset_id = v_asset
        and f.created_at > now() - interval '1 hour')
     >= public._int_setting('report_rate_limit', 3) then
    raise exception 'This item has already been reported several times in the last hour. IT knows; please try again later.'
      using errcode = 'PT429';
  end if;
  if (select count(*) from public.fault_log f
      where f.source = 'qr' and f.created_at > now() - interval '1 hour')
     >= public._int_setting('report_rate_limit_total', 20) then
    raise exception 'Too many reports right now. Please try again later, or tell IT directly.'
      using errcode = 'PT429';
  end if;

  -- The holder is filled in from the asset by fault_log_fill.
  insert into public.fault_log (asset_id, source, reported_by_name, description)
  values (v_asset, 'qr', who, what)
  returning * into fault;

  if photo is not null then
    insert into public.photos (entity_type, entity_id, kind, storage_path)
    values ('fault', fault.id::text, 'report', photo);
  end if;

  return fault.fault_no;
end;
$$;

-- ping: a keep-alive job calls this so a free project is never paused for inactivity.
create or replace function public.ping()
returns int
language sql
immutable
as $$ select 1 $$;

-- ===========================================================================
-- Views. security_invoker = true, so the caller's RLS applies through them: anon and users with
-- no profile see nothing. "Active" means not Retired or Disposed.
-- ===========================================================================
create view public.v_category_summary with (security_invoker = true) as
select
  c.id                                                              as category_id,
  c.name                                                            as category,
  c.category_group,
  c.tag_prefix,
  count(a.id) filter (where a.status not in ('retired', 'disposed')) as active_total,
  count(a.id) filter (where a.status = 'in_use')                     as in_use,
  count(a.id) filter (where a.status = 'spare')                      as spare,
  count(a.id) filter (where a.status = 'under_repair')               as under_repair,
  count(a.id) filter (where a.status = 'faulty')                     as faulty,
  count(a.id) filter (where a.status = 'lost_stolen')                as lost_stolen,
  c.min_spares,
  count(a.id) filter (where a.status = 'spare') < c.min_spares       as below_min
from public.categories c
left join public.assets a on a.category_id = c.id
where c.is_active
group by c.id;

-- Active assets per department (null -> "Common") and category.
create view public.v_department_summary with (security_invoker = true) as
select
  d.id                       as department_id,
  coalesce(d.name, 'Common') as department,
  c.id                       as category_id,
  c.name                     as category,
  count(*)                   as active_total
from public.assets a
join public.categories c on c.id = a.category_id
left join public.departments d on d.id = a.department_id
where a.status not in ('retired', 'disposed')
group by d.id, d.name, c.id, c.name;

-- One row per asset someone holds, with its accessories. People page and leaver clearance.
create view public.v_employee_holdings with (security_invoker = true) as
select
  e.id            as employee_id,
  e.full_name,
  e.status        as employee_status,
  a.id            as asset_id,
  a.asset_tag,
  c.name          as category,
  a.make,
  a.model,
  a.serial_number,
  a.condition,
  a.date_assigned,
  coalesce((select array_agg(t.name order by t.name)
            from public.asset_accessories aa
            join public.accessory_types t on t.id = aa.accessory_type_id
            where aa.asset_id = a.id), '{}') as accessories
from public.employees e
join public.assets a on a.assigned_employee_id = e.id
join public.categories c on c.id = a.category_id;

-- Warranties ending and services due within the window (setting reminder_window_days);
-- services also once overdue. An ended warranty is not a reminder.
create view public.v_due_soon with (security_invoker = true) as
with cfg as (
  select
    (now() at time zone 'Asia/Colombo')::date as today,
    coalesce((select (value #>> '{}')::int from public.settings where key = 'reminder_window_days'), 30) as win
),
latest_service as (
  -- Each asset's newest service line decides its next due date.
  select distinct on (l.asset_id)
         l.asset_id, l.next_due_date, l.work_done, j.service_date, j.job_no
  from public.service_lines l
  join public.service_jobs j on j.id = l.job_id
  order by l.asset_id, j.service_date desc, l.id desc
),
due as (
  select a.id as asset_id, 'warranty'::text as kind, a.warranty_until as due_date, null::text as detail
  from public.assets a, cfg
  where a.warranty_until between cfg.today and cfg.today + cfg.win
  union all
  select a.id, 'service', ls.next_due_date, ls.job_no
  from public.assets a
  join latest_service ls on ls.asset_id = a.id
  cross join cfg
  where ls.next_due_date is not null and ls.next_due_date <= cfg.today + cfg.win
)
select
  a.id            as asset_id,
  a.asset_tag,
  c.name          as category,
  a.make,
  a.model,
  d.kind,
  d.due_date,
  d.detail,
  d.due_date - cfg.today          as days_left,
  d.due_date < cfg.today          as overdue
from due d
join public.assets a on a.id = d.asset_id
join public.categories c on c.id = a.category_id
cross join cfg
where a.status not in ('retired', 'disposed');

create view public.v_stock_levels with (security_invoker = true) as
select
  s.id as stock_item_id, s.item_code, s.name, s.unit, s.qty_on_hand, s.reorder_level,
  s.is_active,
  s.is_active and s.reorder_level > 0 and s.qty_on_hand <= s.reorder_level as needs_reorder
from public.stock_items s;

create view public.v_open_faults with (security_invoker = true) as
select
  f.id as fault_id,
  f.fault_no,
  a.asset_tag,
  c.name            as category,
  a.make,
  a.model,
  f.date_reported,
  f.status,
  f.source,
  f.description,
  h.full_name       as holder,
  v.name            as vendor,
  (now() at time zone 'Asia/Colombo')::date - f.date_reported as age_days
from public.fault_log f
join public.assets a on a.id = f.asset_id
join public.categories c on c.id = a.category_id
left join public.employees h on h.id = f.holder_employee_id
left join public.vendors v on v.id = f.vendor_id
where f.status <> 'closed';

-- One row of counts for the dashboard.
create view public.v_dashboard with (security_invoker = true) as
select
  count(*) filter (where status not in ('retired', 'disposed'))                       as active_total,
  count(*) filter (where status = 'in_use')                                            as in_use,
  count(*) filter (where status = 'spare')                                             as spare_total,
  count(*) filter (where status in ('faulty', 'under_repair'))                         as faulty_or_repair,
  count(*) filter (where status = 'lost_stolen')                                       as lost_stolen,
  count(*) filter (where status = 'in_use' and assigned_employee_id is null)           as in_use_without_holder,
  (select count(*) from public.v_category_summary where below_min)                     as categories_below_min,
  (select count(*) from public.v_open_faults)                                          as open_faults,
  (select count(*) from public.v_open_faults where source = 'qr' and status = 'open')  as open_qr_faults,
  (select count(*) from public.v_stock_levels where needs_reorder)                     as stock_to_reorder,
  (select count(*) from public.v_due_soon)                                             as due_soon,
  (select count(*) from public.v_due_soon where overdue)                               as overdue
from public.assets
-- An aggregate always returns one row, even of zeros; without this a user with no profile
-- would get that row. They should get nothing at all.
having public.is_viewer_or_admin();

-- ===========================================================================
-- Grants and RLS
--
-- Not `force row level security`: the role helpers are security definer and read profiles as
-- its owner; forcing RLS would subject the owner to these policies too and lock everyone out.
-- Neither anon nor authenticated owns any table, so the policies apply to them in full.
-- ===========================================================================

-- profiles: a signed-in user reads their own row (so the app can tell admin, viewer and no
-- access apart); admin and viewers read all. No write policy: profiles are created in the
-- Supabase dashboard, so nobody can grant themselves a role through the API.
revoke all on table public.profiles from anon, authenticated;
grant select on table public.profiles to authenticated;
alter table public.profiles enable row level security;
create policy profiles_select_own on public.profiles for select to authenticated
  using (id = auth.uid());
create policy profiles_select_all on public.profiles for select to authenticated
  using (public.is_viewer_or_admin());

-- Reference lists: viewers read; admin adds and edits. Only unused vendors and accessory types
-- can be deleted (their foreign keys refuse the rest).
do $$
declare
  t text;
begin
  foreach t in array array['departments', 'categories', 'vendors', 'stock_items',
                           'accessory_types', 'settings',
                           'fault_log', 'service_jobs', 'service_lines']
  loop
    execute format('revoke all on table public.%I from anon, authenticated', t);
    execute format('grant select, insert, update on table public.%I to authenticated', t);
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.is_viewer_or_admin())', t || '_read', t);
    execute format('create policy %I on public.%I for insert to authenticated with check (public.is_admin())', t || '_admin_insert', t);
    execute format('create policy %I on public.%I for update to authenticated using (public.is_admin()) with check (public.is_admin())', t || '_admin_update', t);
  end loop;

  foreach t in array array['vendors', 'accessory_types']
  loop
    execute format('grant delete on table public.%I to authenticated', t);
    execute format('create policy %I on public.%I for delete to authenticated using (public.is_admin())', t || '_admin_delete', t);
  end loop;

  -- Read-only for every API role; the actions (security definer) do the writing.
  foreach t in array array['employees', 'assets', 'asset_accessories', 'handover_forms',
                           'change_log']
  loop
    execute format('revoke all on table public.%I from anon, authenticated', t);
    execute format('grant select on table public.%I to authenticated', t);
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.is_viewer_or_admin())', t || '_read', t);
  end loop;
end;
$$;

-- Admin edits employee details and the non-movement columns of assets directly. No inserts into
-- assets (add_assets does that) and no deletes anywhere: people are marked Left, assets are
-- Retired or Disposed (CLAUDE.md, rule 4).
grant insert, update on table public.employees to authenticated;
create policy employees_admin_insert on public.employees for insert to authenticated
  with check (public.is_admin());
create policy employees_admin_update on public.employees for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

grant update on table public.assets to authenticated;
create policy assets_admin_update on public.assets for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Stock movements and photos: viewers read, admin adds. Nobody edits or deletes them.
revoke all on table public.stock_movements, public.photos from anon, authenticated;
grant select, insert on table public.stock_movements, public.photos to authenticated;
alter table public.stock_movements enable row level security;
create policy stock_movements_read on public.stock_movements for select to authenticated
  using (public.is_viewer_or_admin());
create policy stock_movements_admin_insert on public.stock_movements for insert to authenticated
  with check (public.is_admin());
alter table public.photos enable row level security;
create policy photos_read on public.photos for select to authenticated
  using (public.is_viewer_or_admin());
create policy photos_admin_insert on public.photos for insert to authenticated
  with check (public.is_admin());

-- The audit log: admin reads it. It holds before-and-after copies of rows, NIDs included, and
-- who edited what; viewers read the data it describes, but not the history of edits.
revoke all on table public.audit_log from anon, authenticated;
grant select on table public.audit_log to authenticated;
alter table public.audit_log enable row level security;
create policy audit_log_admin_read on public.audit_log for select to authenticated
  using (public.is_admin());

-- Sequences: admin adds stock items, faults and service jobs directly, so their number
-- defaults need the sequence. CHG and HO numbers are written by the actions only.
revoke all on all sequences in schema public from anon;
revoke all on sequence public.stock_code_seq, public.change_no_seq, public.handover_no_seq,
                       public.fault_no_seq, public.service_no_seq
  from authenticated;
grant usage on sequence public.stock_code_seq, public.fault_no_seq, public.service_no_seq
  to authenticated;

-- Views
revoke all on public.v_category_summary, public.v_department_summary, public.v_employee_holdings,
              public.v_due_soon, public.v_stock_levels, public.v_open_faults, public.v_dashboard
  from anon, authenticated;
grant select on public.v_category_summary, public.v_department_summary, public.v_employee_holdings,
                public.v_due_soon, public.v_stock_levels, public.v_open_faults, public.v_dashboard
  to authenticated;

-- Functions. The role helpers and the actions: authenticated only (viewers then get 'not
-- allowed' from _require_admin). Internal helpers and trigger functions: nobody.
revoke all on function public.is_admin(), public.is_viewer_or_admin() from public, anon;
grant execute on function public.is_admin(), public.is_viewer_or_admin() to authenticated;

revoke all on function
  public._require_admin(), public._allow_asset_moves(), public._restore_asset_moves(text),
  public._accessory_names(smallint[]), public._smallint_array(jsonb),
  public._status_label(text), public._department_name(smallint),
  public._clean_tag(text), public._int_setting(text, int),
  public._accessory_stock_out(smallint, bigint, uuid, smallint, date, text),
  public._accessory_stock_back(smallint, bigint, uuid, date, text),
  public._end_of_life(uuid, text, text, date),
  public.write_audit_log(), public.employees_department_follow()
from public, anon, authenticated;

revoke all on function
  public.next_asset_tag(smallint),
  public.add_assets(smallint, int, jsonb, text[]),
  public.issue_assets(uuid, jsonb, date, text, boolean),
  public.return_assets(jsonb, text, text, text, boolean, date),
  public.transfer_assets(uuid, uuid, uuid[], boolean, date, text),
  public.retire_asset(uuid, text, date),
  public.dispose_asset(uuid, text, date),
  public.change_asset_status(uuid, text, text, date),
  public.change_asset_department(uuid, smallint, text, date),
  public.set_asset_accessories(uuid, smallint[]),
  public.record_service_job(jsonb, jsonb),
  public.send_for_repair(uuid, bigint, bigint, date, text),
  public.back_from_repair(uuid, text, text, date, text),
  public.import_workbook(jsonb)
from public, anon;
grant execute on function
  public.next_asset_tag(smallint),
  public.add_assets(smallint, int, jsonb, text[]),
  public.issue_assets(uuid, jsonb, date, text, boolean),
  public.return_assets(jsonb, text, text, text, boolean, date),
  public.transfer_assets(uuid, uuid, uuid[], boolean, date, text),
  public.retire_asset(uuid, text, date),
  public.dispose_asset(uuid, text, date),
  public.change_asset_status(uuid, text, text, date),
  public.change_asset_department(uuid, smallint, text, date),
  public.set_asset_accessories(uuid, smallint[]),
  public.record_service_job(jsonb, jsonb),
  public.send_for_repair(uuid, bigint, bigint, date, text),
  public.back_from_repair(uuid, text, text, date, text),
  public.import_workbook(jsonb)
to authenticated;

-- The three public functions. The two read-only ones are harmless for a logged-in user too.
-- submit_fault_report is for logged-out phones only: a viewer writes nothing, and a logged-in
-- scan opens the asset page instead.
grant execute on function public.get_public_asset(text), public.ping() to anon, authenticated;
revoke all on function public.submit_fault_report(text, text, text, text) from public, authenticated;
grant execute on function public.submit_fault_report(text, text, text, text) to anon;

-- ===========================================================================
-- Storage: the private bucket `photos`
--
-- The browser compresses before upload (longest side 1600 px, about 200 KB) and shows photos
-- through short-lived signed URLs, so nothing here is ever public. No update policy (so no
-- overwrite) and no delete policy.
-- ===========================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('photos', 'photos', false, 5 * 1024 * 1024, array['image/*'])
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Admin and viewers read (signed URLs are made with the reader's own rights).
create policy photos_bucket_read on storage.objects for select to authenticated
  using (bucket_id = 'photos' and public.is_viewer_or_admin());

-- Admin uploads, into the known folders only.
create policy photos_bucket_admin_insert on storage.objects for insert to authenticated
  with check (
    bucket_id = 'photos'
    and public.is_admin()
    and (storage.foldername(name))[1] in ('assets', 'changes', 'faults', 'handover', 'service')
  );

-- A logged-out phone may add one picture to reports/, under a random name, capped per hour at
-- report_rate_limit_total. The cap is checked by a function in schema `private`, which the API
-- does not publish (only public and graphql_public are), so it is not a callable endpoint. It
-- cannot read, list, overwrite or delete anything.
create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to anon;

create or replace function private.report_upload_allowed()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select count(*) < greatest(public._int_setting('report_rate_limit_total', 20), 1)
  from storage.objects
  where bucket_id = 'photos' and name like 'reports/%'
    and created_at > now() - interval '1 hour'
$$;

revoke all on function private.report_upload_allowed() from public;
grant execute on function private.report_upload_allowed() to anon;

create policy photos_bucket_anon_report on storage.objects for insert to anon
  with check (
    bucket_id = 'photos'
    and name ~ '^reports/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
    and private.report_upload_allowed()
  );

-- ===========================================================================
-- What every company starts with. Company data (departments, stock items, the company name
-- itself) is not here: supabase/seed.sql has a fictional example company.
-- ===========================================================================

-- A general IT list; Settings -> Categories edits it. The AC's 90-day service interval is a
-- starting point to change.
insert into public.categories (name, tag_prefix) values
  ('Laptop', 'LAP'), ('Desktop', 'DSK'), ('Monitor', 'MON'), ('Headset', 'HST'),
  ('Webcam', 'CAM'), ('Docking Station', 'DOC'), ('Printer', 'PRN'), ('Scanner', 'SCN'),
  ('Router', 'RTR'), ('External Drive', 'HDD'), ('Switch', 'SWT'), ('Firewall', 'FWL'),
  ('Access Point', 'WAP'), ('Server / NAS', 'SRV'), ('UPS', 'UPS'), ('IP Phone', 'PHN'),
  ('Mobile Phone', 'MOB'), ('CCTV / NVR', 'CCT'), ('Projector', 'PRJ'), ('Other', 'OTH');

insert into public.categories (name, category_group, tag_prefix, service_interval_days, custom_fields)
values ('Air Conditioner', 'facilities', 'ACU', 90, '[
  {"key": "btu",      "label": "BTU",      "type": "number",  "required": false},
  {"key": "inverter", "label": "Inverter", "type": "boolean", "required": false},
  {"key": "gas_type", "label": "Gas type", "type": "text",    "required": false}
]');

-- Accessories ticked when a laptop or desktop is issued. Settings links one to a stock item.
insert into public.accessory_types (name) values
  ('Charger'), ('Mouse'), ('Mouse pad'), ('Bag'), ('Keyboard');

insert into public.settings (key, value) values
  ('company_name',            '"My company"'),
  ('reminder_window_days',    '30'),
  ('report_rate_limit',       '3'),
  ('report_rate_limit_total', '20');
