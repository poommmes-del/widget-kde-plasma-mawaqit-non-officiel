// Tests de politique structurelle (P0/P1) et d'empaquetage.
//
// ⚠️ Règle de conception appliquée à ce fichier : une garde qui ne peut pas
// échouer est SUPPRIMÉE, pas conservée « pour la forme ». Trois gardes
// supprimées ici mesuraient quelque chose qui ne se mesurait pas :
//
//  1. Les cinq gardes « configMain URL » (`mawaqit.net` présent dans le
//     source, `Logic.parseMawaqitUrl` présent dans le source, absence d'un
//     `RegularExpressionValidator`, et deux `includes('?\.*)?')` sur une
//     chaîne littérale qu'aucun regex QML ne produit). Mesure : trois
//     régressions vérifiées PASSAIENT — remplacer le parseur strict par un
//     `indexOf`, passer `visible: false` sur l'avertissement, réintroduire un
//     `RegularExpressionValidator` mono-ligne. La couverture comportementale
//     est désormais dans `tests/qml/tst_configmain.qml`, où l'on instancie le
//     vrai formulaire et l'on regarde `urlField.validator` et
//     `urlWarning.visible`.
//
//  2. `assert.match(cache, /if \(getProperty\(key, undefined\) === value\) return/)`
//     — un VERROU DE FORMATAGE, pas un test de politique : ajouter deux
//     espaces faisait échouer la suite. Le comportement (pas de réécriture
//     quand la valeur est inchangée) est déjà couvert par
//     `tests/qml/tst_cache_identity.qml`.
//
//  3. Le corps de `updateNextPrayer` extrait par
//     `/function updateNextPrayer\(conf\)\s*\{([\s\S]*?)\n\s*\}/` : ce motif est
//     NON GOULOT, il s'arrêtait à la première `\n\s*\}` — c'est-à-dire à la
//     fermeture du premier bloc imbriqué, donc la queue de la fonction
//     n'était pas vue. Les 6 setters se trouvent aujourd'hui AVANT cette
//     limite (le garde n'était donc pas encore faux en pratique), mais toute
//     garde écrite sur la queue aurait été silencieusement vide. Remplacé par
//     un comptage d'accolades équilibrées (voir `extractFunctionBody` et son
//     auto-test, plus bas, qui démontrent la troncature).
//
// Ce qui reste est une garde STRUCTURELLE assumée : on vérifie la forme d'un
// fichier du dépôt. Ce n'est pas du TDD behavioural, c'est une liste de
// motifs P0/P1 documentée dans le README (« Si un guard fail après ton
// refactor : ne pas le supprimer »).

import { strict as assert } from 'node:assert'
import { test } from 'node:test'
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8')
const exists = path => existsSync(new URL('../' + path, import.meta.url))
const sha256 = path =>
    createHash('sha256').update(readFileSync(new URL('../' + path, import.meta.url))).digest('hex')

// ===========================================================================
// 1. Schéma KConfig
// ===========================================================================

const config = read('contents/config/main.xml')
test('§1 — Schéma KConfig', () => {
assert.match(config, /<entry name="targetUrl" type="String">\s*<default>\s*<\/default>/,
    'targetUrl doit exister et démarrer VIDE : une URL par défaut non vide '
    + 'ferait pointer le widget vers la mosquée d\'un autre')
assert.match(config, /<entry name="cachedWeatherUuid" type="String">/,
    'la clé cache canonique de la météo (F-14) doit exister dans le schéma')
})

// ===========================================================================
// 2. F-22 : MediaPlayer paresseux
// ===========================================================================

