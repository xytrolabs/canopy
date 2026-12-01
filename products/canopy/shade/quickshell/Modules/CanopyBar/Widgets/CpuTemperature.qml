import QtQuick
import qs.Common
import qs.Modules.DBar.Widgets as New

New.CpuTemperature {
    id: shim
    Component.onCompleted: Deprecation.module(shim, "CpuTemperature", "qs.Modules.CanopyBar.Widgets", "qs.Modules.DBar.Widgets")
}
