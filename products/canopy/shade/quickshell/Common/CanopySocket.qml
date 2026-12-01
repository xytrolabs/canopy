import QtQuick
import qs.DCommon.Common as DCommon

DCommon.DSocket {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopySocket", "DSocket", "qs.DCommon.Common")
}
