# SAN

**Asset tracking that fits your company.** SAN is an IT and asset inventory web app for small
companies: who holds which laptop, headset or AC unit, faults and repairs, service jobs, stock,
handover forms and QR labels. Staff scan an item's QR label to report a problem, with no login.

**Try it:** the public demo (address to come) gives you a made-up company of your own, with no
account, removed after 24 hours.

It is for a small company (tens of staff, not thousands) with one IT person who keeps the
records, and a boss or HR who want to look things up and print reports without being able to
break anything.

![Home: what needs attention, each category's totals, and each department](docs/screenshots/home.png)

| Assets | An asset and its history |
|---|---|
| ![The asset list with search, filters and statuses](docs/screenshots/assets.png) | ![An asset page: details, its fault with the vendor, and the Change Log](docs/screenshots/asset-page.png) |
| **Issue** | **Settings → Company** |
| ![Issuing a laptop: pick the person, the item and the accessories](docs/screenshots/issue.png) | ![Company settings: name, code, colour, currency, timezone, staff ID type and form wording](docs/screenshots/settings-company.png) |

All screenshots show the fictional example company ("Bluegate Example Ltd" in
`supabase/seed.sql`, with the made-up people and assets of `supabase/demo.sql`), never real data.

## Where it came from

SAN grew out of **Phoenix Inventory**, which I built for Phoenix BPO Solutions, a company of about
30 staff in Sri Lanka, where it is in daily use. There it replaced an Excel workbook that was
filled in by hand, and a paper IT equipment handover form.

The one goal behind every screen was **less typing than Excel**: pick from lists instead of
typing, sensible defaults (today's date, the person's department, the last known condition),
bulk actions, "duplicate this item", and QR links instead of typed asset tags.

SAN is the same app with everything that was Phoenix's (name, logo, tag format, currency,
timezone, ID type, form wording) turned into company settings, so any company can use it. It
contains no Phoenix data.

The short version, for someone who will not read the code, is the case-study page at `/about`
in the app (linked from the sign-in page). It names no company and shows no real data.

## Features

- **Assets** with tags like `ACM-LAP-001`, status (In Use, Spare, Under Repair, Faulty,
  Lost / Stolen, Retired, Disposed), condition, warranty, photos and a full history.
- **Issue, return and transfer** to people, with accessories ticked (charger, mouse, bag...).
  Accessories can be tied to stock, so issuing a mouse takes one out of stock.
- **Printable handover form** for each issue, return or transfer, numbered `HO-0001`, and a
  **leaver clearance sheet** listing everything a person still holds.
- **QR labels** on A4 sticker sheets. Scanning one opens a public report page that shows only the
  tag and model; the report lands in the Faults inbox.
- **Faults** (Open, In Progress, With Vendor, Closed) and **service jobs** (one job, many items,
  one vendor, with the next due date per item).
- **Stock** of consumables, with reorder levels.
- **Home:** one list of what needs attention (faults, warranties ending, services due, spares
  and stock running low), then each category's total, in use and spare, and each department.
- **Setup wizard** for a new copy: company, region (guessed from the browser), a starting
  template (Office, School, Clinic, Retail, Hospitality or Blank), your lists, then your data.
- **Excel import from any layout:** SAN guesses which column is what ("S/N", "Given to",
  "Working?") and which words mean which status, you check it on one screen, and it remembers the
  choices for next time. Columns it has no place for go into Notes, never lost. No spreadsheet?
  Download a blank one with your lists as dropdowns.
- **Excel export** on every list.
- **Only the parts you use:** faults, QR reports, service jobs, stock, handover forms and photos
  can each be turned off in Settings → Features. Off means hidden, never deleted.
- **Your own words:** rename statuses ("Issued" instead of "In Use"), conditions, fault statuses
  and the word for a department (Class, Ward, Branch) in Settings → Wording.
- **Roles:** one admin who edits; viewers who read everything and print, but change nothing.
- **Installable** as an app on a laptop or phone (PWA). Phone-first where IT works on their feet.
- **A public demo mode:** each visitor gets a sandbox company of their own, cleaned up after a
  day. Off in every copy unless switched on in both the database and the build
  ([docs/DEMO.md](docs/DEMO.md)).

## Making it your own

Everything company-specific is in **Settings → Company**, with no code change:

| Setting | Example |
|---|---|
| Name, short name, logo, main colour | Acme Ltd, Acme, your logo, `#1d4ed8` |
| Company code (in every tag, locked after the first asset) | `ACM` → `ACM-LAP-001` |
| Currency | USD → `$12,500.00`; LKR → `LKR 12,500` |
| Timezone and date format | Europe/London, DD/MM/YYYY |
| Staff ID type | Sri Lankan NIC, employee number, passport number or free text |
| Handover form wording | title, company line, acknowledgement sentences |
| Leaver clearance sheet, QR label line, report thank-you line | "Leaving checklist", "Property of Acme IT" |

