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
            "enabled": true,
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
            "taskbarAlign": "center",
            "sectionIslands": true,
            "groupByApp": true,
            "separatePinnedAndRunningApps": true,
            "margin": 8,
            "spacing": 6,
            "itemSpacing": 6,
            "bottomGap": 0,
            "autoHide": false,
            "launcherEnabled": true,
            "widgets": [
                {
                    "id": "canopy_launcher",
                    "widgetId": "dockLauncher",
                    "enabled": true
                },
                {
                    "id": "canopy_apps",
                    "widgetId": "appsDock",
                    "enabled": true,
                    "runningAppsCurrentWorkspace": true
                },
                {
                    "id": "canopy_trash",
                    "widgetId": "dockTrash",
                    "enabled": true
                }
            ]
        }
    },
    {
        "id": "windows",
        "name": "Windows",
        "summary": "One taskbar across the bottom that is the whole interface: the start button and the running apps in the middle, tray, battery and clock at the right. No panel above it, no floating dock.",
        "bar": {
            "enabled": false
        },
        "dock": {
            "enabled": true,
            "position": 1,
            "mode": "taskbar",
            "taskbarAlign": "center",
            "sectionIslands": false,
            "groupByApp": true,
            "separatePinnedAndRunningApps": false,
            "margin": 0,
            "spacing": 6,
            "itemSpacing": 6,
            "bottomGap": 0,
            "autoHide": false,
            "launcherEnabled": true,
            "widgets": [
                {
                    "id": "windows_launcher",
                    "widgetId": "dockLauncher",
                    "enabled": true
                },
                {
                    "id": "windows_apps",
                    "widgetId": "appsDock",
                    "enabled": true,
                    "runningAppsCurrentWorkspace": true
                },
                {
                    "id": "windows_trash",
                    "widgetId": "dockTrash",
                    "enabled": false
                },
                {
                    "id": "windows_separator",
                    "widgetId": "separator",
                    "enabled": true
                },
                {
                    "id": "windows_tray",
                    "widgetId": "systemTray",
                    "enabled": true
                },
                {
                    "id": "windows_battery",
                    "widgetId": "battery",
                    "enabled": true
                },
                {
                    "id": "windows_clock",
                    "widgetId": "clock",
                    "enabled": true
                },
                {
                    "id": "windows_control",
                    "widgetId": "controlCenterButton",
                    "enabled": true
                }
            ]
        }
    },
    {
        "id": "macos",
        "name": "macOS",
        "summary": "A slim menu bar across the top with the status cluster at the right, and a floating dock at the bottom that hides until you reach for it.",
        "bar": {
            "enabled": true,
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
            "taskbarAlign": "center",
            // One dock, not three: macOS draws a single floating shelf and marks the
            // line between pinned and running with a rule inside it. Section islands
            // are what replace that rule, so they are off here and the separator entry
            // stays in the model.
            "sectionIslands": false,
            "groupByApp": true,
            "separatePinnedAndRunningApps": true,
            "margin": 10,
            "spacing": 8,
            "itemSpacing": 8,
            "bottomGap": 8,
            "autoHide": true,
            "launcherEnabled": true,
            "widgets": [
                {
                    "id": "macos_launcher",
                    "widgetId": "dockLauncher",
                    "enabled": true
                },
                {
                    "id": "macos_apps",
                    "widgetId": "appsDock",
                    "enabled": true,
                    "runningAppsCurrentWorkspace": true
                },
                {
                    "id": "macos_trash",
                    "widgetId": "dockTrash",
                    "enabled": true
                }
            ]
        }
    },
    {
        "id": "chromeos",
        "name": "ChromeOS",
        "summary": "One shelf floating at the bottom edge, only as wide as what it holds: the launcher and workspaces at the left, the window in the middle, status at the right. No panel above, no second surface.",
        "bar": {
            "enabled": false
        },
        "dock": {
            "enabled": true,
            "position": 1,
            "mode": "compact",
            "taskbarAlign": "center",
            // The shelf is one surface that carries its own status cluster, so it is
            // the dock that holds them - the same trick the taskbar uses - and there is
            // no panel above it.
            "sectionIslands": false,
            "groupByApp": true,
            "separatePinnedAndRunningApps": true,
            "margin": 0,
            "spacing": 8,
            "itemSpacing": 6,
            "bottomGap": 10,
            "autoHide": false,
            "launcherEnabled": true,
            "widgets": [
                {
                    "id": "chromeos_launcher",
                    "widgetId": "dockLauncher",
                    "enabled": true
                },
                {
                    "id": "chromeos_apps",
                    "widgetId": "appsDock",
                    "enabled": true,
                    "runningAppsCurrentWorkspace": true
                },
                {
                    "id": "chromeos_trash",
                    "widgetId": "dockTrash",
                    "enabled": false
                },
                {
                    "id": "chromeos_separator",
                    "widgetId": "separator",
                    "enabled": true
                },
                {
                    "id": "chromeos_tray",
                    "widgetId": "systemTray",
                    "enabled": true
                },
                {
                    "id": "chromeos_battery",
                    "widgetId": "battery",
                    "enabled": true
                },
                {
                    "id": "chromeos_clock",
                    "widgetId": "clock",
                    "enabled": true
                },
                {
                    "id": "chromeos_control",
                    "widgetId": "controlCenterButton",
                    "enabled": true
                }
            ]
        }
    },
    {
        "id": "ubuntu",
        "name": "Ubuntu",
        "summary": "A dock down the left edge for pinned and running apps, with a slim panel on top carrying workspaces, the clock and the status cluster.",
        "bar": {
            "enabled": true,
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
            "taskbarAlign": "center",
            "sectionIslands": true,
            "groupByApp": true,
            "separatePinnedAndRunningApps": true,
            "margin": 8,
            "spacing": 6,
            "itemSpacing": 6,
            "bottomGap": 0,
            "autoHide": true,
            "launcherEnabled": true,
            "widgets": [
                {
                    "id": "ubuntu_launcher",
                    "widgetId": "dockLauncher",
                    "enabled": true
                },
                {
                    "id": "ubuntu_apps",
                    "widgetId": "appsDock",
                    "enabled": true,
                    "runningAppsCurrentWorkspace": true
                },
                {
                    "id": "ubuntu_trash",
                    "widgetId": "dockTrash",
                    "enabled": true
                }
            ]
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
