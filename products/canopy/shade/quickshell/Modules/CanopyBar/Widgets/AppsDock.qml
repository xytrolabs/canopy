import QtQuick
import qs.Common
import qs.Modules.DBar.Widgets as New

New.AppsDock {
    id: shim
    Component.onCompleted: Deprecation.module(shim, "AppsDock", "qs.Modules.CanopyBar.Widgets", "qs.Modules.DBar.Widgets")
}
