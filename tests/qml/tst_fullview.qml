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

    // V-9 : les DEUX littéraux traduits dont le backend compose
    // `statusNominal`. Ils sont exposés par le TestCase (et non recopiés en
    // dur dans la chaîne QML) pour que la comparaison reste lisible.
    readonly property string nominalOk: "À jour"
    readonly property string nominalLoading: "Chargement…"

    function fakeRoot(extra) {        const x = extra || {}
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
            // V-9 : le backend est désormais l'unique juge du statut « nominal »
            // (la vue ne re-dérive plus les littéraux traduits). Le faux root
            // doit donc exposer la même propriété, sinon `_nominal` vaut
            // undefined et le label de statut s'affiche toujours.
            'readonly property bool statusNominal: statusText === "" || statusText === "' + nominalOk + '" || statusText === "' + nominalLoading + '"\n' +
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
            'property bool refreshReady: true\n' +
            'function configuredLocale() { return "fr" }\n' +
            // Étiquettes COHÉRENTES avec nextPrayerName/highlightedPrayerName :
            // la version précédente renvoyait l'index numérique, donc le
            // chemin de surlignage isNext/isActive de PrayerView ne pouvait
            // jamais être exercé avec des valeurs qui se correspondent.
            'function prayerLabel(n) { return ["Fajr", "Chourouk", "Dhuhr", "Asr", "Maghrib", "Isha"][n] || "" }\n' +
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

    // `tearDown()` n'est PAS un hook du TestCase QML (seuls init/cleanup/
    // initTestCase/cleanupTestCase existent) : les vues et les faux roots
    // n'étaient jamais détruits et `Component.onDestruction` ne partait
    // jamais. D'où `cleanup()`.
    function cleanup() {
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

    // V-7 : les deux drapeaux de main.qml sont indépendants ; c'est le
    // ternaire `_page` de FullView qui tranche, et le header qui les tient
    // exclusifs. Si les deux drapeaux sont vrais en même temps, la config doit
    // gagner (index 0) et le panneau des annonces ne doit pas être chargé.
    function test_config_page_wins_when_both_panel_flags_are_true() {
        const root = fakeRoot()
        const view = createView(root)
        wait(50)
        root.showAnnouncementsPanel = true
        wait(50)
        verify(view.notificationsLoaded === true, "le panneau annonces est chargé")
        root.showConfig = true
        wait(50)
        verify(view.searchPaneLoaded === true, "la config prend la priorité")
        verify(view.notificationsLoaded === false,
            "les deux drapeaux vrais en même temps ne doivent pas charger deux panneaux lourds")
    }

    // Les ancres objectName duPrayerView permettent d'atteindre la page
    // prière sans passer par une position dans `children[]`.
    function test_prayer_view_is_reachable_by_object_name() {
        const root = fakeRoot({ statusText: "À jour" })
        const view = createView(root)
        wait(50)
        const prayerView = findChild(view, "fullPrayerView")
        verify(prayerView !== null, "fullPrayerView doit être atteignable (objectName)")
        const list = findChild(prayerView, "prayerList")
        verify(list !== null, "prayerList doit être atteignable (objectName)")
        // Le faux root expose 0 créneau : la liste est vide mais présente.
        compare(list.count, 0, "aucun créneau sans dailyPrayerTimes")
    }

    // resetInternalPanels() ne doit JAMAIS crasher quand les panneaux
    // ne sont pas chargés (Loader.item == null) — ET, quand ils le sont, il
    // doit réellement les remettre à zéro. L'ancien `verify(true)` de ce test
    // était un littéral qui ne pouvait pas échouer (T-19) : une régression
    // qui désaccouple `resetInternalPanels()` de `resetState()` passait.
    function test_reset_internal_panels_clears_loaded_pane_and_is_safe_when_unloaded() {
        const root = fakeRoot()
        const view = createView(root)
        wait(50)
        // Panneaux déchargés : le reset ne doit pas lever…
        view.resetInternalPanels()
        verify(!view.searchPaneLoaded, "un reset ne doit charger aucun panneau")
        // …panneau chargé : il doit vider la saisie et le statut en cours.
        root.showConfig = true
        wait(100)
        const field = findChild(view, "searchField")
        const status = findChild(view, "searchStatus")
        verify(field !== null, "le champ de recherche doit être atteignable (objectName)")
        verify(status !== null, "le libellé de statut doit être atteignable (objectName)")
        field.text = "lyon"
        status.text = "Recherche…"
        wait(20)
        view.resetInternalPanels()
        compare(field.text, "", "resetInternalPanels() doit vider la saisie en cours")
        compare(status.text, "", "resetInternalPanels() doit vider le statut affiché")
        // Retour au repos, puis re-reset : toujours sans lever, sans rien
        // recharger.
        root.showConfig = false
        wait(50)
        view.resetInternalPanels()
        verify(!view.searchPaneLoaded, "un reset au repos ne doit rien recharger")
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

    // UI-03/D1 : statusText hors nominal est rendu; retry accessible hors ligne.
    function test_status_label_visible_offline_retry_available() {
        const root = fakeRoot({
            statusText: "Hors ligne: aucune donnée disponible",
            isLoading: false,
            hasUsablePrayerData: false
        })
        const view = createView(root)
        wait(50)
        const label = findChild(view, "statusLabel")
        verify(label !== null, "statusText must be rendered in the view (UI-03/D1)")
        verify(label.visible, "status label visible hors ligne")
        compare(label.text, "Hors ligne: aucune donnée disponible")
        const retry = findChild(view, "retryButton")
        verify(retry !== null, "retry button must exist")
        verify(retry.visible, "retry visible when !loading && no usable data")
    }

    // Statut nominal (« À jour ») masqué; retry masqué si données OK.
    function test_status_label_hidden_when_up_to_date() {
        const root = fakeRoot({ statusText: "À jour" })
        const view = createView(root)
        wait(50)
        const label = findChild(view, "statusLabel")
        verify(label !== null, "status label exists (UI-03/D1)")
        verify(!label.visible, "status label hidden when nominal (À jour)")
        const retry = findChild(view, "retryButton")
        verify(retry !== null)
        verify(!retry.visible, "retry hidden when usable data present")
    }

    // Statut « Chargement… » nominal : label masqué pendant le chargement.
    function test_status_label_hidden_while_loading() {
        const root = fakeRoot({ statusText: "Chargement…", isLoading: true })
        const view = createView(root)
        wait(50)
        const label = findChild(view, "statusLabel")
        verify(label !== null, "status label exists (UI-03/D1)")
        verify(!label.visible, "status label hidden while loading (nominal)")
        const retry = findChild(view, "retryButton")
        verify(retry !== null)
        verify(!retry.visible, "retry hidden while loading")
    }
}
