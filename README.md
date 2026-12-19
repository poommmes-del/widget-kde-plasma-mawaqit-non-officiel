# Mawaqit Native

KDE Plasma 6 plasmoid (QML/JS, Qt 6) affichant les horaires de prière d'une
mosquée configurée via [mawaqit.net](https://mawaqit.net), avec météo locale
par mosquée, annonces, et notifications KDE natives.

**Note projet** (post-audit complet). Solide pour usage personnel. Ce qui
reste avant une distribution publique assumée : la **traduction** (aucune
infrastructure i18n n'existe, tout est en français codé en dur), des
**tests visuels runtime** dans Plasma réel, et le durcissement du
**cookie jar partagé** par le XHR QML. L'empaquetage, la CI et la
reproductibilité du build sont en revanche réglés.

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

- Sélection d'une mosquée par URL publique MAWAQIT (allowlist `mawaqit.net`).
- Recherche locale par nom, ville, code postal ou adresse dans une carte
  MAWAQIT embarquée (20 640 mosquées, 178 pays), chargée paresseusement à la
  première recherche puis purgée à la fermeture ; résultats mis à jour au fil
  de la frappe (anti-rebond 150 ms), URL sur Entrée/bouton, géoloc IP optionnelle
  qui affiche les 4 mosquées les plus proches par coordonnées.
- 6 horaires quotidiens (Fajr, Chourouk, Dhuhr, Asr, Maghrib, Isha).
- **Jumua substitué à Dhuhr le vendredi** (label + heure), 2ème Jumua
  optionnelle affichée dans le footer uniquement.
- Prochaine prière + countdown adaptatif (1 s sous 70 s, 30 s sinon).
- Highlight box 1 min au début de chaque prière (couleur verte Kirigami
  `positiveTextColor`).
- Notification KDE native + son court au début de chaque prière (toggles).
  Audio paresseux (F-22) : `MediaPlayer` sous `Loader` inactif au repos
  (`main.qml`, `active: false`), activé juste avant `play()`,
  détruit après 60 s d'inactivité. Le son est **bundlé**
  (`contents/code/message-new-instant.oga`) : ce n'est pas une dépendance au
  thème système, mais ce fichier est une **copie verbatim du thème son
  freedesktop.org, sous GPL-2.0-or-later** (© Damien Sandras) — il est donc
  **hors licence MIT** et impose l'attribution de `CREDITS`. Voir
  [Licence](#licence).
- Météo par mosquée (UUID), refresh auto à chaque fetch conf + TTL cache 45 min.
- Annonces mosquée (HTML mobile parsé), image viewer plein écran, allowlist
  HTTPS `mawaqit.net`.
- Refresh manuel avec cooldown 10 s (anti-spam).
- Image viewer plein écran avec allowlist d'images (`*.mawaqit.net`).
- Panneaux recherche/annonces lazy-loaded pour réduire mémoire au repos.

### Configurer une mosquée sans jeton API

Colle l'URL publique de la page MAWAQIT dans le champ de recherche ou dans
**Configuration → URL de la mosquée**. Par exemple :
[`https://mawaqit.net/fr/mosqueederueil`](https://mawaqit.net/fr/mosqueederueil).
Le widget charge les horaires depuis les données publiques intégrées à cette
page HTML ; l'option **Secours HTML** doit rester activée (activée par défaut).
La recherche par nom, ville, code postal ou adresse fonctionne désormais
localement avec la carte MAWAQIT embarquée ; l'URL publique reste aussi
acceptée et nécessaire pour charger les horaires à jour.

### Viewer d'images des annonces

Le clic sur une image d'annonce ouvre un viewer dans l'overlay complet du widget.
Le viewer est positionné à l'origine de `Overlay.overlay`, sans padding ni marge
interne. Les images utilisent `Image.PreserveAspectFit` et leur résolution native :
l'image complète reste visible sans recadrage ni redimensionnement forcé dégradant.

Le comportement est couvert par `tests/qml/tst_delegates.qml` : dimensions du viewer,
coordonnées `(0, 0)`, absence de marge et affichage complet de l'image.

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
    │   └── net.js ────── httpGetAsync XHR wrapper (allowedHosts obligatoire, fail-closed)
    └── logic.js (.pragma library) ── PURE helpers (parsing, validation,
                                       endpoints, mapping, cache cap,
                                       weather parser)
```

**Logique pure dans `logic.js`** (testable avec `node --test`, sans QML).
**Effets de bord (réseau, KConfig, UI) dans les .qml**.

### Responsabilités strictes

- `MawaqitBackend.qml` = **state owner**. Ne fetch PAS. Appelle
  `pFetcher.fetchX()` pour déclencher, reçoit les setters. Déclare les
  versions de schéma cache (conf **2**, météo **3**, annonces **2**).
- `PrayerFetcher.qml` = **network**. Annule les XHR en vol via
  `++activeFetchId/weatherFetchId/announcementsFetchId` (race-free).
- `CacheStore.qml` = **disk**. Tous les writes cache passent par lui :
  `setProperty` et `clear(keys)` débouncés 1.5 s (pas de re-write si valeur
  inchangée, `_pending` des autres clés préservé par `clear` ciblé),
  `flushImmediate()` pour forcer l'écriture (purges au démarrage,
  changement de mosquée). Lecteurs pending-aware via `getProperty`.
- `logic.js` = **pure**. Aucun side effect, aucune dépendance QML. Endpoints
  réseau centralisés ici.
- `FullView.qml` = **lazy UI**. Charge Search/Notifications seulement quand
  les panneaux sont ouverts.
- `MosqueSearchPane.qml` = **recherche locale + acteur réseau secondaire**.
  Index monde chargé paresseusement depuis `MosqueWorldData.qml`, purgé à la
  fermeture ; résultats au fil de la frappe (anti-rebond 150 ms) ; URL sur
  Entrée/bouton ; géoloc IP tierce (`ipwho.is`, puis `ipapi.co`) → 4 mosquées
  les plus proches ; XHR `net.js`.
- `HeaderBar.qml` = **UI**. Déclenche les rafraîchissements via
  `rootNode.fetchNextPrayer()`.

---

## Fichiers

Inventaire **complet** de `contents/` et `tests/`. La colonne `Lignes` est un
instantané : la régénérer avec la commande ci-dessous plutôt que de la
recopier à la main (c'était la cause racine de 8 des 18 affirmations fausses
corrigées dans cette version du README).

```sh
# Régénère la colonne Lignes (inventaire + total)
find contents tests -type f -exec wc -l {} + | sort -k2
find contents tests -type f -exec cat {} + | wc -l
```

| Fichier | Lignes | Rôle |
|---|---:|---|
| `contents/ui/main.qml` | 258 | PlasmoidItem, alias root, Connections onConfig |
| `contents/ui/MawaqitBackend.qml` | 938 | State + lifecycle, appelle pFetcher |
| `contents/ui/PrayerFetcher.qml` | 930 | HTTP + 4 TimeoutTimer + retry + cooldown refresh |
| `contents/ui/FullView.qml` | 294 | Popup 3-stack + lazy-load config/notifs |
| `contents/ui/PrayerView.qml` | 188 | Highlight box + ListView 6-slot |
| `contents/ui/NotificationsPanel.qml` | 315 | Annonces + image viewer |
| `contents/ui/MosqueSearchPane.qml` | 500 | Recherche locale monde lazy/purge + frappe vivante anti-rebond + géoloc optionnelle (4 plus proches) + résultats |
| `contents/ui/HeaderBar.qml` | 114 | Header (mosque + bell + refresh + gear) |
| `contents/ui/CompactView.qml` | 558 | Panel compact : 2 lignes **centrées**, ligne supérieure +1 px si hauteur le permet, largeur réservée pour Maghrib (§ 11) |
| `contents/ui/TimeoutTimer.qml` | 77 | Fetch-id+abort wrapper réutilisable |
| `contents/ui/RetryHelper.qml` | 44 | Backoff exponentiel |
| `contents/ui/CacheStore.qml` | 120 | KConfig debounced |
| `contents/ui/configMain.qml` | 123 | UI config page |
| `contents/ui/logic.js` | 1465 | PURE helpers (testable) |
| `contents/ui/MosqueWorldData.qml` | 6 | Chargeur QML lazy de la carte monde |
| `contents/code/mosqueWorldData.js` | 5 | Données carte monde générées (20 640 mosquées, lat/lng) |
| `contents/ui/favicon.png` | — | Favicon chargée par `HeaderBar.qml` |
| `contents/ui/chourouk-sunrise.svg` | 9 | Icône Chourouk |
| `contents/ui/maghrib-sunset.svg` | 9 | Icône Maghrib |
| `contents/code/net.js` | 384 | XHR wrapper |
| `contents/code/message-new-instant.oga` | — | Son de notification, **GPL-2.0-or-later**, voir `CREDITS` |
| `contents/config/main.xml` | 87 | Schéma KConfig |
| `contents/config/config.qml` | 10 | Charge `contents/ui/configMain.qml` |
| `tests/logic.test.mjs` | 2233 | helpers purs + cache + endpoints + recherche monde locale + géoloc proximité + annonces (filtre mobile) |
| `tests/net.test.mjs` | 1121 | XHR wrapper mock |
| `tests/naming.test.mjs` | 361 | 8 auto-tests `node:test` : anti-régression de noms périmés sur `contents/ tests/ scripts/` |
| `tests/resource-policy.test.mjs` | 578 | guards structurels P0/P1 + anti-dérive P2-6/P2-6b |
| `tests/qml/tst_runtime.qml` | 580 | smoke tests runtime QML (Qt6 qmltestrunner) |
| `tests/qml/tst_fetcher_lifecycle.qml` | 635 | F-13/F-15/F-18/F-21 + too-large I-5 + HTTP 401 fallback + settlement synchrone I-1 + budget de retry B3 (transport injecté) |
| `tests/qml/tst_cache_identity.qml` | 405 | identité cache F-14 (clear différé, schemas) |
| `tests/qml/tst_search_pane.qml` | 254 | MosqueSearchPane : recherche locale lazy/purge + géoloc optionnelle (4 plus proches) + M7 |
| `tests/qml/tst_fullview.qml` | 280 | FullView sur fake rootNode |
| `tests/qml/tst_delegates.qml` | 409 | delegates prières/annonces |
| `tests/qml/tst_timeout_timer.qml` | 97 | contrat TimeoutTimer |
| `tests/qml/tst_compact.qml` | 989 | CompactView : centrage, elide, largeur demandée, **corps ajusté à la hauteur accordée** (§ 11) |
| `tests/qml/tst_parse_url.qml` | 60 | parseMawaqitUrl (F-06) |
| `tests/qml/tst_http_status.qml` | 33 | classification HTTP retryable |
| `tests/qml/SearchPaneHost.qml` | 17 | hôte de test du panneau de recherche |
| `tests/qml/tst_configmain.qml` | 166 | `configMain.qml` instancié tel quel (pas de reconstruction) : l'avertissement d'URL |
| `tests/qml/tst_headerbar.qml` | 330 | `HeaderBar` : bouton refresh suit `refreshReady`, badge, exclusion mutuelle, a11y |
| `tests/qml/tst_search_results.qml` | 444 | recherche locale monde : données embarquées, purge, saisie vivante au fil de la frappe (anti-rebond), URL canonique, clic résultat |
| `tests/qml/tst_main.qml` | 32 | seam `plasmoidConfig`/`_cfg` de `main.qml` + charge de `contents/config/config.qml` (instanciation `PlasmoidAttached` impossible hors shell Plasma, voir garde §14 de `tests/resource-policy.test.mjs`) |
| `tests/qml/tst_net_engine.qml` | 80 | contrat `net.js` sous moteur V4 : rejets synchrones pré-`open` (`allowedHosts`, schéma, userinfo) |

**Total : 15 632 lignes** (code + tests, `contents/` + `tests/`, 43 fichiers).

### Racine du paquet

Ces fichiers sont à la racine et **ne sont pas** listés ci-dessus (le
`find` ne les voit pas) : `metadata.json`, `package.json`, `icon.png`,
`CREDITS`, `LICENSE`, `README.md`,
`org.kde.plasma.mawaqit.native.notifyrc`, `scripts/`, `.github/`, `.gitignore`
(qui exclut aussi les répertoires d'outillage locaux : `.codegraph/`,
`.headroom/`, `.serena/`, `.superpowers/`, `.agents/`, `.codex/`, `dist/`).

`icon.png` (racine) est l'asset source du dépôt, copié dans l'archive par
`release.sh`. Attention : KPackage **n'installe pas** l'icône d'un paquet —
`"Icon": "mawaqit-native"` (metadata.json) est un nom de thème, résolu par
hicolor. Sur une machine propre, installer la copie thème est donc une étape
séparée : `scripts/install-icon.sh` (copie `~/.local/share/icons/hicolor/
96x96/apps/mawaqit-native.png`). Le fichier est identique octet pour octet à
`contents/ui/favicon.png` (sha256
`7026eda57e9eb982e2646587cbd9d663c13f7a5d492d092ea4c4b52b0fc37371`),
que `HeaderBar.qml` charge à l'exécution.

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
API MAWAQIT → conf ; si API refusée et secours HTML activé,
page publique de la mosquée → confData
    ↓
state.applyConfData(conf)
    ↓
updateNextPrayer(conf) → 6 setters (voir section suivante)
    ↓
pFetcher.fetchWeather(mosqueUuid)    ← nouvelle UUID
    ↓
HTTP weather API → weather payload → state.temperature, weatherIconName, ...
    ↓
pFetcher.persistPrayerCache(conf, slug) → KConfig.setProperty debounced 1.5s
    # fonction réelle : PrayerFetcher.qml (persistPrayerCache) — écrit
    # cachedConfData/Ts/Version/Slug uniquement ; le seed du cache
    # annonces vient de updateAnnouncements (MawaqitBackend)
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
| `urlLocale` | String | n/a | n/a | Langue explicite de l'URL (config panel, défaut `fr`) |
| `uiLocale` | String | n/a | n/a | Legacy : migré vers `urlLocale` au démarrage (`MawaqitBackend.qml`, une fois) puis vidé |
| `cachedConfData` | String (JSON) | 24h | **2** | Payload conf **complet** sérialisé par `Logic.capConfDataForCache` (`logic.js`) = `JSON.stringify(conf)` **brut** — ce n'est **pas** une projection `{name, city, times, …}`. Seule contrainte : plafond 256 Kio |
| `cachedConfDataTs` | Int | - | - | Unix seconds du cache conf |
| `cachedConfSlug` | String | - | - | Slug mosquée du cache |
| `cachedMosqueSlug` | String | - | - | Slug cible mémorisé pour la recovery d'identité (exception F-03) |
| `cachedConfDataVersion` | Int | - | - | Schéma du cache conf ; lu via `pCache.getProperty("cachedConfDataVersion", 0)` (`MawaqitBackend.qml`) — **pas** via `settings.cachedConfDataVersion`, qui n'existe pas comme chemin de code |
| `cachedWeatherData` | String (JSON) | 45 min | **3** | Weather payload (sanitized) |
| `cachedWeatherDataTs` | Int | - | - | Unix seconds |
| `cachedWeatherUuid` | String | - | - | UUID mosquée du cache météo (clé canonique) |
| `cachedWeatherDataVersion` | Int | - | - | Pour purge si schéma change |
| `cachedWeatherCity` | String | - | - | Legacy : écrit **en miroir** de `cachedWeatherUuid` (`PrayerFetcher.qml`) et lu en repli (`logic.js`), vidé au changement de mosquée (`MawaqitBackend.qml`) |
| `cachedMosqueUuid` | String | - | - | UUID mosquée pour recovery si API fail |
| `cachedAnnouncements` | String (JSON) | 5 min | **2** | Annonces mosquée |
| `cachedAnnouncementsTs` | Int | - | - | Unix seconds |
| `cachedAnnouncementsSlug` | String | - | - | Slug mosquée du cache annonces |
| `cachedAnnouncementsVersion` | Int | - | - | Pour purge si schéma change |
| `enableWeather`, `enableSound`, `enableHtmlFallback`, `enableNotifications`, `enableGeoLocation` | Bool | n/a | n/a | Toggles user (`enableNotifications` défaut **false**) |
| `debugLog` | Bool | n/a | n/a | Caché : active les logs de diagnostic `_dbg` (défaut false) |

### Règle de bump

**TOUJOURS** bumper `cacheSchemaVersion`, `weatherCacheSchemaVersion`, ou
`announcementsCacheVersion` quand on change la **forme** ou le filtre de normalisation du payload sérialisé. Le `Component.onCompleted`
purge auto si version mismatch.

Invariants : lire la version via `pCache.getProperty(<clé>, 0)`, purger le
domaine entier du cache si elle diffère de la constante backend, écrire la
nouvelle version via `pCache.setProperty(<clé>, version)` — jamais via
`settings.x` (les écritures sont débouncées 1.5 s, `settings` ne reflète
donc pas l'état courant).

### Cache key weather (UUID-keyed)

`tryReadWeatherCache(read, cityKey, schemaVersion, ttlMs, nowSecOverride)`
(`logic.js`) retourne `null` si la clé de cache `cachedWeatherUuid`
(ou, en repli, `cachedWeatherCity`) ne vaut pas `cityKey`. Donc changement
de mosquée = cache miss forcé = HTTP refetch. Le premier argument est un
**getter `read(key, fallback)`**, pas un objet `settings` : c'est ce point
d'injection qui rend la purge différée de `CacheStore` visible et la
fonction testable.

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
    if (key === _recomposeCacheKey && dailyPrayerTimes.length === 6) return  // cache hit (défense : grille déjà pleine)
    dailyPrayerTimes = useJumua
        ? Logic.mapDailyPrayerTimes(rawConfTimes, rawConfShuruq, dailyPrayerJumua, true)
        : Logic.mapDailyPrayerTimes(rawConfTimes, rawConfShuruq)
    _jumuaActive = useJumua   // libellés synchronisés avec la grille (ligne 2)
    _recomposeCacheKey = key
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
    const payloadSlug = typeof conf.slug === "string" ? conf.slug.trim() : ""
    // LOG-16/NET-11 : payload d'une AUTRE mosquée que la cible courante
    // (cible connue) — rien appliquer. Exception F-03 : payload divergent
    // SANS uuid → l'UUID courant périmé est effacé (jamais hérité).
    if (payloadSlug && currentSlug() && payloadSlug !== currentSlug()) {
        if (!conf.mosqueUuid) mosqueUuid = ""
        return
    }
    mosqueName = conf.name || ""
    if (conf.mosqueUuid && (!payloadSlug || payloadSlug === currentSlug()))
        mosqueUuid = conf.mosqueUuid
    rawConfTimes = Array.isArray(conf.times) ? conf.times : []
    rawConfShuruq = conf.shuruq || ""
    dailyPrayerJumua = conf.jumua || ""
    dailyPrayerJumua2 = conf.jumua2 || ""
    lastPrayerDataDay = _now().toDateString()
    _recomposeTimes()
    if (hasUsablePrayerData()) _lifecycleFetchOnStart = false
    if (conf.announcements && conf.announcements.length > 0) {
        updateAnnouncements(conf.announcements, payloadSlug || currentSlug())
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
sommet de `MawaqitBackend.qml` — **sauf les deux versions de schéma**, qui
sont de simples `property int` (les fakes de test les lisent et les
réécrivent en `property var` ; `announcementsCacheVersion` est, elle,
`readonly`) :

```qml
readonly property int refreshIntervalMs: 4*60*60*1000     // 4h
readonly property int countdownTickMs: 30000               // 30s
readonly property int countdownRampUpMs: 70*1000           // 70s
readonly property int countdownRampUpIntervalMs: 1000      // 1s
readonly property int wakeThresholdMs: 90*1000             // 1.5 min
readonly property int wakeDebounceMs: 2*60*1000            // 2 min
readonly property int weatherCacheTtlMs: 45*60*1000        // 45 min
readonly property int cacheTtlMs: 24*60*60*1000            // 24h
readonly property int maxRetryCount: 3
property int cacheSchemaVersion: 2                          // PAS readonly
property int weatherCacheSchemaVersion: 3                   // PAS readonly
readonly property int announcementsCacheVersion: 2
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

### 4. Config URL — parseur strict, commit **non** validé

Il n'y a **pas** de `RegularExpressionValidator` sur le champ URL, et il
n'y en a jamais eu depuis F-06 (`configMain.qml` le déclare
explicitement supprimé : le regex local refusait des URLs valides). Cette
absence est désormais garantie **par un test comportemental**, pas par une
garde de forme sur le texte source : `tests/qml/tst_configmain.qml`
instancie le vrai composant, pose une URL invalide et vérifie que
l'avertissement apparaît, puis réintroduirait le validator et voit le
test échouer.

La validation est le parseur écrit à la main `Logic.parseMawaqitUrl`
(`logic.js`) : liste blanche d'hôte `mawaqit.net`, pas d'identifiants,
pas de port, pas de query/fragment, segments `lang` et `slug` ancrés, `www`
retiré, `/m/slug` canonisé en `/slug`.

**Mais `cfg_targetUrl` est un alias direct de `urlField.text`**
(`configMain.qml`) : il n'y a ni `onAccepted`, ni `onEditingFinished`,
ni `acceptableInput` dans le fichier. Concrètement :

- la config est écrite **à chaque frappe**, pas à la validation ;
- une URL invalide **atteint bien la config** ;
- la seule aide est un `Kirigami.InlineMessage` (`configMain.qml`)
  qui **avertit sans bloquer** ;
- l'URL invalide est filtrée plus tard, au fetch (`currentUrl()` →
  `parseMawaqitUrl` → chaîne vide → fetcher skip), pas au commit.

Le fichier ne comporte **plus aucun** `RegularExpressionValidator` : celui
qui restait sur le champ langue (`/^[a-z]{2}$/`) a été retiré lui aussi.
`QQuickValidator` *rejette* la saisie, donc une valeur stockée non
conforme (`fra`, `FR`) était silencieusement tronquée à la première
édition. La langue est désormais normalisée en un seul endroit,
`MawaqitBackend.configuredLocale()`, qui retombe sur `fr` si la valeur
n'est pas exactement deux lettres minuscules.

### 5. capConfDataForCache — null uniforme

`Logic.capConfDataForCache(conf)` (`logic.js`) retourne `null` pour
TOUS les cas d'erreur (input invalide, payload > plafond, `JSON.stringify`
throw cyclic). Caller gate sur `=== null` pour skip l'écriture.

Attention à l'unité : le plafond `MAX_CONF_DATA_BYTES` compare
`json.length`, donc des **unités de code UTF-16**, pas des octets. La
constante est nommée `*_BYTES` mais mesure des caractères — jusqu'à 3×
l'intention pour un texte non-ASCII (arabe, CJK), et c'est le cas d'usage
principal de ce widget.

### 6. Image URL allowlist

`isSafeRemoteImageUrl(raw)` allowlist `https://*.mawaqit.net/*`.
Bloque `javascript:`, `data:`, `file:`, http non-TLS, domaines tiers,
URL > 2048 chars.

### 7. Forwarders dans MawaqitBackend = INTERDIT

Pas de `function fetchX() { pFetcher.fetchX() }` indirection. Toujours
`backend.pFetcher.X()` ou wrapper root (PlasmoidItem). HeaderBar.qml
appelle `rootNode.backend.fetchNextPrayer()` (root = PlasmoidItem
possède un alias `backend`).

### 8. i18n : `i18n()` partout — mais **aucune infrastructure de traduction**

Presque toutes les chaînes UI passent par `i18n()`. Les labels dynamiques
("Jumu'ah") sont des readonly props du backend exposées via alias
main.qml (`jumuaLabel: backend._jumuaLabel`).

État réel, à ne pas confondre avec une « predisposition à traduire » :

- **Il n'existe aucun fichier `.po`, `.ts`, `.qm`, aucun dossier
  `i18n/` ni `translations/`** dans le dépôt. Rien à compiler, rien à
  traduire. `i18n()` sans domaineResolved throw un `QWARN`
  `KLocalizedString: Domain is not set` à chaque chaîne.
- `metadata.json` déclare `Name`/`Description` en **chaînes simples** (plus
  `Description[fr]`) : c'est la forme supportée par `KPluginMetaData`.
  L'ancienne forme « objets de locale » `{en, fr}` rendait nom et description
  **invisibles** (régression corrigée — audit C3) ; le reste de l'UI est du
  **français codé en dur**.
- Décision (audit I3) : le français est **assumé** — aucune infrastructure
  de traduction n'est prévue ; `metadata.json` reste mono-langue (chaînes
  simples + `Description[fr]`). Pour mémoire, `HeaderBar.qml` utilise
  bien `i18n("Mawaqit")` (l'ancienne exception « littéral brut » n'existe
  plus).

