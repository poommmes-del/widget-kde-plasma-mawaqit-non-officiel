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

    function tearDown() {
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
            fail: function(kind) {
                if (call.settled) return
                call.settled = true
                const err = new Error(kind)
                err.kind = kind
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
        pane.retryHelper.retryScheduled.connect(function(delay) { retrySignals.push(delay) })
        if (props) {
            for (const k in props)
                pane[k] = props[k]
        }
        return pane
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
        compare(pane.statusText, "")
        wait(120)
        compare(calls.length, 1)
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
        const pane = createPane({ searchTimeoutMs: 40 })
        setQuery(pane, "lyon")
        pane.performSearch()
        compare(calls.length, 1)
        wait(150)
        verify(calls[0].aborted, "l'expiration doit avorter le handle (F-11/F-12)")
        compare(calls[0].abortReason, "timeout")
        compare(retrySignals.length, 1, "une expiration = exactement UN retry (F-12)")
        // La requête du retry ré-armerait le timeout de 40 ms : on le
        // rallonge pour garder la chaîne observable jusqu'au settle manuel.
        pane.searchTimeoutMs = 60000
        // Premier délai RetryHelper = 2^1 × 1000 = 2000 ms.
        wait(2400)
        compare(calls.length, 2, "exactement une requête de retry émise")
        calls[1].resolve("[]")
        compare(retrySignals.length, 1)
        wait(2400)
        compare(calls.length, 2, "le settle termine la chaîne, pas de 3e essai")
    }

    function test_F11_geo_trial_timer_aborts_and_exhausts() {
        const pane = createPane({ geoLocationEnabled: true, geoAttemptTimeoutMs: 40 })
        pane.autoLocate()
        compare(calls.length, 1)
        verify(calls[0].url.indexOf("ipwho") > 0, "endpoint 1 = ipwho.is")
        verify(pane.geoRequest !== null, "geoRequest doit conserver le handle")
        wait(150)
        verify(calls[0].aborted, "le timer de tentative doit avorter le handle (F-11)")
        compare(calls[0].abortReason, "timeout")
        wait(300)
        compare(calls.length, 2, "endpoint 2 caténé après expiration")
        verify(calls[1].url.indexOf("ipapi") > 0)
        verify(calls[1].aborted, "2e tentative expirée aussi → annulée")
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
        wait(50)
        compare(calls.length, 2)
        calls[1].resolve('{"success":false}')
        wait(50)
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
}
