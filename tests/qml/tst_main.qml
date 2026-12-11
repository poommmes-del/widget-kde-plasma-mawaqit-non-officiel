import QtQuick 2.15
import QtTest 1.3

// TST-04 (dégradé, ruling documenté) : l'instanciation comportementale de
// contents/ui/main.qml est impossible sous qmltestrunner — la ligne
// `Plasmoid.backgroundHints: ...` exige l'objet attaché PlasmaQuick::
// PlasmoidAttached, fourni par le shell Plasma (contexte applet) et absent
// du harness (« Could not create attached properties object », prouvé par
// probe). Le seam plasmoidConfig/_cfg de main.qml reste en place pour la
// prod (config null-safe partout) ; les handlers (strip markup, toggles
// son/notif, loader audio) sont vérifiés au runtime par la relance
// plasmashell. Ici : contrat source du seam + chargement de la source
// contents/config/config.qml + création d'un PlasmoidItem nu.
TestCase {
    name: "MainPlasmoidSeam"

    function test_config_source_loads() {
        const comp = Qt.createComponent("../../contents/config/config.qml")
        compare(comp.status, Component.Ready, comp.errorString())
    }

    function test_plasmoid_item_creates_bare() {
        const item = Qt.createQmlObject(
            'import QtQuick 2.15; import org.kde.plasma.plasmoid; PlasmoidItem {}', this)
        verify(item !== null, "PlasmoidItem nu doit se créer hors attached")
        if (item) item.destroy()
    }

    // La garde statique du seam (aucun Plasmoid.configuration direct hors
    // le fallback _cfg) vit dans tests/resource-policy.test.mjs §14 :
    // la lecture XHR file:// est désactivée sous qmltestrunner (vérifié).
}