Traduire réellement ce widget = créer l'infrastructure (`i18n/*.ts`,
`i18n/*.po`, `plasma-org.kde.plasma.mawaqit.native.*.qm` + domaine dans
chaque `i18n()`), pas seulement traduire les littéraux.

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

Périmètre de l’horloge : `_nowMs()`/`_now()` gouverne le runtime —
prochaine prière, mise en évidence, réveil/saut d’horloge, notifications
et rollover jour.

Volontairement hors périmètre : les timestamps de persistance et TTL
suivants utilisent l’horloge réelle (`Date.now()`) — `cachedConfDataTs`,
`cachedWeatherDataTs`, `cachedAnnouncementsTs` et
`announcementsLastFetchTsSec`. `nowOverrideMs` sert aux tests du runtime
et ne doit pas devenir la source des timestamps persistés ; les TTL sont
donc testés avec des offsets relatifs à `Date.now()`. Le cooldown de
refresh manuel n'est plus une comparaison `Date.now()` : c'est la propriété
réactive `refreshReady` + un `Timer` one-shot (`refreshCooldownMs`, raccourcissable
en test) — seul moyen pour un binding `enabled:` de se réveiller à l'expiration.

La **clé de dédup notification** est `"slot|HH:mm"` (champ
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

### 11. CompactView — 2 lignes centrées, corps ajusté à l'épaisseur ACCORDÉE

Deux invariants distincts, souvent confondus. Le premier est un choix de mise
en page, le second une-arithmétique de mesure. Les deux sont dans
`contents/ui/CompactView.qml` (517 lignes) et testés dans
`tests/qml/tst_compact.qml` (24 tests).

**La géométrie réelle de l'applet, mesurée** (panel du bas `id=23`, hauteur
32 px, `formfactor=2`) : le rect de la racine QML fait **71 × 27 px** au
niveau `x=1373`, obtenu en rechargement + capture d'écran avec un `Rectangle`
de debug, et confirmé par
`qdbus6 org.kde.plasmashell /PlasmaShell evaluateScript` (le panel y déclare
l'applet `id=51` en `w=64 h=24` — le conteneur, plus petit que la racine). Les
deux chiffres du README ci-dessous se rapportent au **rect racine** : c'est
lui qui reçoit `height` et `width`, et donc lui qui décide du corps et de
l'élision.

#### 11.a — Centrage horizontal des 2 lignes

**Invariant visuel** : les deux lignes (1ère : `prayerLabel` /
`verticalStatusLabel`, 2ème : `countdownLabel` /
`verticalCountdownLabel`) sont centrées horizontalement dans le widget,
panneau horizontal ET vertical.

`horizontalAlignment: Text.AlignHCenter` seul est **sans effet** : un label
qui garde sa largeur naturelle n'a rien à centrer dans sa propre boîte.
Le mécanisme qui centre est le `x` calculé, sur CHACUN des 4 labels :

```qml
width: Math.min(implicitWidth, compactRoot._maxCompactWidth, parent.width)
x: Math.round((parent.width - width) / 2)
```

où `parent` est l'**Item de page** (`compactHorizontalPage` /
`compactVerticalPage`), dimensionné par le `StackLayout` à la largeur du
widget.

