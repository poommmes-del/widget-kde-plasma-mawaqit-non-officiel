import QtQuick 2.15
import QtTest 1.3
import "../../contents/code/net.js" as Net

// TST-10 : net.js exécuté sous le moteur QML (V4), chemins sans réseau.
// Les URLs sont rejetées AVANT open() (allowedHosts obligatoire, schéma,
// userinfo) : aucun trafic. L'abort d'une requête PENDANTE n'est pas
// testable ici : le global XMLHttpRequest du moteur V4 est non-writable
// (« Invalid write to global property », vérifié) — ce chemin est couvert
// par les mocks Node de net.test.mjs. Seul l'abort après settlement
// (settle-once) est affirmé sous V4.
TestCase {
    name: "NetEngineContract"

    property var calls: null
    property var handle: null
    property bool fakeUsed: false

    function resetCapture() {
        calls = { ok: 0, err: 0, errKind: "", result: null }
        handle = null
    }

    function start(url, opts) {
        resetCapture()
        handle = Net.httpGetAsync(url,
            function(r) { calls.ok++; calls.result = r },
            function(e) { calls.err++; calls.errKind = e && e.kind ? String(e.kind) : "?" },
            opts)
        return handle
    }

    function test_missing_allowed_hosts_fails_closed() {
        start("https://mawaqit.net/x", undefined)
        compare(calls.ok, 0)
        compare(calls.err, 1)
        compare(calls.errKind, "network")
        verify(handle && handle.settled === true,
               "rejet synchrone : handle déjà settled")
    }

    function test_empty_allowed_hosts_fails_closed() {
        start("https://mawaqit.net/x", { allowedHosts: [] })
        compare(calls.err, 1)
        compare(calls.errKind, "network")
    }

    function test_null_allowed_hosts_fails_closed() {
        start("https://mawaqit.net/x", { allowedHosts: null })
        compare(calls.err, 1)
        compare(calls.errKind, "network")
    }

    function test_http_scheme_rejected() {
        start("http://mawaqit.net/x", { allowedHosts: ["mawaqit.net"] })
        compare(calls.err, 1)
        compare(calls.errKind, "network")
    }

    function test_host_outside_allowlist_rejected() {
        start("https://evil.example/x", { allowedHosts: ["mawaqit.net"] })
        compare(calls.err, 1)
        compare(calls.errKind, "network")
    }

    function test_userinfo_rejected() {
        start("https://user@mawaqit.net/x", { allowedHosts: ["mawaqit.net"] })
        compare(calls.err, 1)
        compare(calls.errKind, "network")
    }

    function test_settle_once_abort_after_reject() {
        start("https://mawaqit.net/x", undefined)
        compare(calls.err, 1)
        handle.abort()
        compare(calls.err, 1, "abort après settlement ne doit rien ré-émettre")
        compare(calls.ok, 0)
    }

}
