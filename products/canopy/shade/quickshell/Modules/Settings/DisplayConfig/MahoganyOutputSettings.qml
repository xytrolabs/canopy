import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.Modules.Settings.Widgets

// Mahogany's per-output policy. The compositor reads these keys from the
// [output."<name>"] table the settings pages own, so they are written through
// the same fragment as the geometry - the user's config.toml is never edited.
SettingsCard {
    id: root

    property string outputName: ""
    property var outputData: null

    readonly property bool isDisabled: {
        void (DisplayConfigState.pendingChanges);
        return DisplayConfigState.getPendingValue(root.outputName, "disabled") === true;
    }
    // The policy keys live in the outputs fragment, not in the live wlr state, so
    // the saved parse is what the controls read back.
    readonly property var saved: {
        void (DisplayConfigState.savedParsedOutputs);
        return DisplayConfigState.findSavedParsedOutput(root.outputName) || ({});
    }
    readonly property string hdrMode: {
        void (DisplayConfigState.pendingChanges);
        const pending = DisplayConfigState.getPendingValue(root.outputName, "hdr");
        if (pending !== undefined)
            return pending;
        return saved.hdr ?? "off";
    }
    readonly property int bitDepth: {
        void (DisplayConfigState.pendingChanges);
        const pending = DisplayConfigState.getPendingValue(root.outputName, "bit_depth");
        if (pending !== undefined)
            return pending;
        return saved.bit_depth ?? 8;
    }
    readonly property bool tearing: {
        void (DisplayConfigState.pendingChanges);
        const pending = DisplayConfigState.getPendingValue(root.outputName, "tearing");
        if (pending !== undefined)
            return pending;
        return saved.tearing === true;
    }
    readonly property bool directScanout: {
        void (DisplayConfigState.pendingChanges);
        const pending = DisplayConfigState.getPendingValue(root.outputName, "direct_scanout");
        if (pending !== undefined)
            return pending;
        return saved.direct_scanout !== false;
    }
    readonly property bool focusAtStartup: {
        void (DisplayConfigState.pendingChanges);
        const pending = DisplayConfigState.getPendingValue(root.outputName, "focus_at_startup");
        if (pending !== undefined)
            return pending;
        return saved.focus_at_startup === true;
    }

    title: I18n.tr("Compositor", "noun, wayland compositor, section title and launcher logo option fallback")
    collapsible: true
    expanded: false

    SettingsToggleRow {
        text: I18n.tr("Disable output")
        enabled: checked || DisplayConfigState.canDisableOutput()
        description: (!checked && !DisplayConfigState.canDisableOutput()) ? (Object.keys(DisplayConfigState.outputs).length <= 1 ? I18n.tr("Cannot disable the only output") : I18n.tr("At least one output must remain enabled")) : ""
        checked: root.isDisabled
        onToggled: checked => DisplayConfigState.setPendingChange(root.outputName, "disabled", checked)
    }

    SettingsToggleRow {
        text: I18n.tr("Focus at startup")
        enabled: !root.isDisabled
        checked: root.focusAtStartup
        onToggled: checked => DisplayConfigState.setPendingChange(root.outputName, "focus_at_startup", checked)
    }

    SettingsDropdownRow {
        readonly property var hdrValues: ["off", "on", "auto", "fullscreen"]
        readonly property var hdrLabels: [I18n.tr("Off"), I18n.tr("On", "adjective, enabled state"), I18n.tr("Auto", "HDR mode that follows the content"), I18n.tr("Fullscreen only")]

        enabled: !root.isDisabled
        text: I18n.tr("HDR")
        description: I18n.tr("High dynamic range output, when the display reports support")
        options: hdrLabels
        currentValue: hdrLabels[Math.max(0, hdrValues.indexOf(root.hdrMode))]
        onValueChanged: value => {
            const index = hdrLabels.indexOf(value);
            if (index < 0)
                return;
            DisplayConfigState.setPendingChange(root.outputName, "hdr", hdrValues[index]);
        }
    }

    SettingsDropdownRow {
        enabled: !root.isDisabled
        text: I18n.tr("Bit depth")
        description: I18n.tr("10-bit needs a mode with the bandwidth for it")
        options: ["8-bit", "10-bit"]
        currentValue: root.bitDepth === 10 ? "10-bit" : "8-bit"
        onValueChanged: value => DisplayConfigState.setPendingChange(root.outputName, "bit_depth", value === "10-bit" ? 10 : 8)
    }

    SettingsToggleRow {
        enabled: !root.isDisabled
        text: I18n.tr("Allow tearing")
        description: I18n.tr("Let fullscreen games present frames without waiting for the next refresh")
        checked: root.tearing
        onToggled: checked => DisplayConfigState.setPendingChange(root.outputName, "tearing", checked)
    }

    SettingsToggleRow {
        enabled: !root.isDisabled
        text: I18n.tr("Direct scanout")
        description: I18n.tr("Let a fullscreen window bypass composition when nothing overlaps it")
        checked: root.directScanout
        onToggled: checked => DisplayConfigState.setPendingChange(root.outputName, "direct_scanout", checked)
    }
}
