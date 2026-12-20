.pragma library

// Canopy Look — the layout identities Canopy ships with.
//
// A preset is nothing but a set of values for settings that already exist, so
// applying one is a plain write through the settings store: no new machinery, no
// second source of truth, and anything a preset does not name keeps the user's
// value. That is what makes "put it back the way Canopy ships it" safe to offer
// next to the individual sliders instead of replacing them.
//
// Which one is active is remembered in `canopyLook`. Changing a slider afterwards
// does not clear it — a preset is a starting point, not a lock.

// The layouts are the desktops people actually arrive from - Windows, macOS,
// ChromeOS, Ubuntu - plus Canopy's own. They are named after what they imitate
// rather than after a shape ("focus", "minimal"), because a person picking a layout
// is answering "what does this feel like", not "how round do I want the corners".
//
// Position values are SettingsData.Position: 0 top, 1 bottom, 2 left, 3 right.
var PRESETS = [
    {
        "id": "canopy",
        "name": "Canopy",
        "summary": "One panel across the top edge, squared and flush, with a floating dock split into islands: pinned, running and minimized read as separate surfaces.",
        "bar": {
            "position": 0,
            "barInsetPadding": 0,
            "squareCorners": true,
            "attachToScreenEdge": true,
            "innerPadding": 2,
            "bottomGap": 0,
            "barLengthMode": "full",
            "spacing": 4,
            "widgetStyle": "pills",
            "leftWidgets": ["launcherButton", "workspaceSwitcher", "focusedWindow"],
            "centerWidgets": ["music", "clock", "weather"],
            "rightWidgets": ["systemTray", "clipboard", "cpuUsage", "memUsage", "notificationButton", "battery", "controlCenterButton"]
        },
        "dock": {
            "enabled": true,
            "position": 1,
            "mode": "compact",
            "sectionIslands": true,
            "groupByApp": true,
            "separatePinnedAndRunningApps": true,
            "margin": 8,
            "spacing": 6,
            "itemSpacing": 6,
            "bottomGap": 0,
            "autoHide": false,
            "launcherEnabled": true
        }
    },
    {
        "id": "windows",
        "name": "Windows",
        "summary": "One taskbar along the bottom: start at the left, running tasks in the middle, tray and clock at the right. No dock — the taskbar is the dock.",
        "bar": {
            "position": 1,
            "barInsetPadding": 0,
            "squareCorners": true,
            "attachToScreenEdge": true,
            "innerPadding": 3,
            "bottomGap": 0,
            "barLengthMode": "full",
            "spacing": 4,
            "widgetStyle": "pills",
            "leftWidgets": ["launcherButton", "workspaceSwitcher"],
            "centerWidgets": ["focusedWindow"],
            "rightWidgets": ["systemTray", "clipboard", "cpuUsage", "memUsage", "notificationButton", "battery", "controlCenterButton", "clock"]
        },
        "dock": {
            "enabled": false,
            "position": 1,
            "mode": "compact",
            "sectionIslands": true,
            "autoHide": true
        }
    },
    {
        "id": "macos",
        "name": "macOS",
        "summary": "A slim menu bar across the top with the status cluster at the right, and a floating dock at the bottom that hides until you reach for it.",
        "bar": {
            "position": 0,
            "barInsetPadding": 0,
            "squareCorners": true,
            "attachToScreenEdge": true,
            "innerPadding": 1,
            "bottomGap": 0,
            "barLengthMode": "full",
            "spacing": 4,
            "widgetStyle": "pills",
            "leftWidgets": ["launcherButton", "focusedWindow"],
            "centerWidgets": ["clock"],
            "rightWidgets": ["systemTray", "clipboard", "cpuUsage", "memUsage", "notificationButton", "battery", "controlCenterButton"]
        },
        "dock": {
            "enabled": true,
            "position": 1,
            "mode": "compact",
            "sectionIslands": true,
            "margin": 10,
            "spacing": 8,
            "itemSpacing": 8,
            "bottomGap": 8,
            "autoHide": true,
            "launcherEnabled": true
        }
    },
    {
        "id": "chromeos",
        "name": "ChromeOS",
        "summary": "One shelf floating at the bottom edge, only as wide as what it holds: the launcher and workspaces at the left, the window in the middle, status at the right. No panel above, no second surface.",
        "bar": {
            "position": 1,
            "barInsetPadding": 0,
            "squareCorners": false,
            "attachToScreenEdge": false,
            "innerPadding": 4,
            "bottomGap": 10,
            "barLengthMode": "fit",
            "spacing": 4,
            "widgetStyle": "pills",
            "leftWidgets": ["launcherButton", "workspaceSwitcher"],
            "centerWidgets": ["focusedWindow"],
            "rightWidgets": ["systemTray", "battery", "clock", "controlCenterButton"]
        },
        "dock": {
            "enabled": false
        }
    },
    {
        "id": "ubuntu",
        "name": "Ubuntu",
        "summary": "A dock down the left edge for pinned and running apps, with a slim panel on top carrying workspaces, the clock and the status cluster.",
        "bar": {
            "position": 0,
            "barInsetPadding": 0,
            "squareCorners": true,
            "attachToScreenEdge": true,
            "innerPadding": 2,
            "bottomGap": 0,
            "barLengthMode": "full",
            "spacing": 4,
            "widgetStyle": "pills",
            "leftWidgets": ["workspaceSwitcher", "focusedWindow"],
            "centerWidgets": ["clock"],
            "rightWidgets": ["systemTray", "clipboard", "cpuUsage", "memUsage", "notificationButton", "battery", "controlCenterButton"]
        },
        "dock": {
            "enabled": true,
            "position": 2,
            "mode": "compact",
            "sectionIslands": true,
            "margin": 8,
            "spacing": 6,
            "itemSpacing": 6,
            "bottomGap": 0,
            "autoHide": true,
            "launcherEnabled": true
        }
    }
];

var DEFAULT_ID = "canopy";

function ids() {
    const out = [];
    for (let i = 0; i < PRESETS.length; i++) out.push(PRESETS[i].id);
    return out;
}

function names() {
    const out = [];
    for (let i = 0; i < PRESETS.length; i++) out.push(PRESETS[i].name);
    return out;
}

function byId(id) {
    for (let i = 0; i < PRESETS.length; i++) {
        if (PRESETS[i].id === id)
            return PRESETS[i];
    }
    return null;
}

function indexOf(id) {
    for (let i = 0; i < PRESETS.length; i++) {
        if (PRESETS[i].id === id)
            return i;
    }
    return 0;
}
