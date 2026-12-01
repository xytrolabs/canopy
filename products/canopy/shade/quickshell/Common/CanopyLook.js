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

var PRESETS = [
    {
        "id": "canopy",
        "name": "Canopy",
        "summary": "One panel across the whole screen edge, squared corners, and a floating dock split into islands: pinned, running and minimized read as separate surfaces.",
        "bar": {
            "barInsetPadding": 0,
            "squareCorners": true,
            "attachToScreenEdge": true,
            "innerPadding": 2,
            "bottomGap": 0
        },
        "dock": {
            "enabled": true,
            "mode": "compact",
            "sectionIslands": true,
            "margin": 8,
            "spacing": 6,
            "itemSpacing": 6,
            "bottomGap": 0,
            "autoHide": false
        }
    },
    {
        "id": "focus",
        "name": "Focus",
        "summary": "The panel pulled off the corners and rounded; the dock hides until you reach for it, and the islands keep their shape while it is up.",
        "bar": {
            "barInsetPadding": 8,
            "squareCorners": false,
            "attachToScreenEdge": false,
            "innerPadding": 4,
            "bottomGap": 8
        },
        "dock": {
            "enabled": true,
            "sectionIslands": true,
            "margin": 10,
            "spacing": 8,
            "itemSpacing": 8,
            "autoHide": true
        }
    },
    {
        "id": "minimal",
        "name": "Minimal",
        "summary": "Squared and flush, with the tightest dock: nothing sits on screen that you did not ask for.",
        "bar": {
            "barInsetPadding": 0,
            "squareCorners": true,
            "attachToScreenEdge": true,
            "innerPadding": 2,
            "bottomGap": 0
        },
        "dock": {
            "enabled": true,
            "sectionIslands": true,
            "margin": 6,
            "spacing": 4,
            "itemSpacing": 4,
            "autoHide": true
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
