import QtQuick
import qs.Common
import qs.Modules.DBar.Widgets as New

New.LauncherButton {
    id: shim
    Component.onCompleted: Deprecation.module(shim, "LauncherButton", "qs.Modules.CanopyBar.Widgets", "qs.Modules.DBar.Widgets")
}
