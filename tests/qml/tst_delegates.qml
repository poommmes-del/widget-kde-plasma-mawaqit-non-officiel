import QtQuick 2.15
import QtQuick.Window 2.15
import QtTest 1.3

// Garde F-24 : le contenu des delegates doit survivre au passage en
// `pragma ComponentBehavior: Bound` + `required property index/modelData`.
// Si le scope lié casse l'accès aux données (outer id ou injecté), ces
// tests échouent (labels vides) au lieu de casser silencieusement le widget.
TestCase {
    name: "MawaqitDelegates"

    function createPrayerRoot() {
        return Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject {\n' +
            'property bool prayerHighlightActive: false\n' +
            'property string highlightedPrayerName: ""\n' +
            'property string highlightedPrayerTime: ""\n' +
            'property string nextPrayerName: "Maghrib"\n' +
            'property string nextPrayerTime: "19:31"\n' +
            'property string countdownText: "29m"\n' +
            'property string mosqueName: "Mosquee"\n' +
            'property var dailyPrayerTimes: ["05:30", "07:00", "12:30", "15:45", "19:31", "21:00"]\n' +
            'property var prayerIcons: ["", "", "", "", "", ""]\n' +
            'function prayerLabel(idx) { return ["Fajr", "Chourouk", "Dhuhr", "Asr", "Maghrib", "Isha"][idx] || "" }\n}',
            this, "FakePrayerRoot")
    }

    function prayerListOf(view) {
        verify(view.children.length >= 2)
        const list = view.children[1]
        verify(list !== null)
        return list
    }

    function delegateAt(list, i) {
        // Les delegates ListView sont instanciés au polish suivant —
        // attendre leur création au lieu de supposer la synchronicité.
        let delegate = null
        for (let k = 0; k < 100 && !delegate; ++k) {
            delegate = list.itemAtIndex(i)
            if (!delegate) wait(10)
        }
        verify(delegate !== null, "delegate " + i + " missing")
        return delegate
    }

    function delegateRow(list, i) {
        const delegate = delegateAt(list, i)
        // Delegate Item > [Rectangle, RowLayout] ; RowLayout > [Icon, name, time].
        const row = delegate.children[1]
        verify(row !== null)
        return { name: row.children[1].text, time: row.children[2].text }
    }

    function test_prayer_view_delegate_renders_six_slots() {
        const component = Qt.createComponent("../../contents/ui/PrayerView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createPrayerRoot()
        const view = component.createObject(this, { rootNode: rootNode, width: 300, height: 500 })
        verify(view !== null)
        const list = prayerListOf(view)
        compare(list.count, 6)
        const names = ["Fajr", "Chourouk", "Dhuhr", "Asr", "Maghrib", "Isha"]
        const times = ["05:30", "07:00", "12:30", "15:45", "19:31", "21:00"]
        for (let i = 0; i < 6; ++i) {
            const row = delegateRow(list, i)
            compare(row.name, names[i], "slot " + i + " label")
            compare(row.time, times[i], "slot " + i + " time")
        }
        view.destroy()
        rootNode.destroy()
    }

    // NOTE : ne pas suffixer un test par `_data` — QtTest l'interprète
    // comme fonction data-driven et ne l'exécute jamais comme test.
    function test_notifications_delegate_renders_title_and_content() {
        const component = Qt.createComponent("../../contents/ui/NotificationsPanel.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject { property bool expanded: true\n}',
            this, "FakeNotifRoot")
        const items = [{ title: "Titre un", content: "Contenu un", image: "" },
                       { title: "Titre deux", content: "", image: "" }]
        const panel = component.createObject(this, { rootNode: rootNode, model: items, width: 300, height: 500 })
        verify(panel !== null)
        // Panel Item > [ColumnLayout, Popup] ; ColumnLayout > [RowLayout, sep, ListView, emptyLabel].
        const list = panel.children[0].children[2]
        verify(list !== null)
        compare(list.count, 2)
        // Delegate Item > ColumnLayout > [title, content, Image, separator].
        const first = delegateAt(list, 0).children[0]
        compare(first.children[0].text, "Titre un")
        compare(first.children[1].text, "Contenu un")
        const second = delegateAt(list, 1).children[0]
        compare(second.children[0].text, "Titre deux")
        panel.destroy()
        rootNode.destroy()
    }

    function test_notifications_separator_hidden_on_last_item() {
        const component = Qt.createComponent("../../contents/ui/NotificationsPanel.qml")
        compare(component.status, Component.Ready, component.errorString())
        // `visible` se lit effectif : il faut une fenêtre (offscreen) pour
        // observer le binding du séparateur, pas seulement sa valeur locale.
        const win = Qt.createQmlObject(
            'import QtQuick 2.15\nimport QtQuick.Window 2.15\nWindow { width: 300; height: 500; visible: true }',
            this, "SepWindow")
        const rootNode = Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject { property bool expanded: true\n}',
            this, "FakeNotifRoot2")
        const items = [{ title: "A", content: "a", image: "" },
                       { title: "B", content: "b", image: "" }]
        const panel = component.createObject(win.contentItem, { rootNode: rootNode, model: items, width: 300, height: 500 })
        verify(panel !== null)
        const list = panel.children[0].children[2]
        // Séparateur : visible = index < count - 1 (4e enfant du delegate).
        compare(delegateAt(list, 0).children[0].children[3].visible, true)
        compare(delegateAt(list, 1).children[0].children[3].visible, false)
        panel.destroy()
        rootNode.destroy()
        win.destroy()
    }
}
