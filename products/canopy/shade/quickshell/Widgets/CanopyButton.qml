import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DButton {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyButton", "DButton", "qs.DCommon.Widgets")
}
