-- Phase 4 step 2: the rules that follow the feature switches, enforced in SQL whatever a screen
-- shows (docs/BUILD_PLAN.md, phase 4 decision 3). Off means hidden: nothing here deletes or
-- changes a row; it only refuses NEW rows in a part that's turned off.

-- Is a feature on for a company? Unknown names are a bug, so they raise.
create or replace function public._feature_on(p_org integer, p_feature text)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  o  public.organizations;
begin
  select * into o from public.organizations where id = p_org;
  return case p_feature
    when 'faults'     then o.feature_faults
    when 'qr_reports' then o.feature_qr_reports
    when 'service'    then o.feature_service
    when 'stock'      then o.feature_stock
    when 'handover'   then o.feature_handover
    when 'photos'     then o.feature_photos
  end;
end;
$$;

revoke all on function public._feature_on(integer, text) from public, anon, authenticated;

-- One guard for every table that belongs to a feature: a new row in a part that's off is refused,
-- so an old open tab (or a direct API call) can't write to something the company turned off.
-- TG_ARGV[0] is the feature, TG_ARGV[1] its name on screen.
create or replace function public.feature_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if public._feature_on(new.organization_id, tg_argv[0]) is not true then
    raise exception 'Turn on % in Settings → Features first.', tg_argv[1]
      using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function public.feature_guard() from public, anon, authenticated;

create trigger fault_log_feature_guard before insert on public.fault_log
  for each row execute function public.feature_guard('faults', 'Faults');
create trigger service_jobs_feature_guard before insert on public.service_jobs
  for each row execute function public.feature_guard('service', 'Service jobs');
create trigger stock_movements_feature_guard before insert on public.stock_movements
  for each row execute function public.feature_guard('stock', 'Stock');
create trigger handover_forms_feature_guard before insert on public.handover_forms
  for each row execute function public.feature_guard('handover', 'Handover forms');
create trigger photos_feature_guard before insert on public.photos
  for each row execute function public.feature_guard('photos', 'Photos');

-- Stock off: ticking a stock-linked accessory at issue or return moves no stock. The accessory
-- itself is still recorded on the asset; the link on the accessory type is kept for later.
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
  if not public._feature_on(org, 'stock') then return; end if;
  select stock_item_id into stock_id from public.accessory_types
  where id = p_accessory_type_id and organization_id = org;
  if stock_id is null then return; end if;
  insert into public.stock_movements (
    organization_id, stock_item_id, movement_date, movement_type, qty_change, employee_id,
    change_log_id, reference)
  values (org, stock_id, p_date, 'returned', 1, p_employee_id, p_change_log_id, p_reference);
end;
$$;

-- The company's own word for a status, for the text SQL writes into new Change Log rows
-- ("Status Changed: In store → Issued"). Old rows keep the words they were written with.
create or replace function public._status_label(p_status text)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select o.labels #>> array['status', p_status] from public.organizations o
     where o.id = public.current_org_id()),
    public._default_labels() #>> array['status', p_status],
    p_status)
$$;

-- The public page learns whether it may take a report or a photo, and the company's thank-you
-- line. Still nothing about people.
drop function public.get_public_asset(text);
create function public.get_public_asset(p_tag text)
returns table (asset_tag text, category text, make text, model text,
               company_name text, company_short_name text, logo_path text, main_colour text,
               qr_reports boolean, photos boolean, report_thanks text)
language sql
stable
security definer
set search_path = public
as $$
  select a.asset_tag, c.name, a.make, a.model, o.name, o.short_name, o.logo_path, o.main_colour,
         o.feature_qr_reports, o.feature_photos, o.report_thanks
  from public.assets a
  join public.categories c on c.id = a.category_id and c.organization_id = a.organization_id
  join public.organizations o on o.id = a.organization_id
  where a.asset_tag = public._clean_tag(p_tag)
    and a.status not in ('retired', 'disposed')
$$;

revoke all on function public.get_public_asset(text) from public;
grant execute on function public.get_public_asset(text) to anon, authenticated;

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

  -- QR reports off: the page says so, and a report sent anyway (an old tab) is refused.
  if not v_org.feature_qr_reports then
    raise exception 'Problems with this item are reported to IT directly.' using errcode = '22023';
  end if;
  -- Photos off: the report still goes in, without its photo.
  if not v_org.feature_photos then
    photo := null;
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
