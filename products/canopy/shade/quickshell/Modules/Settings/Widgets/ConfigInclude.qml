import QtCore
import QtQuick
import qs.Common
import qs.Services
import "../../../Common/ConfigIncludeResolve.js" as ConfigIncludeResolve

QtObject {
    id: root

    required property string includeKind
    property string procTag: includeKind + "-include"
    property bool autoCheck: true
    property string warningCategory: "hyprland-migration"
    property var status: defaultStatus()
    property bool checking: false
    property bool fixing: false

    readonly property bool compositorSupported: ConfigIncludeResolve.includeSpec(includeKind, CompositorService.compositor) !== null
    // Mahogany has no include spec because the shell does not have to repair its
    // config: MahoganyService writes the fragment directly and the seeded config
    // already pulls it in through [include.optional]. Treating that as "not
    // included" left every input and cursor row disabled on Canopy's own
    // compositor, which is the one place they are supposed to work.
    readonly property bool included: status.included === true || CompositorService.isUmbriel
    readonly property bool readOnly: CompositorService.isHyprland && !HyprlandService.luaConfigActive
    readonly property string fragmentLabel: "canopy/" + includeKind

    signal fixed

    function defaultStatus() {
        return {
            "exists": false,
            "included": false
        };
    }

    function applyStatus(canopyStatus) {
        if (!canopyStatus)
            return;
        status = {
            "exists": canopyStatus.exists,
            "included": canopyStatus.included
        };
    }

    function configDir() {
        return Paths.strip(StandardPaths.writableLocation(StandardPaths.ConfigLocation));
    }

    function check() {
        const args = ConfigIncludeResolve.resolveIncludeArgs(includeKind, CompositorService.compositor);
        if (!args) {
            status = defaultStatus();
            return;
        }
        checking = true;
        Proc.runCommand("check-" + procTag, [Proc.canopyBin, "config", "resolve-include", ...args], (output, exitCode) => {
            checking = false;
            if (exitCode !== 0) {
                status = defaultStatus();
                return;
            }
            try {
                status = JSON.parse(output.trim());
            } catch (e) {
                status = defaultStatus();
            }
        });
    }

    function showReadOnlyWarning() {
        ToastService.showWarning(I18n.tr("%1 not found").arg("hyprland.lua"), I18n.tr("Run %1 to create it before changing these settings.", "hyprland.lua missing warning, %1 is a command").arg("canopy setup"), "canopy setup", warningCategory);
    }

    function fix() {
        if (readOnly) {
            showReadOnlyWarning();
            return;
        }
        const compositor = CompositorService.compositor;
        const mango = compositor === "mango";
        const dir = mango ? MangoService.configDir : configDir();
        const configName = mango ? MangoService.configName : "";
        const paths = ConfigIncludeResolve.includePaths(includeKind, compositor, dir, configName);
        if (!paths)
            return;
        const unixTime = Math.floor(Date.now() / 1000);
        const script = ConfigIncludeResolve.repairScriptFor(includeKind, compositor, dir, paths.configFile + ".backup" + unixTime, configName, Proc.canopyBin);
        fixing = true;
        Proc.runCommand("fix-" + procTag, ["sh", "-c", script], (output, exitCode) => {
            fixing = false;
            if (exitCode !== 0)
                return;
            if (autoCheck)
                check();
            fixed();
        });
    }

    Component.onCompleted: {
        if (autoCheck && compositorSupported)
            check();
    }
}
