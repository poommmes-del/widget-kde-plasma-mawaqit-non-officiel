import QtQuick 2.15
import QtQuick.Window 2.15
import QtTest 1.3
import org.kde.kirigami as Kirigami

// Garde F-24 : le contenu des delegates doit survivre au passage en
// `pragma ComponentBehavior: Bound` + `required property index/modelData`.
// Si le scope lié casse l'accès aux données (outer id ou injecté), ces
// tests échouent (labels vides) au lieu de casser silencieusement le widget.
//
// T-19 : la navigation se fait désormais par `objectName` + `findChild`, plus
// par `children[0].children[1]`. Un simple `Item` d'espacement ajouté au
// RowLayout d'un delegate faisait échouer toute la suite — une modification
// d'UI parfaitement anodine. Les ancres sont dans les vues de production
// (objectName), donc stables sous réorganisation du layout.
TestCase {
    name: "MawaqitDelegates"
    when: windowShown

    // Deux contraintes d'environnement, vérifiées par sonde :
    // 1. `visible` se lit EFFECTIF — hors fenêtre, tout rapporte false et
    //    toute assertion de visibilité passerait à vide.
    // 2. `i18n()` se résout par la chaîne de contextes du lieu
    //    d'instanciation : sans parent dont le fichier importe
    //    org.kde.plasma.core, les libellés traduits sortent vides.
    Window {
        id: delegateWindow
        visible: true
        width: 600
        height: 800
    }

    property var created: []
    property var hosts: []

    function cleanup() {
        for (let i = created.length - 1; i >= 0; --i) {
            if (created[i]) created[i].destroy()
        }
        created = []
        for (let j = hosts.length - 1; j >= 0; --j) {
            if (hosts[j]) hosts[j].destroy()
        }
        hosts = []
    }

    // Hôte à contexte Plasma, seul moyen d'obtenir un `i18n()` résolu sans
    // charger un plasmoid complet (même raison que SearchPaneHost.qml).
    function plasmaHost(width, height) {
        const host = Qt.createQmlObject(
            'import QtQuick 2.15\nimport org.kde.plasma.core\nItem { }',
            this, "DelegateHost")
        verify(host !== null, "hôte à contexte Plasma requis pour i18n()")
        host.width = width === undefined ? 300 : width
        host.height = height === undefined ? 500 : height
        host.parent = delegateWindow.contentItem
        hosts.push(host)
        return host
    }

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

    // C2 : faux root FIDÈLE à l'interface de prod — main.qml expose À LA
    // FOIS prayerLabels (tableau pré-calculé, voie préférée de PrayerView)
    // et prayerLabel(). Les autres faux roots n'exposent que la fonction et
    // empruntent le repli, jamais le chemin réel.
    function createPrayerRootFriday() {
        return Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject {\n' +
            'property bool prayerHighlightActive: false\n' +
            'property string highlightedPrayerName: ""\n' +
            'property string highlightedPrayerTime: ""\n' +
            'property string nextPrayerName: "Jumu\'ah"\n' +
            'property string nextPrayerTime: "13:15"\n' +
            'property string countdownText: "1h05"\n' +
            'property string mosqueName: "Mosquee"\n' +
            'property var dailyPrayerTimes: ["05:30", "07:00", "13:15", "15:45", "19:31", "21:00"]\n' +
            'property var prayerLabels: ["Fajr", "Chourouk", "Jumu\'ah", "Asr", "Maghrib", "Isha"]\n' +
            'property var prayerIcons: ["", "", "", "", "", ""]\n' +
            'function prayerLabel(idx) { return prayerLabels[idx] || "" }\n}',
            this, "FakePrayerRootFriday")
    }

    function createView(file, rootNode, extra) {
        const component = Qt.createComponent(file)
        compare(component.status, Component.Ready, component.errorString())
        const props = { rootNode: rootNode }
        if (extra) {
            for (const k in extra)
                props[k] = extra[k]
        }
        const view = component.createObject(plasmaHost(extra && extra.width, extra && extra.height), props)
        verify(view !== null, file + " doit s'instancier")
        created.push(view)
        wait(20)
        return view
    }

    function createNotifRoot() {
        return Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject { property bool expanded: true\n}',
            this, "FakeNotifRoot")
    }

    function childOf(node, name) {
        const found = findChild(node, name)
        verify(found !== null, "objectName attendu : " + name)
        return found
    }

    // T3 : balayage a11y générique — même implémentation que
    // tst_headerbar.qml, y compris la garde sur le faux positif de
    // QtQuick.Controls. Un `Button` icône-seule construit en interne un
    // `IconLabel` qui a lui aussi `icon` ET `text` vide mais AUCUN nom
    // accessible : sans la garde « ne pas descendre dans un bouton déjà
    // collecté », ce pictogramme passerait pour un bouton muet. C'est le GESTE
    // qui doit porter un nom, pas son pictogramme interne.
    function collectIconOnlyButtons(node, acc) {
        const kids = node.children
        if (!kids) return acc
        for (let i = 0; i < kids.length; ++i) {
            const kid = kids[i]
            if (kid.icon !== undefined && kid.icon !== null
                && typeof kid.icon.name !== "undefined" && kid.icon.name !== ""
                && kid.text === "") {
                acc.push(kid)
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

    function prayerListOf(view) {
        return childOf(view, "prayerList")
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
        return {
            name: childOf(delegate, "prayerNameLabel").text,
            time: childOf(delegate, "prayerTimeLabel").text
        }
    }

    function test_prayer_view_delegate_renders_six_slots() {
        const rootNode = createPrayerRoot()
        const view = createView("../../contents/ui/PrayerView.qml", rootNode,
            { width: 300, height: 500 })
        const list = prayerListOf(view)
        compare(list.count, 6)
        const names = ["Fajr", "Chourouk", "Dhuhr", "Asr", "Maghrib", "Isha"]
        const times = ["05:30", "07:00", "12:30", "15:45", "19:31", "21:00"]
        for (let i = 0; i < 6; ++i) {
            const row = delegateRow(list, i)
            compare(row.name, names[i], "slot " + i + " label")
            compare(row.time, times[i], "slot " + i + " time")
        }
    }

    // Le chemin de surlignage du delegate (isNext / isActive) était mort : le
    // faux root ne fournissait pas d'étiquettes cohérentes, donc les deux
    // flags restaient false et le Rectangle de fond gardait opacity 0 — la
    // prochaine prière n'était jamais mise en avant, sans qu'aucun test ne le
    // remarque.
    function test_prayer_delegate_marks_the_next_prayer() {
        const rootNode = createPrayerRoot()
        const view = createView("../../contents/ui/PrayerView.qml", rootNode,
            { width: 300, height: 500 })
        const list = prayerListOf(view)
        const next = delegateAt(list, 4) // Maghrib = nextPrayerName du faux
        verify(next.isNext, "le créneau de la prochaine prière doit porter isNext")
        verify(!next.isActive, "et non isActive : elle n'a pas encore commencé")
        verify(childOf(next, "prayerNameLabel").font.bold,
            "le libellé de la prochaine prière doit être en gras")
        const other = delegateAt(list, 3) // Asr
        verify(!other.isNext, "un créneau qui n'est pas le suivant ne doit pas être surligné")
    }

    // C2 (REGRESSION, intégration) : rootNode fidèle à l'interface de prod —
    // la vue lit prayerLabels (tableau). Le vendredi, la ligne Jumu'ah doit
    // porter le libellé, l'heure du Jumua et le surlignage. Avec l'ancien
    // tableau statique : « Dhuhr » avec l'heure du Jumu'ah et zéro créneau
    // surligné (nextPrayerName « Jumu'ah » ne matchait aucune entrée).
    function test_prayer_delegate_friday_highlights_jumua_row() {
        const rootNode = createPrayerRootFriday()
        const view = createView("../../contents/ui/PrayerView.qml", rootNode,
            { width: 300, height: 500 })
        const list = prayerListOf(view)
        const row = delegateRow(list, 2)
        compare(row.name, "Jumu'ah", "la ligne 2 affiche le libellé Jumu'ah")
        compare(row.time, "13:15", "la ligne 2 porte l'heure du Jumu'ah")
        const jumua = delegateAt(list, 2)
        verify(jumua.isNext, "la ligne Jumu'ah doit porter isNext")
        verify(childOf(jumua, "prayerNameLabel").font.bold, "libellé Jumu'ah en gras")
        verify(!delegateAt(list, 4).isNext, "les autres lignes restent neutres")
    }

    function test_prayer_delegate_marks_the_active_prayer_instead_of_the_next_one() {
        const rootNode = createPrayerRoot()
        const view = createView("../../contents/ui/PrayerView.qml", rootNode,
            { width: 300, height: 500 })
        const list = prayerListOf(view)
        rootNode.prayerHighlightActive = true
        rootNode.highlightedPrayerName = "Asr"
        rootNode.highlightedPrayerTime = "15:45"
        wait(20)
        const active = delegateAt(list, 3)
        verify(active.isActive, "la prière commencée doit porter isActive")
        verify(!active.isNext, "isNext et isActive sont exclusifs (un seul surlignage)")
        verify(!delegateAt(list, 4).isNext,
            "l'ancienne prochaine prière doit perdre son surlignage une fois commencée")
        // Le texte affiché bascule alors sur la prière active (m-35 lit le
        // tableau pré-calculé, pas la fonction).
        compare(childOf(active, "prayerTimeLabel").text, "15:45")
        compare(childOf(view, "prayerHighlightNameLabel").text, "Asr 15:45",
            "la boîte de surlignage doit afficher la prière active")
    }

    // I4 : les deux libellés de la boîte de surlignage étaient en « white »
    // codé en dur — en thème clair (Breeze Light), blanc sur fond clair :
    // l'élément principal du widget (prochaine prière + compte à rebours)
    // devenait quasi invisible. La couleur doit venir du thème, comme les
    // lignes de la liste qui suivent déjà Kirigami.Theme.
    function test_highlight_box_labels_use_theme_text_color() {
        const rootNode = createPrayerRoot()
        const view = createView("../../contents/ui/PrayerView.qml", rootNode,
            { width: 300, height: 500 })
        compare(childOf(view, "prayerHighlightNameLabel").color.toString(),
            Kirigami.Theme.textColor.toString(),
            "le libellé principal suit le thème (UI-01, plus de blanc codé en dur)")
        compare(childOf(view, "prayerHighlightCountdownLabel").color.toString(),
            Kirigami.Theme.textColor.toString(),
            "le compte à rebours suit le thème (UI-01)")
    }

    // NOTE : ne pas suffixer un test par `_data` — QtTest l'interprète
    // comme fonction data-driven et ne l'exécute jamais comme test.
    function test_notifications_delegate_renders_title_and_content() {
        const rootNode = createNotifRoot()
        const items = [{ title: "Titre un", content: "Contenu un", image: "" },
                       { title: "Titre deux", content: "", image: "" }]
        const panel = createView("../../contents/ui/NotificationsPanel.qml", rootNode,
            { model: items, width: 300, height: 500 })
        const list = childOf(panel, "annList")
        compare(list.count, 2)
        const first = delegateAt(list, 0)
        compare(childOf(first, "annTitleLabel").text, "Titre un")
        compare(childOf(first, "annContentLabel").text, "Contenu un")
        const second = delegateAt(list, 1)
        compare(childOf(second, "annTitleLabel").text, "Titre deux")
        compare(childOf(second, "annContentLabel").text, "",
            "un contenu vide doit rester vide, pas devenir undefined")
    }

    // UI-16 : corps long dépliable ; images affichées par défaut
    // (choix utilisateur explicite, remplace le gate D5/UI-19).
    function test_notifications_expand_toggle_and_image_default() {
        const rootNode = createNotifRoot()
        let longText = ""
        for (let i = 0; i < 200; i++)
            longText += "mot "
        const panel = createView("../../contents/ui/NotificationsPanel.qml", rootNode,
            { model: [{ title: "T", content: longText, image: "https://mawaqit.net/x.png" }], width: 300, height: 500 })
        const list = childOf(panel, "annList")
        const delegate = delegateAt(list, 0)
        const content = childOf(delegate, "annContentLabel")
        compare(content.maximumLineCount, 12)
        const expandBtn = childOf(delegate, "annExpandButton")
        verify(expandBtn.visible, "un corps tronqué doit offrir « Lire la suite »")
        mouseClick(expandBtn, expandBtn.width / 2, expandBtn.height / 2)
        wait(50)
        compare(content.maximumLineCount, 0,
            "après clic, le corps est entièrement déplié (UI-16)")
        verify(findChild(delegate, "annShowImageButton") === null,
            "aucun bouton « Afficher l'image » : l'image est affichée par défaut")
        const thumb = childOf(delegate, "annImage")
        compare(thumb.source.toString(), "https://mawaqit.net/x.png",
            "la source distante est posée immédiatement, sans clic")
        panel.openImageViewer(thumb.source.toString())
        wait(50)
        compare(findChild(panel, "expandedImage").source.toString(), "https://mawaqit.net/x.png",
            "la visionneuse s'ouvre sur la même image")
    }

    function test_notifications_separator_hidden_on_last_item() {
        // visible = index < count - 1
        const rootNode = createNotifRoot()
        const items = [{ title: "A", content: "a", image: "" },
                       { title: "B", content: "b", image: "" }]
        const panel = createView("../../contents/ui/NotificationsPanel.qml", rootNode,
            { model: items, width: 300, height: 500 })
        const list = childOf(panel, "annList")
        compare(childOf(delegateAt(list, 0), "annSeparator").visible, true,
            "une annonce qui n'est pas la dernière porte un séparateur")
        compare(childOf(delegateAt(list, 1), "annSeparator").visible, false,
            "la dernière annonce ne doit pas laisser de trait dangling")
    }

    function test_notifications_empty_state_only_when_model_is_empty() {
        const rootNode = createNotifRoot()
        const empty = createView("../../contents/ui/NotificationsPanel.qml", rootNode,
            { model: [], width: 300, height: 500 })
        verify(childOf(empty, "annEmptyLabel").visible,
            "sans annonce, le panneau doit l'annoncer")
        const filled = createView("../../contents/ui/NotificationsPanel.qml", createNotifRoot(),
            { model: [{ title: "A", content: "a", image: "" }], width: 300, height: 500 })
        verify(!childOf(filled, "annEmptyLabel").visible,
            "avec une annonce, le message « aucune notification » doit disparaître")
    }

    function test_notification_image_viewer_uses_full_widget_area() {
        const rootNode = createNotifRoot()
        const panel = createView("../../contents/ui/NotificationsPanel.qml", rootNode,
            { model: [], width: 300, height: 500 })
        panel.openImageViewer("https://mawaqit.net/image.png")
        wait(50)
        const popup = findChild(panel, "imageViewer")
        const image = findChild(panel, "expandedImage")
        verify(popup !== null)
        verify(image !== null)
        compare(popup.padding, 0)
        compare(image.anchors.margins, 0)
        compare(image.fillMode, Image.PreserveAspectFit)
        // V-2 : le diff non commité avait SUPPRIMÉ `sourceSize` de
        // expandedImage et étendu la popup à tout l'overlay — un `Image`
        // asymptotique sans sourceSize décode à la résolution NATIVE, donc
        // 6000×4000 = 96 Mo d'ARGB32 dans plasmashell. Ce test affirmait
        // `sourceSize === 0` : il encrait la régression. On vérifie
        // désormais que le décodage est borné ET qu'il l'est à 2× au plus
        // (détail retina, mémoire bornée).
        verify(image.sourceSize.width > 0,
            "le décodage de l'image agrandie doit être borné (sourceSize.width > 0), got "
                + image.sourceSize.width)
        verify(image.sourceSize.width <= popup.width * 2,
            "sourceSize.width doit rester <= 2x la largeur visible : "
                + image.sourceSize.width + " > " + (popup.width * 2))
        verify(image.sourceSize.height > 0,
            "le décodage de l'image agrandie doit être borné (sourceSize.height > 0), got "
                + image.sourceSize.height)
        verify(image.sourceSize.height <= popup.height * 2,
            "sourceSize.height doit rester <= 2x la hauteur visible : "
                + image.sourceSize.height + " > " + (popup.height * 2))
        // La popup ne doit plus occuper tout l'overlay : elle est plafonnée
        // pour ne pas noyer le panneau voisin.
        verify(popup.height <= delegateWindow.height,
            "la popup ne doit pas dépasser la fenêtre")
    }

    // T3 : le panneau des annonces expose DEUX boutons icône-seule (fermer le
    // panneau, fermer la visionneuse d'image) ; aucun n'était dans le champ du
    // balayage a11y, qui ne portait que sur l'en-tête.
    //
    // Le second n'est PAS dans `children` du panneau : sa Popup déclare
    // `parent: Overlay.overlay`, elle est donc visuellement reparentée dans
    // l'overlay de la fenêtre et sort de l'arbre visuel du panneau. `findChild`
    // la retrouve (parent QObject inchangé) et c'est son `contentItem` qui
    // porte le bouton.
    function test_notifications_panel_every_icon_only_button_has_an_accessible_name() {
        const rootNode = createNotifRoot()
        const panel = createView("../../contents/ui/NotificationsPanel.qml", rootNode,
            { model: [{ title: "Titre", content: "Contenu", image: "" }], width: 300, height: 500 })
        const iconOnly = []
        collectIconOnlyButtons(panel, iconOnly)
        const viewer = childOf(panel, "imageViewer")
        verify(viewer.contentItem !== null && viewer.contentItem !== undefined,
            "la popup de la visionneuse doit exposer un contentItem")
        collectIconOnlyButtons(viewer.contentItem, iconOnly)
        verifyIconOnlyButtonsAreNamed(iconOnly, 2)
    }
}
