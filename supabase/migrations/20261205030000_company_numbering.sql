-- Phase 2 step 5: numbering per company (docs/BUILD_PLAN.md, phase 2 decision 6).
--
-- The five sequences behind CHG-0001, FLT-0001, HO-0001, SRV-0001 and CON-001 counted across the
-- whole database. They are replaced by one small table, org_counters, holding each company's
-- next number per kind, and one trigger, _take_number, that takes the next number while
-- locking that one counter row. So:
--   - each company starts at 0001, and two companies never wait on each other;
--   - as before, a number is never reused (a rolled-back insert gives its number back, which
--     a sequence did not, but no row ever had it);
--   - a row inserted WITH a number (the Excel import keeps the workbook's numbers) moves the
--     counter past it, which is what the import's setval calls used to do.
-- The existing company's counters start after its highest number and after where its sequence
-- had got to, so nothing is renumbered and no number is handed out twice.
--
-- The number columns keep a default of '' (so the API still treats them as optional); the
-- trigger fills an empty or missing number in.
-- Tag numbers were already per category, so they are per company already.

create table public.org_counters (
  organization_id  integer not null references public.organizations (id),
  kind             text    not null check (kind in ('change', 'fault', 'handover', 'service', 'stock')),
  next_no          integer not null default 1 check (next_no >= 1),
  primary key (organization_id, kind)
);

comment on table public.org_counters is
  'Next display number per company and kind (CHG, FLT, HO, SRV, CON). Written only by _take_number.';

revoke all on table public.org_counters from anon, authenticated;
grant select on table public.org_counters to authenticated;
alter table public.org_counters enable row level security;
create policy org_counters_read on public.org_counters for select to authenticated
  using (organization_id = public.current_org_id() and public.is_viewer_or_admin());

-- tg_argv: kind, prefix, digits, column. security definer: it writes org_counters, which no
-- API role can. It runs before RLS checks the row, so a row aimed at another company bumps
-- that company's counter only until RLS refuses it and the whole statement rolls back.
create or replace function public._take_number()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_kind   text    := tg_argv[0];
  v_prefix text    := tg_argv[1];
  v_digits integer := tg_argv[2]::integer;
  v_col    text    := tg_argv[3];
  given    text    := nullif(btrim(to_jsonb(new) ->> v_col), '');
  n        integer;
begin
  if new.organization_id is null then
    raise exception 'organization_id is required' using errcode = '23502';
  end if;

  if given is null then
    insert into public.org_counters as c (organization_id, kind, next_no)
    values (new.organization_id, v_kind, 2)
    on conflict (organization_id, kind) do update set next_no = c.next_no + 1
    returning c.next_no - 1 into n;
    new := jsonb_populate_record(new, jsonb_build_object(v_col,
             v_prefix || '-' || case when length(n::text) >= v_digits then n::text
                                     else lpad(n::text, v_digits, '0') end));
  else
    -- A number given by the caller (the import): the counter moves past it.
    n := substring(upper(given) from '^' || v_prefix || '-0*([0-9]{1,9})$')::integer;
    if n is not null then
      insert into public.org_counters as c (organization_id, kind, next_no)
      values (new.organization_id, v_kind, n + 1)
      on conflict (organization_id, kind) do update set next_no = greatest(c.next_no, n + 1);
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public._take_number() from public, anon, authenticated;

-- Start each counter of the existing company after both its highest number and its sequence.
-- A sequence's next value is last_value + 1 once it has been called, else last_value.
insert into public.org_counters (organization_id, kind, next_no)
select o.id, k.kind, greatest(k.seq_next, k.max_used + 1, 1)
from public.organizations o
cross join lateral (
  select 'change' as kind,
         (select case when is_called then last_value + 1 else last_value end from public.change_no_seq) as seq_next,
         coalesce((select max(substring(change_no from '^CHG-0*([0-9]{1,9})$')::integer)
                   from public.change_log where organization_id = o.id), 0) as max_used
  union all
  select 'fault',
         (select case when is_called then last_value + 1 else last_value end from public.fault_no_seq),
         coalesce((select max(substring(fault_no from '^FLT-0*([0-9]{1,9})$')::integer)
                   from public.fault_log where organization_id = o.id), 0)
  union all
  select 'handover',
         (select case when is_called then last_value + 1 else last_value end from public.handover_no_seq),
         coalesce((select max(substring(form_no from '^HO-0*([0-9]{1,9})$')::integer)
                   from public.handover_forms where organization_id = o.id), 0)
  union all
  select 'service',
         (select case when is_called then last_value + 1 else last_value end from public.service_no_seq),
         coalesce((select max(substring(job_no from '^SRV-0*([0-9]{1,9})$')::integer)
                   from public.service_jobs where organization_id = o.id), 0)
  union all
  select 'stock',
         (select case when is_called then last_value + 1 else last_value end from public.stock_code_seq),
         coalesce((select max(substring(item_code from '^CON-0*([0-9]{1,9})$')::integer)
                   from public.stock_items where organization_id = o.id), 0)
) k;

-- The defaults stop reading the sequences, the trigger takes over, the sequences go.
alter table public.change_log     alter column change_no set default '';
alter table public.fault_log      alter column fault_no  set default '';
alter table public.handover_forms alter column form_no   set default '';
alter table public.service_jobs   alter column job_no    set default '';
alter table public.stock_items    alter column item_code set default '';

create trigger change_log_number before insert on public.change_log
  for each row execute function public._take_number('change', 'CHG', '4', 'change_no');
create trigger fault_log_number before insert on public.fault_log
  for each row execute function public._take_number('fault', 'FLT', '4', 'fault_no');
create trigger handover_forms_number before insert on public.handover_forms
  for each row execute function public._take_number('handover', 'HO', '4', 'form_no');
create trigger service_jobs_number before insert on public.service_jobs
  for each row execute function public._take_number('service', 'SRV', '4', 'job_no');
create trigger stock_items_number before insert on public.stock_items
  for each row execute function public._take_number('stock', 'CON', '3', 'item_code');

drop sequence public.change_no_seq, public.fault_no_seq, public.handover_no_seq,
              public.service_no_seq, public.stock_code_seq;
