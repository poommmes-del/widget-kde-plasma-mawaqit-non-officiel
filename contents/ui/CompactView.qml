import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid

Item {
    id: compactRoot
    required property var rootNode

    readonly property bool isVertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical

    // Toggling the panel is only reachable via the MouseArea below; expose
    // the same action + label to assistive tech on the Item itself.
    Accessible.role: Accessible.Button
    Accessible.name: compactRoot.isVertical
        ? verticalStatusLabel.text + (verticalCountdownLabel.visible ? ", " + verticalCountdownLabel.text : "")
        : prayerLabel.text + (countdownLabel.visible ? ", " + countdownLabel.text : "")
    Accessible.focusable: true
    Accessible.onPressAction: {
        compactRoot.rootNode.expanded = !compactRoot.rootNode.expanded
    }

    // Borne fixe de la largeur demandée : un long nom de mosquée ne doit
    // pas étirer le panel indéfiniment. Fixe (pas stack.width) : la largeur
    // accordée par le conteneur peut être étroite et ne jamais ré-élargir —
    // le texte doit alors déborder (comportement historique, pas de clip
    // sur Item) au lieu d'être élidé en "M...".
    readonly property int _maxCompactWidth: 260

    Layout.minimumWidth: Math.min(Math.max(compactLayout.implicitWidth, verticalLayout.implicitWidth), compactRoot._maxCompactWidth)
    Layout.preferredWidth: Layout.minimumWidth
    Layout.minimumHeight: Math.max(compactLayout.implicitHeight, verticalLayout.implicitHeight)
    Layout.preferredHeight: Layout.minimumHeight

    StackLayout {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -2
        width: parent.width
        height: parent.height
        currentIndex: compactRoot.isVertical ? 1 : 0

        // Planar / horizontal panel: two-line column (prayer + countdown)
        // Hauteur naturelle, pas de lineHeight FixedHeight (ça clippe les
        // glyphes au lieu de tasser). minimumHeight suit implicitHeight.
        Column {
            id: compactLayout
            spacing: -4
            visible: !compactRoot.isVertical
            Layout.fillWidth: true
            // Pas de binding `width` ici : StackLayout impose de toute façon
            // sa taille à ses enfants (binding mort). Les labels gardent
            // leur largeur naturelle et débordent visiblement (pas de clip)
            // quand le panel accorde moins — c'est le comportement
            // historique. Le cap anti-stretch vit dans minimumWidth.

            PlasmaComponents.Label {
                id: prayerLabel
                text: compactRoot.rootNode.prayerHighlightActive
                    ? i18n("%1 %2", compactRoot.rootNode.highlightedPrayerName, compactRoot.rootNode.highlightedPrayerTime) // qmllint disable unqualified
                    : (compactRoot.rootNode.nextPrayerName ? i18n("%1 %2", compactRoot.rootNode.nextPrayerName, compactRoot.rootNode.nextPrayerTime) : (compactRoot.rootNode.mosqueName || i18n("Mawaqit"))) // qmllint disable unqualified
                textFormat: Text.PlainText
                font.pixelSize: Math.max(10, Kirigami.Theme.defaultFont.pixelSize - 1)
                font.bold: compactRoot.rootNode.prayerHighlightActive
                color: compactRoot.rootNode.prayerHighlightActive ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.textColor
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                // Centrage : la Column laisse x à 0 → AlignHCenter interne sans
                // effet. Ancre le centre du label sur celui de la colonne (qui
                // prend la largeur du widget) ; largeur naturelle conservée →
                // débordement symétrique si le panel est étroit, jamais élidé.
                anchors.horizontalCenter: parent.horizontalCenter
            }

            PlasmaComponents.Label {
                id: countdownLabel
                visible: !!compactRoot.rootNode.nextPrayerName && !compactRoot.rootNode.prayerHighlightActive
                text: i18n("dans %1", compactRoot.rootNode.countdownText) // qmllint disable unqualified
                textFormat: Text.PlainText
                font.pixelSize: Math.max(8, Kirigami.Theme.defaultFont.pixelSize - 2)
                opacity: compactRoot.rootNode.prayerHighlightActive ? 1 : 0.75
                color: compactRoot.rootNode.prayerHighlightActive ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.textColor
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }

        // Vertical panel (Plasma rotates the token 90°): single status line
        Column {
            id: verticalLayout
            spacing: 0
            visible: compactRoot.isVertical
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            // Idem colonne horizontale : pas de `width` (StackLayout gère).

            PlasmaComponents.Label {
                id: verticalStatusLabel
                text: compactRoot.rootNode.prayerHighlightActive
                    ? i18n("%1 %2", compactRoot.rootNode.highlightedPrayerName, compactRoot.rootNode.highlightedPrayerTime) // qmllint disable unqualified
                    : (compactRoot.rootNode.nextPrayerName ? compactRoot.rootNode.nextPrayerName : (compactRoot.rootNode.mosqueName || i18n("Mawaqit"))) // qmllint disable unqualified
                textFormat: Text.PlainText
                font.pixelSize: Math.max(10, Kirigami.Theme.defaultFont.pixelSize - 1)
                font.bold: compactRoot.rootNode.prayerHighlightActive
                color: compactRoot.rootNode.prayerHighlightActive ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.textColor
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                anchors.horizontalCenter: parent.horizontalCenter
            }

            PlasmaComponents.Label {
                id: verticalCountdownLabel
                visible: !!compactRoot.rootNode.nextPrayerName && !compactRoot.rootNode.prayerHighlightActive
                text: compactRoot.rootNode.countdownText
                textFormat: Text.PlainText
                font.pixelSize: Math.max(8, Kirigami.Theme.defaultFont.pixelSize - 2)
                opacity: 0.75
                color: compactRoot.rootNode.prayerHighlightActive ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.textColor
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        onClicked: compactRoot.rootNode.expanded = !compactRoot.rootNode.expanded
    }
}
