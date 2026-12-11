import QtQuick 2.15
import QtTest 1.3
import "../../contents/ui/logic.js" as Logic

// Task 7 — F-13/F-15/F-18/F-21 : HTML unique, horloge explicite, timers ciblés.
// Transport injecté via le seam `httpTransport` du backend (consommé par
// pFetcher.httpGet, défaut Net.httpGetAsync) — même pattern que
// MosqueSearchPane (Task 6). Les faux handles reproduisent le contrat net.js :
// abort(reason) → onError({kind}) synchrone, settlement unique.
TestCase {
    name: "FetcherLifecycle"
    when: windowShown

    property var created: []
    property var calls: []
    // I-1 : mode « settlement synchrone » — reproduit net.js quand la
    // requête est réglée AVANT le retour du handle (URL non https, open/send
    // qui lèvent). Les callbacks de l'appelant tournent alors pendant que son
    // `const handle` est encore en TDZ.
    property bool syncSettleNetwork: false

    // `cleanup()` est le hook du TestCase QML — `tearDown()` n'existe pas et
    // n'était jamais appelé : les ~15 backends de ce fichier vivaient tous
    // jusqu'à la fin de la suite, chacun avec ses timers et son cache.
    function cleanup() {
        for (let i = created.length - 1; i >= 0; --i) {
            if (created[i]) created[i].destroy()
        }
        created = []
        calls = []
    }

    function fakeTransport(url, onSuccess, onError, options) {
        const call = {
            url: url,
            options: options,
            settled: false,
            aborted: false,
            abortReason: "",
            abort: function(reason) {
                if (call.settled) return
                call.settled = true
                call.aborted = true
                call.abortReason = reason || "aborted"
                const err = new Error(call.abortReason)
                err.kind = call.abortReason
                onError(err)
            },
            resolve: function(text) {
                if (call.settled) return
                call.settled = true
                onSuccess({ status: 200, responseText: text })
            },
            fail: function(kind, httpStatus) {
                if (call.settled) return
                call.settled = true
                const err = new Error(kind)
                err.kind = kind
                if (httpStatus !== undefined) err.httpStatus = httpStatus
                onError(err)
            }
        }
        calls.push(call)
        if (syncSettleNetwork) {
            // I-1 : règlement SYNCHRONE (comme net.js sur URL non https) —
            // onError est appelé ICI, avant que l'appelant ait pu recevoir
            // le handle. Le handle retourné porte settled:true comme le vrai.
            call.settled = true
            const err = new Error("network")
            err.kind = "network"
            onError(err)
            return { abort: function() {}, id: 0, settled: true }
        }
        // M4 : shape RÉELLE du handle net.js = {abort, id} (l'ancien
        // commentaire {abort, xhr} datait d'avant F-18 ; le XHR n'y est plus).
        call.xhr = call
        return { abort: call.abort, id: calls.length }
    }

    function apiPayload(slug) {
        return JSON.stringify([{ slug: slug, name: "Mosquee " + slug,
            localisation: "Ville", times: ["05:00","06:30","13:00","16:00","19:00","21:00"],
            jumua: "13:15", uuid: "11111111-1111-1111-1111-111111111111" }])
    }

    function fallbackHtml(name) {
        return '<script>let confData = {"name":"' + (name || "Fallback Ok") +
            '","times":["05:00","06:30","13:00","16:00","19:00","21:00"],"jumua":"13:15",'
            + '"announcements":[{"id":1,"title":"Annonce HTML","content":"Bonjour","isDesktop":true}]}'
            + "</script>"
    }

    // createBackend(url, keepCalls) : backend neuf, réseau strictement fermé.
    // Le faux transport est posé À LA CRÉATION, via le seam
    // `httpTransport` de MawaqitBackend. C'est indispensable : avant, on ne
    // pouvait l'injecter qu'APRÈS createObject, alors que
    // Component.onCompleted avait déjà lancé un fetch sur le vrai
    // Net.httpGetAsync — une requête HTTPS réelle par création de backend
    // ciblé (15 par exécution de ce fichier), et un XHR vivant en concurrence
    // de chaque assertion. Aucun try/catch ici : une affectation de property
    // var ne peut pas lever, et un catch silencieux masquerait un seam cassé
    // en laissant partir le réseau (T-17).
    function createBackend(targetUrl, keepCalls) {
        calls = []
        const comp = Qt.createComponent("../../contents/ui/MawaqitBackend.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const settings = Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject {\n' +
            'property string targetUrl: ""\n' +
            'property string urlLocale: "fr"\n' +
            'property bool enableWeather: false\n' +
            'property bool enableHtmlFallback: true\n' +
            'property string cachedConfData: ""\n' +
            'property var cachedConfDataTs: 0\n' +
            'property var cachedConfDataVersion: 2\n' +
            'property string cachedConfSlug: ""\n' +
            'property string cachedWeatherData: ""\n' +
            'property var cachedWeatherDataTs: 0\n' +
            'property var cachedWeatherDataVersion: 3\n' +
            'property string cachedWeatherUuid: ""\n' +
            'property string cachedWeatherCity: ""\n' +
            'property string cachedMosqueUuid: ""\n' +
            'property string cachedMosqueSlug: ""\n' +
            'property string cachedAnnouncements: ""\n' +
            'property var cachedAnnouncementsTs: 0\n' +
            'property string cachedAnnouncementsSlug: ""\n' +
            'property var cachedAnnouncementsVersion: 1\n}',
            this, "FakeSettings")
        settings.targetUrl = targetUrl || ""
        const b = comp.createObject(this, {
            settings: settings,
            httpTransport: fakeTransport
        })
        verify(b !== null)
        // Pas de timers réels pendant le pilotage manuel.
        if (b.stopLifecycle) b.stopLifecycle()
        created.push(b)
        created.push(settings)
        // Le fetch de Component.onCompleted EST parti — sur le faux transport.
        // Chaque test pilote ses propres cycles, donc cette requête sort du
        // registre ; keepCalls la conserve pour les tests qui l'observent.
        if (!keepCalls) calls = []
        return b
    }

    function htmlCalls() {
        const out = []
        for (let i = 0; i < calls.length; ++i) {
            if (calls[i].url.indexOf("/api/2.0/mosque/search") === -1
                && calls[i].url.indexOf("/api/2.0/mosque/") === -1)
                out.push(calls[i])
        }
        return out
    }

    function apiCalls() {
        const out = []
        for (let i = 0; i < calls.length; ++i) {
            if (calls[i].url.indexOf("/api/2.0/mosque/search") !== -1)
                out.push(calls[i])
        }
        return out
    }

    // F-21 : timersActive initial false.
    function test_timers_initially_inactive() {
        const b = createBackend("")
        compare(b.timersActive, false, "F-21 : timersActive initial false")
        compare(b.prayerNotificationPending, false)
    }

    // F-21 : fetch pendant targetUrl vide → aucun timer actif.
    function test_empty_target_no_timers() {
        const b = createBackend("")
        b.pFetcher.fetchNextPrayer()
        compare(b.timersActive, false, "URL vide → timers inactifs (F-21)")
        compare(b.prayerNotificationPending, false)
        compare(calls.length, 0, "URL vide → zéro réseau")
        verify(b.statusText.length > 0)
    }

    // F-21 : start/stopLifecycle centralisés (visible && URL valide && données).
    function test_start_stop_lifecycle_gating() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        b.widgetVisible = true
        // Sans données utilisables → timers inactifs. F-29bis : le fetch
        // abandonné par le démarrage caché est relancé une seule fois, puis
        // les startLifecycle() suivants laissent la requête en paix.
        const callsBeforeStart = apiCalls().length
        b.startLifecycle()
        compare(b.timersActive, false, "sans données → inactif")
        compare(apiCalls().length, callsBeforeStart + 1,
                "première visibilité → relance le fetch de démarrage abandonné")
        b.startLifecycle()
        compare(apiCalls().length, callsBeforeStart + 1,
                "fetch déjà en vol → pas de doublon")
        // Données valides → actif.
        b.updateNextPrayer({ name: "M", times: ["05:00","06:30","13:00","16:00","19:00","21:00"], slug: "mosquee-test" })
        b.startLifecycle()
        compare(b.timersActive, true, "visible + URL valide + données → actif")
        // Caché → inactif + one-shot désarmé.
        b.widgetVisible = false
        b.startLifecycle()
        compare(b.timersActive, false, "caché → inactif même avec données")
        b.widgetVisible = true
        b.startLifecycle()
        compare(b.timersActive, true)
        b.stopLifecycle()
        compare(b.timersActive, false)
        compare(b.prayerNotificationPending, false, "stop désarme le one-shot (F-21)")
    }

    // F-29bis : l'abort des requêtes doit solder le spinner. Les callbacks
    // invalidés par le bump des fetchId sortent avant de le faire ; sans reset
    // explicite, un widget caché puis réaffiché reste « Chargement… ».
    function test_abort_active_requests_resets_loading() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        b.pFetcher.fetchNextPrayer()
        compare(b.isLoading, true, "fetch en vol → isLoading")
        b.pFetcher.abortActiveRequests()
        compare(b.isLoading, false, "abort → isLoading soldé")
        verify(b.statusText !== "Chargement…",
               "abort → statusText ne reste pas « Chargement… »")
    }

    // F-29bis : le drapeau de reprise ne se solde que sur données réelles.
    // Masquer/réafficher plusieurs fois pendant le fetch de démarrage doit
    // retenter à chaque réaffichage — sinon un second masquage laisserait le
    // widget sans données ni requête jusqu'au timer de 4 h.
    function test_rearm_resume_rearms() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        b.widgetVisible = true
        const callsBefore = apiCalls().length
        b.startLifecycle()
        compare(apiCalls().length, callsBefore + 1,
                "première visibilité → relance le fetch de démarrage")
        // Masqué pendant le fetch de reprise → avorté, spinner soldé, réarmé.
        b.widgetVisible = false
        b.startLifecycle()
        compare(b.isLoading, false, "masqué en vol → spinner soldé")
        b.widgetVisible = true
        b.startLifecycle()
        compare(apiCalls().length, callsBefore + 2,
                "second masquage en vol → le réaffichage retente")
        // Des données arrivent → le drapeau se solde définitivement.
        b.updateNextPrayer({ name: "M", times: ["05:00","06:30","13:00","16:00","19:00","21:00"], slug: "mosquee-test" })
        b.stopLifecycle()
        b.widgetVisible = true
        b.startLifecycle()
        compare(apiCalls().length, callsBefore + 2,
                "données présentes → plus de relance automatique")
        compare(b.timersActive, true, "données + visible → timers actifs")
    }

    // F-13 : pas d'annonces AVANT la réponse API (zéro HTML au démarrage du fetch).
    function test_no_announcements_before_api_response() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        verify(("httpGet" in b.pFetcher), "pFetcher.httpGet injectable requis (F-13)")
        b.pFetcher.fetchNextPrayer()
        compare(apiCalls().length, 1, "1 appel API")
        compare(htmlCalls().length, 0, "F-13 : zéro HTML avant réponse API")
    }

    // F-13 : API en échec + même URL (cible mobile) → UNE seule requête HTML
    // par cycle (fallback réutilisé pour les annonces, compteur faux XHR).
    function test_single_html_when_same_url() {
        const slug = "mosquee-test"
        const b = createBackend("https://mawaqit.net/fr/m/" + slug)
        verify(("httpGet" in b.pFetcher), "pFetcher.httpGet injectable requis (F-13)")
        // Sanity : les deux URL doivent coïncider pour ce test.
        compare(b.currentUrl(), b.mobilePageUrl(), "pré-condition même URL")
        b.pFetcher.fetchNextPrayer()
        compare(apiCalls().length, 1)
        compare(htmlCalls().length, 0)
        // Échec API retryable → fallback HTML.
        apiCalls()[0].fail("network")
        compare(htmlCalls().length, 1, "fallback HTML démarré après échec API")
        // Succès fallback avec annonces incluses → réutilisation, pas de 2e HTML.
        htmlCalls()[0].resolve(fallbackHtml("Fallback Reuse"))
        compare(b.mosqueName, "Fallback Reuse")
        compare(b.statusText, "À jour")
        compare(htmlCalls().length, 1, "F-13 : HTML unique (fallback réutilisé)")
        compare(b.announcements.length, 1, "annonces extraites du même document")
        compare(b.announcements[0].title, "Annonce HTML")
    }

    // F-13 : URLs différentes → séquentiel fallback → annonces (jamais parallèle).
    function test_sequential_when_urls_differ() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        verify(("httpGet" in b.pFetcher), "pFetcher.httpGet injectable requis (F-13)")
        verify(b.currentUrl() !== b.mobilePageUrl(), "pré-condition URLs différentes")
        b.pFetcher.fetchNextPrayer()
        apiCalls()[0].fail("network")
        compare(htmlCalls().length, 1, "fallback seul d'abord")
        // Avant la résolution du fallback, aucune annonce en vol.
        compare(htmlCalls().length, 1, "pas d'annonces en parallèle du fallback (F-13)")
        htmlCalls()[0].resolve(fallbackHtml("Fallback Seq"))
        // Après succès fallback → annonces enchaînées séquentiellement.
        compare(htmlCalls().length, 2, "F-13 : annonces enchaînées après fallback")
        verify(htmlCalls()[1].url.indexOf("/m/mosquee-test") !== -1, "2e appel = page mobile annonces")
        htmlCalls()[1].resolve(fallbackHtml("Annonces"))
        compare(b.mosqueName, "Fallback Seq")
    }

    // F-13 : succès API → annonces après (1 HTML annonces, 0 fallback).
    function test_api_success_triggers_announcements_after() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        verify(("httpGet" in b.pFetcher), "pFetcher.httpGet injectable requis (F-13)")
        b.pFetcher.fetchNextPrayer()
        compare(htmlCalls().length, 0)
        apiCalls()[0].resolve(apiPayload("mosquee-test"))
        compare(b.statusText, "À jour")
        compare(htmlCalls().length, 1, "F-13 : annonces APRÈS succès API")
        htmlCalls()[0].resolve(fallbackHtml("X"))
        compare(b.announcements.length, 1)
    }

    // F-18 : chaque terminal nulls le handle UNIQUEMENT si la réf correspond.
    // Depuis la réécriture de net.js, le handle EST le jeton d'identité
    // (`activeXhr = handle`, plus `handle.xhr`) : c'est lui qu'on compare.
    function test_xhr_cleared_only_if_current() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        verify(("httpGet" in b.pFetcher), "pFetcher.httpGet injectable requis (F-18)")
        const f = b.pFetcher
        b.pFetcher.fetchNextPrayer()
        const firstHandle = f.activeXhr
        verify(firstHandle !== null, "activeXhr tracé")
        // Second fetch (nouveau handle) — le premier devient obsolète.
        b.pFetcher.fetchNextPrayer()
        const secondHandle = f.activeXhr
        verify(secondHandle !== null && secondHandle !== firstHandle)
        // Terminal obsolète (handle premier + fetchId périmé) → ne vide PAS
        // le courant. C'est le cas réel : un callback tardif qui arrive avec
        // son handle et son fetchId d'origine.
        const staleId = f.activeFetchId - 1
        f.handleApiResponse(staleId, apiPayload("mosquee-test"), "mosquee-test", firstHandle)
        compare(f.activeXhr, secondHandle, "F-18 : réponse obsolète ne vide pas le handle courant")
        // Terminal courant → vide.
        f.handleApiResponse(f.activeFetchId, apiPayload("mosquee-test"), "mosquee-test", secondHandle)
        compare(f.activeXhr, null, "F-18 : succès courant vide activeXhr")
        // Sans handle, clearActiveXhrIfCurrent ne doit PLUS rien vider du tout
        // (l'ancien code faisait activeXhr = null inconditionnellement, ce
        // qui dégradait la garantie F-18 précisément dans le cas qu'elle
        // existe pour empêcher).
        b.pFetcher.fetchNextPrayer()
        const thirdHandle = f.activeXhr
        verify(thirdHandle !== null, "3e handle tracé")
        f.clearActiveXhrIfCurrent(undefined)
        compare(f.activeXhr, thirdHandle, "sans handle : aucune propriété touchée")
    }

    // F-18 : annonces/weather idem (stale vs courant).
    function test_announcements_weather_xhr_guarded() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        verify(("httpGet" in b.pFetcher), "pFetcher.httpGet injectable requis (F-18)")
        const f = b.pFetcher
        // Force un état avec données pour que fetchAnnouncements passe le TTL.
        f.announcementsLastFetchTsSec = 0
        f.fetchAnnouncements()
        // Sans httpGet réel ? fetchAnnouncements utilise httpGet injecté.
        if (htmlCalls().length === 0) {
            // TTL ou garde a empêché le fetch — forcer via slug frais.
            f.announcementsLastFetchSlug = "autre"
            f.announcementsLastFetchTsSec = 0
            f.announcementsRequestInFlight = false
            f.fetchAnnouncements()
        }
        verify(htmlCalls().length >= 1, "annonces démarrées")
        const axhr = f.announcementsXhr
        verify(axhr !== null)
        // Stale fetchId → pas de clear.
        const staleAnnId = f.announcementsFetchId - 1
        // Simuler un terminal obsolète : appeler le handler avec un faux id
        // n'existe pas en public — on vérifie au moins que le succès courant vide.
        // Le faux transport resolve = chemin terminal courant.
        htmlCalls()[htmlCalls().length - 1].resolve(fallbackHtml("Y"))
        compare(f.announcementsXhr, null, "F-18 : announcementsXhr vidé après succès courant")
        compare(f.announcementsRequestInFlight, false)
    }

    // F-15 : updatePrayerHighlight passe _now() (horloge injectée).
    function test_highlight_uses_injected_clock() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        // Grille fixe : Fajr 05:00 … Isha 21:00.
        b.dailyPrayerTimes = ["05:00","06:30","13:00","16:00","19:00","21:00"]
        // Injecter 05:00:30 → highlight Fajr attendu, quelle que soit l'heure système.
        const base = new Date(2026, 8, 18, 5, 0, 30, 0)
        b.nowOverrideMs = base.getTime()
        b.updatePrayerHighlight()
        compare(b.prayerHighlightActive, true, "F-15 : highlight suit _now()")
        compare(b.highlightedPrayerName, b.prayerLabel(0))
        compare(b.highlightedPrayerTime, "05:00")
        // Injecter 12:00 (loin de toute prière ±60s) → pas de highlight.
        const noon = new Date(2026, 8, 18, 12, 0, 0, 0)
        b.nowOverrideMs = noon.getTime()
        b.updatePrayerHighlight()
        compare(b.prayerHighlightActive, false)
    }

    // F-15 (logic) : computeNextPrayer(nowDate=2026-09-18) cohérent avec nowDate.
    function test_compute_next_uses_nowdate_not_system() {
        const times = ["05:00","06:30","13:00","16:00","19:00","21:00"]
        const nowDate = new Date(2026, 8, 18, 23, 59, 0, 0)
        const next = Logic.computeNextPrayer(times, nowDate)
        compare(next.index, 0)
        compare(next.time, "05:00")
        verify(next.date > nowDate, "F-15 : Fajr suivant après nowDate, got " + next.date)
        compare(next.date.getDate(), 19)
        compare(next.date.getMonth(), 8)
        // timeToDate(baseDate) ancre sur la base.
        const d = Logic.timeToDate("05:00", false, nowDate)
        compare(d.getDate(), 18)
        compare(d.getHours(), 5)
        const d2 = Logic.timeToDate("05:00", true, nowDate)
        compare(d2.getDate(), 19)
    }

    // I-5 : "too-large" API (pas de statut HTTP) → JAMAIS retryable.
    // Fallback activé = voie alternative normale : HTML démarré, zéro retry.
    function test_api_too_large_uses_fallback_not_retry() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        const f = b.pFetcher
        f.fetchNextPrayer()
        apiCalls()[0].fail("too-large")
        compare(htmlCalls().length, 1, "too-large API → fallback HTML (voie alternative)")
        compare(f.retryHelper.attempt, 0, "I-5 : aucun retry planifié (pas un réseau)")
        htmlCalls()[0].resolve(fallbackHtml("Grand mais OK"))
        compare(b.mosqueName, "Grand mais OK", "fallback résout normalement après too-large API")
    }

    // I-5 : too-large API, fallback désactivé → échec PERMANENT orienté
    // taille (jamais "Erreur réseau API" + retry qui ne changera rien).
    function test_api_too_large_no_fallback_permanent() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        b.settings.enableHtmlFallback = false
        const f = b.pFetcher
        f.fetchNextPrayer()
        apiCalls()[0].fail("too-large")
        compare(htmlCalls().length, 0, "fallback désactivé → zéro HTML")
        verify(b.statusText.indexOf("trop volumineuse") !== -1,
            "message de taille, pas réseau — got: " + b.statusText)
        compare(b.isLoading, false)
        compare(f.retryHelper.attempt, 0, "I-5 : permanent = aucun retry")
    }

    // I-5 : too-large côté FALLBACK HTML = permanent aussi (le HTML > 2 MB ne
    // rentrera jamais ; "Erreur réseau (fallback)" + retry serait trompeur).
    function test_fallback_too_large_permanent_no_retry() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        const f = b.pFetcher
        f.fetchNextPrayer()
        apiCalls()[0].fail("network")
        compare(htmlCalls().length, 1)
        htmlCalls()[0].fail("too-large")
        verify(b.statusText.indexOf("trop volumineuse") !== -1,
            "message de taille, pas 'Erreur réseau (fallback)' — got: " + b.statusText)
        compare(b.isLoading, false)
        compare(f.retryHelper.attempt, 0, "I-5 : permanent = aucun retry")
    }

    // === B3 : accumulation du budget à travers le VRAI chemin timer ===
    // Avant correctif, retryTimer.onTriggered appelait fetchNextPrayer() en
    // direct : la garde `if (!_retryDriven) prayerRetry.reset()` de
    // fetchNextPrayer (l.~308) voyait _retryDriven=false à chaque cycle →
    // attempt repartait de 0, le délai restait 2 s, maxRetries (3) était
    // inatteignable et « Hors ligne » ne s'affichait JAMAIS. Ce test pilote le
    // timer réel — pas runRetryAttempt() à la main, qui existait déjà sans
    // être câblé.
    function test_retry_budget_accumulates_through_timer() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        b.settings.enableHtmlFallback = false // échec API → retry direct
        const f = b.pFetcher
        f.retryBaseDelayMs = 10
        f.fetchNextPrayer()
        compare(apiCalls().length, 1)
        // 1er échec réseau → essai n°1 planifié (délai 2^1×10 = 20 ms).
        apiCalls()[0].fail("network")
        compare(f.retryHelper.attempt, 1, "premier échec → attempt=1")
        wait(120)
        compare(apiCalls().length, 2, "le timer a relancé le fetch")
        apiCalls()[1].fail("network")
        // Avant correctif : attempt revenu à 1 (reset à chaque cycle timer).
        compare(f.retryHelper.attempt, 2, "l'accumulation survit au cycle timer")
        wait(120)
        compare(apiCalls().length, 3)
        apiCalls()[2].fail("network")
        compare(f.retryHelper.attempt, 3)
        wait(200) // laisse partir le 4e essai (dernier du budget, délai 80 ms)
        compare(apiCalls().length, 4, "4e = dernier essai dans le budget")
        apiCalls()[3].fail("network")
        // Budget épuisé : planning refusé, terminal « Hors ligne ».
        verify(b.statusText.indexOf("Hors ligne") !== -1,
            "budget épuisé → statut Hors ligne, got: " + b.statusText)
        wait(200)
        compare(apiCalls().length, 4, "épuisé → aucun nouvel essai (avant : boucle 2 s infinie)")
        compare(f.retryHelper.attempt, 3)
    }

    // === I-1 : settlement SYNCHRONE du transport (TDZ du handle) ===

    // net.js règle certaines requêtes AVANT de retourner le handle (URL non
    // https, open/send qui lèvent) : onError tourne alors que le `const
    // handle` de l'appelant est encore en zone morte. Les callbacks NE
    // DOIVENT PAS capturer ce handle — sinon ReferenceError : la gestion
    // d'erreur s'arrête à sa première ligne, isLoading reste vrai et AUCUN
    // retry n'est planifié (exactement le « Chargement… » éternel que le
    // settlement synchrone devait éliminer).
    function test_synchronous_settlement_does_not_break_error_handling() {
        syncSettleNetwork = true
        const b = createBackend("https://mawaqit.net/fr/mosquee-sync")
        syncSettleNetwork = false
        const f = b.pFetcher
        compare(b.isLoading, false, "isLoading est retombé malgré le règlement synchrone")
        verify(b.statusText !== "Chargement…",
            "un statut d'échec a été posé (reçu : " + b.statusText + ")")
        verify(f.retryHelper.attempt >= 1, "le budget de retry a été consommé")
        compare(f.activeXhr, null, "aucun handle mort publié sur activeXhr")
    }

    // === Hermeticité (T-9 / T-17) ===
    // Le nom promet « aucun XHR réel au démarrage » : le test échoue si le seam
    // `httpTransport` est retiré, car le Component.onCompleted émet alors une
    // VRAIE requête HTTPS vers mawaqit.net avant la première assertion.
    function test_hermetique_aucun_xhr_reel_au_demarrage() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test", true)
        compare(b.pFetcher.httpGet, fakeTransport,
            "le fetcher prend le transport fourni par le backend")
        compare(calls.length, 1,
            "le fetch de Component.onCompleted est absorbé par le faux transport")
        verify(calls[0].url.indexOf("/api/2.0/mosque/search") !== -1,
            "c'est bien la requête API — got: " + calls[0].url)
        // Le handle du démarrage est celui du faux transport : sans seam, ce
        // serait un vrai XMLHttpRequest et une vraie requête déjà partie.
        verify(!(calls[0].xhr instanceof XMLHttpRequest),
            "aucun vrai XHR n'a été construit")
        verify(calls[0].aborted,
            "requête de démarrage abandonnée par stopLifecycle, pas laissée en vol")
        compare(b.pFetcher.activeXhr, null, "aucun XHR vivant après createBackend")
    }

    // === Météo (T-10) : le chemin COMPLET, jamais exercé jusqu'ici ===
    // Tous les fakes existants mettaient enableWeather=false : seule la sortie
    // rapide de fetchWeather tournait, et ni l'unité affichée ni les clés de
    // cache n'étaient lues par le moindre test.
    function test_weather_succes_ecrit_temperature_icone_et_cles_de_cache() {
        const uuid = "c22619a7-0000-0000-0000-000000000000"
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        b.settings.enableWeather = true
        b.mosqueUuid = uuid // NET-11 : applyConfData pose l'UUID courant avant fetchWeather
        b.pFetcher.fetchWeather(uuid)
        compare(calls.length, 1, "exactement une requête météo émise")
        verify(calls[0].url.indexOf("/api/2.0/mosque/" + uuid + "/weather") !== -1,
            "URL de l'API météo par UUID — got: " + calls[0].url)
        calls[0].resolve(JSON.stringify({ temperature: 23, icon: "rain", feeling: "froid" }))
        // L'unité fait partie de la valeur affichée : sans elle le widget montre
        // un nombre nu, et aucune assertion du dépôt ne le remarquerait.
        compare(b.temperature, "23\u00b0C", "température formatée avec son unité")
        compare(b.weatherIconName, "weather-showers", "token mawaqit 'rain' → icône Plasma")
        compare(b.weatherFeeling, "froid", "libellé de sensation repris du payload")
        compare(b.pFetcher.weatherXhr, null, "handle météo vidé au succès")
        verify(b.pCache.getProperty("cachedWeatherData", "").indexOf("23") !== -1,
            "payload météo mis en cache")
        compare(b.pCache.getProperty("cachedWeatherUuid", ""), uuid, "clé météo = UUID")
        compare(b.pCache.getProperty("cachedWeatherCity", ""), uuid,
            "clé météo legacy alignée sur le même UUID")
        compare(b.pCache.getProperty("cachedMosqueUuid", ""), uuid,
            "UUID de récupération de démarrage persisté")
        compare(b.pCache.getProperty("cachedMosqueSlug", ""), b.currentSlug(),
            "UUID persisté AVEC son slug (la restauration refuse un slug étranger)")
    }

    // Le gate enableWeather=false doit purger l'état affiché et ne rien
    // demander : sinon un toggle « météo off » laisserait tourner une requête
    // morte et afficherait la valeur d'une autre mosquée.
    function test_weather_desactive_purge_l_etat_sans_requete() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        verify(!b.settings.enableWeather, "pré-condition : météo désactivée dans le fake")
        b.temperature = "20\u00b0C"
        b.weatherIconName = "weather-showers"
        b.weatherFeeling = "chaud"
        b.pFetcher.fetchWeather("c22619a7-0000-0000-0000-000000000000")
        compare(calls.length, 0, "gate enableWeather : aucune requête météo")
        compare(b.temperature, "", "valeur de température purgée")
        compare(b.weatherIconName, "weather-clear", "icône remise à la valeur neutre")
        compare(b.weatherFeeling, "", "sensation purgée")
    }

