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

    // Where the shipped effect gallery lives. A user install puts it under
    // ~/.local/share/canopy/effects, a system install under /usr/local/share.
    // The fragment has to name the directory that actually exists: an include
    // of a missing preset file leaves the preset undefined, and selecting an
    // undefined effect makes the whole compositor config invalid.
    property string galleryDir: ""
    property var galleryPresets: ({})
    property bool _galleryProbed: false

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
    function effectsPath() {
        return fragmentDir + "/effects.toml";
    }
    function colorsPath() {
        return fragmentDir + "/colors.toml";
    }
    function desktopIconsPath() {
        return fragmentDir + "/desktopicons.toml";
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

    function writeEffects() {
        if (!available)
            return;
        if (!_galleryProbed) {
            probeGallery(() => write(effectsPath(), effectsFragment()));
            return;
        }
        write(effectsPath(), effectsFragment());
    }

    // The compositor's own chrome - title bars, borders, the overview, the
    // cheatsheet - follows the shell's palette. No other desktop can do this:
    // the shell and the compositor are the same product here.
    function writeColors() {
        if (!available)
            return;
        write(colorsPath(), colorsFragment());
    }

    // A layer-shell surface is per output, not per workspace, so the desktop icon
    // grid is visible on every workspace unless the compositor is told otherwise.
    // A [[layer_rule]] naming a workspace binds it: Mahogany toggles the surface's
    // scene node as the active workspace changes, so the surface stays mapped and
    // a switch costs no configure.
    function writeDesktopIcons() {
        if (!available)
            return;
        write(desktopIconsPath(), desktopIconsFragment());
    }

    // Lists the gallery once: the directory, then one "kind/name" per preset.
    // The layout is effects/<kind>/<name>/effect.toml, so the preset file sits
    // three levels below the gallery root.
    function probeGallery(callback) {
        const script = 'for d in "$HOME/.local/share/canopy/effects" "${XDG_DATA_HOME:-$HOME/.local/share}/canopy/effects" "/usr/local/share/canopy/effects"; do [ -d "$d" ] || continue; echo "$d"; find "$d" -mindepth 3 -maxdepth 3 -name effect.toml 2>/dev/null | sort; break; done';
        Proc.runCommand("mahogany-gallery", ["sh", "-c", script], (output, exitCode) => {
            const lines = (exitCode === 0 ? output : "").split("\n").map(line => line.trim()).filter(line => line !== "");
            const dir = lines.length > 0 ? lines[0] : "";
            const presets = {};
            for (const line of lines.slice(1)) {
                const rel = line.startsWith(dir + "/") ? line.slice(dir.length + 1) : line;
                const parts = rel.split("/");
                if (parts.length < 3)
                    continue;
                const kind = parts[0];
                const name = parts[1];
                if (!presets[kind])
                    presets[kind] = [];
                if (!presets[kind].includes(name))
                    presets[kind].push(name);
            }
            root.galleryDir = dir;
            root.galleryPresets = presets;
            root._galleryProbed = true;
            if (callback)
                callback();
        });
    }

    Component.onCompleted: {
        // The gallery is a directory on disk, not a compositor feature, so it is
        // probed unconditionally: compositor detection may not have finished yet
        // when this singleton is constructed.
        probeGallery();
        // If the compositor was already detected before this singleton existed,
        // onAvailableChanged will not fire - write the palette now.
        if (available)
            writeColors();
    }

    // The palette is the one fragment that has to be written without the user
    // touching a setting: the compositor draws its own chrome, so the theme the
    // shell picked is the theme the whole desktop uses. Only the palette - the
    // other fragments are written when a control changes, so a hand-edited
    // config.toml is never clobbered by defaults.
    onAvailableChanged: {
        if (available) {
            writeColors();
            writeDesktopIcons();
        }
    }

    // QtObject has no default property, so a child has to be named. The palette
    // the shell picked is the palette the compositor draws its own chrome with.
    readonly property Connections themeConnection: Connections {
        target: Theme
        function onCurrentThemeChanged() {
            root.writeColors();
        }
        function onIsLightModeChanged() {
            root.writeColors();
        }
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
        writeEffects();
        writeColors();
        writeDesktopIcons();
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

        // Accessibility filters. Every key is off by default, so an ordinary
        // session writes nothing here and the compositor keeps its own defaults.
        const accessibility = [];
        if (s.accessibilityStickyKeys)
            accessibility.push(["sticky_keys", "true"]);
        if (s.accessibilityBounceKeys) {
            accessibility.push(["bounce_keys", "true"]);
            accessibility.push(["bounce_keys_delay_ms", String(s.accessibilityBounceKeysDelay)]);
        }
        if (s.accessibilitySlowKeys) {
            accessibility.push(["slow_keys", "true"]);
            accessibility.push(["slow_keys_delay_ms", String(s.accessibilitySlowKeysDelay)]);
        }
        pushTable(lines, "input.accessibility", accessibility);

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
        // Mahogany's tiling layouts. Empty leaves the compositor's own default
        // (the seeded config ships stacking).
        if (SettingsData.umbrielLayoutMode)
            layout.push(["mode", quote(SettingsData.umbrielLayoutMode)]);
        pushTable(lines, "layout", layout);

        // Mahogany's own blur. It is not ext-background-effect: the compositor
        // blurs its own chrome - title bars, the overview, dialogs - and this is
        // the only desktop where the shell can drive that. Written only when it
        // differs from the seeded default, so an untouched install leaves the
        // user's config.toml authoritative.
        const blur = [];
        if (SettingsData.umbrielBlurEnabled !== true)
            blur.push(["enabled", "false"]);
        if (SettingsData.umbrielBlurRadius !== 8)
            blur.push(["radius", String(SettingsData.umbrielBlurRadius)]);
        if (SettingsData.umbrielBlurPasses !== 2)
            blur.push(["passes", String(SettingsData.umbrielBlurPasses)]);
        if (Math.abs(SettingsData.umbrielBlurNoise - 0.03) > 0.001)
            blur.push(["noise", number(SettingsData.umbrielBlurNoise)]);
        if (Math.abs(SettingsData.umbrielBlurBrightness - 1.02) > 0.001)
            blur.push(["brightness", number(SettingsData.umbrielBlurBrightness)]);
        if (Math.abs(SettingsData.umbrielBlurSaturation - 1.15) > 0.001)
            blur.push(["saturation", number(SettingsData.umbrielBlurSaturation)]);
        pushTable(lines, "appearance.blur", blur);

        const shadow = [];
        if (SettingsData.umbrielShadowEnabled !== true)
            shadow.push(["enabled", "false"]);
        if (SettingsData.umbrielShadowSoftness !== 24)
            shadow.push(["softness", String(SettingsData.umbrielShadowSoftness)]);
        if (SettingsData.umbrielShadowOffsetY !== 6)
            shadow.push(["offset_y", String(SettingsData.umbrielShadowOffsetY)]);
        pushTable(lines, "appearance.shadow", shadow);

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

    // The effect slots. A preset is only referenced when the gallery actually
    // carries it: naming an undefined effect makes the compositor reject the
    // whole configuration, which would take the desktop down with it.
    function effectsFragment() {
        const lines = ["# Written by Canopy from the settings pages. Edits here are overwritten.", ""];
        const s = SettingsData;
        const slots = [
            ["border", s.umbrielEffectsBorder],
            ["window", s.umbrielEffectsWindow],
            ["screen", s.umbrielEffectsScreen],
            ["cursor", s.umbrielEffectsCursor]
        ];
        const chosen = [];
        for (const [slot, name] of slots) {
            if (!name)
                continue;
            const available = galleryPresets[slot] || [];
            if (!available.includes(name)) {
                log.warn("effect preset", name, "is not in the gallery; leaving", slot, "alone");
                continue;
            }
            chosen.push([slot, name]);
        }

        if (chosen.length > 0 && galleryDir) {
            lines.push("[include.optional]");
            lines.push("files = [");
            for (const [slot, name] of chosen)
                lines.push("  " + quote(galleryDir + "/" + slot + "/" + name + "/effect.toml") + ",");
            lines.push("]");
            lines.push("");
        }

        const effects = [];
        for (const [slot, name] of chosen)
            effects.push([slot, quote(name)]);
        if (s.umbrielEffectsMaxFps > 0)
            effects.push(["max_fps", String(s.umbrielEffectsMaxFps)]);
        if (s.umbrielEffectsInCapture)
            effects.push(["in_capture", "true"]);
        if (s.umbrielEffectsBorderUnfocused)
            effects.push(["border_unfocused", "true"]);
        pushTable(lines, "effects", effects);
        return lines.join("\n") + "\n";
    }

    // The compositor's own chrome follows the shell's palette. This is the one
    // thing a shell on somebody else's compositor cannot do: the title bars, the
    // window borders, the overview and the cheatsheet are drawn by Mahogany, so
    // the palette the shell picked is the palette the whole desktop uses.
    function colorsFragment() {
        const lines = ["# Written by Canopy from the settings pages. Edits here are overwritten.", ""];
        const t = Theme;
        const colors = [
            ["background", hex(t.surface)],
            ["text_primary", hex(t.surfaceText)],
            ["text_muted", hex(t.surfaceVariantText)],
            ["accent_primary", hex(t.primary)],
            ["accent_secondary", hex(t.secondary)],
            ["warning", hex(t.warning)],
            ["error", hex(t.error)],
            ["insert_hint", hex(t.primary, 0.5)],
            ["backdrop", hex(t.background)],
            ["shadow", hex("#000000", 0.5)]
        ];
        pushTable(lines, "colors", colors);

        // A focused window is outlined in the accent; unfocused is a hairline.
        pushTable(lines, "colors.border", [
            ["focused", hex(t.primary)],
            ["unfocused", hex(t.outline)],
            ["outer", hex(t.surface)]
        ]);

        // The title bar is translucent so the blur behind it shows through.
        pushTable(lines, "colors.title_bar", [
            ["background", hex(t.surfaceContainerHigh, 0.85)],
            ["background_unfocused", hex(t.surface)],
            ["text", hex(t.surfaceText)],
            ["text_unfocused", hex(t.surfaceVariantText)],
            ["close", hex(t.error)],
            ["close_glyph", hex(t.surface)],
            ["close_glyph_hover", hex(t.surface)],
            ["maximize", hex(t.secondary)],
            ["maximize_glyph", hex(t.surface)],
            ["maximize_glyph_hover", hex(t.surface)],
            ["minimize", hex(t.tertiary)],
            ["minimize_glyph", hex(t.surface)],
            ["minimize_glyph_hover", hex(t.surface)]
        ]);

        pushTable(lines, "colors.overview", [
            ["background_tint", hex(t.background, 0.19)],
            ["workspace_background", hex("#000000", 0.27)],
            ["badge", hex(t.primary)]
        ]);

        pushTable(lines, "colors.tab_bar", [
            ["background", hex(t.surfaceContainerHigh)],
            ["text", hex(t.surfaceVariantText)],
            ["active", hex(t.primary)],
            ["active_text", hex(t.surface)],
            ["active_unfocused", hex(t.outline)],
            ["active_unfocused_text", hex(t.surfaceText)],
            ["urgent", hex(t.error)],
            ["urgent_text", hex(t.surface)]
        ]);
        return lines.join("\n") + "\n";
    }

    // The desktop icon grid's workspace binding. A layer-shell surface is per
    // output, so without this rule the grid is on every workspace the output
    // shows. `match.workspace` names the one workspace it belongs to; Mahogany
    // toggles the surface's scene node as the active workspace changes, so the
    // surface stays mapped and a switch costs no configure.
    //
    // An empty workspace name writes no rule at all: the grid then follows every
    // workspace, which is what a layer surface does on its own.
    function desktopIconsFragment() {
        const lines = ["# Written by Canopy from the settings pages. Edits here are overwritten.", ""];
        const workspace = (SettingsData.desktopIconsWorkspace || "").trim();
        if (!SettingsData.desktopIconsEnabled || workspace === "")
            return lines.join("\n") + "\n";
        lines.push("[[layer_rule]]");
        lines.push("match.namespace = " + quote("^canopy:desktop-icons$"));
        lines.push("match.layer = " + quote("background"));
        lines.push("match.workspace = " + quote(workspace));
        lines.push("");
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
                // Mahogany's own per-output policy. Written only when it differs
                // from the compositor's default, so an untouched output keeps the
                // compositor's own behaviour.
                if (entry.hdr && entry.hdr !== "off")
                    fields.push(["hdr", quote(entry.hdr)]);
                if (entry.bit_depth === 10)
                    fields.push(["bit_depth", "10"]);
                if (entry.tearing === true)
                    fields.push(["tearing", "true"]);
                if (entry.direct_scanout === false)
                    fields.push(["direct_scanout", "false"]);
                if (entry.focus_at_startup === true)
                    fields.push(["focus_at_startup", "true"]);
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

    // A QML colour as the compositor's #RRGGBBAA, quoted for TOML. Qt's
    // color.toString() drops the alpha, and the compositor's translucent surfaces
    // need it. The quotes are not optional: TOML has no bare hex literal, so an
    // unquoted #1a1110ff is a parse error that fails the whole config load and
    // takes the session down with it.
    function hex(color, alpha) {
        const c = (typeof color === "string") ? Qt.color(color) : color;
        const a = alpha === undefined ? c.a : alpha;
        const channel = value => {
            const byte = Math.round(Math.max(0, Math.min(1, value)) * 255);
            return (byte < 16 ? "0" : "") + byte.toString(16);
        };
        return quote("#" + channel(c.r) + channel(c.g) + channel(c.b) + channel(a));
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
