-- Phase 3 step 5: the import takes any layout (docs/BUILD_PLAN.md, phase 3 decisions 9 to 14).
-- The browser matches the sheet's columns and values and sends the same payload as before,
-- plus, all optional:
--   departments      names to create when missing;
--   employees[]      designation, contact_no;
--   assets[]         asset_tag may be empty: the asset found by its old_tag (exactly one, same
--                    category) keeps its tag, otherwise it gets the category's next tag; old_tag,
--                    purchase_date, purchase_price, supplier (a vendor, made if missing),
--                    warranty_until (a blank never wipes what the app holds);
--   record_received  true for a sheet with no Change Log of its own: each NEW asset gets a
--                    Received row, and an Issued row when someone holds it.
-- Category and department names now match ignoring case. Returns two more counts:
-- departments (created) and new_tags (SAN tags given out).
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
  n_departments int := 0;
  n_new_tags   int := 0;
  v_cat_id     smallint;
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
$$;
