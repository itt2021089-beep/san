# SAN

IT and asset inventory web app for small companies. It replaces an Excel workbook filled in by
hand and a paper IT equipment handover form. SAN grew out of Phoenix Inventory, which runs at
Phoenix BPO Solutions; this repo holds no Phoenix data and must never get any.

- One IT admin edits data.
- Managers and HR can view everything but change nothing.
- Staff have no login. They scan the QR label on an item to report a fault.

Everything company-specific (name, logo, colour, company code, currency, timezone, date format,
staff ID type, handover wording) is a setting in the `organizations` table, edited in
Settings → Company. Never hard-code a company's details in code or SQL.

One database can hold many companies (phase 2), each walled off from the others: every table has
an `organization_id`, and RLS lets a user see and change only their own company's rows
(`current_org_id()`, from `profiles.organization_id`). A real company still runs its own copy,
with one company in it.

Read `docs/SCHEMA.md` before any database work. Read `docs/BUILD_PLAN.md` before starting or
finishing a phase, and tick off finished tasks there. `docs/SELF_HOST.md` is how a company runs
its own copy.

## The goal: less typing than Excel

Filling in an Excel sheet by hand is exhausting, and SAN exists to stop that. Every screen should
remove keystrokes:
- pick from lists
- default sensibly (today's date, the employee's department, the last known condition)
- offer bulk actions and "duplicate this item"
- use QR links instead of typed tags

If a feature adds typing without saving more elsewhere, raise it before building it.

## Stack (ask before changing any of it)

- **Frontend:** Vite + React + TypeScript, React Router, TanStack Query, react-hook-form + zod,
  Tailwind CSS + shadcn/ui. Installable PWA via `vite-plugin-pwa`, so it can be installed on a
  laptop like a desktop app.
- **Backend:** Supabase (Postgres, Auth, Storage) and no custom server. Business rules live in SQL:
  RLS policies, triggers and RPC functions.
- **Libraries:**
  - `@supabase/supabase-js` v2
  - `exceljs` for import/export, lazy-loaded on those pages only
  - `qrcode` for labels
  - `browser-image-compression` for photos
- **Hosting:** any static host. The SPA fallback lives in `public/_redirects`
  (`/*  /index.html  200`, read by Cloudflare Pages and Netlify).
- **Development** runs against the local Supabase in Docker (`npx supabase start`). Don't link the
  Supabase CLI to a cloud project from this repo unless the owner asks.
- **Budget is zero.** Never add a paid service, or anything that needs a credit card.

## Commands

```bash
npm run dev      # local app at http://localhost:5173, using the Supabase in .env.local
npm run build    # production build into dist/
npm run lint
npm test         # Vitest

npx supabase start                         # local Supabase in Docker, with supabase/seed.sql
npx supabase db reset                      # rebuild the local database from the migrations and seed
npx supabase migration new <name>          # creates supabase/migrations/<timestamp>_<name>.sql
npm run gen:types                          # regenerate src/lib/database.types.ts from the local database
npm run test:rls                           # RLS checklist through the real API (TEST_* accounts)
npm run smoke                              # read-only check of a live project as a logged-out visitor
npm run backup                             # encrypted dump, needs SUPABASE_DB_URL + BACKUP_PASSPHRASE (docs/RESTORE.md)
```

