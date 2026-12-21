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
//   pick      every window outlined; the one under the pointer is captured on click
//   last      the region captured last in this session, without asking again
//
// What happens to the pixels is a separate question from how they were captured:
// `destination` is "both", "clipboard" or "file". A capture can also wait, so a
// menu or a tooltip that only exists while a key is held can be in the picture.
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

    // "both" writes the file and copies it, "clipboard" copies and keeps nothing,
    // "file" writes and leaves the clipboard alone.
    property string destination: "both"
    // Seconds to wait before the output is frozen.
    property int delayMs: 0
    property bool pending: false
    property string pendingMode: ""
    property string pendingDestination: "both"
    // The output asked for by name ("DP-1"), or "" for the focused one.
    property string targetOutput: ""
    // The last region captured in this session, so it can be taken again.
    property var lastRegion: null
    property int hoveredWindow: -1

    function isClipboardOnly(): bool {
        return destination === "clipboard";
    }

    function isFileOnly(): bool {
        return destination === "file";
    }

    Timer {
        id: countdown
        repeat: false
        onTriggered: root.arm(root.pendingMode)
    }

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

    // Where the cropper writes. A clipboard-only capture has no business creating a
    // file in the pictures directory just to delete it again.
    function cropTargetPath(): string {
        if (isClipboardOnly())
            return "/tmp/canopy-screenshot-crop-" + timestamp() + ".png";
        return outputPath();
    }

    function focusedScreen(): var {
        if (targetOutput !== "") {
            const named = Quickshell.screens.find(screen => screen.name === targetOutput);
            if (named)
                return named;
        }
        if (CompositorService.getFocusedScreen)
            return CompositorService.getFocusedScreen();
        return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null;
    }

    // Entry point for the IPC handler and the keybind helper.
    //
    // `options` may carry `destination` ("both"/"clipboard"/"file"), `delay` in
    // seconds, and `output` (an output name). Called with just a mode it behaves
    // exactly as it always has: save and copy, immediately.
    function capture(requestedMode: string, options): bool {
        if (capturing || pending)
            return false;
        const opts = options ?? ({});
        const requested = requestedMode || "screen";
        const delay = Math.max(0, Math.min(30, Number(opts.delay ?? 0)));

        destination = (opts.destination === "clipboard" || opts.destination === "file") ? opts.destination : "both";
        targetOutput = typeof opts.output === "string" ? opts.output : "";
        pendingMode = requested;
        delayMs = Math.round(delay * 1000);

        if (requested === "last")
            return repeatLast();

        if (delayMs > 0) {
            // The overlay cannot be up while the user is still setting the scene up,
            // so the countdown runs before the output is frozen at all.
            pending = true;
            countdown.interval = delayMs;
            countdown.restart();
            if (typeof ToastService !== "undefined" && ToastService.showInfo)
                ToastService.showInfo(I18n.tr("Screenshot in %1 s", "toast shown while a delayed screenshot counts down").arg(Math.round(delay)));
            return true;
        }

        return arm(requested);
    }

    // Freeze the output and start whichever interaction the mode needs.
    function arm(requested: string): bool {
        pending = false;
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
        hoveredWindow = -1;
        temporaryPath = "/tmp/canopy-screenshot-" + timestamp() + ".png";
        capturing = true;
        return true;
    }

    // Take the region that was taken last, without asking for it again.
    function repeatLast(): bool {
        const last = root.lastRegion;
        if (!last || !(last.width > 2) || !(last.height > 2)) {
            pending = false;
            if (typeof ToastService !== "undefined" && ToastService.showInfo)
                ToastService.showInfo(I18n.tr("No previous region", "toast shown when the repeat-region shortcut has nothing to repeat"));
            return false;
        }
        if (!arm("last"))
            return false;
        selectionX = last.x;
        selectionY = last.y;
        selectionWidth = last.width;
        selectionHeight = last.height;
        return true;
    }

    // Window boxes for `pick`, in the target screen's layout coordinates.
    function pickableWindows(): var {
        const result = [];
        if (!CompositorService.isUmbriel)
            return result;
        const screenName = targetScreen?.name ?? "";
        const windows = UmbrielService.windows ?? [];
        for (let i = 0; i < windows.length; i++) {
            const entry = windows[i];
            if (!entry)
                continue;
            const output = String(entry.output ?? "");
            if (screenName !== "" && output !== "" && output !== screenName)
                continue;
            const width = Number(entry.w ?? entry.width ?? 0);
            const height = Number(entry.h ?? entry.height ?? 0);
            if (!(width > 1) || !(height > 1))
                continue;
            result.push({
                            "index": i,
                            "title": String(entry.title ?? ""),
                            "appId": String(entry.app_id ?? ""),
                            "x": Number(entry.x ?? 0),
                            "y": Number(entry.y ?? 0),
                            "width": width,
                            "height": height
                        });
        }
        return result;
    }

    // The window under a point, topmost last (the compositor reports in stacking
    // order), so the search runs backwards.
    function windowAt(x, y): var {
        const windows = pickableWindows();
        for (let i = windows.length - 1; i >= 0; i--) {
            const box = windows[i];
            if (x >= box.x && x <= box.x + box.width && y >= box.y && y <= box.y + box.height)
                return box;
        }
        return null;
    }

    function chooseWindow(box): void {
        if (!box)
            return;
        selectionX = Math.max(0, box.x);
        selectionY = Math.max(0, box.y);
        selectionWidth = box.width;
        selectionHeight = box.height;
        cropSelection();
    }

    function cancel(): void {
        countdown.stop();
        pending = false;
        capturing = false;
        selecting = false;
        selectionWidth = 0;
        selectionHeight = 0;
        hoveredWindow = -1;
    }

    // Called by the host window once the frozen capture has been grabbed and
    // written to `temporaryPath`.
    function fullCaptureReady(): void {
        if (mode === "area" || mode === "pick") {
            // The overlay stays up: the user picks a region, or a window, on top of it.
            root.selectionWidth = 0;
            root.selectionHeight = 0;
            return;
        }

        if (mode === "last") {
            if (hasSelection())
                root.cropSelection();
            else
                root.cancel();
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
        lastRegion = {
            "x": selectionX,
            "y": selectionY,
            "width": selectionWidth,
            "height": selectionHeight,
            "output": targetScreen?.name ?? ""
        };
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
        const clipboardOnly = isClipboardOnly();
        const fileOnly = isFileOnly();

        // Clipboard-only keeps nothing on disk: the grab in /tmp is copied and then
        // removed, and a crop that was written straight to the pictures directory is
        // copied and then removed from there as well.
        let script;
        if (clipboardOnly) {
            script = alreadySaved ? "command -v wl-copy >/dev/null 2>&1 && wl-copy --type image/png < \"$1\"; rm -f \"$1\"" : "command -v wl-copy >/dev/null 2>&1 && wl-copy --type image/png < \"$1\"; rm -f \"$1\"";
        } else if (fileOnly) {
            script = alreadySaved ? "true" : "mkdir -p \"$2\" && mv -f \"$1\" \"$3\"";
        } else {
            script = alreadySaved ? "command -v wl-copy >/dev/null 2>&1 && wl-copy --type image/png < \"$1\"" : "mkdir -p \"$2\" && mv -f \"$1\" \"$3\" && command -v wl-copy >/dev/null 2>&1 && wl-copy --type image/png < \"$3\"";
        }

        lastSavedPath = clipboardOnly ? "" : finalPath;
        capturing = false;
        selecting = false;
        cropping = false;
        hoveredWindow = -1;
        selectionWidth = 0;
        selectionHeight = 0;
        temporaryPath = "";

        const args = alreadySaved ? ["sh", "-c", script, "sh", finalPath, rawPath] : ["sh", "-c", script, "sh", rawPath, directory, finalPath];

        Proc.runCommand(null, args, (output, exitCode) => {
            if (exitCode !== 0)
                log.warn("could not finish screenshot:", output);
        }, 0);
        log.info(clipboardOnly ? "copied to the clipboard" : "saved", finalPath);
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

        // Pick a window by clicking it, repeat the last region, and the same modes
        // with the pixels going to the clipboard instead of a file.
        function pick(): string {
            return root.capture("pick") ? "SCREENSHOT_PICK" : "SCREENSHOT_BUSY";
        }

        function last(): string {
            return root.capture("last") ? "SCREENSHOT_LAST" : "SCREENSHOT_NO_REGION";
        }

        function regionClipboard(): string {
            return root.capture("area", {
                "destination": "clipboard"
            }) ? "SCREENSHOT_REGION_CLIPBOARD" : "SCREENSHOT_BUSY";
        }

        function fullscreenClipboard(): string {
            return root.capture("screen", {
                "destination": "clipboard"
            }) ? "SCREENSHOT_FULLSCREEN_CLIPBOARD" : "SCREENSHOT_BUSY";
        }

        function windowClipboard(): string {
            return root.capture("window", {
                "destination": "clipboard"
            }) ? "SCREENSHOT_WINDOW_CLIPBOARD" : "SCREENSHOT_BUSY";
        }

        // The generic entry the command-line helper uses: mode, destination ("both",
        // "clipboard" or "file"), delay in seconds, and an output name ("" for the
        // focused one). Keeping one door for the whole matrix keeps qs ipc call from
        // growing a method per combination.
        function request(mode: string, destination: string, delay: string, output: string): string {
            const seconds = Number(delay ?? 0);
            const options = {
                "destination": destination || "both",
                "delay": Number.isFinite(seconds) ? seconds : 0,
                "output": output || ""
            };
            return root.capture(mode || "area", options) ? "SCREENSHOT_" + String(mode || "area").toUpperCase() : "SCREENSHOT_BUSY";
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
