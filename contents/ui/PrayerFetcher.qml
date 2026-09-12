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

    // Transport injectable (F-13 testabilité, même pattern que
    // MosqueSearchPane) — défaut Net.httpGetAsync, faux XHR en tests.
    property var httpGet: Net.httpGetAsync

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

    // Arrêt du retry différé (F-21 : stopLifecycle centralisé).
    function stopRetryTimer() {
        retryTimer.stop()
    }

    // F-18 : nettoyage ciblé — ne vide la propriété QUE si elle pointe
    // encore le handle du terminal courant (réponse obsolète inoffensive).
    // Sans handle (appel direct tests), vide si le fetchId correspond —
    // le caller a déjà vérifié l'anti-race.
    function clearActiveXhrIfCurrent(handle) {
        if (!handle || !handle.xhr) {
            activeXhr = null
            return
        }
        if (activeXhr === handle.xhr) activeXhr = null
    }
    function clearAnnouncementsXhrIfCurrent(handle) {
        if (!handle || !handle.xhr) {
            announcementsXhr = null
            return
        }
        if (announcementsXhr === handle.xhr) announcementsXhr = null
    }
    function clearWeatherXhrIfCurrent(handle) {
        if (!handle || !handle.xhr) {
            weatherXhr = null
            return
        }
        if (weatherXhr === handle.xhr) weatherXhr = null
    }

    // === Fetch: next prayer (primary API) ===
    // F-13 : les annonces ne partent plus AVANT la réponse API — elles sont
    // déclenchées APRÈS le terminal conf (succès API/fallback). Zéro HTML
    // au démarrage du fetch, un seul document HTML par refresh (réutilisé
    // quand fallback et annonces partagent la même URL).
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
            // F-21 : cible vide → lifecycle inactif, jamais de timers.
            if (state.stopLifecycle) state.stopLifecycle()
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
            if (state.stopLifecycle) state.stopLifecycle()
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
            if (state.stopLifecycle) state.stopLifecycle()
            return
        }
        state.isLoading = true
        state.statusText = i18n("Chargement…")
        retryHelper.reset()

        const url = Logic.buildSearchApiUrl(slug)
        const handle = httpGet(url,
            function(result) {
                const text = result ? result.responseText : ""
                result = null
                handleApiResponse(fetchId, text, slug, handle)
            },
            function(err) {
                if (state._destroyed) return
                if (fetchId !== activeFetchId) return
                apiTimeoutTimer.stop()
                // F-18 : le terminal erreur libère la réf ssi elle est la courante.
                clearActiveXhrIfCurrent(handle)
                err = err || null
                const kind = err ? err.kind : ""
                const httpStatus = err ? err.httpStatus : 0
                err = null
                // Settlement unique (F-02) : le timeout du garde arrive ici,
                // pas via le signal onTimeout (handler supprimé).
                if (kind === "aborted") return // abandon : caller informé
                if (kind === "timeout") {
                    handleApiFetchFailure(fetchId, i18n("Timeout réseau API"))
                    return
                }
                if (!Logic.isRetryableHttpStatus(httpStatus)) {
                    handleNonRetryableFailure(fetchId, httpStatus)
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
    // F-13 : succès conf → annonces APRÈS (jamais avant) + lifecycle.
    // F-18 : vide activeXhr ssi handle courant, puis vide les locals.
    function handleApiResponse(fetchId, responseText, slug, handle) {
        if (!state || state._destroyed) return
        if (fetchId !== activeFetchId) return
        apiTimeoutTimer.stop()
        clearActiveXhrIfCurrent(handle)
        const raw = Logic.extractConfFromSearchResponse(responseText, slug)
        responseText = null
        // extract valide déjà ; re-normaliser est neutre et garantit
        // qu'aucun DTO non validé n'atteint applyConfData.
        const conf = raw ? Logic.normalizeConfPayload(raw, slug) : null
        // F-18 : ne plus conserver la forme brute après parsing.
        // (raw est const — on laisse le GC via fin de scope ; responseText
        // déjà vidé ci-dessus.)
        if (conf) {
            state.isLoading = false
            state.applyConfData(conf)
            persistPrayerCache(conf, slug)
            state.statusText = i18n("À jour")
            if (state.startLifecycle) state.startLifecycle()
            fetchAnnouncements()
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
    // F-13 : HTML unique — si le fallback a déjà fetché la page des annonces
    // (même URL que mobilePageUrl), réutiliser SON responseText pour les
    // annonces au lieu de re-fetch ; sinon enchaîner séquentiellement
    // fallback → annonces (jamais en parallèle).
    // F-18 : vide activeXhr ssi handle courant, puis vide les locals.
    function handleFallbackResponse(fetchId, responseText, fallbackUrl, handle) {
        if (!state || state._destroyed) return
        if (fetchId !== activeFetchId) return
        htmlFallbackTimeoutTimer.stop()
        clearActiveXhrIfCurrent(handle)
        state.isLoading = false
        const raw = Logic.extractConfData(responseText)
        const conf = raw ? Logic.normalizeConfPayload(raw, state.currentSlug()) : null
        if (conf) {
            state.applyConfData(conf)
            persistPrayerCache(conf, state.currentSlug())
            state.statusText = i18n("À jour")
            if (state.startLifecycle) state.startLifecycle()
            // F-13 : réutilisation du document déjà téléchargé quand les URLs
            // coïncident (cible mobile) — sinon fetch séquentiel.
            const annUrl = state.mobilePageUrl()
            const fbUrl = fallbackUrl || state.currentUrl()
            if (fbUrl && annUrl && fbUrl === annUrl) {
                const slug = state.currentSlug()
                announcementsLastFetchTsSec = Math.floor(Date.now() / 1000)
                announcementsLastFetchSlug = slug
                announcementsRequestInFlight = false
                const items = Logic.extractAnnouncementsFromHtml(responseText)
                responseText = null
                state.updateAnnouncements(items)
            } else {
                responseText = null
                fetchAnnouncements()
            }
            return
        }
        responseText = null
        state.statusText = i18n("Erreur de format (fallback)")
        scheduleRetry()
    }

    function fetchFromHtmlFallback(fetchId, reason) {
        if (!state) return
        if (state._dbg) state._dbg("API failed, using HTML fallback: " + reason)
        const fallbackUrl = state.currentUrl()
        const handle = httpGet(fallbackUrl,
            function(result) {
                const text = result ? result.responseText : ""
                result = null
                handleFallbackResponse(fetchId, text, fallbackUrl, handle)
            },
            function(err) {
                if (state._destroyed) return
                if (fetchId !== activeFetchId) return
                htmlFallbackTimeoutTimer.stop()
                clearActiveXhrIfCurrent(handle)
                // Timeout du garde fallback : settlement unique via la
                // branche erreur (F-02), plus de handler onTimeout.
                err = err || null
                const kind = err ? err.kind : ""
                const httpStatus = err ? err.httpStatus : 0
                err = null
                if (kind === "aborted") return // abandon : caller informé
                if (kind === "timeout") {
                    handleFinalFetchFailure(i18n("Timeout réseau fallback"))
                    return
                }
                if (!Logic.isRetryableHttpStatus(httpStatus)) {
                    handleNonRetryableFailure(fetchId, httpStatus)
                    return
                }
                state.isLoading = false
                state.statusText = i18n("Erreur réseau (fallback)")
                scheduleRetry()
            },
            { maxResponseBytes: fetcher.htmlMaxBytes }
        )
        // Le fallback est la requête prière courante (F-18 : traçée).
        activeXhr = handle.xhr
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
        const handle = httpGet(url,
            function(result) {
                if (state._destroyed) return
                if (fetchId !== announcementsFetchId) return
                announcementsTimeoutTimer.stop()
                // F-18 : vide ssi handle courant, puis vide le local.
                clearAnnouncementsXhrIfCurrent(handle)
                announcementsRequestInFlight = false
                announcementsLastFetchTsSec = Math.floor(Date.now() / 1000)
                announcementsLastFetchSlug = slug
                const text = result ? result.responseText : ""
                result = null
                const items = Logic.extractAnnouncementsFromHtml(text)
                state.updateAnnouncements(items)
            },
            function(err) {
                if (state._destroyed) return
                if (fetchId !== announcementsFetchId) return
                announcementsTimeoutTimer.stop()
                clearAnnouncementsXhrIfCurrent(handle)
                announcementsRequestInFlight = false
                err = null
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
        const handle = httpGet(url,
            function(result) {
                if (state._destroyed) return
                if (fetchId !== weatherFetchId) return
                weatherTimeoutTimer.stop()
                clearWeatherXhrIfCurrent(handle)
                try {
                    const text = result ? result.responseText : ""
                    result = null
                    const data = JSON.parse(text)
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
                clearWeatherXhrIfCurrent(handle)
                err = null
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
