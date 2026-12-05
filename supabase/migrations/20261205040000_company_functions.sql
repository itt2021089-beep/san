-- Phase 2 step 6: every function works inside one company (docs/BUILD_PLAN.md, phase 2
-- decisions 8, 10, 11, 12, 14).
--
-- The write RPCs are security definer, so RLS does not filter what they read. Each one now finds
-- rows only in the caller's company (current_org_id()): an id from another company is "Unknown
-- ...", exactly like an id that does not exist, so nothing leaks whether it does. The
-- two-column foreign keys (step 3) are the second lock behind this one.
--
-- Also here:
--   - org_today() and org_timezone() read the caller's company; _org_today(org) any company's.
--   - Triggers take the company from the row they work on, not from the caller.
--   - get_public_asset returns the asset's company branding (name, short name, logo, colour) for
--     the QR page; get_branding() returns the company only when the database holds exactly one
--     (a self-hosted copy), and nothing otherwise (the demo shows SAN's own) (decision 10).
--   - submit_fault_report counts its limits per company, from that company's settings, under a
--     per-company lock, plus a fixed database-wide ceiling (_qr_hourly_ceiling) as a backstop.
--     The anonymous photo upload counts against the same ceiling (decision 11).
--   - create_organization(name, short_name, company_code) makes a company with SAN's standard
--     categories, accessory types and counters (decision 12). Only the database owner runs it.
--   - The key/value settings table and _int_setting go (decision 8); v_due_soon reads the
--     reminder window from the company.
-- The rules themselves do not change (decision 14).

-- ===========================================================================
-- Dates and settings of a company
-- ===========================================================================

-- The date at p_at in company p_org's timezone. Triggers call it with their row's company. A
-- signed-in caller only ever gets their own company's timezone; any other id gives UTC.
create or replace function public._org_today(p_org integer, p_at timestamptz default now())
returns date
language sql
stable
security definer
set search_path = public
as $$
  select (p_at at time zone coalesce(
            (select o.timezone from public.organizations o
             where o.id = p_org
               and (auth.uid() is null or o.id = public.current_org_id())), 'UTC'))::date
$$;

-- The caller's company timezone; outside a session, the only company's.
create or replace function public.org_timezone()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select o.timezone from public.organizations o
                   where o.id = public._default_org_id()), 'UTC')
$$;

create or replace function public.org_today(p_at timestamptz default now())
returns date
language sql
stable
security definer
set search_path = public
as $$
  select public._org_today(public._default_org_id(), p_at)
$$;

-- A fixed backstop for the public QR report across the whole database: reports per hour, and
-- report photo uploads per hour. Each company's own limits are its settings.
create or replace function public._qr_hourly_ceiling()
returns integer
language sql
immutable
as $$ select 200 $$;

revoke all on function public._org_today(integer, timestamptz), public._qr_hourly_ceiling()
  from public, anon, authenticated;
-- fault_log_fill runs as the signed-in admin when a fault is closed through the API.
grant execute on function public._org_today(integer, timestamptz) to authenticated;

-- ===========================================================================
-- Internal helpers
-- ===========================================================================

-- Names of the caller's accessory types, for the readable copy on a Change Log row.
create or replace function public._accessory_names(p_ids smallint[])
returns text[]
language sql
stable
set search_path = public
as $$
  select coalesce(array_agg(name order by name), '{}')
  from public.accessory_types
  where id = any (coalesce(p_ids, '{}')) and organization_id = public.current_org_id();
$$;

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
  org  integer := public.current_org_id();
  acc  public.accessory_types;
  item public.stock_items;
begin
  select * into acc from public.accessory_types where id = p_accessory_type_id and organization_id = org;
  if acc.stock_item_id is null then return; end if;
  select * into item from public.stock_items where id = acc.stock_item_id and organization_id = org;
  if item.qty_on_hand < 1 then
    raise exception '% stock is %. Untick %, or receive stock first.', item.name, item.qty_on_hand, acc.name
      using errcode = 'check_violation';
  end if;
  insert into public.stock_movements (
    organization_id, stock_item_id, movement_date, movement_type, qty_change, employee_id,
    department_id, change_log_id, reference)
  values (org, item.id, p_date, 'issued', -1, p_employee_id, p_department_id, p_change_log_id,
          p_reference);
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
  org      integer := public.current_org_id();
  stock_id bigint;
begin
  select stock_item_id into stock_id from public.accessory_types
  where id = p_accessory_type_id and organization_id = org;
  if stock_id is null then return; end if;
  insert into public.stock_movements (
    organization_id, stock_item_id, movement_date, movement_type, qty_change, employee_id,
    change_log_id, reference)
  values (org, stock_id, p_date, 'returned', 1, p_employee_id, p_change_log_id, p_reference);
end;
$$;

-- ===========================================================================
-- Trigger functions: the company comes from the row
-- ===========================================================================

-- An asset someone holds follows their department (rule 3).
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

  insert into public.change_log (organization_id, change_date, asset_id, change_type,
                                 to_employee_id, from_text, to_text, reason)
  select new.organization_id, public._org_today(new.organization_id), a.id, 'department_changed',
         new.id, public._department_name(a.department_id),
         public._department_name(new.department_id),
         'Follows ' || new.full_name || ' to ' || public._department_name(new.department_id)
  from public.assets a
  where a.assigned_employee_id = new.id and a.organization_id = new.organization_id
    and a.department_id is distinct from new.department_id;

  update public.assets set department_id = new.department_id
  where assigned_employee_id = new.id and organization_id = new.organization_id
    and department_id is distinct from new.department_id;

  perform public._restore_asset_moves(moves_prev);
  return new;
end;
$$;

-- The staff ID follows the ID type of the person's own company.
create or replace function public.employees_staff_id_check()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  id_type text := (select o.staff_id_type from public.organizations o where o.id = new.organization_id);
  tidy    text := public.normalise_staff_id(id_type, new.staff_id);
begin
  if tidy is null then
    raise exception 'The staff ID must be %.', public.staff_id_rule(id_type)
      using errcode = '23514';
  end if;
  new.staff_id := tidy;
  return new;
