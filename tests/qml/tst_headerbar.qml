import QtQuick 2.15
import QtQuick.Window
import QtTest 1.3

// T-6/MAJOR : HeaderBar.qml n'était instancié par AUCUN test, donc le
// correctif I-1 (`enabled: rootNode.refreshReady`) n'avait aucun garde au
// niveau de la vue — la mutation `enabled: true` survivait à toute la suite.
// Le badge des annonces et l'exclusion mutuelle showConfig /
// showAnnouncementsPanel n'étaient pas testés non plus.
//
// Ce fichier ferme ces trois trous au niveau du composant lui-même, et non
// du backend : c'est le SEUL endroit où la mutation survit.
TestCase {
    name: "MawaqitHeaderBar"
    // Une fenêtre visible est nécessaire pour que `visible` et les clics de
    // souris se lisent sur des éléments réels (même raison que tst_fullview).
    when: windowShown

    Window {
        id: headerWindow
        visible: true
        width: 600
        height: 120
    }

    property var created: []

    // `tearDown()` n'existe PAS dans le TestCase QML (seuls init/cleanup/
    // initTestCase/cleanupTestCase sont des hooks) : les objets ne seraient
    // jamais détruits. D'où `cleanup()`.
    function cleanup() {
        for (let i = created.length - 1; i >= 0; --i) {
            if (created[i]) created[i].destroy()
        }
        created = []
    }

    // Faux backend minimal : on ne veut ici que le contrat que HeaderBar
    // consomme réellement (drapeaux d Exclusion, annonces, refreshReady,
    // cooldown de rafraîchissement).
    function fakeRoot() {
        return Qt.createQmlObject('import QtQuick 2.15\nQtObject {\n'
            + 'property bool showConfig: false\n'
            + 'property bool showAnnouncementsPanel: false\n'
            + 'property var announcements: []\n'
            + 'property string mosqueName: "Mosquee Test"\n'
            + 'property bool refreshReady: true\n'
            + 'property bool _cooldown: false\n'
            + 'property int fetchCount: 0\n'
            + 'function isRefreshOnCooldown() { return _cooldown }\n'
            + 'function markRefreshClick() { _cooldown = true }\n'
            + 'function fetchNextPrayer() { fetchCount += 1 }\n'
            + '}', this, "FakeHeaderRoot")
    }

    function createHeader(rootNode) {
        // HeaderBar.qml résout `i18n()` par la chaîne de contextes de son
        // LIEU D'INSTANCIATION. Instancié sous le seul TestCase, `i18n()`
        // lève ReferenceError : les Accessible.name tombent à undefined et le
        // test d'accessibilité passerait à vide. D'où un hôte dont le fichier
        // importe org.kde.plasma.core (même raison que SearchPaneHost.qml).
        const host = Qt.createQmlObject(
            'import QtQuick 2.15\nimport org.kde.plasma.core\n'
            + 'Item { width: 500; height: 60 }',
            this, "HeaderHost")
        verify(host !== null, "hôte à contexte Plasma requis pour i18n()")
        host.parent = headerWindow.contentItem
        const component = Qt.createComponent("../../contents/ui/HeaderBar.qml")
        compare(component.status, Component.Ready, component.errorString())
        const header = component.createObject(host, { rootNode: rootNode })
        verify(header !== null, "HeaderBar doit s'instancier")
        created.push(header)
        created.push(host)
        created.push(rootNode)
        wait(20)
        return header
    }

    function childOf(header, name) {
        const node = findChild(header, name)
        verify(node !== null, "objectName attendu dans HeaderBar : " + name)
        return node
    }

    // I-1 : le bouton de rafraîchissement se grise pendant le cooldown. Le
    // binding doit être la propriété réactive `refreshReady` (le fetcher la
    // réveille à l'expiration), jamais une fonction Date.now() figée.
    function test_refresh_button_enabled_follows_refreshReady() {
        const root = fakeRoot()
        const header = createHeader(root)
        const btn = childOf(header, "refreshButton")
        verify(btn.enabled, "au repos le rafraîchissement est disponible")
        root.refreshReady = false
        wait(20)
        verify(!btn.enabled,
            "refreshReady=false doit griser le bouton (mutation `enabled: true` à tuer)")
        root.refreshReady = true
        wait(20)
        verify(btn.enabled,
            "refreshReady=true doit le réactiver (le fetcher réveille la propriété à l'expiration)")
    }

    // Le guard onClicked reste la deuxième ligne de défense : un clic reçu
    // pendant le cooldown ne doit ni marquer le clic ni lancer un fetch.
    function test_refresh_click_is_refused_while_cooldown_is_active() {
        const root = fakeRoot()
        const header = createHeader(root)
        const btn = childOf(header, "refreshButton")
        root._cooldown = true
        mouseClick(btn)
        wait(20)
        compare(root.fetchCount, 0, "un clic sous cooldown ne doit lancer aucun fetch")
        root._cooldown = false
        mouseClick(btn)
        wait(20)
        compare(root.fetchCount, 1, "un clic hors cooldown doit lancer exactement un fetch")
    }

    // Le badge n'existe que s'il y a des annonces à annoncer.
    function test_notifications_badge_visibility_follows_announcement_count() {
        const root = fakeRoot()
        const header = createHeader(root)
        const slot = childOf(header, "notificationBadgeSlot")
        const count = childOf(header, "notificationBadgeCount")
        verify(!slot.visible, "aucune annonce → pas de pastille de notification")
        root.announcements = [{}]
        wait(20)
        verify(slot.visible, "une annonce → la pastille doit apparaître")
        compare(count.text, "1", "la pastille annonce le nombre d'annonces")
        root.announcements = [{}, {}, {}]
        wait(20)
        compare(count.text, "3", "la pastille suit le nombre d'annonces")
        root.announcements = []
        wait(20)
        verify(!slot.visible, "le retour à zéro doit masquer la pastille")
    }

    // V-7 : les deux drapeaux de main.qml sont indépendants, le header fait
    // l'exclusion mutuelle. Sans elle, la config pouvait s'ouvrir par-dessus
    // la page des annonces et le ternaire de FullView la rouvrait ensuite.
    function test_configure_and_announcements_flags_are_mutually_exclusive() {
        const root = fakeRoot()
        const header = createHeader(root)
        const configure = childOf(header, "configureButton")
        const bell = childOf(header, "notificationButton")
        root.announcements = [{}]
        wait(20)
        compare(root.showConfig, false)
        compare(root.showAnnouncementsPanel, false)
        mouseClick(configure)
        compare(root.showConfig, true, "le clic configure ouvre la config")
        compare(root.showAnnouncementsPanel, false, "…sans toucher aux annonces")
        mouseClick(bell)
        compare(root.showAnnouncementsPanel, true, "le clic cloche ouvre les annonces")
        compare(root.showConfig, false,
            "la cloche doit refermer la config (exclusion mutuelle)")
        mouseClick(bell)
        compare(root.showAnnouncementsPanel, false, "un second clic cloche referme les annonces")
        compare(root.showConfig, false, "refermer les annonces ne doit pas rouvrir la config")
        mouseClick(configure)
        compare(root.showConfig, true, "un second clic configure rouvre la config")
    }

    // Garde d'accessibilité générique demandée par la revue : un bouton
    // icône-seule (text vide) SANS Accessible.name est un bouton muet pour
    // un lecteur d'écran. Le parcours est générique — un nouveau bouton
    // icône-seule ajouté à l'en-tête est pris en compte automatiquement.
    function test_every_icon_only_button_has_an_accessible_name() {
        const root = fakeRoot()
        const header = createHeader(root)
        root.announcements = [{}]
        wait(20)
        const iconOnly = []
        collectIconOnlyButtons(header, iconOnly)
        verify(iconOnly.length >= 3,
            "l'en-tête doit exposer ses trois boutons icône-seule, trouvé " + iconOnly.length)
        for (let i = 0; i < iconOnly.length; ++i) {
            const btn = iconOnly[i]
            const name = btn.Accessible.name
            verify(typeof name === "string" && name.length > 0,
                "bouton icône-seule sans nom accessible (icon=" + btn.icon.name + ")")
        }
    }

    function collectIconOnlyButtons(node, acc) {
        const kids = node.children
        if (!kids) return acc
        for (let i = 0; i < kids.length; ++i) {
            const kid = kids[i]
            // `icon` n'existe que sur les AbstractButton ; un `text` vide
            // characterize le bouton icône-seule (V-6).
            if (kid.icon !== undefined && kid.icon !== null
                && typeof kid.icon.name !== "undefined" && kid.icon.name !== ""
                && kid.text === "") {
                acc.push(kid)
                // On NE descend PAS dans un bouton déjà collecté : un
                // `Button` icône-seule de QtQuick.Controls construit en
                // interne un `IconLabel` qui a lui aussi `icon` ET `text`
                // vide mais AUCUN nom accessible. Sans cette garde, le
                // pictogramme interne d'un bouton nommé serait signalé comme
                // un bouton muet (faux positif constaté sur le bouton géoloc
                // du pane de recherche). C'est le GESTE qui doit porter un
                // nom, pas son pictogramme.
                continue
            }
            collectIconOnlyButtons(kid, acc)
        }
        return acc
    }

    function verifyIconOnlyButtonsAreNamed(iconOnly, floor) {
        verify(iconOnly.length >= floor,
            "le balayage doit trouver au moins " + floor + " bouton(s) icône-seule, trouvé "
                + iconOnly.length)
        for (let i = 0; i < iconOnly.length; ++i) {
            const name = iconOnly[i].Accessible.name
            verify(typeof name === "string" && name.length > 0,
                "bouton icône-seule sans nom accessible (icon=" + iconOnly[i].icon.name
                    + ", objectName=" + iconOnly[i].objectName + ")")
        }
    }

    // Hôte à contexte Plasma : i18n() se résout par la chaîne de contextes du
    // lieu d'instanciation (même raison que createHeader et SearchPaneHost).
    function plasmaHost(width, height) {
        const host = Qt.createQmlObject(
            'import QtQuick 2.15\nimport org.kde.plasma.core\nItem { }',
            this, "PlasmaHost")
        verify(host !== null, "hôte à contexte Plasma requis pour i18n()")
        host.width = width
        host.height = height
        host.parent = headerWindow.contentItem
        return host
    }

    // Faux backend pour FullView : le contrat que la vue ET ses enfants lisent
    // (pages, en-tête, barre de statut, grille de prières, pied de page, panes
    // chargés à la demande). Dupliqué de tst_fullview.qml — un TestCase n'est
    // pas importable, donc le root ne peut pas être partagé tel quel.
    function fullViewRoot() {
        return Qt.createQmlObject('import QtQuick 2.15\nQtObject {\n'
            + 'property bool showConfig: false\n'
            + 'property bool showAnnouncementsPanel: false\n'
            + 'property bool isLoading: false\n'
            + 'property bool enableGeoLocation: true\n'
            + 'property string statusText: ""\n'
            + 'readonly property bool statusNominal: true\n'
            + 'property string mosqueName: "Mosquee Test"\n'
            + 'property var announcements: [{ title: "Annonce", content: "texte", image: "" }]\n'
            + 'property bool refreshReady: true\n'
            + 'property bool expanded: false\n'
            + 'property var prayerLabels: ["Fajr", "Chourouk", "Dhuhr", "Asr", "Maghrib", "Isha"]\n'
            + 'property var dailyPrayerTimes: ["05:30", "07:00", "12:30", "15:45", "19:31", "21:00"]\n'
            + 'property var prayerIcons: ["", "", "", "", "", ""]\n'
            + 'property string nextPrayerName: "Maghrib"\n'
            + 'property string nextPrayerTime: "19:31"\n'
            + 'property string countdownText: "29m"\n'
            + 'property bool prayerHighlightActive: false\n'
            + 'property string highlightedPrayerName: ""\n'
            + 'property string highlightedPrayerTime: ""\n'
            + 'property string dailyPrayerJumua: ""\n'
            + 'property string dailyPrayerJumua2: ""\n'
            + 'property string jumuaLabel: "Jumua"\n'
            + 'property string temperature: ""\n'
            + 'property string weatherIconName: ""\n'
            + 'function isRefreshOnCooldown() { return false }\n'
            + 'function markRefreshClick() { }\n'
            + 'function fetchNextPrayer() { }\n'
            + 'function hasUsablePrayerData() { return true }\n'
            + 'function configuredLocale() { return "fr" }\n'
            + 'function setTargetUrl(u) { }\n'
            + '}', this, "FakeFullRoot")
    }

    function test_header_falls_back_to_brand_name_when_mosque_is_unknown() {
        const root = fakeRoot()
        root.mosqueName = ""
        const header = createHeader(root)
        const label = childOf(header, "mosqueNameLabel")
        compare(label.text, "Mawaqit",
            "sans nom de mosquée connu, l'en-tête affiche la marque")
        root.mosqueName = "Grande Mosquée de Lyon"
        wait(20)
        compare(label.text, "Grande Mosquée de Lyon")
        compare(label.textFormat, Text.PlainText,
            "le nom de mosquée est une donnée distante : PlainText (F-10)")
    }

    // T3 : le même balayage, appliqué à la vue qui COMPOSE tout — FullView.
    // Elle n'a pas de bouton icône-seule propre (le sien, « Réessayer », a un
    // texte), mais elle assemble trois pages, dont deux panneaux chargés À LA
    // DEMANDE : un bouton muet ajouté dans l'une de ces pages n'est vu par
    // aucun test aujourd'hui.
    //
    // Un balayage ET une vérification PAR PAGE, jamais de liste accumulée : à la
    // fermeture, le Loader DÉTRUIT le panneau de recherche, et les objets
    // retenus ne sont plus que des wrappers pendants — les garder ferait échouer
    // le test sur un objet mort (`Accessible` undefined) au lieu d'un bouton
    // muet. Les planchers prouvent que le balayage a réellement traversé la
    // page : 3 (en-tête de la page prière), 8 (+ en-tête et pane de recherche),
    // 7 (+ en-tête et panneau des annonces).
    // Le bouton de fermeture de la visionneuse d'image reste hors de cette
    // arborescence (sa Popup est reparentée dans l'overlay de la fenêtre) : il
    // est couvert par tst_delegates.qml.
    function test_full_view_every_icon_only_button_has_an_accessible_name() {
        const root = fullViewRoot()
        const host = plasmaHost(600, 500)
        const component = Qt.createComponent("../../contents/ui/FullView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const view = component.createObject(host, { rootNode: root, width: 600, height: 500 })
        verify(view !== null, "FullView doit s'instancier")
        // cleanup() détruit en sens inverse : la racine avant les vues qui la
        // lisent, sinon leurs bindings journalisent des TypeError sur un
        // rootNode déjà détruit.
        created.push(root)
        created.push(host)
        created.push(view)
        wait(50)
        verifyIconOnlyButtonsAreNamed(collectIconOnlyButtons(view, []), 3)
        root.showConfig = true
        wait(100)
        verify(view.searchPaneLoaded, "la page recherche doit se charger")
        verifyIconOnlyButtonsAreNamed(collectIconOnlyButtons(view, []), 8)
        root.showConfig = false
        root.showAnnouncementsPanel = true
        wait(100)
        verify(view.notificationsLoaded, "la page annonces doit se charger")
        verifyIconOnlyButtonsAreNamed(collectIconOnlyButtons(view, []), 7)
    }
}
