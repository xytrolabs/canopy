pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import qs.DCommon.Common as DCommon

Singleton {
    id: root
    readonly property var log: Log.scoped("UmbrielService")

    // Canopy's compositor is canopywc, a fork of Umbriel: it publishes its socket
    // as CANOPY_SOCKET and answers through `canopywc msg`. Reading only
    // UMBRIEL_SOCKET left this service permanently disconnected on Canopy, so
    // workspaces, the window list and every action it sends went nowhere.
    //
    // CANOPY_SOCKET is shared: canopywc exports it for *its* socket, and the
    // runtime's backend also wanted a socket under that name (it now publishes
    // CANOPY_RUNTIME_SOCKET instead). The compositor-specific name is forwarded
    // as CANOPY_COMPOSITOR_SOCKET, so prefer it and keep the rest as fallbacks.
    readonly property string socketPath: Quickshell.env("CANOPY_COMPOSITOR_SOCKET") || Quickshell.env("UMBRIEL_SOCKET") || Quickshell.env("CANOPY_SOCKET") || ""

    property bool active: false
    property var workspaces: []
    property var windows: []
    readonly property string focusedOutput: workspaces.find(ws => ws.focused)?.output ?? ""

    DCommon.DSocket {
        path: root.socketPath
        connected: root.active && root.socketPath !== ""

        onConnectionStateChanged: {
            if (linkUp)
                send({
                    "cmd": "subscribe",
                    "events": ["workspaces", "windows"]
                });
        }

        parser: SplitParser {
            onRead: line => root._handleEvent(line)
        }
    }

    function _handleEvent(line) {
        let message;
        try {
            message = JSON.parse(line);
        } catch (e) {
            log.warn("Failed to parse event:", e);
            return;
        }
        switch (message.event) {
        case "workspaces":
            workspaces = message.data;
            return;
        case "windows":
            windows = message.data;
            return;
        }
    }

    function action(...words) {
        const binary = CompositorService.isUmbriel ? "canopywc" : "umbriel";
        Proc.runCommand(null, [binary, "msg", ...words], (output, exitCode) => {
            if (exitCode !== 0)
                log.warn(binary, "msg", words.join(" "), "exited with", exitCode);
        }, 0);
    }
}