end;
$$;

create or replace function public.fault_log_fill()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  -- Who held it when it was reported: from the asset, unless the caller already knows.
  if tg_op = 'INSERT' and new.holder_employee_id is null then
    select assigned_employee_id into new.holder_employee_id
    from public.assets where id = new.asset_id and organization_id = new.organization_id;
  end if;
  -- Linking a fault to a service line forces its cost to 0 (the line carries the cost).
  if new.service_line_id is not null then
    new.cost := 0;
    if new.service_line_id is distinct from (case when tg_op = 'UPDATE' then old.service_line_id end)
       and not exists (select 1 from public.service_lines
                       where id = new.service_line_id and asset_id = new.asset_id
                         and organization_id = new.organization_id) then
      raise exception 'That service line is for a different asset';
    end if;
  end if;
  -- Closing without a date means today, in the fault's own company.
  if new.status = 'closed' and new.date_closed is null then
    new.date_closed := public._org_today(new.organization_id);
  end if;
  if tg_op = 'UPDATE' then
    new.updated_at := now();
  end if;
  return new;
end;
$$;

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
    join public.categories c on c.id = a.category_id and c.organization_id = a.organization_id
    where j.id = new.job_id and j.organization_id = new.organization_id
      and a.id = new.asset_id and a.organization_id = new.organization_id
      and c.service_interval_days is not null;
  end if;
  return new;
end;
$$;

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
  select * into item from public.stock_items
  where id = new.stock_item_id and organization_id = new.organization_id
  for update;
  if not found then
    raise exception 'Unknown stock item %', new.stock_item_id;
  end if;
  if item.qty_on_hand + new.qty_change < 0 then
    raise exception '% stock is %, so % cannot be taken out', item.name, item.qty_on_hand, -new.qty_change
      using errcode = 'check_violation';
  end if;

  perform set_config('app.stock_move', 'on', true);
  update public.stock_items set qty_on_hand = qty_on_hand + new.qty_change where id = item.id;
  perform set_config('app.stock_move', previous, true);
  return new;
end;
$$;

-- The code is locked once the company has an asset; the ID type once its people don't fit.
create or replace function public.organizations_locks()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.company_code is distinct from old.company_code
     and exists (select 1 from public.assets a where a.organization_id = new.id) then
    raise exception 'The company code can''t change: assets already have tags that start with it, and those tags are printed on labels.'
      using errcode = '22023';
  end if;

  if new.staff_id_type is distinct from old.staff_id_type
     and exists (select 1 from public.employees e
                 where e.organization_id = new.id
                   and public.normalise_staff_id(new.staff_id_type, e.staff_id) is distinct from e.staff_id) then
    raise exception 'The ID type can''t change: some people''s staff IDs don''t fit it. Correct those IDs first.'
      using errcode = '22023';
  end if;
  return new;
end;
$$;

create or replace function public.company_code_locked()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_viewer_or_admin()
     and exists (select 1 from public.assets a where a.organization_id = public.current_org_id())
$$;

-- ===========================================================================
-- The asset actions, each finding rows in the caller's company only
-- ===========================================================================

create or replace function public.next_asset_tag(p_category_id smallint)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  org  integer;
  c    record;
  code text;
begin
  perform public._require_admin();
  org := public.current_org_id();

  select tag_prefix, next_tag_number into c
  from public.categories where id = p_category_id and organization_id = org
  for update;
  if not found then
    raise exception 'Unknown category %', p_category_id;
  end if;
  select o.company_code into code from public.organizations o where o.id = org;

  update public.categories set next_tag_number = c.next_tag_number + 1 where id = p_category_id;
  return code || '-' || c.tag_prefix || '-' || lpad(c.next_tag_number::text, 3, '0');
end;
$$;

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
as $$
declare
  org      integer := public.current_org_id();
  moves_prev text;
  f        jsonb := coalesce(p_fields, '{}');
  serials  text[] := coalesce(p_serials, '{}');
  rdate    date := coalesce((f ->> 'received_date')::date, public.org_today());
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
  if not exists (select 1 from public.categories
                 where id = p_category_id and organization_id = org and is_active) then
    raise exception 'Unknown or inactive category %', p_category_id;
  end if;
  if f ->> 'department_id' is not null
     and not exists (select 1 from public.departments
                     where id = (f ->> 'department_id')::smallint and organization_id = org) then
    raise exception 'Unknown department';
  end if;
  if f ->> 'supplier_id' is not null
     and not exists (select 1 from public.vendors
                     where id = (f ->> 'supplier_id')::bigint and organization_id = org) then
    raise exception 'Unknown supplier';
  end if;

  moves_prev := public._allow_asset_moves();

  for i in 1 .. p_qty loop
    tag := public.next_asset_tag(p_category_id);
    serial := nullif(btrim(serials[i]), '');

    insert into public.assets (
      organization_id, asset_tag, category_id, make, model, serial_number, status, condition,
      department_id, specification, custom_values, accessories_note,
      purchase_date, purchase_price, supplier_id, invoice_no, warranty_until, notes)
    values (
      org, tag, p_category_id, nullif(btrim(f ->> 'make'), ''), nullif(btrim(f ->> 'model'), ''),
      serial, 'spare', coalesce(f ->> 'condition', 'new'),
      (f ->> 'department_id')::smallint, nullif(btrim(f ->> 'specification'), ''),
      coalesce(f -> 'custom_values', '{}'), nullif(btrim(f ->> 'accessories_note'), ''),
      (f ->> 'purchase_date')::date, (f ->> 'purchase_price')::numeric,
      (f ->> 'supplier_id')::bigint, nullif(btrim(f ->> 'invoice_no'), ''),
      (f ->> 'warranty_until')::date, nullif(btrim(f ->> 'notes'), ''))
    returning id into new_id;

    insert into public.change_log (organization_id, change_date, asset_id, change_type, condition, reason)
    values (org, rdate, new_id, 'received_new', coalesce(f ->> 'condition', 'new'),
            nullif(btrim(f ->> 'reason'), ''));

    tags := tags || tag;
  end loop;

  perform public._restore_asset_moves(moves_prev);
  return tags;
