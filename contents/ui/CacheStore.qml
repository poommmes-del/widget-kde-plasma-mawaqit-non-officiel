// Debounced cache writes (1500ms window).
// All property-style cache mutations route through here to coalesce disk I/O.
import QtQuick

QtObject {
    id: store

    property var settings: null
    property int debounceMs: 1500

    signal flushed()

    property var _pending: ({})
    property var _values: ({})

    // Timer as a property (not a child) avoids the "non-existent default
    // property" error in QtObject and still works for scheduling.
    property Timer _flushTimer: Timer {
        interval: store.debounceMs
        repeat: false
        onTriggered: store._flushNow()
    }

    function _flushNow() {
        if (!_flushTimer.running && Object.keys(_pending).length === 0) return
        const pendingKeys = Object.keys(_pending)
        _pending = ({})
        if (!settings) return
        for (let i = 0; i < pendingKeys.length; ++i) {
            const k = pendingKeys[i]
            if (k in _values) {
                settings[k] = _values[k]
            }
        }
        flushed()
    }

    function setProperty(key, value) {
        if (getProperty(key, undefined) === value) return
        _values[key] = value
        _pending[key] = true
        _flushTimer.restart()
    }

    function getProperty(key, fallback) {
        if (key in _values) return _values[key]
        if (settings && key in settings) return settings[key]
        return fallback
    }

    function clear(keys) {
        if (keys && keys.length) {
            for (let i = 0; i < keys.length; ++i) {
                const k = keys[i]
                delete _values[k]
                if (settings) settings[k] = ""
            }
        }
        _flushTimer.stop()
        _pending = ({})
    }

    function flushImmediate() {
        _flushTimer.stop()
        _flushNow()
    }

    function loadCachedConfData() {
        const raw = settings ? settings.cachedConfData : ""
        if (!raw) return null
        try { return JSON.parse(raw) } catch (e) { return null }
    }

    function loadCachedAnnouncements() {
        const raw = settings ? settings.cachedAnnouncements : ""
        if (!raw) return []
        try {
            const arr = JSON.parse(raw)
            return Array.isArray(arr) ? arr : []
        } catch (e) { return [] }
    }

    function loadCachedWeather() {
        const raw = settings ? settings.cachedWeatherData : ""
        if (!raw) return null
        try { return JSON.parse(raw) } catch (e) { return null }
    }
}
