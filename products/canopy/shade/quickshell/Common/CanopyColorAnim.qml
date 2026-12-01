import QtQuick
import qs.DCommon.Common as DCommon

DCommon.DColorAnim {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyColorAnim", "DColorAnim", "qs.DCommon.Common")
}
