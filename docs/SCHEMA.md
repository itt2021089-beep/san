# Database schema

This file is the source of truth for the data model (Postgres on Supabase). When a migration
changes the schema, update this file in the same commit.

SAN starts from one migration, `supabase/migrations/20261128000000_baseline.sql`: the schema
where Phoenix Inventory's 19 migrations ended, tidied, without what Phoenix keeps only for its
history (see [Left out of the baseline](#left-out-of-the-baseline)). New changes are new
migration files after it:
- `20261128100000_organizations.sql`: the company settings (`organizations`),
  `get_branding()` and the public `branding` bucket (phase 1 step 3).
- `20261128200000_db_follows_settings.sql`: the database follows those settings (phase 1
  step 4): tags from the company code (locked after the first asset), `employees.nid` renamed
  `staff_id` and checked by the company's ID type, and `org_today()` in place of every Colombo
  date.

Notation used below:

- `PK` / `FK`: primary / foreign key.
- `audit cols`: `created_at timestamptz default now()`, `created_by uuid default auth.uid()`,
  `updated_at timestamptz` (kept current by a trigger).
- Display numbers (`CHG-0001` etc.) come from a column default that reads a sequence. This lets the
  importer insert the existing numbers from Excel and then move the sequence past them with
  `setval`.
- `org_today()`: today's date in the company's timezone (`organizations.timezone`). The database
  itself runs in UTC, whose date differs from the company's for part of each day, so
  `current_date` is never a column default and no function uses it.

## Code lists

Code lists are stored as `text` with a `CHECK` constraint, not as Postgres enums, so they are easy
to extend. The labels shown to users live in `src/lib/constants.ts`.

| List | Code → label |
|---|---|
| asset_status | `in_use` In Use · `spare` Spare · `under_repair` Under Repair · `faulty` Faulty · `lost_stolen` Lost / Stolen · `retired` Retired · `disposed` Disposed |
| condition | `new` New · `good` Good · `fair` Fair · `poor` Poor · `damaged` Damaged |
| change_type | `received_new` Received (New) · `issued` Issued · `returned` Returned · `reassigned` Reassigned · `location_changed` Location Changed · `sent_for_repair` Sent for Repair · `back_from_repair` Back from Repair · `upgraded` Upgraded · `part_replaced` Part Replaced · `os_reinstalled` OS Reinstalled · `retired` Retired · `disposed` Disposed · `department_changed` Department Changed · `status_changed` Status Changed · `accessories_changed` Accessories Changed |
| fault_status | `open` Open · `in_progress` In Progress · `with_vendor` With Vendor · `closed` Closed |
| fault_source | `admin` · `qr` |
| category_group | `it` IT · `facilities` Facilities |
| employee_status | `active` · `left` |
| user_role | `admin` · `viewer` |
| handover_purpose | `issue` · `return` · `transfer` |
| service_job_type | `cleaning` · `repair` · `service` · `inspection` · `installation` |
| vendor_kind | `supplier` · `service` · `both` |
| stock_movement_type | `received` · `issued` · `returned` · `adjusted` · `written_off` |
| photo_kind | `issue` · `return` · `damage` · `signed_form` · `invoice` · `asset` · `report` |

"Active asset" means `status not in ('retired','disposed')`.

`location_changed` stays a valid change type only for rows imported from an older workbook
(Phoenix had them). Nothing in SAN writes one; the import keeps their from / to as text.

## Tables

### departments
```
id          smallint identity PK
name        text not null unique          -- each company's own; supabase/seed.sql has examples
is_active   boolean not null default true
```

### employees
```
id             uuid PK default gen_random_uuid()
full_name      text not null
staff_id       text not null unique -- the company's ID type (organizations.staff_id_type);
                                    -- checked and tidied by trigger employees_staff_id_check:
                                    --   sri_lanka_nic: no "NIC" prefix, no spaces, uppercase;
                                    --     ^[0-9]{12}$ or ^[0-9]{9}[VX]$
                                    --   employee_number: trimmed; ^[A-Za-z0-9-]{1,20}$
                                    --   passport: trimmed, uppercase; ^[A-Z0-9]{6,9}$
                                    --   free_text: trimmed; 1–40 characters
                                    -- (was nid until phase 1 step 4)
department_id  smallint FK departments
designation    text
contact_no     text
status         text not null default 'active'  -- employee_status
joined_on      date
left_on        date                 -- check: status = 'left' requires left_on
notes          text
audit cols
```

### profiles (app users)
```
id           uuid PK FK auth.users(id) on delete cascade
full_name    text not null
role         text not null               -- user_role
employee_id  uuid FK employees
created_at   timestamptz default now()
```
SQL helpers (`security definer`, `stable`, `set search_path = public`):
- `is_admin()`: true if the current user's profile role is `admin`.
- `is_viewer_or_admin()`: true if the current user has any profile row.

`profiles` has no insert, update or delete policy. The admin creates and edits profiles in the
Supabase dashboard, so nothing can grant itself a role through the API.

> **Use `enable row level security`, never `force row level security`.**
> The helpers above are `security definer` and read `profiles` as the table's owner. `force`
> subjects the owner to the policies too, so both helpers return false for every user and the
> whole app locks out silently — no error, just an empty app. Verified against Postgres with a
> non-superuser owner; a superuser owner hides the problem, so it will not show up in every
> test setup. `enable` on its own is safe here, because neither `anon` nor `authenticated` owns
> any table. This applies to every table, not just `profiles`.

### categories
```
id                     smallint identity PK
name                   text not null unique
category_group         text not null default 'it'      -- category_group
tag_prefix             text not null unique             -- check ^[A-Z]{3}$
next_tag_number        int  not null default 1
min_spares             int  not null default 0
service_interval_days  int                              -- e.g. AC; null = no routine service
custom_fields          jsonb not null default '[]'
                       -- [{ "key": "btu", "label": "BTU", "type": "number"|"text"|"date"|"boolean"|"select",
                       --    "options": [...], "required": false }]
is_active              boolean not null default true
trigger: next_tag_number may only go up; tag_prefix is fixed once any asset uses the category.
```

### vendors
```
id              bigint identity PK
name            text not null unique
kind            text not null default 'both'   -- vendor_kind
contact_person  text
phone           text
email           text
notes           text
is_active       boolean not null default true
created_at      timestamptz default now()
```

### stock_items (consumables)
```
id             bigint identity PK
item_code      text not null unique default 'CON-' || lpad(nextval('stock_code_seq')::text, 3, '0')
name           text not null unique               -- "Optical mouse"
unit           text not null default 'pcs'
qty_on_hand    int  not null default 0             -- maintained ONLY by the stock_movements trigger
reorder_level  int  not null default 0
notes          text
is_active      boolean not null default true
```

### accessory_types
```
id             smallint identity PK
name           text not null unique   -- Charger, Mouse, Mouse pad, Bag, Keyboard
stock_item_id  bigint FK stock_items  -- if set: issuing deducts 1, returning adds 1
is_active      boolean not null default true
```

### assets
```
id                    uuid PK default gen_random_uuid()
asset_tag             text not null unique        -- check ^[A-Z]{2,5}-[A-Z]{3}-[0-9]{3,}$ (company code-prefix-number)
category_id           smallint FK categories not null
make                  text
model                 text
serial_number         text                        -- unique index on upper(serial_number) where not null
status                text not null default 'spare'   -- asset_status
condition             text not null default 'good'    -- condition
assigned_employee_id  uuid FK employees
department_id         smallint FK departments     -- null = Common
date_assigned         date
specification         text                        -- free text, e.g. "i5-7300U / 8GB / 256GB SSD"
custom_values         jsonb not null default '{}' -- values for the category's custom_fields
accessories_note      text                        -- e.g. "Lenovo 65W charger"
purchase_date         date
purchase_price        numeric(12,2)
supplier_id           bigint FK vendors
invoice_no            text
warranty_until        date
label_printed_at      timestamptz                 -- null = QR label not printed yet
notes                 text
audit cols + updated_by uuid
checks:
  status = 'spare'                     -> assigned_employee_id is null
  status in ('retired','disposed')     -> assigned_employee_id is null
guard trigger (before insert or update):
  raise if status, assigned_employee_id or department_id change
  unless current_setting('app.via_rpc', true) = 'on'.
  The movement RPCs set it with set_config('app.via_rpc', 'on', true), and put the previous
  value back before returning: the setting lasts for the whole transaction, not the function.
  Inserts are refused unless via an RPC (add_assets), so every asset starts with a Received row.
  asset_tag never changes, not even through an RPC.
```

Dashboard warning (not a constraint): an asset that is In Use but has no person
(`v_dashboard.in_use_without_holder`; only an import can make one).

`employees` also has a trigger: setting `status = 'left'` is refused while the person still holds
any asset, and the error lists the tags.

**Department follows the person** (trigger `employees_department_follow`): changing a person's
`department_id` moves every asset they hold to it, writing a `department_changed` row per asset.
An asset nobody holds keeps its own department (`change_asset_department`). A shared item's room
goes in its Notes: there is no location.

### asset_accessories (accessories currently with an asset)
```
asset_id           uuid FK assets
accessory_type_id  smallint FK accessory_types
PK (asset_id, accessory_type_id)
```

### handover_forms
```
id                bigint identity PK
form_no           text not null unique default 'HO-' || lpad(nextval('handover_no_seq')::text, 4, '0')
form_date         date not null default org_today()
purpose           text not null           -- handover_purpose
employee_id       uuid FK employees not null  -- receiver (issue/transfer) or returner (return)
from_employee_id  uuid FK employees           -- transfer only
return_condition  text                    -- 'good' | 'damaged' | 'items_missing' (return only)
data_backed_up    text                    -- 'yes' | 'not_needed' (return only)
remarks           text
signed_copy_path  text                    -- photo/scan of the signed paper copy
created_at, created_by
```

### change_log (append-only)
```
id                   bigint identity PK
change_no            text not null unique default 'CHG-' || lpad(nextval('change_no_seq')::text, 4, '0')
change_date          date not null default org_today()
asset_id             uuid FK assets not null
change_type          text not null                -- change_type
from_employee_id     uuid FK employees
to_employee_id       uuid FK employees
from_text            text                         -- free text: old part, vendor, old label, legacy value
to_text              text                         -- free text: new part, vendor, new label, legacy value
condition            text                         -- condition at that moment
accessories          text[] not null default '{}' -- accessory names handed over / returned
accessories_missing  text[] not null default '{}'
reason               text                         -- "Reason / Details"
handover_form_id     bigint FK handover_forms
created_at, created_by
```

### fault_log
```
id                       bigint identity PK
fault_no                 text not null unique default 'FLT-' || lpad(nextval('fault_no_seq')::text, 4, '0')
asset_id                 uuid FK assets not null
date_reported            date not null default org_today()
source                   text not null default 'admin'  -- fault_source
reported_by_employee_id  uuid FK employees
reported_by_name         text                 -- as typed on the public QR form
holder_employee_id       uuid FK employees    -- assets.assigned_employee_id when reported (auto)
description              text not null        -- "Fault / Issue"
status                   text not null default 'open'   -- fault_status
action_taken             text
vendor_id                bigint FK vendors
cost                     numeric(12,2) not null default 0
under_warranty           boolean not null default false
service_line_id          bigint FK service_lines -- set when fixed inside a service job (cost must be 0)
date_closed              date                 -- check: status = 'closed' requires date_closed
remarks                  text
audit cols
trigger: fills holder_employee_id on insert; a service_line_id forces cost to 0 and must be a
         line for the same asset; closing without a date_closed means today; sets updated_at
```

### service_jobs
```
id             bigint identity PK
job_no         text not null unique default 'SRV-' || lpad(nextval('service_no_seq')::text, 4, '0')
vendor_id      bigint FK vendors
job_type       text not null              -- service_job_type
service_date   date not null default org_today()
invoice_no     text
invoice_total  numeric(12,2)              -- as printed on the invoice; UI warns if lines don't add up
notes          text
created_at, created_by
```

### service_lines
```
id             bigint identity PK
job_id         bigint FK service_jobs not null on delete cascade
asset_id       uuid FK assets not null
work_done      text not null              -- "Cleaned", "Cleaned + gas refill", ...
cost           numeric(12,2) not null default 0
next_due_date  date                       -- trigger: if null, service_date + category.service_interval_days
notes          text
```

### stock_movements
```
id             bigint identity PK
stock_item_id  bigint FK stock_items not null
movement_date  date not null default org_today()
movement_type  text not null              -- stock_movement_type
qty_change     int  not null              -- check <> 0; received/returned > 0; issued/written_off < 0; adjusted either way
employee_id    uuid FK employees
department_id  smallint FK departments
change_log_id  bigint FK change_log       -- when caused by an accessory tick on issue/return
vendor_id      bigint FK vendors
unit_cost      numeric(12,2)
reference      text                       -- invoice no, "Opening balance from Excel", ...
notes          text
created_at, created_by
trigger: update stock_items.qty_on_hand; raise if it would go below 0 (refuse and say why; the
         whole action, an issue say, saves nothing)
append-only: no update or delete; a mistake gets a correcting 'adjusted' row
stock_items guard: qty_on_hand changes only through this trigger, and a new item starts at 0
```

### photos
```
id            bigint identity PK
entity_type   text not null    -- 'asset' | 'change_log' | 'fault' | 'handover_form' | 'service_job'
entity_id     text not null    -- id of that row, as text
kind          text not null    -- photo_kind
storage_path  text not null unique  -- check: in the entity's folder (assets/<id>/..., faults/<no>/...
                                   -- or reports/<file> for a fault); no empty, "." or ".." parts
created_at, created_by
index on (entity_type, entity_id)
grants: viewer reads, admin inserts; no update, no delete (like the logs)
```

### organizations (company settings, one row)
```
id                        smallint identity PK
name                      text not null          -- 1–100 chars, trimmed
short_name                text not null          -- 1–30 chars; QR labels, narrow screens
company_code              text not null          -- check ^[A-Z]{2,5}$; first part of asset tags
                                                 -- (step 4 uses it and locks it after the first asset)
logo_path                 text                   -- logo/<uuid>.png|jpg|webp in bucket `branding`;
                                                 -- null = SAN's own logo
main_colour               text not null default '#2563eb'   -- check ^#[0-9a-f]{6}$
currency_code             text not null default 'USD'       -- ISO 4217, check ^[A-Z]{3}$
timezone                  text not null default 'UTC'       -- IANA name, must be in pg_timezone_names
date_format               text not null default 'DD/MM/YYYY'
                          -- 'DD/MM/YYYY' | 'MM/DD/YYYY' | 'YYYY-MM-DD'
staff_id_type             text not null default 'free_text'
                          -- 'sri_lanka_nic' | 'employee_number' | 'passport' | 'free_text'
handover_title            text not null default 'IT Equipment Handover Form'   -- 1–100 chars
handover_company_line     text                   -- 1–150 chars; null = the name in capitals
handover_acknowledgement  text[] not null        -- 1–12 sentences, each 1–300 chars; default =
                                                 -- the five sentences of the handover form spec
created_at                timestamptz not null default now()
updated_at                timestamptz            -- set by the trigger on every update
unique index organizations_one_row on ((true)): exactly one row in phase 1 (phase 2 drops it).
trigger organizations_validate (security definer): a real timezone, no blank sentence, and a
  new logo_path must already be uploaded to `branding`; keeps created_at, sets updated_at.
trigger organizations_locks (security definer): refuses a new company_code once any asset
  exists (tags are printed on labels), and a new staff_id_type that an existing staff ID does
  not fit as stored ("Correct those IDs first").
audited (audit_log), like the other settings tables.
```
The migration inserts one neutral row ("My company", code `ORG`, USD, UTC); `seed.sql` sets the
example company's values. Settings → Company edits it. The database follows it (step 4) and so
do the screens (step 5: `useOrg()` signed in, `get_branding()` before sign-in).

### settings
```
key    text PK
value  jsonb not null
in the baseline:
  company_name             "My company"   -- unused since step 5 (organizations.name); drop later
  reminder_window_days     30
  report_rate_limit        3      -- max QR reports per asset per hour
  report_rate_limit_total  20     -- max QR reports per hour across all assets
-- The three numeric keys are edited in Settings > Reminders & limits and checked by a trigger:
-- whole numbers from 1 up to 365 / 1000 / 10000 respectively.
```

### audit_log (append-only, admin read only)
```
id          bigint identity PK
table_name  text not null
record_id   text not null
action      text not null      -- insert | update | delete
old_data    jsonb
new_data    jsonb
user_id     uuid default auth.uid()
at          timestamptz not null default now()
indexes: (table_name, record_id, at desc), (user_id, id desc), (table_name, id desc)
trigger on: employees, assets, asset_accessories, categories, accessory_types, vendors,
            fault_log, service_jobs, service_lines, stock_items, profiles, settings
```

## RPC functions

Every write function except the public ones:
- is `security definer` with `set search_path = public`
- calls `_require_admin()` (that is, `is_admin()`) first and raises `not allowed` otherwise
- runs as a single transaction
- sets `app.via_rpc` before touching asset movement columns, and restores it before returning

**Dates.** A function that falls back to today (a date left out means today) uses
`public.org_today()`, never `current_date` or its own `set timezone`. The trigger function
`fault_log_fill` (closing without a date means today) does too. `supabase/tests/dates.sql` and
`settings.sql` fail on any `current_date`, `set timezone`, `Asia/Colombo` or `PBS-` left in a
function.

**Execute grants.** New functions in `public` are not callable by `anon` by default: the baseline
switches off both the Supabase default grant to `anon` and the Postgres built-in grant to
`PUBLIC`. So every function says who may call it:
- `grant execute on function ... to authenticated;` for anything the app calls.
- The four public functions (`get_public_asset`, `submit_fault_report`, `ping`,
  `get_branding`) also need `grant execute on function ... to anon;`. Nothing else ever gets
  that grant.

The same goes for tables and sequences: the baseline switches off the Supabase default that
grants new ones to `anon`, and each table still revokes `anon` explicitly.

Optional trailing parameters added beyond the signatures below (all default to null):
`issue_assets` already lists its own; `return_assets(..., return_date)`,
`transfer_assets(..., transfer_date, reason)`, `retire_asset(..., date)`,
`dispose_asset(..., date)`. Dates default to today. Parameter names in SQL carry a `p_` prefix
(`p_employee_id`, `p_items`, ...), which is what the API calls use.

| Function | What it does |
|---|---|
| `next_asset_tag(category_id)` | Locks the category row and returns `<company code>-<prefix>-<NNN>` (at least 3 digits, code from `organizations`), then increments `next_tag_number`. |
| `org_today(at timestamptz default now())` | **Logged in** (and inside the definer functions). The date at `at` in the company's timezone. `org_timezone()` returns that timezone name. Both security definer; they read only `organizations.timezone`. |
| `company_code_locked()` | **Admin and viewers.** True once any asset exists, so Settings → Company shows the code as locked. |
| `normalise_staff_id(type, value)`, `staff_id_rule(type)` | Logged in. The tidied staff ID for an ID type (null if it doesn't fit), and the plain-words rule used in the error message. The message never contains the ID. |
| `add_assets(category_id, qty, fields jsonb, serials text[])` | Bulk-creates Spare assets with tags and writes a `received_new` change row for each. Returns the tags. |
| `issue_assets(employee_id, items jsonb, issue_date, reason, make_form bool)` | `items` is `[{asset_id, condition, accessory_type_ids[]}]`. Sets each asset to In Use with the person, department (from the employee) and `date_assigned`. Writes `issued` rows, sets `asset_accessories`, and takes 1 from stock for each ticked accessory that is linked to a stock item and newly handed over (one still with the asset from before is not counted twice). If any of those is at 0 the whole issue is refused with "<item> stock is 0. Untick <accessory>, or receive stock first." Each stock movement carries the `issued` row's `change_log_id`. Optionally creates the HO form. Returns the `form_no`. |
| `return_assets(items jsonb, return_condition, data_backed_up, remarks, make_form bool)` | `items` is `[{asset_id, condition, accessories_returned[], accessories_missing[], next_status, fault_description?}]`, where `next_status` is spare, under_repair or faulty. All items must have the same holder (or none); a form needs a holder. Clears the person and the department. Returned accessories linked to a stock item go back to stock and come off the asset; other returned ones (charger, bag) stay with it; missing ones come off. Writes `returned` rows and puts 1 back in stock for each returned stock-linked accessory (a missing one puts nothing back). A `fault_description` opens a fault (reporter and holder: the person returning it), and the row's `reason` gets `FLT-0001: <description>`. |
| `transfer_assets(from_employee_id, to_employee_id, asset_ids uuid[], make_form bool)` | Writes `reassigned` rows. The department follows the new employee. Accessories go with the asset. |
| `change_asset_department(asset_id, department_id, reason, date)` | For an asset **nobody holds** (one someone holds follows them, and is refused). Writes a `department_changed` row. |
| `change_asset_status(asset_id, status, reason, date)` | Corrects the status to In Use, Spare, Faulty, Under Repair or Lost / Stolen (Lost / Stolen has no other action). A reason is required. Retired and Disposed keep their own actions. While someone holds it, Spare, Faulty and Under Repair are refused (that is Return, which handles accessories and stock). **Lost / Stolen clears the holder** (nobody holds a lost item, so the person can still leave); the row's `from_employee_id` keeps who had it. Writes a `status_changed` row with the labels in `from_text` / `to_text`. |
| `set_asset_accessories(asset_id, accessory_type_ids smallint[])` | Corrects which accessories are with an active asset. **No stock moves** (a correction, not a hand-over; Stock → Adjust fixes a count). Writes an `accessories_changed` row only when something changed. |
| `send_for_repair(asset_id, fault_id, vendor_id, date, reason)` / `back_from_repair(asset_id, condition, next_status, date, reason)` | Send: Faulty or Spare → Under Repair (In Use, or anything someone still holds, is refused: return it first, as Faulty), writes `sent_for_repair` with the vendor name in `to_text`, and the fault (if given) goes With Vendor. Back: Under Repair → Spare (fixed: With Vendor faults close on that date) or Faulty (not fixed: they reopen), writes `back_from_repair` with the vendor in `from_text`. Coming back Spare clears any holder (and their department). |
| `retire_asset(asset_id, reason)` / `dispose_asset(asset_id, reason)` | A reason is required. Clears the person and writes the change row. Retire works from any active status; Dispose from anything but Disposed. |
| `record_service_job(header jsonb, lines jsonb)` | `header` is `{vendor_id, job_type, service_date, invoice_no, invoice_total, notes}`; `lines` is `[{asset_id, work_done, cost, next_due_date?, notes?, fault_id?}]`. Creates the job and its lines and fills `next_due_date`. A line's `fault_id` links that fault (which must be on the same asset) to the line, closes it on the job date and sets its cost to 0 (rule 7). Retired and Disposed assets are refused. Returns `job_no`. |
| `get_public_asset(tag)` | **Public (anon and logged in).** Returns only `asset_tag, category, make, model` for an active asset, or no row (retired, disposed and unknown tags look the same). The tag is trimmed and upper-cased. |
| `submit_fault_report(tag, reporter_name, description, photo_path)` | **Public (anon only):** a viewer writes nothing, so logged-in users are refused. Tidies the text (control characters out; a description keeps its line breaks) and checks it: name 1–80, description 5–1000. Refuses an unknown or retired tag. Rate limits, checked under one lock so two phones cannot slip past together: `report_rate_limit` QR reports per asset per hour, and `report_rate_limit_total` across all assets. An optional `photo_path` must be `reports/<uuid>.jpg`, must exist in the bucket, and must not belong to another fault; it is then recorded in `photos` (kind `report`). Inserts a fault with `source = 'qr'`; `holder_employee_id` is filled from the asset. Returns `fault_no`. Every refusal is a short plain sentence with no data in it; a bad input is SQLSTATE `22023` (HTTP 400) and a rate-limit refusal is `PT429` (HTTP 429). |
| `import_workbook(payload jsonb)` | **Admin.** Brings the Excel workbook in, in one transaction. Takes names, not ids: `categories`, `employees` (`full_name, staff_id, department`), `assets` (holder by `staff_id`) (with an `accessories` list of names), `change_log` (`to_staff_id`), `faults` (`reported_by_staff_id`, FLT number, tag, reporter by staff ID or typed name, vendor name, status, cost) and `stock` (name, reorder level, quantity received and issued). Safe to re-run: everything is matched on its natural key (tag, staff ID, change number, fault number, name), so a second run updates rather than duplicates; a vendor set in the app survives a row that leaves it blank, and each consumable's opening balance (a `received` and an `issued` movement, reference "Opening balance from Excel") is written once only. Keeps the workbook's CHG and FLT numbers and dates, writes no change rows of its own, and afterwards moves each category's `next_tag_number` and the CHG and FLT sequences past the numbers used. Returns the counts: `categories`, `employees`, `assets`, `accessories`, `changes`, `faults` and `stock_items` (opening balances written by this run). The browser parses the file (`src/features/import-export/`); nothing is uploaded. |
| `ping()` | **Public (anon and logged in).** Returns 1. For a keep-alive job. |
| `get_branding()` | **Public (anon and logged in).** Takes nothing; returns only `name, short_name, logo_path, main_colour` of the company, for the sign-in and QR report pages before anyone signs in. The app turns `logo_path` into a URL with `storage.from('branding').getPublicUrl()`. |

Internal helpers, callable only from the functions above (no grants): `_require_admin`,
`_allow_asset_moves` / `_restore_asset_moves`, `_accessory_names`, `_smallint_array`,
`_status_label`, `_department_name`, `_clean_tag`, `_int_setting`, `_accessory_stock_out` /
`_accessory_stock_back`, `_end_of_life`.

## Views (all `with (security_invoker = true)`)

| View | Columns / purpose |
|---|---|
| `v_category_summary` | Per category: active total, in_use, spare, under_repair, faulty, lost_stolen, min_spares, `below_min` |
| `v_department_summary` | Active assets per department (null → "Common") × category |
| `v_employee_holdings` | Per employee: each asset held plus its accessories. Used by the People page and the leaver clearance sheet. |
| `v_stock_levels` | Stock items with `qty_on_hand`, `reorder_level`, `needs_reorder` (active, reorder level above 0, at or below it) |
| `v_due_soon` | Per active asset: `kind` (`warranty` or `service`), `due_date`, `days_left`, `overdue`. A **warranty** is listed while it still runs and ends within `reminder_window_days` (one that has ended is not a reminder). A **service** is listed when its next due date is within the window or past; the newest service line per asset decides it. |
| `v_open_faults` | Faults not closed, with asset, holder, vendor and age in days |
| `v_dashboard` | One row: `active_total`, `in_use`, `spare_total`, `faulty_or_repair`, `lost_stolen`, `in_use_without_holder`, `categories_below_min`, `open_faults`, `open_qr_faults`, `stock_to_reorder`, `due_soon`, `overdue`. Returns no row at all to a user with no profile. |

## Access matrix (RLS)

| Object | admin | viewer | anon (logged out) |
|---|---|---|---|
| select on all tables and views (except `audit_log`) | ✅ | ✅ | ❌ |
| select on `audit_log` | ✅ | ❌ (it holds before/after copies of rows, staff IDs included; policy `audit_log_admin_read`) | ❌ |
| insert / update on lookups, employees, assets (non-movement columns), faults, service, stock | ✅ (assets: update only; new assets come from `add_assets`) | ❌ | ❌ |
| asset movement columns | only through the RPCs | ❌ | ❌ |
| update on `organizations` (the settings columns only) | ✅ | ❌ | ❌ |
| insert / delete on `organizations` | ❌ (the migration makes the row; it is never removed) | ❌ | ❌ |
| delete | only unused lookup rows (vendor, accessory type) | ❌ | ❌ |
| change_log, audit_log, handover_forms, asset_accessories | insert through the RPCs (audit_log: through its trigger); change_log, audit_log and handover_forms are never updated or deleted | ❌ | ❌ |
| execute write RPCs | ✅ | ❌ (raises `not allowed`) | ❌ |
| execute `get_public_asset`, `ping`, `get_branding` | ✅ | ✅ | ✅ |
| execute `org_today`, `org_timezone`, `company_code_locked`, `normalise_staff_id`, `staff_id_rule` | ✅ | ✅ | ❌ |
| execute `submit_fault_report` | ❌ | ❌ | ✅ (rate-limited) |

## Storage

Bucket `photos`: private, 5 MB per file, `image/*` only. Created by the baseline migration.
Nobody updates (overwrites) or deletes a file: there is no policy for either. Upload with a new
name each time. A logged-out phone may only add `reports/<uuid>.jpg` (policy
`photos_bucket_anon_report`); it cannot read or list anything, not even its own upload. Those
uploads are capped per hour at `report_rate_limit_total` (the QR report limit, 20) by
`private.report_upload_allowed()`. It sits in schema `private`, which the API does not publish,
so it is not an endpoint: anon may execute it only for the policy.

| Path | admin | viewer | anon |
|---|---|---|---|
| `assets/<asset_id>/...` | read/write | read | ❌ |
| `changes/<change_no>/...` | read/write | read | ❌ |
| `faults/<fault_no>/...` | read/write | read | ❌ |
| `handover/<form_no>/...` | read/write | read | ❌ |
| `service/<job_no>/...` | read/write | read | ❌ |
| `reports/<random-uuid>.jpg` | read | read | insert only (no read, no list) |

Bucket `branding`: **public**, 512 KB per file, `image/png`, `image/jpeg` and `image/webp` only
(no SVG: it can carry script). Public because the logo shows before sign-in; a logo is not
private. Created by `20261128100000_organizations.sql`. Only the admin uploads, and only
`logo/<uuid>.png|jpg|webp` (policy `branding_bucket_admin_insert`); the browser shrinks the
picture to 512 px first. No select, update or delete policy: anyone can fetch a file by its
public URL, nobody can list the bucket through the API, and an old logo simply stops being used.

## Starting data

### In the baseline (every company)

- **categories, IT group:**

  | Name | Prefix | Name | Prefix |
  |---|---|---|---|
  | Laptop | LAP | Switch | SWT |
  | Desktop | DSK | Firewall | FWL |
  | Monitor | MON | Access Point | WAP |
  | Headset | HST | Server / NAS | SRV |
  | Webcam | CAM | UPS | UPS |
  | Docking Station | DOC | IP Phone | PHN |
  | Printer | PRN | Mobile Phone | MOB |
  | Scanner | SCN | CCTV / NVR | CCT |
  | Router | RTR | Projector | PRJ |
  | External Drive | HDD | Other | OTH |

- **categories, Facilities group:** Air Conditioner (ACU), `service_interval_days` 90 (a starting
  point to change), custom fields `btu` (number), `inverter` (boolean), `gas_type` (text).
- **Not categories:** Mouse and Keyboard. They are accessories (CLAUDE.md, domain rule 1).
- **accessory_types:** Charger, Mouse, Mouse pad, Bag, Keyboard (none linked to stock yet).
- **settings:** the keys listed under the settings table above.

### In `supabase/seed.sql` (local development only)

A fictional example company, loaded by `npx supabase db reset`: the company name "Bluegate
Example Ltd" (and its `organizations` row: short name Bluegate, code `BGE`, LKR, Asia/Colombo,
DD/MM/YYYY, Sri Lankan NIC, company line "BLUEGATE EXAMPLE LTD", no logo), departments Admin, Finance, Operations, Sales and IT, and a stock item "Optical
mouse" (reorder level 10) linked to the Mouse accessory. Nothing in it is real, and the SQL test
suites do not depend on it: each makes its own departments and stock items.

## Left out of the baseline

Phoenix keeps these only for its history; SAN never had them:

- the `locations` table, and the location / desk columns `assets.location_id`,
  `employees.default_location_id`, `stock_items.location_id` and the Change Log's
  `from_location_id` / `to_location_id` (department is enough; a room goes in Notes);
- the actions `move_asset` (replaced by `change_asset_department`) and `swap_asset`;
- the views `v_asset_costs` and `v_spend_monthly`, the repair-vs-replace settings
  (`repair_replace_pct`, `repeat_fault_count`, `repeat_fault_months`), the categories'
  `typical_replacement_cost`, and `v_dashboard.flagged_assets`;
- the fault "finding" columns `cause`, `responsible_employee_id` and `finding_notes`.

The asset page still shows an asset's repair spend so far, from `fault_log` and `service_lines`.
