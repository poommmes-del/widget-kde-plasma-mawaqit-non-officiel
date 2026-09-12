// Naming regression test — catches stale refs after renames.
//
// When a property/function gets renamed in main.qml (or anywhere),
// a partial sweep leaves dead refs that QML evaluates to undefined
// and silently ignores. qmllint cannot detect this for dynamic
// rootNode.* access. This test greps for known-stale names and fails
// the build on any match.
//
// Add a name to KNOWN_STALE when you delete or rename a public
// symbol. Word-boundary match so 'showNotifications' does not match
// 'showNotificationsPanel'.

import { strict as assert } from 'node:assert'
import { readdirSync, readFileSync } from 'node:fs'
import { join, extname } from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = fileURLToPath(new URL('.', import.meta.url))
const ROOT = join(HERE, '..')
const SCAN_DIRS = ['contents']
const SCAN_EXTS = new Set(['.qml', '.js'])

// Stale names — extend when renaming/deleting public symbols.
const KNOWN_STALE = [
  'showNotifications',   // → showAnnouncementsPanel
  'configGeneral',       // → configMain
  'getDefaultPrayer',    // → Logic.DEFAULT_PRAYER
  'getDefaultIcon',      // → Logic.DEFAULT_ICON
  'getDefaultCity',      // → Logic.DEFAULT_CITY
  'getDefaultCountry',   // → Logic.DEFAULT_COUNTRY
  'getDefaultTimezone',  // → Logic.DEFAULT_TIMEZONE
  'getDefaultUrl',       // → Logic.DEFAULT_URL
  'getDefaultLocale',    // → Logic.DEFAULT_LOCALE
  'xhrObj',              // → xhr (TimeoutTimer parent dedup)
  'MAWAQIT_URL_RE',      // → parseMawaqitUrl (F-06 : regex non ancrée supprimée)
  'applyFridayOverride', // removed — Dhuhr-as-Jumuah logic inlined elsewhere
]

const findings = []
function scan(dir) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const p = join(dir, entry.name)
    if (entry.isDirectory()) scan(p)
    else if (SCAN_EXTS.has(extname(entry.name))) check(p)
  }
}
function stripComments(text) {
  // Strip // line comments and /* block */ comments.
  return text
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/(^|[^:])\/\/[^\n]*/g, '$1')
}
function check(p) {
  const raw = readFileSync(p, 'utf8')
  const text = stripComments(raw)
  for (const name of KNOWN_STALE) {
    const re = new RegExp(`\\b${name}\\b`, 'g')
    let m
    while ((m = re.exec(text)) !== null) {
      findings.push({
        file: p.slice(ROOT.length + 1),
        line: raw.slice(0, m.index).split('\n').length,
        name,
      })
    }
  }
}

for (const d of SCAN_DIRS) scan(join(ROOT, d))

if (findings.length) {
  console.error('Stale name references:')
  for (const f of findings) {
    console.error(`  ${f.file}:${f.line}  →  ${f.name}`)
  }
  process.exit(1)
}

console.log(`✓ naming: no stale refs (${KNOWN_STALE.length} patterns checked)`)
