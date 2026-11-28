# Backups and restoring

This is for a company running its own copy of SAN ([SELF_HOST.md](SELF_HOST.md)). "Live" below
means the Supabase project your staff use; "test" means a second project (or the local Supabase)
you can wipe safely.

## What is backed up, and what is not

A GitHub Action ([`.github/workflows/backup.yml`](../.github/workflows/backup.yml)) backs up the
live project once a week and keeps each backup for **90 days**. It does nothing until you set its
two secrets (SELF_HOST.md, step 8). Download a backup from the repo's **Actions** tab: open the
run and take the `san-backup` artifact (a zip holding one `.tar.gz.gpg` file).

| In the backup | Not in the backup |
|---|---|
| Every row of every table in `public`: assets, people (staff IDs included), Change Log, faults, service, stock, company settings, audit log, the lists | **Photos** and the logo. They are files in Supabase Storage (buckets `photos` and `branding`), not rows. If the project is lost, the photo *records* come back but the pictures do not. |
| Sequence positions, so the next CHG-, FLT-, HO-, SRV- number carries on | **User accounts and passwords.** They live in Supabase Auth. Make them again in the dashboard (step 5 below). |
| `profiles.csv`: who had which role (the list only) | |
| `schema.sql`: the table structure, for reference | |

The file is encrypted with the passphrase in the `BACKUP_PASSPHRASE` secret (AES-256). It contains
real staff data, so treat the decrypted file like the spreadsheet it replaced. **Keep a copy of
the passphrase somewhere that is not the repo** (a password manager, or on paper in a safe):
without it a backup cannot be opened.

To back up photos as well, download the `photos` bucket from the Supabase dashboard (Storage) now
and then. There is no automatic photo backup, and the free plan has no point-in-time recovery, so
decide how much the photos matter.

## Taking a backup by hand

```bash
SUPABASE_DB_URL='postgresql://...' BACKUP_PASSPHRASE='...' scripts/backup.sh backups/
```

`SUPABASE_DB_URL` is the **Session pooler** connection string (Supabase dashboard → Connect).
It needs `pg_dump` and `psql` version 17 or newer (the same as the server) and `gpg`; on Windows,
run it from Git Bash or WSL. The script checks that the dump finished and that the encrypted file
can be read back before it says it is done. `npm run backup -- backups/` runs the same script.

To take one now from GitHub instead: Actions → **Weekly backup** → **Run workflow**.

## Restoring

A restore **replaces every row** in the public tables of the project you point it at. Practise on
the **test project first** (that is also how you prove the backup works). Never point it at the
live project unless the live project is what you are rebuilding.

1. **Get a database with the right structure.** For a new project: create it, then apply the
   migrations to it (SELF_HOST.md, step 2).
2. **Get the backup** and keep the passphrase to hand.
3. **Find the connection string** of the target (Session pooler) and its host name: the part
   after the `@` and before the next `:` or `/`.
4. **Run the restore:**
   ```bash
   RESTORE_DB_URL='postgresql://...target...' \
   CONFIRM_HOST='<the host name from that URL>' \
   BACKUP_PASSPHRASE='...' \
   scripts/restore-backup.sh san-backup-2026-11-29.tar.gz.gpg
   ```
   `CONFIRM_HOST` must equal the host in the URL, so a pasted URL cannot hit the wrong project by
   accident. The script prints the row count of every table at the end; compare them with
   `MANIFEST.txt` inside the backup (`gpg -d file | tar -xzO MANIFEST.txt`).
5. **Give the accounts their roles.** The accounts are not in the backup. In the dashboard
   (Authentication → Users → Add user, auto-confirm) create each person, then, in the SQL
   editor, give them back their role and link them to their person (`profiles.csv` has the list):
   ```sql
   insert into public.profiles (id, full_name, role, employee_id)
   values ('<their user id from Authentication>', 'Full Name', 'admin', null)  -- or 'viewer'
   on conflict (id) do update set role = excluded.role, full_name = excluded.full_name;
   ```
6. **Check it:** open the app, check the dashboard counts, open an asset and its Change Log, issue
   nothing. The next change number should be one past the last one in the old system.
7. **Files:** put the photos back into the `photos` bucket under the same paths, if you saved
   them, and upload the logo again in Settings → Company.

## What the restore does underneath

Triggers and foreign-key checks are switched off for the one session
(`session_replication_role = replica`), because the database's own rules rightly refuse to let
anyone write to assets, stock or the logs directly. Each public table is emptied except
`profiles`, the backup is loaded in one transaction (all or nothing), and every sequence is set
back. Afterwards the rules are back on: the guard on asset status still refuses direct edits and
numbering carries on.

## When to do a test restore

- Once, into the test project, before you start using the live one for real.
- After any change to the database structure, to make sure the restore still works.
- About twice a year, because a backup that has never been restored is a hope, not a backup.
