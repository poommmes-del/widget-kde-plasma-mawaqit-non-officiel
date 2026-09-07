import QtQuick 2.15
import QtQuick.Layouts
import QtTest 1.3

TestCase {
    name: "MawaqitCompact"

    function createFakeRoot(nextName, nextTime, countdown, mosque) {
        return Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject {\n' +
            'property bool prayerHighlightActive: false\n' +
            'property string highlightedPrayerName: ""\n' +
            'property string highlightedPrayerTime: ""\n' +
            'property string nextPrayerName: "' + nextName + '"\n' +
            'property string nextPrayerTime: "' + nextTime + '"\n' +
            'property string countdownText: "' + countdown + '"\n' +
            'property string mosqueName: "' + mosque + '"\n' +
            'property bool expanded: false\n}',
            this, "FakeCompactRoot")
    }

    function compactChildren(view) {
        verify(view.children.length >= 1)
        const stack = view.children[0]
        verify(stack.children.length >= 2)
        return {
            column: stack.children[0],
            prayer: stack.children[0].children[0],
            countdown: stack.children[0].children[1]
        }
    }

    function test_compact_does_not_elide_prayer_on_narrow_grant() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        // Grant étroit type panel qui ne ré-élargit pas : le texte doit
        // déborder (comportement historique) au lieu d'être élidé en "M...".
        const view = component.createObject(this, { rootNode: rootNode, width: 40, height: 40 })
        verify(view !== null)
        const c = compactChildren(view)
        compare(c.prayer.truncated, false)
        compare(c.countdown.truncated, false)
        view.destroy()
        rootNode.destroy()
    }

    function test_compact_both_lines_centered() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        // Largeur large : les deux lignes doivent être centrées horizontalement
        // dans le widget (centre du label == centre de la colonne).
        const view = component.createObject(this, { rootNode: rootNode, width: 200, height: 40 })
        verify(view !== null)
        const c = compactChildren(view)
        const colCenter = c.column.width / 2
        verify(Math.abs(c.prayer.x + c.prayer.width / 2 - colCenter) <= 1,
            "prayer line not centered: x=" + c.prayer.x + " w=" + c.prayer.width + " colW=" + c.column.width)
        verify(Math.abs(c.countdown.x + c.countdown.width / 2 - colCenter) <= 1,
            "countdown line not centered: x=" + c.countdown.x + " w=" + c.countdown.width + " colW=" + c.column.width)
        view.destroy()
        rootNode.destroy()
    }

    function test_compact_minimum_width_is_capped() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const longName = "Mosquee de la Tres Longue Rue des Exemples Unis"
        const rootNode = createFakeRoot("", "", "", longName)
        const view = component.createObject(this, { rootNode: rootNode, width: 300, height: 40 })
        verify(view !== null)
        // Cap anti-stretch : la largeur DEMANDÉE au panel est bornée même
        // pour un très long nom (le rendu, lui, déborde sans elide forcée).
        verify(view.Layout.minimumWidth <= 260,
            "requested width must be capped, got " + view.Layout.minimumWidth)
        view.destroy()
        rootNode.destroy()
    }
}