end;
$$;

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
as $$
declare
  org      integer := public.current_org_id();
  moves_prev text;
  emp      public.employees;
  a        public.assets;
  item     jsonb;
  acc_ids  smallint[];
  had_ids  smallint[];
  acc      smallint;
  idate    date := coalesce(p_issue_date, public.org_today());
  form     public.handover_forms;
  chg_id   bigint;
begin
  perform public._require_admin();

  select * into emp from public.employees where id = p_employee_id and organization_id = org;
  if not found then raise exception 'Unknown employee'; end if;
  if emp.status <> 'active' then raise exception '% has left', emp.full_name; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Pick at least one asset to issue';
  end if;

  if p_make_form then
    insert into public.handover_forms (organization_id, form_date, purpose, employee_id, remarks)
    values (org, idate, 'issue', emp.id, nullif(btrim(p_reason), ''))
    returning * into form;
  end if;

  moves_prev := public._allow_asset_moves();

  for item in select * from jsonb_array_elements(p_items) loop
    select * into a from public.assets
    where id = (item ->> 'asset_id')::uuid and organization_id = org
    for update;
    if not found then raise exception 'Unknown asset %', item ->> 'asset_id'; end if;
    if a.status <> 'spare' then
      raise exception '% is not Spare (it is %), so it cannot be issued', a.asset_tag, a.status;
    end if;

    acc_ids := public._smallint_array(item -> 'accessory_type_ids');
    if exists (select 1 from unnest(acc_ids) w
               where not exists (select 1 from public.accessory_types t
                                 where t.id = w and t.organization_id = org)) then
      raise exception 'Unknown accessory';
    end if;
    select coalesce(array_agg(accessory_type_id), '{}') into had_ids
    from public.asset_accessories where asset_id = a.id and organization_id = org;

    update public.assets set
      status = 'in_use',
      assigned_employee_id = emp.id,
      department_id = emp.department_id,
      date_assigned = idate,
      condition = coalesce(item ->> 'condition', a.condition)
    where id = a.id;

    delete from public.asset_accessories where asset_id = a.id and organization_id = org;
    insert into public.asset_accessories (organization_id, asset_id, accessory_type_id)
    select org, a.id, unnest(acc_ids) on conflict do nothing;

    insert into public.change_log (
      organization_id, change_date, asset_id, change_type, to_employee_id, condition,
      accessories, reason, handover_form_id)
    values (
      org, idate, a.id, 'issued', emp.id,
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
as $$
declare
  org         integer := public.current_org_id();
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
  rdate       date := coalesce(p_return_date, public.org_today());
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
    select * into a from public.assets
    where id = (item ->> 'asset_id')::uuid and organization_id = org
    for update;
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
    insert into public.handover_forms (organization_id, form_date, purpose, employee_id,
                                       return_condition, data_backed_up, remarks)
    values (org, rdate, 'return', holder, p_return_condition, p_data_backed_up,
            nullif(btrim(p_remarks), ''))
    returning * into form;
  end if;

  moves_prev := public._allow_asset_moves();

  for item in select * from jsonb_array_elements(p_items) loop
    select * into a from public.assets
    where id = (item ->> 'asset_id')::uuid and organization_id = org;
    nstatus := coalesce(item ->> 'next_status', 'spare');
    if nstatus not in ('spare', 'under_repair', 'faulty') then
      raise exception 'After a return the status must be Spare, Under Repair or Faulty, not %', nstatus;
    end if;

    returned := public._smallint_array(item -> 'accessories_returned');
    missing  := public._smallint_array(item -> 'accessories_missing');
    select coalesce(array_agg(accessory_type_id), '{}') into current_acc
    from public.asset_accessories where asset_id = a.id and organization_id = org;
    if not (returned || missing) <@ current_acc then
      raise exception '% was not issued with all of those accessories', a.asset_tag;
    end if;

    -- A fault, opened while the asset still shows who held it.
    fault_text := nullif(btrim(item ->> 'fault_description'), '');
    fault_no := null;
    if fault_text is not null then
      insert into public.fault_log (
        organization_id, asset_id, date_reported, reported_by_employee_id, holder_employee_id,
        description)
      values (org, a.id, rdate, a.assigned_employee_id, a.assigned_employee_id, fault_text)
      returning fault_log.fault_no into fault_no;
    end if;

    -- Stock-linked accessories go back to stock; missing ones are gone.
    delete from public.asset_accessories aa
    using public.accessory_types t
    where aa.asset_id = a.id and aa.organization_id = org
      and t.id = aa.accessory_type_id and t.organization_id = org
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
      organization_id, change_date, asset_id, change_type, from_employee_id, condition,
      accessories, accessories_missing, reason, handover_form_id)
    values (
      org, rdate, a.id, 'returned', a.assigned_employee_id,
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
as $$
declare
  org    integer := public.current_org_id();
  moves_prev text;
  src    public.employees;
  dst    public.employees;
  a      public.assets;
  tdate  date := coalesce(p_transfer_date, public.org_today());
  form   public.handover_forms;
begin
  perform public._require_admin();

  select * into src from public.employees where id = p_from_employee_id and organization_id = org;
  if not found then raise exception 'Unknown employee (from)'; end if;
  select * into dst from public.employees where id = p_to_employee_id and organization_id = org;
  if not found then raise exception 'Unknown employee (to)'; end if;
  if src.id = dst.id then raise exception 'Pick two different people'; end if;
  if dst.status <> 'active' then raise exception '% has left', dst.full_name; end if;
  if coalesce(cardinality(p_asset_ids), 0) = 0 then raise exception 'Pick at least one asset'; end if;
  if (select count(*) from public.assets where id = any (p_asset_ids) and organization_id = org)
     <> cardinality(p_asset_ids) then
    raise exception 'One or more assets were not found';
  end if;

  if p_make_form then
    insert into public.handover_forms (organization_id, form_date, purpose, employee_id,
                                       from_employee_id, remarks)
    values (org, tdate, 'transfer', dst.id, src.id, nullif(btrim(p_reason), ''))
    returning * into form;
  end if;

  moves_prev := public._allow_asset_moves();

  for a in select * from public.assets
           where id = any (p_asset_ids) and organization_id = org
           order by asset_tag for update loop
    if a.status <> 'in_use' or a.assigned_employee_id is distinct from src.id then
      raise exception '% is not held by %', a.asset_tag, src.full_name;
    end if;

    update public.assets set
      assigned_employee_id = dst.id,
      department_id = dst.department_id,
      date_assigned = tdate
    where id = a.id;

    insert into public.change_log (
      organization_id, change_date, asset_id, change_type, from_employee_id, to_employee_id,
      condition, accessories, reason, handover_form_id)
    values (
      org, tdate, a.id, 'reassigned', src.id, dst.id, a.condition,
      (select public._accessory_names(array_agg(accessory_type_id))
       from public.asset_accessories where asset_id = a.id and organization_id = org),
      nullif(btrim(p_reason), ''), form.id);
  end loop;

  perform public._restore_asset_moves(moves_prev);
  return form.form_no;
end;
$$;

create or replace function public._end_of_life(p_asset_id uuid, p_to text, p_reason text, p_date date)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  org integer := public.current_org_id();
  moves_prev text;
  a public.assets;
begin
  perform public._require_admin();

  select * into a from public.assets where id = p_asset_id and organization_id = org for update;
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
    organization_id, change_date, asset_id, change_type, from_employee_id, condition, reason)
  values (
    org, coalesce(p_date, public.org_today()), a.id, p_to, a.assigned_employee_id, a.condition,
    btrim(p_reason));

  perform public._restore_asset_moves(moves_prev);
