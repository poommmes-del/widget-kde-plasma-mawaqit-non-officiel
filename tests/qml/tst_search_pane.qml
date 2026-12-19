import QtQuick 2.15
import QtTest 1.3
import QtQuick.Window

// F-11 : le pane de recherche conserve son handle httpGetAsync pour la
// géolocalisation, l'annule réellement à chaque chemin (nouvelle géoloc,
// resetState, destruction, révocation du consentement) et le timer de
// tentative dédié catène les endpoints sans réseau infini.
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

    // `tearDown()` n'est PAS un hook du TestCase QML (seuls init/cleanup/
    // initTestCase/cleanupTestCase existent) : les panes n'étaient jamais
    // détruits, et leurs timers de timeout/retry restaient armés d'un test à
    // l'autre. D'où `cleanup()`.
    function cleanup() {
        for (let i = created.length - 1; i >= 0; i--)
            created[i].destroy()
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
        return call
    }

    function createPane(props) {
        calls = []
        const comp = Qt.createComponent("SearchPaneHost.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const host = comp.createObject(hostPanel.contentItem, {})
        verify(host !== null && host.pane !== null)
        created.push(host)
        const pane = host.pane
        pane.httpGet = fakeTransport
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

    function setQuery(pane, text) {
        const field = findChild(pane, "searchField")
        verify(field !== null, "searchField doit être atteignable (objectName)")
        field.text = text
    }

    // Valeur par défaut demandée par le brief : 6 s pour la géolocalisation.
    function test_geo_timeout_default_is_six_seconds() {
        const pane = createPane()
        compare(pane.geoAttemptTimeoutMs, 6000)
    }

    function test_F11_new_geolocation_aborts_previous() {
        const pane = createPane({ geoLocationEnabled: true, geoAttemptTimeoutMs: 60000 })
        pane.autoLocate()
        compare(calls.length, 1)
        verify(pane.geoRequest !== null, "geoRequest doit conserver le handle")
        pane.autoLocate()
        compare(calls.length, 2)
        verify(calls[0].aborted, "la géoloc précédente doit être annulée (F-11)")
        compare(calls[0].abortReason, "aborted")
    }

    function test_F11_reset_state_aborts_inflight_geo_without_retry() {
        const pane = createPane({ geoLocationEnabled: true, geoAttemptTimeoutMs: 60000 })
        pane.autoLocate()
        compare(calls.length, 1)
        pane.resetState()
        verify(calls[0].aborted, "resetState doit annuler la requête en vol (F-11)")
        verify(pane.geoRequest === null)
        compare(pane.statusText, "", "resetState vide le statut")
    }

    function test_F11_destruction_aborts_pending_requests() {
        const pane = createPane({ geoLocationEnabled: true, geoAttemptTimeoutMs: 60000 })
        pane.autoLocate()
        const pending = calls[0]
        const host = created[created.length - 1]
        created.splice(created.indexOf(host), 1)
        host.destroy()
        // destroy() met les enfants sur la liste « doomed » : onDestruction
        // part à la boucle d'événements suivante.
        wait(50)
        verify(pending.aborted, "Component.onDestruction doit annuler (F-11)")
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

    function test_F11_geo_success_fills_field_and_searches_locally() {
        const rows = [["grande-mosquee-de-lyon", "Grande Mosquée de Lyon",
            "1 rue de la République", "Lyon", "69001"]]
        let providerCalls = 0
        const pane = createPane({
            geoLocationEnabled: true,
            geoAttemptTimeoutMs: 60000,
            worldEntriesProvider: function() { providerCalls += 1; return rows }
        })
        pane.autoLocate()
        calls[0].resolve('{"city":"Lyon"}')
        compare(calls.length, 1, "la recherche locale ne doit faire aucun appel réseau")
        compare(providerCalls, 1)
        const field = findChild(pane, "searchField")
        compare(field.text, "Lyon")
        compare(pane.statusText, "1 résultat")
        const list = findChild(pane, "resultsList")
        compare(list.count, 1)
        verify(pane.geoRequest === null, "handle géo cleared après succès")
    }

    function test_F11_geo_coordinates_show_four_nearest_mosques() {
        const rows = [
            ["mosquee-salam-suresnes", "Mosquée Salam", "5 Rue des Velettes", "Suresnes", "92150", 48.8754612, 2.2274346],
            ["mosquee-arrahma-puteaux", "Mosquée Arrahma", "1 Rue X", "Puteaux", "92800", 48.8843, 2.2392],
            ["institut-ibn-badis-nanterre", "Institut Ibn Badis", "1 Rue Y", "Nanterre", "92000", 48.8925, 2.2190],
            ["mosquee-rueil", "Mosquée de Rueil-Malmaison", "20 Rue des Mazurières", "Malmaison", "92500", 48.8640, 2.1900],
            ["grande-mosquee-lyon", "Grande Mosquée de Lyon", "1 Rue de la Paix", "Lyon", "69001", 45.7600, 4.8300],
        ]
        let providerCalls = 0
        const pane = createPane({
            geoLocationEnabled: true,
            geoAttemptTimeoutMs: 60000,
            worldEntriesProvider: function() { providerCalls += 1; return rows }
        })
        pane.autoLocate()
        calls[0].resolve('{"success":true,"city":"Suresnes","latitude":48.8754612,"longitude":2.2274346}')
        wait(180)
        compare(calls.length, 1, "la recherche de proximité reste locale")
        compare(providerCalls, 1)
        const field = findChild(pane, "searchField")
        compare(field.text, "Suresnes")
        compare(pane.statusText, "4 résultats")
        const list = findChild(pane, "resultsList")
        compare(list.count, 4)
        compare(list.model.get(0).name, "Mosquée Salam")
        compare(list.model.get(1).name, "Mosquée Arrahma")
        compare(list.model.get(3).name, "Mosquée de Rueil-Malmaison")
        verify(pane.geoRequest === null, "handle géo cleared après succès")
    }

    function test_F11_geo_disabled_does_nothing() {
        const pane = createPane()
        pane.autoLocate()
        compare(calls.length, 0)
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
