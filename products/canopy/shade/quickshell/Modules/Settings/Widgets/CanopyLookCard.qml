import QtQuick
import qs.Common
import qs.Services
import qs.Modules.Settings.Widgets
import "../../../Common/CanopyLook.js" as CanopyLook

// Canopy Look: whole-desktop layouts, applied in one click.
//
// This sits above the individual bar sliders on purpose. A person arriving in the
// settings wants "make it look like Canopy", not a scavenger hunt through inset
// padding, corner radius and dock spacing across two tabs. Picking a preset writes
// those sliders' settings; nothing here is a separate mode, so the sliders keep
// working and keep showing the truth afterwards.
SettingsCard {
    id: card

    readonly property string activeId: SettingsData.canopyLook || CanopyLook.DEFAULT_ID
    readonly property var activePreset: CanopyLook.byId(card.activeId)

    iconName: "forest"
    title: I18n.tr("Canopy Look")
    settingKey: "canopyLook"
    collapsible: true

    function applyPreset(id) {
        const preset = CanopyLook.byId(id);
        if (!preset)
            return;
        for (const bar of SettingsData.barConfigs ?? [])
            SettingsData.updateBarConfig(bar.id, preset.bar);
        for (const dock of SettingsData.dockConfigs ?? [])
            SettingsData.updateDockConfig(dock.id, preset.dock);
        SettingsData.set("canopyLook", preset.id);
    }

    SettingsButtonGroupRow {
        settingKey: "canopyLook"
        // Every layout is searchable by the desktop it imitates, so "windows", "macos"
        // or "chromeos" in the settings search lands here instead of nowhere.
        tags: ["canopy", "look", "preset", "layout", "panel", "dock", "shape", "windows", "macos", "chromeos", "ubuntu", "taskbar", "shelf", "menu bar"]
        text: I18n.tr("Layout")
        description: card.activePreset?.summary ?? ""
        model: CanopyLook.names()
        currentIndex: CanopyLook.indexOf(card.activeId)
        onSelectionChanged: (index, selected) => {
            if (selected)
                card.applyPreset(CanopyLook.ids()[index]);
        }
    }
}
