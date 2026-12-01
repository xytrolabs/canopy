pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services

// Keyboard backlight, for the laptop keys that change it.
//
// The kernel exposes it as a LED class device ("*::kbd_backlight"), not through a
// desktop API, so this reads and writes sysfs directly. Two details matter:
//
//   * the device is picked once and remembered, because a machine can have several
//     LED devices and the brightness file only makes sense next to its
//     max_brightness;
//   * writing may fail for a normal user (the file is root-owned on many distros,
//     with no udev rule granting the session access). That is reported once, as a
//     warning, rather than silently doing nothing on every keypress.
//
// Canopy's shell answers `qs ipc call kbd-backlight up|down|toggle|status`, which
// is what the keyboard keys are bound to.
Singleton {
    id: root

    readonly property var log: Log.scoped("KeyboardBacklight")

    property string device: ""
    property int brightness: 0
    property int maximum: 0
    property bool available: device !== "" && maximum > 0
    property bool writeBlocked: false

    readonly property real percent: available ? brightness / Math.max(1, maximum) : 0

    // Discovered once at startup; a missing device simply leaves this service
    // unavailable instead of logging an error on every call.
    Process {
        id: discovery
        running: true
        command: ["sh", "-c", "for d in /sys/class/leds/*kbd_backlight*; do [ -d \"$d\" ] && printf '%s\\n' \"$d\"; done"]

        stdout: StdioCollector {
            onStreamFinished: {
                const first = text.split("\n").map(line => line.trim()).find(line => line !== "");
                if (first)
                    root.device = first;
                root.refresh();
            }
        }
    }

    FileView {
        id: brightnessFile
        path: root.device !== "" ? root.device + "/brightness" : ""
        blockLoading: true
        watchChanges: true
        printErrors: false
        onTextChanged: root._readState()
        onLoaded: root._readState()
    }

    FileView {
        id: maximumFile
        path: root.device !== "" ? root.device + "/max_brightness" : ""
        blockLoading: true
        printErrors: false
        onLoaded: root._readState()
    }

    function _readState() {
        const current = parseInt(brightnessFile.text(), 10);
        const top = parseInt(maximumFile.text(), 10);
        if (!Number.isNaN(current))
            brightness = current;
        if (!Number.isNaN(top) && top > 0)
            maximum = top;
    }

    function refresh() {
        _readState();
    }

    // One step is a tenth of the range, so a keyboard without a fine-grained
    // controller still moves in usable increments.
    function step() {
        return Math.max(1, Math.round(maximum / 10));
    }

    function setBrightness(value) {
        if (!available)
            return false;
        const clamped = Math.max(0, Math.min(maximum, value));
        if (clamped === brightness)
            return true;
        brightness = clamped;
        const path = device + "/brightness";
        Proc.runCommand(null, ["sh", "-c", "printf '%s' " + clamped + " > " + path], (output, exitCode) => {
            if (exitCode === 0) {
                writeBlocked = false;
                return;
            }
            // Only say it once: a failing write repeats on every keypress.
            if (!writeBlocked) {
                writeBlocked = true;
                log.warn("cannot write", path, "- add a udev rule for the kbd_backlight LED to allow it");
            }
        }, 0);
        return true;
    }

    function up() {
        return setBrightness(brightness + step());
    }

    function down() {
        return setBrightness(brightness - step());
    }

    function toggle() {
        if (!available)
            return false;
        return brightness > 0 ? setBrightness(0) : setBrightness(maximum > 0 ? Math.round(maximum * 0.5) : 1);
    }

    function statusText() {
        if (!available)
            return "Keyboard backlight not available";
        return "Keyboard backlight " + Math.round(percent * 100) + "%";
    }

    IpcHandler {
        target: "kbd-backlight"

        function up(): string {
            return root.up() ? root.statusText() : "Keyboard backlight not available";
        }

        function down(): string {
            return root.down() ? root.statusText() : "Keyboard backlight not available";
        }

        function toggle(): string {
            return root.toggle() ? root.statusText() : "Keyboard backlight not available";
        }

        function set(percentage: string): string {
            const value = parseInt(percentage, 10);
            if (Number.isNaN(value))
                return "usage: kbd-backlight set <0-100>";
            return root.setBrightness(Math.round(root.maximum * Math.max(0, Math.min(100, value)) / 100)) ? root.statusText() : "Keyboard backlight not available";
        }

        function status(): string {
            return root.statusText();
        }
    }
}