**Le troisième terme (`parent.width`) est un correctif, pas une décoration.**
Avant lui, la largeur valait toujours `implicitWidth` : `elide` exige
`width < implicitWidth` pour s'activer, il ne pouvait donc JAMAIS l'être, et
le `clip: true` du `StackLayout` rognait les deux lignes en silence. Mesuré au
panel réel (68 px accordés) : « Dhuhr 13:43 » faisait 69,7 px, le compte à
rebours 72,7 — 1 à 5 px perdus de chaque côté, `truncated === false`, aucun
signal. C'est le **symptôme « texte cropé » d'origine**, que quatre versions
du rendu avaient manqué parce qu'un test le figeait comme comportement attendu
(« le texte doit déborder (comportement historique) »).

L'invariant est donc : **rien ne dépasse la page, et tout ce qui dépasse passe
par `elide`.** Ce n'est pas au QML de fixer la largeur — c'est le PANEL — donc
élider est correct, et rogné ne l'est jamais.

Régression couverte par
`test_compact_text_never_outlives_the_granted_width` (grants 68×27, 40×40,
30×27, sur les deux pages) et
`test_compact_both_lines_centered` : centre de chaque label == centre de la
page, tolérance 1 px.

**Ne jamais** remplacer le `x` par un `width: parent.width` : la boîte
deviendrait plus large que son texte, `elide` redevenirait inatteignable, et le
centrage disparaîtrait avec.

