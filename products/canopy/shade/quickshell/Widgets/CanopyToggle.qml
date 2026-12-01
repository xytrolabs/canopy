import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DToggle {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyToggle", "DToggle", "qs.DCommon.Widgets")
}
