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
- `20261205000000_companies.sql` … `20261205050000_company_storage.sql` (phase 2): many
  companies in one database. See [Companies](#companies-phase-2): `organization_id` on every
  table, RLS per company, numbering per company (`org_counters`), `settings` folded into
  `organizations`, and files under the company's folder.
- `20261205060000_setup_and_import.sql` (phase 3): `organizations.setup_completed_at` (the setup
  wizard), `assets.old_tag` and `import_mappings` (the column-matching import).
- `20261205070000_industry_templates.sql` (phase 3): industry templates (`apply_template`), and
  `create_organization` takes one.
- `20261205080000_import_any_layout.sql` (phase 3): `import_workbook` takes any layout's
  payload (new tags with the old one kept, departments, purchase details, Received rows).
- `20261207030000_wider_ids.sql` (phase 5): categories, departments and accessory types (and
  every column pointing at them) have `integer` ids, not `smallint`.
- `20261207040000_demo_sandboxes.sql` (phase 5): `private.instance_settings`, sandbox companies
  (`organizations.is_sandbox`, `expires_at`), `start_demo`, `set_demo_role` and
  `_load_example_data`. See [The public demo](#the-public-demo-phase-5).
- `20261207050000_demo_cleanup.sql` (phase 5): `purge_demo_sandboxes()`, run hourly by pg_cron,
  and `private.set_demo(on)`, which switches the demo and its schedule together.

Notation used below:

- `PK` / `FK`: primary / foreign key.
- `audit cols`: `created_at timestamptz default now()`, `created_by uuid default auth.uid()`,
  `updated_at timestamptz` (kept current by a trigger).
- `org`: `organization_id integer not null default _default_org_id()`, a two-column FK to
  `organizations` (see [Companies](#companies-phase-2)). Every table below has it except
  `organizations` itself.
- Display numbers (`CHG-0001` etc.) are filled in by trigger `_take_number` from the company's
  row in `org_counters`, so each company counts from 0001. A row inserted with a number (the
  Excel import keeps the workbook's numbers) moves the counter past it.
- `org_today()`: today's date in the caller's company's timezone (`organizations.timezone`). The database
  itself runs in UTC, whose date differs from the company's for part of each day, so
  `current_date` is never a column default and no function uses it.

## Companies (phase 2)

One database holds any number of companies, each walled off from the others.

- **Which company.** `profiles.organization_id` says which company a user belongs to, and
  `current_org_id()` (security definer, stable) returns it for the signed-in user (null for
  anyone else). A user belongs to one company; there is no super-admin.
- **Every row has a company.** Every company table has `organization_id` (shown as `org`
  below). It defaults to `_default_org_id()`: the caller's company, or, with no session (the
  migrations, `seed.sql`, a QR report), the only company if there is exactly one. Nobody types
  it, and trigger `<table>_organization_fixed` refuses to change it.
- **Links can't cross companies.** Every foreign key between company tables is a two-column key
  `(organization_id, x_id) -> (organization_id, id)`, so the database itself refuses A's laptop
  in B's category or issued to B's person, even from a security definer function.
- **RLS.** Every policy on a company table starts with `organization_id = current_org_id()`
  (on `organizations`: `id = current_org_id()`), then the phase 1 rule (`is_admin()` /
  `is_viewer_or_admin()`). Security definer functions bypass RLS, so each one filters by
  `current_org_id()` itself and refuses another company's ids as "Unknown …".
- **Unique per company:** department, category, tag prefix, vendor, stock item name and code,
  accessory type, staff ID, serial number (ignoring case) and the CHG / FLT / HO / SRV numbers.
  Two companies can both have "Sales", `LAP` and `FLT-0001`. **Unique across the database:**
  the company code (so asset tags stay unique, and a QR label finds one asset) and photo paths.
- **Numbering:** `org_counters`, below.
- **A new company** is made by `create_organization(name, short_name, company_code, template)`, run in
  the SQL editor by whoever runs the database (no API grant). Its first admin is then added by
  hand, like any user, with `profiles.organization_id` set to the new id.
- `supabase/tests/tenancy.sql` proves the wall: two companies, every table and view, every
  action, storage and the QR page.

## The public demo (phase 5)

The demo is the same code as every copy, switched on in two places, both off by default: the
database (`private.instance_settings.demo_enabled`, set in the SQL editor) and the build
(`VITE_DEMO=true`). Either alone does nothing. Putting it online: [DEMO.md](DEMO.md).

```
private.instance_settings   -- one row (id = true); schema private, not reachable through the API
demo_enabled        boolean not null default false
demo_hourly_limit   integer not null default 60    -- new sandboxes an hour, across the database
demo_max_sandboxes  integer not null default 300   -- sandboxes at once
demo_hours          integer not null default 24    -- how long a sandbox lives
```

- **A sandbox** is a company with `is_sandbox` and `expires_at`, made by `start_demo` for an
  anonymous visitor (Supabase anonymous sign-in, `auth.users.is_anonymous`), who becomes its
  admin. It is walled off like any company (`supabase/tests/demo.sql`, `tenancy.sql`).
- **Locked in a sandbox:** photos (`feature_photos` stays false) and the logo, and the storage
  policies refuse uploads (`_in_sandbox()`), so the free storage can't fill up.
- **Example data:** `_load_example_data()` fills the caller's empty company with the made-up
  example (15 people, 40 assets and their Change Log) through the same functions as the app.
  `supabase/demo.sql` and `start_demo('filled')` both use it. No API grant.
- **Switching it on or off:** `select private.set_demo(true);` in the SQL editor sets
  `demo_enabled`, creates the `pg_cron` extension if needed and schedules job `san-purge-demo`
  (minute 7 of every hour); `private.set_demo(false)` turns it off and removes the job.
- **Cleanup, the one place SAN deletes data.** `purge_demo_sandboxes()` removes every company
  with `is_sandbox` and `expires_at` in the past: its rows in every table, its visitors'
  anonymous accounts (`auth.users`, which takes their profiles), and anonymous accounts that
  never made a sandbox and are older than `demo_hours`. Fenced: it refuses while the demo is
  off, nobody can call it through the API, and the app can't set `is_sandbox` or
  `expires_at`. While it runs (`san.purging`), `stock_movements_append_only` and
  `write_audit_log` let deletes through, and only for rows of an expired (or just removed)
  sandbox (`private.purging(org)`). `demo.sql` checks it names every table in `public`.

### org_counters
```
organization_id  integer FK organizations
kind             text  -- 'change' | 'fault' | 'handover' | 'service' | 'stock'
next_no          integer not null default 1
PK (organization_id, kind)
grants: logged-in users read their own company's rows; written only by the trigger _take_number,
        which locks the one counter row (two companies never wait on each other)
```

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
id          integer identity PK
name        text not null                 -- unique per company; supabase/seed.sql has examples
is_active   boolean not null default true
org
```

### employees
```
id             uuid PK default gen_random_uuid()
full_name      text not null
staff_id       text not null        -- unique per company; the company's ID type (organizations.staff_id_type);
                                    -- checked and tidied by trigger employees_staff_id_check:
                                    --   sri_lanka_nic: no "NIC" prefix, no spaces, uppercase;
                                    --     ^[0-9]{12}$ or ^[0-9]{9}[VX]$
                                    --   employee_number: trimmed; ^[A-Za-z0-9-]{1,20}$
                                    --   passport: trimmed, uppercase; ^[A-Z0-9]{6,9}$
                                    --   free_text: trimmed; 1–40 characters
                                    -- (was nid until phase 1 step 4)
department_id  integer  FK departments
designation    text
contact_no     text
status         text not null default 'active'  -- employee_status
joined_on      date
left_on        date                 -- check: status = 'left' requires left_on
notes          text
audit cols, org
```

### profiles (app users)
```
id               uuid PK FK auth.users(id) on delete cascade
full_name        text not null
role             text not null               -- user_role
employee_id      uuid FK employees
organization_id  integer not null FK organizations   -- the user's company. Defaults to the only
                                                     -- company; with several it must be given.
created_at       timestamptz default now()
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
id                     integer identity PK
name                   text not null                    -- unique per company
category_group         text not null default 'it'      -- category_group
tag_prefix             text not null                    -- check ^[A-Z]{3}$; unique per company
next_tag_number        int  not null default 1
min_spares             int  not null default 0
service_interval_days  int                              -- e.g. AC; null = no routine service
custom_fields          jsonb not null default '[]'
                       -- [{ "key": "btu", "label": "BTU", "type": "number"|"text"|"date"|"boolean"|"select",
                       --    "options": [...], "required": false }]
is_active              boolean not null default true
org
trigger: next_tag_number may only go up; tag_prefix is fixed once any asset uses the category.
```

### vendors
```
id              bigint identity PK
name            text not null                  -- unique per company
kind            text not null default 'both'   -- vendor_kind
contact_person  text
phone           text
email           text
notes           text
is_active       boolean not null default true
created_at      timestamptz default now()
org
```

### stock_items (consumables)
```
id             bigint identity PK
item_code      text not null      -- CON-001, per company (org_counters kind 'stock'); unique per company
name           text not null                      -- "Optical mouse"; unique per company
unit           text not null default 'pcs'
qty_on_hand    int  not null default 0             -- maintained ONLY by the stock_movements trigger
reorder_level  int  not null default 0
notes          text
is_active      boolean not null default true
org
```

### accessory_types
```
id             integer identity PK
name           text not null          -- unique per company; Charger, Mouse, Mouse pad, Bag, Keyboard
stock_item_id  bigint FK stock_items  -- if set: issuing deducts 1, returning adds 1
is_active      boolean not null default true
org
```

### assets
```
id                    uuid PK default gen_random_uuid()
asset_tag             text not null unique        -- check ^[A-Z]{2,5}-[A-Z]{3}-[0-9]{3,}$ (company code-prefix-number);
                                                  -- unique across the database (company codes are)
category_id           integer  FK categories not null
make                  text
model                 text
serial_number         text                        -- unique per company: index on (organization_id, upper(serial_number))
status                text not null default 'spare'   -- asset_status
condition             text not null default 'good'    -- condition
assigned_employee_id  uuid FK employees
department_id         integer  FK departments     -- null = Common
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
old_tag               text                        -- the tag on the old spreadsheet or sticker, when the
                                                  -- import gave a new SAN tag; trimmed, 1–40 chars, not
                                                  -- unique; index on (organization_id, upper(old_tag))
notes                 text
audit cols + updated_by uuid, org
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
accessory_type_id  integer  FK accessory_types
org
PK (asset_id, accessory_type_id)
```

### handover_forms
```
id                bigint identity PK
form_no           text not null      -- HO-0001, per company (org_counters kind 'handover')
form_date         date not null default org_today()
purpose           text not null           -- handover_purpose
employee_id       uuid FK employees not null  -- receiver (issue/transfer) or returner (return)
from_employee_id  uuid FK employees           -- transfer only
return_condition  text                    -- 'good' | 'damaged' | 'items_missing' (return only)
data_backed_up    text                    -- 'yes' | 'not_needed' (return only)
remarks           text
signed_copy_path  text                    -- photo/scan of the signed paper copy
created_at, created_by, org
```

### change_log (append-only)
```
id                   bigint identity PK
change_no            text not null      -- CHG-0001, per company (org_counters kind 'change')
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
created_at, created_by, org
```

### fault_log
```
id                       bigint identity PK
fault_no                 text not null    -- FLT-0001, per company (org_counters kind 'fault')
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
audit cols, org
trigger: fills holder_employee_id on insert; a service_line_id forces cost to 0 and must be a
         line for the same asset; closing without a date_closed means today; sets updated_at
```

### service_jobs
```
id             bigint identity PK
job_no         text not null      -- SRV-0001, per company (org_counters kind 'service')
vendor_id      bigint FK vendors
job_type       text not null              -- service_job_type
service_date   date not null default org_today()
invoice_no     text
invoice_total  numeric(12,2)              -- as printed on the invoice; UI warns if lines don't add up
notes          text
created_at, created_by, org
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
org
```

### stock_movements
```
id             bigint identity PK
stock_item_id  bigint FK stock_items not null
movement_date  date not null default org_today()
movement_type  text not null              -- stock_movement_type
qty_change     int  not null              -- check <> 0; received/returned > 0; issued/written_off < 0; adjusted either way
employee_id    uuid FK employees
department_id  integer  FK departments
change_log_id  bigint FK change_log       -- when caused by an accessory tick on issue/return
vendor_id      bigint FK vendors
unit_cost      numeric(12,2)
reference      text                       -- invoice no, "Opening balance from Excel", ...
notes          text
created_at, created_by, org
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
storage_path  text not null unique  -- check: in the entity's folder, under the company's own
                                   -- folder (<org>/assets/<id>/..., <org>/faults/<no>/...) or, for
                                   -- files from before phase 2, without it; reports/<file> for a
                                   -- QR report's fault; no empty, "." or ".." parts
created_at, created_by, org
index on (entity_type, entity_id)
grants: viewer reads, admin inserts; no update, no delete (like the logs)
```

### organizations (one row per company)
```
id                        integer identity PK
name                      text not null          -- 1–100 chars, trimmed
short_name                text not null          -- 1–30 chars; QR labels, narrow screens
company_code              text not null unique   -- check ^[A-Z]{2,5}$; first part of asset tags;
                                                 -- locked after the first asset; unique across the
                                                 -- database so every tag is
logo_path                 text                   -- <id>/logo/<uuid>.png|jpg|webp in bucket `branding`
                                                 -- (logo/<uuid>... from before phase 2 still
                                                 -- allowed); null = SAN's own logo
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
reminder_window_days      integer not null default 30   -- 1–365; warranties and services due
                                                        -- within this many days (Settings →
                                                        -- Reminders & limits)
report_rate_limit         integer not null default 3    -- 1–1000; QR reports per asset per hour
report_rate_limit_total   integer not null default 20   -- 1–10000; QR reports per hour across
                                                        -- the company's assets
setup_completed_at        timestamptz            -- null = the admin is taken through the setup
                                                 -- wizard; the phase 3 migration filled it for
                                                 -- every company that already had an asset or
                                                 -- a person
-- Phase 4 (20261207010000_features_and_wording.sql). Off means hidden, never deleted.
feature_faults            boolean not null default true    -- Faults page, Log a fault, reminders
feature_qr_reports        boolean not null default true    -- QR fault reports; check: needs
                                                           -- feature_faults
feature_service           boolean not null default true    -- service jobs
feature_stock             boolean not null default true    -- consumables, and stock moves at
                                                           -- issue / return
feature_handover          boolean not null default true    -- HO- handover forms
feature_photos            boolean not null default true    -- asset and report photos
labels                    jsonb not null default '{}'      -- only renamed words:
                          -- {"status": {"in_use": "Issued"}, "condition": {...},
                          --  "fault_status": {...}}; keys must be real codes, each word 1–30
                          -- chars, trimmed, and no two codes in a list share a word (case
                          -- ignored, defaults included). Change Log types are never renamed.
department_word           text not null default 'Department'    -- 1–30 chars; Class, Ward, ...
department_word_plural    text not null default 'Departments'   -- 1–30 chars
clearance_title           text not null default 'IT Clearance: leaving the company'  -- 1–100
clearance_acknowledgement text[] not null        -- 1–12 sentences, each 1–300 chars
label_line                text not null default 'Scan to report a problem'   -- 1–40 chars, under
                                                                             -- the QR code
report_thanks             text not null default 'Thank you. IT has been told.'  -- 1–200 chars,
                                                 -- the public page after a report
-- Phase 5 (20261207040000_demo_sandboxes.sql): demo sandboxes.
is_sandbox                boolean not null default false  -- made by start_demo only
expires_at                timestamptz            -- set exactly when is_sandbox (check
                                                 -- organizations_sandbox_expiry); the app has no
                                                 -- grant on either column
created_at                timestamptz not null default now()
updated_at                timestamptz            -- set by the trigger on every update
(phase 1's organizations_one_row index is gone: one row per company.)
trigger organizations_validate (security definer): a real timezone, no blank sentence (handover
  or clearance), labels shaped as above (`_check_labels`, SAN's words from `_default_labels()`), and a
  new logo_path must be in this company's own folder and already uploaded to `branding`;
  keeps created_at, sets updated_at.
trigger organizations_locks (security definer): refuses a new company_code once any asset
  exists (tags are printed on labels), and a new staff_id_type that an existing staff ID does
  not fit as stored ("Correct those IDs first").
trigger organizations_sandbox_guard: in a sandbox, feature_photos stays false and no logo_path
  is set; outside the definer functions nobody changes is_sandbox or expires_at.
audited (audit_log), like the other settings tables.
```
Phase 1's migration inserts one neutral row ("My company", code `ORG`, USD, UTC); `seed.sql` sets
the example company's values, and `create_organization()` adds more. Settings → Company edits the
signed-in user's own row, and Settings → Reminders & limits its last three numbers. The
database follows it and so do the screens (`useOrg()` signed in; before sign-in, the QR page
takes the branding from the asset's company and the sign-in page from `get_branding()`).

The phase 1 `settings` table is gone: its three numbers moved onto `organizations` (phase 2),
and `company_name` was already unused.

### import_mappings (admin only)
```
id                bigint identity PK
name              text not null          -- trimmed, 1–60 chars; unique per company
header_signature  text not null          -- the sheet's tidied headers joined, to recognise the
                                         -- same layout next time
mapping           jsonb not null         -- an object, at most 20,000 characters
                                         -- (Matching in src/features/import-export/matching.ts):
                                         -- { assetsSheet, peopleSheet,
                                         --   assetColumns / personColumns: {field: header},
                                         --   defaultCategory, ignore: [header, ...],
                                         --   status / condition / category / department:
                                         --     {sheet value, lowercased: choice} }
                                         -- choices only, never row data or staff IDs
created_at, created_by, updated_at, org
grants: the company's admin reads, inserts and updates (name, header_signature, mapping);
        viewers nothing; no delete (save under the same name to replace)
```

### audit_log (append-only, admin read only)
```
id          bigint identity PK
organization_id integer   -- the changed row's company; admins read their own company's rows
table_name  text not null
record_id   text not null
action      text not null      -- insert | update | delete
old_data    jsonb
new_data    jsonb
user_id     uuid default auth.uid()
at          timestamptz not null default now()
indexes: (table_name, record_id, at desc), (user_id, id desc), (table_name, id desc)
trigger on: employees, assets, asset_accessories, categories, accessory_types, vendors,
            fault_log, service_jobs, service_lines, stock_items, profiles, organizations
```

## RPC functions

Every write function except the public ones:
- is `security definer` with `set search_path = public`
- calls `_require_admin()` (that is, `is_admin()`) first and raises `not allowed` otherwise
- works only on the caller's company: every id it is given is looked up with
  `organization_id = current_org_id()`, and another company's id gets the same "Unknown …" as
  one that doesn't exist; every row it inserts names the company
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
| `org_today(at timestamptz default now())` | **Logged in** (and inside the definer functions). The date at `at` in the caller's company's timezone (with no session: the only company's). `org_timezone()` returns that timezone name. Both security definer; they read only `organizations.timezone`. `_org_today(org, at)` is the same for a given company (a QR report's); a signed-in caller gets only their own company's timezone from it, else UTC. |
| `current_org_id()` | **Logged in.** The signed-in user's company (`profiles.organization_id`), or null. Every policy uses it. |
| `create_organization(name, short_name, company_code, template default 'office')` | **Nobody through the API** (no grant: run it in the SQL editor). Adds a company with the template's categories, departments and accessory types, and its counters, and returns its id. The code must be 2 to 5 letters and not used by another company. |
| `start_demo(kind)` | **An anonymous visitor with no profile, only while the demo is on.** Makes a sandbox company (code `DM` + 3 letters, "Demo company", the office template, photos off, `expires_at` = now + `demo_hours`) with the caller as its admin; `'filled'` loads the example and marks setup done, `'empty'` leaves the setup wizard to do. Refuses past `demo_hourly_limit` or `demo_max_sandboxes` ("The demo is busy"). Returns the company id. |
| `purge_demo_sandboxes()` | **Nobody through the API** (pg_cron, as the owner, while the demo is on). Removes expired sandboxes; returns how many. |
| `set_demo_role(role)` | **A demo visitor, in their own sandbox.** Sets their own role to `admin` or `viewer` ("View as a manager"). |
| `apply_template(key)` | **Admin.** Adds an industry template's lists (see [Industry templates](#industry-templates)) to the caller's company. Only adds: a category whose name or prefix is already there, or a department or accessory type whose name is (ignoring case), is left alone, and nothing is removed or brought back. Returns `{categories, departments, accessory_types}`, the numbers added. |
| `company_code_locked()` | **Admin and viewers.** True once any asset exists, so Settings → Company shows the code as locked. |
| `normalise_staff_id(type, value)`, `staff_id_rule(type)` | Logged in. The tidied staff ID for an ID type (null if it doesn't fit), and the plain-words rule used in the error message. The message never contains the ID. |
| `add_assets(category_id, qty, fields jsonb, serials text[])` | Bulk-creates Spare assets with tags and writes a `received_new` change row for each. Returns the tags. |
| `issue_assets(employee_id, items jsonb, issue_date, reason, make_form bool)` | `items` is `[{asset_id, condition, accessory_type_ids[]}]`. Sets each asset to In Use with the person, department (from the employee) and `date_assigned`. Writes `issued` rows, sets `asset_accessories`, and takes 1 from stock for each ticked accessory that is linked to a stock item and newly handed over (one still with the asset from before is not counted twice). If any of those is at 0 the whole issue is refused with "<item> stock is 0. Untick <accessory>, or receive stock first." Each stock movement carries the `issued` row's `change_log_id`. Optionally creates the HO form. Returns the `form_no`. |
| `return_assets(items jsonb, return_condition, data_backed_up, remarks, make_form bool)` | `items` is `[{asset_id, condition, accessories_returned[], accessories_missing[], next_status, fault_description?}]`, where `next_status` is spare, under_repair or faulty. All items must have the same holder (or none); a form needs a holder. Clears the person and the department. Returned accessories linked to a stock item go back to stock and come off the asset; other returned ones (charger, bag) stay with it; missing ones come off. Writes `returned` rows and puts 1 back in stock for each returned stock-linked accessory (a missing one puts nothing back). A `fault_description` opens a fault (reporter and holder: the person returning it), and the row's `reason` gets `FLT-0001: <description>`. |
| `transfer_assets(from_employee_id, to_employee_id, asset_ids uuid[], make_form bool)` | Writes `reassigned` rows. The department follows the new employee. Accessories go with the asset. |
| `change_asset_department(asset_id, department_id, reason, date)` | For an asset **nobody holds** (one someone holds follows them, and is refused). Writes a `department_changed` row. |
| `change_asset_status(asset_id, status, reason, date)` | Corrects the status to In Use, Spare, Faulty, Under Repair or Lost / Stolen (Lost / Stolen has no other action). A reason is required. Retired and Disposed keep their own actions. While someone holds it, Spare, Faulty and Under Repair are refused (that is Return, which handles accessories and stock). **Lost / Stolen clears the holder** (nobody holds a lost item, so the person can still leave); the row's `from_employee_id` keeps who had it. Writes a `status_changed` row with the labels in `from_text` / `to_text`. |
| `set_asset_accessories(asset_id, accessory_type_ids integer[])` | Corrects which accessories are with an active asset. **No stock moves** (a correction, not a hand-over; Stock → Adjust fixes a count). Writes an `accessories_changed` row only when something changed. |
| `send_for_repair(asset_id, fault_id, vendor_id, date, reason)` / `back_from_repair(asset_id, condition, next_status, date, reason)` | Send: Faulty or Spare → Under Repair (In Use, or anything someone still holds, is refused: return it first, as Faulty), writes `sent_for_repair` with the vendor name in `to_text`, and the fault (if given) goes With Vendor. Back: Under Repair → Spare (fixed: With Vendor faults close on that date) or Faulty (not fixed: they reopen), writes `back_from_repair` with the vendor in `from_text`. Coming back Spare clears any holder (and their department). |
| `retire_asset(asset_id, reason)` / `dispose_asset(asset_id, reason)` | A reason is required. Clears the person and writes the change row. Retire works from any active status; Dispose from anything but Disposed. |
| `record_service_job(header jsonb, lines jsonb)` | `header` is `{vendor_id, job_type, service_date, invoice_no, invoice_total, notes}`; `lines` is `[{asset_id, work_done, cost, next_due_date?, notes?, fault_id?}]`. Creates the job and its lines and fills `next_due_date`. A line's `fault_id` links that fault (which must be on the same asset) to the line, closes it on the job date and sets its cost to 0 (rule 7). Retired and Disposed assets are refused. Returns `job_no`. |
| `get_public_asset(tag)` | **Public (anon and logged in).** Returns only `asset_tag, category, make, model` for an active asset, plus its company's `company_name, company_short_name, logo_path, main_colour` for the page header and, since phase 4, `qr_reports`, `photos` (the switches) and `report_thanks`, or no row (retired, disposed and unknown tags look the same). The tag is trimmed and upper-cased. |
| `submit_fault_report(tag, reporter_name, description, photo_path)` | **Public (anon only):** a viewer writes nothing, so logged-in users are refused. Tidies the text (control characters out; a description keeps its line breaks) and checks it: name 1–80, description 5–1000. Refuses an unknown or retired tag, and refuses when the company has QR reports turned off (phase 4); with photos off the report goes in without its photo. Rate limits, checked under one lock per company so two phones cannot slip past together: the asset's company's `report_rate_limit` QR reports per asset per hour, and its `report_rate_limit_total` across its assets; plus a fixed ceiling of 200 QR reports an hour across the whole database (`_qr_hourly_ceiling()`). An optional `photo_path` must be `reports/<uuid>.jpg`, must exist in the bucket, and must not belong to another fault; it is then recorded in `photos` (kind `report`). Inserts a fault with `source = 'qr'`; `holder_employee_id` is filled from the asset. Returns `fault_no`. Every refusal is a short plain sentence with no data in it; a bad input is SQLSTATE `22023` (HTTP 400) and a rate-limit refusal is `PT429` (HTTP 429). |
| `import_workbook(payload jsonb)` | **Admin.** Brings the Excel workbook in, in one transaction. Takes names, not ids: `categories`, `employees` (`full_name, staff_id, department`), `assets` (holder by `staff_id`) (with an `accessories` list of names), `change_log` (`to_staff_id`), `faults` (`reported_by_staff_id`, FLT number, tag, reporter by staff ID or typed name, vendor name, status, cost) and `stock` (name, reorder level, quantity received and issued). Safe to re-run: everything is matched on its natural key (tag, staff ID, change number, fault number, name), so a second run updates rather than duplicates; a vendor set in the app survives a row that leaves it blank, and each consumable's opening balance (a `received` and an `issued` movement, reference "Opening balance from Excel") is written once only. Every tag must start with the company's own code. **Since phase 3** (the column-matching import builds the payload from any layout), all optional: `departments` (names made when missing), `employees[].designation / contact_no`, and on assets an empty `asset_tag` (the asset with the same `old_tag` in the same category, if exactly one, keeps its tag; otherwise the category's next tag is given), `old_tag`, `purchase_date`, `purchase_price`, `supplier` (a vendor, made as a supplier if missing) and `warranty_until` (a blank never wipes a value the app holds); `record_received: true` (a sheet with no Change Log) gives each **new** asset a Received row, and an Issued row when someone holds it. Category and department names match ignoring case. It also returns `departments` and `new_tags`. Keeps the workbook's CHG and FLT numbers and dates, writes no change rows of its own, and afterwards moves each category's `next_tag_number` past the numbers used (the CHG and FLT counters move by themselves). Returns the counts: `categories`, `employees`, `assets`, `accessories`, `changes`, `faults` and `stock_items` (opening balances written by this run). The browser parses the file (`src/features/import-export/`); nothing is uploaded. |
| `ping()` | **Public (anon and logged in).** Returns 1. For a keep-alive job. |
| `get_branding()` | **Public (anon and logged in).** Takes nothing; returns only `name, short_name, logo_path, main_colour` of the company when the database holds exactly one company, and no row when it holds several (the sign-in page then shows SAN's own name). The app turns `logo_path` into a URL with `storage.from('branding').getPublicUrl()`. |

Internal helpers, callable only from the functions above (no grants): `_require_admin`,
`_allow_asset_moves` / `_restore_asset_moves`, `_accessory_names`, `_int_array`,
`_status_label` (the company's word for a status, from `organizations.labels`, for new Change Log text; phase 4), `_department_name`, `_clean_tag`, `_accessory_stock_out` /
`_accessory_stock_back`, `_end_of_life`, `_take_number` (trigger), `_only_org_id`,
`_default_org_id`, `_qr_hourly_ceiling`, `_template` (a template's lists as jsonb),
`_apply_template`.

### Feature switches (phase 4)

Off means hidden, never deleted: no row is removed or changed when a switch flips. What SQL
enforces whatever a screen shows (`20261207020000_feature_rules.sql`):

- `feature_guard` (trigger, before insert) refuses a NEW row in a part that is off, with
  "Turn on <feature> in Settings → Features first.": `fault_log` (Faults), `service_jobs`
  (Service jobs), `stock_movements` (Stock), `handover_forms` (Handover forms), `photos`
  (Photos). So `record_service_job`, a fault at return, an issue / return / transfer with a
  form, and a typed fault are refused, and nothing moves.
- `_accessory_stock_out` / `_accessory_stock_back` move no stock when Stock is off; the
  accessory is still recorded on the asset and the type keeps its stock link.
- `get_public_asset` returns the QR and photo switches; `submit_fault_report` refuses when QR
  reports are off and drops the photo when photos are off.
- `_feature_on(org, feature)` reads a switch; neither it nor `feature_guard` can be called
  through the API.

## Views (all `with (security_invoker = true)`)

| View | Columns / purpose |
|---|---|
| `v_category_summary` | Per category: active total, in_use, spare, under_repair, faulty, lost_stolen, min_spares, `below_min` |
| `v_department_summary` | Active assets per department (null → "Common") × category |
| `v_employee_holdings` | Per employee: each asset held plus its accessories. Used by the People page and the leaver clearance sheet. |
| `v_stock_levels` | Stock items with `qty_on_hand`, `reorder_level`, `needs_reorder` (active, reorder level above 0, at or below it) |
| `v_due_soon` | Per active asset: `kind` (`warranty` or `service`), `due_date`, `days_left`, `overdue`. A **warranty** is listed while it still runs and ends within the company's `reminder_window_days` (one that has ended is not a reminder). A **service** is listed when its next due date is within the window or past; the newest service line per asset decides it. |
| `v_open_faults` | Faults not closed, with asset, holder, vendor and age in days |
| `v_dashboard` | One row: `active_total`, `in_use`, `spare_total`, `faulty_or_repair`, `lost_stolen`, `in_use_without_holder`, `categories_below_min`, `open_faults`, `open_qr_faults`, `stock_to_reorder`, `due_soon`, `overdue`. Returns no row at all to a user with no profile. |

## Access matrix (RLS)

Every ✅ below is for the user's **own company only**: rows of another company are invisible
and cannot be written, through tables, views, functions or storage.

| Object | admin | viewer | anon (logged out) |
|---|---|---|---|
| select on all tables and views (except `audit_log`) | ✅ | ✅ | ❌ |
| select on `audit_log` | ✅ | ❌ (it holds before/after copies of rows, staff IDs included; policy `audit_log_admin_read`) | ❌ |
| insert / update on lookups, employees, assets (non-movement columns), faults, service, stock | ✅ (assets: update only; new assets come from `add_assets`) | ❌ | ❌ |
| asset movement columns | only through the RPCs | ❌ | ❌ |
| update on `organizations` (the settings columns only, own row) | ✅ | ❌ | ❌ |
| `import_mappings` (read, insert, update) | ✅ | ❌ | ❌ |
| insert / delete on `organizations` | ❌ (`create_organization` in the SQL editor makes a row; none is ever removed) | ❌ | ❌ |
| execute `create_organization` | ❌ | ❌ | ❌ |
| execute `start_demo`, `set_demo_role` | only an anonymous demo visitor (signed in), and only while the demo is on / in their sandbox | ❌ | ❌ |
| delete | only unused lookup rows (vendor, accessory type) | ❌ | ❌ |
| change_log, audit_log, handover_forms, asset_accessories | insert through the RPCs (audit_log: through its trigger); change_log, audit_log and handover_forms are never updated or deleted | ❌ | ❌ |
| execute write RPCs | ✅ | ❌ (raises `not allowed`) | ❌ |
| execute `get_public_asset`, `ping`, `get_branding` | ✅ | ✅ | ✅ |
| execute `org_today`, `org_timezone`, `current_org_id`, `company_code_locked`, `normalise_staff_id`, `staff_id_rule` | ✅ | ✅ | ❌ |
| execute `submit_fault_report` | ❌ | ❌ | ✅ (rate-limited) |

## Storage

Bucket `photos`: private, 5 MB per file, `image/*` only. Created by the baseline migration.
Nobody updates (overwrites) or deletes a file: there is no policy for either. Upload with a new
name each time. A logged-out phone may only add `reports/<uuid>.jpg` (policy
`photos_bucket_anon_report`); it cannot read or list anything, not even its own upload. Those
uploads are capped at the database-wide ceiling of 200 an hour (`_qr_hourly_ceiling()`; the
phone doesn't know the company yet) by `private.report_upload_allowed()`. It sits in schema `private`, which the API does not publish,
so it is not an endpoint: anon may execute it only for the policy.

New files go under the company's folder, `<organization_id>/`. **Reading** a file is allowed when
a `photos` row of the reader's company points at it (policy `photos_bucket_read`), not by its
path, so files uploaded before phase 2 (no company folder) keep working and nothing is moved. A
QR report's photo can be read by nobody until `submit_fault_report` attaches it to the asset's
company.

| Path | admin | viewer | anon |
|---|---|---|---|
| `<org>/assets/<asset_id>/...` | read/write (own company's folder only) | read | ❌ |
| `<org>/changes/<change_no>/...` | read/write | read | ❌ |
| `<org>/faults/<fault_no>/...` | read/write | read | ❌ |
| `<org>/handover/<form_no>/...` | read/write | read | ❌ |
| `<org>/service/<job_no>/...` | read/write | read | ❌ |
| `reports/<random-uuid>.jpg` | read (own company's, once filed) | read | insert only (no read, no list) |

Bucket `branding`: **public**, 512 KB per file, `image/png`, `image/jpeg` and `image/webp` only
(no SVG: it can carry script). Public because the logo shows before sign-in; a logo is not
private. Created by `20261128100000_organizations.sql`. Only the admin uploads, and only
into their own company's folder: `<organization_id>/logo/<uuid>.png|jpg|webp` (policy
`branding_bucket_admin_insert`); the browser shrinks the
picture to 512 px first. No select, update or delete policy: anyone can fetch a file by its
public URL, nobody can list the bucket through the API, and an old logo simply stops being used.

## Starting data

### In the baseline, and in every company `create_organization` makes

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
- **organizations:** reminder window 30 days, QR limits 3 per asset and 20 per hour.
- **org_counters:** every kind at 1.

### Industry templates

`_template(key)` holds them; `apply_template` and `create_organization` use them. Beyond Office,
each starts from the common categories Laptop, Desktop, Monitor, Printer, Router, Switch, UPS and
Mobile Phone, plus Air Conditioner and Other:

| Key | Adds categories | Departments | Accessory types |
|---|---|---|---|
| `office` | the 20 IT categories and Air Conditioner above (SAN's list so far) | Admin, Finance, HR, IT, Operations, Sales | Charger, Mouse, Mouse pad, Bag, Keyboard |
| `school` | Projector, Smart Board (SMB), Tablet (TAB), Chromebook (CHB), Access Point, Lab Equipment (LAB, facilities) | Admin, Primary, Secondary, Science Lab, Library, IT | Charger, Case, Stylus, Headphones |
| `clinic` | Medical Device (MED, facilities, service every 365 days, fields Last calibrated and Calibration due), Tablet, Label Printer (LBL), Scanner | Reception, Consultation, Pharmacy, Lab, Admin | Charger, Case |
| `retail` | POS Terminal (POS), Barcode Scanner (BCS), Receipt Printer (RCP), Cash Drawer (CSH), Tablet, CCTV / NVR | Shop Floor, Stores, Office | Charger, Cable |
| `hospitality` | POS Terminal, Kitchen Display (KDS), Receipt Printer, Tablet, Refrigeration (FRG, facilities, service every 90 days) | Front of House, Kitchen, Rooms, Office | Charger, Case |
| `blank` | Other only (none of the common ones) | none | none |

### In `supabase/seed.sql` (local development only)

A fictional example company, loaded by `npx supabase db reset`: the company name "Bluegate
Example Ltd" (and its `organizations` row: short name Bluegate, code `BGE`, LKR, Asia/Colombo,
DD/MM/YYYY, Sri Lankan NIC, company line "BLUEGATE EXAMPLE LTD", no logo), departments Admin, Finance, Operations, Sales and IT, and a stock item "Optical
mouse" (reorder level 10) linked to the Mouse accessory. Nothing in it is real, and the SQL test
suites do not depend on it: each makes its own departments and stock items.
`supabase/demo.sql` (optional, loaded by hand) fills Bluegate in and adds a second fictional
company, Harbourline Example Co (`HBR`, USD, Europe/London, employee numbers), so the wall
between companies can be seen in the app.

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
