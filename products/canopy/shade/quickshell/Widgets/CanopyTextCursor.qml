import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DTextCursor {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyTextCursor", "DTextCursor", "qs.DCommon.Widgets")
}
