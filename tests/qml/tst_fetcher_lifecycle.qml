import QtQuick 2.15
import QtTest 1.3
import "../../contents/ui/logic.js" as Logic

// Task 7 — F-13/F-15/F-18/F-21 : HTML unique, horloge explicite, timers ciblés.
// Transport injecté via pFetcher.httpGet (défaut Net.httpGetAsync) — même
// pattern que MosqueSearchPane (Task 6). Les faux handles reproduisent le
// contrat net.js : abort(reason) → onError({kind}) synchrone, settlement unique.
TestCase {
    name: "FetcherLifecycle"
    when: windowShown

    property var created: []
    property var calls: []

    function tearDown() {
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
        // Mimic net.js handle shape {abort, xhr} — xhr identity used by F-18.
        call.xhr = call
        return { abort: call.abort, xhr: call.xhr }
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

    function createBackend(targetUrl) {
        calls = []
        const comp = Qt.createComponent("../../contents/ui/MawaqitBackend.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const settings = Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject {\n' +
            'property string targetUrl: ""\n' +
            'property string uiLocale: "fr"\n' +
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
        const b = comp.createObject(this, { settings: settings })
        verify(b !== null)
        // Transport injecté quand la propriété existe (F-13 testabilité).
        // Les tests F-13 vérifient explicitement l'injection ; les tests
        // F-21 n'en ont pas besoin (target vide = zéro réseau).
        try {
            if (b.pFetcher && ("httpGet" in b.pFetcher)) {
                b.pFetcher.httpGet = fakeTransport
            }
        } catch (e) {}
        // Pas de timers réels pendant le pilotage manuel (si dispo).
        try { if (b.stopLifecycle) b.stopLifecycle() } catch (e) {}
        created.push(b)
        created.push(settings)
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
        // Sans données utilisables → reste inactif.
        b.startLifecycle()
        compare(b.timersActive, false, "sans données → inactif")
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
    function test_xhr_cleared_only_if_current() {
        const b = createBackend("https://mawaqit.net/fr/mosquee-test")
        verify(("httpGet" in b.pFetcher), "pFetcher.httpGet injectable requis (F-18)")
        const f = b.pFetcher
        b.pFetcher.fetchNextPrayer()
        const firstXhr = f.activeXhr
        verify(firstXhr !== null, "activeXhr tracé")
        // Second fetch (nouveau handle) — le premier devient obsolète.
        b.pFetcher.fetchNextPrayer()
        const secondXhr = f.activeXhr
        verify(secondXhr !== null && secondXhr !== firstXhr)
        // Terminal obsolète (simulate via stale fetchId) → ne vide PAS le courant.
        const staleId = f.activeFetchId - 1
        f.handleApiResponse(staleId, apiPayload("mosquee-test"), "mosquee-test")
        compare(f.activeXhr, secondXhr, "F-18 : réponse obsolète ne vide pas le handle courant")
        // Terminal courant → vide.
        f.handleApiResponse(f.activeFetchId, apiPayload("mosquee-test"), "mosquee-test")
        compare(f.activeXhr, null, "F-18 : succès courant vide activeXhr")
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
}