const main = read('contents/ui/main.qml')
test('§2 — MediaPlayer paresseux', () => {
assert.match(main, /Loader\s*\{[^}]*prayerSoundLoader/s)
assert.match(main, /active:\s*false/)
assert.doesNotMatch(main, /active:\s*Plasmoid\.configuration\.enableSound/,
    'F-22: loader must not bind active to enableSound (lazy, not eager)')
assert.match(main, /prayerSoundIdleTimer/)
assert.match(main, /onEnableSoundChanged/)

// P-1 : KNotification résout son `notifyrc` PAR NOM DE COMPOSANT. Forcer
// `componentName: "plasma_workspace"` fait chercher le notifyrc de Plasma dans
// l'installation Plasma au lieu du `org.kde.plasma.mawaqit.native.notifyrc`
// embarqué dans le paquet — chaque notification perd alors `Action=Popup`
// (notifyrc:13) et les traductions `Name[fr]`/`Comment[fr]` (notifyrc:9-12).
// KPackage fournit déjà le nom de composant correct : le surcharger ne peut
// qu'être une régression.
//
// L'anchor est `^` (début de ligne) et non une recherche libre : le
// commentaire de `main.qml` qui documente ce correctif CITE le nom de la
// propriété, et une garde non ancrée échouerait sur sa propre
// documentation. Une propriété QML est toujours en début de ligne après
// son indentation, l'ancrage est donc exact — et il ne se déclenche pas
// sur un simple changement de formatage.
assert.doesNotMatch(main, /^[ \t]*componentName\s*:/m,
    'P-1 : KNotification ne doit pas surcharger componentName, sinon le '
    + 'notifyrc embarqué du paquet est ignoré (perte de Action=Popup et des '
    + 'traductions)')
})

// ===========================================================================
// 3. F-20 : PrayerFetcher expose `backend`, plus de shadowing de Item.state
// ===========================================================================

const fetcherSrc = read('contents/ui/PrayerFetcher.qml')
const backendSrc = read('contents/ui/MawaqitBackend.qml')

test('§3 — PrayerFetcher backend, pas de shadowing', () => {
assert.match(fetcherSrc, /property var backend:\s*null/)
assert.doesNotMatch(fetcherSrc, /property var state:/)
assert.doesNotMatch(fetcherSrc, /[^\w]state[^\w]*:\s*backend/,
    'F-20: old `state: backend` binding must be renamed')
assert.match(backendSrc, /backend:\s*root/)
assert.doesNotMatch(backendSrc, /[^\w]state:\s*backend/,
    'F-20: MawaqitBackend must set `backend: <root id>`, not `state:`')
})

// ===========================================================================
// 4. Symboles présents et absents dans le fetcher / le backend
// ===========================================================================

const backend = read('contents/ui/MawaqitBackend.qml')

test('§4 — Symboles fetcher/backend présents et absents', () => {
assert.match(fetcherSrc, /enableWeather/)
assert.match(fetcherSrc, /abortActiveRequests/)
assert.match(fetcherSrc, /Choisis une mosquée/)
assert.match(fetcherSrc, /capConfDataForCache/)
assert.match(fetcherSrc, /clearWeatherState/)

assert.match(read('contents/ui/MosqueSearchPane.qml'), /sanitizeSearchResults/)

assert.match(backend, /cachedConfDataVersion/)
assert.doesNotMatch(backend, /cachedWeatherDataVersion \|\| 0\)\s*\n\s*const ageMs/)
assert.match(backend, /flushImmediate/)
assert.match(backend, /property alias pFetcher: fetcherItem/)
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

assert.match(read('contents/ui/NotificationsPanel.qml'), /sourceSize\.width/)
assert.match(read('contents/ui/NotificationsPanel.qml'), /sourceSize\.height/)
})

// ===========================================================================
// 5. F5 : eventId de main.qml présent dans le notifyrc installé
// ===========================================================================

