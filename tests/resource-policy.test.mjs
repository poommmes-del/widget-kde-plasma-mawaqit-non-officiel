import { strict as assert } from 'node:assert'
import { existsSync, readFileSync } from 'node:fs'

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8')

const config = read('contents/config/main.xml')
assert.match(config, /<entry name="targetUrl" type="String">\s*<default>\s*<\/default>/)
assert.match(config, /<entry name="cachedWeatherUuid" type="String">/)

// configMain URL : F-06 — validation déléguée au parseur strict logic.js,
// plus de RegularExpressionValidator local sur le champ URL.
const configMain = read('contents/ui/configMain.qml')
// Doit avoir le pattern allowlist mawaqit.net (placeholder / avertissement)
assert.match(configMain, /mawaqit\.net/)
// Le champ URL valide désormais via parseMawaqitUrl (parseur unique F-06).
assert.match(configMain, /Logic\.parseMawaqitUrl/)
// Le validateur regex local du champ URL a disparu ( remplacé par le parseur).
assert.doesNotMatch(configMain, /validator:\s*RegularExpressionValidator\s*\{\s*\n\s*regularExpression:\s*\/\^https/)
// Pas de clause (?:\?.*)? ni (?:#.*)? à la fin (sub-clauses optionnelles
// qui ouvraient la porte à un payload GET arbitraire).
assert.equal(configMain.includes('?\\.*)?'), false, 'configMain must not allow ?.* query strings')
assert.equal(configMain.includes('#\\.*)?'), false, 'configMain must not allow #.* fragments')

// F-22 : MediaPlayer lazy — Loader INACTIF par défaut (pas de pipeline audio
// au démarrage), activé juste avant play(), idle 60 s puis désactivé ;
// enableSound→false détruit le loader. Un seul AudioOutput (le Loader garantit).
const mainLazy = read('contents/ui/main.qml')
assert.match(mainLazy, /Loader\s*\{[^}]*prayerSoundLoader/s)
assert.match(mainLazy, /active:\s*false/)
assert.doesNotMatch(mainLazy, /active:\s*Plasmoid\.configuration\.enableSound/,
    'F-22: loader must not bind active to enableSound (lazy, not eager)')
assert.match(mainLazy, /prayerSoundIdleTimer/)
assert.match(mainLazy, /onEnableSoundChanged/)

// F-20 : PrayerFetcher expose `backend`, plus de shadowing de Item.state.
const fetcherSrc = read('contents/ui/PrayerFetcher.qml')
const backendSrc = read('contents/ui/MawaqitBackend.qml')
assert.match(fetcherSrc, /property var backend:\s*null/)
assert.doesNotMatch(fetcherSrc, /property var state:/)
assert.doesNotMatch(fetcherSrc, /[^\w]state[^\w]*:\s*backend/,
    'F-20: old `state: backend` binding must be renamed')
assert.match(backendSrc, /backend:\s*backend/)
assert.doesNotMatch(backendSrc, /[^\w]state:\s*backend/,
    'F-20: MawaqitBackend must set `backend: backend`, not `state:`')

const fetcher = read('contents/ui/PrayerFetcher.qml')
assert.match(fetcher, /enableWeather/)
assert.match(fetcher, /abortActiveRequests/)
assert.match(fetcher, /Choisis une mosquée/)
assert.match(fetcher, /capConfDataForCache/)
assert.match(fetcher, /clearWeatherState/)

const searchPane = read('contents/ui/MosqueSearchPane.qml')
assert.match(searchPane, /sanitizeSearchResults/)

const backend = read('contents/ui/MawaqitBackend.qml')
assert.match(backend, /cachedConfDataVersion/)
assert.doesNotMatch(backend, /cachedWeatherDataVersion \|\| 0\)\s*\n\s*const ageMs/)
assert.match(backend, /flushImmediate/)
assert.match(backend, /property alias pFetcher: pFetcher/)
// Network-side forwarders ont été supprimés : on accède via pFetcher.X()
assert.doesNotMatch(backend, /function abortActiveRequests\(\)\s*\{\s*pFetcher\.abortActiveRequests/)
assert.doesNotMatch(backend, /function clearAnnouncementsCache\(\)\s*\{\s*pFetcher\.clearAnnouncementsCache/)
assert.doesNotMatch(backend, /function isRefreshOnCooldown\(\)\s*\{\s*return pFetcher\.isRefreshOnCooldown/)
assert.doesNotMatch(backend, /function markRefreshClick\(\)\s*\{\s*pFetcher\.markRefreshClick/)
assert.doesNotMatch(backend, /function fetchNextPrayer\(\)\s*\{\s*pFetcher\.fetchNextPrayer\(\)\s*\}/)
assert.doesNotMatch(backend, /function fetchWeather\(city\)\s*\{\s*pFetcher\.fetchWeather\(city\)\s*\}/)
assert.doesNotMatch(backend, /function fetchAnnouncements\(\)\s*\{\s*pFetcher\.fetchAnnouncements\(\)\s*\}/)
assert.doesNotMatch(backend, /fetchFailureCount/)
assert.match(backend, /function clearWeatherState\(\)/)
assert.match(backend, /function _dbg\(msg\)/)

const cache = read('contents/ui/CacheStore.qml')
assert.match(cache, /if \(getProperty\(key, undefined\) === value\) return/)

const notifications = read('contents/ui/NotificationsPanel.qml')
assert.match(notifications, /sourceSize\.width/)
assert.match(notifications, /sourceSize\.height/)

const main = read('contents/ui/main.qml')
assert.match(main, /backend\.clearWeatherState\(\)/)

// F5 : chaque eventId utilisé dans main.qml doit exister dans le notifyrc
// installé, sinon KDE ne résout ni le nom d'événement ni l'action (le son
// choisi dans "Notifications de système" est ignoré silencieusement).
const notifyrc = read('org.kde.plasma.mawaqit.native.notifyrc')
const eventIds = [...notifyrc.matchAll(/^\[Event\/([^\]]+)\]/gm)].map(m => m[1])
assert.ok(eventIds.length > 0, 'notifyrc must define at least one [Event/...]')
const declaredEventIds = [...main.matchAll(/eventId:\s*"([^"]+)"/g)].map(m => m[1])
assert.ok(declaredEventIds.length > 0, 'main.qml must send at least one notification event')
for (const id of declaredEventIds) {
    assert.ok(eventIds.includes(id),
        `eventId "${id}" missing from notifyrc (known: ${eventIds.join(', ')})`)
}

assert.equal(existsSync(new URL('../contents/ui/TimeoutTimer.qml', import.meta.url)), true)
assert.equal(existsSync(new URL('../package.json', import.meta.url)), true)
assert.equal(existsSync(new URL('../README.md', import.meta.url)), true)

// F5 : le son de prière est BUNDLÉ dans le paquet (pas de dépendance au
// thème freedesktop du système) — MediaPlayer doit référencer le fichier
// local et le fichier doit exister.
assert.match(main, /source:\s*Qt\.resolvedUrl\("\.\.\/code\/message-new-instant\.oga"\)/,
    'MediaPlayer must use the bundled oga, not a /usr/share absolute path')
assert.equal(existsSync(new URL('../contents/code/message-new-instant.oga', import.meta.url)), true)

// updateNextPrayer (Lot 5) must set all 5 state properties from conf.
// Regression guard for the Lot 4 bug where dailyPrayerJumua2 setter was
// dropped during refactor — the footer then showed only one Jumua time.
const updateFn = backend.match(/function updateNextPrayer\(conf\)\s*\{([\s\S]*?)\n\s*\}/)
assert.ok(updateFn, 'updateNextPrayer must be defined')
const updateBody = updateFn[1]
assert.match(updateBody, /mosqueName\s*=\s*conf\.name/, 'mosqueName setter missing')
assert.match(updateBody, /mosqueUuid\s*=\s*conf\.mosqueUuid/, 'mosqueUuid setter missing (regression: dropped in Lot 5 refactor, weather stuck at "")')
assert.match(updateBody, /rawConfTimes\s*=/, 'rawConfTimes setter missing')
assert.match(updateBody, /rawConfShuruq\s*=/, 'rawConfShuruq setter missing')
assert.match(updateBody, /dailyPrayerJumua\s*=\s*conf\.jumua/, 'dailyPrayerJumua setter missing')
assert.match(updateBody, /dailyPrayerJumua2\s*=\s*conf\.jumua2/, 'dailyPrayerJumua2 setter missing (Lot 4 regression)')

// These 4 props are written by updateNextPrayer + UUID recovery. They MUST
// NOT be `readonly` — QML silently throws on assignment to readonly, which
// would short-circuit updateNextPrayer before rawConfTimes stash, leaving
// the FullView empty (header falls back to "Mawaqit", highlight box + 6-slot
// list blank). Regression guard for the Lot 5 readonly mistake.
for (const propName of ['mosqueName', 'dailyPrayerJumua', 'dailyPrayerJumua2', 'mosqueUuid']) {
    // Match `readonly property TYPE propName:` but not if it's only inside
    // a comment. We use a simple check: any "readonly property ... propName".
    const readonlyRe = new RegExp('readonly\\s+property\\s+\\w+\\s+' + propName + '\\b')
    assert.doesNotMatch(backend, readonlyRe,
        propName + ' must not be readonly (mutated in updateNextPrayer)')
}

// Magic numbers in MawaqitBackend.qml should reference the readonly props
// (refreshIntervalMs, countdownTickMs, wakeThresholdMs, wakeDebounceMs).
assert.doesNotMatch(backend, /interval:\s*4\s*\*\s*60\s*\*\s*60\s*\*\s*1000/,
    'use backend.refreshIntervalMs instead of 4*60*60*1000 literal')
assert.doesNotMatch(backend, /interval:\s*30000(?!\s*\/\/)/,
    'use backend.countdownTickMs instead of 30000 literal')
assert.doesNotMatch(backend, /<\s*90\s*\*\s*1000/,
    'use backend.wakeThresholdMs instead of 90*1000 literal')
assert.doesNotMatch(backend, />=\s*2\s*\*\s*60\s*\*\s*1000/,
    'use backend.wakeDebounceMs instead of 2*60*1000 literal')

// _recomposeTimes cache key — must exist and be used in the function.
assert.match(backend, /property string _recomposeCacheKey/)
assert.match(backend, /if \(key === _recomposeCacheKey\) return/)

// i18n "Jumu'ah" must not be hardcoded in FullView footer or prayerLabel
assert.doesNotMatch(read('contents/ui/FullView.qml'), /"Jumu'ah: %1"/,
    'FullView footer must use jumuaLabel alias, not hardcoded "Jumu\'ah"')
assert.doesNotMatch(backend, /return i18n\("Jumu'ah"\)/,
    'prayerLabel must use _jumuaLabel property, not inline i18n')

// P0/P1/P2/P3 historical comments should not appear in source files
const historicalCommentFiles = [
    'contents/ui/MawaqitBackend.qml',
    'contents/ui/PrayerFetcher.qml',
    'contents/ui/PrayerView.qml',
]
for (const f of historicalCommentFiles) {
    const text = read(f)
    // Allow "P2.4" or "P3.1" only in the naming.test.mjs KNOWN_STALE comment,
    // not in actual source code.
    assert.doesNotMatch(text, /\bP[0-9]\.[0-9]\b/, `${f} should not contain P0.x-style historical refs`)
}

// F-26 : le tableau "Cache KConfig" du README doit refléter les clés
// RÉELLES de contents/config/main.xml. Échoue si une clé documentée dans
// le tableau n'existe pas dans main.xml (parser simple par regex, tolérant :
// on ne lit que la section cache et la première cellule de chaque ligne).
const readme = read('README.md')
const cacheSectionStart = readme.indexOf('## Cache KConfig')
assert.ok(cacheSectionStart >= 0, 'README must document a "Cache KConfig" section')
const nextSectionStart = readme.indexOf('\n## ', cacheSectionStart + 1)
const cacheSection = readme.slice(cacheSectionStart,
    nextSectionStart >= 0 ? nextSectionStart : readme.length)
const documentedKeys = []
for (const line of cacheSection.split('\n')) {
    if (!line.startsWith('|')) continue
    const firstCell = line.split('|')[1] || ''
    for (const m of firstCell.matchAll(/`([^`]+)`/g)) documentedKeys.push(m[1])
}
assert.ok(documentedKeys.length > 0, 'README cache table must document at least one key')
const xmlKeys = [...config.matchAll(/<entry name="([^"]+)"/g)].map(m => m[1])
for (const key of documentedKeys) {
    assert.ok(xmlKeys.includes(key),
        `README documents cache key "${key}" missing from contents/config/main.xml`)
}

// F-26 (versions) : les versions de schéma affichées dans le tableau
// (cellules **N**) doivent égaler les constantes du code — le README a déjà
// dérivé une fois (conf **3** documenté pour cacheSchemaVersion = 2).
const schemaConsts = {
    cachedConfData: /property int cacheSchemaVersion:\s*(\d+)/,
    cachedWeatherData: /property int weatherCacheSchemaVersion:\s*(\d+)/,
    cachedAnnouncements: /property int announcementsCacheVersion:\s*(\d+)/,
}
for (const [rowKey, re] of Object.entries(schemaConsts)) {
    const m = backend.match(re)
    assert.ok(m, `MawaqitBackend must define ${re}`)
    const row = cacheSection.split('\n').find(l => l.startsWith('|') && l.includes('`' + rowKey + '`'))
    assert.ok(row, `README cache table must document "${rowKey}"`)
    assert.ok(row.includes('**' + m[1] + '**'),
        `README documents schema ${rowKey} != code (${m[1]}): ${row.trim()}`)
}

console.log('resource policy checks passed')
