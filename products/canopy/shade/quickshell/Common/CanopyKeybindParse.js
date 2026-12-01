.pragma library

// canopywc cheat-sheet reader.
//
// The shell's keybind UI is driven by `canopy keybinds show <provider>`, and the
// runtime only knows niri, Hyprland and mangowc. Canopy's compositor is neither:
// its binds live in ~/.config/canopywc/config.toml under [keybinds], a TOML table
// whose values are either a bare action string or an inline table with an
// `action` key. This module turns that file into the same {binds: {category: []}}
// shape the cheat sheet already renders, so Canopy gets a real, searchable,
// always-current list of its own shortcuts instead of an empty modal.
//
// The labels are written for humans on purpose: "Close the window", not
// "window-close". Anything unrecognised still shows up, under Other, with its raw
// action, so a bind added by the compositor is never silently dropped.

var CATEGORY_ORDER = ["Applications", "Shell", "Windows", "Workspaces", "Session", "Hardware", "Other"];

var ACTION_LABELS = {
    "overview-toggle": ["Workspaces", "Toggle the overview"],
    "window-close": ["Windows", "Close the window"],
    "window-focus-left": ["Windows", "Focus the window to the left"],
    "window-focus-right": ["Windows", "Focus the window to the right"],
    "window-focus-up": ["Windows", "Focus the window above"],
    "window-focus-down": ["Windows", "Focus the window below"],
    "window-move-left": ["Windows", "Move the window left"],
    "window-move-right": ["Windows", "Move the window right"],
    "window-move-up": ["Windows", "Move the window up"],
    "window-move-down": ["Windows", "Move the window down"],
    "window-toggle-maximize-to-edges": ["Windows", "Maximize to the edges"],
    "window-minimize": ["Windows", "Minimize the window"],
    "window-toggle-fullscreen": ["Windows", "Toggle fullscreen"],
    "window-toggle-floating": ["Windows", "Toggle floating"],
    "window-move-to-output-next": ["Windows", "Send to the next display"],
    "window-focus-next": ["Windows", "Focus the next window"],
    "window-focus-previous": ["Windows", "Focus the previous window"],
    "cheatsheet-toggle": ["Shell", "Show this cheat sheet"],
    "session-quit": ["Session", "Quit the session"]
};

// Shell IPC actions, keyed by the `qs ipc call <target> <method>` they use.
var IPC_LABELS = {
    "dock reveal": ["Shell", "Show the dock"],
    "dock toggle": ["Shell", "Toggle the dock"],
    "clipboard toggle": ["Shell", "Clipboard history"],
    "lock lock": ["Session", "Lock the screen"],
    "audio micmute": ["Hardware", "Mute the microphone"],
    "audio mute": ["Hardware", "Mute the output"],
    "dnd toggle": ["Shell", "Do not disturb"],
    "night toggle": ["Shell", "Night light"],
    "theme toggle": ["Shell", "Toggle light and dark"],
    "session toggleCaffeine": ["Session", "Keep the screen awake"],
    "session suspend": ["Session", "Suspend"],
    "session logout": ["Session", "Log out"],
    "session reboot": ["Session", "Restart"],
    "session poweroff": ["Session", "Shut down"],
    "keybinds toggle": ["Shell", "Show this cheat sheet"],
    "keybinds open": ["Shell", "Show this cheat sheet"],
    "island open systemState": ["Shell", "System state"],
    "island open notification": ["Shell", "Notifications"],
    "island open calendar": ["Shell", "Calendar"],
    "island open media": ["Shell", "Now playing"]
};

// Plain commands, matched by their first word so flags and quoting do not matter.
var COMMAND_LABELS = {
    "xdg-terminal-exec": ["Applications", "Open a terminal"],
    "alacritty": ["Applications", "Open a terminal"],
    "kitty": ["Applications", "Open a terminal"],
    "foot": ["Applications", "Open a terminal"],
    "ghostty": ["Applications", "Open a terminal"],
    "xdg-open": ["Applications", "Open the home folder"],
    "canopy-menu": ["Applications", "Open the Canopy menu"]
};

function stripQuotes(value) {
    if (value.length >= 2 && value.charAt(0) === '"' && value.charAt(value.length - 1) === '"')
        return value.substring(1, value.length - 1);
    if (value.length >= 2 && value.charAt(0) === "'" && value.charAt(value.length - 1) === "'")
        return value.substring(1, value.length - 1);
    return value;
}

// Pulls the action out of the right-hand side of a [keybinds] line: either
// "action-string" or { action = "...", repeat = false }. Array values (a press
// and a release pair) yield their first action.
function readAction(value) {
    const tableMatch = value.match(/action\s*=\s*"((?:[^"\\]|\\.)*)"/);
    if (tableMatch)
        return tableMatch[1];
    const listMatch = value.match(/^\s*\[\s*\{\s*action\s*=\s*"((?:[^"\\]|\\.)*)"/);
    if (listMatch)
        return listMatch[1];
    const stringMatch = value.match(/^\s*"((?:[^"\\]|\\.)*)"\s*,?\s*$/);
    if (stringMatch)
        return stringMatch[1];
    const singleMatch = value.match(/^\s*'([^']*)'\s*,?\s*$/);
    if (singleMatch)
        return singleMatch[1];
    return "";
}