// L'API de recherche est privée (401) : les horaires basculent vers la page publique.
function test_http_401_uses_html_fallback_once() {
    const b = createBackend("https://mawaqit.net/fr/mosquee-test")
    const f = b.pFetcher
    f.fetchNextPrayer()
    compare(apiCalls().length, 1)
    apiCalls()[0].fail("http", 401)
    compare(htmlCalls().length, 1, "401 API → une requête HTML")
    compare(f.retryHelper.attempt, 0, "401 ne consomme pas de retry")
    htmlCalls()[0].resolve(fallbackHtml("Page publique"))
    compare(b.mosqueName, "Page publique")
}

// === Garde TTL + verrou in-flight des annonces (T-13) ===
    // Aucun test n'amorçait announcementsLastFetchSlug/TsSec : la garde
    // entière pouvait être remplacée par `if (false)` sans rien casser.
    function test_annonces_ttl_et_verrou_in_flight() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        const f = b.pFetcher
        const slug = b.currentSlug()
        verify(slug.length > 0, "pré-condition : slug de cible extrait")
        verify(b.mobilePageUrl().length > 0, "pré-condition : URL mobile disponible")
        const nowSec = Math.floor(Date.now() / 1000)
        // Même mosquée, fenêtre de 5 min encore ouverte → rien ne part.
        f.announcementsLastFetchSlug = slug
        f.announcementsLastFetchTsSec = nowSec - 60
        f.fetchAnnouncements()
        compare(htmlCalls().length, 0, "même mosquée dans le TTL → zéro requête HTML")
        // Fenêtre dépassée → la requête part.
        f.announcementsLastFetchTsSec = nowSec - 600
        f.fetchAnnouncements()
        compare(htmlCalls().length, 1, "TTL dépassé → une requête HTML")
        // Requête en vol → pas de doublon, même pour une autre mosquée.
        f.announcementsRequestInFlight = true
        f.announcementsLastFetchSlug = "une-autre-mosquee"
        f.fetchAnnouncements()
        compare(htmlCalls().length, 1, "verrou in-flight : aucun doublon")
        // Le succès rend le verrou ET réarme le TTL de la mosquée servie.
        htmlCalls()[0].resolve(fallbackHtml("Annonce TTL"))
        compare(f.announcementsRequestInFlight, false, "verrou libéré au succès")
        compare(f.announcementsLastFetchSlug, slug, "identité de mosquée mémorisée")
        // Autre mosquée, TTL pourtant frais → la garde de slug ne retient rien.
        f.announcementsLastFetchSlug = "une-autre-mosquee"
        f.announcementsLastFetchTsSec = Math.floor(Date.now() / 1000)
        f.fetchAnnouncements()
        compare(htmlCalls().length, 2, "slug différent → requête émise malgré le TTL")
    }
}
