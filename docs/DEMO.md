# Put the public demo online

The public demo is the same code as every copy of SAN, switched on in two places: one setting in
the database and one in the build. Each visitor presses a button, gets a made-up company of their
own where they are the admin, and it is removed after 24 hours. How it works is in
`docs/SCHEMA.md`, "The public demo (phase 5)".

This is a checklist for the owner. Nothing here is done by Claude, and it never touches a real
company's project.

**Use a separate free Supabase account and project for the demo.** Never switch the demo on in a
project that holds a real company: it needs sign-ups on, and its cleanup deletes data (only
expired demo companies, but still). No card is needed anywhere below.

## 1. A new Supabase account and project

- [ ] Sign up at supabase.com with an account that has no other projects (the free plan allows
      two projects per account).
- [ ] New project, any name (for example `san-demo`), the region nearest your visitors, a strong
      database password kept in your password manager.
- [ ] Project Settings → API: note the **Project URL** and the **publishable key**. Never copy
      the secret key anywhere; nothing here needs it.

## 2. Build the database

From your copy of the repo, as in `docs/SELF_HOST.md` step 2, but for this project:

```bash
npx supabase login
npx supabase link --project-ref <the demo project's ref>
npx supabase db push
npx supabase unlink
```

`db push` applies every migration and does not load `supabase/seed.sql`, which is right: the
demo needs no company of its own, only the visitors' ones.

Then, in the dashboard's **SQL editor**:

```sql
select private.set_demo(true);
```

That turns the demo on and schedules the hourly cleanup (`san-purge-demo`, with `pg_cron`).

- [ ] Database → Extensions: `pg_cron` shows as enabled.
- [ ] Integrations → Cron (or `select * from cron.job;`): the job `san-purge-demo` runs at minute
      7 of every hour.

The limits are in `private.instance_settings`: 60 new demo companies an hour, 300 at once,
24 hours each. To change one, for example:

```sql
update private.instance_settings set demo_max_sandboxes = 100;
```

To turn the demo off: `select private.set_demo(false);` (it also stops the cleanup).

## 3. Sign-in settings

Anonymous visitors are new users, so Supabase only lets them in while sign-ups are allowed. The
demo instead closes every other door:

- [ ] Authentication → Sign In / Providers → **"Allow new users to sign up" ON**.
- [ ] Same page → **"Allow anonymous sign-ins" ON**.
- [ ] Same page → **Email OFF**, **Phone OFF**, and every other provider off. Nobody can then
      make an account with an email address or password; the demo has no accounts but the
      anonymous ones.
- [ ] Authentication → Rate Limits: leave "anonymous sign-ins" at Supabase's default (30 an
      hour per IP address) or lower.
- [ ] Authentication → URL Configuration → **Site URL**: the demo site's address (step 4).

## 4. Put the app online

A second Cloudflare Pages site (or Netlify) from the same repo, as in `docs/SELF_HOST.md`
step 4, with these environment variables:

| Name | Value |
|---|---|
| `VITE_SUPABASE_URL` | the demo project's URL |
| `VITE_SUPABASE_PUBLISHABLE_KEY` | the demo project's publishable key |
| `VITE_PUBLIC_APP_URL` | the demo site's own address, for the QR labels |
| `VITE_DEMO` | `true` |

Build command `npm run build`, output folder `dist`. Never set `VITE_DEMO` on a real company's
site: on its own it only shows buttons that the database then refuses, but it has no place there.

## 5. Check it

```bash
SMOKE_DEMO=1 SMOKE_URL=https://xxxx.supabase.co SMOKE_KEY=sb_publishable_... npm run smoke
```

- [ ] It ends with **"All clear"**. With `SMOKE_DEMO=1` it accepts open sign-ups, and checks
      instead that no way in but anonymous sign-in is on.
- [ ] Open the site in a private window: the sign-in page shows "Explore a filled-in company"
      and "Start empty and set it up". The first opens a company with made-up people and
      assets and the demo banner; the second opens the setup wizard.
- [ ] "View as a manager" hides every Add, Edit and Issue button; "Back to IT admin" brings
      them back.
- [ ] In a second private window, start another demo: neither sees the other's company.
- [ ] Settings → Features: Photos is off and can't be turned on. Settings → Company: no logo
      upload.
- [ ] `/about` opens without signing in.
- [ ] After a day, `select count(*) from public.organizations where is_sandbox;` in the SQL
      editor stays well under the limit, and expired ones are gone.

## 6. Link it

- [ ] Put the demo address in the README ("Try it") and in the repo's About box on GitHub.

## Looking after it

- Supabase pauses a free project after a week without visits. The demo usually has visitors;
  if it is paused, restore it from the dashboard.
- Nothing in the demo is worth backing up: every company in it is made up and gone in a day.
- **Updating:** `npx supabase link`, `npx supabase db push`, `npx supabase unlink` against the
  demo project, then the site redeploys from `main` on its own.
