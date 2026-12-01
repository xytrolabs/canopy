pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services

// Mahogany's IPC client for Shade.
//
// Mahogany (canopywc) answers on its own socket through `canopywc msg`, not in any
// of the vocabularies the other backends speak — niri's JSON, Hyprland's dispatch
// language, MangoWC's `watch` streams. Every query here is a one-shot call with
// `--json`, and the compositor replies `{"ok": ...}` on success or `{"err": ...}`
// when it cannot answer at all.
//
// Read-only on purpose. This service reports the desktop; it does not change it.
// Dispatching from the shell is a separate decision with its own failure modes, and
// pretending otherwise is how a desktop ends up in states neither side expects.
//
// If the running compositor predates the queries (an older canopywc keeps serving
// the session after the payload was updated), the first call says so once and the
// service stays quiet instead of filling the log every 800 ms.
Singleton {
    id: root

    readonly property var log: Log.scoped("MahoganyService")

    readonly property bool available: CompositorService.isMahogany

    // True until a query comes back with "unknown action" — i.e. the answers are
    // not there yet, not that the desktop is empty.
    property bool queriesSupported: true

    property var workspaces: []
    property var clients: []
    property var focusedClient: null

    readonly property var activeWorkspace: {
        for (let i = 0; i < root.workspaces.length; i++) {
            if (root.workspaces[i].active)
                return root.workspaces[i];
        }
        return null;
    }
    readonly property int activeWorkspaceId: root.activeWorkspace ? root.activeWorkspace.id : 0

    function refresh() {
        if (!root.available || !root.queriesSupported)
            return;
        workspacesQuery.running = true;
        windowsQuery.running = true;
        focusedQuery.running = true;
    }

    function apply(payload, applyFn, what, nullOnErr) {
        const text = (payload ?? "").trim();
        if (text.length === 0)
            return;   // process still running, or nothing to say
        if (text.startsWith("error:")) {
            if (root.queriesSupported) {
                root.queriesSupported = false;
                root.log.warn(what + ": " + text + " — the running canopywc predates this query; restart the session to pick up the installed build");
            }
            return;
        }
        let parsed = null;
        try {
            parsed = JSON.parse(text);
        } catch (e) {
            root.log.warn(what + ": reply is not JSON: " + text.slice(0, 120));
            return;
        }
        if (parsed && parsed.err !== undefined) {
            // "no focused window" is an answer, not a failure: the desktop has no
            // focus, and a stale title bar would be a lie.
            if (nullOnErr)
                applyFn(null);
            return;
        }
        if (parsed && parsed.ok !== undefined)
            applyFn(parsed.ok);
    }

    Timer {
        interval: 800
        running: root.available && root.queriesSupported
        repeat: true
        onTriggered: root.refresh()
    }

    Component.onCompleted: root.refresh()

    Process {
        id: workspacesQuery
        command: ["canopywc", "msg", "--json", "workspaces"]
        stdout: StdioCollector {
            onStreamFinished: root.apply(text, value => root.workspaces = value, "workspaces")
        }
        stderr: StdioCollector {
            onStreamFinished: root.apply(text, value => { }, "workspaces", false)
        }
    }

    Process {
        id: windowsQuery
        command: ["canopywc", "msg", "--json", "windows"]
        stdout: StdioCollector {
            onStreamFinished: root.apply(text, value => root.clients = value, "windows")
        }
        stderr: StdioCollector {
            onStreamFinished: root.apply(text, value => { }, "windows", false)
        }
    }

    Process {
        id: focusedQuery
        command: ["canopywc", "msg", "--json", "focused-window"]
        stdout: StdioCollector {
            onStreamFinished: root.apply(text, value => root.focusedClient = value, "focused-window", true)
        }
        stderr: StdioCollector {
            onStreamFinished: root.apply(text, value => root.focusedClient = null, "focused-window", false)
        }
    }
}
