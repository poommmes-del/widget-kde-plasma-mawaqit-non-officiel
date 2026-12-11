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
    // Plafond mémoire réponse search (F-07), en octets.
    readonly property int searchMaxBytes: 256 * 1024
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
    // F-11 : handles httpGetAsync conservés pour annulation réelle — annulés
    // à la nouvelle recherche, au resetState, à la destruction et à chaque
    // tentative géolocalisation.
    property var searchRequest: null
    property var geoRequest: null
    // V-4 : dernière requête effectivement émise — permet au debounce de
    // s'absorber lui-même au lieu d'annuler puis de réémettre une requête
    // identique.
    property string _lastQuery: ""
    // V-5 : une requête est-elle en cours ? Les boutons s'y lient pour
    // empêcher de relancer une chaîne par-dessus une autre (autoLocate était
    // relançable en plein milieu d'une recherche).
    readonly property bool inFlight: searchRoot.searchRequest !== null || searchRoot.geoRequest !== null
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

    // V-5 : Échap ferme le panneau. Sans cela, un utilisateur clavier qui
    // ouvrait la page de recherche n'avait que le choix d'un résultat ou le
    // bouton `configure` de l'en-tête pour en sortir. `event.accepted` évite
    // que l'événement remonte aussi au handler de FullView (V-7) et ne
    // déclenche un second reset.
    Keys.onEscapePressed: function(event) {
        searchRoot.closeRequested()
        event.accepted = true
    }

    // F-11 : fermer le pane annule tout ce qui est encore en vol.
    Component.onDestruction: searchRoot.cancelInflight("aborted")

    // Reusable retry state machine
    // m-42 : les valeurs par défaut de RetryHelper (3 / 30000 / 1000) font
    // désormais référence pour la recherche aussi — ce panneau portait sa
    // propre copie divergente (2 / 10000 / 1000). Reste à exposer UNE
    // policy unique dans logic.js (hors périmètre de cette passe) et à la
    // lier ici comme dans MawaqitBackend.
    RetryHelper {
        id: searchRetry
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
        searchRetryTimer.stop()
        searchField.text = ""
        searchStatus.text = ""
        resultsModel.clear()
        searchRetry.reset()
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

    function performSearch() {
        let query = searchField.text.trim()
        if (query.length < 2) {
            searchStatus.text = i18n("Saisis au moins 2 caractères")
            return
        }
        // M3/NET-16 : URL seulement si FORME d'URL en PRÉFIXE (schéma
        // https insensible à la casse, ou hôte mawaqit.net en tête) — un
        // nom de mosquée qui CONTIENT la chaîne reste une recherche
        // simple. http:// explicite est REFUSÉ, jamais upgradé silencieusement.
        const hasHttpScheme = /^https?:\/\//i.test(query)
        const looksLikeUrl = hasHttpScheme
            || /^(www\.)?mawaqit\.net(\/|$)/i.test(query)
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
        // F-11 : démarrer une recherche annule la recherche ET la géoloc en vol.
        searchRoot.cancelInflight("aborted")
        searchRoot._lastQuery = query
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
                    searchStatus.text = i18np("%1 résultat", "%1 résultats", items.length) // qmllint disable unqualified
                    for (let i = 0; i < items.length; i++) {
                        resultsModel.append(items[i])
                    }
                    // UI-08 : un nouvel ensemble de résultats repart du haut.
                    resultsList.currentIndex = 0
                    resultsList.contentY = 0
                } catch (e) {
                    searchStatus.text = i18n("Erreur de lecture des résultats")
                    searchRetry.schedule()
                }
            },
            function(err) {
                if (seq !== searchRoot.requestSeq) return
                searchRoot.searchRequest = null
                searchTimeout.stop()
                if (err && err.kind === "aborted") return
                if (err && err.kind === "too-large") {
                    searchRetry.reset()
                    searchStatus.text = i18n("Réponse de recherche trop volumineuse")
                    return
                }
                if (err && err.kind === "http"
                        && !Logic.isRetryableHttpStatus(err.httpStatus)) {
                    searchRetry.reset()
                    if (err.httpStatus === 401 || err.httpStatus === 403) {
                        searchStatus.text = i18n("La recherche MAWAQIT exige un compte. Colle l’URL de ta mosquée (mawaqit.net/fr/nom-de-la-mosquee).")
                    } else {
                        searchStatus.text = i18n("Recherche refusée (HTTP %1)", err.httpStatus)
                    }
                    return
                }
                searchStatus.text = i18n("Erreur réseau (%1)", searchRoot.errorLabel(err))
                // F-12 : chemin terminal UNIQUE qui schedule le retry (le
                // timer d'expiration avorte sans scheduler lui-même).
                // NET-15 : Retry-After serveur joint au délai de retry.
                searchRetry.schedule(err ? err.retryAfterMs : undefined)
            },
            {
            headers: {"Accept": "application/json"},
            maxResponseBytes: searchRoot.searchMaxBytes,
            allowedHosts: ["mawaqit.net", "www.mawaqit.net"],
            expectedContentTypes: ["application/json"]
        }
        )
        // NET-10 : settlement synchrone — le handler a pu déjà relancer
        // une chaîne (retry) qui a publié SON handle ; ne jamais écraser
        // avec ce handle mort.
        if (seq === searchRoot.requestSeq && !handle.settled)
            searchRoot.searchRequest = handle
        searchTimeout.requestSeq = seq
        searchTimeout.restart()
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
            // NET-05/D8 : AUCUNE recherche au fil de la frappe — requêtes
            // partielles envoyées à mawaqit.net sans soumission supprimées.
            // Entrée ou bouton Rechercher uniquement.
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

    Timer {
        id: searchTimeout
        property int requestSeq: 0
        interval: searchRoot.searchTimeoutMs
        repeat: false
        onTriggered: {
            if (requestSeq !== searchRoot.requestSeq) return
            // F-12 : stop retry planifié, avorte le handle…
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
    // Ce timer n'est PAS une redondance : QQmlXMLHttpRequest n'expose aucune
    // propriété `timeout` et ne dispatche jamais `ontimeout` (mesuré Qt
    // 6.11.2), donc net.js n'a AUCUN délai propre. Ce timer est le seul
    // garde-fou, et il est obligatoire — ne pas le supprimer au nom d'un
    // « timeout natif » qui n'existe pas.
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
        objectName: "searchStatus"
        visible: text.length > 0
        opacity: 0.7
        // m-33 : sans contrainte de largeur, `wrapMode` vaut NoWrap par
        // défaut et QStackLayout force la géométrie — la chaîne la plus
        // longue (« Nouvel essai de recherche dans 10s ») était coupée en
        // plein mot. C'est aussi le dernier Label sans PlainText du fichier.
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
                searchRoot.urlSelected("https://mawaqit.net/" + searchRoot.localeCode + "/" + slug)
                searchRoot.closeRequested()
            }
        }
    }
}
