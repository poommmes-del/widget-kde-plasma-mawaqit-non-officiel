# Mawaqit Native

KDE Plasma 6 plasmoid (QML/JS, Qt 6) affichant les horaires de prière d'une
mosquée configurée via [mawaqit.net](https://mawaqit.net), avec météo locale
par mosquée, annonces, et notifications KDE natives.

**Note projet : 8/10** (post Lots 1-5 + 2 régressions rattrapées). Solide
pour usage personnel, distribution publique = besoin de CI + tests visuels
runtime complets + i18n `.po`.

---

## Sommaire

1. [Fonctionnalités](#fonctionnalités)
2. [Architecture](#architecture)
3. [Fichiers](#fichiers)
4. [Flux de données](#flux-de-données)
5. [Cache KConfig + schema versions](#cache-kconfig--schema-versions)
6. [Friday Dhuhr → Jumua substitution](#friday-dhuhr--jumua-substitution)
7. [Patterns critiques](#patterns-critiques)
8. [Tests](#tests)
9. [Anti-régression guards](#anti-régression-guards)
10. [Commandes dev](#commandes-dev)
11. [Installation / restart](#installation--restart)
12. [Sécurité](#sécurité)
13. [Historique régressions résolues](#historique-régressions-résolues)
14. [Pièges connus](#pièges-connus)
15. [Licence](#licence)

---

## Fonctionnalités

- Recherche mosquée par nom/ville ou URL directe (allowlist `mawaqit.net`).
- Géolocalisation IP optionnelle, contrôlée par config, avec endpoints HTTPS
  centralisés (`ipwho.is`, fallback `ipapi.co`).
- 6 horaires quotidiens (Fajr, Chourouk, Dhuhr, Asr, Maghrib, Isha).
- **Jumua substitué à Dhuhr le vendredi** (label + heure), 2ème Jumua
  optionnelle affichée dans le footer uniquement.
- Prochaine prière + countdown adaptatif (1 s sous 70 s, 30 s sinon).
- Highlight box 1 min au début de chaque prière (couleur verte Kirigami
  `positiveTextColor`).
- Notification KDE native + son court au début de chaque prière (toggles).
  Audio paresseux (F-22) : `MediaPlayer` sous `Loader` inactif au repos
  (aucun pipeline alloué au démarrage), activé juste avant `play()`,
  détruit après 60 s d'inactivité ; son bundlé
  (`contents/code/message-new-instant.oga`, pas de dépendance au thème
  système).
- Météo par mosquée (UUID), refresh auto à chaque fetch conf + TTL cache 45 min.
- Annonces mosquée (HTML mobile parsé), image viewer plein écran, allowlist
  HTTPS `mawaqit.net`.
- Refresh manuel avec cooldown 10 s (anti-spam).
- Image viewer plein écran avec allowlist d'images (`*.mawaqit.net`).
- Panneaux recherche/annonces lazy-loaded pour réduire mémoire au repos.

---

## Architecture

```
PlasmoidItem (lifecycle + config bindings)
└── MawaqitBackend.qml ──── state owner (mosqueName, dailyPrayerTimes,
    │                       countdown, weather, announcements)
    ├── CacheStore.qml ──── écritures KConfig via debounced setProperty
    │                       (1500 ms) + clear(keys) groupé sur le même chemin
    │                       débouncé + flushImmediate() forcé, API
    │                       `getProperty`/`setProperty`/`clear` (lectures
    │                       pending-aware)
    ├── PrayerFetcher.qml ─ HTTP XHR + 4 TimeoutTimer guards + RetryHelper
    │   ├── TimeoutTimer.qml ─ reusable fetch-id+abort wrapper (4 instances)
    │   ├── RetryHelper.qml ─ exponential backoff state machine
    │   └── net.js ────── httpGet/httpGetAsync XHR wrapper
    └── logic.js (.pragma library) ── PURE helpers (parsing, validation,
                                       endpoints, mapping, cache cap,
                                       weather parser)
```

**Logique pure dans `logic.js`** (testable avec `node --test`, sans QML).
**Effets de bord (réseau, KConfig, UI) dans les .qml**.

### Responsabilités strictes

- `MawaqitBackend.qml` = **state owner**. Ne fetch PAS. Appelle
  `pFetcher.fetchX()` pour déclencher, reçoit les setters.
- `PrayerFetcher.qml` = **network**. Annule les XHR en vol via
  `++activeFetchId/weatherFetchId/announcementsFetchId` (race-free).
- `CacheStore.qml` = **disk**. Tous les writes cache passent par lui :
  `setProperty` et `clear(keys)` débouncés 1.5 s (pas de re-write si valeur
  inchangée, `_pending` des autres clés préservé par `clear` ciblé),
  `flushImmediate()` pour forcer l'écriture (purges au démarrage,
  changement de mosquée). Lecteurs pending-aware via `getProperty`.
  Schema version tracking (conf **2**, météo **3**, annonces **1**).
- `logic.js` = **pure**. Aucun side effect, aucune dépendance QML. Endpoints
  réseau centralisés ici.
- `FullView.qml` = **lazy UI**. Charge Search/Notifications seulement quand
  les panneaux sont ouverts.

---

## Fichiers

| Fichier | Lignes | Rôle |
|---|---:|---|
| `contents/ui/main.qml` | 168 | PlasmoidItem, alias root, Connections onConfig |
| `contents/ui/MawaqitBackend.qml` | 563 | State + lifecycle, appelle pFetcher |
| `contents/ui/PrayerFetcher.qml` | 439 | HTTP + 4 TimeoutTimer + retry |
| `contents/ui/FullView.qml` | 177 | Popup 3-stack + lazy-load config/notifs |
| `contents/ui/PrayerView.qml` | 118 | Highlight box + ListView 6-slot |
| `contents/ui/NotificationsPanel.qml` | 215 | Annonces + image viewer |
| `contents/ui/MosqueSearchPane.qml` | 309 | Search API + géoloc optionnelle + résultats |
| `contents/ui/HeaderBar.qml` | 84 | Header (mosque + bell + refresh + gear) |
| `contents/ui/CompactView.qml` | 133 | Panel compact 2 lignes **centrées** (horizontal + vertical) |
| `contents/ui/TimeoutTimer.qml` | 62 | Fetch-id+abort wrapper réutilisable |
| `contents/ui/RetryHelper.qml` | 35 | Backoff exponentiel |
| `contents/ui/CacheStore.qml` | 102 | KConfig debounced |
| `contents/ui/configMain.qml` | 85 | UI config page |
| `contents/ui/logic.js` | 491 | PURE helpers (testable) |
| `contents/code/net.js` | 151 | XHR wrapper |
| `contents/config/main.xml` | 72 | Schéma KConfig |
| `tests/logic.test.mjs` | 649 | helpers purs + cache minimal + endpoints |
| `tests/net.test.mjs` | 362 | XHR wrapper mock |
| `tests/naming.test.mjs` | 78 | 11 patterns grep anti-régression |
| `tests/resource-policy.test.mjs` | 338 | guards structurels P0/P1 |
| `tests/qml/tst_runtime.qml` | 381 | smoke tests runtime QML (Qt6 qmltestrunner) |
| `tests/qml/tst_http_status.qml` | 35 | classification HTTP retryable (qmltestrunner) |
| `tests/qml/tst_compact.qml` | 80 | CompactView : **centrage des 2 lignes**, débordement sans elide sur grant étroit, cap largeur 260 px |

**Total : ~5 000 lignes (code + tests).**

---

## Flux de données

### Sur ouverture / premier fetch

```
Component.onCompleted (MawaqitBackend)
    ↓
load cachedConfData + cachedSlug
    ↓
if (slug matches current) applyConfData(cached)
    ↓
if cachedAnnouncements fresh: hydrate announcements + seed fetcher TTL
    ↓ (async parallel)
pFetcher.fetchAnnouncements()        ← en parallèle
pFetcher.fetchNextPrayer()           ← en parallèle
    ↓
HTTP search API → conf (name, times[], jumua, jumua2, uuid, ...)
    ↓
state.applyConfData(conf)
    ↓
updateNextPrayer(conf) → 6 setters (voir section suivante)
    ↓
pFetcher.fetchWeather(mosqueUuid)    ← nouvelle UUID
    ↓
HTTP weather API → weather payload → state.temperature, weatherIconName, ...
    ↓
persistPrayerCache(conf) → KConfig.setProperty debounced 1.5s
```

### Sur changement de mosquée (config panel)

```
User sélectionne mosquée → setTargetUrl(url)
    ↓
settings.targetUrl = normalized
    ↓
Connections.onTargetUrlChanged (main.qml)
    ↓
pFetcher.abortActiveRequests()       ← annule les XHR en vol
pFetcher.clearAnnouncementsCache()   ← reset annonces
pFetcher.fetchNextPrayer()           ← nouveau fetch
    ↓ (même chaîne que ci-dessus)
```

### Sur tick countdownTimer (30 s → 1 s sous 70 s)

```
Timer countdownTimer: interval countdownTickMs (30000)
                      → countdownRampUpIntervalMs (1000) quand il reste
                        ≤ countdownRampUpMs (70 s) avant la prochaine prière
    ↓ à chaque fire
checkForDayRollover()                ← toDateString() changé → fetchNextPrayer
handleWakeOrClockJump()              ← gap > wakeThresholdMs (90 s) entre deux
                                       ticks → recompose + fetchNextPrayer
                                       (debounce wakeDebounceMs = 2 min)
recalculateCountdown()               ← countdown text (dirty check)
updateCountdownTimerInterval()       ← rampe 30 s ↔ 1 s
updatePrayerHighlight()              ← fenêtre active 1 min + notification
                                       de secours (elapsed < 2 s)
```

Le refresh réseau 4 h est un `Timer` séparé (`refreshTimer`), pas un
compteur dans le tick. En parallèle, `prayerNotificationTimer` (one-shot,
`repeat: false`) est ré-armé par `schedulePrayerNotification()` à
`nextPrayerDate - _now()` **exact** — la notification ne dépend donc pas
d'un tick 1 Hz qui tomberait dans la fenêtre de la prière ;
`emitDuePrayerNotification()` re-vérifie la date et déduplique avant
d'émettre `prayerStarted`.

---

## Cache KConfig + schema versions

| Clé | Type | TTL | Schema version | Rôle |
|---|---|---|---|---|
| `targetUrl` | String | n/a | n/a | URL mosquée active |
| `uiLocale` | String | n/a | n/a | Langue explicite de l'URL (config panel, défaut `fr`) |
| `cachedConfData` | String (JSON) | 24h | **2** | Payload conf minimal (`name`, `city`, `times`, `shuruq`, `jumua`, `jumua2`, `slug`, `mosqueUuid`) |
| `cachedConfDataTs` | Int | - | - | Unix seconds du cache conf |
| `cachedConfSlug` | String | - | - | Slug mosquée du cache |
| `cachedConfDataVersion` | Int | - | - | Pour purge auto si schéma change |
| `cachedWeatherData` | String (JSON) | 45 min | **3** | Weather payload (sanitized) |
| `cachedWeatherDataTs` | Int | - | - | Unix seconds |
| `cachedWeatherUuid` | String | - | - | UUID mosquée du cache météo |
| `cachedWeatherDataVersion` | Int | - | - | Pour purge si schéma change |
| `cachedWeatherCity` | String | - | - | Legacy compat (même valeur que Uuid) |
| `cachedMosqueUuid` | String | - | - | UUID mosquée pour recovery si API fail |
| `cachedAnnouncements` | String (JSON) | 5 min | **1** | Annonces mosquée |
| `cachedAnnouncementsTs` | Int | - | - | Unix seconds |
| `cachedAnnouncementsSlug` | String | - | - | Slug mosquée du cache annonces |
| `cachedAnnouncementsVersion` | Int | - | - | Pour purge si schéma change |
| `enableWeather`, `enableSound`, `enableHtmlFallback`, `enableNotifications`, `enableGeoLocation` | Bool | n/a | n/a | Toggles user |

### Règle de bump

**TOUJOURS** bumper `cacheSchemaVersion`, `weatherCacheSchemaVersion`, ou
`announcementsCacheSchemaVersion` quand on change la **forme** du payload sérialisé. Le `Component.onCompleted`
purge auto si version mismatch.

```qml
Component.onCompleted: {
    if (Number(settings.cachedConfDataVersion || 0) !== cacheSchemaVersion) {
        pCache.clear(["cachedConfData", "cachedConfDataTs", "cachedConfDataVersion", "cachedConfSlug"])
    }
    // Pareil pour weather
}
```

### Cache key weather (UUID-keyed)

`tryReadWeatherCache(settings, cityKey, schemaVersion, ttlMs)` retourne
`null` si `cachedWeatherUuid !== cityKey`. Donc changement de mosquée =
cache miss forcé = HTTP refetch.

---

## Friday Dhuhr → Jumua substitution

Le vendredi, le slot Dhuhr (index 2) est remplacé par Jumua (label + heure).

### Mécanisme

`MawaqitBackend._recomposeTimes()` :

```qml
function _recomposeTimes() {
    const isFri = Logic.isFriday(_now())          // _now() = nowOverrideMs ou horloge réelle
    const useJumua = isFri && dailyPrayerJumua
    const key = _now().toDateString() + "|" + (useJumua ? dailyPrayerJumua : "-")
                + "|" + rawConfTimes.join(",") + "|" + rawConfShuruq
    if (key === _recomposeCacheKey) return        // ← cache hit
    dailyPrayerTimes = useJumua
        ? Logic.mapDailyPrayerTimes(rawConfTimes, rawConfShuruq, dailyPrayerJumua, true)
        : Logic.mapDailyPrayerTimes(rawConfTimes, rawConfShuruq)
    _recomposeCacheKey = key
    _recomposeCacheResult = dailyPrayerTimes
}
```

Appelé dans :
- `updateNextPrayer(conf)` après stasher `rawConfTimes`/`rawConfShuruq`
- `refreshFromCurrentDailyTimes()` à chaque tick 30 s (day-rollover re-eval)

**Cache hit** = skip l'allocation, 6 Date allocs évitées par tick.

### API JSON field

Le payload conf contient `jumua` (HH:mm) et `jumua2` (HH:mm optionnel).
Toujours utiliser `|| ""` pour défaut vide.

### Limite assumée

Jumua2 reste **purement footer info**, jamais intégrée à
`computeNextPrayer` ni substituée (sinon casserait les 6 bindings
PrayerView). Si tu veux la 2ème comme 7ème slot vendredi, il faut
étendre `mapDailyPrayerTimes` pour un 7ème index — pas fait.

---

## Patterns critiques

### 1. `updateNextPrayer` — 6 setters obligatoires

```qml
function updateNextPrayer(conf) {
    mosqueName = conf.name || ""
    if (conf.mosqueUuid) mosqueUuid = conf.mosqueUuid
    rawConfTimes = Array.isArray(conf.times) ? conf.times : []
    rawConfShuruq = conf.shuruq || ""
    dailyPrayerJumua = conf.jumua || ""
    dailyPrayerJumua2 = conf.jumua2 || ""
    lastPrayerDataDay = _now().toDateString()
    _recomposeTimes()
    if (conf.announcements && conf.announcements.length > 0) {
        updateAnnouncements(conf.announcements)
    }
    refreshFromCurrentDailyTimes()
}
```

⚠️ **`mosqueUuid` est écrit CONDITIONNELLEMENT** (`if (conf.mosqueUuid)`) :
un payload sans UUID (ex. fallback HTML sans div weather) ne doit PAS
écraser l'UUID déjà récupéré du cache dans `Component.onCompleted` (le
chemin de récupération UUID-only en dépend). Régression couverte par
`test_update_next_prayer_keeps_existing_uuid_when_payload_omits_it`
(`tests/qml/tst_runtime.qml`).

⚠️ **Ces 6 setters NE DOIVENT PAS être `readonly`** (QML throw silencieux
sur assignation readonly → fonction bails out → FullView vide).

⚠️ **Tous les 6 doivent rester présents** après chaque refactor. Bug
pattern : on en oublie un à chaque touch. Voir section "Historique
régressions résolues".

`applyConfData(conf)` = compound wrapper : `updateNextPrayer(conf) +
pFetcher.fetchWeather(mosqueUuid)`. Use pour : API success, HTML
fallback success, cache reload. PAS pour : UUID-only recovery path
(utiliser `updateNextPrayer + pFetcher.fetchWeather` direct).

### 2. Magic numbers → readonly props (cohérence)

Tous les intervals/timeouts/thresholds sont en `readonly property` au
sommet de `MawaqitBackend.qml` :

```qml
readonly property int refreshIntervalMs: 4*60*60*1000     // 4h
readonly property int countdownTickMs: 30000               // 30s
readonly property int countdownRampUpMs: 70*1000           // 70s
readonly property int countdownRampUpIntervalMs: 1000      // 1s
readonly property int wakeThresholdMs: 90*1000             // 1.5 min
readonly property int wakeDebounceMs: 2*60*1000            // 2 min
readonly property int weatherCacheTtlMs: 45*60*1000        // 45 min
property int cacheSchemaVersion: 2
readonly property int weatherCacheSchemaVersion: 3
```

Test anti-régression : `resource-policy.test.mjs` assert qu'aucun
`4*60*60*1000` / `30000` / `90*1000` / `2*60*1000` littéral dans
`MawaqitBackend.qml`.

### 3. TimeoutTimer — wrapper réutilisable

4 fetch sites (api / htmlFallback / weather / announcements) partagent
un même pattern : `fetchId` + `abortFn` + `onTriggered` guard. Wrapper
dans `TimeoutTimer.qml` avec `start(id, abort)`, `stop()` (succès, sans abort),
`cancel()` (abort silencieux), signal `timeout(id)`.

```qml
TimeoutTimer {
    id: apiTimeoutTimer
    intervalMs: fetcher.apiTimeoutMs
    onTimeout: function(fetchId) {
        if (!state || fetchId !== fetcher.activeFetchId) return
        fetcher.handleApiFetchFailure(fetchId, i18n("Timeout réseau API"))
    }
}
```

Usage : `apiTimeoutTimer.start(fetchId, handle.abort)`. `stop()` désarme
seulement le timer après succès ; `cancel()` abort la requête en vol.

### 4. Config URL — regex strict + commit validé

`configMain.qml:30` regex du validator :
```
^https://(www\.)?mawaqit\.net/[a-z]{2}/(m/)?[a-z0-9._~-]+/?$
```
Pas de query/fragment/path supplémentaire. `/fr/slug` et `/fr/m/slug`
sont acceptés, puis canonicalisés vers `/fr/slug`.

`cfg_targetUrl` n'est **pas** un alias de `urlField.text` : le commit se
fait uniquement depuis `onAccepted`/`onEditingFinished`, gate par
`acceptableInput` — une URL invalide n'atteint jamais la config (la
propriété garde sa dernière valeur valide) et un `Kirigami.InlineMessage`
inline affiche l'erreur de format.

### 5. capConfDataForCache — null uniforme

`Logic.capConfDataForCache(conf)` retourne `null` pour TOUS les cas
d'erreur (input invalide, payload > 256 KB, JSON.stringify throw
cyclic). Caller gate sur `=== null` pour skip l'écriture.

### 6. Image URL allowlist

`isSafeRemoteImageUrl(raw)` allowlist `https://*.mawaqit.net/*`.
Bloque `javascript:`, `data:`, `file:`, http non-TLS, domaines tiers,
URL > 2048 chars.

### 7. Forwarders dans MawaqitBackend = INTERDIT

Pas de `function fetchX() { pFetcher.fetchX() }` indirection. Toujours
`backend.pFetcher.X()` ou wrapper root (PlasmoidItem). HeaderBar.qml
appelle `rootNode.backend.fetchNextPrayer()` (root = PlasmoidItem
possède un alias `backend`).

### 8. i18n : pas de string hardcoded

Toutes les strings UI passent par `i18n()`. Labels dynamiques
("Jumu'ah") sont des readonly props du backend exposées via alias
main.qml (`jumuaLabel: backend._jumuaLabel`).

### 9. Horloge injectée `nowOverrideMs` + dédup notifications

`MawaqitBackend` expose `property real nowOverrideMs: -1` : `-1` =
horloge réelle, sinon epoch-ms. Tous les chemins qui dépendent de la
date lisent `_now()` (jamais `new Date()`/`Date.now()` directement) :
`_recomposeTimes`, `prayerLabel`, `recalculateCountdown`,
`schedulePrayerNotification`, `emitDuePrayerNotification`,
`updatePrayerHighlight`, `checkForDayRollover`, `handleWakeOrClockJump`,
`updateNextPrayer`. Les tests QML s'en servent pour rendre déterministes
la substitution Jumua du vendredi, le rollover jour et la détection
wake/clock-jump.

La **clé de dédup notification** est `"PrayerName|HH:mm"` (champ
`lastPlayedPrayerTime`), réinitialisée quand le jour change et par
`clearMosqueState()` — deux prières au même HH:mm ou une nouvelle mosquée
republiant un horaire déjà joué ce jour ne s'avalent pas mutuellement.

### 10. HTTP 4xx (hors 408/429) = non-retryable

`Logic.isRetryableHttpStatus` : erreurs transport (0/undefined) et 408/429
= retryable ; les autres 4xx = **permanent** (mosquée absente/interdite).
Sur 4xx non-retryable, `PrayerFetcher.handleNonRetryableFailure` coupe le
fallback HTML ET le budget de retry, et affiche
`"Mosquée introuvable ou accès refusé (HTTP %1)"`. Coverage :
`tests/qml/tst_http_status.qml` + `logic.test.mjs`.

### 11. CompactView — les 2 lignes TOUJOURS centrées

**Invariant visuel** : dans la compact view, les deux lignes (1ère :
`prayerLabel` / `verticalStatusLabel`, 2ème : `countdownLabel` /
`verticalCountdownLabel`) doivent être centrées horizontalement dans le
widget, panneau horizontal ET vertical.

`horizontalAlignment: Text.AlignHCenter` seul est **sans effet** : dans une
`Column`, chaque label garde sa largeur naturelle et est posé à gauche
(`x = 0`) — l'alignement interne ne centre rien tant que le label n'est pas
plus large que son texte. Le mécanisme qui centre :

```qml
anchors.horizontalCenter: parent.horizontalCenter
```

sur CHACUN des 4 labels. La `Column` prend la largeur du widget
(imposée par le `StackLayout`), donc ancrer le centre du label sur celui
de la colonne centre la ligne — tout en conservant la largeur naturelle :
si le panel accorde moins que le texte, il déborde **symétriquement** des
deux côtés, jamais élidé (comportement historique, cap anti-stretch de
260 px dans `Layout.minimumWidth`).

**Ne jamais** remplacer l'ancre par un simple `width: parent.width` :
ça réactiverait l'elide (`"M..."`) sur panel étroit, regression interdite
(test `test_compact_does_not_elide_prayer_on_narrow_grant`).

Régression couverte par
`test_compact_both_lines_centered` (`tests/qml/tst_compact.qml`) : centre
de chaque label == centre de la colonne, tolérance 1 px. Si un refactor
casse le centrage, ce test échoue.

---

## Tests

```sh
npm test      # Node suites + Qt6 qmltestrunner smoke
```

| Suite | Asserts | Couvre |
|---|---:|---|
| `logic.test.mjs` | 53 | helpers purs (validation URL, parsing conf, mapping times, Friday pipeline, day-rollover, weather parser, sanitize, image URL safety, search input Unicode/contrôle, classification HTTP retryable, cache minimal, endpoints géoloc) |
| `net.test.mjs` | 11 | XHR wrapper mock (success/error/abort/headers/timeout/maxResponseChars) |
| `naming.test.mjs` | 11 patterns | grep anti-régression sur renommages |
| `resource-policy.test.mjs` | structural | guards P0/P1 (voir section suivante) |
| `tests/qml/tst_runtime.qml` | 15 | smoke runtime QML : `MawaqitBackend` (updateNextPrayer, UUID preserved, notif exacte + dédup, rollover/wake via `nowOverrideMs`, cadence countdown), `PrayerFetcher` (cooldown, abort/fetchId, 4xx non-retryable), `RetryHelper` (backoff borné, épuisement, reset), load `FullView`/`main.qml` |
| `tests/qml/tst_fullview.qml` | 4 | lazy-load FullView : panneaux recherche/annonces non instanciés au repos, créés/détruits à l'ouverture, `resetInternalPanels()` safe |
| `tests/qml/tst_http_status.qml` | 4 | `Logic.isRetryableHttpStatus` (0/undefined retryable, 408/429 retryable, autres 4xx non-retryable) |
| `tests/qml/tst_compact.qml` | 3 | CompactView : **centrage des 2 lignes** (centre label == centre colonne ±1 px), débordement sans elide sur grant étroit, cap largeur demandée 260 px |
| `tests/qml/tst_delegates.qml` | 3 | Delegates F-24 : PrayerView rend les 6 slots (labels + heures via `index` requis), NotificationsPanel rend `modelData` (titre/contenu), séparateur caché sur le dernier item |

Sortie réelle du runner Node : `tests 4, pass 4` (les compteurs
d'asserts ci-dessus sont ceux que chaque fichier print lui-même).
Sortie réelle de `qmltestrunner` : `Totals: 101 passed, 0 failed` (fonctions
`test_` + cas init/cleanup de chaque fichier).

### Commandes utiles

```sh
# Run un fichier
node --test tests/logic.test.mjs

# Runtime QML smoke (binaire résolu via scripts/qt-tool.sh :
# $QML_TESTRUNNER, sinon /usr/lib/qt6/bin, sinon PATH)
npm run test:qml

# Lint QML (zéro warning pertinent ; suppressions `// qmllint disable`
# réservées à i18n et aux imports qui initialisent i18n — voir rapport Task 9)
npm run lint:qml

# CodeGraph
codegraph sync    # sync changes to .codegraph/codegraph.db
codegraph status  # up to date?
codegraph context "<task>"  # generate LLM context for a task
```

---

## Anti-régression guards

Dans `tests/resource-policy.test.mjs`, asserts structurels qui échouent
si tu casses involontairement un pattern P0/P1 :

1. **5 setters obligatoires dans `updateNextPrayer`** (mosqueName,
   rawConfTimes, rawConfShuruq, dailyPrayerJumua, dailyPrayerJumua2) +
   `mosqueUuid` (ajouté après bug Lot 5 fin).
2. **4 props non-readonly** : `mosqueName`, `dailyPrayerJumua`,
   `dailyPrayerJumua2`, `mosqueUuid` (sinon QML throw silencieux).
3. **Pas de magic numbers littéraux** : `4*60*60*1000`, `30000`,
   `90*1000`, `2*60*1000` interdits dans `MawaqitBackend.qml`.
4. **`_recomposeCacheKey`** existe + utilisé.
5. **`TimeoutTimer.qml`** existe.
6. **Pas de `"Jumu'ah: %1"` hardcoded** dans `FullView.qml` (doit
   utiliser `rootNode.jumuaLabel`).
7. **Pas de `i18n("Jumu'ah")` inline** dans `prayerLabel` (doit
   utiliser `_jumuaLabel`).
8. **Forwarders absents** : pas de `function X() { pFetcher.X() }`
   dans `MawaqitBackend.qml`.
9. **`fetchFailureCount`** absent (Lot 1 cleanup).
10. **`backend.clearWeatherState()`** appelé dans `main.qml`.
11. **Smoke QML réel** : `tst_runtime.qml` doit charger
    `MawaqitBackend.qml`, `PrayerFetcher.qml`, `FullView.qml`, `main.qml`.
12. **Cache annonces frais seed fetcher TTL** :
    `pFetcher.announcementsLastFetchTsSec = annsTsSec` et
    `pFetcher.announcementsLastFetchSlug = annsSlug`.
13. **Pas de commentaires historiques P0.x/P1.x** dans source files.

Si un guard fail après ton refactor : **ne pas le supprimer**, trouver
pourquoi le pattern a été enfreint (souvent c'est un vrai bug).

---

## Commandes dev

```sh
# Lint (résolution binaire : voir scripts/qt-tool.sh)
npm run lint:qml

# Tests Node + runtime QML smoke (Node >= 20, testé avec Node 24)
npm test
node --test tests/logic.test.mjs    # un fichier

# CodeGraph
codegraph sync
codegraph status
codegraph context "add new feature X"
codegraph impact updateNextPrayer    # what calls this function

# Restart Plasma (après modif QML) — le nom d'unit contient un hash de
# session, d'où le glob (vérifié : `systemctl --user list-units | grep plasmashell`)
systemctl --user restart 'app-plasmashell@*.service'

# Backup complet
cp -r . /tmp/opencode/mawaqit-native-backup-$(date +%Y%m%d-%H%M%S)/
```

---

## Installation / restart

### Déployer pour l'utilisateur courant

```sh
# Option A : kpackagetool6 (enregistre dans la base plasma, Plasma 6)
kpackagetool6 --type Plasma/Applet --install .

# Option B : archive blanche via le script de release (recommandé —
# `cp -r .` embarquerait .git, tests/, review.md et outillages)
./scripts/release.sh
# puis :
kpackagetool6 --type Plasma/Applet --install mawaqit-native-*.tar.gz
```

### Recharger après modif QML

```sh
systemctl --user restart 'app-plasmashell@*.service'
```

(Les modifs QML sont prises en compte au reload, pas besoin de
réinstaller. Seuls les changements de `metadata.json` ou
`contents/config/main.xml` peuvent nécessiter `kpackagetool6 --upgrade`.)

### Vérifier l'état

```sh
pgrep -af plasmashell | head -1
# Journal QML errors (user session bus requis)
sudo -u ta XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
  journalctl --user -u plasma-plasmashell --since '30 seconds ago' --no-pager \
  | grep -iE "qml|error|mawaqit" | grep -v KPackageStructure
```

### Cache utilisateur

`~/.config/plasma-org.kde.plasma.desktop-appletsrc` contient les
settings + cache keys. Pour reset complet :

```sh
# Trouver le group du plasmoid
grep -A 50 "org.kde.plasma.mawaqit.native" ~/.config/plasma-org.kde.plasma.desktop-appletsrc
# Supprimer le block [Containments][X][Applets][Y][Configuration]
```

---

## Sécurité

- **URL mosquée** : regex `^https://(www\.)?mawaqit\.net/[a-z]{2}/(m/)?[a-z0-9._~-]+/?$`
  (pas de query/fragment). Validation côté QML + côté logic.js.
- **Image URL** : allowlist `https://*.mawaqit.net/*` (rejette
  `javascript:`, `data:`, `file:`, http, domaines tiers, > 2048 chars).
- **Search input** : accepte tous les scripts Unicode (arabe, cyrillique…),
  rejette uniquement caractères de contrôle (Cc) et de format (Cf :
  zero-width, bidi overrides), cap 256 chars. Terme injecté via
  `encodeURIComponent` en query param + rendu `PlainText` → pas de
  surface d'injection pour ponctuations/schémas.
- **HTML mosquée** : cap 2 MB avant scan (defense DoS).
- **Payload conf** : cap 256 KB avant écriture cache (`capConfDataForCache`).
- **Concurrent XHR** : anti-race via `++fetchId` (3 IDs séparés :
  prayer / weather / announcements).
- **Refresh spam** : cooldown 10 s sur bouton.
- **Headers HTTP** : defaults OK (Accept, User-Agent standard).
- **No eval/Function()** : aucun dynamic code execution.

---

## Historique régressions résolues

### Lot 4 bug — `dailyPrayerJumua2` setter dropped

Refactor de `updateNextPrayer` pour utiliser raw-stash + recompose.
Setter `dailyPrayerJumua2 = conf.jumua2 || ""` oublié → footer
n'affichait qu'un seul horaire Jumua. Fix : ajouter le setter.
**Guard ajouté** : assert `dailyPrayerJumua2` setter dans
`updateNextPrayer`.

### Lot 5 bug — 4 props `readonly` interdits

Marquage `readonly` sur `mosqueName`, `dailyPrayerJumua`,
`dailyPrayerJumua2`, `mosqueUuid` (sur le papier : "write-once per
fetch"). QML throw silencieux sur assignation readonly →
`updateNextPrayer` bails out avant raw stash → FullView vide
(header fallback "Mawaqit", highlight box vide, 6-slot list vide).
Fix : retirer `readonly`, commentaire explicatif au-dessus des 4
props. **Guard ajouté** : assert aucune de ces 4 props n'est
`readonly`.

### Lot 5 fin bug — `mosqueUuid` setter dropped (3ème fois)

Même refactor, encore un setter oublié. Symptôme : weather bloqué à
17°C indépendamment de la mosquée. Cause : `mosqueUuid` reste `""`,
`fetchWeather("")` → `clearWeatherState()`. Fix : ajouter
`mosqueUuid = conf.mosqueUuid || ""` après les 5 autres setters.
**Guard ajouté** : assert `mosqueUuid` setter dans `updateNextPrayer`.

**Pattern : à chaque refactor de `updateNextPrayer` on perd un
setter. Les 6 guards actuels protègent contre ce pattern.**

### Cache annonces frais mais fetch immédiat

Au démarrage, `Component.onCompleted` chargeait correctement
`cachedAnnouncements` si le cache était frais, mais ne mettait pas à jour
`PrayerFetcher.announcementsLastFetchTsSec/Slug`. Résultat : l'UI affichait
le cache, puis `fetchAnnouncements()` refaisait quand même une requête réseau
immédiate, malgré le TTL 5 min. Fix : seed du timestamp et du slug fetcher
quand le cache annonces est accepté. **Guard ajouté** :
`resource-policy.test.mjs` vérifie les deux assignments.

---

## Pièges connus

1. **Jumua2 pas dans `computeNextPrayer`** : reste info footer.
   Étendre `mapDailyPrayerTimes` pour 7ème slot = casserait les 6
   bindings `PrayerView.qml`. Refactor à faire si besoin utilisateur
   (créer nouveau `dailyPrayerTimes7` array + nouveau delegate).

2. **Jumua cache = stable** : si la mosquée change de `jumua` via
   backend admin, faut attendre TTL 24h ou vider `cachedConfData` du
   KConfig.

3. **Cache weather orphelin après mosquée supprimée** : si la mosquée
   disparaît de mawaqit, le cache garde son UUID. Inoffensif
   (cache miss) mais encombre KConfig.

4. **QML runtime smoke ≠ test visuel complet** : `qmltestrunner` charge
   maintenant les composants principaux (`MawaqitBackend`, `PrayerFetcher`,
   `FullView`, `main.qml`) avec fake settings/root, mais ne valide pas encore
   les interactions visuelles réelles dans Plasma.

5. **QWARN offscreen attendus dans le smoke `FullView`** : l'environnement
   `QT_QPA_PLATFORM=offscreen` peut logguer `QObject::installEventFilter()`
   et `kf.windowsystem: Could not find any platform plugin`. Tant que
   `qmltestrunner` sort avec code 0, ce n'est pas une régression widget.

6. **CI** : `.github/workflows/ci.yml` (Node 20, Qt6) lance `test:node`,
   `test:qml` (offscreen) et `lint:qml`. Les étapes Qt sont skippées
   proprement si `qmltestrunner`/`qmllint` sont introuvables (message
   explicite, pas d'échec silencieux).

---

## Licence

MIT — voir `LICENSE` (ta, 2026 — auteur `metadata.json`).