#### 11.b — Le CORPS du texte : ce qui tient, et pourquoi

**Le panel accorde SON épaisseur, et l'applet ne contrôle qu'une seule
chose : le corps du texte.** C'est le fait central de cette vue, et il
est facile à régresser parce qu'il ne se voit pas dans le code :
`height` n'est pas une hauteur demandée, c'est la hauteur ACCORDÉE (le
réglage « taille d'icône » du panel — 32 px par défaut). On ne peut pas
rendre le panel plus épais ; on doit donc tenir dedans.

**La mesure est l'ENCRE peinte, pas la hauteur de ligne Qt.** C'est le
piège qui a valu quatre corrections successives (V-10 → V-13) :

| modèle de mesure | 27 px accordés (rect réel), corps obtenu |
|---|---|
| hauteur de ligne Qt (V-10) | rogné en bas, texte illisible |
| hauteur de ligne Qt + repli « masquer la 2e ligne » (V-11) | ligne du bas **disparue** |
| encre, bornes en dur `police − 1` / `− 2` (V-11 bis) | 12 px puis 11 px — « trop petit » |
| encre + marge de respiration (V-12/V-13) | 13 px — validé, mais dépendant du nom de prière |
| encre + chaînes de référence + largeur demandée (V-14/V-16) | **12 px, constant** — validé à l'écran |

`FontMetrics.height` vaut ascent + descent + interlignage, soit **1.36 ×
le corps** pour Noto Sans ; l'encré réellement peint
(`tightBoundingRect`) ne vaut qu'environ **1.08 × le corps**. V-11
dimensionnait le texte sur la première mesure : **~30 % de la hauteur
disponible était réservée à de l'interligne que personne ne voit**, et le
corps tombait à 12 px alors que la place en allowait 16. Si un refactor
revient à `implicitHeight`/`FontMetrics.height` pour raisonner sur la
place disponible, il ressuscite ce bug immédiatement.

V-14 a supprimé la seconde moitié du problème : dimensionner sur le texte
**affiché** rendait le corps dépendant de la prière en cours (13 px pour
« Dhuhr », 11 px pour « Maghrib », mesurés au panel réel). On mesure donc
toujours les mêmes chaînes de référence — `"Ag"` (hampe + jambage) et
`"dans 0h 00m"` (le format RÉEL de la ligne, backend ~ligne 499 : il n'émet
que `%1h %2m` ou `%1m`) — avec **deux seuils distincts** : la référence doit
tenir dans le budget *complet, marge comprise* (c'est ce qui stabilise le
corps), le texte réel seulement dans la hauteur *accordée* (c'est un filet
anti-rognage). Un texte 1 px plus haut que la référence — mesuré :
« Maghrib 19:31 » vaut 1 px de plus que « Ag » au corps 12 — doit rogner
l'AIR, jamais le corps, ni faire disparaître la 2e ligne.

Le corps retenu (`_fontPx`) est **le plus grand** qui fait tenir les
deux lignes :

```qml
readonly property int _appFontPx:  Math.max(8, Math.round(Kirigami.Theme.defaultFont.pixelSize))
readonly property int _ceilPx:    Math.max(_appFontPx, Math.ceil(_appFontPx * 1.3))  // 13 -> 17
readonly property int _floorPx:   9
readonly property int _lineGapPx: 2
readonly property int _marginPx:  1   // 1 px en haut ET en bas
```

recherche descendante `_ceilPx` → `_floorPx`, sur le budget
`height - _lineGapPx - 2 * _marginPx`, en testant **les deux pages** (la
plus exigeante des deux fait la loi) et toujours **pour deux lignes**,
même quand la 2e est masquée — sinon le corps sauterait à l'écran au
moment du surlignage.

**Le rendu validé, mesuré avec la police du bureau (Noto Sans 13 px,
session réelle) :**

| hauteur ACCORDÉE | corps | lignes | rendu |
|---|---|---|---|
| 200 / 48 / 40 px | 17 px (plafond) | 2 | centré, marge 7 px |
| **32 px** | **15 px** | **2** | bloc 31 px, top 1 / bottom 32 |
| **27 px (rect réel de l'applet)** | **12 px** | **2** | validé à l'écran : « Asr 16:56 » / « dans 2h 58m », complets |
| 24 px | 10 px | 2 | air 1 px |
| 20 / 16 px | 9 px (plancher) | 1 | la 2e ligne est masquée |

**12 px sur 27 px accordés est la taille voulue**, et elle ne bouge plus
quand la prière change. Pour un ajustement, dans cet ordre : `_marginPx`
(c'est le levier « un peu plus petit » : 0 colle le texte aux bords, 2 coûte
un cran de corps), puis `_lineGapPx`, puis `_ceilPx` — mais le plafond ne mord
qu'au-dessus de ~40 px, sur un panel mince c'est l'ajustement qui décide, pas
le plafond.

**Structure obligatoire :**

- **Jamais de `Column`** dans une page. Enfant direct du `StackLayout`, elle
  recevait SA hauteur (le panel entier) et empilait vers le bas : le
  débordement partait sous le rect, seul endroit où `clip: true` pouvait
  couper. Les lignes sont positionnées explicitement (`y` calculé), la
  `hauteur` de chaque label vaut son encré mesuré
  (`verticalAlignment: Text.AlignVCenter`).
- **`wrapMode: Text.NoWrap` obligatoire** sur ces 4 labels : la boîte est
  plus courte que la hauteur de ligne Qt, donc un habillage autoriserait un
  retour à la ligne dans une boîte trop petite, puis une élision verticale.
  C'est le genre de détail qui marche « par chance » et casse au premier
  changement de police.
- **Une `FontMetrics` par corps candidat**, créées une seule fois dans
  `Component.onCompleted`. Écrire une propriété dans un binding reboucle
  (le binding lit la sonde qu'il écrit) ; et une pente approchée (encré
  mesuré à 100 px puis mis à l'échelle) sous-estime d'environ 1 px par
  ligne à cause du hinting — assez pour faire disparaître la 2e ligne
  pour rien. Une sonde par corps rend la mesure exacte, au pixel près.

Régressions couvertes : `test_compact_two_lines_fit_inside_the_granted_height`,
`test_compact_content_is_vertically_centered_in_the_granted_height`,
`test_compact_shrinks_the_text_instead_of_dropping_the_second_line`,
`test_compact_keeps_two_lines_on_real_panel_thicknesses`,
`test_compact_never_paints_a_half_line_whatever_the_panel_height`,
`test_compact_body_is_at_least_the_system_font_on_a_real_panel`,
`test_compact_body_stops_at_the_ceiling_on_a_thick_panel`,
`test_compact_keeps_a_breathing_margin_inside_the_granted_height`,
`test_compact_body_does_not_depend_on_the_prayer_name`,
`test_compact_keeps_the_body_and_the_second_line_when_the_text_is_taller`.

#### 11.c — La largeur DEMANDÉE : le panel honore, il ne devine pas

Le panel n'accorde pas la largeur qu'il veut : il accorde celle qu'on demande,
**dans la limite de la place disponible**. Mesuré sur le panel réel (voisin
`icontasks` à 1213 px) :

| `implicitWidth` demandée | largeur ACCORDÉE à l'applet |
|---|---|
| 72 px (demande V-15, = le texte affiché) | **60 px** → « Dhuhr 13:… » / « dans 2h… » |
| 96 px (essai) | **84 px** |
| 77 px (V-16, demande courante) | **71 px** (rect racine mesuré) → tout s'affiche |

La demande tient compte du texte affiché, du compte à rebours maximal et d'une
référence pour le nom de prière le plus long, plus une marge :

```qml
readonly property int _widthSlackPx: 4
readonly property real _countdownRefWidth: _widthAt(_fontPx, _countdownRefInk)
readonly property real _prayerRefWidth: _widthAt(_prayerFontPx, "Maghrib 00:00")
readonly property int _requestedWidth: Math.min(
    Math.max(_contentWidth, _countdownRefWidth,
        _prayerRefWidth + Kirigami.Units.gridUnit) + _widthSlackPx,
    _maxCompactWidth)
```

#### 11.d — Une ligne de prière légèrement plus grande

La ligne du haut utilise le corps commun plus **1 px**, jusqu'à `_ceilPx + 1`.
Les sondes `FontMetrics` couvrent ce pixel supplémentaire. Il est utilisé si
la hauteur réellement accordée permet de garder la ligne du compte à rebours
et l'interligne ; sinon la ligne du haut reprend le corps commun. La largeur
demandée mesure aussi « Maghrib 00:00 » à ce corps augmenté, puis ajoute une
unité de grille pour laisser au panneau de la marge. La police ne rétrécit pas
pour compenser un panneau étroit : la demande reste plafonnée par
`_maxCompactWidth`, et le texte peut être élidé si le panneau ne peut accorder
cette largeur.

`test_compact_top_prayer_font_is_one_pixel_larger_for_every_prayer` couvre les
six prières dans les deux orientations ; il vérifie aussi le rendu sur un
panneau de 27 px.

- **`_contentWidth`** : `max` des `implicitWidth` des 4 labels, soit le texte
  RÉELLEMENT affiché ;
- **`_countdownRefWidth`** : la forme la plus large du compte à rebours
  (`"dans 0h 00m"`), **constante**. Sans elle, la demande suivrait le compte à
  rebours minute par minute et le panel re-laierait ses applets toutes les
  minutes, en décalant les voisins ;
- **`_widthSlackPx`** : l'écart d'arrondi entre l'`advanceWidth` de la
  référence et l'`implicitWidth` que le panel calcule, plus 2-3 px pour un nom
  de prière traduit plus long ;
- le plafond `_maxCompactWidth` s'applique **au résultat final** (un
  `+ 24` placé avant le plafond a fait échouer
  `test_compact_minimum_width_is_capped` : 312 > 288).

Si un nom localisé dépasse la demande, le panel refuse d'élargir et
l'élision prend le relais (11.a) — jamais un rognage.

**La mesure de largeur se fait avec `advanceWidth`, pas `boundingRect`.**
C'est la seule des deux qui reproduise l'`implicitWidth` d'un `Label` au
pixel près (mesuré : 58.078125 des deux côtés pour « Dhuhr 13:43 », 60.5625
pour « dans 2h 07m »), alors que `boundingRect` se trompe d'un pixel **dans
les deux sens** selon la chaîne (67 contre 67.97 pour « Maghrib 19:31 ») — or
c'est l'`implicitWidth` que le panel lit.

Ce que le panel ne peut PAS faire, et qu'aucun refactor ne doit promettre :
**gagner de la place sur les applets voisins.** `_requestedWidth` est une
demande, pas une décision. Si l'octroi reste inférieur à la demande, la
seule sortie est de désencombrer le panel (masquer le pager, réduire
`icontasks`, choisir un panel plus long).

**Ces tests-secours : lancer la suite QML sous xcb, pas seulement offscreen.**
`QT_QPA_PLATFORM=offscreen` résout la police générique (12 px) au lieu de
Noto Sans 13 px, et une régression de corps y passe inaperçue. C'est
exactement le piège qui a fait croire que le texte « rétrécissait » tout
seul sur le panel de 32 px. La CI, elle, reste en **offscreen** (pas de
xvfb dans le conteneur) — assumé, compensé par la garde `Totals` stricte
(`0 failed`).

---

## Tests

```sh
npm test      # Node suites + Qt6 qmltestrunner smoke
```

| Suite | Compteur | Couvre |
|---|---:|---|
| `logic.test.mjs` | **141** cas | helpers purs (validation URL, parsing conf, mapping times, Friday pipeline, day-rollover, weather parser, sanitize, image URL safety, search input Unicode/contrôle, recherche monde locale, classification HTTP retryable, cache, endpoints et proximité géoloc, annonces filtrées sur `isMobile`) |
| `net.test.mjs` | **68** tests | XHR wrapper mock (success/error/abort/timeout/headers, `Content-Length`, plafond en `LOADING`, `responseURL`, `maxResponseBytes` fail-closed, `utf8ByteLength` 2/3/4 octets, drapeau `settled` du handle, kinds hors catalogue/prototype) |
| `naming.test.mjs` | **8** tests | garde de renommage : masque de `contents/`, `tests/` et `scripts/` (commentaires, chaînes et regex exclus, longueur conservée donc `file:line` exact) + auto-tests du masque |
| `resource-policy.test.mjs` | **20** tests | guards P0/P1, empaquetage/licence (B7, P-1, P-2, P-5, P-6) et anti-dérive des compteurs de ce tableau (P2-6) |
| `tests/qml/tst_fetcher_lifecycle.qml` | **25** | F-13/F-15/F-18/F-21 + **fallback API 401** + **budget de retry B3** + **settlement synchrone I-1**, transport injecté, herméticité réseau, météo/annonces/TTL, debounce `CacheStore` |
| `tests/qml/tst_runtime.qml` | **31** | smoke runtime QML : `MawaqitBackend` (updateNextPrayer, **régénération de grille après vidage B2**, UUID preserved, notif exacte + dédup par slot, rollover/wake via `nowOverrideMs`, cadence et format du countdown), `PrayerFetcher` (cooldown, abort/fetchId, 4xx non-retryable), `RetryHelper` (backoff borné, épuisement, reset), load `FullView`/`main.qml` |
| `tests/qml/tst_cache_identity.qml` | **16** | identité cache F-14 (clear différé, versions de schéma, debounce, report sans `settings`) |
| `tests/qml/tst_fullview.qml` | **13** | lazy-load FullView : panneaux non instanciés au repos, créés/détruits à l'ouverture, `resetInternalPanels()` safe |
| `tests/qml/tst_search_pane.qml` | **12** | MosqueSearchPane : recherche locale lazy/purge, géoloc (4 mosquées plus proches), annulation, **mapping FR des kinds d'erreur (M7)** |
| `tests/qml/tst_search_results.qml` | **20** | recherche locale monde : données embarquées, purge, recherche vivante au fil de la frappe (anti-rebond), rejet des saisies trop courtes / non sûres / en bidi, URL canonique, clic résultat, a11y |
| `tests/qml/tst_configmain.qml` | **12** | `configMain.qml` instancié tel quel : l'avertissement d'URL n'apparaît que sur cible invalide, aucun validator, segments `/m/` et chemins surnuméraires |
| `tests/qml/tst_headerbar.qml` | **9** | `HeaderBar` : état du bouton de rafraîchissement, badge d'annonces, exclusion mutuelle cloche/config, noms accessibles des boutons-icône |
| `tests/qml/tst_parse_url.qml` | **7** | `parseMawaqitUrl` (F-06) |
| `tests/qml/tst_delegates.qml` | **13** | Delegates F-24 (+ **boîte highlight aux couleurs du thème**, **vendredi Jumu'ah C2**) : PrayerView rend les 6 slots, NotificationsPanel rend `modelData`, séparateur caché sur le dernier item, **plafond de décodage de l'image plein écran borné** |
| `tests/qml/tst_http_status.qml` | **6** | `Logic.isRetryableHttpStatus` (0/undefined, 408/429 retryable, autres 4xx non-retryable) |
| `tests/qml/tst_timeout_timer.qml` | **6** | contrat TimeoutTimer (`start`/`stop`/`cancel`, invalidation d'id) |
| `tests/qml/tst_main.qml` | **4** | seam `plasmoidConfig`/`_cfg` de `main.qml` (garde §14) + chargement de `contents/config/config.qml` (`PlasmoidAttached` indisponible hors shell Plasma)
| `tests/qml/tst_net_engine.qml` | **9** | contrat `net.js` sous moteur V4 : rejets pré-open (`allowedHosts` obligatoire, http, hôte hors liste, userinfo), settle-once
| `tests/qml/tst_compact.qml` | **26** | CompactView : **centrage des 2 lignes** (±1 px), **rien ne dépasse la largeur accordée (l'élision est le mécanisme, jamais un rognage)**, **largeur demandée couvrant la forme la plus large du compte à rebours et stable dans le temps**, plafond de largeur en unités de grille, **corps ajusté à la hauteur accordée et indépendant du nom de prière** (§ 11) |

Ces compteurs ne sont pas recopiés à la main quand ils peuvent être
régénérés. Les compteurs QML sont les **totaux par classe de
`qmltestrunner`** (il compte aussi `initTestCase`/`cleanupTestCase`, soit
+2 par classe) : leur somme vaut exactement le `Totals` de la suite.
Commandes de référence :

```sh
node --test tests/*.mjs # → 'ℹ tests 237' = 4 fichiers de suite
                                  #   (logic auto-compte ses 141 cas et les
                                  #    affiche : "logic tests passed (141 cas)")
                                  #   net = 68 cas ; naming = 8 cas ;
                                  #    resource-policy s'auto-valide (20 cas)

# Le total QML n'est PAS la somme du nombre de 'function test_' :
# qmltestrunner compte aussi les cas implicites et les cas pilotés par
# data. La seule source de vérité est sa propre sortie.
env QT_QPA_PLATFORM=offscreen scripts/qt-tool.sh qmltestrunner -input tests/qml
                                  # → "Totals: 209 passed, 0 failed, 0 skipped, 0 blacklisted"
```

`Totals: 209 passed, 0 failed, 0 skipped, 0 blacklisted` est la valeur attendue sur l'arbre actuel (15 fichiers
`tst_*.qml`). Si un `Totals:` affiche `0 passed`, ce n'est pas un succès :
les modules QML n'ont pas été chargés et la CI le refuse explicitement
(voir [Pièges connus](#pièges-connus) n° 6). Lancer la suite **aussi sous
xcb** (sans `QT_QPA_PLATFORM=offscreen`) : seule la seconde utilise la
police du bureau, donc seule elle attrape une régression de corps dans la
compact view (voir § 11.b).

### Commandes utiles

```sh
# Run un fichier
node --test tests/logic.test.mjs

# Runtime QML smoke (binaire résolu via scripts/qt-tool.sh :
# $QML_TESTRUNNER, sinon /usr/lib/qt6/bin, sinon PATH)
npm run test:qml

# Lint QML fatal : le script échoue sur tout warning ou sortie non-vide.
# Les suppressions `// qmllint disable` sont ciblées au site (seam config,
# imports i18n/Plasma non résolables hors shell) — jamais de config globale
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
    `MawaqitBackend.qml`, `PrayerFetcher.qml`, `FullView.qml`. Le chargement
    de `main.qml` est couvert par le seam `plasmoidConfig`/`_cfg` (garde §14)
    et par `contents/config/config.qml` chargé tel quel (`tst_main.qml`) :
    l'attached `PlasmoidAttached` exige le contexte du shell Plasma et ne
    peut pas être instancié sous `qmltestrunner`.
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

# Tests Node + runtime QML smoke (Node >= 22, testé avec Node 22 et 24)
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

### Comportements UI assumés

`statusText` est affiché dans `FullView` via le `Label` `statusLabel` dès
qu'il est non nominal (masqué pour « À jour » et « Chargement… »). La boîte
de mise en avant des prières rend ses libellés en `Kirigami.Theme.textColor`
(plis lisible sur thèmes clairs comme sombres). Interface livrée en français
uniquement : les chaînes sont wrappées `i18n()`/`i18np()` mais aucune
traduction n'est distribuée.

### Déployer pour l'utilisateur courant

```sh
# Option A : depuis l'archive construite par le script de release (recommandé —
# `cp -r .` ou `--install .` embarqueraient .git/, tests/, review.md, node_modules)
./scripts/release.sh                      # -> dist/mawaqit-native-<version>.zip
kpackagetool6 --type Plasma/Applet --install dist/mawaqit-native-*.zip
```

Le glob est relatif à **`dist/`**, pas à la racine du dépôt : `release.sh`
pose `OUTDIR="$ROOT/dist"`. C'était le défaut de la version précédente de ce
README, dont le glob `mawaqit-native-*.tar.gz` ne correspondait à rien.

`--install .` (déprécié) installe **tout le dépôt** : c'est exactement le
risque que l'archive en liste blanche évite.

Les notifications utilisent le composant `org.kde.plasma.mawaqit.native`.
Installer aussi sa définition d'événement dans le répertoire KNotifications
de l'utilisateur :

```sh
mkdir -p ~/.local/share/knotifications6
cp org.kde.plasma.mawaqit.native.notifyrc ~/.local/share/knotifications6/
```

**Format.** L'archive est un `.zip`. C'est le format de distribution du KDE
Store et il est accepté par `kpackagetool6 --install` (vérifié :
`Installation réussie`, `metadata.json` présent après extraction). À noter :
un `.tar.gz` est **aussi** accepté par kpackagetool6 2.0 / KF6, contrairement
à ce que affirmait l'audit ; le `.zip` a été retenu parce qu'il se fige plus
simplement (ordre, mtime et attributs fixes) et qu'il correspond au format
Store.

`release.sh` refuse de builder si l'arbre de travail est sale, si
`metadata.json` et `package.json` ne portent pas la même version, ou si la
version n'est pas semver. Il produit aussi une somme de contrôle à côté de
l'artefact :

```sh
cd dist && sha256sum -c mawaqit-native-*.zip.sha256
# (sans GNU coreutils : shasum -a 256 -c mawaqit-native-*.zip.sha256)
```

Le build est **reproductible** : deux invocations sur le même commit donnent
le même sha256 (entrées triées, mtimes à zéro, attributs fixes, pas de champ
`extra`). Pour changer de version : `./scripts/release.sh --bump=0.2.0` — la
version est validée en **semver strict** (`X.Y.Z`), écrite dans `metadata.json`
**et** `package.json`, puis le script **s'arrête** : flux en deux temps,
commiter ce bump puis relancer `./scripts/release.sh` pour builder.

Pour publier une version sur GitHub, après le commit du bump, crée et pousse
un tag qui correspond exactement à la version (`vX.Y.Z`) :

```sh
git tag vX.Y.Z
git push origin vX.Y.Z
```

Le workflow `Publish release` construit et vérifie le paquet, puis crée une
GitHub Release avec le `.zip` et son fichier `.sha256`. Le ZIP est publié
comme asset téléchargeable; GitHub Packages reste un registre séparé.

### Recharger après modif QML

```sh
kquitapp6 plasmashell && plasmashell --no-respawn
```

(Lancer depuis un terminal de la session Plasma. La commande de service
systemd ne s'applique pas à toutes les installations. Les modifs QML sont
prises en compte au reload, pas besoin de réinstaller. Seuls les changements de `metadata.json` ou
`contents/config/main.xml` peuvent nécessiter `kpackagetool6 --upgrade`.)

### Vérifier l'état

```sh
pgrep -af plasmashell | head -1
# Journal QML errors (user session bus requis)
sudo -u $(id -un) XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus \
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

- **URL mosquée** : validée par le parseur `Logic.parseMawaqitUrl`
  (`logic.js`) — liste blanche d'hôte `mawaqit.net`, pas
  d'identifiants, pas de port, pas de query/fragment, segments ancrés. Il
  **n'existe aucun regex validator** côté QML (l'ancien `/^[a-z]{2}$/` du
  champ langue a été supprimé — plus de validator, seul l'avertissement
  d'URL subsiste). La validation est
  canonique et stricte mais **différée au fetch**, pas au commit (voir
  [Patterns critiques](#4-config-url--parseur-strict-commit-non-validé) n° 4).
- **Image URL** : allowlist `https://*.mawaqit.net/*` (rejette
  `javascript:`, `data:`, `file:`, http, domaines tiers, > 2048 chars).
- **Redirections d’images (postulat accepté)** : les images des annonces
  sont **affichées par défaut** (chargement automatique, choix explicite de
  l’utilisateur — pas de clic « Afficher l’image »). L’allowlist valide
  l’URL source `https://*.mawaqit.net/...`, mais le moteur d’images peut
  suivre une redirection HTTP (redirect). Une redirection vers un autre
  hôte n’est donc pas bloquée par cette allowlist. Postulat accepté pour
  un usage local/personnel ; un durcissement futur nécessiterait un fetch
  contrôlé et une validation de l’URL finale. L’image finale n’est pas
  validée par l’allowlist.
- **Search input** : accepte tous les scripts Unicode (arabe, cyrillique,
  hébreu, thaï, devanagari, kana, hangul…) — la whitelist de secours est
  étendue à ces scripts car le moteur QML V4 rejette `\p{L}` (audit I2) ;
  rejette les caractères de contrôle (Cc) et les formats dangereux (Cf :
  bidi overrides et contrôles de format), mais **permet ZWNJ/ZWJ**
  (U+200C/U+200D) indispensables au persan et aux scripts indic, cap 256 chars. Terme injecté via
  `encodeURIComponent` en query param + rendu `PlainText` → pas de
  surface d'injection pour ponctuations/schémas.
- **HTML mosquée** : cap 2 Mo **en octets UTF-8 au transport** (`net.js`
  plafonne avant livraison, defense DoS). L'unité UTF-16 ne concerne que
  le cap d'écriture du cache conf (voir ci-dessous).
- **Payload conf** : cap 256 Kio avant écriture cache
  (`capConfDataForCache`) — même unité UTF-16, donc jusqu'à ~768 Kio
  écrits dans KConfig.
- **Concurrent XHR** : anti-race via IDs de génération séparés (4 au total :
  prayer / weather / announcements fetcher + `requestSeq` du panneau de
  recherche).
- **Refresh spam** : cooldown 10 s sur bouton.
- **Headers HTTP** : les headers sont posés **par appel** (`Accept:
  application/json` sur les appels JSON, type attendu vérifié quand il est
  présent). Le transport pose **toujours** `Accept-Encoding: identity`, et
  seuls les noms de headers sûrs sont transmis (allowlist HTTP token,
  valeurs sans CR/LF ni contrôles ; `Host`, `Authorization`, cookies et
  assimilés sont filtrés).
  **Aucun `User-Agent` n'est envoyé** — le défaut de Qt est utilisé. De plus
  le XHR de QML partage le cookie jar global du processus sans opt-out
  `withCredentials` : les requêtes vers `mawaqit.net` transportent les
  cookies du domaine holdings par le processus hôte (`plasmashell`). Non
  corrigeable à cette couche ; à durcir si le widget devient public.
- **Notifications** : `enableNotifications` vaut `false` par défaut — rien
  n'est notifié tant que l'utilisateur ne l'active pas explicitement.
- **Redirections** : les réponses JSON/HTML sont refusées si l'URL finale
  (après redirections) sort de l'allowlist `allowedHosts` du transport
  (fail-closed, y compris `responseURL` absente). Les images d'annonces
  sont chargées automatiquement par défaut (choix explicite de
  l'utilisateur) ; postulat inchangé : pas de preflight borné, TOCTOU
  résiduel sur l'hôte final de l'image.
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

4. **QML runtime smoke ≠ test visuel complet** : `qmltestrunner` charge les
   composants principaux (`MawaqitBackend`, `PrayerFetcher`, `FullView`)
   avec fake settings/root, mais l'instanciation de `main.qml` reste hors
   harness : l'attached `PlasmoidAttached` exige le contexte du shell Plasma
   (échec « Could not create attached properties object » constaté). Le
   comportement de `main.qml` est donc couvert par le seam `plasmoidConfig`
   (garde §14) et vérifié visuellement après reload dans Plasma.

5. **QWARN offscreen attendus dans le smoke `FullView`** : l'environnement
   `QT_QPA_PLATFORM=offscreen` peut logguer `QObject::installEventFilter()`
   et `kf.windowsystem: Could not find any platform plugin`. Tant que
   `qmltestrunner` sort avec code 0, ce n'est pas une régression widget.

6. **CI** : `.github/workflows/ci.yml` (matrice Node 22/24 sur ubuntu-24.04, Qt6) lance `test:node`,
   `test:qml` (offscreen) et `lint:qml`. **Aucune dégradation silencieuse** :
   les modules QML Plasma 6 requis (`qml6-module-org-kde-plasma-core`,
   `-components`, `-plasmoid`, `-kirigami`, `-notification`) sont installés
   explicitement, leur présence est vérifiée par une étape dédiée, et
   l'étape de tests échoue si la sortie ne contient pas
   `Totals: [1-9][0-9]* passed, 0 failed, 0 skipped, 0 blacklisted`. Donc un build vert signifie « les tests ont
   réellement tourné ».

   ⚠️ `plasma-workspace-dev` n'est **pas** installé : sur les runners Ubuntu
   24.04 c'est le paquet **KF5**, pas Plasma 6, et il
   n'apporte aucun des modules QML importés par les 8 vues.

   Historique : la version précédente de ce fichier absorbait l'échec
   d'installation (`2>/dev/null || echo`) **et** convertissait en succès tout
   run dont le log contenait `is not installed` — c'est-à-dire
   précisément le cas où les 154 assertions n'ont pas tourné. Le README
   affirmait alors « pas d'échec silencieux » : c'était l'inverse.

---

## Licence

`MIT AND GPL-2.0-or-later` (ta, 2026 — auteur `metadata.json`).

- **MIT** — voir `LICENSE`. SPDX : `MIT AND GPL-2.0-or-later`.
- **GPL-2.0-or-later** — `contents/code/message-new-instant.oga` uniquement :
  copie verbatim du thème son freedesktop.org (© Damien Sandras ; le
  `debian/copyright` de référence du paquet `sound-theme-freedesktop` classe
  ce fichier GPL-2+, pas CC-BY-3.0 — correction C4 de l'audit). L'attribution
  obligatoire est dans **`CREDITS`**, à la racine du paquet et **dans
  l'archive distribuée**. Ne pas supprimer `CREDITS` sans remplacer le son.

`metadata.json` (`KPlugin.License`) et `package.json` (`license`)
portent tous deux `MIT AND GPL-2.0-or-later`, et `release.sh` refuse de
builder si les deux fichiers ne portent pas la même version.
