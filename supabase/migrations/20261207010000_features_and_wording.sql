-- Phase 4 step 1: features on or off, and the company's own wording (docs/BUILD_PLAN.md, phase 4).
--
-- Only the settings are STORED here. The rules that follow the switches (public functions,
-- stock moves, refused writes) come in the next migration.

-- 1. Six switches, all on, so every existing company keeps what it has.
alter table public.organizations
  add column feature_faults      boolean not null default true,
  add column feature_qr_reports  boolean not null default true,
  add column feature_service     boolean not null default true,
  add column feature_stock       boolean not null default true,
  add column feature_handover    boolean not null default true,
  add column feature_photos      boolean not null default true,
  -- QR reports become faults: they can't be on while faults are off.
  add constraint organizations_qr_needs_faults check (feature_faults or not feature_qr_reports);

-- 2. Wording. The clearance defaults are the sheet as printed before phase 4.
-- Only renamed labels are stored; the rest stay SAN's (src/lib/constants.ts).
alter table public.organizations
  add column labels jsonb not null default '{}'::jsonb
    check (jsonb_typeof(labels) = 'object'),
  add column department_word text not null default 'Department'
    check (department_word = btrim(department_word) and length(department_word) between 1 and 30),
  add column department_word_plural text not null default 'Departments'
    check (department_word_plural = btrim(department_word_plural)
           and length(department_word_plural) between 1 and 30),
  add column clearance_title text not null default 'IT Clearance: leaving the company'
    check (clearance_title = btrim(clearance_title) and length(clearance_title) between 1 and 100),
  add column clearance_acknowledgement text[] not null default array[
    'Tick Returned for each item and its accessories as they come back. Anything not returned is Missing and is written below.'
  ] check (cardinality(clearance_acknowledgement) between 1 and 12),
  add column label_line text not null default 'Scan to report a problem'
    check (label_line = btrim(label_line) and length(label_line) between 1 and 40),
  add column report_thanks text not null default 'Thank you. IT has been told.'
    check (report_thanks = btrim(report_thanks) and length(report_thanks) between 1 and 200);

-- SAN's own labels, the same as src/lib/constants.ts. Used to check that two codes in a list
-- don't end up with the same word, and by the label functions in the next migration.
create or replace function public._default_labels()
returns jsonb
language sql
immutable
as $$
  select jsonb_build_object(
    'status', jsonb_build_object(
      'in_use', 'In Use', 'spare', 'Spare', 'under_repair', 'Under Repair', 'faulty', 'Faulty',
      'lost_stolen', 'Lost / Stolen', 'retired', 'Retired', 'disposed', 'Disposed'),
    'condition', jsonb_build_object(
      'new', 'New', 'good', 'Good', 'fair', 'Fair', 'poor', 'Poor', 'damaged', 'Damaged'),
    'fault_status', jsonb_build_object(
      'open', 'Open', 'in_progress', 'In Progress', 'with_vendor', 'With Vendor',
      'closed', 'Closed'))
$$;

-- Checks the shape of organizations.labels. Raises with a message for the admin.
create or replace function public._check_labels(p jsonb)
returns void
language plpgsql
immutable
as $$
declare
  d jsonb := public._default_labels();
  list text;
  code text;
  word jsonb;
begin
  for list in select jsonb_object_keys(p) loop
    if not d ? list then
      raise exception 'Unknown list of labels: %', list using errcode = '22023';
    end if;
    if jsonb_typeof(p -> list) <> 'object' then
      raise exception 'The % labels must be a list of words.', list using errcode = '22023';
    end if;
    for code, word in select * from jsonb_each(p -> list) loop
      if not (d -> list) ? code then
        raise exception 'Unknown % code: %', list, code using errcode = '22023';
      end if;
      if jsonb_typeof(word) <> 'string' or (word #>> '{}') <> btrim(word #>> '{}')
         or length(word #>> '{}') not between 1 and 30 then
        raise exception 'Each label needs 1 to 30 characters, with no spaces at either end.'
          using errcode = '22023';
      end if;
    end loop;
    -- Two codes in one list can't show the same word (case ignored), or nobody could tell them
    -- apart and Excel import couldn't read them back.
    if exists (
      select 1
      from jsonb_each_text((d -> list) || (p -> list)) e
      group by lower(e.value)
      having count(*) > 1
    ) then
      raise exception 'Two % labels are the same word. Each needs its own.',
        replace(list, '_', ' ') using errcode = '22023';
    end if;
  end loop;
end;
$$;

create or replace function public.organizations_validate()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from pg_timezone_names where name = new.timezone) then
    raise exception 'That is not a known timezone.' using errcode = '22023';
  end if;

  if exists (select 1 from unnest(new.handover_acknowledgement) s
             where s is null or length(btrim(s)) = 0 or length(s) > 300) then
    raise exception 'Each handover sentence must have some words, and at most 300 characters.'
      using errcode = '22023';
  end if;

  if exists (select 1 from unnest(new.clearance_acknowledgement) s
             where s is null or length(btrim(s)) = 0 or length(s) > 300) then
    raise exception 'Each clearance sentence must have some words, and at most 300 characters.'
      using errcode = '22023';
  end if;

  perform public._check_labels(new.labels);

  -- A badly shaped path is left for organizations_logo_path_check to refuse.
  if new.logo_path ~ '^[0-9]+/logo/[0-9a-f-]{36}\.(png|jpg|webp)$'
     and new.logo_path is distinct from (case when tg_op = 'UPDATE' then old.logo_path end) then
    if new.logo_path not like new.id || '/logo/%'
       or not exists (select 1 from storage.objects
                      where bucket_id = 'branding' and name = new.logo_path) then
      raise exception 'Upload the logo first.' using errcode = '22023';
    end if;
  end if;

  if tg_op = 'UPDATE' then
    new.created_at := old.created_at;
    new.updated_at := now();
  end if;
  return new;
end;
$$;

-- Only the admin changes them, through the same own-row policy as the other settings.
grant update (feature_faults, feature_qr_reports, feature_service, feature_stock,
              feature_handover, feature_photos, labels, department_word, department_word_plural,
              clearance_title, clearance_acknowledgement, label_line, report_thanks)
  on table public.organizations to authenticated;
