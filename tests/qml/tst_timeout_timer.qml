import QtQuick 2.15
import QtTest 1.3

// Contrat TimeoutTimer (Task 1, F-01) : stop() désarme SANS aborter,
// cancel() désarme ET aborte, l'expiration invalide l'ID avant d'appeler
// abortFn (callback inoffensif) puis émet timeout(fetchId).
TestCase {
    name: "TimeoutTimerContract"

    property var created: []
    property int abortCalls: 0
    property int idAtAbort: -99
    property var reasonAtAbort: null
    property var seq: []

    // `tearDown()` n'est PAS un hook du TestCase QML (seuls init/cleanup/
    // initTestCase/cleanupTestCase existent) : les gardes n'étaient jamais
    // détruits et leurs timers restaient armés d'un test à l'autre.
    function cleanup() {
        for (let i = created.length - 1; i >= 0; --i) {
            if (created[i]) created[i].destroy()
        }
        created = []
    }

    function createGuard(intervalMs) {
        const comp = Qt.createComponent("../../contents/ui/TimeoutTimer.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const g = comp.createObject(this, { intervalMs: intervalMs })
        verify(g !== null)
        created.push(g)
        return g
    }

    // stop() = chemin succès : désarme + efface abortFn, ne JAMAIS avorte.
    function test_stop_disarms_without_calling_abortFn() {
        const g = createGuard(40)
        abortCalls = 0
        g.start(7, function() { abortCalls++ })
        verify(g.isActive(7))
        g.stop()
        compare(abortCalls, 0, "stop() ne doit pas appeler abortFn")
        compare(g.isActive(7), false)
        compare(g.currentFetchId, -1)
        wait(80) // délai dépassé : le timer est bien désarmé
        compare(abortCalls, 0)
    }

    // stop() efface abortFn : un cancel() ultérieur est un no-op total.
    function test_stop_clears_abortFn() {
        const g = createGuard(40)
        abortCalls = 0
        g.start(1, function() { abortCalls++ })
        g.stop()
        g.cancel()
        compare(abortCalls, 0)
    }

    // cancel() = chemin abandon : désarme ET appelle abortFn exactement une fois.
    function test_cancel_calls_abortFn_once() {
        const g = createGuard(40)
        abortCalls = 0
        g.start(3, function() { abortCalls++ })
        g.cancel()
        compare(abortCalls, 1, "cancel() doit appeler abortFn")
        compare(g.isActive(3), false)
        compare(g.currentFetchId, -1)
        wait(80)
        compare(abortCalls, 1, "timer désarmé, pas de re-déclenchement")
    }

    // Expiration : ID invalidé AVANT abortFn, abortFn appelée avec la raison
    // "timeout", puis signal timeout(fetchId) — dans cet ordre.
    function test_expiry_invalidates_id_then_aborts_then_signals() {
        const g = createGuard(20)
        abortCalls = 0
        idAtAbort = -99
        reasonAtAbort = null
        seq = []
        g.timeout.connect(function(fetchId) { seq.push("signal:" + fetchId) })
        g.start(42, function(reason) {
            abortCalls++
            idAtAbort = g.currentFetchId
            reasonAtAbort = reason
            seq.push("abort")
        })
        wait(120)
        compare(seq.length, 2)
        compare(seq[0], "abort", "abortFn avant le signal timeout")
        compare(seq[1], "signal:42")
        compare(abortCalls, 1)
        compare(idAtAbort, -1, "ID invalidé AVANT l'appel à abortFn")
        compare(reasonAtAbort, "timeout",
            "l'expiration passe la raison timeout (settlement unique F-02)")
        verify(!g.isActive(42))
    }
}
