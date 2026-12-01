pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtCore
import qs.Common
import qs.Services

// Canopy's screenshot stack.
//
// The capture is the shell's own: a ScreencopyView on a transparent overlay layer
// surface, frozen and grabbed to a PNG. Nothing here shells out to grim, so
// `Print` works on a machine that has nothing installed.
//
// Modes:
//   screen    the whole output, no interaction
//   area      the output frozen with a dimmed mask; drag a rectangle (Esc cancels)
//   window    the focused window's geometry, falling back to the whole output
//
// Region selection happens *on top of the frozen capture*, so the rectangle the
// user draws is exactly the pixels that get cropped out of it — no second grab, no
// chance of the scene shifting between selection and capture.
Singleton {
    id: root

    readonly property var log: Log.scoped("Screenshot")

    property bool capturing: false
    property string mode: "screen"
    property var targetScreen: null
    property string temporaryPath: ""
    property string lastSavedPath: ""

    // Selection, in capture pixels.
    property real selectionX: 0
    property real selectionY: 0
    property real selectionWidth: 0
    property real selectionHeight: 0
    property bool selecting: false

    readonly property string directory: Paths.strip(StandardPaths.writableLocation(StandardPaths.PicturesLocation)) + "/Screenshots"

    function timestamp(): string {
        const now = new Date();
        const pad = value => String(value).padStart(2, "0");
        return now.getFullYear() + "-" + pad(now.getMonth() + 1) + "-" + pad(now.getDate()) + "_" + pad(now.getHours()) + "-" + pad(now.getMinutes()) + "-" + pad(now.getSeconds());
    }

    function outputPath(): string {
        return directory + "/canopy-" + timestamp() + ".png";
    }

    function focusedScreen(): var {
        if (CompositorService.getFocusedScreen)
            return CompositorService.getFocusedScreen();
        return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null;
    }

    // Entry point for the IPC handler and the keybind helper.
    function capture(requestedMode: string): bool {
        if (capturing)
            return false;
        const requested = requestedMode || "screen";
        const screen = focusedScreen();
        if (!screen)
            return false;

        mode = requested;
        targetScreen = screen;
        selectionX = 0;
        selectionY = 0;
        selectionWidth = 0;
        selectionHeight = 0;
        selecting = false;
        temporaryPath = "/tmp/canopy-screenshot-" + timestamp() + ".png";
        capturing = true;
        return true;
    }

    function cancel(): void {
        capturing = false;
        selecting = false;
        selectionWidth = 0;
        selectionHeight = 0;
    }

    // Called by the host window once the frozen capture has been grabbed and
    // written to `temporaryPath`.
    function fullCaptureReady(): void {
        if (mode === "area") {
            // The overlay stays up: the user selects a region on top of it.
            root.selectionWidth = 0;
            root.selectionHeight = 0;
            return;
        }

        if (mode === "window") {
            const rect = focusedWindowRect();
            if (rect.width > 1 && rect.height > 1) {
                root.selectionX = rect.x;
                root.selectionY = rect.y;
                root.selectionWidth = rect.width;
                root.selectionHeight = rect.height;
                root.cropSelection();
                return;
            }
        }

        root.finish(temporaryPath, false);
    }

    // The focused window's box, in the target screen's pixels, if the compositor
    // reports one. Canopy's compositor publishes window geometry with the windows
    // event; anything else simply yields the full output.
    function focusedWindowRect(): var {
        const empty = {
            "x": 0,
            "y": 0,
            "width": 0,
            "height": 0
        };
        if (!CompositorService.isUmbriel)
            return empty;
        const windows = UmbrielService.windows ?? [];
        const focused = windows.find(entry => entry.active === true) ?? windows[0];
        if (!focused)
            return empty;
        const width = Number(focused.width ?? focused.w ?? 0);
        const height = Number(focused.height ?? focused.h ?? 0);
        if (!(width > 1) || !(height > 1))
            return empty;
        return {
            "x": Math.max(0, Number(focused.x ?? 0)),
            "y": Math.max(0, Number(focused.y ?? 0)),
            "width": width,
            "height": height
        };
    }

    function hasSelection(): bool {
        return selectionWidth > 2 && selectionHeight > 2;
    }

    function cropSelection(): void {
        if (!hasSelection()) {
            cancel();
            return;
        }
        selecting = false;
        cropping = true;
    }

    property bool cropping: false
    property string cropSource: ""

    onCroppingChanged: {
        if (cropping)
            cropSource = "file://" + temporaryPath;
    }

    // The cropper reports back through these two.
    function cropFinished(path: string): void {
        cropping = false;
        cropSource = "";
        finish(path, true);
    }

    // `alreadySaved` is true when the caller wrote the final file itself (the crop);
    // otherwise `path` is the raw grab in /tmp and still has to be moved into the
    // pictures directory.
    //
    // Paths go to the shell as positional arguments rather than being pasted into
    // the script: a filename is user data, and quoting it by hand is how a capture
    // silently ends up nowhere.
    function finish(path, alreadySaved): void {
        const finalPath = alreadySaved ? path : outputPath();
        const rawPath = path; // the grab in /tmp, or the crop that was written directly

        const script = alreadySaved ? "command -v wl-copy >/dev/null 2>&1 && wl-copy --type image/png < \"$1\"; rm -f \"$2\"" : "mkdir -p \"$2\" && mv -f \"$1\" \"$3\" && command -v wl-copy >/dev/null 2>&1 && wl-copy --type image/png < \"$3\"";

        lastSavedPath = finalPath;
        capturing = false;
        selecting = false;
        cropping = false;
        selectionWidth = 0;
        selectionHeight = 0;
        temporaryPath = "";

        const args = alreadySaved ? ["sh", "-c", script, "sh", finalPath, rawPath] : ["sh", "-c", script, "sh", rawPath, directory, finalPath];

        Proc.runCommand(null, args, (output, exitCode) => {
            if (exitCode !== 0)
                log.warn("could not finish screenshot:", output);
        }, 0);
        log.info("saved", finalPath);
    }



    function statusText(): string {
        if (capturing)
            return mode === "area" ? "Select an area" : "Capturing";
        if (lastSavedPath !== "")
            return "Saved " + lastSavedPath;
        return "No screenshot yet";
    }

    // `screenshot` is already the region-select handshake the shell's own surfaces
    // answer, so capture gets its own target: `qs ipc call capture region`.
    IpcHandler {
        target: "capture"

        function screenshot(): string {
            return root.capture("screen") ? "SCREENSHOT_FULLSCREEN" : "SCREENSHOT_BUSY";
        }

        function fullscreen(): string {
            return root.capture("screen") ? "SCREENSHOT_FULLSCREEN" : "SCREENSHOT_BUSY";
        }

        function region(): string {
            return root.capture("area") ? "SCREENSHOT_REGION" : "SCREENSHOT_BUSY";
        }

        function window(): string {
            return root.capture("window") ? "SCREENSHOT_WINDOW" : "SCREENSHOT_BUSY";
        }

        function cancel(): string {
            root.cancel();
            return "SCREENSHOT_CANCELLED";
        }

        function status(): string {
            return root.statusText();
        }
    }
}
