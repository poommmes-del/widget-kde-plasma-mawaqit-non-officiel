import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents

// F-24 : scope lié — les Component{} chargés par les Loader accèdent aux
// ids externes lexicalement (vérifié Qt 6.11, voir PrayerView.qml).
pragma ComponentBehavior: Bound

Item {
    id: fullRoot
    required property var rootNode

    // Lazy UI : les panneaux recherche et annonces ne sont instanciés que
    // quand leur page est active (Loader), puis détruits au retour — la
    // mémoire au repos se limite à la page prière.
    readonly property bool searchPaneLoaded: searchLoader.item !== null
    readonly property bool notificationsLoaded: notificationsLoader.item !== null

    // Le reset vient vers les panneaux par signal (pas d'appel via
    // Loader.item — QObject non typé) : innoffensif quand un panneau est
    // déchargé, et un panneau jamais chargé est déjà propre à la réouverture.
    signal panelsReset()

    function resetInternalPanels() {
        fullRoot.panelsReset()
    }

    // La hauteur est verrouillée sur le contenu nominal : en-tête, six
    // lignes de prière, footer, espacements et marges du StackLayout.
    // minimum = maximum = préféré : Plasma ne peut plus réduire la fenêtre
    // (Isha rognée) ni l'agrandir (vide sous Isha).
    // UI-04 : hauteur dérivée des vrais enfants visibles de la page
    // prière (barre de chargement et ligne de statut incluses quand
    // elles sont affichées), au lieu d'un montant fixe qui clippait le
    // footer pendant un refresh-avec-données.
    readonly property real _lockedHeight:
        headerBar.implicitHeight
        + (loadingBar.visible ? loadingBar.implicitHeight + prayerPage.spacing : 0)
        + (statusRow.visible ? statusRow.implicitHeight + prayerPage.spacing : 0)
        + prayerView.implicitHeight
        + footerRow.implicitHeight
        + 2 * prayerPage.spacing
        + 2 * Kirigami.Units.largeSpacing

    Layout.minimumWidth: Kirigami.Units.gridUnit * 30
    Layout.preferredWidth: Kirigami.Units.gridUnit * 30
    implicitHeight: _lockedHeight
    Layout.minimumHeight: _lockedHeight
    Layout.maximumHeight: _lockedHeight
    Layout.preferredHeight: _lockedHeight

    // V-7 : page courante en une seule propriété, avec exclusion mutuelle
    // explicite. Les deux drapeaux de main.qml sont indépendants : la config
    // pouvait s'ouvrir alors que la page des annonces était affichée, et le
    // ternaire la rouvrait ensuite inopinément au retour de la config.
    readonly property int _page: rootNode.showConfig ? 0
        : (rootNode.showAnnouncementsPanel ? 2 : 1)

    // V-7 : Échap ferme les panneaux ouverts. Sur la page prière (1) on ne
    // fait rien : c'est Plasma qui replie le widget. Le panneau de recherche
    // consomme l'événement avant qu'il n'atteigne ce handler (voir
    // MosqueSearchPane Keys.onEscapePressed).
    // M5 (audit) : ce handler est OPPORTUNISTE — cette racine n'a ni focus ni
    // FocusScope, donc il ne se déclenche que si un descendant détient le
    // focus. Sans cela, Plasma replie le popup et MawaqitBackend/main.qml
    // (onExpandedChanged) remettent les panneaux à zéro : pas de régression.
    // Ne PAS ajouter focus:true ici (volerait le focus au champ de recherche).
    Keys.onEscapePressed: function(event) {
        if (fullRoot._page === 1) return
        fullRoot.rootNode.showConfig = false
        fullRoot.rootNode.showAnnouncementsPanel = false
        event.accepted = true
    }

    StackLayout {
        id: stack
        anchors.fill: parent
        anchors.margins: Kirigami.Units.largeSpacing
        currentIndex: fullRoot._page

        // 0: Search/Config pane — lazy (instancié seulement quand actif).
        // Reset géré par cycle de vie : l'instance est neuve à chaque
        // ouverture (détruite à la fermeture), plus rien à reset au départ.
        Loader {
            id: searchLoader
            active: stack.currentIndex === 0
            sourceComponent: searchPaneComponent
        }
        Component {
            id: searchPaneComponent
            ColumnLayout {
                // Root d'un Loader : sized uniquement si ancré (sinon 0x0).
                anchors.fill: parent
                spacing: Kirigami.Units.smallSpacing
                HeaderBar {
                    rootNode: fullRoot.rootNode
                }
                MosqueSearchPane {
                    id: searchPane
                    objectName: "fullSearchPane"
                    localeCode: fullRoot.rootNode.configuredLocale()
                    geoLocationEnabled: fullRoot.rootNode.enableGeoLocation
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    onUrlSelected: function(url) {
                        fullRoot.rootNode.setTargetUrl(url)
                        fullRoot.rootNode.showConfig = false
                        searchPane.resetState()
                    }
                    onCloseRequested: {
                        fullRoot.rootNode.showConfig = false
                        searchPane.resetState()
                    }
                }
                // Entrée de page = création de l'instance : le focus y est.
                Component.onCompleted: Qt.callLater(searchPane.focusInput)
                // Reset externe (changement de mosquée) demandé par fullRoot.
                Connections {
                    target: fullRoot
                    function onPanelsReset() {
                        searchPane.resetState()
                    }
                }
            }
        }

        // 1: Prayer view (default)
        ColumnLayout {
            id: prayerPage
            spacing: Kirigami.Units.smallSpacing
            HeaderBar {
                id: headerBar
                rootNode: fullRoot.rootNode
            }
            PlasmaComponents.ProgressBar {
                id: loadingBar
                Layout.fillWidth: true
                visible: fullRoot.rootNode.isLoading
                indeterminate: true
            }
            // F-23 : statut du backend visible (hors nominal) + retry quand
            // aucune donnée exploitable. Strings backend déjà safe, PlainText
            // par prudence (F-10 : toute donnée distante en PlainText).
            RowLayout {
                id: statusRow
                Layout.fillWidth: true
                // V-8 : `visible` est lié, donc le plafond ci-dessous mord
                // vraiment. La version précédente lisait un `visible` qui
                // n'était lié nulle part (toujours true) : les deux lignes
                // se réduisaient à `implicitHeight`, un no-op assorti d'un
                // commentaire décrivant un état inexistant. Le bloc ne
                // fonctionnait que parce que QQuickLayout ignore de toute
                // façon les enfants invisibles.
visible: retryButton.visible || statusLabel.visible
                Layout.preferredHeight: visible ? implicitHeight : 0
                Layout.maximumHeight: visible ? implicitHeight : 0
                spacing: Kirigami.Units.smallSpacing
                // UI-03/D1 : le statut du backend est rendu (hors nominal).
                // Avant : statusText write-only, états offline/URL invalide
                // silencieux côté vue.
                PlasmaComponents.Label {
                    id: statusLabel
                    objectName: "statusLabel"
                    text: fullRoot.rootNode.statusText
                    visible: text !== "" && !fullRoot.rootNode.statusNominal
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * 0.9
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignLeft
                }
                PlasmaComponents.ToolButton {
                    id: retryButton
                    objectName: "retryButton"
                    text: i18n("Réessayer") // qmllint disable unqualified
                    visible: !fullRoot.rootNode.isLoading && !fullRoot.rootNode.hasUsablePrayerData()
                    // V-8 : même porte de cooldown que le bouton rafraîchir
                    // de l'en-tête. Sans elle, chaque clic réarmait le budget
                    // de réessai (prayerRetry.reset() dans fetchNextPrayer) —
                    // un utilisateur qui maintient le bouton obtenait une
                    // boucle de réessai infinie.
                    enabled: fullRoot.rootNode.refreshReady
                    Accessible.name: i18n("Réessayer de récupérer les horaires") // qmllint disable unqualified
                    onClicked: {
                        if (fullRoot.rootNode.isRefreshOnCooldown()) return
                        fullRoot.rootNode.markRefreshClick()
                        fullRoot.rootNode.fetchNextPrayer()
                    }
                }
            }
            PrayerView {
                id: prayerView
                objectName: "fullPrayerView"
                rootNode: fullRoot.rootNode
                Layout.fillWidth: true
                Layout.fillHeight: false
            }
            // Footer (Jumuah [+ optional 2nd, slash-separated] + weather)
            RowLayout {
                id: footerRow
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignBottom | Qt.AlignLeft
                PlasmaComponents.Label {
                    // "Jumu'ah: 12:45" or "Jumu'ah: 12:45 / 13:45" if the
                    // mosque publishes a 2nd prayer. Hidden when neither set.
                    objectName: "fullJumuaLabel"
                    readonly property string _j2: fullRoot.rootNode.dailyPrayerJumua2
                    readonly property string _j1: fullRoot.rootNode.dailyPrayerJumua
                    readonly property string _txt: !_j1 ? "" : !_j2 ? i18n("%1: %2", fullRoot.rootNode.jumuaLabel, _j1) : i18n("%1: %2 / %3", fullRoot.rootNode.jumuaLabel, _j1, _j2) // qmllint disable unqualified
                    text: _txt
                    visible: _txt !== ""
                    // m-39 : `jumuaLabel` est un i18n, les heures viennent du
                    // payload distant — PlainText + elide + fillWidth, sinon
                    // un nom de mosquée/une heure longue déborde la ligne.
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * 0.8
                    opacity: 0.7
                    horizontalAlignment: Text.AlignLeft
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignLeft
                }
                // Plus d'Item d'espacement : avec le Label Jumu'a en
                // fillWidth (m-39), c'est lui qui absorbe l'espace libre et
                // repousse le bloc météo au bord droit. Deux Items fillWidth
                // se seraient partagé la largeur et l'elide aurait mordu à
                // mi-chemin.
                RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Layout.alignment: Qt.AlignRight
                    visible: fullRoot.rootNode.temperature !== ""
                    // UI-20/D7 : température + ressenti annoncés ensemble.
                    Accessible.name: fullRoot.rootNode.temperature
                        + (fullRoot.rootNode.weatherFeeling !== "" ? ", " + fullRoot.rootNode.weatherFeeling : "")
                    Kirigami.Icon {
                        source: fullRoot.rootNode.weatherIconName
                        Accessible.ignored: true
                        Layout.preferredWidth: Kirigami.Units.iconSizes.small
                        Layout.preferredHeight: Kirigami.Units.iconSizes.small
                    }
                    PlasmaComponents.Label {
                        objectName: "fullTemperatureLabel"
                        text: fullRoot.rootNode.temperature
                        // V-1 : `temperature` vient du cache météo, parsé sans
                        // contrôle de type (Logic.tryReadWeatherCache fait un
                        // JSON.parse nu) — en AutoText, une entrée malformée
                        // contenant « <img src=…> » déclencherait un chargement
                        // d'image DISTANT dans plasmashell.
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        Layout.maximumWidth: Kirigami.Units.gridUnit * 12
                        font.pointSize: Kirigami.Theme.defaultFont.pointSize * 0.8
                        opacity: 0.7
                    }
                }
            }
        }

        // 2: Notifications — lazy (instancié seulement quand actif)
        Loader {
            id: notificationsLoader
            active: stack.currentIndex === 2
            sourceComponent: notificationsPaneComponent
        }
        Component {
            id: notificationsPaneComponent
            ColumnLayout {
                anchors.fill: parent
                spacing: Kirigami.Units.smallSpacing
                HeaderBar {
                    rootNode: fullRoot.rootNode
                }
                NotificationsPanel {
                    id: notificationsPane
                    objectName: "fullNotificationsPane"
                    rootNode: fullRoot.rootNode
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    model: fullRoot.rootNode.announcements
                    onCloseRequested: fullRoot.rootNode.showAnnouncementsPanel = false
                }
                // Reset externe : utile seulement si le panneau est déjà
                // ouvert (sinon l'instance de la prochaine ouverture est neuve).
                Connections {
                    target: fullRoot
                    function onPanelsReset() {
                        notificationsPane.resetState()
                    }
                }
            }
        }
    }
}
