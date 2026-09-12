import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQml
import org.kde.kirigami as Kirigami
import "logic.js" as Logic

Kirigami.FormLayout {
    id: configRoot

    property alias cfg_targetUrl: urlField.text
    property alias cfg_uiLocale: localeField.text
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
        Kirigami.FormData.label: i18n("URL de la mosquée:") // qmllint disable unqualified
        placeholderText: "https://mawaqit.net/fr/mosqueederueil"
        Layout.fillWidth: true
    }

    Kirigami.InlineMessage {
        visible: urlField.text.length > 0 && !Logic.parseMawaqitUrl(urlField.text)
        type: Kirigami.MessageType.Warning
        text: i18n("URL invalide — attendu https://mawaqit.net/<lang>/[m/]<mosquée>") // qmllint disable unqualified
        Layout.fillWidth: true
    }

    TextField {
        id: localeField
        Kirigami.FormData.label: i18n("Langue URL:") // qmllint disable unqualified
        placeholderText: "fr"
        Layout.fillWidth: true
        validator: RegularExpressionValidator {
            regularExpression: /^[a-z]{2}$/
        }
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
}
