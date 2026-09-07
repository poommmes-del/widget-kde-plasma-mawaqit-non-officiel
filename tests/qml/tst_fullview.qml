import QtQuick 2.15
import QtTest 1.3

// F4 : FullView doit rester lazy — les panneaux recherche (index 0) et
// annonces (index 2) ne sont INSTANCIÉS que quand leur page est active.
// Contrat public testé : fullRoot.searchPaneLoaded / notificationsLoaded.
TestCase {
    name: "MawaqitFullViewLazy"
    when: windowShown

    property var created: []

    function fakeRoot(extra) {
        const base =
            'import QtQuick 2.15\nQtObject {\n' +
            'property bool showConfig: false\n' +
            'property bool showAnnouncementsPanel: false\n' +
            'property bool isLoading: false\n' +
            'property string mosqueName: "Mosquee Test"\n' +
            'property var dailyPrayerTimes: []\n' +
            'property var prayerIcons: []\n' +
            'property string nextPrayerName: ""\n' +
            'property string nextPrayerTime: ""\n' +
            'property string countdownText: ""\n' +
            'property bool prayerHighlightActive: false\n' +
            'property string highlightedPrayerName: ""\n' +
            'property string highlightedPrayerTime: ""\n' +
            'property var announcements: []\n' +
            'property string dailyPrayerJumua: ""\n' +
            'property string dailyPrayerJumua2: ""\n' +
            'property string jumuaLabel: "Jumua"\n' +
            'property string temperature: ""\n' +
            'property string weatherIconName: ""\n' +
            'property bool expanded: false\n' +
            'function configuredLocale() { return "fr" }\n' +
            'function prayerLabel(n) { return n }\n' +
            'function setTargetUrl(u) { }\n' +
            'function fetchNextPrayer() { }\n' +
            'function markRefreshClick() { }\n' +
            'function isRefreshOnCooldown() { return false }\n}'
        const obj = Qt.createQmlObject(base, this, "FakeFullRoot")
        created.push(obj)
        return obj
    }

    function createView(rootNode) {
        const component = Qt.createComponent("../../contents/ui/FullView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const view = component.createObject(this,
            { rootNode: rootNode, width: 500, height: 400 })
        verify(view !== null)
        created.push(view)
        return view
    }

    function tearDown() {
        for (let i = created.length - 1; i >= 0; i--)
            created[i].destroy()
        created = []
    }

    // Au repos (page prière = index 1) : aucun des deux panneaux lourds.
    function test_deferred_panels_not_instantiated_at_rest() {
        const root = fakeRoot()
        const view = createView(root)
        wait(50)
        verify(view.searchPaneLoaded === false,
            "search pane must NOT be instantiated on prayer page")
        verify(view.notificationsLoaded === false,
            "notifications pane must NOT be instantiated on prayer page")
    }

    // Panneau recherche instancié quand ouvert, détruit quand refermé.
    function test_search_pane_loads_only_when_open() {
        const root = fakeRoot()
        const view = createView(root)
        wait(50)
        verify(!view.searchPaneLoaded)
        root.showConfig = true
        wait(50)
        verify(view.searchPaneLoaded === true,
            "search pane must instantiate when showConfig=true")
        root.showConfig = false
        wait(50)
        verify(view.searchPaneLoaded === false,
            "search pane must unload when closed (memory au repos)")
    }

    // Panneau annonces idem via showAnnouncementsPanel.
    function test_notifications_pane_loads_only_when_open() {
        const root = fakeRoot()
        const view = createView(root)
        wait(50)
        verify(!view.notificationsLoaded)
        root.showAnnouncementsPanel = true
        wait(50)
        verify(view.notificationsLoaded === true,
            "notifications pane must instantiate when showAnnouncementsPanel=true")
        root.showAnnouncementsPanel = false
        wait(50)
        verify(view.notificationsLoaded === false,
            "notifications pane must unload when closed")
    }

    // resetInternalPanels() ne doit JAMAIS crasher quand les panneaux
    // ne sont pas chargés (Loader.item == null).
    function test_reset_internal_panels_safe_when_unloaded() {
        const root = fakeRoot()
        const view = createView(root)
        wait(50)
        view.resetInternalPanels()
        verify(true)
    }
}
