// Leak scan: fails if a tracked file looks like it holds real staff IDs, keys or spreadsheets.
//   npm run scan:leaks            the files git tracks now (plus untracked, not ignored ones)
//   npm run scan:leaks -- --history   every version of every file in every commit
// It names the file and line but never prints a matched value in full. Node only, no dependency.
import { execFileSync } from 'node:child_process'

const git = (args, opts = {}) =>
  execFileSync('git', args, { maxBuffer: 1 << 30, encoding: opts.buffer ? 'buffer' : 'utf8' })

// Fake staff IDs used in tests, the seed and docs. Keep this short and obviously fake.
const FAKE_NIC = [
  /^(\d)\1{11}$/, // 000000000000, 111111111111, ...
  /^0{10}\d{2}$/, // 000000000001 (also the tail of fake UUIDs)
  /^5{10}5\d$/, // 555555555551..3
  /^19990{6}\d{2}$/, // 199900000017
  /^200012345678$/,
  /^200099999999$/,
  /^200099911111$/, // features.sql, phase 4 (still in the branch history)
  /^901234567[VvXx]$/,
]

const RULES = [
  { name: 'NIC-shaped number', re: /\b(?:[0-9]{12}|[0-9]{9}[VvXx])\b/g, allow: (m) => FAKE_NIC.some((r) => r.test(m)) },
  { name: 'Supabase secret key', re: /sb_secret_[A-Za-z0-9_-]{8,}/g },
  { name: 'service_role key', re: /service_role["'\s:=]+["']?[A-Za-z0-9_.-]{30,}/gi },
  { name: 'JWT', re: /\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/g },
  { name: 'private key', re: /-----BEGIN [A-Z ]*PRIVATE KEY/g },
  // A connection string with a password in it; a placeholder password in <...> or $VAR is fine.
  { name: 'Postgres URL with a password', re: /postgres(?:ql)?:\/\/[^\s:/@'"]+:([^\s@'"<>$]+)@/g, allow: (m) => /:(postgres|password)@/.test(m) && /@(127\.0\.0\.1|localhost)/.test(m) },
]

const SKIP_DIR = /(^|\/)(node_modules|dist)\//
const FIXTURE = 'tests/fixtures/sample-workbook.xlsx'

function badPath(path) {
  if (/\.xlsx$/i.test(path) && path !== FIXTURE) return 'spreadsheet (.xlsx) file'
  const base = path.split('/').pop()
  if (/^\.env(\..*)?$/.test(base) && base !== '.env.example') return '.env file'
  return null
}

const mask = (v) => (v.length <= 6 ? '***' : `${v.slice(0, 3)}…(${v.length} chars)`)

function scanText(label, text, path, out) {
  if (/(^|\/)package-lock\.json$/.test(path)) {
    text = text.replace(/"integrity": "[^"]*"/g, '""') // hashes are not secrets
  }
  const lines = text.split('\n')
  lines.forEach((line, i) => {
    for (const rule of RULES) {
      for (const m of line.matchAll(rule.re)) {
        if (rule.allow?.(m[0])) continue
        out.push(`${label}:${i + 1}: ${rule.name} (${mask(m[0])})`)
      }
    }
  })
}

const isBinary = (buf) => buf.subarray(0, 8000).includes(0)

const problems = []

if (process.argv.includes('--history')) {
  const commits = git(['rev-list', '--all']).split('\n').filter(Boolean)
  const seen = new Set()
  for (const c of commits) {
    for (const row of git(['ls-tree', '-r', c]).split('\n').filter(Boolean)) {
      const [meta, path] = row.split('\t')
      const blob = meta.split(' ')[2]
      if (SKIP_DIR.test(path)) continue
      const why = badPath(path)
      if (why && !seen.has(`p:${path}`)) {
        seen.add(`p:${path}`)
        problems.push(`${path} (in ${c.slice(0, 7)}): ${why}`)
      }
      if (seen.has(blob)) continue
      seen.add(blob)
      const buf = git(['cat-file', 'blob', blob], { buffer: true })
      if (isBinary(buf)) continue
      scanText(`${path} @${c.slice(0, 7)}`, buf.toString('utf8'), path, problems)
    }
    // Commit messages too.
    scanText(`commit message ${c.slice(0, 7)}`, git(['log', '-1', '--format=%B', c]), '', problems)
  }
  console.log(`Scanned ${commits.length} commits.`)
} else {
  const { readFileSync, existsSync } = await import('node:fs')
  const files = git(['ls-files', '--cached', '--others', '--exclude-standard']).split('\n').filter(Boolean)
  for (const path of files) {
    if (SKIP_DIR.test(path) || !existsSync(path)) continue
    const why = badPath(path)
    if (why) problems.push(`${path}: ${why}`)
    const buf = readFileSync(path)
    if (isBinary(buf)) continue
    scanText(path, buf.toString('utf8'), path, problems)
  }
  console.log(`Scanned ${files.length} files.`)
}

if (problems.length) {
  console.error(`Leak scan FAILED, ${problems.length} problem(s):`)
  for (const p of problems) console.error(`  ${p}`)
  process.exit(1)
}
console.log('Leak scan passed.')
