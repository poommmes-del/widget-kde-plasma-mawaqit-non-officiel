import QtQuick
import QtMultimedia
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import org.kde.notification as KNotif

// F-24 : scope lié — compactRepresentation/fullRepresentation et les
// Connections accèdent aux ids lexicalement (vérifié Qt 6.11).
pragma ComponentBehavior: Bound

PlasmoidItem {
    id: root

    Plasmoid.backgroundHints: PlasmaCore.Types.DefaultBackground

    // UI-24 : tooltip du panneau (info prochaine prière au hover) et seuils
    // de bascule compact↔full pour un widget bureau redimensionné.
    toolTipMainText: mosqueName || i18n("Mawaqit") // qmllint disable unqualified
    toolTipSubText: prayerHighlightActive
        ? i18n("%1 %2", highlightedPrayerName, highlightedPrayerTime) // qmllint disable unqualified
        : (nextPrayerName ? i18n("%1 %2 — dans %3", nextPrayerName, nextPrayerTime, countdownText) : i18n("Aucune donnée")) // qmllint disable unqualified
    toolTipTextFormat: Text.PlainText
    switchWidth: Kirigami.Units.gridUnit * 36
    switchHeight: Kirigami.Units.gridUnit * 24

    // TST-04 : seam de test — config injectable (tests/qml/tst_main.qml).
    // En production plasmoidConfig reste null : _cfg vaut alors
    // Plasmoid.configuration, comportement inchangé.
    property var plasmoidConfig: null
    // Hors contexte plasmoid (tests), Plasmoid.configuration peut être
    // undefined le temps que l'injection soit appliquée : _cfg vaut alors
    // null (Connections inerte, rebind dès l'injection) plutôt que de
    // casser la création de l'objet.
    readonly property var _cfg: plasmoidConfig !== null && plasmoidConfig !== undefined ? plasmoidConfig : (Plasmoid.configuration || null)

    // === Backend (state + fetcher + cache) ===
    MawaqitBackend {
        id: backend
        objectName: "mawaqitBackend" // TST-04 : repérage tests findChild
        settings: root._cfg !== null && root._cfg !== undefined ? root._cfg : ({})
    }

    // === Propriétés redirigées vers le backend (vues inchangées) ===
    readonly property alias mosqueName: backend.mosqueName
    readonly property alias dailyPrayerTimes: backend.dailyPrayerTimes
    readonly property alias dailyPrayerJumua: backend.dailyPrayerJumua
    readonly property alias dailyPrayerJumua2: backend.dailyPrayerJumua2
    readonly property alias jumuaLabel: backend._jumuaLabel
    readonly property alias nextPrayerName: backend.nextPrayerName
    readonly property alias nextPrayerTime: backend.nextPrayerTime
    readonly property alias nextPrayerDate: backend.nextPrayerDate
    readonly property alias countdownText: backend.countdownText
    readonly property alias prayerHighlightActive: backend.prayerHighlightActive
    readonly property alias highlightedPrayerName: backend.highlightedPrayerName
    readonly property alias highlightedPrayerTime: backend.highlightedPrayerTime
    readonly property alias temperature: backend.temperature
    readonly property alias weatherIconName: backend.weatherIconName
    readonly property alias announcements: backend.announcements
    readonly property alias statusText: backend.statusText
    // V-9 : le backend est l'unique juge de son propre statut — les vues ne
    // re-dérivent plus les littéraux traduits qu'il écrit. La directive
    // ci-dessous devient inutile dès que `statusNominal` est posé sur
    // MawaqitBackend.
    // qmllint disable unresolved-alias
    readonly property alias statusNominal: backend.statusNominal
    readonly property alias isLoading: backend.isLoading
    // m-35 : lue par PrayerView (tableau pré-calculé) — c'est ce qui rend
    // l'optimisation annoncée effective.
    readonly property alias prayerLabels: backend.prayerLabels
    readonly property alias prayerIcons: backend.prayerIcons

    // === Notification KDE native + son ===
    KNotif.Notification {
        id: prayerNotification
        objectName: "prayerNotification" // TST-04 : repérage tests findChild
        eventId: "prayer-time"
        // P-1 : NE PAS surcharger `componentName`. KNotification résout son
        // notifyrc PAR NOM DE COMPOSANT. Forcer `componentName:
        // "plasma_workspace"` faisait chercher le notifyrc de plasma_workspace
        // dans l'installation Plasma AU LIEU du notifyrc embarqué du paquet
        // (org.kde.plasma.mawaqit.native.notifyrc, 13 lignes, bien présent et
        // whitelisted par scripts/release.sh). Conséquence : chaque
        // notification perdait `Action=Popup` (notifyrc:13) et les
        // `Name[fr]`/`Comment[fr]` (notifyrc:9-12). En l'omettant, KPackage
        // fournit l'id du paquet comme nom de composant. Garde associée :
        // tests/resource-policy.test.mjs.
        title: i18n("Heure de la prière") // qmllint disable unqualified
        text: ""
        iconName: "mawaqit-native"
    }
    // MediaPlayer lazy (F-22) : le Loader est INACTIF au démarrage — on
    // n'instancie le pipeline audio qu'à la première notification sonore
    // effective. L'import de module (ligne 2) n'est PAS paresseux — un
    // `import` statique ne peut pas l'être en QML : ce que le Loader évite,
    // c'est l'instanciation de MediaPlayer/AudioOutput et donc le thread de
    // mixage. Le Loader garantit un seul AudioOutput à la fois.
    Loader {
        id: prayerSoundLoader
        objectName: "prayerSoundLoader" // TST-04 : repérage tests findChild
        active: false
        sourceComponent: MediaPlayer {
            id: prayerSound
            audioOutput: AudioOutput {}
            source: Qt.resolvedUrl("../code/message-new-instant.oga")
        }
    }
    // Idle unique : 60 s après le dernier play(), le loader est détruit
    // (libère le pipeline). Reset à chaque play via restart().
    Timer {
        id: prayerSoundIdleTimer
        interval: 60000
        repeat: false
        running: false
        onTriggered: prayerSoundLoader.active = false
    }
    function playPrayerSound() {
        if (!_cfg || !_cfg.enableSound) return
        // Première édition effective avec son : activer juste avant play().
        // Loader synchrone : item disponible immédiatement après active=true.
        if (!prayerSoundLoader.active) prayerSoundLoader.active = true
        prayerSoundIdleTimer.restart()
        // item est le MediaPlayer du sourceComponent ; statiquement QObject
        // non typé côté lint (même raison que FullView panelsReset).
        if (prayerSoundLoader.item) prayerSoundLoader.item.play() // qmllint disable missing-property
    }

    // === UI state ===
    property bool showConfig: false
    property bool showAnnouncementsPanel: false

    // F-05 : l'objet attaché Plasmoid n'existe que dans le contexte racine du
    // plasmoid — les enfants chargés hors de ce contexte (Loader/Component)
    // n'y ont pas accès. On expose l'option ici, les vues bindent rootNode.
    readonly property bool enableGeoLocation: !!(_cfg && _cfg.enableGeoLocation)

    // === Méthodes deleguées au backend (pures, sans réseau) ===
    // m-35 : `currentSlug()` / `mobilePageUrl()` retirés — aucun lecteur
    // (ni vue, ni test). Le backend garde ses propres accesseurs.
    function configuredLocale() { return backend.configuredLocale() }
    function hasValidTargetUrl() { return backend.hasValidTargetUrl() }
    function hasUsablePrayerData() { return backend.hasUsablePrayerData() }
    function setTargetUrl(url) { backend.setTargetUrl(url) }
    function prayerLabel(index) { return backend.prayerLabel(index) }
    // Network-side helpers used by HeaderBar binding — vont direct au fetcher
    // pour éviter un indirection supplémentaire.
    // I-1 : liaison RÉACTIVE pour le binding `enabled` du bouton refresh —
    // une fonction isRefreshOnCooldown() ne se réévalue jamais toute seule,
    // le bouton restait désactivé après expiration du cooldown.
    readonly property bool refreshReady: backend.pFetcher.refreshReady
    function isRefreshOnCooldown() { return backend.pFetcher.isRefreshOnCooldown() }
    function markRefreshClick() { backend.pFetcher.markRefreshClick() }
    function fetchNextPrayer() { backend.pFetcher.fetchNextPrayer() }

    // === Signal prière → notification + son (gated par config) ===
    Connections {
        target: backend
        function onPrayerStarted(prayerName, prayerTime) {
            if (root._cfg && root._cfg.enableNotifications) {
                // m-38 : Plasma rend les corps de notification en markup.
                // `prayerName` est un i18n local et `prayerTime` est validé
                // `\d{1,2}:\d{2}` — rien n'est exploitable AUJOURD'HUI, mais
                // la vue est le dernier endroit où l'imposer.
                const safeName = String(prayerName).replace(/[<>&]/g, "")
                const safeTime = String(prayerTime).replace(/[<>&]/g, "")
                prayerNotification.text = i18n("C'est l'heure de %1 (%2)", safeName, safeTime) // qmllint disable unqualified
                prayerNotification.sendEvent()
            }
            if (root._cfg && root._cfg.enableSound) {
                root.playPrayerSound()
            }
        }
    }

    // === Redirection changements config plasmoid ===
    Connections {
        target: root._cfg
        function onTargetUrlChanged() {
            // setTargetUrl() a déjà abort + clear + fetch — ici on s'aligne
            // pour les cas où l'URL change hors d'une action utilisateur
            // (ex: import de config, modification via plasma-discover).
            backend.pFetcher.abortActiveRequests()
            backend.clearMosqueState()
            backend.pFetcher.clearAnnouncementsCache()
            backend.pFetcher.fetchNextPrayer()
        }
        function onEnableWeatherChanged() {
            if (!root._cfg || !root._cfg.enableWeather) {
                // Route through fetcher so the weatherTimeoutTimer is also
                // stopped — otherwise it fires later and stamps
                // "Météo : timeout réseau" on a UI we just cleared.
                backend.pFetcher.abortWeatherRequest()
                backend.clearWeatherState()
                return
            }
            if (backend.mosqueName && backend.dailyPrayerTimes.length === 6) {
                backend.pFetcher.fetchNextPrayer()
            }
        }
        function onEnableSoundChanged() {
            // F-22 : son coupé → détruire le loader (pipeline libéré),
            // idle désarmé. Réactivé paresseusement au prochain play().
            if (!root._cfg || !root._cfg.enableSound) {
                prayerSoundIdleTimer.stop()
                prayerSoundLoader.active = false
            }
        }
    }

    // === Cycle de vie visuel (F-21) ===
    // timersActive n'est plus bindé directement : le backend centralise
    // start/stopLifecycle (visible && URL valide && données). Le countdown
    // reste actif panneau fermé : PlasmoidItem.visible couvre compact+full.
    onVisibleChanged: {
        backend.widgetVisible = visible
        if (visible) {
            backend.startLifecycle()
            backend.lastCountdownTickMs = backend._nowMs()
            backend.handleWakeOrClockJump()
            backend.recalculateCountdown()
            backend.updatePrayerHighlight()
        } else {
            backend.stopLifecycle()
        }
    }

    // === Reset UI à la fermeture du panneau ===
    // m-36 : `Connections { target: root }` sur le PlasmoidItem lui-même
    // s'abonnait à sa propre propriété `expanded` — un `onExpandedChanged:`
    // direct exprime exactement la même chose.
    onExpandedChanged: {
        if (!root.expanded) {
            root.showConfig = false
            root.showAnnouncementsPanel = false
            // Accès volontairement dynamique : statiquement
            // fullRepresentation est un QQmlComponent, à l'exécution
            // l'item FullView (garde typeof + resetInternalPanels).
            if (fullRepresentation && fullRepresentation.resetInternalPanels) { // qmllint disable missing-property
                fullRepresentation.resetInternalPanels() // qmllint disable missing-property
            }
        }
    }

    Component.onCompleted: {
        // Lancement caché : le backend est né avec widgetVisible=true —
        // réaligner sur la visibilité réelle avant tout wakeup.
        backend.widgetVisible = visible
        if (!visible) backend.stopLifecycle()
    }

    // === Représentations ===
    compactRepresentation: CompactView {
        rootNode: root
    }
    fullRepresentation: FullView {
        rootNode: root
    }
}
