import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents
import "logic.js" as Logic

// F-24 : scope lié (voir PrayerView.qml) ; modelData/index injectés via
// propriétés requises.
pragma ComponentBehavior: Bound

Item {
    id: notifRoot
    required property var rootNode

    property var model: []
    property string expandedImageSource: ""
    signal closeRequested()

    function safeImageSource(raw) {
        const value = (raw || "").trim()
        return Logic.isSafeRemoteImageUrl(value) ? value : ""
    }

    function resetState() {
        // Force l'état car le popup vit dans Overlay.overlay (window-level)
        // et survit au hide/show du widget. Popup.opened est read-only :
        // on appelle close() quand il est ouvert, sinon le flag reste collé.
        if (imageViewer.opened) {
            imageViewer.close()
        }
        imageViewer.visible = false
        expandedImageSource = ""
    }

    // Reset direct quand le PlasmoidItem collapse (bypass la chaîne
    // main.qml → FullView → NotificationsPanel pour fiabilité).
    Connections {
        target: notifRoot.rootNode
        function onExpandedChanged() {
            if (!notifRoot.rootNode.expanded) {
                notifRoot.resetState()
            }
        }
    }

    function openImageViewer(source) {
        const safe = safeImageSource(source)
        if (!safe) return
        if (imageViewer.opened && expandedImageSource === safe) {
            imageViewer.close()
            return
        }
        expandedImageSource = safe
        imageViewer.open()
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: Kirigami.Units.smallSpacing
        
        RowLayout {
            Layout.fillWidth: true
            
            PlasmaComponents.Label {
                text: i18n("Votre mosquée vous informe") // qmllint disable unqualified
                font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.2
                font.bold: true
                Layout.fillWidth: true
            }
            
            PlasmaComponents.ToolButton {
                icon.name: "window-close"
                onClicked: notifRoot.closeRequested()
            }
        }
        
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Kirigami.Theme.textColor
            opacity: 0.2
        }
        
        ListView {
            id: listView
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            flickDeceleration: 2200
            maximumFlickVelocity: 14000
            pressDelay: 0
            model: notifRoot.model
            spacing: Kirigami.Units.largeSpacing
            
            delegate: Item {
                id: delegateRoot
                required property int index
                required property var modelData
                width: listView.width
                implicitHeight: delegateLayout.implicitHeight + Kirigami.Units.largeSpacing
                
                ColumnLayout {
                    id: delegateLayout
                    width: parent.width
                    spacing: Kirigami.Units.smallSpacing
                    
                    PlasmaComponents.Label {
                        text: delegateRoot.modelData.title || ""
                        textFormat: Text.PlainText
                        font.bold: true
                        color: Kirigami.Theme.highlightColor
                        visible: text.length > 0
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                    }
                    
                    PlasmaComponents.Label {
                        text: delegateRoot.modelData.content || ""
                        textFormat: Text.PlainText
                        visible: text.length > 0
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        opacity: 0.9
                    }
                    
                    Image {
                        id: announcementImage
                        source: notifRoot.safeImageSource(delegateRoot.modelData.image)
                        visible: source.toString().length > 0
                        Layout.fillWidth: true
                        Layout.maximumHeight: Kirigami.Units.gridUnit * 10
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        sourceSize.width: Math.round(listView.width)
                        sourceSize.height: Math.round(Kirigami.Units.gridUnit * 10)

                        MouseArea {
                            anchors.fill: parent
                            enabled: parent.visible
                            cursorShape: Qt.PointingHandCursor
                            onClicked: notifRoot.openImageViewer(announcementImage.source.toString())
                        }
                    }
                    
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Kirigami.Theme.textColor
                        opacity: 0.1
                        Layout.topMargin: Kirigami.Units.smallSpacing
                        visible: delegateRoot.index < listView.count - 1
                    }
                }
            }
            
        }
        
        PlasmaComponents.Label {
            visible: notifRoot.model.length === 0
            text: i18n("Aucune notification") // qmllint disable unqualified
            Layout.fillWidth: true
            Layout.fillHeight: true
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            opacity: 0.5
        }
    }

    Popup {
        id: imageViewer
        anchors.centerIn: Overlay.overlay
        width: Math.min(notifRoot.width * 0.95, Kirigami.Units.gridUnit * 48)
        height: Math.min(notifRoot.height * 0.95, Kirigami.Units.gridUnit * 36)
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        padding: Kirigami.Units.smallSpacing
        background: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.9)
            radius: Kirigami.Units.smallSpacing
        }
        onClosed: notifRoot.expandedImageSource = ""

        Item {
            anchors.fill: parent

            Image {
                id: expandedImage
                anchors.fill: parent
                anchors.margins: Kirigami.Units.largeSpacing
                source: notifRoot.expandedImageSource
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                sourceSize.width: Math.round(imageViewer.width)
                sourceSize.height: Math.round(imageViewer.height)

                MouseArea {
                    anchors.fill: parent
                    enabled: expandedImage.source.toString().length > 0
                    cursorShape: Qt.PointingHandCursor
                    onClicked: imageViewer.close()
                }
            }

            PlasmaComponents.ToolButton {
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: Kirigami.Units.smallSpacing
                icon.name: "window-close"
                onClicked: imageViewer.close()
            }
        }
    }
}