function ipcCallTarget(action) {
    const match = action.match(/^(?:spawn|spawn_shell|exec)\s+(?:sh|bash|fish)\s+-c\s+['"]([^'"]*)['"]/);
    if (match)
        return match[1];
    const direct = action.match(/^(?:spawn|spawn_shell|exec)\s+(.*)$/);
    return direct ? direct[1] : "";
}

function firstWord(text) {
    const trimmed = text.trim();
    if (!trimmed)
        return "";
    return stripQuotes(trimmed.split(/\s+/)[0]);
}

function describe(action) {
    if (!action)
        return ["Other", ""];
    if (ACTION_LABELS[action])
        return ACTION_LABELS[action];

    const workspaceSwitch = action.match(/^workspace-switch\s+(\S+)$/);
    if (workspaceSwitch)
        return ["Workspaces", "Switch to workspace " + workspaceSwitch[1]];

    const workspaceSend = action.match(/^window-move-to-workspace\s+(\S+)$/);
    if (workspaceSend)
        return ["Workspaces", "Send the window to workspace " + workspaceSend[1]];

    const workspaceNext = action.match(/^workspace-(?:next|previous)$/);
    if (workspaceNext)
        return ["Workspaces", action === "workspace-next" ? "Next workspace" : "Previous workspace"];

    if (/^(spawn|spawn_shell|exec)\b/.test(action)) {
        const command = ipcCallTarget(action);

        // Chained commands ("lock; sleep 1; suspend") read better as the pair they
        // are than as the shell line they hide behind, so they are matched before
        // the single-IPC table gets a chance to see the first command only.
        if (/lock/.test(command) && /suspend/.test(command))
            return ["Session", "Lock, then suspend"];

        const ipc = command.match(/^qs\s+ipc\s+call\s+(\S+)\s+(\S+)(?:\s+(\S+))?/);
        if (ipc) {
            const long = ipc[3] ? ipc[1] + " " + ipc[2] + " " + ipc[3] : "";
            if (long && IPC_LABELS[long])
                return IPC_LABELS[long];
            const short = ipc[1] + " " + ipc[2];
            if (IPC_LABELS[short])
                return IPC_LABELS[short];
            return ["Shell", long || short];
        }

        if (/settings/.test(command))
            return ["Shell", "Open settings"];
        if (/canopy-screenshot|grim|scrot|screenshot/.test(command))
            return ["Hardware", "Screenshot"];

        const word = firstWord(command);
        if (COMMAND_LABELS[word])
            return COMMAND_LABELS[word];
        return ["Applications", command.length > 48 ? command.substring(0, 47) + "…" : command];
    }

    return ["Other", action];
}

function bindFromLine(chord, action) {
    const described = describe(action);
    return {
        "key": chord,
        "action": action,
        "desc": described[1],
        "label": described[1],
        "subcat": "",
        "category": described[0],
        "hideOnOverlay": false,
        "trigger": "",
        "releaseAction": ""
    };
}

// Parses the [keybinds] table. Anything before it, and every other table, is
// ignored, so the rest of the compositor config is free to look however it wants.
function parse(text) {
    const binds = {};
    if (!text)
        return {
            "binds": binds,
            "total": 0
        };

    const lines = text.split(/\r?\n/);
    let inKeybinds = false;
    let pendingChord = "";
    let pendingValue = "";
    let total = 0;

    for (let i = 0; i < lines.length; i++) {
        const raw = lines[i];
        const line = raw.replace(/\s+$/, "");
        const trimmed = line.replace(/^\s+/, "");

        if (trimmed.length === 0 || trimmed.charAt(0) === "#")
            continue;

        if (trimmed.charAt(0) === "[") {
            // A multi-line inline table inside [keybinds] is extremely unlikely,
            // but a stray open brace must not swallow the next table header.
            inKeybinds = /^\[keybinds\]$/i.test(trimmed.replace(/\s+/g, ""));
            continue;
        }

        if (!inKeybinds)
            continue;

        if (pendingChord === "") {
            const entry = trimmed.match(/^"((?:[^"\\]|\\.)*)"\s*=\s*(.+)$/);
            if (!entry)
                continue;
            pendingChord = entry[1];
            pendingValue = entry[2];
        } else {
            // Continuation of an inline table that spanned lines: keep appending
            // until the braces balance out.
            pendingValue += " " + trimmed;
        }

        const open = (pendingValue.match(/\{/g) || []).length;
        const close = (pendingValue.match(/\}/g) || []).length;
        if (pendingValue.trim().charAt(0) === "{" && open > close)
            continue;

        const action = readAction(pendingValue);
        const chord = pendingChord;
        pendingChord = "";
        pendingValue = "";
        if (!chord || !action)
            continue;

        const bind = bindFromLine(chord, action);
        if (!binds[bind.category])
            binds[bind.category] = [];
        binds[bind.category].push(bind);
        total++;
    }

    // Keep the categories in reading order, and the binds alphabetical within each
    // one so the list is stable between openings.
    const ordered = {};
    for (let c = 0; c < CATEGORY_ORDER.length; c++) {
        const name = CATEGORY_ORDER[c];
        if (!binds[name])
            continue;
        binds[name].sort((left, right) => {
            const a = (left.desc || left.action || "").toLowerCase();
            const b = (right.desc || right.action || "").toLowerCase();
            return a < b ? -1 : a > b ? 1 : 0;
        });
        ordered[name] = binds[name];
    }
    return {
        "binds": ordered,
        "total": total
    };
}
