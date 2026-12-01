import QtQuick
import qs.Common
import qs.Modules.DBar.Widgets as New

New.TrayItemIcon {
    id: shim
    Component.onCompleted: Deprecation.module(shim, "TrayItemIcon", "qs.Modules.CanopyBar.Widgets", "qs.Modules.DBar.Widgets")
}