test('§5 — eventId notifyrc + son bundlé', () => {
const notifyrc = read('org.kde.plasma.mawaqit.native.notifyrc')
const eventIds = [...notifyrc.matchAll(/^\[Event\/([^\]]+)\]/gm)].map(m => m[1])
assert.ok(eventIds.length > 0, 'notifyrc must define at least one [Event/...]')
const declaredEventIds = [...main.matchAll(/eventId:\s*"([^"]+)"/g)].map(m => m[1])
assert.ok(declaredEventIds.length > 0, 'main.qml must send at least one notification event')
for (const id of declaredEventIds) {
    assert.ok(eventIds.includes(id),
        `eventId "${id}" missing from notifyrc (known: ${eventIds.join(', ')})`)
}

assert.equal(exists('contents/ui/TimeoutTimer.qml'), true)
assert.equal(exists('package.json'), true)
assert.equal(exists('README.md'), true)

// F5 : le son de prière est BUNDLÉ dans le paquet (pas de dépendance au thème
// freedesktop du système) — MediaPlayer doit référencer le fichier local et le
// fichier doit exister.
assert.match(main, /source:\s*Qt\.resolvedUrl\("\.\.\/code\/message-new-instant\.oga"\)/,
    'MediaPlayer must use the bundled oga, not a /usr/share absolute path')
assert.equal(exists('contents/code/message-new-instant.oga'), true)
})

// ===========================================================================
// 6. updateNextPrayer : les 6 setters obligatoires
// ===========================================================================
//
// Trois régressions réelles de cet historique (Lots 4, 5 et 5 fin) ont toutes
// la même signature : un setter oublié dans `updateNextPrayer`, qui bails out
// avant le stash des horaires bruts et laisse la FullView vide sans lever la
// moindre erreur. La garde doit donc porter sur le CORPS COMPLET de la
// fonction, d'où l'extraction par comptage d'accolades.

function extractFunctionBody(src, signature) {
    const at = src.indexOf(signature)
    if (at < 0) return null
    const open = src.indexOf('{', at)
    if (open < 0) return null
    let depth = 0
    let i = open
    let quote = null
    while (i < src.length) {
        const ch = src[i]
        if (quote !== null) {
            // Une accolade ou un guillemet à l'intérieur d'une chaîne ne
            // compte pas : `i18n("{a}")` ne doit pas fausser le décompte.
            if (ch === '\\') { i += 2; continue }
            if (ch === quote) quote = null
            ++i
            continue
        }
        if (ch === '"' || ch === "'" || ch === '`') { quote = ch; ++i; continue }
        if (ch === '/' && src[i + 1] === '/') {
            const nl = src.indexOf('\n', i)
            i = nl < 0 ? src.length : nl
            continue
        }
        if (ch === '/' && src[i + 1] === '*') {
            const end = src.indexOf('*/', i)
            i = end < 0 ? src.length : end + 2
            continue
        }
        if (ch === '{') ++depth
        else if (ch === '}') {
            --depth
            if (depth === 0) return src.slice(open + 1, i)
        }
        ++i
    }
    return null
}

// Auto-test de l'extracteur : sans lui, une régression de `extractFunctionBody`
// (remplacer le comptage par un `indexOf` naïf) ne ferait que « ne rien
// trouver », et les six assertions ci-dessous deviendraient silencieusement
// fausses.
test('§6 — extractFunctionBody (auto-test)', () => {
    const fixture = [
        'function updateNextPrayer(conf) {',
        '    a = conf.name || ""',
        '    if (conf.x) {',
        '        b = 1 // une accolade } dans un commentaire',
        '        c = "une accolade } dans une chaîne"',
        '        /* et } { dans un bloc */',
        '    }',
        '    d = 2',
        '}',
        'function suivante() {',
        '    e = 3',
        '}',
    ].join('\n')
    const body = extractFunctionBody(fixture, 'function updateNextPrayer(conf)')
    assert.ok(body !== null, 'l’extracteur doit trouver la fonction')
    assert.ok(body.includes('a = conf.name'), 'le début du corps est inclus')
    assert.ok(body.includes('d = 2'),
        'le corps doit aller jusqu à la DERNIÈRE accolade, pas la première imbriquée')
    assert.ok(!body.includes('e = 3'), 'le corps ne doit pas déborder sur la fonction suivante')
    // Contre-épreuve : c'est exactement ce que faisait le regex non goulot.
    const naive = fixture.match(/function updateNextPrayer\(conf\)\s*\{([\s\S]*?)\n\s*\}/)
    assert.ok(naive !== null, 'le motif historique matche bien…')
    assert.ok(!naive[1].includes('d = 2'),
        '…mais il Tronque : c’est la régression que l’extracteur corrige')
    assert.equal(extractFunctionBody(fixture, 'function inexistante('), null)
})

