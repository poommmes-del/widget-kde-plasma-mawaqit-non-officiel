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
    // main.qml → FullView → panelsReset, qui passe par un appel dynamique
    // sur `fullRepresentation` et peut échouer).
    // m-37 : ce chemin fait AUTORITÉ — `resetInternalPanels()` de FullView
    // émet le même signal pour le panneau de recherche, mais celui-ci n'a
    // pas de popup en Overlay à nettoyer et n'a donc rien à faire de plus.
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
                Accessible.name: i18n("Fermer le panneau des annonces") // qmllint disable unqualified
                ToolTip.visible: hovered
                ToolTip.text: i18n("Fermer le panneau des annonces") // qmllint disable unqualified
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
            objectName: "annList"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            // m-31 : la liste doit être atteignable au clavier, pas seulement
            // à la souris.
            activeFocusOnTab: true
            keyNavigationEnabled: true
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
                // UI-16 : le corps tronqué à 12 lignes peut être déplié ;
                // reset à chaque réutilisation du délégué par le recycleur.
                property bool contentExpanded: false
                // Choix utilisateur explicite (remplace le gate D5/UI-19) :
                // les images d'annonces sont affichées par défaut, sans
                // clic préalable. La redirection d'une image vers un autre
                // hôte n'est pas bornée (postulat documenté au README).
                readonly property string safeImageUrl: notifRoot.safeImageSource((delegateRoot.modelData && delegateRoot.modelData.image) || "")
                onModelDataChanged: {
                    contentExpanded = false
                }
                width: listView.width
                implicitHeight: delegateLayout.implicitHeight + Kirigami.Units.largeSpacing
                // m-31 : sémantique de groupe pour les lecteurs d'écran (le
                // delegate est un `Item` nu, sans nom ni rôle).
                Accessible.role: Accessible.ListItem
                Accessible.name: delegateRoot.modelData.title || ""
                
                ColumnLayout {
                    id: delegateLayout
                    width: parent.width
                    spacing: Kirigami.Units.smallSpacing
                    
                    PlasmaComponents.Label {
                        objectName: "annTitleLabel"
                        text: delegateRoot.modelData.title || ""
                        textFormat: Text.PlainText
                        font.bold: true
                        // UI-13 : highlightColor en petit texte est mal
                        // contrasté sur plusieurs thèmes ; le titre est déjà
                        // exposé par Accessible.name du délégué (UI-07).
                        color: Kirigami.Theme.textColor
                        Accessible.ignored: true
                        visible: text.length > 0
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                    }
                    
                    PlasmaComponents.Label {
                        id: annContentLabel
                        objectName: "annContentLabel"
                        text: delegateRoot.modelData.content || ""
                        textFormat: Text.PlainText
                        visible: text.length > 0
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        // m-43 : le corps peut atteindre 1200 caractères —
                        // sans plafond, une annonce devient un parcours de
                        // défilement de ~60 lignes dans un viewport de 375 px,
                        // sans barre de défilement.
                        // UI-16 : dépliable via le bouton ci-dessous.
                        maximumLineCount: delegateRoot.contentExpanded ? 0 : 12
                        elide: Text.ElideRight
                        opacity: 0.9
                    }

                    PlasmaComponents.Button {
                        objectName: "annExpandButton"
                        text: delegateRoot.contentExpanded ? i18n("Réduire") : i18n("Lire la suite") // qmllint disable unqualified
                        visible: annContentLabel.visible && (delegateRoot.contentExpanded || annContentLabel.truncated)
                        flat: true
                        onClicked: delegateRoot.contentExpanded = !delegateRoot.contentExpanded
                    }
                    
                    Image {
                        id: announcementImage
                        objectName: "annImage"
                        source: delegateRoot.safeImageUrl
                        // UI-17 : une image cassée affiche un libellé plutôt
                        // qu'un cadre vide muet.
                        visible: source.toString().length > 0 && status !== Image.Error
                        Layout.fillWidth: true
                        Layout.maximumHeight: Kirigami.Units.gridUnit * 10
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        sourceSize.width: Math.round(listView.width)
                        sourceSize.height: Math.round(Kirigami.Units.gridUnit * 10)
                        // UI-07 : atteignable au clavier et actionnable par
                        // les technologies d'assistance, pas souris-seule.
                        activeFocusOnTab: true
                        Accessible.role: Accessible.Button
                        Accessible.name: i18n("Afficher l'image en plein écran") // qmllint disable unqualified
                        Accessible.onPressAction: notifRoot.openImageViewer(announcementImage.source.toString())
                        Keys.onReturnPressed: notifRoot.openImageViewer(announcementImage.source.toString())
                        Keys.onEnterPressed: notifRoot.openImageViewer(announcementImage.source.toString())
                        Keys.onSpacePressed: notifRoot.openImageViewer(announcementImage.source.toString())

                        MouseArea {
                            anchors.fill: parent
                            enabled: parent.visible
                            cursorShape: Qt.PointingHandCursor
                            onClicked: notifRoot.openImageViewer(announcementImage.source.toString())
                        }
                    }

                    PlasmaComponents.Label {
                        objectName: "annImageError"
                        text: i18n("Image indisponible") // qmllint disable unqualified
                        textFormat: Text.PlainText
                        visible: announcementImage.status === Image.Error
                        Layout.fillWidth: true
                        opacity: 0.7
                    }
                    
                    Rectangle {
                        objectName: "annSeparator"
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
            objectName: "annEmptyLabel"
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
        objectName: "imageViewer"
        parent: Overlay.overlay
        // V-2 : la popup suit l'overlay tant qu'il est plus petit que le
        // plafond ; au-delà (écran HiDPI, fenêtre maximisée) elle est
        // bornée — sans plafond, la zone noire couvrait tout l'écran pour
        // une image de 300 px.
        anchors.centerIn: Overlay.overlay
        width: Math.min(Overlay.overlay.width, Kirigami.Units.gridUnit * 48)
        height: Math.min(Overlay.overlay.height, Kirigami.Units.gridUnit * 36)
        modal: true
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        padding: 0
        background: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.9)
            radius: Kirigami.Units.smallSpacing
        }
        onClosed: notifRoot.expandedImageSource = ""

        Item {
            anchors.fill: parent

            Image {
                id: expandedImage
                objectName: "expandedImage"
                anchors.fill: parent
                source: notifRoot.expandedImageSource
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                // V-2 : plafonner le décodage à 2× le viewport — pleine
                // définition sur écran HiDPI, mémoire bornée.
                // PreserveAspectFit letterbox le reste. SANS sourceSize, un
                // QQuickImage asynchrone décode la source à sa résolution
                // native dans un tampon ARGB32 — donc dans plasmashell : un
                // asset 6000×4000 = 96 Mo, plus le tampon de transfert.
                // isSafeRemoteImageUrl borne l'URL et l'hôte, pas le corps.
                sourceSize.width: Math.round(imageViewer.width * 2)
                sourceSize.height: Math.round(imageViewer.height * 2)
                // UI-17 : libellé d'erreur plutôt qu'un cadre noir muet.
                visible: status !== Image.Error

                MouseArea {
                    anchors.fill: parent
                    enabled: expandedImage.source.toString().length > 0
                    cursorShape: Qt.PointingHandCursor
                    onClicked: imageViewer.close()
                }
            }

            PlasmaComponents.Label {
                objectName: "expandedImageError"
                anchors.centerIn: parent
                text: i18n("Image indisponible") // qmllint disable unqualified
                textFormat: Text.PlainText
                color: "white"
                visible: expandedImage.status === Image.Error
            }

            PlasmaComponents.ToolButton {
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: Kirigami.Units.smallSpacing
                icon.name: "window-close"
                Accessible.name: i18n("Fermer l'image") // qmllint disable unqualified
                ToolTip.visible: hovered
                ToolTip.text: i18n("Fermer l'image") // qmllint disable unqualified
                onClicked: imageViewer.close()
            }
        }
    }
}
