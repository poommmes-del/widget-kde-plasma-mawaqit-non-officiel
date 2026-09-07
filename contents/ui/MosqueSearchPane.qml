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
            if (!Logic.isValidMawaqitUrl(query)) {
                searchStatus.text = i18n("URL invalide (doit être mawaqit.net)")
                return
            }
            searchRoot.urlSelected(query)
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
            }
        )
        searchTimeout.abortFn = handle.abort
        searchTimeout.requestSeq = seq
        searchTimeout.restart()
    }

    function autoLocate() {
        searchStatus.text = i18n("Géolocalisation en cours…")
        const seq = ++searchRoot.requestSeq
        const handle = Net.httpGetAsync(
            "http://ip-api.com/json/",
            function(result) {
                if (seq !== searchRoot.requestSeq) return
                try {
                    const data = JSON.parse(result.responseText)
                    if (data && data.city) {
                        searchField.text = data.city
                        searchRoot.performSearch()
                    } else {
                        searchStatus.text = i18n("Localisation introuvable")
                    }
                } catch (e) {
                    searchStatus.text = i18n("Erreur de géolocalisation")
                }
            },
            function(err) {
                if (seq !== searchRoot.requestSeq) return
                searchStatus.text = i18n("Erreur réseau géoloc")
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
            icon.name: "find-location"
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
                    font.bold: true
                    elide: Text.ElideRight
                    width: parent.width
                }
                Label {
                    text: model.localisation || ""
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
