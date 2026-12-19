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

    // Card geometry. The track slides so the selected card sits at the centre of
    // the viewport and the others fan out either side, which is what makes a
    // switcher feel like a switcher instead of a table.
    readonly property real cardWidth: 172
    readonly property real cardHeight: 158
    readonly property real cardGap: 12
    readonly property real trackOffset: modalWidth / 2 - (index * (cardWidth + cardGap)) - cardWidth / 2

    // "Firefox" out of "firefox" or "org.mozilla.firefox": the last dotted segment
    // is the part people recognise, and the raw app_id stays in the subtitle.
    function appName(entry) {
        const raw = (entry?.app_id ?? "").split(".").pop();
        if (!raw)
            return I18n.tr("Unknown app");
        return raw.charAt(0).toUpperCase() + raw.slice(1);
    }

    // `DModal` provides open()/close(); there is no show(). A local open() would also
    // shadow it, so the switcher's own entry point has its own name and the base one
    // stays reachable. Every path that used to call the nonexistent show() threw
    // "Property 'show' ... is not a function" and the modal never appeared - which is
    // what "Mod+Tab does nothing" was.
    function openSwitcher() {
        if (windows.length === 0)
            return;
        const focused = windows.findIndex(entry => entry.active);
        root.index = windows.length > 1 ? (focused + 1) % windows.length : 0;
        root.open();
        focusCurrent();
    }

    function step(delta) {
        if (windows.length === 0)
            return;
        if (!root.shouldBeVisible) {
            // Start at the window after the focused one, which is what Alt+Tab
            // means to everyone: the switcher appears already pointing at the
            // other window, not at the first one in the list.
            const focused = windows.findIndex(entry => entry.active);
            root.index = windows.length > 1 ? (focused + delta + windows.length) % windows.length : 0;
            root.open();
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

    modalWidth: 820
    modalHeight: 322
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

        // Opens on the window after the focused one, which is what Alt+Tab means
        // to everyone: the switcher appears already pointing at the other window.
        function open(): string {
            if (root.windows.length === 0)
                return "WINDOW_SWITCHER_EMPTY";
            root.openSwitcher();
            return "WINDOW_SWITCHER_OPEN";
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
                spacing: Theme.spacingM

                // -- header ----------------------------------------------------
                Row {
                    width: parent.width
                    spacing: Theme.spacingM

                    Text {
                        text: I18n.tr("Windows")
                        color: Theme.surfaceText
                        font.pixelSize: Theme.fontSizeMedium
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Item {
                        width: Math.max(0, parent.width - 220)
                        height: 1
                    }

                    Rectangle {
                        height: 24
                        width: positionLabel.implicitWidth + Theme.spacingM * 2
                        radius: 12
                        color: Theme.withAlpha(Theme.primary, 0.16)
                        anchors.verticalCenter: parent.verticalCenter

                        Text {
                            id: positionLabel
                            anchors.centerIn: parent
                            text: root.index >= 0 ? (root.index + 1) + " / " + root.windows.length : String(root.windows.length)
                            color: Theme.primary
                            font.pixelSize: Theme.fontSizeSmall
                            font.weight: Font.DemiBold
                        }
                    }
                }

                // -- carousel -------------------------------------------------
                // The track slides under a fixed centre, so the selected card is
                // always the one in the middle and the rest fan out either side.
                Item {
                    id: viewport
                    width: parent.width
                    height: root.cardHeight + Theme.spacingM
                    clip: true

                    Row {
                        id: track
                        spacing: root.cardGap
                        height: parent.height
                        x: root.trackOffset

                        Behavior on x {
                            NumberAnimation {
                                duration: Theme.shortDuration
                                easing.type: Easing.OutCubic
                            }
                        }

                        Repeater {
                            model: root.windows

                            delegate: Rectangle {
                                id: card
                                required property var modelData
                                required property int index

                                readonly property bool selected: index === root.index
                                readonly property string title: card.modelData.title || ""

                                width: root.cardWidth
                                height: root.cardHeight
                                radius: Theme.cornerRadius
                                color: selected ? Theme.withAlpha(Theme.primary, 0.14) : Theme.withAlpha(Theme.surfaceText, 0.045)
                                border.width: selected ? 2 : 1
                                border.color: selected ? Theme.primary : Theme.withAlpha(Theme.surfaceText, 0.10)
                                scale: selected ? 1.0 : 0.93
                                opacity: selected ? 1.0 : 0.58

                                Behavior on scale {
                                    NumberAnimation {
                                        duration: Theme.shortDuration
                                        easing.type: Easing.OutCubic
                                    }
                                }
                                Behavior on opacity {
                                    NumberAnimation {
                                        duration: Theme.shortDuration
                                    }
                                }
                                Behavior on color {
                                    ColorAnimation {
                                        duration: Theme.shortDuration
                                    }
                                }

                                Column {
                                    anchors.fill: parent
                                    anchors.margins: Theme.spacingM
                                    spacing: Theme.spacingS

                                    // Icon, with the workspace it lives on as a
                                    // corner chip — the one thing a title cannot
                                    // tell you.
                                    Item {
                                        width: parent.width
                                        height: 72

                                        Rectangle {
                                            width: 72
                                            height: 72
                                            radius: Theme.cornerRadiusS
                                            color: Theme.withAlpha(Theme.surfaceText, 0.06)
                                            anchors.centerIn: parent

                                            Image {
                                                anchors.centerIn: parent
                                                width: 52
                                                height: 52
                                                source: Quickshell.iconPath(card.modelData.app_id ?? "", "application-x-executable")
                                                sourceSize.width: 52
                                                sourceSize.height: 52
                                                smooth: true
                                                asynchronous: true
                                            }
                                        }

                                        Rectangle {
                                            visible: (card.modelData.workspace ?? "") !== ""
                                            anchors.top: parent.top
                                            anchors.right: parent.right
                                            width: Math.max(22, wsLabel.implicitWidth + 10)
                                            height: 20
                                            radius: 10
                                            color: Theme.withAlpha(Theme.surfaceText, 0.10)

                                            Text {
                                                id: wsLabel
                                                anchors.centerIn: parent
                                                text: card.modelData.workspace ?? ""
                                                color: Theme.surfaceVariantText
                                                font.pixelSize: Theme.fontSizeSmall * 0.85
                                            }
                                        }
                                    }

                                    Text {
                                        width: parent.width
                                        text: root.appName(card.modelData)
                                        color: Theme.surfaceText
                                        font.pixelSize: Theme.fontSizeSmall
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                        horizontalAlignment: Text.AlignHCenter
                                    }

                                    Text {
                                        width: parent.width
                                        height: 32
                                        text: card.title || card.modelData.app_id || ""
                                        color: Theme.surfaceVariantText
                                        font.pixelSize: Theme.fontSizeSmall * 0.92
                                        elide: Text.ElideRight
                                        wrapMode: Text.WordWrap
                                        maximumLineCount: 2
                                        horizontalAlignment: Text.AlignHCenter
                                    }
                                }

                                // State marks: a fullscreen or floating window is
                                // not the same target as a tiled one, and the card
                                // should say so.
                                Row {
                                    visible: card.modelData.fullscreen === true || card.modelData.floating === true
                                    anchors.bottom: parent.bottom
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottomMargin: Theme.spacingS
                                    spacing: 4

                                    Rectangle {
                                        visible: card.modelData.fullscreen === true
                                        width: 6
                                        height: 6
                                        radius: 3
                                        color: Theme.primary
                                    }
                                    Rectangle {
                                        visible: card.modelData.floating === true
                                        width: 6
                                        height: 6
                                        radius: 3
                                        color: Theme.secondary
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    hoverEnabled: true
                                    onEntered: {
                                        if (root.index !== card.index) {
                                            root.index = card.index;
                                            root.focusCurrent();
                                        }
                                    }
                                    onClicked: {
                                        root.index = card.index;
                                        root.commit();
                                    }
                                }
                            }
                        }
                    }
                }

                // -- footer ---------------------------------------------------
                Row {
                    width: parent.width
                    spacing: Theme.spacingL

                    Text {
                        text: I18n.tr("Tab to cycle · Enter to switch · Esc to cancel")
                        color: Theme.surfaceVariantText
                        font.pixelSize: Theme.fontSizeSmall * 0.92
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Item {
                        width: Math.max(0, parent.width - 380)
                        height: 1
                    }

                    Text {
                        text: root.windows.length === 1 ? I18n.tr("1 window open") : I18n.tr("%1 windows open").arg(root.windows.length)
                        color: Theme.surfaceVariantText
                        font.pixelSize: Theme.fontSizeSmall * 0.92
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }

            Keys.onEscapePressed: root.close()
            Keys.onReturnPressed: root.commit()
            Keys.onEnterPressed: root.commit()
            Keys.onTabPressed: root.step(1)
            Keys.onBacktabPressed: root.step(-1)
            Keys.onRightPressed: root.step(1)
            Keys.onLeftPressed: root.step(-1)
            focus: true
        }
    }
}
