import QtQuick 2.15
import QtTest 1.3
import QtQuick.Window

// Task 6 — F-11/F-12 : le pane de recherche conserve ses handles
// httpGetAsync (searchRequest/geoRequest), annule réellement à chaque
// chemin (nouvelle recherche, resetState, destruction, tentative géo
// suivante + timer de tentative dédié), et une expiration de
// searchTimeout ne consomme EXACTEMENT qu'un seul retry (l'erreur
// terminale dans onError est l'unique chemin qui schedule).
//
// Le transport réseau est injecté via `httpGet` (défaut : Net.httpGetAsync)
// — les faux handles reproduisent le contrat net.js : settlement unique,
// abort(reason) déclenche onError({kind: reason}) de façon synchrone.
TestCase {
    name: "SearchPaneCancelRetry"
    when: windowShown

    Window { id: hostPanel; visible: true; width: 600; height: 500 }

    property var created: []
    property var calls: []
    property var retrySignals: []

    // `tearDown()` n'est PAS un hook du TestCase QML (seuls init/cleanup/
    // initTestCase/cleanupTestCase existent) : les panes n'étaient jamais
    // détruits, et leurs timers de timeout/retry restaient armés d'un test à
    // l'autre. D'où `cleanup()`.
    function cleanup() {
        for (let i = created.length - 1; i >= 0; i--)
            created[i].destroy()
        created = []
        calls = []
        retrySignals = []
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
        return call
    }

    function createPane(props) {
        calls = []
        retrySignals = []
        const comp = Qt.createComponent("SearchPaneHost.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const host = comp.createObject(hostPanel.contentItem, {})
        verify(host !== null && host.pane !== null)
        created.push(host)
        const pane = host.pane
        pane.httpGet = fakeTransport
        // T-8 : le backoff par défaut de RetryHelper (2^1 x 1000 = 2000 ms)
        // représentait 2,4 s de course par test pour 20 ms de comportement
        // observé — 20 % de la durée de suite, et une marge de 400 ms sur un
        // Timer nu sous offscreen. On écrase la policy : ce que ces tests
        // vérifient est la CHAÎNE (un retry par expiration, puis arrêt), pas
        // le délai wall-clock du backoff, déjà couvert par tst_runtime
        // (test_retry_helper_backoff_exhaustion / _delay_cap).
        pane.retryHelper.baseDelayMs = 10
        pane.retryHelper.maxDelayMs = 10
        pane.retryHelper.reset()
        pane.retryHelper.retryScheduled.connect(function(delay) { retrySignals.push(delay) })
        if (props) {
            for (const k in props)
                pane[k] = props[k]
        }
        return pane
    }

    // Attente d'un ÉTAT, pas d'une durée : `wait(2400)` était une course avec
    // 400 ms de marge. `tryCompare` exigeant un NOM DE PROPRIÉTÉ (pas une
    // expression), on scrute donc en boucle de slices de 20 ms. `ticks` est
    // le budget en slices — par défaut 25 (500 ms), soit 25x la durée
    // réellement observée pour un timer de 20 ms.
    function waitFor(cond, what, ticks) {
        let k = 0
        const n = ticks === undefined ? 25 : ticks
        while (k < n && !cond()) {
            wait(20)
            ++k
        }
        verify(cond(), "délai dépassé (" + n * 20 + " ms) en attendant : " + what)
    }

    // Attente NÉGATIVE : laisse passer le temps nécessaire et n'affirme
    // rien. Sert à prouver l'ABSENCE d'un événement (pas de 3e essai, pas de
    // relance par le debounce) — `waitFor` échouerait précisément parce que
    // l'événement ne se produit pas.
    function waitQuietly(cond, ticks) {
        let k = 0
        const n = ticks === undefined ? 25 : ticks
        while (k < n && !cond()) {
            wait(20)
            ++k
        }
        return cond()
    }

    function setQuery(pane, text) {
        const field = findChild(pane, "searchField")
        verify(field !== null, "searchField doit être atteignable (objectName)")
        field.text = text
    }

    // Valeurs par défaut demandées par le brief : 6 s.
    function test_timeout_defaults_are_six_seconds() {
        const pane = createPane()
        compare(pane.searchTimeoutMs, 6000)
        compare(pane.geoAttemptTimeoutMs, 6000)
    }

    function test_F11_new_search_aborts_previous() {
        const pane = createPane()
        setQuery(pane, "lyon")
        pane.performSearch()
        compare(calls.length, 1)
        verify(pane.searchRequest !== null, "searchRequest doit conserver le handle")
        compare(calls[0].options.maxResponseBytes, 256 * 1024)
        pane.performSearch()
        compare(calls.length, 2)
        verify(calls[0].aborted, "la requête précédente doit être annulée (F-11)")
        compare(calls[0].abortReason, "aborted")
        compare(retrySignals.length, 0, "une requête abandonnée ne schedule pas de retry")
    }

    function test_F11_reset_state_aborts_inflight_without_retry() {
        const pane = createPane()
        setQuery(pane, "lyon")
        pane.performSearch()
        pane.resetState()
        verify(calls[0].aborted, "resetState doit annuler la requête en vol (F-11)")
        verify(pane.searchRequest === null)
        compare(retrySignals.length, 0, "l'abandon de resetState ne schedule rien")
        compare(pane.statusText, "", "resetState vide le statut")
        // Le debounce de saisie (600 ms) ne doit pas ressusciter une requête
        // annulée : on laisse passer 1 s en scrutant l'état, pas une durée
        // figée (T-8).
        waitQuietly(function() { return calls.length > 1 }, 50)
        compare(calls.length, 1, "resetState ne doit rien relancer")
    }

    function test_F11_destruction_aborts_pending_requests() {
        const pane = createPane()
        setQuery(pane, "lyon")
        pane.performSearch()
        const pending = calls[0]
        const host = created[created.length - 1]
        created.splice(created.indexOf(host), 1)
        host.destroy()
        // destroy() met les enfants sur la liste « doomed » : onDestruction
        // part à la boucle d'événements suivante.
        wait(50)
        verify(pending.aborted, "Component.onDestruction doit annuler (F-11)")
    }

    function test_F12_expiration_aborts_and_schedules_exactly_one_retry() {
        // `searchTimeoutMs: 40` rendait la PREMIÈRE expiration elle-même une
        // course de 40 ms : on la porte à 300 ms et on attend l'ÉTAT, avec un
        // budget de 1,2 s (4x le délai), plutôt qu'une durée figée (T-8).
        const pane = createPane({ searchTimeoutMs: 300 })
        setQuery(pane, "lyon")
        pane.performSearch()
        compare(calls.length, 1)
        waitFor(function() { return calls[0].aborted },
            "l'expiration du timeout de recherche", 60)
        verify(calls[0].aborted, "l'expiration doit avorter le handle (F-11/F-12)")
        compare(calls[0].abortReason, "timeout")
        compare(retrySignals.length, 1, "une expiration = exactement UN retry (F-12)")
        // La requête du retry ré-armerait le timeout de 300 ms : on le
        // rallonge pour garder la chaîne observable jusqu'au settle manuel.
        pane.searchTimeoutMs = 60000
        waitFor(function() { return calls.length === 2 },
            "l'émission de la requête de retry")
        compare(calls.length, 2, "exactement une requête de retry émise")
        calls[1].resolve("[]")
        compare(retrySignals.length, 1)
        // Le settle terminal doit clore la chaîne : on laisse passer 500 ms
        // de plus pour prouver l'ABSENCE d'un 3e essai.
        waitQuietly(function() { return calls.length >= 3 })
        compare(calls.length, 2, "le settle termine la chaîne, pas de 3e essai")
    }

    function test_F11_geo_trial_timer_aborts_and_exhausts() {
        // Même correction que ci-dessus : le timer de tentative géo est
        // installé court mais on attend ses EFFETS successifs, pas un compte
        // à rebours.
        const pane = createPane({ geoLocationEnabled: true, geoAttemptTimeoutMs: 150 })
        pane.autoLocate()
        compare(calls.length, 1)
        verify(calls[0].url.indexOf("ipwho") > 0, "endpoint 1 = ipwho.is")
        verify(pane.geoRequest !== null, "geoRequest doit conserver le handle")
        waitFor(function() { return calls.length >= 2 && calls[1].aborted },
            "l'abandon de l'endpoint 1 puis l'expiration de l'endpoint 2", 60)
        verify(calls[0].aborted, "le timer de tentative doit avorter le handle (F-11)")
        compare(calls[0].abortReason, "timeout")
        compare(calls.length, 2, "endpoint 2 caténé après expiration")
        verify(calls[1].url.indexOf("ipapi") > 0)
        verify(calls[1].aborted, "2e tentative expirée aussi → annulée")
        waitFor(function() { return pane.geoRequest === null },
            "l'épuisement de la chaîne géo")
        verify(pane.geoRequest === null)
        compare(pane.statusText, "Localisation introuvable")
        compare(retrySignals.length, 0, "la chaîne géo n'utilise pas searchRetry")
    }

    function test_F11_geo_native_timeout_and_invalid_payload_advance() {
        // settle terminal natif XHR (task 1, kind "timeout") + payload
        // invalide : le pane doit passer à l'endpoint suivant, puis
        // s'avouer vaincu sans réseau infini.
        const pane = createPane({ geoLocationEnabled: true, geoAttemptTimeoutMs: 60000 })
        pane.autoLocate()
        calls[0].fail("timeout")
        waitFor(function() { return calls.length >= 2 }, "le passage à l'endpoint suivant")
        compare(calls.length, 2)
        calls[1].resolve('{"success":false}')
        waitFor(function() { return pane.geoRequest === null },
            "l'épuisement des endpoints")
        compare(calls.length, 2, "endpoints épuisés → aucun appel de plus")
        verify(pane.geoRequest === null)
        compare(pane.statusText, "Localisation introuvable")
    }

    function test_F11_geo_success_fills_field_and_searches() {
        const pane = createPane({ geoLocationEnabled: true, geoAttemptTimeoutMs: 60000 })
        pane.autoLocate()
        calls[0].resolve('{"city":"Lyon"}')
        compare(calls.length, 2)
        verify(calls[1].url.indexOf("search?word=Lyon") > 0,
            "la ville géolocalisée lance une recherche : " + calls[1].url)
        verify(pane.geoRequest === null, "handle géo cleared après succès")
    }

    function test_F11_geo_disabled_does_nothing() {
        const pane = createPane()
        pane.autoLocate()
        compare(calls.length, 0)
    }

function test_private_search_api_stops_retry_and_suggests_direct_url() {
    const pane = createPane()
    setQuery(pane, "Paris")
    pane.performSearch()
    calls[0].fail("http", 401)
    compare(retrySignals.length, 0, "401 permanent ne doit pas programmer de retry")
    verify(pane.statusText.indexOf("URL") !== -1, pane.statusText)
}

// M7 : err.message de net.js est TECHNIQUE (anglais : "timeout",
    // "network", "response too large"...). L'UI ne doit afficher que des
    // libellés français dérivés de err.kind (+ httpStatus pour le kind http).
    function test_M7_error_kinds_map_to_french_labels() {
        const pane = createPane()
        compare(pane.errorLabel({ kind: "network" }), "problème de connexion")
        compare(pane.errorLabel({ kind: "timeout" }), "délai dépassé")
        compare(pane.errorLabel({ kind: "http", httpStatus: 503 }), "erreur serveur (HTTP 503)")
        compare(pane.errorLabel({ kind: "http" }), "erreur serveur")
        compare(pane.errorLabel({ kind: "too-large" }), "réponse trop volumineuse")
        compare(pane.errorLabel({ kind: "aborted" }), "requête annulée")
        compare(pane.errorLabel({ kind: "hors-catalogue" }), "erreur inconnue")
        compare(pane.errorLabel(null), "erreur inconnue")
    }
}
