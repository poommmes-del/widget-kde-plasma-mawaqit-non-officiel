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

    Layout.minimumWidth: Kirigami.Units.gridUnit * 30
    Layout.minimumHeight: Kirigami.Units.gridUnit * 20
    Layout.preferredWidth: Kirigami.Units.gridUnit * 30
    Layout.preferredHeight: Kirigami.Units.gridUnit * 25

    StackLayout {
        id: stack
        anchors.fill: parent
        anchors.margins: Kirigami.Units.largeSpacing
        currentIndex: fullRoot.rootNode.showConfig ? 0 : (fullRoot.rootNode.showAnnouncementsPanel ? 2 : 1)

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
            spacing: Kirigami.Units.smallSpacing
            HeaderBar {
                rootNode: fullRoot.rootNode
            }
            PlasmaComponents.ProgressBar {
                Layout.fillWidth: true
                visible: fullRoot.rootNode.isLoading
                indeterminate: true
            }
            // F-23 : statut du backend visible (hors nominal) + retry quand
            // aucune donnée exploitable. Strings backend déjà safe, PlainText
            // par prudence (F-10 : toute donnée distante en PlainText).
            RowLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing
                PlasmaComponents.Label {
                    id: statusLabel
                    objectName: "statusLabel"
                    readonly property string _status: fullRoot.rootNode.statusText
                    readonly property bool _nominal: _status === "" || _status === i18n("À jour") || _status === i18n("Chargement…") // qmllint disable unqualified
                    text: _status
                    visible: !_nominal
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * 0.8
                    opacity: 0.8
                }
                PlasmaComponents.ToolButton {
                    objectName: "retryButton"
                    text: i18n("Réessayer") // qmllint disable unqualified
                    visible: !fullRoot.rootNode.isLoading && !fullRoot.rootNode.hasUsablePrayerData()
                    onClicked: fullRoot.rootNode.fetchNextPrayer()
                }
            }
            PrayerView {
                rootNode: fullRoot.rootNode
                Layout.fillWidth: true
                Layout.fillHeight: true
            }
            // Footer (Jumuah [+ optional 2nd, slash-separated] + weather)
            RowLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignBottom | Qt.AlignLeft
                PlasmaComponents.Label {
                    // "Jumu'ah: 12:45" or "Jumu'ah: 12:45 / 13:45" if the
                    // mosque publishes a 2nd prayer. Hidden when neither set.
                    readonly property string _j2: fullRoot.rootNode.dailyPrayerJumua2
                    readonly property string _j1: fullRoot.rootNode.dailyPrayerJumua
                    readonly property string _txt: !_j1 ? "" : !_j2 ? i18n("%1: %2", fullRoot.rootNode.jumuaLabel, _j1) : i18n("%1: %2 / %3", fullRoot.rootNode.jumuaLabel, _j1, _j2) // qmllint disable unqualified
                    text: _txt
                    visible: _txt !== ""
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * 0.8
                    opacity: 0.7
                    horizontalAlignment: Text.AlignLeft
                    Layout.alignment: Qt.AlignLeft
                }
                Item { Layout.fillWidth: true }
                RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Layout.alignment: Qt.AlignRight
                    visible: fullRoot.rootNode.temperature !== ""
                    Kirigami.Icon {
                        source: fullRoot.rootNode.weatherIconName
                        Layout.preferredWidth: Kirigami.Units.iconSizes.small
                        Layout.preferredHeight: Kirigami.Units.iconSizes.small
                    }
                    PlasmaComponents.Label {
                        text: fullRoot.rootNode.temperature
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
