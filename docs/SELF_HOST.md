# Run your own copy of SAN

**First draft.** This is how a company sets up SAN for itself, on free plans, so its staff data
stays in its own accounts. It is written from the go-live of the first company to use the app
(Phoenix BPO Solutions), with their details taken out.

Do the steps in order and tick them as you go. If one fails, stop: nothing here needs rushing.

**You will need:**
- a GitHub account (for your copy of the code, and the backup and keep-alive jobs);
- a Supabase account (the database, sign-in and file storage);
- an account on a static host. Cloudflare Pages is the example here; any host that serves a
  folder of files and can send every unknown address to `index.html` works;
- Node.js 22 or newer on your computer.

None of these needs a credit card on the free plans.

## 1. Make your copy and your Supabase projects

- [ ] Fork this repo on GitHub, or copy it into a new repo of your own. Keep it **private** if you
      will change anything company-specific in it.
- [ ] In Supabase, create the project(s). Choose one of:
  - **Two projects (recommended):** a *test* one to try things and practise restores on, and a
    *live* one your staff use. The free plan allows two active projects per account.
  - **One project:** just the live one. Use the local Supabase (`npx supabase start`, needs
    Docker) as your test place instead.
- [ ] For each project, note from the dashboard:
  - Project Settings → API: the **Project URL** and the **publishable key**. Do **not** copy the
    secret key anywhere; nothing in SAN needs it.
  - Connect: the **Session pooler** connection string (for backups), and keep the database
    password somewhere safe.

## 2. Build the database

From your copy of the repo, on your computer:

```bash
npm ci
npx supabase login
npx supabase link --project-ref <the project ref>   # the id in the project's dashboard address
npx supabase db push                                  # applies every file in supabase/migrations/
```

- [ ] It lists the migrations and applies them with no error.
- [ ] With two projects: do the test project first, check it, then link the live one and push
      again. Link back to the test project when you are done, so a later push cannot reach the
      live one by mistake.

`db push` does **not** load `supabase/seed.sql`. The seed is a made-up example company for
development; your live project starts empty, with a neutral company called "My company".

## 3. Turn public sign-ups off

In the Supabase dashboard of each project:

- [ ] Authentication → Sign In / Providers → turn **"Allow new users to sign up" OFF**. Only
      accounts you make yourself can sign in.
- [ ] Turn **"Confirm email" OFF** only if you make users with auto-confirm (as below).

SAN sends no emails (no password reset, no invites): Supabase's free email sender only reaches
the project's own team and only a few emails an hour.

## 4. Put the app online

The app is a folder of static files built by `npm run build`. With **Cloudflare Pages**:

- [ ] Workers & Pages → Create → Pages → connect to your GitHub repo.
- [ ] Build command `npm run build`, output folder `dist`. The Node version is read from
      `.node-version`.
- [ ] Settings → Variables and Secrets, for the **Production** environment:

| Name | Value |
|---|---|
| `VITE_SUPABASE_URL` | the live project's URL |
| `VITE_SUPABASE_PUBLISHABLE_KEY` | the live project's publishable key |
| `VITE_PUBLIC_APP_URL` | the live address, for example `https://assets.example.com`, with no `/` at the end. It goes inside every QR label, so it must not be a test or `localhost` address. |
| `VITE_APP_NAME` | optional: the app's own name in the browser tab and when installed. `SAN` if empty. |

- [ ] With two projects: give the **Preview** environment the test project's values, so a
      preview build never touches real data.
- [ ] Deploy. Every push to your `main` branch deploys again.

`public/_redirects` already sends every address to the app (`/*  /index.html  200`). Cloudflare
Pages and Netlify read it; on another host, set up the same "single-page app" fallback there.
`public/_headers` holds the security headers in the same way.

These are build-time values: after changing one, deploy again. They are not secret (they end up
in the files every visitor downloads), which is why only the publishable key goes here.

## 5. Make the accounts

There are two roles: **admin** (the IT person, changes everything) and **viewer** (managers, HR:
see everything and print, change nothing).

- [ ] In the live project: Authentication → Users → **Add user**, with auto-confirm, for each
      person. Give them a strong password in person.
- [ ] Give each one a role in the SQL editor, using the user id from the Users list:

```sql
insert into public.profiles (id, full_name, role) values
  ('<admin user id>',  'Admin Name',  'admin'),
  ('<viewer user id>', 'Viewer Name', 'viewer');
```

