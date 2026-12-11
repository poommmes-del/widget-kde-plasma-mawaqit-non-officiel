import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQml
import org.kde.kirigami as Kirigami
import "logic.js" as Logic

Kirigami.FormLayout {
    id: configRoot

    property alias cfg_targetUrl: urlField.text
    // m-41 : la clé s'appelle désormais `urlLocale` et non `uiLocale`,
    // parce que c'est le segment de langue du CHEMIN URL, pas la locale de
    // l'UI (l'interface est en français, sans i18n). Le renommage porte sur
    // les DEUX faces obligatoires de la même main de main : Plasma dérive la
    // clé KConfig de l'alias (`cfg_<nom>`) ET contents/config/main.xml déclare
    // l'<entry> — renommer l'un sans l'autre orphelinerait la valeur stockée
    // et réinitialiserait la langue au défaut. C'est fait ici : `urlLocale`
    // dans main.xml, `cfg_urlLocale` ici, `settings.urlLocale` dans
    // MawaqitBackend.configuredLocale(). Aucune valeur `uiLocale` n'a jamais
    // été publiée (widget en 0.1.0, non distribué) → pas de migration.
    property alias cfg_urlLocale: localeField.text
    property alias cfg_enableHtmlFallback: htmlFallbackCheck.checked
    property alias cfg_enableWeather: weatherCheck.checked
    property alias cfg_enableNotifications: notifCheck.checked
    property alias cfg_enableSound: soundCheck.checked
    property alias cfg_enableGeoLocation: geoCheck.checked

    // F-06 : plus de RegularExpressionValidator (le regex local refusait le
    // format documenté /<lang>/m/<slug> et dupliquait la validation). Le
    // champ accepte toute saisie ; la validation stricte vient du parseur
    // unique Logic.parseMawaqitUrl et l'avertissement inline prévient avant
    // même l'Apply (le fetcher affiche « URL invalide » en secours).
    TextField {
        id: urlField
        objectName: "urlField"
        Kirigami.FormData.label: i18n("URL de la mosquée:") // qmllint disable unqualified
        placeholderText: "https://mawaqit.net/fr/mosqueederueil"
        Layout.fillWidth: true
    }

    Kirigami.InlineMessage {
        objectName: "urlWarning"
        // `.trim()` obligatoire : `parseMawaqitUrl` fait `raw.trim()` puis
        // rejette la chaîne vide, donc une saisie composée uniquement
        // d'espaces est refusée par le parseur — mais `length > 0` la disait
        // « remplie » et l'avertissement rouge restait affiché après avoir
        // tout effacé (l'utilisateur efface, l'avertissement reste, il
        // conclude à une URL invalide).
        visible: urlField.text.trim().length > 0 && !Logic.parseMawaqitUrl(urlField.text)
        type: Kirigami.MessageType.Warning
        text: i18n("URL invalide — attendu https://mawaqit.net/<lang>/[m/]<mosquée>") // qmllint disable unqualified
        Layout.fillWidth: true
    }

    TextField {
        id: localeField
        objectName: "urlLocaleField"
        // m-41 : ce n'est PAS la locale de l'UI (toute l'interface est en
        // français codé en dur, sans .po ni infrastructure i18n) mais le
        // segment de langue du CHEMIN URL. `configuredLocale()` en est la
        // lecture.
        Kirigami.FormData.label: i18n("Langue URL:") // qmllint disable unqualified
        placeholderText: "fr"
        Layout.fillWidth: true
        // Plus de RegularExpressionValidator /^[a-z]{2}$/ : QQuickValidator
        // REJETTE l'entrée, il ne la nettoie pas — une valeur stockée valide
        // mais non conforme ("fra", "FR", "fr-FR") était silencieusement
        // tronquée à la première édition. Même raison que le champ URL, où
        // resource-policy.test.mjs a déjà fait supprimer le validateur
        // local. configuredLocale() normalise en aval.
    }

    // UI-22 : feedback immédiat — configuredLocale() retombe sur « fr »
    // en silence pour tout code non conforme à 2 lettres.
    Kirigami.InlineMessage {
        objectName: "localeWarning"
        visible: localeField.text.trim().length > 0 && !/^[a-z]{2}$/i.test(localeField.text.trim())
        type: Kirigami.MessageType.Warning
        text: i18n("Code de langue invalide — 2 lettres attendues (ex. « fr »), sinon « fr » sera utilisé") // qmllint disable unqualified
        Layout.fillWidth: true
    }

    CheckBox {
        id: htmlFallbackCheck
        Kirigami.FormData.label: i18n("Secours HTML:") // qmllint disable unqualified
        text: i18n("Activer le fallback HTML si l'API échoue") // qmllint disable unqualified
    }

    CheckBox {
        id: weatherCheck
        Kirigami.FormData.label: i18n("Météo:") // qmllint disable unqualified
        text: i18n("Activer la météo") // qmllint disable unqualified
    }

    CheckBox {
        id: notifCheck
        Kirigami.FormData.label: i18n("Notification:") // qmllint disable unqualified
        text: i18n("Afficher une notification au début de chaque prière") // qmllint disable unqualified
    }

    CheckBox {
        id: soundCheck
        Kirigami.FormData.label: i18n("Son:") // qmllint disable unqualified
        text: i18n("Jouer un bip au début de chaque prière") // qmllint disable unqualified
    }

    CheckBox {
        id: geoCheck
        Kirigami.FormData.label: i18n("Géolocalisation:") // qmllint disable unqualified
        text: i18n("Autoriser la géoloc IP pour la recherche de mosquée") // qmllint disable unqualified
    }

    // NET-04 : divulgation des destinataires tiers tant que l'opt-in est
    // actif (l'IP part à ipwho.is/ipapi.co, la ville obtenue à mawaqit.net).
    Kirigami.InlineMessage {
        objectName: "geoWarning"
        visible: geoCheck.checked
        type: Kirigami.MessageType.Information
        text: i18n("Ton adresse IP est envoyée aux tiers ipwho.is et ipapi.co pour la géolocalisation, puis la ville obtenue est recherchée sur mawaqit.net. Désactive l'option pour arrêter immédiatement tout envoi.") // qmllint disable unqualified
        Layout.fillWidth: true
    }
}
