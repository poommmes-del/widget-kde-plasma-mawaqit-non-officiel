// MawaqitBackend.qml — state + business logic.
// Owner of cache I/O (pCache) and network/fetch logic (pFetcher).
//
// Children:
//   - CacheStore { id: pCache }      — debounced cache I/O
//   - PrayerFetcher { id: pFetcher; backend: root } — XHR + fetch funcs
//
// Cross-component access: pCache is exposed via `property alias pCache: pCache`
// (children QML ids are NOT auto-properties of the parent).

import QtQuick
// F-24 : import conservé — qmllint le signale inutilisé (aucun type
// PlasmaCore référencé), mais le plugin fournit i18n à cette unité de
// compilation dans le smoke QML (sans lui : "i18n is not defined").
import org.kde.plasma.core as PlasmaCore // qmllint disable unused-imports
import org.kde.plasma.plasmoid
import "logic.js" as Logic
import "../code/net.js" as Net

Item {
    id: root

    // === Transport HTTP (seam de testabilité) ===
    // PrayerFetcher lit cette propriété au lieu d'appeler net.js en dur. Elle
    // doit être posée À LA CRÉATION : Component.onCompleted déclenche déjà un
    // fetch, donc un backend de test ne peut plus injecter quoi que ce soit
    // ensuite — sans ce seam, la suite partait sur de vraies requêtes HTTPS
    // vers mawaqit.net à chaque création de backend, avec un XHR vivant en
    // concurrence de chaque assertion.
    property var httpTransport: Net.httpGetAsync

    // === Public configuration (Plasmoid-side) ===
    property var settings: Plasmoid.configuration
    property int cacheSchemaVersion: 2
    property int weatherCacheSchemaVersion: 3
    // F-04 : version du schéma du cache annonces. Bumper de 1 quand la forme
    // ou le filtre de normalisation change ; une cache-tag plus ancienne est purgée à
    // l'hydratation (jamais hydratée partiellement).
    readonly property int announcementsCacheVersion: 2
    readonly property int cacheTtlMs: 24 * 60 * 60 * 1000          // 24h
    readonly property int weatherCacheTtlMs: 45 * 60 * 1000         // 45min
    readonly property int maxRetryCount: 3
    // Default vide : pas de mosquée implicite. Si l'utilisateur n'a rien
    // configuré, currentUrl() retourne "" → fetcher skip → search pane.
    readonly property string defaultUrl: ""
    // === Refresh / countdown / wake thresholds (all in ms) ===
    readonly property int refreshIntervalMs: 4 * 60 * 60 * 1000    // 4h network refresh
    readonly property int countdownTickMs: 30000                    // 30s base tick
    readonly property int countdownRampUpMs: 70 * 1000              // <70s to next → 1Hz
    readonly property int countdownIntervalMs: countdownTimer.interval  // test/observability mirror
    readonly property int countdownRampUpIntervalMs: 1000           // 1Hz ramp-up interval
    readonly property int wakeThresholdMs: 90 * 1000                // >90s gap = wake/clock-jump
    readonly property int wakeDebounceMs: 2 * 60 * 1000             // min 2min between wake refreshes
    readonly property int prayerHighlightWindowMs: 60 * 1000        // highlight + fenêtre notif
    readonly property int prayerNotificationFallbackMs: 2000        // tick < 2s après l'heure = secours
    // Horloge injectable (tests) : -1 = horloge réelle. Tout chemin qui
    // dépend de la date DOIT lire _now()/_nowMs(), jamais new Date()/
    // Date.now() — sinon les tests de rollover/wake/Jumua ne peuvent pas
    // être déterministes.
    // EXCEPTION VOLONTAIRE : les horodatages de PERSISTANCE (cachedAnnouncementsTs,
    // cachedConfDataTs, cachedWeatherDataTs et les ageMs de hydrateFromCache)
    // utilisent Date.now() et non _nowMs(). Un nowOverrideMs de test ne doit
    // pas écrire un TTL arbitraire dans KConfig ; la contrepartie est que les
    // branches de fraîcheur de ces clés ne sont pas injectables via
    // nowOverrideMs — elles se testent en écrivant l'horodatage à la main.
    property real nowOverrideMs: -1
    function _now() { return nowOverrideMs >= 0 ? new Date(nowOverrideMs) : new Date() }
    function _nowMs() { return nowOverrideMs >= 0 ? nowOverrideMs : Date.now() }
    // ARC-03/07 : clé cachée debugLog (main.xml, défaut false) — gate _dbg.
    property bool _debug: !!(settings && settings.debugLog)

    // Standardized debug log. Suppressed unless root._debug is true.
    function _dbg(msg) {
        if (_debug) console.log(msg)
    }

    // === Public state (consumed by main.qml / views) ===
    property string statusText: i18n("Chargement…") // qmllint disable unqualified
    // V-9 : source de vérité UNIQUE du statut « nominal ». La vue (FullView)
    // re-dérivait ce critère par égalité de chaînes sur les littéraux traduits
    // (« À jour », « Chargement… »), dupliqués dans trois fichiers. Renommer
    // ou reformuler un seul de ces littéraux faisait afficher un bandeau de
    // succès comme une erreur, sans erreur de compilation ni signal de test.
    // Ici la décision vit chez le producteur, qui est le seul à écrire ces
    // chaînes.
    readonly property bool statusNominal: statusText === ""
        || statusText === i18n("À jour") // qmllint disable unqualified
        || statusText === i18n("Chargement…") // qmllint disable unqualified
    property bool isLoading: false
    // NOTE: mosqueName, dailyPrayerJumua, dailyPrayerJumua2, mosqueUuid
    // are NOT `readonly` despite being "write-once per fetch" — they are
    // mutated in updateNextPrayer() and the UUID recovery path. QML
    // silently throws on assignment to readonly, which would short-
    // circuit updateNextPrayer before rawConfTimes stash + _recomposeTimes.
    // They are still protected from external rebinds by convention only.
    property string mosqueName: ""
    property var dailyPrayerTimes: []
    property string dailyPrayerJumua: ""
    property string dailyPrayerJumua2: ""
    property string nextPrayerName: ""
    property string nextPrayerTime: ""
    // `var` et non `date` : QML refuse `null` comme valeur initiale d'une
    // propriété `date` (« Invalid property assignment: datetime expected »).
    // null = « aucune prière connue » ; `new Date()` était un bruit (l'heure
    // de création du composant) et le binding était de toute façon détruit par
    // la première écriture de refreshFromCurrentDailyTimes. Les trois
    // consommateurs testent déjà la fausseté avant toute arithmétique.
    property var nextPrayerDate: null
    // Index du créneau dans dailyPrayerTimes, utilisé pour la clé de dédup
    // des notifications (voir _emitPrayerNotification). -1 = inconnu.
    property int nextPrayerIndex: -1
    property string countdownText: ""
    // temperature/weatherIconName/weatherFeeling are written from both
    // this file (clearWeatherState) AND PrayerFetcher (applyWeatherPayload),
    // so they stay non-readonly.
    property string temperature: ""
    property string weatherIconName: "weather-clear"
    property string weatherFeeling: ""
    property string mosqueUuid: ""
    property var announcements: []
    // In-memory cache of the last serialized announcements payload. Avoids
    // re-stringifying + re-reading from KConfig on every updateAnnouncements
    // call (was: pCache.getProperty + JSON.stringify per call).
    property string _announcementsJson: ""
    property bool prayerHighlightActive: false
    property string highlightedPrayerName: ""
    property string highlightedPrayerTime: ""
    property string lastPlayedPrayerTime: ""
    // toDateString() du jour des données appliquées (checkForDayRollover).
    property string lastPrayerDataDay: ""
    property double lastCountdownTickMs: 0
    property double lastWakeRefreshMs: 0
    // F-21 : inactif au démarrage — startLifecycle() l'active uniquement
    // quand visible && URL valide && données utilisables. Les timers
    // refresh/countdown sont bindés dessus (running: timersActive).
    property bool timersActive: false
    // F-29bis : quand le widget démarre CACHÉ, main.qml stoppe le lifecycle et
    // abandonne le fetch de Component.onCompleted. Ce drapeau mémorise qu'il
    // faudra relancer ce fetch à la première visibilité — sinon le spinner
    // reste bloqué jusqu'au refresh de 4 h ou au bouton manuel.
    property bool _lifecycleFetchOnStart: false
    // Visibilité du widget à l'écran (compact ou full) — posée par
    // main.qml onVisibleChanged (PlasmoidItem.visible). Le countdown reste
    // actif panneau fermé : CompactView affiche le countdown et
    // PlasmoidItem.visible reste vrai dans ce cas.
    property bool widgetVisible: true
    property bool _destroyed: false

    // Pre-computed prayer labels (avoids array alloc on every view bind)
    readonly property var _defaultPrayerLabels: [
        i18n("Fajr"), i18n("Chourouk"), i18n("Dhuhr"), // qmllint disable unqualified
        i18n("Asr"), i18n("Maghrib"), i18n("Isha") // qmllint disable unqualified
    ]
    // Localized "Jumu'ah" (replaces Dhuhr on Fridays when mosque publishes
    // a Jumua time). Exposed so FullView footer can also use it.
    readonly property string _jumuaLabel: i18n("Jumu'ah") // qmllint disable unqualified
    // Raw conf payload (stashed so we can re-derive `dailyPrayerTimes` on
    // each refresh without re-fetching). `times[]` from the API is the
    // current day's slots; `jumua` is the (next) Friday prayer time.
    // Friday substitution is applied at compose time, not at fetch time,
    // so the cache stays day-agnostic and a reload the next day still
    // renders correctly.
    property var rawConfTimes: []
    property string rawConfShuruq: ""
    // Cache key for _recomposeTimes — skip alloc when (date, jumua, raw
    // payload) hasn't changed. The 30s countdown tick calls this on every
    // fire; without the cache, we'd re-allocate the 6-entry array + 6
    // Date objects on every tick in the common case.
    property string _recomposeCacheKey: ""
    // B2 : le mémo doit être invalidable. Les DEUX chemins qui vident
    // `dailyPrayerTimes` (clearMosqueState ici, resetPrayerDisplayState dans
    // PrayerFetcher) laissaient la clé en place : au fetch suivant, la clé
    // redevenait octet-pour-octet identique et `_recomposeTimes` sortait sur
    // son `return` — grille vide alors que statusText disait « À jour », et
    // aucun chemin de sortie (startLifecycle exige hasUsablePrayerData, donc
    // timersActive=false, donc refreshTimer ne repart jamais). Seul un
    // rechargement du plasmoid débloquait la situation.
    function invalidateRecomposeCache() {
        root._recomposeCacheKey = ""
    }
    function _recomposeTimes() {
        const now = _now()
        const isFri = Logic.isFriday(now)
        const useJumua = isFri && dailyPrayerJumua
        const key = now.toDateString() + "|"
            + (useJumua ? dailyPrayerJumua : "-") + "|"
            + rawConfTimes.join(",") + "|" + rawConfShuruq
        // Défense en profondeur : même clé ET grille déjà pleine = court-circuit
        // légitime. Si la grille a été vidée entre-temps, on recompose toujours.
        if (key === _recomposeCacheKey && dailyPrayerTimes.length === 6) return
        dailyPrayerTimes = useJumua
            ? Logic.mapDailyPrayerTimes(rawConfTimes, rawConfShuruq, dailyPrayerJumua, true)
            : Logic.mapDailyPrayerTimes(rawConfTimes, rawConfShuruq)
        // C2 : les libellés suivent la même décision que la grille.
        _jumuaActive = useJumua
        _recomposeCacheKey = key
    }
    readonly property var _defaultPrayerIcons: [
        "weather-clear-night",
        Qt.resolvedUrl("chourouk-sunrise.svg"),
        "weather-clear",
        "weather-clear",
        Qt.resolvedUrl("maghrib-sunset.svg"),
        "weather-clear-night"
    ]
    // C2 : état Jumu'ah du jour, posé par _recomposeTimes() — même horloge,
    // même mémo que dailyPrayerTimes, donc libellés et grille basculent
    // ensemble. Avant, prayerLabels restait le tableau statique « Dhuhr » le
    // vendredi : ligne 2 au mauvais libellé et AUCUN surlignage (PrayerView
    // compare nextPrayerName/highlightedPrayerName, produits via
    // prayerLabel(), aux entrées du tableau).
    property bool _jumuaActive: false
    // m-35 : tableau partagé, reconstruit seulement quand la substitution
    // Jumu'ah bascule — pas à chaque tick de compte à rebours.
    readonly property var prayerLabels: _jumuaActive ? _labelsWithJumua() : _defaultPrayerLabels
    readonly property var prayerIcons: _defaultPrayerIcons

    function _labelsWithJumua() {
        const out = _defaultPrayerLabels.slice()
        out[2] = _jumuaLabel
        return out
    }

    // === Cache store ===
    CacheStore {
        id: cacheItem
        settings: root.settings
    }
    // Expose pCache to children — children QML ids are NOT auto-properties
    // of the parent, so we alias the id-bound property explicitly.
    // Ids renommés (cacheItem/fetcherItem) : un id nommé comme la propriété
    // alias masque le membre (warning id-shadows-member qmllint).
    property alias pCache: cacheItem
    property alias pFetcher: fetcherItem

    // === Fetcher (XHR + 5 timers + 9 fetch funcs) ===
    PrayerFetcher {
        id: fetcherItem
        backend: root
    }

    // === XHR + retry aliases (consumed by main.qml) ===
    property alias activeXhr: fetcherItem.activeXhr
    property alias weatherXhr: fetcherItem.weatherXhr
    property alias announcementsXhr: fetcherItem.announcementsXhr

    // === Pure backend helpers (no network). Network-side ops live on pFetcher
    // and are reached via the `pFetcher` alias below. ===
    function configuredLocale() {
        const raw = (settings.urlLocale || "fr").toLowerCase().trim()
        return /^[a-z]{2}$/.test(raw) ? raw : "fr"
    }
    function currentUrl() {
        const raw = (settings.targetUrl || "").trim()
        const normalized = Logic.normalizeMawaqitUrl(raw.length > 0 ? raw : defaultUrl, defaultUrl)
        // F-06 : canonisation via parse strict quand l'URL est valide ; les
        // saisines illisibles ressortent inchangées (normalisées seules) —
        // c'est hasValidTargetUrl() qui les signale, jamais ce getter.
        const parsed = Logic.parseMawaqitUrl(normalized)
        return parsed ? parsed.canonical : normalized
    }
    function setTargetUrl(url) {
        // Single source of truth for target URL writes. ATTENTION : cette
        // fonction n'aborte rien, ne purge aucun état et ne déclenche AUCUN
        // fetch — l'ancien commentaire annonçait l'inverse. Le cycle complet
        // (abortActiveRequests → clearMosqueState → fetchNextPrayer) est
        // orchestré par le bloc Connections de main.qml sur onTargetUrlChanged.
        // Tout autre appelant (le pane de recherche, un import futur, un test)
        // doit répliquer ces étapes, sinon il hérite d'un no-op silencieux.
        const normalized = Logic.normalizeMawaqitUrl(url || "", "")
        if (!normalized) return
        if (settings.targetUrl === normalized) return
        pFetcher.announcementsLastFetchTsSec = 0
        pFetcher.announcementsLastFetchSlug = ""
        pFetcher.announcementsRequestInFlight = false
        // Reset in-memory announcements cache: different mosque → different
        // announcements. Without this, the first updateAnnouncements call
        // for the new mosque would fast-path-skip because the old JSON
        // wouldn't match anyway, BUT we'd have written it to the in-memory
        // map first. Reset to "" to force a clean write.
        _announcementsJson = ""
        settings.targetUrl = normalized
    }
    function currentSlug() {
        return Logic.extractSlugFromMawaqitUrl(currentUrl())
    }
    function hasValidTargetUrl() { return Logic.isValidMawaqitUrl(currentUrl()) }
    // LOG-16 : la longueur seule ne suffit pas — une grille de 6 entrées
    // invalides ("" / "99:99") activerait les timers sur du vide.
    function hasUsablePrayerData() {
        if (!dailyPrayerTimes || dailyPrayerTimes.length !== 6) return false
        for (let i = 0; i < 6; ++i) {
            if (!Logic.isValidTime(dailyPrayerTimes[i])) return false
        }
        return true
    }
    function mobilePageUrl() { return Logic.buildMobilePageUrl(currentUrl(), configuredLocale(), currentSlug()) }
    function prayerLabel(index) {
        // Friday Dhuhr slot is replaced by Jumua (see _recomposeTimes).
        if (index === 2 && Logic.isFriday(_now()) && dailyPrayerJumua) {
            return _jumuaLabel
        }
        return _defaultPrayerLabels[index] || ""
    }

    // === State timer: 4h refresh ===
    Timer {
        id: refreshTimer
        interval: root.refreshIntervalMs
        // Rafraîchissement indépendant du succès réseau initial : le fetch
        // immédiat part dans Component.onCompleted, puis ce timer retente
        // toutes les 4 h dès qu'une cible valide est configurée, même si le
        // widget est masqué ou si le premier fetch n'a fourni aucune donnée.
        running: root.hasValidTargetUrl()
        repeat: true
        onTriggered: fetcherItem.fetchNextPrayer()
    }

    // === State timer: 30s countdown + housekeeping ===
    Timer {
        id: countdownTimer
        // Valeur INITIALE seulement : la cadence est ensuite écrite
        // impérativement par updateCountdownTimerInterval() à chaque tick.
        // Une déclaration de binding ici serait détruite par ce premier
        // write — ne pas s'y fier, et ne pas lire `interval` comme une
        // dérivation de `countdownTickMs`.
        interval: root.countdownTickMs
        running: root.timersActive
        repeat: true
        onTriggered: {
            // A-2 : le rollover peut avoir déclenché un fetch. On passe son
            // verdict au handler de wake pour qu'il n'en déclenche pas un
            // second dans le même tick (deux cycles API concurrents, dont le
            // second annule le XHR du premier en vol). `rolledOver` vaut false
            // si aucun rollover n'a eu lieu, y compris quand il n'y a pas
            // encore de données (lastPrayerDataDay vide) — dans ce cas le
            // wake DOIT fetcher.
            const rolledOver = root.checkForDayRollover()
            root.handleWakeOrClockJump(rolledOver)
            root.recalculateCountdown()
            root.updateCountdownTimerInterval()
            root.updatePrayerHighlight()
        }
    }

    // Notification de début de prière : timer one-shot armé sur la date
    // EXACTE de la prochaine prière (schedulePrayerNotification), plus
    // dépendant d'un tick 1 Hz qui tomberait ou non dans la fenêtre.
    // repeat: false = pas d'accumulation de timers.
    Timer {
        id: prayerNotificationTimer
        repeat: false
        onTriggered: root.emitDuePrayerNotification()
    }
    readonly property bool prayerNotificationPending: prayerNotificationTimer.running
    // Test/observabilité : intervalle courant du one-shot (0 si désarmé).
    readonly property int _prayerNotificationIntervalMs: prayerNotificationTimer.interval

    // === Internal: countdown logic ===
    // Écrit par updateCountdownTimerInterval() — cf. commentaire sur
    // countdownTimer.interval.
    function updateCountdownTimerInterval() {
        if (!nextPrayerName || !nextPrayerDate) {
            countdownTimer.interval = root.countdownTickMs
            return
        }
        const msToNext = nextPrayerDate - _now()
        countdownTimer.interval = msToNext <= root.countdownRampUpMs
            ? root.countdownRampUpIntervalMs
            : root.countdownTickMs
    }

    // LOG-02 : prière due déjà passée mais encore dans la fenêtre de
    // surlignage (60 s) sans notification émise (tick tardif > 2 s, one-shot
    // perdu au masquage…). Émet via la dédup partagée, AVANT que
    // computeNextPrayer ne saute au slot suivant — sinon la notification
    // de cette prière est définitivement perdue.
    // LOG-14 : boucle sur TOUS les slots — deux prières au même instant
    // émettent chacune (la dédup est par slot).
    function _emitPassedDuePrayer() {
        if (!dailyPrayerTimes || dailyPrayerTimes.length < 6) return
        const now = _now()
        for (let i = 0; i < 6; ++i) {
            const prayerDate = Logic.timeToDate(dailyPrayerTimes[i], false, now)
            if (!prayerDate || isNaN(prayerDate.getTime())) continue
            const elapsedMs = now - prayerDate
            if (elapsedMs >= 0 && elapsedMs < prayerHighlightWindowMs) {
                _emitPrayerNotification(prayerLabel(i), dailyPrayerTimes[i], i)
            }
        }
    }

    function refreshFromCurrentDailyTimes() {
        // Day-of-week may have changed since the last compose (e.g. tick
        // crossed midnight into Friday, or out of Friday). Re-derive the
        // visible 6-slot list from the stashed raw payload each refresh.
        if (rawConfTimes.length >= 5) _recomposeTimes()
        _emitPassedDuePrayer()
        if (dailyPrayerTimes.length < 6) {
            nextPrayerName = ""
            nextPrayerTime = ""
            countdownText = ""
            return false
        }
        const next = Logic.computeNextPrayer(dailyPrayerTimes, _now())
        if (!next) {
            nextPrayerName = ""
            nextPrayerTime = ""
            countdownText = ""
            return false
        }
        nextPrayerName = prayerLabel(next.index)
        nextPrayerTime = next.time
        nextPrayerDate = next.date
        nextPrayerIndex = next.index
        recalculateCountdown()
        updateCountdownTimerInterval()
        updatePrayerHighlight()
        schedulePrayerNotification()
        return true
    }

    // dayRolloverFetched : true si checkForDayRollover vient de déclencher un
    // fetch réseau dans le même tick (évite le doublon, cf. countdownTimer).
    function handleWakeOrClockJump(dayRolloverFetched) {
        const nowMs = _nowMs()
        if (lastCountdownTickMs <= 0) {
            lastCountdownTickMs = nowMs
            return
        }
        const elapsedMs = nowMs - lastCountdownTickMs
        lastCountdownTickMs = nowMs
        // A-1 : un saut ARRIÈRE (correction NTP, changement d'heure manuel,
        // retour de DST) donne un elapsedMs négatif que le test `<` ignorait.
        // `nextPrayerDate` est un Date ABSOLU : il devenait faux, alors que
        // updatePrayerHighlight() reconstruisait ses dates depuis _now() à
        // chaque tick → le countdown et le surlignage affirmaient deux heures
        // différentes à l'écran, et le one-shot de notification restait armé sur
        // l'instant d'avant-le-saut. D'où Math.abs().
        if (Math.abs(elapsedMs) < root.wakeThresholdMs) return
        refreshFromCurrentDailyTimes()
        if (dayRolloverFetched) return
        if (nowMs - lastWakeRefreshMs >= root.wakeDebounceMs) {
            lastWakeRefreshMs = nowMs
            pFetcher.fetchNextPrayer()
        }
    }

    // Pure mutator: applies conf payload to backend state (names, times,
    // announcements, countdown). No side effects on network or other
    // subsystems — callers that want weather also called explicitly
    // via `applyConfData` (or `pFetcher.fetchWeather` when only the
    // UUID is known, e.g. UUID recovery from cache).
    // Contrat (F-16) : le payload est déjà normalisé par le caller
    // (Logic.normalizeConfPayload — API, fallback HTML, cache) : `times`
    // compte exactement 6 slots valides, `shuruq`/`jumua`/`jumua2` bornés.
    function updateNextPrayer(conf) {
        mosqueName = conf.name || ""
        // CONDITIONNEL (F-03) : un payload sans UUID (fallback HTML sans div
        // weather) ne conserve l'UUID courant que si le slug du payload est la
        // cible courante — comparer AVANT d'écraser la cible. Un payload de
        // slug divergent ne peut donc ni hériter l'UUID de l'ancienne mosquée
        // ni y écrire le sien.
        const payloadSlug = typeof conf.slug === "string" ? conf.slug.trim() : ""
        // LOG-16/NET-11 : payload d'une AUTRE mosquée que la cible courante
        // (cible connue) — rien appliquer, ni heures ni annonces. Exception
        // F-03 conservée : payload divergent SANS uuid → l'UUID courant
        // périmé est effacé (jamais hérité pour une autre mosquée).
        if (payloadSlug && currentSlug() && payloadSlug !== currentSlug()) {
            if (!conf.mosqueUuid) mosqueUuid = ""
            return
        }
        const slugMatchesTarget = !payloadSlug || payloadSlug === currentSlug()
        if (conf.mosqueUuid && slugMatchesTarget) mosqueUuid = conf.mosqueUuid
        if (!conf.mosqueUuid && !slugMatchesTarget) mosqueUuid = ""
        rawConfTimes = Array.isArray(conf.times) ? conf.times : []
        rawConfShuruq = conf.shuruq || ""
        dailyPrayerJumua = conf.jumua || ""
        dailyPrayerJumua2 = conf.jumua2 || ""
        lastPrayerDataDay = _now().toDateString()
        _recomposeTimes()
        // F-29bis : une application réussie de la cible courante soldera le
        // « fetch à relancer au premier affichage » mémorisé au démarrage caché.
        if (hasUsablePrayerData()) _lifecycleFetchOnStart = false
        if (conf.announcements && conf.announcements.length > 0) {
            updateAnnouncements(conf.announcements, payloadSlug || currentSlug())
        }
        refreshFromCurrentDailyTimes()
    }
    // Compound operation: apply conf + trigger weather fetch. Use this
    // when both can be derived from the same payload (primary API, HTML
    // fallback, cache reload). For UUID-only recovery paths, call
    // updateNextPrayer + pFetcher.fetchWeather directly.
    function applyConfData(conf) {
        updateNextPrayer(conf)
        pFetcher.fetchWeather(mosqueUuid)
    }

    // NET-11 : expectedSlug = slug capturé au fetch. Si la cible a changé
    // entre-temps, la réponse est obsolète — ni affichage ni cache poisoning.
    function updateAnnouncements(items, expectedSlug) {
        if (typeof expectedSlug === "string" && expectedSlug && expectedSlug !== currentSlug()) return
        const normalized = Logic.normalizeAnnouncements(items)
        // Cache the serialized form in-memory to avoid the JSON.stringify
        // call when content hasn't changed. On the first call after
        // startup, _announcementsJson starts empty so we always hit the
        // write path (correct: cache was empty too).
        const json = JSON.stringify(normalized)
        const slug = currentSlug()
        if (_announcementsJson === json
            && String(pCache.getProperty("cachedAnnouncementsSlug", "")) === slug) {
            // Same content AND same cached identity as last call. Keep the
            // in-memory array ref (no binding re-fire) unless the length
            // drifted (e.g. after cache purge + reload).
            if (!Array.isArray(announcements) || announcements.length !== normalized.length) {
                announcements = normalized
            }
            return
        }
        _announcementsJson = json
        announcements = normalized
        pCache.setProperty("cachedAnnouncements", json)
        pCache.setProperty("cachedAnnouncementsTs", Math.floor(Date.now() / 1000))
        // F-04 : identité persistée avec le payload — l'hydratation refuse
        // un cache dont le slug ou la version ne correspond pas à la cible.
        pCache.setProperty("cachedAnnouncementsSlug", slug)
        pCache.setProperty("cachedAnnouncementsVersion", announcementsCacheVersion)
    }

    // Reset weather UI state. Single source of truth — appelé par
    // PrayerFetcher (no-uuid / opt-out) et main.qml (toggle off).
    function clearWeatherState() {
        temperature = ""
        weatherIconName = "weather-clear"
        weatherFeeling = ""
    }

    // Garde anti-réentrée : refreshFromCurrentDailyTimes() rappelle
    // recalculateCountdown() ; si les candidats restent tous passés
    // (clock-jump vers le futur par ex.), l'appel imbriqué repartirait
    // dans la même branche → stack overflow / gel du shell. Le rappel
    // imbriqué sort immédiatement, l'appel externe borne ms à 0.
    property bool _recalculating: false

    function recalculateCountdown() {
        if (root._recalculating) return
        if (!nextPrayerName) {
            if (countdownText !== "") countdownText = ""
            return
        }
        if (nextPrayerDate <= _now()) {
            root._recalculating = true
            // try/finally : sans lui, un lever depuis un appel non-signal
            // (refreshFromCurrentDailyTimes est aussi appelé directement)
            // laisserait _recalculating à true ET gèlerait le countdown pour
            // toute la session, sans aucune issue.
            let refreshed = false
            try { refreshed = refreshFromCurrentDailyTimes() }
            finally { root._recalculating = false }
            if (!refreshed) {
                if (countdownText !== "") countdownText = ""
                return
            }
        }
        const now = _now()
        const ms = Math.max(0, nextPrayerDate - now)
        const totalMinutes = Math.ceil(ms / 60000)
        const h = Math.floor(totalMinutes / 60)
        const m = totalMinutes % 60
        const mm = m < 10 ? "0" + m : m
        const formatted = h > 0 ? i18n("%1h %2m", h, mm) : i18n("%1m", m) // qmllint disable unqualified
        // Dirty check : évite de spammer toutes les bindings attachées à
        // countdownText (vues, status) avec une string identique à la tick
        // précédente (~1 Hz sous 70 s restantes = 60 binds/s en pure perte).
        if (countdownText !== formatted) countdownText = formatted
    }

    function updatePrayerHighlight() {
        prayerHighlightActive = false
        highlightedPrayerName = ""
        highlightedPrayerTime = ""
        if (!dailyPrayerTimes || dailyPrayerTimes.length < 6) return
        const now = _now()
        for (let i = 0; i < 6; ++i) {
            // F-15 : base explicite — le highlight suit l'horloge injectée.
            const prayerDate = Logic.timeToDate(dailyPrayerTimes[i], false, now)
            // LOG-16 : date invalide (slot corrompu) — jamais de highlight fantôme.
            if (!prayerDate || isNaN(prayerDate.getTime())) continue
            const msSincePrayer = now - prayerDate
            if (msSincePrayer >= 0 && msSincePrayer < prayerHighlightWindowMs) {
                prayerHighlightActive = true
                highlightedPrayerName = prayerLabel(i)
                highlightedPrayerTime = dailyPrayerTimes[i]
                // Notification de secours : le one-shot exact est la voie
                // principale ; ce chemin ne couvre que les rares ticks qui
                // tombent < 2 s après l'heure (dédup partagée en dessous).
                if (msSincePrayer < prayerNotificationFallbackMs) {
                    _emitPrayerNotification(highlightedPrayerName, highlightedPrayerTime, i)
                }
                return
            }
        }
    }

    // Émission + dédup centralisées. Clé = "index|HH:mm" : l'index empêche
    // deux prières différentes à la même heure de s'avaler mutuellement, et
    // l'horloge alone la distingue de la tick précédente. On n'utilise PAS le
    // nom localisé dans la clé : un changement de locale en cours de session
    // changerait la clé de la même prière et autoriserait un doublon.
    // Réinitialisée au changement de jour (checkForDayRollover) et par
    // clearMosqueState().
    function _emitPrayerNotification(prayerName, prayerTime, slotIndex) {
        const slot = (slotIndex !== undefined && slotIndex >= 0) ? slotIndex : nextPrayerIndex
        // LOG-13 : composante date dans la clé — même slot+heure demain ne
        // doit pas être avalé par la dédup d'hier si le rollover n'a pas tourné.
        const key = slot + "|" + prayerTime + "|" + _now().toDateString()
        if (lastPlayedPrayerTime === key) return
        lastPlayedPrayerTime = key
        prayerStarted(prayerName, prayerTime)
    }

    // Ré-arme le one-shot sur l'échéance EXACTE nextPrayerDate - now.
    function schedulePrayerNotification() {
        if (!nextPrayerName || !nextPrayerTime) {
            prayerNotificationTimer.stop()
            return
        }
        const delayMs = nextPrayerDate - _now()
        if (delayMs <= 0) {
            prayerNotificationTimer.stop()
            return
        }
        // Arrondir vers le HAUT : Timer.interval est un int, QML tronque
        // le double. Un délai de 4000,7 ms était armé à 4000 et le
        // one-shot tirait 0,7 ms trop tôt — or emitDuePrayerNotification()
        // rejette tout elapsedMs < 0, donc la notification était purement
        // et simplement perdue.
        prayerNotificationTimer.interval = Math.max(1, Math.ceil(delayMs))
        prayerNotificationTimer.restart()
    }

    // Fire du one-shot : re-vérifie la fenêtre active + la dédup AVANT
    // d'émettre (le tick peut avoir dérivé, ou le fallback highlight a
    // déjà joué la même clé).
    function emitDuePrayerNotification() {
        if (!nextPrayerName || !nextPrayerTime) return
        // Ordre d soustraction : `QDateTime - Date` arithmétique OK ;
        // `Date - QDateTime` rend NaN côté JS → les deux gardes passeraient
        // et la notif sortirait hors fenêtre. On garde l'ordre prouvé.
        const elapsedMs = -(nextPrayerDate - _now())
        if (elapsedMs < 0 || elapsedMs >= prayerHighlightWindowMs) return
        _emitPrayerNotification(nextPrayerName, nextPrayerTime, nextPrayerIndex)
    }

    // Minuit passé : re-stampe le jour, remet la dédup à zéro, recompose
    // (substitution Jumua du vendredi) et redéclenche un fetch réseau.
    // Retourne true si un fetch a été déclenché (le handler de wake s'en
    // sert pour ne pas en déclencher un second dans le même tick).
    function checkForDayRollover() {
        if (!lastPrayerDataDay) return false
        const today = _now().toDateString()
        if (today === lastPrayerDataDay) return false
        lastPrayerDataDay = today
        lastPlayedPrayerTime = ""
        refreshFromCurrentDailyTimes()
        pFetcher.fetchNextPrayer()
        return true
    }

    // Reset complet à l' changement de mosquée : l'état affiché de
    // l'ancienne mosquée ne doit pas persister pendant le nouveau fetch,
    // et la dédup notifications repart à zéro (nouvelle grille horaire).
    // F-21 : repasse par stopLifecycle (timers + one-shot désarmés).
    function clearMosqueState() {
        mosqueName = ""
        rawConfTimes = []
        rawConfShuruq = ""
        dailyPrayerTimes = []
        // B2 : vider la grille sans invalider le mémo laissait une clé qui
        // correspondait encore au payload précédent. Au fetch suivant la clé
        // se réidentifiait et la grille ne se reconstruisait plus jamais.
        invalidateRecomposeCache()
        dailyPrayerJumua = ""
        dailyPrayerJumua2 = ""
        nextPrayerName = ""
        nextPrayerTime = ""
        nextPrayerDate = null
        nextPrayerIndex = -1
        countdownText = ""
        announcements = []
        _announcementsJson = ""
        // LOG-08 : highlight + substitution Jumu'ah ne survivent pas au reset.
        prayerHighlightActive = false
        highlightedPrayerName = ""
        highlightedPrayerTime = ""
        _jumuaActive = false
        lastPlayedPrayerTime = ""
        lastPrayerDataDay = ""
        stopLifecycle()
        clearWeatherState()
        // F-03 : la météo/UUID de l'ancienne mosquée ne survit PAS au
        // changement de cible — en mémoire ET en cache (purge différée).
        mosqueUuid = ""
        _purgeMosqueIdentityCache()
        // LOG-06 : le cache conf + annonces de l'ancienne mosquée ne survit
        // pas non plus (cachedConfDataVersion = clé de schéma, conservée).
        pCache.clear(["cachedConfData", "cachedConfDataTs", "cachedConfSlug",
                      "cachedAnnouncements", "cachedAnnouncementsTs",
                      "cachedAnnouncementsSlug", "cachedAnnouncementsVersion"])
    }

    // Clés d'identité météo/UUID rattachées à UNE mosquée (F-03). Purge
    // groupée via CacheStore (différée, préserve les autres pending writes).
    // cachedWeatherDataVersion est volontairement ABSENTE : c'est une clé de
    // SCHÉMA ( bump ), pas d'identité — la purger ferait rejouer la
    // purge-de-schéma au lancement suivant.
    function _purgeMosqueIdentityCache() {
        pCache.clear(["cachedMosqueUuid", "cachedMosqueSlug",
                      "cachedWeatherData", "cachedWeatherDataTs",
                      "cachedWeatherUuid", "cachedWeatherCity"])
    }

    // === Lifecycle (F-21) ===
    // Timers actifs ssi le widget est VISIBLE à l'écran (compact ou full —
    // PlasmoidItem.visible, propagé via widgetVisible) ET a une cible valide
    // ET des données utilisables. Le countdown reste actif panneau fermé :
    // CompactView affiche le countdown et PlasmoidItem.visible reste vrai.
    signal prayerStarted(string prayerName, string prayerTime)

    function startLifecycle() {
        // F-21 : sans visibilité ou sans cible, cycle totalement inactif.
        if (!widgetVisible || !hasValidTargetUrl()) {
            stopLifecycle()
            return
        }
        // F-21 : les timers de countdown/rafraîchissement restent réservés aux
        // données utilisables (« timersActive » alimente uniquement le countdown).
        // F-29bis : en revanche, l'absence de données ne doit JAMAIS déclencher
        // un stopLifecycle() qui avorte le fetch de démarrage encore en vol.
        // Quand le widget a démarré caché (« fetch à relancer » mémorisé) ou
        // qu'il n'a aucune donnée, relancer proprement la requête à l'affichage.
        // F-29bis : le drapeau n'est PAS consommé ici — seul l'arrivée de
        // données l'éteint (updateNextPrayer / branche au-dessus). Si le
        // fetch de reprise est à son tour interrompu, stopLifecycle le
        // réarme et l'affichage suivant retente proprement. !isLoading
        // empêche le doublon pendant un fetch en vol.
        if (!hasUsablePrayerData()) {
            if (_lifecycleFetchOnStart && !isLoading) {
                pFetcher.fetchNextPrayer()
            }
            return
        }
        _lifecycleFetchOnStart = false
        // LOG-01 : réarmer le one-shot dès le retour visible — sinon une
        // prière échue pendant le masquage n'émet qu'au tick suivant.
        refreshFromCurrentDailyTimes()
        timersActive = true
    }
    function stopLifecycle() {
        timersActive = false
        prayerNotificationTimer.stop()
        if (pFetcher) {
            pFetcher.stopRetryTimer()
            // A-2 : stopLifecycle n'arrêtait que 2 de 8 timers. Les 4
            // TimeoutTimer (API / fallback / météo / annonces) restaient
            // armés pendant que le widget était masqué, et leurs onTimeout
            // estampillaient alors un statut sur une UI invisible — au
            // retour, l'utilisateur découvrait « Météo : timeout réseau »
            // pour une requête qu'il n'a jamais vue échouer. Le chemin du
            // toggle enableWeather (main.qml) passait lui aussi par
            // abortWeatherRequest() pour exactement cette raison.
            pFetcher.abortActiveRequests()
        }
        // F-29bis : un stop sans données utilisables = le prochain affichage
        // devra retenter (le fetch avorté ci-dessus ne reviendra jamais,
        // ses callbacks étant invalidés par le bump des fetchId).
        if (!hasUsablePrayerData()) {
            _lifecycleFetchOnStart = true
        }
    }

    Component.onCompleted: {
        _lifecycleFetchOnStart = true
        lastCountdownTickMs = _nowMs()
        // LOG-19a : migration uiLocale (legacy) → urlLocale, une seule fois
        // (la clé legacy est vidée ensuite, donc idempotent).
        if (settings) {
            const legacyLocale = String(settings.uiLocale || "").toLowerCase().trim()
            const currentLocale = String(settings.urlLocale || "fr").toLowerCase().trim()
            if (/^[a-z]{2}$/.test(legacyLocale) && legacyLocale !== "fr" && currentLocale === "fr") {
                settings.urlLocale = legacyLocale
            }
            if (legacyLocale) settings.uiLocale = ""
        }
        hydrateFromCache()
        pFetcher.fetchNextPrayer()
    }

    // Corps du démarrage (F-03/F-04/F-14) — extrait de Component.onCompleted
    // pour que les tests QML simulent des lancements successifs sans URL
    // cible valide (fetchNextPrayer reste gate, donc zéro réseau). Idempotent :
    // relancer l'hydratation sur des clés déjà propres n'écrit rien
    // (CacheStore.compare-before-write, purge différée).
    // I-3 : TOUTES les métadonnées de cache se lisent via pCache.getProperty
    // (pending-aware), jamais via `settings.*` directement — un set/clear
    // différé (F-14) non encore flushé serait sinon invisible et pourrait
    // ré-hydrater une valeur justement purgée dans la fenêtre de debounce.
    function hydrateFromCache() {
        // Bump schema version : purger le payload conf obsolète pour qu'il
        // ne traîne pas dans KConfig jusqu'à un futur fetch valide. Les
        // clés méteo/annonces expirent par TTL.
        const cachedConfVersion = Number(pCache.getProperty("cachedConfDataVersion", 0))
        if (cachedConfVersion !== cacheSchemaVersion) {
            pCache.clear(["cachedConfData", "cachedConfDataTs",
                          "cachedConfDataVersion", "cachedConfSlug"])
            // F-14 : réécrire la version courante derrière la purge — sinon
            // le prochain lancement relirait 0, recroirait à un bump et
            // repurgerait à vide à chaque démarrage.
            pCache.setProperty("cachedConfDataVersion", cacheSchemaVersion)
        }
        const cachedWeatherVersion = Number(pCache.getProperty("cachedWeatherDataVersion", 0))
        if (cachedWeatherVersion !== weatherCacheSchemaVersion) {
            pCache.clear(["cachedWeatherData", "cachedWeatherDataTs",
                          "cachedWeatherDataVersion"])
            pCache.setProperty("cachedWeatherDataVersion", weatherCacheSchemaVersion)
            // Legacy : la météo était keyée par ville (wttr.in). Si un
            // payload legacy traîne, on le vire aussi.
            pCache.clear(["cachedWeatherCity"])
        }
        // Load cache
        const cached = pCache.loadCachedConfData()
        const cachedSlug = String(pCache.getProperty("cachedConfSlug", ""))
        const slug = currentSlug()
        const anns = pCache.loadCachedAnnouncements()
        // LOG-11 : `undefined` = corrompu (non-vide mais imparseable) → purge
        // quel que soit le slug ; `[]` = vide, rien à purger.
        if (anns === undefined) pFetcher.clearAnnouncementsCache()
        if (anns && anns.length > 0) {
            // F-04 : triple identité avant hydratation — slug + version de
            // schéma + TTL (5 min, constante unique : Logic.announcementsCacheTtlMs
            // exposée par le fetcher). Sinon purge des 4 clés (différée,
            // idempotente).
            const annSlug = String(pCache.getProperty("cachedAnnouncementsSlug", ""))
            const annVersion = Number(pCache.getProperty("cachedAnnouncementsVersion", 0))
            const annTsSec = Number(pCache.getProperty("cachedAnnouncementsTs", 0))
            // LOG-05 : ts futur toléré jusqu'à 60 s (dérive d'horloge),
            // au-delà le cache est rejeté — plus de fraîcheur éternelle.
            const annIdent = slug !== "" && annSlug === slug
                && annVersion === announcementsCacheVersion
                && Logic.cacheAgeFresh(annTsSec, Math.floor(Date.now() / 1000), pFetcher.announcementsFetchTtlMs)
            if (annIdent) {
                // F-08 : le modèle ne reçoit que le tableau NORMALISÉ, jamais
                // le brut du cache (valides ou corrompus, les items bruts
                // peuvent contenir des objets là où des chaînes sont dues).
                announcements = Logic.normalizeAnnouncements(anns)
                // Prime the in-memory JSON cache so the next updateAnnouncements
                // call can fast-path identical payloads without re-stringify.
                _announcementsJson = JSON.stringify(announcements)
                // F-04 : le TTL mémoire survit au redémarrage — fetchAnnouncements
                // ne repartira pas pleurer le réseau tant que la fenêtre tient.
                pFetcher.announcementsLastFetchTsSec = annTsSec
                pFetcher.announcementsLastFetchSlug = slug
            } else {
                pFetcher.clearAnnouncementsCache()
            }
        }
        if (cached === undefined) {
            // LOG-11 : payload corrompu (imparseable) → purge quel que soit
            // le slug, sinon re-parsé (et rejeté) à chaque démarrage.
            pCache.clear(["cachedConfData", "cachedConfDataTs",
                          "cachedConfDataVersion", "cachedConfSlug"])
        } else if (cached && cachedSlug === slug) {
            const tsSec = Number(pCache.getProperty("cachedConfDataTs", 0))
            const nowSec = Math.floor(Date.now() / 1000)
            // LOG-19b : fenêtre de plausibilité — ts=0 ou âge > ~10 ans =
            // cache fantôme, purgé et jamais appliqué.
            if (tsSec <= 0 || (nowSec - tsSec) * 1000 > 10 * 365 * 24 * 60 * 60 * 1000) {
                pCache.clear(["cachedConfData", "cachedConfDataTs",
                              "cachedConfDataVersion", "cachedConfSlug"])
            } else {
                try {
                    // F-09/F-16 : le payload relu du cache repasse par la
                    // validation stricte avant application. Un DTO invalide
                    // (ancien format 5 slots sans shuruq, horaires corrompus)
                    // est ignoré ET purgé ciblés — le fetch réseau suivant
                    // reprendra la main ; le dernier cache valide, lui, reste.
                    const normalizedCached = Logic.normalizeConfPayload(cached, slug)
                    if (normalizedCached) {
                        applyConfData(normalizedCached)
                        pFetcher.fetchAnnouncements()
                        // LOG-05 : fraîcheur via cacheAgeFresh (ts futur >60 s
                        // = stale, plus de clamp Math.max(0,…)).
                        const fresh = cachedConfVersion === cacheSchemaVersion
                            && Logic.cacheAgeFresh(tsSec, nowSec, cacheTtlMs)
                        if (!fresh) {
                            statusText = i18n("Données en cache (possiblement anciennes)") // qmllint disable unqualified
                        }
                    } else {
                        _dbg("Cached conf payload rejected (invalid)")
                        pCache.clear(["cachedConfData", "cachedConfDataTs",
                                      "cachedConfDataVersion", "cachedConfSlug"])
                    }
                } catch (e) {
                    _dbg("Cache load error: " + e)
                }
            }
        }
        // F-03 : l'UUID persistant ne revient que si cachedMosqueSlug EST la
        // cible courante (un legacy sans slug ne prouve rien — remplacé par
        // la paire cachedMosqueUuid + cachedMosqueSlug). Slug divergent ou
        // clé orpheline : on ignore ET on purge les clés UUID/météo — purge
        // différée et idempotente (clés déjà vides = aucune écriture).
        const persistedUuid = String(pCache.getProperty("cachedMosqueUuid", ""))
        const persistedUuidSlug = String(pCache.getProperty("cachedMosqueSlug", ""))
        if (persistedUuid || persistedUuidSlug) {
            const recoveredUuid = (slug !== "" && persistedUuidSlug === slug)
                ? Logic.normalizeMosqueUuid(persistedUuid) : ""
            if (recoveredUuid && recoveredUuid !== mosqueUuid) {
                mosqueUuid = recoveredUuid
                pFetcher.fetchWeather(mosqueUuid)
            } else if (!recoveredUuid && persistedUuid !== mosqueUuid) {
                _purgeMosqueIdentityCache()
            }
        }
        // F-21 : le lifecycle reflète l'état hydraté — actif seulement si
        // des données utilisables ont survécu (sinon le fetch suivant
        // réactivera sur succès conf).
        if (hasUsablePrayerData()) startLifecycle()
        else stopLifecycle()
    }

    Component.onDestruction: {
        _destroyed = true
        stopLifecycle()
        pFetcher.abortActiveRequests()
        pCache.flushImmediate()
    }
}
