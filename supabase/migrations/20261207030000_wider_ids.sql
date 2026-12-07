-- Phase 5 step 1: wider ids. Categories, departments and accessory types had smallint ids
-- (32,767 rows across the whole database); a demo with many sandbox companies would run out.
-- They and every column pointing at them become integer. The views and functions that name the
-- type are dropped and made again, unchanged apart from the type (_smallint_array is now
-- _int_array).

drop view public.v_dashboard;
drop view public.v_category_summary;
drop view public.v_department_summary;
drop view public.v_due_soon;
drop view public.v_employee_holdings;
drop view public.v_open_faults;
drop function public._accessory_names(smallint[]);
drop function public._accessory_stock_back(smallint,bigint,uuid,date,text);
drop function public._accessory_stock_out(smallint,bigint,uuid,smallint,date,text);
drop function public._department_name(smallint);
drop function public._smallint_array(jsonb);
drop function public.add_assets(smallint,integer,jsonb,text[]);
drop function public.change_asset_department(uuid,smallint,text,date);
drop function public.next_asset_tag(smallint);
drop function public.set_asset_accessories(uuid,smallint[]);

drop trigger employees_department_follow on public.employees;

alter table public.categories alter column id type integer;
alter table public.departments alter column id type integer;
alter table public.accessory_types alter column id type integer;
alter table public.assets alter column category_id type integer, alter column department_id type integer;
alter table public.employees alter column department_id type integer;
alter table public.stock_movements alter column department_id type integer;
alter table public.asset_accessories alter column accessory_type_id type integer;
create trigger employees_department_follow after update of department_id on public.employees
  for each row execute function public.employees_department_follow();
alter sequence public.categories_id_seq as integer;
alter sequence public.departments_id_seq as integer;
alter sequence public.accessory_types_id_seq as integer;

CREATE OR REPLACE FUNCTION public._accessory_names(p_ids integer[])
 RETURNS text[]
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select coalesce(array_agg(name order by name), '{}')
  from public.accessory_types
  where id = any (coalesce(p_ids, '{}')) and organization_id = public.current_org_id();
