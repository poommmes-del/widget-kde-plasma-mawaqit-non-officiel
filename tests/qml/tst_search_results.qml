import QtQuick 2.15
import QtTest 1.3
import QtQuick.Window

// T-7/MAJOR : le CHEMIN NOMINAL de la recherche n'était pas testé du tout.
// Toute la suite QML ne faisait que trois resolve() (tableau vide,
// `{"success":false}`, `{"city":"Lyon"}`) et n'affirmait ni que le modèle de
// résultats se peuple, ni le statut « N résultat(s) », ni que le clic sur un
// résultat construit l'URL canonique. Quatre mutants y survivaient :
// `query.length < 2` → `< 0`, `!isSafeSearchInput(q)` → `if (false)`,
// `looksLikeUrl = …` → `false`, et la garde de seq périmé sur le succès.
//
// Le transport est injecté via `httpGet` (même seam que
// tst_search_pane.qml) : les faux handles reproduisent le contrat net.js.
TestCase {
    name: "MawaqitSearchResults"
    when: windowShown

    Window { id: hostPanel; visible: true; width: 600; height: 500 }

    property var created: []
    property var calls: []
    property var selectedUrls: []
    property int closeCount: 0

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
            // Réponse TARD, après l'abandon. net.js garantit un settlement
            // unique, mais la garde `seq` du pane est sa DEUXIÈME ligne de
            // défense contre un transport qui répond en retard : c'est elle
            // qu'on proves ici, pas le settlement unique de net.js.
            lateResolve: function(text) {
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

    function createPane() {
        calls = []
        selectedUrls = []
        closeCount = 0
        const comp = Qt.createComponent("SearchPaneHost.qml")
        compare(comp.status, Component.Ready, comp.errorString())
        // Taille EXPLICITE : sans elle l'hôte fait 0x0 (un Item créé sans
        // ancrage ne prend pas la taille de la fenêtre), la ColumnLayout donne
        // donc 0 px à `resultsList` et aucun delegate n'est cliquable — le clic
        // réel des tests de clic ne pourrait pas atterrir. Le pane est ici
        // dimensionné comme en production.
        const host = comp.createObject(hostPanel.contentItem, { width: 600, height: 500 })
        verify(host !== null && host.pane !== null)
        created.push(host)
        const pane = host.pane
        pane.httpGet = fakeTransport
        pane.urlSelected.connect(function(url) { selectedUrls.push(url) })
        pane.closeRequested.connect(function() { closeCount += 1 })
        return pane
    }

    function setQuery(pane, text) {
        const field = findChild(pane, "searchField")
        verify(field !== null, "searchField doit être atteignable (objectName)")
        field.text = text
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
    // raison de mise en page — pas pour la raison testée. En les vérifiant, un
    // clic qui n'atterrit pas devient un ÉCHEC DIAGNOSTIQUÉ au lieu d'un
    // inexplicable « l'URL attendue n'est pas arrivée ».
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

    // T3 : helper générique (même implémentation que tst_headerbar.qml, avec la
    // garde sur le faux positif de QtQuick.Controls). Un `Button` icône-seule
    // construit en interne un `IconLabel` qui a lui aussi `icon` ET `text` vide
    // mais AUCUN nom accessible : descendre dans un bouton déjà collecté le
    // ferait passer pour un bouton muet. C'est le GESTE qui doit porter un nom,
    // pas son pictogramme interne.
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
    function test_successful_search_populates_results_status_and_retry_budget() {
        const pane = createPane()
        // Budget de retry déjà entamé : un succès doit le remettre à zéro,
        // sinon chaque recherche réussie saute des essais au réseau suivant.
        pane.retryHelper.attempt = 2
        setQuery(pane, "lyon")
        pane.performSearch()
        compare(calls.length, 1, "une recherche doit émettre exactement une requête")
        verify(calls[0].url.indexOf("/api/2.0/mosque/search?word=lyon") > 0,
            "URL de recherche attendue, obtenu " + calls[0].url)
        compare(pane.statusText, "Recherche…", "statut pendant le vol")
        compare(resultsListOf(pane).count, 0, "rien n'est peint avant la réponse")
        calls[0].resolve(JSON.stringify([
            { name: "Grande Mosquée de Lyon", slug: "grande-mosquee-de-lyon", localisation: "Lyon" }
        ]))
        wait(20)
        compare(resultsListOf(pane).count, 1, "le résultat doit être peint")
        compare(pane.statusText, "1 résultat", "le statut annonce le compte")
        compare(pane.retryHelper.attempt, 0, "un succès doit remettre le budget de retry à zéro")
        verify(pane.searchRequest === null, "le handle doit être libéré au succès")
        const name = findChild(delegateAt(resultsListOf(pane), 0), "resultNameLabel")
        verify(name !== null, "le libellé du résultat doit être ancré par objectName")
        compare(name.text, "Grande Mosquée de Lyon")
    }

    function test_empty_response_reports_no_result_and_keeps_retry_budget() {
        const pane = createPane()
        pane.retryHelper.attempt = 1
        setQuery(pane, "zzzzzz")
        pane.performSearch()
        calls[0].resolve("[]")
        wait(20)
        compare(resultsListOf(pane).count, 0, "un tableau vide ne peint rien")
        compare(pane.statusText, "Aucune mosquée trouvée")
        compare(pane.retryHelper.attempt, 1,
            "aucun résultat n'est un échec TERMINAL : le budget de retry ne doit pas être rendu")
    }

    // ── Requête trop courte ───────────────────────────────────────────────
    function test_query_shorter_than_two_characters_is_refused_without_request() {
        const pane = createPane()
        setQuery(pane, "l")
        pane.performSearch()
        compare(calls.length, 0, "une saisie d'un seul caractère ne doit PAS atteindre le réseau")
        compare(pane.statusText, "Saisis au moins 2 caractères")
        compare(resultsListOf(pane).count, 0)
        // Le seuil est bien 2 et pas 1 : deux caractères suffisent.
        setQuery(pane, "ly")
        pane.performSearch()
        compare(calls.length, 1, "deux caractères doivent suffire à lancer la recherche")
    }

    // ── Requête non sûre (bidi override U+202E) ───────────────────────────
    function test_bidi_override_query_is_refused_without_request() {
        const pane = createPane()
        // U+202E inverse l'affichage : un nom bricolé trace une AUTRE mosquée
        // comme propriétaire. Le refus doit être ici, à la source, avant tout
        // aller-retour réseau.
        setQuery(pane, "lyon-e\u202En")
        pane.performSearch()
        compare(calls.length, 0, "une saisie en bidi override ne doit PAS atteindre le réseau")
        compare(pane.statusText, "Caractères non autorisés dans la recherche")
        compare(selectedUrls.length, 0, "et ne doit produire aucune URL de mosquée")
    }

    // ── Requête en forme d'URL : canonique émise SANS appel réseau ────────
    function test_url_shaped_query_emits_canonical_url_without_request() {
        const pane = createPane()
        setQuery(pane, "https://mawaqit.net/fr/mosquee")
        pane.performSearch()
        compare(calls.length, 0, "une URL ne doit JAMAIS être envoyée à l'API de recherche")
        compare(selectedUrls.length, 1, "l'URL doit être appliquée directement")
        compare(selectedUrls[0], "https://mawaqit.net/fr/mosquee")
        compare(closeCount, 1, "le panneau doit se refermer après sélection")
    }

    function test_url_without_scheme_gets_https_and_loses_www() {
        const pane = createPane()
        setQuery(pane, "www.mawaqit.net/fr/m/mosquee")
        pane.performSearch()
        compare(calls.length, 0, "un nom d'hôte nu ne doit pas être cherché comme une mosquée")
        compare(selectedUrls.length, 1, "l'URL doit être appliquée")
        compare(selectedUrls[0], "https://mawaqit.net/fr/m/mosquee",
            "https ajouté, www retiré, forme /m/ conservée")
    }

    function test_url_with_query_string_is_refused_without_selection() {
        const pane = createPane()
        setQuery(pane, "https://mawaqit.net/fr/mosquee?x=1")
        pane.performSearch()
        compare(calls.length, 0, "une URL ne doit jamais atteindre l'API de recherche")
        compare(selectedUrls.length, 0, "une URL non canonique ne doit pas être appliquée")
        compare(pane.statusText, "URL invalide (doit être mawaqit.net)")
    }

    function test_mosque_name_containing_mawaqit_is_still_a_search() {
        // M3 : la forme d'URL ne vaut qu'en PRÉFIXE — un nom qui CONTIENT la
        // chaîne reste une recherche par nom.
        const pane = createPane()
        setQuery(pane, "assalam mawaqit net")
        pane.performSearch()
        compare(calls.length, 1, "un nom de mosquée est une recherche, pas une URL")
        compare(selectedUrls.length, 0)
    }

    // ── Clic sur un résultat (T2) ──────────────────────────────────────────
    // SEUL clic de la suite : tous les autres tests passe par performSearch()
    // et n'exercent que le chemin URL-shaped. Le `onClicked` du delegate
    // (MosqueSearchPane.qml:399) est le SEUL endroit du dépôt où le slug d'un
    // résultat distant devient une URL : sans ce test, un `get(0)`, un
    // `localeCode` en dur ou un `closeRequested()` supprimé survivait.
    //
    // Pourquoi c'est stable : le clic est un VRAI mouseClick (press+release au
    // centre du delegate) sur une vue dans une fenêtre visible — même mécanisme
    // que le clic du bouton rafraîchir en tst_headerbar. Le delegate visé est
    // en tête d'une liste de 2 résultats dans une fenêtre 600x500 : il est donc
    // entièrement dans le viewport, et verifyDelegateIsClickable() le prouve
    // AVANT le clic. Un clic qui n'atterrirait pas fait échouer le test (les
    // URL resteraient vides), il ne le fait jamais passer à vide.
    function test_clicking_a_result_emits_its_canonical_url_and_closes_the_pane() {
        const pane = createPane()
        setQuery(pane, "lyon")
        pane.performSearch()
        calls[0].resolve(JSON.stringify([
            { name: "Grande Mosquee de Lyon", slug: "grande-mosquee-de-lyon", localisation: "Lyon" },
            { name: "Mosquee du 8e", slug: "mosquee-du-8e", localisation: "Lyon 8e" }
        ]))
        wait(20)
        const list = resultsListOf(pane)
        compare(list.count, 2, "les deux resultats doivent etre peints")
        const first = delegateAt(list, 0)
        verifyDelegateIsClickable(list, first)
        compare(findChild(first, "resultNameLabel").text, "Grande Mosquee de Lyon",
            "le delegate vise est bien le premier resultat")
        mouseClick(first)
        compare(selectedUrls.length, 1,
            "un clic doit selectionner exactement une mosquee, obtenu " + selectedUrls.length)
        compare(selectedUrls[0], "https://mawaqit.net/fr/grande-mosquee-de-lyon",
            "l'URL canonique se construit depuis le slug du delegate ET localeCode")
        compare(closeCount, 1, "le panneau doit se refermer apres selection")
        // Le clic ne doit pas relancer de recherche ni laisser de requête en vol.
        compare(calls.length, 1, "un clic ne doit pas emettre de requete reseau")
    }

    // Le delegate cliqué doit être LUI, pas le premier de la liste : c'est ce
    // qui distingue `resultsModel.get(index)` d'un `get(0)` codé en dur.
    function test_clicking_the_second_result_selects_that_mosquee_and_not_the_first() {
        const pane = createPane()
        setQuery(pane, "lyon")
        pane.performSearch()
        calls[0].resolve(JSON.stringify([
            { name: "Grande Mosquee de Lyon", slug: "grande-mosquee-de-lyon", localisation: "Lyon" },
            { name: "Mosquee du 8e", slug: "mosquee-du-8e", localisation: "Lyon 8e" }
        ]))
        wait(20)
        const list = resultsListOf(pane)
        const second = delegateAt(list, 1)
        verifyDelegateIsClickable(list, second)
        compare(findChild(second, "resultNameLabel").text, "Mosquee du 8e",
            "le delegate vise est bien le second resultat")
        mouseClick(second)
        compare(selectedUrls.length, 1)
        compare(selectedUrls[0], "https://mawaqit.net/fr/mosquee-du-8e",
            "le slug doit venir du delegate clique, pas du premier resultat")
        compare(closeCount, 1, "le panneau doit se refermer apres selection")
    }

    // ── Boutons icône-seule du pane de recherche (T3) ───────────────────────
    // Le balayage a11y de tst_headerbar.qml ne voyait que l'en-tête : le pane
    // de recherche expose lui aussi deux boutons icône-seule (géoloc + fermeture),
    // dont celui de la géoloc n'apparaît qu'en opt-in (F-05). Plancher = 2 : sans
    // lui, un balayage qui ne trouverait rien (vue mal instanciée) passerait à
    // vide. On ne borne PAS le nombre PAR LE HAUT : un troisième bouton
    // icône-seule légitime ferait échouer ce test pour une bonne raison.
    function test_search_pane_every_icon_only_button_has_an_accessible_name() {
        const pane = createPane()
        pane.geoLocationEnabled = true
        wait(20)
        const iconOnly = []
        collectIconOnlyButtons(pane, iconOnly)
        verifyIconOnlyButtonsAreNamed(iconOnly, 2)
    }

    // ── Garde de seq périmé ───────────────────────────────────────────────
    function test_late_success_from_superseded_request_is_discarded() {
        const pane = createPane()
        setQuery(pane, "lyon")
        pane.performSearch()
        const stale = calls[0]
        setQuery(pane, "villeurbanne")
        pane.performSearch()
        compare(calls.length, 2, "la nouvelle recherche annule la précédente")
        calls[1].resolve(JSON.stringify([
            { name: "Villeurbanne centre", slug: "villeurbanne-centre", localisation: "69" },
            { name: "Villeurbanne est", slug: "villeurbanne-est", localisation: "69" }
        ]))
        wait(20)
        compare(resultsListOf(pane).count, 2, "la réponse courante doit être peinte")
        // Réponse tardive de la requête abandonnée : elle ne doit ni
        // s'ajouter au modèle, ni régresser le statut.
        stale.lateResolve(JSON.stringify([
            { name: "Lyon 8e obsolete", slug: "lyon-8e-obsolete", localisation: "69" }
        ]))
        wait(20)
        compare(resultsListOf(pane).count, 2,
            "une réponse périmée ne doit pas s'ajouter au modèle courant")
        compare(pane.statusText, "2 résultats",
            "une réponse périmée ne doit pas régresser le statut")
        const first = findChild(delegateAt(resultsListOf(pane), 0), "resultNameLabel")
        compare(first.text, "Villeurbanne centre",
            "le modèle courant ne doit pas être écrasé par la réponse périmée")
    }
}
