import QtQuick
import qs.DCommon.Common as DCommon

DCommon.DAnim {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyAnim", "DAnim", "qs.DCommon.Common")
}
