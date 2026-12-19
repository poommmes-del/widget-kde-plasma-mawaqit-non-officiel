import QtQml
import "../code/mosqueWorldData.js" as WorldData

QtObject {
    readonly property var entries: WorldData.entries()
}
