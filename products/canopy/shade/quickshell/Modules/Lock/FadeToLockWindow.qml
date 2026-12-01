import QtQuick
import Quickshell.Wayland
import qs.Common

FadeOverlayWindow {
    WlrLayershell.namespace: "canopy:fade-to-lock"
    fadeEnabled: SettingsData.fadeToLockEnabled
    gracePeriod: SettingsData.fadeToLockGracePeriod
    holdsAfterCompletion: true
}
