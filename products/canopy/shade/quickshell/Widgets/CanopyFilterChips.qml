import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DFilterChips {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyFilterChips", "DFilterChips", "qs.DCommon.Widgets")
}