Your copy holds one company, so the profile belongs to it without saying so. (A database can
hold several companies since phase 2; there, each `profiles` row must also name its
`organization_id`. You don't need that for your own copy.)

Someone who signs in without a `profiles` row only sees "Ask IT for access". Passwords are reset
by the admin in the same Users list.

## 6. Make it your company's

- [ ] Open the live address and sign in as the admin. A new, empty copy opens the **setup
      wizard**, one short screen at a time; each screen is saved when you press Next, so you can
      close the browser and carry on later.
  1. **Your company:** name, short name and company code (suggested from the name). **Set the
     code carefully.** It is in every asset tag (`ACM-LAP-001`) and is locked once the first
     asset exists, because tags are printed on labels.
  2. **Where you are:** timezone, currency, date format and staff ID type, guessed from your
     browser.
  3. **What kind of place:** Office, School, Clinic, Retail, Hospitality or Blank. This fills
     in the categories, departments and accessory types. Picking another later only adds.
  4. **What you need:** faults, QR fault reports, service jobs, stock, handover forms and
     photos, ticked to suit the kind of place you picked (a shop starts without service jobs).
     Untick what you won't use; it disappears from every screen and can come back later.
  5. **Your lists:** untick what you don't have, add what's missing.
  6. **Bring your data in:** import your own spreadsheet (any column names: you match them on one
     screen), download a blank workbook to fill in, or start empty.
  7. **Done.**
- [ ] **Finish later** leaves the wizard; Home then shows a "Continue setup" banner. Viewers see
      a line saying IT is still setting SAN up.
- [ ] **Settings → Company** for the rest: logo, main colour and the wording of the handover
      form, the leaver clearance sheet, the QR label and the report page. **Settings → Wording**
      if your people use other words ("Issued", "In store", "Class").
      The other Settings tabs hold minimum spares, service intervals and vendors.
- [ ] Add anything the import didn't bring. **Duplicate** on an asset's page saves typing for
      batches of the same model.

Import is also on **Export to Excel → Import from Excel** after setup. A second file with the
same columns is matched by itself, and running the same file twice changes nothing.

## 7. Check it from the outside

With `.env.local` pointing at the live project (or the two values given on the command line):

```bash
npm run smoke
```

or, without an `.env.local`:

```bash
SMOKE_URL=https://xxxx.supabase.co SMOKE_KEY=sb_publishable_... npm run smoke
```

- [ ] It must end with **"All clear"**. It looks at the project as a stranger on the internet
      would, and fails if any table, function, photo or sign-up is open. It only reads; every
      write it tries is one that must be refused.
- [ ] Sign in as a viewer: everything is visible, and there are no Add, Edit or Issue buttons.

## 8. Backups and keep-alive

Two scheduled jobs come with the repo. They **skip themselves until you set their secrets**, so
they never fail in a copy that has none. In GitHub: your repo → Settings → Secrets and variables →
Actions → New repository secret.

| Secret | For | Value |
|---|---|---|
| `SUPABASE_URL` | keep-alive | the live project's URL |
| `SUPABASE_PUBLISHABLE_KEY` | keep-alive | the live project's publishable key |
| `SUPABASE_DB_URL` | backup | the live project's **Session pooler** connection string (GitHub's runners have no IPv6, and the direct connection is IPv6 only) |
| `BACKUP_PASSPHRASE` | backup | a long passphrase. **Keep a copy outside GitHub**: without it no backup can be opened. |

- **Keep Supabase awake** ([keepalive.yml](../.github/workflows/keepalive.yml)) calls the
  project every 3 days. A free project with no requests for a week is paused, and the app then
  says "Could not reach the server".
- **Weekly backup** ([backup.yml](../.github/workflows/backup.yml)) saves an encrypted copy of
  all the data once a week and keeps it for 90 days. Photos are not in it.

- [ ] Actions → **Keep Supabase awake** → Run workflow: it finishes green.
- [ ] Actions → **Weekly backup** → Run workflow: it finishes green and leaves a `san-backup`
      artifact.
- [ ] **Restore that backup into the test project** ([RESTORE.md](RESTORE.md)) and compare the
      row counts. Until a backup has been restored once, you don't know it works.

## 9. Labels and the first scan

- [ ] Assets → **Print QR labels**, on an A4 sheet of 50 × 25 mm stickers. Each QR opens
      `<your live address>/a/<tag>`.
- [ ] Stick one on an item and scan it from a phone that is **not** signed in. The report page
      shows only the tag and model, and a test report arrives in the Faults inbox.
- [ ] Install the app on a laptop (Chrome or Edge: the install icon in the address bar) and a
      phone ("Add to Home screen").
- [ ] Give your viewers [USER_GUIDE.md](USER_GUIDE.md).

## Looking after it

- Every few months: run `npm run smoke`, do a test restore, and check the Actions tab is green.
- **Updating SAN:** pull the new version into your copy, run `npx supabase db push` on the test
  project, check it, then on the live one. Migrations never delete your data.
- **Upgrading from phase 1 to phase 2** (the `20261205…` migrations, "many companies"): nothing
  to do by hand. Your one company stays the only one, every row is given its id, and nothing is
  renumbered: CHG, FLT, HO, SRV and CON numbers carry on from your highest. Your reminder window
  and QR report limits move from the old `settings` table onto your company (still in Settings →
  Reminders & limits), and that table goes. Photos and the logo you already uploaded stay where
  they are and keep working; new ones go under a folder named after your company's id. Still,
  take a backup first (`npm run backup`), push to the test project, sign in and look around
  (dashboard, an asset with photos, a QR scan), then push to live. Afterwards `npm run smoke`
  should pass as before.
- **Can't sign in:** check the account exists and has a `profiles` row; reset the password in
  Authentication → Users.
- **"Could not reach the server":** check the internet first, then `VITE_SUPABASE_URL` on the
  host, then whether the Supabase project is paused (the keep-alive prevents that).
- **Wrong data went in:** fix it in the app with a correcting entry (nothing is ever deleted), or
  in the worst case restore the last backup.
