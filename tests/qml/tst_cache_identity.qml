import QtQuick 2.15
import QtTest 1.3

// Task 4 — F-03/F-04/F-08/F-14 : identité de cache par mosquée (slug +
// version + TTL aux deux tableaux persistés), annonces jamais brutes au
// modèle, clear() groupé/différé/préservant les pending writes des autres.
//
// Zéro réseau : enableWeather=false et targetUrl vide À LA CRÉATION —
// Component.onCompleted → fetchNextPrayer est gate (`!rawUrl`). Le
// « démarrage simulé » = settings remplis après création, puis appel
// explicite de hydrateFromCache() (le corps du Component.onCompleted).
TestCase {
    name: "CacheIdentity"

    property var created: []

    // `cleanup()` est le hook du TestCase QML — `tearDown()` n'existe pas et
    // n'était jamais appelé : chaque backend de ce fichier vivait jusqu'à la
    // fin de la suite, timers et file d'écritures compris.
    function cleanup() {
        for (let i = 0; i < created.length; ++i) {
            if (created[i]) created[i].destroy()
        }
        created = []
    }

    // existingSettings (optionnel) : réutilise un objet de config existant —
    // simule un second démarrage physique sur les mêmes clés KConfig.
    function createBackend(existingSettings) {
        const comp = Qt.createComponent("../../contents/ui/MawaqitBackend.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const settings = existingSettings || Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject {\n' +
            'property string targetUrl: ""\n' +
            'property string urlLocale: "fr"\n' +
            'property bool enableWeather: false\n' +
            'property bool enableHtmlFallback: true\n' +
            'property string cachedConfData: ""\n' +
            'property var cachedConfDataTs: 0\n' +
            'property var cachedConfDataVersion: 2\n' +
            'property string cachedConfSlug: ""\n' +
            'property string cachedWeatherData: ""\n' +
            'property var cachedWeatherDataTs: 0\n' +
            'property var cachedWeatherDataVersion: 3\n' +
            'property string cachedWeatherUuid: ""\n' +
            'property string cachedWeatherCity: ""\n' +
            'property string cachedMosqueUuid: ""\n' +
            'property string cachedMosqueSlug: ""\n' +
            'property string cachedAnnouncements: ""\n' +
            'property var cachedAnnouncementsTs: 0\n' +
            'property string cachedAnnouncementsSlug: ""\n' +
            'property var cachedAnnouncementsVersion: 1\n}',
            this, "FakeSettings")
        const b = comp.createObject(this, { settings: settings })
        verify(b !== null)
        b.timersActive = false
        created.push(b)
        if (!existingSettings) created.push(settings)
        return { b: b, settings: settings }
    }

    function uuidA() { return "11111111-1111-1111-1111-111111111111" }
    function uuidB() { return "22222222-2222-2222-2222-222222222222" }
    function annJson(title) {
        return JSON.stringify([{ id: 1, title: title, content: "", image: "",
                                 updated: "", isDesktop: true }])
    }
    function okTimes() {
        return ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00"]
    }
    function nowSec() { return Math.floor(Date.now() / 1000) }

    // F-03 + F-04 : cache de la mosquée A, cible B → ni annonces hydratées
    // ni UUID restauré ; les deux caches hétérogènes sont purgés.
    function test_cache_mosquee_a_jamais_hydrate_pour_cible_b() {
        const fx = createBackend()
        fx.settings.targetUrl = "https://mawaqit.net/fr/b"
        fx.settings.cachedAnnouncements = annJson("Annonce A")
        fx.settings.cachedAnnouncementsTs = nowSec()
        fx.settings.cachedAnnouncementsSlug = "a"
        fx.settings.cachedAnnouncementsVersion = fx.b.announcementsCacheVersion
        fx.settings.cachedMosqueUuid = uuidA()
        fx.settings.cachedMosqueSlug = "a"
        fx.b.hydrateFromCache()
        compare(fx.b.announcements.length, 0, "annonces de A jamais hydratées pour B")
        compare(fx.b.mosqueUuid, "", "UUID de A jamais restauré pour B")
        compare(fx.b.pCache.getProperty("cachedAnnouncements", "X"), "", "cache annonces purgé")
        compare(fx.b.pCache.getProperty("cachedAnnouncementsSlug", "X"), "")
        compare(fx.b.pCache.getProperty("cachedMosqueUuid", "X"), "", "cache UUID purgé")
        compare(fx.b.pCache.getProperty("cachedMosqueSlug", "X"), "")
        compare(fx.b.pFetcher.announcementsLastFetchSlug, "")
        compare(fx.b.pFetcher.announcementsLastFetchTsSec, 0)
    }

    // F-04 : slug + version + TTL réunis → hydratation, et les marqueurs TTL
    // mémoire survivent au redémarrage (pas de re-fetch systématique).
    function test_announces_fraiches_hydratees_et_ttl_restaure() {
        const fx = createBackend()
        fx.settings.targetUrl = "https://mawaqit.net/fr/a"
        fx.settings.cachedAnnouncements = annJson("Annonce A")
        fx.settings.cachedAnnouncementsTs = nowSec() - 60
        fx.settings.cachedAnnouncementsSlug = "a"
        fx.settings.cachedAnnouncementsVersion = fx.b.announcementsCacheVersion
        fx.b.hydrateFromCache()
        compare(fx.b.announcements.length, 1)
        compare(fx.b.announcements[0].title, "Annonce A")
        compare(fx.b.pFetcher.announcementsLastFetchSlug, "a")
        compare(fx.b.pFetcher.announcementsLastFetchTsSec, nowSec() - 60)
    }

    // F-04 : hors TTL (5 min) → pas d'hydratation + purge des 4 clés.
    function test_announces_expirees_purgees() {
        const fx = createBackend()
        fx.settings.targetUrl = "https://mawaqit.net/fr/a"
        fx.settings.cachedAnnouncements = annJson("Vieille")
        fx.settings.cachedAnnouncementsTs = nowSec() - 360
        fx.settings.cachedAnnouncementsSlug = "a"
        fx.settings.cachedAnnouncementsVersion = fx.b.announcementsCacheVersion
        fx.b.hydrateFromCache()
        compare(fx.b.announcements.length, 0)
        compare(fx.b.pCache.getProperty("cachedAnnouncements", "X"), "")
        // ARC-05 : clear() typé — les clés Int (Ts/Version) reviennent à 0.
        compare(fx.b.pCache.getProperty("cachedAnnouncementsTs", -1), 0)
        compare(fx.b.pCache.getProperty("cachedAnnouncementsSlug", "X"), "")
        compare(fx.b.pCache.getProperty("cachedAnnouncementsVersion", -1), 0)
    }

    // F-14(3) : la purge de démarrage est différée ; un second démarrage sur
    // les mêmes clés (déjà vides après flush) ne réécrit RIEN — pas de
    // purge-boucle à chaque lancement.
    function test_redemarrage_offline_sans_repurge() {
        const fx = createBackend()
        fx.settings.targetUrl = "https://mawaqit.net/fr/a"
        fx.settings.cachedAnnouncements = annJson("Vieille")
        fx.settings.cachedAnnouncementsTs = nowSec() - 360
        fx.settings.cachedAnnouncementsSlug = "a"
        fx.settings.cachedAnnouncementsVersion = fx.b.announcementsCacheVersion
        fx.b.hydrateFromCache()
        verify(fx.b.pCache._pending.cachedAnnouncements === true,
            "lancement 1 : purge mise en file debounce")
        fx.b.pCache.flushImmediate()
        compare(fx.settings.cachedAnnouncements, "")
        // Second démarrage simulé : rien de neuf en file d'écriture.
        fx.b.hydrateFromCache()
        verify(fx.b.pCache._pending.cachedAnnouncements === undefined,
            "lancement 2 : aucune re-écriture des clés déjà vides")
        // Second vrai composant sur les mêmes settings (Component.onCompleted
        // complet, targetUrl remise à vide pour garder le fetch gate).
        fx.settings.targetUrl = ""
        const fx2 = createBackend(fx.settings)
        compare(Object.keys(fx2.b.pCache._pending).length, 0,
            "second démarrage offline : clés stables, zéro pending write")
        compare(fx2.b.announcements.length, 0)
    }

    // F-03 : l'UUID persistant n'est restauré (et conservé) que si le slug
    // persisté avec lui est la cible courante.
    function test_uuid_restaure_uniquement_si_slug_courant() {
        const fx = createBackend()
        fx.settings.targetUrl = "https://mawaqit.net/fr/a"
        fx.settings.cachedMosqueUuid = uuidA()
        fx.settings.cachedMosqueSlug = "a"
        fx.b.hydrateFromCache()
        compare(fx.b.mosqueUuid, uuidA())
        compare(fx.b.pCache.getProperty("cachedMosqueUuid", ""), uuidA(),
            "UUID valide conservé")
    }

    // F-03 : clearMosqueState (changement de cible) remet mosqueUuid à "" ET
    // purge les clés identité météo/UUID de l'ancienne mosquée.
    function test_clear_mosque_state_remplace_uuid_et_purge_identite() {
        const fx = createBackend()
        fx.settings.targetUrl = "https://mawaqit.net/fr/b"
        fx.b.mosqueUuid = uuidA()
        fx.settings.cachedMosqueUuid = uuidA()
        fx.settings.cachedMosqueSlug = "a"
        fx.settings.cachedWeatherData = "{\"temp_C\":\"20\"}"
        fx.settings.cachedWeatherUuid = uuidA()
        fx.b.clearMosqueState()
        compare(fx.b.mosqueUuid, "", "F-03 : mosqueUuid remis à vide")
        compare(fx.b.temperature, "")
        compare(fx.b.pCache.getProperty("cachedMosqueUuid", "X"), "")
        compare(fx.b.pCache.getProperty("cachedMosqueSlug", "X"), "")
        compare(fx.b.pCache.getProperty("cachedWeatherData", "X"), "")
        compare(fx.b.pCache.getProperty("cachedWeatherUuid", "X"), "")
    }

    // F-03 : l'exception « payload sans UUID » ne vaut QUE pour le slug
    // courant ; un payload d'un autre slug ne restaure ni ne conserve.
    function test_uuid_payload_etranger_necrase_pas_la_cible() {
        const fx = createBackend()
        fx.settings.targetUrl = "https://mawaqit.net/fr/a"
        // Payload d'un autre slug, sans UUID → l'UUID périmé est effacé.
        fx.b.mosqueUuid = uuidA()
        fx.b.updateNextPrayer({ name: "X", times: okTimes(), slug: "autre", mosqueUuid: "" })
        compare(fx.b.mosqueUuid, "", "slug divergent sans UUID → pas d'héritage")
        // Payload d'un autre slug AVEC UUID → jamais écrit sur la cible.
        fx.b.mosqueUuid = uuidA()
        fx.b.updateNextPrayer({ name: "X", times: okTimes(), slug: "autre", mosqueUuid: uuidB() })
        compare(fx.b.mosqueUuid, uuidA(), "UUID d'une autre mosquée jamais écrit")
        // Payload du slug courant → application normale.
        fx.b.mosqueUuid = ""
        fx.b.updateNextPrayer({ name: "X", times: okTimes(), slug: "a", mosqueUuid: uuidB() })
        compare(fx.b.mosqueUuid, uuidB())
    }

    // F-08 : le modèle ne voit JAMAIS le brut (types validés, host filtré) ;
    // F-04 : slug + version écrits avec le payload, via le chemin debounce.
    function test_update_announcements_jamais_le_brut_et_identite_ecrite() {
        const fx = createBackend()
        fx.settings.targetUrl = "https://mawaqit.net/fr/a"
        fx.b.updateAnnouncements([
            { title: { junk: 1 }, content: "texte",
              image: "https://evil.example.com/a.png", id: "x", isDesktop: true }
        ])
        compare(fx.b.announcements.length, 1)
        compare(fx.b.announcements[0].title, "", "objet → défaut '', jamais rendu brut")
        compare(fx.b.announcements[0].image, "", "host non sûr rejeté")
        compare(fx.b.announcements[0].id, "", "id non-numeric → ''")
        const cached = fx.b.pCache.getProperty("cachedAnnouncements", "")
        verify(cached.indexOf("evil.example.com") === -1, "payload non sûr jamais sérialisé")
        verify(fx.b.pCache._pending.cachedAnnouncements === true, "écriture différée (F-14)")
        compare(fx.b.pCache.getProperty("cachedAnnouncementsSlug", "X"), "a")
        compare(fx.b.pCache.getProperty("cachedAnnouncementsVersion", 0),
            fx.b.announcementsCacheVersion)
    }

    // F-14 : clear() groupé + différé — ne touche ni le timer global ni les
    // pending writes des autres clés ; idempotent sur une clé déjà vide ;
    // visible IMMÉDIATEMENT des lecteurs load* (même exécution).
    function test_clear_preserve_les_autres_pending_writes() {
        const comp = Qt.createComponent("../../contents/ui/CacheStore.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const settings = Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject {\n' +
            'property string cachedConfSlug: "ancien"\n' +
            'property string cachedConfData: ""\n' +
            'property string cachedAnnouncements: ""\n' +
            'property string cachedWeatherData: ""\n' +
            'property int cachedWeatherDataTs: 0\n}', this, "CacheStoreSettings")
        const store = comp.createObject(this, { debounceMs: 60000, settings: settings })
        created.push(store)
        created.push(settings)
        store.setProperty("cachedWeatherDataTs", 123)
        verify(store._flushTimer.running, "timer armé par setProperty")
        store.clear(["cachedConfSlug"])
        verify(store._flushTimer.running, "F-14 : le timer global n'est pas arrêté")
        verify(store._pending.cachedWeatherDataTs === true, "pending d'une autre clé préservé")
        compare(store.getProperty("cachedConfSlug", "X"), "", "clé ciblée vidée")
        store.flushImmediate()
        compare(settings.cachedConfSlug, "")
        compare(settings.cachedWeatherDataTs, 123, "write des autres clés survit au clear")
        store.clear(["cachedConfSlug"])
        compare(Object.keys(store._pending).length, 0, "clear idempotent : aucune écriture")
        // load* doivent voir le clear EN FILE sans flush (même exécution) :
        // on écrit d'abord « sur le disque » pour que le lecteur non
        // conscience-du-pending trouve la valeur périmée (RED du review).
        store.setProperty("cachedConfData", "{\"a\":1}")
        store.setProperty("cachedWeatherData", "{\"temp_C\":\"9\"}")
        store.flushImmediate()
        verify(store.loadCachedConfData() !== null, "payload écrit visible du load")
        store.clear(["cachedConfData"])
        store.clear(["cachedWeatherData"])
        compare(store.loadCachedConfData(), null, "clear en file visible du load (F-14)")
        verify(typeof store.loadCachedWeather === "undefined", "loadCachedWeather supprimé (LOG-11) : météo passe par tryReadWeatherCache")
        store.setProperty("cachedAnnouncements", "[{\"title\":\"x\"}]")
        store.flushImmediate()
        verify(store.loadCachedAnnouncements().length === 1)
        store.clear(["cachedAnnouncements"])
        compare(store.loadCachedAnnouncements().length, 0, "loadCachedAnnouncements idem")
    }

    // F-14 (review) : le purge-de-schéma mise en file doit être visible du
    // loadCachedConfData de la MÊME exécution — un payload au schéma périmé
    // n'est jamais hydraté au premier lancement après le bump, et la
    // réécriture de version (F-14) n'est pas annulée par une purge ciblée.
    function test_clear_en_file_visible_des_loaders() {
        const fx = createBackend()
        fx.settings.cachedConfDataVersion = 0
        fx.settings.cachedConfData = JSON.stringify({ name: "Vieux Schéma", slug: "",
            times: ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00"] })
        fx.settings.cachedConfSlug = ""
        fx.b.hydrateFromCache()
        compare(fx.b.mosqueName, "", "payload de schéma purgé jamais hydraté")
        compare(fx.b.pCache.loadCachedConfData(), null,
            "loadCachedConfData voit le clear en file (même exécution)")
        compare(fx.b.pCache.getProperty("cachedConfDataVersion", 0),
            fx.b.cacheSchemaVersion,
            "F-14 : la réécriture de version survit à cette exécution")
    }

    // F-14 (review) : la purge d'IDENTITÉ ne touche pas la clé de SCHÉMA —
    // changer de mosquée ne remet pas cachedWeatherDataVersion à zéro
    // (sinon purge-de-schéma fantôme au lancement suivant).
    function test_purge_identite_ne_touche_pas_la_version_de_schema() {
        const fx = createBackend()
        fx.settings.targetUrl = "https://mawaqit.net/fr/b"
        fx.settings.cachedWeatherData = "{\"temp_C\":\"20\"}"
        fx.settings.cachedWeatherUuid = uuidA()
        fx.b.clearMosqueState()
        compare(fx.b.pCache.getProperty("cachedWeatherData", "X"), "")
        compare(fx.b.pCache.getProperty("cachedWeatherUuid", "X"), "")
        compare(fx.b.pCache.getProperty("cachedWeatherDataVersion", -1), 3,
            "clé de schéma intacte après purge d'identité")
    }

    // M6 : après un flush, la valeur de référence est celle du support —
    // une écriture EXTERNE (autre instance, édition KConfig) sur une clé
    // déjà passée par le store doit être visible au prochain getProperty.
    // Avant correctif, `_values` gardait la valeur pour toujours et le
    // shadow annulait toute écriture extérieure.
    function test_m6_valeur_externe_visible_apres_flush() {
        const comp = Qt.createComponent("../../contents/ui/CacheStore.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const settings = Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject {\n' +
            'property string cachedConfSlug: ""\n}', this, "M6Settings")
        const store = comp.createObject(this, { debounceMs: 60000, settings: settings })
        created.push(store)
        created.push(settings)
        store.setProperty("cachedConfSlug", "a")
        store.flushImmediate()
        compare(settings.cachedConfSlug, "a", "valeur flushée sur le support")
        // Écriture externe au store (simulée : autre consommateur du même
        // objet de configuration).
        settings.cachedConfSlug = "b"
        compare(store.getProperty("cachedConfSlug", "?"), "b",
            "valeur externe visible après flush (pas de shadow permanent)")
        // Et pour une clé encore en attente, le shadow DOIT persister.
        store.setProperty("cachedConfSlug", "en vol")
        settings.cachedConfSlug = "externe"
        compare(store.getProperty("cachedConfSlug", "?"), "en vol",
            "pending toujours prioritaire avant flush")
        store.flushImmediate()
        compare(settings.cachedConfSlug, "en vol")
    }

    // === Debounce (T-27) : la fenêtre de 1500 ms n'était jamais exécutée ===
    // Tous les tests appelaient flushImmediate() : la temporisation elle-même,
    // et donc la promesse « rien n'est écrit avant la fin de la fenêtre »,
    // n'étaient vérifiées nulle part.
    function test_debounce_n_ecrit_rien_avant_la_fenetre() {
        const comp = Qt.createComponent("../../contents/ui/CacheStore.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const settings = Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject {\n' +
            'property string cachedConfSlug: ""\n' +
            'property string cachedConfData: ""\n' +
            'property var cachedWeatherDataTs: 0\n}', this, "DebounceSettings")
        const store = comp.createObject(this, { debounceMs: 40, settings: settings })
        created.push(store)
        created.push(settings)
        let flushes = 0
        store.flushed.connect(function() { flushes += 1 })
        store.setProperty("cachedConfSlug", "mosquee-test")
        verify(store._flushTimer.running, "la fenêtre de debounce est armée")
        verify(store._pending.cachedConfSlug === true, "l'écriture est mise en file")
        compare(settings.cachedConfSlug, "", "RIEN n'est écrit avant la fin de la fenêtre")
        compare(flushes, 0, "aucun signal flushed avant la fin de la fenêtre")
        // tryCompare() exige un nom de propriété, pas une fonction : la
        // condition est donc évaluée dans une boucle d'attente.
        let k = 0
        while (k < 20 && settings.cachedConfSlug === "") { wait(20); k += 1 }
        compare(settings.cachedConfSlug, "mosquee-test", "écrit à l'expiration de la fenêtre")
        compare(flushes, 1, "un seul flush pour une seule fenêtre")
    }

    // m-34 : sans `settings`, les écritures doivent être DIFFÉRÉES, pas
    // détruites — et `flushed()` ne doit pas partir, il mentirait sur l'état
    // du fichier. Elles partent au premier flush suivant la réassignation.
    function test_sans_settings_les_ecritures_sont_differees_pas_detruites() {
        const comp = Qt.createComponent("../../contents/ui/CacheStore.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const store = comp.createObject(this, { debounceMs: 40, settings: null })
        created.push(store)
        let flushes = 0
        store.flushed.connect(function() { flushes += 1 })
        store.setProperty("cachedConfSlug", "mosquee-test")
        store.setProperty("cachedConfData", "{\"a\":1}")
        let k = 0
        while (k < 20 && store._flushTimer.running) { wait(20); k += 1 }
        compare(store._flushTimer.running, false, "la fenêtre a bien expiré")
        compare(flushes, 0, "aucun flush émis : rien n'a été écrit")
        compare(store.getProperty("cachedConfSlug", "PERDU"), "mosquee-test",
            "l'écriture survit à l'absence de settings")
        verify(store._pending.cachedConfSlug === true, "la clé reste en file d'attente")
        verify(store._pending.cachedConfData === true, "les DEUX écritures restent en file")
        // Réassignation : le flush suivant vide la file vers le nouveau support.
        const settings = Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject {\n' +
            'property string cachedConfSlug: ""\n' +
            'property string cachedConfData: ""\n' +
            'property var cachedWeatherDataTs: 0\n}', this, "LateSettings")
        created.push(settings)
        store.settings = settings
        store.setProperty("cachedWeatherDataTs", 42)
        k = 0
        while (k < 20 && settings.cachedWeatherDataTs === 0) { wait(20); k += 1 }
        compare(settings.cachedWeatherDataTs, 42, "la nouvelle écriture part")
        compare(settings.cachedConfSlug, "mosquee-test",
            "les écritures différées partent au flush suivant")
        compare(settings.cachedConfData, "{\"a\":1}", "idem pour la seconde clé")
        compare(flushes, 1, "un seul flush depuis la réassignation")
    }
}
