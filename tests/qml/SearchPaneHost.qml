import QtQuick 2.15
import org.kde.plasma.core
import "../../contents/ui" as UI

// Support de test (non exécuté par qmltestrunner — pas de préfixe tst_) :
// MosqueSearchPane.qml n'importe aucun module Plasma et résout donc i18n()
// par la chaîne de contextes de son lieu d'instanciation (en production :
// FullView). Instancié seul sous qmltestrunner, il faut lui fournir un
// parent dont le fichier importe un module Plasma (org.kde.plasma.core) —
// sinon chaque appel i18n() du pane lève ReferenceError.
Item {
    property alias pane: pane
    UI.MosqueSearchPane {
        id: pane
        anchors.fill: parent
    }
}
