import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents

Item {
    id: fullRoot
    required property var rootNode

    function resetInternalPanels() {
        searchPane.resetState()
        notificationsPane.resetState()
    }

    Layout.minimumWidth: Kirigami.Units.gridUnit * 30
    Layout.minimumHeight: Kirigami.Units.gridUnit * 20
    Layout.preferredWidth: Kirigami.Units.gridUnit * 30
    Layout.preferredHeight: Kirigami.Units.gridUnit * 25

    StackLayout {
        anchors.fill: parent
        anchors.margins: Kirigami.Units.largeSpacing
        currentIndex: fullRoot.rootNode.showConfig ? 0 : (fullRoot.rootNode.showAnnouncementsPanel ? 2 : 1)

        // Reset search state when leaving the page, focus when entering.
        property int prevIndex: 1
        onCurrentIndexChanged: {
            if (currentIndex === 0) {
                searchPane.focusInput()
            } else if (prevIndex === 0) {
                searchPane.resetState()
            }
            prevIndex = currentIndex
        }

        // 0: Search/Config pane
        ColumnLayout {
            spacing: Kirigami.Units.smallSpacing
            HeaderBar {
                rootNode: fullRoot.rootNode
            }
            MosqueSearchPane {
                id: searchPane
                localeCode: fullRoot.rootNode.configuredLocale()
                geoLocationEnabled: Plasmoid.configuration.enableGeoLocation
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
                    readonly property string _txt: !_j1 ? "" : !_j2 ? i18n("%1: %2", fullRoot.rootNode.jumuaLabel, _j1) : i18n("%1: %2 / %3", fullRoot.rootNode.jumuaLabel, _j1, _j2)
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

        // 2: Notifications
        ColumnLayout {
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
        }
    }
}
