// PrayerFetcher.qml — XHR + fetch funcs, owner of PrayerFetcher's
// networking + retry logic. Requires `backend` property pointing to the
// MawaqitBackend instance.

import QtQuick
// F-24 : import conservé — qmllint le signale inutilisé (aucun type Plasmoid
// référencé), mais le plugin initialise i18n pour cette unité de
// compilation (les handlers ci-dessous appellent i18n ; sans lui le smoke
// QML échoue avec "i18n is not defined").
import org.kde.plasma.plasmoid // qmllint disable unused-imports
import "logic.js" as Logic
import "../code/net.js" as Net

Item {
    id: fetcher

    // Reference to backend (état global : statut, cache, horaires)
    property var backend: null

    // Transport injectable (F-13 testabilité, même pattern que
    // MosqueSearchPane) — défaut Net.httpGetAsync, faux XHR en tests.
    // Le seam est lu sur le BACKEND (`backend.httpTransport`) et non posé sur
    // cette propriété après coup : Component.onCompleted du backend fetch déjà
    // avant que l'appelant puisse injecter, donc seule une valeur fournie à la
    // création peut rendre un backend de test hermétique. Sans seam, on retombe
    // sur net.js — le comportement de production reste inchangé.
    property var httpGet: backend && backend.httpTransport
        ? backend.httpTransport
        : Net.httpGetAsync

    // N-6 : l'en-tête `Accept` est désormais choisi PAR APPEL. Avant, net.js
    // appliquait `Accept: application/json` inconditionnellement, y compris
    // aux deux fetches HTML (fallback + annonces) : un 406 de négociation de
    // contenu tombait alors dans handleNonRetryableFailure (4xx non 408/429),
    // ce qui coupait le fallback ET le budget de retry pour une erreur
    // entièrement évitable. Un objet par appel évite toute mutation croisée.
    // (Noms en camelCase : QML refuse une propriété majuscule.)
    readonly property var jsonHeaders: ({ "Accept": "application/json" })
    readonly property var htmlHeaders: ({ "Accept": "text/html,application/xhtml+xml" })
    // NET-01 : allowlist transport obligatoire (net.js fail-closed sans
    // elle) — tous les endpoints prière/annonces/météo sont sur ces hôtes.
    readonly property var mawaqitHosts: (["mawaqit.net", "www.mawaqit.net"])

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

    // I-1 : le cooldown de refresh est exposé en PROPRIÉTÉ réactive, plus en
    // lecture de Date.now() dans une fonction : un binding QML (`enabled:`)
    // ne se réévalue jamais tout seul quand un simple horodatage expire →
    // bouton refresh resté désactivé après le clic. Le one-shot ci-dessous
    // réveille `refreshReady` à l'expiration ; `refreshCooldownMs` est
    // réglable pour les tests (même esprit que les TimeoutTimer).
    property int refreshCooldownMs: 10000
    property bool refreshReady: true
    Timer {
        id: refreshCooldownTimer
        interval: fetcher.refreshCooldownMs
        repeat: false
        onTriggered: fetcher.refreshReady = true
    }

    // B3 : le retry NE doit PAS remettre à zéro son propre budget. Avant,
    // `fetchNextPrayer()` appelait `prayerRetry.reset()` inconditionnellement
    // et retryTimer déclenchait `fetchNextPrayer()` → chaque cycle
    // `attempt` repartait de 0, `maxRetries` (3) était inatteignable,
    // `onRetryExhausted` ne partait jamais, et le widget relançait la même
    // requête toutes les 2 s indéfiniment en restant sur "Chargement…".
    // Le reset appartient à l'action utilisateur (markRefreshClick) et aux
    // terminaux succès — jamais au retry lui-même.
    property bool _retryDriven: false
    // Seam de test (même esprit que refreshCooldownMs) : le backoff réel
    // (2^attempt × base, premier délai 2 s) est trop lent pour piloter trois
    // cycles dans la suite QML — les tests le réduisent sans changer le motif.
    property int retryBaseDelayMs: 1000

    function runRetryAttempt() {
        if (fetcher._retryDriven) return
        fetcher._retryDriven = true
        try { fetcher.fetchNextPrayer() } finally { fetcher._retryDriven = false }
    }

    // Reusable retry helper
    // F-24 : défaut robuste si le backend ne fournit pas maxRetryCount
    // (faux backend des tests) — sinon "Unable to assign [undefined] to int".
    RetryHelper {
        id: prayerRetry
        maxRetries: backend && backend.maxRetryCount !== undefined ? backend.maxRetryCount : 3
        maxDelayMs: 30000
        baseDelayMs: fetcher.retryBaseDelayMs
        onRetryScheduled: function(delayMs) {
            retryTimer.interval = delayMs
            retryTimer.start()
            if (backend) backend.statusText = i18n("Nouvel essai dans %1s", Math.round(delayMs / 1000))
        }
        onRetryExhausted: {
            if (backend && backend.hasUsablePrayerData()) {
                backend.statusText = i18n("Hors ligne: affichage des dernières données")
            } else if (backend) {
                backend.statusText = i18n("Hors ligne: aucune donnée disponible")
            }
        }
    }

    // LOG-17 : retry BORNÉ pour la météo et les annonces — leurs échecs
    // étaient silencieux et définitifs jusqu'au prochain cycle. Même
    // motif anti-reset que la prière (_retryDriven) : un retry ne remet
    // pas son propre budget à zéro.
    property string weatherLastUuid: ""
    property bool _weatherRetryDriven: false
    property bool _announcementsRetryDriven: false

    function runWeatherRetry() {
        if (fetcher._weatherRetryDriven) return
        fetcher._weatherRetryDriven = true
        try { fetcher.fetchWeather(fetcher.weatherLastUuid) }
        finally { fetcher._weatherRetryDriven = false }
    }
    function runAnnouncementsRetry() {
        if (fetcher._announcementsRetryDriven) return
        fetcher._announcementsRetryDriven = true
        try { fetcher.fetchAnnouncements() }
        finally { fetcher._announcementsRetryDriven = false }
    }

    RetryHelper {
        id: weatherRetry
        maxRetries: 2
        maxDelayMs: 30000
        baseDelayMs: fetcher.retryBaseDelayMs
        onRetryScheduled: function(delayMs) {
            weatherRetryTimer.interval = delayMs
            weatherRetryTimer.start()
        }
    }
    Timer {
        id: weatherRetryTimer
        repeat: false
        onTriggered: fetcher.runWeatherRetry()
    }
    RetryHelper {
        id: announcementsRetry
        maxRetries: 2
        maxDelayMs: 30000
        baseDelayMs: fetcher.retryBaseDelayMs
        onRetryScheduled: function(delayMs) {
            announcementsRetryTimer.interval = delayMs
            announcementsRetryTimer.start()
        }
    }
    Timer {
        id: announcementsRetryTimer
        repeat: false
        onTriggered: fetcher.runAnnouncementsRetry()
    }

    // === Centralised timeout guards (one wrapper, 4 instances) ===
    readonly property int apiTimeoutMs: 8000
    readonly property int htmlFallbackTimeoutMs: 8000
    readonly property int weatherTimeoutMs: 6000
    readonly property int announcementsTimeoutMs: 8000
    readonly property int retryDelayMs: 2000
    // Seam de test (même pattern que MosqueSearchPane.retryHelper) : vérifier
    // qu'aucun retry n'est planifié après une erreur permanente (I-5).
    readonly property alias retryHelper: prayerRetry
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
            if (!backend || fetchId !== fetcher.weatherFetchId) return
            backend.statusText = i18n("Météo : timeout réseau")
        }
    }
    TimeoutTimer {
        id: announcementsTimeoutTimer
        intervalMs: fetcher.announcementsTimeoutMs
        onTimeout: function(fetchId) {
            if (!backend || fetchId !== fetcher.announcementsFetchId) return
            fetcher.announcementsRequestInFlight = false
        }
    }
    Timer {
        id: retryTimer
        interval: fetcher.retryDelayMs
        running: false
        repeat: false
        // B3 (réel) : le retry PASSE par runRetryAttempt() — sinon
        // fetchNextPrayer() voit _retryDriven=false et remet attempt à 0 à
        // chaque cycle (boucle 2 s infinie, « Hors ligne » jamais affiché).
        onTriggered: fetcher.runRetryAttempt()
    }

    // === Public API ===
    // I-1 : source de vérité unique = `refreshReady` (prop rielle réactive,
    // réveillée par refreshCooldownTimer). La fonction ne lit plus Date.now()
    // — c'est elle qui rendait le binding `enabled` de HeaderBar aveugle.
    function isRefreshOnCooldown() {
        return !fetcher.refreshReady
    }
    function markRefreshClick() {
        fetcher.refreshReady = false
        refreshCooldownTimer.restart()
        // B3 : un refresh manuel repart avec un budget de retry neuf.
        prayerRetry.reset()
    }

    // I-4 : reset d'affichage prière partagé (cible vide / URL invalide /
    // slug introuvable) — les deux blocs auparants étaient dupliqués.
    function resetPrayerDisplayState() {
        backend.rawConfTimes = []
        backend.rawConfShuruq = ""
        backend.dailyPrayerTimes = []
        // B2 : vider `dailyPrayerTimes` sans invalider le mémo de recomposition
        // laissait une clé byte-identique au payload précédent. Au fetch
        // suivant, `_recomposeTimes` court-circuitait sur son `return` : statut
        // « À jour », grille vide, timers inactifs, aucune issue sans
        // rechargement du plasmoid.
        if (backend.invalidateRecomposeCache) backend.invalidateRecomposeCache()
        backend.nextPrayerName = ""
        backend.nextPrayerTime = ""
        backend.nextPrayerDate = null
        backend.nextPrayerIndex = -1
        backend.countdownText = ""
        // LOG-08 : identité affichée + highlight ne survivent pas au reset.
        backend.mosqueName = ""
        backend.dailyPrayerJumua = ""
        backend.dailyPrayerJumua2 = ""
        backend.mosqueUuid = ""
        backend.prayerHighlightActive = false
        backend.highlightedPrayerName = ""
        backend.highlightedPrayerTime = ""
        backend._jumuaActive = false
    }
    function clearAnnouncementsCache() {
        if (backend && backend.pCache) {
            // F-04 : l'identité (slug + version) voyage avec le payload —
            // purge des 4 clés, pas seulement data + ts.
            backend.pCache.clear(["cachedAnnouncements", "cachedAnnouncementsTs",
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
        const wasLoading = !!backend && backend.isLoading === true
        activeFetchId += 1
        weatherFetchId += 1
        announcementsFetchId += 1
        retryTimer.stop()
        weatherRetryTimer.stop()
        weatherRetry.reset()
        announcementsRetryTimer.stop()
        announcementsRetry.reset()
        abortPrayerRequests()
        abortWeatherRequest()
        abortAnnouncementsRequest()
        // F-29bis : les callbacks invalidés par le bump des fetchId sortent
        // avant de revenir sur l'état. Il faut donc solder ici le spinner,
        // sinon un stopLifecycle en plein fetch laisse définitivement
        // « Chargement… » et une barre indéterminée à l'affichage suivant.
        if (backend) {
            backend.isLoading = false
            if (wasLoading && backend.statusText === i18n("Chargement…")) // qmllint disable unqualified
                backend.statusText = ""
        }
    }

    // Arrêt du retry différé (F-21 : stopLifecycle centralisé).
    function stopRetryTimer() {
        retryTimer.stop()
        weatherRetryTimer.stop()
        announcementsRetryTimer.stop()
        // Le cooldown de refresh est lui aussi transitoire : le laisser armé
        // fait qu'un widget masqué puis ré-affiché peut refuser un refresh
        // alors que le délai est écoulé depuis longtemps.
        refreshCooldownTimer.stop()
        fetcher.refreshReady = true
    }

    // F-18 : nettoyage ciblé — ne vide la propriété QUE si elle pointe
    // encore le handle du terminal courant (réponse obsolète inoffensive).
    // net.js expose désormais { abort, id } et plus `xhr` : c'est l'identité
    // de l'objet handle qui sert de jeton, ce qui évite de garder le XHR
    // (et son responseText) vivant via une propriété QML de longue durée.
    // Sans handle : ne touche à rien. L'ancien code faisait `activeXhr = null`
    // inconditionnellement, ce qui dégradait silencieusement la garantie
    // F-18 exactement dans le cas que la fonction existe pour empêcher.
    function clearActiveXhrIfCurrent(handle) {
        if (!handle) return
        if (activeXhr === handle) activeXhr = null
    }
    function clearAnnouncementsXhrIfCurrent(handle) {
        if (!handle) return
        if (announcementsXhr === handle) announcementsXhr = null
    }
    function clearWeatherXhrIfCurrent(handle) {
        if (!handle) return
        if (weatherXhr === handle) weatherXhr = null
    }

    // === Fetch: next prayer (primary API) ===
    // F-13 : les annonces ne partent plus AVANT la réponse API — elles sont
    // déclenchées APRÈS le terminal conf (succès API/fallback). Zéro HTML
    // au démarrage du fetch, un seul document HTML par refresh (réutilisé
    // quand fallback et annonces partagent la même URL).
    function fetchNextPrayer() {
        if (!backend) return
        const rawUrl = (backend.settings.targetUrl || "").trim()
        if (!rawUrl) {
            // Pas de mosquée configurée : message orienté action, pas technique.
            abortActiveRequests()
            backend.isLoading = false
            backend.statusText = i18n("Choisis une mosquée pour commencer")
            resetPrayerDisplayState()
            // F-21 : cible vide → lifecycle inactif, jamais de timers.
            if (backend.stopLifecycle) backend.stopLifecycle()
            return
        }
        if (!backend.hasValidTargetUrl()) {
            abortActiveRequests()
            backend.isLoading = false
            backend.statusText = i18n("URL invalide (https://mawaqit.net/<lang>/<mosquee>)")
            resetPrayerDisplayState()
            if (backend.stopLifecycle) backend.stopLifecycle()
            return
        }
        const fetchId = ++activeFetchId
        retryTimer.stop()
        abortPrayerRequests()
        const slug = backend.currentSlug()
        if (!slug) {
            abortPrayerRequests()
            backend.statusText = i18n("URL invalide: slug introuvable")
            backend.isLoading = false
            resetPrayerDisplayState()
            if (backend.stopLifecycle) backend.stopLifecycle()
            return
        }
        backend.isLoading = true
        backend.statusText = i18n("Chargement…")
        // B3 : ne réarme le budget que si l'appel n'est PAS piloté par le
        // retry — sinon `attempt` ne peut jamais atteindre maxRetries.
        if (!fetcher._retryDriven) prayerRetry.reset()

        const url = Logic.buildSearchApiUrl(slug)
        // I-1 : le transport peut régler la requête de façon SYNCHRONE (URL
        // non https, open/send qui lèvent) — un `const handle` capturé par
        // un callback serait alors encore en TDZ (ReferenceError qui
        // interrompt la gestion d'erreur à sa première ligne). Les callbacks
        // passent donc par `ref`, renseigné juste après le retour.
        const ref = {}
        const handle = httpGet(url,
            function(result) {
                const text = result ? result.responseText : ""
                result = null
                handleApiResponse(fetchId, text, slug, ref.handle)
            },
            function(err) {
                if (backend._destroyed) return
                if (fetchId !== activeFetchId) return
                apiTimeoutTimer.stop()
                // F-18 : le terminal erreur libère la réf ssi elle est la courante.
                clearActiveXhrIfCurrent(ref.handle)
                err = err || null
                const kind = err ? err.kind : ""
                const httpStatus = err ? err.httpStatus : 0
                const retryAfterMs = err ? err.retryAfterMs : undefined
                err = null
                // Settlement unique (F-02) : le timeout du garde arrive ici,
                // pas via le signal onTimeout (handler supprimé).
                if (kind === "aborted") return // abandon : caller informé
                // NET-15 : 429 = le serveur dicte le délai (Retry-After).
                // Pas de fallback immédiat qui martèlerait l'API : on
                // attend le délai serveur via le retry budgeté.
                if (httpStatus === 429) {
                    backend.isLoading = false
                    backend.statusText = i18n("Trop de requêtes (HTTP 429): nouvel essai différé")
                    scheduleRetry(retryAfterMs)
                    return
                }
                if (kind === "timeout") {
                    handleApiFetchFailure(fetchId, i18n("Timeout réseau API"))
                    return
                }
                if (kind === "too-large") {
                    // I-5 : pas de statut HTTP → sans cette branche, le cas
                    // retombait dans isRetryableHttpStatus(undefined) = true
                    // → "Erreur réseau API" + retry pour une réponse qui ne
                    // rentrera jamais dans le plafond.
                    handleApiTooLarge(fetchId)
                    return
                }
        if (!Logic.isRetryableHttpStatus(httpStatus)) {
            // L'API de recherche est privée sans jeton, mais la page HTML
            // publique contient encore confData. Essayer ce chemin une fois.
            if (backend.settings.enableHtmlFallback) {
                fetchFromHtmlFallback(fetchId, i18n("API : accès refusé (HTTP %1)", httpStatus))
                return
            }
            handleNonRetryableFailure(fetchId, httpStatus)
            return
        }
                handleApiFetchFailure(fetchId, i18n("Erreur réseau API"))
            },
            { maxResponseBytes: fetcher.searchMaxBytes, headers: fetcher.jsonHeaders,
              allowedHosts: fetcher.mawaqitHosts, expectedContentTypes: ["application/json"] }
        )
        ref.handle = handle
        // I-1 : requête déjà réglée (settlement synchrone) — ne pas publier
        // un handle mort sur activeXhr ni armer un timer sur son abort.
        if (handle.settled) return
        activeXhr = handle
        apiTimeoutTimer.start(fetchId, handle.abort)
    }

    // 4xx permanent (hors 408/429) : la ressource est absente/interdite,
    // refaire un fetch ou un fallback HTML ne changera rien. Coupe le
    // fallback HTML ET le budget de retry, affiche le motif.
    function handleNonRetryableFailure(fetchId, status) {
        if (!backend) return
        if (fetchId !== activeFetchId) return
        apiTimeoutTimer.stop()
        htmlFallbackTimeoutTimer.stop()
        retryTimer.stop()
        prayerRetry.reset()
        backend.isLoading = false
        backend.statusText = i18n("Mosquée introuvable ou accès refusé (HTTP %1)", status)
    }

    // I-5 : `too-large` (dépassement du plafond octets, net.js) n'a PAS de
    // statut HTTP — classification explicite AVANT isRetryableHttpStatus,
    // sinon undefined passe pour retryable → retry + message réseau trompeur.
    // Le fallback HTML reste la voie alternative quand activé (format
    // différent, plafond propre).
    function handleApiTooLarge(fetchId) {
        if (!backend) return
        if (fetchId !== activeFetchId) return
        if (backend.settings.enableHtmlFallback) {
            fetchFromHtmlFallback(fetchId, i18n("Réponse API trop volumineuse"))
            return
        }
        handlePermanentFailure(i18n("Réponse API trop volumineuse"))
    }

    // Échec permanent (ni fallback ni retry) : coupe les deux timers réseau,
    // le budget de retry et affiche le motif orienté action.
    function handlePermanentFailure(reason) {
        if (!backend) return
        apiTimeoutTimer.stop()
        htmlFallbackTimeoutTimer.stop()
        retryTimer.stop()
        prayerRetry.reset()
        backend.isLoading = false
        backend.statusText = reason
    }

    // Settlement succès API (F-09) : validation stricte du DTO AVANT toute
    // application. Payload invalide → chemin d'échec (fallback/retry),
    // pas de cache, jamais "À jour", dernier cache sain conservé.
    // F-13 : succès conf → annonces APRÈS (jamais avant) + lifecycle.
    // F-18 : vide activeXhr ssi handle courant, puis vide les locals.
    function handleApiResponse(fetchId, responseText, slug, handle) {
        if (!backend || backend._destroyed) return
        if (fetchId !== activeFetchId) return
        apiTimeoutTimer.stop()
        clearActiveXhrIfCurrent(handle)
        const raw = Logic.extractConfFromSearchResponse(responseText, slug)
        responseText = null
        // extract valide déjà ; re-normaliser est neutre et garantit
        // qu'aucun DTO non validé n'atteint applyConfData.
        // B1 : même garde que sur le chemin fallback — une exception ici
        // resterait coincée dans le handler XHR sans retry ni message.
        let conf = null
        try {
            conf = raw ? Logic.normalizeConfPayload(raw, slug) : null
        } catch (e) {
            if (backend._dbg) backend._dbg("API payload error: " + e)
            conf = null
        }
        // F-18 : ne plus conserver la forme brute après parsing.
        // (raw est const — on laisse le GC via fin de scope ; responseText
        // déjà vidé ci-dessus.)
        if (conf) {
            backend.isLoading = false
            // NET-12 : l'application post-validation aussi est gardée — une
            // exception ici ne doit pas wedger le widget sans retry.
            try {
                backend.applyConfData(conf)
                persistPrayerCache(conf, slug)
            } catch (e) {
                if (backend._dbg) backend._dbg("API apply error: " + e)
                backend.statusText = i18n("Erreur de format API")
                scheduleRetry()
                return
            }
            backend.statusText = i18n("À jour")
            // B3 : un succès rend le budget de retry à zéro. Sans cela, après
            // un échec puis une reprise réussie, le compteur resterait armé et
            // le prochain échec de la série n'aurait qu'une seule tentative.
            prayerRetry.reset()
            if (backend.startLifecycle) backend.startLifecycle()
            fetchAnnouncements()
        } else {
            handleApiFetchFailure(fetchId, i18n("Erreur de format API"))
        }
    }

    function handleApiFetchFailure(fetchId, reason) {
        if (!backend) return
        if (backend.settings.enableHtmlFallback) {
            fetchFromHtmlFallback(fetchId, reason)
            return
        }
        apiTimeoutTimer.stop()
        htmlFallbackTimeoutTimer.stop()
        backend.isLoading = false
        backend.statusText = reason
        scheduleRetry()
    }

    function handleFinalFetchFailure(reason) {
        if (!backend) return
        apiTimeoutTimer.stop()
        htmlFallbackTimeoutTimer.stop()
        backend.isLoading = false
        backend.statusText = reason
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
    function handleFallbackResponse(fetchId, responseText, fallbackUrl, handle, expectedSlug) {
        if (!backend || backend._destroyed) return
        if (fetchId !== activeFetchId) return
        htmlFallbackTimeoutTimer.stop()
        clearActiveXhrIfCurrent(handle)
        backend.isLoading = false
        const raw = Logic.extractConfData(responseText)
        // B1 : `Logic.extractConfData` ne valide pas (le HTML publie d'autres
        // formes) et `normalizeConfPayload` est la seule barrière. Un jour où
        // cette barrière laisse passer une forme inattendue, l'exception
        // remonterait dans le handler XHR : `isLoading` a déjà été remis à
        // false ci-dessus, mais `statusText` resterait sur "Chargement…" et
        // AUCUN retry ne serait planifié — un wedge muet jusqu'au rechargement
        // du plasmoid. On convertit donc tout lever en échec explicite.
        // NET-11 : le slug capturé à l'émission fait foi — si l'utilisateur
        // a changé de mosquée entre-temps, normalize rejette (divergence).
        const slugAtFetch = expectedSlug || backend.currentSlug()
        let conf = null
        try {
            conf = raw ? Logic.normalizeConfPayload(raw, slugAtFetch) : null
        } catch (e) {
            if (backend._dbg) backend._dbg("Fallback payload error: " + e)
            conf = null
        }
        if (conf) {
            // NET-12 : même garde que le chemin API.
            try {
                backend.applyConfData(conf)
                persistPrayerCache(conf, slugAtFetch)
            } catch (e) {
                if (backend._dbg) backend._dbg("Fallback apply error: " + e)
                backend.statusText = i18n("Erreur de format (fallback)")
                scheduleRetry()
                return
            }
            backend.statusText = i18n("À jour")
            // B3 : idem chemin API — le succès remet le budget à zéro.
            prayerRetry.reset()
            if (backend.startLifecycle) backend.startLifecycle()
            // F-13 : réutilisation du document déjà téléchargé quand les URLs
            // coïncident (cible mobile) — sinon fetch séquentiel.
            const annUrl = backend.mobilePageUrl()
            const fbUrl = fallbackUrl || backend.currentUrl()
            if (fbUrl && annUrl && fbUrl === annUrl) {
                const slug = slugAtFetch
                // LOG-07 : invalider toute requête annonces encore en vol —
                // sinon sa réponse (antérieure) écraserait ces items frais.
                announcementsFetchId += 1
                abortAnnouncementsRequest()
                announcementsLastFetchTsSec = Math.floor(Date.now() / 1000)
                announcementsLastFetchSlug = slug
                announcementsRequestInFlight = false
                const items = Logic.extractAnnouncementsFromHtml(responseText)
                responseText = null
                backend.updateAnnouncements(items, slug)
            } else {
                responseText = null
                fetchAnnouncements()
            }
            return
        }
        responseText = null
        backend.statusText = i18n("Erreur de format (fallback)")
        scheduleRetry()
    }

    function fetchFromHtmlFallback(fetchId, reason) {
        if (!backend) return
        if (backend._dbg) backend._dbg("API failed, using HTML fallback: " + reason)
        const fallbackUrl = backend.currentUrl()
        const slugAtFetch = backend.currentSlug()
        // I-1 : même motif `ref` que fetchNextPrayer (settlement synchrone).
        const ref = {}
        const handle = httpGet(fallbackUrl,
            function(result) {
                const text = result ? result.responseText : ""
                result = null
                handleFallbackResponse(fetchId, text, fallbackUrl, ref.handle, slugAtFetch)
            },
            function(err) {
                if (backend._destroyed) return
                if (fetchId !== activeFetchId) return
                htmlFallbackTimeoutTimer.stop()
                clearActiveXhrIfCurrent(ref.handle)
                // Timeout du garde fallback : settlement unique via la
                // branche erreur (F-02), plus de handler onTimeout.
                err = err || null
                const kind = err ? err.kind : ""
                const httpStatus = err ? err.httpStatus : 0
                const retryAfterMs = err ? err.retryAfterMs : undefined
                err = null
                if (kind === "aborted") return // abandon : caller informé
                if (httpStatus === 429) {
                    backend.isLoading = false
                    backend.statusText = i18n("Trop de requêtes (HTTP 429): nouvel essai différé")
                    scheduleRetry(retryAfterMs)
                    return
                }
                if (kind === "timeout") {
                    handleFinalFetchFailure(i18n("Timeout réseau fallback"))
                    return
                }
                if (kind === "too-large") {
                    // I-5 : HTML > 2 MB = permanent — rejouer la même requête
                    // ne changera rien. Message de taille, pas "Erreur réseau".
                    handlePermanentFailure(i18n("Réponse trop volumineuse (fallback)"))
                    return
                }
                if (!Logic.isRetryableHttpStatus(httpStatus)) {
                    handleNonRetryableFailure(fetchId, httpStatus)
                    return
                }
                backend.isLoading = false
                backend.statusText = i18n("Erreur réseau (fallback)")
                scheduleRetry()
            },
            { maxResponseBytes: fetcher.htmlMaxBytes, headers: fetcher.htmlHeaders,
              allowedHosts: fetcher.mawaqitHosts,
              expectedContentTypes: ["text/html", "application/xhtml+xml"] }
        )
        ref.handle = handle
        // I-1 : idem primaire — sync réglé = pas de réf ni de timer.
        if (handle.settled) return
        // Le fallback est la requête prière courante (F-18 : traçée).
        activeXhr = handle
        htmlFallbackTimeoutTimer.start(fetchId, handle.abort)
    }

    function scheduleRetry(overrideMs) {
        if (!backend) return
        prayerRetry.schedule(overrideMs)
    }

    function persistPrayerCache(conf, slug) {
        if (!backend || !backend.pCache) return
        // LOG-12 : les annonces embarquées ne sont JAMAIS persistées dans
        // le cache conf (double source de vérité de fraîcheur) — seule la
        // clé annonces horodatée fait foi.
        const capped = Logic.capConfDataForCache(Logic.confForCache(conf))
        if (capped === null) {
            // Pathological payload (trop gros, non-sérialisable, ou input
            // invalide) — drop silencieusement, ne rien écrire pour ne pas
            // écraser un cache valide avec une string vide.
            if (backend._dbg) backend._dbg("Prayer cache rejected (invalid or too large)")
            return
        }
        backend.pCache.setProperty("cachedConfData", capped)
        backend.pCache.setProperty("cachedConfDataTs", Math.floor(Date.now() / 1000))
        backend.pCache.setProperty("cachedConfDataVersion", backend.cacheSchemaVersion)
        backend.pCache.setProperty("cachedConfSlug", slug || (conf.slug || ""))
    }

    // === Fetch: announcements ===
    function fetchAnnouncements() {
        if (!backend) return
        const url = backend.mobilePageUrl()
        if (!url) return
        const slug = backend.currentSlug()
        if (!slug) return
        const nowSec = Math.floor(Date.now() / 1000)
        // LOG-05 : horodatage futur aberrant (>60 s) = reset mémoire, jamais
        // de fraîcheur éternelle ; fraîcheur via Logic.cacheAgeFresh.
        if (announcementsLastFetchTsSec > 0 && (nowSec - announcementsLastFetchTsSec) * 1000 < -60000) {
            announcementsLastFetchTsSec = 0
        }
        const sameMosque = announcementsLastFetchSlug === slug
        const memFresh = Logic.cacheAgeFresh(announcementsLastFetchTsSec, nowSec, announcementsFetchTtlMs)
        if (announcementsRequestInFlight || (sameMosque && memFresh)) return

        announcementsRequestInFlight = true
        if (!fetcher._announcementsRetryDriven) announcementsRetry.reset()
        const fetchId = ++announcementsFetchId
        // I-1 : `ref` — les callbacks ne capturent jamais le handle (TDZ si
        // le transport règle la requête de façon synchrone).
        const ref = {}
        const handle = httpGet(url,
            function(result) {
                if (backend._destroyed) return
                if (fetchId !== announcementsFetchId) return
                announcementsTimeoutTimer.stop()
                // F-18 : vide ssi handle courant, puis vide le local.
                clearAnnouncementsXhrIfCurrent(ref.handle)
                announcementsRequestInFlight = false
                announcementsLastFetchTsSec = Math.floor(Date.now() / 1000)
                announcementsLastFetchSlug = slug
                const text = result ? result.responseText : ""
                result = null
                // NET-12 : extraction/application gardées — un lever ici ne
                // doit pas laisser announcementsRequestInFlight collé.
                try {
                    const items = Logic.extractAnnouncementsFromHtml(text)
                    backend.updateAnnouncements(items, slug)
                    announcementsRetry.reset()
                } catch (e) {
                    if (backend._dbg) backend._dbg("Announcements apply error: " + e)
                }
            },
            function(err) {
                if (backend._destroyed) return
                if (fetchId !== announcementsFetchId) return
                announcementsTimeoutTimer.stop()
                clearAnnouncementsXhrIfCurrent(ref.handle)
                announcementsRequestInFlight = false
                const kind = err ? err.kind : ""
                err = null
                // LOG-17 : échec annonces silencieusement définitif avant —
                // retry borné (hors abandon délibéré).
                if (kind !== "aborted") announcementsRetry.schedule()
            },
            { maxResponseBytes: fetcher.htmlMaxBytes, headers: fetcher.htmlHeaders,
              allowedHosts: fetcher.mawaqitHosts,
              expectedContentTypes: ["text/html", "application/xhtml+xml"] }
        )
        ref.handle = handle
        if (handle.settled) return
        announcementsXhr = handle
        announcementsTimeoutTimer.start(fetchId, handle.abort)
    }

    // === Fetch: weather ===
    function fetchWeather(mosqueUuid) {
        if (!backend) return
        const fetchId = ++weatherFetchId
        // LOG-04 : ne jamais orpheliner la XHR météo précédente — abort
        // avant toute réémission (succès, cache ou nouvelle requête).
        abortWeatherRequest()
        const uuid = (mosqueUuid || "").trim()
        if (backend.settings && !backend.settings.enableWeather) {
            abortWeatherRequest()
            backend.clearWeatherState()
            return
        }
        // Try cache first (keyed by UUID). I-3 : lecture via pCache (getter
        // pending-aware) — un clear météo différé doit être visible ici.
        if (backend.pCache) {
            const pCache = backend.pCache
            const cached = Logic.tryReadWeatherCache(
                function(key, fallback) { return pCache.getProperty(key, fallback) },
                uuid, backend.weatherCacheSchemaVersion, backend.weatherCacheTtlMs)
            if (cached && cached.fresh && cached.data) {
                // Le hit de cache NE doit pas laisser orphelin le XHR météo
                // précédent : le `return` court-circuite clearWeatherXhrIfCurrent
                // (le fetchId de l'ancien est déjà périmé) et laisse
                // weatherTimeoutTimer armé sur un abort qui ne concerne plus
                // rien — dont le onTimeout peut estampiller un statut
                // "Météo : timeout réseau" pour une requête morte.
                abortWeatherRequest()
                applyWeatherPayload(cached.data)
                return
            }
        }
        if (!uuid) {
            // No UUID (city-only fallback path or stripped) → clear UI
            backend.clearWeatherState()
            return
        }
        const url = Logic.buildWeatherApiUrl(uuid)
        if (!url) {
            // I-1 : UUID non conforme (buildWeatherApiUrl refuse) — aucune
            // requête à émettre. Sans ce garde, net.js répondait par un échec
            // SYNCHRONE et la météo périmée restait affichée sans état clair.
            abortWeatherRequest()
            backend.clearWeatherState()
            return
        }
        weatherLastUuid = uuid
        if (!fetcher._weatherRetryDriven) weatherRetry.reset()
        // I-1 : `ref` — settlement synchrone possible (cf. fetchNextPrayer).
        const ref = {}
        const handle = httpGet(url,
            function(result) {
                if (backend._destroyed) return
                if (fetchId !== weatherFetchId) return
                weatherTimeoutTimer.stop()
                clearWeatherXhrIfCurrent(ref.handle)
                // NET-11 : l'uuid capturé doit rester celui de la mosquée
                // courante au moment de l'application du payload.
                if (uuid !== backend.mosqueUuid) return
                try {
                    const text = result ? result.responseText : ""
                    result = null
                    const data = JSON.parse(text)
                    const current = Logic.parseMawaqitWeather(data)
                    if (current) {
                        weatherRetry.reset()
                        applyWeatherPayload(current)
                        const sanitized = Logic.sanitizeWeatherForCache(current)
                        if (sanitized && backend.pCache) {
                            backend.pCache.setProperty("cachedWeatherData", JSON.stringify(sanitized))
                            backend.pCache.setProperty("cachedWeatherDataTs", Math.floor(Date.now() / 1000))
                            backend.pCache.setProperty("cachedWeatherDataVersion", backend.weatherCacheSchemaVersion)
                            // Canonical key. Legacy cachedWeatherCity kept in
                            // sync for one release so existing readers still
                            // see a non-empty key after migration.
                            backend.pCache.setProperty("cachedWeatherUuid", uuid)
                            backend.pCache.setProperty("cachedWeatherCity", uuid)
                            // Startup recovery key (used by Component.onCompleted
                            // to fetch weather when API/HTML both fail). F-03 :
                            // persisté AVEC son slug — la restauration refuse
                            // un UUID dont le slug ne serait pas la cible.
                            backend.pCache.setProperty("cachedMosqueUuid", uuid)
                            backend.pCache.setProperty("cachedMosqueSlug", backend.currentSlug())
                        }
                    }
                } catch (e) {
                    if (backend._dbg) backend._dbg("Weather parse error: " + e)
                }
            },
            function(err) {
                if (backend._destroyed) return
                if (fetchId !== weatherFetchId) return
                weatherTimeoutTimer.stop()
                clearWeatherXhrIfCurrent(ref.handle)
                const kind = err ? err.kind : ""
                err = null
                // LOG-17 : retry borné (hors abandon délibéré).
                if (kind !== "aborted") weatherRetry.schedule()
            },
            { maxResponseBytes: fetcher.weatherMaxBytes, headers: fetcher.jsonHeaders,
              allowedHosts: fetcher.mawaqitHosts, expectedContentTypes: ["application/json"] }
        )
        ref.handle = handle
        if (handle.settled) return
        weatherXhr = handle
        weatherTimeoutTimer.start(fetchId, handle.abort)
    }

    function applyWeatherPayload(current) {
        if (!current || !backend) return
        backend.temperature = (current.temp_C || "") + "°C"
        const desc = (((current.weatherDesc || [])[0]) || {}).value || ""
        // Prefer explicit mawaqit icon when present, fall back to desc matcher
        backend.weatherIconName = current.icon
            ? Logic.mapMawaqitWeatherIcon(current.icon)
            : Logic.mapWeatherDescToIcon(desc)
        backend.weatherFeeling = desc
    }
}
