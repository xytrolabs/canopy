import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DRefreshButton {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyRefreshButton", "DRefreshButton", "qs.DCommon.Widgets")
}