end;
$$;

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
as $$
declare
  org integer := public.current_org_id();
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

  select * into a from public.assets where id = p_asset_id and organization_id = org for update;
  if not found then raise exception 'Unknown asset'; end if;
  if a.status in ('retired', 'disposed') then
    raise exception '% is %, so its status cannot be changed', a.asset_tag, public._status_label(a.status);
  end if;
  if a.status = p_status then
    raise exception 'Nothing to change: % is already %', a.asset_tag, public._status_label(p_status);
  end if;
  if a.assigned_employee_id is not null and p_status in ('spare', 'faulty', 'under_repair') then
    select full_name into holder_name from public.employees
    where id = a.assigned_employee_id and organization_id = org;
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
  insert into public.change_log (organization_id, change_date, asset_id, change_type,
                                 from_employee_id, from_text, to_text, reason)
  values (org, coalesce(p_date, public.org_today()), a.id, 'status_changed',
          case when p_status = 'lost_stolen' then a.assigned_employee_id end,
          public._status_label(a.status), public._status_label(p_status), btrim(p_reason));
  perform public._restore_asset_moves(moves_prev);
end;
$$;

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
as $$
declare
  org integer := public.current_org_id();
  moves_prev text;
  a public.assets;
begin
  perform public._require_admin();
  select * into a from public.assets where id = p_asset_id and organization_id = org for update;
  if not found then raise exception 'Unknown asset'; end if;
  if a.status in ('retired', 'disposed') then
    raise exception '% is %, so its department cannot be changed', a.asset_tag, public._status_label(a.status);
  end if;
  if a.assigned_employee_id is not null then
    raise exception '% follows its holder''s department: change the person''s department instead', a.asset_tag;
  end if;
  if p_department_id is not null
     and not exists (select 1 from public.departments where id = p_department_id and organization_id = org) then
    raise exception 'Unknown department';
  end if;
  if a.department_id is not distinct from p_department_id then
    raise exception 'Nothing to change: % is already %', a.asset_tag, public._department_name(p_department_id);
  end if;

  moves_prev := public._allow_asset_moves();
  update public.assets set department_id = p_department_id where id = a.id;
  insert into public.change_log (organization_id, change_date, asset_id, change_type, from_text, to_text, reason)
  values (org, coalesce(p_date, public.org_today()), a.id, 'department_changed',
          public._department_name(a.department_id), public._department_name(p_department_id),
          nullif(btrim(coalesce(p_reason, '')), ''));
  perform public._restore_asset_moves(moves_prev);
end;
$$;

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
  org integer := public.current_org_id();
  a public.assets;
  wanted smallint[] := coalesce(p_accessory_type_ids, '{}');
  before text[];
  after text[];
begin
  perform public._require_admin();
  select * into a from public.assets where id = p_asset_id and organization_id = org for update;
  if not found then raise exception 'Unknown asset'; end if;
  if a.status in ('retired', 'disposed') then
    raise exception '% is %, so its accessories cannot be changed', a.asset_tag, public._status_label(a.status);
  end if;
  if exists (select 1 from unnest(wanted) w
             where not exists (select 1 from public.accessory_types t
                               where t.id = w and t.organization_id = org)) then
    raise exception 'Unknown accessory';
  end if;

  before := array(select t.name from public.asset_accessories x
                  join public.accessory_types t on t.id = x.accessory_type_id
                  where x.asset_id = a.id and x.organization_id = org order by t.name);
  delete from public.asset_accessories
  where asset_id = a.id and organization_id = org and accessory_type_id <> all (wanted);
  insert into public.asset_accessories (organization_id, asset_id, accessory_type_id)
  select org, a.id, w from unnest(wanted) w
  on conflict do nothing;
  after := array(select t.name from public.asset_accessories x
                 join public.accessory_types t on t.id = x.accessory_type_id
                 where x.asset_id = a.id and x.organization_id = org order by t.name);

  if before is distinct from after then
    insert into public.change_log (organization_id, asset_id, change_type, from_text, to_text,
                                   accessories, reason)
    values (org, a.id, 'accessories_changed', nullif(array_to_string(before, ', '), ''),
            nullif(array_to_string(after, ', '), ''), after, 'Corrected (no stock movement)');
  end if;
end;
$$;

-- ===========================================================================
-- Service and repair
-- ===========================================================================