test('§6 — updateNextPrayer : les 6 setters obligatoires', () => {
const updateBody = extractFunctionBody(backend, 'function updateNextPrayer(conf)')
assert.ok(updateBody, 'updateNextPrayer must be defined')
assert.match(updateBody, /mosqueName\s*=\s*conf\.name/, 'mosqueName setter missing')
assert.match(updateBody, /mosqueUuid\s*=\s*conf\.mosqueUuid/,
    'mosqueUuid setter missing (regression: dropped in Lot 5 refactor, weather stuck at "")')
assert.match(updateBody, /rawConfTimes\s*=/, 'rawConfTimes setter missing')
assert.match(updateBody, /rawConfShuruq\s*=/, 'rawConfShuruq setter missing')
assert.match(updateBody, /dailyPrayerJumua\s*=\s*conf\.jumua/, 'dailyPrayerJumua setter missing')
assert.match(updateBody, /dailyPrayerJumua2\s*=\s*conf\.jumua2/,
    'dailyPrayerJumua2 setter missing (Lot 4 regression)')
})

// Ces 4 props sont écrites par updateNextPrayer + la récupération d'UUID. Elles
// NE DOIVENT PAS être `readonly` — QML lève silencieusement sur une affectation
// à une readonly, ce qui court-circuiterait updateNextPrayer avant le stash
// (FullView vide). Régression du Lot 5.
test('§6 — setters updateNextPrayer non readonly', () => {
for (const propName of ['mosqueName', 'dailyPrayerJumua', 'dailyPrayerJumua2', 'mosqueUuid']) {
    const readonlyRe = new RegExp('readonly\\s+property\\s+\\w+\\s+' + propName + '\\b')
    assert.doesNotMatch(backend, readonlyRe,
        propName + ' must not be readonly (mutated in updateNextPrayer)')
}
})

// ===========================================================================
// 7. Nombres magiques -> readonly props
// ===========================================================================

test('§7 — Nombres magiques -> readonly props', () => {
assert.doesNotMatch(backend, /interval:\s*4\s*\*\s*60\s*\*\s*60\s*\*\s*1000/,
    'use backend.refreshIntervalMs instead of 4*60*60*1000 literal')
assert.doesNotMatch(backend, /interval:\s*30000(?!\s*\/\/)/,
    'use backend.countdownTickMs instead of 30000 literal')
assert.doesNotMatch(backend, /<\s*90\s*\*\s*1000/,
    'use backend.wakeThresholdMs instead of 90*1000 literal')
assert.doesNotMatch(backend, />=\s*2\s*\*\s*60\s*\*\s*1000/,
    'use backend.wakeDebounceMs instead of 2*60*60*1000 literal')
})

// ===========================================================================
// 8. B2 : invalidation du mémo de recomposition
//
// Ce bloc ne SURVEILLE PLUS la forme de la condition du mémo : un
// `assert.match` sur `if (key === _recomposeCacheKey && dailyPrayerTimes
// .length === 6) return` est un verrou de mise en forme — il meurt sur un
// simple retour à la ligne ou un renommage de variable, exactement comme
// celui que la section 3 a supprimé pour `CacheStore`.
//
// Le comportement est désormais couvert par trois tests QML
// (`tests/qml/tst_runtime.qml`) :
//   test_recompose_reapplied_when_grid_emptied_but_payload_intact
//   test_recompose_reapplied_after_clear_mosque_state
//   test_recompose_reapplied_after_fetcher_reset
// Le premier a été vérifié tuant la mutation « retour au court-circuit par
// clé seule », c'est-à-dire l'état exact du code avant le correctif.
//
// Ce qui reste ici est de la SURVIE STRUCTURELLE : le symbole existe et il
// est appelé aux deux endroits qui vident la grille.
// ===========================================================================

