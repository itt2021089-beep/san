import {
  AlertTriangle,
  ArrowLeftRight,
  CheckCircle2,
  ChevronRight,
  CircleAlert,
  PackagePlus,
  Undo2,
  UserPlus,
} from 'lucide-react'
import { useRef } from 'react'
import { Link } from 'react-router'

import { PageHeader } from '@/components/PageHeader'
import { QueryState } from '@/components/QueryState'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from '@/components/ui/table'
import { useAuth } from '@/features/auth/useAuth'
import { useFeatures } from '@/features/org/useOrg'
import { SetupBanner } from '@/features/setup/SetupBanner'
import { formatDate, todayInOrg } from '@/lib/format'
import { cn } from '@/lib/utils'
import { departmentWord, statusLabel } from '@/lib/labels'

import { CategoryIcon } from './categoryIcon'
import {
  type AttentionItem,
  attentionItems,
  type DueRow,
  dueLabel,
  type EquipmentCard,
  equipmentCards,
  forFeatures,
  sortDue,
} from './panels'
import { departmentGrid, useDashboard } from './useDashboard'

/** A section heading on Home, the same size everywhere, with an optional link on the right. */
function SectionHeading({ title, link }: { title: string; link?: { to: string; label: string } }) {
  return (
    <div className="flex items-baseline justify-between gap-3">
      <h2 className="text-base font-semibold">{title}</h2>
      {link && (
        <Link to={link.to} className="text-sm text-primary hover:underline">
          {link.label}
        </Link>
      )}
    </div>
  )
}

/** One of the three numbers on a category card; it opens the matching asset list. */
function Count({
  label,
  n,
  to,
  accent,
  note,
}: {
  label: string
  n: number
  to: string
  /** In the company colour (In use); the others stay in the text colour. */
  accent?: boolean
  /** A small line under the label, e.g. "5 ready · 1 at repair". */
  note?: string
}) {
  return (
    <Link
      to={to}
      className="flex flex-1 flex-col items-center rounded-md px-2 py-1.5 transition-colors hover:bg-accent"
    >
      <span
        className={cn(
          'text-3xl font-semibold tabular-nums',
          accent ? 'text-primary' : 'text-foreground',
          n === 0 && 'text-muted-foreground/50',
        )}
      >
        {n}
      </span>
      <span className="mt-0.5 text-sm text-muted-foreground">{label}</span>
      {note && <span className="text-xs text-muted-foreground">{note}</span>}
    </Link>
  )
}

/** A category at a glance: what the company has, how many are in use, and how many are spare. */
function EquipmentCardView({ c }: { c: EquipmentCard }) {
  const list = `/assets?category=${c.id}`
  // The bar splits everything counted in the total the same way as the numbers: the company
  // colour for in use, grey for spare, amber only for the ones away at repair.
  const segments = [
    { n: c.inUse, cls: 'bg-primary', label: statusLabel('in_use') },
    { n: c.spare, cls: 'bg-muted-foreground/35', label: 'Spare, ready' },
    { n: c.repair, cls: 'bg-amber-500', label: 'Spare, at repair' },
  ].filter((x) => x.n > 0)

  return (
    <Card className="gap-4 py-5">
      <CardHeader className="flex flex-row items-center gap-2 px-5">
        <CategoryIcon prefix={c.prefix} className="size-4 shrink-0 text-muted-foreground" />
        <CardTitle className="min-w-0 flex-1 truncate text-base">
          <Link to={list} className="underline-offset-4 hover:underline">
            {c.name}
          </Link>
        </CardTitle>
        {c.belowMin && (
          <span className="rounded-md border border-red-200 bg-red-50 px-2 py-0.5 text-xs font-medium whitespace-nowrap text-red-800 dark:border-red-900 dark:bg-red-950 dark:text-red-200">
            Spares below {c.minSpares}
          </span>
        )}
      </CardHeader>
      <CardContent className="space-y-3 px-5">
        <div className="flex divide-x">
          <Count label="Total" n={c.total} to={list} />
          <Count label={statusLabel('in_use')} n={c.inUse} to={`${list}&status=in_use`} accent />
          {/* Spare counts the ones at repair too: they are not with anyone, and come back. */}
          <Count
            label={statusLabel('spare')}
            n={c.spare + c.repair}
            to={`${list}&status=spare`}
            note={c.repair > 0 ? `${c.spare} ready · ${c.repair} at repair` : undefined}
          />
        </div>
        {c.total > 0 && (
          <div
            className="flex h-1.5 overflow-hidden rounded-full bg-muted"
            role="img"
            aria-label={segments.map((x) => `${x.label} ${x.n}`).join(', ')}
          >
            {segments.map((x) => (
              <div key={x.label} className={x.cls} style={{ width: `${(x.n / c.total) * 100}%` }} />
            ))}
          </div>
        )}
        {(c.repair > 0 || c.lost > 0) && (
          <div className="flex flex-wrap gap-x-4 gap-y-1 text-sm">
            {c.repair > 0 && (
              <Link
                to={`${list}&status=needs_repair`}
                className="text-amber-700 hover:underline dark:text-amber-400"
              >
                {c.repair} at repair
              </Link>
            )}
            {c.lost > 0 && (
              <Link
                to={`${list}&status=lost_stolen`}
                className="text-red-700 hover:underline dark:text-red-400"
              >
                {c.lost} lost / stolen (not in the total)
              </Link>
            )}
          </div>
        )}
      </CardContent>
    </Card>
  )
}

