import QtQuick 2.15
import QtTest 1.3
import "../../contents/ui/logic.js" as Logic

TestCase {
    name: "MawaqitRuntimeBackend"

    // Backend isolé : settings factice SANS targetUrl → fetchNextPrayer
    // est gate (aucun réseau pendant les tests).
    property var created: []

    // `cleanup()` est le hook du TestCase QML — `tearDown()` n'existe pas et
    // n'était jamais appelé : chaque backend de ce fichier vivait jusqu'à la
    // fin de la suite, one-shot de notification compris.
    function cleanup() {
        for (let i = 0; i < created.length; ++i) {
            if (created[i]) created[i].destroy()
        }
        created = []
    }

    // props (optionnel) : valeurs appliquées aux settings AVANT la création
    // du backend — nécessaire pour tester les chemins cache de
    // Component.onCompleted (cachedConfData doit exister avant onCompleted).
    function createBackend(props) {
        const comp = Qt.createComponent("../../contents/ui/MawaqitBackend.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const settings = Qt.createQmlObject(
            'import QtQuick 2.15\nQtObject {\n' +
            'property string targetUrl: ""\n' +
            'property string urlLocale: "fr"\n' +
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
            'property var cachedAnnouncementsVersion: ""\n' +
            'property string cachedMosqueUuid: ""\n' +
            'property string cachedMosqueSlug: ""\n}',
            this, "FakeSettings")
        if (props) {
            for (const k in props) settings[k] = props[k]
        }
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

    // C2 (REGRESSION) : le tableau prayerLabels doit suivre la substitution
    // Jumu'ah — avant, il restait statique (« Dhuhr »), donc le vendredi la
    // liste affichait « Dhuhr » avec l'heure du Jumu'ah et AUCUN créneau
    // surligné (PrayerView compare les noms issus de prayerLabel() aux
    // entrées de ce tableau).
    function test_friday_prayer_labels_follow_jumua_substitution() {
        const b = createBackend()
        const friday = new Date()
        friday.setDate(friday.getDate() + ((5 - friday.getDay() + 7) % 7))
        friday.setHours(12, 0, 0, 0)
        b.nowOverrideMs = friday.getTime()
        b.updateNextPrayer(confPayload())
        compare(b.prayerLabels.length, 6)
        compare(b.prayerLabels[2], b._jumuaLabel, "vendredi : l'entrée 2 est Jumu'ah")
        // Même donnée, jeudi : libellé Dhuhr rétabli.
        const thursday = new Date(friday)
        thursday.setDate(thursday.getDate() - 1)
        b.nowOverrideMs = thursday.getTime()
        b.updateNextPrayer(confPayload())
        compare(b.prayerLabels[2], b._defaultPrayerLabels[2], "jeudi : retour à Dhuhr")
        verify(b.prayerLabels[2] !== b._jumuaLabel)
    }

    // updateNextPrayer horodate le jour courant (base du day rollover).
    function test_update_next_prayer_stamps_day() {
        const b = createBackend()
        b.updateNextPrayer(confPayload())
        compare(b.lastPrayerDataDay, b._now().toDateString())
    }

    // B2 (REGRESSION, comportementale) — invariant réel du correctif :
    // la clé du mémo ne suffit PAS à autoriser le court-circuit. Si la
    // grille affichée a été vidée, il faut recomposer même quand jour,
    // jumua et payload brut sont strictement identiques.
    // Le bug : `if (key === _recomposeCacheKey) return` sortait, la grille
    // restait vide, alors que le statut affichait « À jour », qu'aucun
    // timer n'était actif et que rien ne permettait la reprise sans
    // rechargement du plasmoid.
    // Ce test vide donc la grille SANS toucher au payload brut — c'est
    // l'état que la clause `dailyPrayerTimes.length === 6` interdit de
    // court-circuiter.
    function test_recompose_reapplied_when_grid_emptied_but_payload_intact() {
        const b = createBackend()
        // Jour figé (mardi) : sans cela la clé pourrait changer entre les
        // deux appels et le test ne prouverait rien.
        b.nowOverrideMs = new Date(2026, 8, 15, 12, 0, 0, 0).getTime()
        b.updateNextPrayer(confPayload())
        compare(b.dailyPrayerTimes.length, 6, "run 1 : grille composee")
        const keyBefore = b._recomposeCacheKey
        verify(keyBefore.length > 0, "le memo a bien ete renseigne")

        // Grille vide, payload brut et jour inchanges : la cle est identique.
        b.dailyPrayerTimes = []
        compare(b.dailyPrayerTimes.length, 0, "grille videe a la main")
        b.updateNextPrayer(confPayload())
        compare(b._recomposeCacheKey, keyBefore,
            "B2 : la cle du memo est bien restee inchangee")
        compare(b.dailyPrayerTimes.length, 6,
            "B2 : une grille vide doit etre recomposee malgre une cle identique")
        compare(b.dailyPrayerTimes[0], "05:00")
        compare(b.dailyPrayerTimes[5], "21:00")
    }

    // B2, chemin de production : vider la grille par clearMosqueState()
    // (invalidation explicite + payload brut reinitialise) puis re-appliquer
    // le meme payload doit reconstruire les 6 creneaux.
    function test_recompose_reapplied_after_clear_mosque_state() {
        const b = createBackend()
        b.nowOverrideMs = new Date(2026, 8, 15, 12, 0, 0, 0).getTime()
        b.updateNextPrayer(confPayload())
        compare(b.dailyPrayerTimes.length, 6, "run 1 : grille composee")

        b.clearMosqueState()
        compare(b.dailyPrayerTimes.length, 0, "clearMosqueState vide la grille")

        b.updateNextPrayer(confPayload())
        compare(b.dailyPrayerTimes.length, 6,
            "B2 : la grille doit se reconstruire apres clearMosqueState")
        compare(b.mosqueName, "Mosquee Test")
    }

    // B2, second chemin de vidage : resetPrayerDisplayState() (cote fetcher).
    function test_recompose_reapplied_after_fetcher_reset() {
        const b = createBackend()
        b.nowOverrideMs = new Date(2026, 8, 15, 12, 0, 0, 0).getTime()
        b.updateNextPrayer(confPayload())
        compare(b.dailyPrayerTimes.length, 6, "run 1 : grille composee")

        b.pFetcher.resetPrayerDisplayState()
        compare(b.dailyPrayerTimes.length, 0, "resetPrayerDisplayState vide la grille")

        b.updateNextPrayer(confPayload())
        compare(b.dailyPrayerTimes.length, 6,
            "B2 : meme contrat via le chemin fetcher")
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

    // Dédup notification = "indexSlot|HH:mm" : même heure mais 2 prières
    // distinctes ne s'avalent pas mutuellement (c'est l'INDEX qui les
    // distingue, pas le nom) ; même clé 2x = 1 seul signal. Le nom n'entre
    // PLUS dans la clé : il est localisé, donc un changement de locale en
    // cours de session changerait la clé d'une même prière et autoriserait un
    // doublon.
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

    function test_notification_dedup_key_is_slot_and_time() {
        const b = createBackend()
        attachSpy(b)
        const d = new Date()
        b.nextPrayerDate = d
        b.nextPrayerTime = "19:00"
        b.nowOverrideMs = d.getTime() + 500
        // 1er tir : le créneau 4 à 19:00.
        b.nextPrayerIndex = 4
        b.nextPrayerName = "Maghrib"
        b.emitDuePrayerNotification()
        compare(prayerSpy.count, 1)
        // Même créneau, même heure, immédiatement après → rien.
        b.emitDuePrayerNotification()
        compare(prayerSpy.count, 1, "même créneau + même heure = un seul signal")
        // Changement de locale SEUL (le nom localisé change, pas le créneau,
        // pas l'heure) : le créneau indexé garde la clé stable, donc PAS de
        // doublon. C'est précisément le défaut que la clé "Nom|HH:mm"
        // introduisait (n-17) : un changement de locale en cours de session
        // changeait la clé d'une même prière et réautorisait le signal.
        b.nextPrayerName = "Al-Maghrib"
        b.emitDuePrayerNotification()
        compare(prayerSpy.count, 1, "le nom localisé ne participe pas à la clé de dédup")
        // Autre créneau, MÊME HH:mm → clé différente → émet (les deux prières
        // ne s'avalent pas mutuellement).
        b.nextPrayerIndex = 5
        b.nextPrayerName = "Isha"
        b.emitDuePrayerNotification()
        compare(prayerSpy.count, 2, "autre créneau à la même heure = signal distinct")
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

    // Cadence du countdown : 1 Hz en approche (<70 s), tick 30 s sinon/sans date.
    function test_countdown_timer_cadence() {
        const b = createBackend()
        b.nowOverrideMs = Date.now()
        b.nextPrayerName = "Maghrib"
        b.nextPrayerDate = new Date(Date.now() + 5 * 1000)
        b.updateCountdownTimerInterval()
        compare(b.countdownIntervalMs, b.countdownRampUpIntervalMs)
        b.nextPrayerDate = new Date(Date.now() + 3600 * 1000)
        b.updateCountdownTimerInterval()
        compare(b.countdownIntervalMs, b.countdownTickMs)
        b.nextPrayerName = ""
        b.updateCountdownTimerInterval()
        compare(b.countdownIntervalMs, b.countdownTickMs)
    }

    // Le texte du countdown est la sortie la plus lisible du widget, et il
    // n'était asserté nulle part. Le jour est figé sur un mardi (le 15
    // septembre 2026) et l'horloge est injectée AVANT la composition : le
    // vendredi, le créneau de Dhuhr est remplacé par la prière du vendredi et
    // les attentes ci-dessous n'auraient plus aucun sens.
    function test_countdown_text_formatting() {
        verify(new Date(2026, 8, 15, 13, 0, 0, 0).getDay() === 2,
            "pré-condition : le 15/09/2026 n'est pas un vendredi")
        const b = createBackend()
        b.nowOverrideMs = new Date(2026, 8, 15, 12, 0, 0, 0).getTime()
        b.updateNextPrayer(confPayload())
        compare(b.nextPrayerTime, "13:00", "la prochaine prière est Dhuhr")
        // 60 minutes = 1 h 00, et non « 1h 0m » : le zéro-padding des minutes
        // est ce qui tient la largeur de la colonne du widget.
        b.recalculateCountdown()
        compare(b.countdownText, "1h 00m", "60 min : heures + minutes paddées")
        // 12 h 05 → branche h > 0.
        b.nowOverrideMs = new Date(2026, 8, 15, 0, 55, 0, 0).getTime()
        b.recalculateCountdown()
        compare(b.countdownText, "12h 05m", "12 h 05 avant Dhuhr")
        // Sous une heure, la branche courte n'applique AUCUN padding : 5 min
        // donnent « 5m » et non « 05m ». L'asymétrie est réelle, le test la
        // fige pour qu'un harmonisation future soit un choix explicite.
        b.nowOverrideMs = new Date(2026, 8, 15, 12, 55, 0, 0).getTime()
        b.recalculateCountdown()
        compare(b.countdownText, "5m", "moins d'une heure : format court sans padding")
        // Plus aucune prière connue → texte vidé.
        b.nextPrayerName = ""
        b.recalculateCountdown()
        compare(b.countdownText, "", "sans prochaine prière, aucun compte")
    }

    // === RetryHelper : backoff exponentiel borné + épuisement + reset ===
    function test_retry_helper_backoff_exhaustion() {
        const comp = Qt.createComponent("../../contents/ui/RetryHelper.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const rh = comp.createObject(this, { maxRetries: 3, baseDelayMs: 1000, maxDelayMs: 30000 })
        created.push(rh)

        const scheduled = []
        let exhaustedCount = 0
        const onSched = function (delay) { scheduled.push(delay) }
        const onExh = function () { exhaustedCount += 1 }
        rh.retryScheduled.connect(onSched)
        rh.retryExhausted.connect(onExh)

        rh.schedule()
        rh.schedule()
        rh.schedule()
        compare(scheduled.length, 3)
        verify(scheduled[1] > scheduled[0], "backoff grows")
        verify(scheduled[2] > scheduled[1], "backoff grows")
        compare(exhaustedCount, 0)

        compare(rh.schedule(), -1, "exhausted schedule returns -1")
        compare(exhaustedCount, 1, "retryExhausted fired")

        rh.reset()
        compare(rh.exhausted, false, "reset clears exhaustion")
        const before = scheduled.length
        rh.schedule()
        compare(scheduled.length, before + 1)

        rh.retryScheduled.disconnect(onSched)
        rh.retryExhausted.disconnect(onExh)
    }

    function test_retry_helper_delay_cap() {
        const comp = Qt.createComponent("../../contents/ui/RetryHelper.qml")
        const rh = comp.createObject(this, { maxRetries: 20, baseDelayMs: 1000, maxDelayMs: 3000 })
        created.push(rh)
        let delay = 0
        for (let i = 0; i < 10; i += 1) {
            delay = rh.schedule()
            verify(delay <= 3000, "delay must respect maxDelayMs, got " + delay)
        }
        // D4 : jitter DESCENDANT — à saturation, délai ∈ [2250, 3000],
        // jamais exactement le cap.
        verify(delay >= 2250 && delay <= 3000, "saturates at cap (jitter descendant D4), delay=" + delay)
    }

    // === PrayerFetcher ===
    function makeFetcher() {
        const comp = Qt.createComponent("../../contents/ui/PrayerFetcher.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        const st = Qt.createQmlObject(
            "import QtQuick; QtObject { property bool isLoading: true; property string statusText: '' }",
            this, "fakeFetcherState")
        const f = comp.createObject(this, { backend: st })
        created.push(f)
        return { f: f, st: st }
    }

    function test_fetcher_refresh_cooldown() {
        const fx = makeFetcher(); const f = fx.f
        compare(f.isRefreshOnCooldown(), false)
        f.markRefreshClick()
        compare(f.isRefreshOnCooldown(), true)
    }

    // I-1 : le cooldown s'appuie sur la PROPRIÉTÉ réactive `refreshReady`
    // (one-shot Timer) — un binding `enabled:` sur une fonction Date.now()
    // ne se réévaluait jamais → bouton refresh bloqué désactivé après clic.
    function test_fetcher_refresh_cooldown_expiry_reactive() {
        const fx = makeFetcher(); const f = fx.f
        compare(f.refreshReady, true, "prêt au démarrage")
        f.refreshCooldownMs = 60
        f.markRefreshClick()
        compare(f.refreshReady, false, "clic → cooldown engagé")
        compare(f.isRefreshOnCooldown(), true)
        wait(300) // > interval : le Timer doit avoir RÉVEILLÉ la propriété.
        compare(f.refreshReady, true, "I-1 : expiration → propriété réveillée (binding-vivante)")
        compare(f.isRefreshOnCooldown(), false)
    }

    function test_fetcher_abort_invalidates_fetch_ids() {
        const fx = makeFetcher(); const f = fx.f
        const before = f.activeFetchId
        f.announcementsRequestInFlight = true
        f.abortActiveRequests()
        verify(f.activeFetchId > before, "active fetch id bumped")
        compare(f.announcementsRequestInFlight, false)
    }

    function test_fetcher_non_retryable_marks_error_once() {
        const fx = makeFetcher(); const f = fx.f
        f.handleNonRetryableFailure(f.activeFetchId, 404)
        compare(fx.st.isLoading, false)
        verify(fx.st.statusText.indexOf("404") >= 0, "status shows the HTTP code")

        // fetchId périmé (après abortActiveRequests) → rien ne change.
        fx.st.statusText = "SENTINELLE"
        const stale = f.activeFetchId - 1
        f.handleNonRetryableFailure(stale, 404)
        compare(fx.st.statusText, "SENTINELLE", "stale fetch id ignored")
    }

    // === F-09/F-16 : validation du DTO conf avant application ===
    // Pas de réseau : le backend est créé sans targetUrl (fetch gate) ; les
    // handlers de réponse sont pilotés directement avec des payloads fixes.

    function test_api_invalid_payload_never_marks_uptodate() {
        const b = createBackend()
        const f = b.pFetcher
        const payload = JSON.stringify([{ slug: "", name: "X",
            times: ["xx:yy", "xx:yy", "xx:yy", "xx:yy", "xx:yy", "xx:yy"] }])
        f.handleApiResponse(f.activeFetchId, payload, "")
        verify(b.statusText !== "À jour", "invalid payload must not set À jour, got: " + b.statusText)
        compare(b.mosqueName, "", "invalid payload must not be applied")
        verify(b.dailyPrayerTimes.length === 0)
        compare(b.pCache.getProperty("cachedConfData", ""), "", "invalid payload must not be cached")
    }

    function test_api_valid_5slot_payload_propagates_shuruq() {
        const b = createBackend()
        const f = b.pFetcher
        const payload = JSON.stringify([{ slug: "", name: "Mosquee Ok", localisation: "Lyon",
            times: ["05:00", "13:00", "16:00", "19:00", "21:00"], shuruq: "06:30", jumua: "13:15" }])
        f.handleApiResponse(f.activeFetchId, payload, "")
        compare(b.statusText, "À jour")
        compare(b.mosqueName, "Mosquee Ok")
        verify(b.dailyPrayerTimes.length === 6)
        compare(b.dailyPrayerTimes[1], "06:30", "shuruq propagé au slot 1")
        verify(b.pCache.getProperty("cachedConfData", "").length > 0, "payload valide mis en cache")
    }

    function test_fallback_invalid_payload_never_marks_uptodate() {
        const b = createBackend()
        const f = b.pFetcher
        const html = '<script>let confData = {"name":"X","slug":"",' +
            '"times":["xx:yy","xx:yy","xx:yy","xx:yy","xx:yy","xx:yy"]}</script>'
        f.handleFallbackResponse(f.activeFetchId, html)
        verify(b.statusText !== "À jour", "invalid fallback must not set À jour, got: " + b.statusText)
        compare(b.mosqueName, "", "invalid fallback must not be applied")
        compare(b.pCache.getProperty("cachedConfData", ""), "", "invalid fallback must not be cached")
    }

    function test_fallback_valid_payload_applies() {
        const b = createBackend()
        const f = b.pFetcher
        const html = '<script>let confData = {"name":"Fallback Ok","slug":"",' +
            '"times":["05:00","06:30","13:00","16:00","19:00","21:00"],"jumua":"13:15"}</script>'
        f.handleFallbackResponse(f.activeFetchId, html)
        compare(b.statusText, "À jour")
        compare(b.mosqueName, "Fallback Ok")
        verify(b.dailyPrayerTimes.length === 6)
    }

    function test_invalid_cached_payload_ignored_and_purged() {
        const b = createBackend({
            cachedConfData: JSON.stringify({ name: "Bad", slug: "", jumua: "",
                times: ["xx:yy", "xx:yy", "xx:yy", "xx:yy", "xx:yy"] }),
            cachedConfDataVersion: 2,
            cachedConfSlug: "",
            cachedConfDataTs: Math.floor(Date.now() / 1000)
        })
        compare(b.mosqueName, "", "cached payload invalide ne doit pas être appliqué")
        verify(b.dailyPrayerTimes.length === 0)
        verify(b.statusText !== "À jour")
        compare(b.pCache.getProperty("cachedConfData", ""), "", "payload invalide purgé du cache")
    }

    function test_valid_cached_payload_applied() {
        const b = createBackend({
            cachedConfData: JSON.stringify({ name: "Cache OK", slug: "", jumua: "",
                times: ["05:00", "06:30", "13:00", "16:00", "19:00", "21:00"] }),
            cachedConfDataVersion: 2,
            cachedConfSlug: "",
            cachedConfDataTs: Math.floor(Date.now() / 1000)
        })
        // LOG-08 : onCompleted enchaîne fetchNextPrayer() sans cible →
        // resetPrayerDisplayState() vide l'identité affichée. L'hydratation
        // seule est rejouée (idempotente, prévue pour les tests) pour
        // vérifier l'application du payload cache.
        b.hydrateFromCache()
        compare(b.mosqueName, "Cache OK", "payload valide doit être appliqué depuis le cache")
    }

    // === F-17 : validation Unicode du champ recherche, sous le moteur QML ===
    // Assertions limitées au comportement COMMUN aux deux chemins de
    // SAFE_SEARCH_RE (constructeur \p{...} sous Node, whitelist de ranges
    // sous QML V4 — le probe a prouvé que V4 rejette \p{...}).
    function test_search_input_unicode_qml_engine() {
        verify(Logic.isSafeSearchInput("مسجد"), "arabe doit être accepté (F-17)")
        verify(Logic.isSafeSearchInput("мечеть"), "cyrillique doit être accepté (F-17)")
        verify(Logic.isSafeSearchInput("清真寺"), "chinois doit être accepté (F-17)")
        verify(Logic.isSafeSearchInput("Mosquée cairo-9"), "latin accentué + chiffres")
        verify(!Logic.isSafeSearchInput("مسجد\u202E"), "bidi override U+202E rejeté (F-17)")
        verify(!Logic.isSafeSearchInput("a\u200Bb"), "zero-width rejeté (F-17)")
        verify(!Logic.isSafeSearchInput("a\uFEFFb"), "BOM rejeté (F-17)")
        verify(!Logic.isSafeSearchInput("\u0600x"), "Cf arabe rejeté (F-17)")
        verify(!Logic.isSafeSearchInput("javascript:alert(1)"))
        verify(!Logic.isSafeSearchInput(""))
        verify(Logic.isSafeSearchInput("م".repeat(256)))
        verify(!Logic.isSafeSearchInput("م".repeat(257)))
    }

    // I2 : la whitelist de ranges de secours (chemin QML V4, \p{...} rejeté)
    // doit couvrir les scripts MANQUANTS — hébreu, thaï, devanagari, kana,
    // hangul — sinon un utilisateur de Tel-Aviv/Bangkok/Delhi reçoit
    // « Caractères non autorisés » alors que le README promet tous les scripts.
    function test_search_input_unicode_extended_scripts_qml_engine() {
        verify(Logic.isSafeSearchInput("ירושלים"), "hébreu accepté (I2)")
        verify(Logic.isSafeSearchInput("กรุงเทพ"), "thaï accepté (I2)")
        verify(Logic.isSafeSearchInput("मस्जिद"), "devanagari (lettres + virâma) accepté (I2)")
        verify(Logic.isSafeSearchInput("モスク"), "kana accepté (I2)")
        verify(Logic.isSafeSearchInput("모스크"), "hangul accepté (I2)")
        verify(Logic.isSafeSearchInput("๑๐"), "chiffres thaï acceptés (I2)")
        verify(Logic.isSafeSearchInput("१२"), "chiffres devanagari acceptés (I2)")
        verify(!Logic.isSafeSearchInput("฿"), "symbole monétaire baht toujours refusé (I2)")
    }

    // === Smoke load composants (guard #11) ===
    function test_fullview_component_loads() {
        const comp = Qt.createComponent("../../contents/ui/FullView.qml")
        compare(comp.status, Component.Ready, comp.errorString())
    }

    function test_main_qml_component_loads() {
        const comp = Qt.createComponent("../../contents/ui/main.qml")
        compare(comp.status, Component.Ready, comp.errorString())
    }
}
