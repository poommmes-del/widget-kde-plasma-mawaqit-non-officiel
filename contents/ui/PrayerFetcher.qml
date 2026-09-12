// PrayerFetcher.qml — XHR + fetch funcs, owner of PrayerFetcher's
// networking + retry state. Requires `state` property pointing to the
// MawaqitBackend instance.

import QtQuick
import org.kde.plasma.plasmoid
import "logic.js" as Logic
import "../code/net.js" as Net

Item {
    id: fetcher

    // Reference to backend (state owner)
    property var state: null

    // XHRs (exposed via alias from parent for backwards compat)
    property var activeXhr: null
    property var weatherXhr: null
    property var announcementsXhr: null

    // Fetch anti-race
    property int activeFetchId: 0
    property int weatherFetchId: 0
    property int announcementsFetchId: 0
    property int announcementsLastFetchTsSec: 0
    property string announcementsLastFetchSlug: ""
    property bool announcementsRequestInFlight: false
    // TTL annonces : constante unique côté logic.js (F-04) — le backend
    // l'hydrate au démarrage lit la même valeur, aucun nombre magic dupliqué.
    readonly property int announcementsFetchTtlMs: Logic.announcementsCacheTtlMs()

    // Refresh click throttle
    property double lastRefreshClickMs: 0

    // Reusable retry helper
    RetryHelper {
        id: retryHelper
        maxRetries: state ? state.maxRetryCount : 3
        maxDelayMs: 30000
        baseDelayMs: 1000
        onRetryScheduled: function(delayMs) {
            retryTimer.interval = delayMs
            retryTimer.start()
            if (state) state.statusText = i18n("Nouvel essai dans %1s", Math.round(delayMs / 1000))
        }
        onRetryExhausted: {
            if (state && state.hasUsablePrayerData()) {
                state.statusText = i18n("Hors ligne: affichage des dernières données")
            } else if (state) {
                state.statusText = i18n("Hors ligne: aucune donnée disponible")
            }
        }
    }

    // === Centralised timeout guards (one wrapper, 4 instances) ===
    readonly property int apiTimeoutMs: 8000
    readonly property int htmlFallbackTimeoutMs: 8000
    readonly property int weatherTimeoutMs: 6000
    readonly property int announcementsTimeoutMs: 8000
    readonly property int retryDelayMs: 2000
    readonly property int refreshCooldownMs: 10000
    // Plafonds mémoire par endpoint (F-07), en octets.
    readonly property int htmlMaxBytes: 2 * 1024 * 1024
    readonly property int searchMaxBytes: 256 * 1024
    readonly property int weatherMaxBytes: 256 * 1024
    // API/fallback n'ont PAS de handler onTimeout : l'expiration du timer
    // aborte le XHR (raison "timeout") et c'est la branche erreur unique qui
    // traite err.kind === "timeout" → un seul fallback, un seul retry (F-02).
    TimeoutTimer {
        id: apiTimeoutTimer
        intervalMs: fetcher.apiTimeoutMs
    }
    TimeoutTimer {
        id: htmlFallbackTimeoutTimer
        intervalMs: fetcher.htmlFallbackTimeoutMs
    }
    TimeoutTimer {
        id: weatherTimeoutTimer
        intervalMs: fetcher.weatherTimeoutMs
        onTimeout: function(fetchId) {
            if (!state || fetchId !== fetcher.weatherFetchId) return
            state.statusText = i18n("Météo : timeout réseau")
        }
    }
    TimeoutTimer {
        id: announcementsTimeoutTimer
        intervalMs: fetcher.announcementsTimeoutMs
        onTimeout: function(fetchId) {
            if (!state || fetchId !== fetcher.announcementsFetchId) return
            fetcher.announcementsRequestInFlight = false
        }
    }
    Timer {
        id: retryTimer
        interval: fetcher.retryDelayMs
        running: false
        repeat: false
        onTriggered: fetcher.fetchNextPrayer()
    }

    // === Public API ===
    function isRefreshOnCooldown() {
        return Date.now() - lastRefreshClickMs < refreshCooldownMs
    }
    function markRefreshClick() {
        lastRefreshClickMs = Date.now()
    }
    function clearAnnouncementsCache() {
        if (state && state.pCache) {
            // F-04 : l'identité (slug + version) voyage avec le payload —
            // purge des 4 clés, pas seulement data + ts.
            state.pCache.clear(["cachedAnnouncements", "cachedAnnouncementsTs",
                                "cachedAnnouncementsSlug", "cachedAnnouncementsVersion"])
        }
        announcementsLastFetchTsSec = 0
        announcementsLastFetchSlug = ""
        announcementsRequestInFlight = false
    }

    function abortTimerRequest(timeoutTimer) {
        // cancel() = désarme ET avorte le XHR en vol (F-01) ; stop() (succès)
        // ne fait que désarmer.
        timeoutTimer.cancel()
    }

    function abortPrayerRequests() {
        abortTimerRequest(apiTimeoutTimer)
        abortTimerRequest(htmlFallbackTimeoutTimer)
        activeXhr = null
    }

    function abortWeatherRequest() {
        abortTimerRequest(weatherTimeoutTimer)
        weatherXhr = null
    }

    function abortAnnouncementsRequest() {
        abortTimerRequest(announcementsTimeoutTimer)
        announcementsXhr = null
        announcementsRequestInFlight = false
    }

    function abortActiveRequests() {
        activeFetchId += 1
        weatherFetchId += 1
        announcementsFetchId += 1
        retryTimer.stop()
        abortPrayerRequests()
        abortWeatherRequest()
        abortAnnouncementsRequest()
    }

    // === Fetch: next prayer (primary API) ===
    function fetchNextPrayer() {
        if (!state) return
        const rawUrl = (state.settings.targetUrl || "").trim()
        if (!rawUrl) {
            // Pas de mosquée configurée : message orienté action, pas technique.
            abortActiveRequests()
            state.isLoading = false
            state.statusText = i18n("Choisis une mosquée pour commencer")
            state.rawConfTimes = []
            state.rawConfShuruq = ""
            state.dailyPrayerTimes = []
            state.nextPrayerName = ""
            state.nextPrayerTime = ""
            state.countdownText = ""
            return
        }
        if (!state.hasValidTargetUrl()) {
            abortActiveRequests()
            state.isLoading = false
            state.statusText = i18n("URL invalide (https://mawaqit.net/<lang>/<mosquee>)")
            state.rawConfTimes = []
            state.rawConfShuruq = ""
            state.dailyPrayerTimes = []
            state.nextPrayerName = ""
            state.nextPrayerTime = ""
            state.countdownText = ""
            return
        }
        const fetchId = ++activeFetchId
        retryTimer.stop()
        abortPrayerRequests()
        const slug = state.currentSlug()
        if (!slug) {
            abortPrayerRequests()
            state.statusText = i18n("URL invalide: slug introuvable")
            state.isLoading = false
            return
        }
        fetchAnnouncements()
        state.isLoading = true
        state.statusText = i18n("Chargement…")
        retryHelper.reset()

        const url = Logic.buildSearchApiUrl(slug)
        const handle = Net.httpGetAsync(url,
            function(result) {
                handleApiResponse(fetchId, result.responseText, slug)
            },
            function(err) {
                if (state._destroyed) return
                if (fetchId !== activeFetchId) return
                apiTimeoutTimer.stop()
                // Settlement unique (F-02) : le timeout du garde arrive ici,
                // pas via le signal onTimeout (handler supprimé).
                if (err && err.kind === "aborted") return // abandon : caller informé
                if (err && err.kind === "timeout") {
                    handleApiFetchFailure(fetchId, i18n("Timeout réseau API"))
                    return
                }
                if (err && !Logic.isRetryableHttpStatus(err.httpStatus)) {
                    handleNonRetryableFailure(fetchId, err.httpStatus)
                    return
                }
                handleApiFetchFailure(fetchId, i18n("Erreur réseau API"))
            },
            { maxResponseBytes: fetcher.searchMaxBytes }
        )
        activeXhr = handle.xhr
        apiTimeoutTimer.start(fetchId, handle.abort)
    }

    // 4xx permanent (hors 408/429) : la ressource est absente/interdite,
    // refaire un fetch ou un fallback HTML ne changera rien. Coupe le
    // fallback HTML ET le budget de retry, affiche le motif.
    function handleNonRetryableFailure(fetchId, status) {
        if (!state) return
        if (fetchId !== activeFetchId) return
        apiTimeoutTimer.stop()
        htmlFallbackTimeoutTimer.stop()
        retryTimer.stop()
        retryHelper.reset()
        state.isLoading = false
        state.statusText = i18n("Mosquée introuvable ou accès refusé (HTTP %1)", status)
    }

    // Settlement succès API (F-09) : validation stricte du DTO AVANT toute
    // application. Payload invalide → chemin d'échec (fallback/retry),
    // pas de cache, jamais "À jour", dernier cache sain conservé.
    function handleApiResponse(fetchId, responseText, slug) {
        if (!state || state._destroyed) return
        if (fetchId !== activeFetchId) return
        apiTimeoutTimer.stop()
        const raw = Logic.extractConfFromSearchResponse(responseText, slug)
        // extract valide déjà ; re-normaliser est neutre et garantit
        // qu'aucun DTO non validé n'atteint applyConfData.
        const conf = raw ? Logic.normalizeConfPayload(raw, slug) : null
        if (conf) {
            state.isLoading = false
            state.applyConfData(conf)
            persistPrayerCache(conf, slug)
            state.statusText = i18n("À jour")
        } else {
            handleApiFetchFailure(fetchId, i18n("Erreur de format API"))
        }
    }

    function handleApiFetchFailure(fetchId, reason) {
        if (!state) return
        if (state.settings.enableHtmlFallback) {
            fetchFromHtmlFallback(fetchId, reason)
            return
        }
        apiTimeoutTimer.stop()
        htmlFallbackTimeoutTimer.stop()
        state.isLoading = false
        state.statusText = reason
        scheduleRetry()
    }

    function handleFinalFetchFailure(reason) {
        if (!state) return
        apiTimeoutTimer.stop()
        htmlFallbackTimeoutTimer.stop()
        state.isLoading = false
        state.statusText = reason
        scheduleRetry()
    }

    // Settlement succès fallback HTML (F-09) : extractConfData NE valide pas
    // (le HTML publie d'autres formes) — la validation stricte a lieu ici,
    // avant toute application. La garde slug d'origine (!slug || slug cible)
    // vit désormais dans normalizeConfPayload (divergence → null).
    // Payload invalide : pas de cache, jamais "À jour", dernier cache sain
    // conservé, on schedule un retry comme avant.
    function handleFallbackResponse(fetchId, responseText) {
        if (!state || state._destroyed) return
        if (fetchId !== activeFetchId) return
        htmlFallbackTimeoutTimer.stop()
        state.isLoading = false
        const raw = Logic.extractConfData(responseText)
        const conf = raw ? Logic.normalizeConfPayload(raw, state.currentSlug()) : null
        if (conf) {
            state.applyConfData(conf)
            persistPrayerCache(conf, state.currentSlug())
            state.statusText = i18n("À jour")
            return
        }
        state.statusText = i18n("Erreur de format (fallback)")
        scheduleRetry()
    }

    function fetchFromHtmlFallback(fetchId, reason) {
        if (!state) return
        if (state._dbg) state._dbg("API failed, using HTML fallback: " + reason)
        const fallbackUrl = state.currentUrl()
        const handle = Net.httpGetAsync(fallbackUrl,
            function(result) {
                handleFallbackResponse(fetchId, result.responseText)
            },
            function(err) {
                if (state._destroyed) return
                if (fetchId !== activeFetchId) return
                htmlFallbackTimeoutTimer.stop()
                // Timeout du garde fallback : settlement unique via la
                // branche erreur (F-02), plus de handler onTimeout.
                if (err && err.kind === "aborted") return // abandon : caller informé
                if (err && err.kind === "timeout") {
                    handleFinalFetchFailure(i18n("Timeout réseau fallback"))
                    return
                }
                if (err && !Logic.isRetryableHttpStatus(err.httpStatus)) {
                    handleNonRetryableFailure(fetchId, err.httpStatus)
                    return
                }
                state.isLoading = false
                state.statusText = i18n("Erreur réseau (fallback)")
                scheduleRetry()
            },
            { maxResponseBytes: fetcher.htmlMaxBytes }
        )
        htmlFallbackTimeoutTimer.start(fetchId, handle.abort)
    }

    function scheduleRetry() {
        if (!state) return
        retryHelper.schedule()
    }

    function persistPrayerCache(conf, slug) {
        if (!state || !state.pCache) return
        const capped = Logic.capConfDataForCache(conf)
        if (capped === null) {
            // Pathological payload (trop gros, non-sérialisable, ou input
            // invalide) — drop silencieusement, ne rien écrire pour ne pas
            // écraser un cache valide avec une string vide.
            if (state._dbg) state._dbg("Prayer cache rejected (invalid or too large)")
            return
        }
        state.pCache.setProperty("cachedConfData", capped)
        state.pCache.setProperty("cachedConfDataTs", Math.floor(Date.now() / 1000))
        state.pCache.setProperty("cachedConfDataVersion", state.cacheSchemaVersion)
        state.pCache.setProperty("cachedConfSlug", slug || (conf.slug || ""))
    }

    // === Fetch: announcements ===
    function fetchAnnouncements() {
        if (!state) return
        const url = state.mobilePageUrl()
        if (!url) return
        const slug = state.currentSlug()
        if (!slug) return
        const nowSec = Math.floor(Date.now() / 1000)
        const ageMs = Math.max(0, (nowSec - announcementsLastFetchTsSec) * 1000)
        const sameMosque = announcementsLastFetchSlug === slug
        if (announcementsRequestInFlight || (sameMosque && ageMs < announcementsFetchTtlMs)) return

        announcementsRequestInFlight = true
        const fetchId = ++announcementsFetchId
        const handle = Net.httpGetAsync(url,
            function(result) {
                if (state._destroyed) return
                if (fetchId !== announcementsFetchId) return
                announcementsTimeoutTimer.stop()
                announcementsRequestInFlight = false
                announcementsLastFetchTsSec = Math.floor(Date.now() / 1000)
                announcementsLastFetchSlug = slug
                const items = Logic.extractAnnouncementsFromHtml(result.responseText)
                state.updateAnnouncements(items)
            },
            function(err) {
                if (state._destroyed) return
                if (fetchId !== announcementsFetchId) return
                announcementsTimeoutTimer.stop()
                announcementsRequestInFlight = false
            },
            { maxResponseBytes: fetcher.htmlMaxBytes }
        )
        announcementsXhr = handle.xhr
        announcementsTimeoutTimer.start(fetchId, handle.abort)
    }

    // === Fetch: weather ===
    function fetchWeather(mosqueUuid) {
        if (!state) return
        const fetchId = ++weatherFetchId
        const uuid = (mosqueUuid || "").trim()
        if (state.settings && !state.settings.enableWeather) {
            abortWeatherRequest()
            state.clearWeatherState()
            return
        }
        // Try cache first (keyed by UUID)
        if (state.pCache) {
            const cached = Logic.tryReadWeatherCache(state.settings, uuid,
                state.weatherCacheSchemaVersion, state.weatherCacheTtlMs)
            if (cached && cached.fresh && cached.data) {
                applyWeatherPayload(cached.data)
                return
            }
        }
        if (!uuid) {
            // No UUID (city-only fallback path or stripped) → clear UI
            state.clearWeatherState()
            return
        }
        const url = Logic.buildWeatherApiUrl(uuid)
        const handle = Net.httpGetAsync(url,
            function(result) {
                if (state._destroyed) return
                if (fetchId !== weatherFetchId) return
                weatherTimeoutTimer.stop()
                try {
                    const data = JSON.parse(result.responseText)
                    const current = Logic.parseMawaqitWeather(data)
                    if (current) {
                        applyWeatherPayload(current)
                        const sanitized = Logic.sanitizeWeatherForCache(current)
                        if (sanitized && state.pCache) {
                            state.pCache.setProperty("cachedWeatherData", JSON.stringify(sanitized))
                            state.pCache.setProperty("cachedWeatherDataTs", Math.floor(Date.now() / 1000))
                            state.pCache.setProperty("cachedWeatherDataVersion", state.weatherCacheSchemaVersion)
                            // Canonical key. Legacy cachedWeatherCity kept in
                            // sync for one release so existing readers still
                            // see a non-empty key after migration.
                            state.pCache.setProperty("cachedWeatherUuid", uuid)
                            state.pCache.setProperty("cachedWeatherCity", uuid)
                            // Startup recovery key (used by Component.onCompleted
                            // to fetch weather when API/HTML both fail). F-03 :
                            // persisté AVEC son slug — la restauration refuse
                            // un UUID dont le slug ne serait pas la cible.
                            state.pCache.setProperty("cachedMosqueUuid", uuid)
                            state.pCache.setProperty("cachedMosqueSlug", state.currentSlug())
                        }
                    }
                } catch (e) {
                    if (state._dbg) state._dbg("Weather parse error: " + e)
                }
            },
            function(err) {
                if (state._destroyed) return
                if (fetchId !== weatherFetchId) return
                weatherTimeoutTimer.stop()
            },
            { maxResponseBytes: fetcher.weatherMaxBytes }
        )
        weatherXhr = handle.xhr
        weatherTimeoutTimer.start(fetchId, handle.abort)
    }

    function applyWeatherPayload(current) {
        if (!current || !state) return
        state.temperature = (current.temp_C || "") + "°C"
        const desc = (((current.weatherDesc || [])[0]) || {}).value || ""
        // Prefer explicit mawaqit icon when present, fall back to desc matcher
        state.weatherIconName = current.icon
            ? Logic.mapMawaqitWeatherIcon(current.icon)
            : Logic.mapWeatherDescToIcon(desc)
        state.weatherFeeling = desc
    }
}
