import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQml
import org.kde.kirigami as Kirigami

Kirigami.FormLayout {
    id: configRoot

    property alias cfg_targetUrl: urlField.text
    property alias cfg_uiLocale: localeField.text
    property alias cfg_enableHtmlFallback: htmlFallbackCheck.checked
    property alias cfg_enableWeather: weatherCheck.checked
    property alias cfg_enableNotifications: notifCheck.checked
    property alias cfg_enableSound: soundCheck.checked
    property alias cfg_enableGeoLocation: geoCheck.checked

    TextField {
        id: urlField
        Kirigami.FormData.label: i18n("URL de la mosquée:")
        placeholderText: "https://mawaqit.net/fr/mosqueederueil"
        Layout.fillWidth: true
        validator: RegularExpressionValidator {
            regularExpression: /^https:\/\/(?:www\.)?mawaqit\.net\/[A-Za-z]{2}\/[^/?#]+\/?$/i
        }
    }

    TextField {
        id: localeField
        Kirigami.FormData.label: i18n("Langue URL:")
        placeholderText: "fr"
        Layout.fillWidth: true
        validator: RegularExpressionValidator {
            regularExpression: /^[a-z]{2}$/
        }
    }

    CheckBox {
        id: htmlFallbackCheck
        Kirigami.FormData.label: i18n("Secours HTML:")
        text: i18n("Activer le fallback HTML si l'API échoue")
    }

    CheckBox {
        id: weatherCheck
        Kirigami.FormData.label: i18n("Météo:")
        text: i18n("Activer la météo")
    }

    CheckBox {
        id: notifCheck
        Kirigami.FormData.label: i18n("Notification:")
        text: i18n("Afficher une notification au début de chaque prière")
    }

    CheckBox {
        id: soundCheck
        Kirigami.FormData.label: i18n("Son:")
        text: i18n("Jouer un bip au début de chaque prière")
    }

    CheckBox {
        id: geoCheck
        Kirigami.FormData.label: i18n("Géolocalisation:")
        text: i18n("Autoriser la géoloc IP pour la recherche de mosquée")
    }
}
