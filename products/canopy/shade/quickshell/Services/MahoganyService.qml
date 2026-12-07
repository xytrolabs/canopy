pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services

// Writes the parts of Mahogany's configuration the settings pages own.
//
// The compositor reads ~/.config/canopywc/config.toml, and that file is the
// user's: the installer seeds it once and never rewrites it. Everything the
// settings pages change therefore goes into fragments beside it, which the
// seeded config pulls in through [include.optional]. Missing fragments are
// legal, so a fresh install has no fragments at all and the compositor's own
// defaults apply until somebody opens a settings page.
//
// The compositor watches every file it loaded, includes included, so writing a
// fragment is enough to apply it - there is no reload call here on purpose.
QtObject {
    id: root

    readonly property var log: Log.scoped("MahoganyService")

    // Canopy and Canopy-Go share the compositor but not its config directory.
    readonly property string configDir: {
        const home = Quickshell.env("HOME") || "";
        const xdg = Quickshell.env("XDG_CONFIG_HOME") || (home + "/.config");
        const product = Quickshell.env("CANOPY_PRODUCT") === "canopy-go" ? "canopywc-go" : "canopywc";
        return xdg + "/" + product;
    }
    readonly property string fragmentDir: configDir + "/canopy"

    readonly property bool available: CompositorService.isUmbriel

    property bool _writing: false
    property bool _pending: false

    function inputPath() {
        return fragmentDir + "/input.toml";
    }
    function cursorPath() {
        return fragmentDir + "/cursor.toml";
    }
    function layoutPath() {
        return fragmentDir + "/layout.toml";
    }

    // ---------------------------------------------------------------- writers --

    function writeInput() {
        if (!available)
            return;
        write(inputPath(), inputFragment());
    }

    function writeCursor() {
        if (!available)
            return;
        write(cursorPath(), cursorFragment());
    }

    function writeLayout() {
        if (!available)
            return;
        write(layoutPath(), layoutFragment());
    }

    function writeAll() {
        if (!available)
            return;
        writeInput();
        writeCursor();
        writeLayout();
    }

    // One write at a time: three settings changed in a row would otherwise race
    // three `cat >` calls against each other.
    function write(path, content) {
        if (_writing) {
            _pending = true;
            return;
        }
        _writing = true;
        const script = `mkdir -p "${fragmentDir}" && cat > "${path}.tmp" << 'CANOPY_EOF'\n${content}CANOPY_EOF\nmv -f "${path}.tmp" "${path}"`;
        Proc.runCommand("mahogany-write-" + path, ["sh", "-c", script], (output, exitCode) => {
            root._writing = false;
            if (exitCode !== 0)
                root.log.warn("failed to write", path, output);
            if (root._pending) {
                root._pending = false;
                root.writeAll();
            }
        });
    }

    // -------------------------------------------------------------- fragments --

    // Mahogany's own defaults are the "Default" choice in every dropdown, so an
    // unset value is simply left out of the file rather than written as a guess.
    function inputFragment() {
        const s = SettingsData;
        const lines = ["# Written by Canopy from the settings pages. Edits here are overwritten.", ""];

        const mouse = [];
        const profile = value => value === "flat" ? "flat" : value === "adaptive" ? "adaptive" : "";
        if (profile(s.mouseAccelProfile))
            mouse.push(["accel_profile", quote(profile(s.mouseAccelProfile))]);
        if (s.mouseAccelSpeed !== 0)
            mouse.push(["sensitivity", number(s.mouseAccelSpeed)]);
        if (s.mouseNaturalScroll)
            mouse.push(["natural_scroll", "true"]);
        if (s.mouseLeftHanded)
            mouse.push(["left_handed", "true"]);
        // "On button down" is libinput's scroll-on-button: hold the middle button
        // and move the pointer. Mahogany names the button, not the mode.
        if (s.mouseScrollMethod === "on-button-down") {
            mouse.push(["scroll_button", quote("MouseMiddle")]);
            mouse.push(["scroll_button_lock", "false"]);
        }
        pushTable(lines, "input.mouse", mouse);

        const touchpad = [];
        if (profile(s.touchpadAccelProfile))
            touchpad.push(["accel_profile", quote(profile(s.touchpadAccelProfile))]);
        if (s.touchpadAccelSpeed !== 0)
            touchpad.push(["sensitivity", number(s.touchpadAccelSpeed)]);
        if (s.touchpadNaturalScroll)
            touchpad.push(["natural_scroll", "true"]);
        if (s.touchpadTapToClick)
            touchpad.push(["tap", "true"]);
        if (s.touchpadTapAndDrag)
            touchpad.push(["tap_and_drag", "true"]);
        if (s.touchpadDragLock)
            touchpad.push(["drag_lock", quote("timeout")]);
        if (s.touchpadScrollMethod === "two-finger")
            touchpad.push(["scroll_method", quote("two_finger")]);
        else if (s.touchpadScrollMethod === "edge")
            touchpad.push(["scroll_method", quote("edge")]);
        else if (s.touchpadScrollMethod === "no-scroll")
            touchpad.push(["scroll_method", quote("none")]);
        if (s.touchpadClickMethod === "button-areas")
            touchpad.push(["click_method", quote("button_areas")]);
        else if (s.touchpadClickMethod === "clickfinger")
            touchpad.push(["click_method", quote("clickfinger")]);
        if (s.touchpadScrollFactor !== 1.0)
            touchpad.push(["scroll_factor", number(s.touchpadScrollFactor)]);
        if (!s.touchpadDisableWhileTyping)
            touchpad.push(["disable_while_typing", "false"]);
        if (s.touchpadDisableOnExternalMouse)
            touchpad.push(["disable_on_external_mouse", "true"]);
        pushTable(lines, "input.touchpad", touchpad);

        const keyboard = [];
        if (s.keyboardLayouts)
            keyboard.push(["layout", quote(s.keyboardLayouts)]);
        if (s.keyboardVariants)
            keyboard.push(["variant", quote(s.keyboardVariants)]);
        if (s.keyboardModel)
            keyboard.push(["model", quote(s.keyboardModel)]);
        if (s.keyboardOptions)
            keyboard.push(["options", quote(s.keyboardOptions)]);
        if (s.keyboardRepeatDelay > 0)
            keyboard.push(["repeat_delay", String(s.keyboardRepeatDelay)]);
        if (s.keyboardRepeatRate > 0)
            keyboard.push(["repeat_rate", String(s.keyboardRepeatRate)]);
        if (s.keyboardNumlock)
            keyboard.push(["numlock_toggle", "true"]);
        if (s.keyboardTrackLayout === "window")
            keyboard.push(["track_layout", quote("window")]);
        pushTable(lines, "input.keyboard", keyboard);

        const focus = [];
        if (s.focusFollowsMouse >= 0)
            focus.push(["follows_mouse", s.focusFollowsMouse === 1 ? "true" : "false"]);
        pushTable(lines, "input.focus", focus);

        return lines.join("\n") + "\n";
    }

    function cursorFragment() {
        const settings = SettingsData.cursorSettings || ({});
        const lines = ["# Written by Canopy from the settings pages. Edits here are overwritten.", ""];
        const cursor = [];
        const theme = settings.theme === "System Default" ? (SettingsData.systemDefaultCursorTheme || "") : (settings.theme || "");
        if (theme)
            cursor.push(["theme", quote(theme)]);
        if (settings.size > 0)
            cursor.push(["size", String(settings.size)]);
        const hide = settings.umbriel?.cursorHideTimeout ?? 0;
        // The slider is in seconds for every compositor but niri; Mahogany's key is
        // milliseconds, so the conversion belongs here and not in the settings page.
        if (hide > 0)
            cursor.push(["hide_timeout_ms", String(Math.round(hide * 1000))]);
        pushTable(lines, "input.cursor", cursor);
        return lines.join("\n") + "\n";
    }

    function layoutFragment() {
        const lines = ["# Written by Canopy from the settings pages. Edits here are overwritten.", ""];
        const appearance = [];
        const radius = SettingsData.umbrielLayoutRadiusOverride;
        if (radius !== undefined && radius >= 0)
            appearance.push(["corner_radius", String(radius)]);
        const border = SettingsData.umbrielLayoutBorderSize;
        if (border !== undefined && border >= 0)
            appearance.push(["border_width", String(border)]);
        pushTable(lines, "appearance", appearance);
        return lines.join("\n") + "\n";
    }

    // ------------------------------------------------------------------ utils --

    function pushTable(lines, name, entries) {
        if (entries.length === 0)
            return;
        lines.push("[" + name + "]");
        for (const [key, value] of entries)
            lines.push(key + " = " + value);
        lines.push("");
    }

    function quote(value) {
        return "\"" + String(value).replace(/\\/g, "\\\\").replace(/"/g, "\\\"") + "\"";
    }

    function number(value) {
        const parsed = Number(value);
        if (!isFinite(parsed))
            return "0.0";
        // TOML floats need a decimal point; an integer here is a type error.
        const text = parsed.toFixed(2);
        return text;
    }
}
