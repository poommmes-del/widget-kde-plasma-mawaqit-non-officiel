import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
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
    // Plafond mémoire réponse search (F-07), en octets.
    readonly property int searchMaxBytes: 256 * 1024
    // F-11 : handles httpGetAsync conservés pour annulation réelle — annulés
    // à la nouvelle recherche, au resetState, à la destruction et à chaque
    // tentative géolocalisation.
    property var searchRequest: null
    property var geoRequest: null
    // Seam de transport (même signature que Net.httpGetAsync) : la production
    // passe par net.js, les tests QML injectent un faux transport.
    property var httpGet: function(url, onSuccess, onError, options) {
        return Net.httpGetAsync(url, onSuccess, onError, options)
    }
    // Timeouts dédiés (6 s par le brief ; réglables pour les tests).
    property int searchTimeoutMs: 6000
    property int geoAttemptTimeoutMs: 6000
    // Expositions pour tests (lecture seule) : statut et machine de retry.
    readonly property alias statusText: searchStatus.text
    readonly property alias retryHelper: searchRetry

    Layout.fillWidth: true
    Layout.fillHeight: true

    // F-11 : fermer le pane annule tout ce qui est encore en vol.
    Component.onDestruction: searchRoot.cancelInflight("aborted")

    // Reusable retry state machine
    RetryHelper {
        id: searchRetry
        maxRetries: 2
        maxDelayMs: 10000
        baseDelayMs: 1000
        onRetryScheduled: function(delayMs) {
            searchRetryTimer.interval = delayMs
            searchRetryTimer.start()
            searchStatus.text = i18n("Nouvel essai de recherche dans %1s", Math.round(delayMs / 1000))
        }
        onRetryExhausted: {
            searchStatus.text = i18n("Recherche indisponible, réessaie plus tard")
        }
    }

    // F-11 : annulation réelle du search et de la chaîne géo en cours.
    // On bump le requestSeq AVANT l'abort : abort() settle le handle de
    // façon synchrone (net.js) → onError voit un seq périmé, sort sans
    // toucher au statut ni reschedule de retry pour une requête abandonnée.
    function cancelInflight(reason) {
        searchRoot.requestSeq += 1
        if (searchRoot.searchRequest) {
            const h = searchRoot.searchRequest
            searchRoot.searchRequest = null
            h.abort(reason)
        }
        if (searchRoot.geoRequest) {
            const g = searchRoot.geoRequest
            searchRoot.geoRequest = null
            g.abort(reason)
        }
        searchTimeout.stop()
        geoAttemptTimer.stop()
    }

    function resetState() {
        searchRoot.cancelInflight("aborted")
        searchDebounce.stop()
        searchRetryTimer.stop()
        searchField.text = ""
        searchStatus.text = ""
        resultsModel.clear()
        searchRetry.reset()
    }

    function focusInput() {
        Qt.callLater(() => searchField.forceActiveFocus())
    }

    function performSearch() {
        let query = searchField.text.trim()
        if (query.length < 2) {
            searchStatus.text = i18n("Saisis au moins 2 caractères")
            return
        }
        if (query.indexOf("http") === 0 || query.indexOf("mawaqit.net") !== -1) {
            if (query.indexOf("http") !== 0) {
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
        // F-11 : démarrer une recherche annule la recherche ET la géoloc en vol.
        searchRoot.cancelInflight("aborted")
        searchStatus.text = i18n("Recherche…")
        resultsModel.clear()
        const seq = ++searchRoot.requestSeq
        const handle = searchRoot.httpGet(
            "https://mawaqit.net/api/2.0/mosque/search?word=" + encodeURIComponent(query),
            function(result) {
                if (seq !== searchRoot.requestSeq) return
                searchRoot.searchRequest = null
                searchTimeout.stop()
                try {
                    const data = JSON.parse(result.responseText)
                    if (!Array.isArray(data) || data.length === 0) {
                        searchStatus.text = i18n("Aucune mosquée trouvée")
                        return
                    }
                    const items = Logic.sanitizeSearchResults(data)
                    if (items.length === 0) {
                        searchStatus.text = i18n("Aucune mosquée trouvée")
                        return
                    }
                    searchRetry.reset()
                    searchStatus.text = i18n("%1 résultat(s)", items.length)
                    for (let i = 0; i < items.length; i++) {
                        resultsModel.append(items[i])
                    }
                } catch (e) {
                    searchStatus.text = i18n("Erreur de lecture des résultats")
                    searchRetry.schedule()
                }
            },
            function(err) {
                if (seq !== searchRoot.requestSeq) return
                searchRoot.searchRequest = null
                searchTimeout.stop()
                searchStatus.text = i18n("Erreur réseau (%1)", err.message || "")
                // F-12 : chemin terminal UNIQUE qui schedule le retry (le
                // timer d'expiration avorte sans scheduler lui-même).
                searchRetry.schedule()
            },
            { maxResponseBytes: searchRoot.searchMaxBytes }
        )
        searchRoot.searchRequest = handle
        searchTimeout.requestSeq = seq
        searchTimeout.restart()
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
                const city = Logic.parseGeoCity(result.responseText)
                if (city) {
                    searchField.text = city
                    searchRoot.performSearch()
                } else {
                    geoTry(urls, idx + 1, seq)
                }
            },
            function(err) {
                if (seq !== searchRoot.requestSeq) return
                searchRoot.geoRequest = null
                geoAttemptTimer.stop()
                // Erreur terminale — réseau, HTTP, timeout natif (net.js,
                // Task 1) ou expiration du timer de tentative : endpoint
                // suivant, un seul chemin.
                geoTry(urls, idx + 1, seq)
            }
        )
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
            placeholderText: i18n("Ville, nom de mosquée ou URL complète…")
            onAccepted: searchRoot.performSearch()
            onTextEdited: searchDebounce.restart()
        }
        Button {
            objectName: "geoButton"
            icon.name: "find-location"
            visible: searchRoot.geoLocationEnabled
            onClicked: searchRoot.autoLocate()
        }
        Button {
            text: i18n("Rechercher")
            onClicked: searchRoot.performSearch()
        }
    }

    Timer {
        id: searchDebounce
        interval: 300
        repeat: false
        onTriggered: searchRoot.performSearch()
    }
    Timer {
        id: searchTimeout
        property int requestSeq: 0
        interval: searchRoot.searchTimeoutMs
        repeat: false
        onTriggered: {
            if (requestSeq !== searchRoot.requestSeq) return
            // F-12 : stop debounce + retry planifié, avorte le handle…
            searchDebounce.stop()
            searchRetryTimer.stop()
            const handle = searchRoot.searchRequest
            if (handle) {
                searchRoot.searchRequest = null
                // …mais ne schedule PAS lui-même : abort settle le handle de
                // façon synchrone (net.js, settlement unique) → l'erreur
                // terminale dans onError est l'unique chemin qui schedule.
                // Une expiration = exactement UN retry.
                handle.abort("timeout")
            } else {
                searchStatus.text = i18n("Recherche expirée")
            }
        }
    }
    // F-11 : timeout par tentative géoloc. À l'expiration, le handle courant
    // est avorté avec la raison "timeout" ; l'erreur terminale (onError) est
    // l'unique chemin qui fait avancer la chaîne vers l'endpoint suivant.
    // Le timeout natif XHR (net.js, Task 1) est déjà terminal — ce timer ne
    // couvre que les transporteurs qui ne le respecteraient pas.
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
    Timer {
        id: searchRetryTimer
        interval: 2000
        repeat: false
        onTriggered: searchRoot.performSearch()
    }

    Label {
        id: searchStatus
        visible: text.length > 0
        opacity: 0.7
    }

    ListView {
        id: resultsList
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        model: ListModel { id: resultsModel }
        delegate: ItemDelegate {
            width: resultsList.width
            contentItem: Column {
                spacing: 2
                Label {
                    text: model.name
                    textFormat: Text.PlainText
                    font.bold: true
                    elide: Text.ElideRight
                    width: parent.width
                }
                Label {
                    text: model.localisation || ""
                    textFormat: Text.PlainText
                    font.pixelSize: 11
                    opacity: 0.7
                    elide: Text.ElideRight
                    width: parent.width
                }
            }
            onClicked: {
                const slug = resultsModel.get(index).slug
                searchRoot.urlSelected("https://mawaqit.net/" + searchRoot.localeCode + "/" + slug)
                searchRoot.closeRequested()
            }
        }
    }
}