create or replace function public.record_service_job(p_header jsonb, p_lines jsonb)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  org   integer := public.current_org_id();
  job   public.service_jobs;
  line  jsonb;
  a     public.assets;
  new_line_id bigint;
begin
  perform public._require_admin();

  if jsonb_typeof(p_lines) is distinct from 'array' or jsonb_array_length(p_lines) = 0 then
    raise exception 'Add at least one asset to the job';
  end if;
  if p_header ->> 'vendor_id' is not null
     and not exists (select 1 from public.vendors
                     where id = (p_header ->> 'vendor_id')::bigint and organization_id = org) then
    raise exception 'Unknown vendor';
  end if;

  insert into public.service_jobs (organization_id, vendor_id, job_type, service_date, invoice_no,
                                   invoice_total, notes)
  values (
    org,
    (p_header ->> 'vendor_id')::bigint,
    coalesce(p_header ->> 'job_type', 'service'),
    coalesce((p_header ->> 'service_date')::date, public.org_today()),
    nullif(btrim(p_header ->> 'invoice_no'), ''),
    (p_header ->> 'invoice_total')::numeric,
    nullif(btrim(p_header ->> 'notes'), ''))
  returning * into job;

  for line in select * from jsonb_array_elements(p_lines) loop
    select * into a from public.assets
    where id = (line ->> 'asset_id')::uuid and organization_id = org;
    if not found then raise exception 'Unknown asset %', line ->> 'asset_id'; end if;
    if a.status in ('retired', 'disposed') then
      raise exception '% is %, so it cannot be serviced', a.asset_tag, a.status;
    end if;

    insert into public.service_lines (organization_id, job_id, asset_id, work_done, cost,
                                      next_due_date, notes)
    values (
      org, job.id, a.id, line ->> 'work_done', coalesce((line ->> 'cost')::numeric, 0),
      (line ->> 'next_due_date')::date, nullif(btrim(line ->> 'notes'), ''))
    returning id into new_line_id;

    if line ? 'fault_id' and line ->> 'fault_id' is not null then
      update public.fault_log
      set service_line_id = new_line_id, status = 'closed',
          date_closed = coalesce(date_closed, job.service_date)
      where id = (line ->> 'fault_id')::bigint and asset_id = a.id and organization_id = org;
      if not found then
        raise exception 'Fault % is not on %', line ->> 'fault_id', a.asset_tag;
      end if;
    end if;
  end loop;

  return job.job_no;
end;
$$;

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
as $$
declare
  org        integer := public.current_org_id();
  a          public.assets;
  vendor     text;
  moves_prev text;
begin
  perform public._require_admin();

  select * into a from public.assets where id = p_asset_id and organization_id = org for update;
  if not found then raise exception 'Unknown asset'; end if;
  if a.status = 'in_use' or a.assigned_employee_id is not null then
    raise exception '% is with someone. Return it first (as Faulty), then send it for repair', a.asset_tag;
  end if;
  if a.status not in ('faulty', 'spare') then
    raise exception '% is %, so it cannot be sent for repair', a.asset_tag, a.status;
  end if;
  if p_vendor_id is not null then
    select name into vendor from public.vendors where id = p_vendor_id and organization_id = org;
    if not found then raise exception 'Unknown vendor'; end if;
  end if;

  if p_fault_id is not null then
    update public.fault_log
    set status = 'with_vendor', vendor_id = coalesce(p_vendor_id, vendor_id)
    where id = p_fault_id and asset_id = a.id and organization_id = org and status <> 'closed';
    if not found then raise exception 'That fault is not an open fault on %', a.asset_tag; end if;
  end if;

  moves_prev := public._allow_asset_moves();
  update public.assets set status = 'under_repair' where id = a.id;
  insert into public.change_log (organization_id, change_date, asset_id, change_type, to_text,
                                 condition, reason)
  values (org, coalesce(p_date, public.org_today()), a.id, 'sent_for_repair', vendor, a.condition,
          nullif(btrim(p_reason), ''));
  perform public._restore_asset_moves(moves_prev);
end;
$$;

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
as $$
declare
  org        integer := public.current_org_id();
  a          public.assets;
  vendor     text;
  d          date := coalesce(p_date, public.org_today());
  moves_prev text;
begin
  perform public._require_admin();

  select * into a from public.assets where id = p_asset_id and organization_id = org for update;
  if not found then raise exception 'Unknown asset'; end if;
  if a.status <> 'under_repair' then
    raise exception '% is not Under Repair (it is %)', a.asset_tag, a.status;
  end if;
  if p_next_status not in ('spare', 'faulty') then
    raise exception 'Back from repair goes to Spare (fixed) or Faulty (not fixed), not %', p_next_status;
  end if;

  select to_text into vendor from public.change_log
  where asset_id = a.id and organization_id = org and change_type = 'sent_for_repair'
  order by change_date desc, id desc limit 1;

  if p_next_status = 'spare' then
    update public.fault_log set status = 'closed', date_closed = d
    where asset_id = a.id and organization_id = org and status = 'with_vendor';
  else
    update public.fault_log set status = 'open'
    where asset_id = a.id and organization_id = org and status = 'with_vendor';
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
  insert into public.change_log (organization_id, change_date, asset_id, change_type,
                                 from_employee_id, from_text, condition, reason)
  values (org, d, a.id, 'back_from_repair',
          case when p_next_status = 'spare' then a.assigned_employee_id end,
          vendor, coalesce(p_condition, a.condition), nullif(btrim(p_reason), ''));
  perform public._restore_asset_moves(moves_prev);
end;
$$;

