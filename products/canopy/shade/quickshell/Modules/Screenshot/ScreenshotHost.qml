import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Common
import qs.Services

// The surfaces that make ScreenshotService possible: one transparent overlay per
// output, created up front and shown only while a capture is running.
//
// Nothing here is visible in normal use - a hidden layer surface costs a surface,
// not a frame. When a capture starts, the target screen's overlay becomes visible
// for one or two frames: the ScreencopyView draws the frozen output, the view is
// grabbed, and (in area mode) the same surface then hosts the selection UI on top
// of that frozen image, so what the user outlines is exactly what gets cropped.
Variants {
    id: host

    model: Quickshell.screens

    delegate: PanelWindow {
        id: overlay

        required property var modelData
        readonly property bool capturingHere: ScreenshotService.capturing && ScreenshotService.targetScreen === overlay.modelData
        readonly property var targetScreen: overlay.modelData
        readonly property real dpr: overlay.modelData?.devicePixelRatio ?? 1

        screen: overlay.modelData
        visible: capturingHere
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "canopy:screenshot"
        WlrLayershell.keyboardFocus: capturingHere && (ScreenshotService.mode === "area" || ScreenshotService.mode === "pick") ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        anchors.top: true
        anchors.left: true
        implicitWidth: overlay.modelData?.width ?? 0
        implicitHeight: overlay.modelData?.height ?? 0

        // ── capture ──────────────────────────────────────────────────────────
        ScreencopyView {
            id: view
            anchors.fill: parent
            captureSource: overlay.modelData
            live: false
            paintCursor: false
            visible: overlay.capturingHere

            onHasContentChanged: {
                if (!hasContent || !overlay.capturingHere)
                    return;
                // The grab is asynchronous and needs the surface attached and
                // rendered, which hasContent already guarantees.
                view.grabToImage(function (result) {
                    if (!result) {
                        ScreenshotService.cancel();
                        return;
                    }
                    result.saveToFile(ScreenshotService.temporaryPath);
                    ScreenshotService.fullCaptureReady();
                });
            }
        }

        // ── selection ────────────────────────────────────────────────────────
        // Dim everything, then punch the selection out of the mask so the chosen
        // pixels are shown at full brightness.
        Rectangle {
            anchors.fill: parent
            visible: overlay.capturingHere && (ScreenshotService.mode === "area" || ScreenshotService.mode === "pick")
            color: "#66000000"
        }

        // ── window picking ────────────────────────────────────────────────────
        // Every window gets an outline and the one under the pointer is filled, so
        // "capture that window" does not mean "focus the window you want first".
        Repeater {
            model: overlay.capturingHere && ScreenshotService.mode === "pick" ? ScreenshotService.pickableWindows() : []

            delegate: Rectangle {
                required property var modelData
                readonly property bool hovered: ScreenshotService.hoveredWindow === modelData.index
                x: modelData.x
                y: modelData.y
                width: modelData.width
                height: modelData.height
                color: hovered ? Theme.withAlpha(Theme.primary, 0.22) : "transparent"
                border.width: hovered ? 2 : 1
                border.color: hovered ? Theme.primary : Theme.withAlpha(Theme.surfaceText, 0.45)
            }
        }

        Rectangle {
            id: selectionRect
            visible: overlay.capturingHere && ScreenshotService.mode === "area" && ScreenshotService.hasSelection()
            x: ScreenshotService.selectionX
            y: ScreenshotService.selectionY
            width: ScreenshotService.selectionWidth
            height: ScreenshotService.selectionHeight
            color: "transparent"
            border.width: 1
            border.color: Theme.primary
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.spacingXL
            visible: overlay.capturingHere && ScreenshotService.mode === "area"
            width: hint.implicitWidth + Theme.spacingL * 2
            height: hint.implicitHeight + Theme.spacingM * 2
            radius: Theme.cornerRadius
            color: Theme.withAlpha(Theme.surfaceContainer, 0.9)

            Text {
                id: hint
                anchors.centerIn: parent
                text: ScreenshotService.mode === "pick" ? I18n.tr("Click a window to capture it — Esc to cancel") : I18n.tr("Drag to select an area — Esc to cancel")
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeSmall
            }
        }

        MouseArea {
            id: dragArea
            anchors.fill: parent
            enabled: overlay.capturingHere && ScreenshotService.mode === "area"
            cursorShape: Qt.CrossCursor
            property real startX: 0
            property real startY: 0
            property bool dragging: false

            onPressed: mouse => {
                dragArea.startX = mouse.x;
                dragArea.startY = mouse.y;
                dragArea.dragging = true;
                ScreenshotService.selectionX = mouse.x;
                ScreenshotService.selectionY = mouse.y;
                ScreenshotService.selectionWidth = 0;
                ScreenshotService.selectionHeight = 0;
            }

            onPositionChanged: mouse => {
                if (!dragArea.dragging)
                    return;
                ScreenshotService.selectionX = Math.min(dragArea.startX, mouse.x);
                ScreenshotService.selectionY = Math.min(dragArea.startY, mouse.y);
                ScreenshotService.selectionWidth = Math.abs(mouse.x - dragArea.startX);
                ScreenshotService.selectionHeight = Math.abs(mouse.y - dragArea.startY);
            }

            onReleased: {
                dragArea.dragging = false;
                ScreenshotService.cropSelection();
            }

            Keys.onEscapePressed: ScreenshotService.cancel()
        }

        // In pick mode the pointer chooses a window instead of drawing a rectangle.
        Item {
            anchors.fill: parent
            visible: overlay.capturingHere && ScreenshotService.mode === "pick"
            enabled: overlay.capturingHere && ScreenshotService.mode === "pick"

            HoverHandler {
                onPointChanged: {
                    const box = ScreenshotService.windowAt(point.position.x, point.position.y);
                    ScreenshotService.hoveredWindow = box ? box.index : -1;
                }
            }

            TapHandler {
                acceptedButtons: Qt.LeftButton
                onTapped: (eventPoint, button) => {
                    const box = ScreenshotService.windowAt(eventPoint.position.x, eventPoint.position.y);
                    if (box)
                        ScreenshotService.chooseWindow(box);
                    else
                        ScreenshotService.cancel();
                }
            }
        }

        Item {
            anchors.fill: parent
            focus: overlay.capturingHere && (ScreenshotService.mode === "area" || ScreenshotService.mode === "pick")

            Keys.onEscapePressed: ScreenshotService.cancel()
            Keys.onReturnPressed: ScreenshotService.cropSelection()
            Keys.onEnterPressed: ScreenshotService.cropSelection()
        }

        // ── crop ─────────────────────────────────────────────────────────────
        // The crop runs on this same surface: an Image showing only the selected
        // source rectangle, grabbed and saved. Doing it here rather than in a new
        // window is what makes the result deterministic - the pixels are already
        // on screen.
        Image {
            id: cropper
            visible: overlay.capturingHere && ScreenshotService.cropping
            x: 0
            y: 0
            width: Math.max(1, Math.round(ScreenshotService.selectionWidth * overlay.dpr))
            height: Math.max(1, Math.round(ScreenshotService.selectionHeight * overlay.dpr))
            source: ScreenshotService.cropping ? ScreenshotService.cropSource : ""
            sourceClipRect: Qt.rect(Math.round(ScreenshotService.selectionX * overlay.dpr), Math.round(ScreenshotService.selectionY * overlay.dpr), width, height)
            fillMode: Image.Pad
            asynchronous: false

            // Wait for decoding and one rendered frame; grabToImage on an item that
            // has not painted yet returns an empty image.
            Timer {
                interval: 60
                running: cropper.visible && cropper.status === Image.Ready
                onTriggered: {
                    cropper.grabToImage(function (result) {
                        if (!result) {
                            ScreenshotService.finish(ScreenshotService.temporaryPath, false);
                            return;
                        }
                        const path = ScreenshotService.cropTargetPath();
                        result.saveToFile(path);
                        ScreenshotService.cropFinished(path);
                    });
                }
            }
        }
    }
}