Settings → Features turns optional parts on or off, and Settings → Wording holds your own words
for statuses, conditions, fault statuses and departments. Departments, categories (with their
tag prefix and minimum spares), accessory types and vendors are lists you edit in the other
Settings tabs, and stock items live on the Stock page.

## How it is built

There is no custom server. The React app talks straight to Supabase, so the database itself has
to enforce every rule:

- **Business rules in SQL.** Each action (issue, return, transfer, change status or department,
  correct accessories, repair, retire, dispose) is **one SQL function that runs in a
  transaction**. The app never writes an asset's status, holder or department directly, and a
  guard trigger refuses it if anything tries.
- **The Change Log always matches the asset.** Every movement writes a Change Log row in the same
  transaction as the change itself, so the two cannot disagree.
- **Never delete.** Assets become Retired or Disposed, people are marked Left, and logs are
  permanent: a mistake is fixed with a correcting entry. There is no delete button anywhere.
- **Row-level security on every table**, denying by default. Viewers can read, only the admin
  can write, and logged-out visitors can call exactly four public functions (the QR report page,
  the fault report, branding and a ping), each validating its input; the fault report is
  rate-limited.
- **Privacy.** Staff ID numbers are never in URLs, QR codes, logs, error messages or the public
  page. Photos go to a private bucket and are shown through short-lived signed URLs.
- **Tests.**
  - Unit and component tests with Vitest (`npm test`).
  - SQL suites in `supabase/tests/` that run against a throwaway local Supabase in CI: the RLS
    checklist, every action function, faults and service, the public report page, dates near
    midnight in different timezones, and each company setting.
  - `npm run test:rls` runs the RLS checklist through the real API as an admin, a viewer and a
    user with no profile.
  - `npm run smoke` checks a live project from the outside, as a stranger would, and fails if
    anything is open.

The schema is described in [docs/SCHEMA.md](docs/SCHEMA.md).

## Stack

- **Frontend:** Vite, React, TypeScript, React Router, TanStack Query, react-hook-form with zod,
  Tailwind CSS and shadcn/ui; installable through `vite-plugin-pwa`.
- **Backend:** Supabase (Postgres, Auth, Storage).
- **Libraries:** `exceljs` (import and export), `qrcode` (labels), `browser-image-compression`
  (photos).
- **Printing:** dedicated A4 print pages; the browser's Print → Save as PDF makes the PDFs.
- **Cost:** it runs on free plans (Supabase free, any free static host).

## Run it on your computer

You need Node.js 22 or newer and Docker (for the local Supabase).

```bash
npm ci
npx supabase start     # local database in Docker, loaded with the fictional example company
```

`npx supabase start` prints the local API URL and the publishable key. Copy `.env.example` to
`.env.local` and fill in `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` with them, then:

```bash
npm run dev
```

To sign in, make a user in the local Studio (the "Studio URL" that `npx supabase start` printed →
Authentication → Add user) and give it the admin role in the Studio's SQL editor:

```sql
insert into public.profiles (id, full_name, role)
values ('<the user id>', 'Your Name', 'admin');
```

To fill the example company with made-up people, assets in mixed statuses, faults and a
service job (what the screenshots show), and add a second made-up company, Harbourline Example
Co, run this once after making the admin user:

```bash
docker exec -i supabase_db_san psql -U postgres -d postgres -v ON_ERROR_STOP=1 -q < supabase/demo.sql
```

It refuses to run twice; `npx supabase db reset` starts again from the empty example company
(and removes the users, so make the admin again first). Once the database holds two companies,
a new user's `profiles` row must say which: add `organization_id` (1 is Bluegate, 2 is
Harbourline) to the insert above. Sign in as each in turn and neither sees the other's data.

Before committing: `npm run lint && npm test && npm run build`.

To run a real company's copy, see [docs/SELF_HOST.md](docs/SELF_HOST.md).

## Roadmap

1. **Clean repo, company settings.** Done except the last step: a leak scan, then this repo goes
   public.
2. **Many companies** in one database, with tests proving none can see another. Done.
3. **Setup wizard**, industry templates and Excel column matching. Done.
4. **Features on or off**, and your own wording for documents and labels. Done.
5. **Public demo** with a sandbox company for each visitor, and a case-study page. Built; going
   online next ([docs/DEMO.md](docs/DEMO.md)).

Details in [docs/BUILD_PLAN.md](docs/BUILD_PLAN.md).

## Licence

[MIT](LICENSE). Copyright 2026 Sahan Samidhu.
