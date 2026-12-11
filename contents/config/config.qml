import QtQuick
import org.kde.plasma.configuration

ConfigModel {
    ConfigCategory {
        name: i18n("Général") // qmllint disable unqualified
        icon: "configure"
        source: "configMain.qml"
    }
}
