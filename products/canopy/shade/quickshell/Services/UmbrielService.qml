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
    // Mahogany publishes an `overview` event with {open}. The shell had no idea the
    // overview existed on this compositor, so "show on overview" and the overview
    // button were dead on the desktop Canopy ships.
    property bool overviewOpen: false
    // Mahogany publishes the keyboard layout list and the active index as a
    // `keyboard_layout` event, and has a `keyboard-layout-next` action. Without
    // these the layout widget and the keyboard page had nothing to read on the
    // compositor Canopy ships.
    property var keyboardLayoutNames: []
    property int keyboardLayoutIndex: -1
    readonly property string focusedOutput: workspaces.find(ws => ws.focused)?.output ?? ""

    DCommon.DSocket {
        path: root.socketPath
        connected: root.active && root.socketPath !== ""

        onConnectionStateChanged: {
            if (linkUp)
                send({
                    "cmd": "subscribe",
                    "events": ["workspaces", "windows", "overview", "keyboard_layout"]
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
        case "overview":
            overviewOpen = message.data?.open === true;
            return;
        case "keyboard_layout":
            keyboardLayoutNames = message.data?.names ?? [];
            keyboardLayoutIndex = message.data?.current_index ?? -1;
            return;
        }
    }

    function action(...words) {
        const binary = CompositorService.isUmbriel ? "canopywc" : "umbriel";
        // CANOPY_SOCKET is shared: canopywc exports it for its own socket, but the
        // runtime publishes a socket under the same name, so in a live session it
        // points at the runtime. `canopywc msg` then talks to the wrong socket and
        // every action - workspace switching, window focus, DPMS - fails with
        // "malformed response". Hand the compositor's own socket to the child
        // explicitly, which works whatever the installed binary prefers.
        const command = socketPath !== "" ? ["env", "CANOPY_SOCKET=" + socketPath, binary, "msg", ...words] : [binary, "msg", ...words];
        Proc.runCommand(null, command, (output, exitCode) => {
            if (exitCode !== 0)
                log.warn(binary, "msg", words.join(" "), "exited with", exitCode, output);
        }, 0);
    }
}
