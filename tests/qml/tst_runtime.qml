import QtQuick 2.15
import QtTest 1.3

TestCase {
    name: "MawaqitRuntimeBackend"

    // Backend isolé : settings factice SANS targetUrl → fetchNextPrayer
    // est gate (aucun réseau pendant les tests).
    property var created: []

    function tearDown() {
        for (let i = 0; i < created.length; ++i) {
            if (created[i]) created[i].destroy()
        }
        created = []
    }

    function createBackend() {
        const comp = Qt.createComponent("../../contents/ui/MawaqitBackend.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const settings = Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject {\n' +
            'property string targetUrl: ""\n' +
            'property string uiLocale: "fr"\n' +
            'property string cachedConfData: ""\n' +
            'property var cachedConfDataTs: ""\n' +
            'property string cachedConfSlug: ""\n' +
            'property var cachedConfDataVersion: ""\n' +
            'property string cachedWeatherData: ""\n' +
            'property var cachedWeatherDataTs: ""\n' +
            'property string cachedWeatherUuid: ""\n' +
            'property string cachedWeatherCity: ""\n' +
            'property var cachedWeatherDataVersion: ""\n' +
            'property string cachedAnnouncements: ""\n' +
            'property var cachedAnnouncementsTs: ""\n' +
            'property string cachedAnnouncementsSlug: ""\n' +
            'property string cachedMosqueUuid: ""\n}',
            this, "FakeSettings")
        const b = comp.createObject(this, { settings: settings })
        verify(b !== null)
        b.timersActive = false
        created.push(b)
        created.push(settings)
        return b
    }

    function confPayload() {
        return {
            name: "Mosquee Test",
            times: ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00"],
            shuruq: "06:30",
            jumua: "13:15",
            jumua2: "13:45",
            mosqueUuid: ""
        }
    }

    // Vendredi injecté via nowOverrideMs : slot Dhuhr substitué + label.
    function test_friday_substitution_uses_injected_clock() {
        const b = createBackend()
        const friday = new Date()
        friday.setDate(friday.getDate() + ((5 - friday.getDay() + 7) % 7))
        friday.setHours(12, 0, 0, 0)
        b.nowOverrideMs = friday.getTime()
        b.updateNextPrayer(confPayload())
        verify(b.dailyPrayerTimes.length === 6)
        compare(b.dailyPrayerTimes[2], "13:15")
        compare(b.prayerLabel(2), b._jumuaLabel)
        // Pareille donnée, jeudi : pas de substitution.
        const thursday = new Date(friday)
        thursday.setDate(thursday.getDate() - 1)
        b.nowOverrideMs = thursday.getTime()
        b.updateNextPrayer(confPayload())
        compare(b.dailyPrayerTimes[2], "13:00")
        verify(b.prayerLabel(2) !== b._jumuaLabel)
    }

    // updateNextPrayer horodate le jour courant (base du day rollover).
    function test_update_next_prayer_stamps_day() {
        const b = createBackend()
        b.updateNextPrayer(confPayload())
        compare(b.lastPrayerDataDay, b._now().toDateString())
    }

    // Rollover : changement de jour → dédup notif reset + jour re-stampé.
    function test_day_rollover_resets_notification_dedup() {
        const b = createBackend()
        b.updateNextPrayer(confPayload())
        b.lastPlayedPrayerTime = "Maghrib|19:00"
        const yesterday = new Date(b._now().getTime() - 24 * 60 * 60 * 1000)
        b.lastPrayerDataDay = yesterday.toDateString()
        b.checkForDayRollover()
        compare(b.lastPrayerDataDay, b._now().toDateString())
        compare(b.lastPlayedPrayerTime, "")
    }

    // Dédup notification = "Nom|HH:mm" : même heure mais 2 prières
    // distinctes ne s'avalent pas mutuellement ; même clé 2x = 1 signal.
    SignalSpy {
        id: prayerSpy
        signalName: "prayerStarted"
    }

    // SignalSpy ne remet PAS count à 0 quand on change seulement `target`
    // (le compteur survit au re-target) → clear() explicite à chaque test.
    function attachSpy(b) {
        prayerSpy.target = b
        prayerSpy.clear()
    }

    function test_notification_dedup_key_is_name_and_time() {
        const b = createBackend()
        attachSpy(b)
        const d = new Date()
        b.nextPrayerName = "Maghrib"
        b.nextPrayerTime = "19:00"
        b.nextPrayerDate = d
        b.nowOverrideMs = d.getTime() + 500
        b.emitDuePrayerNotification()
        compare(prayerSpy.count, 1)
        b.emitDuePrayerNotification()
        compare(prayerSpy.count, 1)
        // Autre prière, même HH:mm → clé différente → émet.
        b.nextPrayerName = "Isha"
        b.emitDuePrayerNotification()
        compare(prayerSpy.count, 2)
        prayerSpy.target = null
    }

    // Fenêtre de notification : avant l'heure ou > 1 min après = silence.
    function test_notification_only_inside_active_window() {
        const b = createBackend()
        attachSpy(b)
        const d = new Date()
        b.nextPrayerName = "Maghrib"
        b.nextPrayerTime = "19:00"
        b.nextPrayerDate = d
        b.nowOverrideMs = d.getTime() - 5000
        b.emitDuePrayerNotification()
        compare(prayerSpy.count, 0, "before-due should not notify, got " + prayerSpy.count)
        b.nowOverrideMs = d.getTime() + 61 * 1000
        b.emitDuePrayerNotification()
        compare(prayerSpy.count, 0, "after-window should not notify, got " + prayerSpy.count)
        prayerSpy.target = null
    }

    // Timer one-shot : ré-armé sur la date exacte de la prochaine prière.
    function test_prayer_notification_timer_arms_to_exact_date() {
        const b = createBackend()
        const d = new Date()
        d.setMilliseconds(0)
        d.setSeconds(d.getSeconds() + 45)
        b.nextPrayerName = "Maghrib"
        b.nextPrayerTime = "19:00"
        b.nextPrayerDate = d
        b.nowOverrideMs = d.getTime() - 40 * 1000
        b.schedulePrayerNotification()
        verify(b.prayerNotificationPending)
        verify(b._prayerNotificationIntervalMs >= 39 * 1000 && b._prayerNotificationIntervalMs <= 41 * 1000,
            "interval should arm near 40s, got " + b._prayerNotificationIntervalMs)
        // Prière déjà passée → timer désarmé.
        b.nowOverrideMs = d.getTime() + 61 * 1000
        b.schedulePrayerNotification()
        verify(!b.prayerNotificationPending)
    }

    // Wake/clock-jump : trou ≥ wakeThresholdMs → refresh; < debounce → pas de fetch.
    function test_wake_gap_and_debounce() {
        const b = createBackend()
        b.lastCountdownTickMs = 1000000
        b.lastWakeRefreshMs = 0
        b.nowOverrideMs = 1000000 + 10 * 60 * 1000   // trou de 10 min
        b.handleWakeOrClockJump()
        compare(b.lastWakeRefreshMs, b.nowOverrideMs)
        compare(b.lastCountdownTickMs, b.nowOverrideMs)
        // Second trou réel mais < debounce (100 s) : pas de nouveau fetch.
        b.statusText = "SENTINELLE"
        b.nowOverrideMs = 1000000 + 10 * 60 * 1000 + 100 * 1000
        b.handleWakeOrClockJump()
        compare(b.lastWakeRefreshMs, 1000000 + 10 * 60 * 1000)
        compare(b.statusText, "SENTINELLE")
    }
}
