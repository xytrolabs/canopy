import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DNFIcon {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyNFIcon", "DNFIcon", "qs.DCommon.Widgets")
}
