import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DKeycap {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyKeycap", "DKeycap", "qs.DCommon.Widgets")
}
