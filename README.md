# SAN

IT and asset tracking for small companies: who has which laptop, headset or AC unit, faults and
repairs, service jobs, stock, handover forms and QR labels. Staff scan an item's QR label to
report a problem, with no login.

SAN grew out of **Phoenix Inventory**, built for and still running at Phoenix BPO Solutions (about
30 staff, Sri Lanka), where it replaced an Excel workbook and a paper handover form. SAN makes
the same app configurable for any company.

**Status:** phase 1 of 5 in progress. See [docs/BUILD_PLAN.md](docs/BUILD_PLAN.md).

## Run it on this computer

```bash
npm ci
npx supabase start     # local database in Docker
npm run dev
```

Before committing: `npm run lint && npm test && npm run build`.

**Stack:** Vite, React and TypeScript (installable PWA); Supabase (Postgres, Auth, Storage) with
the business rules in SQL: row-level security, triggers and one function per action.
