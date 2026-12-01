import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.DCommon.Widgets
import qs.Modals.Common
import qs.Services

// Canopy's window switcher.
//
// `Mod+Tab` steps through the open windows and focuses each one as it becomes the
// highlight, so the shortcut is useful on its own — you do not have to press it a
// second time to land somewhere. The overlay exists to show where you are going,
// not to gate the switch.
//
// The window list is the compositor's own: Canopy's canopywc publishes windows over
// its socket (UmbrielService), and focusing one is an ordinary `window-focus <id>`
// action. Nothing here polls or guesses.
DModal {
    id: root

    layerNamespace: "canopy:window-switcher"

    readonly property var windows: (UmbrielService.windows ?? []).filter(entry => entry && entry.id !== undefined && entry.id !== "")
    property int index: -1

    readonly property var current: (index >= 0 && index < windows.length) ? windows[index] : null

    function open() {
        if (windows.length === 0)
            return;
        root.show();
    }

    function step(delta) {
        if (windows.length === 0)
            return;
        if (!root.shouldBeVisible) {
            root.index = delta > 0 ? 0 : windows.length - 1;
            root.show();
        } else {
            root.index = (root.index + delta + windows.length) % windows.length;
        }
        focusCurrent();
    }

    function focusCurrent() {
        if (!root.current)
            return;
        UmbrielService.action("window-focus", String(root.current.id));
    }

    function commit() {
        focusCurrent();
        close();
    }

    onDialogClosed: root.index = -1
    onBackgroundClicked: root.close()

    modalWidth: 460
    modalHeight: Math.min(520, 132 + Math.max(1, Math.min(root.windows.length, 7)) * 56)
    backgroundColor: Theme.floatingWindowSurface
    borderColor: Theme.outlineVariant
    closeOnEscapeKey: true

    IpcHandler {
        target: "window-switcher"

        function next(): string {
            root.step(1);
            return root.current ? "WINDOW_SWITCHER: " + (root.current.title ?? root.current.app_id ?? "") : "WINDOW_SWITCHER_EMPTY";
        }

        function previous(): string {
            root.step(-1);
            return root.current ? "WINDOW_SWITCHER: " + (root.current.title ?? root.current.app_id ?? "") : "WINDOW_SWITCHER_EMPTY";
        }

        function commit(): string {
            root.commit();
            return "WINDOW_SWITCHER_COMMITTED";
        }

        function close(): string {
            root.close();
            return "WINDOW_SWITCHER_CLOSED";
        }

        function status(): string {
            return root.shouldBeVisible ? "visible" : "hidden";
        }
    }

    content: Component {
        Item {
            id: body

            Column {
                anchors.fill: parent
                anchors.margins: Theme.spacingL
                spacing: Theme.spacingS

                Row {
                    width: parent.width
                    spacing: Theme.spacingS

                    Text {
                        text: I18n.tr("Windows")
                        color: Theme.surfaceText
                        font.pixelSize: Theme.fontSizeMedium
                        font.weight: Font.Medium
                    }

                    Item {
                        width: Math.max(0, parent.width - 120)
                        height: 1
                    }

                    Text {
                        text: I18n.tr("%1 open").arg(root.windows.length)
                        color: Theme.surfaceVariantText
                        font.pixelSize: Theme.fontSizeSmall
                    }
                }

                ListView {
                    id: list
                    width: parent.width
                    height: Math.max(0, body.height - Theme.spacingL * 2 - 32)
                    clip: true
                    spacing: Theme.spacingXS
                    model: root.windows
                    currentIndex: root.index
                    boundsBehavior: Flickable.StopAtBounds

                    delegate: Rectangle {
                        id: row
                        required property var modelData
                        required property int index

                        width: list.width
                        height: 48
                        radius: Theme.cornerRadiusS
                        color: index === root.index ? Theme.withAlpha(Theme.primary, 0.18) : "transparent"
                        border.width: index === root.index ? 1 : 0
                        border.color: Theme.primary

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: Theme.spacingM
                            anchors.rightMargin: Theme.spacingM
                            spacing: Theme.spacingM

                            Image {
                                width: 24
                                height: 24
                                anchors.verticalCenter: parent.verticalCenter
                                source: Quickshell.iconPath(row.modelData.app_id ?? "", "application-x-executable")
                                sourceSize.width: 24
                                sourceSize.height: 24
                                smooth: true
                            }

                            Column {
                                width: Math.max(0, parent.width - 64)
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 2

                                Text {
                                    width: parent.width
                                    text: row.modelData.title || row.modelData.app_id || ""
                                    color: Theme.surfaceText
                                    font.pixelSize: Theme.fontSizeSmall
                                    elide: Text.ElideRight
                                }

                                Text {
                                    width: parent.width
                                    text: (row.modelData.app_id ?? "") + (row.modelData.active ? " · " + I18n.tr("focused") : "")
                                    color: Theme.surfaceVariantText
                                    font.pixelSize: Theme.fontSizeSmall * 0.9
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.index = row.index;
                                root.commit();
                            }
                        }
                    }
                }
            }

            Keys.onEscapePressed: root.close()
            Keys.onReturnPressed: root.commit()
            Keys.onEnterPressed: root.commit()
            Keys.onTabPressed: root.step(1)
            Keys.onBacktabPressed: root.step(-1)
            focus: true
        }
    }
}