test('§8 — B2 : invalidation du mémo de recomposition', () => {
assert.match(backend, /property string _recomposeCacheKey/)
assert.match(backend, /function invalidateRecomposeCache\(\)/,
    'invalidateRecomposeCache() doit exister (B2)')
// TST-06 : corps extraits par comptage d'accolades équilibrées, PAS par
// slice-to-EOF (qui couvrait toute la suite du fichier et pouvait passer sur
// un appel situé dans une autre fonction).
const backendBody = extractFunctionBody(backend, 'function clearMosqueState()')
assert.ok(backendBody, 'clearMosqueState() doit être défini (B2)')
assert.match(backendBody, /invalidateRecomposeCache\(\)/,
    'clearMosqueState() doit invalider le mémo de recomposition (B2)')
const resetBody = extractFunctionBody(fetcherSrc, 'function resetPrayerDisplayState()')
assert.ok(resetBody, 'resetPrayerDisplayState() doit être défini (B2)')
assert.match(resetBody, /invalidateRecomposeCache\(\)/,
    'resetPrayerDisplayState() doit invalider le mémo de recomposition (B2)')
})

// ===========================================================================
// 9. i18n : "Jumu'ah" ne doit pas être codé en dur
// ===========================================================================

test('§9 — i18n : "Jumu\'ah" pas codé en dur', () => {
assert.doesNotMatch(read('contents/ui/FullView.qml'), /"Jumu'ah: %1"/,
    'FullView footer must use jumuaLabel alias, not hardcoded "Jumu\'ah"')
assert.doesNotMatch(backend, /return i18n\("Jumu'ah"\)/,
    'prayerLabel must use _jumuaLabel property, not inline i18n')
})

// ===========================================================================
// 10. Pas de références historiques P0.x / P1.x dans les sources
// ===========================================================================

test('§10 — Pas de références historiques P0.x / P1.x dans les sources', () => {
for (const f of ['contents/ui/MawaqitBackend.qml', 'contents/ui/PrayerFetcher.qml',
    'contents/ui/PrayerView.qml']) {
    assert.doesNotMatch(read(f), /\bP[0-9]\.[0-9]\b/, `${f} should not contain P0.x-style historical refs`)
}
})

// ===========================================================================
// 11. B7 / P-2 / P-6 : empaquetage et licence
// ===========================================================================

const OGA = 'contents/code/message-new-instant.oga'
const LICENSE_SPDX = 'MIT AND GPL-2.0-or-later'

