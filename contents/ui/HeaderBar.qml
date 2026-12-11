import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents

RowLayout {
    id: headerRoot
    required property var rootNode
    
    Layout.fillWidth: true
    
    Image {
        source: Qt.resolvedUrl("favicon.png")
        Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
        Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
        fillMode: Image.PreserveAspectFit
        Accessible.ignored: true
    }
    
    PlasmaComponents.Label {
        objectName: "mosqueNameLabel"
        text: headerRoot.rootNode.mosqueName || i18n("Mawaqit") // qmllint disable unqualified
        textFormat: Text.PlainText
        font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.5
        font.bold: true
        Layout.fillWidth: true
        elide: Text.ElideRight
        // UI-18 : nom élidé sans aucun moyen de lire la forme pleine.
        // PlasmaComponents.Label n'a pas `hoverEnabled` : HoverHandler.
        HoverHandler {
            id: mosqueHover
        }
        ToolTip.visible: mosqueHover.hovered && truncated
        ToolTip.text: text
        ToolTip.delay: 300
    }
    
    Item {
        // F-24 : enfant de RowLayout — pas de width/height directs
        // (comportement indéfini), passer par Layout.
        objectName: "notificationBadgeSlot"
        Layout.preferredWidth: notificationBtn.width
        Layout.preferredHeight: notificationBtn.height
        visible: headerRoot.rootNode.announcements.length > 0
        
        PlasmaComponents.ToolButton {
            id: notificationBtn
            objectName: "notificationButton"
            icon.name: "notifications"
            // V-6 : bouton icône-seule — `text` est vide, donc ni le nom
            // accessible ni l'infobulle ne tombaient d'eux-mêmes.
            Accessible.name: i18np("%1 annonce de la mosquée", "%1 annonces de la mosquée", headerRoot.rootNode.announcements.length) // qmllint disable unqualified
            ToolTip.visible: hovered
            ToolTip.text: i18np("%1 annonce de la mosquée", "%1 annonces de la mosquée", headerRoot.rootNode.announcements.length) // qmllint disable unqualified
            onClicked: {
                headerRoot.rootNode.showAnnouncementsPanel = !headerRoot.rootNode.showAnnouncementsPanel;
                if (headerRoot.rootNode.showAnnouncementsPanel) headerRoot.rootNode.showConfig = false;
            }
        }
        
        Rectangle {
            objectName: "notificationBadge"
            Accessible.ignored: true
            width: Kirigami.Units.gridUnit * 0.8
            height: width
            radius: width / 2
            color: Kirigami.Theme.negativeTextColor
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: 2
            
            PlasmaComponents.Label {
                objectName: "notificationBadgeCount"
                anchors.centerIn: parent
                text: headerRoot.rootNode.announcements.length
                color: Kirigami.Theme.backgroundColor
                font.pointSize: Kirigami.Theme.defaultFont.pointSize * 0.7
                font.bold: true
            }
        }
    }
    
    PlasmaComponents.ToolButton {
        objectName: "refreshButton"
        icon.name: "view-refresh"
        Accessible.name: i18n("Actualiser les horaires") // qmllint disable unqualified
        ToolTip.visible: hovered
        ToolTip.text: i18n("Actualiser les horaires") // qmllint disable unqualified
        // I-1 : propriété réactive (le fetcher la réveille à l'expiration du
        // cooldown) — jamais la fonction Date.now(), non réévaluée par le
        // binding. Le guard onClicked reste la deuxième ligne de défense.
        enabled: headerRoot.rootNode.refreshReady
        onClicked: {
            if (headerRoot.rootNode.isRefreshOnCooldown()) return
            headerRoot.rootNode.markRefreshClick()
            headerRoot.rootNode.fetchNextPrayer()
        }
    }

    PlasmaComponents.ToolButton {
        objectName: "configureButton"
        icon.name: "configure"
        Accessible.name: i18n("Configurer la mosquée") // qmllint disable unqualified
        ToolTip.visible: hovered
        ToolTip.text: i18n("Configurer la mosquée") // qmllint disable unqualified
        onClicked: {
            headerRoot.rootNode.showConfig = !headerRoot.rootNode.showConfig;
            if (headerRoot.rootNode.showConfig) {
                headerRoot.rootNode.showAnnouncementsPanel = false;
            }
        }
    }
}
