import QtQuick
import qs.Common
import qs.Modules.DBar.Widgets as New

New.CapsLockIndicator {
    id: shim
    Component.onCompleted: Deprecation.module(shim, "CapsLockIndicator", "qs.Modules.CanopyBar.Widgets", "qs.Modules.DBar.Widgets")
}
