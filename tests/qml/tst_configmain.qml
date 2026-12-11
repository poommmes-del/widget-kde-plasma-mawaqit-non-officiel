import QtQuick 2.15
import QtQuick.Window
import QtTest 1.3

// T-5/MAJOR : les gardes `configMain` de resource-policy.test.mjs ne
// mesuraient rien. Elles vérifiaient la FORME du source (`mawaqit.net` y
// figure, `Logic.parseMawaqitUrl` y figure) et cherchaient la chaîne
// littérale `?\.*)?` qu'aucun regex QML ne produit — un garde de renommage
// faussement rassurant, pas une couverture. Trois régressions vérifiées
// passaient : remplacer le parseur strict par un `indexOf`, passer
// `visible: false` sur l'avertissement, réintroduire un
// RegularExpressionValidator mono-ligne.
//
// Ce fichier vérifie le COMPORTEMENT OBSERVABLE du formulaire : ce que
// l'utilisateur voit. Il remplace ces assertions de forme.
TestCase {
    name: "MawaqitConfigMain"
    when: windowShown

    Window {
        id: configWindow
        visible: true
        width: 480
        height: 640
    }

    property var created: []

    function cleanup() {
        for (let i = created.length - 1; i >= 0; --i) {
            if (created[i]) created[i].destroy()
        }
        created = []
    }

    function createConfigMain() {
        // configMain.qml ne dépend d'aucun `Plasmoid.*` : les six clés
        // exposées sont des `property alias cfg_*` pointant sur les champs.
        // Il suffit donc d'un hôte dont le fichier importe org.kde.plasma.core
        // pour que `i18n()` soit résolu par la chaîne de contextes (même
        // raison que SearchPaneHost.qml).
        const host = Qt.createQmlObject(
            'import QtQuick 2.15\nimport org.kde.plasma.core\nItem { width: 460; height: 620 }',
            this, "ConfigHost")
        verify(host !== null, "hôte à contexte Plasma requis pour i18n()")
        host.parent = configWindow.contentItem
        const component = Qt.createComponent("../../contents/ui/configMain.qml")
        compare(component.status, Component.Ready, component.errorString())
        const cfg = component.createObject(host, {})
        verify(cfg !== null, "configMain doit s'instancier hors plasmoid")
        created.push(host)
        wait(20)
        return cfg
    }

    function childOf(cfg, name) {
        const node = findChild(cfg, name)
        verify(node !== null, "objectName attendu dans configMain : " + name)
        return node
    }

    function setUrl(cfg, text) {
        childOf(cfg, "urlField").text = text
        wait(20)
    }

    // Le point de friction réel de la saisie utilisateur : l'avertissement
    // doit suivre EXACTEMENT ce que le parseur unique accepte.
    function test_http_scheme_is_flagged_as_invalid() {
        const cfg = createConfigMain()
        setUrl(cfg, "http://mawaqit.net/fr/mosquee")
        verify(childOf(cfg, "urlWarning").visible,
            "le schéma http doit déclencher l'avertissement (F-06 : https obligatoire)")
    }

    function test_documented_https_url_hides_the_warning() {
        const cfg = createConfigMain()
        setUrl(cfg, "https://mawaqit.net/fr/mosquee")
        verify(!childOf(cfg, "urlWarning").visible,
            "l'URL documentée /<lang>/<slug> ne doit pas être signalée")
    }

    function test_documented_mobile_https_url_hides_the_warning() {
        const cfg = createConfigMain()
        setUrl(cfg, "https://mawaqit.net/fr/m/mosquee")
        verify(!childOf(cfg, "urlWarning").visible,
            "la forme /<lang>/m/<slug> est documentée : pas d'avertissement")
        setUrl(cfg, "https://www.mawaqit.net/fr/mosquee")
        verify(!childOf(cfg, "urlWarning").visible, "le www est accepté et normalisé")
    }

    function test_extra_path_segment_is_flagged_as_invalid() {
        const cfg = createConfigMain()
        // `/fr/mosquee/extra` donne 4 segments dont le 3e n'est pas "m" : le
        // parseur le REFUSE (rien de plus ne doit suivre le slug). Un chemin
        // supplémentaire n'est pas une URL mawaqit — l'avertissement doit donc
        // être visible, et non caché.
        setUrl(cfg, "https://mawaqit.net/fr/mosquee/extra")
        verify(childOf(cfg, "urlWarning").visible,
            "un segment de chemin supplémentaire n'est pas une URL mawaqit : il doit être signalé")
    }

    function test_foreign_host_is_flagged_as_invalid() {
        const cfg = createConfigMain()
        setUrl(cfg, "https://example.com/fr/mosquee")
        verify(childOf(cfg, "urlWarning").visible,
            "un hôte étranger n'est pas une mosquée mawaqit")
    }

    function test_empty_url_hides_the_warning() {
        const cfg = createConfigMain()
        setUrl(cfg, "")
        verify(!childOf(cfg, "urlWarning").visible,
            "un champ vide ne doit pas crier à l'utilisateur")
    }

    // F-06 : l'avertissement est NON bloquant. Un QQuickValidator REJETTE la
    // frappe (il ne la nettoie pas), donc une URL valide saisie avec une
    // lettre de trop au milieu se retrouverait tronquée — et la validation
    // inline n'aurait jamais de raison à afficher.
    function test_url_field_carries_no_validator_so_input_is_never_rejected() {
        const cfg = createConfigMain()
        const field = childOf(cfg, "urlField")
        compare(field.validator, null,
            "le champ URL ne doit porter AUCUN validator : F-06 est un avertissement, pas un rejet")
        // Saisie d'abord refusée par le validateur mono-ligne historique :
        // la chaîne complète doit être conservée telle quelle.
        setUrl(cfg, "http://mawaqit.net/fr/mosquee?x=1#y")
        compare(childOf(cfg, "urlField").text, "http://mawaqit.net/fr/mosquee?x=1#y",
            "la saisie complète doit être conservée caractère par caractère")
        verify(childOf(cfg, "urlWarning").visible,
            "…et le motif de rejet est signalé par l'avertissement, pas avalé")
    }

    function test_url_locale_field_carries_no_validator_either() {
        const cfg = createConfigMain()
        const field = childOf(cfg, "urlLocaleField")
        compare(field.validator, null,
            "aucun validateur sur la langue URL : une valeur stockée valide mais "
                + "non conforme était silencieusement tronquée à la première édition")
        field.text = "fr-FR"
        compare(cfg.cfg_urlLocale, "fr-FR",
            "configuredLocale() normalise en aval, le champ ne doit rien rejeter")
    }

    // m-41 : la clé s'appelle `urlLocale` des deux côtés (main.xml déclare
    // l'<entry>, configMain expose `cfg_urlLocale`). Un alias renommé d'un
    // seul côté orphelinerait la valeur stockée.
    function test_url_locale_alias_writes_the_language_field_not_the_url_field() {
        const cfg = createConfigMain()
        const localeField = childOf(cfg, "urlLocaleField")
        cfg.cfg_urlLocale = "ar"
        compare(localeField.text, "ar", "cfg_urlLocale doit écrire dans le champ Langue URL")
        compare(cfg.cfg_urlLocale, "ar", "l'alias doit se relire")
        compare(childOf(cfg, "urlField").text, "",
            "l'alias langue ne doit surtout pas écrire dans le champ URL")
    }

    function test_target_url_alias_writes_the_url_field() {
        const cfg = createConfigMain()
        cfg.cfg_targetUrl = "https://mawaqit.net/fr/mosquee"
        wait(20)
        compare(childOf(cfg, "urlField").text, "https://mawaqit.net/fr/mosquee")
        verify(!childOf(cfg, "urlWarning").visible)
    }
}
