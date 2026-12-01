import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DIconPicker {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyIconPicker", "DIconPicker", "qs.DCommon.Widgets")
}
