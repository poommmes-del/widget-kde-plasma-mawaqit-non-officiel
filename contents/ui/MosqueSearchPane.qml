import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.core as PlasmaCore // qmllint disable unused-imports
import org.kde.kirigami as Kirigami
import "logic.js" as Logic
import "../code/net.js" as Net

ColumnLayout {
    id: searchRoot

    signal urlSelected(string url)
    signal closeRequested()
    property string localeCode: "fr"
    // Gate config (enableGeoLocation) — bindé par FullView. Opt-in : la
    // géoloc IP envoie une adresse IP à un tiers, elle ne se déclenche
    // donc que si l'utilisateur l'a explicitement autorisée.
    property bool geoLocationEnabled: false
    // NET-09 : plafond dédié des réponses de géoloc (payloads minuscules).
    readonly property int geoMaxBytes: 32 * 1024
    // NET-04 : révocation du consentement géo en cours de route — la
    // chaîne géo en vol est annulée immédiatement, plus aucun endpoint
    // tiers ne reçoit l'IP après révocation.
    onGeoLocationEnabledChanged: {
        if (!geoLocationEnabled && geoRequest) {
            const g = geoRequest
            searchRoot.geoRequest = null
            geoAttemptTimer.stop()
            g.abort("aborted")
        }
    }
    // F-11 : handle httpGetAsync conservé pour annulation réelle de la géoloc.
    property var geoRequest: null
    // V-5 : une géoloc est-elle en cours ? Les boutons s'y lient pour
    // empêcher de relancer une chaîne par-dessus une autre.
    readonly property bool inFlight: searchRoot.geoRequest !== null
    // Seam de transport (même signature que Net.httpGetAsync) : la production
    // passe par net.js, les tests QML injectent un faux transport.
    property var httpGet: function(url, onSuccess, onError, options) {
        return Net.httpGetAsync(url, onSuccess, onError, options)
    }
    // Seam de chargement des données monde : tests QML injectent un provider
    // léger ; en production (null), MosqueWorldData.qml est chargé à la
    // première recherche puis détruit.
    property var worldEntriesProvider: null
    property var _worldIndex: null
    readonly property bool worldDataLoaded: searchRoot._worldIndex !== null
    // Anti-rebond de la recherche locale au fil de la frappe.
    property int searchDebounceMs: 150
    // Timeout par tentative géoloc (6 s par le brief ; réglable pour tests).
    property int geoAttemptTimeoutMs: 6000
    // Expositions pour tests (lecture seule).
    readonly property alias statusText: searchStatus.text

    Layout.fillWidth: true
    Layout.fillHeight: true

    // V-5 : Échap ferme le panneau. Sans cela, un utilisateur clavier qui
    // ouvrait la page de recherche n'avait que le choix d'un résultat ou le
    // bouton `configure` de l'en-tête pour en sortir. `event.accepted` évite
    // que l'événement remonte aussi au handler de FullView (V-7) et ne
    // déclenche un second reset.
    Keys.onEscapePressed: function(event) {
        searchRoot.closeRequested()
        event.accepted = true
    }

    // Fermer le pane annule la géoloc en vol et libère l'index monde.
    Component.onDestruction: {
        searchRoot.cancelInflight("aborted")
        searchRoot.purgeWorldData()
    }

    // F-11 : annulation réelle de la chaîne géo en cours.
    // On bump le requestSeq AVANT l'abort : abort() settle le handle de
    // façon synchrone (net.js) → onError voit un seq périmé, sort sans
    // toucher au statut.
    function cancelInflight(reason) {
        searchRoot.requestSeq += 1
        searchDebounceTimer.stop()
        if (searchRoot.geoRequest) {
            const g = searchRoot.geoRequest
            searchRoot.geoRequest = null
            g.abort(reason)
        }
        geoAttemptTimer.stop()
    }

    function purgeWorldData() {
        searchRoot._worldIndex = null
    }

    function resetState() {
        searchRoot.cancelInflight("aborted")
        searchField.text = ""
        searchStatus.text = ""
        resultsModel.clear()
        searchRoot.purgeWorldData()
    }

    function _loadBundledWorldRows() {
        let rows = null
        let component = null
        let holder = null
        try {
            component = Qt.createComponent(Qt.resolvedUrl("MosqueWorldData.qml"))
            if (component && component.status === Component.Ready) {
                holder = component.createObject(null)
                if (holder) rows = holder.entries
            }
        } catch (e) {
            rows = null
        }
        if (holder && typeof holder.destroy === "function") holder.destroy()
        if (component && typeof component.destroy === "function") component.destroy()
        return rows
    }

    function _ensureWorldIndex() {
        if (searchRoot._worldIndex !== null) return searchRoot._worldIndex
        let rows = null
        try {
            if (searchRoot.worldEntriesProvider !== null) {
                if (typeof searchRoot.worldEntriesProvider !== "function") return null
                rows = searchRoot.worldEntriesProvider()
            } else {
                rows = _loadBundledWorldRows()
            }
        } catch (e) {
            return null
        }
        if (!Array.isArray(rows)) return null
        try {
            searchRoot._worldIndex = Logic.buildWorldSearchIndex(rows)
        } catch (e) {
            searchRoot._worldIndex = null
            return null
        }
        return searchRoot._worldIndex
    }

    function focusInput() {
        Qt.callLater(() => searchField.forceActiveFocus())
    }

    // M7 : le message d'une erreur net.js est TECHNIQUE ("network",
    // "timeout", "http 503", "response too large"…) et ne doit jamais être
    // affiché brut dans un Label (net.js:19-22 le documente : c'est ce
    // texte qui atterrit dans l'UI). On mappe err.kind → libellé français.
    function errorLabel(err) {
        if (!err) return i18n("erreur inconnue")
        switch (err.kind) {
        case "timeout": return i18n("délai dépassé")
        case "network": return i18n("problème de connexion")
        case "http":
            return err.httpStatus ? i18n("erreur serveur (HTTP %1)", err.httpStatus)
                                  : i18n("erreur serveur")
        case "too-large": return i18n("réponse trop volumineuse")
        case "aborted": return i18n("requête annulée")
        }
        return i18n("erreur inconnue")
    }

    function _showSearchResults(items) {
        if (!items || items.length === 0) {
            searchStatus.text = i18n("Aucune mosquée trouvée")
            return
        }
        searchStatus.text = i18np("%1 résultat", "%1 résultats", items.length) // qmllint disable unqualified
        for (let i = 0; i < items.length; i++) {
            resultsModel.append(items[i])
        }
        // UI-08 : un nouvel ensemble de résultats repart du haut.
        resultsList.currentIndex = 0
        resultsList.contentY = 0
    }

    function _runLocalSearch(query) {
        // Démarrer une recherche annule la géoloc en vol.
        searchRoot.cancelInflight("aborted")
        searchStatus.text = i18n("Recherche…")
        resultsModel.clear()
        const index = _ensureWorldIndex()
        if (!index) {
            searchStatus.text = i18n("Recherche locale indisponible")
            return
        }
        let items = []
        try {
            items = Logic.searchWorldMosques(index, query)
        } catch (e) {
            searchStatus.text = i18n("Recherche locale indisponible")
            return
        }
        _showSearchResults(items)
    }

    function _runNearestSearch(latitude, longitude) {
        searchRoot.cancelInflight("aborted")
        searchStatus.text = i18n("Recherche…")
        resultsModel.clear()
        const index = _ensureWorldIndex()
        if (!index) {
            searchStatus.text = i18n("Recherche locale indisponible")
            return
        }
        let items = []
        try {
            items = Logic.searchNearestMosques(index, latitude, longitude)
        } catch (e) {
            searchStatus.text = i18n("Recherche locale indisponible")
            return
        }
        _showSearchResults(items)
    }

    function lookLikeMawaqitUrl(query) {
        return /^https?:\/\//i.test(query)
            || /^(www\.)?mawaqit\.net(\/|$)/i.test(query)
    }

    function _scheduleLiveSearch() {
        searchDebounceTimer.stop()
        const query = searchField.text.trim()
        if (query.length < 2) {
            resultsModel.clear()
            searchStatus.text = query.length === 0
                ? "" : i18n("Saisis au moins 2 caractères")
            return
        }
        // Une URL tapée ne doit pas fermer le panneau en pleine saisie :
        // elle reste appliquée uniquement par Entrée ou le bouton Rechercher.
        if (lookLikeMawaqitUrl(query)) {
            resultsModel.clear()
            searchStatus.text = ""
            return
        }
        searchDebounceTimer.restart()
    }

    function _performLiveSearch() {
        searchDebounceTimer.stop()
        const query = searchField.text.trim()
        if (query.length < 2 || lookLikeMawaqitUrl(query)) return
        if (!Logic.isSafeSearchInput(query)) {
            resultsModel.clear()
            searchStatus.text = i18n("Caractères non autorisés dans la recherche")
            return
        }
        _runLocalSearch(query)
    }

    function performSearch() {
        searchDebounceTimer.stop()
        let query = searchField.text.trim()
        if (query.length < 2) {
            resultsModel.clear()
            searchStatus.text = i18n("Saisis au moins 2 caractères")
            return
        }
        // M3/NET-16 : URL seulement si FORME d'URL en PRÉFIXE (schéma
        // https insensible à la casse, ou hôte mawaqit.net en tête) — un
        // nom de mosquée qui CONTIENT la chaîne reste une recherche
        // simple. http:// explicite est REFUSÉ, jamais upgradé silencieusement.
        const hasHttpScheme = /^https?:\/\//i.test(query)
        const looksLikeUrl = lookLikeMawaqitUrl(query)
        if (looksLikeUrl) {
            if (/^http:\/\//i.test(query)) {
                searchStatus.text = i18n("URL invalide (doit être mawaqit.net)")
                return
            }
            if (!hasHttpScheme) {
                query = "https://" + query
            }
            // F-06 : validation stricte + canonique (www/query/fragment
            // rejetés, /m/ accepté, slug jamais confondu avec "m").
            const parsed = Logic.parseMawaqitUrl(query)
            if (!parsed) {
                searchStatus.text = i18n("URL invalide (doit être mawaqit.net)")
                return
            }
            searchRoot.urlSelected(parsed.canonical)
            searchRoot.closeRequested()
            return
        }
        if (!Logic.isSafeSearchInput(query)) {
            searchStatus.text = i18n("Caractères non autorisés dans la recherche")
            return
        }
        _runLocalSearch(query)
    }

    // NET-01 : l'allowlist géo est l'hôte exact de l'URL de la tentative.
    function geoHostOf(url) {
        const m = /^https:\/\/([^\/:?#]+)/i.exec(String(url || ""))
        return m ? [m[1].toLowerCase()] : []
    }

    // Catène les endpoints HTTPS centralisés (logic.GEO_LOCATION_URLS) :
    // ipwho.is en primaire, ipapi.co en fallback. Erreur réseau OU payload
    // invalide → on passe au suivant ; épuisés → message + silence.
    function autoLocate() {
        if (!searchRoot.geoLocationEnabled) return
        // F-11 : une nouvelle géoloc annule search ET géoloc précédentes.
        searchRoot.cancelInflight("aborted")
        searchStatus.text = i18n("Géolocalisation en cours…")
        const seq = ++searchRoot.requestSeq
        geoTry(Logic.geoLocationUrls(), 0, seq)
    }

    function geoTry(urls, idx, seq) {
        if (seq !== searchRoot.requestSeq) return
        // NET-04 : consentement revérifié à chaque tentative — une
        // révocation pendant la chaîne arrête tout nouvel envoi d'IP.
        if (!searchRoot.geoLocationEnabled) return
        if (idx >= urls.length) {
            geoAttemptTimer.stop()
            searchRoot.geoRequest = null
            searchStatus.text = i18n("Localisation introuvable")
            return
        }
        const handle = searchRoot.httpGet(
            urls[idx],
            function(result) {
                if (seq !== searchRoot.requestSeq) return
                searchRoot.geoRequest = null
                geoAttemptTimer.stop()
                const location = Logic.parseGeoLocation(result.responseText)
                if (location) {
                    if (location.city) searchField.text = location.city
                    if (location.latitude !== null && location.longitude !== null) {
                        if (!location.city) searchField.text = ""
                        searchRoot._runNearestSearch(location.latitude, location.longitude)
                    } else if (location.city) {
                        searchRoot.performSearch()
                    } else {
                        geoTry(urls, idx + 1, seq)
                    }
                } else {
                    geoTry(urls, idx + 1, seq)
                }
            },
            function(err) {
                if (seq !== searchRoot.requestSeq) return
                searchRoot.geoRequest = null
                geoAttemptTimer.stop()
                // Erreur terminale — réseau, HTTP, ou expiration du timer
                // de tentative : endpoint suivant, un seul chemin.
                geoTry(urls, idx + 1, seq)
            },
        {headers: {"Accept": "application/json"},
         maxResponseBytes: searchRoot.geoMaxBytes,
         allowedHosts: geoHostOf(urls[idx]),
         expectedContentTypes: ["application/json"]}
    )
        // NET-10 : même garde que la recherche (settlement synchrone de la
        // tentative N ne doit pas écraser le handle de la tentative N+1).
        if (seq === searchRoot.requestSeq && !handle.settled)
            searchRoot.geoRequest = handle
        geoAttemptTimer.requestSeq = seq
        geoAttemptTimer.restart()
    }

    property int requestSeq: 0

    RowLayout {
        Layout.fillWidth: true
        TextField {
            id: searchField
            objectName: "searchField"
            Layout.fillWidth: true
            // UI-08 : le placeholder seul ne sert pas de nom accessible.
            Accessible.name: i18n("Recherche de mosquée") // qmllint disable unqualified
            placeholderText: i18n("Ville, nom de mosquée ou URL complète…")
            onAccepted: searchRoot.performSearch()
            // Recherche locale au fil de la frappe (anti-rebond) ; les URLs
            // restent appliquées explicitement par Entrée ou Rechercher.
            onTextChanged: searchRoot._scheduleLiveSearch()
        }
        Button {
            objectName: "geoButton"
            icon.name: "find-location"
            visible: searchRoot.geoLocationEnabled
            // V-5 : pas de géoloc superimposée à une chaîne déjà en vol.
            enabled: !searchRoot.inFlight
            Accessible.name: i18n("Me localiser") // qmllint disable unqualified
            ToolTip.visible: hovered
            ToolTip.text: i18n("Me localiser") // qmllint disable unqualified
            onClicked: searchRoot.autoLocate()
        }
        Button {
            objectName: "searchButton"
            text: i18n("Rechercher") // qmllint disable unqualified
            enabled: !searchRoot.inFlight
            onClicked: searchRoot.performSearch()
        }
        // V-5 : affordance de fermeture explicite (Échap seul ne suffit pas
        // pour un utilisateur souris/tactile).
        PlasmaComponents.ToolButton {
            objectName: "closeButton"
            icon.name: "window-close"
            Accessible.name: i18n("Fermer la recherche") // qmllint disable unqualified
            ToolTip.visible: hovered
            ToolTip.text: i18n("Fermer la recherche") // qmllint disable unqualified
            onClicked: searchRoot.closeRequested()
        }
    }

    // F-11 : timeout par tentative géoloc. À l'expiration, le handle courant
    // est avorté avec la raison "timeout" ; l'erreur terminale (onError) est
    // l'unique chemin qui fait avancer la chaîne vers l'endpoint suivant.
    // Ce timer n'est PAS une redondance : QQmlXMLHttpRequest n'expose aucune
    // propriété `timeout` et ne dispatche jamais `ontimeout` (mesuré Qt
    // 6.11.2), donc net.js n'a AUCUN délai propre. Ce timer est le seul
    // garde-fou, et il est obligatoire — ne pas le supprimer au nom d'un
    // « timeout natif » qui n'existe pas.
    Timer {
        id: searchDebounceTimer
        interval: searchRoot.searchDebounceMs
        repeat: false
        onTriggered: searchRoot._performLiveSearch()
    }
    Timer {
        id: geoAttemptTimer
        property int requestSeq: 0
        interval: searchRoot.geoAttemptTimeoutMs
        repeat: false
        onTriggered: {
            if (requestSeq !== searchRoot.requestSeq) return
            const handle = searchRoot.geoRequest
            if (!handle) return
            searchRoot.geoRequest = null
            handle.abort("timeout")
        }
    }
    Label {
        id: searchStatus
        objectName: "searchStatus"
        visible: text.length > 0
        opacity: 0.7
        // m-33 : sans contrainte de largeur, `wrapMode` vaut NoWrap par
        // défaut et QStackLayout force la géométrie — les chaînes longues
        // étaient coupées en plein mot. C'est aussi le dernier Label sans
        // PlainText du fichier.
        Layout.fillWidth: true
        textFormat: Text.PlainText
        elide: Text.ElideRight
        maximumLineCount: 2
        wrapMode: Text.WordWrap
    }

    ListView {
        id: resultsList
        objectName: "resultsList"
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        // UI-08 : navigation clavier des résultats.
        activeFocusOnTab: true
        keyNavigationEnabled: true
        model: ListModel { id: resultsModel }
        delegate: ItemDelegate {
            objectName: "resultDelegate"
            width: resultsList.width
            // V-5 : `contentItem` est remplacé par une Column, donc le nom
            // dérivé de `text` ("" ici) est vide — un lecteur d'écran
            // annonçait « list item » sans contenu.
            Accessible.name: (model.name || "")
                + (model.localisation ? ", " + model.localisation : "")
            contentItem: Column {
                spacing: 2
                Label {
                    objectName: "resultNameLabel"
                    text: model.name
                    textFormat: Text.PlainText
                    font.bold: true
                    elide: Text.ElideRight
                    width: parent.width
                }
                Label {
                    objectName: "resultLocationLabel"
                    text: model.localisation || ""
                    textFormat: Text.PlainText
                    // UI-23 : suit l'échelle de texte système (était 11px fixe).
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * 0.85
                    opacity: 0.7
                    elide: Text.ElideRight
                    width: parent.width
                }
            }
            onClicked: {
                const slug = resultsModel.get(index).slug
                searchRoot.purgeWorldData()
                searchRoot.urlSelected("https://mawaqit.net/" + searchRoot.localeCode + "/" + slug)
                searchRoot.closeRequested()
            }
        }
    }
}