-- ===========================================================================
-- Excel import, inside the caller's company
--
-- Everything is matched on its natural key within the company. An asset tag must start with
-- the company's own code: tags are unique across the database, so a workbook can never reach
-- (or update) another company's asset. Explicit CHG and FLT numbers move the company's
-- counters past them (the numbering trigger), so the setval calls are gone.
-- ===========================================================================
create or replace function public.import_workbook(p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  org         integer := public.current_org_id();
  code        text;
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
  n_faults     int := 0;
  n_stock      int := 0;
  v_vendor_id  bigint;
  v_stock_id   bigint;
  v_qty        int;
begin
  perform public._require_admin();
  select o.company_code into code from public.organizations o where o.id = org;

  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Nothing to import';
  end if;

  -- 1. Categories. Existing ones keep their settings; only missing ones are created.
  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'categories', '[]')) loop
    insert into public.categories (organization_id, name, tag_prefix)
    values (org, item ->> 'name', upper(item ->> 'tag_prefix'))
    on conflict (organization_id, name) do nothing;
    if found then n_categories := n_categories + 1; end if;
  end loop;

  -- 2. People, matched on the normalised staff ID.
  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'employees', '[]')) loop
    insert into public.employees (organization_id, full_name, staff_id, department_id)
    values (
      org,
      item ->> 'full_name',
      item ->> 'staff_id',
      (select id from public.departments where organization_id = org and name = item ->> 'department')
    )
    on conflict (organization_id, staff_id) do update set
      full_name = excluded.full_name,
      department_id = coalesce(excluded.department_id, public.employees.department_id);
    n_employees := n_employees + 1;
  end loop;

  -- 3. Assets, matched on the tag. The import sets movement columns directly, which is what
  -- the flag below allows; the Change Log rows for them come from the workbook in step 4.
  moves_prev := public._allow_asset_moves();

  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'assets', '[]')) loop
    v_tag := upper(btrim(item ->> 'asset_tag'));
    if split_part(v_tag, '-', 1) is distinct from code then
      raise exception 'Asset % does not start with your company code %', v_tag, code;
    end if;

    v_asset_id := null;
    insert into public.assets (
      organization_id, asset_tag, category_id, make, model, serial_number, status, condition,
      assigned_employee_id, department_id, date_assigned, specification,
      accessories_note, notes)
    values (
      org,
      v_tag,
      (select id from public.categories where organization_id = org and name = item ->> 'category'),
      item ->> 'make',
      item ->> 'model',
      item ->> 'serial_number',
      coalesce(item ->> 'status', 'spare'),
      coalesce(item ->> 'condition', 'good'),
      (select id from public.employees where organization_id = org and staff_id = item ->> 'staff_id'),
      (select id from public.departments where organization_id = org and name = item ->> 'department'),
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
    where public.assets.organization_id = excluded.organization_id
    returning id into v_asset_id;
    if v_asset_id is null then
      raise exception 'Asset % belongs to another company', v_tag;
    end if;
    n_assets := n_assets + 1;

    -- Accessories on the asset are replaced by what the workbook says.
    delete from public.asset_accessories where asset_id = v_asset_id and organization_id = org;
    insert into public.asset_accessories (organization_id, asset_id, accessory_type_id)
    select org, v_asset_id, t.id
    from jsonb_array_elements_text(coalesce(item -> 'accessories', '[]')) as a(name)
    join public.accessory_types t on t.organization_id = org and lower(t.name) = lower(a.name);
    n_accessories := n_accessories + (select count(*) from public.asset_accessories
                                      where asset_id = v_asset_id and organization_id = org);

    -- Each category's next tag number goes past the highest number imported for it.
    v_prefix := split_part(v_tag, '-', 2);
    v_number := nullif(regexp_replace(split_part(v_tag, '-', 3), '\D', '', 'g'), '')::int;
    if v_number is not null then
      update public.categories
      set next_tag_number = greatest(next_tag_number, v_number + 1)
      where organization_id = org and tag_prefix = v_prefix;
    end if;
  end loop;

  -- 4. The Change Log, keeping the workbook's numbers and dates (the counter moves past them).
  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'change_log', '[]')) loop
    insert into public.change_log (
      organization_id, change_no, change_date, asset_id, change_type, to_employee_id, from_text,
      to_text, reason)
    values (
      org,
      item ->> 'change_no',
      coalesce((item ->> 'change_date')::date, public.org_today()),
      (select id from public.assets where organization_id = org and asset_tag = item ->> 'asset_tag'),
      item ->> 'change_type',
      (select id from public.employees where organization_id = org and staff_id = item ->> 'to_staff_id'),
      item ->> 'from_text',
      item ->> 'to_text',
      item ->> 'reason')
    on conflict (organization_id, change_no) do update set
      change_date = excluded.change_date,
      change_type = excluded.change_type,
      to_employee_id = excluded.to_employee_id,
      from_text = excluded.from_text,
      to_text = excluded.to_text,
      reason = excluded.reason;
    n_changes := n_changes + 1;
  end loop;

  -- 5. Faults, keeping the workbook's FLT numbers. A supplier the row names becomes a vendor.
  -- A vendor already set in the app is kept when the workbook leaves it blank. The holder is
  -- filled in from the asset by fault_log_fill.
  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'faults', '[]')) loop
    v_asset_id := null;
    select id into v_asset_id from public.assets
    where organization_id = org and asset_tag = item ->> 'asset_tag';
    if v_asset_id is null then
      raise exception 'Fault %: the asset % is not in the register', item ->> 'fault_no', item ->> 'asset_tag';
    end if;

    v_vendor_id := null;
    if nullif(btrim(item ->> 'vendor'), '') is not null then
      select id into v_vendor_id from public.vendors
      where organization_id = org and lower(name) = lower(btrim(item ->> 'vendor'));
      if v_vendor_id is null then
        insert into public.vendors (organization_id, name)
        values (org, btrim(item ->> 'vendor')) returning id into v_vendor_id;
      end if;
    end if;

    insert into public.fault_log (
      organization_id, fault_no, asset_id, date_reported, reported_by_employee_id,
      reported_by_name, description, status, action_taken, vendor_id, cost, under_warranty,
      date_closed, remarks)
    values (
      org,
      upper(item ->> 'fault_no'),
      v_asset_id,
      coalesce((item ->> 'date_reported')::date, public.org_today()),
      (select id from public.employees where organization_id = org and staff_id = item ->> 'reported_by_staff_id'),
      nullif(btrim(item ->> 'reported_by_name'), ''),
      item ->> 'description',
      coalesce(item ->> 'status', 'open'),
      item ->> 'action_taken',
      v_vendor_id,
      coalesce((item ->> 'cost')::numeric, 0),
      coalesce((item ->> 'under_warranty')::boolean, false),
      (item ->> 'date_closed')::date,
      item ->> 'remarks')
    on conflict (organization_id, fault_no) do update set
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
  end loop;

  -- 6. Consumables: matched on the name. The workbook's received and issued totals become two
  -- opening movements, written once only: a re-run finds them by their reference and skips.
  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'stock', '[]')) loop
    v_stock_id := null;
    select id into v_stock_id from public.stock_items
    where organization_id = org and lower(name) = lower(btrim(item ->> 'name'));
    if v_stock_id is null then
      insert into public.stock_items (organization_id, name, reorder_level)
      values (org, btrim(item ->> 'name'), coalesce((item ->> 'reorder_level')::int, 0))
      returning id into v_stock_id;
    elsif item ->> 'reorder_level' is not null then
      update public.stock_items set reorder_level = (item ->> 'reorder_level')::int where id = v_stock_id;
    end if;

    if not exists (select 1 from public.stock_movements
                   where organization_id = org and stock_item_id = v_stock_id
                     and reference = 'Opening balance from Excel') then
      v_qty := coalesce((item ->> 'qty_received')::int, 0);
      if v_qty > 0 then
        insert into public.stock_movements (organization_id, stock_item_id, movement_type, qty_change, reference)
        values (org, v_stock_id, 'received', v_qty, 'Opening balance from Excel');
      end if;
      v_qty := coalesce((item ->> 'qty_issued')::int, 0);
      if v_qty > 0 then
        insert into public.stock_movements (organization_id, stock_item_id, movement_type, qty_change, reference)
        values (org, v_stock_id, 'issued', -v_qty, 'Opening balance from Excel');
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

