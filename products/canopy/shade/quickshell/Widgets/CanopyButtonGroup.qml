import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DButtonGroup {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyButtonGroup", "DButtonGroup", "qs.DCommon.Widgets")
}
