import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DTextEdit {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyTextEdit", "DTextEdit", "qs.DCommon.Widgets")
}
