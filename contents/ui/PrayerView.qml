// PrayerView.qml — prayer list (ListView) + next-prayer highlight box.
// View-only: no state of its own, all data read via rootNode.

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents

Item {
    id: prayerView

    required property var rootNode

    Layout.fillWidth: true
    Layout.fillHeight: true

    // Next Prayer Highlight Box
    Item {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        Layout.preferredHeight: Kirigami.Units.gridUnit * 2.8
        height: Kirigami.Units.gridUnit * 2.8

        Rectangle {
            anchors.fill: parent
            color: prayerView.rootNode.prayerHighlightActive ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.highlightColor
            radius: Kirigami.Units.smallSpacing
            opacity: 0.15
        }

        ColumnLayout {
            anchors.centerIn: parent
            spacing: Kirigami.Units.smallSpacing / 2

            PlasmaComponents.Label {
                text: prayerView.rootNode.prayerHighlightActive
                    ? i18n("%1 %2", prayerView.rootNode.highlightedPrayerName, prayerView.rootNode.highlightedPrayerTime)
                    : i18n("%1 %2", prayerView.rootNode.nextPrayerName, prayerView.rootNode.nextPrayerTime)
                font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.5
                font.bold: true
                color: "white"
                Layout.alignment: Qt.AlignHCenter
            }
            PlasmaComponents.Label {
                visible: !prayerView.rootNode.prayerHighlightActive && prayerView.rootNode.countdownText !== ""
                text: i18n("dans %1", prayerView.rootNode.countdownText)
                font.pointSize: Kirigami.Theme.defaultFont.pointSize
                opacity: 0.85
                color: "white"
                Layout.alignment: Qt.AlignHCenter
            }
        }
    }

    // List of Prayers
    ListView {
        id: prayerList
        anchors.top: parent.top
        anchors.topMargin: Kirigami.Units.gridUnit * 3
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        interactive: false
        clip: true
        model: prayerView.rootNode.dailyPrayerTimes.length === 6 ? 6 : 0

        delegate: Item {
            width: prayerList.width
            height: Kirigami.Units.gridUnit * 2.2

            readonly property bool isNext: prayerView.rootNode.nextPrayerName === prayerView.rootNode.prayerLabel(index) && !prayerView.rootNode.prayerHighlightActive
            readonly property bool isActive: prayerView.rootNode.highlightedPrayerName === prayerView.rootNode.prayerLabel(index)
            readonly property string itemPrayerLabel: prayerView.rootNode.prayerLabel(index)

            Rectangle {
                anchors.fill: parent
                anchors.margins: 2
                color: isActive ? Kirigami.Theme.positiveTextColor : (isNext ? Kirigami.Theme.highlightColor : "transparent")
                opacity: isActive ? 0.3 : (isNext ? 0.2 : 0)
                radius: Kirigami.Units.smallSpacing
                Behavior on opacity { NumberAnimation { duration: Kirigami.Units.longDuration } }
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Kirigami.Units.largeSpacing
                anchors.rightMargin: Kirigami.Units.largeSpacing

                Kirigami.Icon {
                    source: prayerView.rootNode.prayerIcons[index]
                    Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                    Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                    color: isNext || isActive ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor
                }

                PlasmaComponents.Label {
                    text: itemPrayerLabel
                    Layout.fillWidth: true
                    font.bold: isNext || isActive
                    color: isActive ? Kirigami.Theme.positiveTextColor : (isNext ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor)
                }

                PlasmaComponents.Label {
                    text: prayerView.rootNode.dailyPrayerTimes[index]
                    font.bold: isNext || isActive
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.2
                    color: isActive ? Kirigami.Theme.positiveTextColor : (isNext ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor)
                }
            }
        }
    }
}