- `.env.local` (gitignored) holds `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY`,
  `VITE_PUBLIC_APP_URL` (the deployed URL, used inside QR codes) and, optionally,
  `VITE_APP_NAME` (the app's own name in the browser tab and when installed; SAN by default).
- `.env.example` is committed with the names only, no values.
- Use `npm run gen:types`, not a `>` redirect typed into PowerShell: PowerShell writes UTF-16, which
  git treats as binary. `src/lib/database.types.ts` is generated, so app-level types go in
  `src/lib/db.ts`.

## Users and roles

| Role | Who | Can |
|---|---|---|
| `admin` | The IT person | Everything |
| `viewer` | Managers, HR | Read everything (staff IDs included), print reports and leaver clearance sheets. No writes. |
| (no login) | Staff | Open `/a/<asset_tag>` from a QR label and submit a fault report. Read nothing. |

- **Accounts:** created by hand in the Supabase dashboard (Authentication → Users → Add user,
  auto-confirm). A `profiles` row then sets the role and, when the database holds more than
  one company, the company (`organization_id`). Public sign-ups are disabled.
- **No email flows** (password reset, magic links, invites). Supabase's default email sender only
  reaches project team members and is capped at a few emails an hour. The admin resets passwords
  in the dashboard.
- **No profile, no access:** a logged-in user without a `profiles` row sees an "ask IT for access"
  screen and nothing else.

## Vocabulary (keep the words people already use in Excel)

- **Asset tag:** `<COMPANY>-<PREFIX>-<NNN>`, for example `ACM-LAP-001`.
  - The company code is 2 to 5 capital letters, set in Settings → Company and locked once the
    first asset exists, because tags are printed on labels.
  - Each category has a 3-uppercase-letter prefix. Numbers are never reused.
- **Asset status:** In Use, Spare, Under Repair, Faulty, Lost / Stolen, Retired, Disposed.
  Spare means "ready to issue", which is the spare pool. "Active" means not Retired or Disposed.
- **Condition:** New, Good, Fair, Poor, Damaged.
- **Change Log types:** Received (New), Issued, Returned, Reassigned, Location Changed (imported
  old rows only), Sent for Repair, Back from Repair, Upgraded, Part Replaced, OS Reinstalled,
  Retired, Disposed, Department Changed, Status Changed, Accessories Changed.
- **Fault status:** Open, In Progress, With Vendor, Closed.
- **Departments:** each company's own list (Settings → Departments). Shared areas such as a
  meeting room have no department and show as "Common".
- **Display numbers:** `CHG-0001` (change log), `FLT-0001` (fault), `HO-0001` (handover form),
  `SRV-0001` (service job), `CON-001` (consumable).
- **Codes vs labels:** the database stores codes (`in_use`, `lost_stolen`, ...). They map to the
  labels above in one place, `src/lib/constants.ts`. Excel import and export use the labels.
- **Staff ID:** staff are identified by one ID number, stored in `employees.staff_id`. Its type
  is a company setting: Sri Lankan NIC, employee number, passport number or free text. The label
  on screen follows the type (NIC, Employee no, Passport no, Staff ID); `src/lib/staffId.ts` and
  the `employees_staff_id_check` trigger check it the same way.

## Domain rules

1. **Mice and keyboards are not assets.** They're accessories ticked when a laptop or desktop is
   issued ("gave a mouse with the laptop").
   - The accessory types are Charger, Mouse, Mouse pad, Bag and Keyboard, and the admin can edit
     the list.
   - An accessory type can be linked to a consumable stock item. Ticking it at issue deducts 1 from
     stock, and ticking it as returned adds 1 back.
2. **Tagged assets:** headsets, laptops, desktops, monitors, network gear, AC units and the like
   each get their own row and tag.
3. **Department, not location.**
   - Department is who the asset serves (null means Common).
   - An asset held by someone serves that person's department, and follows it: changing a
     person's department moves everything they hold, with a Department Changed row each.
   - A shared item nobody holds keeps its own department (Change department on the asset page).
     For a shared item's room (the meeting room AC), write it in the asset's Notes.
   - There is no location or desk anywhere, in the schema or on screen.
4. **Never delete.**
   - Assets become Retired or Disposed.
   - Employees are marked Left.
   - Logs are permanent: a mistake is fixed with a correcting entry, not an edit.
   - The UI has no delete button for any of these.
5. **The Change Log and the asset can never disagree.**
   - Every movement of an asset writes a Change Log row.
   - Each action (issue, return, transfer, change status or department, correct accessories, repair,
     retire, dispose) is one SQL function that runs in a transaction.
   - The frontend never updates `assets.status`, `assigned_employee_id` or `department_id`
     directly, and a guard trigger enforces this.
6. **Work on existing assets is a service job, not a new asset type.**
   - Example: "cleaned and repaired the three office ACs", with date, vendor and price. That is
     ONE service job with one line per AC.
   - Each line can set the next due date.
7. **Record each cost in exactly one place.**
   - If a fault is fixed on its own, the cost goes on the fault.
   - If it's fixed as part of a service job, the cost goes on the service line; the fault links to
     that line and keeps cost 0.
8. **A fault records two facts about people:**
   - `reported_by`: who told us.
   - The holder at the time: filled in automatically from the asset's current assignee.
   - There is no "finding" (cause, who was responsible): it was left out to keep the app simple.
9. **Spare pool:** each category has a `min_spares` value. The dashboard warns when the Spare count
   for that category is below it.
10. **No repair-vs-replace flags.** The asset page shows its repair spend so far, and nothing
    more.
11. **Reminders:** warranties ending and services due within 30 days (a setting), or overdue, appear
    on the dashboard.
12. **Handover form:** issue, return and transfer can produce the printable handover form (layout
    in `docs/BUILD_PLAN.md`; title, company line and acknowledgement come from the company
    settings). Its `HO-` number is stored on the related Change Log rows, so nobody has to copy
    it across by hand.

## Security and privacy (non-negotiable)

- **RLS** is enabled on every table and denies by default. Policies use the SQL helpers
  `is_admin()` and `is_viewer_or_admin()`, and every policy on a company table also checks
  `organization_id = current_org_id()`.
- **Views** are created `with (security_invoker = true)` so RLS still applies through them.
- **Write RPCs** are `security definer` with `set search_path = public`, and they check `is_admin()`
  first. Security definer bypasses RLS, so each one also finds rows only in
  `current_org_id()`'s company, and treats another company's id as unknown.
  - The only exceptions are `get_public_asset`, `submit_fault_report`, `ping` and
    `get_branding` (company name, short name, logo and colour only; it takes no input, and
    returns a row only when the database holds exactly one company).
  - Those four validate every input, and `submit_fault_report` is rate-limited.
- **Keys:**
  - The frontend only ever gets `VITE_SUPABASE_URL` and the publishable key (called the anon key in
    older projects).
  - The secret key (service_role) never goes in frontend code, the repo or a chat.
  - Nothing in this app needs the secret key.
- **Staff IDs:**
  - Shown only to admin and viewers.
  - Never in URLs, QR codes, console logs, error messages or the public report page.
  - The public report page shows only tag, category, make and model, plus no employee names at all.
- **Real data:**
  - `data/` (real workbooks, exports, backups) and every `*.xlsx` are gitignored. The only
    spreadsheet in the repo is the generated test fixture.
  - Never commit real staff data. Tests, the seed and screenshots use the fictional example
    company, fake names and fake IDs.
- **Photos:**
  - They go to the private bucket `photos`.
  - They're compressed in the browser (longest side 1600 px, about 200 KB).
  - They're shown through short-lived signed URLs.

## Conventions

- **Database:**
  - snake_case names and plural table names
  - every new table gets `organization_id` (default `_default_org_id()`), two-column foreign
    keys `(organization_id, x_id)`, and policies that check `current_org_id()`;
    `supabase/tests/tenancy.sql` fails otherwise (docs/SCHEMA.md, Companies)
  - `created_at` / `created_by` / `updated_at` on main tables
  - `numeric(12,2)` for money (in the company currency) and `date` for business dates
  - "Today" is `org_today()`, in the company timezone. Never `current_date`, `set timezone` or a
    hard-coded timezone, currency or company code.
- **Migrations:**
  - Schema changes happen only as new files in `supabase/migrations/`. Never edit a migration that
    has already been applied.
  - Regenerate `src/lib/database.types.ts` after each one.
  - Update `docs/SCHEMA.md` in the same commit.
- **Display:**
  - Dates in the company date format (DD/MM/YYYY by default) and timezone, through
    `src/lib/format.ts` (`formatDate`, `todayInOrg()`).
  - Money in the company currency through `src/lib/format.ts` (`LKR 12,500`, `$12,500.00`).
- **UI:**
  - Plain English and the Excel terms.
  - Phone-first for the asset page, issue/return, photos and the public report form.
  - Desktop-friendly tables everywhere else.
  - Every list has search, filters and an export.
- **Code layout:**
  - Features: `src/features/<area>/` (assets, issue, faults, service, stock, people, reports,
    settings, import-export, print, public-report, org).
  - Shared UI: `src/components/`. Helpers: `src/lib/`.
- **Printing:**
  - Dedicated A4 print routes under `/print/...` with print CSS.
  - The browser's Print → Save as PDF produces PDFs. Don't add a PDF library.

## How to work in this repo

- Work one phase at a time from `docs/BUILD_PLAN.md`. Start each phase by presenting a plan, and wait
  for the owner's OK before writing code.
- Work in small steps. After each working step, run `npm run lint && npm test && npm run build` and
  commit with a clear message.
- After any SQL or RLS change, run the RLS checklist in `docs/BUILD_PLAN.md`.
- Ask before:
  - adding a dependency that isn't in the stack above
  - changing the schema in a way `docs/SCHEMA.md` doesn't describe
  - anything that deletes data
  - touching any cloud Supabase project or hosting
- Never delete or overwrite `CLAUDE.md`, `docs/` or `data/`. That includes scaffolding a Vite app
  into this folder: choose "Ignore files and continue", or scaffold elsewhere and move the files in.
