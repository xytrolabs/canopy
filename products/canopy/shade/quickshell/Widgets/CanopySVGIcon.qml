import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DSVGIcon {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopySVGIcon", "DSVGIcon", "qs.DCommon.Widgets")
}
