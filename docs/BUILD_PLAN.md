# SAN: build plan

Phase 1 plan approved by Sahan on 28/11/2026. Phase 2 plan approved on 05/12/2026, built and merged the
same day. Phase 3 plan approved on 05/12/2026 ("start phase 3"), built and merged the same day.
Phase 4 plan approved on 07/12/2026 ("Approved, start building"), built and merged the same day.
Phase 5 plan approved on 07/12/2026 ("Approved, start building"), steps 1 to 6 built the same day;
putting the demo online (step 7) is the owner's.

**SAN** is the general product built from Phoenix Inventory, for any company's IT and asset
tracking. Agreed on 28/11/2026:
- the boss is OK with a general version, and with Phoenix appearing as a portfolio case study;
- **one codebase that holds many companies**, each walled off from the others;
- a **public demo** where visitors get a sandbox company;
- **real companies run their own copy**, so SAN never holds their staff data.

The five phases:
1. **Clean repo, Phoenix's details become settings** (done).
2. **Many companies**, with tests proving none can see another (done).
3. **Setup wizard**, industry templates and Excel column matching (done).
4. **Features on or off**, and document and vocabulary wording (done).
5. **Public demo** with sandbox companies, and a case-study page.

The Phoenix app, its repo and its two Supabase projects don't change at any point.

---

## Phase 1 goal

A new repo where nothing says Phoenix. Everything that was Phoenix's (name, logo, `PBS-` tags,
LKR, Colombo time, NIC numbers, departments, handover wording) becomes a **setting of the one
company** in the database. Phase 1 still has one company per database; phase 2 adds more.

**Phase 1 is done when:**
- [ ] The repo has no Phoenix history, and the leak scan finds no NIC-shaped number, key or
      spreadsheet in it.
- [ ] Changing settings alone, with no code change, turns the app into "Acme Ltd":
  - `ACM-LAP-001` tags;
  - USD amounts;
  - Europe/London dates;
  - employee numbers instead of NICs;
  - Acme's own handover wording.
- [ ] `npm run lint && npm test && npm run build` and every SQL suite pass, including new tests
      for each setting.
- [ ] It runs on the local Supabase (Docker) and in CI. No cloud project is needed yet.

---

## Decisions in this plan (please confirm or change)

1. **New history, not a copy of Phoenix's.** The files are copied into a fresh repo with one
   first commit. Phoenix's history holds the real workbook with NIDs and the old secret keys
   (audit C1, H3), so it never goes public.
2. **One clean starting migration instead of Phoenix's 19.** SAN has no live database to
   upgrade, so it starts from a tidy schema. It leaves out what Phoenix keeps only for history:
   - the `locations` table and the location / desk columns;
   - `move_asset` and `swap_asset`;
   - the `v_asset_costs` and `v_spend_monthly` views, and the repair-vs-replace settings;
   - the fault "finding" columns (`cause`, `responsible_employee_id`, `finding_notes`).

   The rules stay exactly as they are: never delete, every movement in the Change Log, one SQL
   function per action, and the guard trigger.
3. **Company settings live in an `organizations` table with one row**, not in the key/value
   `settings` table. In phase 2 the other tables then only need an `organization_id` pointing
   at it.
