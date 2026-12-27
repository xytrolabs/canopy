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
    property var _queue: []

    function inputPath() {
        return fragmentDir + "/input.toml";
    }
    function cursorPath() {
        return fragmentDir + "/cursor.toml";
    }
    function layoutPath() {
        return fragmentDir + "/layout.toml";
    }
    function outputsPath() {
        return fragmentDir + "/outputs.toml";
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

    // Persists the current outputs so the compositor restores them on the next
    // output hotplug or session: the live wlr-output-management apply is not
    // stored anywhere on its own.
    function writeOutputs(outputsData, callback) {
        if (!available) {
            if (callback)
                callback(false);
            return;
        }
        write(outputsPath(), outputsFragment(outputsData), callback);
    }

    function writeAll() {
        if (!available)
            return;
        writeInput();
        writeCursor();
        writeLayout();
    }

    // One write at a time: three settings changed in a row would otherwise race
    // three `cat >` calls against each other. Callbacks run once their write is
    // done, in order.
    function write(path, content, callback) {
        _queue = _queue.concat([{ path: path, content: content, callback: callback }]);
        drainQueue();
    }

    function drainQueue() {
        if (_writing || _queue.length === 0)
            return;
        const job = _queue[0];
        _queue = _queue.slice(1);
        _writing = true;
        // Write through a temp file and only replace the target when the bytes
        // differ. The compositor watches these fragments, so rewriting an
        // identical file still fires a full config reload (and re-applies the
        // output policy) for nothing.
        const script = `mkdir -p "${fragmentDir}" && cat > "${job.path}.tmp" << 'CANOPY_EOF'\n${job.content}CANOPY_EOF\nif [ -f "${job.path}" ] && cmp -s "${job.path}.tmp" "${job.path}"; then rm -f "${job.path}.tmp"; else mv -f "${job.path}.tmp" "${job.path}"; fi`;
        Proc.runCommand("mahogany-write-" + job.path, ["sh", "-c", script], (output, exitCode) => {
            root._writing = false;
            const ok = exitCode === 0;
            if (!ok)
                root.log.warn("failed to write", job.path, output);
            if (job.callback)
                job.callback(ok);
            root.drainQueue();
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
        // Mahogany names the wheel step in scroll units and its own default is 60,
        // while the settings page shows a multiplier. 1.0x is that default, so only
        // a changed value is written and the compositor keeps its own otherwise.
        if (s.mouseScrollFactor !== 1.0)
            mouse.push(["scroll_wheel_step", String(Math.round(60 * s.mouseScrollFactor))]);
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
        // "global" is Mahogany's own default, but writing it explicitly is what
        // clears a previous "window" choice - leaving the key out would keep it.
        if (s.keyboardTrackLayout === "window" || s.keyboardTrackLayout === "global")
            keyboard.push(["track_layout", quote(s.keyboardTrackLayout)]);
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
        if (settings.umbriel?.hideWhenTyping)
            cursor.push(["hide_when_typing", "true"]);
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
        const layout = [];
        const gap = SettingsData.umbrielLayoutGapsOverride;
        if (gap !== undefined && gap >= 0)
            layout.push(["gap", String(gap)]);
        pushTable(lines, "layout", layout);

        // Workspace policy is per output, so it goes in [output."<name>"] tables.
        // The compositor merges these with the ones outputs.toml writes, so the
        // two fragments never fight over the same keys - and writing them here
        // is what makes the layout card's controls take effect, because that
        // card calls writeLayout() and never writeOutputs().
        const live = (typeof WlrOutputService !== "undefined" && WlrOutputService.outputs) ? WlrOutputService.outputs : [];
        const policy = [];
        if (SettingsData.umbrielMinWorkspaces > 0) {
            policy.push(["workspaces", quote("dynamic")]);
            policy.push(["min_workspaces", String(SettingsData.umbrielMinWorkspaces)]);
        }
        if (SettingsData.umbrielCyclicWorkspaces)
            policy.push(["cyclic_workspaces", "true"]);
        // Empty means "leave the compositor's own default alone"; the compositor
        // defaults to vertical, so writing a value here would change it.
        if (SettingsData.umbrielWorkspaceAxis)
            policy.push(["workspace_axis", quote(SettingsData.umbrielWorkspaceAxis)]);
        if (policy.length > 0) {
            for (const output of live) {
                if (!output || !output.name)
                    continue;
                lines.push("[output." + quote(output.name) + "]");
                for (const field of policy)
                    lines.push(field[0] + " = " + field[1]);
                lines.push("");
            }
        }
        return lines.join("\n") + "\n";
    }

    // [output."<name>"] tables. Keyed by connector so the rule matches the same
    // physical output after a re-plug, with the profile identifier as fallback
    // for outputs that are not currently connected.
    function outputsFragment(outputsData) {
        const lines = ["# Written by Canopy from the settings pages. Edits here are overwritten.", ""];
        const live = (typeof WlrOutputService !== "undefined" && WlrOutputService.outputs) ? WlrOutputService.outputs : [];
        const used = {};
        for (const id in (outputsData || {})) {
            const entry = outputsData[id] || {};
            const baseName = outputConnectorName(id, entry, live);
            let key = baseName;
            let suffix = 2;
            while (used[key])
                key = baseName + " #" + (suffix++);
            used[key] = true;

            const fields = [];
            const mode = outputModeString(entry);
            const enabled = entry.enabled !== false && entry.disabled !== true && mode !== "";
            fields.push(["enabled", enabled ? "true" : "false"]);
            if (enabled) {
                fields.push(["mode", quote(mode)]);
                if (entry.logical) {
                    fields.push(["position", "[" + Math.round(entry.logical.x ?? 0) + ", " + Math.round(entry.logical.y ?? 0) + "]"]);
                    fields.push(["scale", real(entry.logical.scale ?? 1.0)]);
                    fields.push(["transform", quote(compositorTransform(entry.logical.transform))]);
                }
                fields.push(["vrr", quote(entry.vrr_enabled ? "always" : "disabled")]);
            }

            lines.push("[output." + quote(key) + "]");
            for (const field of fields)
                lines.push(field[0] + " = " + field[1]);
            lines.push("");
        }
        return lines.join("\n") + "\n";
    }

    function outputConnectorName(id, entry, live) {
        for (const output of live) {
            if (output && output.name === id)
                return id;
        }
        if (entry.make && entry.model) {
            const match = live.find(output => (output.make || "") === entry.make
                && (output.model || "") === entry.model
                && (!entry.serial || (output.serialNumber || "") === entry.serial));
            if (match)
                return match.name;
        }
        return id;
    }

    function outputModeString(entry) {
        if (entry.configured_mode)
            return entry.configured_mode;
        const modes = entry.modes || [];
        const index = entry.current_mode;
        const mode = (index !== undefined && index >= 0) ? modes[index] : null;
        if (!mode)
            return "";
        const mhz = mode.refresh_rate !== undefined ? mode.refresh_rate : (mode.refresh || 60000);
        return mode.width + "x" + mode.height + "@" + (mhz / 1000).toFixed(3);
    }

    function compositorTransform(name) {
        const names = ["Normal", "90", "180", "270", "Flipped", "Flipped90", "Flipped180", "Flipped270"];
        const values = ["normal", "90", "180", "270", "flipped", "flipped-90", "flipped-180", "flipped-270"];
        const index = names.indexOf(name);
        return index < 0 ? "normal" : values[index];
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

    // Scale keeps its full precision (wlr scales are fractions of 120).
    function real(value) {
        const parsed = Number(value);
        if (!isFinite(parsed))
            return "1.0";
        let text = parsed.toFixed(6).replace(/0+$/, "");
        if (text.endsWith("."))
            text += "0";
        return text;
    }
}
