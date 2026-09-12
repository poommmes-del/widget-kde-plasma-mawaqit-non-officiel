import QtQuick
import QtMultimedia
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.notification as KNotif

// F-24 : scope lié — compactRepresentation/fullRepresentation et les
// Connections accèdent aux ids lexicalement (vérifié Qt 6.11).
pragma ComponentBehavior: Bound

PlasmoidItem {
    id: root

    Plasmoid.backgroundHints: PlasmaCore.Types.DefaultBackground

    // === Backend (state + fetcher + cache) ===
    MawaqitBackend {
        id: backend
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
    readonly property alias weatherFeeling: backend.weatherFeeling
    readonly property alias mosqueUuid: backend.mosqueUuid
    readonly property alias announcements: backend.announcements
    readonly property alias statusText: backend.statusText
    readonly property alias isLoading: backend.isLoading
    readonly property alias prayerLabels: backend.prayerLabels
    readonly property alias prayerIcons: backend.prayerIcons
    readonly property alias cacheTtlMs: backend.cacheTtlMs
    readonly property alias weatherCacheTtlMs: backend.weatherCacheTtlMs
    readonly property alias maxRetryCount: backend.maxRetryCount

    // === Notification KDE native + son ===
    KNotif.Notification {
        id: prayerNotification
        eventId: "prayer-time"
        componentName: "plasma_workspace"
        title: i18n("Heure de la prière") // qmllint disable unqualified
        text: ""
        iconName: "mawaqit-native"
    }
    // MediaPlayer lazy (F-22) : le Loader est INACTIF au démarrage — on
    // n'instancie le pipeline audio qu'à la première notification sonore
    // effective. Sinon QtMultimedia alloue des handles et un thread de
    // mixage pour rien. Le Loader garantit un seul AudioOutput à la fois.
    Loader {
        id: prayerSoundLoader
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
        if (!Plasmoid.configuration.enableSound) return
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
    readonly property bool enableGeoLocation: Plasmoid.configuration.enableGeoLocation

    // === Méthodes deleguées au backend (pures, sans réseau) ===
    function configuredLocale() { return backend.configuredLocale() }
    function currentSlug() { return backend.currentSlug() }
    function hasValidTargetUrl() { return backend.hasValidTargetUrl() }
    function hasUsablePrayerData() { return backend.hasUsablePrayerData() }
    function mobilePageUrl() { return backend.mobilePageUrl() }
    function setTargetUrl(url) { backend.setTargetUrl(url) }
    function prayerLabel(index) { return backend.prayerLabel(index) }
    // Network-side helpers used by HeaderBar binding — vont direct au fetcher
    // pour éviter un indirection supplémentaire.
    function isRefreshOnCooldown() { return backend.pFetcher.isRefreshOnCooldown() }
    function markRefreshClick() { backend.pFetcher.markRefreshClick() }
    function fetchNextPrayer() { backend.pFetcher.fetchNextPrayer() }

    // === Signal prière → notification + son (gated par config) ===
    Connections {
        target: backend
        function onPrayerStarted(prayerName, prayerTime) {
            if (Plasmoid.configuration.enableNotifications) {
                prayerNotification.text = i18n("C'est l'heure de %1 (%2)", prayerName, prayerTime) // qmllint disable unqualified
                prayerNotification.sendEvent()
            }
            if (Plasmoid.configuration.enableSound) {
                root.playPrayerSound()
            }
        }
    }

    // === Redirection changements config plasmoid ===
    Connections {
        target: Plasmoid.configuration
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
            if (!Plasmoid.configuration.enableWeather) {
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
            if (!Plasmoid.configuration.enableSound) {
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
    Connections {
        target: root
        function onExpandedChanged() {
            if (!root.expanded) {
                root.showConfig = false
                root.showAnnouncementsPanel = false
                // Accès volontairement dynamique : statiquement
                // fullRepresentation est un QQmlComponent, à l'exécution
                // l'item FullView (garde typeof + resetInternalPanels).
                if (fullRepresentation && fullRepresentation.resetInternalPanels) { // qmllint disable unqualified
                    fullRepresentation.resetInternalPanels() // qmllint disable unqualified
                }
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