-- ===========================================================================
-- The four public functions
-- ===========================================================================

-- The QR page: the asset and, for its header, the asset's own company (decision 10). Still no
-- holder, no staff ID, no id: tag, category, make and model, plus the company's name, short
-- name, logo path and colour, which the logged-out page shows anyway.
drop function public.get_public_asset(text);
create function public.get_public_asset(p_tag text)
returns table (asset_tag text, category text, make text, model text,
               company_name text, company_short_name text, logo_path text, main_colour text)
language sql
stable
security definer
set search_path = public
as $$
  select a.asset_tag, c.name, a.make, a.model, o.name, o.short_name, o.logo_path, o.main_colour
  from public.assets a
  join public.categories c on c.id = a.category_id and c.organization_id = a.organization_id
  join public.organizations o on o.id = a.organization_id
  where a.asset_tag = public._clean_tag(p_tag)
    and a.status not in ('retired', 'disposed')
$$;

revoke all on function public.get_public_asset(text) from public;
grant execute on function public.get_public_asset(text) to anon, authenticated;

-- The sign-in page: the company when the database holds exactly one (a self-hosted copy), and
-- no row otherwise (the demo shows SAN's own name and logo). Still takes no input.
create or replace function public.get_branding()
returns table (name text, short_name text, logo_path text, main_colour text)
language sql
stable
security definer
set search_path = public
as $$
  select o.name, o.short_name, o.logo_path, o.main_colour
  from public.organizations o
  where o.id = public._only_org_id()
$$;

-- A QR report from a logged-out phone. Everything about it belongs to the asset's company:
-- the fault, its number and date, the photo row, the limits and the lock.
create or replace function public.submit_fault_report(
  p_tag           text,
  p_reporter_name text,
  p_description   text,
  p_photo_path    text default null
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_asset   public.assets;
  v_org     public.organizations;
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

  select a.* into v_asset
  from public.assets a
  where a.asset_tag = public._clean_tag(p_tag) and a.status not in ('retired', 'disposed');
  if v_asset.id is null then
    raise exception 'This label is not recognised. Please tell IT directly.' using errcode = '22023';
  end if;
  select o.* into v_org from public.organizations o where o.id = v_asset.organization_id;

  if photo is not null then
    if photo !~ '^reports/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
       or not exists (select 1 from storage.objects o where o.bucket_id = 'photos' and o.name = photo)
       or exists (select 1 from public.photos p where p.storage_path = photo)
    then
      raise exception 'The photo did not upload. Send the report without it, or try again.'
        using errcode = '22023';
    end if;
  end if;

  -- One report at a time per company, so two phones at once cannot both slip under its limits;
  -- then one at a time across the database for the shared ceiling. Always in this order.
  perform pg_advisory_xact_lock(hashtext('public.submit_fault_report'), v_org.id);
  perform pg_advisory_xact_lock(hashtext('public.submit_fault_report'));

  if (select count(*) from public.fault_log f
      where f.organization_id = v_org.id and f.source = 'qr' and f.asset_id = v_asset.id
        and f.created_at > now() - interval '1 hour')
     >= v_org.report_rate_limit then
    raise exception 'This item has already been reported several times in the last hour. IT knows; please try again later.'
      using errcode = 'PT429';
  end if;
  if (select count(*) from public.fault_log f
      where f.organization_id = v_org.id and f.source = 'qr'
        and f.created_at > now() - interval '1 hour')
     >= v_org.report_rate_limit_total
  or (select count(*) from public.fault_log f
      where f.source = 'qr' and f.created_at > now() - interval '1 hour')
     >= public._qr_hourly_ceiling() then
    raise exception 'Too many reports right now. Please try again later, or tell IT directly.'
      using errcode = 'PT429';
  end if;

  -- The holder is filled in from the asset by fault_log_fill.
  insert into public.fault_log (organization_id, asset_id, date_reported, source, reported_by_name, description)
  values (v_org.id, v_asset.id, public._org_today(v_org.id), 'qr', who, what)
  returning * into fault;

  if photo is not null then
    insert into public.photos (organization_id, entity_type, entity_id, kind, storage_path)
    values (v_org.id, 'fault', fault.id::text, 'report', photo);
  end if;

  return fault.fault_no;
end;
$$;

-- Logged-out photo uploads cannot say which company they are for, so they count against the
-- database-wide ceiling.
create or replace function private.report_upload_allowed()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select count(*) < public._qr_hourly_ceiling()
  from storage.objects
  where bucket_id = 'photos' and name like 'reports/%'
    and created_at > now() - interval '1 hour'
$$;

-- ===========================================================================
-- Making a company (decision 12). The database owner runs it in SQL; the phase 3 wizard and
-- the phase 5 demo will call it. Returns the new company's id. Accounts are still made by hand,
-- with a profiles row naming the company and the role.
-- ===========================================================================
create or replace function public.create_organization(
  p_name         text,
  p_short_name   text,
  p_company_code text
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  org  integer;
  code text := upper(btrim(coalesce(p_company_code, '')));
begin
  if code !~ '^[A-Z]{2,5}$' then
    raise exception 'The company code must be 2 to 5 capital letters.' using errcode = '22023';
  end if;
  if exists (select 1 from public.organizations where company_code = code) then
    raise exception 'Another company already uses the code %.', code using errcode = '23505';
  end if;

  insert into public.organizations (name, short_name, company_code)
  values (btrim(p_name), btrim(p_short_name), code)
  returning id into org;

  insert into public.categories (organization_id, name, tag_prefix)
  select org, n, p from (values
    ('Laptop', 'LAP'), ('Desktop', 'DSK'), ('Monitor', 'MON'), ('Headset', 'HST'),
    ('Webcam', 'CAM'), ('Docking Station', 'DOC'), ('Printer', 'PRN'), ('Scanner', 'SCN'),
    ('Router', 'RTR'), ('External Drive', 'HDD'), ('Switch', 'SWT'), ('Firewall', 'FWL'),
    ('Access Point', 'WAP'), ('Server / NAS', 'SRV'), ('UPS', 'UPS'), ('IP Phone', 'PHN'),
    ('Mobile Phone', 'MOB'), ('CCTV / NVR', 'CCT'), ('Projector', 'PRJ'), ('Other', 'OTH')) v (n, p);

  insert into public.categories (organization_id, name, category_group, tag_prefix,
                                 service_interval_days, custom_fields)
  values (org, 'Air Conditioner', 'facilities', 'ACU', 90, '[
    {"key": "btu",      "label": "BTU",      "type": "number",  "required": false},
    {"key": "inverter", "label": "Inverter", "type": "boolean", "required": false},
    {"key": "gas_type", "label": "Gas type", "type": "text",    "required": false}
  ]');

  insert into public.accessory_types (organization_id, name)
  select org, n from unnest(array['Charger', 'Mouse', 'Mouse pad', 'Bag', 'Keyboard']) n;

  insert into public.org_counters (organization_id, kind)
  select org, k from unnest(array['change', 'fault', 'handover', 'service', 'stock']) k;

  return org;
end;
$$;

comment on function public.create_organization(text, text, text) is
  'Makes a company with SAN''s standard categories and accessory types. Database owner only.';

revoke all on function public.create_organization(text, text, text) from public, anon, authenticated;

-- ===========================================================================
-- The settings table goes (decision 8): its values are company columns since 20261205000000.
-- ===========================================================================
drop view public.v_dashboard;
drop view public.v_due_soon;

create view public.v_due_soon with (security_invoker = true) as
with cfg as (
  select public.org_today() as today,
         coalesce((select o.reminder_window_days from public.organizations o
                   where o.id = public.current_org_id()), 30) as win
), latest_service as (
  select distinct on (l.asset_id) l.asset_id, l.next_due_date, l.work_done, j.service_date, j.job_no
  from public.service_lines l
  join public.service_jobs j on j.id = l.job_id and j.organization_id = l.organization_id
  order by l.asset_id, j.service_date desc, l.id desc
), due as (
  select a.id as asset_id, 'warranty'::text as kind, a.warranty_until as due_date, null::text as detail
  from public.assets a, cfg
  where a.warranty_until >= cfg.today and a.warranty_until <= cfg.today + cfg.win
  union all
  select a.id, 'service'::text, ls.next_due_date, ls.job_no
  from public.assets a
  join latest_service ls on ls.asset_id = a.id
  cross join cfg
  where ls.next_due_date is not null and ls.next_due_date <= cfg.today + cfg.win
)
select a.id as asset_id, a.asset_tag, c.name as category, a.make, a.model, d.kind, d.due_date,
       d.detail, d.due_date - cfg.today as days_left, d.due_date < cfg.today as overdue
from due d
join public.assets a on a.id = d.asset_id
join public.categories c on c.id = a.category_id and c.organization_id = a.organization_id
cross join cfg
where a.status not in ('retired', 'disposed');

create view public.v_dashboard with (security_invoker = true) as
select
  count(*) filter (where status not in ('retired', 'disposed')) as active_total,
  count(*) filter (where status = 'in_use') as in_use,
  count(*) filter (where status = 'spare') as spare_total,
  count(*) filter (where status in ('faulty', 'under_repair')) as faulty_or_repair,
  count(*) filter (where status = 'lost_stolen') as lost_stolen,
  count(*) filter (where status = 'in_use' and assigned_employee_id is null) as in_use_without_holder,
  (select count(*) from public.v_category_summary where below_min) as categories_below_min,
  (select count(*) from public.v_open_faults) as open_faults,
  (select count(*) from public.v_open_faults where source = 'qr' and status = 'open') as open_qr_faults,
  (select count(*) from public.v_stock_levels where needs_reorder) as stock_to_reorder,
  (select count(*) from public.v_due_soon) as due_soon,
  (select count(*) from public.v_due_soon where overdue) as overdue
from public.assets
having public.is_viewer_or_admin();

revoke all on public.v_due_soon, public.v_dashboard from anon, authenticated;
grant select on public.v_due_soon, public.v_dashboard to authenticated;

drop table public.settings;
drop function public.settings_validate();
drop function public._int_setting(text, int);
