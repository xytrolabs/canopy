pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    id: root

    property string source: "auto"
    property string canopyPath: ""
    property string family: ""
    property string monoFamily: ""
    property string displayFamily: ""
    property int weight: Font.Normal
    property real scale: 1.0

    property var canopy: null
    readonly property bool canopyAvailable: canopy !== null
    readonly property bool followingCanopy: source === "auto" && canopyAvailable

    readonly property string fontFamily: {
        if (followingCanopy)
            return canopy.fontFamily || Fonts.sans;
        if (source === "system")
            return Fonts.system;
        return family || Fonts.sans;
    }
    readonly property string monoFontFamily: {
        if (followingCanopy)
            return canopy.monoFontFamily || Fonts.mono;
        if (source === "system")
            return Fonts.systemMono;
        return monoFamily || Fonts.mono;
    }
    readonly property string displayFontFamily: {
        if (followingCanopy)
            return canopy.displayFontFamily || Fonts.display;
        if (source === "system")
            return Fonts.display;
        return displayFamily || Fonts.display;
    }
    readonly property int fontWeight: followingCanopy ? (canopy.fontWeight ?? Font.Normal) : weight
    readonly property real fontScale: followingCanopy ? (canopy.fontScale || 1.0) : scale

    FileView {
        id: canopyView
        path: root.source === "auto" ? root.canopyPath : ""
        blockLoading: false
        watchChanges: true
        printErrors: false

        onLoaded: {
            try {
                root.canopy = JSON.parse(canopyView.text()) || null;
            } catch (e) {
                root.canopy = null;
            }
        }
        onFileChanged: canopyView.reload()
        onLoadFailed: root.canopy = null
    }
}
