import { Link } from 'react-router'

import { demoBuild } from '@/lib/demo'

export const REPO_URL = 'https://github.com/itt2021089-beep/san'

const APP_NAME = (import.meta.env.VITE_APP_NAME as string | undefined) || 'SAN'

/**
 * The case study: public in every build, no login, no data from the database. It names no
 * company and shows no real figures or screenshots.
 */
export function AboutPage() {
  const demo = demoBuild()
  return (
    <main className="mx-auto max-w-2xl space-y-8 p-6 leading-relaxed">
      <header className="space-y-2">
        <p className="text-sm text-muted-foreground">
          <Link to="/login" className="underline">
            {demo ? 'Try the demo' : 'Sign in'}
          </Link>
        </p>
        <h1 className="text-2xl font-semibold">{APP_NAME}: asset tracking for a small company</h1>
        <p className="text-muted-foreground">
          Who holds which laptop, headset or AC unit, its faults, repairs and services, and the
          handover form, in one place instead of a spreadsheet and a folder of paper.
        </p>
      </header>

      <section className="space-y-2">
        <h2 className="text-lg font-semibold">The problem</h2>
        <p>
          A small company kept its IT equipment in an Excel workbook, filled in by hand, and a paper
          handover form signed whenever a laptop changed hands. Every issue and return meant typing
          the same names, tags and dates again. The sheet and the paper drifted apart, nobody could
          say how many spare laptops were ready to hand out, and staff reported broken things by
          walking over to the IT desk.
        </p>
      </section>

      <section className="space-y-2">
        <h2 className="text-lg font-semibold">What changed</h2>
        <ul className="list-disc space-y-2 pl-5">
          <li>
            <strong>Less typing than Excel.</strong> People, items and accessories are picked from
            lists. Today's date, the person's department and the last known condition are filled in.
            Several items can be added, issued or serviced at once, and an item can be duplicated.
          </li>
          <li>
            <strong>QR labels.</strong> Each item gets a printed label. Staff scan it with a phone
            to report a fault, with no login; IT scans it to open the item.
          </li>
          <li>
            <strong>A Change Log that can't disagree with the item.</strong> Every issue, return,
            transfer, repair or retirement is one database function that moves the item and writes
            the log row together, or does neither.
          </li>
          <li>
            <strong>The handover form prints itself</strong>, numbered, from the issue or return
            that was just recorded.
          </li>
          <li>
            <strong>Managers and HR look, but can't change.</strong> They read everything and print
            reports; one IT admin keeps the records.
          </li>
        </ul>
      </section>

      <section className="space-y-2">
        <h2 className="text-lg font-semibold">How it is built</h2>
        <ul className="list-disc space-y-2 pl-5">
          <li>React, TypeScript and Tailwind, installable as an app on a laptop or phone.</li>
          <li>
            Supabase (Postgres) with no custom server: the business rules live in SQL functions and
            triggers, and row-level security walls each company off from the others.
          </li>
          <li>
            Everything company-specific (name, logo, colour, tag code, currency, timezone, ID type,
            form wording) is a setting, so any small company can run its own copy.
          </li>
          <li>Tested in SQL and in the browser, and it runs on free hosting.</li>
        </ul>
      </section>

      <section className="space-y-2">
        <h2 className="text-lg font-semibold">See it</h2>
        <ul className="list-disc space-y-2 pl-5">
          {demo && (
            <li>
              <Link to="/login" className="underline">
                Try the demo
              </Link>
              : a made-up company of your own, removed after a day.
            </li>
          )}
          <li>
            <a href={REPO_URL} className="underline" target="_blank" rel="noreferrer">
              The source code
            </a>
            , with the guide to running your own copy.
          </li>
        </ul>
      </section>
    </main>
  )
}
