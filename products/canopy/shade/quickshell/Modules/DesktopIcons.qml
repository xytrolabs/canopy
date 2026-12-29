pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Common
import qs.DCommon.Common as DCommon
import qs.DCommon.FileBrowser
import qs.DCommon.Widgets
import qs.Services

// The files and folders in the Desktop folder, drawn on the desktop itself.
//
// A layer-shell surface is per output, not per workspace: one surface on the
// background layer is visible on every workspace the output shows. Binding it to
// one workspace is therefore the compositor's job, through a [[layer_rule]] with
// match.workspace that MahoganyService writes when the setting changes. The
// surface stays mapped and keeps its buffer; only its scene node is toggled, so
// a workspace switch costs no configure and no re-arrange.
//
// The surface is sized to the grid rather than to the output, so the empty
// desktop around it is still the wallpaper's: right-click there opens the
// desktop menu, and nothing here has to build an input mask.
Variants {
    id: root

    model: SettingsData.desktopIconsEnabled ? ShellLayout.realScreens : []

    delegate: PanelWindow {
        id: iconsWindow

        required property var modelData
        readonly property var screen: modelData

        readonly property string desktopPath: {
            const dirs = FilesService.userDirs || [];
            const found = dirs.find(dir => dir.key === "desktop");
            if (found && found.path)
                return found.path;
            return (Quickshell.env("HOME") || "") + "/Desktop";
        }

        readonly property int cellWidth: 96
        readonly property int cellHeight: 104
        readonly property int margin: Theme.spacingL
        readonly property int columns: Math.max(1, Math.floor((screen.width - margin * 2) / cellWidth))
        readonly property int rows: Math.max(1, Math.ceil(icons.count / columns))
        // The bar sits on the background layer's sibling, so the grid starts below it
        // rather than under it.
        readonly property real barOffset: {
            const bar = SettingsData.getPrimaryBarConfig();
            if (!bar || bar.position !== SettingsData.Position.Top)
                return 0;
            return Theme.barThickness(bar.innerPadding ?? SettingsData.barInnerPaddingDefault, screen.scale);
        }

        screen: screen
        color: "transparent"

        WlrLayershell.namespace: "canopy:desktop-icons"
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        anchors {
            left: true
            top: true
        }

        WlrLayershell.margins {
            left: margin
            top: margin + barOffset
        }

        implicitWidth: columns * cellWidth
        implicitHeight: rows * cellHeight

        visible: icons.count > 0

        DirectoryModel {
            id: directory

            path: iconsWindow.desktopPath
            includeHidden: false
            dirsFirst: true
            sortKey: "name"
            thumbnailsEnabled: true
        }

        Repeater {
            id: icons

            model: directory.entries

            delegate: Item {
                id: cell

                required property var modelData
                required property int index

                readonly property string entryPath: modelData.path ?? ""
                readonly property bool isDir: modelData.isDir === true
                readonly property string entryName: modelData.displayName || modelData.name || ""
                readonly property bool isDesktopEntry: !isDir && (modelData.mime === "application/x-desktop" || entryPath.endsWith(".desktop"))

                x: (index % iconsWindow.columns) * iconsWindow.cellWidth
                y: Math.floor(index / iconsWindow.columns) * iconsWindow.cellHeight
                width: iconsWindow.cellWidth
                height: iconsWindow.cellHeight

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 2
                    radius: DCommon.Style.cornerRadiusM
                    color: DCommon.Style.primary
                    opacity: cellMouse.containsMouse ? 0.12 : 0

                    Behavior on opacity {
                        NumberAnimation {
                            duration: DCommon.Anims.durShort
                        }
                    }
                }

                FileIcon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: Theme.spacingS
                    iconName: cell.modelData.iconName || ""
                    thumbnail: cell.modelData.thumbnail || ""
                    size: 48
                }

                StyledText {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: Theme.spacingS + 48 + Theme.spacingXS
                    width: parent.width - Theme.spacingS
                    text: cell.entryName
                    color: DCommon.Style.surfaceText
                    font.pixelSize: DCommon.Style.fontSizeSmall
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    maximumLineCount: 2
                    wrapMode: Text.Wrap
                }

                MouseArea {
                    id: cellMouse

                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    hoverEnabled: true

                    onDoubleClicked: iconsWindow.activate(cell)
                    onClicked: mouse => {
                        if (mouse.button !== Qt.RightButton)
                            return;
                        PopoutService.desktopContextMenu?.open(
                            iconsWindow.screen,
                            iconsWindow.margin + cell.x + mouse.x,
                            iconsWindow.margin + iconsWindow.barOffset + cell.y + mouse.y,
                            false
                        );
                    }
                }
            }
        }

        function activate(cell) {
            if (!cell || !cell.entryPath)
                return;
            // A .desktop file on the desktop is an application shortcut, not a
            // document: launch the entry it names rather than opening the file.
            if (cell.isDesktopEntry) {
                const id = cell.entryPath.split("/").pop().replace(/\.desktop$/, "");
                const entry = DesktopEntries.heuristicLookup(id);
                if (entry) {
                    SessionService.launchDesktopEntry(entry);
                    return;
                }
            }
            SessionService.openPath(cell.entryPath);
        }
    }
}
