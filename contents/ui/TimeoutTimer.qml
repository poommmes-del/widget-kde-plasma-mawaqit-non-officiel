// TimeoutTimer.qml — Reusable fetch timeout guard.
//
// Each network call site needs to:
//   1. Hold a fetchId (anti-race against newer requests)
//   2. Hold an abortFn (cancel the XHR on timeout or abort)
//   3. Restart on each new fetch
//   4. Guard onTriggered by fetchId equality
//
// This wrapper centralises that pattern. Site-specific behaviour lives in
// the `onTimeout` signal handler at the call site.
import QtQuick

Item {
    id: root

    // === Config ===
    property int intervalMs: 8000
    // Verification: triggered callback only fires if `currentFetchId`
    // matches the value passed to start(). Prevents stale timeouts from
    // a previous fetch aborting a newer one.
    property int currentFetchId: -1

    // === Public API ===
    // Begin (or restart) a guard for fetch `id`. `abort` is invoked with the
    // reason "timeout" when the timer expires, or with no argument through
    // cancel(). Safe to call repeatedly.
    function start(id, abort) {
        currentFetchId = id
        abortFn = abort
        // LOG-18 : resynchronise l'intervalle à chaque armement (la
        // propriété a pu changer depuis la création).
        timer.interval = root.intervalMs
        timer.restart()
    }
    // Success path: disarm and forget abortFn WITHOUT invoking it (the
    // request that just completed must not be aborted).
    function stop() {
        timer.stop()
        abortFn = null
        currentFetchId = -1
    }
    // Abandon path (mosque change, superseded fetch): disarm, forget
    // abortFn and actually invoke it (kills the in-flight XHR).
    function cancel() {
        const fn = abortFn
        stop()
        // LOG-18 : un abort qui lève ne doit pas interrompre les autres
        // annulations enchaînées par l'appelant (abortActiveRequests).
        if (fn) { try { fn() } catch (e) {} }
    }
    // True if a guard is currently running for `id`.
    function isActive(id) {
        return currentFetchId === id && timer.running
    }

    // === Internal ===
    property var abortFn: null
    signal timeout(int fetchId)

    Timer {
        id: timer
        interval: root.intervalMs
        repeat: false
        onTriggered: {
            const id = root.currentFetchId
            const fn = root.abortFn
            // Invalider l'ID AVANT abortFn : le callback déclenché par
            // l'abort doit échouer aux gardes fetchId (inoffensif).
            root.currentFetchId = -1
            root.abortFn = null
            // LOG-18 : le signal timeout part TOUJOURS, même si l'abort
            // lève — sinon l'appelant (statuts, retry) reste pendu.
            if (fn) { try { fn("timeout") } catch (e) {} }
            root.timeout(id)
        }
    }
}
