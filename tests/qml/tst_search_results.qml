import QtQuick 2.15
import QtTest 1.3
import QtQuick.Window

// T-7/MAJOR : le CHEMIN NOMINAL de la recherche locale est couvert :
// modèle peuplé, statut, clic sur résultat, gardes de saisie, URL canonique,
// chargement paresseux et purge de l'index monde.
TestCase {
    id: searchResultsTest
    name: "MawaqitSearchResults"
    when: windowShown

    Window { id: hostPanel; visible: true; width: 600; height: 500 }

    property var created: []
    property var calls: []
    property var selectedUrls: []
    property int closeCount: 0
    property int providerCalls: 0
    property var fixtureRows: [
        ["grande-mosquee-de-lyon", "Grande Mosquée de Lyon",
            "1 rue de la République", "Lyon", "69001"],
        ["mosquee-du-8e", "Mosquée du 8e", "2 avenue X", "Lyon 8e", "69008"],
        ["mosquee-paris", "Mosquée de Paris", "39 rue de Paris", "Paris", "75005"]
    ]

    // `tearDown()` n'est pas un hook du TestCase QML : sans `cleanup()`,
    // les panes et leurs timers survivraient d'un test à l'autre.
    function cleanup() {
        for (let i = created.length - 1; i >= 0; --i) {
            if (created[i]) created[i].destroy()
        }
        created = []
        calls = []
        selectedUrls = []
        closeCount = 0
        providerCalls = 0
    }

    function fakeTransport(url, onSuccess, onError, options) {
        const call = {
            url: url,
            options: options,
            settled: false,
            abort: function(reason) {
                if (call.settled) return
                call.settled = true
                const err = new Error(reason || "aborted")
                err.kind = reason || "aborted"
                onError(err)
            },
            resolve: function(text) {
                if (call.settled) return
                call.settled = true
                onSuccess({ status: 200, responseText: text })
            },
            fail: function(kind) {
                if (call.settled) return
                call.settled = true
                const err = new Error(kind)
                err.kind = kind
                onError(err)
            }
        }
        calls.push(call)
        return call
    }

    function provideFixture() {
        searchResultsTest.providerCalls += 1
        return searchResultsTest.fixtureRows
    }

    function createPane() {
        calls = []
        selectedUrls = []
        closeCount = 0
        providerCalls = 0
        const comp = Qt.createComponent("SearchPaneHost.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        // Taille EXPLICITE : sans elle l'hôte fait 0x0 (un Item créé sans
        // ancrage ne prend pas la taille de la fenêtre), la ColumnLayout donne
        // donc 0 px à `resultsList` et aucun delegate n'est cliquable.
        const host = comp.createObject(hostPanel.contentItem, { width: 600, height: 500 })
        verify(host !== null && host.pane !== null)
        created.push(host)
        const pane = host.pane
        pane.httpGet = fakeTransport
        pane.worldEntriesProvider = provideFixture
        pane.urlSelected.connect(function(url) { selectedUrls.push(url) })
        pane.closeRequested.connect(function() { closeCount += 1 })
        return pane
    }

    function setQuery(pane, text) {
        const field = findChild(pane, "searchField")
        verify(field !== null, "searchField doit être atteignable (objectName)")
        field.text = text
    }

    function waitFor(cond, what, ticks) {
        const max = ticks || 200
        for (let i = 0; i < max; ++i) {
            if (cond()) return
            wait(10)
        }
        verify(cond(), what)
    }

    function resultsListOf(pane) {
        const list = findChild(pane, "resultsList")
        verify(list !== null, "resultsList doit être atteignable (objectName)")
        return list
    }

    function delegateAt(list, i) {
        // Les delegates ListView sont instanciés au polish suivant.
        let delegate = null
        for (let k = 0; k < 100 && !delegate; ++k) {
            delegate = list.itemAtIndex(i)
            if (!delegate) wait(10)
        }
        verify(delegate !== null, "delegate " + i + " missing")
        return delegate
    }

    // Préconditions d'un clic de souris sur un delegate : le point visé (le
    // CENTRE de l'item) doit être dans le viewport de la liste, sinon
    // `mouseClick` ne peut pas atterrir et l'assertion d'URL échouerait pour une
    // raison de mise en page — pas pour la raison testée.
    function verifyDelegateIsClickable(list, delegate) {
        verify(delegate.width > 0 && delegate.height > 0,
            "le delegate doit avoir une taille (sinon le clic ne peut pas atterrir), w="
                + delegate.width + " h=" + delegate.height)
        verify(list.contentY === 0,
            "la liste ne doit pas être défilée pour que le delegate visé soit en tête, contentY="
                + list.contentY)
        verify(delegate.y >= 0 && delegate.y + delegate.height <= list.height,
            "le delegate doit être entièrement visible (y=" + delegate.y + " h=" + delegate.height
                + " list.height=" + list.height + ")")
    }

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

    // ── Chemin nominal ────────────────────────────────────────────────────
    function test_successful_local_search_populates_results_without_network() {
        const pane = createPane()
        setQuery(pane, "lyon")
        pane.performSearch()
        compare(calls.length, 0, "la recherche locale ne doit pas appeler le réseau")
        compare(providerCalls, 1, "l'index monde est chargé une seule fois")
        verify(pane.worldDataLoaded, "l'index monde doit être prêt après la recherche")
        compare(pane.statusText, "2 résultats", "le statut annonce le compte")
        compare(resultsListOf(pane).count, 2, "les résultats doivent être peints")
        const first = delegateAt(resultsListOf(pane), 0)
        compare(findChild(first, "resultNameLabel").text, "Grande Mosquée de Lyon")
        compare(findChild(first, "resultLocationLabel").text, "Lyon 69001")

        setQuery(pane, "paris")
        pane.performSearch()
        compare(providerCalls, 1, "une recherche suivante réutilise l'index déjà chargé")
        compare(resultsListOf(pane).count, 1)
        compare(pane.statusText, "1 résultat")
    }

    function test_empty_local_search_reports_no_result() {
        const pane = createPane()
        setQuery(pane, "zzzzzz")
        pane.performSearch()
        compare(providerCalls, 1)
        compare(resultsListOf(pane).count, 0, "aucun résultat ne peint rien")
        compare(pane.statusText, "Aucune mosquée trouvée")
    }

    // ── Recherche vivante au fil de la frappe ─────────────────────────────
    function test_typing_triggers_live_local_search_without_pressing_search() {
        const pane = createPane()
        pane.searchDebounceMs = 20
        setQuery(pane, "lyon")
        waitFor(function() {
            return pane.statusText === "2 résultats" && resultsListOf(pane).count === 2
        }, "résultats locaux sans clic ni Entrée")
        compare(calls.length, 0, "aucune requête réseau pour la recherche locale")
        compare(providerCalls, 1, "la carte monde est chargée une seule fois")
        compare(selectedUrls.length, 0, "taper ne sélectionne pas de mosquée")
        compare(pane.worldDataLoaded, true)
        setQuery(pane, "paris")
        waitFor(function() {
            return pane.statusText === "1 résultat" && resultsListOf(pane).count === 1
        }, "résultats mis à jour en tapant Paris")
        compare(providerCalls, 1, "l'index est réutilisé entre deux frappes")
        compare(calls.length, 0)
    }

    function test_rapid_typing_debounces_to_single_search() {
        const pane = createPane()
        pane.searchDebounceMs = 30
        setQuery(pane, "l")
        setQuery(pane, "ly")
        setQuery(pane, "lyo")
        setQuery(pane, "lyon")
        waitFor(function() {
            return pane.statusText === "2 résultats" && resultsListOf(pane).count === 2
        }, "la dernière frappe lance la recherche")
        compare(providerCalls, 1, "un seul chargement pour la rafale de frappes")
        compare(calls.length, 0)
        compare(selectedUrls.length, 0)
    }

    function test_live_short_input_clears_results_and_shows_hint() {
        const pane = createPane()
        pane.searchDebounceMs = 20
        setQuery(pane, "lyon")
        waitFor(function() { return resultsListOf(pane).count === 2 },
            "résultats Lyon affichés")
        setQuery(pane, "l")
        compare(resultsListOf(pane).count, 0, "un seul caractère efface les anciens résultats")
        compare(pane.statusText, "Saisis au moins 2 caractères")
        setQuery(pane, "")
        compare(resultsListOf(pane).count, 0)
        compare(pane.statusText, "", "champ vidé efface le statut")
    }

    function test_live_url_shaped_input_does_not_auto_select_or_close() {
        const pane = createPane()
        pane.searchDebounceMs = 20
        setQuery(pane, "https://mawaqit.net/fr/mosquee")
        wait(80)
        compare(selectedUrls.length, 0, "une URL tapée ne se sélectionne pas toute seule")
        compare(closeCount, 0, "le panneau reste ouvert pendant la saisie d'une URL")
        compare(providerCalls, 0)
        compare(calls.length, 0)
    }

    // ── Requête trop courte ───────────────────────────────────────────────
    function test_query_shorter_than_two_characters_is_refused_without_loading() {
        const pane = createPane()
        setQuery(pane, "l")
        pane.performSearch()
        compare(providerCalls, 0, "une saisie d'un seul caractère ne charge même pas l'index")
        compare(pane.statusText, "Saisis au moins 2 caractères")
        compare(resultsListOf(pane).count, 0)
        // Le seuil est bien 2 et pas 1 : deux caractères suffisent.
        setQuery(pane, "ly")
        pane.performSearch()
        compare(providerCalls, 1, "deux caractères lancent la recherche locale")
        compare(calls.length, 0)
    }

    // ── Requête non sûre (bidi override U+202E) ───────────────────────────
    function test_bidi_override_query_is_refused_without_loading() {
        const pane = createPane()
        setQuery(pane, "lyon-e\u202En")
        pane.performSearch()
        compare(providerCalls, 0, "une saisie en bidi ne doit pas charger l'index")
        compare(pane.statusText, "Caractères non autorisés dans la recherche")
        compare(selectedUrls.length, 0, "et ne doit produire aucune URL de mosquée")
    }

    // ── Requête en forme d'URL : canonique émise SANS recherche locale ────
    function test_url_shaped_query_emits_canonical_url_without_loading() {
        const pane = createPane()
        setQuery(pane, "https://mawaqit.net/fr/mosquee")
        pane.performSearch()
        compare(providerCalls, 0, "une URL ne doit jamais charger l'index monde")
        compare(calls.length, 0)
        compare(selectedUrls.length, 1, "l'URL doit être appliquée directement")
        compare(selectedUrls[0], "https://mawaqit.net/fr/mosquee")
        compare(closeCount, 1, "le panneau doit se refermer après sélection")
    }

    function test_url_without_scheme_gets_https_and_loses_www() {
        const pane = createPane()
        setQuery(pane, "www.mawaqit.net/fr/m/mosquee")
        pane.performSearch()
        compare(providerCalls, 0, "un nom d'hôte nu ne doit pas être cherché comme une mosquée")
        compare(calls.length, 0)
        compare(selectedUrls.length, 1, "l'URL doit être appliquée")
        compare(selectedUrls[0], "https://mawaqit.net/fr/m/mosquee",
            "https ajouté, www retiré, forme /m/ conservée")
    }

    function test_url_with_query_string_is_refused_without_selection() {
        const pane = createPane()
        setQuery(pane, "https://mawaqit.net/fr/mosquee?x=1")
        pane.performSearch()
        compare(providerCalls, 0)
        compare(calls.length, 0)
        compare(selectedUrls.length, 0, "une URL non canonique ne doit pas être appliquée")
        compare(pane.statusText, "URL invalide (doit être mawaqit.net)")
    }

    function test_mosque_name_containing_mawaqit_is_still_a_local_search() {
        // M3 : la forme d'URL ne vaut qu'en PRÉFIXE — un nom qui CONTIENT la
        // chaîne reste une recherche par nom.
        const pane = createPane()
        setQuery(pane, "assalam mawaqit net")
        pane.performSearch()
        compare(providerCalls, 1, "un nom de mosquée lance la recherche locale")
        compare(calls.length, 0, "la recherche locale ne fait aucun appel réseau")
        compare(selectedUrls.length, 0)
    }

    // ── Clic sur un résultat (T2) ──────────────────────────────────────────
    function test_clicking_a_result_emits_its_canonical_url_and_closes_the_pane() {
        const pane = createPane()
        setQuery(pane, "lyon")
        pane.performSearch()
        wait(20)
        const list = resultsListOf(pane)
        compare(list.count, 2, "les deux resultats doivent etre peints")
        const first = delegateAt(list, 0)
        verifyDelegateIsClickable(list, first)
        compare(findChild(first, "resultNameLabel").text, "Grande Mosquée de Lyon",
            "le delegate vise est bien le premier resultat")
        mouseClick(first)
        compare(selectedUrls.length, 1,
            "un clic doit selectionner exactement une mosquee, obtenu " + selectedUrls.length)
        compare(selectedUrls[0], "https://mawaqit.net/fr/grande-mosquee-de-lyon",
            "l'URL canonique se construit depuis le slug du delegate ET localeCode")
        compare(closeCount, 1, "le panneau doit se refermer apres selection")
        compare(calls.length, 0, "un clic ne doit pas emettre de requete reseau")
        verify(!pane.worldDataLoaded, "la fermeture purge l'index monde")
    }

    // Le delegate cliqué doit être LUI, pas le premier de la liste : c'est ce
    // qui distingue `resultsModel.get(index)` d'un `get(0)` codé en dur.
    function test_clicking_the_second_result_selects_that_mosquee_and_not_the_first() {
        const pane = createPane()
        setQuery(pane, "lyon")
        pane.performSearch()
        wait(20)
        const list = resultsListOf(pane)
        const second = delegateAt(list, 1)
        mouseClick(second)
        compare(selectedUrls.length, 1)
        compare(selectedUrls[0], "https://mawaqit.net/fr/mosquee-du-8e",
            "le slug doit venir du delegate clique, pas du premier resultat")
        compare(closeCount, 1, "le panneau doit se refermer apres selection")
    }

    // ── Boutons icône-seule du pane de recherche (T3) ───────────────────────
    function test_search_pane_every_icon_only_button_has_an_accessible_name() {
        const pane = createPane()
        pane.geoLocationEnabled = true
        wait(20)
        const iconOnly = []
        collectIconOnlyButtons(pane, iconOnly)
        verifyIconOnlyButtonsAreNamed(iconOnly, 2)
    }

    // ── Purge / rechargement paresseux ────────────────────────────────────
    function test_reset_state_purges_world_index_and_next_search_reloads() {
        const pane = createPane()
        setQuery(pane, "lyon")
        pane.performSearch()
        compare(providerCalls, 1)
        verify(pane.worldDataLoaded)
        compare(resultsListOf(pane).count, 2)

        pane.resetState()
        verify(!pane.worldDataLoaded, "resetState doit libérer l'index monde")
        compare(resultsListOf(pane).count, 0)
        compare(pane.statusText, "")

        setQuery(pane, "lyon")
        pane.performSearch()
        compare(providerCalls, 2, "une recherche après purge recharge l'index")
        verify(pane.worldDataLoaded)
    }

    function test_provider_failure_reports_unavailable_without_crash() {
        const pane = createPane()
        pane.worldEntriesProvider = function() { return null }
        setQuery(pane, "lyon")
        pane.performSearch()
        compare(resultsListOf(pane).count, 0)
        compare(pane.statusText, "Recherche locale indisponible")
        verify(!pane.worldDataLoaded)

        pane.worldEntriesProvider = function() { throw new Error("boom") }
        pane.performSearch()
        compare(resultsListOf(pane).count, 0)
        compare(pane.statusText, "Recherche locale indisponible")
        verify(!pane.worldDataLoaded)
    }

    // Le vrai fichier embarqué est chargé par défaut et couvre la mosquée de
    // Rueil-Malmaison (page vivante du widget) sans réseau.
    function test_real_bundled_world_data_finds_rueil_and_postal_code() {
        const pane = createPane()
        pane.worldEntriesProvider = null
        setQuery(pane, "Rueil")
        pane.performSearch()
        verify(pane.worldDataLoaded, "l'index monde embarqué doit se charger")
        compare(calls.length, 0, "aucun appel réseau pour la recherche locale")
        compare(pane.statusText, "1 résultat")
        const list = resultsListOf(pane)
        compare(list.count, 1)
        wait(20)
        const first = delegateAt(list, 0)
        compare(findChild(first, "resultNameLabel").text, "Mosquée de Rueil-Malmaison")
        compare(findChild(first, "resultLocationLabel").text, "Malmaison 92500")

        setQuery(pane, "92500")
        pane.performSearch()
        verify(list.count >= 1, "le code postal doit trouver au moins la mosquée")
        let foundRueil = false
        for (let i = 0; i < list.count; ++i) {
            const item = list.model.get(i)
            if (item && item.slug === "mosqueederueil") foundRueil = true
        }
        verify(foundRueil, "la recherche par code postal doit inclure Rueil-Malmaison")

        pane.resetState()
        verify(!pane.worldDataLoaded, "resetState purge l'index monde embarqué")
    }
}