4. **Staff ID instead of NID.** The column `nid` becomes `staff_id`. Each company picks an ID
   type:
   - Sri Lankan NIC (today's check, old and new formats);
   - employee number;
   - passport number;
   - free text.

   The label on screen follows the type ("NIC", "Employee no", ...). The database check becomes
   a trigger that reads the company's type. The privacy rules apply whatever the type: never in
   URLs, QR codes, logs or the public page.
5. **Tags become `<COMPANY>-<CAT>-<NNN>`.** The company code is 2 to 5 capital letters (`PBS`,
   `ACM`). It's set once and **locked after the first asset**, because tags are printed on labels.
6. **Each company has its own timezone.**
   - SQL: a helper `org_today()` replaces every `(now() at time zone 'Asia/Colombo')::date` and
     every `set timezone = 'Asia/Colombo'`, and the five date column defaults use it.
   - Frontend: `todayInColombo()` becomes `todayInOrg()`.
7. **Money, dates and numbering:**
   - **Currency:** a currency code (LKR, USD, ...), shown through `Intl.NumberFormat`, so
     "LKR 12,500" and "$12,500.00" both come out right. "Price (LKR)" labels use the code.
   - **Date format:** DD/MM/YYYY (default), MM/DD/YYYY or YYYY-MM-DD.
   - **Display numbers:** `CHG-0001`, `FLT-0001` and the rest stay as they are.
8. **Branding:**
   - company name, short name, logo and main colour;
   - the logo and name also show **before sign-in** (login page, QR report page). They come from
     a public function `get_branding()` that returns only those four things, like
     `get_public_asset`;
   - the browser tab icon and installed-app name are fixed when the app is built: SAN's by
     default, and a company running its own copy sets its own at build time.
9. **Documents:** the handover form's title and company line, and its acknowledgement
   sentences, are settings. The leaver sheet works the same way.
10. **Example data is fictional:** a made-up company with fake people and fake IDs, for local
    development, tests and screenshots. No Phoenix data, not even departments.
11. **Licence:** I suggest **MIT**: anyone may use it, credit stays with you. Your call.
12. **Repo:** **private** on GitHub until the leak scan passes (step 7), then **public**.

---

## Steps

Each step is one commit, with lint, tests and build green, as in Phoenix.

1. [x] **Start the repo** (28/11/2026).
   - Phoenix `main` at `8888287` copied into `C:\Users\sahan\Desktop\san`, with a new history.
   - **Left out:**
     - `data/`;
     - Phoenix's `AUDIT`, `GO_LIVE`, `RESTORE` and `BUILD_PLAN` docs;
     - the scheduled backup and keep-alive workflows (they'd fail with no project; back in
       step 6).
   - **Checked before copying:** no real staff name or NIC number from the workbooks appears in
     any copied file.
   - **Changed in the copy:**
     - Phoenix's logo and icons became a neutral "S" placeholder;
     - `.gitignore` has no exceptions for real data;
     - the README is a short SAN stub;
     - `CLAUDE.md` and `AGENTS.md` start with a "this is SAN" note;
     - the PR template has no Phoenix projects in it;
     - the package is named `san`.
   - **On GitHub:** private repo `itt2021089-beep/san`, created and pushed 28/11/2026. It goes
     public at the end of step 7.
2. [x] **Starting migration** (28/11/2026).
   - Phoenix's 19 migrations applied to the local database, dumped, and cleaned by hand into
     `supabase/migrations/20261128000000_baseline.sql`. A dump of the new schema matches the old
     one except for what was left out: grants, policies, RLS and the storage policies are the
     same.
   - **Left out** (decision 2):
     - the `locations` table and every location / desk column;
     - `move_asset` and `swap_asset`; `issue_assets` and `return_assets` lose `p_location_id`;
     - `v_asset_costs`, `v_spend_monthly`, the three repair-vs-replace settings, the categories'
       `typical_replacement_cost` and the dashboard's `flagged_assets`;
     - the fault columns `cause`, `responsible_employee_id` and `finding_notes`.
   - Phoenix's departments, its "Optical mouse" stock item and its company name moved to
     `supabase/seed.sql` as a fictional example company ("Bluegate Example Ltd"). The SQL suites
     make their own fixtures, so they don't depend on the seed.
   - The 9 SQL suites, `rls.api.test.ts`, the types (`npm run gen:types` now reads `--local`)
     and the frontend follow the new schema. `docs/SCHEMA.md` rewritten.
   - The local Supabase has its own project id (`san`) and ports (553xx), so it never shares
     containers or data with Phoenix's local stack.
3. [x] **Company settings** (28/11/2026).
   - The `organizations` row (`20261128100000_organizations.sql`), with RLS: viewers read, the
     admin changes it, nobody adds or removes it. One row only (a unique index phase 2 drops).
     The migration's row is neutral ("My company", `ORG`, USD, UTC); `seed.sql` gives Bluegate
     its values (`BGE`, LKR, Asia/Colombo, NIC).
   - `get_branding()`: the fourth public function, returning only name, short name, logo path
     and colour.
   - The logo goes in a public bucket `branding` (PNG, JPEG or WebP, 512 KB, admin uploads
     only), shrunk to 512 px in the browser.
   - Settings → **Company** page (now the first Settings tab): name, code, logo, colour,
     currency, timezone, date format, ID type and handover wording. Pick-lists for currency,
     timezone (type to search), date format and ID type. Viewers see it read-only.
   - Tests: `supabase/tests/organizations.sql` (new, in CI); `rls.sql`, `rls.api.test.ts` and
     the smoke check allow `get_branding` and nothing more; unit tests for the form.
   - Nothing reads the settings yet; steps 4 and 5 do. The old `settings.company_name` key is
     still there, unused by the app; step 5 can drop it once the screens read `organizations`.
4. [x] **The database follows the settings** (28/11/2026).
   - Migration `20261128200000_db_follows_settings.sql`:
     - **Tags:** `next_asset_tag` builds `<company code>-<prefix>-<NNN>`; the tag check takes 2 to
       5 letters of code. The code is refused once any asset exists, and Settings -> Company shows
       it as locked, with the reason (`company_code_locked()`).
     - **Staff ID:** `employees.nid` is now `staff_id`. The trigger `employees_staff_id_check`
       checks and tidies it by the ID type (NIC, employee number, passport, free text); an ID type
       that existing IDs don't fit is refused. Messages never contain the ID.
     - **Timezone:** `org_today()` (and `org_timezone()`) in every date default, view and
       function. No function keeps `current_date`, `set timezone`, `Asia/Colombo` or `PBS-`.
       The functions were rewritten from their own definitions by the migration (see its
       comments) rather than copied out by hand.
   - The frontend only follows the rename (queries, types, import payload keys `staff_id`,
     `to_staff_id`, `reported_by_staff_id`). Labels ("NID No."), the NIC-only check in the
     people form and the import, and the `PBS-` tag previews on screens are step 5.
   - SQL tests: new suite `settings.sql` (in CI): `ACM-` tags, the code lock, each ID type good
     and bad, a refused type change, London vs Colombo near midnight, no literals left. The
     older suites set the company to `PBS`, NIC and Colombo at their start.
5. [x] **The screens follow the settings** (28/11/2026). No schema change.
   - `useOrg()` reads the `organizations` row once; an `OrgGate` route loads it before any
     signed-in screen. The login and QR report pages use `get_branding()`.
   - `src/lib/format.ts`: money through `Intl.NumberFormat` in the company currency
     (`LKR 12,500`, `$12,500.00`), the company date format, `formatDateTime` and `todayInOrg()`
     in the company timezone, `moneyLabel('Price')` -> "Price (USD)". Unit tests for each.
   - `src/lib/staffId.ts` replaces `nid.ts`: tidy and check per ID type, as the SQL trigger.
     The label follows the type (NIC, Employee no, Passport no, Staff ID).
   - Phoenix names, LKR labels, NID wording, export file names (company short name), tag
     previews, handover and leaver headers and acknowledgement, and QR labels follow the settings.
   - `BrandMark` shows the company logo, SAN's "S" otherwise; the main colour sets `--primary`.
     The app's own name is SAN (`VITE_APP_NAME` overrides it at build time).
   - Excel import accepts the company's ID label and the old "NID No." / "Cost (LKR)" headers.
   - The old `settings.company_name` key is still in the database, unused; dropping it needs a
     migration, left for later.
6. [x] **Docs** (28/11/2026).
   - **README:** what SAN is and who it's for, the Phoenix story (no staff names or data),
     features, Settings → Company, how it's built and tested, the stack, running it locally,
     the roadmap and the licence. Screenshots are a marked placeholder, to be taken from the
     fictional Bluegate data.
   - **`CLAUDE.md` / `AGENTS.md`** rewritten for SAN: every domain, security and convention rule
     kept, the Phoenix-only parts (people, DEV/PROD, the PROD push rule, Cloudflare, open
     decisions) dropped. **SCHEMA** needed no change (step 2 wrote it for SAN).
   - **`docs/SELF_HOST.md`**, a first draft of the "run your own copy" guide, from Phoenix's
     go-live checklist; **`docs/RESTORE.md`** back, made generic.
   - The **backup and keep-alive workflows** are back; each scheduled run skips itself (and
     passes) until its secrets are set. Backups are now named `san-backup-<date>`.
   - **`docs/USER_GUIDE.md`** made general (no Phoenix, "staff ID", follows the settings).
   - **LICENSE:** MIT, copyright 2026 Sahan Samidhu (decision 11).
7. [x] **Leak scan** (28/11/2026). Going public is the one step left, and it's yours.
   - `npm run scan:leaks` (`scripts/scan-leaks.mjs`, Node only) checks every file git would
     commit; `npm run scan:leaks -- --history` checks every file in every commit, and the commit
     messages. Both run in CI's `leaks` job. It names the file and line, never the full value.
   - It fails on NIC-shaped numbers outside a short list of obviously fake ones, `sb_secret_`
     keys, `service_role` followed by a key, JWTs, private keys, Postgres URLs with a real
     password, any `.xlsx` except `tests/fixtures/sample-workbook.xlsx`, and `.env` files other
     than `.env.example`. Lockfile integrity hashes are skipped.
   - Passed on the current files and on the whole history. A one-off check against
     a private list of real Phoenix staff names and NIC numbers (kept outside the repo) found
     none, in files, history, commit messages or the test workbook's cells; the only match was
     your own name as the author.
   - Phoenix leftovers made generic: tests, scripts and SQL suites use the fictional `BGE` tag
     code instead of Phoenix's `PBS`; the browser storage keys and a test QR URL no longer say
     Phoenix. History notes ("built from Phoenix Inventory") stay.

**Phase 1 is done**, except switching the GitHub repo to public, which you do yourself after
merging (GitHub → Settings → General → Danger Zone → Change visibility).

## Not in phase 1
- More than one company in a database (phase 2).
- Setup wizard, industry templates, Excel column matching (phase 3).
- Features on or off, renaming status labels (phase 4).
- A hosted demo (phase 5).

## Things to know
- **Supabase free plan:** as far as I know, an account owner gets 2 active free projects, and
  Phoenix uses both. Phases 1 to 4 need none: they run on the local Supabase and in CI. For the
  phase 5 demo you'll probably need a separate Supabase account. Decide then.
- **Fixes don't flow automatically between the two repos.** If phase 1 turns up a bug that
  Phoenix also has, it's fixed in Phoenix separately.
- **The name:** "SAN" is also a common IT term (Storage Area Network), so IT people may misread
  it and searches will mix the two. A short tagline next to it (for example "SAN: asset
  tracking that fits your company") avoids that. The name stays your call.

---

## Phase 2 goal (plan approved 05/12/2026, built 05/12/2026)

**Many companies in one database, each walled off from the others.** Today the database holds
one company (one `organizations` row). After phase 2 it can hold any number, and the database
itself, not the app, makes sure a person signed in to company A can never see or change
anything of company B: not a row, a number, a photo or a logo.

This is what phase 5's public demo needs (one sandbox company per visitor). A real company
still runs its own copy (decision agreed on 28/11/2026); for them nothing changes: their copy
simply has one company in it.

**Phase 2 is done when:**
- [x] Every table has an `organization_id`, and RLS lets a signed-in person see and change only
      their own company's rows. A test fails if a new table is added without both.
- [x] Two companies in one database can both have `CHG-0001`, `FLT-0001`, `HO-0001`, `SRV-0001`,
      `CON-001`, a Laptop category with prefix `LAP`, a department called "Sales" and the same
      staff ID, without clashing.
- [x] A new SQL suite (`tenancy.sql`) proves, for every table, view, RPC and storage path, that
      company A's admin and viewer can't read, add, change or link to company B's data, and
      `npm run test:rls` proves the same through the real API.
- [x] The QR report page still works logged out, and only ever shows and writes to the asset's
      own company.
- [x] A database with one company (every self-hosted copy, and the local example) upgrades by
      migration with nothing lost and nothing renumbered, and the app looks and works the same.
- [x] Lint, unit tests, build, every SQL suite and the leak scan pass, locally and in CI.

---

## Decisions in phase 2 (please confirm or change)

1. **One company per user account.** `profiles` gets an `organization_id`; a person belongs to
   exactly one company, with one role there (admin or viewer, as today). Someone who works for
   two companies gets two accounts. Many-to-many "memberships" with a company switcher can come
   later if it is ever needed; it makes every screen and test more complicated.
2. **"My company" comes from the profile, not from the login token.** A helper
   `current_org_id()` (security definer, like `is_admin()`) reads `profiles.organization_id`
   for `auth.uid()`. Putting it in the JWT would need an auth hook and goes stale when a profile
   changes; the profile lookup is one indexed row and always current.
3. **`organization_id` on every table**, child tables too (`change_log`, `asset_accessories`,
   `service_lines`, `stock_movements`, `photos`, `audit_log`, ...), not just the main ones. Each
   RLS policy is then one simple comparison with no joins, and a test can check every table the
   same way. New rows get it by default from `current_org_id()`; nobody types it.
4. **Links can't cross companies.** Every foreign key between company tables becomes a
   two-column key `(organization_id, id)`, so the database refuses, for example, an asset of
   company A in a category of company B, or issuing A's laptop to B's person, even from inside
   a security definer function. (A trigger per table could do the same, but is easier to forget.)
5. **Company codes are unique across the whole database**, so an asset tag like `ACM-LAP-001`
   still names exactly one asset in the database and the QR URL stays `/a/<asset_tag>`, with
   no company in it. Labels already printed keep working. A demo sandbox in phase 5 gets a
   generated code.
6. **Numbering per company.** The five sequences (`CHG-`, `FLT-`, `HO-`, `SRV-`, `CON-`) are
   replaced by one small table, `org_counters (organization_id, kind, next_no)`, and a trigger
   that takes the next number while locking that one row. Each company starts at 0001, two
   companies never wait on each other, and as today a number is never reused. Tag numbers are
   already per category, so they become per company for free. Display numbers become unique per
   company, `(organization_id, change_no)`, not across the database.
7. **Names unique per company, not globally:** department, category, tag prefix, vendor, stock
   item, accessory type, staff ID and serial number are all unique within a company only.
8. **The key/value `settings` table goes.** Its keys (reminder window, the two QR rate limits)
   become columns on `organizations`, edited in the same Settings tabs as today. The unused
   `company_name` key is dropped with it (left over from step 5).
9. **Storage per company.**
   - New files go under the company's folder: `photos` bucket
     `<organization_id>/assets/<asset_id>/...` (and the same for changes, faults, handover,
     service), `branding` bucket `<organization_id>/logo/<uuid>.png`.
   - **Reading** a photo is allowed when a `photos` row of your company points at it, rather than
     by the path alone. Files uploaded before phase 2 (old paths) therefore keep working, and
     nothing has to be moved.
   - QR report uploads from a logged-out phone stay `reports/<uuid>.jpg` (the phone doesn't know
     the company); `submit_fault_report` attaches it to the asset's company, and from then on only
     that company can read it.
10. **Branding before sign-in.** The QR report page shows the asset's company (name, logo,
    colour), from `get_public_asset`. The sign-in page shows the company's branding when the
    database has exactly one company (every self-hosted copy), and SAN's own otherwise (the demo).
    `get_branding()` keeps taking no input.
11. **QR rate limits per company.** The per-asset and per-hour limits become each company's own
    settings (decision 8), so one company's busy hour can't block another's reports. A fixed
    database-wide ceiling stays as a backstop against abuse.
12. **Making a company.** A new function `create_organization(name, short_name, company_code)`
    makes the company with SAN's standard categories, accessory types and counters, and returns
    its id. In phase 2 only the database owner runs it (in SQL, like making a user today); the
    setup wizard (phase 3) and the demo sandboxes (phase 5) will call it. Accounts are still
    made by hand in the dashboard, with a `profiles` row naming the company and the role.
13. **No "super admin" in the app.** Nobody can see two companies from the app. Looking across
    companies is done with SQL by the database owner, as now.
14. **The rules don't change.** Never delete, every movement in the Change Log, one SQL function
    per action, the guard trigger, the four public functions and their input checks: all stay,
    now inside each company.

---

## Phase 2 steps

Each step is one commit (or a small run of commits) with lint, tests and build green, and a
migration of its own; `docs/SCHEMA.md` and the generated types change in the same commit.

1. [x] **Tests first.** (Written alongside the migrations rather than strictly before them, and
   run against each one.) `supabase/tests/tenancy.sql` with two fictional companies (A and B, each
   with an admin, a viewer, people, assets, a fault, a service job, stock and photos), written
   to fail today. It covers:
   - every table and view: B's admin and viewer read none of A's rows;
   - insert or update with A's `organization_id`, or pointing at A's rows: refused;
   - every write RPC called by B with A's ids (issue A's asset, return it, transfer to A's
     person, record a service job on A's AC, receive A's stock...): refused with "Unknown ...",
     never leaking whether the id exists;
   - numbering: A and B both get `CHG-0001`, `FLT-0001`, `HO-0001`, `SRV-0001`, `CON-001`;
   - storage: B can't read, list or write A's paths, or A's QR uploads;
   - logged out: the QR page and report for A's tag touch only A; rate limits count per company;
   - a **catalogue check**: every table in `public` has a not-null `organization_id` and RLS
     policies that use `current_org_id()`, so a future table can't be forgotten.
