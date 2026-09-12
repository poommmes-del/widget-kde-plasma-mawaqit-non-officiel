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

    Layout.fillWidth: true
    Layout.fillHeight: true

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

    function resetState() {
        searchDebounce.stop()
        searchTimeout.stop()
        searchRetryTimer.stop()
        searchField.text = ""
        searchStatus.text = ""
        resultsModel.clear()
        searchRetry.reset()
        // Bump seq so any in-flight request callback fails the seq check
        // and doesn't repopulate the just-cleared model.
        searchRoot.requestSeq += 1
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
        searchStatus.text = i18n("Recherche…")
        resultsModel.clear()
        const seq = ++searchRoot.requestSeq
        const handle = Net.httpGetAsync(
            "https://mawaqit.net/api/2.0/mosque/search?word=" + encodeURIComponent(query),
            function(result) {
                if (seq !== searchRoot.requestSeq) return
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
                searchTimeout.stop()
                searchStatus.text = i18n("Erreur réseau (%1)", err.message || "")
                searchRetry.schedule()
            },
            { maxResponseBytes: searchRoot.searchMaxBytes }
        )
        searchTimeout.abortFn = handle.abort
        searchTimeout.requestSeq = seq
        searchTimeout.restart()
    }

    // Catène les endpoints HTTPS centralisés (logic.GEO_LOCATION_URLS) :
    // ipwho.is en primaire, ipapi.co en fallback. Erreur réseau OU payload
    // invalide → on passe au suivant ; épuisés → message + silence.
    function autoLocate() {
        if (!searchRoot.geoLocationEnabled) return
        searchStatus.text = i18n("Géolocalisation en cours…")
        const seq = ++searchRoot.requestSeq
        geoTry(Logic.geoLocationUrls(), 0, seq)
    }

    function geoTry(urls, idx, seq) {
        if (seq !== searchRoot.requestSeq) return
        if (idx >= urls.length) {
            searchStatus.text = i18n("Localisation introuvable")
            return
        }
        Net.httpGetAsync(
            urls[idx],
            function(result) {
                if (seq !== searchRoot.requestSeq) return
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
                geoTry(urls, idx + 1, seq)
            }
        )
    }

    property int requestSeq: 0

    RowLayout {
        Layout.fillWidth: true
        TextField {
            id: searchField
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
        property var xhr
        property var abortFn
        interval: 6000
        repeat: false
        onTriggered: {
            if (requestSeq !== searchRoot.requestSeq) return
            if (abortFn) abortFn()
            searchStatus.text = i18n("Recherche expirée")
            searchRetry.schedule()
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
