-- Phase 3 step 2: industry templates (docs/BUILD_PLAN.md, phase 3 decisions 4 to 6).
--
--   - _template(key): the starting lists of one template (categories, departments, accessory
--     types), as data. Office / BPO is SAN's list so far; the others swap in what fits them.
--   - apply_template(key): the admin adds a template's lists to their own company. It only
--     adds: anything already there (a category by name or by prefix, a department or accessory
--     type by name, ignoring case) is left alone, and nothing is removed. Running it twice adds
--     nothing the second time. Returns how many of each it added.
--   - create_organization(..., p_template default 'office') makes a company from a template.

create or replace function public._template(p_key text)
returns jsonb
language plpgsql
immutable
set search_path = public
as $$
declare
  ac jsonb := jsonb_build_object(
    'name', 'Air Conditioner', 'prefix', 'ACU', 'group', 'facilities', 'service_days', 90,
    'fields', '[
      {"key": "btu",      "label": "BTU",      "type": "number",  "required": false},
      {"key": "inverter", "label": "Inverter", "type": "boolean", "required": false},
      {"key": "gas_type", "label": "Gas type", "type": "text",    "required": false}
    ]'::jsonb);
  -- What most places have, whatever they do.
  common jsonb := '[
    {"name": "Laptop", "prefix": "LAP"}, {"name": "Desktop", "prefix": "DSK"},
    {"name": "Monitor", "prefix": "MON"}, {"name": "Printer", "prefix": "PRN"},
    {"name": "Router", "prefix": "RTR"}, {"name": "Switch", "prefix": "SWT"},
    {"name": "UPS", "prefix": "UPS"}, {"name": "Mobile Phone", "prefix": "MOB"}
  ]'::jsonb;
  other jsonb := '[{"name": "Other", "prefix": "OTH"}]'::jsonb;
  tablet jsonb := '{"name": "Tablet", "prefix": "TAB"}'::jsonb;
  pos jsonb := '{"name": "POS Terminal", "prefix": "POS"}'::jsonb;
  receipt jsonb := '{"name": "Receipt Printer", "prefix": "RCP"}'::jsonb;
begin
  return case p_key
    when 'office' then jsonb_build_object(
      'categories', '[
        {"name": "Laptop", "prefix": "LAP"}, {"name": "Desktop", "prefix": "DSK"},
        {"name": "Monitor", "prefix": "MON"}, {"name": "Headset", "prefix": "HST"},
        {"name": "Webcam", "prefix": "CAM"}, {"name": "Docking Station", "prefix": "DOC"},
        {"name": "Printer", "prefix": "PRN"}, {"name": "Scanner", "prefix": "SCN"},
        {"name": "Router", "prefix": "RTR"}, {"name": "External Drive", "prefix": "HDD"},
        {"name": "Switch", "prefix": "SWT"}, {"name": "Firewall", "prefix": "FWL"},
        {"name": "Access Point", "prefix": "WAP"}, {"name": "Server / NAS", "prefix": "SRV"},
        {"name": "UPS", "prefix": "UPS"}, {"name": "IP Phone", "prefix": "PHN"},
        {"name": "Mobile Phone", "prefix": "MOB"}, {"name": "CCTV / NVR", "prefix": "CCT"},
        {"name": "Projector", "prefix": "PRJ"}, {"name": "Other", "prefix": "OTH"}
      ]'::jsonb || jsonb_build_array(ac),
      'departments', jsonb_build_array('Admin', 'Finance', 'HR', 'IT', 'Operations', 'Sales'),
      'accessories', jsonb_build_array('Charger', 'Mouse', 'Mouse pad', 'Bag', 'Keyboard'))

    when 'school' then jsonb_build_object(
      'categories', common || jsonb_build_array(
        jsonb_build_object('name', 'Projector', 'prefix', 'PRJ'),
        jsonb_build_object('name', 'Smart Board', 'prefix', 'SMB'),
        tablet,
        jsonb_build_object('name', 'Chromebook', 'prefix', 'CHB'),
        jsonb_build_object('name', 'Access Point', 'prefix', 'WAP'),
        jsonb_build_object('name', 'Lab Equipment', 'prefix', 'LAB', 'group', 'facilities'),
        ac) || other,
      'departments', jsonb_build_array('Admin', 'Primary', 'Secondary', 'Science Lab', 'Library', 'IT'),
      'accessories', jsonb_build_array('Charger', 'Case', 'Stylus', 'Headphones'))

    when 'clinic' then jsonb_build_object(
      'categories', common || jsonb_build_array(
        jsonb_build_object('name', 'Medical Device', 'prefix', 'MED', 'group', 'facilities',
          'service_days', 365,
          'fields', '[
            {"key": "last_calibrated", "label": "Last calibrated", "type": "date", "required": false},
            {"key": "calibration_due", "label": "Calibration due", "type": "date", "required": false}
          ]'::jsonb),
        tablet,
        jsonb_build_object('name', 'Label Printer', 'prefix', 'LBL'),
        jsonb_build_object('name', 'Scanner', 'prefix', 'SCN'),
        ac) || other,
      'departments', jsonb_build_array('Reception', 'Consultation', 'Pharmacy', 'Lab', 'Admin'),
      'accessories', jsonb_build_array('Charger', 'Case'))

    when 'retail' then jsonb_build_object(
      'categories', common || jsonb_build_array(
        pos,
        jsonb_build_object('name', 'Barcode Scanner', 'prefix', 'BCS'),
        receipt,
        jsonb_build_object('name', 'Cash Drawer', 'prefix', 'CSH'),
        tablet,
        jsonb_build_object('name', 'CCTV / NVR', 'prefix', 'CCT'),
        ac) || other,
      'departments', jsonb_build_array('Shop Floor', 'Stores', 'Office'),
      'accessories', jsonb_build_array('Charger', 'Cable'))

    when 'hospitality' then jsonb_build_object(
      'categories', common || jsonb_build_array(
        pos,
        jsonb_build_object('name', 'Kitchen Display', 'prefix', 'KDS'),
        receipt,
        tablet,
        jsonb_build_object('name', 'Refrigeration', 'prefix', 'FRG', 'group', 'facilities',
                           'service_days', 90),
        ac) || other,
      'departments', jsonb_build_array('Front of House', 'Kitchen', 'Rooms', 'Office'),
      'accessories', jsonb_build_array('Charger', 'Case'))

    when 'blank' then jsonb_build_object(
      'categories', other, 'departments', '[]'::jsonb, 'accessories', '[]'::jsonb)
  end;
