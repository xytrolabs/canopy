import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DLocationSearch {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyLocationSearch", "DLocationSearch", "qs.DCommon.Widgets")
}