// B7 : `message-new-instant.oga` est une copie VERBATIM du thème son
// freedesktop.org. Le `debian/copyright` de référence classe ce fichier
// GPL-2+ (© Damien Sandras) — la version précédente de ce garde affirmait
// CC-BY-3.0 à tort (correction C4). Sans `CREDITS`, le paquet est un MIT qui
// redistribue une œuvre GPL sans mention de licence.
test('§11 — Empaquetage et licence (B7/P-2/P-6)', () => {
assert.equal(exists('CREDITS'), true,
    'B7 : CREDITS est obligatoire tant que le son GPL-2+ est embarqué')
const credits = read('CREDITS')
for (const needle of [OGA, 'GPL-2.0-or-later', 'Damien Sandras']) {
    assert.ok(credits.includes(needle),
        'CREDITS doit nommer « ' + needle + ' » (attribution GPL-2+ du son)')
}
assert.ok(read('LICENSE').includes('SPDX-License-Identifier: ' + LICENSE_SPDX),
    'LICENSE doit porter « SPDX-License-Identifier: ' + LICENSE_SPDX + ' »')
const pkg = JSON.parse(read('package.json'))
const meta = JSON.parse(read('metadata.json'))
assert.equal(pkg.license, LICENSE_SPDX, 'package.json.license doit déclarer ' + LICENSE_SPDX)
assert.equal(meta.KPlugin.License, LICENSE_SPDX, 'metadata.json KPlugin.License doit déclarer ' + LICENSE_SPDX)

// P-2 : `icon.png` (racine) est l'ASSET SOURCE du dépôt (copié dans l'archive
// par release.sh). KPackage n'installe PAS les icônes de paquet :
// `"Icon": "mawaqit-native"` est un nom de thème (QIcon::fromTheme) — la copie
// hicolor est une étape séparée, scriptée par scripts/install-icon.sh et
// documentée au README (§Racine du paquet). Le fichier doit rester identique
// à `contents/ui/favicon.png` (chargé par HeaderBar.qml).
assert.equal(exists('icon.png'), true, 'P-2 : icon.png doit exister à la racine du paquet')
assert.equal(exists('contents/images/icon.png'), false,
    'P-2 : contents/images/icon.png est un orphelin (0 référence) — c’est '
    + 'contents/ui/favicon.png que HeaderBar.qml charge à l\'exécution')
// Le README affirme que les deux fichiers sont identiques octet pour octet et
// publie leur sha256 : une dérive silencieuse rendrait cette affirmation fausse.
assert.equal(sha256('icon.png'), sha256('contents/ui/favicon.png'),
    'P-2 : l’icône racine doit rester identique à celle chargée par HeaderBar.qml')
assert.ok(read('README.md').includes(sha256('icon.png')),
    'P-2 : le sha256 publié dans le README doit correspondre au fichier réel')

// P-6 : `release.sh` refuse de builder si les deux versions divergent, et
// exige du semver (sinon le bump automatic produit une archive non
// installable). On vérifie ici la PRÉCONDITION, pas le script.
assert.equal(meta.KPlugin.Version, pkg.version,
    'P-6 : metadata.json KPlugin.Version (' + meta.KPlugin.Version
    + ') doit être ÉGAL à package.json version (' + pkg.version + ') — release.sh échoue sinon')
for (const [label, version] of [['metadata.json', meta.KPlugin.Version], ['package.json', pkg.version]]) {
    assert.match(String(version), /^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$/,
        'P-6 : la version de ' + label + ' doit être semver (reçu « ' + version + ' »)')
}
})

// ===========================================================================
// 12. P-5 : la commande d'installation documentée doit fonctionner
// ===========================================================================

const readme = read('README.md')
test('§12 — Commande d\'installation documentée (P-5)', () => {
const installLines = readme.split('\n').filter(l => l.includes('--install'))
assert.ok(installLines.length > 0, 'le README doit documenter au moins une commande kpackagetool6')
assert.ok(readme.includes('dist/mawaqit-native-*.zip'),
    'P-5 : le README doit documenter l archive sous dist/ (release.sh:23 écrit dans $ROOT/dist)')
for (const line of installLines) {
    assert.doesNotMatch(line, /\.tar\.gz|\.tgz/,
        'P-5 : KPackage n accepte qu un répertoire ou un .zip — ligne : ' + line.trim())
    // Un glob d'archive n'a de sens que relatif à dist/.
    if (/mawaqit-native-\*/.test(line)) {
        assert.ok(line.includes('dist/'),
            'P-5 : le glob d archive doit être relatif à dist/ — ligne : ' + line.trim())
    }
}
})