/**
 * Home: the shortcuts the admin uses most, then one list of what needs doing, then each category
 * (total, in use, spare: the spare count includes any at repair) and each department.
 * The full reminder list is folded away at the bottom; the list at the top groups it.
 */
export function DashboardPage() {
  const { data: all, isLoading, error } = useDashboard()
  const features = useFeatures()
  const data = all && forFeatures(all, features)
  const { profile } = useAuth()
  const dueRef = useRef<HTMLDetailsElement>(null)

  if (!data) {
    return (
      <>
        <PageHeader title="Home" />
        <QueryState isLoading={isLoading} error={error} />
      </>
    )
  }

  const cards = equipmentCards(data.categories)
  // Shared items (no department) are left out here: a "Common" card read like a department.
  const grid = departmentGrid(data.departments.filter((r) => r.department_id !== null))
  const attention = attentionItems(data)
  // A grouped reminder opens the folded list below and scrolls to it.
  const openDue = () => {
    if (!dueRef.current) return
    dueRef.current.open = true
    dueRef.current.scrollIntoView({ behavior: 'smooth', block: 'start' })
  }

  return (
    <div className="space-y-8">
      <div className="space-y-4">
        <PageHeader title="Home" description={`Today is ${formatDate(todayInOrg())}.`} />
        <SetupBanner />

        {profile?.role === 'admin' && (
          <div className="grid grid-cols-2 gap-2 sm:flex sm:flex-wrap">
            <Button asChild>
              <Link to="/issue">
                <ArrowLeftRight aria-hidden />
                Issue
              </Link>
            </Button>
            <Button asChild variant="outline">
              <Link to="/return">
                <Undo2 aria-hidden />
                Return
              </Link>
            </Button>
            <Button asChild variant="outline">
              <Link to="/assets/new">
                <PackagePlus aria-hidden />
                Add asset
              </Link>
            </Button>
            <Button asChild variant="outline">
              <Link to="/people/new">
                <UserPlus aria-hidden />
                New joiner
              </Link>
            </Button>
          </div>
        )}
      </div>

      <AttentionPanel items={attention} onOpenDue={openDue} />

      <section className="space-y-3">
        <SectionHeading title="Equipment" link={{ to: '/assets', label: 'All assets' }} />
        {cards.length === 0 ? (
          <p className="text-sm text-muted-foreground">No assets yet. Add them from Assets.</p>
        ) : (
          <div className="grid grid-cols-1 gap-4 md:grid-cols-2 2xl:grid-cols-3">
            {cards.map((c) => (
              <EquipmentCardView key={c.id} c={c} />
            ))}
          </div>
        )}
      </section>

      <section className="space-y-3">
        <SectionHeading
          title={`By ${departmentWord().toLowerCase()}`}
          link={{ to: '/assets?group=department', label: 'Grouped list' }}
        />
        {grid.departments.length === 0 ? (
          <p className="text-sm text-muted-foreground">
            No assets are with a {departmentWord().toLowerCase()} yet.
          </p>
        ) : (
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
            {grid.departments.map((d) => {
              const counts = grid.categories
                .map((name) => ({
                  name,
                  n: grid.cell(d, name),
                  prefix: cards.find((c) => c.name === name)?.prefix ?? '',
                }))
                .filter((x) => x.n > 0)
              const total = counts.reduce((sum, x) => sum + x.n, 0)
              return (
                <Link
                  key={d}
                  to={`/assets?department=${grid.idOf(d)}`}
                  className="rounded-xl border bg-card p-4 shadow-sm transition-colors hover:bg-accent"
                >
                  <div className="flex items-baseline justify-between gap-2">
                    <span className="truncate font-medium">{d}</span>
                    <span className="text-lg font-semibold tabular-nums">{total}</span>
                  </div>
                  <ul className="mt-2 space-y-1">
                    {counts.map((x) => (
                      <li
                        key={x.name}
                        className="flex items-center gap-2 text-sm text-muted-foreground"
                      >
                        <CategoryIcon prefix={x.prefix} className="size-3.5 shrink-0" />
                        <span className="flex-1 truncate">{x.name}</span>
                        <span className="text-foreground tabular-nums">{x.n}</span>
                      </li>
                    ))}
                  </ul>
                </Link>
              )
            })}
          </div>
        )}
      </section>

      <DuePanel detailsRef={dueRef} due={data.due} windowDays={data.windowDays} />
    </div>
  )
}

