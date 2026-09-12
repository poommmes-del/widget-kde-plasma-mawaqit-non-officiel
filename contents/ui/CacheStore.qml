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

    // F-14 : purge groupée et DIFFÉRÉE. Les clés ciblées passent par le même
    // chemin debounce que setProperty (écrire "" = vider). On ne touche NI au
    // timer global NI aux _values/_pending des autres clés — un clear() ne
    // perd plus les writes en attente d'un autre tableau. setProperty compare
    // avant de muter : une clé déjà vide n'est jamais réécrite, donc une
    // purge de démarrage ne se répète pas à chaque lancement.
    function clear(keys) {
        if (!keys || !keys.length) return
        for (let i = 0; i < keys.length; ++i) {
            const k = keys[i]
            if (k in _values) delete _values[k]
            setProperty(k, "")
        }
    }

    function flushImmediate() {
        _flushTimer.stop()
        _flushNow()
    }

    // Les lecteurs passent par getProperty (pending-aware) : un clear DIFFÉRÉ
    // (F-14) doit être visible de la même exécution que la purge — sinon un
    // purge-de-schéma mise en file serait re-hydraté dans la foulée depuis
    // `settings`, annulant l'effet du bump pour ce lancement.
    function loadCachedConfData() {
        const raw = getProperty("cachedConfData", "")
        if (!raw) return null
        try { return JSON.parse(raw) } catch (e) { return null }
    }

    function loadCachedAnnouncements() {
        const raw = getProperty("cachedAnnouncements", "")
        if (!raw) return []
        try {
            const arr = JSON.parse(raw)
            return Array.isArray(arr) ? arr : []
        } catch (e) { return [] }
    }

    function loadCachedWeather() {
        const raw = getProperty("cachedWeatherData", "")
        if (!raw) return null
        try { return JSON.parse(raw) } catch (e) { return null }
    }
}
