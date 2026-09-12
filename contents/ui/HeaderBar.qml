import QtQuick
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
    }
    
    PlasmaComponents.Label {
        text: headerRoot.rootNode.mosqueName || "Mawaqit"
        textFormat: Text.PlainText
        font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.5
        font.bold: true
        Layout.fillWidth: true
        elide: Text.ElideRight
    }
    
    Item {
        // F-24 : enfant de RowLayout — pas de width/height directs
        // (comportement indéfini), passer par Layout.
        Layout.preferredWidth: notificationBtn.width
        Layout.preferredHeight: notificationBtn.height
        visible: headerRoot.rootNode.announcements.length > 0
        
        PlasmaComponents.ToolButton {
            id: notificationBtn
            icon.name: "notifications"
            onClicked: {
                headerRoot.rootNode.showAnnouncementsPanel = !headerRoot.rootNode.showAnnouncementsPanel;
                if (headerRoot.rootNode.showAnnouncementsPanel) headerRoot.rootNode.showConfig = false;
            }
        }
        
        Rectangle {
            width: Kirigami.Units.gridUnit * 0.8
            height: width
            radius: width / 2
            color: Kirigami.Theme.negativeTextColor
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: 2
            
            PlasmaComponents.Label {
                anchors.centerIn: parent
                text: headerRoot.rootNode.announcements.length
                color: Kirigami.Theme.backgroundColor
                font.pixelSize: 10
                font.bold: true
            }
        }
    }
    
    PlasmaComponents.ToolButton {
        icon.name: "view-refresh"
        enabled: !headerRoot.rootNode.isRefreshOnCooldown()
        onClicked: {
            if (headerRoot.rootNode.isRefreshOnCooldown()) return
            headerRoot.rootNode.markRefreshClick()
            headerRoot.rootNode.fetchNextPrayer()
        }
    }
    
    PlasmaComponents.ToolButton {
        icon.name: "configure"
        onClicked: {
            headerRoot.rootNode.showConfig = !headerRoot.rootNode.showConfig;
            if (headerRoot.rootNode.showConfig) {
                headerRoot.rootNode.showAnnouncementsPanel = false;
            }
        }
    }
}
