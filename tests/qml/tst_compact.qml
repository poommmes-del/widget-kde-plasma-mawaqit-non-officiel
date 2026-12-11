import QtQuick 2.15
import QtQuick.Layouts
import QtTest 1.3
// V-12 : ces tests comparent le corps rendu à la police RÉELLE du runner
// (Kirigami.Theme.defaultFont) au lieu de figer un nombre de pixels.
import org.kde.kirigami as Kirigami

TestCase {
    name: "MawaqitCompact"
    // `visible` se lit EFFECTIF : hors fenêtre, tout rapporte false et
    // l'assertion « la page verticale est masquée » passerait à vide.
    when: windowShown

    Window {
        id: compactWindow
        visible: true
        width: 400
        height: 120
    }

    property var created: []

    function cleanup() {
        for (let i = created.length - 1; i >= 0; --i) {
            if (created[i]) created[i].destroy()
        }
        created = []
    }

    function createView(component, rootNode, width, height) {
        const view = component.createObject(compactWindow.contentItem,
            { rootNode: rootNode, width: width, height: height })
        verify(view !== null)
        created.push(view)
        return view
    }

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

    // T-19 : le helper reste (trois tests l'appellent), mais il s'ancre sur
    // des `objectName` au lieu de `stack.children[0].children[0]`. Ajouter un
    // spacer à la colonne faisait échouer toute la suite : une modification
    // d'UI sans rapport avec le comportement testé.
    //
    // T1 : `createVerticalView` construit la vue puis force l'index 1 du
    // StackLayout. Voir le bloc de commentaire de la page verticale en bas de
    // fichier pour pourquoi le formFactor ne peut pas être piloté ici.
    // V-12 : le conteneur n'est plus une `Column` (le StackLayout lui imposait
    // sa taille, d'où le débordement vers le bas) mais l'Item de page, que le
    // StackLayout dimensionne. Il reste l'ancrage de nom d'objet qui prouve que
    // la page existe, et sa largeur sert de référence de centrage transverse.
    function compactChildren(view) {
        const column = findChild(view, "compactHorizontalPage")
        const prayer = findChild(view, "compactPrayerLabel")
        const countdown = findChild(view, "compactCountdownLabel")
        verify(column !== null, "objectName attendu : compactHorizontalPage")
        verify(prayer !== null, "objectName attendu : compactPrayerLabel")
        verify(countdown !== null, "objectName attendu : compactCountdownLabel")
        return { column: column, prayer: prayer, countdown: countdown }
    }

    // T1 : page verticale réellement RENDUE.
    //
    // Pourquoi forcer l'index et ne pas piloter le formFactor : `Plasmoid`
    // est, dans CompactView.qml, un TYPE lié par l'import
    // org.kde.plasma.plasmoid (son `toString()` vaut
    // "org.kde.plasma.plasmoid/Plasmoid"). Aucun plasmoid n'étant chargé,
    // `Plasmoid.formFactor` vaut `undefined`, et l'écriture est un no-op
    // SILENCIEUX (aucune exception, relecture toujours `undefined`). Les
    // autres pistes d'ombre sont écartées : QML interdit de déclarer une
    // propriété ou un `id` majuscule ("Property names cannot begin with an
    // upper case letter"), et le moteur n'expose pas `globalThis`. Le
    // formFactor n'est donc pas pilotable depuis un test QML.
    //
    // Ce que l'index forcé couvre, et ce qu'il ne couvre PAS : il court-circuite
    // `currentIndex: compactRoot.isVertical ? 1 : 0` (et donc
    // `Accessible.name`, qui branche sur la même property). Ces deux lignes
    // restent couvertes par la LIMITE documentée en fin de fichier. Tout le
    // reste de la page verticale — libellés, repli mosquée, branche surlignage,
    // elide, plafond de largeur, centrage, visibilité — est ici réellement
    // exercé : les bindings sont évalués par le moteur et les labels sont
    // mesurés dans la scène.
    function createVerticalView(rootNode, width, height) {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const view = createView(component, rootNode, width, height)
        const stack = findChild(view, "compactStack")
        verify(stack !== null, "objectName attendu : compactStack")
        // Brise le binding currentIndex : à partir d'ici la page verticale est
        // celle que le StackLayout met en scène, et elle reçoit sa taille.
        stack.currentIndex = 1
        wait(20)
        // V-12 : plus de Column — le basculement se vérifie sur les LABELS, dont
        // la visibilité est liée à `compactStack.currentIndex` (la page en
        // scène). Sans ces deux assertions, la suite passerait aussi sur une
        // page verticale jamais mise en scène.
        const vertical = findChild(view, "compactVerticalPrayerLabel")
        const horizontal = findChild(view, "compactPrayerLabel")
        verify(vertical !== null, "objectName attendu : compactVerticalPrayerLabel")
        verify(horizontal !== null, "objectName attendu : compactPrayerLabel")
        verify(vertical.visible, "la page verticale doit être celle en scène")
        verify(!horizontal.visible, "la page horizontale doit être retirée de la scène")
        return view
    }

    function verticalChildren(view) {
        return {
            status: findChild(view, "compactVerticalPrayerLabel"),
            countdown: findChild(view, "compactVerticalCountdownLabel"),
            column: findChild(view, "compactVerticalPage")
        }
    }

    // V-15 : le bug d'origine, celui du tout premier signalement.
    //
    // `_maxCompactWidth` bornait le TEXTE, jamais la PAGE : `width` valait donc
    // toujours `implicitWidth`, `elide` ne pouvait jamais s'activer (il exige
    // `width < implicitWidth`) et le `clip: true` du StackLayout rognait les
    // deux lignes EN SILENCE. Mesuré sur la taille réelle de l'applet
    // (68 x 27) : « Dhuhr 13:43 » faisait 69,7 px de large dans 68, le compte à
    // rebours 72,7 — 1 à 5 px perdus de chaque côté, `truncated === false`,
    // aucun signal.
    //
    // L'ancien `test_compact_does_not_elide_prayer_on_narrow_grant` figeait ce
    // bug comme comportement ATTENDU (« le texte doit déborder (comportement
    // historique) au lieu d'être élidé ») : c'est pour cela que quatre versions
    // du rendu l'ont manqué. L'invariant n'est pas « jamais élider » — c'est le
    // PANEL qui fixe la largeur — mais « rien ne dépasse la page, et tout ce qui
    // dépasse passe par elide ».
    function test_compact_text_never_outlives_the_granted_width() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        // 68 x 27 : la taille RÉELLE de l'applet relevée sur le panel.
        const grants = [[68, 27], [40, 40], [30, 27]]
        for (let g = 0; g < grants.length; ++g) {
            const w = grants[g][0]
            const h = grants[g][1]
            const rootNode = createFakeRoot("Dhuhr", "13:43", "2h 07m", "Mosquee")
            const view = createView(component, rootNode, w, h)
            const c = compactChildren(view)
            for (let i = 0; i < 2; ++i) {
                const label = i === 0 ? c.prayer : c.countdown
                if (!label.visible)
                    continue
                const left = label.mapToItem(view, 0, 0).x
                verify(label.width <= c.column.width + 0.5,
                    "le label ne doit pas depasser la page a " + w + "px : w=" + label.width)
                verify(left >= -0.5,
                    "rien ne doit sortir a gauche de " + w + "px : x=" + left)
                verify(left + label.width <= w + 0.5,
                    "rien ne doit sortir a droite de " + w + "px : right=" + (left + label.width))
                if (label.implicitWidth > label.width + 0.5)
                    verify(label.truncated,
                        "un texte plus large que sa boite doit etre elide, jamais rogne")
            }
            rootNode.destroy()
            cleanup()
        }
        // Meme exigence sur la page verticale, ou les deux labels portaient la
        // meme largeur plafonnee par `_maxCompactWidth` seulement.
        for (let g = 0; g < grants.length; ++g) {
            const w = grants[g][0]
            const h = grants[g][1]
            const rootNode = createFakeRoot("Dhuhr", "13:43", "2h 07m", "Mosquee")
            const view = createVerticalView(rootNode, w, h)
            const v = verticalChildren(view)
            for (let i = 0; i < 2; ++i) {
                const label = i === 0 ? v.status : v.countdown
                if (!label.visible)
                    continue
                const left = label.mapToItem(view, 0, 0).x
                verify(label.width <= v.column.width + 0.5,
                    "page verticale : label trop large a " + w + "px : w=" + label.width)
                verify(left >= -0.5 && left + label.width <= w + 0.5,
                    "page verticale : debordement a " + w + "px : x=" + left + " w=" + label.width)
                if (label.implicitWidth > label.width + 0.5)
                    verify(label.truncated,
                        "page verticale : un texte plus large que sa boite doit etre elide")
            }
            rootNode.destroy()
            cleanup()
        }
    }

    // V-16 : ce que la vue DEMANDE en largeur au panel.
    //
    // Mesuré au panel réel : la vue demandait 72 px et n'a reçu que 60 — le
    // panel honore la demande, il ne l'ignore pas, mais il ne l'accorde pas
    // si elle est sous-évaluée (le voisin `icontasks` en réclame 1213).
    // Portée à 96, l'octroi est passé à 84, la place reprise au voisin étant
    // rendue au pixel près. D'où la règle : demander la largeur du contenu
    // RÉEL, plus la forme la plus large du compte à rebours.
    function test_compact_width_request_covers_the_widest_countdown() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        // Compte à rebours COURT : la demande ne peut pas se contenter du texte
        // affiché, sinon le passage à « 3h 01m » forcerait le panel à
        // re-laier ses applets au milieu de la journée.
        const rootNode = createFakeRoot("Asr", "16:56", "16m", "Mosquee")
        const view = createView(component, rootNode, 200, 24)
        const widest = view._widthAt(view._fontPx, "dans 3h 01m")
        verify(view.implicitWidth >= widest,
            "la demande doit couvrir la forme la plus large du compte a rebours : "
                + view.implicitWidth + " < " + widest)
        verify(view.implicitWidth <= view._maxCompactWidth,
            "la demande reste plafonnee a _maxCompactWidth")
        rootNode.destroy()
    }

    function test_compact_width_reserves_room_for_maghrib_without_shrinking_font() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Asr", "16:56", "16m", "Mosquee")
        const view = createView(component, rootNode, 300, 24)
        const prayerWidth = view._widthAt(view._fontPx, "Maghrib 00:00")
        verify(view.Layout.minimumWidth >= prayerWidth + Kirigami.Units.gridUnit,
            "la vue doit demander une largeur stable pour Maghrib : demande="
                + view.Layout.minimumWidth + " reference=" + prayerWidth)
        const c = compactChildren(view)
        compare(c.prayer.font.pixelSize, c.countdown.font.pixelSize + 1,
            "la ligne du haut doit gagner un pixel sans réduire le compte à rebours")
        rootNode.destroy()
    }

    function test_compact_width_request_does_not_move_with_the_countdown() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const shortRoot = createFakeRoot("Asr", "16:56", "16m", "Mosquee")
        const shortView = createView(component, shortRoot, 200, 24)
        const longRoot = createFakeRoot("Asr", "16:56", "3h 01m", "Mosquee")
        const longView = createView(component, longRoot, 200, 24)
        compare(longView.implicitWidth, shortView.implicitWidth,
            "la demande ne doit pas bouger quand le compte a rebours change de forme")
        shortRoot.destroy()
        longRoot.destroy()
    }

    function test_compact_both_lines_centered() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        // Largeur large : les deux lignes doivent être centrées horizontalement
        // dans le widget (centre du label == centre de la colonne).
        const view = createView(component, rootNode, 200, 40)
        const c = compactChildren(view)
        const colCenter = c.column.width / 2
        verify(Math.abs(c.prayer.x + c.prayer.width / 2 - colCenter) <= 1,
            "prayer line not centered: x=" + c.prayer.x + " w=" + c.prayer.width + " colW=" + c.column.width)
        verify(Math.abs(c.countdown.x + c.countdown.width / 2 - colCenter) <= 1,
            "countdown line not centered: x=" + c.countdown.x + " w=" + c.countdown.width + " colW=" + c.column.width)
        rootNode.destroy()
    }

    function test_compact_minimum_width_is_capped() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const longName = "Mosquee de la Tres Longue Rue des Exemples Unis"
        const rootNode = createFakeRoot("", "", "", longName)
        const view = createView(component, rootNode, 300, 40)
        // V-3 : le plafond est désormais exprimé en unités de grille
        // (Kirigami.Units.gridUnit * 16) et non en pixels bruts — le littéral
        // 260 codé ici avait donc cassé dès la conversion (gridUnit=18 ici,
        // plafond réel 288). On lit le plafond DEPUIS la vue : c'est le seul
        // moyen que le test suive une évolution légitime de la constante.
        verify(view._maxCompactWidth > 0, "plafond exposé et positif")
        verify(view.Layout.minimumWidth <= view._maxCompactWidth,
            "requested width must be capped to _maxCompactWidth, got "
                + view.Layout.minimumWidth + " > " + view._maxCompactWidth)
        // La preuve que le plafond RÉGLE le rendu et pas seulement la largeur
        // demandée au panel : le texte ne doit plus déborder de l'item.
        const c = compactChildren(view)
        verify(c.column.x + c.column.width <= view.width + 1,
            "la colonne déborde du widget : x=" + c.column.x
                + " w=" + c.column.width + " view=" + view.width)
        verify(c.prayer.x >= -1, "le label prière déborde à gauche : x=" + c.prayer.x)
        verify(c.countdown.x >= -1, "le label compte à rebours déborde à gauche : x=" + c.countdown.x)
        rootNode.destroy()
    }

    // V-3 : avec un nom très long, l'elide doit DEVENIR atteignable
    // (avant, aucun label n'avait de width lié, donc `truncated` pouvait
    // rester false indéfiniment et le texte peignait sur les widgets voisins).
    function test_compact_long_name_is_elided_not_clipped() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        // C'est la LIGNE DE PRIÈRE (compactPrayerLabel) qui porte le nom censé
        // dépasser : le nom de mosquée, lui, vit dans une autre position du
        // panneau et ne prouve rien sur cette ligne. La chaîne est
        // volontairement très longue (bien au-delà des 288 px du plafond) pour
        // que l'elide soit atteignable quelle que soit la police.
        const longPrayer = "Maghrib Aal-Maseeh Al-Kabir Wal-Ula-Bal-Aam Al-Masjid Al-Kabir"
        const rootNode = createFakeRoot(longPrayer, "19:31", "29m", "Mosquee")
        const view = createView(component, rootNode, 300, 40)
        const c = compactChildren(view)
        verify(c.prayer.text.length > 0, "le label prière doit porter le nom de prière")
        verify(c.prayer.truncated === true,
            "un nom trop long doit être élidé (truncated attendu true), text="
                + c.prayer.text + " width=" + c.prayer.width + " implicit=" + c.prayer.implicitWidth)
        // Et surtout : l'elide est borné, pas juste actif.
        verify(c.prayer.width <= view._maxCompactWidth + 1,
            "le label élidé dépasse le plafond : " + c.prayer.width)
        rootNode.destroy()
    }

    // === V-10 : la hauteur ACCORDÉE par le panel govern le rendu ==========
    //
    // Ce qui a été mesuré avant correctif (qmltestrunner, hors panel) :
    //   view.implicitHeight = 0        ← la vue ne demandait AUCUNE hauteur
    //   Layout.minimumHeight = 29      ← hint seulement, lisible par personne
    //   stack.y = -2                   ← `anchors.verticalCenterOffset: -2`
    //   col.implicitHeight = 25 (2 lignes, police 11/10 px)
    // Le panel accorde l'épaisseur qu'il veut (son réglage « taille d'icône »),
    // la StackLayout prend `height: parent.height`, et la Column remplit ses
    // enfants vers le BAS depuis y=0. Toute ligne qui dépassait partait donc
    // sous le bord inférieur, où `clip: true` la coupait net : le texte était
    // rogné en bas, silencieusement.
    //
    // L'invariant que ces tests verrouillent : **TOUT CE QUI EST RENDU TIENT
    // DANS LA HAUTEUR ACCORDÉE** (rien ne sort du rect, ni en haut ni en bas),
    // et le nombre de lignes s'adapte à la place — JAMAIS l'inverse. On ne peut
    // pas choisir à la place du panneau, mais on peut choisir le corps du texte.
    //
    // V-12 complète l'invariant par le second volet, celui du corps : sur un
    // panel à l'épaisseur réelle, le texte doit être au moins aussi grand que
    // la police système, et les deux lignes doivent partager ce corps. C'était
    // le reproche « la police est trop petite » : le modèle de mesure se
    // fondait sur la HAUTEUR DE LIGNE Qt (1.36 × corps pour Noto Sans) au lieu
    // de l'encré réel (~1.08 × corps), ce qui mangeait ~30 % de la place ; le
    // compte à rebours était en prime amputé de 2 px.
    //
    // Les hauteurs sont MESURÉES depuis la vue (`twoLineHeight`) et non figées
    // en dur : la police du test runner n'est pas celle du bureau de
    // l'utilisateur, une constante en pixels rendrait le test faux ailleurs.
    // Besoin des deux lignes Tel qu'il est RENDU, mesuré sur les boîtes
    // elles-mêmes (V-12 : boîte = encré mesuré au corps retenu) et sur
    // l'interligne de la vue. Jamais figé en pixels : la police du test runner
    // n'est pas celle du bureau de l'utilisateur, une constante en pixels
    // rendrait le test faux ailleurs.
    function twoLineHeight(view) {
        return findChild(view, "compactPrayerLabel").height
            + view._lineGapPx
            + findChild(view, "compactCountdownLabel").height
    }

    // Rect vertical effectivement peint, en coordonnées de la VUE — donc
    // APRÈS tous les décalages imposés (StackLayout, page, centrage). Mesurer
    // `label.y` directement ne verrait QUE la position dans la colonne et
    // laisserait passer le `verticalCenterOffset: -2` du StackLayout : c'est
    // précisément ce que ce test doit attraper.
    function paintedBounds(view, firstName, secondName) {
        const first = findChild(view, firstName)
        const second = findChild(view, secondName)
        let top = first.mapToItem(view, 0, 0).y
        let bottom = first.mapToItem(view, 0, first.height).y
        if (second.visible) {
            top = Math.min(top, second.mapToItem(view, 0, 0).y)
            bottom = Math.max(bottom, second.mapToItem(view, 0, second.height).y)
        }
        return { top: top, bottom: bottom }
    }

    function horizontalBounds(view) {
        return paintedBounds(view, "compactPrayerLabel", "compactCountdownLabel")
    }

    function verticalBounds(view) {
        return paintedBounds(view, "compactVerticalPrayerLabel", "compactVerticalCountdownLabel")
    }

    function test_compact_two_lines_fit_inside_the_granted_height() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        // Sonde : on apprend d'abord le besoin réel des deux lignes, à une
        // hauteur qui ne contraint rien.
        const probe = createView(component, rootNode, 200, 200)
        const needed = twoLineHeight(probe)
        verify(needed > 0, "le besoin des deux lignes doit être mesurable : " + needed)
        probe.destroy()
        // Hauteur confortable : les deux lignes rendent ET tiennent.
        const view = createView(component, rootNode, 200, needed + 20)
        const c = compactChildren(view)
        verify(c.countdown.visible, "avec la place, le compte à rebours doit rester visible")
        verify(!c.prayer.truncated, "la ligne prière ne doit pas être élidée dans le jeu")
        const b = horizontalBounds(view)
        verify(b.top >= -0.5,
            "le contenu déborde par le HAUT (décalage -2 hereditaire) : top=" + b.top)
        verify(b.bottom <= view.height + 0.5,
            "le contenu déborde par le BAS, donc le texte est rogné : bottom=" + b.bottom
                + " height=" + view.height)
        rootNode.destroy()
    }

    // V-11 : la place manque → on RÉDUIT le corps, on n'abandonne pas l'info.
    //
    // Symptôme rapporté : « il manque la ligne du bas en compact view ». Le
    // repli V-10 (masquer la 2e ligne dès qu'elle ne tient pas) supprimait donc
    // le compte à rebours sur TOUT panel plus mince que le besoin naturel — le
    // panel par défaut fait 32 px, or la police de bureau demande 35-41 px pour
    // les deux lignes. L'information disparaissait au lieu d'être rognée : on
    // rognait le texte, on perdait la ligne. Il faut RÉTRÉCIR pour tenir.
    function test_compact_shrinks_the_text_instead_of_dropping_the_second_line() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        // Sonde à hauteur libre : besoin naturel + corps NON rétréci.
        const probe = createView(component, rootNode, 200, 200)
        const needed = twoLineHeight(probe)
        const naturalPrayerPx = findChild(probe, "compactPrayerLabel").font.pixelSize
        probe.destroy()
        // Quelques pixels de moins que le besoin naturel : les deux lignes
        // doivent SURVIVRE, en plus petit.
        const view = createView(component, rootNode, 200, needed - 4)
        const c = compactChildren(view)
        verify(c.countdown.visible,
            "le compte a rebours ne doit pas disparaitre : il se retrecit, il ne s'efface pas"
                + " (granted=" + view.height + " needed=" + needed + ")")
        verify(c.prayer.font.pixelSize < naturalPrayerPx,
            "le corps doit avoir ete reduit pour tenir : " + c.prayer.font.pixelSize
                + " >= " + naturalPrayerPx)
        verify(!c.prayer.truncated,
            "la ligne priere ne doit pas etre elidee dans le jeu : text=" + c.prayer.text
                + " width=" + c.prayer.width)
        const b = horizontalBounds(view)
        verify(b.top >= -0.5 && b.bottom <= view.height + 0.5,
            "les deux lignes doivent tenir dans la hauteur accordee : top=" + b.top
                + " bottom=" + b.bottom + " height=" + view.height)
        rootNode.destroy()
    }

    // === V-12 : le CORPS DU TEXTE ne doit jamais régresser =================
    //
    // Symptôme rapporté : « c'est revenu mais la police est trop petite ». Sur
    // le panel réel (32 px), V-11 n'appliquait AUCUN rétrécissement (`_shrink`
    // valait 1) : la taille affichait 12 px puis 11 px, les bornes en dur
    // `defaultFont.pixelSize - 1` / `- 2`. La cause de fond était la mesure
    // (hauteur de ligne Qt = 1.36 × corps au lieu de l'encré réel ≈ 1.08 ×
    // corps), pas le rétrécissement.
    //
    // On vérifie donc le CORPS, pas seulement l'absence de débordement :
    //   1. sur un panel réel, les deux lignes sont au moins aussi grandes que
    //      la police système (mesurée, jamais figée) ;
    //   2. les deux lignes partagent le même corps (le compte à rebours ne doit
    //      plus être amputé de 2 px) ;
    //   3. le plafond 1.3 × police système borne la croissance, pour ne pas
    //      concurrencer l'horloge sur un panel épais.
    function test_compact_body_is_at_least_the_system_font_on_a_real_panel() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        // 32 px = épaisseur réelle du panel par défaut de l'utilisateur.
        const view = createView(component, rootNode, 200, 32)
        const c = compactChildren(view)
        const appPx = Math.round(Kirigami.Theme.defaultFont.pixelSize)
        verify(c.countdown.visible,
            "les deux lignes doivent tenir sur un panel de 32 px : prayerPx="
                + c.prayer.font.pixelSize + " block=" + twoLineHeight(view))
        verify(c.prayer.font.pixelSize >= appPx,
            "le corps ne doit pas descendre sous la police systeme (" + appPx
                + " px) sur un panel de 32 px : " + c.prayer.font.pixelSize)
        // V-17 : les deux lignes n'ont PLUS le même corps — c'est tout l'objet
        // de la demande (« agrandir la 1re ligne, laisser la 2e »). Ce qui
        // reste vrai, c'est que la 2e ligne garde le corps de la politique
        // « remplir le panel » (≥ police système) et que la 1re n'est jamais
        // plus petite qu'elle : c'est elle qui absorbe la place restante.
        verify(c.countdown.font.pixelSize >= appPx,
            "le corps de la ligne du bas ne doit pas descendre sous la police "
                + "systeme (" + appPx + " px) : " + c.countdown.font.pixelSize)
        verify(c.prayer.font.pixelSize >= c.countdown.font.pixelSize,
            "la 1re ligne ne doit jamais etre plus petite que la 2e : priere="
                + c.prayer.font.pixelSize + " compte a rebours="
                + c.countdown.font.pixelSize)
        rootNode.destroy()
    }

    function test_compact_body_stops_at_the_ceiling_on_a_thick_panel() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        // 200 px : la place ne contraint plus rien, seul le plafond compte.
        const view = createView(component, rootNode, 200, 200)
        const c = compactChildren(view)
        const appPx = Math.round(Kirigami.Theme.defaultFont.pixelSize)
        const ceilPx = Math.max(appPx, Math.ceil(appPx * 1.3))
        verify(c.prayer.font.pixelSize <= ceilPx + 1,
            "la ligne du haut peut depasser le plafond commun d'un pixel : "
                + c.prayer.font.pixelSize + " > " + (ceilPx + 1))
        compare(c.countdown.font.pixelSize, ceilPx,
            "le compte a rebours reste borne par le plafond commun")
        compare(c.prayer.font.pixelSize, ceilPx + 1,
            "sur un panel sans contrainte, la ligne du haut gagne un pixel")
        rootNode.destroy()
    }

    // === V-13 : le texte ne COLLE PAS aux bords du panel ====================
    //
    // Symptôme : « tout est bon mais c'est juste un tout petit peu trop gros ».
    // La politique « remplir la hauteur accordée » colle donc le bloc au bord
    // (mesuré : 1 px en haut, 0 en bas sur une hauteur de 32 px) et donne au
    // texte un corps qu'il ne faut pas. Il faut de la RESPIRATION : on réserve
    // une marge, et le corps se cale dessus.
    //
    // La clause anti-régression compte autant que la marge : la marge ne doit
    // PAS être achetée en réduisant le texte trop petit. Au panel réel de 32 px,
    // corps doit rester ≥ la police système.
    function test_compact_keeps_a_breathing_margin_inside_the_granted_height() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        const appPx = Math.round(Kirigami.Theme.defaultFont.pixelSize)
        // 27 px est l'épaisseur RÉELLEMENT accordée à l'applet : le panel fait
        // 32 px, mais Plasma inset le conteneur d'applets (mesuré au marqueur
        // de debug, 27 px peints). C'est le cas qui compte pour l'utilisateur.
        for (let i = 0; i < [24, 27, 28, 32, 40, 48].length; i++) {
            const h = [24, 27, 28, 32, 40, 48][i]
            const view = createView(component, rootNode, 200, h)
            const c = compactChildren(view)
            const b = horizontalBounds(view)
            // V-14 : l'air est une PRÉFÉRENCE, garantie seulement quand le
            // bloc laisse la place. Un texte jusqu'à 1 px plus haut que la
            // chaîne de référence (V-14 : « Maghrib 19:31 » vaut 1 px de plus
            // que « Ag ») consomme cet air — c'est voulu, c'est l'air qui
            // cède et non le corps (le test voisin le vérifie). Ce qui ne
            // doit JAMAIS céder, c'est la place : le bloc reste entier.
            if (view._hBlockHeight + 2 * view._marginPx <= h) {
                verify(b.top >= view._marginPx - 0.5,
                    "le texte doit respirer en haut a h=" + h + " : top=" + b.top
                        + " marge=" + view._marginPx)
                verify(h - b.bottom >= view._marginPx - 0.5,
                    "le texte doit respirer en bas a h=" + h + " : place libre="
                        + (h - b.bottom) + " marge=" + view._marginPx)
            } else {
                verify(b.top >= 0 && b.bottom <= h,
                    "sans marge possible le bloc doit rester entier a h=" + h
                        + " : top=" + b.top + " bottom=" + b.bottom)
            }
            // La marge ne s'achète pas en réduisant le corps du texte. Le corps
            // ne suit plus le texte affiché (V-14) : il est FIXE,valable pour
            // toutes les prières. Le plancher à 27 px (l'épaisseur réelle de
            // l'applet) est donc la police système moins un cran.
            if (h >= 32) {
                verify(c.prayer.font.pixelSize >= appPx,
                    "la marge ne doit pas se payer sur le corps du texte a h=" + h
                        + " : " + c.prayer.font.pixelSize + " < " + appPx)
            } else if (h >= 27) {
                verify(c.prayer.font.pixelSize >= appPx - 1,
                    "a h=" + h + " le corps ne doit pas tomber d'un cran sous la "
                        + "police systeme : " + c.prayer.font.pixelSize
                        + " < " + (appPx - 1))
            }
            view.destroy()
        }
        rootNode.destroy()
    }

    // === V-14 : le corps ne dépend PLUS du nom de la prière =================
    //
    // Mesuré avant correction, au panel réel (27 px accordés à l'applet) : le
    // corps suivait l'encré du texte affiché — 13 px pour « Dhuhr » (aucun
    // jambage) contre 11 px pour « Maghrib » (jambage). Le texte changeait
    // donc de taille dans la journée, et aucune taille unique n'était
    // défendable dans le README.
    //
    // La correction dimensionne sur des chaînes de RÉFÉRENCE qui réservent le
    // pire cas (`_prayerRefInk` / `_countdownRefInk`), le texte réel ne servant
    // plus que de filet anti-rognage.
    function test_compact_body_does_not_depend_on_the_prayer_name() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        // Trois familles d'encre : sans jambage, avec jambage, et nom court.
        const cases = [["Dhuhr", "13:43", "2h 07m"],
            ["Maghrib", "19:31", "29m"],
            ["Asr", "15:10", "3h 22m"]]
        for (let i = 0; i < [27, 28, 32, 40].length; i++) {
            const h = [27, 28, 32, 40][i]
            const countdownBodies = []
            for (let j = 0; j < cases.length; j++) {
                const rootNode = createFakeRoot(cases[j][0], cases[j][1], cases[j][2], "Mosquee")
                const view = createView(component, rootNode, 200, h)
                const c = compactChildren(view)
                countdownBodies.push(c.countdown.font.pixelSize)
                // Le filet anti-rognage reste actif : rien ne sort du rectangle.
                const b = horizontalBounds(view)
                verify(b.top >= -0.5 && b.bottom <= h + 0.5,
                    "rien ne doit sortir a h=" + h + " pour " + cases[j][0]
                        + " : top=" + b.top + " bottom=" + b.bottom)
                // V-17 : quelle que soit la priere, la 1re ligne se range sur ou
                // au-dessus de la 2e — elle gagne de la place, elle n'en perd pas.
                verify(c.prayer.font.pixelSize >= c.countdown.font.pixelSize,
                    "la 1re ligne ne doit jamais descendre sous la 2e a h=" + h
                        + " pour " + cases[j][0] + " : priere="
                        + c.prayer.font.pixelSize + " compte a rebours="
                        + c.countdown.font.pixelSize)
                view.destroy()
                rootNode.destroy()
            }
            // V-17 : c'est la 2e LIGNE qui est stable d'une priere à l'autre.
            // Elle dimensionne le panel et elle est la référence du compte à
            // rebours : si son corps suivait le nom affiché, le panel
            // relierait ses applets au changement de priere. La 1re ligne, elle,
            // est mesuree sur le texte affiché — c'est le prix du grossissement.
            verify(countdownBodies[0] === countdownBodies[1]
                && countdownBodies[1] === countdownBodies[2],
                "le corps de la ligne du bas ne doit pas dependre de la priere a h="
                    + h + " : Dhuhr=" + countdownBodies[0] + " Maghrib="
                    + countdownBodies[1] + " Asr=" + countdownBodies[2])
        }
    }

    // Le texte plus haut que la référence doit ROGNER L'AIR, jamais le corps :
    // c'est le second seuil de `_fontPx` (l'ajustement, sans marge), et c'est
    // aussi ce qui empêche le retour du symptôme « il manque la ligne du bas »
    // — `_roomForTwoLines` ne teste plus la marge.
    //
    // L'égalité se fait sur un SECOND jeu de textes, celui des références
    // (`Ag` / `dans 0h 00m`) : le corps attendu est ainsi celui que la règle
    // produit, pas un nombre écrit en dur — hors xcb la police générique (12 px)
    // ne donne pas le même corps que Noto Sans (13 px).
    function test_compact_keeps_the_body_and_the_second_line_when_the_text_is_taller() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const refRoot = createFakeRoot("Ag", "00:00", "0h 00m", "Mosquee")
        const refView = createView(component, refRoot, 200, 27)
        const expectedBody = compactChildren(refView).countdown.font.pixelSize
        refView.destroy()
        refRoot.destroy()

        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        const view = createView(component, rootNode, 200, 27)
        const c = compactChildren(view)
        verify(c.countdown.visible,
            "la ligne du bas doit rester : elle tient dans les 27 px accordes")
        // V-17 : c'est la 2e ligne qui porte la règle des références (le
        // « pire cas » du jambage est absorbé par l'air, pas par le corps). La
        // 1re ligne est, elle, volontairement mesurée sur son texte affiché :
        // c'est ce qui lui permet de grossir, et c'est pourquoi son corps peut
        // différer de celui du texte de référence.
        verify(c.countdown.font.pixelSize === expectedBody,
            "le corps de la ligne du bas doit rester celui des references, pas "
                + "un cran de moins : " + c.countdown.font.pixelSize
                + " au lieu de " + expectedBody)
        verify(c.prayer.font.pixelSize >= expectedBody,
            "la 1re ligne doit rester au moins aussi grande que la 2e : "
                + c.prayer.font.pixelSize + " < " + expectedBody)
        const b = horizontalBounds(view)
        verify(b.bottom <= 27 + 0.5,
            "le bloc doit rester entier quand l'air est cédé : bottom=" + b.bottom)
        view.destroy()
        rootNode.destroy()
    }

    // Sur les épaisseurs de panel RÉELLES (Plasma va de ~24 a 48 px selon la
    // taille d'icone reglee ; celui de l'utilisateur fait 32), les deux lignes
    // doivent TOUJOURS etre la. Le retrecissement ne s'arrete qu'au plancher de
    // lisibilite, et le plancher lui-meme tient dans un panel normal : sous ce
    // seuil — un panel plus mince qu'une seule ligne, qui n'existe pas — on
    // prefere alors supprimer la 2e ligne (voir le balayage suivant).
    function test_compact_keeps_two_lines_on_real_panel_thicknesses() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        const thicknesses = [24, 28, 32, 40, 48]
        for (let i = 0; i < thicknesses.length; i++) {
            const h = thicknesses[i]
            const view = createView(component, rootNode, 200, h)
            const c = compactChildren(view)
            verify(c.countdown.visible,
                "les deux lignes doivent survivre sur un panel de " + h + " px"
                    + " : prayerPx=" + c.prayer.font.pixelSize)
            verify(c.prayer.font.pixelSize >= 9,
                "le corps ne doit pas descendre sous le plancher de lisibilite a h="
                    + h + " : " + c.prayer.font.pixelSize)
            const b = horizontalBounds(view)
            verify(b.top >= -0.5 && b.bottom <= h + 0.5,
                "rien ne doit deborder du rect a h=" + h + " : top=" + b.top
                    + " bottom=" + b.bottom)
            view.destroy()
        }
        rootNode.destroy()
    }

    // L'invariant le plus general, verifie sur une balayage de hauteurs : chaque
    // ligne rendue est soit ENTIERE dans le rect, soit absente. Aucune ligne
    // « a moitie rognee », quelle que soit l'epaisseur du panel. C'est ce qui
    // avait ete casse (la deuxieme ligne sortait par le bas et `clip` la
    // coupait), et ce qui a ete casse ensuite (la deuxieme ligne disparue).
    function test_compact_never_paints_a_half_line_whatever_the_panel_height() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        const probe = createView(component, rootNode, 200, 200)
        const needed = twoLineHeight(probe)
        probe.destroy()
        const heights = [needed + 8, needed, needed - 4, needed - 8, 28, 24, 20, 18, 16]
        for (let i = 0; i < heights.length; i++) {
            const h = Math.max(heights[i], 16)
            const view = createView(component, rootNode, 200, h)
            const c = compactChildren(view)
            const lines = [c.prayer]
            if (c.countdown.visible) {
                lines.push(c.countdown)
            }
            for (let j = 0; j < lines.length; j++) {
                const label = lines[j]
                const top = label.mapToItem(view, 0, 0).y
                const bottom = label.mapToItem(view, 0, label.height).y
                verify(top >= -0.5 && bottom <= h + 0.5,
                    "ligne rognee a h=" + h + " : " + label.objectName
                        + " top=" + top + " bottom=" + bottom)
                verify(!label.truncated,
                    "texte elide (donc coupe) a h=" + h + " : " + label.objectName
                        + " text=" + label.text + " width=" + label.width)
            }
            view.destroy()
        }
        rootNode.destroy()
    }

    // Le centrage vertical est CALCULÉ, plus un décalage figé : le bloc de
    // texte se tient au milieu de la hauteur accordée, au lieu d'être collé
    // en haut (donc rogné en bas) ou repoussé de -2 px (donc rogné en haut).
    // On mesure le bloc PEINT, pas la Column : celle-ci, enfant de StackLayout,
    // est dimensionnée à la hauteur du widget, donc sa position ne prouve rien.
    function test_compact_content_is_vertically_centered_in_the_granted_height() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        const view = createView(component, rootNode, 200, 120)
        const b = horizontalBounds(view)
        const painted = b.bottom - b.top
        compare(b.top, Math.round((view.height - painted) / 2),
            "le bloc doit être centré verticalement : top=" + b.top
                + " h=" + painted + " viewH=" + view.height)
        // La page verticale suit exactement la même règle.
        const v = createVerticalView(rootNode, 200, 120)
        const vb = verticalBounds(v)
        const verticalPainted = vb.bottom - vb.top
        compare(vb.top, Math.round((v.height - verticalPainted) / 2),
            "le bloc vertical doit être centré verticalement : top=" + vb.top
                + " h=" + verticalPainted + " viewH=" + v.height)
        rootNode.destroy()
    }

    // Page VERTICALE de CompactView — DÉCISION de page vs CONTENU de page.
    //
    // 1. La DÉCISION (`Plasmoid.formFactor` → index du StackLayout) reste
    //    INATTEIGNABLE sous qmltestrunner : `Plasmoid` est un type d'import
    //    dont `formFactor` vaut `undefined` sans applet, et l'écriture est un
    //    no-op silencieux. QML interdit en outre de déclarer une propriété ou
    //    un id majuscule pour l'ombrer. Le test de limite ci-dessous verrouille
    //    donc cet état (formFactor horizontal, index 0, page verticale masquée
    //    mais construite) au lieu de prétendre le couvrir.
    // 2. Le CONTENU de la page verticale, lui, est couvert pour de vrai : les
    //    tests qui suivent forcent l'index du StackLayout et mesurent les
    //    labels dans la scène (createVerticalView).
    function test_vertical_form_factor_page_stays_unreachable_under_qmltestrunner() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        const view = createView(component, rootNode, 200, 40)
        compare(view.isVertical, false,
            "Plasmoid.formFactor reste indéfini sous qmltestrunner : la page "
                + "verticale est INATTEIGNABLE par le formFactor, ce test documente la limite")
        const stack = findChild(view, "compactStack")
        verify(stack !== null, "objectName attendu : compactStack")
        compare(stack.currentIndex, 0, "le plan courant est l'horizontal")
        // V-12 : la page verticale n'est plus une Column mais l'Item que le
        // StackLayout dimensionne. Ce qui doit être masqué hors scène, c'est
        // ce qui PEINT : on l'affirme sur les labels, dont la visibilité est
        // liée à `compactStack.currentIndex`.
        const verticalPage = findChild(view, "compactVerticalPage")
        const verticalStatus = findChild(view, "compactVerticalPrayerLabel")
        const verticalCountdown = findChild(view, "compactVerticalCountdownLabel")
        verify(verticalPage !== null, "objectName attendu : compactVerticalPage")
        verify(verticalStatus !== null, "objectName attendu : compactVerticalPrayerLabel")
        verify(verticalCountdown !== null, "objectName attendu : compactVerticalCountdownLabel")
        verify(!verticalStatus.visible,
            "les libellés de la page verticale sont masqués en formFactor horizontal")
        // La ligne verticale est volontairement PLUS COURTE que l'horizontale :
        // elle n'affiche que le NOM de la prière, l'heure passe en compte à
        // rebours. Ces valeurs servent de référence au contenu testé plus bas.
        compare(verticalStatus.text, "Maghrib")
        compare(verticalCountdown.text, "29m")
        rootNode.destroy()
    }

    // ── CONTENU de la page verticale (index forcé) ──────────────────────────
    // La ligne verticale montre le NOM seul et un compte à rebours NU : c'est
    // la différence avec la ligne horizontale (« nom + heure » et « dans X »).
    // Un mutant qui recopie le binding horizontal sur la page verticale meurt
    // ici ; un mutant qui rajoute l'heure sur la ligne verticale meurt aussi.
    function test_vertical_page_shows_the_prayer_name_and_a_bare_countdown() {
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        const view = createVerticalView(rootNode, 300, 60)
        const v = verticalChildren(view)
        compare(v.status.text, "Maghrib",
            "la ligne verticale n'affiche que le NOM de la prière, pas l'heure")
        compare(v.countdown.text, "29m",
            "la ligne verticale affiche le compte à rebours BRUT, sans préfixe « dans »")
        verify(v.countdown.visible, "le compte à rebours est visible quand il y a une prochaine prière")
        // Le contraste est l'assertion qui tue le mutant « copie la ligne
        // horizontale » : les deux lignes ne doivent jamais coïncider.
        const h = compactChildren(view)
        verify(v.status.text !== h.prayer.text,
            "la ligne verticale ne doit pas dupliquer la ligne horizontale : " + v.status.text)
        verify(v.countdown.text !== h.countdown.text,
            "le compte à rebours vertical ne doit pas porter le préfixe horizontal : " + v.countdown.text)
        // Centrage dans la colonne (le curseur x de la Column, pas un anchor).
        verify(Math.abs(v.status.x + v.status.width / 2 - v.column.width / 2) <= 1,
            "ligne verticale non centrée : x=" + v.status.x + " w=" + v.status.width + " colW=" + v.column.width)
        rootNode.destroy()
    }

    // Une prière EN COURS remplace le nom par « nom + heure » et fait
    // disparaître le compte à rebours (qui n'a plus de sens).
    function test_vertical_page_drops_the_countdown_once_the_prayer_started() {
        const rootNode = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        rootNode.prayerHighlightActive = true
        rootNode.highlightedPrayerName = "Asr"
        rootNode.highlightedPrayerTime = "15:45"
        const view = createVerticalView(rootNode, 300, 60)
        const v = verticalChildren(view)
        compare(v.status.text, "Asr 15:45",
            "prière commencée : la ligne verticale affiche le nom ET l'heure")
        verify(!v.countdown.visible,
            "plus aucune prochaine prière à décompter : la ligne verticale doit disparaître")
        rootNode.destroy()
    }

    // Sans prochaine prière, la ligne verticale retombe sur le nom de la mosquée
    // puis sur la marque. Le mutant « repli supprimé » meurt ici.
    function test_vertical_page_falls_back_to_the_mosque_name_then_to_the_brand() {
        const rootNode = createFakeRoot("", "", "", "Mosquee Al Fath")
        const view = createVerticalView(rootNode, 300, 60)
        const v = verticalChildren(view)
        compare(v.status.text, "Mosquee Al Fath",
            "sans prochaine prière, la ligne verticale affiche le nom de la mosquée")
        verify(!v.countdown.visible, "sans prochaine prière, pas de compte à rebours")
        rootNode.destroy()
        // Et sans nom de mosquée connu : la marque.
        const anonymous = createFakeRoot("", "", "", "")
        const brandView = createVerticalView(anonymous, 300, 60)
        compare(verticalChildren(brandView).status.text, "Mawaqit",
            "sans mosque ET sans prochaine prière, la ligne verticale affiche la marque")
        anonymous.destroy()
    }

    // V-3 sur la page verticale : la largeur des labels est liée ET bornée, donc
    // un nom trop long est ÉLIDÉ en place au lieu de déborder de la colonne.
    // Aucun test ne le couvrait avant (la page n'était jamais rendue).
    function test_vertical_page_elides_a_long_prayer_name_instead_of_overflowing() {
        const longName = "Maghrib Aal-Maseeh Al-Kabir Wal-Ula-Bal-Aam Al-Masjid Al-Kabir"
        const rootNode = createFakeRoot(longName, "19:31", "29m", "Mosquee")
        const view = createVerticalView(rootNode, 300, 60)
        const v = verticalChildren(view)
        verify(v.status.text.length > 0, "le label vertical doit porter le nom de prière")
        verify(v.status.truncated === true,
            "un nom trop long doit être élidé sur la page verticale (truncated attendu true), text="
                + v.status.text + " width=" + v.status.width + " implicit=" + v.status.implicitWidth)
        verify(v.status.width <= view._maxCompactWidth + 1,
            "le label vertical élidé dépasse le plafond : " + v.status.width)
        verify(v.status.x >= -1, "le label vertical déborde à gauche : x=" + v.status.x)
        verify(v.column.x + v.column.width <= view.width + 1,
            "la colonne verticale déborde du widget : x=" + v.column.x
                + " w=" + v.column.width + " view=" + view.width)
        rootNode.destroy()
    }

    // La première ligne garde un pixel de plus pour les six prières ; seul le
    // compte à rebours conserve le corps de référence.
    function test_compact_top_prayer_font_is_one_pixel_larger_for_every_prayer() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const prayers = [
            ["Fajr", "05:12"], ["Shuruq", "06:44"], ["Dhuhr", "13:18"],
            ["Asr", "16:56"], ["Maghrib", "19:31"], ["Isha", "21:02"]
        ]
        for (let i = 0; i < prayers.length; i++) {
            const prayer = prayers[i]
            const rootNode = createFakeRoot(prayer[0], prayer[1], "29m", "Mosquee")
            created.push(rootNode)
            const view = createView(component, rootNode, 300, 40)
            view.width = view.implicitWidth
            wait(20)
            const c = compactChildren(view)
            verify(c.prayer.visible, "la priere doit etre visible : " + prayer[0])
            verify(c.countdown.visible, "le compte a rebours doit etre visible : " + prayer[0])
            compare(c.prayer.text, prayer[0] + " " + prayer[1])
            verify(!c.prayer.truncated, "le nom complet doit tenir : " + prayer[0])
            verify(!c.countdown.truncated, "le compte a rebours doit tenir : " + prayer[0])
            compare(c.prayer.font.pixelSize, c.countdown.font.pixelSize + 1,
                "écart de corps incorrect pour " + prayer[0] + " : priere=" + c.prayer.font.pixelSize
                    + " compte a rebours=" + c.countdown.font.pixelSize)
            const b = horizontalBounds(view)
            verify(b.top >= -0.5 && b.bottom <= view.height + 0.5,
                "le bloc doit rester visible pour " + prayer[0]
                    + " : top=" + b.top + " bottom=" + b.bottom)
            const verticalRoot = createFakeRoot(prayer[0], prayer[1], "29m", "Mosquee")
            created.push(verticalRoot)
            const verticalView = createVerticalView(verticalRoot, 300, 40)
            verticalView.width = verticalView.implicitWidth
            wait(20)
            const v = verticalChildren(verticalView)
            verify(v.status.visible, "la priere verticale doit etre visible : " + prayer[0])
            verify(v.countdown.visible,
                "le compte a rebours vertical doit etre visible : " + prayer[0])
            compare(v.status.text, prayer[0])
            compare(v.status.font.pixelSize, v.countdown.font.pixelSize + 1,
                "écart de corps vertical incorrect pour " + prayer[0])
            const vb = verticalBounds(verticalView)
            verify(vb.top >= -0.5 && vb.bottom <= verticalView.height + 0.5,
                "le bloc vertical doit rester visible pour " + prayer[0]
                    + " : top=" + vb.top + " bottom=" + vb.bottom)
        }

        const panelRoot = createFakeRoot("Maghrib", "19:31", "29m", "Mosquee")
        created.push(panelRoot)
        const panelView = createView(component, panelRoot, 300, 27)
        panelView.width = panelView.implicitWidth
        wait(20)
        const panelLines = compactChildren(panelView)
        verify(panelLines.countdown.visible,
            "les deux lignes doivent rester visibles sur le panel de 27 px")
        compare(panelLines.prayer.font.pixelSize, panelLines.countdown.font.pixelSize + 1,
            "la ligne du haut doit gagner un pixel sur le panel réel")
        const panelBounds = horizontalBounds(panelView)
        verify(panelBounds.top >= -0.5 && panelBounds.bottom <= 27.5,
            "le bloc ne doit pas être rogné sur le panel de 27 px")
    }

    // La 1re ligne ne grandit QU'en prenant sur la 2e — et le prix à payer
    // ne doit JAMAIS être la disparition de la 2e ligne ni son rognage : ce sont
    // les deux symptômes d'origine. Sur 20 px accordés, la 2e ligne se
    // rétrécit à son plancher (9 px) et la 1re prend le reste (12 px) : les
    // deux tiennent encore, c'est bien le partage voulu. Sous le plancher, il
    // n'y a plus rien à partager : la 2e ligne s'efface et la 1re, seule, doit
    // rester entière — jamais à moitié rognée.
    function test_compact_growing_the_first_line_never_costs_the_second_one() {
        const component = Qt.createComponent("../../contents/ui/CompactView.qml")
        compare(component.status, Component.Ready, component.errorString())
        const rootNode = createFakeRoot("Asr", "16:56", "2h 58m", "Mosquee")

        // 20 px : place partagée, les deux lignes sont là.
        const shared = createView(component, rootNode, 200, 20)
        const c = compactChildren(shared)
        verify(c.countdown.visible,
            "la 2e ligne ne doit pas disparaitre parce que la 1re a grossi : "
                + "prayerPx=" + c.prayer.font.pixelSize + " block="
                + twoLineHeight(shared))
        verify(c.prayer.font.pixelSize >= c.countdown.font.pixelSize,
            "la 1re ligne doit rester au moins aussi grande que la 2e : priere="
                + c.prayer.font.pixelSize + " compte a rebours="
                + c.countdown.font.pixelSize)
        const bs = horizontalBounds(shared)
        verify(bs.top >= -0.5 && bs.bottom <= 20 + 0.5,
            "rien ne doit sortir sur un panel de 20 px : top=" + bs.top
                + " bottom=" + bs.bottom)
        shared.destroy()

        // 16 px : la deuxième ligne suit la place réellement mesurée. Selon
        // les métriques de police du système, les deux lignes peuvent encore
        // tenir juste au-dessus du plancher.
        const alone = createView(component, rootNode, 200, 16)
        const a = compactChildren(alone)
        compare(a.countdown.visible, alone._roomForTwoLines,
            "la deuxième ligne suit la place mesurée")
        verify(a.prayer.font.pixelSize <= Math.round(Kirigami.Theme.defaultFont.pixelSize) + 1,
            "sans deuxieme ligne, la 1re ne doit pas non plus partir en grand : "
                + a.prayer.font.pixelSize)
        const ba = horizontalBounds(alone)
        verify(ba.top >= -0.5 && ba.bottom <= 16 + 0.5,
            "la 1re ligne seule doit rester entiere : top=" + ba.top
                + " bottom=" + ba.bottom)
        alone.destroy()
        rootNode.destroy()
    }
}
