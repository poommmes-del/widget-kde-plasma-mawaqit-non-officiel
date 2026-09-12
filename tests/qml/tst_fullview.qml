import QtQuick 2.15
import QtQuick.Window
import QtTest 1.3

// F4 : FullView doit rester lazy — les panneaux recherche (index 0) et
// annonces (index 2) ne sont INSTANCIÉS que quand leur page est active.
// Contrat public testé : fullRoot.searchPaneLoaded / notificationsLoaded.
TestCase {
    name: "MawaqitFullViewLazy"
    when: windowShown

    property var created: []

    // Fenêtre visible : un Item créé hors d'une scène rapporte une visibilité
    // effective fausse — sans elle, `visible` n'est pas testable (F-05/F-23).
    Window {
        id: testCaseWindow
        visible: true
        width: 600
        height: 500
    }

    function fakeRoot(extra) {
        const x = extra || {}
        const geo = x.enableGeoLocation === true
        const loading = x.isLoading === true
        const usable = x.hasUsablePrayerData !== false
        const status = x.statusText !== undefined ? x.statusText : ""
        const base =
            'import QtQuick 2.15\nQtObject {\n' +
            'property bool showConfig: false\n' +
            'property bool showAnnouncementsPanel: false\n' +
            'property bool isLoading: ' + (loading ? "true" : "false") + '\n' +
            'property bool enableGeoLocation: ' + (geo ? "true" : "false") + '\n' +
            'property string statusText: ' + JSON.stringify(status) + '\n' +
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
            'function isRefreshOnCooldown() { return false }\n' +
            'function hasUsablePrayerData() { return ' + (usable ? "true" : "false") + ' }\n}'
        const obj = Qt.createQmlObject(base, this, "FakeFullRoot")
        created.push(obj)
        return obj
    }

    function createView(rootNode) {
        const component = Qt.createComponent("../../contents/ui/FullView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const view = component.createObject(testCaseWindow.contentItem,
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

    // F-05 : le bouton géoloc est piloté par rootNode.enableGeoLocation.
    // L'ancien binding direct Plasmoid.configuration levait un
    // ReferenceError hors contexte plasmoid → geoLocationEnabled restait
    // false → bouton jamais visible. L'assert visible===true est donc
    // bloquant pour le bug (assertion déterministe de l'absence de
    // ReferenceError, cf. brief §1).
    function test_geolocate_button_visible_when_option_on() {
        const root = fakeRoot({ enableGeoLocation: true })
        const view = createView(root)
        wait(50)
        root.showConfig = true
        wait(100)
        verify(view.searchPaneLoaded, "search pane must load when open")
        const btn = findChild(view, "geoButton")
        verify(btn !== null, "geo locate button must exist in search pane")
        verify(btn.visible,
            "geo button must be visible when enableGeoLocation=true (F-05)")
    }

    function test_geolocate_button_hidden_when_option_off() {
        const root = fakeRoot()
        const view = createView(root)
        wait(50)
        root.showConfig = true
        wait(100)
        const btn = findChild(view, "geoButton")
        verify(btn !== null)
        verify(!btn.visible, "geo button must stay hidden when option off (opt-in)")
    }

    // F-23 : statusText hors nominal visible en page prière, PlainText,
    // avec bouton retry quand aucune donnée exploitable.
    function test_status_label_visible_when_offline() {
        const root = fakeRoot({
            statusText: "Hors ligne: aucune donnée disponible",
            isLoading: false,
            hasUsablePrayerData: false
        })
        const view = createView(root)
        wait(50)
        const label = findChild(view, "statusLabel")
        verify(label !== null, "status label must exist on prayer page")
        verify(label.visible, "status label visible when statusText non-nominal")
        verify(label.textFormat === Text.PlainText,
            "status label must be PlainText (F-10)")
        const retry = findChild(view, "retryButton")
        verify(retry !== null, "retry button must exist")
        verify(retry.visible, "retry visible when !loading && no usable data")
    }

    // F-23 : état nominal "À jour" → label masqué, retry masqué (données OK).
    function test_status_label_hidden_when_up_to_date() {
        const root = fakeRoot({ statusText: "À jour" })
        const view = createView(root)
        wait(50)
        const label = findChild(view, "statusLabel")
        verify(label !== null)
        verify(!label.visible, "status label hidden when nominal 'À jour'")
        const retry = findChild(view, "retryButton")
        verify(retry !== null)
        verify(!retry.visible, "retry hidden when usable data present")
    }

    // F-23 : "Chargement…" + isLoading → label et retry masqués.
    function test_status_label_hidden_while_loading() {
        const root = fakeRoot({ statusText: "Chargement…", isLoading: true })
        const view = createView(root)
        wait(50)
        const label = findChild(view, "statusLabel")
        verify(label !== null)
        verify(!label.visible, "status label hidden while loading")
        const retry = findChild(view, "retryButton")
        verify(retry !== null)
        verify(!retry.visible, "retry hidden while loading")
    }
}
