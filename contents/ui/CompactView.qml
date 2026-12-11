import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid

Item {
    id: compactRoot
    required property var rootNode

    readonly property bool isVertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical

    // Toggling the panel is only reachable via the MouseArea below; expose
    // the same action + label to assistive tech on the Item itself.
    Accessible.role: Accessible.Button
    Accessible.name: compactRoot.isVertical
        ? verticalPrayerLabel.text + (verticalCountdownLabel.visible ? ", " + verticalCountdownLabel.text : "")
        : prayerLabel.text + (countdownLabel.visible ? ", " + countdownLabel.text : "")
    Accessible.focusable: true
    Accessible.onPressAction: {
        compactRoot.rootNode.expanded = !compactRoot.rootNode.expanded
    }
    // m-30 : `Accessible.focusable` seul n'atteint l'action qu'en lecture
    // d'écran. Au clavier : focus par Tab + validation Espace/Entrée.
    activeFocusOnTab: true
    Keys.onReturnPressed: compactRoot.rootNode.expanded = !compactRoot.rootNode.expanded
    Keys.onSpacePressed: compactRoot.rootNode.expanded = !compactRoot.rootNode.expanded

    // Borne de la largeur demandée, exprimée en unité de grille (et non en
    // pixels bruts) : elle suit le DPI, le facteur d'échelle Plasma et le
    // facteur d'agrandissement de texte système. Le texte lui-même est borné
    // par la largeur liée des labels ci-dessous (elide atteignable) et le
    // débordement éventuel est ROGNÉ par clip sur le StackLayout — il ne peut
    // plus peindre par-dessus les widgets voisins du panel.
    readonly property int _maxCompactWidth: Kirigami.Units.gridUnit * 16

    // V-10 : ce que la vue DEMANDE, et ce qu'on lui ACCORDE.
    //
    // Mesuré avant correctif : `implicitHeight` valait 0 et les `Layout.*`
    // ci-dessous n'étaient qu'un hint. Le panel, lui, accorde l'épaisseur de
    // SON réglage (taille d'icône), et la vue ne pouvait ni l'influencer ni
    // s'y adapter : sur un panel mince, la 2e ligne sortait sous le rect, où
    // `clip: true` la coupait — le texte était rogné en bas.
    //
    // Deux canaux, deux lecteurs distincts (doc KDE, "Widget properties") :
    //   - `implicitWidth/Height` : taille implicite de l'item. C'est ce que
    //     lisent les lecteurs de taille implicite, dont le widget posé sur le
    //     bureau (le panel, lui, ignore `Layout.preferred*` et prend SON
    //     épaisseur) ;
    //   - `Layout.preferred*` : la demande adressée au panel.
    // Les deux pointent sur la MÊME mesure, calculée une seule fois ici.
    //
    // V-12 : la mesure est désormais l'ENCRE réellement peinte (voir
    // `_bandPrayer` plus bas), pas la hauteur de ligne Qt — d'où la valeur
    // bien plus faible qu'avant.
    readonly property int _contentWidth: Math.min(Math.max(
        prayerLabel.implicitWidth,
        countdownLabel.implicitWidth,
        verticalPrayerLabel.implicitWidth,
        verticalCountdownLabel.implicitWidth), compactRoot._maxCompactWidth)
    // V-16 : ce qu'on DEMANDE en largeur au panel.
    //
    // Symptôme : au panel réel, la vue demandait 72 px et n'a reçu que 60 —
    // le panel honore la demande, il ne l'ignore pas, mais il ne l'accorde pas
    // non plus si elle est sous-évaluée (le voisin `icontasks` en réclame
    // 1213). Mesuré : `implicitWidth` 72 -> octroi 60, `implicitWidth` 96 ->
    // octroi 84, la place prise sur le voisin étant rendue au pixel près.
    //
    // Trois mesures, et c'est tout :
    //   - le texte RÉELLEMENT affiché, via l'`implicitWidth` des labels
    //     (mesure exacte, celle que le panel finit par lire) ;
    //   - la forme la PLUS LARGE du compte à rebours, `"dans 0h 00m"`, la
    //     même chaîne de référence que pour la hauteur. Sans elle la demande
    //     suivrait le compte à rebours minute par minute (« dans 16m » 61 px
    //     puis « dans 2h 07m » 61 px au corps 10, mais 73 au corps 12) et le
    //     panel se re-laierait toutes les minutes, en décalant les applets
    //     voisins ;
    //   - la référence prière « Maghrib 00:00 », avec une unité de grille
    //     supplémentaire pour que le panel puisse accorder assez de largeur
    //     quand une prière plus courte comme Asr est affichée.
    // Un nom de prière localisé plus long que celui d'aujourd'hui peut dépasser
    // cette demande : le panel refuse alors de l'élargir, et l'élision prend
    // le relais (V-15) — jamais un rognage.
    // Marge de largeur : 4 px pour absorber l'écart d'arrondi entre
    // l'`advanceWidth` de la référence et l'`implicitWidth` que le panel
    // calcule sur le label réel, et les 2..3 px d'un nom de prière traduit
    // plus long. Assez pour que la ligne respire, trop peu pour se voler de la
    // place au voisin `icontasks`.
    readonly property int _widthSlackPx: 4
    readonly property real _countdownRefWidth: compactRoot._widthAt(
        compactRoot._fontPx, compactRoot._countdownRefInk)
    // Réserve la largeur du nom standard le plus long avec heure complète,
    // même quand la prière affichée (Asr, par exemple) est plus courte. La
    // vue demande ainsi assez de place pour Maghrib sans réduire la police.
    readonly property real _prayerRefWidth: compactRoot._widthAt(
        compactRoot._prayerFontPx, "Maghrib 00:00")
    readonly property int _requestedWidth: Math.min(
        Math.max(compactRoot._contentWidth, compactRoot._countdownRefWidth,
            compactRoot._prayerRefWidth + Kirigami.Units.gridUnit)
            + compactRoot._widthSlackPx,
        compactRoot._maxCompactWidth)
    readonly property int _contentHeight: Math.ceil(Math.max(
        compactRoot._bandPrayer + compactRoot._lineGapPx + compactRoot._bandCountdown,
        compactRoot._vBandStatus + compactRoot._lineGapPx + compactRoot._vBandCountdown))

    implicitWidth: _requestedWidth
    implicitHeight: _contentHeight
    Layout.minimumWidth: implicitWidth
    Layout.preferredWidth: implicitWidth
    Layout.minimumHeight: implicitHeight
    Layout.preferredHeight: implicitHeight

    // V-12 : LE CORPS DU TEXTE, ajusté à la place RÉELLEMENT accordée.
    //
    // Symptôme rapporté : « la police est trop petite ». Le modèle V-11 ne
    // rétrécissait pourtant rien sur un panel de 32 px (`_shrink` valait 1) : la
    // taille affichée, 12 px puis 11 px, venait des bornes en dur
    // `defaultFont.pixelSize - 1` / `- 2`. La cause de fond était la MESURE :
    // V-11 estimait la place nécessaire avec la HAUTEUR DE LIGNE de Qt
    // (ascent + descent + interlignage, 1.36 × le corps pour Noto Sans), alors
    // que l'encRE peinte (cap-height + jambage) ne vaut qu'environ 1.08 × le
    // corps. Le modèle mangeait donc ~30 % de la hauteur disponible : à
    // 32 px, il ne restait que 12/11 px au lieu de 16/16 px.
    //
    // Le panel accorde SON épaisseur et l'applet ne contrôle qu'une seule
    // chose : le corps du texte. On REMPLIT donc la hauteur accordée jusqu'au
    // plafond ci-dessous, et on ne renonce à la 2e ligne qu'au plancher de
    // lisibilité.
    //
    // Mesure : une `FontMetrics` par corps candidat (voir `_inkProbes`). On ne
    // peut pas écrire une propriété DANS un binding, et une pente approchée
    // (encré mesuré à 100 px puis mis à l'échelle) sous-estime d'environ 1 px
    // par ligne à cause du hinting — assez pour faire disparaître la 2e ligne
    // pour rien. Une sonde par corps rend la mesure EXACTE, au pixel près.
    readonly property int _appFontPx: Math.max(8, Math.round(Kirigami.Theme.defaultFont.pixelSize))
    // Plafond : 1.3 × la police système. Au-delà, le texte d'un widget de panel
    // concurrence l'horloge et les applets voisins ; en deçà, il se perd dans
    // l'épaisseur. Borne basse à `_appFontPx` : un plafond SOUS la police
    // système serait une régression, quel que soit le panel.
    // UI-05 : les sondes couvrent une plage FIXE (8..64 px), pas la plage
    // figée au build. Agrandir la fonte système au runtime relevait `_ceilPx`
    // au-dessus des sondes construites : `_inkAt`/`_widthAt` retombaient à 0
    // et le dimensionnement compact s'effondrait. Le plafond est donc borné à
    // la plage sondée, et hors plage les sondes sont clampées (voir `_probeFor`).
    readonly property int _probeMinPx: 8
    readonly property int _probeMaxPx: 64
    readonly property int _ceilPx: Math.min(compactRoot._probeMaxPx,
        Math.max(compactRoot._appFontPx, Math.ceil(compactRoot._appFontPx * 1.3)))
    // Plancher de lisibilité : sous ce corps, mieux vaut masquer la 2e ligne
    // qu'afficher un texte illisible.
    readonly property int _floorPx: 9
    // Hauteur accordée recopiée via Timer (debounce 50 ms) : un binding
    // direct sur `height` boucle en runtime — le panel accorde la hauteur
    // depuis l'implicitHeight, qui dépend des labels dimensionnés par
    // `_fontPx`, lui-même dérivé de `height`. La copie synchrone dans
    // onHeightChanged boucle aussi (réécriture réentrante pendant
    // l'évaluation du binding, vue au journal plasmashell) : le passage
    // par propriété simple + Timer asynchrone casse la réentrance
    // (invisible sous qmltestrunner, hauteur fixée par le test).
    property real _grantedHeight: 0
    // Interligne entre les deux lignes, en pixels pleins : les boîtes sont
    // ajustées à l'encré, la place restante est donc réellement visible.
    readonly property int _lineGapPx: 2
    // V-13 : respiration, en haut ET en bas. Remplir la hauteur accordée
    // jusqu'au dernier pixel colle le texte aux bords du panel (mesuré : 1 px
    // en haut, 0 en bas sur 32 px) et donne un corps trop gros — reproche
    // « c'est un tout petit peu trop gros ». Un pixel de marge de chaque côté
    // suffit : le bloc se recentre et le corps descend d'un cran, sans que le
    // texte devienne illisible.
    readonly property int _marginPx: 1

    // Sonde par corps candidat, sur toute la plage fixe 8..64 : la première
    // ligne peut dépasser `_ceilPx` d'un pixel. Construites UNE fois : écrire
    // `font.pixelSize` dans un binding reboucle (le binding lit la sonde qu'il
    // écrit), et la muter à chaque réévaluation serait un effet de bord dans
    // une expression pure. La FAMILLE, elle, est bindée dans chaque sonde sur
    // `Kirigami.Theme.defaultFont.family` (UI-05) : changer de fonte système
    // au runtime met les mesures à jour sans reconstruction.
    property var _inkProbes: null

    function _buildInkProbes() {
        const probes = []
        for (let px = compactRoot._probeMinPx; px <= compactRoot._probeMaxPx; ++px) {
            const probe = Qt.createQmlObject(
                "import QtQuick\nimport org.kde.kirigami as Kirigami\n"
                + "FontMetrics { font.pixelSize: " + px
                + "; font.family: Kirigami.Theme.defaultFont.family }",
                compactRoot, "compactInkProbe" + px)
            // Le linter type `Qt.createQmlObject` en QObject ; l'objet créé est
            // pourtant bien une FontMetrics. La directive doit être seule sur
            // sa ligne : tout texte après la liste de catégories est lu comme
            // une catégorie supplémentaire (et provoke un avertissement).
            // qmllint disable missing-property
            probes.push(probe)
        }
        compactRoot._inkProbes = probes
    }

    // Sonde du corps `px` ; hors plage sondée, la sonde bornante la plus
    // proche (fail-safe UI-05 : jamais le 0 qui effondrait la mesure).
    function _probeFor(px) {
        if (!compactRoot._inkProbes)
            return null
        const probes = compactRoot._inkProbes
        const idx = px - compactRoot._probeMinPx
        if (idx >= 0 && idx < probes.length && probes[idx].font.pixelSize === px)
            return probes[idx]
        let best = null
        let bestDiff = 1e9
        for (let i = 0; i < probes.length; ++i) {
            // qmllint disable missing-property
            const diff = Math.abs(probes[i].font.pixelSize - px)
            if (diff < bestDiff) {
                bestDiff = diff
                best = probes[i]
            }
        }
        return best
    }

    // Largeur d'un texte au corps EXACT `px`. `advanceWidth` et non
    // `boundingRect` : c'est la seule des deux qui reproduise l'
    // `implicitWidth` d'un `Label` au pixel près (mesuré : 58.078125 des deux
    // côtés pour « Dhuhr 13:43 », 60.5625 pour « dans 2h 07m »), alors que
    // `boundingRect` se trompe d'un pixel DANS LES DEUX SENS selon la chaîne
    // (67 contre 67.97 pour « Maghrib 19:31 ») — or c'est l'`implicitWidth`
    // que le panel lit.
    function _widthAt(px, text) {
        const probe = compactRoot._probeFor(px)
        return probe ? probe.advanceWidth(text) : 0
    }

    // Encré d'un texte au corps EXACT `px`, mesuré par la sonde de ce corps.
    function _inkAt(px, text) {
        const probe = compactRoot._probeFor(px)
        return probe ? probe.tightBoundingRect(text).height : 0
    }

    // Chaînes mesurées. Repli « pire cas » quand le texte est vide : un nom
    // de prière porte un jambage ("Ag"), un compte à rebours non ("0m") — sans
    // ce repli une chaîne vide mesurerait 0 px et la ligne disparaîtrait.
    readonly property string _prayerInkText: prayerLabel.text !== "" ? prayerLabel.text : "Ag"
    readonly property string _countdownInkText: countdownLabel.text !== "" ? countdownLabel.text : "0m"
    readonly property string _vStatusInkText: verticalPrayerLabel.text !== "" ? verticalPrayerLabel.text : "Ag"
    readonly property string _vCountdownInkText: verticalCountdownLabel.text !== "" ? verticalCountdownLabel.text : "0m"

    // V-14 : chaînes de RÉFÉRENCE, qui réservent le pire cas.
    //
    // Dimensionner sur le texte AFFICHÉ rendait le corps dépendant de la
    // prière en cours : mesuré au panel réel de 27 px accordés, 13 px pour
    // « Dhuhr » (aucun jambage) et 11 px pour « Maghrib » (jambage) — le texte
    // changeait de taille dans la journée, et aucune taille unique n'était
    // défendable. On mesure donc TOUJOURS les mêmes deux chaînes, choisies
    // pour l'encré maximal de leur famille :
    //   - un nom de prière : « Ag » = hampe + jambage, l'encré le plus haut
    //     qu'un nom puisse atteindre (« Maghrib », « Al-Fajr »…) ;
    //   - un compte à rebours : le backend n'émet que « 2h 07m » ou « 29m »
    //     (MawaqitBackend, `%1h %2m` / `%1m`) — donc chiffres + hampe, jamais
    //     de jambage. La référence reprend le format RÉEL de la ligne, « dans
    //     0h 00m » : mesurée, sa hampe de « d » fait 1 px de plus qu'un « 0h »
    //     nu, et c'est ce 1 px qui ferait sinon retomber le corps à 11 px sur
    //     les prières à jambage. Elle couvre aussi la page verticale, dont la
    //     ligne est ce même texte sans le préfixe « dans ».
    readonly property string _prayerRefInk: "Ag"
    readonly property string _countdownRefInk: "dans 0h 00m"

    // Corps retenu : le PLUS GRAND qui fait tenir les deux lignes de la page
    // en scène. On dimensionne toujours pour DEUX lignes, même quand la 2e est
    // masquée (surlignage) : la taille ne bouge alors pas au moment où la
    // prière passe en surbrillance, et le texte ne « saute » pas à l'écran.
    // Les DEUX pages sont testées : la plus exigeante des deux fait la loi,
    // sinon un panel à l'épaisseur donnée rognerait l'autre page.
    //
    // Deux critères, et deux seuils DIFFÉRENTS — c'est tout le V-14 :
    //   1. les chaînes de RÉFÉRENCE doivent tenir DANS LE BUDGET COMPLET,
    //      marge comprise : c'est ce qui fixe un corps stable, indépendant du
    //      texte affiché ;
    //   2. le texte RÉELLEMENT affiché n'a qu'à tenir dans la hauteur
    //      ACCORDÉE, marge comprise ou non : c'est un filet anti-rognage, pas
    //      une seconde règle de corps. Un texte 1 px plus haut que la référence
    //      (mesuré : « Maghrib 19:31 » vaut 1 px de plus que « Ag » au corps
    //      12, à cause du rendu des glyphes) doit rogner l'AIR, pas le corps.
    //
    // `height <= 0` = hauteur pas encore accordée (avant que le panel ne
    // dimensionne l'item) : aucune contrainte, on garde le plafond.
    readonly property int _fontPx: {
        if (!compactRoot._inkProbes)
            return compactRoot._ceilPx
        const full = compactRoot._grantedHeight > 0
            ? compactRoot._grantedHeight - compactRoot._lineGapPx - 2 * compactRoot._marginPx
            : 1e6
        const fitting = compactRoot._grantedHeight > 0
            ? compactRoot._grantedHeight - compactRoot._lineGapPx
            : 1e6
        for (let px = compactRoot._ceilPx; px >= compactRoot._floorPx; --px) {
            const reserved = compactRoot._inkAt(px, compactRoot._prayerRefInk)
                + compactRoot._inkAt(px, compactRoot._countdownRefInk)
            if (reserved > full)
                continue
            const actual = Math.max(
                compactRoot._inkAt(px, compactRoot._prayerInkText)
                    + compactRoot._inkAt(px, compactRoot._countdownInkText),
                compactRoot._inkAt(px, compactRoot._vStatusInkText)
                    + compactRoot._inkAt(px, compactRoot._vCountdownInkText))
            if (actual <= fitting)
                return px
        }
        return compactRoot._floorPx
    }

    // La ligne de prière gagne un pixel au-dessus du corps commun. Elle ne le
    // prend que dans la marge disponible : la ligne du compte à rebours garde
    // sa taille et le bloc complet reste dans la hauteur accordée.
    readonly property int _prayerFontPx: {
        const candidate = Math.min(compactRoot._ceilPx + 1, compactRoot._fontPx + 1)
        if (candidate <= compactRoot._fontPx)
            return compactRoot._fontPx
        if (compactRoot._grantedHeight > 0) {
            const prayerBand = Math.max(
                compactRoot._inkAt(candidate, compactRoot._prayerInkText),
                compactRoot._inkAt(candidate, compactRoot._vStatusInkText))
            const countdownBand = Math.max(
                compactRoot._inkAt(compactRoot._fontPx, compactRoot._countdownInkText),
                compactRoot._inkAt(compactRoot._fontPx, compactRoot._vCountdownInkText))
            if (prayerBand + compactRoot._lineGapPx + countdownBand > compactRoot._grantedHeight)
                return compactRoot._fontPx
        }
        return candidate
    }

    // Hauteurs des boîtes : l'encré mesuré au corps retenu, ligne par ligne. C'est la valeur
    // qui pilote la position des lignes ET la vérification finale — une seule
    // mesure pour les deux, sinon le centrage et le contrôle de débordement
    // raisonneraient sur deux chiffres différents.
    readonly property real _bandPrayer: compactRoot._inkAt(compactRoot._prayerFontPx, compactRoot._prayerInkText)
    readonly property real _bandCountdown: compactRoot._inkAt(compactRoot._fontPx, compactRoot._countdownInkText)
    readonly property real _vBandStatus: compactRoot._inkAt(compactRoot._prayerFontPx, compactRoot._vStatusInkText)
    readonly property real _vBandCountdown: compactRoot._inkAt(compactRoot._fontPx, compactRoot._vCountdownInkText)

    // La 2e ligne n'est visible que si elle tient RÉELLEMENT — mesurée sur
    // l'encré du texte affiché, pas sur une estimation. La MARGE n'entre pas
    // dans ce test (V-14) : rognée, elle se récupère en recentrant le bloc ;
    // exiger la marge ici ferait disparaître la ligne du bas pour un texte 1 px
    // plus haut que la référence — exactement le reproche « il manque la ligne
    // du bas en compact view ». Elle n'est donc perdue que si le BLOC, interligne
    // compris, dépasse vraiment la hauteur accordée.
    readonly property bool _roomForTwoLines: compactRoot._grantedHeight <= 0
        || Math.max(compactRoot._bandPrayer + compactRoot._bandCountdown,
                    compactRoot._vBandStatus + compactRoot._vBandCountdown)
            + compactRoot._lineGapPx <= compactRoot._grantedHeight

    // Conditions de visibilité de la 2e ligne, SANS l'index de page : la
    // géométrie du bloc ne doit pas dépendre de la page en scène, sinon le
    // centrage bougerait d'un cran à chaque basculement. Les labels y ajoutent
    // eux-mêmes `compactStack.currentIndex`.
    readonly property bool _countdownShown: compactRoot._roomForTwoLines
        && !!compactRoot.rootNode.nextPrayerName
        && !compactRoot.rootNode.prayerHighlightActive

    // Bloc rendu, centré DANS la hauteur accordée : plus de Column sous
    // StackLayout (il imposait sa taille aux enfants, d'où le débordement vers
    // le bas), plus de `anchors.verticalCenterOffset: -2` (2 px rasés en haut).
    readonly property real _hBlockHeight: compactRoot._bandPrayer
        + (compactRoot._countdownShown ? compactRoot._lineGapPx + compactRoot._bandCountdown : 0)
    readonly property real _vBlockHeight: compactRoot._vBandStatus
        + (compactRoot._countdownShown ? compactRoot._lineGapPx + compactRoot._vBandCountdown : 0)
    // Position du bloc : centré, la marge étant une PRÉFÉRENCE et pas un
    // plancher. `Math.min(..., height - block)` est la garde qui compte : sans
    // elle, un bloc aussi haut que la hauteur_ACCORDÉE était quand même poussé
    // d'un pixel par la marge et le bas de la 2e ligne sortait de 1 px
    // (mesuré à h=20 : bas à 21). La marge ne peut se prendre que dans le
    // centrage, jamais en poussée.
    readonly property real _hTop: compactRoot.height > 0
        ? Math.min(
            Math.max(compactRoot._marginPx,
                Math.round((compactRoot.height - compactRoot._hBlockHeight) / 2)),
            Math.max(0, compactRoot.height - compactRoot._hBlockHeight))
        : 0
    readonly property real _vTop: compactRoot.height > 0
        ? Math.min(
            Math.max(compactRoot._marginPx,
                Math.round((compactRoot.height - compactRoot._vBlockHeight) / 2)),
            Math.max(0, compactRoot.height - compactRoot._vBlockHeight))
        : 0

    Timer {
        id: grantedHeightTimer
        interval: 50
        repeat: false
        onTriggered: compactRoot._grantedHeight = compactRoot.height
    }

    onHeightChanged: grantedHeightTimer.restart()

    Component.onCompleted: {
        _buildInkProbes()
        _grantedHeight = height
    }

    StackLayout {
        id: compactStack
        objectName: "compactStack"
        width: parent.width
        height: parent.height
        currentIndex: compactRoot.isVertical ? 1 : 0
        // V-3 : sans clip, un label trop large peignait hors de son rect,
        // par-dessus l'horloge et les applets voisins (chevauchement de
        // peinture, pas une simple ellipse).
        clip: true

        // V-10 : chaque page est un Item nu, dimensionné par le StackLayout.
        // V-12 : les lignes sont positionnées DEDANS (y calculé, hauteur =
        // encré), plus par une Column — une Column enfant direct du
        // StackLayout se retrouvait haute comme le panel, collée en haut, et
        // son contenu débordait vers le BAS, seul endroit où `clip` pouvait le
        // couper.
        //
        // V-12 : la page affichée est décidée par le StackLayout (géométrie ET
        // visibilité), et chaque label redemande le même index. Les deux
        // sources disent la même chose, donc que Qt masque ou non lui-même les
        // pages inactives, rien ne peint hors de la page en scène.

        // Planar / horizontal panel: two lines (prayer + countdown)
        Item {
            objectName: "compactHorizontalPage"

            PlasmaComponents.Label {
                id: prayerLabel
                objectName: "compactPrayerLabel"
                visible: compactStack.currentIndex === 0
                text: compactRoot.rootNode.prayerHighlightActive
                    ? i18n("%1 %2", compactRoot.rootNode.highlightedPrayerName, compactRoot.rootNode.highlightedPrayerTime) // qmllint disable unqualified
                    : (compactRoot.rootNode.nextPrayerName ? i18n("%1 %2", compactRoot.rootNode.nextPrayerName, compactRoot.rootNode.nextPrayerTime) : (compactRoot.rootNode.mosqueName || i18n("Mawaqit"))) // qmllint disable unqualified
                textFormat: Text.PlainText
                // V-12 : corps ajusté à la place accordée (voir `_fontPx`).
                // Même corps que le compte à rebours pour toutes les prières.
                font.pixelSize: compactRoot._prayerFontPx
                font.bold: compactRoot.rootNode.prayerHighlightActive
                color: compactRoot.rootNode.prayerHighlightActive ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.textColor
                // V-3 : largeur explicite = condition d'atteignabilité de
                // `elide`. V-15 : le plafond `_maxCompactWidth` ne suffisait
                // pas — il ne borne que le TEXTE, jamais la PAGE. Sur l'applet
                // réel (68 px de large) « Dhuhr 13:43 » mesurait 69,7 px :
                // `width` suivait `implicitWidth`, donc `elide` ne pouvait
                // JAMAIS s'activer (il exige width < implicitWidth) et le
                // StackLayout rognait le texte 1 px de chaque côté — le
                // symptôme « texte cropé », en silence, sur les DEUX lignes.
                // D'où le troisième terme : `parent.width`, la largeur de la
                // page. Rien ne peut plus déborder, l'élision prend le relais.
                width: Math.min(implicitWidth, compactRoot._maxCompactWidth, parent.width)
                // V-12 : boîte = encré mesuré, texte centré dedans. `NoWrap`
                // est OBLIGATOIRE : la boîte est plus courte que la hauteur de
                // ligne Qt, donc un habillage autoriserait un retour à la ligne
                // dans une boîte trop petite, puis une élision verticale.
                height: compactRoot._bandPrayer
                padding: 0
                wrapMode: Text.NoWrap
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                // Centrage transverse : le parent est l'Item page (largeur =
                // largeur du widget). `x` centre le label y compris quand il
                // est plus large que la page (débordement symétrique rogné par
                // clip). Un `anchors.horizontalCenter` n'aurait jamais rendu
                // `elide` atteignable, la largeur n'étant pas imposée.
                x: Math.round((parent.width - width) / 2)
                y: compactRoot._hTop
                // m-30 : le nom agrégé ci-dessus est déjà annoncé en entier
                // sur l'Item — les labels enfants ne doivent pas le répéter.
                Accessible.ignored: true
            }

            PlasmaComponents.Label {
                id: countdownLabel
                objectName: "compactCountdownLabel"
                visible: compactStack.currentIndex === 0
                    && compactRoot._countdownShown
                text: i18n("dans %1", compactRoot.rootNode.countdownText) // qmllint disable unqualified
                textFormat: Text.PlainText
                // V-12 : MÊME corps que la ligne de prière. V-11 faisait
                // `defaultFont.pixelSize - 2`, ce qui rendait le compte à rebours
                // plus petit que tout le reste du panel — c'était la moitié la
                // plus lisible de l'applet qui disparaissait en premier.
                font.pixelSize: compactRoot._fontPx
                opacity: 0.75
                color: compactRoot.rootNode.prayerHighlightActive ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.textColor
                width: Math.min(implicitWidth, compactRoot._maxCompactWidth, parent.width)
                height: compactRoot._bandCountdown
                padding: 0
                wrapMode: Text.NoWrap
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                x: Math.round((parent.width - width) / 2)
                y: compactRoot._hTop + compactRoot._bandPrayer + compactRoot._lineGapPx
                Accessible.ignored: true
            }
        }

        // Vertical panel (Plasma rotates the token 90°): status + countdown
        Item {
            objectName: "compactVerticalPage"

            PlasmaComponents.Label {
                id: verticalPrayerLabel
                objectName: "compactVerticalPrayerLabel"
                visible: compactStack.currentIndex === 1
                text: compactRoot.rootNode.prayerHighlightActive
                    ? i18n("%1 %2", compactRoot.rootNode.highlightedPrayerName, compactRoot.rootNode.highlightedPrayerTime) // qmllint disable unqualified
                    : (compactRoot.rootNode.nextPrayerName ? compactRoot.rootNode.nextPrayerName : (compactRoot.rootNode.mosqueName || i18n("Mawaqit"))) // qmllint disable unqualified
                textFormat: Text.PlainText
                // Même corps que la page horizontale et le compte à rebours.
                font.pixelSize: compactRoot._prayerFontPx
                font.bold: compactRoot.rootNode.prayerHighlightActive
                color: compactRoot.rootNode.prayerHighlightActive ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.textColor
                width: Math.min(implicitWidth, compactRoot._maxCompactWidth, parent.width)
                height: compactRoot._vBandStatus
                padding: 0
                wrapMode: Text.NoWrap
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                x: Math.round((parent.width - width) / 2)
                y: compactRoot._vTop
                Accessible.ignored: true
            }

            PlasmaComponents.Label {
                id: verticalCountdownLabel
                objectName: "compactVerticalCountdownLabel"
                visible: compactStack.currentIndex === 1
                    && compactRoot._countdownShown
                text: compactRoot.rootNode.countdownText // qmllint disable unqualified
                textFormat: Text.PlainText
                // V-12 : idem ligne de prière — même corps, pas de « - 2 ».
                font.pixelSize: compactRoot._fontPx
                opacity: 0.75
                color: compactRoot.rootNode.prayerHighlightActive ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.textColor
                width: Math.min(implicitWidth, compactRoot._maxCompactWidth, parent.width)
                height: compactRoot._vBandCountdown
                padding: 0
                wrapMode: Text.NoWrap
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                x: Math.round((parent.width - width) / 2)
                y: compactRoot._vTop + compactRoot._vBandStatus + compactRoot._lineGapPx
                Accessible.ignored: true
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        onClicked: compactRoot.rootNode.expanded = !compactRoot.rootNode.expanded
    }
}
