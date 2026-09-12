// MawaqitBackend.qml — state + business logic.
// Owner of cache I/O (pCache) and network/fetch logic (pFetcher).
//
// Children:
//   - CacheStore { id: pCache }      — debounced cache I/O
//   - PrayerFetcher { id: pFetcher; backend: backend } — XHR + fetch funcs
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

Item {
    id: backend

    // === Public configuration (Plasmoid-side) ===
    property var settings: Plasmoid.configuration
    property int cacheSchemaVersion: 2
    property int weatherCacheSchemaVersion: 3
    // F-04 : version du schéma du cache annonces. Bumper de 1 quand la forme
    // des items normalisés change ; une cache-tag plus ancienne est purgée à
    // l'hydratation (jamais hydratée partiellement).
    readonly property int announcementsCacheVersion: 1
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
    property real nowOverrideMs: -1
    function _now() { return nowOverrideMs >= 0 ? new Date(nowOverrideMs) : new Date() }
    function _nowMs() { return nowOverrideMs >= 0 ? nowOverrideMs : Date.now() }
    property bool _debug: false

    // Standardized debug log. Suppressed unless backend._debug is true.
    function _dbg(msg) {
        if (_debug) console.log(msg)
    }

    // === Public state (consumed by main.qml / views) ===
    property string statusText: i18n("Chargement…") // qmllint disable unqualified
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
    property date nextPrayerDate: new Date()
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
    property var _recomposeCacheResult: []
    function _recomposeTimes() {
        const now = _now()
        const isFri = Logic.isFriday(now)
        const useJumua = isFri && dailyPrayerJumua
        const key = now.toDateString() + "|"
            + (useJumua ? dailyPrayerJumua : "-") + "|"
            + rawConfTimes.join(",") + "|" + rawConfShuruq
        if (key === _recomposeCacheKey) return
        dailyPrayerTimes = useJumua
            ? Logic.mapDailyPrayerTimes(rawConfTimes, rawConfShuruq, dailyPrayerJumua, true)
            : Logic.mapDailyPrayerTimes(rawConfTimes, rawConfShuruq)
        _recomposeCacheKey = key
        _recomposeCacheResult = dailyPrayerTimes
    }
    readonly property var _defaultPrayerIcons: [
        "weather-clear-night",
        Qt.resolvedUrl("chourouk-sunrise.svg"),
        "weather-clear",
        "weather-clear",
        Qt.resolvedUrl("maghrib-sunset.svg"),
        "weather-clear-night"
    ]
    readonly property var prayerLabels: _defaultPrayerLabels
    readonly property var prayerIcons: _defaultPrayerIcons

    // === Cache store ===
    CacheStore {
        id: pCache
        settings: backend.settings
    }
    // Expose pCache to children — children QML ids are NOT auto-properties
    // of the parent, so we alias the id-bound property explicitly.
    property alias pCache: pCache
    property alias pFetcher: pFetcher

    // === Fetcher (XHR + 5 timers + 9 fetch funcs) ===
    PrayerFetcher {
        id: pFetcher
        backend: backend
    }

    // === XHR + retry aliases (consumed by main.qml) ===
    property alias activeXhr: pFetcher.activeXhr
    property alias weatherXhr: pFetcher.weatherXhr
    property alias announcementsXhr: pFetcher.announcementsXhr

    // === Pure backend helpers (no network). Network-side ops live on pFetcher
    // and are reached via the `pFetcher` alias below. ===
    function configuredLocale() {
        const raw = (settings.uiLocale || "fr").toLowerCase().trim()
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
        // Single source of truth for target URL writes. The Connections
        // block in main.qml reacts to onTargetUrlChanged and triggers the
        // actual fetch — keeps one path, no double-fetch race.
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
    function hasUsablePrayerData() { return dailyPrayerTimes && dailyPrayerTimes.length === 6 }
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
        interval: backend.refreshIntervalMs
        running: backend.timersActive
        repeat: true
        onTriggered: pFetcher.fetchNextPrayer()
    }

    // === State timer: 30s countdown + housekeeping ===
    Timer {
        id: countdownTimer
        interval: backend.countdownTickMs
        running: backend.timersActive
        repeat: true
        onTriggered: {
            backend.checkForDayRollover()
            backend.handleWakeOrClockJump()
            backend.recalculateCountdown()
            backend.updateCountdownTimerInterval()
            backend.updatePrayerHighlight()
        }
    }

    // Notification de début de prière : timer one-shot armé sur la date
    // EXACTE de la prochaine prière (schedulePrayerNotification), plus
    // dépendant d'un tick 1 Hz qui tomberait ou non dans la fenêtre.
    // repeat: false = pas d'accumulation de timers.
    Timer {
        id: prayerNotificationTimer
        repeat: false
        onTriggered: backend.emitDuePrayerNotification()
    }
    readonly property bool prayerNotificationPending: prayerNotificationTimer.running
    // Test/observabilité : intervalle courant du one-shot (0 si désarmé).
    readonly property int _prayerNotificationIntervalMs: prayerNotificationTimer.interval

    // === Internal: countdown logic ===
    function updateCountdownTimerInterval() {
        if (!nextPrayerName || !nextPrayerDate) {
            countdownTimer.interval = backend.countdownTickMs
            return
        }
        const msToNext = nextPrayerDate - _now()
        countdownTimer.interval = msToNext <= backend.countdownRampUpMs
            ? backend.countdownRampUpIntervalMs
            : backend.countdownTickMs
    }

    function refreshFromCurrentDailyTimes() {
        // Day-of-week may have changed since the last compose (e.g. tick
        // crossed midnight into Friday, or out of Friday). Re-derive the
        // visible 6-slot list from the stashed raw payload each refresh.
        if (rawConfTimes.length >= 5) _recomposeTimes()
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
        recalculateCountdown()
        updateCountdownTimerInterval()
        updatePrayerHighlight()
        schedulePrayerNotification()
        return true
    }

    function handleWakeOrClockJump() {
        const nowMs = _nowMs()
        if (lastCountdownTickMs <= 0) {
            lastCountdownTickMs = nowMs
            return
        }
        const elapsedMs = nowMs - lastCountdownTickMs
        lastCountdownTickMs = nowMs
        if (elapsedMs < backend.wakeThresholdMs) return
        refreshFromCurrentDailyTimes()
        if (nowMs - lastWakeRefreshMs >= backend.wakeDebounceMs) {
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
        const slugMatchesTarget = !payloadSlug || payloadSlug === currentSlug()
        if (conf.mosqueUuid && slugMatchesTarget) mosqueUuid = conf.mosqueUuid
        if (!conf.mosqueUuid && !slugMatchesTarget) mosqueUuid = ""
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
    // Compound operation: apply conf + trigger weather fetch. Use this
    // when both can be derived from the same payload (primary API, HTML
    // fallback, cache reload). For UUID-only recovery paths, call
    // updateNextPrayer + pFetcher.fetchWeather directly.
    function applyConfData(conf) {
        updateNextPrayer(conf)
        pFetcher.fetchWeather(mosqueUuid)
    }

    function updateAnnouncements(items) {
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
        if (backend._recalculating) return
        if (!nextPrayerName) {
            if (countdownText !== "") countdownText = ""
            return
        }
        if (nextPrayerDate <= _now()) {
            backend._recalculating = true
            const refreshed = refreshFromCurrentDailyTimes()
            backend._recalculating = false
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
            const msSincePrayer = now - prayerDate
            if (msSincePrayer >= 0 && msSincePrayer < prayerHighlightWindowMs) {
                prayerHighlightActive = true
                highlightedPrayerName = prayerLabel(i)
                highlightedPrayerTime = dailyPrayerTimes[i]
                // Notification de secours : le one-shot exact est la voie
                // principale ; ce chemin ne couvre que les rares ticks qui
                // tombent < 2 s après l'heure (dédup partagée en dessous).
                if (msSincePrayer < prayerNotificationFallbackMs) {
                    _emitPrayerNotification(highlightedPrayerName, highlightedPrayerTime)
                }
                return
            }
        }
    }

    // Émission + dédup centralisées. Clé = "Nom|HH:mm" (pas seulement
    // l'heure) : deux prières différentes au même HH:mm ne s'avalent pas
    // mutuellement. Réinitialisée au changement de jour (checkForDayRollover)
    // et par clearMosqueState().
    function _emitPrayerNotification(prayerName, prayerTime) {
        const key = prayerName + "|" + prayerTime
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
        prayerNotificationTimer.interval = delayMs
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
        _emitPrayerNotification(nextPrayerName, nextPrayerTime)
    }

    // Minuit passé : re-stampe le jour, remet la dédup à zéro, recompose
    // (substitution Jumua du vendredi) et redéclenche un fetch réseau.
    function checkForDayRollover() {
        if (!lastPrayerDataDay) return
        const today = _now().toDateString()
        if (today === lastPrayerDataDay) return
        lastPrayerDataDay = today
        lastPlayedPrayerTime = ""
        refreshFromCurrentDailyTimes()
        pFetcher.fetchNextPrayer()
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
        dailyPrayerJumua = ""
        dailyPrayerJumua2 = ""
        nextPrayerName = ""
        nextPrayerTime = ""
        countdownText = ""
        announcements = []
        _announcementsJson = ""
        lastPlayedPrayerTime = ""
        lastPrayerDataDay = ""
        stopLifecycle()
        clearWeatherState()
        // F-03 : la météo/UUID de l'ancienne mosquée ne survit PAS au
        // changement de cible — en mémoire ET en cache (purge différée).
        mosqueUuid = ""
        _purgeMosqueIdentityCache()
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
        if (!widgetVisible || !hasValidTargetUrl() || !hasUsablePrayerData()) {
            stopLifecycle()
            return
        }
        timersActive = true
    }
    function stopLifecycle() {
        timersActive = false
        prayerNotificationTimer.stop()
        if (pFetcher) pFetcher.stopRetryTimer()
    }

    Component.onCompleted: {
        lastCountdownTickMs = _nowMs()
        hydrateFromCache()
        pFetcher.fetchNextPrayer()
    }

    // Corps du démarrage (F-03/F-04/F-14) — extrait de Component.onCompleted
    // pour que les tests QML simulent des lancements successifs sans URL
    // cible valide (fetchNextPrayer reste gate, donc zéro réseau). Idempotent :
    // relancer l'hydratation sur des clés déjà propres n'écrit rien
    // (CacheStore.compare-before-write, purge différée).
    function hydrateFromCache() {
        // Bump schema version : purger le payload conf obsolète pour qu'il
        // ne traîne pas dans KConfig jusqu'à un futur fetch valide. Les
        // clés méteo/annonces expirent par TTL.
        const cachedConfVersion = Number(settings.cachedConfDataVersion || 0)
        if (cachedConfVersion !== cacheSchemaVersion) {
            pCache.clear(["cachedConfData", "cachedConfDataTs",
                          "cachedConfDataVersion", "cachedConfSlug"])
            // F-14 : réécrire la version courante derrière la purge — sinon
            // le prochain lancement relirait 0, recroirait à un bump et
            // repurgerait à vide à chaque démarrage.
            pCache.setProperty("cachedConfDataVersion", cacheSchemaVersion)
        }
        const cachedWeatherVersion = Number(settings.cachedWeatherDataVersion || 0)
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
        const cachedSlug = settings.cachedConfSlug || ""
        const slug = currentSlug()
        const anns = pCache.loadCachedAnnouncements()
        if (anns && anns.length > 0) {
            // F-04 : triple identité avant hydratation — slug + version de
            // schéma + TTL (5 min, constante unique : Logic.announcementsCacheTtlMs
            // exposée par le fetcher). Sinon purge des 4 clés (différée,
            // idempotente).
            const annSlug = String(settings.cachedAnnouncementsSlug || "")
            const annVersion = Number(settings.cachedAnnouncementsVersion || 0)
            const annTsSec = Number(settings.cachedAnnouncementsTs || 0)
            const annAgeMs = Math.max(0, (Math.floor(Date.now() / 1000) - annTsSec) * 1000)
            const annIdent = slug !== "" && annSlug === slug
                && annVersion === announcementsCacheVersion
                && annAgeMs <= pFetcher.announcementsFetchTtlMs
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
        if (cached && cachedSlug === slug) {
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
                    const tsSec = Number(settings.cachedConfDataTs || 0)
                    const ageMs = Math.max(0, (Math.floor(Date.now() / 1000) - tsSec) * 1000)
                    const fresh = cachedConfVersion === cacheSchemaVersion && ageMs <= cacheTtlMs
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
        // F-03 : l'UUID persistant ne revient que si cachedMosqueSlug EST la
        // cible courante (un legacy sans slug ne prouve rien — remplacé par
        // la paire cachedMosqueUuid + cachedMosqueSlug). Slug divergent ou
        // clé orpheline : on ignore ET on purge les clés UUID/météo — purge
        // différée et idempotente (clés déjà vides = aucune écriture).
        const persistedUuid = String(settings.cachedMosqueUuid || "")
        const persistedUuidSlug = String(settings.cachedMosqueSlug || "")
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