$function$
;
CREATE OR REPLACE FUNCTION public._accessory_stock_back(p_accessory_type_id integer, p_change_log_id bigint, p_employee_id uuid, p_date date, p_reference text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  org      integer := public.current_org_id();
  stock_id bigint;
begin
  if not public._feature_on(org, 'stock') then return; end if;
  select stock_item_id into stock_id from public.accessory_types
  where id = p_accessory_type_id and organization_id = org;
  if stock_id is null then return; end if;
  insert into public.stock_movements (
    organization_id, stock_item_id, movement_date, movement_type, qty_change, employee_id,
    change_log_id, reference)
  values (org, stock_id, p_date, 'returned', 1, p_employee_id, p_change_log_id, p_reference);
end;
$function$
;
CREATE OR REPLACE FUNCTION public._accessory_stock_out(p_accessory_type_id integer, p_change_log_id bigint, p_employee_id uuid, p_department_id integer, p_date date, p_reference text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  org  integer := public.current_org_id();
  acc  public.accessory_types;
  item public.stock_items;
begin
  if not public._feature_on(org, 'stock') then return; end if;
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
$function$
;
CREATE OR REPLACE FUNCTION public._department_name(p_id integer)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$ select coalesce((select name from public.departments where id = p_id), 'Common') $function$
;
CREATE OR REPLACE FUNCTION public._int_array(p jsonb)
 RETURNS integer[]
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select coalesce(array_agg(value::integer), '{}')
  from jsonb_array_elements_text(coalesce(p, '[]'));
$function$
;
CREATE OR REPLACE FUNCTION public.add_assets(p_category_id integer, p_qty integer, p_fields jsonb DEFAULT '{}'::jsonb, p_serials text[] DEFAULT '{}'::text[])
 RETURNS text[]
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
                     where id = (f ->> 'department_id')::integer and organization_id = org) then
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
      (f ->> 'department_id')::integer, nullif(btrim(f ->> 'specification'), ''),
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
$function$
;
CREATE OR REPLACE FUNCTION public.change_asset_department(p_asset_id uuid, p_department_id integer, p_reason text DEFAULT NULL::text, p_date date DEFAULT NULL::date)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
$function$
;
CREATE OR REPLACE FUNCTION public.import_workbook(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  n_departments int := 0;
  n_new_tags   int := 0;
  v_cat_id     integer;
  v_inserted   boolean;
  v_old        text;
  v_supplier   bigint;
  v_record     boolean := coalesce((p_payload ->> 'record_received')::boolean, false);
  v_status     text;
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

  -- 1b. Departments the matching screen chose to create (phase 3). Existing ones, by name
  -- ignoring case, are left as they are.
  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'departments', '[]')) loop
    if nullif(btrim(item #>> '{}'), '') is not null
       and not exists (select 1 from public.departments
                       where organization_id = org and lower(name) = lower(btrim(item #>> '{}'))) then
      insert into public.departments (organization_id, name) values (org, btrim(item #>> '{}'));
      n_departments := n_departments + 1;
    end if;
  end loop;

  -- 2. People, matched on the normalised staff ID. Designation and contact number, when the
  -- sheet has them, fill in; a blank never wipes what the app already holds.
  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'employees', '[]')) loop
    insert into public.employees (organization_id, full_name, staff_id, department_id,
                                  designation, contact_no)
    values (
      org,
      item ->> 'full_name',
      item ->> 'staff_id',
      (select id from public.departments where organization_id = org and lower(name) = lower(item ->> 'department')),
      nullif(btrim(item ->> 'designation'), ''),
      nullif(btrim(item ->> 'contact_no'), '')
    )
    on conflict (organization_id, staff_id) do update set
      full_name = excluded.full_name,
      department_id = coalesce(excluded.department_id, public.employees.department_id),
      designation = coalesce(excluded.designation, public.employees.designation),
      contact_no = coalesce(excluded.contact_no, public.employees.contact_no);
    n_employees := n_employees + 1;
  end loop;

  -- 3. Assets, matched on the tag. The import sets movement columns directly, which is what
  -- the flag below allows; the Change Log rows for them come from the workbook in step 4.
  moves_prev := public._allow_asset_moves();

  for item in select * from jsonb_array_elements(coalesce(p_payload -> 'assets', '[]')) loop
    select id into v_cat_id from public.categories
    where organization_id = org and lower(name) = lower(item ->> 'category');
    if v_cat_id is null then
      raise exception 'The category % is not in your lists', item ->> 'category';
    end if;
    v_old := nullif(btrim(item ->> 'old_tag'), '');
    v_tag := upper(btrim(nullif(item ->> 'asset_tag', '')));

    -- No SAN tag on the sheet (phase 3): the asset found by its old tag keeps its SAN tag, so
    -- importing the same sheet twice changes it rather than adding it twice; otherwise it gets
    -- the category's next tag, and the sheet's own tag is kept as old_tag.
    if v_tag is null then
      if v_old is not null then
        select a.asset_tag into v_tag from public.assets a
        where a.organization_id = org and upper(a.old_tag) = upper(v_old)
          and a.category_id = v_cat_id
          and (select count(*) from public.assets b
               where b.organization_id = org and upper(b.old_tag) = upper(v_old)
                 and b.category_id = v_cat_id) = 1;
      end if;
      if v_tag is null then
        v_tag := public.next_asset_tag(v_cat_id);
        n_new_tags := n_new_tags + 1;
      end if;
    end if;

    if split_part(v_tag, '-', 1) is distinct from code then
      raise exception 'Asset % does not start with your company code %', v_tag, code;
    end if;

    -- A supplier named on the sheet becomes a vendor, found by name ignoring case.
    v_supplier := null;
    if nullif(btrim(item ->> 'supplier'), '') is not null then
      select id into v_supplier from public.vendors
      where organization_id = org and lower(name) = lower(btrim(item ->> 'supplier'));
      if v_supplier is null then
        insert into public.vendors (organization_id, name, kind)
        values (org, btrim(item ->> 'supplier'), 'supplier') returning id into v_supplier;
      end if;
    end if;

    v_status := coalesce(item ->> 'status', 'spare');
    v_asset_id := null;
    insert into public.assets (
      organization_id, asset_tag, category_id, make, model, serial_number, status, condition,
      assigned_employee_id, department_id, date_assigned, specification,
      accessories_note, notes, old_tag, purchase_date, purchase_price, supplier_id,
      warranty_until)
    values (
      org,
      v_tag,
      v_cat_id,
      item ->> 'make',
      item ->> 'model',
      item ->> 'serial_number',
      coalesce(item ->> 'status', 'spare'),
      coalesce(item ->> 'condition', 'good'),
      (select id from public.employees where organization_id = org and staff_id = item ->> 'staff_id'),
      (select id from public.departments where organization_id = org and lower(name) = lower(item ->> 'department')),
      (item ->> 'date_assigned')::date,
      item ->> 'specification',
      item ->> 'accessories_note',
      item ->> 'notes',
      v_old,
      (item ->> 'purchase_date')::date,
      (item ->> 'purchase_price')::numeric,
      v_supplier,
      (item ->> 'warranty_until')::date)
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
      notes = excluded.notes,
      old_tag = coalesce(excluded.old_tag, public.assets.old_tag),
      purchase_date = coalesce(excluded.purchase_date, public.assets.purchase_date),
      purchase_price = coalesce(excluded.purchase_price, public.assets.purchase_price),
      supplier_id = coalesce(excluded.supplier_id, public.assets.supplier_id),
      warranty_until = coalesce(excluded.warranty_until, public.assets.warranty_until)
    where public.assets.organization_id = excluded.organization_id
    returning id, (xmax = 0) into v_asset_id, v_inserted;
    if v_asset_id is null then
      raise exception 'Asset % belongs to another company', v_tag;
    end if;
    n_assets := n_assets + 1;

    -- A sheet with no Change Log of its own (phase 3): a new asset gets its Received row, and
    -- an Issued row when someone holds it, so the asset and its Change Log agree (rule 5).
    if v_record and v_inserted then
      insert into public.change_log (organization_id, change_date, asset_id, change_type,
                                     condition, reason)
      values (org, coalesce((item ->> 'purchase_date')::date, public.org_today()), v_asset_id,
              'received_new', coalesce(item ->> 'condition', 'good'), 'Imported from a spreadsheet');
      n_changes := n_changes + 1;
      if (select assigned_employee_id from public.assets where id = v_asset_id) is not null then
        insert into public.change_log (organization_id, change_date, asset_id, change_type,
                                       to_employee_id, condition, reason)
        select org, greatest(coalesce(a.date_assigned, public.org_today()),
                             coalesce((item ->> 'purchase_date')::date, a.date_assigned, public.org_today())),
               a.id, 'issued', a.assigned_employee_id, a.condition, 'Imported from a spreadsheet'
        from public.assets a where a.id = v_asset_id;
        n_changes := n_changes + 1;
      end if;
    end if;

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
    'stock_items', n_stock,
    'departments', n_departments,
    'new_tags', n_new_tags);
  return result;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.issue_assets(p_employee_id uuid, p_items jsonb, p_issue_date date DEFAULT NULL::date, p_reason text DEFAULT NULL::text, p_make_form boolean DEFAULT false)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  org      integer := public.current_org_id();
  moves_prev text;
  emp      public.employees;
  a        public.assets;
  item     jsonb;
  acc_ids  integer[];
  had_ids  integer[];
  acc      integer;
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

    acc_ids := public._int_array(item -> 'accessory_type_ids');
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
$function$
;
CREATE OR REPLACE FUNCTION public.next_asset_tag(p_category_id integer)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
$function$
;
CREATE OR REPLACE FUNCTION public.return_assets(p_items jsonb, p_return_condition text DEFAULT NULL::text, p_data_backed_up text DEFAULT NULL::text, p_remarks text DEFAULT NULL::text, p_make_form boolean DEFAULT false, p_return_date date DEFAULT NULL::date)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  org         integer := public.current_org_id();
  moves_prev  text;
  a           public.assets;
  item        jsonb;
  holder      uuid;
  first       boolean := true;
  returned    integer[];
  missing     integer[];
  current_acc integer[];
  acc         integer;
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

    returned := public._int_array(item -> 'accessories_returned');
    missing  := public._int_array(item -> 'accessories_missing');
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
$function$
;
CREATE OR REPLACE FUNCTION public.set_asset_accessories(p_asset_id uuid, p_accessory_type_ids integer[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  org integer := public.current_org_id();
  a public.assets;
  wanted integer[] := coalesce(p_accessory_type_ids, '{}');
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
$function$
;

revoke all on function public._accessory_names(integer[]) from public, anon, authenticated;
revoke all on function public._accessory_stock_back(integer,bigint,uuid,date,text) from public, anon, authenticated;
revoke all on function public._accessory_stock_out(integer,bigint,uuid,integer,date,text) from public, anon, authenticated;
revoke all on function public._department_name(integer) from public, anon, authenticated;
revoke all on function public._int_array(jsonb) from public, anon, authenticated;
revoke all on function public.add_assets(integer,integer,jsonb,text[]) from public, anon, authenticated;
revoke all on function public.change_asset_department(uuid,integer,text,date) from public, anon, authenticated;
revoke all on function public.next_asset_tag(integer) from public, anon, authenticated;
revoke all on function public.set_asset_accessories(uuid,integer[]) from public, anon, authenticated;
grant execute on function public.add_assets(integer,integer,jsonb,text[]) to authenticated;
grant execute on function public.change_asset_department(uuid,integer,text,date) to authenticated;
grant execute on function public.next_asset_tag(integer) to authenticated;
grant execute on function public.set_asset_accessories(uuid,integer[]) to authenticated;

-- view v_category_summary
create view public.v_category_summary with (security_invoker = true) as
 SELECT c.id AS category_id,
    c.name AS category,
    c.category_group,
    c.tag_prefix,
    count(a.id) FILTER (WHERE (a.status <> ALL (ARRAY['retired'::text, 'disposed'::text]))) AS active_total,
    count(a.id) FILTER (WHERE (a.status = 'in_use'::text)) AS in_use,
    count(a.id) FILTER (WHERE (a.status = 'spare'::text)) AS spare,
    count(a.id) FILTER (WHERE (a.status = 'under_repair'::text)) AS under_repair,
    count(a.id) FILTER (WHERE (a.status = 'faulty'::text)) AS faulty,
    count(a.id) FILTER (WHERE (a.status = 'lost_stolen'::text)) AS lost_stolen,
    c.min_spares,
    (count(a.id) FILTER (WHERE (a.status = 'spare'::text)) < c.min_spares) AS below_min
   FROM (categories c
     LEFT JOIN assets a ON ((a.category_id = c.id)))
  WHERE c.is_active
  GROUP BY c.id;

-- view v_department_summary
create view public.v_department_summary with (security_invoker = true) as
 SELECT d.id AS department_id,
    COALESCE(d.name, 'Common'::text) AS department,
    c.id AS category_id,
    c.name AS category,
    count(*) AS active_total
   FROM ((assets a
     JOIN categories c ON ((c.id = a.category_id)))
     LEFT JOIN departments d ON ((d.id = a.department_id)))
  WHERE (a.status <> ALL (ARRAY['retired'::text, 'disposed'::text]))
  GROUP BY d.id, d.name, c.id, c.name;

-- view v_due_soon
create view public.v_due_soon with (security_invoker = true) as
 WITH cfg AS (
         SELECT org_today() AS today,
            COALESCE(( SELECT o.reminder_window_days
                   FROM organizations o
                  WHERE (o.id = current_org_id())), 30) AS win
        ), latest_service AS (
         SELECT DISTINCT ON (l.asset_id) l.asset_id,
            l.next_due_date,
            l.work_done,
            j.service_date,
            j.job_no
           FROM (service_lines l
             JOIN service_jobs j ON (((j.id = l.job_id) AND (j.organization_id = l.organization_id))))
          ORDER BY l.asset_id, j.service_date DESC, l.id DESC
        ), due AS (
         SELECT a_1.id AS asset_id,
            'warranty'::text AS kind,
            a_1.warranty_until AS due_date,
            NULL::text AS detail
           FROM assets a_1,
            cfg cfg_1
          WHERE ((a_1.warranty_until >= cfg_1.today) AND (a_1.warranty_until <= (cfg_1.today + cfg_1.win)))
        UNION ALL
         SELECT a_1.id,
            'service'::text AS text,
            ls.next_due_date,
            ls.job_no
           FROM ((assets a_1
             JOIN latest_service ls ON ((ls.asset_id = a_1.id)))
             CROSS JOIN cfg cfg_1)
          WHERE ((ls.next_due_date IS NOT NULL) AND (ls.next_due_date <= (cfg_1.today + cfg_1.win)))
        )
 SELECT a.id AS asset_id,
    a.asset_tag,
    c.name AS category,
    a.make,
    a.model,
    d.kind,
    d.due_date,
    d.detail,
    (d.due_date - cfg.today) AS days_left,
    (d.due_date < cfg.today) AS overdue
   FROM (((due d
     JOIN assets a ON ((a.id = d.asset_id)))
     JOIN categories c ON (((c.id = a.category_id) AND (c.organization_id = a.organization_id))))
     CROSS JOIN cfg)
  WHERE (a.status <> ALL (ARRAY['retired'::text, 'disposed'::text]));

-- view v_employee_holdings
create view public.v_employee_holdings with (security_invoker = true) as
 SELECT e.id AS employee_id,
    e.full_name,
    e.status AS employee_status,
    a.id AS asset_id,
    a.asset_tag,
    c.name AS category,
    a.make,
    a.model,
    a.serial_number,
    a.condition,
    a.date_assigned,
    COALESCE(( SELECT array_agg(t.name ORDER BY t.name) AS array_agg
           FROM (asset_accessories aa
             JOIN accessory_types t ON ((t.id = aa.accessory_type_id)))
          WHERE (aa.asset_id = a.id)), '{}'::text[]) AS accessories
   FROM ((employees e
     JOIN assets a ON ((a.assigned_employee_id = e.id)))
     JOIN categories c ON ((c.id = a.category_id)));

-- view v_open_faults
create view public.v_open_faults with (security_invoker = true) as
 SELECT f.id AS fault_id,
    f.fault_no,
    a.asset_tag,
    c.name AS category,
    a.make,
    a.model,
    f.date_reported,
    f.status,
    f.source,
    f.description,
    h.full_name AS holder,
    v.name AS vendor,
    (((now() AT TIME ZONE org_timezone()))::date - f.date_reported) AS age_days
   FROM ((((fault_log f
     JOIN assets a ON ((a.id = f.asset_id)))
     JOIN categories c ON ((c.id = a.category_id)))
     LEFT JOIN employees h ON ((h.id = f.holder_employee_id)))
     LEFT JOIN vendors v ON ((v.id = f.vendor_id)))
  WHERE (f.status <> 'closed'::text);

-- view v_dashboard
create view public.v_dashboard with (security_invoker = true) as
 SELECT count(*) FILTER (WHERE (status <> ALL (ARRAY['retired'::text, 'disposed'::text]))) AS active_total,
    count(*) FILTER (WHERE (status = 'in_use'::text)) AS in_use,
    count(*) FILTER (WHERE (status = 'spare'::text)) AS spare_total,
    count(*) FILTER (WHERE (status = ANY (ARRAY['faulty'::text, 'under_repair'::text]))) AS faulty_or_repair,
    count(*) FILTER (WHERE (status = 'lost_stolen'::text)) AS lost_stolen,
    count(*) FILTER (WHERE ((status = 'in_use'::text) AND (assigned_employee_id IS NULL))) AS in_use_without_holder,
    ( SELECT count(*) AS count
           FROM v_category_summary
          WHERE v_category_summary.below_min) AS categories_below_min,
    ( SELECT count(*) AS count
           FROM v_open_faults) AS open_faults,
    ( SELECT count(*) AS count
           FROM v_open_faults
          WHERE ((v_open_faults.source = 'qr'::text) AND (v_open_faults.status = 'open'::text))) AS open_qr_faults,
    ( SELECT count(*) AS count
           FROM v_stock_levels
          WHERE v_stock_levels.needs_reorder) AS stock_to_reorder,
    ( SELECT count(*) AS count
           FROM v_due_soon) AS due_soon,
    ( SELECT count(*) AS count
           FROM v_due_soon
          WHERE v_due_soon.overdue) AS overdue
   FROM assets
 HAVING is_viewer_or_admin();

revoke all on public.v_dashboard from anon;
grant select on public.v_dashboard to authenticated;
revoke all on public.v_category_summary from anon;
grant select on public.v_category_summary to authenticated;
revoke all on public.v_department_summary from anon;
grant select on public.v_department_summary to authenticated;
revoke all on public.v_due_soon from anon;
grant select on public.v_due_soon to authenticated;
revoke all on public.v_employee_holdings from anon;
grant select on public.v_employee_holdings to authenticated;
revoke all on public.v_open_faults from anon;
grant select on public.v_open_faults to authenticated;
