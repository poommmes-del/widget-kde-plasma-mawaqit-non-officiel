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
    // Begin (or restart) a guard for fetch `id`. `abort` is called on
    // timeout or when stop() is invoked. Safe to call repeatedly.
    function start(id, abort) {
        currentFetchId = id
        abortFn = abort
        timer.restart()
    }
    function stop() {
        timer.stop()
        abortFn = null
        currentFetchId = -1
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
            root.stop()
            if (fn) fn()
            root.timeout(id)
        }
    }
}
