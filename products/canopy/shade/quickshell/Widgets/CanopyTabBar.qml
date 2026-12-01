import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DTabBar {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyTabBar", "DTabBar", "qs.DCommon.Widgets")
}