// P-4 : le README ne doit documenter aucun regex validator d'URL qui
// n'existe pas dans le code. On ne peut pas interdire le mot
// `RegularExpressionValidator` (le README le mentionne pour expliquer son
// absence) ; en revanche tout littéral de regex cité entre backticks doit
// exister dans le fichier qu'il décrit. C'est exactement le motif fantôme que
// l'audit avait relevé dans le README :
// `^https://(www\.)?mawaqit\.net/[a-z]{2}/(m/)?[a-z0-9._~-]+/?$`.
test('§12 — Regexes cités au README existants (P-4)', () => {
const configMain = read('contents/ui/configMain.qml')
const describedSources = [configMain, read('contents/ui/logic.js')].join('\n')
const quotedRegexes = [...readme.matchAll(/`(\/[^`\n]*\/[a-z]*)`/g)].map(m => m[1])
for (const re of quotedRegexes) {
    assert.ok(describedSources.includes(re),
        'P-4 : le README cite le littéral de regex ' + re
        + ' qui n’existe dans aucun fichier de config décrit')
}
})

// ===========================================================================
// 13. P2-6 : anti-dérive des compteurs de tests écrits dans le README
// ===========================================================================
//
// 8 des 18 fausses affirmations corrigées dans le README venaient de
// compteurs recopiés à la main. On les REGÉNÈRE et on compare.
//
// ⚠️ On n'invoque QUE `tests/logic.test.mjs` et `tests/net.test.mjs`, jamais
// le glob `tests/*.mjs` : ce fichier fait partie du glob, donc le lancer
// depuis ici re-entrerait dans resource-policy.test.mjs, qui relancerait le
// glob… indéfiniment. Le compteur global `ℹ tests N` du README n'est donc
// PAS vérifié mécaniquement et reste le seul nombre recopié à la main — un
// `test:node` à chaque/README à jour suffit à le tenir.

function runNodeSuite(file) {
    // `NODE_TEST_CONTEXT` est posé par le runner sur ses enfants : le processus
    // fils le détecterait, se prendrait pour un sous-test et n'émettrait AUCUNE
    // sortie (mesuré : 0 octet capturé, d'où un compteur illisible et un test
    // qui échoue pour la mauvaise raison). On le retire donc de l'environnement
    // du fils — sans quoi ce test serait un faux négatif permanent.
    const env = { ...process.env }
    delete env.NODE_TEST_CONTEXT
    return execFileSync(process.execPath, ['--test', file], {
        cwd: ROOT,
        encoding: 'utf8',
        stdio: ['ignore', 'pipe', 'pipe'],
        env,
    })
}

const logicRun = runNodeSuite('tests/logic.test.mjs')
const logicCount = /logic tests passed \((\d+) cas\)/.exec(logicRun)
assert.ok(logicCount,
    'logic.test.mjs doit toujours afficher son compteur de cas (sortie : '
    + JSON.stringify(logicRun.slice(-200)) + ')')
const logicReal = Number(logicCount[1])

const netRun = runNodeSuite('tests/net.test.mjs')
const netCount = /^[#ℹ] pass (\d+)/m.exec(netRun)
assert.ok(netCount,
    'net.test.mjs doit toujours afficher son compteur de tests (sortie : '
    + JSON.stringify(netRun.slice(-200)) + ')')
const netReal = Number(netCount[1])

function readmeCounterFor(suite, unit) {
    const row = readme.split('\n')
        .find(l => l.includes('`' + suite + '`') && l.includes('**'))
    assert.ok(row, 'le README doit documenter le compteur de ' + suite)
    const m = new RegExp('\\*\\*(\\d+)\\*\\*\\s*' + unit).exec(row)
    assert.ok(m, 'compteur ' + unit + ' illisible pour ' + suite + ' : ' + row.trim())
    return { declared: Number(m[1]), row: row.trim() }
}

test('§13 — Compteur logic.test.mjs du README (P2-6)', () => {
    const { declared, row } = readmeCounterFor('logic.test.mjs', 'cas')
    assert.equal(declared, logicReal,
        'P2-6 : le README annonce ' + declared + ' cas pour logic.test.mjs, '
        + 'la suite en produit ' + logicReal + '. ' + row)
})
test('§13 — Compteur net.test.mjs du README (P2-6)', () => {
    const { declared, row } = readmeCounterFor('net.test.mjs', 'tests')
    assert.equal(declared, netReal,
        'P2-6 : le README annonce ' + declared + ' tests pour net.test.mjs, '
        + 'la suite en contient ' + netReal + '. ' + row)
})
// Le bloc « Commandes de référence » du README recopie le même nombre : il
// doit être cohérent avec le tableau, sinon les deux se contredisent.
test('§13 — Bloc Commandes de référence cohérent (P2-6)', () => {
assert.ok(readme.includes('"logic tests passed (' + logicReal + ' cas)"'),
    'P2-6 : le bloc Commandes de référence du README doit citer '
    + '"logic tests passed (' + logicReal + ' cas)"')
})

// --- P2-6b : anti-dérive de la colonne « Lignes » du tableau d'inventaire --
//
// C'est la colonne qui a le plus dérivé (audit I2 : `tst_compact.qml` annoncé
// 835 → réel 989 ; total annoncé 13 213 → réel 13 837). Chaque ligne
// `| `chemin` | N | …` est comparée au `wc -l` réel du fichier (nombre de
// `\n`) ; les binaires du tableau sont notés `—` et sans objet. Les autres
// tableaux du README n'ont pas de colonne numérique après un chemin entre
// backticks (vérifié), le motif ne capte donc que l'inventaire.
test('§13b — Colonne Lignes de l\'inventaire README (P2-6b)', () => {
    const rows = [...readme.matchAll(/^\| `([^`]+)` \| (\d+) \|/gm)]
    assert.ok(rows.length >= 35,
        'P2-6b : tableau d’inventaire introuvable dans le README (vu '
        + rows.length + ' lignes chiffrées)')
    for (const [, rel, declaredStr] of rows) {
        assert.ok(exists(rel),
            'P2-6b : le README inventorie ' + rel + ' qui n’existe pas')
        const real = (read(rel).match(/\n/g) || []).length
        assert.equal(Number(declaredStr), real,
            'P2-6b : le README annonce ' + declaredStr + ' lignes pour ' + rel
            + ', le fichier en fait ' + real + ' — régénérer la colonne Lignes')
    }
    const tstFiles = readdirSync(new URL('../tests/qml', import.meta.url))
        .filter(f => /^tst_.+\.qml$/.test(f))
    assert.equal(tstFiles.length, 15,
        'P2-6b : le dépôt contient ' + tstFiles.length
        + ' fichiers tst_*.qml, le README en annonce 15')
    assert.match(readme, /15 fichiers\s+`tst_\*\.qml`/,
        'P2-6b : le README doit annoncer « 15 fichiers `tst_*.qml` »')
})

// --- §14 : seam de configuration injectable de main.qml (TST-04) --------
//
// L'instanciation comportementale de main.qml est impossible sous
// qmltestrunner (PlasmoidAttached exige le shell, voir tst_main.qml) et la
// lecture XHR file:// y est désactivée : la garde du seam est donc une
// garde source, ici, où la lecture de fichiers est native.
test('§14 — Seam plasmoidConfig/_cfg de main.qml (TST-04)', () => {
    assert.ok(main.includes('property var plasmoidConfig'),
        'TST-04 : seam plasmoidConfig absent de main.qml')
    assert.ok(main.includes('_cfg'),
        'TST-04 : _cfg absent de main.qml')
    assert.ok(!main.includes('Plasmoid.configuration.enable'),
        'TST-04 : accès direct Plasmoid.configuration.enable* résiduel '
        + 'dans main.qml (passer par _cfg)')
    assert.ok(!main.includes('Plasmoid.configuration.targetUrl'),
        'TST-04 : accès direct Plasmoid.configuration.targetUrl résiduel '
        + 'dans main.qml (passer par _cfg)')
})

console.log('resource policy checks passed (logic=' + logicReal
    + ' cas, net=' + netReal + ' tests)')
