// Debounced cache writes (1500ms window).
// All property-style cache mutations route through here to coalesce disk I/O.
import QtQuick

QtObject {
    id: store

    // Contrat I-2 (décidé) : `settings` est sensé STABLE pendant toute la vie
    // du store — dans le plasmoid, c'est Plasmoid.configuration, qui ne change
    // jamais d'identité. Le flush écrit dans la valeur COURANTE de `settings` ;
    // réassigner cette propriété pendant la fenêtre de debounce n'est PAS pris
    // en charge (les valeurs en attente partiraient dans le nouvel objet sans
    // garantie de cohérence). Aucun chemin de production ne réassigne.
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

    // m-34 : le garde `settings` passe EN PREMIER — vider `_pending` avant
    // ce test détruisait les écritures au lieu de les différer, et
    // `flushed()` partait quand même (mentant sur l'état du fichier).
    // Sans `settings`, les écritures restent en file et partiront au
    // prochain flush après réassignation.
    function _flushNow() {
        if (!store.settings) return
        if (!store._flushTimer.running && Object.keys(store._pending).length === 0) return
        const pendingKeys = Object.keys(store._pending)
        store._pending = ({})
        for (let i = 0; i < pendingKeys.length; ++i) {
            const k = pendingKeys[i]
            if (k in store._values) {
                // LOG-18 : capturer + retirer le shadow AVANT l'écriture.
                // L'écriture settings peut réentrer (binding → setProperty
                // même clé) : supprimer après écraserait la valeur neuve.
                const v = store._values[k]
                delete store._values[k]
                store.settings[k] = v
            }
        }
        flushed()
    }

    function setProperty(key, value) {
        if (getProperty(key, undefined) === value) return
        store._values[key] = value
        store._pending[key] = true
        store._flushTimer.restart()
    }

    function getProperty(key, fallback) {
        if (key in store._values) return store._values[key]
        if (store.settings && key in store.settings) return store.settings[key]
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
            if (k in store._values) delete store._values[k]
            // ARC-05 : valeur vide typée selon la clé — les clés Int
            // (suffixe Ts / *Version) reviennent à 0, pas à "" (violait le
            // contrat KConfig Int et forçait des Number("") défensifs).
            const isIntKey = k.slice(-2) === "Ts" || k.indexOf("Version") >= 0
            setProperty(k, isIntKey ? 0 : "")
        }
    }

    function flushImmediate() {
        store._flushTimer.stop()
        _flushNow()
    }

    // Les lecteurs passent par getProperty (pending-aware) : un clear DIFFÉRÉ
    // (F-14) doit être visible de la même exécution que la purge — sinon un
    // purge-de-schéma mise en file serait re-hydraté dans la foulée depuis
    // `settings`, annulant l'effet du bump pour ce lancement.
    // ARC-07 : diagnostic gaté par la clé cachée debugLog (défaut false).
    function _logError(msg) {
        if (store.settings && store.settings.debugLog) console.log(msg)
    }

    // LOG-11 : « vide » (null/[]) ≠ « corrompu » (undefined : chaîne non
    // vide mais imparseable, ou type JSON invalide pour les annonces).
    // L'hydratation purge les corrompus quel que soit le slug.
    function loadCachedConfData() {
        const raw = getProperty("cachedConfData", "")
        if (!raw) return null
        try { return JSON.parse(raw) } catch (e) { _logError("Cached conf parse error: " + e); return undefined }
    }

    function loadCachedAnnouncements() {
        const raw = getProperty("cachedAnnouncements", "")
        if (!raw) return []
        try {
            const arr = JSON.parse(raw)
            if (!Array.isArray(arr)) { _logError("Cached announcements: not an array"); return undefined }
            return arr
        } catch (e) { _logError("Cached announcements parse error: " + e); return undefined }
    }
    // loadCachedWeather supprimé (LOG-11) : loader mort, contournait la
    // validation tryReadWeatherCache (payload météo = fetcher uniquement).
}