end;
$$;

comment on function public._template(text) is
  'The starting lists of an industry template: office, school, clinic, retail, hospitality, blank.';

revoke all on function public._template(text) from public, anon, authenticated;

-- Adds a template's lists to one company. Internal: callers check who may do it.
create or replace function public._apply_template(p_org integer, p_key text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  t   jsonb := public._template(p_key);
  c   jsonb;
  n   text;
  cats int := 0; deps int := 0; accs int := 0;
begin
  if t is null then
    raise exception 'Pick one of the templates.' using errcode = '22023';
  end if;

  for c in select * from jsonb_array_elements(t -> 'categories') loop
    if not exists (select 1 from categories
                   where organization_id = p_org
                     and (lower(name) = lower(c ->> 'name') or tag_prefix = c ->> 'prefix')) then
      insert into categories (organization_id, name, tag_prefix, category_group,
                              service_interval_days, custom_fields)
      values (p_org, c ->> 'name', c ->> 'prefix', coalesce(c ->> 'group', 'it'),
              (c ->> 'service_days')::int, coalesce(c -> 'fields', '[]'::jsonb));
      cats := cats + 1;
    end if;
  end loop;

  for n in select * from jsonb_array_elements_text(t -> 'departments') loop
    if not exists (select 1 from departments where organization_id = p_org and lower(name) = lower(n)) then
      insert into departments (organization_id, name) values (p_org, n);
      deps := deps + 1;
    end if;
  end loop;

  for n in select * from jsonb_array_elements_text(t -> 'accessories') loop
    if not exists (select 1 from accessory_types where organization_id = p_org and lower(name) = lower(n)) then
      insert into accessory_types (organization_id, name) values (p_org, n);
      accs := accs + 1;
    end if;
  end loop;

  return jsonb_build_object('categories', cats, 'departments', deps, 'accessory_types', accs);
end;
$$;

revoke all on function public._apply_template(integer, text) from public, anon, authenticated;

-- The admin adds a template to their own company (the setup wizard's third step).
create or replace function public.apply_template(p_key text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public._require_admin();
  return public._apply_template(public.current_org_id(), p_key);
end;
$$;

comment on function public.apply_template(text) is
  'Admin: adds an industry template''s categories, departments and accessory types to the company. Only adds.';

revoke all on function public.apply_template(text) from public, anon, authenticated;
grant execute on function public.apply_template(text) to authenticated;

-- ---------------------------------------------------------------------------
-- create_organization takes a template (default office, the list it made before).
-- ---------------------------------------------------------------------------
drop function public.create_organization(text, text, text);

create function public.create_organization(
  p_name         text,
  p_short_name   text,
  p_company_code text,
  p_template     text default 'office'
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
  if public._template(p_template) is null then
    raise exception 'Pick one of the templates.' using errcode = '22023';
  end if;

  insert into public.organizations (name, short_name, company_code)
  values (btrim(p_name), btrim(p_short_name), code)
  returning id into org;

  perform public._apply_template(org, p_template);

  insert into public.org_counters (organization_id, kind)
  select org, k from unnest(array['change', 'fault', 'handover', 'service', 'stock']) k;

  return org;
end;
$$;

comment on function public.create_organization(text, text, text, text) is
  'Makes a company from an industry template (office by default). Database owner only.';

revoke all on function public.create_organization(text, text, text, text) from public, anon, authenticated;