/** One short list of what needs doing: red first, then amber; each line opens where to act. */
function AttentionPanel({ items, onOpenDue }: { items: AttentionItem[]; onOpenDue: () => void }) {
  return (
    <section className="space-y-3">
      <SectionHeading title="Needs attention" />
      {items.length === 0 ? (
        <p className="flex items-center gap-2 rounded-xl border bg-card px-4 py-3 text-sm text-muted-foreground shadow-sm">
          <CheckCircle2 className="size-4 text-muted-foreground" aria-hidden />
          All clear: nothing is overdue, running low or waiting on you.
        </p>
      ) : (
        <ul className="divide-y overflow-hidden rounded-xl border bg-card shadow-sm">
          {items.map((i) => {
            const Icon = i.tone === 'danger' ? AlertTriangle : CircleAlert
            const inner = (
              <>
                <Icon
                  className={cn(
                    'size-4 shrink-0',
                    i.tone === 'danger'
                      ? 'text-red-600 dark:text-red-400'
                      : 'text-amber-600 dark:text-amber-400',
                  )}
                  aria-hidden
                />
                <span className="flex-1">{i.text}</span>
                <ChevronRight className="size-4 shrink-0 text-muted-foreground" aria-hidden />
              </>
            )
            const cls =
              'flex w-full items-center gap-3 px-4 py-2.5 text-left text-sm hover:bg-accent'
            return (
              <li key={i.key}>
                {i.to === '#due-soon' ? (
                  <button type="button" className={cls} onClick={onOpenDue}>
                    {inner}
                  </button>
                ) : (
                  <Link to={i.to} className={cls}>
                    {inner}
                  </Link>
                )}
              </li>
            )
          })}
        </ul>
      )}
    </section>
  )
}

/** Every warranty ending and service due within the window, one row each; folded by default. */
function DuePanel({
  detailsRef,
  due,
  windowDays,
}: {
  detailsRef: React.Ref<HTMLDetailsElement>
  due: DueRow[]
  windowDays: number
}) {
  const features = useFeatures()
  const rows = sortDue(due)
  return (
    <details ref={detailsRef} id="due-soon" className="group rounded-xl border bg-card shadow-sm">
      <summary className="flex cursor-pointer list-none items-center gap-2 px-4 py-3 text-sm font-semibold">
        <ChevronRight className="size-4 transition-transform group-open:rotate-90" aria-hidden />
        All reminders in the next {windowDays} days
        <span className="font-normal text-muted-foreground">({rows.length})</span>
      </summary>
      <div className="px-4 pb-4">
        {rows.length === 0 ? (
          <p className="text-sm text-muted-foreground">
            {features.service
              ? `No warranty ends and no service is due in the next ${windowDays} days.`
              : `No warranty ends in the next ${windowDays} days.`}
          </p>
        ) : (
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Asset</TableHead>
                <TableHead>What</TableHead>
                <TableHead className="text-right">Date</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {rows.map((r) => (
                <TableRow key={`${r.asset_id}-${r.kind}`}>
                  <TableCell>
                    <Link className="font-mono text-xs" to={`/assets/${r.asset_tag}`}>
                      {r.asset_tag}
                    </Link>
                    <div className="text-xs text-muted-foreground">
                      {[r.category, r.make, r.model].filter(Boolean).join(' · ')}
                    </div>
                  </TableCell>
                  <TableCell
                    className={cn(r.overdue && 'font-medium text-red-700 dark:text-red-400')}
                  >
                    {dueLabel(r)}
                  </TableCell>
                  <TableCell className="text-right tabular-nums">
                    {formatDate(r.due_date)}
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        )}
      </div>
    </details>
  )
}