2. [x] **Companies and members.** `20261205000000_companies.sql`. Drop `organizations_one_row`; make `company_code` unique;
   `profiles.organization_id`; `current_org_id()`; `create_organization()`; the `settings` keys
   move to `organizations` (decision 8).
3. [x] **`organization_id` everywhere.** `20261205010000_organization_id_everywhere.sql`. Add the column to every table, fill it with the one
   existing company's id, then make it not null with the `current_org_id()` default. Unique
   constraints become per company (decision 7) and foreign keys become two-column
   (decision 4).
4. [x] **RLS.** `20261205020000_company_rls.sql`. Every policy adds `organization_id = current_org_id()`; `is_admin()` and
   `is_viewer_or_admin()` keep meaning "in your company". The audit log records the company too.
5. [x] **Numbering.** `20261205030000_company_numbering.sql`. `org_counters` and the numbering trigger replace the five sequences; the
   migration starts each counter after the existing company's highest number, so nothing is
   renumbered.
6. [x] **Functions.** `20261205040000_company_functions.sql` (also drops `settings`, and makes
   `create_organization`). Every RPC and view checked for company: they find rows only in the
   caller's company, `org_today()` and the other settings read the caller's company (or, for the
   two public functions, the asset's company). `get_public_asset` returns the asset's company
   branding.
7. [x] **Storage** policies and paths (decision 9); the app uploads to the new paths.
   `20261205050000_company_storage.sql`.
8. [x] **App.** Few changes, because RLS does the filtering: the sign-in and QR pages' branding
   (decision 10), the cache is cleared on sign-out so nothing of one company shows to the next
   person on the same laptop, Settings reads the moved keys, and `useOrg()` reads the user's own
   company.
9. [x] **API tests.** `npm run test:rls` gains a second company's admin and viewer
   (`TEST_B_ADMIN_*`, `TEST_B_VIEWER_*` in `.env.test.local`) and checks the wall through the real
   API; `npm run smoke` unchanged (logged out still sees nothing). Smoke needed two small
   updates all the same: the `settings` table is gone, and the QR lookup now carries the
   company's branding (decision 10).
10. [x] **Upgrade check.** Load the local example (seed plus `supabase/demo.sql`) on the phase 1
    schema, run the phase 2 migrations, and check that row counts, numbers, tags, photos and every
    screen are the same; a short note in `docs/SELF_HOST.md` on upgrading a copy. Done: every
    table identical, the reminder window and QR limits carried over, CHG numbering carried on
    from the last number, and an old-path photo still readable.
11. [x] **Docs.** SCHEMA, CLAUDE.md / AGENTS.md (the "one company" lines and the RLS checklist
    above), README roadmap; build plan ticked.

## Not in phase 2
- A sign-up page or anything that creates companies from the app (phase 3 wizard, phase 5 demo).
- One person in several companies, or a company switcher (decision 1).
- Moving old photo files to the new paths (they keep working, decision 9).
- Any cloud Supabase project: phase 2 runs on the local Supabase and in CI only.

**For phase 5 (scale):** `categories`, `departments` and `accessory_types` still have `smallint`
ids (at most 32,767 rows each across the whole database). That is plenty for self-hosted copies,
but a public demo making a sandbox company per visitor (21 categories each) would run out after
about 1,500 sandboxes. Phase 5 should widen them to `integer` (or clear old sandboxes) first.

---

## Phase 3 goal (plan approved 05/12/2026)

**A new company gets from "empty SAN" to "our equipment is in" in one sitting, without help and
without retyping its spreadsheet.** Today a new admin lands on an empty dashboard, has to find
Settings → Company, edit 21 categories that may not fit them, and can only import a workbook laid
out exactly like the one SAN was built from. Phase 3 adds three things:

1. a **setup wizard** the admin sees until setup is finished;
2. **industry templates**, so the starting lists fit a school or a clinic, not just an office;
3. **Excel column matching**, so any reasonable spreadsheet of assets and people comes in.

This is for every self-hosted copy now, and it is what phase 5's demo sandboxes will start
from. Phase 3 builds on phase 2 (PR "Phase 2: many companies in one database"): it should be
merged first.

**Phase 3 is done when:**
- [x] A new admin who signs in to a company whose setup isn't finished is taken through the
      wizard; every step has sensible defaults, can be skipped, and is saved as they go, so
      closing the browser half-way loses nothing. Viewers never see it.
- [x] Copies that already hold data (every phase 1 or 2 database) never see the wizard.
- [x] Picking a template sets up its categories, accessory types and suggested departments in
      one click, and picking another one later adds without breaking anything already used.
- [x] A workbook with its own sheet and column names (for example "S/N", "Item type", "Given
      to", "Working") imports its assets and people after matching columns and values on one
      screen, with nothing silently dropped: every unmatched column ends up in Notes.
- [x] The old fixed layout still imports exactly as before (it becomes a saved matching).
- [x] Lint, unit tests, build, every SQL suite (`tenancy.sql` included), `npm run test:rls`
      and the leak scan pass, locally and in CI.

---

## Decisions in phase 3 (please confirm or change)

**Setup wizard**

1. **When it shows.** A new column `organizations.setup_completed_at`. While it is null, an
   admin is sent to `/setup` after signing in (they can leave with "Finish later" and come back
   from the dashboard's banner); viewers see the normal app with a line saying IT is still
   setting SAN up. The phase 3 migration fills it for every company that already has an asset
   or a person, so existing copies are never interrupted.
2. **The steps**, each one screen, phone-friendly, each saved when you press Next:
   1. *Your company*: name, short name, company code (suggested from the name: "Harbour Line
      Logistics" → `HLL`, checked to be free), colour and logo.
   2. *Where you are*: currency, timezone and date format, guessed from the browser (a laptop
      in Colombo gets LKR, Asia/Colombo, DD/MM/YYYY), and how staff are identified.
   3. *What kind of place*: the industry template (decision 4), shown as cards.
   4. *Your lists*: the template's categories and departments as tick-boxes, already ticked;
      untick what you don't have, add a missing one by typing its name (the prefix is
      suggested). Accessory types the same way.
   5. *Bring your data in*: import a spreadsheet (decisions 7–12), download SAN's own blank
      workbook to fill in (decision 13), or start empty.
   6. *Done*: a short checklist of what is next (print labels, add your viewers) and a link to
      `USER_GUIDE.md`.
3. **It reuses the Settings forms and checks**, laid out one per screen, so there's one place
   each rule lives (`companySchema`, `categoryDraft`, the database triggers). Everything the
   wizard sets stays editable in Settings afterwards, except the company code once there are
   assets (as now).

**Industry templates**

4. **Five templates plus "Blank":**

   | Template | Categories beyond the office basics | Departments suggested | Accessories |
   |---|---|---|---|
   | Office / BPO (today's list) | (the 20 IT categories and Air Conditioner) | Admin, Finance, HR, IT, Operations, Sales | Charger, Mouse, Mouse pad, Bag, Keyboard |
   | School | Projector, Smart Board, Tablet, Chromebook, Lab Equipment | Admin, Primary, Secondary, Science Lab, Library, IT | Charger, Case, Stylus, Headphones |
   | Clinic | Medical Device (custom fields: last calibrated, calibration due), Tablet, Label Printer | Reception, Consultation, Pharmacy, Lab, Admin | Charger, Case |
   | Retail shop | POS Terminal, Barcode Scanner, Receipt Printer, Cash Drawer, Tablet | Shop Floor, Stores, Office | Charger, Cable |
   | Restaurant / hotel | POS Terminal, Kitchen Display, Receipt Printer, Tablet, Refrigeration (service every 90 days) | Front of House, Kitchen, Rooms, Office | Charger, Case |
   | Blank | Other only | none | none |

   Each also keeps the common office categories that fit it (Laptop, Desktop, Monitor, Printer,
   Router, Switch, UPS, Mobile Phone, Other...). These lists are a starting point for you to
   change in this review.
5. **Templates live in SQL**, as one admin-only function `apply_template(p_key text)`, with the
   lists inside it. The rules stay in SQL, the wizard and phase 5's sandboxes call the same
   thing, and `tenancy.sql` can check it stays inside the caller's company.
   `create_organization` gains an optional `p_template` (default `office`, today's list).
6. **Applying a template only adds.** Categories, departments and accessory types that already
   exist (by name, or by prefix for categories) are left alone; nothing is deleted (domain rule
   4). Unticking something in the wizard sets it inactive (`is_active = false`), which hides it
   from the pick-lists, and only if no asset or person uses it.

**Excel column matching**

7. **One matching screen per sheet.** After picking the file, the admin says which sheet holds
   assets and which holds people (guessed from the sheet names and headers; either may be
   "none"). For each SAN field (tag, category, make, model, serial, status, condition, holder,
   department, purchase date, price, supplier, warranty, notes...) a drop-down lists the
   sheet's columns. It is pre-filled by matching header names against a list of common
   synonyms ("S/N", "Serial No." and "Serial" all mean serial number), so most of the time the
   admin just checks it. A sample of the first five rows is shown beside each match.
8. **Values are matched too.** For the columns with fixed choices (status, condition,
   category, department), every distinct value the sheet uses that SAN doesn't know gets a
   drop-down: "Working" → In Use, "Broken" → Faulty, "Lap top" → Laptop, an unknown department
   → create it, or Common. One choice covers every row with that value.
9. **Nothing is dropped.** Every column not matched to a field is added to the asset's (or
   person's) Notes as `Header: value`, and the preview says so. Anything the admin really
   doesn't want, they can mark "ignore" once.
10. **Tags.** If the sheet's tags already look like SAN tags with this company's code, they are
    kept, as today. Otherwise SAN gives each asset a new tag (`<CODE>-<PREFIX>-001`...) and
    keeps the old one in a new column, `assets.old_tag`. It's shown on the asset page and found
    by the asset search, so someone holding an old sticker can still look an item up. New labels
    get printed anyway.
11. **People need their staff ID** (it is how SAN tells two people with the same name apart).
    If a person row has no ID, the preview lists those rows; the admin can type the missing
    IDs there or skip those people, and their assets then come in unassigned (Spare), with a
    warning. No ID is made up.
12. **Matchings are remembered per company**, in a small table
    `import_mappings (organization_id, name, header_signature, mapping jsonb)`. It holds column
    and value choices only, never row data. The next file with the same headers is matched
    automatically. The current fixed layout ships as a built-in matching ("SAN workbook"), so
    nothing about today's import is lost.
13. **SAN's own blank workbook.** A "Download a blank workbook" button makes an `.xlsx` (with
    `exceljs`, already lazy-loaded on these pages) with SAN's columns and drop-down lists of the
    company's own categories, departments, statuses and conditions. A company that would rather
    fill in a sheet than a screen gets one that imports with no matching at all.
14. **The import stays one transaction through `import_workbook`.** The matching runs in the
    browser and produces the same payload as today, plus `old_tag` (decision 10) and optional
    per-asset notes; the function is extended, not replaced. Change Log and fault history from
    another company's sheet are not matched in phase 3 (decision 9 keeps their text in Notes if
    they're columns of the asset sheet). Only the "SAN workbook" matching brings Change Log,
    Fault Log and stock sheets in, as today.

No new dependencies: matching headers is a small synonyms list and text normalising, written
and unit-tested here.

---

## Phase 3 steps

Each step is one commit (or a small run) with lint, tests and build green; any migration gets
`docs/SCHEMA.md` and the generated types in the same commit, and the RLS checklist is run.

1. [x] **Schema.** `organizations.setup_completed_at` (filled for companies with data),
   `assets.old_tag` (searchable, never unique), `import_mappings` with RLS (admin of the company
   reads and writes, viewers nothing) and its `tenancy.sql` checks.
2. [x] **Templates.** `apply_template(p_key)` and `create_organization(..., p_template)`; SQL
   suite `templates.sql`: each template's lists, re-applying adds nothing twice, a used
   category is never made inactive, admin only, own company only.
3. [x] **Wizard shell.** `/setup` route, the redirect for admins while setup isn't finished,
   the banner, "Finish later", viewers' line; steps 1–2 (company, where you are) reusing the
   Settings forms; unit tests for the code suggestion and the browser guesses.
4. [x] **Wizard lists.** Steps 3–4 (template cards, tick-box lists) and step 6 (done).
5. [x] **Matching engine** (pure functions in `src/features/import-export/`): header synonyms
   and guessing, value matching, unmatched columns to Notes, new tags with `old_tag`,
   missing-ID rows; the fixed layout re-expressed as the built-in "SAN workbook" matching, with
   the existing `parseWorkbook` tests still passing against it. Fixture: a second generated
   test workbook with a different, fictional layout.
6. [x] **Matching screens.** Sheet picking, column matching with sample rows, value
   matching, the preview (with the missing-ID rows), saving and re-using matchings; the import
   page and wizard step 5 use the same screens.
7. [x] **Blank workbook** download (decision 13), with its round trip tested: a filled-in blank
   workbook imports with no matching.
8. [x] **Docs.** SCHEMA, SELF_HOST step 6 (the wizard replaces most of it), USER_GUIDE, README
   (features and roadmap), and this plan ticked.

**How phase 3 was built, where it differs from the steps above:**
- The SQL suite is `setup.sql` (setup flag, `old_tag`, `import_mappings`, templates and the
  wider import payload), not `templates.sql`.
- The fixed layout is not re-expressed as a saved matching. The import page recognises the SAN
  workbook by its tabs ("Asset Register" with "Change Log" or "Lists") and reads it with the
  existing parser, unchanged; any other file goes to the matching screen. Same result for the
  owner, less code to get wrong.
- The different-layout fixture is built in the tests (`matching.test.ts`), and the round trip
  writes and reads a real `.xlsx` (`blankWorkbook.test.ts`), so no second binary is committed.
- Import is reached from Export to Excel (admin only) and from the wizard, not a new menu item.

## Not in phase 3
- Signing up or creating a company from the app: `create_organization` stays SQL-only until
  phase 5's demo.
- Features on or off, and your own wording for documents and labels (phase 4).
- CSV, Google Sheets or `.xls` files: save as `.xlsx` first.
- Matching Change Log or fault history from other layouts (decision 14).
- Importing photos.

---

## Phase 4 goal (plan approved 07/12/2026)

**A company sees only the parts of SAN it uses, in its own words.** Today every copy shows
faults, service jobs, stock, handover forms and photos whether it wants them or not, and every
screen says "In Use", "Spare" and "Department" even where a school would say "Issued", "In store"
and "Class". Phase 4 adds two things, both in Settings and both with no code change:

1. **Features on or off**: each optional part of SAN can be turned off, and comes back with its
   data intact when it's turned on again;
2. **Your own wording**: the labels for status, condition and fault status, the word for a
   department, and the fixed sentences on the printed documents and the QR label.

**Phase 4 is done when:**
- [x] Turning a feature off removes it from the menu, Home, the asset and person pages, Excel
      export and the setup wizard, and nothing about it shows anywhere. Its data is kept, never
      deleted: turning it back on shows everything as it was.
- [x] With QR reports off, the public page says "Report problems to IT directly" and
      `submit_fault_report` refuses, enforced in SQL, not just hidden.
- [x] Renaming a status (for example In Use → Issued) changes it on every screen, badge, filter,
      printout and Excel export. Excel import accepts both the company's word and SAN's default.
- [x] Renaming "Department" (for example to "Class") changes the word everywhere it's shown.
- [x] The leaver clearance sheet, the QR label line and the public report page's sentences come
      from the company settings, like the handover form already does.
- [x] Lint, unit tests, build, every SQL suite (`tenancy.sql` included), `npm run test:rls`
      and the leak scan pass, locally and in CI.

---

## Decisions in phase 4 (please confirm or change)

1. **Six switches, all on by default**, in a new tab Settings → Features:

   | Switch | When off |
   |---|---|
   | Faults | No Faults page, no Log a fault, no open-faults count or reminders on Home. QR reports go off too. |
   | QR fault reports (needs Faults) | The public page shows tag and model and "Report problems to IT directly"; labels say "Asset of <company>" instead of "Scan to report a problem". |
   | Service jobs | No Service jobs page, no "service due" reminders, no service interval on categories. |
   | Stock (consumables) | No Stock page; accessory types lose their stock link on screen, and ticking one at issue or return moves no stock. |
   | Handover forms | Issue, Return and Transfer don't offer the HO form; Change Log rows simply have no form. |
   | Photos | No photo buttons on assets or the public report page. |

   Assets, people, issue/return/transfer, the Change Log, departments, accessories, labels,
   reports and Excel are the core and can't be turned off.
2. **Stored as plain boolean columns on `organizations`** (`feature_faults`, `feature_qr_reports`,
   `feature_service`, `feature_stock`, `feature_handover`, `feature_photos`), not one jsonb blob:
   each is checked by Postgres, typed in `database.types.ts`, and readable in SQL with no
   parsing. A check keeps `feature_qr_reports` off while `feature_faults` is off.
3. **Off means hidden, never deleted.** No data is removed or changed when a switch flips. The
   rules that must hold whatever the screen shows are enforced in SQL:
   - `get_public_asset` and `submit_fault_report` respect QR reports (and the photo switch for
     the report photo), because that's the public, logged-out surface;
   - `issue_assets` / `return_assets` move no stock when Stock is off;
   - writes to a feature that's off are refused with "Turn on <feature> in Settings first", so
     an old open tab can't write to a hidden part: `record_service_job` checks its switch, and a
     trigger does the same for the direct inserts (new rows in `fault_log`, `stock_movements`,
     `photos`); issuing with "make a handover form" ticked is refused when forms are off.
   Viewers still can't change anything; only the admin flips switches.
4. **Routes of a feature that's off show one line** ("Service jobs are turned off. The admin
   can turn them on in Settings → Features.") instead of a 404, so an old bookmark explains
   itself.
5. **The wizard asks once.** A new step after "What kind of place" ("What do you need?") with the
   six switches. Templates pick sensible defaults (Retail: no service jobs; Hospitality: all
   on; Blank: faults and photos only), changeable on the spot.
6. **Your own labels for three lists**: asset status, condition and fault status. Codes in the
   database never change; the company's word is only what's shown. Stored as
   `organizations.labels jsonb`, `{ "status": { "in_use": "Issued" }, "condition": {...},
   "fault_status": {...} }`, with only the renamed ones present. A check limits keys to the real
   codes and each label to 1–30 characters; two codes in a list can't share a label.
7. **Change Log types keep SAN's words.** They're history: a "Received (New)" row from last year
   shouldn't change its name. Leave them out of renaming. (Say if you want them in.) The same
   goes for the text SQL already wrote into old rows (`_status_label` in "Status Changed"
   reasons): new rows use the company's word, old ones keep theirs.
8. **The word for "Department"**, singular and plural (`department_word`, default
   "Department" / "Departments"): a school says Class, a clinic Ward, a shop Branch. "Common"
   (no department) stays.
9. **Document and label wording**, next to the handover wording in Settings → Company:
   - leaver clearance sheet: its title and its sign-off sentences (`clearance_title`,
     `clearance_acknowledgement text[]`, same limits as the handover's);
   - the line under the QR code (`label_line`, 1–40 characters, default "Scan to report a
     problem");
   - the public page's thank-you line (`report_thanks`, default "Thank you. IT has been told.").
10. **One place reads the words.** `src/lib/constants.ts` keeps SAN's defaults; a small
    `src/lib/labels.ts` (`statusLabel(code)`, `conditionLabel`, `faultStatusLabel`,
    `departmentWord()`) merges the company's overrides from `orgSettings()`, the way dates and
    money already work. Screens call it instead of the `*_LABELS` maps directly; a unit test
    fails if a screen imports the raw maps.
11. **Excel follows the company's words.** Export writes the company's labels. Import (the SAN
    workbook and the matching screen) accepts the company's words, SAN's defaults and the
    everyday synonyms, so a file exported before a rename still imports.
12. **The public report page stays minimal.** Only `label_line`, `report_thanks` and the QR
    switch reach it, through `get_public_asset`'s reply; `get_branding` doesn't grow.

No new dependencies.

---

## Phase 4 steps

Each step is one commit (or a small run) with lint, tests and build green; any migration gets
`docs/SCHEMA.md` and the generated types in the same commit, and the RLS checklist is run.

1. [x] **Schema.** The six `feature_*` columns, `labels jsonb`, `department_word`,
   `department_word_plural`, `clearance_title`, `clearance_acknowledgement`, `label_line`,
   `report_thanks`, with checks and grants; SQL suite `features.sql`: checks, only the admin
   changes them, another company's switches don't matter.
2. [x] **Rules in SQL.** The public functions, stock moves and write RPCs respect the switches
   (decision 3); `features.sql` covers each one, `tenancy.sql` stays green.
3. [x] **Features in the app.** `useFeature(name)`, menu, Home, asset and person pages, issue /
   return / transfer, Excel export, the "turned off" route line; Settings → Features tab; unit
   tests for the menu and Home with switches off.
4. [x] **Wizard step** "What do you need?" with template defaults.
5. [x] **Labels.** `src/lib/labels.ts`, every screen moved to it, the guard test; Settings →
   Wording tab for status, condition, fault status and the department word, with a preview.
6. [x] **Documents and the public page.** Clearance sheet, QR label line, thank-you line;
   print pages read them.
7. [x] **Excel.** Export in the company's words; both imports accept company words and
   defaults; round-trip test with a renamed status.
8. [x] **Docs.** SCHEMA, USER_GUIDE (what viewers see when something is off), SELF_HOST step 6,
   README (features and roadmap), and this plan ticked.

**How phase 4 was built, where it differs from the steps above:**
- One guard trigger (`feature_guard`) on the five tables of the optional parts refuses new rows
  in a part that's off, instead of a check inside each write function; `record_service_job`, a
  fault at return and a form at issue / return / transfer are refused through it.
- `useFeatures()` (all six at once) instead of `useFeature(name)`; `FeatureRoute` wraps the
  routes of faults, service jobs, stock and the handover print page.
- `get_public_asset` returns `qr_reports`, `photos` and `report_thanks`; `label_line` stays
  off the public page (it is printed on the label, signed in).
- The default clearance wording is what the sheet printed before ("IT Clearance: leaving the
  company" and its one instruction), so nothing changes until a company edits it.
- New "Status Changed" rows use the company's word (`_status_label` reads `organizations.labels`);
  old rows keep theirs.
- With faults off, the phone bar gives Faults' place to People (admin) or Reports (viewer).

## Not in phase 4
- Renaming Change Log types (decision 7) or the role names Admin / Viewer.
- Translating SAN into another language: wording is per word, not a language pack.
- Features per user or per department: switches are per company.
- New features (contracts, licences, check-in reminders by email): SAN still sends no email.
- The public demo and sandboxes (phase 5).

---

## Phase 5 goal (approved 07/12/2026)

**Anyone can try SAN in a minute, without an account, and see why it exists.** Today trying SAN
means cloning the repo and running Docker. Phase 5 adds:

1. **A public demo:** one button gives each visitor their own sandbox company, filled with
   made-up equipment and people, where they are the admin. Nobody sees anyone else's sandbox,
   and sandboxes clean themselves up.
2. **A case-study page:** a short public page on where SAN came from (an IT team replacing an
   Excel workbook and a paper form) and what it does.

The demo is the same code as every self-hosted copy, switched on by one database setting and
one build setting. A self-hosted copy never shows a demo button and can't make sandboxes.

**Phase 5 is done when:**
- [x] "Try the demo" on the sign-in page of the demo build makes a sandbox company and opens it,
      signed in, in a few seconds, with no email, password or card.
- [x] A visitor is the admin of their sandbox and of nothing else; `tenancy.sql` and a new
      `demo.sql` suite prove a sandbox can't read or change another sandbox or a real company.
- [x] In a copy where the demo is off (every self-hosted copy), no demo button shows and the
      sandbox function refuses, enforced in SQL.
- [x] Sandboxes older than 24 hours are removed with everything in them, and there's a ceiling
      on how many can be made per hour and how many exist at once.
- [x] The case-study page is public, plain and has no Phoenix data: no names, numbers or
      screenshots from it.
- [ ] Lint, unit tests, build, every SQL suite, `npm run test:rls` and the leak scan pass,
      locally and in CI.

---

## Decisions in phase 5 (please confirm or change)

1. **Everything is built and tested on the local Supabase and in CI.** Putting the demo online
   needs a cloud Supabase project and a static host; the plan ends with a checklist for you to
   do that (`docs/DEMO.md`). I don't create or touch any cloud project or hosting.
   - Your current Supabase account's two free projects are Phoenix's, so the demo needs a
     **separate free Supabase account** (no card). Hosting is a second free Cloudflare Pages (or
     Netlify) site from the same repo.
2. **Visitors sign in with Supabase's anonymous sign-in** (built in, free, no email, rate-limited
   per IP by Supabase). It is off in every copy unless turned on; only the demo project turns it
   on. The visitor's browser keeps the session, so coming back the same day reopens their sandbox.
3. **The demo is switched on in two places, both off by default:**
   - in the database, a one-row `instance_settings` table (`demo_enabled`, set only in the SQL
     editor, never from the app); `start_demo()` refuses when it's off;
   - in the build, `VITE_DEMO=true`, which shows the demo button and banner.
   Either one alone does nothing.
4. **`start_demo(p_kind)`** (security definer) makes the sandbox in one transaction:
   - refuses unless the caller is an anonymous user with no profile yet, and the demo is on;
   - refuses past the ceilings: 60 new sandboxes an hour and 300 at once (settings in
     `instance_settings`);
   - calls `create_organization` (code `DM` + 3 letters, name "Demo company"), makes the
     caller its admin, marks the company `is_sandbox` with `expires_at = now() + 24h`;
   - `p_kind = 'filled'` loads the made-up example data (the same people and assets as
     `supabase/demo.sql`, moved into a function so both share it), setup marked done;
     `p_kind = 'empty'` starts at the setup wizard, to try setup and import.
5. **Two buttons:** "Explore a filled-in company" and "Start empty and set it up".
6. **A banner on every demo screen:** "Demo company: made-up data, removed after 24 hours. Don't
   enter real names or ID numbers." with a "Start over" link (a fresh sandbox).
7. **"View as a manager"** in the demo banner switches the visitor between admin and viewer in
   their own sandbox (`set_demo_role`, sandbox only), so they can see what managers and HR see.
8. **Photos are off in sandboxes** (the phase 4 switch), so the free 1 GB of storage can't be
   filled. The visitor can't turn them on: in a sandbox the photos switch is locked off in SQL.
   Logo upload is off too.
9. **Cleanup** is `purge_demo_sandboxes()`, run hourly by `pg_cron` (included in Supabase's free
   plan). It deletes expired sandbox companies with all their rows and the anonymous users.
   - This is the **one place SAN deletes data**, so it is fenced: it touches only rows of
     companies with `is_sandbox = true` and `expires_at` in the past, and refuses unless the
     demo is on. A real company can't be marked a sandbox from the app. (Please confirm this
     exception to "never delete".)
10. **Widen the small ids first.** `categories`, `departments` and `accessory_types` have
    `smallint` ids (32,767 rows across the database); a sandbox uses about 30, so a busy demo
    would run out. They become `integer`, with their foreign keys, in a migration of their own.
11. **The case-study page** is `/about`, public in every build, linked from the sign-in page:
    the problem (hand-filled Excel and a paper handover form), what SAN changed (less typing,
    QR labels, one log that can't disagree with the asset), how it's built, and links to the
    demo and the repo. It says SAN started inside a real company's IT team **without naming
    it**, and uses no figures or screenshots from there. Screenshots come from the demo's
    made-up data. (If you want Phoenix named, say so and give me the exact wording.)
12. **The demo project's QR links** point at the demo site, and the public report page works on
    sandbox assets like on real ones, under the same rate limits.

No new dependencies.

---

## Phase 5 steps

Each step is one commit (or a small run) with lint, tests and build green; any migration gets
`docs/SCHEMA.md` and the generated types in the same commit, and the RLS checklist is run.

1. [x] **Wider ids.** `categories`, `departments`, `accessory_types` (and every column pointing
   at them) from `smallint` to `integer`; all suites green.
2. [x] **Instance settings and sandboxes.** `instance_settings`, `organizations.is_sandbox` and
   `expires_at`, the example data as a function, `start_demo`, `set_demo_role`, the locks
   (photos, logo); SQL suite `demo.sql`; `tenancy.sql` gains two sandboxes.
3. [x] **Cleanup.** `purge_demo_sandboxes()` and its `pg_cron` schedule (only when the demo is
   on); `demo.sql` proves it removes only expired sandboxes, with their users and rows.
4. [x] **Demo in the app.** `VITE_DEMO`, the two buttons on the sign-in page, anonymous sign-in,
   the banner with "Start over" and "View as a manager"; local Supabase config turns anonymous
   sign-in on for development only; unit tests.
5. [x] **Case-study page** `/about`, linked from the sign-in page and the README.
6. [x] **Docs.** `docs/DEMO.md` (the cloud checklist: new Supabase account and project,
   migrations, `demo_enabled`, anonymous sign-in, pg_cron, Cloudflare Pages with `VITE_DEMO`),
   SCHEMA, README (features, roadmap, demo link placeholder), this plan ticked. `npm run smoke`
   gained `SMOKE_DEMO=1` for the demo project, whose sign-ups must stay on for anonymous visitors
   (every other provider off instead), and its tag-lookup allow-list now has the phase 4 report
   switches (`qr_reports`, `photos`, `report_thanks`).
7. [ ] **You:** follow `docs/DEMO.md` to put it online, then `npm run smoke` against it. I can
   walk you through it, but I won't sign in to or change any cloud account.

## Not in phase 5
- Sign-up for real companies, billing or hosting other companies' real data: real companies
  still run their own copy.
- Email of any kind.
- Keeping a sandbox past 24 hours, or turning a sandbox into a real company.
- A marketing site beyond the one case-study page.

---

# Specs carried over from Phoenix

## Spec: handover form print page (`/print/handover/:formNo`)

A4 portrait, matching the company's paper form, with everything pre-filled from the data:

1. **Header:**
   - The company name and "IT Equipment Handover Form" (both settings from step 3)
   - Form No `HO-0001` and Date (DD/MM/YYYY)
2. **Purpose:** ☐ Issue to employee ☐ Return to IT ☐ Transfer to another employee. The right box is
   ticked.
3. **Employee details** (two-column grid): Employee name, staff ID (NID today), Department,
   Designation, Contact no. (Contact no. spans the row; there is no Location / desk.)
4. **Equipment table:**
   - columns: #, Asset Tag, Item (category), Make / Model, Serial No., Condition, Accessories
     included
   - at least 6 rows, more if needed
5. **Employee acknowledgement.** Phoenix's wording, the default until step 3 makes it a
   setting:
   - I have received the items listed above in the condition stated, and I have checked that they
     work.
   - I will use them for company work only, keep them secure, and not lend them to anyone.
   - I will not install unapproved software, remove asset labels, or open or modify the hardware.
   - I will report any fault, damage, loss or theft to IT on the same day.
   - I will return every item and accessory when I leave the company, change role, or when IT asks
     for it.
6. **On return: IT use only.**
   - Condition on return: ☐ Good ☐ Damaged ☐ Items missing
   - Data backed up / device reset: ☐ Yes ☐ Not needed
   - Remarks / missing items
   - Pre-tick and pre-fill these when the purpose is Return.
7. **Signatures:** three columns (Employee | IT (issued / received by) | Head of Department), each
   with Name, Signature and Date lines.
8. **Footer:** "Original → IT file. Copy → employee." Drop the old "record the Form No in the Change
   Log" line; that now happens automatically.

## Spec: QR labels (`/print/labels`)

- The QR encodes `${VITE_PUBLIC_APP_URL}/a/<asset_tag>`. Use the tag only; never the NID or a name.
- Label text: the tag in large bold monospace, the company's short name and "IT", and "Scan to report a problem".
- Layout: grid on an A4 sticker sheet. One label size (50 × 25 mm).

## RLS checklist (run after every phase that touches SQL)

1. **Logged out (publishable key only):** a select on every table and view returns no rows. Only
   `get_public_asset`, `submit_fault_report`, `ping` and `get_branding` can be called, and
   `submit_fault_report` only by them (a logged-in viewer is refused).
2. **Viewer:** can read everything. Every insert, update and delete fails, and every write RPC raises
   `not allowed`.
3. **Admin:** a direct update of `assets.status` or `assigned_employee_id` fails (guard trigger). The
   same change through the RPC works and writes a Change Log row.
4. **Logged in with no profile row:** sees nothing.
   **Audit log:** a viewer reads no rows of `audit_log`; the admin reads them but cannot write,
   change or delete any.
5. **Logged out:** `submit_fault_report` called more than the rate limit allows for one asset within
   an hour gets refused.
6. **Two companies (since phase 2):** company B's admin and viewer read none of company A's rows
   in any table, view or storage path; every write that names A's company or A's rows, and every
   RPC given A's ids, is refused ("Unknown ..."); nobody can call `create_organization` through
   the API. `supabase/tests/tenancy.sql` also checks that every table has a not-null
   `organization_id` and policies that use `current_org_id()`.

`supabase/tests/import.sql` covers the import the same way. Both checks are automated:
`supabase/tests/rls.sql` (run with psql as `postgres`) and `npm run test:rls`
(`supabase/tests/rls.api.test.ts`, through the real API as the `TEST_*` accounts in
`.env.test.local`; check 6 needs the `TEST_B_ADMIN_*` and `TEST_B_VIEWER_*` accounts of a
second company, and is skipped without them). Extend both as each phase adds tables.
