// PrayerView.qml — prayer list (ListView) + next-prayer highlight box.
// View-only: no state of its own, all data read via rootNode.

import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents

// F-24 : scope lié — les accès aux ids externes dans le delegate sont
// résolus lexicalement (vérifié Qt 6.11) ; l'index injecté passe par une
// propriété requise au lieu de l'implicite.
pragma ComponentBehavior: Bound

Item {
    id: prayerView

    required property var rootNode

    Layout.fillWidth: true
    Layout.fillHeight: false

    readonly property bool _hasData: rootNode.dailyPrayerTimes.length === 6
    readonly property real _highlightH: _hasData ? Kirigami.Units.gridUnit * 2.8 : 0
    readonly property real _emptyH: _hasData ? 0 : Kirigami.Units.gridUnit * 2.2

    // Boîte de surlignage (2,8 gu, masquée sans données — UI-14), six
    // lignes de 2,2 gu, ou le libellé d'état vide. La hauteur suit le
    // contenu : aucun vide sous Isha, et la liste ne peut pas être
    // étirée par le layout.
    readonly property real _contentHeight: _highlightH + _emptyH
        + (prayerList.count > 0
            ? prayerList.count * Kirigami.Units.gridUnit * 2.2
            : 0)
    implicitHeight: _contentHeight
    Layout.maximumHeight: _contentHeight

    // Next Prayer Highlight Box
    Item {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: prayerView._highlightH
        visible: prayerView._hasData

        Rectangle {
            anchors.fill: parent
            color: prayerView.rootNode.prayerHighlightActive ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.highlightColor
            radius: Kirigami.Units.smallSpacing
            opacity: 0.15
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing / 2

            PlasmaComponents.Label {
                objectName: "prayerHighlightNameLabel"
                text: prayerView.rootNode.prayerHighlightActive
                    ? i18n("%1 %2", prayerView.rootNode.highlightedPrayerName, prayerView.rootNode.highlightedPrayerTime) // qmllint disable unqualified
                    : i18n("%1 %2", prayerView.rootNode.nextPrayerName, prayerView.rootNode.nextPrayerTime) // qmllint disable unqualified
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.5
                font.bold: true
                color: Kirigami.Theme.textColor
                horizontalAlignment: Text.AlignHCenter
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignHCenter
            }
            PlasmaComponents.Label {
                objectName: "prayerHighlightCountdownLabel"
                visible: !prayerView.rootNode.prayerHighlightActive && prayerView.rootNode.countdownText !== ""
                text: i18n("dans %1", prayerView.rootNode.countdownText) // qmllint disable unqualified
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.pointSize: Kirigami.Theme.defaultFont.pointSize
                opacity: 0.85
                color: Kirigami.Theme.textColor
                horizontalAlignment: Text.AlignHCenter
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignHCenter
            }
        }
    }

    // État vide : pas de boîte de surlignage vide ni de liste fantôme.
    PlasmaComponents.Label {
        id: emptyLabel
        objectName: "prayerEmptyLabel"
        anchors.top: parent.top
        anchors.topMargin: Kirigami.Units.smallSpacing
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: Kirigami.Units.largeSpacing
        anchors.rightMargin: Kirigami.Units.largeSpacing
        visible: !prayerView._hasData
        text: i18n("Aucun horaire disponible") // qmllint disable unqualified
        textFormat: Text.PlainText
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter
        opacity: 0.7
    }

    // List of Prayers
    ListView {
        id: prayerList
        objectName: "prayerList"
        anchors.top: parent.top
        anchors.topMargin: prayerView._highlightH
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        interactive: false
        clip: true
        model: prayerView.rootNode.dailyPrayerTimes.length === 6 ? 6 : 0

        delegate: Item {
            id: delegateRoot
            required property int index
            width: prayerList.width
            height: Kirigami.Units.gridUnit * 2.2

            // UI-02 : lecture du tableau pré-calculé `prayerLabels`
            // (réactif, suit _jumuaActive) ; repli sur la fonction pour
            // les roots de test qui n'exposent que celle-ci.
            readonly property string itemPrayerLabel: {
                const labels = prayerView.rootNode.prayerLabels
                if (labels && delegateRoot.index < labels.length && labels[delegateRoot.index] !== "")
                    return labels[delegateRoot.index]
                return prayerView.rootNode.prayerLabel(delegateRoot.index)
            }
            readonly property bool isNext: prayerView.rootNode.nextPrayerName === delegateRoot.itemPrayerLabel && delegateRoot.itemPrayerLabel !== "" && !prayerView.rootNode.prayerHighlightActive
            readonly property bool isActive: prayerView.rootNode.highlightedPrayerName === delegateRoot.itemPrayerLabel && delegateRoot.itemPrayerLabel !== ""

            // UI-06 : l'état prochaine/active est annoncé aux lecteurs
            // d'écran au lieu d'être couleur-seule.
            Accessible.role: Accessible.ListItem
            Accessible.name: i18n("%1 %2%3", delegateRoot.itemPrayerLabel, prayerView.rootNode.dailyPrayerTimes[delegateRoot.index], delegateRoot.isActive ? i18n(", prière en cours") : (delegateRoot.isNext ? i18n(", prochaine prière") : "")) // qmllint disable unqualified

            Rectangle {
                anchors.fill: parent
                anchors.margins: 2
                color: delegateRoot.isActive ? Kirigami.Theme.positiveTextColor : (delegateRoot.isNext ? Kirigami.Theme.highlightColor : "transparent")
                opacity: delegateRoot.isActive ? 0.3 : (delegateRoot.isNext ? 0.2 : 0)
                radius: Kirigami.Units.smallSpacing
                Behavior on opacity { NumberAnimation { duration: Kirigami.Units.longDuration } }
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Kirigami.Units.largeSpacing
                anchors.rightMargin: Kirigami.Units.largeSpacing

                Kirigami.Icon {
                    source: prayerView.rootNode.prayerIcons[delegateRoot.index]
                    Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                    Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                    color: Kirigami.Theme.textColor
                    Accessible.ignored: true
                }

                PlasmaComponents.Label {
                    objectName: "prayerNameLabel"
                    text: delegateRoot.itemPrayerLabel
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                    font.bold: delegateRoot.isNext || delegateRoot.isActive
                    color: Kirigami.Theme.textColor
                    Accessible.ignored: true
                }

                PlasmaComponents.Label {
                    objectName: "prayerTimeLabel"
                    text: prayerView.rootNode.dailyPrayerTimes[delegateRoot.index]
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    Layout.maximumWidth: Kirigami.Units.gridUnit * 5
                    font.bold: delegateRoot.isNext || delegateRoot.isActive
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.2
                    color: Kirigami.Theme.textColor
                    Accessible.ignored: true
                }
            }
        }
    }
}
